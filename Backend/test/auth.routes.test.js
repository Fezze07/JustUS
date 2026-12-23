const request = require("supertest");
const { createQueryBuilder } = require("./support/mockSupabase");

jest.mock("../core/logger", () => ({
  logAppError: jest.fn().mockResolvedValue(undefined),
  logAccess: jest.fn().mockResolvedValue(undefined),
  logSecurity: jest.fn().mockResolvedValue(undefined),
  logAuthFailure: jest.fn().mockResolvedValue(undefined),
  sanitizePayload: jest.fn((payload) => payload),
  serializeError: jest.fn((error) => error?.message ?? String(error)),
  resolveDeviceId: jest.fn().mockResolvedValue(null),
}));

jest.mock("../config/db", () => ({
  adminSupabase: {
    from: jest.fn(),
    rpc: jest.fn(),
    auth: {
      admin: {
        inviteUserByEmail: jest.fn(),
      },
    },
  },
  authSupabase: {
    auth: {
      getUser: jest.fn(),
    },
  },
  createUserScopedClient: jest.fn(),
}));

jest.mock("../middleware/authMiddleware", () =>
  jest.fn((req, _res, next) => {
    req.user = {
      id: "auth-user-1",
      profileId: Number(req.headers["x-test-profile-id"]) || 42,
      publicEmail: "user@example.com",
      capabilities: ["can_media_upload"],
      role: "user",
    };
    req.auth = { claims: { session_id: "session-1" } };
    next();
  })
);

jest.mock("../middleware/requireSignedRequest", () =>
  jest.fn(() => (_req, _res, next) => next())
);

jest.mock("../middleware/requireFreshNonce", () =>
  jest.fn(() => (_req, _res, next) => next())
);

const {
  adminSupabase,
  resetAuthRiskState,
  resetRateLimitState,
} = require("../all_imports");
const { logSecurity } = require("../core/logger");
const { createApp } = require("../app");

describe("auth routes", () => {
  const originalFetch = global.fetch;

  beforeEach(() => {
    resetAuthRiskState();
    resetRateLimitState();
    adminSupabase.from.mockReset();
    adminSupabase.rpc.mockReset();
    adminSupabase.auth.admin.inviteUserByEmail.mockReset();
  });

  afterEach(() => {
    global.fetch = originalFetch;
  });

  test("rejects invalid login risk payloads", async () => {
    const app = createApp();

    const response = await request(app)
      .post("/api/v1/auth/login-risk-check")
      .send({ email: "not-an-email" });

    expect(response.status).toBe(400);
    expect(response.body.success).toBe(false);
    expect(response.body.error.code).toBe("API-VALIDATION-001");
  });

  test("caps how many distinct emails one IP may probe", async () => {
    const app = createApp();
    const deviceFingerprint = "device-fingerprint-enum";

    for (let i = 1; i <= 5; i += 1) {
      const response = await request(app)
        .post("/api/v1/auth/login-risk-check")
        .send({ email: `probe-${i}@example.com`, deviceFingerprint });

      expect(response.status).toBe(200);
    }

    // The 6th distinct email from the same IP trips the per-IP cap, bounding
    // address enumeration and per-key counter inflation on the unsigned route.
    const blocked = await request(app)
      .post("/api/v1/auth/login-risk-check")
      .send({ email: "probe-6@example.com", deviceFingerprint });

    expect(blocked.status).toBe(429);
    expect(blocked.body.error.code).toBe("SEC-BLOCK-001");
  });

  test("does not penalise repeated checks for the same email", async () => {
    const app = createApp();
    const payload = {
      email: "repeat@example.com",
      deviceFingerprint: "device-fingerprint-repeat",
    };

    for (let i = 0; i < 6; i += 1) {
      const response = await request(app)
        .post("/api/v1/auth/login-risk-check")
        .send(payload);

      expect(response.status).toBe(200);
    }
  });

  test("blocks repeated failed login attempts", async () => {
    const app = createApp();
    const payload = {
      email: "user@example.com",
      deviceFingerprint: "device-fingerprint-123",
      reason: "bad password",
    };

    for (let attempt = 1; attempt <= 4; attempt += 1) {
      const response = await request(app)
        .post("/api/v1/auth/login-attempt")
        .send(payload);

      expect(response.status).toBe(200);
      expect(response.body.success).toBe(true);
    }

    const blockedResponse = await request(app)
      .post("/api/v1/auth/login-attempt")
      .send(payload);

    expect(blockedResponse.status).toBe(429);
    expect(blockedResponse.body.error.code).toBe("SEC-BLOCK-002");

    const riskResponse = await request(app)
      .post("/api/v1/auth/login-risk-check")
      .send({
        email: payload.email,
        deviceFingerprint: payload.deviceFingerprint,
      });

    expect(riskResponse.status).toBe(429);
    expect(riskResponse.body.error.code).toBe("SEC-BLOCK-002");
  });

  test("counts a replayed failed login attempt once", async () => {
    const app = createApp();
    const payload = {
      email: "replay@example.com",
      deviceFingerprint: "device-fingerprint-replay",
      reason: "invalid_credentials",
    };

    const first = await request(app)
      .post("/api/v1/auth/login-attempt")
      .set("X-Idempotency-Key", "replay-key-1")
      .send(payload);

    expect(first.status).toBe(200);
    expect(first.body.failures).toBe(1);

    // Same idempotency key = same logical report: the strike counter must not
    // move, otherwise a single failed login could be counted twice.
    const replay = await request(app)
      .post("/api/v1/auth/login-attempt")
      .set("X-Idempotency-Key", "replay-key-1")
      .send(payload);

    expect(replay.status).toBe(200);
    expect(replay.body).toEqual(first.body);

    const riskAfterReplay = await request(app)
      .post("/api/v1/auth/login-risk-check")
      .send({
        email: payload.email,
        deviceFingerprint: payload.deviceFingerprint,
      });

    expect(riskAfterReplay.status).toBe(200);
    expect(riskAfterReplay.body.strikeLevel).toBe(0);

    // Distinct keys still count, and the 5th distinct attempt escalates.
    for (let attempt = 2; attempt <= 4; attempt += 1) {
      const response = await request(app)
        .post("/api/v1/auth/login-attempt")
        .set("X-Idempotency-Key", `replay-key-${attempt}`)
        .send(payload);

      expect(response.status).toBe(200);
      expect(response.body.failures).toBe(attempt);
    }

    const blocked = await request(app)
      .post("/api/v1/auth/login-attempt")
      .set("X-Idempotency-Key", "replay-key-5")
      .send(payload);

    expect(blocked.status).toBe(429);
    expect(blocked.body.error.code).toBe("SEC-BLOCK-002");
  });

  test("does not cache a pre-execution validation error under the idempotency key", async () => {
    const app = createApp();
    const idempotencyKey = "validation-then-success-1";

    const invalid = await request(app)
      .post("/api/v1/auth/login-attempt")
      .set("X-Idempotency-Key", idempotencyKey)
      .send({
        email: "not-an-email",
        deviceFingerprint: "device-fingerprint-invalid",
      });

    expect(invalid.status).toBe(400);
    expect(invalid.body.error.code).toBe("API-VALIDATION-001");

    // Validation runs before the response cache is installed, so the failed
    // request must not consume the key.
    const corrected = await request(app)
      .post("/api/v1/auth/login-attempt")
      .set("X-Idempotency-Key", idempotencyKey)
      .send({
        email: "corrected@example.com",
        deviceFingerprint: "device-fingerprint-corrected",
        reason: "invalid_credentials",
      });

    expect(corrected.status).toBe(200);
    expect(corrected.body.success).toBe(true);
    expect(corrected.body.failures).toBe(1);
  });

  test("replays a cached lockout response without counting another failure", async () => {
    logSecurity.mockClear();
    const app = createApp();
    const payload = {
      email: "lockout-replay@example.com",
      deviceFingerprint: "device-fingerprint-lockout",
      reason: "invalid_credentials",
    };

    for (let attempt = 1; attempt <= 4; attempt += 1) {
      const response = await request(app)
        .post("/api/v1/auth/login-attempt")
        .set("X-Idempotency-Key", `lockout-replay-${attempt}`)
        .send(payload);
      expect(response.status).toBe(200);
    }

    const blocked = await request(app)
      .post("/api/v1/auth/login-attempt")
      .set("X-Idempotency-Key", "lockout-replay-5")
      .send(payload);

    expect(blocked.status).toBe(429);
    expect(blocked.body.error.code).toBe("SEC-BLOCK-002");

    // Failures 3, 4 and 5 each logged a login anomaly.
    expect(logSecurity).toHaveBeenCalledTimes(3);

    const replay = await request(app)
      .post("/api/v1/auth/login-attempt")
      .set("X-Idempotency-Key", "lockout-replay-5")
      .send(payload);

    expect(replay.status).toBe(429);
    expect(replay.body).toEqual(blocked.body);
    expect(logSecurity).toHaveBeenCalledTimes(3);

    // A fresh key is a new report: exactly one more strike is counted.
    const next = await request(app)
      .post("/api/v1/auth/login-attempt")
      .set("X-Idempotency-Key", "lockout-replay-6")
      .send(payload);

    expect(next.status).toBe(429);
    expect(logSecurity).toHaveBeenCalledTimes(4);
  });

  test("registers the installation id with the caller's session id", async () => {
    const userDevicesQuery = createQueryBuilder({
      upsert: jest.fn().mockResolvedValue({ data: null, error: null }),
    });

    adminSupabase.from.mockImplementation((table) => {
      if (table === "user_devices") {
        return userDevicesQuery;
      }
      throw new Error(`Unexpected table: ${table}`);
    });

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/auth/installation-id")
      .send({
        installationId: "fid-that-is-long-enough-0001",
        locale: "it",
      });

    expect(response.status).toBe(200);
    expect(response.body.success).toBe(true);
    expect(userDevicesQuery.upsert).toHaveBeenCalledWith(
      expect.objectContaining({
        user_id: 42,
        installation_id: "fid-that-is-long-enough-0001",
        session_id: "session-1",
        locale: "it",
      }),
      { onConflict: "installation_id" }
    );
  });

  test("sniffs the device type from the user-agent, but an explicit deviceType wins", async () => {
    const userDevicesQuery = createQueryBuilder({
      upsert: jest.fn().mockResolvedValue({ data: null, error: null }),
    });

    adminSupabase.from.mockImplementation((table) => {
      if (table === "user_devices") {
        return userDevicesQuery;
      }
      throw new Error(`Unexpected table: ${table}`);
    });

    const app = createApp();

    await request(app)
      .post("/api/v1/auth/installation-id")
      .set("User-Agent", "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)")
      .send({ installationId: "fid-that-is-long-enough-0002" });

    expect(userDevicesQuery.upsert).toHaveBeenLastCalledWith(
      expect.objectContaining({ device_type: "ios" }),
      { onConflict: "installation_id" }
    );

    await request(app)
      .post("/api/v1/auth/installation-id")
      .set("User-Agent", "Mozilla/5.0 (Linux; Android 14)")
      .send({ installationId: "fid-that-is-long-enough-0003", deviceType: "ios" });

    expect(userDevicesQuery.upsert).toHaveBeenLastCalledWith(
      expect.objectContaining({ device_type: "ios" }),
      { onConflict: "installation_id" }
    );

    const invalid = await request(app)
      .post("/api/v1/auth/installation-id")
      .send({ installationId: "fid-that-is-long-enough-0004", deviceType: "web" });

    expect(invalid.status).toBe(400);
    expect(userDevicesQuery.upsert).toHaveBeenCalledTimes(2);
  });

  test("mirrors the notification toggle without resetting it when omitted", async () => {
    const userDevicesQuery = createQueryBuilder({
      upsert: jest.fn().mockResolvedValue({ data: null, error: null }),
    });

    adminSupabase.from.mockImplementation((table) => {
      if (table === "user_devices") {
        return userDevicesQuery;
      }
      throw new Error(`Unexpected table: ${table}`);
    });

    const app = createApp();
    await request(app)
      .post("/api/v1/auth/installation-id")
      .send({
        installationId: "fid-that-is-long-enough-0004",
        notificationsEnabled: false,
      });

    expect(userDevicesQuery.upsert).toHaveBeenLastCalledWith(
      expect.objectContaining({ notifications_enabled: false }),
      { onConflict: "installation_id" }
    );

    await request(app)
      .post("/api/v1/auth/installation-id")
      .send({ installationId: "fid-that-is-long-enough-0004" });

    // An old client that never sends the field must not flip the row back on.
    expect(userDevicesQuery.upsert.mock.calls.at(-1)[0]).not.toHaveProperty(
      "notifications_enabled"
    );
  });

  test("caps installation id updates at 6/min per authenticated user", async () => {
    const userDevicesQuery = createQueryBuilder({
      upsert: jest.fn().mockResolvedValue({ data: null, error: null }),
    });
    adminSupabase.from.mockReturnValue(userDevicesQuery);

    const app = createApp();
    const update = (profileId) =>
      request(app)
        .post("/api/v1/auth/installation-id")
        .set("X-Test-Profile-Id", String(profileId))
        .send({ installationId: "fid-rate-limit-000000001" });

    for (let i = 0; i < 6; i += 1) {
      expect((await update(42)).status).toBe(200);
    }

    const blocked = await update(42);
    expect(blocked.status).toBe(429);
    expect(blocked.body.error.code).toBe("SEC-BLOCK-001");
    expect(Number(blocked.headers["retry-after"])).toBeGreaterThan(0);

    // The tight bucket is per user; another account on the same IP is free.
    expect((await update(43)).status).toBe(200);
  });

  test("counts every installation id request for the user, including invalid payloads and other IPs", async () => {
    const userDevicesQuery = createQueryBuilder({
      upsert: jest.fn().mockResolvedValue({ data: null, error: null }),
    });
    adminSupabase.from.mockReturnValue(userDevicesQuery);

    const app = createApp();
    const post = (ip, body) =>
      request(app)
        .post("/api/v1/auth/installation-id")
        .set("X-Test-Profile-Id", "42")
        .set("X-Forwarded-For", ip)
        .send(body);

    for (let i = 0; i < 3; i += 1) {
      const invalid = await post(`198.51.100.${i + 1}`, { installationId: "" });
      expect(invalid.status).toBe(400);
    }
    for (let i = 0; i < 3; i += 1) {
      const valid = await post(`198.51.100.${i + 11}`, {
        installationId: "fid-rate-limit-000000001",
      });
      expect(valid.status).toBe(200);
    }

    const blocked = await post("198.51.100.99", {
      installationId: "fid-rate-limit-000000001",
    });
    expect(blocked.status).toBe(429);
    expect(blocked.body.error.code).toBe("SEC-BLOCK-001");
  });

  test("keeps the 15/min IP cap on installation id updates across users", async () => {
    const userDevicesQuery = createQueryBuilder({
      upsert: jest.fn().mockResolvedValue({ data: null, error: null }),
    });
    adminSupabase.from.mockReturnValue(userDevicesQuery);

    const app = createApp();
    const update = (profileId) =>
      request(app)
        .post("/api/v1/auth/installation-id")
        .set("X-Test-Profile-Id", String(profileId))
        .send({ installationId: "fid-rate-limit-000000001" });

    for (let i = 0; i < 15; i += 1) {
      expect((await update(100 + (i % 10))).status).toBe(200);
    }

    const blocked = await update(999);
    expect(blocked.status).toBe(429);
    expect(blocked.body.error.code).toBe("SEC-BLOCK-001");
    expect(Number(blocked.headers["retry-after"])).toBeGreaterThan(0);
  });

  test("resets the installation id per-user window after one minute", async () => {
    let now = 1_000_000;
    jest.spyOn(Date, "now").mockImplementation(() => now);

    const userDevicesQuery = createQueryBuilder({
      upsert: jest.fn().mockResolvedValue({ data: null, error: null }),
    });
    adminSupabase.from.mockReturnValue(userDevicesQuery);

    const app = createApp();
    const update = () =>
      request(app)
        .post("/api/v1/auth/installation-id")
        .set("X-Test-Profile-Id", "42")
        .send({ installationId: "fid-rate-limit-000000001" });

    for (let i = 0; i < 6; i += 1) {
      expect((await update()).status).toBe(200);
    }
    expect((await update()).status).toBe(429);

    now += 60_001;
    expect((await update()).status).toBe(200);
  });

  test("does not change the shared auth limit used by other endpoints", async () => {
    const userDevicesQuery = createQueryBuilder({
      upsert: jest.fn().mockResolvedValue({ data: null, error: null }),
      awaitResult: { data: null, error: null },
    });
    adminSupabase.from.mockReturnValue(userDevicesQuery);

    const app = createApp();
    const update = () =>
      request(app)
        .post("/api/v1/auth/installation-id")
        .set("X-Test-Profile-Id", "42")
        .send({ installationId: "fid-rate-limit-000000001" });
    const revoke = () =>
      request(app)
        .post("/api/v1/auth/installation-id-revoke")
        .set("X-Test-Profile-Id", "42")
        .send({ installationId: "fid-rate-limit-000000001" });

    for (let i = 0; i < 6; i += 1) {
      expect((await update()).status).toBe(200);
    }
    expect((await update()).status).toBe(429);

    // The shared limiter still allows 10/min for this user and is its own bucket.
    for (let i = 0; i < 10; i += 1) {
      expect((await revoke()).status).toBe(200);
    }
    const blocked = await revoke();
    expect(blocked.status).toBe(429);
    expect(blocked.body.error.code).toBe("SEC-BLOCK-001");
  });

  test("rejects an empty installation id", async () => {
    const app = createApp();

    const response = await request(app)
      .post("/api/v1/auth/installation-id")
      .send({ installationId: "" });

    // Clients without FCM send an empty string; min(16) rejects it so the
    // globally-unique installation_id column never gets a shared row.
    expect(response.status).toBe(400);
    expect(response.body.error.code).toBe("API-VALIDATION-001");
  });

  test("revokes only the caller's own installation id row", async () => {
    const userDevicesQuery = createQueryBuilder({
      awaitResult: { data: null, error: null },
    });

    adminSupabase.from.mockImplementation((table) => {
      if (table === "user_devices") {
        return userDevicesQuery;
      }
      throw new Error(`Unexpected table: ${table}`);
    });

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/auth/installation-id-revoke")
      .send({ installationId: "fid-that-is-long-enough-0001" });

    expect(response.status).toBe(200);
    expect(response.body.success).toBe(true);
    expect(userDevicesQuery.delete).toHaveBeenCalledWith();
    // Scoping by user_id matters: installation_id is UNIQUE, so a stale client
    // could otherwise delete the row a second account just registered.
    expect(userDevicesQuery.eq).toHaveBeenCalledWith(
      "installation_id",
      "fid-that-is-long-enough-0001",
    );
    expect(userDevicesQuery.eq).toHaveBeenCalledWith("user_id", 42);
  });

  test("reports a failed installation id revoke instead of swallowing it", async () => {
    const failingBuilder = {
      delete: jest.fn(() => failingBuilder),
      eq: jest.fn(() => failingBuilder),
      then: (resolve) =>
        resolve({ data: null, error: { message: "delete rejected" } }),
    };

    adminSupabase.from.mockImplementation((table) => {
      if (table === "user_devices") {
        return failingBuilder;
      }
      throw new Error(`Unexpected table: ${table}`);
    });

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/auth/installation-id-revoke")
      .send({ installationId: "fid-that-is-long-enough-0001" });

    expect(response.status).toBe(500);
    expect(response.body.error.code).toBe("DB-WRITE-001");
  });

  test("rejects a malformed installation id revoke payload", async () => {
    const app = createApp();

    const response = await request(app)
      .post("/api/v1/auth/installation-id-revoke")
      .send({ installationId: "too-short" });

    expect(response.status).toBe(400);
    expect(response.body.error.code).toBe("API-VALIDATION-001");
  });

  test("revoke-all keeps only the caller's own installation id row", async () => {
    const userDevicesQuery = createQueryBuilder({
      awaitResult: { data: null, error: null },
    });
    const keepInstallationId = "fid-kept-by-the-caller-0001";

    adminSupabase.from.mockImplementation((table) => {
      if (table === "user_devices") {
        return userDevicesQuery;
      }
      throw new Error(`Unexpected table: ${table}`);
    });

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/auth/installation-id-revoke-all")
      .send({ installationId: keepInstallationId });

    expect(response.status).toBe(200);
    expect(response.body.success).toBe(true);
    expect(userDevicesQuery.delete).toHaveBeenCalledWith();
    // Every other row dies with the revoked sessions, but the caller's own
    // registration must survive so its push delivery is not interrupted.
    expect(userDevicesQuery.eq).toHaveBeenCalledWith("user_id", 42);
    expect(userDevicesQuery.neq).toHaveBeenCalledWith("installation_id", keepInstallationId);
  });

  test("reports a failed revoke-all instead of swallowing it", async () => {
    const failingBuilder = {
      delete: jest.fn(() => failingBuilder),
      eq: jest.fn(() => failingBuilder),
      neq: jest.fn(() => failingBuilder),
      then: (resolve) =>
        resolve({ data: null, error: { message: "delete rejected" } }),
    };

    adminSupabase.from.mockImplementation((table) => {
      if (table === "user_devices") {
        return failingBuilder;
      }
      throw new Error(`Unexpected table: ${table}`);
    });

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/auth/installation-id-revoke-all")
      .send({ installationId: "fid-that-is-long-enough-0001" });

    expect(response.status).toBe(500);
    expect(response.body.error.code).toBe("DB-WRITE-001");
  });

  test("rejects a malformed revoke-all payload", async () => {
    const app = createApp();

    const response = await request(app)
      .post("/api/v1/auth/installation-id-revoke-all")
      .send({ installationId: "too-short" });

    expect(response.status).toBe(400);
    expect(response.body.error.code).toBe("API-VALIDATION-001");
  });

  test("binds a session and returns a fresh binding secret", async () => {
    const sessionBindingsQuery = createQueryBuilder({
      maybeSingle: jest.fn().mockResolvedValue({
        data: {
          country_code: "IT",
          last_seen_at: new Date().toISOString(),
        },
        error: null,
      }),
      upsert: jest.fn().mockResolvedValue({ data: null, error: null }),
    });

    adminSupabase.from.mockImplementation((table) => {
      if (table === "session_bindings") {
        return sessionBindingsQuery;
      }
      throw new Error(`Unexpected table: ${table}`);
    });

    // device_revoke_duplicate_session is called in parallel with fetchPreviousBinding
    adminSupabase.rpc.mockResolvedValue({ data: 0, error: null });

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/auth/session-bind")
      .set("X-Device-Fingerprint", "device-fingerprint-123")
      .send({
        deviceFingerprint: "device-fingerprint-123",
      });

    expect(response.status).toBe(200);
    expect(response.body.success).toBe(true);
    expect(typeof response.body.bindingSecret).toBe("string");
    expect(response.body.bindingSecret.length).toBeGreaterThan(0);
    expect(Array.isArray(response.body.anomalies)).toBe(true);

    const [storedPayload] = sessionBindingsQuery.upsert.mock.calls[0];
    expect(storedPayload.session_id).toBe("session-1");
    expect(storedPayload.binding_secret).toBe(response.body.bindingSecret);

    expect(adminSupabase.rpc).toHaveBeenCalledWith(
      "device_revoke_duplicate_session",
      expect.objectContaining({
        p_user_id: "auth-user-1",
        p_keep_session: "session-1",
        p_fingerprint: expect.any(String),
      })
    );
  });

  test("fails closed without a binding secret when the session bind upsert fails", async () => {
    const sessionBindingsQuery = createQueryBuilder({
      maybeSingle: jest.fn().mockResolvedValue({ data: null, error: null }),
      upsert: jest.fn().mockResolvedValue({
        data: null,
        error: { message: "session_bindings unavailable" },
      }),
    });

    adminSupabase.from.mockImplementation((table) => {
      if (table === "session_bindings") return sessionBindingsQuery;
      throw new Error(`Unexpected table: ${table}`);
    });
    adminSupabase.rpc.mockResolvedValue({ data: 0, error: null });

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/auth/session-bind")
      .set("X-Device-Fingerprint", "device-fingerprint-123")
      .send({ deviceFingerprint: "device-fingerprint-123" });

    expect(response.status).toBe(500);
    expect(response.body.error.code).toBe("DB-WRITE-001");
    expect(response.body.bindingSecret).toBeUndefined();
  });

  test("fails closed when stale-session revocation fails", async () => {
    const sessionBindingsQuery = createQueryBuilder({
      maybeSingle: jest.fn().mockResolvedValue({ data: null, error: null }),
    });

    adminSupabase.from.mockImplementation((table) => {
      if (table === "session_bindings") return sessionBindingsQuery;
      throw new Error(`Unexpected table: ${table}`);
    });
    adminSupabase.rpc.mockResolvedValue({
      data: null,
      error: { message: "revocation RPC unavailable" },
    });

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/auth/session-bind")
      .set("X-Device-Fingerprint", "device-fingerprint-123")
      .send({ deviceFingerprint: "device-fingerprint-123" });

    expect(response.status).toBe(500);
    expect(response.body.error.code).toBe("DB-WRITE-001");
    expect(response.body.bindingSecret).toBeUndefined();
    expect(sessionBindingsQuery.upsert).not.toHaveBeenCalled();
  });

  test("rejects a session bind when the token carries no session id", async () => {
    const authMiddleware = require("../middleware/authMiddleware");
    authMiddleware.mockImplementationOnce((req, _res, next) => {
      req.user = { id: "auth-user-1", profileId: 42, publicEmail: "user@example.com" };
      req.auth = { claims: {} };
      next();
    });

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/auth/session-bind")
      .set("X-Device-Fingerprint", "device-fingerprint-123")
      .send({ deviceFingerprint: "device-fingerprint-123" });

    expect(response.status).toBe(400);
    expect(response.body.error.code).toBe("API-VALIDATION-001");
    expect(response.body.bindingSecret).toBeUndefined();
    expect(adminSupabase.from).not.toHaveBeenCalled();
  });

  test("revokes stale duplicate session for same user and device fingerprint on new login", async () => {
    const sessionBindingsQuery = createQueryBuilder({
      maybeSingle: jest.fn().mockResolvedValue({ data: null, error: null }),
      upsert: jest.fn().mockResolvedValue({ data: null, error: null }),
    });

    adminSupabase.from.mockImplementation((table) => {
      if (table === "session_bindings") return sessionBindingsQuery;
      throw new Error(`Unexpected table: ${table}`);
    });

    adminSupabase.rpc.mockResolvedValue({ data: 1, error: null });

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/auth/session-bind")
      .set("X-Device-Fingerprint", "device-fingerprint-456")
      .send({ deviceFingerprint: "device-fingerprint-456" });

    expect(response.status).toBe(200);
    expect(response.body.success).toBe(true);
    expect(adminSupabase.rpc).toHaveBeenCalledWith("device_revoke_duplicate_session", {
      p_user_id: "auth-user-1",
      p_fingerprint: expect.any(String),
      p_keep_session: "session-1",
    });
  });


  test("proxies partner invite requests through the RPC layer", async () => {
    adminSupabase.rpc.mockResolvedValue({
      data: 99,
      error: null,
    });

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/auth/invite")
      .send({
        email: "partner@example.com",
        partnershipCode: "ABC123",
      });

    expect(response.status).toBe(200);
    expect(response.body).toEqual({
      success: true,
      data: 99,
    });
    expect(adminSupabase.rpc).toHaveBeenCalledWith("partnership_request", {
      partner_email: "partner@example.com",
      partner_code: "ABC123",
      override_sender_id: 42,
    });
  });

  test("surfaces the RPC error code raised by partnership_request", async () => {
    adminSupabase.rpc.mockResolvedValue({
      data: null,
      error: { message: "API-VALIDATION-005: Invalid partner email or code" },
    });

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/auth/invite")
      .send({
        email: "partner@example.com",
        partnershipCode: "ABC123",
      });

    expect(response.status).toBe(400);
    expect(response.body.error.code).toBe("API-VALIDATION-005");
    expect(response.body.error.message).toBe("Invalid partner email or code");
  });

  test("sends a plain invite email without touching Supabase Auth", async () => {
    global.fetch = jest.fn().mockResolvedValue({
      ok: true,
      status: 200,
      text: jest.fn().mockResolvedValue(""),
    });
    const usersQuery = createQueryBuilder({
      maybeSingle: jest.fn().mockResolvedValue({ data: null, error: null }),
    });
    adminSupabase.from.mockImplementation((table) => {
      expect(table).toBe("users");
      return usersQuery;
    });

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/auth/invite-user")
      .send({ email: "new_partner@example.com" });

    expect(response.status).toBe(200);
    expect(response.body.success).toBe(true);
    expect(adminSupabase.auth.admin.inviteUserByEmail).not.toHaveBeenCalled();
    expect(usersQuery.ilike).toHaveBeenCalledWith(
      "email",
      "new\\_partner@example.com"
    );

    expect(global.fetch).toHaveBeenCalledTimes(1);
    const [url, options] = global.fetch.mock.calls[0];
    expect(url).toBe("https://api.resend.com/emails");

    const payload = JSON.parse(options.body);
    expect(payload.to).toEqual(["new_partner@example.com"]);
    expect(payload.html).toContain("new_partner@example.com");
    expect(payload.html).toContain("https://app.test.local/auth/invite");
    expect(payload.html).not.toContain("{{ .ConfirmationURL }}");
  });

  test("rejects an invite for an email that already has a JustUS account", async () => {
    global.fetch = jest.fn();
    const usersQuery = createQueryBuilder({
      maybeSingle: jest.fn().mockResolvedValue({
        data: { id: 7 },
        error: null,
      }),
    });
    adminSupabase.from.mockImplementation((table) => {
      expect(table).toBe("users");
      return usersQuery;
    });

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/auth/invite-user")
      .send({ email: "Existing@Example.com" });

    expect(response.status).toBe(409);
    expect(response.body.error.code).toBe("API-VALIDATION-002");
    expect(usersQuery.ilike).toHaveBeenCalledWith("email", "Existing@Example.com");
    expect(global.fetch).not.toHaveBeenCalled();
    expect(adminSupabase.auth.admin.inviteUserByEmail).not.toHaveBeenCalled();
  });

  test("does not send the invite when the account lookup fails", async () => {
    global.fetch = jest.fn();
    const usersQuery = createQueryBuilder({
      maybeSingle: jest.fn().mockResolvedValue({
        data: null,
        error: { message: "connection reset" },
      }),
    });
    adminSupabase.from.mockImplementation(() => usersQuery);

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/auth/invite-user")
      .send({ email: "new-partner@example.com" });

    expect(response.status).toBe(500);
    expect(response.body.error.code).toBe("DB-READ-001");
    expect(global.fetch).not.toHaveBeenCalled();
  });

  test("reports an invite email dispatch failure as a server error", async () => {
    global.fetch = jest.fn().mockResolvedValue({
      ok: false,
      status: 500,
      text: jest.fn().mockResolvedValue("smtp refused"),
    });
    const usersQuery = createQueryBuilder({
      maybeSingle: jest.fn().mockResolvedValue({ data: null, error: null }),
    });
    adminSupabase.from.mockImplementation(() => usersQuery);

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/auth/invite-user")
      .send({ email: "new-partner@example.com" });

    expect(response.status).toBe(500);
    expect(response.body.error.code).toBe("API-FAIL-001");
  });

  test("rejects a malformed invite payload", async () => {
    global.fetch = jest.fn();

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/auth/invite-user")
      .send({ email: "not-an-email" });

    expect(response.status).toBe(400);
    expect(response.body.error.code).toBe("API-VALIDATION-001");
    expect(global.fetch).not.toHaveBeenCalled();
    expect(adminSupabase.auth.admin.inviteUserByEmail).not.toHaveBeenCalled();
  });
});
