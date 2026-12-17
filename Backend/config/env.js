const { AppError } = require("../all_imports");
const { loadEnv } = require("./loadEnv");

loadEnv();

function parseNumber(value, fallback) {
  const parsed = Number.parseInt(value ?? "", 10);
  return Number.isFinite(parsed) ? parsed : fallback;
}

function requirePositiveNumber(value, name) {
  const parsed = Number.parseInt(value ?? "", 10);
  if (!Number.isFinite(parsed) || parsed <= 0) {
    throw new AppError({
      errorKey: "SYS_FAIL_001",
      message:
        `[env] Missing or invalid required environment variable: ${name}. ` +
        "It must be a positive integer.",
    });
  }
  return parsed;
}

function requireNonEmpty(value, name) {
  if (!value || !value.trim()) {
    throw new AppError({
      errorKey: "SYS_FAIL_001",
      message: `[env] Missing required environment variable: ${name}.`,
    });
  }
  return value.trim();
}

function parseList(value) {
  return (value ?? "")
    .split(",")
    .map((entry) => entry.trim())
    .filter(Boolean);
}

const env = {
  nodeEnv: process.env.NODE_ENV ?? "development",
  // Optional: empty disables Sentry error reporting.
  sentryBackendDsn: process.env.SENTRY_BACKEND_DSN?.trim() ?? "",
  // Optional: exact release `justus-backend@<FULL_COMMIT_SHA>`, empty omits it.
  sentryRelease: process.env.SENTRY_RELEASE?.trim() ?? "",
  dataDir: requireNonEmpty(process.env.JUSTUS_DATA_DIR, "JUSTUS_DATA_DIR"),
  port: parseNumber(process.env.PORT, 5001),
  trustProxy: parseNumber(process.env.TRUST_PROXY, 1),
  requestTimeoutMs: parseNumber(process.env.REQUEST_TIMEOUT_MS, 15_000),
  bodyLimit: process.env.BODY_LIMIT ?? "1mb",
  allowedOrigins: parseList(process.env.ALLOWED_ORIGINS),
  appUrl: (process.env.APP_URL?.trim() || "https://justus.serverfede.eu").replace(/\/+$/, ""),
  resendApiKey: process.env.RESEND_API_KEY ?? "",
  supabaseUrl: process.env.SUPABASE_URL ?? "",
  supabaseAnonKey: requireNonEmpty(
    process.env.SUPABASE_ANON_KEY,
    "SUPABASE_ANON_KEY"
  ),
  supabaseServiceRoleKey: process.env.SUPABASE_SERVICE_ROLE_KEY ?? "",
  maxAccessTokenLifetimeSec: requirePositiveNumber(
    process.env.MAX_ACCESS_TOKEN_LIFETIME_SEC,
    "MAX_ACCESS_TOKEN_LIFETIME_SEC"
  ),
  r2AccessKeyId: process.env.R2_ACCESS_KEY_ID ?? "",
  r2SecretAccessKey: process.env.R2_SECRET_ACCESS_KEY ?? "",
  r2Endpoint: process.env.R2_ENDPOINT ?? "",
  r2BucketName: process.env.R2_BUCKET_NAME ?? "",
  mediaUploadUrlExpiresSeconds: parseNumber(process.env.MEDIA_UPLOAD_URL_EXPIRES_SECONDS, 300),
  mediaDownloadUrlExpiresSeconds: parseNumber(process.env.MEDIA_DOWNLOAD_URL_EXPIRES_SECONDS, 300),
  maxUploadBytes: parseNumber(process.env.MAX_UPLOAD_BYTES, 15 * 1024 * 1024),
  largeUploadThresholdBytes: parseNumber(process.env.LARGE_UPLOAD_THRESHOLD_BYTES, 5 * 1024 * 1024),
  requestSigningMaxSkewMs: parseNumber(process.env.REQUEST_SIGNING_MAX_SKEW_MS, 5 * 60_000),
  logRetentionDays: requirePositiveNumber(
    process.env.LOG_RETENTION_DAYS,
    "LOG_RETENTION_DAYS"
  ),
  notificationOutboxRetentionDays: parseNumber(
    process.env.NOTIFICATION_OUTBOX_RETENTION_DAYS,
    30
  ),
};

function requireEnv(keys, context) {
  const missing = keys.filter((key) => !process.env[key]);
  if (missing.length > 0) {
    throw new AppError({
      errorKey: "SYS_FAIL_001",
      message: `[env] Missing required environment variables for ${context}: ${missing.join(
        ", "
      )}`,
    });
  }
}

module.exports = { env, requireEnv };
