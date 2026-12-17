#!/usr/bin/env node
const fs = require("fs");

const RELEASE_PREFIX = "justus-backend@";
const FULL_COMMIT_SHA_PATTERN = /^[0-9a-f]{40}$/;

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

function runReleaseIdCli() {
  const release = sentryBackendReleaseFor(process.env.GITHUB_SHA);
  if (process.env.GITHUB_OUTPUT) {
    fs.appendFileSync(process.env.GITHUB_OUTPUT, `release=${release}\n`);
  }
  process.stdout.write(`${release}\n`);
}

function main() {
  const [command] = process.argv.slice(2);
  if (command === "release-id") return runReleaseIdCli();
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
};
