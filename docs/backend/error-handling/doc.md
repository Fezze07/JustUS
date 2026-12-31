# Error-Handling Infrastructure & Flow Analysis

## Overview

This document provides a reverse-engineering analysis of the error-handling system in the JustUS application across the Flutter client, Node.js/Express backend server, and Supabase PostgreSQL logging architecture.

---

## End-to-End Error Flow Map

The complete lifecycle of an error from occurrence to logging and user presentation is mapped below:

```
[ Error Source ]
  (Database failure, Exception, HTTP Status, Network error, Validation failure)
                       │
                       ▼
[ Catch / Resolution Layer ]
  (Backend: asyncHandler / try-catch / body parser ──► AppError.from(err, errorKey))
  (Frontend: BaseRepository / _safeCall ──► ResultWrapper<T>)
                       │
                       ▼
[ Classification & Error Code Mapping ]
  (Backend: ERROR_CODES dictionary ──► HTTP Status + Severity)
  (Frontend: ErrorCodes.dart ──► Local / Remote Code Normalization)
                       │
                       ▼
[ Transport / Serialization Layer ]
  (Backend errorHandler.js ──► JSON: { success: false, request_id, error: { code, message, details?, stack? } })
  (ENABLE_ERROR_DETAILS=true: raw message + details + stack | otherwise: generic message only)
                       │
                       ▼
[ Client Parsing & UI Routing ]
  (ApiService ──► AppError.fromJson(json))
  (ErrorHandler.handle() ──► UI Decision Branch)
      ├── requiresReauth ──────► Reauthentication Dialog ──► Redirect /login
      ├── isCritical ──────────► Modal Error Dialog (DialogUtils.showError)
      └── Standard Error ──────► Global Floating Red Snackbar / Overlay Toast
                       │
                       ▼
[ Logging & Retention ]
  (Backend logger.js ──► Route by Code Area Prefix)
      ├── "AUTH" ────► logs_auth_failures
      ├── "SEC" ─────► logs_security_events
      └── Default ───► logs_api_errors
  (Frontend AnsiLogger ──► Console stdout with color tags)
```

---

## Error Model Specifications

### 1. Backend `AppError` ([`AppError.js`](file:///f:/JustUS/Backend/core/errors/AppError.js))
- Extends native JavaScript `Error`.
- Structured Error Codes following format `<AREA>-<TYPE>-<ID>` (e.g. `AUTH-FAIL-001`, `DB-WRITE-001`, `SEC-BLOCK-001`).
- A cross-side Jest test (`Backend/test/error-codes-drift.test.js`) fails when an `ERROR_CODES` entry has no Flutter `userMessage` case or EN/IT ARB string, and when Flutter handles a server code outside the backend catalog or the RPC allowlist.
- **Severity Mapping**:
  - `status >= 500` $\rightarrow$ `HIGH`
  - `status === 429` $\rightarrow$ `MEDIUM`
  - `status >= 400` $\rightarrow$ `LOW`

### 2. Frontend `AppError` ([`app_error.dart`](file:///f:/JustUS/Flutter/lib/core/error_handling/app_error.dart))
- Implements Dart `Exception`.
- Factory `AppError.fromJson(json)` parses backend JSON error envelope.
- Factories `.network()` (code `LOCAL-NET-001`) and `.timeout()` (code `LOCAL-TIMEOUT-001`) build local transport errors; `ErrorHandler.toAppError(error)` normalizes every thrown value or repository result into an `AppError`: a `GenericError` carrying an `AppError` in `details` returns that `AppError` (how a repository-preserved code survives the wrapper), a bare `NetworkError` / `SocketException` / `HttpException` maps to `AppError.network()`, and a `TimeoutException` to `AppError.timeout()`.
- Method `userMessage(loc)` maps error code to localized string via `ErrorCodes.userMessage(code, loc)`.
- Flag `requiresReauth`: True for `AUTH-FAIL-001`, `002`, `006`, and the synthetic client code `"401"` (`ErrorCodes.httpUnauthorized`, raised when a token refresh fails). The client synthetic codes `AUTH-FAIL-CRED`, `AUTH-EMAIL-EXISTS` and `AUTH-EMAIL-NOT-CONFIRMED` are deliberately **not** included.
- Auth mapping: a Supabase `AuthException` raised during **login/registration** is caught in `AuthSessionService.signIn`/`signUp` and rethrown as `AppError(AUTH-FAIL-CRED)`; the same code covers the "no user/session" outcomes. During login, `email_not_confirmed` instead maps to the client-only `AUTH-EMAIL-NOT-CONFIRMED` with no failed-login strike, so an unverified account is not reported as a wrong password. `AuthRetryableFetchException` (offline, GoTrue 5xx/429) is caught first in `login` and mapped to `AppError.network()` (`LOCAL-NET-001`) instead, with no failed-login strike. A generic `AuthException` reaching `ErrorHandler.toAppError` (token/session validation) still maps to `AUTH-FAIL-001`.
- Flag `isCritical`: True if `requiresReauth` or `SEC-BLOCK-001` / `SEC-BLOCK-002`.

### 3. Database RPC validation errors (`API-VALIDATION-*`)

The Supabase RPCs raise validation failures as Postgres exceptions whose message starts with `API-VALIDATION-<id>`; PostgREST returns that message in its error envelope, and `ErrorCodes.resolveServerCode` only recognizes the codes on its `serverCodes` allowlist. The partnership-cancellation family is now recognized end to end:

- `-010` — request blocked: no `accepted` partnership with that id belongs to the caller (SQLSTATE `42501`).
- `-011` — revert blocked: no `cancelled` row for the caller (SQLSTATE `42501`).
- `-012` — accept blocked: wrong actor/status or requester (SQLSTATE `42501`); `partnership_accept` also raises it when either participant already holds another accepted/cancelled pair.
- `-013` — request blocked by the 24-hour cooldown after a partner decline (SQLSTATE `P0001`).
- `-014` — accept blocked because the request expired (SQLSTATE `P0001`).

`API-VALIDATION-004` is shared by two `partnership_request` guards: the sender already holds a `pending`/`accepted`/`cancelled` row, or the recipient already holds an `accepted`/`cancelled` row. The client string is intentionally generic ("A partnership or request already exists."); the developer note on the raise says which side was refused.

All five constants (`apiValidation010`…`014`) map through `ErrorCodes.userMessage` to the EN/IT `error_apiValidation010`…`014` strings. A code outside the allowlist still reaches the UI as the raw message instead of a localized `userMessage`.

### 4. Body-parser 4xx errors

`express.json()` / `express.urlencoded()` reject a malformed or oversized body before any route runs. [`errorHandler`](file:///f:/JustUS/Backend/middleware/errorHandler.js) recognizes the `body-parser` error type and maps it before the generic fallback:

| `err.type` | Error key | HTTP | Client message |
|---|---|---|---|
| `entity.parse.failed` | `API_VALIDATION_001` | 400 | Request validation failed |
| `entity.too.large` | `API_VALIDATION_016` | 413 | Request body too large |

Both are logged at `LOW` severity (`status >= 400`), so a client mistake is no longer recorded as a `SYS-FAIL-001` server error. `API-VALIDATION-016` is emitted only by the backend: no RPC raises it, so it is absent from `ErrorCodes.serverCodes`, but `ErrorCodes.userMessage` still localizes it through `error_apiValidation016` (EN/IT).

---

## User Presentation Controls

| Error Type | Presentation Mechanism | Behavior / Appearance |
|---|---|---|
| **Reauthentication Required** (`requiresReauth`) | Modal Alert Dialog | Barrier non-dismissible dialog explaining session expiration. Action button navigates to `/login` and wipes route stack. |
| **Critical System / Security Block** (`isCritical`) | Red Critical Dialog | Displayed via `DialogUtils.showError()`. Shows title, message, error code, and expandable debug details if present. |
| **Non-Critical API / Network Errors** | Floating Overlay Toast / Snackbar | Displayed via global `OverlayEntry`. Renders at bottom of screen above software keyboard in red background (`Colors.red.shade800`). Automatically auto-dismisses after 4s in production; remains open indefinitely in debug mode until closed manually. |

---

## Backend Logging Infrastructure & Supabase Tables

All structured logs are handled by [`logger.js`](file:///f:/JustUS/Backend/core/logger.js) and dispatched based on `SUPABASE_LOG_TO_DB === "true"`. Every function projects the record onto **exactly** the columns of its target table (`supabase/schemas/public/tables/logs_*.sql`); `id` and `created_at` are filled by the database. Every entry is passed through `sanitizePayload()` before it is serialized to stdout/stderr, so console output applies the same redaction as database persistence; content nested deeper than four levels is replaced with `[TRUNCATED]` instead of being emitted or persisted unsanitized.

| Table Name | Trigger / Log Function | Logged Data Fields | Sensitive Data Handling |
|---|---|---|---|
| `logs_api_access` | `logAccess(record)` | `request_id`, `method`, `path`, `status_code`, `duration_ms`, `device_id` | No payload logged. |
| `logs_api_errors` | `logError(record)` / `logAppError` | `request_id`, `path`, `method`, `device_id`, `error_json` (contains `error_code`, `error_message`, `user_id`, `ip_address`, `severity`, `error`, `stack`, `endpoint`, `payload` where present) | Payload is sanitized via `sanitizePayload()` before embedding in `error_json`. Stack included only in non-production. |
| `logs_auth_failures` | `logAuthFailure(record)` | `request_id`, `error_code`, `error_message`, `path`, `user_id`, `ip_address`, `reason`, `severity`, `payload`, `stack` | Payload sanitized via `sanitizePayload()`; email placed in payload when passed. |
| `logs_security_events` | `logSecurity(record)` | `request_id`, `type`, `path`, `device_id`, `error_json` (contains `error_code`, `error_message`, `user_id`, `ip_address`, `severity`, `type`, `payload`, `stack`, `endpoint`, `retry_after_seconds`, `strike_level`) | Payload sanitized via `sanitizePayload()`. |
| `logs_notifications` | `logNotification(record)` | `user_id`, `type`, `status` | Delivery audit trail. `type` is capped at the column's `varchar(50)` limit. `user_id` utilizes `ON DELETE SET NULL` |

Notes on the columns that constrain the record shape:

- `request_id` is a `uuid` column in `logs_api_access`, `logs_api_errors` and `logs_security_events`. `requestContext` only accepts a client `X-Request-Id` that is a valid uuid and generates one otherwise, so a bogus header can never make Postgres reject the whole row; the logger additionally nulls a non-uuid value. `logs_auth_failures.request_id` is `text` and keeps the raw value.
- `device_id` is the FK to `user_devices(id)`. The auth middleware resolves the device row of the request's auth session (`resolveDeviceId`, keyed on `user_devices.session_id`) and every log of that request carries it. Rows logged before a session exists (login anomalies, rate limits on anonymous calls) keep `device_id` null, and the FK is `ON DELETE SET NULL`, so a later device deletion nulls the pointer instead of dropping the audit row.
- `path` holds the request path only (`req.originalUrl`); the HTTP method is written to the `method` column.

### Crash reporting (Sentry)

[`core/sentry.js`](file:///f:/JustUS/Backend/core/sentry.js) exposes `initSentry()`, called at the top of [`index.js`](file:///f:/JustUS/Backend/index.js) before `require("./app")`. The DSN comes from `SENTRY_BACKEND_DSN` ([`config/env.js`](file:///f:/JustUS/Backend/config/env.js)); an empty value disables reporting, and a bad value or SDK initialization failure is caught and logged, so none of them block startup. `release` is derived at startup from the checked-out git commit as `justus-backend@<FULL_COMMIT_SHA>` (matching the release created for that commit), so deploys do not need to touch `.env`; when git is unavailable it is an explicit empty string (suppressing the SDK's automatic detection from CI commit variables such as `GITHUB_SHA`) and events are reported without release tagging. `environment` comes from `NODE_ENV`, `sendDefaultPii` is `false`, and the `RequestData` integration is configured with request bodies, headers, cookies, query strings and IP collection turned off. Tracing and event filters are left off. `SENTRY_AUTH_TOKEN` is not part of the backend runtime environment.

[`app.js`](file:///f:/JustUS/Backend/app.js) registers `setupSentryErrorHandler(app)` after every route and immediately before `errorHandler`. The SDK's channel-based `Express` integration is replaced by this explicit middleware, so a thrown 5xx is captured exactly once and 4xx `AppError`s / body-parser errors are skipped; the middleware then calls `next(err)`, leaving the JSON response and the Supabase error log untouched. Do not call Sentry from `errorHandler` — the error is already reported. The `OnUnhandledRejection` integration runs in `strict` mode, preserving Node's fail-fast behaviour (report, then exit code 1). `closeSentry()` flushes pending events during graceful shutdown.

[`test/sentry.test.js`](file:///f:/JustUS/Backend/test/sentry.test.js) covers the DSN/options including the git-derived `justus-backend@<FULL_COMMIT_SHA>` release, middleware placement in `createApp()`, one capture for 5xx, none for 4xx, the stripped request data, fail-fast on an unhandled rejection (child process), and startup without a DSN, without git, or after an SDK initialization failure.

### Cron monitoring wrapper

[`core/jobs/cronMonitor.js`](file:///f:/JustUS/Backend/core/jobs/cronMonitor.js) exports `runMonitoredJob({ monitorSlug, job, monitorConfig })` and `JOB_OUTCOMES` for Sentry Cron Monitoring. The `job` callback must return an explicit outcome object using `outcome: JOB_OUTCOMES.SUCCESS` (`success`), `FAILURE` (`failure`), `PARTIAL_FAILURE` (`partial_failure`) or `SKIPPED` (`skipped`). A missing or unrecognized outcome is reported as a failure (never as successful), so an internally caught exception cannot silently produce an `ok` execution.

- Before calling `job`, the wrapper sends an `in_progress` check-in for `monitorSlug`; when supplied, `monitorConfig` (schedule, check-in margin, max runtime, timezone) is sent on that initial check-in so the monitor can be upserted with the check-in.
- The final check-in reuses the initial `checkInId`, includes the job duration in seconds, and maps `success`/`skipped` to `ok` and `failure`/`partial_failure`/missing outcome/thrown exception to `error`. Sentry has no separate `skipped` check-in status, so a legitimate skip is reported as `ok` (never as a failure) while the returned `outcome` remains `skipped` for callers.
- When `job` throws, the `error` final check-in is sent in `finally` and the original exception is rethrown unchanged. Returned result objects are preserved unchanged. If the initial check-in fails, the wrapper skips the final check-in because no `checkInId` exists but still runs and completes the job; if the final check-in fails, the job result or thrown error is still preserved. Check-in failures are caught and written to stderr only (`[cron] check-in failed ...`) and never interrupt job execution.
- The wrapper does not call `logError()` or capture exceptions: jobs keep ownership of reporting their handled failures through the existing logger, so the wrapper does not create duplicate error records. Thrown exceptions also propagate unchanged to existing error handling.
- [`test/cronMonitor.test.js`](file:///f:/JustUS/Backend/test/cronMonitor.test.js) covers successful execution, thrown exceptions, explicit failure, partial failure, legitimate skip, missing/unknown outcome, initial and final check-in failures, and original-error preservation.
- All eight retention sweeps in `retentionJob.js` return explicit `JOB_OUTCOMES` results (including `partial_failure` for `sweepOldLogs()` and `sweepExpiredDriveTombstones()`, and `skipped` for R2-dependent jobs) and are wrapped by `startRetentionJobs()` with `runMonitoredJob()` using the stable monitor slugs and interval schedules documented in [Background Maintenance & Retention Jobs](file:///f:/JustUS/docs/backend/infrastructure/doc.md#background-maintenance--retention-jobs). Initial startup and periodic executions both send `in_progress` and final check-ins.

### Backend Sentry release workflow

[`sentry-backend-release.yml`](file:///f:/JustUS/.github/workflows/sentry-backend-release.yml) is a dedicated workflow independent of `validate.yml` that runs on every push to `main` with non-cancelling concurrency so only one release operation runs at a time. It checks out the exact `github.sha` commit with full history (`fetch-depth: 0`) and uses `scripts/release/sentry-backend-release.js` to derive the release identifier `justus-backend@<FULL_COMMIT_SHA>` directly from `github.sha`. It installs the pinned `@sentry/cli@4.8.0` package and authenticates with the GitHub secret `SENTRY_AUTH_TOKEN`, the GitHub variable `SENTRY_ORG`, and the GitHub variable `SENTRY_BACKEND_PROJECT` (exported to the Sentry CLI as `SENTRY_PROJECT`); the Flutter release uses the separate `SENTRY_FLUTTER_PROJECT` variable.

The workflow creates/reuses the release in the Backend Sentry project, associates commits with `sentry release set-commits <org>/<release> --auto` (falling back to `--local` from the full git history), and finalizes it. The release CLI operations are implemented in `scripts/release/sentry-backend-release.js`; commit association uses the GitHub integration in the Sentry organization (verify the repository is connected under Sentry's GitHub integration or via `npx --yes @sentry/cli@4.8.0 repo list <org>/` with `SENTRY_AUTH_TOKEN` set).

The workflow only manages Sentry metadata: it does not SSH into the server, run the deploy script, install dependencies, restart PM2, perform a health check, or register a `production` deploy. Production deployment is handled by the existing GitHub webhook/deploy script. The release identifies the pushed `github.sha`; the Backend derives `justus-backend@<FULL_COMMIT_SHA>` at startup from its checked-out commit, so the runtime release matches once the webhook deploys that commit. The workflow has `contents: read` permission.

---

## Client Error Handling Notes

- `AuthState.login()` performs the partner fetch and partnership sync after the session is established through the same `_refreshPartnership` helper used by `refreshPartnershipFromRealtime()` (`Flutter/lib/features/auth/auth_state.dart`). `PartnershipCoordinator.fetchPartnership()` propagates repository failures; `_refreshPartnership` logs them via `ErrorHandler.handle(..., showUI: false)`, and login additionally sets the non-blocking `auth_partnerSyncFailed` state message, so the session is kept and a later refresh/reconciliation can recover the partner. `InstallationRegistrar.register()` is best-effort and logs its failures without surfacing them.
- `ErrorHandler` centralizes context validation in `_resolveContext`, which accepts only a mounted supplied context or a mounted `navigatorKey.currentContext` fallback. `_scheduleUI` (`error_handler.dart:58`) defers UI dispatch through a post-frame callback when called during transient/mid-frame/persistent scheduler phases, and `handleGlobal()` always defers post-frame. `_showUI` (`error_handler.dart:193`) re-resolves and validates the context before reading `context.loc` or presenting a snackbar/dialog, catches UI presentation failures, and only logs when no mounted context is available.

---

## Document Status

Document created and saved to [`docs/backend/error-handling/doc.md`](file:///f:/JustUS/docs/backend/error-handling/doc.md).
