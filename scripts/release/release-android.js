#!/usr/bin/env node
const fs = require("fs");
const path = require("path");
const { spawnSync } = require("child_process");

const ROOT_DIR = path.resolve(__dirname, "..", "..");
const VERSION_PATTERN = /^([0-9]+)\.([0-9]+)\.([0-9]+)\+([0-9]+)$/;
const REPOSITORY_PATTERN = /^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/;
const SHA256_PATTERN = /^[0-9a-f]{64}$/;
const METADATA_KEYS = [
  "version",
  "build",
  "min_build",
  "force_update",
  "apk_url",
  "changelog",
  "sha256",
];

function validateBranch(ref) {
  if (ref !== "refs/heads/dev" && ref !== "dev") {
    throw new Error(`Release must run from dev branch (got '${ref || ""}')`);
  }
  return "dev";
}

function parsePubspecVersion(pubspecText) {
  const match = pubspecText.match(/^version:[ \t]*([^\s#]+)[ \t]*(?:#.*)?$/m);
  if (!match) {
    throw new Error("Missing version in Flutter/pubspec.yaml");
  }
  const parsed = match[1].match(VERSION_PATTERN);
  if (!parsed) {
    throw new Error(`Malformed version '${match[1]}': expected x.y.z+build`);
  }
  const [, major, minor, patch, build] = parsed;
  const buildNumber = Number(build);
  if (!Number.isSafeInteger(buildNumber) || buildNumber < 1) {
    throw new Error(`Invalid build number '${build}'`);
  }
  return {
    versionName: `${major}.${minor}.${patch}`,
    buildNumber,
  };
}

function parseMinBuild(value, buildNumber) {
  if (typeof value !== "string" || !/^[0-9]+$/.test(value)) {
    throw new Error("min_build must be a non-negative integer");
  }
  const minBuild = Number(value);
  if (!Number.isSafeInteger(minBuild)) {
    throw new Error("min_build is out of range");
  }
  if (minBuild > buildNumber) {
    throw new Error(`min_build ${minBuild} exceeds build number ${buildNumber}`);
  }
  return minBuild;
}

function parseForceUpdate(value) {
  if (value === true || value === "true") return true;
  if (value === false || value === "false") return false;
  throw new Error("force_update must be boolean true or false");
}

function validateChangelog(value) {
  if (typeof value !== "string" || value.trim().length === 0) {
    throw new Error("changelog must not be empty or whitespace-only");
  }
  return value;
}

function parseSha256(value) {
  if (typeof value !== "string" || !SHA256_PATTERN.test(value)) {
    throw new Error("sha256 must be a lowercase 64-character hexadecimal hash");
  }
  return value;
}

function validateInputs({ minBuild, forceUpdate, changelog, buildNumber }) {
  return {
    minBuild: parseMinBuild(minBuild, buildNumber),
    forceUpdate: parseForceUpdate(forceUpdate),
    changelog: validateChangelog(changelog),
  };
}

function tagFor(versionName) {
  return `v${versionName}`;
}

function sentryReleaseFor(versionName, buildNumber) {
  return `justus-flutter@${versionName}+${buildNumber}`;
}

function sentryDistFor(buildNumber) {
  return String(buildNumber);
}

function apkUrlFor(repository, tag) {
  if (typeof repository !== "string" || !REPOSITORY_PATTERN.test(repository)) {
    throw new Error("Invalid repository name");
  }
  return `https://github.com/${repository}/releases/download/${tag}/justus.apk`;
}

function buildMetadata({
  versionName,
  buildNumber,
  minBuild,
  forceUpdate,
  apkUrl,
  changelog,
}) {
  return {
    version: versionName,
    build: buildNumber,
    min_build: minBuild,
    force_update: forceUpdate,
    apk_url: apkUrl,
    changelog,
  };
}

function validateMetadata(metadata) {
  if (!metadata || typeof metadata !== "object" || Array.isArray(metadata)) {
    throw new Error("metadata must be a JSON object");
  }
  const keys = Object.keys(metadata);
  for (const key of METADATA_KEYS) {
    if (!Object.prototype.hasOwnProperty.call(metadata, key)) {
      throw new Error(`metadata missing field ${key}`);
    }
  }
  const extra = keys.filter((key) => !METADATA_KEYS.includes(key));
  if (extra.length > 0) {
    throw new Error(`metadata has unexpected fields: ${extra.join(", ")}`);
  }
  if (typeof metadata.version !== "string" || metadata.version.trim() === "") {
    throw new Error("version must be a non-empty string");
  }
  if (!Number.isSafeInteger(metadata.build) || metadata.build < 0) {
    throw new Error("build must be a non-negative integer number");
  }
  if (
    !Number.isSafeInteger(metadata.min_build) ||
    metadata.min_build < 0 ||
    metadata.min_build > metadata.build
  ) {
    throw new Error("min_build must be a non-negative integer not exceeding build");
  }
  if (typeof metadata.force_update !== "boolean") {
    throw new Error("force_update must be a boolean");
  }
  if (typeof metadata.apk_url !== "string") {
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
  parseSha256(metadata.sha256);
  return metadata;
}

function attachSha256(metadata, sha256) {
  if (!metadata || typeof metadata !== "object" || Array.isArray(metadata)) {
    throw new Error("metadata must be a JSON object");
  }
  return validateMetadata({ ...metadata, sha256: parseSha256(sha256) });
}

function validateRelease({
  ref,
  repository,
  minBuild,
  forceUpdate,
  changelog,
  pubspecText,
}) {
  validateBranch(ref);
  const { versionName, buildNumber } = parsePubspecVersion(pubspecText);
  const inputs = validateInputs({
    minBuild,
    forceUpdate,
    changelog,
    buildNumber,
  });
  const tag = tagFor(versionName);
  const apkUrl = apkUrlFor(repository, tag);
  return {
    versionName,
    buildNumber,
    tag,
    apkUrl,
    sentryRelease: sentryReleaseFor(versionName, buildNumber),
    sentryDist: sentryDistFor(buildNumber),
    ...inputs,
    metadata: buildMetadata({
      versionName,
      buildNumber,
      minBuild: inputs.minBuild,
      forceUpdate: inputs.forceUpdate,
      apkUrl,
      changelog: inputs.changelog,
    }),
  };
}

function evaluateExistingTag({ tag, headSha, existingSha }) {
  if (!existingSha) return "create";
  if (existingSha === headSha) return "reuse";
  throw new Error(
    `Tag ${tag} already exists at ${existingSha}, expected ${headSha}`,
  );
}

function defaultRunGh(args) {
  const result = spawnSync("gh", args, { encoding: "utf8", env: process.env });
  return {
    status: result.status,
    stdout: result.stdout || "",
    stderr: result.stderr || (result.error ? result.error.message : ""),
  };
}

function isNotFound(result) {
  const text = `${result.stderr || ""}\n${result.stdout || ""}`;
  return result.status !== 0 && /404|not found|No commit found for SHA/i.test(text);
}

function parseJsonOutput(result, label) {
  try {
    return JSON.parse(result.stdout);
  } catch (error) {
    throw new Error(`Invalid JSON from ${label}`);
  }
}

function checkTag({ repo, tag, headSha, runGh = defaultRunGh }) {
  if (!REPOSITORY_PATTERN.test(repo || "")) {
    throw new Error("Invalid repository name");
  }
  if (!tag || !headSha) {
    throw new Error("tag and head sha are required");
  }

  const tagResult = runGh([
    "api",
    `repos/${repo}/commits/${encodeURIComponent(tag)}`,
  ]);
  let existingSha = null;
  if (tagResult.status === 0) {
    existingSha = parseJsonOutput(tagResult, "tag lookup").sha;
  } else if (!isNotFound(tagResult)) {
    throw new Error(`Failed to check tag ${tag}: ${tagResult.stderr.trim()}`);
  }

  const releaseResult = runGh([
    "api",
    `repos/${repo}/releases/tags/${encodeURIComponent(tag)}`,
  ]);
  let releaseExists = false;
  if (releaseResult.status === 0) {
    const release = parseJsonOutput(releaseResult, "release lookup");
    if (release.tag_name && release.tag_name !== tag) {
      throw new Error(`Release tag mismatch for ${tag}`);
    }
    releaseExists = true;
  } else if (!isNotFound(releaseResult)) {
    throw new Error(
      `Failed to check release ${tag}: ${releaseResult.stderr.trim()}`,
    );
  }

  if (existingSha) {
    evaluateExistingTag({ tag, headSha, existingSha });
    return { tagAction: "reuse", releaseExists };
  }
  if (releaseExists) {
    throw new Error(`Release for tag ${tag} exists without a matching tag`);
  }
  return { tagAction: "create", releaseExists: false };
}

function runValidateCli(args) {
  const metadataIndex = args.indexOf("--metadata-out");
  const metadataOut =
    metadataIndex >= 0 ? args[metadataIndex + 1] : undefined;
  if (metadataIndex >= 0 && !metadataOut) {
    throw new Error("--metadata-out requires a path");
  }

  const result = validateRelease({
    ref: process.env.GITHUB_REF,
    repository: process.env.GITHUB_REPOSITORY,
    minBuild: process.env.MIN_BUILD,
    forceUpdate: process.env.FORCE_UPDATE,
    changelog: process.env.CHANGELOG,
    pubspecText: fs.readFileSync(
      path.join(ROOT_DIR, "Flutter", "pubspec.yaml"),
      "utf8",
    ),
  });

  if (metadataOut) {
    fs.mkdirSync(path.dirname(metadataOut), { recursive: true });
    fs.writeFileSync(
      metadataOut,
      `${JSON.stringify(result.metadata, null, 2)}\n`,
    );
  }
  if (process.env.GITHUB_OUTPUT) {
    fs.appendFileSync(
      process.env.GITHUB_OUTPUT,
      [
        `version_name=${result.versionName}`,
        `build_number=${result.buildNumber}`,
        `tag=${result.tag}`,
        `apk_url=${result.apkUrl}`,
        `sentry_release=${result.sentryRelease}`,
        `sentry_dist=${result.sentryDist}`,
        "",
      ].join("\n"),
    );
  }
  process.stdout.write(
    `Validated release ${result.tag} (build ${result.buildNumber}, min_build ${result.minBuild}, force_update ${result.forceUpdate})\n`,
  );
}

function runCheckTagCli() {
  const result = checkTag({
    repo: process.env.RELEASE_REPO,
    tag: process.env.RELEASE_TAG,
    headSha: process.env.RELEASE_SHA,
  });
  if (process.env.GITHUB_OUTPUT) {
    fs.appendFileSync(
      process.env.GITHUB_OUTPUT,
      [
        `tag_action=${result.tagAction}`,
        `release_exists=${result.releaseExists}`,
        "",
      ].join("\n"),
    );
  }
  process.stdout.write(
    `Tag ${process.env.RELEASE_TAG}: ${result.tagAction}; release exists: ${result.releaseExists}\n`,
  );
}

function runPayloadCli(args) {
  const metadataPath = args[0];
  if (!metadataPath) {
    throw new Error("Missing metadata path");
  }
  const dataDir = process.env.JUSTUS_DATA_DIR;
  if (!dataDir) {
    throw new Error("JUSTUS_DATA_DIR is required");
  }
  const metadata = validateMetadata(
    JSON.parse(fs.readFileSync(metadataPath, "utf8")),
  );
  process.stdout.write(JSON.stringify({ dataDir, metadata }));
}

function runAttachSha256Cli(args) {
  const [metadataPath, sha256] = args;
  if (!metadataPath) {
    throw new Error("Missing metadata path");
  }
  const metadata = JSON.parse(fs.readFileSync(metadataPath, "utf8"));
  const updated = attachSha256(metadata, sha256);
  fs.writeFileSync(metadataPath, `${JSON.stringify(updated, null, 2)}\n`);
}

function main() {
  const [command, ...args] = process.argv.slice(2);
  if (command === "validate") return runValidateCli(args);
  if (command === "check-tag") return runCheckTagCli();
  if (command === "payload") return runPayloadCli(args);
  if (command === "attach-sha256") return runAttachSha256Cli(args);
  throw new Error(`Unknown command '${command || ""}'`);
}

if (require.main === module) {
  try {
    main();
  } catch (error) {
    process.stderr.write(`${error.message}\n`);
    process.exit(1);
  }
}

module.exports = {
  validateBranch,
  parsePubspecVersion,
  parseMinBuild,
  parseForceUpdate,
  validateChangelog,
  parseSha256,
  validateInputs,
  tagFor,
  sentryReleaseFor,
  sentryDistFor,
  apkUrlFor,
  buildMetadata,
  validateMetadata,
  attachSha256,
  validateRelease,
  evaluateExistingTag,
  checkTag,
};
