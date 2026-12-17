#!/usr/bin/env node
const fs = require("fs");
const { spawnSync } = require("child_process");

const RELEASE_PREFIX = "justus-backend@";
const FULL_COMMIT_SHA_PATTERN = /^[0-9a-f]{40}$/;
const REPOSITORY_PATTERN = /^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/;

function sentryBackendReleaseFor(commitSha) {
  if (
    typeof commitSha !== "string" ||
    !FULL_COMMIT_SHA_PATTERN.test(commitSha)
  ) {
    throw new Error(
      "Commit SHA must be a full 40-character lowercase hexadecimal SHA",
    );
  }
  return `${RELEASE_PREFIX}${commitSha}`;
}

function requireValue(value, name) {
  if (typeof value !== "string" || value.trim() === "") {
    throw new Error(`${name} is required`);
  }
  return value.trim();
}

function defaultRunSentry(args) {
  const result = spawnSync("sentry", args, {
    encoding: "utf8",
    env: process.env,
  });
  return {
    status: result.status,
    stdout: result.stdout || "",
    stderr: result.stderr || (result.error ? result.error.message : ""),
  };
}

function runSentryOrThrow(runSentry, args, label) {
  const result = runSentry(args);
  if (!result || result.status !== 0) {
    const detail =
      result && typeof result.stderr === "string" ? result.stderr.trim() : "";
    throw new Error(`${label} failed${detail ? `: ${detail}` : ""}`);
  }
  return result;
}

function createBackendSentryRelease({
  commitSha,
  organization,
  project,
  repository,
  runSentry = defaultRunSentry,
}) {
  const release = sentryBackendReleaseFor(commitSha);
  const org = requireValue(organization, "SENTRY_ORG");
  const projectName = requireValue(project, "SENTRY_PROJECT");
  const repo = requireValue(repository, "REPOSITORY");
  if (!REPOSITORY_PATTERN.test(repo)) {
    throw new Error("Invalid repository name");
  }

  const releaseRef = `${org}/${release}`;
  const releaseUrl = `https://github.com/${repo}/commit/${commitSha}`;

  const view = runSentry(["release", "view", releaseRef]);
  let created = false;
  if (!view || view.status !== 0) {
    runSentryOrThrow(
      runSentry,
      [
        "release",
        "create",
        releaseRef,
        "--project",
        projectName,
        "--ref",
        "main",
        "--url",
        releaseUrl,
      ],
      "Sentry release create",
    );
    created = true;
  }

  let commitAssociation = "auto";
  let autoResult;
  try {
    autoResult = runSentry([
      "release",
      "set-commits",
      releaseRef,
      "--auto",
    ]);
  } catch (error) {
    autoResult = {
      status: 1,
      stderr: error && error.message ? error.message : String(error),
    };
  }
  if (!autoResult || autoResult.status !== 0) {
    commitAssociation = "local";
    runSentryOrThrow(
      runSentry,
      ["release", "set-commits", releaseRef, "--local"],
      "Sentry release commit association",
    );
  }

  runSentryOrThrow(
    runSentry,
    ["release", "finalize", releaseRef],
    "Sentry release finalize",
  );

  return {
    release,
    releaseRef,
    created,
    commitAssociation,
  };
}

function runReleaseIdCli() {
  const release = sentryBackendReleaseFor(process.env.GITHUB_SHA);
  if (process.env.GITHUB_OUTPUT) {
    fs.appendFileSync(process.env.GITHUB_OUTPUT, `release=${release}\n`);
  }
  process.stdout.write(`${release}\n`);
}

function runCreateReleaseCli() {
  const result = createBackendSentryRelease({
    commitSha: process.env.COMMIT_SHA,
    organization: process.env.SENTRY_ORG,
    project: process.env.SENTRY_PROJECT,
    repository: process.env.REPOSITORY,
  });
  process.stdout.write(
    `${result.created ? "Created" : "Reused"} ${result.release} ` +
      `(commits: ${result.commitAssociation}) and finalized it\n`,
  );
}

function main() {
  const [command] = process.argv.slice(2);
  if (command === "release-id") return runReleaseIdCli();
  if (command === "create-release") return runCreateReleaseCli();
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
  sentryBackendReleaseFor,
  createBackendSentryRelease,
};
