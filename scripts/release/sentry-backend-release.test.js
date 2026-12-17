const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("fs");
const os = require("os");
const path = require("path");
const { spawnSync } = require("child_process");

const { sentryBackendReleaseFor } = require("./sentry-backend-release.js");

const ROOT_DIR = path.resolve(__dirname, "..", "..");
const SCRIPT = path.join(__dirname, "sentry-backend-release.js");
const WORKFLOW = path.join(
  ROOT_DIR,
  ".github",
  "workflows",
  "sentry-backend-release.yml",
);
const VALIDATE_WORKFLOW = path.join(
  ROOT_DIR,
  ".github",
  "workflows",
  "validate.yml",
);
const FULL_SHA = "0123456789abcdef0123456789abcdef01234567";

function runReleaseIdCli(env) {
  return spawnSync(process.execPath, [SCRIPT, "release-id"], {
    encoding: "utf8",
    env: { ...process.env, ...env },
  });
}

function readWorkflow(file) {
  return fs.readFileSync(file, "utf8").replace(/\r\n/g, "\n");
}

test("release identifier uses the exact full commit SHA", () => {
  assert.equal(
    sentryBackendReleaseFor(FULL_SHA),
    `justus-backend@${FULL_SHA}`,
  );
  assert.match(sentryBackendReleaseFor(FULL_SHA), /^justus-backend@[0-9a-f]{40}$/);
  assert.equal(sentryBackendReleaseFor(FULL_SHA).slice(0, 15), "justus-backend@");
  assert.equal(sentryBackendReleaseFor(FULL_SHA).slice(15), FULL_SHA);
});

test("release identifier rejects missing, short, long and non-hex SHAs", () => {
  for (const value of [
    undefined,
    null,
    "",
    "0123456",
    FULL_SHA.slice(0, 39),
    `${FULL_SHA}0`,
    FULL_SHA.toUpperCase(),
    `${FULL_SHA.slice(0, 39)}g`,
    ` ${FULL_SHA}`,
    `${FULL_SHA} `,
    123,
  ]) {
    assert.throws(
      () => sentryBackendReleaseFor(value),
      /40-character lowercase hexadecimal/,
      String(value),
    );
  }
});

test("release-id CLI writes the GITHUB_OUTPUT value and stdout", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "justus-sentry-release-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const outputPath = path.join(dir, "github-output.txt");
  const result = runReleaseIdCli({
    GITHUB_SHA: FULL_SHA,
    GITHUB_OUTPUT: outputPath,
  });

  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout, `justus-backend@${FULL_SHA}\n`);
  assert.equal(
    fs.readFileSync(outputPath, "utf8"),
    `release=justus-backend@${FULL_SHA}\n`,
  );
});

test("release-id CLI rejects a missing or invalid GITHUB_SHA without writing output", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "justus-sentry-release-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));

  for (const sha of ["", "abc123", `${FULL_SHA}0`]) {
    const outputPath = path.join(dir, `output-${sha.length}.txt`);
    const result = runReleaseIdCli({
      GITHUB_SHA: sha,
      GITHUB_OUTPUT: outputPath,
    });
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /40-character lowercase hexadecimal/);
    assert.equal(fs.existsSync(outputPath), false);
  }
});

test("workflow runs only on pushes to main and never deploys the backend", () => {
  const workflow = readWorkflow(WORKFLOW);
  assert.match(workflow, /^name: Sentry Backend Release$/m);
  assert.match(workflow, /^on:\n  push:\n    branches: \[main\]$/m);
  assert.doesNotMatch(workflow, /pull_request:/);
  assert.doesNotMatch(workflow, /workflow_dispatch:/);
  assert.doesNotMatch(workflow, /contents: write/);
  assert.match(workflow, /^permissions:\n  contents: read$/m);
  assert.doesNotMatch(workflow, /(^|\n)\s*(ssh|scp|rsync|systemctl|JUSTUS_DATA_DIR)\b/i);
  assert.doesNotMatch(workflow, /update-app-version-remote/);
});

test("workflow checks out github.sha with full history and generates the release id", () => {
  const workflow = readWorkflow(WORKFLOW);
  assert.match(workflow, /uses: actions\/checkout@v4/);
  assert.match(workflow, /ref: \$\{\{ github\.sha \}\}/);
  assert.match(workflow, /fetch-depth: 0/);
  assert.match(workflow, /id: release/);
  assert.match(workflow, /GITHUB_SHA: \$\{\{ github\.sha \}\}/);
  assert.match(
    workflow,
    /run: node scripts\/release\/sentry-backend-release\.js release-id/,
  );
  assert.match(
    workflow,
    /RELEASE: \$\{\{ steps\.release\.outputs\.release \}\}/,
  );
});

test("workflow installs a pinned stable Sentry CLI", () => {
  const workflow = readWorkflow(WORKFLOW);
  const versions = [...workflow.matchAll(/@sentry\/cli@([0-9]+\.[0-9]+\.[0-9]+)/g)];
  assert.equal(versions.length, 1);
  assert.equal(versions[0][1], "4.8.0");
  assert.doesNotMatch(workflow, /@sentry\/cli@latest/);
});

test("workflow uses only the backend Sentry secret, org and project variables", () => {
  const workflow = readWorkflow(WORKFLOW);
  assert.match(
    workflow,
    /SENTRY_AUTH_TOKEN: \$\{\{ secrets\.SENTRY_AUTH_TOKEN \}\}/,
  );
  assert.match(workflow, /SENTRY_ORG: \$\{\{ vars\.SENTRY_ORG \}\}/);
  assert.match(
    workflow,
    /SENTRY_PROJECT: \$\{\{ vars\.SENTRY_BACKEND_PROJECT \}\}/,
  );
  assert.doesNotMatch(workflow, /vars\.SENTRY_PROJECT/);
  assert.doesNotMatch(workflow, /SENTRY_FLUTTER_PROJECT/);
});

test("workflow creates, associates, finalizes and records production deploy in order", () => {
  const workflow = readWorkflow(WORKFLOW);
  const create = workflow.indexOf('sentry release create "$release_ref"');
  const auto = workflow.indexOf(
    'sentry release set-commits "$release_ref" --auto',
  );
  const local = workflow.indexOf(
    'sentry release set-commits "$release_ref" --local',
  );
  const finalize = workflow.indexOf('sentry release finalize "$release_ref"');
  const deploy = workflow.indexOf(
    'sentry release deploy "$release_ref" production',
  );

  for (const index of [create, auto, local, finalize, deploy]) {
    assert.notEqual(index, -1);
  }
  assert.ok(create < auto);
  assert.ok(auto < local);
  assert.ok(local < finalize);
  assert.ok(finalize < deploy);
  assert.match(
    workflow,
    /if ! sentry release set-commits "\$release_ref" --auto; then\n\s+echo "Automatic commit association unavailable; using local git history\." >&2\n\s+sentry release set-commits "\$release_ref" --local/,
  );
});

test("existing validation workflow keeps its jobs and runs the new release tooling tests", () => {
  const workflow = readWorkflow(VALIDATE_WORKFLOW);
  assert.match(workflow, /branches: \[main, dev\]/);
  assert.match(workflow, /pull_request:\n    branches: \[main\]/);
  for (const job of ["tooling", "backend", "flutter", "sql"]) {
    assert.match(workflow, new RegExp(`^  ${job}:$`, "m"));
  }
  assert.match(
    workflow,
    /^      - run: node --test scripts\/release\/release-android\.test\.js$/m,
  );
  assert.match(
    workflow,
    /^      - run: node --test scripts\/release\/sentry-backend-release\.test\.js$/m,
  );
});
