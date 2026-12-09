jest.mock("../core/logger", () => ({
  logAppError: jest.fn().mockResolvedValue(undefined),
  logAccess: jest.fn().mockResolvedValue(undefined),
  logSecurity: jest.fn().mockResolvedValue(undefined),
  logAuthFailure: jest.fn().mockResolvedValue(undefined),
  sanitizePayload: jest.fn((payload) => payload),
  serializeError: jest.fn((error) => error?.message ?? String(error)),
}));

const { createIpUserRateLimit } = require("../utils/auth/rateLimitPresets");
const { resetRateLimitState } = require("../middleware/rateLimit");

function buildLimiter(options) {
  const middleware = createIpUserRateLimit(options);
  const next = jest.fn();

  return async ({ ip = "203.0.113.7", profileId } = {}) => {
    next.mockClear();
    const req = { ip, user: profileId == null ? undefined : { profileId } };
    const res = { set: jest.fn() };
    await middleware(req, res, next);
    return { blocked: next.mock.calls[0].length > 0, res };
  };
}

describe("createIpUserRateLimit", () => {
  beforeEach(() => {
    resetRateLimitState();
  });

  test("applies a custom window to the IP bucket", async () => {
    let now = 0;
    jest.spyOn(Date, "now").mockImplementation(() => now);

    const call = buildLimiter({
      name: "test.custom-ip",
      ipMax: 1,
      userMax: 1,
      windowMs: 5_000,
    });

    expect((await call()).blocked).toBe(false);
    expect((await call()).blocked).toBe(true);

    now = 5_001;
    expect((await call()).blocked).toBe(false);
  });

  test("applies a custom window to the user bucket", async () => {
    let now = 0;
    jest.spyOn(Date, "now").mockImplementation(() => now);

    const call = buildLimiter({
      name: "test.custom-user",
      ipMax: 1,
      userMax: 1,
      windowMs: 5_000,
    });

    expect((await call({ ip: undefined, profileId: 42 })).blocked).toBe(false);
    expect((await call({ ip: undefined, profileId: 42 })).blocked).toBe(true);

    now = 5_001;
    expect((await call({ ip: undefined, profileId: 42 })).blocked).toBe(false);
  });

  test("keeps the default 60-second window for both buckets when omitted", async () => {
    let now = 0;
    jest.spyOn(Date, "now").mockImplementation(() => now);

    const ipCall = buildLimiter({ name: "test.default-ip", ipMax: 1 });
    expect((await ipCall()).blocked).toBe(false);
    now = 59_999;
    expect((await ipCall()).blocked).toBe(true);
    now = 60_001;
    expect((await ipCall()).blocked).toBe(false);

    now = 100_000;
    const userCall = buildLimiter({
      name: "test.default-user",
      ipMax: 1,
      userMax: 1,
    });
    expect((await userCall({ ip: undefined, profileId: 7 })).blocked).toBe(false);
    now = 159_999;
    expect((await userCall({ ip: undefined, profileId: 7 })).blocked).toBe(true);
    now = 160_001;
    expect((await userCall({ ip: undefined, profileId: 7 })).blocked).toBe(false);
  });
});
