const mockGetSignedUrl = jest.fn(async (_client, command) => {
  return `https://r2.test.local/put/${command.input.Key}`;
});

jest.mock("@aws-sdk/client-s3", () => ({
  S3Client: jest.fn(() => ({ send: jest.fn() })),
  PutObjectCommand: jest.fn((input) => ({ input })),
  GetObjectCommand: jest.fn((input) => ({ input })),
  ListObjectsV2Command: jest.fn((input) => ({ input })),
  DeleteObjectCommand: jest.fn((input) => ({ input })),
  DeleteObjectsCommand: jest.fn((input) => ({ input })),
}));

jest.mock("@aws-sdk/s3-request-presigner", () => ({
  getSignedUrl: mockGetSignedUrl,
}));

jest.mock("../all_imports", () => {
  const { AppError } = require("../core/errors/AppError");
  return {
    AppError,
    env: {
      r2AccessKeyId: "test-key",
      r2SecretAccessKey: "test-secret",
      r2Endpoint: "https://r2.test.local",
      r2BucketName: "justus-test",
      maxUploadBytes: 15 * 1024 * 1024,
      mediaUploadUrlExpiresSeconds: 300,
      mediaDownloadUrlExpiresSeconds: 300,
    },
  };
});

const { createUploadUrl } = require("../features/media/r2.service");

describe("r2.service createUploadUrl", () => {
  beforeEach(() => {
    mockGetSignedUrl.mockClear();
  });

  test.each([
    ["image", "photo.jpg", "image/jpeg", ".jpg"],
    ["image", "photo.jpeg", "image/jpeg", ".jpeg"],
    ["image", "photo.png", "image/png", ".png"],
    ["image", "photo.webp", "image/webp", ".webp"],
    ["image", "photo.gif", "image/gif", ".gif"],
    ["image", "thumb.jpg", "image/jpeg", ".jpg"],
    ["video", "clip.mp4", "video/mp4", ".mp4"],
    ["video", "clip.mov", "video/quicktime", ".mov"],
    ["video", "clip.avi", "video/x-msvideo", ".avi"],
    ["audio", "voice.mp3", "audio/mpeg", ".mp3"],
    ["audio", "voice.m4a", "audio/mp4", ".m4a"],
    ["audio", "voice.aac", "audio/aac", ".aac"],
    ["audio", "voice.flac", "audio/flac", ".flac"],
    ["audio", "voice.ogg", "audio/ogg", ".ogg"],
    ["audio", "voice.wav", "audio/wav", ".wav"],
    ["file", "notes.pdf", "application/pdf", ".pdf"],
  ])(
    "stores %s Drive uploads under uploads/{partnershipId}/",
    async (type, filename, mimeType, ext) => {
      const result = await createUploadUrl({
        userId: 42,
        partnershipId: 5,
        type,
        filename,
        mimeType,
        size: 1024,
      });

      expect(result.key).toMatch(new RegExp(`^uploads/5/\\d+-[0-9a-f-]+-.*\\${ext}$`));
      expect(result.uploadUrl).toBe(`https://r2.test.local/put/${result.key}`);
      expect(result.expiresIn).toBe(300);
    }
  );

  test("stores profile uploads under profile/{userId}/", async () => {
    const result = await createUploadUrl({
      userId: 42,
      partnershipId: null,
      type: "image",
      filename: "avatar.png",
      mimeType: "image/png",
      size: 2048,
      folder: "profile",
    });

    expect(result.key).toMatch(/^profile\/42\/\d+-[0-9a-f-]+-avatar\.png$/);
  });

  test("rejects Drive uploads without a partnershipId", async () => {
    await expect(
      createUploadUrl({
        userId: 42,
        partnershipId: null,
        type: "image",
        filename: "photo.jpg",
        mimeType: "image/jpeg",
        size: 1024,
      })
    ).rejects.toMatchObject({ code: "API-VALIDATION-007" });
    expect(mockGetSignedUrl).not.toHaveBeenCalled();
  });

  test("enforces MIME type and size validation", async () => {
    await expect(
      createUploadUrl({
        userId: 42,
        partnershipId: 5,
        type: "image",
        filename: "bad.exe",
        mimeType: "application/x-msdownload",
        size: 1024,
      })
    ).rejects.toMatchObject({ code: "API-VALIDATION-001" });

    await expect(
      createUploadUrl({
        userId: 42,
        partnershipId: 5,
        type: "image",
        filename: "huge.jpg",
        mimeType: "image/jpeg",
        size: 16 * 1024 * 1024,
      })
    ).rejects.toMatchObject({ code: "API-VALIDATION-001" });
  });

  test.each([
    ["image", "photo.pdf", "image/jpeg", "declared image MIME on a .pdf"],
    ["video", "clip.jpg", "video/mp4", "declared video MIME on a .jpg"],
    ["file", "notes.jpg", "application/pdf", "declared PDF MIME on a .jpg"],
    ["image", "photo.html", "image/jpeg", "unsupported extension"],
    ["image", "photo", "image/jpeg", "missing extension"],
    ["file", "notes.pdf", "application/octet-stream", "generic octet-stream"],
  ])(
    "rejects %s/%s/%s (%s) before signing",
    async (type, filename, mimeType) => {
      mockGetSignedUrl.mockClear();

      await expect(
        createUploadUrl({
          userId: 42,
          partnershipId: 5,
          type,
          filename,
          mimeType,
          size: 1024,
        })
      ).rejects.toMatchObject({ code: "API-VALIDATION-001" });

      expect(mockGetSignedUrl).not.toHaveBeenCalled();
    }
  );

  test("accepts an uppercase extension with its canonical MIME", async () => {
    const result = await createUploadUrl({
      userId: 42,
      partnershipId: 5,
      type: "image",
      filename: "PHOTO.JPG",
      mimeType: "image/jpeg",
      size: 1024,
    });

    expect(result.key).toMatch(/^uploads\/5\/\d+-[0-9a-f-]+-PHOTO-JPG\.jpg$/);
  });

  test.each(["video", "audio", "file"])(
    "rejects %s uploads in the profile folder",
    async (type) => {
      mockGetSignedUrl.mockClear();

      await expect(
        createUploadUrl({
          userId: 42,
          partnershipId: null,
          type,
          filename: type === "video" ? "clip.mp4" : "notes.pdf",
          mimeType: type === "video" ? "video/mp4" : "application/pdf",
          size: 1024,
          folder: "profile",
        })
      ).rejects.toMatchObject({ code: "API-VALIDATION-001" });

      expect(mockGetSignedUrl).not.toHaveBeenCalled();
    }
  );
});
