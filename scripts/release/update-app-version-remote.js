const fs = require("fs");
const path = require("path");

const REQUIRED_KEYS = [
  "version",
  "build",
  "min_build",
  "force_update",
  "apk_url",
  "changelog",
  "sha256",
];

const SHA256_PATTERN = /^[0-9a-f]{64}$/;

function validateMetadata(metadata) {
  if (!metadata || typeof metadata !== "object" || Array.isArray(metadata)) {
    throw new Error("metadata must be a JSON object");
  }
  const keys = Object.keys(metadata);
  const missing = REQUIRED_KEYS.filter(
    (key) => !Object.prototype.hasOwnProperty.call(metadata, key),
  );
  if (missing.length > 0) {
    throw new Error(`metadata missing fields: ${missing.join(", ")}`);
  }
  const extra = keys.filter((key) => !REQUIRED_KEYS.includes(key));
  if (extra.length > 0) {
    throw new Error(`metadata has unexpected fields: ${extra.join(", ")}`);
  }
  if (typeof metadata.version !== "string" || metadata.version.trim() === "") {
    throw new Error("version must be a non-empty string");
  }
  if (
    typeof metadata.build !== "number" ||
    !Number.isSafeInteger(metadata.build) ||
    metadata.build < 0
  ) {
    throw new Error("build must be a non-negative integer number");
  }
  if (
    typeof metadata.min_build !== "number" ||
    !Number.isSafeInteger(metadata.min_build) ||
    metadata.min_build < 0
  ) {
    throw new Error("min_build must be a non-negative integer number");
  }
  if (metadata.min_build > metadata.build) {
    throw new Error("min_build must not exceed build");
  }
  if (typeof metadata.force_update !== "boolean") {
    throw new Error("force_update must be a boolean");
  }
  if (
    typeof metadata.apk_url !== "string" ||
    metadata.apk_url.trim() === ""
  ) {
    throw new Error("apk_url must be a non-empty string");
  }
  let apkUrl;
  try {
    apkUrl = new URL(metadata.apk_url);
  } catch (error) {
    throw new Error("apk_url must be a valid URL");
  }
  if (apkUrl.protocol !== "https:" || !apkUrl.pathname.endsWith("/justus.apk")) {
    throw new Error("apk_url must be an https URL ending in /justus.apk");
  }
  if (
    typeof metadata.changelog !== "string" ||
    metadata.changelog.trim() === ""
  ) {
    throw new Error("changelog must be a non-empty string");
  }
  if (
    typeof metadata.sha256 !== "string" ||
    !SHA256_PATTERN.test(metadata.sha256)
  ) {
    throw new Error("sha256 must be a lowercase 64-character hexadecimal string");
  }
}

function assertSameMetadata(actual, expected) {
  for (const key of REQUIRED_KEYS) {
    if (actual[key] !== expected[key]) {
      throw new Error(`metadata verification failed for field ${key}`);
    }
  }
}

function updateAppVersion({ dataDir, metadata }) {
  validateMetadata(metadata);
  if (
    typeof dataDir !== "string" ||
    dataDir.length === 0 ||
    !path.isAbsolute(dataDir)
  ) {
    throw new Error("JUSTUS_DATA_DIR must be an absolute path");
  }
  const versionsDir = path.join(dataDir, "versions");
  let dirStat;
  try {
    dirStat = fs.statSync(versionsDir);
  } catch (error) {
    throw new Error("versions directory not found under JUSTUS_DATA_DIR");
  }
  if (!dirStat.isDirectory()) {
    throw new Error("versions path under JUSTUS_DATA_DIR is not a directory");
  }

  const target = path.join(versionsDir, "app_version.json");
  const previous = fs.existsSync(target) ? fs.readFileSync(target) : null;
  const previousMode = previous ? fs.statSync(target).mode & 0o777 : 0o644;

  let fd;
  let tempPath;
  let renamed = false;
  try {
    tempPath = path.join(
      versionsDir,
      `.app_version.json.${process.pid}.${Date.now()}.${Math.random().toString(16).slice(2)}.tmp`,
    );
    fd = fs.openSync(tempPath, "wx", previousMode);
    fs.writeFileSync(fd, `${JSON.stringify(metadata, null, 2)}\n`, "utf8");
    fs.fsyncSync(fd);
    fs.closeSync(fd);
    fd = undefined;

    const tempMetadata = JSON.parse(fs.readFileSync(tempPath, "utf8"));
    validateMetadata(tempMetadata);
    assertSameMetadata(tempMetadata, metadata);

    fs.renameSync(tempPath, target);
    renamed = true;

    const readBack = JSON.parse(fs.readFileSync(target, "utf8"));
    validateMetadata(readBack);
    assertSameMetadata(readBack, metadata);
    return metadata;
  } catch (error) {
    if (renamed) {
      try {
        if (previous !== null) {
          fs.writeFileSync(target, previous);
        } else {
          fs.unlinkSync(target);
        }
      } catch (restoreError) {
        console.error(
          `Failed to restore previous app_version.json: ${restoreError?.message || restoreError}`,
        );
      }
    }
    throw error;
  } finally {
    if (fd !== undefined) {
      try {
        fs.closeSync(fd);
      } catch (closeError) {
        console.error(
          `Failed to close temporary app_version.json: ${closeError?.message || closeError}`,
        );
      }
    }
    if (tempPath) {
      try {
        fs.unlinkSync(tempPath);
      } catch (unlinkError) {
        console.error(
          `Failed to remove temporary app_version.json: ${unlinkError?.message || unlinkError}`,
        );
      }
    }
  }
}

let dataDirForErrors = "";
try {
  let payload;
  try {
    payload = JSON.parse(fs.readFileSync(0, "utf8"));
  } catch (error) {
    throw new Error("invalid update payload JSON");
  }
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) {
    throw new Error("update payload must be a JSON object");
  }
  dataDirForErrors =
    typeof payload.dataDir === "string" ? payload.dataDir : "";
  const result = updateAppVersion(payload);
  process.stdout.write(
    `Updated app_version.json (version ${result.version}, build ${result.build})\n`,
  );
} catch (error) {
  const message = String(error && error.message ? error.message : error);
  const safe = dataDirForErrors
    ? message.split(dataDirForErrors).join("$JUSTUS_DATA_DIR")
    : message;
  process.stderr.write(`Release metadata update failed: ${safe}\n`);
  process.exitCode = 1;
}
