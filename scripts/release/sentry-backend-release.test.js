const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("fs");
const os = require("os");
const path = require("path");
const { spawnSync } = require("child_process");

const {
  sentryBackendReleaseFor,
  createBackendSentryRelease,
} = require("./sentry-backend-release.js");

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
const REPO = "Fezze07/JustUS";
const ORG = "justus-org";
const PROJECT = "justus-backend";

function runReleaseCli(args, env) {
  return spawnSync(process.execPath, [SCRIPT, ...args], {
    encoding: "utf8",
    env: { ...process.env, ...env },
  });
}

function readWorkflow(file) {
  return fs.readFileSync(file, "utf8").replace(/\r\n/g, "\n");
}

function fakeSentry({
  existing = false,
  createStatus = 0,
  autoStatus = 0,
  localStatus = 0,
  finalizeStatus = 0,
  viewThrows = false,
  autoThrows = false,
} = {}) {
  const calls = [];
  const runSentry = (args) => {
    calls.push(args);
    if (args[0] === "release" && args[1] === "view") {
      if (viewThrows) throw new Error("view network error");
      return {
        status: existing ? 0 : 1,
        stdout: existing ? "release exists" : "",
        stderr: existing ? "" : "release not found",
      };
    }
    if (args[0] === "release" && args[1] === "create") {
      return { status: createStatus, stdout: "", stderr: createStatus ? "create failed" : "" };
    }
    if (args[0] === "release" && args[1] === "set-commits" && args[3] === "--auto") {
      if (autoThrows) throw new Error("auto failed");
      return { status: autoStatus, stdout: "", stderr: autoStatus ? "auto failed" : "" };
    }
    if (args[0] === "release" && args[1] === "set-commits" && args[3] === "--local") {
      return { status: localStatus, stdout: "", stderr: localStatus ? "local failed" : "" };
    }
    if (args[0] === "release" && args[1] === "finalize") {
      return { status: finalizeStatus, stdout: "", stderr: finalizeStatus ? "finalize failed" : "" };
    }
    throw new Error(`unexpected sentry args: ${args.join(" ")}`);
  };
  return { calls, runSentry };
}

test("release identifier uses exact full commit SHA and rejects invalid values", () => {
  assert.equal(
    sentryBackendReleaseFor(FULL_SHA),
    `justus-backend@${FULL_SHA}`,
  );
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

test("release-id CLI writes GITHUB_OUTPUT and fails without output on invalid SHA", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "justus-sentry-release-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const outputPath = path.join(dir, "github-output.txt");
  const result = runReleaseCli(["release-id"], {
    GITHUB_SHA: FULL_SHA,
    GITHUB_OUTPUT: outputPath,
  });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout, `justus-backend@${FULL_SHA}\n`);
  assert.equal(
    fs.readFileSync(outputPath, "utf8"),
    `release=justus-backend@${FULL_SHA}\n`,
  );

  for (const sha of ["", "abc123", `${FULL_SHA}0`]) {
    const output = path.join(dir, `output-${sha.length}.txt`);
    const invalid = runReleaseCli(["release-id"], {
      GITHUB_SHA: sha,
      GITHUB_OUTPUT: output,
    });
    assert.notEqual(invalid.status, 0);
    assert.match(invalid.stderr, /40-character lowercase hexadecimal/);
    assert.equal(fs.existsSync(output), false);
  }
});

test("creates, associates and finalizes a new release in order", () => {
  const { calls, runSentry } = fakeSentry();
  const result = createBackendSentryRelease({
    commitSha: FULL_SHA,
    organization: ORG,
    project: PROJECT,
    repository: REPO,
    runSentry,
  });
  const releaseRef = `${ORG}/justus-backend@${FULL_SHA}`;

  assert.deepEqual(result, {
    release: `justus-backend@${FULL_SHA}`,
    releaseRef,
    created: true,
    commitAssociation: "auto",
  });
  assert.deepEqual(calls, [
    ["release", "view", releaseRef],
    [
      "release",
      "create",
      releaseRef,
      "--project",
      PROJECT,
      "--ref",
      "main",
      "--url",
      `https://github.com/${REPO}/commit/${FULL_SHA}`,
    ],
    ["release", "set-commits", releaseRef, "--auto"],
    ["release", "finalize", releaseRef],
  ]);
});

test("reuses an existing release idempotently on retry", () => {
  const { calls, runSentry } = fakeSentry({ existing: true });
  const releaseRef = `${ORG}/justus-backend@${FULL_SHA}`;

  for (let attempt = 0; attempt < 2; attempt++) {
    const result = createBackendSentryRelease({
      commitSha: FULL_SHA,
      organization: ORG,
      project: PROJECT,
      repository: REPO,
      runSentry,
    });
    assert.equal(result.created, false);
    assert.equal(result.releaseRef, releaseRef);
  }

  assert.equal(
    calls.filter((args) => args[1] === "create").length,
    0,
  );
  assert.equal(
    calls.filter((args) => args[1] === "set-commits").length,
    2,
  );
  assert.equal(
    calls.filter((args) => args[1] === "finalize").length,
    2,
  );
});

test("commit association falls back to local history when auto fails", () => {
  for (const failure of [{ autoStatus: 1 }, { autoThrows: true }]) {
    const { calls, runSentry } = fakeSentry(failure);
    const result = createBackendSentryRelease({
      commitSha: FULL_SHA,
      organization: ORG,
      project: PROJECT,
      repository: REPO,
      runSentry,
    });
    assert.equal(result.commitAssociation, "local");
    const localCall = calls.find(
      (args) => args[1] === "set-commits" && args[3] === "--local",
    );
    assert.deepEqual(localCall, [
      "release",
      "set-commits",
      `${ORG}/justus-backend@${FULL_SHA}`,
      "--local",
    ]);
    assert.deepEqual(calls.at(-1), [
      "release",
      "finalize",
      `${ORG}/justus-backend@${FULL_SHA}`,
    ]);
  }
});

test("each release operation failure throws and prevents later operations", () => {
  assert.throws(
    () =>
      createBackendSentryRelease({
        commitSha: FULL_SHA,
        organization: ORG,
        project: PROJECT,
        repository: REPO,
        runSentry: fakeSentry({ createStatus: 1 }).runSentry,
      }),
    /Sentry release create failed/,
  );

  const viewFailure = fakeSentry({ viewThrows: true });
  assert.throws(
    () =>
      createBackendSentryRelease({
        commitSha: FULL_SHA,
        organization: ORG,
        project: PROJECT,
        repository: REPO,
        runSentry: viewFailure.runSentry,
      }),
    /view network error/,
  );
  assert.equal(viewFailure.calls.length, 1);

  const localFailure = fakeSentry({ autoStatus: 1, localStatus: 1 });
  assert.throws(
    () =>
      createBackendSentryRelease({
        commitSha: FULL_SHA,
        organization: ORG,
        project: PROJECT,
        repository: REPO,
        runSentry: localFailure.runSentry,
      }),
    /commit association failed/,
  );
  assert.equal(
    localFailure.calls.some((args) => args[1] === "finalize"),
    false,
  );

  const finalizeFailure = fakeSentry({ finalizeStatus: 1 });
  assert.throws(
    () =>
      createBackendSentryRelease({
        commitSha: FULL_SHA,
        organization: ORG,
        project: PROJECT,
        repository: REPO,
        runSentry: finalizeFailure.runSentry,
      }),
    /finalize failed/,
  );
});

test("workflow only creates the Sentry release and leaves deployment to the GitHub webhook", () => {
  const workflow = readWorkflow(WORKFLOW);
  assert.match(workflow, /^on:\n  push:\n    branches: \[main\]$/m);
  assert.doesNotMatch(workflow, /pull_request:|workflow_dispatch:/);
  assert.match(workflow, /^permissions:\n  contents: read$/m);
  assert.match(workflow, /cancel-in-progress: false/);
  assert.match(workflow, /ref: \$\{\{ github\.sha \}\}/);
  assert.match(workflow, /fetch-depth: 0/);
  assert.match(workflow, /persist-credentials: false/);

  const versions = [
    ...workflow.matchAll(/@sentry\/cli@([0-9]+\.[0-9]+\.[0-9]+)/g),
  ];
  assert.equal(versions.length, 1);
  assert.equal(versions[0][1], "4.8.0");
  assert.match(
    workflow,
    /SENTRY_PROJECT: \$\{\{ vars\.SENTRY_BACKEND_PROJECT \}\}/,
  );
  assert.doesNotMatch(workflow, /vars\.SENTRY_PROJECT/);
  assert.match(workflow, /sentry-backend-release\.js release-id/);
  assert.match(workflow, /sentry-backend-release\.js create-release/);

  for (const forbidden of [
    /ssh/i,
    /BACKEND_DEPLOY_DIR/,
    /BACKEND_DEPLOY_SCRIPT/,
    /JUSTUS_DATA_DIR/,
    /BACKEND_HEALTH_URL/,
    /npm ci/,
    /pm2 restart/,
    /deploy-backend-remote/,
    /health-check/,
    /register-deploy/,
    /git ls-remote/,
    /git rev-parse/,
  ]) {
    assert.doesNotMatch(workflow, forbidden);
  }
});

test("validation workflow runs the new release tooling tests", () => {
  const workflow = readWorkflow(VALIDATE_WORKFLOW);
  assert.match(
    workflow,
    /^      - run: node --test scripts\/release\/release-android\.test\.js scripts\/release\/sentry-backend-release\.test\.js$/m,
  );
});
