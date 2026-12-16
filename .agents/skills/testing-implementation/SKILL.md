---
name: testing-implementation
description: Testing infrastructure and environment for JustUS. Covers colocated Backend (Jest + Supertest), Flutter unit/widget, and Supabase SQL tests, plus the unified validation runner (`scripts/ci/test-all.sh`).
risk: unknown
source: local
version: "1.0"
tags: [testing, infrastructure, backend, flutter, supabase, sql, jest, supertest]
---

# JustUS Testing Environment

This document describes the structure, configuration, and usage of the JustUS testing environment. The environment is designed to be reproducible, isolated from production services, and easy to run locally or in CI.

## Testing Structure

Tests are colocated inside each stack (`Backend/test/`, `Flutter/test/`, and `supabase/test/`), with shared orchestration scripts in `scripts/`:

```text
/
├── Backend/test/                   # Backend Jest & Supertest Suites
│   ├── auth.routes.test.js
│   ├── media.routes.test.js
│   ├── partnership.routes.test.js
│   ├── user.routes.test.js
│   ├── env-integrity.test.js       # Verifies .env.test, Backend/all_imports & test host isolation
│   ├── setupEnv.js                 # Sets ENV=test, NODE_ENV=test, JUSTUS_ENV_FILE=.env.test
│   └── support/                    # Shared test utilities & mocks (e.g. mockSupabase.js)
├── Flutter/test/                   # Flutter Unit & Widget Tests
│   ├── test_helpers/               # Channel/platform mocks & settle helpers
│   └── *_test.dart
├── supabase/test/                  # Transactional SQL/RLS/RPC tests (*.test.sql)
├── scripts/                        # Automation Scripts (grouped by purpose)
│   ├── ci/                         # Validation orchestration
│   │   ├── test-all.sh             # Unified validation runner (`npm run validate`)
│   │   └── analyze_report.js       # jscpd report summary
│   ├── db/                         # Schema + SQL test tooling
│   │   ├── run-sql-tests.sh        # Supabase SQL test runner (uses psql + DB URL)
│   │   ├── generate_pgdelta_manifest.js  # .pgdelta-export.json sync (pre-commit + validate)
│   │   └── concurrency/            # Two-session psql tests (own DB sessions)
│   │       ├── test-partnership-concurrency.sh       # Acceptance + request serialization (34.3/34.4)
│   │       └── test-notification-outbox-concurrency.sh  # answerReminder cooldown (40.1)
│   ├── dev/                        # Local dev helpers
│   │   └── init_flutter.ps1        # Emulator + Flutter barrel imports bootstrap
│   └── release/                    # Android release pipeline (workflow tooling)
│       ├── release-android.js      # Input/version/tag/Sentry/metadata validation
│       ├── release-android.test.js # node:test suite (run by validate.yml)
│       ├── update-app-version-remote.js  # Atomic remote app_version.json update
│       ├── generate-release-env.sh # Release .env generator
│       └── validate-release-signing.sh   # Keystore/alias check
└── .env.test                       # Committed test-specific environment variables
```

## Running Tests

### 1. Unified Run (Recommended)
Run all checks (Backend, Flutter, duplication scan, and optional SQL tests) with the unified script from the repository root:

```bash
bash scripts/ci/test-all.sh
# or via root package.json:
npm run validate
```

`scripts/ci/test-all.sh` regenerates `Flutter/lib/all_imports.dart`, `Backend/all_imports.js`, and `supabase/schemas/.pgdelta-export.json`, then runs four parallel phases:
- **Backend**: `npm run lint`, `npm run madge:circular`, `npm run check`, and each `Backend/test/*.test.js` via `npx jest --runInBand`.
- **Flutter**: `flutter analyze`, a hardcoded UI string scan on `Flutter/lib/features/`, and each `Flutter/test/*_test.dart` via `flutter test`.
- **Duplication scan**: `npm run scan:duplicates` (`jscpd`) + `node scripts/ci/analyze_report.js`.
- **Supabase SQL**: `bash scripts/db/run-sql-tests.sh` (skips cleanly if no DB URL or `psql` is available; set `SQL_REQUIRED=1` to fail when unconfigured).

The CI gate in `.github/workflows/validate.yml` runs the Backend and Flutter phases on pushes to `main`/`dev` and pull requests to `main`. The Flutter job uses `windows-latest` because `pdfx` has no Linux implementation. Its SQL job is opt-in: enable the `SQL_TESTS_ENABLED` repository variable and provide a `SUPABASE_DB_URL` secret.

Logs are written to `Backend/test/logs/` and removed on success unless `KEEP_LOGS=1`.

### 2. Running Suites Individually

```bash
# Backend (lint + Jest)
cd Backend
npm test

# Flutter (analyzer + widget/unit tests)
cd Flutter
flutter analyze
flutter test

# Supabase SQL tests
bash scripts/db/run-sql-tests.sh

# Two-session concurrency tests (also run by a full run-sql-tests.sh pass)
bash scripts/db/concurrency/test-partnership-concurrency.sh
bash scripts/db/concurrency/test-notification-outbox-concurrency.sh
```

## Isolation & Mocking Strategy

- **Backend (Jest + Supertest)**: External modules are mocked at the module boundary via `jest.mock(...)` (for example `../config/db` / Supabase, `r2Service` / `@aws-sdk/*`, and `firebase-admin`). `Backend/test/support/mockSupabase.js` is fail-closed: an unconfigured `upsert`/`maybeSingle`/`single`, or awaiting a query builder without `awaitResult`, rejects with `MOCK-SUPABASE-UNCONFIGURED`. Every reachable terminal result must be configured explicitly.
- **Flutter**: Platform channels and plugins are mocked via `TestDefaultBinaryMessengerBinding` handlers (`installMockSecureStorage`, `installMockPathProvider`) and plugin platform fakes (`FakeFilePickerPlatform`, `SharedPreferences.setMockInitialValues`, `PackageInfo.setMockInitialValues`). See `.agents/skills/test-writing` for async-zone and test-fidelity rules.
- **Supabase SQL**: Each `supabase/test/*.test.sql` runs inside a transaction and rolls back at the end using `psql -v ON_ERROR_STOP=1`. The two-session scripts in `scripts/db/concurrency/` (`test-partnership-concurrency.sh`, `test-notification-outbox-concurrency.sh`) are the exception: they commit real fixtures from two parallel `psql` sessions to prove serialization/cooldown behavior, then delete their fixture `auth.users` rows on exit. `scripts/db/run-sql-tests.sh` runs every `scripts/db/concurrency/*.sh` on a full pass.

## Environment Integrity

`Backend/test/env-integrity.test.js` verifies that:
1. `ENV` and `NODE_ENV` are set to `test`.
2. `Backend/all_imports` loads cleanly.
3. `.env.test` exists, satisfies `Backend/config/env.js` required variables, and declares every key present in `.env.example`.
4. Numeric config values parse as positive integers and no test credential points at a real host (`SUPABASE_LOG_TO_DB=false`, `.test.local` / `localhost`).

## Configuration Files

- **`Backend/jest.config.js`**: Uses `roots: ["<rootDir>/test"]`, `setupFiles: ["<rootDir>/test/setupEnv.js"]`, `clearMocks: true`, and `restoreMocks: true`.
- **`Backend/package.json`**: Defines `"test": "npm run lint && jest --runInBand"`.
- **`package.json`**: Defines `"validate": "bash ./scripts/ci/test-all.sh"` and `"test": "npm run validate"`.
- **`scripts/ci/test-all.sh`**: Cross-platform orchestration across WSL, Git Bash, Linux, and macOS.
