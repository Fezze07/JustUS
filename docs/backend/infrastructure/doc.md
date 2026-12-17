# Backend Infrastructure & Operations Analysis

## Overview

This document provides a reverse-engineering analysis of the Node.js/Express infrastructure layer in JustUS, covering application initialization, middleware registration, background retention jobs, schedule sweeps, environment loading, barrel exports, and infrastructure discrepancy verification.

---

## Application Startup & Initialization Sequence

The application initialization sequence follows a strict synchronous-to-asynchronous progression ([`index.js`](file:///f:/JustUS/Backend/index.js), [`app.js`](file:///f:/JustUS/Backend/app.js), [`config/env.js`](file:///f:/JustUS/Backend/config/env.js)):

```
1. Environment Resolution (config/loadEnv.js)
   └── Reads JUSTUS_ENV_FILE or NODE_ENV (.env / .env.test) via dotenv.config()
2. Configuration Object Initialization (config/env.js)
   └── Parses numbers, lists, defaults (e.g. port: 5001, requestTimeoutMs: 15,000)
3. Barrel Import Resolution (all_imports.js)
   └── Exposes lazy getters for backend modules avoiding circular dependency deadlocks
4. Crash Reporting Initialization (core/sentry.js: initSentry())
   └── Sentry.init: DSN from SENTRY_BACKEND_DSN (empty disables), release from
       justus-backend@<checked-out commit>, omitted when git is unavailable),
       environment from NODE_ENV, no PII, no request body/headers/cookies/
       query, strict unhandled rejections
5. Express App Instantiation (app.js: createApp())
   ├── Disable 'x-powered-by'
   ├── Set 'trust proxy' (env.trustProxy = 1)
   ├── app.use(requestContext)               [Generates requestId]
   ├── app.use(timeoutMiddleware)            [single-shot socket timeout 15s; req.signal → Supabase]
   ├── app.use(configureSecurityHeaders)     [Helmet: CSP, HSTS, referrer]
   ├── app.use(handleCors)                   [Origin validation]
   ├── app.use(express.json / urlencoded)    [Body limit 1mb]
   ├── app.use(sanitizeRequest)              [Control-character stripping]
   ├── app.use(requestLogger)                [Access logging]
   ├── app.use('/auth', authCallbackRoutes)  [HTML Email callback pages]
   ├── app.use('/api', createApiRouter())    [Mounts /api/v1 routes]
   ├── setupSentryErrorHandler(app)          [Captures thrown 5xx once, then next(err)]
   └── app.use(errorHandler)                 [Global handler: AppError / body-parser 4xx / SYS-FAIL-001]
5. Server Binding & Listener (index.js)
   └── app.listen(env.port, "0.0.0.0") + SIGTERM/SIGINT graceful shutdown
6. Background Jobs Launch (index.js)
   ├── core/jobs/retentionJob.js: startRetentionJobs() — immediate initial sweeps + setInterval
   └── features/notifications/notificationWorker.js: startNotificationWorker() — immediate outbox drain + 5s poll + microtask wakeup
```

Sentry is initialized once, between the barrel import and `createApp()`. Its Express integration is deliberately replaced by `setupSentryErrorHandler(app)`, registered after every route and immediately before `errorHandler`: it captures a thrown 5xx error exactly once and calls `next(err)`, so the existing error response and Supabase logging are unchanged. 4xx `AppError`s and body-parser errors are skipped by the integration's default status rule (`status >= 500`). The Sentry middleware is a no-op when `SENTRY_BACKEND_DSN` is empty, and a missing or invalid value only logs a warning at startup. Runtime release tagging is derived at startup from the checked-out git commit as `justus-backend@<FULL_COMMIT_SHA>`; when git is unavailable it passes an explicit empty `release` (suppressing the SDK's automatic detection from CI commit variables such as `GITHUB_SHA`) without affecting startup, and an SDK initialization failure is caught and logged. The Backend runtime never reads or requires `SENTRY_AUTH_TOKEN`.

[`sentry-backend-release.yml`](file:///f:/JustUS/.github/workflows/sentry-backend-release.yml) runs on pushes to `main` with non-cancelling concurrency. It only creates/reuses, associates (`--auto`, falling back to `--local`) and finalizes the matching `justus-backend@<FULL_COMMIT_SHA>` release on the Backend Sentry project using `SENTRY_AUTH_TOKEN`, `SENTRY_ORG` and `SENTRY_BACKEND_PROJECT` (mapped to the CLI's `SENTRY_PROJECT`). It does not deploy the Backend, run the deploy script, restart PM2, check health or register a `production` deploy; those remain handled by the existing GitHub webhook/deploy script. The Backend derives its runtime release from the checked-out commit, so it matches the release once the webhook deploys the pushed SHA. See [Backend Sentry release workflow](file:///f:/JustUS/docs/backend/error-handling/doc.md#backend-sentry-release-workflow) for required settings, behavior and tests.

Request data is reduced to the method and URL (query string stripped): request headers, cookies, body, query parameters, IP/user info and stack-frame variables are not sent (`sendDefaultPii: false`, `dataCollection` all off, `RequestData` integration configured with every `include` flag false). `OnUnhandledRejection` is configured with `mode: "strict"`, so an unhandled rejection is reported and then exits the process with code 1, as Node does by default; the default warning-only mode would keep the process running. `closeSentry()` runs after the server and background workers have stopped, flushing pending events (2 s cap) before `process.exit(0)`; the existing 5 s force-exit timer still bounds a stuck shutdown.

---

## Background Maintenance & Retention Jobs

Background retention tasks are managed by [`retentionJob.js`](file:///f:/JustUS/Backend/core/jobs/retentionJob.js) and spawned when `startRetentionJobs()` is called at server startup. The shared Sentry Cron Monitoring wrapper lives in [`cronMonitor.js`](file:///f:/JustUS/Backend/core/jobs/cronMonitor.js) (`runMonitoredJob`, `JOB_OUTCOMES`); its contract, outcome mapping and check-in failure behavior are documented in [Cron monitoring wrapper](file:///f:/JustUS/docs/backend/error-handling/doc.md#cron-monitoring-wrapper). All nine jobs return an explicit outcome object using `JOB_OUTCOMES`: `success`, `failure`, `partial_failure` or `skipped`. Failures and partial failures keep the original error (`error: { message, name }`) or failure counters for callers, and the existing `logError()` records are unchanged. `startRetentionJobs()` wraps each of the nine jobs with `runMonitoredJob()` using the stable monitor definitions below, so both the immediate startup sweep and every `setInterval()` tick send Sentry Cron Monitoring check-ins. Sentry maps `success`/`skipped` to `ok` and `failure`/`partial_failure` to `error`; `stopRetentionJobs()` clears the nine timers as before.

### Sentry Cron Monitors

Each job is started through `runMonitoredJob({ monitorSlug, monitorConfig, job })`. The `in_progress` check-in carries `monitorConfig`, so Sentry upserts one monitor per slug on the first execution. Schedules use Sentry's `interval` schedule type to match the elapsed-time `setInterval()` model (not crontab expressions); `timezone` is recorded as `UTC` for consistency although interval schedules are timezone-independent. `checkinMargin` and `maxRuntime` are minutes: the margin tolerates late check-ins, and the maximum runtime bounds how long an `in_progress` check-in may remain open before Sentry marks it failed. The tolerances below are conservative bounds for the current DB/R2 sweeps and can be tightened from observed Sentry execution durations.

| Job | Monitor slug | Schedule | Timezone | checkinMargin | maxRuntime |
| --- | --- | --- | --- | --- | --- |
| `sweepExpiredNonces` | `retention-expired-nonces` | interval 6 hour | UTC | 5 | 10 |
| `sweepOldLogs` | `retention-old-logs` | interval 24 hour | UTC | 10 | 30 |
| `sweepStaleUserDevices` | `retention-stale-user-devices` | interval 24 hour | UTC | 10 | 15 |
| `sweepStaleMultipartUploads` | `retention-stale-multipart-uploads` | interval 6 hour | UTC | 5 | 15 |
| `sweepStaleOrphanObjects` | `retention-stale-orphan-objects` | interval 6 hour | UTC | 5 | 30 |
| `sweepExpiredInvitations` | `retention-expired-invitations` | interval 6 hour | UTC | 5 | 10 |
| `sweepSentNotifications` | `retention-sent-notifications` | interval 24 hour | UTC | 10 | 15 |
| `sweepExpiredCancellations` | `retention-expired-cancellations` | interval 6 hour | UTC | 5 | 10 |
| `sweepExpiredDriveTombstones` | `retention-expired-drive-tombstones` | interval 24 hour | UTC | 15 | 60 |

Every startup execution and every periodic timer execution is monitored with an `in_progress` check-in followed by the final `ok`/`error` check-in. Sentry check-in failures are non-fatal to the sweep, and R2 configuration skips still report an `ok` final check-in because `skipped` is a legitimate outcome.

### 1. Nonce Sweep (`sweepExpiredNonces`)
- **Target Table**: `public.request_nonces`.
- **Interval**: Every 6 hours (`NONCE_SWEEP_INTERVAL_MS = 6 * 60 * 60 * 1000`).
- **Logic**: Executes `DELETE FROM request_nonces WHERE expires_at < NOW()`.
- **Outcome**: `success` with the deleted count, or `failure` with the original error; failures still log `retention.nonces.failed`.
- **In-Memory Component**: `nonceStore.js` also runs an in-memory `Map` sweep every 10 minutes (`_sweepExpiredNonces`) to clear in-process JavaScript maps.

### 2. Log Sweep (`sweepOldLogs`)
- **Target Tables**: `logs_security_events`, `logs_api_access`, `logs_api_errors`, `logs_auth_failures`, `logs_notifications`.
- **Retention Period**: Configured via `LOG_RETENTION_DAYS` env var (**REQUIRED** — no code default; env.js throws if missing/invalid).
- **Interval**: Every 24 hours (`LOG_SWEEP_INTERVAL_MS = 24 * 60 * 60 * 1000`).
- **Logic**: Calculates cutoff date (`Date.now() - LOG_RETENTION_DAYS * 86,400,000`). Executes `DELETE FROM <table> WHERE created_at < cutoff`.
- **Outcome**: `success`, or `partial_failure` with `failedTables` when one or more table deletes fail. Every table is still attempted; each failure logs `retention.logs.failed` with its table.

### 3. R2 Incomplete Multipart Upload Abort (`sweepStaleMultipartUploads`)
- **Target**: Cloudflare R2 bucket (`env.r2BucketName`).
- **Interval**: Every 6 hours (`MULTIPART_SWEEP_INTERVAL_MS = 6 * 60 * 60 * 1000`).
- **Threshold**: Aborts uploads initiated more than 48 hours ago (`MULTIPART_MAX_AGE_MS = 48 * 60 * 60 * 1000`).
- **Logic**: Invokes AWS S3 SDK `ListMultipartUploadsCommand`, inspects `Initiated` timestamp, and sends `AbortMultipartUploadCommand` for expired uploads. The listing follows `IsTruncated` with `NextKeyMarker` / `NextUploadIdMarker` until the last page; each abort has its own `try`, so one rejected abort logs `retention.r2_multipart.abort_failed` and the sweep still aborts the remaining stale uploads.
- **Outcome**: `skipped` (`r2_not_configured`) when R2 credentials are incomplete; `partial_failure` with `aborted` / `failed` counters when any abort fails after listing; `failure` with the original error when listing fails; otherwise `success` with the counters.

### 4. R2 Orphaned-Object Sweep (`sweepStaleOrphanObjects`)
- **Target**: Cloudflare R2 bucket (`env.r2BucketName`) — finalized objects under `uploads/` + `profile/`.
- **Interval**: Every 6 hours (`ORPHAN_SWEEP_INTERVAL_MS = 6 * 60 * 60 * 1000`).
- **Threshold**: Deletes unreferenced objects older than 24 hours (`ORPHAN_MAX_AGE_MS = 24 * 60 * 60 * 1000`).
- **Logic**: Lists objects via `r2.service.listObjects` (keys + `LastModified`), builds the referenced-key set from `drive_items.name`, `drive_items.metadata.thumbnail` (thumbnail objects), and `user_profiles.profile_pic_url`, then batch-deletes (`deleteObjects`) any listed object not referenced and older than the cutoff. Both reference reads use `readAllPages()`, ordered by the table key (`drive_items.id`, `user_profiles.user_id`) and read in 1000-row pages until a short page, so the PostgREST `max_rows` cap cannot truncate the protected set. Acts as the safety net for failed upload completions and for objects left behind when a wipe or the tombstone purge could not finish; a tombstone row keeps counting as a reference until `sweepExpiredDriveTombstones` removes it, so its media is never reclaimed early. The 24 h cutoff exceeds the 300 s presigned-PUT lifetime so in-flight uploads are never swept. If either referenced-key read fails on any page, the sweep logs `retention.r2_orphan.failed` with the source (`drive_items` / `user_profiles`) and skips deletion for that run instead of treating the unread keys as orphans; R2 listing or deletion failures log the same event with source `r2`.
- **Referenced-key contract**: `fetchReferencedKeys()` returns a `Set` (possibly empty) on success and `null` when any reference read fails, so an error is distinguishable from a legitimate empty result.
- **Outcome**: `skipped` (`r2_not_configured`) when R2 credentials are incomplete; `failure` (`reason: "referenced_keys_unavailable"`) when `fetchReferencedKeys()` returns `null`; `failure` with the original error on R2 list/delete errors; otherwise `success` with the deleted count.

### 5. Partnership Cancellation Sweep (`sweepExpiredCancellations`)
- **Target Table**: `public.partnerships` rows with `status = 'cancelled'`.
- **Interval**: Every 6 hours (`CANCEL_SWEEP_INTERVAL_MS = 6 * 60 * 60 * 1000`).
- **Logic**: Calls the `partnership_expire_cancellations()` RPC, which reverts every row whose `cancel_expires_at <= now()` to `accepted` and clears `cancel_requested_by` / `cancel_expires_at`; `cancel_declined_at` is preserved. Logs `retention.cancellations` with the reverted count. The same RPC runs lazily inside `partnership_get_cancellation`, so a user opening the app after the 7-day deadline sees the restored pair immediately instead of waiting for the next tick. Expiry is silent — no push.
- **Outcome**: `success` with the reverted count, or `failure` with the original error; failures still log `retention.cancellations.failed`.

### 6. Partnership Invitation Sweep (`sweepExpiredInvitations`)
- **Target Table**: `public.partnerships` rows with `status = 'pending'`.
- **Interval**: Every 6 hours (`INVITATION_SWEEP_INTERVAL_MS = 6 * 60 * 60 * 1000`), plus once on startup.
- **Threshold**: Deletes pending rows older than 30 days (`INVITATION_RETENTION_DAYS = 30`).
- **Logic**: `DELETE FROM partnerships WHERE status = 'pending' AND created_at < cutoff`; logs `retention.invitations` with the deleted count. `partnership_get_pending_invitations()` and `partnership_accept()` independently ignore rows older than 30 days, and `partnership_request()` purges the caller's expired rows before its duplicate check, so expiry applies even between sweeps. Expiry is silent — no push.
- **Outcome**: `success` with the deleted count, or `failure` with the original error; failures still log `retention.invitations.failed`.

### 7. Durable Notification Outbox Worker (`notificationWorker.js`)
- **Target Table & RPCs**: `public.notification_outbox` + `public.notification_outbox_enqueue(...)` (single enqueue/dedup implementation shared by `dispatchNotification` and `media_complete_drive_upload`) + `public.notification_outbox_claim(worker_id, limit, lease_seconds)`.
- **Interval**: Started by `startNotificationWorker()` in [`index.js`](file:///f:/JustUS/Backend/index.js) (initial drain on startup + 5 s poll interval + non-blocking microtask wakeup on enqueue) and stopped gracefully on `SIGTERM`/`SIGINT` (`stopNotificationWorker()`).
- **Logic**: Claims due `pending` jobs atomically with `FOR UPDATE SKIP LOCKED` after recovering expired `processing` leases (`locked_until <= now()`). Dispatches via `sendNotificationToUser(...)`, retries transient failures with exponential backoff (`5_000 * 2^(attempts - 1)` ms capped at `300_000` ms) up to `max_attempts` (default 5), and transitions exhausted jobs to `status = 'exhausted'` (preserved for diagnosis alongside `last_error` and `last_result`).

### 8. Sent Notification Outbox Sweep (`sweepSentNotifications`)
- **Target Table**: `public.notification_outbox` rows with `status = 'sent'`.
- **Interval**: Every 24 hours (`NOTIFICATION_OUTBOX_SWEEP_INTERVAL_MS = 24 * 60 * 60 * 1000`), plus once on startup.
- **Threshold**: Deletes delivered rows whose `updated_at` is older than `NOTIFICATION_OUTBOX_RETENTION_DAYS` (optional env var, default **30 days**).
- **Logic**: `DELETE FROM notification_outbox WHERE status = 'sent' AND updated_at < cutoff`; logs `retention.notification_outbox` with the deleted count and logs `retention.notification_outbox.failed` without stopping the other sweeps. `pending`, `processing` and `exhausted` rows are never purged, so undelivered, in-flight and diagnosable failures are preserved. The delete is served by `idx_notification_outbox_status_updated_at`.
- **Outcome**: `success` with the deleted count, or `failure` with the original error.

### 9. Drive Tombstone Purge (`sweepExpiredDriveTombstones`)
- **Target Table & Objects**: `public.drive_items` rows with `deleted_at IS NOT NULL`, plus their original R2 object (`name`) and `metadata.thumbnail`.
- **Interval**: Every 24 hours (`DRIVE_TOMBSTONE_SWEEP_INTERVAL_MS = 24 * 60 * 60 * 1000`), plus once on startup.
- **Threshold**: Soft-deleted rows whose `deleted_at` is older than 90 days (`DRIVE_TOMBSTONE_RETENTION_DAYS = 90`).
- **Logic**: Reads the expired tombstones through `readAllPages()` (`select id, partnership_id, name, metadata, deleted_at`, filtered on `deleted_at`, ordered by `id`). Per row it builds a deduplicated key list from `name` + `metadata.thumbnail`, accepts only keys under `uploads/{partnership_id}/` (a missing or foreign original key retains the row), calls `deleteObjects(keys)` and requires a return of exactly `keys.length`, then deletes the row re-asserting `id` and `deleted_at`. R2 is skipped entirely when `isConfigured()` is false, so missing configuration never purges rows. Each tombstone has its own `try`: a partial/rejected R2 delete or a failed row delete logs `retention.drive_tombstones.failed` with the item ID, keeps the row for the next run (R2 delete is retried idempotently) and does not stop the remaining rows. Successful purges log `retention.drive_tombstones.purged` and a run with activity logs the `purged` / `failed` counts. `retention.started` includes `driveTombstoneRetentionDays` and `driveTombstoneSweepIntervalH`. `sweepStaleOrphanObjects()` uses the same R2 configuration check and keeps tombstones as references until their rows are purged, so the orphan sweep remains the safety net afterwards.
- **Outcome**: `skipped` (`r2_not_configured`) when `isConfigured()` is false; `failure` with the original error and `source: "drive_items"` when the tombstone read fails; `partial_failure` with `purged` / `failed` counters when any individual tombstone fails; otherwise `success` with the counters.

---

## Discrepancy & Verification Matrix

| Infrastructure Mechanism | Configured / Intended Behavior | Actual Runtime Behavior | Discrepancy Level | Impact |
|---|---|---|---|---|
| **PostgreSQL `pg_cron` vs. Node Retention** | `SKILL.md` mentions database cron job `logs_cleanup` (30 days retention). | Node.js `retentionJob.js` executes daily deletion with `LOG_RETENTION_DAYS` (default **90 days**); the SQL function is `logs_cleanup(p_days DEFAULT 90)` (aligned 2026-09-23) and not `pg_cron`-scheduled. | **NONE (RESOLVED)** | Node `retentionJob.js` is the single active driver; the SQL function shares the same 90-day default and can no longer truncate logs early. |
| **Nonce Memory Sweep vs. DB Sweep** | `nonceStore.js` sweeps memory every 10 min. `retentionJob.js` sweeps DB every 6h. | Memory sweep deletes in-process key after expiry; DB sweep deletes rows every 6h. | **NONE (SAFE)** | Dual-layer cleanup functions correctly. |
| **In-Memory Rate Limiting Map Sweeping** | `rateLimit.js` sweeps buckets/penalties every 15 min. | `_sweepRateLimitMaps()` deletes expired window entries. | **NONE (SAFE)** | Prevents unbounded memory growth. |
| **In-Memory Auth & Idempotency Map Sweeping** | `authRisk.service.js` and `idempotencyStore.js` sweep expired entries every 15 min. | `sweepExpiredLoginAttempts()` and `sweepExpiredResponses()` delete entries whose `expiresAt` has passed; both intervals are `unref()`ed so they never hold the process open. | **NONE (SAFE)** | Prevents unbounded process-heap growth from unique risk triples and idempotency keys. |
| **Module Barrel Export Pattern** | `all_imports.js` provides single import interface using ES5 getters. | 134 modules registered as dynamic getters (`get AppError() { return require(...); }`). | **NONE (SAFE)** | Prevents circular dependency deadlocks at startup. |
| **HTML Callback Pages** | `/auth/callback`, `/auth/invite` & `/auth/invite-callback` serve static HTML pages. | Defined in `routes/authCallbacks.js` using `templates/callbackPage.js`. | **NONE (SAFE)** | Serves friendly confirmation UI when deep links fail on desktop browsers, plus the informational landing linked by the partner invite email. |

---

## Document Status

Document created and saved to [`docs/backend/infrastructure/doc.md`](file:///f:/JustUS/docs/backend/infrastructure/doc.md).
