jest.mock("fs", () => ({
  promises: { readFile: jest.fn() },
}));

jest.mock("../all_imports", () => ({
  AppError: require("../core/errors/AppError").AppError,
  env: { dataDir: "/tmp/justus-version-test" },
}));

const { getLatestAppVersion } = require("../services/versionService");

const SHA256 = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

function metadata(overrides = {}) {
  return {
    version: "1.0.1",
    build: 2,
    min_build: 1,
    force_update: false,
    apk_url: "https://github.com/Fezze07/JustUS/releases/download/v1.0.1/justus.apk",
    changelog: "Fixed crash",
    sha256: SHA256,
    ...overrides,
  };
}

function mockMetadata(value) {
  require("fs").promises.readFile.mockResolvedValue(JSON.stringify(value));
}

describe("getLatestAppVersion", () => {
  afterEach(() => {
    jest.clearAllMocks();
  });

  test("returns the metadata including sha256", async () => {
    mockMetadata(metadata());

    await expect(getLatestAppVersion()).resolves.toEqual(metadata());
  });

  test.each([
    ["missing", (() => {
      const legacy = metadata();
      delete legacy.sha256;
      return legacy;
    })()],
    ["uppercase", metadata({ sha256: "A".repeat(64) })],
    ["too short", metadata({ sha256: "a".repeat(63) })],
    ["too long", metadata({ sha256: "a".repeat(65) })],
    ["non-hex", metadata({ sha256: "g".repeat(64) })],
    ["non-string", metadata({ sha256: 123 })],
    ["empty", metadata({ sha256: "" })],
  ])("rejects %s sha256", async (_name, payload) => {
    mockMetadata(payload);

    await expect(getLatestAppVersion()).rejects.toMatchObject({
      code: "DB-NOT_FOUND-001",
      status: 404,
      message: "Checksum versione app non valido",
    });
  });
});
