const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("fs");
const os = require("os");
const path = require("path");
const { spawnSync } = require("child_process");

const {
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
} = require("./release-android.js");

const ROOT_DIR = path.resolve(__dirname, "..", "..");
const RELEASE_SCRIPT = path.join(__dirname, "release-android.js");
const REMOTE_SCRIPT = path.join(__dirname, "update-app-version-remote.js");
const REPO = "Fezze07/JustUS";
const PUBSPEC = "name: justus\nversion: 1.0.1+2\n";
const SHA256 = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

function validInput(overrides = {}) {
  return {
    ref: "refs/heads/dev",
    repository: REPO,
    minBuild: "1",
    forceUpdate: "false",
    changelog: "Fixed crash",
    pubspecText: PUBSPEC,
    ...overrides,
  };
}

function sampleMetadata(overrides = {}) {
  return {
    version: "1.0.1",
    build: 2,
    min_build: 1,
    force_update: false,
    apk_url: `https://github.com/${REPO}/releases/download/v1.0.1/justus.apk`,
    changelog: "Fixed crash",
    sha256: SHA256,
    ...overrides,
  };
}

function makeDataDir(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "justus-release-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const versions = path.join(dir, "versions");
  fs.mkdirSync(versions, { recursive: true });
  return { dir, versions, target: path.join(versions, "app_version.json") };
}

function runRemote(payload) {
  return spawnSync(process.execPath, [REMOTE_SCRIPT], {
    input: typeof payload === "string" ? payload : JSON.stringify(payload),
    encoding: "utf8",
  });
}

function runReleaseCli(args, env) {
  return spawnSync(process.execPath, [RELEASE_SCRIPT, ...args], {
    encoding: "utf8",
    env: { ...process.env, ...env },
  });
}

test("branch must be dev", () => {
  assert.equal(validateBranch("refs/heads/dev"), "dev");
  assert.equal(validateBranch("dev"), "dev");
  for (const ref of [
    "refs/heads/main",
    "main",
    "refs/heads/feature/dev",
    "refs/tags/v1.0.1",
    "",
    undefined,
  ]) {
    assert.throws(() => validateBranch(ref), /dev branch/);
    assert.throws(
      () => validateRelease(validInput({ ref })),
      /dev branch/,
    );
  }
});

test("parses pubspec version and extracts build number", () => {
  assert.deepEqual(parsePubspecVersion("name: justus\nversion: 1.0.1+2\n"), {
    versionName: "1.0.1",
    buildNumber: 2,
  });
  assert.deepEqual(parsePubspecVersion("version: 1.0.2+3 # release\n"), {
    versionName: "1.0.2",
    buildNumber: 3,
  });
  const actual = parsePubspecVersion(
    fs.readFileSync(path.join(ROOT_DIR, "Flutter", "pubspec.yaml"), "utf8"),
  );
  assert.match(actual.versionName, /^[0-9]+\.[0-9]+\.[0-9]+$/);
  assert.ok(Number.isInteger(actual.buildNumber) && actual.buildNumber >= 1);
  for (const text of [
    "name: justus\n",
    "version:\n",
    "version: 1.0\n",
    "version: 1.0.0\n",
    "version: 1.0.0+\n",
    "version: 1.0.0+abc\n",
    "version: a.b.c+1\n",
    "version: 1.0.0+0\n",
    "version: 1.0.0-1+2\n",
  ]) {
    assert.throws(() => parsePubspecVersion(text));
  }
});

test("tag uses versionName only and Sentry release uses versionName plus build", () => {
  assert.equal(tagFor("1.0.1"), "v1.0.1");
  assert.equal(tagFor("1.0.2"), "v1.0.2");
  assert.equal(tagFor("1.0.3"), "v1.0.3");

  const first = validateRelease(
    validInput({
      pubspecText: "version: 1.0.1+2\n",
      forceUpdate: "true",
    }),
  );
  assert.equal(first.versionName, "1.0.1");
  assert.equal(first.buildNumber, 2);
  assert.equal(first.tag, "v1.0.1");
  assert.equal(first.sentryRelease, "justus-flutter@1.0.1+2");
  assert.equal(first.sentryDist, "2");

  const second = validateRelease(
    validInput({ pubspecText: "version: 1.0.2+3\n" }),
  );
  assert.equal(second.tag, "v1.0.2");
  assert.equal(second.sentryRelease, "justus-flutter@1.0.2+3");
  assert.equal(second.sentryDist, "3");

  assert.equal(sentryReleaseFor("2.0.0", 10), "justus-flutter@2.0.0+10");
  assert.equal(sentryDistFor(10), "10");
  const url = new URL(apkUrlFor(REPO, "v1.0.1"));
  assert.equal(url.pathname, "/Fezze07/JustUS/releases/download/v1.0.1/justus.apk");
  assert.equal(url.pathname.split("/").pop(), "justus.apk");
});

test("min_build validation rejects negative, non-integer and greater than build", () => {
  assert.equal(parseMinBuild("0", 2), 0);
  assert.equal(parseMinBuild("2", 2), 2);
  for (const value of [
    "-1",
    "1.5",
    "1.0",
    "abc",
    "",
    "+1",
    " 1",
    "1 ",
    "01x",
    undefined,
  ]) {
    assert.throws(() => parseMinBuild(value, 2), /min_build/);
  }
  assert.throws(() => parseMinBuild("3", 2), /exceeds build number/);
  assert.throws(
    () => validateRelease(validInput({ minBuild: "3" })),
    /exceeds build number/,
  );
  assert.equal(
    validateRelease(validInput({ minBuild: "2" })).metadata.min_build,
    2,
  );
});

test("force_update preserves both booleans without stringification or defaulting", () => {
  for (const [input, expected] of [
    ["true", true],
    ["false", false],
    [true, true],
    [false, false],
  ]) {
    const result = validateRelease(validInput({ forceUpdate: input }));
    assert.equal(result.forceUpdate, expected);
    assert.equal(typeof result.forceUpdate, "boolean");
    assert.equal(result.metadata.force_update, expected);
    assert.equal(typeof result.metadata.force_update, "boolean");
  }
  for (const value of ["", "TRUE", "FALSE", "1", "0", "yes", undefined]) {
    assert.throws(() => parseForceUpdate(value), /force_update/);
    assert.throws(
      () => validateRelease(validInput({ forceUpdate: value })),
      /force_update/,
    );
  }
});

test("changelog rejects empty and whitespace-only values and preserves input", () => {
  assert.equal(validateChangelog("  Fixed crash\n"), "  Fixed crash\n");
  for (const value of ["", " ", "\n\t  ", undefined, null]) {
    assert.throws(() => validateChangelog(value), /changelog/);
    assert.throws(
      () => validateRelease(validInput({ changelog: value })),
      /changelog/,
    );
  }
  const changelog = "  Line one\nLine two  ";
  assert.equal(
    validateRelease(validInput({ changelog })).metadata.changelog,
    changelog,
  );
});

test("generated metadata matches schema and dispatch values exactly", () => {
  const changelog = "New release notes";
  const result = validateRelease(
    validInput({
      minBuild: "1",
      forceUpdate: "true",
      changelog,
    }),
  );
  const metadata = attachSha256(result.metadata, SHA256);
  assert.deepEqual(Object.keys(metadata), [
    "version",
    "build",
    "min_build",
    "force_update",
    "apk_url",
    "changelog",
    "sha256",
  ]);
  assert.deepEqual(metadata, {
    version: "1.0.1",
    build: 2,
    min_build: 1,
    force_update: true,
    apk_url: `https://github.com/${REPO}/releases/download/v1.0.1/justus.apk`,
    changelog,
    sha256: SHA256,
  });
  assert.equal(typeof metadata.version, "string");
  assert.equal(typeof metadata.build, "number");
  assert.equal(typeof metadata.min_build, "number");
  assert.equal(typeof metadata.force_update, "boolean");
  assert.equal(typeof metadata.apk_url, "string");
  assert.equal(typeof metadata.changelog, "string");
  assert.equal(typeof metadata.sha256, "string");

  const falseResult = buildMetadata({
    versionName: "1.0.2",
    buildNumber: 3,
    minBuild: 0,
    forceUpdate: false,
    apkUrl: apkUrlFor(REPO, "v1.0.2"),
    changelog: "Other notes",
  });
  assert.equal(falseResult.build, 3);
  assert.equal(falseResult.min_build, 0);
  assert.equal(falseResult.force_update, false);
});

test("validate CLI writes exact metadata and GitHub outputs for both force_update values", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "justus-validate-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const actualVersion = parsePubspecVersion(
    fs.readFileSync(path.join(ROOT_DIR, "Flutter", "pubspec.yaml"), "utf8"),
  );

  for (const forceUpdate of ["false", "true"]) {
    const metadataPath = path.join(dir, `release-${forceUpdate}`, "app_version.json");
    const outputPath = path.join(dir, `github-output-${forceUpdate}.txt`);
    const result = runReleaseCli(["validate", "--metadata-out", metadataPath], {
      GITHUB_REF: "refs/heads/dev",
      GITHUB_REPOSITORY: REPO,
      MIN_BUILD: "0",
      FORCE_UPDATE: forceUpdate,
      CHANGELOG: "  Input changelog  ",
      GITHUB_OUTPUT: outputPath,
    });
    assert.equal(result.status, 0, result.stderr);

    const metadata = JSON.parse(fs.readFileSync(metadataPath, "utf8"));
    const tag = `v${actualVersion.versionName}`;
    assert.deepEqual(metadata, {
      version: actualVersion.versionName,
      build: actualVersion.buildNumber,
      min_build: 0,
      force_update: forceUpdate === "true",
      apk_url: `https://github.com/${REPO}/releases/download/${tag}/justus.apk`,
      changelog: "  Input changelog  ",
    });
    assert.equal(typeof metadata.build, "number");
    assert.equal(typeof metadata.min_build, "number");
    assert.equal(typeof metadata.force_update, "boolean");

    const outputs = fs.readFileSync(outputPath, "utf8");
    for (const expected of [
      `version_name=${actualVersion.versionName}`,
      `build_number=${actualVersion.buildNumber}`,
      `tag=${tag}`,
      `apk_url=https://github.com/${REPO}/releases/download/${tag}/justus.apk`,
      `sentry_release=justus-flutter@${actualVersion.versionName}+${actualVersion.buildNumber}`,
      `sentry_dist=${actualVersion.buildNumber}`,
    ]) {
      assert.match(outputs, new RegExp(`^${expected.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}$`, "m"));
    }
  }

  const rejectedMetadata = path.join(dir, "rejected", "app_version.json");
  const rejected = runReleaseCli(["validate", "--metadata-out", rejectedMetadata], {
    GITHUB_REF: "refs/heads/main",
    GITHUB_REPOSITORY: REPO,
    MIN_BUILD: "0",
    FORCE_UPDATE: "false",
    CHANGELOG: "Notes",
  });
  assert.notEqual(rejected.status, 0);
  assert.equal(fs.existsSync(rejectedMetadata), false);

  const rejectedInput = runReleaseCli(["validate", "--metadata-out", rejectedMetadata], {
    GITHUB_REF: "refs/heads/dev",
    GITHUB_REPOSITORY: REPO,
    MIN_BUILD: "-1",
    FORCE_UPDATE: "false",
    CHANGELOG: "Notes",
  });
  assert.notEqual(rejectedInput.status, 0);
  assert.equal(fs.existsSync(rejectedMetadata), false);
});

test("tag and release retries are idempotent and reject conflicting tags", () => {
  assert.equal(
    evaluateExistingTag({ tag: "v1.0.1", headSha: "aaa", existingSha: null }),
    "create",
  );
  assert.equal(
    evaluateExistingTag({ tag: "v1.0.1", headSha: "aaa", existingSha: "aaa" }),
    "reuse",
  );
  assert.throws(
    () =>
      evaluateExistingTag({
        tag: "v1.0.1",
        headSha: "aaa",
        existingSha: "bbb",
      }),
    /already exists/,
  );

  const fakeGh = ({ tagSha, release, tagFailure, releaseFailure }) => (args) => {
    const endpoint = args[1];
    if (endpoint.includes("/commits/")) {
      if (tagFailure) return tagFailure;
      if (!tagSha) {
        return {
          status: 1,
          stdout: '{"message":"No commit found for SHA: v1.0.1 (HTTP 422)"}',
          stderr: "gh: No commit found for SHA: v1.0.1 (HTTP 422)",
        };
      }
      return { status: 0, stdout: JSON.stringify({ sha: tagSha }), stderr: "" };
    }
    if (endpoint.includes("/releases/tags/")) {
      if (releaseFailure) return releaseFailure;
      if (!release) {
        return { status: 1, stdout: "", stderr: "HTTP 404: Not Found" };
      }
      return {
        status: 0,
        stdout: JSON.stringify({ tag_name: release.tagName || "v1.0.1" }),
        stderr: "",
      };
    }
    throw new Error(`unexpected endpoint ${endpoint}`);
  };

  const base = { repo: REPO, tag: "v1.0.1", headSha: "aaa" };
  assert.deepEqual(
    checkTag({ ...base, runGh: fakeGh({}) }),
    { tagAction: "create", releaseExists: false },
  );
  assert.deepEqual(
    checkTag({ ...base, runGh: fakeGh({ tagSha: "aaa" }) }),
    { tagAction: "reuse", releaseExists: false },
  );
  assert.deepEqual(
    checkTag({
      ...base,
      runGh: fakeGh({ tagSha: "aaa", release: {} }),
    }),
    { tagAction: "reuse", releaseExists: true },
  );
  assert.throws(
    () => checkTag({ ...base, runGh: fakeGh({ tagSha: "bbb" }) }),
    /already exists at bbb/,
  );
  assert.throws(
    () =>
      checkTag({
        ...base,
        runGh: fakeGh({ tagSha: "bbb", release: {} }),
      }),
    /already exists at bbb/,
  );
  assert.throws(
    () => checkTag({ ...base, runGh: fakeGh({ release: {} }) }),
    /exists without a matching tag/,
  );
  assert.throws(
    () =>
      checkTag({
        ...base,
        runGh: fakeGh({
          tagFailure: { status: 1, stdout: "", stderr: "HTTP 500" },
        }),
      }),
    /Failed to check tag/,
  );
});

test("remote update writes exact app_version.json path and preserves field types", (t) => {
  const { dir, versions, target } = makeDataDir(t);
  const old = `${JSON.stringify({ version: "0.9.0", build: 9 }, null, 2)}\n`;
  fs.writeFileSync(target, old);
  const sentinelPath = path.join(dir, "app.json");
  fs.writeFileSync(sentinelPath, "sentinel");

  for (const [forceUpdate, build, minBuild] of [
    [false, 2, 1],
    [true, 3, 2],
  ]) {
    const metadata = sampleMetadata({
      build,
      min_build: minBuild,
      force_update: forceUpdate,
      apk_url: `https://github.com/${REPO}/releases/download/v1.0.1/justus.apk`,
      changelog: `Notes ${forceUpdate}`,
    });
    const result = runRemote({ dataDir: dir, metadata });
    assert.equal(result.status, 0, result.stderr);
    const updated = JSON.parse(fs.readFileSync(target, "utf8"));
    assert.deepEqual(updated, metadata);
    assert.equal(typeof updated.version, "string");
    assert.equal(typeof updated.build, "number");
    assert.equal(typeof updated.min_build, "number");
    assert.equal(typeof updated.force_update, "boolean");
    assert.equal(typeof updated.apk_url, "string");
    assert.equal(typeof updated.changelog, "string");
    assert.equal(updated.force_update, forceUpdate);
    assert.equal(fs.readFileSync(sentinelPath, "utf8"), "sentinel");
    assert.equal(
      fs.existsSync(path.join(versions, "app.json")),
      false,
    );
    assert.deepEqual(fs.readdirSync(versions), ["app_version.json"]);
  }
});

test("remote validation failures and interrupted uploads leave old metadata intact", (t) => {
  const { dir, versions, target } = makeDataDir(t);
  const old = '{\n  "version": "0.9.0",\n  "build": 9,\n  "min_build": 0,\n  "force_update": false,\n  "apk_url": "https://github.com/Fezze07/JustUS/releases/download/v0.9.0/justus.apk",\n  "changelog": "old"\n}\n';
  fs.writeFileSync(target, old);
  const oldBuffer = Buffer.from(old);

  const base = sampleMetadata();
  const invalidMetadata = [
    { ...base, build: "2" },
    { ...base, min_build: "1" },
    { ...base, min_build: 5 },
    { ...base, force_update: "false" },
    { ...base, force_update: 0 },
    { ...base, version: "" },
    { ...base, apk_url: "http://github.com/a/b/releases/download/v1/justus.apk" },
    { ...base, apk_url: "https://github.com/a/b/releases/download/v1/other.apk" },
    { ...base, changelog: "   " },
    { version: "1.0.1", build: 2 },
    { ...base, extra: true },
    null,
  ];

  for (const metadata of invalidMetadata) {
    const result = runRemote({ dataDir: dir, metadata });
    assert.notEqual(result.status, 0, JSON.stringify(metadata));
    assert.ok(fs.readFileSync(target).equals(oldBuffer));
    assert.deepEqual(fs.readdirSync(versions), ["app_version.json"]);
  }

  const relativeDir = runRemote({ dataDir: "relative", metadata: base });
  assert.notEqual(relativeDir.status, 0);
  assert.ok(fs.readFileSync(target).equals(oldBuffer));

  const payload = JSON.stringify({ dataDir: dir, metadata: base });
  for (const truncated of [
    payload.slice(0, Math.floor(payload.length / 2)),
    "{",
    "",
    "not json",
  ]) {
    const result = runRemote(truncated);
    assert.notEqual(result.status, 0);
    assert.ok(fs.readFileSync(target).equals(oldBuffer));
    assert.deepEqual(fs.readdirSync(versions), ["app_version.json"]);
  }
});

test("remote update fails cleanly without versions directory", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "justus-release-empty-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const result = runRemote({ dataDir: dir, metadata: sampleMetadata() });
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /versions directory/);
  assert.equal(fs.existsSync(path.join(dir, "app_version.json")), false);
});

test("payload CLI combines data directory with validated metadata", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "justus-payload-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const metadataPath = path.join(dir, "app_version.json");
  const metadata = sampleMetadata();
  fs.writeFileSync(metadataPath, JSON.stringify(metadata));
  const result = runReleaseCli(["payload", metadataPath], {
    JUSTUS_DATA_DIR: dir,
  });
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(JSON.parse(result.stdout), {
    dataDir: dir,
    metadata,
  });
  const missing = runReleaseCli(["payload", metadataPath], {
    JUSTUS_DATA_DIR: "",
  });
  assert.notEqual(missing.status, 0);
});

test("validateInputs returns validated values without coercing types", () => {
  assert.deepEqual(
    validateInputs({
      minBuild: "1",
      forceUpdate: "false",
      changelog: "Line",
      buildNumber: 2,
    }),
    { minBuild: 1, forceUpdate: false, changelog: "Line" },
  );
  assert.throws(() => parseForceUpdate(undefined), /force_update/);
});

test("sha256 validation requires a lowercase 64-character hex digest", () => {
  assert.equal(parseSha256(SHA256), SHA256);
  for (const value of [
    undefined,
    null,
    "",
    "a".repeat(63),
    "a".repeat(65),
    "A".repeat(64),
    "g".repeat(64),
    ` ${SHA256}`,
    123,
  ]) {
    assert.throws(() => parseSha256(value), /sha256/);
  }

  const { sha256: ignored, ...legacy } = sampleMetadata();
  assert.throws(
    () => validateMetadata(legacy),
    /missing field sha256/,
  );
  assert.throws(
    () => validateMetadata(sampleMetadata({ sha256: "A".repeat(64) })),
    /sha256/,
  );
  assert.deepEqual(attachSha256(legacy, SHA256), sampleMetadata());
  assert.throws(() => attachSha256(legacy, "bad"), /sha256/);
});

test("attach-sha256 merges the digest and payload rejects old or malformed metadata", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "justus-sha256-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const metadataPath = path.join(dir, "app_version.json");
  const { sha256: ignored, ...base } = sampleMetadata();
  fs.writeFileSync(metadataPath, JSON.stringify(base));

  const missing = runReleaseCli(["payload", metadataPath], {
    JUSTUS_DATA_DIR: dir,
  });
  assert.notEqual(missing.status, 0);
  assert.match(missing.stderr, /sha256/);

  const attached = runReleaseCli(["attach-sha256", metadataPath, SHA256]);
  assert.equal(attached.status, 0, attached.stderr);
  assert.deepEqual(JSON.parse(fs.readFileSync(metadataPath, "utf8")), sampleMetadata());

  const payload = runReleaseCli(["payload", metadataPath], {
    JUSTUS_DATA_DIR: dir,
  });
  assert.equal(payload.status, 0, payload.stderr);
  assert.deepEqual(JSON.parse(payload.stdout), {
    dataDir: dir,
    metadata: sampleMetadata(),
  });

  const malformed = runReleaseCli(["attach-sha256", metadataPath, "bad"]);
  assert.notEqual(malformed.status, 0);
  assert.match(malformed.stderr, /sha256/);
  assert.deepEqual(JSON.parse(fs.readFileSync(metadataPath, "utf8")), sampleMetadata());
});

test("remote writer rejects missing or malformed sha256 and keeps old metadata", (t) => {
  const { dir, versions, target } = makeDataDir(t);
  const old = `${JSON.stringify(sampleMetadata({ sha256: undefined }), null, 2)}\n`;
  fs.writeFileSync(target, old);
  const oldBuffer = Buffer.from(old);
  const { sha256: ignored, ...missing } = sampleMetadata();

  for (const metadata of [
    missing,
    sampleMetadata({ sha256: undefined }),
    sampleMetadata({ sha256: "A".repeat(64) }),
    sampleMetadata({ sha256: "a".repeat(63) }),
    sampleMetadata({ sha256: "g".repeat(64) }),
    sampleMetadata({ sha256: 123 }),
  ]) {
    const result = runRemote({ dataDir: dir, metadata });
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /sha256/);
    assert.ok(fs.readFileSync(target).equals(oldBuffer));
    assert.deepEqual(fs.readdirSync(versions), ["app_version.json"]);
  }
});
