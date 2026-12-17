# JustUS — Fixing Phase · Master Todo List

> **Purpose**: the live worklist for verified defects. Previously archived closed work is recorded in [`docs/fixing-phase-log.md`](docs/fixing-phase-log.md) (§ Outcome by phase, § Item index, § Decisions of record).
> **This file is tracked and committed with each fix.** Rules for working an item: `.agents/skills/fix-workflow/SKILL.md`.
> **How to use**: tick `[ ]` → `[x]` as you complete an item. Each item lists the source doc(s), target `file:line`, the exact defect, the concrete fix and acceptance criteria.
>
> **Priority tags**:
> - 🔴 `CRITICAL` — breaks core flows or leaks data for real users
> - 🟠 `HIGH` — significant functional defect / security gap
> - 🟡 `MEDIUM` — degraded UX / correctness under specific conditions
> - 🟢 `LOW` — cleanup, dead code, docs, test coverage

**Latest audit baseline (2026-11-24, branch `dev`)**: Flutter analysis clean and **439 tests passed**; `Backend/npm test` **305 passed / 27 suites**, lint 0 errors / 4 warnings; backend syntax and circular-dependency checks passed; duplication scan exited 0 (with reported clones). `npm run validate` could not start in this Windows PowerShell environment because `bash` is unavailable. SQL scripts were not run locally (no `bash` or `psql`); read-only checks against the linked Supabase project are documented in the audit. The Android debug build did not complete with the installed JDK 26; a build on the CI's JDK 21 and a signed release build remain unverified.

---

## Phase 0 — Ground truth & safety net

- [ ] **0.1 Re-run the baseline before touching anything**
  - Commands: `cd Flutter && flutter analyze && flutter test`; `cd Backend && npm test && npm run check && npm run madge:circular`; root `npm run scan:duplicates`.
  - `npm run validate` currently stops before checks on this Windows host because it invokes `bash`; SQL tests were not run locally.
  - Acceptance: the baseline is reproducible in the chosen CI environment, including SQL tests, and any runner limitations are resolved or documented.

- [ ] **0.2 Confirm the migration/apply path before any SQL item**
  - `supabase/schemas/**` is the source of truth; there are no tracked migrations. Applying a schema change means `npx supabase@3.5.0 db query --remote --yes --file <script>.sql` (fix-workflow §1.9).
  - Acceptance: the linked project is reachable, or every Phase 21 item is explicitly left `Unverified` with the query that still needs to run.

# Phase 43 — Fix Flutter/Backend Release Pipeline and Version Publishing

### 43.1 Configure and validate GitHub Actions release inputs (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-16, on `dev`)** — Configured the repository secrets and variables with `gh` (names checked with `gh secret list` / `gh variable list`): secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`, `SSH_PRIVATE_KEY`, `SSH_KNOWN_HOSTS`, `SSH_HOST`, `SSH_PORT`, `SSH_USER`, `JUSTUS_DATA_DIR`, `SENTRY_AUTH_TOKEN`; variables `SENTRY_ORG`, `SENTRY_FLUTTER_PROJECT`, `SENTRY_BACKEND_PROJECT`, `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `TURNSTILE_PUB_SITE_KEY`. Decision: the SSH connection values and `JUSTUS_DATA_DIR` are stored as secrets rather than variables because the repository is public and `vars` are unmasked and exposed to fork `pull_request` workflows; only public client configuration (Supabase, Turnstile) and Sentry slugs stay variables. Added `scripts/generate-release-env.sh`, whose key list comes from the `dotenv.env[...]` census in `Flutter/lib` (`SUPABASE_ANON_KEY`, `SUPABASE_URL`, `TURNSTILE_PUB_SITE_KEY`), failing on any missing/empty value by key name, asserting one entry per key with no extras and writing mode 600 without printing values; and `scripts/validate-release-signing.sh`, which Base64-decodes the keystore into a `mktemp -d` cleaned by `trap`, then checks store password and alias with `keytool -list`. `Flutter/.env.example` already documented the three census keys, API origins stay fixed per build mode in `api_config.dart` (removed the `JUSTUS_DEV/PROD_SERVER_ORIGIN` dart-defines on 2026-12-16), and `build.gradle.kts` already rejects a missing/incomplete `key.properties` with no debug fallback and was left unchanged. · **Verification**: Git Bash run of `scripts/generate-release-env.sh` wrote 3 keys and exited 1 without a file on a missing key; `scripts/validate-release-signing.sh` exited 0 for the real keystore/alias and 1 for a wrong alias; `gh secret list` / `gh variable list` show exactly the names above; SSH login to the configured host confirmed `/var/www/justus/JustUS-Data` exists. · **Residual**: workflow reference checks (`vars.SENTRY_FLUTTER_PROJECT` in Flutter workflows, `vars.SENTRY_BACKEND_PROJECT` in Backend workflows, calls to both scripts) can only be asserted once 43.2/43.4 add those workflows; the key password is not validated by `keytool`, the 43.2 Gradle build exercises it.
- **Sources:**
  - `Flutter/pubspec.yaml` — Application version and build number.
  - `Flutter/.env.example` — Required Flutter dotenv keys.
  - `Flutter/lib/main.dart` — Dotenv loading.
  - `Flutter/lib/core/network/supabase_service.dart` — Supabase dotenv consumers.
  - `Flutter/lib/features/auth/captcha_service.dart` — Turnstile dotenv consumer.
  - `Flutter/lib/core/network/api_config.dart` — Per-build-mode API origins fixed in code.
  - `Flutter/android/app/build.gradle.kts` — Android release signing configuration.
  - `.github/workflows/validate.yml` — Existing CI conventions.
- **Files:**
  - GitHub Actions repository secrets and variables.
  - `Flutter/.env.example` (only if the dotenv census identifies missing documented keys).
  - Workflow-focused validation tests or scripts, if needed.
- **Defect:**
  - There is no verified release-ready set of GitHub Actions credentials and configuration for building and publishing a signed APK.
  - The release environment must provide all dotenv values consumed by Flutter, while API origins are fixed per build mode in code rather than dotenv entries.
  - Android signing credentials and Sentry upload credentials must be available without exposing their values.
  - Flutter and Backend use two separate Sentry projects, so their project identifiers must not be shared or confused.
  - Public client configuration values must not be unnecessarily stored as GitHub Actions secrets.
- **Fix:**
  1. Configure these GitHub Actions **secrets**:
     - `ANDROID_KEYSTORE_BASE64`
     - `ANDROID_KEYSTORE_PASSWORD`
     - `ANDROID_KEY_ALIAS`
     - `ANDROID_KEY_PASSWORD`
     - `SENTRY_AUTH_TOKEN`
     - `SSH_PRIVATE_KEY`
     - `SSH_KNOWN_HOSTS`
     - `SSH_HOST`
     - `SSH_PORT`
     - `SSH_USER`
     - `JUSTUS_DATA_DIR`
  2. Configure these GitHub Actions **variables**:
     - `SENTRY_ORG`
     - `SENTRY_FLUTTER_PROJECT`
     - `SENTRY_BACKEND_PROJECT`
     - `SUPABASE_URL`
     - `SUPABASE_ANON_KEY`
     - `TURNSTILE_PUB_SITE_KEY`
  3. Use `SENTRY_FLUTTER_PROJECT` for Flutter release creation, source-map/debug-symbol uploads and other Flutter-specific Sentry operations.
  4. Use `SENTRY_BACKEND_PROJECT` for Backend release tracking and other Backend-specific Sentry operations. Do not use the Flutter project identifier in Backend workflows or vice versa.
  5. Share `SENTRY_ORG` and `SENTRY_AUTH_TOKEN` between the two projects, provided the token has the required permissions for both. Do not expose `SENTRY_AUTH_TOKEN` to the application runtime.
  6. Generate the release `.env` from the exact dotenv keys consumed by the Flutter application. Include:
     - `SUPABASE_URL`, populated from the corresponding GitHub Actions variable.
     - `SUPABASE_ANON_KEY`, populated from the corresponding GitHub Actions variable.
     - `TURNSTILE_PUB_SITE_KEY`, populated from the corresponding GitHub Actions variable.
  7. Perform a repository-wide census of `dotenv.env` reads before finalizing the environment-variable list. Ensure every runtime dotenv consumer is represented in the generated release environment.
  8. Keep API origins out of `.env`: they are fixed per build mode in `lib/core/network/api_config.dart` and take no dart-define overrides.
  9. Keep all credential values masked. Never print secret values, generated `.env` contents, keystore bytes, private keys or signing properties in workflow logs or artifacts. Treat public client configuration as non-secret even though it is supplied through GitHub Actions variables.
  10. Preserve the mandatory release-signing contract in `build.gradle.kts`; do not add a debug-signing fallback.
  11. Validate that all configured secret and variable names match the workflow references and the application's actual configuration consumers. Ensure that Flutter and Backend workflows reference their respective Sentry project variables.
- **Tests:**
  - Add or update a focused validation script/test to assert that every required dotenv key is generated exactly once and that no required key is missing.
  - Validate the generated environment file using key-name checks without printing its values.
  - Validate keystore Base64 decoding and the configured alias with `keytool` in a credential-safe CI step.
  - Verify that a release build fails clearly when a mandatory signing input is absent and never falls back to debug signing.
  - Verify that Flutter Sentry operations reference `SENTRY_FLUTTER_PROJECT` and Backend Sentry operations reference `SENTRY_BACKEND_PROJECT`.
  - Verify that both Sentry project variables and the shared organization/token configuration are correctly referenced by their respective workflows.
  - Run the existing `validate.yml` checks and ensure secrets are absent from logs and test artifacts.
- **Acceptance:**
  - Every runtime dotenv consumer is represented in the generated release environment.
  - API origins remain separate from dotenv configuration.
  - All listed GitHub secrets and variables are configured and referenced by their exact names.
  - Flutter and Backend workflows use their respective Sentry projects without cross-project configuration.
  - The shared Sentry organization and authentication token have the required access to both projects.
  - Public Supabase and Turnstile client configuration is stored in GitHub Actions variables, not secrets.
  - Release signing remains mandatory and uses the configured upload keystore.
  - No credential value is exposed in logs, artifacts or committed files.
  - The new configuration checks and existing CI validation pass.

### 43.2 Build, publish and atomically register a signed Android release (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-16, on `dev`)** — Added `.github/workflows/release-android.yml` (`workflow_dispatch` only; jobs `validate` → `checks` → `build` → `publish`, top-level `contents: read`, `contents: write` only on `publish`, concurrency `release-android-${{ github.ref }}` with `cancel-in-progress: false`). `validate` runs `scripts/release-android.js validate`, which rejects refs other than `dev`, parses `Flutter/pubspec.yaml` `x.y.z+build` (failing on missing/malformed values), validates `min_build` (non-negative integer ≤ build number), preserves `force_update` as boolean `true`/`false` and rejects empty/whitespace `changelog`, then writes `app_version.json` with the exact `versionService.js` fields (`version`, `build`, `min_build`, `force_update`, `apk_url`, `changelog`) and `GITHUB_OUTPUT` values (`tag=v<versionName>` without build number, `sentry_release=justus-flutter@<versionName>+<buildNumber>`, `sentry_dist=<buildNumber>`). `scripts/release-android.js check-tag` makes retries idempotent: an existing tag must resolve to `github.sha` (reuse) or the run fails, and a release is only updated when that tag matches. `checks` mirrors the `validate.yml` Flutter job (hardcoded-string scan, `flutter analyze`, `flutter test`) on `windows-latest`; `build` reconstructs the keystore and `Flutter/android/key.properties` from the `ANDROID_*` secrets under `$RUNNER_TEMP` (mode 600/700, removed in an `if: always()` step together with `Flutter/.env`), calls `scripts/generate-release-env.sh`, builds `flutter build apk --release` with no obfuscation or `--split-debug-info`, copies to `dist/justus.apk`, and verifies the file is non-empty, `apksigner verify` passes, its signer SHA-256 matches the keystore alias certificate and `aapt dump badging` reports the expected `versionName`/`versionCode`. Sentry upload uses `sentry_dart_plugin` 3.7.0 (added to `Flutter/pubspec.yaml`, checked compatible with the installed `sentry_flutter` 10.8.0) with `SENTRY_FLUTTER_PROJECT`, the validation release/dist outputs and `commits=false`; `SentrySetup.init()` now also sets runtime `options.release`/`options.dist` from `PackageInfo` so runtime events match the uploaded release. `publish` reuses or safely updates the GitHub Release for `v<versionName>`, uploads `justus.apk` with `--clobber`, asserts the API `browser_download_url` resolves to `justus.apk` and probes it with `curl`, then pipes a `{dataDir, metadata}` payload over SSH (temp key and `SSH_KNOWN_HOSTS` file mode 600, `StrictHostKeyChecking=yes`, `IdentitiesOnly=yes`, `BatchMode=yes`, single command, cleaned unconditionally) to `scripts/update-app-version-remote.js`, which validates the six fields/types, writes a temp file inside `$JUSTUS_DATA_DIR/versions`, fsyncs, re-validates it, atomically renames over `app_version.json`, reads it back, and leaves the previous metadata intact on any failure while never printing `JUSTUS_DATA_DIR`. `scripts/release-android.test.js` (14 `node:test` cases) covers branch rejection, pubspec parsing, tag/Sentry mapping, `min_build`, `force_update`, `changelog`, metadata shape exactness, CLI outputs, tag/release idempotency and conflict, remote path/field types and validation/truncated-upload failures leaving the old file intact; a `tooling` job in `validate.yml` runs it. Updated `README.md` and `docs/app/architecture/doc.md`. · **Verification**: `node --test scripts/release-android.test.js` 14 passed; `flutter analyze` clean; `flutter test` 853 passed; `flutter build apk --release` with JDK 21 (Android Studio JBR 21.0.10, matching the workflow's Temurin 21) produced a 71,669,025-byte signed APK whose `apksigner` certificate SHA-256 matches the configured keystore alias and which is non-debuggable with `versionCode='1'`, `versionName='1.0.0'`; the real `v1.0.0` tag reported `reuse; release exists: true` from `check-tag`, a mismatched SHA was rejected, and `validate-release-signing.sh` passed with the real keystore. · **Residual**: the workflow can only be dispatched once it exists on the default branch `main`, so no end-to-end GitHub Actions run (Sentry upload, release asset probe, SSH metadata write) was executed from this `dev`-only change; `scripts/update-app-version-remote.js` was tested against local temp directories, not the live server, and the live `app_version.json` was left untouched.
- **Dependencies:**
  - 43.1 — Configure and validate GitHub Actions release inputs.
- **Sources:**
  - `Flutter/pubspec.yaml` — `version: x.y.z+build` source of truth.
  - `Flutter/android/app/build.gradle.kts` — Signed release APK configuration.
  - `Flutter/lib/core/error_handling/sentry_setup.dart` — Existing Sentry initialization and privacy settings.
  - `Backend/services/versionService.js` — Server-side version metadata contract and canonical file path.
  - `.env.example` — `JUSTUS_DATA_DIR` and backend data-directory configuration.
  - `.github/workflows/validate.yml` — Existing CI workflow conventions.
- **Files:**
  - `.github/workflows/release-android.yml` (new).
  - `Flutter/pubspec.yaml` (read version only).
  - `Flutter/lib/core/error_handling/sentry_setup.dart` (release/dist wiring only if required).
  - `Backend/services/versionService.js` (reference only; no backend behavior change).
  - Workflow-focused tests or validation scripts.
- **Defect:**
  - The repository has validation CI but no verified automated signed-APK release pipeline.
  - The release process must publish an APK and update backend version metadata using the exact contract consumed by `versionService.js`.
  - The backend reads `$JUSTUS_DATA_DIR/versions/app_version.json`, not `app.json`; writing the latter would leave the application update endpoint serving stale metadata.
  - Version name and Android build number are separate values and must not be conflated when creating GitHub tags or Sentry release identifiers.
  - Release metadata currently requires explicit values for `min_build`, `force_update` and `changelog`, which must be configurable for each manual workflow execution rather than hardcoded in the workflow.
- **Fix:**
  1. Add a manually triggered `workflow_dispatch` workflow and reject execution unless the selected branch is `dev`.
  2. Define the following required `workflow_dispatch` inputs:
     - `min_build`: numeric input representing the minimum supported application build.
     - `force_update`: boolean input indicating whether the update is mandatory.
     - `changelog`: string input containing the release changelog.
  3. Validate all workflow inputs before starting the build:
     - `min_build` must be a valid non-negative integer and must not exceed the new `buildNumber`.
     - `force_update` must be interpreted as a boolean, preserving both `true` and `false` values correctly.
     - `changelog` must not be empty or contain only whitespace.
     - Fail before building if any input is invalid.
  4. Parse `Flutter/pubspec.yaml` version `x.y.z+build` into:
     - `versionName = x.y.z`
     - `buildNumber = build`
  5. Validate both version values and fail before building if either is missing or malformed.
  6. Use `v<versionName>` as the GitHub tag, without appending the build number:
     - `1.0.1+2` → `v1.0.1`
     - `1.0.2+3` → `v1.0.2`
     - `1.0.3+4` → `v1.0.3`
  7. Use the Android build number as the Sentry dist and in the server metadata.
  8. Make retries idempotent: detect an existing tag/release, verify that it refers to the intended commit and reuse or safely update the release rather than creating duplicates or silently overwriting a different release.
  9. Reconstruct the signing keystore and required signing properties from configured secrets in temporary runner files. Restrict file permissions and remove all temporary credentials in an unconditional cleanup step.
  10. Generate the complete release `.env` using the configuration validated in 43.1, resolve dependencies, run the required Flutter checks and build the signed release APK using the existing Android signing configuration.
  11. Do not enable obfuscation or `--split-debug-info` in this task.
  12. Produce the canonical asset name `justus.apk`. Verify that the APK exists, is non-empty and is signed with the expected release certificate before publishing.
  13. Configure Flutter Sentry release tracking using the dedicated Flutter Sentry project configured in 43.1:
      - Sentry project: `SENTRY_FLUTTER_PROJECT`
      - Release identifier: `justus-flutter@<versionName>+<buildNumber>`
      - Dist: `<buildNumber>`
  14. Upload matching release debug symbols/source artifacts using a Sentry-compatible Flutter upload workflow. Verify compatibility with the installed `sentry_flutter` version before adding or configuring `sentry_dart_plugin`; do not assume the proposed plugin version is compatible.
  15. Create or update the GitHub Release for tag `v<versionName>` and attach the verified `justus.apk`.
  16. Set the server's `apk_url` to the actual downloadable GitHub Release asset URL.
  17. After the GitHub Release asset is available, update `$JUSTUS_DATA_DIR/versions/app_version.json` over SSH. Preserve the backend contract and include:
      - `version`: `<versionName>`
      - `build`: numeric `<buildNumber>`
      - `min_build`: validated `min_build` workflow input
      - `force_update`: validated `force_update` workflow input
      - `apk_url`: the published `justus.apk` asset URL
      - `changelog`: validated `changelog` workflow input
  18. Use host-key verification through `SSH_KNOWN_HOSTS`; do not disable SSH host checking. Use a restricted deployment account and least-privilege filesystem permissions.
  19. On the remote host, validate the generated JSON against the fields and types consumed by `Backend/services/versionService.js`.
  20. Write to a temporary file in the same directory/filesystem, validate it, then atomically replace `app_version.json`.
  21. Read the file back and verify the published values. On any SSH, validation or write failure, leave the previous metadata file intact and fail the workflow.
  22. Do not modify backend version-service behavior, the metadata schema, application update behavior or the existing API.
  23. Apply least-privilege workflow permissions, concurrency protection and explicit job dependencies. Do not expose secrets in command output, release notes or artifacts.
- **Tests:**
  - Add workflow validation tests for branch rejection, required input validation, version parsing, tag generation (`1.0.1+2` → `v1.0.1`; `1.0.2+3` → `v1.0.2`) and build-number extraction.
  - Test invalid `min_build` values, including negative values, non-integers and values greater than the new `buildNumber`.
  - Test both `force_update: true` and `force_update: false`, ensuring the boolean is not accidentally converted into a string or defaulted.
  - Test empty and whitespace-only `changelog` values.
  - Test malformed/missing versions, duplicate tag handling, retry/idempotency and a tag already pointing to a different commit.
  - Test that the generated server JSON uses the exact `app_version.json` path and contains the expected field names and types, including numeric `build` and `min_build`, boolean `force_update` and string `changelog`.
  - Verify that the metadata values exactly match the inputs supplied to `workflow_dispatch`.
  - Test remote validation failure and interrupted upload/write behavior; verify that the old metadata remains intact unless the validated atomic replacement succeeds.
  - Verify that the release asset URL resolves to the published `justus.apk`, and that the Sentry release/dist values match the APK version/build.
  - Run `flutter analyze`, `flutter test` and the existing repository validation workflow before release publication.
  - Run a signed release build on the CI JDK supported by the project, verify the APK signature and inspect the produced artifact. Do not treat a debug build as release verification.
- **Acceptance:**
  - The workflow is manually triggerable from `dev` only and is safe to retry.
  - `min_build`, `force_update` and `changelog` can be supplied independently for each manual workflow execution and are validated before the build starts.
  - The generated server metadata contains exactly the validated values supplied through the workflow inputs.
  - `1.0.1+2` produces GitHub tag `v1.0.1`; `1.0.2+3` produces `v1.0.2`. Build metadata is not appended to the GitHub tag.
  - A signed, verified `justus.apk` is attached to the matching GitHub Release.
  - Sentry release and dist identify the exact application version and Android build that produced the APK, using the dedicated Flutter Sentry project, and matching debug symbols are uploaded.
  - Backend metadata is written only to `$JUSTUS_DATA_DIR/versions/app_version.json` and matches the existing `versionService.js` contract.
  - The remote update is validated, atomic, read back successfully and leaves the previous file intact on failure.
  - No backend behavior, update API contract, signing policy, obfuscation setting or unrelated workflow is changed.
  - All new workflow tests and existing Flutter/repository checks pass; a signed release build is verified.

### 43.3 Configure the Runtime Sentry Release (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-17, on `dev`)** — Added optional `sentryRelease` (`SENTRY_RELEASE`, trimmed, default empty) to `Backend/config/env.js:45-46` and passed it to `Sentry.init()` as `release` in `Backend/core/sentry.js:47`, passing an explicit empty string when unset so the SDK does not auto-detect a release from CI commit variables such as `GITHUB_SHA` (which made GitHub Actions fail the missing-release test), while preserving DSN gating, initialization order, catch/log behavior, startup, privacy/data-collection options and error handling; `SENTRY_AUTH_TOKEN` remains absent from the runtime. The expected value is the exact `justus-backend@<FULL_COMMIT_SHA>`. Updated `.env.example`/`.env.test`, `Backend/test/sentry.test.js` (configured full-SHA release, missing `SENTRY_RELEASE` with `GITHUB_SHA` set, missing DSN, SDK initialization failure, existing privacy assertions) and `docs/backend/error-handling/doc.md` + `docs/backend/infrastructure/doc.md`. Decision: the configured trimmed identifier is passed without adding a new startup validation failure; the exact full-commit format is enforced by configuration/workflow documentation and tests so Sentry misconfiguration cannot block Backend startup. · **Verification**: `cd Backend && npm test` with GitHub Actions-style `GITHUB_SHA`, `GITHUB_ACTIONS=true` and `CI=true` set: 36 suites / 430 tests passed (lint 0 errors, 4 pre-existing warnings); focused `npx jest test/sentry.test.js --runInBand` 8 passed under the same CI variables; `git diff --check` clean. · **Residual**: production must set `SENTRY_RELEASE=justus-backend@<FULL_COMMIT_SHA>` to the commit actually running; the workflow that creates the matching Backend Sentry release is 43.4, and no live Sentry event was sent.
- **Sources**:
  - Sentry Backend Architectural Plan — Sections 2.1, 3.1 and 4.3.
  - `Backend/core/sentry.js` — `initSentry()`.
  - `Backend/config/env.js` — `env` configuration.
- **Files**:
  - `Backend/config/env.js`
  - `Backend/core/sentry.js`
  - Existing Sentry-related tests under `Backend/test/`
  - Existing Backend environment and Sentry documentation.
- **Defect**: Sentry is already initialized by the Backend, but the SDK does not receive a release identifier. Consequently, runtime events cannot be reliably associated with the corresponding Sentry release.
- **Fix**:
  1. Add the optional `SENTRY_RELEASE` environment variable to the centralized Backend environment configuration.
  2. Pass its value to `Sentry.init()` through the existing `initSentry()` implementation.
  3. Use the exact release format `justus-backend@<FULL_COMMIT_SHA>`.
  4. Preserve the existing Sentry initialization order and the current behavior when the DSN is missing or Sentry initialization fails.
  5. Preserve `sendDefaultPii: false`, the existing data-collection restrictions and the current error-handling behavior.
  6. Do not expose or require `SENTRY_AUTH_TOKEN` in the Backend runtime.
  7. Add or extend automated tests covering:
     - A configured release being passed to `Sentry.init()`.
     - Missing `SENTRY_RELEASE`.
     - Missing Sentry DSN.
     - Sentry initialization failures not preventing Backend startup.
     - Existing privacy options remaining unchanged.
  8. Update the Backend documentation with the new variable, its format and its relationship with the running commit.
- **Acceptance**:
  - `Sentry.init()` receives the configured release identifier.
  - The identifier uses the full commit SHA.
  - The Backend remains operational when `SENTRY_RELEASE` is absent.
  - No server-side Sentry authentication token is introduced.
  - Existing Sentry privacy, initialization and shutdown behavior remains unchanged.
  - Relevant Backend tests pass.
  - Backend environment and Sentry documentation accurately describe the implementation.

### 43.4 Create the GitHub Actions Release Workflow (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-17, on `dev`)** — Added `.github/workflows/sentry-backend-release.yml`, a dedicated workflow independent of `validate.yml` triggered only on pushes to `main` with `contents: read` and non-cancelling concurrency. It checks out the exact `github.sha` with `fetch-depth: 0` and uses `scripts/release/sentry-backend-release.js release-id` to validate the full 40-character lowercase commit SHA and generate `justus-backend@<FULL_COMMIT_SHA>`. It installs pinned `@sentry/cli@4.8.0`, authenticates with secret `SENTRY_AUTH_TOKEN` and variables `SENTRY_ORG` and `SENTRY_BACKEND_PROJECT`, mapping the latter to the CLI's `SENTRY_PROJECT` (decision: use 43.1's canonical Backend project variable instead of a shared/Flutter project to keep the projects separate). The workflow creates the Backend Sentry release (reusing an existing release for the same SHA on retry), runs `sentry release set-commits <org>/<release> --auto` with an explicit `--local` fallback from full git history when automatic association fails, finalizes the release and registers a `production` deploy. It never deploys, restarts or modifies the Backend server. Added `scripts/release/sentry-backend-release.test.js` (10 new `node:test` cases for SHA validation, CLI output, trigger/checkout, pinned CLI, credential variable mapping, command order/fallback, no deployment and validation-workflow compatibility) and added its run to the `validate.yml` tooling job. Updated `README.md`, `docs/backend/error-handling/doc.md` and `docs/backend/infrastructure/doc.md` with the workflow, required secret/variables, GitHub integration verification and fallback, the `production` deploy assumption and the matching runtime `SENTRY_RELEASE`. · **Verification**: `node --test scripts/release/release-android.test.js scripts/release/sentry-backend-release.test.js` 24 passed (14 existing + 10 new); both workflow YAML files parsed with `js-yaml`; the extracted workflow shell block passed Git Bash `bash -n`; `git diff --check` clean. Root `npm run validate` could not run because `bash` is not on PATH on this Windows host. · **Residual**: the workflow can only run once this change is on `main`, so no live GitHub Actions/Sentry API run was executed from `dev`; actual Sentry token/project access, CLI release creation, GitHub integration commit association/fallback and deploy registration remain unverified. The `production` deploy is accurate only while pushes to `main` match the Backend commit actually running in production and production sets `SENTRY_RELEASE` to the same `justus-backend@<FULL_COMMIT_SHA>`.
- **Sources**:
  - Sentry Backend Architectural Plan — Sections 2.3, 3.2 and 5.1.
  - `.github/workflows/validate.yml` — existing validation workflow.
- **Files**:
  - `.github/workflows/sentry-backend-release.yml`
  - Relevant GitHub Actions tests or workflow validation configuration, if available.
  - Backend deployment and observability documentation.
- **Defect**: The repository has a validation workflow, but no dedicated workflow that creates and finalizes Sentry releases for Backend commits pushed to `main`.
- **Fix**:
  1. Create a dedicated GitHub Actions workflow, independent of `validate.yml`.
  2. Trigger it on pushes to `main`.
  3. Check out the commit associated with the workflow execution.
  4. Retrieve the full commit SHA from `github.sha`.
  5. Generate the release identifier `justus-backend@<FULL_COMMIT_SHA>`.
  6. Install a pinned stable version of Sentry CLI.
  7. Authenticate using:
     - `SENTRY_AUTH_TOKEN` as a GitHub Secret.
     - `SENTRY_ORG` as a GitHub Variable.
     - `SENTRY_PROJECT` as a GitHub Variable.
  8. Create the release in the Sentry Backend project.
  9. Associate commits using `set-commits --auto`.
  10. Verify the GitHub integration and provide an explicit fallback if automatic commit association is unavailable.
  11. Finalize the release.
  12. Register the `production` deploy only under the agreed assumption that a push to `main` corresponds to the Backend version actually running in production.
  13. Do not execute a deployment or modify the running server.
  14. Validate the workflow configuration and release identifier generation.
  15. Document the workflow, required GitHub Secrets and Variables, commit association and production deployment assumption.
- **Acceptance**:
  - A push to `main` triggers the dedicated workflow.
  - The generated release identifier uses the full commit SHA.
  - The Sentry release is created and finalized.
  - Commits are associated with the release, or the documented fallback is used.
  - The `production` deploy is registered only when the agreed deployment assumption is satisfied.
  - The workflow does not deploy or modify the Backend.
  - Existing validation workflow behavior remains unchanged.
  - Workflow validation and relevant tests pass.
  - Documentation accurately describes the release process.

# Phase 44 — Add Sentry HTTP Performance Monitoring and Cron Monitoring

### 44.1 Instrument existing HTTP requests with privacy-safe Sentry performance spans (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-17, on `dev`)** — Instrumented the existing `LoggingHttpClient` (`Flutter/lib/core/network/logging_http_client.dart:165`) with one `Sentry.startInactiveSpan` span per request wrapping `_inner.send`, ended in `finally` when response headers arrive (time-to-response-headers; body consumption excluded). Records only `service.category`, `http.request.method`, normalized `http.route` (Supabase REST/RPC/Auth/Storage prefixes via `logging_http_client.dart:54`; known backend `ApiRoutes` paths via `logging_http_client.dart:13`; unknown URLs -> `other`), `http.response.status_code`, `http.time_to_headers_ms` and `http.outcome` (`success` / `http_error` / `internal_error`); span status is `ok` or `error` because the v10.8 streaming span enum only exposes those two, with the three-way distinction in `http.outcome`. `_formatRequestDescription()`, log lines and raw exception messages remain local-only through `AnsiLogger`; exceptions are rethrown unchanged and HTTP responses are returned unchanged. `SentrySetup` (`Flutter/lib/core/error_handling/sentry_setup.dart:22-61`) sets `tracesSampleRate` to `0.1` in release and `1.0` in debug, overridable with `--dart-define=SENTRY_TRACES_SAMPLE_RATE=<0..1>` (invalid values fall back to the mode default), while preserving `sendDefaultPii = false`, Replay `sessionSampleRate = 0.0` / `onErrorSampleRate = 0.0`, and `maskAllText` / `maskAllImages = true`. Decision: runtime release stays `justus-flutter@<versionName>+<buildNumber>` (hyphen) and dist `<buildNumber>`, matching Phase 43 workflows and `release-android.yml`, despite the item's `justus_flutter@` underscore typo; docs corrected the stale Replay `onErrorSampleRate = 1` claim. Added `Flutter/test/logging_http_client_test.dart` and `Flutter/test/sentry_setup_test.dart`; updated `docs/app/utilities/doc.md` and `docs/app/architecture/doc.md` with span fields, sampling, timing semantics, privacy exclusions and instrumentation boundaries. · **Verification**: `flutter analyze` clean; `flutter test test/logging_http_client_test.dart test/sentry_setup_test.dart` 8 passed; `flutter test test/logging_restrictions_test.dart` 2 passed; full `flutter test` 980 passed. · **Residual**: Supabase Realtime, database queries outside `LoggingHttpClient` and other HTTP clients remain uninstrumented; new backend routes must be added to the `_backendRoutes` list in `logging_http_client.dart` or they map to `http.route = other`; automatic `SentryHttpClient` tracing is not enabled (remove the manual span if it is introduced later), and no live Sentry span ingestion was verified beyond the local SDK capture tests.
- **Dependencies:**
- 43.1 — Configure Sentry and release workflow credentials.
- 43.2 — Publish the matching Sentry release and build dist.
- **Sources:**
- `Flutter/pubspec.yaml` — Installed `sentry_flutter` dependency.
- `Flutter/lib/core/error_handling/sentry_setup.dart` — Existing Sentry initialization and privacy configuration.
- `Flutter/lib/core/network/logging_http_client.dart` — Shared HTTP client, request tags, stopwatch and exception propagation.
- `Flutter/lib/core/network/supabase_service.dart` — Supabase HTTP client integration.
- `Flutter/lib/core/network/api_service.dart` — Backend API HTTP client integration.
- `Flutter/test/logging_restrictions_test.dart` — Existing logging restrictions.
- **Files:**
- `Flutter/lib/core/error_handling/sentry_setup.dart`.
- `Flutter/lib/core/network/logging_http_client.dart`.
- Relevant HTTP client and Sentry tests under `Flutter/test/`.
- Relevant observability/architecture documentation, if applicable.
- **Defect:**
- Sentry is initialized, but application HTTP requests do not currently create explicit application-level performance spans.
- The existing `LoggingHttpClient` already wraps the API and Supabase HTTP clients and measures request duration. Adding another HTTP client layer would duplicate instrumentation and risk changing request behavior.
- Its formatted request description may contain query parameters, request bodies or sensitive values and must never be forwarded to Sentry.
- The existing stopwatch ends when response headers arrive; it does not measure complete response-body download time.
- **Fix:**
1. Add performance instrumentation to the existing `LoggingHttpClient`; do not introduce a second client, interceptor or parallel request path.
2. Reuse the existing `_tag` to distinguish services, such as backend API and Supabase.
3. Record only:
   - Service category.
   - HTTP method.
   - Normalized endpoint category.
   - Response status.
   - Elapsed time to response headers.
   - Request outcome.
4. Normalize endpoint names to stable route templates or safe categories. Never attach raw URLs, query strings, path identifiers, request/response headers, request/response bodies, authorization values, Supabase keys, tokens, signed URLs or user-provided data.
5. Do not forward `_formatRequestDescription()`, existing log messages or raw exception messages to Sentry. Preserve current local logging behavior and `AnsiLogger` restrictions.
6. Create and finish a Sentry child span around the existing `_inner.send(request)` operation. Record status and elapsed time when response headers arrive. Name and document the measurement as time-to-response-headers; do not describe it as full download duration.
7. Mark spans with the appropriate success, HTTP-error or internal-error status.
8. Preserve current exception rethrow behavior and ensure spans are finished on both success and failure.
9. Avoid duplicate spans if automatic Sentry HTTP instrumentation already captures the same request. Verify SDK behavior and disable only overlapping instrumentation if necessary; retain one trace per request.
10. Configure a conservative production `tracesSampleRate` (initial target: `0.1`) and a higher development/debug sample rate. Keep the value configurable and document the chosen rates.
11. Preserve `sendDefaultPii = false`, existing Replay sampling and masking settings, and all current error-reporting behavior. Do not enable session replay or change its sampling as part of performance monitoring.
12. Keep Sentry release and dist aligned with Phase 43:
    - Release: `justus_flutter@<versionName>+<buildNumber>`
    - Dist: `<buildNumber>`
13. Keep Supabase Realtime, database queries outside this HTTP client and unrelated operations out of scope.
14. Update relevant observability/architecture documentation with span fields, sampling rates, timing semantics, privacy exclusions and known instrumentation boundaries.
- **Tests:**
- Add unit tests using a controlled/fake inner HTTP client to verify successful spans, HTTP error spans, transport exceptions, span completion and elapsed-time capture.
- Verify that the measured duration ends when response headers are returned and does not claim to include response-body consumption.
- Verify that API and Supabase tags produce the expected safe service categories and that method, normalized route, status and outcome are recorded.
- Add privacy regression tests proving that query parameters, request/response bodies, headers, tokens, keys, signed URLs, raw URLs and formatted request descriptions never appear in Sentry span data.
- Verify that exceptions are still rethrown unchanged and existing local logging behavior remains intact.
- Verify that each request produces at most one HTTP span when SDK automatic instrumentation is enabled/configured.
- Verify release/debug sampling configuration and that `sendDefaultPii`, Replay sampling and masking settings remain unchanged.
- Run `flutter analyze`, the new focused tests, `flutter test test/logging_restrictions_test.dart` and the complete `flutter test` suite.
- **Acceptance:**
- Both backend API and Supabase HTTP requests are instrumented through the existing `LoggingHttpClient`.
- Each request produces no more than one Sentry span with only approved low-cardinality, privacy-safe fields.
- The recorded duration is explicitly time-to-response-headers.
- HTTP failures and transport exceptions are observable without changing returned responses or exception propagation.
- No request/response payload, header, token, key, query string, raw URL, signed URL or PII is sent as span data.
- Production sampling starts at `0.1`; development/debug sampling is higher and configurable.
- Existing Sentry error reporting, PII opt-out, Replay sampling/masking, local logging and logging restrictions are preserved.
- Sentry release/dist match the APK generated by Phase 43.
- All new tests, logging restriction tests, Flutter analysis and the complete Flutter test suite pass.

### 44.2 Implement the Shared Cron Monitoring Wrapper (🟢 LOW) 
- [x] **Status: ✅ FIXED (2026-12-17, on `dev`)** — Added the shared Cron Monitoring wrapper in `Backend/core/jobs/cronMonitor.js` exporting `JOB_OUTCOMES` (`success`, `failure`, `partial_failure`, `skipped`) and `runMonitoredJob({ monitorSlug, job, monitorConfig })`. It sends an `in_progress` check-in before invoking the job (passing optional `monitorConfig` on the initial check-in so a monitor can be upserted), records job duration and the same `checkInId`, and sends the final check-in in `finally`: `success`/`skipped` -> `ok`, `failure`/`partial_failure`/missing or unknown outcome/thrown exception -> `error`. Decision: Sentry only supports `ok`/`error`/`in_progress`, so a legitimate skip is reported as `ok` (never a failure) while the returned `{ outcome: "skipped" }` remains distinguishable to callers; a missing/unknown outcome is treated as failure so internally caught errors cannot appear successful. Check-in failures (initial or final) are caught and logged only to stderr, never preventing job execution or completion; if the initial check-in fails there is no id for a final check-in so the final is skipped. Thrown exceptions are rethrown unchanged and result objects are returned unchanged; the wrapper never calls `logError()` or captures Sentry exceptions so jobs keep ownership of logging without duplicate error records. Invalid invocation arguments throw `AppError(SYS_FAIL_001)` to satisfy the error-usage guard. Regenerated `Backend/all_imports.js` with the two new exports; added `Backend/test/cronMonitor.test.js` (9 tests: success, thrown exception, explicit failure, partial failure, skip, missing outcome, initial/final check-in failures, original-error preservation with final failure) and documented the contract, outcome mapping, check-in/error behavior and current retention-scheduler boundary in `docs/backend/error-handling/doc.md` and `docs/backend/infrastructure/doc.md`. · **Verification**: `cd Backend && npm test` 37 suites / 440 tests passed (lint 0 errors, 4 pre-existing warnings); `npx jest test/cronMonitor.test.js --runInBand` 9 passed; `git diff --check` clean. · **Residual**: `retentionJob.js` is not wired to the wrapper yet — the nine retention jobs still need explicit outcomes (44.3) and scheduler integration/monitor configuration (44.4); tests mock `@sentry/node`, so no live Sentry check-in or monitor schedule was verified.
- **Sources**:
  - Sentry Backend Architectural Plan — Sections 3.3 and 3.5.
  - `Backend/core/jobs/retentionJob.js` — existing job functions and startup scheduling.
  - `Backend/core/sentry.js` — existing Sentry initialization.
- **Files**:
  - New shared module under `Backend/core/jobs/` for Cron Monitoring.
  - `Backend/core/jobs/retentionJob.js`
  - New or existing tests under `Backend/test/`
  - Backend observability documentation.
- **Defect**: Retention jobs currently handle exceptions internally. A wrapper that only catches thrown exceptions would therefore report some failed executions as successful.
- **Fix**:
  1. Implement a shared wrapper responsible for monitored job execution.
  2. Associate each execution with a stable Sentry monitor slug.
  3. Send an `in_progress` check-in before starting the job.
  4. Execute the job and obtain its explicit outcome.
  5. Send the final check-in with the appropriate `ok` or `error` status.
  6. Support explicit outcomes for successful execution, failure, partial failure and legitimate skip.
  7. Ensure exceptions and failures are recorded without losing the original error information.
  8. Ensure a Sentry check-in failure never prevents the underlying retention job from running or completing.
  9. Avoid introducing duplicate error reporting when a job already records an error through `logError()`.
  10. Add automated tests covering:
      - Successful execution.
      - Thrown exceptions.
      - Explicit failure results.
      - Partial failure results.
      - Legitimate skipped executions.
      - Sentry check-in failures.
      - Final check-in behavior when the job itself fails.
  11. Document the wrapper contract, supported outcomes and error-handling behavior.
- **Acceptance**:
  - Every monitored execution sends an initial check-in.
  - The final check-in reflects the actual execution outcome.
  - Partial failures cannot be silently reported as successful.
  - Legitimate skips are distinguishable from failures.
  - Sentry unavailability does not interrupt job execution.
  - Original job errors remain available to the existing logging system.
  - All wrapper tests pass.
  - Documentation describes the actual implementation.

### 44.3 Make All Nine Retention Jobs Report Their Actual Outcomes (🟢 LOW)
- [x] **Status: ✅ FIXED (2026-12-17, on `dev`)** — Adapted all nine retention jobs in `Backend/core/jobs/retentionJob.js` to return explicit `JOB_OUTCOMES` results and exported the nine functions from the module (and `Backend/all_imports.js`) for direct testing and the upcoming scheduler integration. Single-operation jobs (`sweepExpiredNonces:59`, `sweepStaleUserDevices:118`, `sweepExpiredInvitations:241`, `sweepSentNotifications:266`, `sweepExpiredCancellations:293`) return `success` with their counters or `failure` with the original `error: { message, name }`. `sweepOldLogs:82` returns `partial_failure` with `failedTables` when any table delete fails, still attempting all five tables. `sweepStaleMultipartUploads:194` and `sweepExpiredDriveTombstones:467` return `partial_failure` with their counters when individual uploads/tombstones fail, `failure` with the original error (and `source` for tombstone reads) on an outer operation failure, and `skipped` with `reason: "r2_not_configured"` when R2 is unavailable. `fetchReferencedKeys:329` now documents and enforces its `Set`/`null` contract (a legitimate empty result is an empty `Set`, a read error is `null`), and `sweepStaleOrphanObjects:380` returns `failure` with `reason: "referenced_keys_unavailable"` when reference retrieval fails instead of silently succeeding; it also preserves the R2 skip and reports R2 failures. Existing `logError()` records, unchanged R2/DB operations, startup/interval behavior, and `startRetentionJobs()`'s resolved `undefined` lifecycle contract are preserved; no duplicate error reporting was added. Added 10 outcome tests to `Backend/test/retentionJob.test.js` covering success, failure, partial failure, and skips across all nine jobs plus the `fetchReferencedKeys()` empty/error distinction, and updated `docs/backend/infrastructure/doc.md` (outcome semantics per job) and `docs/backend/error-handling/doc.md` (wrapper boundary). · **Verification**: `cd Backend && npm test` 37 suites / 450 tests passed (lint 0 errors, 4 pre-existing warnings incl. `retentionJob.js` max-lines); `npx jest test/retentionJob.test.js --runInBand` 31 passed; `git diff --check` clean. · **Residual**: `startRetentionJobs()` does not yet wrap the nine jobs with `runMonitoredJob()` or send Sentry check-ins — scheduler integration and monitor configuration remain item 44.4.
- **Sources**:
  - Sentry Backend Architectural Plan — Sections 2.2 and 3.5.
  - `Backend/core/jobs/retentionJob.js` — all nine retention functions.
- **Files**:
  - `Backend/core/jobs/retentionJob.js`
  - Relevant Backend tests under `Backend/test/`
  - Backend retention and observability documentation.
- **Defect**: Several retention jobs catch exceptions internally and return without exposing failure to their caller. Other jobs can partially fail while continuing execution. This prevents Cron Monitoring from determining the actual result.
- **Fix**:
  1. Review and adapt the following nine jobs:
| Job                             | Monitor slug                         |
| ------------------------------- | ------------------------------------ |
| `sweepExpiredNonces()`          | `retention-expired-nonces`           |
| `sweepOldLogs()`                | `retention-old-logs`                 |
| `sweepStaleUserDevices()`       | `retention-stale-user-devices`       |
| `sweepStaleMultipartUploads()`  | `retention-stale-multipart-uploads`  |
| `sweepStaleOrphanObjects()`     | `retention-stale-orphan-objects`     |
| `sweepExpiredInvitations()`     | `retention-expired-invitations`      |
| `sweepSentNotifications()`      | `retention-sent-notifications`       |
| `sweepExpiredCancellations()`   | `retention-expired-cancellations`    |
| `sweepExpiredDriveTombstones()` | `retention-expired-drive-tombstones` |
2. Make each job expose an explicit outcome that can be interpreted by the shared monitoring wrapper.
3. Ensure `sweepOldLogs()` reports partial failures when one or more tables fail, even if the remaining tables are processed.
4. Ensure `fetchReferencedKeys()` errors are distinguishable from a legitimate empty result.
5. Ensure `sweepStaleOrphanObjects()` reports a failed execution when referenced-key retrieval fails.
6. Ensure `sweepStaleMultipartUploads()` reports partial failures when individual multipart uploads cannot be aborted.
7. Ensure `sweepExpiredDriveTombstones()` reports partial failures when individual tombstones cannot be purged.
8. Preserve legitimate skips, including jobs that cannot execute because R2 is not configured.
9. Preserve existing retention behavior, database operations, R2 cleanup logic and execution intervals.
10. Add or update tests for all nine jobs, covering successful execution, failures, partial failures and legitimate skips where applicable.
11. Update the retention documentation to describe the outcome semantics and the behavior of each job.
- **Acceptance**:
- All nine jobs expose an explicit execution outcome.
- Internally handled exceptions cannot make failed jobs appear successful.
- Partial failures are reported accurately.
- R2 configuration skips are not reported as failures.
- Existing retention operations and intervals remain unchanged.
- Tests cover the relevant outcomes of all nine jobs.
- Retention documentation matches the implementation.

### 44.4 Integrate Cron Monitoring and Configure the Nine Sentry Monitors (🟢 LOW)
- [x] **Status: ✅ FIXED (2026-12-17, on `dev`)** — Integrated all nine retention jobs with the shared wrapper in `Backend/core/jobs/retentionJob.js`: added `RETENTION_JOB_DEFINITIONS` (`retentionJob.js:526`) mapping each job to the stable slug, `monitorConfig` and existing interval, and changed `startRetentionJobs()` (`retentionJob.js:645`) to run every immediate startup sweep and every `setInterval()` tick through `runDefinedJob()` -> `runMonitoredJob()`. Schedules use Sentry's `interval` type (`6 hour` for `retention-expired-nonces`, `retention-stale-multipart-uploads`, `retention-stale-orphan-objects`, `retention-expired-invitations`, `retention-expired-cancellations`; `24 hour` for `retention-old-logs`, `retention-stale-user-devices`, `retention-sent-notifications`, `retention-expired-drive-tombstones`) to match the existing elapsed-time `setInterval()` model, with `timezone: "UTC"` metadata and per-job `checkinMargin`/`maxRuntime` tolerances. The initial `in_progress` check-in carries `monitorConfig`, so Sentry upserts one monitor per slug; final check-ins map `success`/`skipped` to `ok` and `failure`/`partial_failure` to `error`. Existing startup, clearing on restart, `stopRetentionJobs()` shutdown behavior, retention operations and intervals are preserved. Added three integration tests in `Backend/test/retentionJob.test.js:1233` covering all nine startup wrappers/slugs/configs, all nine periodic timers/check-ins, timer cleanup, and a failed periodic execution reporting `error`; updated `docs/backend/infrastructure/doc.md` with the nine-monitor table, schedule type/timezone rationale, tolerances and check-in behavior, and `docs/backend/error-handling/doc.md` with the wrapper integration. · **Verification**: `cd Backend && npm test` 37 suites / 453 tests passed (lint 0 errors, 4 pre-existing warnings incl. `retentionJob.js` max-lines); `npx jest test/retentionJob.test.js --runInBand` 34 passed; `git diff --check` clean. · **Residual**: Live Sentry Backend project monitor verification and real check-in tests were not run because `SENTRY_AUTH_TOKEN`, `SENTRY_ORG` and `SENTRY_BACKEND_PROJECT` are not set in this environment; monitors are upserted from `monitorConfig` on the first `in_progress` check-in, and the chosen tolerances are conservative bounds to tune from observed Sentry durations.
- **Sources**:
  - Sentry Backend Architectural Plan — Sections 3.3, 3.4 and 5.2.
  - `Backend/core/jobs/retentionJob.js` — `startRetentionJobs()` and existing interval constants.
- **Files**:
  - `Backend/core/jobs/retentionJob.js`
  - Shared Cron Monitoring module.
  - Backend Cron Monitoring tests under `Backend/test/`
  - Sentry Backend project monitor configuration.
  - Backend observability documentation.
- **Defect**: The nine retention jobs are started by `startRetentionJobs()` without Sentry check-ins. Sentry therefore cannot identify failed, delayed or missing executions.
- **Fix**:
  1. Integrate all nine jobs with the shared Cron Monitoring wrapper.
  2. Use the stable monitor slugs defined in item 44.2.
  3. Preserve the existing initial execution on Backend startup.
  4. Preserve the existing scheduling intervals:
     - Six hours: `sweepExpiredNonces`, `sweepStaleMultipartUploads`, `sweepStaleOrphanObjects`, `sweepExpiredInvitations`, `sweepExpiredCancellations`.
     - Twenty-four hours: `sweepOldLogs`, `sweepStaleUserDevices`, `sweepSentNotifications`, `sweepExpiredDriveTombstones`.
  5. Create one Sentry Cron Monitor for each retention job.
  6. Configure the monitor schedules to match the actual job intervals.
  7. Verify the schedule type and timezone against the existing `setInterval()`-based execution model. Do not silently convert the jobs to a different scheduling mechanism.
  8. Configure check-in margin and maximum runtime using observed execution durations and the actual scheduling behavior.
  9. Add automated tests verifying:
     - All nine jobs are wrapped.
     - Each job uses the correct monitor slug.
     - The correct schedule is associated with each job.
     - Initial executions are monitored.
     - Periodic executions are monitored.
     - Existing stop and shutdown behavior is preserved.
  10. Verify the monitor configuration in the Sentry Backend project and perform practical check-in tests.
  11. Document the nine monitors, their slugs, schedules, timezone, tolerances and operational behavior.
- **Acceptance**:
  - All nine retention jobs are monitored.
  - Each job uses its correct stable monitor slug.
  - Sentry receives `in_progress` and final check-ins.
  - Monitor schedules match the actual six-hour and twenty-four-hour intervals.
  - Missing and delayed executions can be detected according to the configured schedules.
  - Initial and periodic executions are both monitored.
  - Existing startup, shutdown and retention behavior remains unchanged.
  - All relevant automated tests pass.
  - Practical monitor check-ins are verified in Sentry.
  - Backend observability documentation is updated.
