const {
  adminSupabase,
  env,
  createUploadUrl,
  createDownloadUrl,
  isConfigured,
  getPartnershipId,
  getPartnerId,
  isPartnershipMember,
  triggerNotificationWorker,
  AppError,
  assertDbSuccess,
  logInfo,
} = require("../../all_imports");
const { imageMimeTypes } = require("./media.schemas");

function ensureStorageConfigured() {
  if (!isConfigured()) {
    throw new AppError({ errorKey: "SYS_FAIL_001", message: "Storage not configured" });
  }
}

async function resolveUploadPartnership(user, folder) {
  if (folder === "profile") return null;

  const partnershipId = await getPartnershipId(user.profileId, { acceptedOnly: true });
  if (partnershipId == null) {
    throw new AppError({
      errorKey: "API_VALIDATION_007",
      message: "No active partnership found",
    });
  }
  return partnershipId;
}

async function presignDescriptor({ user, descriptor, partnershipId, folder }) {
  if (
    descriptor.size > env.largeUploadThresholdBytes &&
    !user.capabilities?.includes("can_upload_large")
  ) {
    throw new AppError({
      errorKey: "AUTH_PERMISSION_001",
      message: "Large uploads require additional capability",
    });
  }

  return createUploadUrl({
    userId: user.profileId,
    partnershipId,
    type: descriptor.type,
    filename: descriptor.filename,
    mimeType: descriptor.mimeType,
    size: descriptor.size,
    folder,
  });
}

async function createPresignedUploads({ user, payload }) {
  ensureStorageConfigured();

  const partnershipId = await resolveUploadPartnership(user, payload.folder);
  const results = [];

  for (const descriptor of payload.uploads) {
    try {
      const result = await presignDescriptor({
        user,
        descriptor,
        partnershipId,
        folder: payload.folder,
      });
      results.push({
        id: descriptor.id,
        success: true,
        uploadUrl: result.uploadUrl,
        filename: result.key,
        expiresIn: result.expiresIn,
      });
    } catch (error) {
      results.push({
        id: descriptor.id,
        success: false,
        error: error instanceof AppError
          ? { code: error.code, message: error.message }
          : { code: "SYS-FAIL-001", message: "Failed to create upload URL" },
      });
    }
  }

  return { results };
}

const STORAGE_KEY_ROOTS = new Set(["uploads", "profile"]);

function parseStorageKey(key) {
  if (typeof key !== "string") return null;
  const segments = key.split("/");
  if (segments.length !== 3) return null;
  const [root, rawId, file] = segments;
  const scopeId = Number(rawId);
  if (
    !STORAGE_KEY_ROOTS.has(root) ||
    !Number.isInteger(scopeId) ||
    scopeId <= 0 ||
    rawId !== String(scopeId) ||
    !file ||
    file === "." ||
    file === ".."
  ) {
    return null;
  }
  return { root, scopeId };
}

function assertStorageKeyScope(key, expectedRoot, expectedScopeId, message) {
  const parsed = parseStorageKey(key);
  if (!parsed || parsed.root !== expectedRoot || parsed.scopeId !== expectedScopeId) {
    throw new AppError({ errorKey: "AUTH_FAIL_004", message });
  }
}

function assertCompletionKeys({ filename, thumbnail, expectedRoot, expectedScopeId }) {
  assertStorageKeyScope(filename, expectedRoot, expectedScopeId, "Invalid storage key");
  if (thumbnail != null) {
    assertStorageKeyScope(thumbnail, expectedRoot, expectedScopeId, "Invalid thumbnail storage key");
  }
}

async function completeProfileUpload(userId, payload) {
  if (payload.type !== "image" || !imageMimeTypes.includes(payload.mimeType)) {
    throw new AppError({
      errorKey: "API_VALIDATION_001",
      message: "Profile uploads must be supported images",
    });
  }

  assertCompletionKeys({
    filename: payload.filename,
    thumbnail: payload.metadata?.thumbnail,
    expectedRoot: "profile",
    expectedScopeId: userId,
  });

  assertDbSuccess(
    await adminSupabase
      .from("user_profiles")
      .update({ profile_pic_url: payload.filename })
      .eq("user_id", userId),
    "DB_WRITE_001"
  );

  return {
    success: true,
    filename: payload.filename,
  };
}

function throwDriveCompletionRpcError(result) {
  const message = String(result?.error?.message || "");
  if (message.startsWith("AUTH-FAIL-004")) {
    throw new AppError({ errorKey: "AUTH_FAIL_004", message, cause: result.error });
  }
  if (message.startsWith("API-VALIDATION-001")) {
    throw new AppError({ errorKey: "API_VALIDATION_001", message, cause: result.error });
  }
  return assertDbSuccess(result, "DB_WRITE_001");
}

function assertDriveKeyRoots(filename, thumbnail) {
  if (parseStorageKey(filename)?.root !== "uploads") {
    throw new AppError({ errorKey: "AUTH_FAIL_004", message: "Invalid storage key" });
  }
  if (thumbnail != null && parseStorageKey(thumbnail)?.root !== "uploads") {
    throw new AppError({ errorKey: "AUTH_FAIL_004", message: "Invalid thumbnail storage key" });
  }
}

async function resolveDrivePartnershipId(userId) {
  const partnershipId = await getPartnershipId(userId);
  if (partnershipId == null) {
    throw new AppError({ errorKey: "API_VALIDATION_001", message: "No partner found" });
  }
  return Number(partnershipId);
}

async function completeDriveUpload(userId, payload) {
  const startedAt = Date.now();
  const { filename, originalName, mimeType, size, type, metadata, uploadId } = payload;
  const thumbnail = metadata?.thumbnail;

  assertDriveKeyRoots(filename, thumbnail);
  const partnershipId = await resolveDrivePartnershipId(userId);

  assertCompletionKeys({
    filename,
    thumbnail,
    expectedRoot: "uploads",
    expectedScopeId: partnershipId,
  });

  const rpcResult = await adminSupabase.rpc("media_complete_drive_upload", {
    p_actor_id: userId,
    p_partnership_id: partnershipId,
    p_type: type,
    p_name: filename,
    p_original_name: originalName,
    p_mime_type: mimeType,
    p_size: size,
    p_metadata: {
      ...metadata,
      // JSON serialization drops `undefined`, so uploadId-free uploads keep the
      // previous RPC payload unchanged.
      uploadId,
      source: "backend-signed-url",
    },
  });

  const completion = rpcResult?.error
    ? throwDriveCompletionRpcError(rpcResult)
    : rpcResult.data;

  if (completion?.notification_enqueued) {
    triggerNotificationWorker();
  }

  await logDriveCompletion({ payload, completion, partnershipId, startedAt });

  return {
    success: true,
    item: completion?.item ?? null,
    notification_enqueued: Boolean(completion?.notification_enqueued),
  };
}

async function logDriveCompletion({ payload, completion, partnershipId, startedAt }) {
  const itemId = completion?.item?.id ?? null;
  const enqueued = Boolean(completion?.notification_enqueued);

  await logInfo("media.drive_complete", {
    upload_id: payload.uploadId ?? null,
    item_id: itemId,
    partnership_id: partnershipId,
    type: payload.type,
    size: payload.size,
    notification_enqueued: enqueued,
    notification_job_id: completion?.notification_job_id ?? null,
    duration_ms: Date.now() - startedAt,
  });
}

async function registerCompletedUpload({ user, payload }) {
  if (payload.kind === "profile") {
    return completeProfileUpload(user.profileId, payload);
  }
  return completeDriveUpload(user.profileId, payload);
}

async function findDriveItem(filename) {
  for (const column of ["name", "metadata->>thumbnail"]) {
    const row = assertDbSuccess(
      await adminSupabase
        .from("drive_items")
        .select("partnership_id")
        .eq(column, filename)
        .limit(1)
        .maybeSingle(),
      "DB_READ_001"
    );
    if (row) return row;
  }
  return null;
}

async function findProfileOwner(filename) {
  const row = assertDbSuccess(
    await adminSupabase
      .from("user_profiles")
      .select("user_id")
      .eq("profile_pic_url", filename)
      .limit(1)
      .maybeSingle(),
    "DB_READ_001"
  );
  return row?.user_id ?? null;
}

async function canAccessDriveItem(partnershipId, keyPartnershipId, userId) {
  if (partnershipId !== keyPartnershipId) return false;
  return isPartnershipMember(partnershipId, userId);
}

async function canAccessProfilePicture(profileOwnerId, keyUserId, userId) {
  if (profileOwnerId !== keyUserId) return false;
  if (profileOwnerId === userId) return true;

  const partnerId = await getPartnerId(userId);
  return partnerId != null && Number(partnerId) === profileOwnerId;
}

async function getSignedDownloadUrl({ userId, filename }) {
  ensureStorageConfigured();

  const parsed = parseStorageKey(filename);
  if (!parsed) {
    throw new AppError({ errorKey: "AUTH_FAIL_004", message: "Invalid media key" });
  }

  if (parsed.root === "uploads") {
    const driveItem = await findDriveItem(filename);
    if (!driveItem) {
      throw new AppError({ errorKey: "DB_NOT_FOUND_001", message: "Media not found in database" });
    }
    if (await canAccessDriveItem(Number(driveItem.partnership_id), parsed.scopeId, userId)) {
      return createDownloadUrl(filename);
    }
    throw new AppError({ errorKey: "AUTH_FAIL_004", message: "Forbidden: No access to this media" });
  }

  const profileOwner = await findProfileOwner(filename);
  if (profileOwner == null) {
    throw new AppError({ errorKey: "DB_NOT_FOUND_001", message: "Media not found in database" });
  }
  if (await canAccessProfilePicture(Number(profileOwner), parsed.scopeId, userId)) {
    return createDownloadUrl(filename);
  }

  throw new AppError({ errorKey: "AUTH_FAIL_004", message: "Forbidden: No access to this media" });
}

module.exports = {
  createPresignedUploads,
  registerCompletedUpload,
  getSignedDownloadUrl,
};
