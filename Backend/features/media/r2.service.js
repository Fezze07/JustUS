const path = require("path");
const crypto = require("crypto");
const {
  S3Client,
  PutObjectCommand,
  GetObjectCommand,
  ListObjectsV2Command,
  DeleteObjectCommand,
  DeleteObjectsCommand,
} = require("@aws-sdk/client-s3");
const { getSignedUrl } = require("@aws-sdk/s3-request-presigner");
const { imageMimeTypes, canonicalMimeFor } = require("./media.schemas");
const { env, AppError } = require("../../all_imports");

const allowedMimeTypes = {
  image: imageMimeTypes,
  video: ["video/mp4", "video/quicktime", "video/x-msvideo"],
  audio: [
    "audio/mpeg",
    "audio/mp4",
    "audio/aac",
    "audio/flac",
    "audio/ogg",
    "audio/wav",
  ],
  file: ["application/pdf"],
};

const allowedTypesByFolder = {
  uploads: ["image", "video", "audio", "file"],
  profile: ["image"],
};

let r2Client;

function isConfigured() {
  return Boolean(
    env.r2AccessKeyId &&
      env.r2SecretAccessKey &&
      env.r2Endpoint &&
      env.r2BucketName
  );
}

function getClient() {
  if (!isConfigured()) {
    throw new AppError({ errorKey: "SYS_FAIL_001", message: "R2 is not configured" });
  }

  if (!r2Client) {
    r2Client = new S3Client({
      region: "auto",
      endpoint: env.r2Endpoint,
      credentials: {
        accessKeyId: env.r2AccessKeyId,
        secretAccessKey: env.r2SecretAccessKey,
      },
    });
  }

  return r2Client;
}

function sanitizeFilename(filename) {
  const extension = path.extname(filename).toLowerCase();
  const basename = path
    .basename(filename, extension)
    .replace(/[^a-zA-Z0-9-_]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 48) || "file";

  return {
    extension,
    basename,
  };
}

function validateUpload({ type, mimeType, size, filename, folder }) {
  if (size > env.maxUploadBytes) {
    throw new AppError({
      errorKey: "API_VALIDATION_001",
      message: `File too large. Max allowed: ${env.maxUploadBytes} bytes`,
    });
  }

  const folderTypes = allowedTypesByFolder[folder ?? "uploads"] ?? [];
  if (!folderTypes.includes(type)) {
    throw new AppError({
      errorKey: "API_VALIDATION_001",
      message: `Unsupported media type for ${folder ?? "uploads"} uploads: ${type}`,
    });
  }

  const allowed = allowedMimeTypes[type] ?? [];
  if (!allowed.includes(mimeType)) {
    throw new AppError({
      errorKey: "API_VALIDATION_001",
      message: `Unsupported MIME type: ${mimeType}`,
    });
  }

  const canonicalMime = canonicalMimeFor(filename ?? "");
  if (canonicalMime !== mimeType) {
    throw new AppError({
      errorKey: "API_VALIDATION_001",
      message: `MIME type ${mimeType} does not match the file extension`,
    });
  }
}

function buildObjectKey({ userId, partnershipId, folder, filename }) {
  const isProfile = folder === "profile";
  const safeFolder = isProfile ? "profile" : "uploads";
  const scopeId = isProfile ? userId : partnershipId;
  if (scopeId == null) {
    throw new AppError({
      errorKey: isProfile ? "API_VALIDATION_003" : "API_VALIDATION_007",
      message: isProfile ? "Missing user ID" : "No active partnership found",
    });
  }
  const { extension, basename } = sanitizeFilename(filename);
  const unique = `${Date.now()}-${crypto.randomUUID()}`;
  return `${safeFolder}/${scopeId}/${unique}-${basename}${extension}`;
}

async function createUploadUrl({ userId, partnershipId, type, filename, mimeType, size, folder }) {
  validateUpload({ type, mimeType, size, filename, folder });
  const key = buildObjectKey({ userId, partnershipId, folder, filename });

  const command = new PutObjectCommand({
    Bucket: env.r2BucketName,
    Key: key,
    ContentType: mimeType,
    ContentLength: size,
  });

  const uploadUrl = await getSignedUrl(getClient(), command, {
    expiresIn: env.mediaUploadUrlExpiresSeconds,
  });

  return {
    uploadUrl,
    key,
    expiresIn: env.mediaUploadUrlExpiresSeconds,
  };
}

async function createDownloadUrl(key) {
  const command = new GetObjectCommand({
    Bucket: env.r2BucketName,
    Key: key,
  });

  return getSignedUrl(getClient(), command, {
    expiresIn: env.mediaDownloadUrlExpiresSeconds,
  });
}

async function listObjectKeys(prefix) {
  const objects = await listObjects(prefix);
  return objects.map((object) => object.key);
}

async function listObjects(prefix) {
  if (!prefix) return [];
  const objects = [];
  let continuationToken;

  do {
    const command = new ListObjectsV2Command({
      Bucket: env.r2BucketName,
      Prefix: prefix,
      ContinuationToken: continuationToken,
    });

    const result = await getClient().send(command);

    if (result.Contents) {
      for (const obj of result.Contents) {
        if (obj.Key) {
          objects.push({
            key: obj.Key,
            lastModified: obj.LastModified ? new Date(obj.LastModified).getTime() : null,
          });
        }
      }
    }

    continuationToken = result.IsTruncated
      ? result.NextContinuationToken
      : undefined;
  } while (continuationToken);

  return objects;
}

async function deleteObject(key) {
  if (!isConfigured() || !key) return;

  await getClient().send(
    new DeleteObjectCommand({
      Bucket: env.r2BucketName,
      Key: key,
    })
  );
}

async function deleteObjects(keys) {
  if (!isConfigured() || keys.length === 0) return 0;

  let deleted = 0;
  for (let index = 0; index < keys.length; index += 1000) {
    const batch = keys.slice(index, index + 1000);
    const result = await getClient().send(
      new DeleteObjectsCommand({
        Bucket: env.r2BucketName,
        Delete: {
          Objects: batch.map((Key) => ({ Key })),
          Quiet: true,
        },
      })
    );

    deleted += batch.length - (result.Errors?.length ?? 0);

    if (result.Errors?.length) {
      throw new AppError({
        errorKey: "SYS_FAIL_001",
        message: `Failed to delete R2 objects: ${JSON.stringify(result.Errors)}`,
      });
    }
  }

  return deleted;
}

async function deleteObjectsByPrefix(prefix) {
  if (!isConfigured() || !prefix) return 0;

  const keys = await listObjectKeys(prefix);

  return deleteObjects(keys);
}

module.exports = {
  isConfigured,
  createUploadUrl,
  createDownloadUrl,
  listObjectKeys,
  listObjects,
  deleteObject,
  deleteObjects,
  deleteObjectsByPrefix,
  validateUpload,
};
