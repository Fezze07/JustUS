const request = require("supertest");
const { createQueryBuilder } = require("./support/mockSupabase");

jest.mock("../core/logger", () => ({
  logAppError: jest.fn().mockResolvedValue(undefined),
  logAccess: jest.fn().mockResolvedValue(undefined),
  logError: jest.fn().mockResolvedValue(undefined),
  logInfo: jest.fn().mockResolvedValue(undefined),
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

jest.mock("../middleware/authMiddleware", () =>
  jest.fn((req, _res, next) => {
    req.user = {
      id: "auth-user-1",
      profileId: 42,
      publicEmail: "user@example.com",
      capabilities: ["can_media_upload"],
      role: "user",
    };
    next();
  })
);

jest.mock("../middleware/requireSignedRequest", () =>
  jest.fn(() => (_req, _res, next) => next())
);

jest.mock("../features/media/r2.service", () => ({
  isConfigured: jest.fn(() => true),
  createUploadUrl: jest.fn(async ({ userId, filename }) => ({
    uploadUrl: `https://r2.test.local/upload/${userId}/${filename}`,
    key: `uploads/${userId}/test-${filename}`,
    expiresIn: 300,
  })),
  createDownloadUrl: jest.fn(async (filename) => `https://r2.test.local/download/${filename}`),
  deleteObject: jest.fn(async () => undefined),
  deleteObjectsByPrefix: jest.fn(async () => 0),
}));

jest.mock("../utils/misc/partnershipUtils", () => ({
  getPartnerId: jest.fn(async () => 77),
  getPartnershipId: jest.fn(async () => 5),
  isPartnershipMember: jest.fn(async () => true),
}));

jest.mock("../features/notifications/notificationWorker", () => ({
  triggerNotificationWorker: jest.fn(),
}));

const {
  adminSupabase,
  AppError,
  authenticateToken,
  deleteObject,
  logInfo,
  resetRateLimitState,
} = require("../all_imports");
const { createUploadUrl } = require("../features/media/r2.service");
const {
  getPartnerId,
  getPartnershipId,
  isPartnershipMember,
} = require("../utils/misc/partnershipUtils");
const { triggerNotificationWorker } = require("../features/notifications/notificationWorker");
const { createApp } = require("../app");

describe("media routes", () => {
  beforeEach(() => {
    adminSupabase.from.mockReset();
    adminSupabase.rpc.mockReset();
    createUploadUrl.mockClear();
    deleteObject.mockClear();
    triggerNotificationWorker.mockClear();
    getPartnerId.mockReset();
    getPartnerId.mockResolvedValue(77);
    getPartnershipId.mockReset();
    getPartnershipId.mockResolvedValue(5);
    isPartnershipMember.mockReset();
    isPartnershipMember.mockResolvedValue(true);
    // mediaRateLimit is createIpUserRateLimit({ ipMax: 60, userMax: 40 }) and its
    // buckets are module-level, so without this reset each test starts where the
    // previous one stopped and a later assertion fails with an unrelated 429.
    resetRateLimitState();
  });

  // GET /api/v1/media/file is the endpoint the Flutter client uses to view
  // media (ApiService -> ApiRoutes.mediaFile). It had no coverage at all, so a
  // regression in the redirect-to-signed-download path would only have been
  // caught in production.
  describe("GET /file (signed download redirect)", () => {
    const driveItemRow = (overrides = {}) => ({
      id: 5,
      partnership_id: 5,
      ...overrides,
    });

    const mockMediaTables = ({
      driveByName = null,
      driveByThumbnail = null,
      profileOwner = null,
    } = {}) => {
      const driveNameQuery = createQueryBuilder({
        maybeSingle: jest.fn().mockResolvedValue({ data: driveByName, error: null }),
      });
      const driveThumbnailQuery = createQueryBuilder({
        maybeSingle: jest.fn().mockResolvedValue({ data: driveByThumbnail, error: null }),
      });
      const profileQuery = createQueryBuilder({
        maybeSingle: jest.fn().mockResolvedValue({
          data: profileOwner == null ? null : { user_id: profileOwner },
          error: null,
        }),
      });
      let driveCalls = 0;

      adminSupabase.from.mockImplementation((table) => {
        if (table === "drive_items") {
          driveCalls += 1;
          return driveCalls === 1 ? driveNameQuery : driveThumbnailQuery;
        }
        if (table === "user_profiles") return profileQuery;
        return createQueryBuilder();
      });

      return { driveNameQuery, driveThumbnailQuery, profileQuery };
    };

    test("redirects a partnered drive item to its signed R2 download URL", async () => {
      const { driveNameQuery, profileQuery } = mockMediaTables({ driveByName: driveItemRow() });

      const response = await request(createApp())
        .get("/api/v1/media/file")
        .query({ filename: "uploads/5/memory.jpg" });

      expect(response.status).toBe(302);
      expect(response.headers.location).toBe(
        "https://r2.test.local/download/uploads/5/memory.jpg",
      );
      expect(driveNameQuery.select).toHaveBeenCalledWith("partnership_id");
      expect(driveNameQuery.eq).toHaveBeenCalledWith("name", "uploads/5/memory.jpg");
      expect(isPartnershipMember).toHaveBeenCalledWith(5, 42);
      expect(profileQuery.eq).not.toHaveBeenCalled();
    });

    test("redirects a generated thumbnail found in metadata.thumbnail", async () => {
      const { driveNameQuery, driveThumbnailQuery } = mockMediaTables({
        driveByThumbnail: driveItemRow(),
      });

      const response = await request(createApp())
        .get("/api/v1/media/file")
        .query({ filename: "uploads/5/memory_thumb.jpg" });

      expect(response.status).toBe(302);
      expect(response.headers.location).toBe(
        "https://r2.test.local/download/uploads/5/memory_thumb.jpg",
      );
      expect(driveNameQuery.eq).toHaveBeenCalledWith("name", "uploads/5/memory_thumb.jpg");
      expect(driveThumbnailQuery.eq).toHaveBeenCalledWith(
        "metadata->>thumbnail",
        "uploads/5/memory_thumb.jpg",
      );
    });

    test("allows the other accepted partner to download shared Drive items and thumbnails", async () => {
      mockMediaTables({ driveByName: driveItemRow() });
      authenticateToken.mockImplementationOnce((req, _res, next) => {
        req.user = {
          id: "auth-user-2",
          profileId: 77,
          publicEmail: "partner@example.com",
          capabilities: ["can_media_upload"],
          role: "user",
        };
        next();
      });

      const response = await request(createApp())
        .get("/api/v1/media/file")
        .query({ filename: "uploads/5/memory.jpg" });

      expect(response.status).toBe(302);
      expect(response.headers.location).toBe(
        "https://r2.test.local/download/uploads/5/memory.jpg",
      );
      expect(isPartnershipMember).toHaveBeenCalledWith(5, 77);

      mockMediaTables({ driveByThumbnail: driveItemRow() });
      authenticateToken.mockImplementationOnce((req, _res, next) => {
        req.user = {
          id: "auth-user-2",
          profileId: 77,
          publicEmail: "partner@example.com",
          capabilities: ["can_media_upload"],
          role: "user",
        };
        next();
      });

      const thumbResponse = await request(createApp())
        .get("/api/v1/media/file")
        .query({ filename: "uploads/5/memory_thumb.jpg" });

      expect(thumbResponse.status).toBe(302);
      expect(thumbResponse.headers.location).toBe(
        "https://r2.test.local/download/uploads/5/memory_thumb.jpg",
      );
      expect(isPartnershipMember).toHaveBeenCalledWith(5, 77);
    });

    test("denies a legacy user-scoped Drive key when it mismatches the partnership_id", async () => {
      mockMediaTables({ driveByName: driveItemRow({ partnership_id: 5 }) });

      const response = await request(createApp())
        .get("/api/v1/media/file")
        .query({ filename: "uploads/42/memory.jpg" });

      expect(response.status).toBe(403);
      expect(response.body.error.code).toBe("AUTH-FAIL-004");
      expect(isPartnershipMember).not.toHaveBeenCalled();
    });

    test("redirects an owner's profile picture", async () => {
      const { driveNameQuery } = mockMediaTables({ profileOwner: 42 });

      const response = await request(createApp())
        .get("/api/v1/media/file")
        .query({ filename: "profile/42/avatar.jpg" });

      expect(response.status).toBe(302);
      expect(response.headers.location).toBe(
        "https://r2.test.local/download/profile/42/avatar.jpg",
      );
      expect(driveNameQuery.eq).not.toHaveBeenCalled();
    });

    test("redirects an accepted partner's profile picture", async () => {
      mockMediaTables({ profileOwner: 77 });

      const response = await request(createApp())
        .get("/api/v1/media/file")
        .query({ filename: "profile/77/avatar.jpg" });

      expect(response.status).toBe(302);
      expect(response.headers.location).toBe(
        "https://r2.test.local/download/profile/77/avatar.jpg",
      );
      expect(getPartnerId).toHaveBeenCalledWith(42);
    });

    test("denies a profile picture belonging to an unrelated user", async () => {
      mockMediaTables({ profileOwner: 99 });

      const response = await request(createApp())
        .get("/api/v1/media/file")
        .query({ filename: "profile/99/avatar.jpg" });

      expect(response.status).toBe(403);
      expect(response.body.error.code).toBe("AUTH-FAIL-004");
    });

    test("denies a download for a caller outside the item partnership", async () => {
      // The auth mock always returns profileId 42; the row's partnership has
      // other members, so the membership check must refuse it.
      mockMediaTables({ driveByName: driveItemRow({ partnership_id: 6 }) });
      isPartnershipMember.mockResolvedValueOnce(false);

      const response = await request(createApp())
        .get("/api/v1/media/file")
        .query({ filename: "uploads/6/secret.jpg" });

      expect(response.status).toBe(403);
      expect(response.body.success).toBe(false);
      expect(response.body.error.code).toBe("AUTH-FAIL-004");
      expect(isPartnershipMember).toHaveBeenCalledWith(6, 42);
    });

    test("rejects a drive row that points at another partnership's key", async () => {
      mockMediaTables({ driveByName: driveItemRow() });

      const response = await request(createApp())
        .get("/api/v1/media/file")
        .query({ filename: "uploads/99/foreign.jpg" });

      expect(response.status).toBe(403);
      expect(response.body.error.code).toBe("AUTH-FAIL-004");
      expect(isPartnershipMember).not.toHaveBeenCalled();
    });

    test("rejects a key outside the allowed storage roots", async () => {
      mockMediaTables();

      const response = await request(createApp())
        .get("/api/v1/media/file")
        .query({ filename: "custom/42/file.jpg" });

      expect(response.status).toBe(403);
      expect(response.body.error.code).toBe("AUTH-FAIL-004");
    });

    test("rejects a legacy users/ storage key", async () => {
      const response = await request(createApp())
        .get("/api/v1/media/file")
        .query({ filename: "users/42/legacy.jpg" });

      expect(response.status).toBe(403);
      expect(response.body.error.code).toBe("AUTH-FAIL-004");
    });

    test("rejects nested paths inside uploads/", async () => {
      const response = await request(createApp())
        .get("/api/v1/media/file")
        .query({ filename: "uploads/5/nested/file.jpg" });

      expect(response.status).toBe(403);
      expect(response.body.error.code).toBe("AUTH-FAIL-004");
    });

    test("returns 404 when a Drive key is not in drive_items", async () => {
      const { driveNameQuery, driveThumbnailQuery, profileQuery } = mockMediaTables();

      const response = await request(createApp())
        .get("/api/v1/media/file")
        .query({ filename: "uploads/5/ghost.jpg" });

      expect(response.status).toBe(404);
      expect(response.body.error.code).toBe("DB-NOT_FOUND-001");
      expect(driveNameQuery.eq).toHaveBeenCalledWith("name", "uploads/5/ghost.jpg");
      expect(driveThumbnailQuery.eq).toHaveBeenCalledWith(
        "metadata->>thumbnail",
        "uploads/5/ghost.jpg",
      );
      expect(profileQuery.eq).not.toHaveBeenCalled();
    });

    test("returns 404 when a profile key is not in user_profiles", async () => {
      const { driveNameQuery, profileQuery } = mockMediaTables();

      const response = await request(createApp())
        .get("/api/v1/media/file")
        .query({ filename: "profile/42/ghost.jpg" });

      expect(response.status).toBe(404);
      expect(response.body.error.code).toBe("DB-NOT_FOUND-001");
      expect(profileQuery.eq).toHaveBeenCalledWith(
        "profile_pic_url",
        "profile/42/ghost.jpg",
      );
      expect(driveNameQuery.eq).not.toHaveBeenCalled();
    });

    test("rejects a download request with no filename", async () => {
      const response = await request(createApp()).get("/api/v1/media/file");

      expect(response.status).toBe(400);
      expect(response.body.success).toBe(false);
      expect(response.body.error.code).toBe("API-VALIDATION-001");
    });
  });

  describe("POST /upload-urls (batch presigning)", () => {
    const descriptor = (overrides = {}) => ({
      id: "original",
      type: "image",
      filename: "memory.jpg",
      mimeType: "image/jpeg",
      size: 4096,
      ...overrides,
    });

    test("returns one result per descriptor matched by id", async () => {
      const response = await request(createApp())
        .post("/api/v1/media/upload-urls")
        .send({
          uploads: [
            descriptor({ id: "original" }),
            descriptor({ id: "thumb", filename: "thumb.jpg", size: 1024 }),
          ],
        });

      expect(response.status).toBe(200);
      expect(response.body.success).toBe(true);
      expect(response.body.results).toHaveLength(2);
      expect(response.body.results.map((result) => result.id)).toEqual([
        "original",
        "thumb",
      ]);
      expect(response.body.results.every((result) => result.success)).toBe(true);
      expect(response.body.results[0].uploadUrl).toContain("memory.jpg");
      expect(response.body.results[1].filename).toContain("thumb.jpg");
    });

    test("accepts a single descriptor and the profile folder", async () => {
      const response = await request(createApp())
        .post("/api/v1/media/upload-urls")
        .send({
          folder: "profile",
          uploads: [descriptor({ id: "avatar", filename: "avatar.jpg" })],
        });

      expect(response.status).toBe(200);
      expect(response.body.results).toHaveLength(1);
      expect(response.body.results[0]).toMatchObject({
        id: "avatar",
        success: true,
      });
      expect(createUploadUrl).toHaveBeenCalledWith(
        expect.objectContaining({ folder: "profile" })
      );
    });

    test("rejects non-image and unsupported-MIME profile descriptors", async () => {
      const nonImage = await request(createApp())
        .post("/api/v1/media/upload-urls")
        .send({
          folder: "profile",
          uploads: [
            descriptor({
              type: "video",
              filename: "clip.mp4",
              mimeType: "video/mp4",
            }),
          ],
        });

      expect(nonImage.status).toBe(400);
      expect(nonImage.body.error.code).toBe("API-VALIDATION-001");

      const badMime = await request(createApp())
        .post("/api/v1/media/upload-urls")
        .send({
          folder: "profile",
          uploads: [descriptor({ filename: "avatar.svg", mimeType: "image/svg+xml" })],
        });

      expect(badMime.status).toBe(400);
      expect(badMime.body.error.code).toBe("API-VALIDATION-001");
    });

    test("rejects MIME declarations that disagree with the filename extension", async () => {
      const mismatch = await request(createApp())
        .post("/api/v1/media/upload-urls")
        .send({
          uploads: [
            descriptor({ filename: "memory.pdf", mimeType: "image/jpeg" }),
          ],
        });

      expect(mismatch.status).toBe(400);
      expect(mismatch.body.error.code).toBe("API-VALIDATION-001");

      const unsupported = await request(createApp())
        .post("/api/v1/media/upload-urls")
        .send({ uploads: [descriptor({ filename: "memory.html" })] });

      expect(unsupported.status).toBe(400);
      expect(unsupported.body.error.code).toBe("API-VALIDATION-001");

      const pdf = await request(createApp())
        .post("/api/v1/media/upload-urls")
        .send({
          uploads: [
            descriptor({
              type: "file",
              filename: "notes.pdf",
              mimeType: "application/octet-stream",
            }),
          ],
        });

      expect(pdf.status).toBe(400);
      expect(pdf.body.error.code).toBe("API-VALIDATION-001");
      expect(createUploadUrl).not.toHaveBeenCalled();
    });

    test("returns partial results when one descriptor fails", async () => {
      createUploadUrl
        .mockResolvedValueOnce({
          uploadUrl: "https://r2.test.local/upload/42/original.jpg",
          key: "uploads/5/test-original.jpg",
          expiresIn: 300,
        })
        .mockRejectedValueOnce(
          new AppError({
            errorKey: "API_VALIDATION_001",
            message: "thumbnail rejected",
          })
        );

      const response = await request(createApp())
        .post("/api/v1/media/upload-urls")
        .send({
          uploads: [
            descriptor({ id: "original" }),
            descriptor({ id: "thumb", filename: "thumb.jpg", size: 1024 }),
          ],
        });

      expect(response.status).toBe(200);
      expect(response.body.results[0]).toMatchObject({
        id: "original",
        success: true,
      });
      expect(response.body.results[1]).toMatchObject({
        id: "thumb",
        success: false,
        error: { code: "API-VALIDATION-001" },
      });
    });

    test("enforces large-upload capability per descriptor", async () => {
      const response = await request(createApp())
        .post("/api/v1/media/upload-urls")
        .send({
          uploads: [
            descriptor({ id: "small" }),
            descriptor({ id: "large", size: 6 * 1024 * 1024 }),
          ],
        });

      expect(response.status).toBe(200);
      expect(response.body.results[0]).toMatchObject({ id: "small", success: true });
      expect(response.body.results[1]).toMatchObject({
        id: "large",
        success: false,
        error: { code: "AUTH-PERMISSION-001" },
      });
    });

    test("rejects invalid, duplicate or out-of-range descriptors", async () => {
      const invalid = await request(createApp())
        .post("/api/v1/media/upload-urls")
        .send({ uploads: [descriptor({ id: "" })] });
      expect(invalid.status).toBe(400);
      expect(invalid.body.error.code).toBe("API-VALIDATION-001");

      const duplicate = await request(createApp())
        .post("/api/v1/media/upload-urls")
        .send({ uploads: [descriptor(), descriptor()] });
      expect(duplicate.status).toBe(400);
      expect(duplicate.body.error.code).toBe("API-VALIDATION-001");

      const empty = await request(createApp())
        .post("/api/v1/media/upload-urls")
        .send({ uploads: [] });
      expect(empty.status).toBe(400);
      expect(empty.body.error.code).toBe("API-VALIDATION-001");

      const badFolder = await request(createApp())
        .post("/api/v1/media/upload-urls")
        .send({ folder: "custom", uploads: [descriptor()] });
      expect(badFolder.status).toBe(400);
      expect(badFolder.body.error.code).toBe("API-VALIDATION-001");
    });
  });

  test("rejects upload completion when the storage key does not belong to the partnership", async () => {
    const app = createApp();
    const response = await request(app)
      .post("/api/v1/media/complete")
      .send({
        kind: "drive",
        type: "image",
        filename: "uploads/999/foreign-file.jpg",
        originalName: "foreign-file.jpg",
        mimeType: "image/jpeg",
        size: 2048,
      });

    expect(response.status).toBe(403);
    expect(response.body.success).toBe(false);
    expect(response.body.error.code).toBe("AUTH-FAIL-004");
  });

  test("rejects upload completion when a user-scoped key is used for a Drive upload", async () => {
    const response = await request(createApp())
      .post("/api/v1/media/complete")
      .send({
        kind: "drive",
        type: "image",
        filename: "uploads/42/user-scoped.jpg",
        originalName: "user-scoped.jpg",
        mimeType: "image/jpeg",
        size: 2048,
      });

    expect(response.status).toBe(403);
    expect(response.body.error.code).toBe("AUTH-FAIL-004");
    expect(adminSupabase.from).not.toHaveBeenCalled();
  });

  test("rejects upload completion when key root mismatches upload kind", async () => {
    const driveWithProfileKey = await request(createApp())
      .post("/api/v1/media/complete")
      .send({
        kind: "drive",
        type: "image",
        filename: "profile/42/avatar.jpg",
        originalName: "avatar.jpg",
        mimeType: "image/jpeg",
        size: 2048,
      });

    expect(driveWithProfileKey.status).toBe(403);
    expect(driveWithProfileKey.body.error.code).toBe("AUTH-FAIL-004");

    const profileWithUploadsKey = await request(createApp())
      .post("/api/v1/media/complete")
      .send({
        kind: "profile",
        type: "image",
        filename: "uploads/42/photo.jpg",
        originalName: "photo.jpg",
        mimeType: "image/jpeg",
        size: 2048,
      });

    expect(profileWithUploadsKey.status).toBe(403);
    expect(profileWithUploadsKey.body.error.code).toBe("AUTH-FAIL-004");
    expect(adminSupabase.from).not.toHaveBeenCalled();
  });

  test("rejects upload completion when the thumbnail key does not belong to the partnership", async () => {
    const app = createApp();
    const response = await request(app)
      .post("/api/v1/media/complete")
      .send({
        kind: "drive",
        type: "image",
        filename: "uploads/5/test-memory.jpg",
        originalName: "memory.jpg",
        mimeType: "image/jpeg",
        size: 2048,
        metadata: { thumbnail: "uploads/999/foreign-thumb.jpg" },
      });

    expect(response.status).toBe(403);
    expect(response.body.success).toBe(false);
    expect(response.body.error.code).toBe("AUTH-FAIL-004");
    expect(adminSupabase.from).not.toHaveBeenCalled();
  });

  test("completes drive upload atomically via RPC and wakes notification worker", async () => {
    adminSupabase.rpc.mockResolvedValueOnce({
      data: {
        item: {
          id: 10,
          name: "uploads/5/test-memory.jpg",
          partnership_id: 5,
        },
        notification_enqueued: true,
        notification_job_id: 101,
      },
      error: null,
    });

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/media/complete")
      .send({
        kind: "drive",
        type: "image",
        filename: "uploads/5/test-memory.jpg",
        originalName: "memory.jpg",
        mimeType: "image/jpeg",
        size: 4096,
        uploadId: "upload-abc",
        metadata: { thumbnail: "uploads/5/test-thumb.jpg" },
      });

    expect(response.status).toBe(200);
    expect(response.body.success).toBe(true);
    expect(response.body.item.id).toBe(10);
    expect(response.body.notification_enqueued).toBe(true);
    expect(getPartnershipId).toHaveBeenCalledWith(42);
    expect(adminSupabase.rpc).toHaveBeenCalledWith("media_complete_drive_upload", {
      p_actor_id: 42,
      p_partnership_id: 5,
      p_type: "image",
      p_name: "uploads/5/test-memory.jpg",
      p_original_name: "memory.jpg",
      p_mime_type: "image/jpeg",
      p_size: 4096,
      p_metadata: {
        thumbnail: "uploads/5/test-thumb.jpg",
        uploadId: "upload-abc",
        source: "backend-signed-url",
      },
    });
    expect(logInfo).toHaveBeenCalledWith(
      "media.drive_complete",
      expect.objectContaining({
        upload_id: "upload-abc",
        item_id: 10,
        notification_enqueued: true,
        notification_job_id: 101,
      })
    );
    expect(triggerNotificationWorker).toHaveBeenCalledTimes(1);
  });

  test("a retried completion deduplicates via the RPC and does not wake worker twice", async () => {
    adminSupabase.rpc
      .mockResolvedValueOnce({
        data: {
          item: { id: 10, name: "uploads/5/test-memory.jpg" },
          notification_enqueued: true,
          notification_job_id: 101,
        },
        error: null,
      })
      .mockResolvedValueOnce({
        data: {
          item: { id: 10, name: "uploads/5/test-memory.jpg" },
          notification_enqueued: false,
          notification_job_id: null,
        },
        error: null,
      });

    const app = createApp();
    const payload = {
      kind: "drive",
      type: "image",
      filename: "uploads/5/test-memory.jpg",
      originalName: "memory.jpg",
      mimeType: "image/jpeg",
      size: 4096,
    };

    const first = await request(app).post("/api/v1/media/complete").send(payload);
    const retry = await request(app).post("/api/v1/media/complete").send(payload);

    expect(first.status).toBe(200);
    expect(retry.status).toBe(200);
    expect(adminSupabase.rpc).toHaveBeenCalledTimes(2);
    expect(triggerNotificationWorker).toHaveBeenCalledTimes(1);
  });

  test("returns DB-WRITE-001 and skips worker wakeup when atomic completion RPC fails", async () => {
    adminSupabase.rpc.mockResolvedValueOnce({
      data: null,
      error: { message: "simulated outbox insert failure" },
    });

    const response = await request(createApp())
      .post("/api/v1/media/complete")
      .send({
        kind: "drive",
        type: "image",
        filename: "uploads/5/test-memory.jpg",
        originalName: "memory.jpg",
        mimeType: "image/jpeg",
        size: 4096,
      });

    expect(response.status).toBe(500);
    expect(response.body.error.code).toBe("DB-WRITE-001");
    expect(triggerNotificationWorker).not.toHaveBeenCalled();
  });

  test("maps AUTH-FAIL-004 raised by atomic completion RPC without waking worker", async () => {
    adminSupabase.rpc.mockResolvedValueOnce({
      data: null,
      error: { message: "AUTH-FAIL-004: Partnership membership required" },
    });

    const response = await request(createApp())
      .post("/api/v1/media/complete")
      .send({
        kind: "drive",
        type: "image",
        filename: "uploads/5/test-memory.jpg",
        originalName: "memory.jpg",
        mimeType: "image/jpeg",
        size: 4096,
      });

    expect(response.status).toBe(403);
    expect(response.body.error.code).toBe("AUTH-FAIL-004");
    expect(triggerNotificationWorker).not.toHaveBeenCalled();
  });

  test("rejects non-image and unsupported-MIME profile completions", async () => {
    const nonImage = await request(createApp())
      .post("/api/v1/media/complete")
      .send({
        kind: "profile",
        type: "video",
        filename: "profile/42/clip.mp4",
        originalName: "clip.mp4",
        mimeType: "video/mp4",
        size: 2048,
      });

    expect(nonImage.status).toBe(400);
    expect(nonImage.body.error.code).toBe("API-VALIDATION-001");

    const badMime = await request(createApp())
      .post("/api/v1/media/complete")
      .send({
        kind: "profile",
        type: "image",
        filename: "profile/42/avatar.svg",
        originalName: "avatar.svg",
        mimeType: "image/svg+xml",
        size: 2048,
      });

    expect(badMime.status).toBe(400);
    expect(badMime.body.error.code).toBe("API-VALIDATION-001");
    expect(adminSupabase.from).not.toHaveBeenCalled();
  });

  test("updates user_profiles.profile_pic_url on profile upload completion without queueing drive notifications", async () => {
    const profilesQuery = createQueryBuilder({
      awaitResult: { data: null, error: null },
    });
    adminSupabase.from.mockImplementation((table) => {
      if (table === "user_profiles") {
        return profilesQuery;
      }
      throw new Error(`Unexpected table: ${table}`);
    });

    const response = await request(createApp())
      .post("/api/v1/media/complete")
      .send({
        kind: "profile",
        type: "image",
        filename: "profile/42/avatar.jpg",
        originalName: "avatar.jpg",
        mimeType: "image/jpeg",
        size: 2048,
      });

    expect(response.status).toBe(200);
    expect(response.body).toEqual({
      success: true,
      filename: "profile/42/avatar.jpg",
    });
    expect(getPartnershipId).not.toHaveBeenCalled();
    expect(adminSupabase.rpc).not.toHaveBeenCalled();
    expect(triggerNotificationWorker).not.toHaveBeenCalled();
    expect(profilesQuery.update).toHaveBeenCalledWith({
      profile_pic_url: "profile/42/avatar.jpg",
    });
    expect(profilesQuery.eq).toHaveBeenCalledWith("user_id", 42);
  });

  test("deletes a drive item and its R2 object through the delete endpoint", async () => {
    const driveItemsQuery = createQueryBuilder({
      maybeSingle: jest.fn().mockResolvedValue({
        data: {
          id: 10,
          partnership_id: 5,
          name: "uploads/5/test-memory.jpg",
        },
        error: null,
      }),
      awaitResult: { data: null, error: null },
    });

    adminSupabase.from.mockImplementation((table) => {
      if (table === "drive_items") {
        return driveItemsQuery;
      }
      throw new Error(`Unexpected table: ${table}`);
    });

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/media/delete")
      .send({ id: 10 });

    expect(response.status).toBe(200);
    expect(response.body.success).toBe(true);
    expect(isPartnershipMember).toHaveBeenCalledWith(5, 42);
    expect(driveItemsQuery.select).toHaveBeenCalledWith(
      "id, partnership_id, name, metadata"
    );
    expect(driveItemsQuery.delete).toHaveBeenCalledWith();
    expect(driveItemsQuery.eq).toHaveBeenCalledWith("id", 10);
    expect(driveItemsQuery.eq).toHaveBeenCalledWith("partnership_id", 5);
    expect(deleteObject).toHaveBeenCalledWith("uploads/5/test-memory.jpg");

    const deleteCallIndex = driveItemsQuery.delete.mock.invocationCallOrder[0];
    const r2CallIndex = deleteObject.mock.invocationCallOrder[0];
    expect(deleteCallIndex).toBeLessThan(r2CallIndex);
  });

  test("deletes the full-size object and its thumbnail on delete", async () => {
    const driveItemsQuery = createQueryBuilder({
      maybeSingle: jest.fn().mockResolvedValue({
        data: {
          id: 15,
          partnership_id: 5,
          name: "uploads/5/main.jpg",
          metadata: { thumbnail: "uploads/5/thumb.jpg" },
        },
        error: null,
      }),
      awaitResult: { data: null, error: null },
    });

    adminSupabase.from.mockImplementation((table) => {
      if (table === "drive_items") {
        return driveItemsQuery;
      }
      throw new Error(`Unexpected table: ${table}`);
    });

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/media/delete")
      .send({ id: 15 });

    expect(response.status).toBe(200);
    expect(response.body.success).toBe(true);
    expect(deleteObject).toHaveBeenCalledWith("uploads/5/main.jpg");
    expect(deleteObject).toHaveBeenCalledWith("uploads/5/thumb.jpg");
  });

  test("does not delete a main object or thumbnail outside the item's partnership prefix", async () => {
    const driveItemsQuery = createQueryBuilder({
      maybeSingle: jest.fn().mockResolvedValue({
        data: {
          id: 16,
          partnership_id: 5,
          name: "uploads/5/main.jpg",
          metadata: { thumbnail: "uploads/999/foreign-thumb.jpg" },
        },
        error: null,
      }),
      awaitResult: { data: null, error: null },
    });

    adminSupabase.from.mockImplementation((table) => {
      if (table === "drive_items") {
        return driveItemsQuery;
      }
      throw new Error(`Unexpected table: ${table}`);
    });

    const response = await request(createApp())
      .post("/api/v1/media/delete")
      .send({ id: 16 });

    expect(response.status).toBe(200);
    expect(deleteObject).toHaveBeenCalledTimes(1);
    expect(deleteObject).toHaveBeenCalledWith("uploads/5/main.jpg");

    deleteObject.mockClear();
    driveItemsQuery.maybeSingle.mockResolvedValueOnce({
      data: {
        id: 17,
        partnership_id: 5,
        name: "profile/42/avatar.jpg",
        metadata: { thumbnail: "uploads/42/user-thumb.jpg" },
      },
      error: null,
    });

    const crossPrefixResponse = await request(createApp())
      .post("/api/v1/media/delete")
      .send({ id: 17 });

    expect(crossPrefixResponse.status).toBe(200);
    expect(deleteObject).not.toHaveBeenCalled();
  });

  test("still deletes the drive item row when the R2 cleanup fails", async () => {
    const driveItemsQuery = createQueryBuilder({
      maybeSingle: jest.fn().mockResolvedValue({
        data: {
          id: 14,
          partnership_id: 5,
          name: "uploads/5/failing.jpg",
        },
        error: null,
      }),
      awaitResult: { data: null, error: null },
    });

    deleteObject.mockRejectedValueOnce(new Error("R2 unavailable"));

    adminSupabase.from.mockImplementation((table) => {
      if (table === "drive_items") {
        return driveItemsQuery;
      }
      throw new Error(`Unexpected table: ${table}`);
    });

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/media/delete")
      .send({ id: 14 });

    expect(response.status).toBe(200);
    expect(response.body.success).toBe(true);
    expect(driveItemsQuery.delete).toHaveBeenCalled();
  });

  test("deletes the drive item row when the item has no R2 storage key", async () => {
    const driveItemsQuery = createQueryBuilder({
      maybeSingle: jest.fn().mockResolvedValue({
        data: {
          id: 12,
          partnership_id: 5,
          name: null,
        },
        error: null,
      }),
      awaitResult: { data: null, error: null },
    });

    adminSupabase.from.mockImplementation((table) => {
      if (table === "drive_items") {
        return driveItemsQuery;
      }
      throw new Error(`Unexpected table: ${table}`);
    });

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/media/delete")
      .send({ id: 12 });

    expect(response.status).toBe(200);
    expect(deleteObject).not.toHaveBeenCalled();
  });

  test("rejects deletion of a drive item outside the caller partnership", async () => {
    const driveItemsQuery = createQueryBuilder({
      maybeSingle: jest.fn().mockResolvedValue({
        data: {
          id: 13,
          partnership_id: 6,
          name: "uploads/99/foreign.jpg",
        },
        error: null,
      }),
    });

    isPartnershipMember.mockResolvedValueOnce(false);

    adminSupabase.from.mockImplementation((table) => {
      if (table === "drive_items") {
        return driveItemsQuery;
      }
      throw new Error(`Unexpected table: ${table}`);
    });

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/media/delete")
      .send({ id: 13 });

    expect(response.status).toBe(403);
    expect(response.body.success).toBe(false);
    expect(response.body.error.code).toBe("AUTH-FAIL-004");
    expect(isPartnershipMember).toHaveBeenCalledWith(6, 42);
    expect(driveItemsQuery.delete).not.toHaveBeenCalled();
    expect(deleteObject).not.toHaveBeenCalled();
  });

  test("treats a delete of a non-existing drive item as success (idempotent)", async () => {
    const driveItemsQuery = createQueryBuilder({
      maybeSingle: jest.fn().mockResolvedValue({
        data: null,
        error: null,
      }),
    });

    adminSupabase.from.mockImplementation((table) => {
      if (table === "drive_items") {
        return driveItemsQuery;
      }
      throw new Error(`Unexpected table: ${table}`);
    });

    const app = createApp();
    const response = await request(app)
      .post("/api/v1/media/delete")
      .send({ id: 404 });

    expect(response.status).toBe(200);
    expect(response.body.success).toBe(true);
    expect(driveItemsQuery.delete).not.toHaveBeenCalled();
    expect(deleteObject).not.toHaveBeenCalled();
  });

  test("rejects deletion with an invalid payload", async () => {
    const app = createApp();
    const response = await request(app)
      .post("/api/v1/media/delete")
      .send({ id: "not-a-number" });

    expect(response.status).toBe(400);
    expect(response.body.success).toBe(false);
    expect(response.body.error.code).toBe("API-VALIDATION-001");
  });
});
