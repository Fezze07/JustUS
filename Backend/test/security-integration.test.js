const request = require("supertest");
const { createQueryBuilder } = require("./support/mockSupabase");
const { signRequest } = require("../all_imports");

// Mocking dependencies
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
  },
  authSupabase: {
    auth: {
      getUser: jest.fn(),
    },
  },
  createUserScopedClient: jest.fn(),
}));

jest.mock("../features/media/media.controller", () => ({
  presignUploadController: jest.fn((req, res) => res.status(200).json({ success: true })),
  presignUploadsController: jest.fn((req, res) => res.status(200).json({ success: true })),
  completeUploadController: jest.fn((req, res) => res.status(200).json({ success: true })),
  redirectToSignedDownloadController: jest.fn((req, res) => res.status(200).json({ success: true })),
  deleteMediaController: jest.fn((req, res) => res.status(200).json({ success: true })),
}));

jest.mock("../features/auth/auth.controller", () => ({
  invitePartnerController: jest.fn((req, res) => res.status(200).json({ success: true })),
  inviteUserController: jest.fn((req, res) => res.status(200).json({ success: true })),
  updateInstallationId: jest.fn((req, res) => res.status(200).json({ success: true })),
  revokeInstallationId: jest.fn((req, res) => res.status(200).json({ success: true })),
  revokeOtherInstallationIds: jest.fn((req, res) => res.status(200).json({ success: true })),
  checkLoginRiskController: jest.fn((req, res) => res.status(200).json({ success: true })),
  registerFailedLoginController: jest.fn((req, res) => res.status(200).json({ success: true })),
  bindSessionController: jest.fn((req, res) => res.status(200).json({ success: true, bindingSecret: "secret-123", anomalies: [] })),
  webCallbackController: jest.fn((req, res) => res.status(200).send("ok")),
  inviteCallbackController: jest.fn((req, res) => res.status(200).send("ok")),
}));

jest.mock("../features/user/user.controller", () => ({
  wipeUserDataController: jest.fn((req, res) => res.status(200).json({ success: true })),
}));

const { adminSupabase, authSupabase, resetRateLimitState, trackSession } = require("../all_imports");
const { createApp } = require("../app");
const { completeUploadController, redirectToSignedDownloadController } = require("../features/media/media.controller");

// Helper to generate a mock JWT that authMiddleware can decode
function generateMockJWT(payload) {
  const header = Buffer.from(JSON.stringify({ alg: "HS256", typ: "JWT" }), "utf8").toString("base64url");
  const body = Buffer.from(JSON.stringify(payload), "utf8").toString("base64url");
  return `${header}.${body}.signature`;
}

describe("Security Integration Tests", () => {
  let app;

  beforeAll(() => {
    app = createApp();
  });

  beforeEach(() => {
    jest.clearAllMocks();
    resetRateLimitState();
    adminSupabase.rpc.mockResolvedValue({ data: true, error: null });
  });

  describe("Authentication Middleware (JWT & Binding)", () => {
    const validUserPayload = {
      sub: "auth-user-1",
      email: "user@example.com",
      role: "authenticated",
      session_id: "session-123",
      iat: Math.floor(Date.now() / 1000) - 10,
      exp: Math.floor(Date.now() / 1000) + 300,
    };

    const mockProfile = {
      id: 42,
      email: "user@example.com",
      auth_id: "auth-user-1",
      user_profiles: { display_name: "TestUser" },
      user_roles: [{ roles: { name: "user" } }],
    };

    const validInvitePayload = {
      email: "partner@example.com",
      partnershipCode: "ABC123",
    };

    const signedInviteHeaders = (nonce) => {
      const timestamp = Date.now();
      const { signature } = signRequest({
        secret: "secret-123",
        method: "POST",
        path: "/api/v1/auth/invite",
        timestamp,
        nonce,
        payload: validInvitePayload,
      });

      return {
        "x-request-timestamp": timestamp.toString(),
        "x-request-nonce": nonce,
        "x-request-signature": signature,
      };
    };

    test("PASS: Valid token and correct device binding", async () => {
      const token = generateMockJWT(validUserPayload);
      
      authSupabase.auth.getUser.mockResolvedValue({
        data: { user: { id: "auth-user-1", email: "user@example.com" } },
        error: null,
      });

      adminSupabase.from.mockImplementation((table) => {
        if (table === "users") {
          return createQueryBuilder({
            maybeSingle: jest.fn().mockResolvedValue({ data: mockProfile, error: null }),
          });
        }
        if (table === "session_bindings") {
          return createQueryBuilder({
            maybeSingle: jest.fn().mockResolvedValue({
              data: {
                session_id: "session-123",
                device_fingerprint_hash: "27bb7491278d5a3730469518b6264ddc70f665f98a0045c119f08c59bc0c07ff", // Full hash of 'device-123'
                binding_secret: "secret-123",
              },
              error: null,
            }),
          });
        }
        return createQueryBuilder();
      });

      const response = await request(app)
        .post("/api/v1/auth/invite")
        .set("Authorization", `Bearer ${token}`)
        .set("X-Device-Fingerprint", "device-123")
        .set(signedInviteHeaders("invite-pass-nonce"))
        .send(validInvitePayload);

      expect(response.status).toBe(200);
      expect(response.headers["x-response-watermark"]).toBeDefined();
    });

    test("FAIL: Missing Authorization header", async () => {
      const response = await request(app).post("/api/v1/auth/invite").send(validInvitePayload);
      expect(response.status).toBe(401);
      expect(response.body.error.code).toBe("AUTH-FAIL-002");
    });

    test("FAIL: Expired or Invalid JWT", async () => {
      authSupabase.auth.getUser.mockResolvedValue({
        data: { user: null },
        error: { message: "JWT expired" },
      });

      const response = await request(app)
        .post("/api/v1/auth/invite")
        .set("Authorization", "Bearer expired-token")
        .send(validInvitePayload);

      expect(response.status).toBe(401);
      expect(response.body.error.code).toBe("AUTH-FAIL-001");
    });

    test("FAIL: Token lifetime policy violation", async () => {
      const longLivedPayload = {
        ...validUserPayload,
        iat: Math.floor(Date.now() / 1000) - 100000,
        exp: Math.floor(Date.now() / 1000) + 100000,
      };
      const token = generateMockJWT(longLivedPayload);

      authSupabase.auth.getUser.mockResolvedValue({
        data: { user: { id: "auth-user-1" } },
        error: null,
      });

      const response = await request(app)
        .post("/api/v1/auth/invite")
        .set("Authorization", `Bearer ${token}`)
        .send(validInvitePayload);

      expect(response.status).toBe(401);
      expect(response.body.error.code).toBe("AUTH-FAIL-001");
    });

    test("FAIL: Device fingerprint mismatch", async () => {
      const token = generateMockJWT(validUserPayload);
      
      authSupabase.auth.getUser.mockResolvedValue({
        data: { user: { id: "auth-user-1" } },
        error: null,
      });

      adminSupabase.from.mockImplementation((table) => {
        if (table === "users") {
          return createQueryBuilder({
            maybeSingle: jest.fn().mockResolvedValue({ data: mockProfile, error: null }),
          });
        }
        if (table === "session_bindings") {
          return createQueryBuilder({
            maybeSingle: jest.fn().mockResolvedValue({
              data: {
                session_id: "session-123",
                device_fingerprint_hash: "a591a6d40bf420404a011733cfb7b190d62c65bf0bcda32b57b277d9ad9f146e",
                binding_secret: "secret-123",
              },
              error: null,
            }),
          });
        }
        return createQueryBuilder();
      });

      const response = await request(app)
        .post("/api/v1/auth/invite")
        .set("Authorization", `Bearer ${token}`)
        .set("X-Device-Fingerprint", "device-123")
        .send(validInvitePayload);

      expect(response.status).toBe(401);
      expect(response.body.error.code).toBe("AUTH-FAIL-006");
    });

    test("FAIL: Session binding lookup error fails closed", async () => {
      const token = generateMockJWT(validUserPayload);

      authSupabase.auth.getUser.mockResolvedValue({
        data: { user: { id: "auth-user-1" } },
        error: null,
      });

      adminSupabase.from.mockImplementation((table) => {
        if (table === "users") {
          return createQueryBuilder({
            maybeSingle: jest.fn().mockResolvedValue({ data: mockProfile, error: null }),
          });
        }
        if (table === "session_bindings") {
          return createQueryBuilder({
            maybeSingle: jest.fn().mockResolvedValue({
              data: null,
              error: { message: "session_bindings unavailable" },
            }),
          });
        }
        return createQueryBuilder();
      });

      const response = await request(app)
        .post("/api/v1/auth/invite")
        .set("Authorization", `Bearer ${token}`)
        .set("X-Device-Fingerprint", "device-123")
        .send(validInvitePayload);

      expect(response.status).toBe(500);
      expect(response.body.error.code).toBe("DB-READ-001");
    });

    test("FAIL: Profile lookup error fails closed with DB-READ-001", async () => {
      const token = generateMockJWT(validUserPayload);

      authSupabase.auth.getUser.mockResolvedValue({
        data: { user: { id: "auth-user-1" } },
        error: null,
      });

      adminSupabase.from.mockImplementation((table) => {
        if (table === "users") {
          return createQueryBuilder({
            maybeSingle: jest.fn().mockResolvedValue({
              data: null,
              error: { message: "users unavailable" },
            }),
          });
        }
        if (table === "session_bindings") {
          return createQueryBuilder({
            maybeSingle: jest.fn().mockResolvedValue({ data: null, error: null }),
          });
        }
        return createQueryBuilder();
      });

      const response = await request(app)
        .post("/api/v1/auth/invite")
        .set("Authorization", `Bearer ${token}`)
        .set("X-Device-Fingerprint", "device-123")
        .send(validInvitePayload);

      expect(response.status).toBe(500);
      expect(response.body.error.code).toBe("DB-READ-001");
    });

    test("FAIL: Missing device fingerprint with a bound session", async () => {
      const token = generateMockJWT(validUserPayload);

      authSupabase.auth.getUser.mockResolvedValue({
        data: { user: { id: "auth-user-1" } },
        error: null,
      });

      adminSupabase.from.mockImplementation((table) => {
        if (table === "users") {
          return createQueryBuilder({
            maybeSingle: jest.fn().mockResolvedValue({ data: mockProfile, error: null }),
          });
        }
        if (table === "session_bindings") {
          return createQueryBuilder({
            maybeSingle: jest.fn().mockResolvedValue({
              data: {
                session_id: "session-123",
                device_fingerprint_hash: "27bb7491278d5a3730469518b6264ddc70f665f98a0045c119f08c59bc0c07ff",
                binding_secret: "secret-123",
              },
              error: null,
            }),
          });
        }
        return createQueryBuilder();
      });

      const response = await request(app)
        .post("/api/v1/auth/invite")
        .set("Authorization", `Bearer ${token}`)
        .send(validInvitePayload);

      expect(response.status).toBe(401);
      expect(response.body.error.code).toBe("AUTH-FAIL-006");
    });

    test("PASS: media download after a bind sends the device fingerprint", async () => {
      const token = generateMockJWT(validUserPayload);

      authSupabase.auth.getUser.mockResolvedValue({
        data: { user: { id: "auth-user-1", email: "user@example.com" } },
        error: null,
      });

      adminSupabase.from.mockImplementation((table) => {
        if (table === "users") {
          return createQueryBuilder({
            maybeSingle: jest.fn().mockResolvedValue({ data: mockProfile, error: null }),
          });
        }
        if (table === "session_bindings") {
          return createQueryBuilder({
            maybeSingle: jest.fn().mockResolvedValue({
              data: {
                session_id: "session-123",
                device_fingerprint_hash: "27bb7491278d5a3730469518b6264ddc70f665f98a0045c119f08c59bc0c07ff",
                binding_secret: "secret-123",
              },
              error: null,
            }),
          });
        }
        return createQueryBuilder();
      });

      redirectToSignedDownloadController.mockImplementationOnce((_req, res) =>
        res.redirect(302, "https://r2.test.local/download/uploads/42/pic.jpg"));

      const response = await request(app)
        .get("/api/v1/media/file")
        .query({ filename: "uploads/42/pic.jpg" })
        .set("Authorization", `Bearer ${token}`)
        .set("X-Device-Fingerprint", "device-123");

      expect(response.status).toBe(302);
      expect(redirectToSignedDownloadController).toHaveBeenCalled();
    });

    test("FAIL: media download without the bound fingerprint is rejected", async () => {
      const token = generateMockJWT(validUserPayload);

      authSupabase.auth.getUser.mockResolvedValue({
        data: { user: { id: "auth-user-1", email: "user@example.com" } },
        error: null,
      });

      adminSupabase.from.mockImplementation((table) => {
        if (table === "users") {
          return createQueryBuilder({
            maybeSingle: jest.fn().mockResolvedValue({ data: mockProfile, error: null }),
          });
        }
        if (table === "session_bindings") {
          return createQueryBuilder({
            maybeSingle: jest.fn().mockResolvedValue({
              data: {
                session_id: "session-123",
                device_fingerprint_hash: "27bb7491278d5a3730469518b6264ddc70f665f98a0045c119f08c59bc0c07ff",
                binding_secret: "secret-123",
              },
              error: null,
            }),
          });
        }
        return createQueryBuilder();
      });

      const response = await request(app)
        .get("/api/v1/media/file")
        .query({ filename: "uploads/42/pic.jpg" })
        .set("Authorization", `Bearer ${token}`);

      expect(response.status).toBe(401);
      expect(response.body.error.code).toBe("AUTH-FAIL-006");
      expect(redirectToSignedDownloadController).not.toHaveBeenCalled();
    });

    describe("server-side session state", () => {
      const baseSession = {
        session_id: "session-123",
        device_fingerprint_hash:
          "27bb7491278d5a3730469518b6264ddc70f665f98a0045c119f08c59bc0c07ff",
        binding_secret: "secret-123",
      };

      const requestWithSession = (session, liveness = { data: true, error: null }) => {
        const token = generateMockJWT(validUserPayload);

        authSupabase.auth.getUser.mockResolvedValue({
          data: { user: { id: "auth-user-1" } },
          error: null,
        });
        adminSupabase.rpc.mockResolvedValue(liveness);

        adminSupabase.from.mockImplementation((table) => {
          if (table === "users") {
            return createQueryBuilder({
              maybeSingle: jest.fn().mockResolvedValue({ data: mockProfile, error: null }),
            });
          }
          if (table === "session_bindings") {
            return createQueryBuilder({
              maybeSingle: jest.fn().mockResolvedValue({ data: session, error: null }),
            });
          }
          return createQueryBuilder();
        });

        return () => {
          const timestamp = Date.now();
          const nonce = `session-nonce-${timestamp}-${Math.random()}`;
          const { signature } = signRequest({
            secret: session.binding_secret,
            method: "POST",
            path: "/api/v1/auth/invite",
            timestamp,
            nonce,
            payload: validInvitePayload,
          });

          return request(createApp())
            .post("/api/v1/auth/invite")
            .set("Authorization", `Bearer ${token}`)
            .set("X-Device-Fingerprint", "device-123")
            .set("x-request-timestamp", timestamp.toString())
            .set("x-request-nonce", nonce)
            .set("x-request-signature", signature)
            .send(validInvitePayload);
        };
      };

      test("PASS: a live session is accepted", async () => {
        const send = requestWithSession({
          ...baseSession,
        });

        expect((await send()).status).not.toBe(401);
      });

      test("FAIL: a session past not_after is rejected despite a valid JWT", async () => {
        const send = requestWithSession({ ...baseSession }, { data: false, error: null });

        const response = await send();
        expect(response.status).toBe(401);
        expect(response.body.error.code).toBe("AUTH-FAIL-001");
      });

      test("PASS: a liveness RPC outage does not lock users out", async () => {
        const send = requestWithSession(
          { ...baseSession },
          { data: null, error: { message: "database unavailable" } }
        );

        expect((await send()).status).not.toBe(401);
      });
    });
  });

  describe("Request Signing Middleware (requireSignedRequest)", () => {
    const validUserPayload = {
      sub: "auth-user-1",
      role: "authenticated",
      session_id: "session-123",
      iat: Math.floor(Date.now() / 1000) - 10,
      exp: Math.floor(Date.now() / 1000) + 300,
    };

    const mockProfile = {
      id: 42,
      auth_id: "auth-user-1",
      user_roles: [{ roles: { name: "user" } }],
    };

    const setupAuthSuccess = () => {
      authSupabase.auth.getUser.mockResolvedValue({
        data: { user: { id: "auth-user-1" } },
        error: null,
      });

      adminSupabase.from.mockImplementation((table) => {
        if (table === "users") {
          return createQueryBuilder({
            maybeSingle: jest.fn().mockResolvedValue({ data: mockProfile, error: null }),
          });
        }
        if (table === "session_bindings") {
          return createQueryBuilder({
            maybeSingle: jest.fn().mockResolvedValue({
              data: {
                session_id: "session-123",
                binding_secret: "secret-123",
              },
              error: null,
            }),
          });
        }
        if (table === "request_nonces") {
          return createQueryBuilder({
            insert: jest.fn().mockResolvedValue({ data: {}, error: null }),
          });
        }
        return createQueryBuilder();
      });
    };

    test("PASS: Correct HMAC signature and fresh nonce", async () => {
      setupAuthSuccess();
      const token = generateMockJWT(validUserPayload);
      const timestamp = Date.now();
      const nonce = "unique-nonce-1";
      const payload = { id: 1 };

      const { signature } = signRequest({
        secret: "secret-123",
        method: "POST",
        path: "/api/v1/media/delete",
        timestamp,
        nonce,
        payload,
      });

      const response = await request(app)
        .post("/api/v1/media/delete")
        .set("Authorization", `Bearer ${token}`)
        .set("x-request-timestamp", timestamp.toString())
        .set("x-request-nonce", nonce)
        .set("x-request-signature", signature)
        .send(payload);

      expect(response.status).toBe(200);
    });

    test("PASS: signature covers the raw body and handlers see sanitized values", async () => {
      setupAuthSuccess();
      const token = generateMockJWT(validUserPayload);
      const timestamp = Date.now();
      const nonce = "raw-body-nonce";
      const payload = {
        type: "image",
        filename: "uploads/42/photo.jpg",
        originalName: "  name  ",
        mimeType: "image/jpeg",
        size: 1024,
      };

      const { signature } = signRequest({
        secret: "secret-123",
        method: "POST",
        path: "/api/v1/media/complete",
        timestamp,
        nonce,
        payload: JSON.stringify(payload),
      });

      const response = await request(app)
        .post("/api/v1/media/complete")
        .set("Authorization", `Bearer ${token}`)
        .set("x-request-timestamp", timestamp.toString())
        .set("x-request-nonce", nonce)
        .set("x-request-signature", signature)
        .send(payload);

      expect(response.status).toBe(200);
      expect(completeUploadController.mock.calls[0][0].body.originalName).toBe("name");
    });

    test("FAIL: a body that differs from the signed bytes is rejected", async () => {
      setupAuthSuccess();
      const token = generateMockJWT(validUserPayload);
      const timestamp = Date.now();
      const nonce = "tampered-body-nonce";
      const signedPayload = {
        type: "image",
        filename: "uploads/42/photo.jpg",
        originalName: "  name  ",
        mimeType: "image/jpeg",
        size: 1024,
      };

      const { signature } = signRequest({
        secret: "secret-123",
        method: "POST",
        path: "/api/v1/media/complete",
        timestamp,
        nonce,
        payload: JSON.stringify(signedPayload),
      });

      const response = await request(app)
        .post("/api/v1/media/complete")
        .set("Authorization", `Bearer ${token}`)
        .set("x-request-timestamp", timestamp.toString())
        .set("x-request-nonce", nonce)
        .set("x-request-signature", signature)
        .send({ ...signedPayload, originalName: "  tampered  " });

      expect(response.status).toBe(401);
      expect(response.body.error.code).toBe("SEC-AUTH-002");
    });

    test.each([
      ["wrong-length", "invalid-signature"],
      ["non-hex", "z".repeat(64)],
      ["valid-length but wrong", "0".repeat(64)],
    ])("FAIL: %s signature is rejected", async (_case, signature) => {
      setupAuthSuccess();
      const token = generateMockJWT(validUserPayload);

      const response = await request(app)
        .post("/api/v1/media/delete")
        .set("Authorization", `Bearer ${token}`)
        .set("x-request-timestamp", Date.now().toString())
        .set("x-request-nonce", "nonce-1")
        .set("x-request-signature", signature)
        .send({ id: 1 });

      expect(response.status).toBe(401);
      expect(response.body.error.code).toBe("SEC-AUTH-002");
    });

    test("FAIL: Replay of an identical signed request is rejected", async () => {
      setupAuthSuccess();
      const token = generateMockJWT(validUserPayload);
      const timestamp = Date.now();
      const nonce = "reused-nonce";
      const payload = { id: 1 };

      const { signature } = signRequest({
        secret: "secret-123",
        method: "POST",
        path: "/api/v1/media/delete",
        timestamp,
        nonce,
        payload,
      });

      const send = () =>
        request(app)
          .post("/api/v1/media/delete")
          .set("Authorization", `Bearer ${token}`)
          .set("x-request-timestamp", timestamp.toString())
          .set("x-request-nonce", nonce)
          .set("x-request-signature", signature)
          .send(payload);

      expect((await send()).status).toBe(200);

      const replay = await send();

      expect(replay.status).toBe(429);
      expect(replay.body.error.code).toBe("SEC-BLOCK-001");
    });

    test(
      "FAIL: A replay is refused by the database when the in-process nonce cache misses",
      async () => {
        setupAuthSuccess();

        adminSupabase.from.mockImplementation((table) => {
          if (table === "request_nonces") {
            return {
              insert: jest.fn().mockResolvedValue({
                data: null,
                error: {
                  code: "23505",
                  message:
                    'duplicate key value violates unique constraint "request_nonces_pkey"',
                },
              }),
            };
          }
          if (table === "users") {
            return createQueryBuilder({ maybeSingle: jest.fn().mockResolvedValue({ data: mockProfile, error: null }) });
          }
          if (table === "session_bindings") {
            return createQueryBuilder({
              maybeSingle: jest.fn().mockResolvedValue({
                data: {
                  session_id: "session-123",
                  binding_secret: "secret-123",
                },
                error: null,
              }),
            });
          }
          return createQueryBuilder();
        });

        const token = generateMockJWT(validUserPayload);
        const timestamp = Date.now();
        const nonce = "db-duplicate-nonce";
        const payload = { id: 1 };

        const { signature } = signRequest({
          secret: "secret-123",
          method: "POST",
          path: "/api/v1/media/delete",
          timestamp,
          nonce,
          payload,
        });

        const response = await request(app)
          .post("/api/v1/media/delete")
          .set("Authorization", `Bearer ${token}`)
          .set("x-request-timestamp", timestamp.toString())
          .set("x-request-nonce", nonce)
          .set("x-request-signature", signature)
          .send(payload);

        expect(response.status).toBe(429);
      },
    );

    test("FAIL: POST /api/v1/users/wipe without a signature is rejected", async () => {
      setupAuthSuccess();
      const token = generateMockJWT(validUserPayload);

      const response = await request(app)
        .post("/api/v1/users/wipe")
        .set("Authorization", `Bearer ${token}`)
        .send({});

      expect(response.status).toBe(401);
      expect(response.body.error.code).toBe("SEC-AUTH-002");
    });

    test("PASS: signed POST /api/v1/users/wipe reaches the controller", async () => {
      setupAuthSuccess();
      const token = generateMockJWT(validUserPayload);
      const timestamp = Date.now();
      const nonce = "wipe-signed-nonce";
      const payload = {};

      const { signature } = signRequest({
        secret: "secret-123",
        method: "POST",
        path: "/api/v1/users/wipe",
        timestamp,
        nonce,
        payload,
      });

      const response = await request(app)
        .post("/api/v1/users/wipe")
        .set("Authorization", `Bearer ${token}`)
        .set("x-request-timestamp", timestamp.toString())
        .set("x-request-nonce", nonce)
        .set("x-request-signature", signature)
        .send(payload);

      expect(response.status).toBe(200);
    });

    test("PASS: the binding secret stored by trackSession verifies a signed request", async () => {
      const sessionBindingsQuery = createQueryBuilder({
        maybeSingle: jest.fn().mockResolvedValue({ data: null, error: null }),
        upsert: jest.fn().mockResolvedValue({ data: null, error: null }),
      });

      adminSupabase.from.mockImplementation((table) => {
        if (table === "session_bindings") return sessionBindingsQuery;
        throw new Error(`Unexpected table: ${table}`);
      });
      adminSupabase.rpc.mockResolvedValue({ data: 0, error: null });

      const session = await trackSession({
        userId: 42,
        authUserId: "auth-user-1",
        sessionId: "session-123",
        deviceFingerprint: "device-123",
        countryCode: "IT",
      });

      const [stored] = sessionBindingsQuery.upsert.mock.calls[0];
      expect(stored.session_id).toBe("session-123");
      expect(stored.binding_secret).toBe(session.bindingSecret);

      authSupabase.auth.getUser.mockResolvedValue({
        data: { user: { id: "auth-user-1" } },
        error: null,
      });
      adminSupabase.rpc.mockResolvedValue({ data: true, error: null });
      adminSupabase.from.mockImplementation((table) => {
        if (table === "users") {
          return createQueryBuilder({
            maybeSingle: jest.fn().mockResolvedValue({ data: mockProfile, error: null }),
          });
        }
        if (table === "session_bindings") {
          return createQueryBuilder({
            maybeSingle: jest.fn().mockResolvedValue({ data: stored, error: null }),
          });
        }
        if (table === "request_nonces") {
          return createQueryBuilder({
            insert: jest.fn().mockResolvedValue({ data: {}, error: null }),
          });
        }
        return createQueryBuilder();
      });

      const token = generateMockJWT(validUserPayload);
      const timestamp = Date.now();
      const nonce = "session-bind-secret-nonce";
      const payload = { email: "partner@example.com", partnershipCode: "ABC123" };
      const { signature } = signRequest({
        secret: stored.binding_secret,
        method: "POST",
        path: "/api/v1/auth/invite",
        timestamp,
        nonce,
        payload,
      });

      const response = await request(app)
        .post("/api/v1/auth/invite")
        .set("Authorization", `Bearer ${token}`)
        .set("X-Device-Fingerprint", "device-123")
        .set("x-request-timestamp", timestamp.toString())
        .set("x-request-nonce", nonce)
        .set("x-request-signature", signature)
        .send(payload);

      expect(response.status).toBe(200);
    });
  });

  describe("Authorization (Capabilities)", () => {
    test("FAIL: Missing capability 'can_media_upload'", async () => {
      authSupabase.auth.getUser.mockResolvedValue({
        data: { user: { id: "limited-user" } },
        error: null,
      });

      adminSupabase.from.mockImplementation((table) => {
        if (table === "users") {
          return createQueryBuilder({
            maybeSingle: jest.fn().mockResolvedValue({
              data: {
                id: 101,
                user_roles: [{ roles: { name: "guest" } }],
              },
              error: null,
            }),
          });
        }
        if (table === "session_bindings") {
          return createQueryBuilder({
            maybeSingle: jest.fn().mockResolvedValue({
              data: {
                session_id: "session-limited",
                binding_secret: "secret-limited",
              },
              error: null,
            }),
          });
        }
        return createQueryBuilder();
      });

      const token = generateMockJWT({ 
        sub: "limited-user", 
        role: "authenticated", 
        session_id: "session-limited",
        iat: Math.floor(Date.now()/1000), 
        exp: Math.floor(Date.now()/1000)+300 
      });

      const timestamp = Date.now();
      const nonce = "nonce-cap-1";
      const payload = { id: 1 };
      const { signature } = signRequest({
        secret: "secret-limited",
        method: "POST",
        path: "/api/v1/media/delete",
        timestamp,
        nonce,
        payload,
      });

      const response = await request(app)
        .post("/api/v1/media/delete")
        .set("Authorization", `Bearer ${token}`)
        .set("x-request-timestamp", timestamp.toString())
        .set("x-request-nonce", nonce)
        .set("x-request-signature", signature)
        .send(payload);

      expect(response.status).toBe(403);
      expect(response.body.error.code).toBe("AUTH-PERMISSION-001");
    });
  });
});
