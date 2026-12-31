#!/usr/bin/env node
// Fails if the tracked repo drifts back to non-Android app platform support.
const { execFileSync } = require("node:child_process");
const fs = require("node:fs");

const ROOT = process.cwd();
const PLATFORM_DIRS = ["ios", "macos", "windows", "linux", "web"];
const EXCLUDED_PATHS = [
  /^docs\/fixing-phase-log\.md$/,
  /^todo\.md$/,
  /^\.agents\/skills\/archive-fix-item\/references\/log-format\.md$/,
  /^Flutter\/pubspec\.lock$/,
  /^Backend\/package-lock\.json$/,
  /^package-lock\.json$/,
  /^Flutter\/lib\/core\/localization\/generated\//,
  /^Flutter\/android\/gradlew(?:\.bat)?$/,
];
const FORBIDDEN = [
  /(?<![A-Za-z])iOS(?![A-Za-z])/,
  /\b(?:iPhone|iPad|macOS|Darwin|APNs|Fuchsia|NoopApkInstaller|GoogleService-Info)\b/,
  /(?<![A-Za-z])(?:Windows|Linux)(?![A-Za-z])/,
  /\bapns\b/,
  /\bios\s*:/,
  /['"]ios['"]/,
  /\.ios\b/,
  /TargetPlatform\.(?:iOS|windows|macOS|linux|fuchsia)/,
  /arrow_(?:forward|back)_ios/,
  /\bkIsWeb\b/,
  /\b(?:Darwin|Windows|Linux|Web)(?:Options|Config)\b/,
];
// Required plugin signatures or host/CI tooling, not app platform support.
const ALLOWED_LINES = [
  {
    file: /^Flutter\/lib\/core\/media\/compression_service\.dart$/,
    line: /^\s*ios: IOSConfig\($/,
    reason: "light_compressor_v2 compressVideo requires ios config",
  },
  {
    file: /^Flutter\/test\/test_helpers\/fake_file_picker\.dart$/,
    line: /^\s*(?:Darwin|Windows|Linux|Web)Options /,
    reason: "FilePickerPlatform.saveFile override signature",
  },
  {
    file: /^\.github\/workflows\/.+\.yml$/,
    line: /^\s*runs-on: windows-latest$/,
    reason: "CI runner host (pdfx has no Linux implementation)",
  },
  {
    file: /^scripts\/ci\/test-all\.sh$/,
    line: /.*/,
    reason: "developer host shell script (WSL/Git Bash/Linux/macOS)",
  },
  {
    file: /^\.agents\/skills\/testing-implementation\/SKILL\.md$/,
    line: /.*/,
    reason: "testing skill documents host shell/CI tooling",
  },
  {
    file: /^\.gitattributes$/,
    line: /.*/,
    reason: "Windows CRLF checkout tooling setting",
  },
  {
    file: /^README\.md$/,
    line: /^- Automated gate: .*windows-latest/,
    reason: "CI runner host for Flutter job",
  },
];

function listTrackedFiles() {
  return execFileSync("git", ["ls-files", "-z"], { cwd: ROOT, encoding: "utf8" })
    .split("\0")
    .filter(Boolean);
}

function isExcluded(path) {
  return EXCLUDED_PATHS.some((pattern) => pattern.test(path));
}

function isAllowed(path, line) {
  return ALLOWED_LINES.some(
    (entry) => entry.file.test(path) && entry.line.test(line)
  );
}

const findings = [];

for (const dir of PLATFORM_DIRS) {
  const rel = `Flutter/${dir}`;
  if (fs.existsSync(`${ROOT}/${rel}`)) {
    findings.push(`${rel}: platform target directory exists`);
  }
}

for (const path of listTrackedFiles()) {
  if (isExcluded(path)) continue;
  if (/^Flutter\/(?:ios|macos|windows|linux|web)\//.test(path)) {
    findings.push(`${path}: tracked non-Android platform target file`);
    continue;
  }
  let content;
  try {
    content = fs.readFileSync(`${ROOT}/${path}`, "utf8");
  } catch {
    continue;
  }
  if (content.includes("\0")) continue;
  const lines = content.split(/\r?\n/);
  lines.forEach((line, index) => {
    if (isAllowed(path, line)) return;
    if (FORBIDDEN.some((pattern) => pattern.test(line))) {
      findings.push(`${path}:${index + 1}: ${line.trim()}`);
    }
  });
}

if (findings.length) {
  console.error("Non-Android platform support references found:");
  for (const finding of findings) console.error(`  ${finding}`);
  process.exit(1);
}
console.log("Android-only check passed: no non-Android platform support references.");
