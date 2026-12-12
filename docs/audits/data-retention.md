# Data Retention Mechanisms & Policy Discrepancy Audit

## Executive Summary

This audit evaluates all automated data retention and cleanup mechanisms across the JustUS platform (Node.js backend, PostgreSQL / Supabase, Cloudflare R2 storage, and Flutter client caches).

It specifically resolves the reported discrepancy between PostgreSQL log retention (30 days) and Node.js backend retention (90 days).

---

## Data Retention Policy & Discrepancy Matrix

| Component | Target Artifact / Table | Scheduled Trigger / Interval | Retention Policy | Active Status | Conflict / Discrepancy |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Node.js Log Sweep** | `logs_security_events`<br>`logs_api_access`<br>`logs_api_errors`<br>`logs_auth_failures`<br>`logs_notifications` | Daily via `retentionJob.js` (`sweepOldLogs`) | **90 days** (`LOG_RETENTION_DAYS`) | **ACTIVE** | None |
| **PostgreSQL `logs_cleanup(p_days)`** | `logs_api_access`<br>`logs_api_errors`<br>`logs_security_events`<br>`logs_auth_failures`<br>`logs_notifications` | Stored procedure (`logs_cleanup.sql`), not cron-scheduled | **90 days default** (`p_days integer DEFAULT 90`; null/`< 1` rejected) | **MANUAL / INACTIVE CRON** | **NONE (Aligned 2026-09-23)** |
| **Node.js Nonce Sweep** | `request_nonces` | Every 6h via `retentionJob.js` (`sweepExpiredNonces`) | Expired timestamp (`lt("expires_at", now)`) | **ACTIVE** | None |
| **Node.js In-Memory Nonce Sweep** | `consumedNonces` Map | Every 10 min via `_sweepExpiredNonces()` | Expired timestamp | **ACTIVE** | None (Dual-layer) |
| **Node.js R2 Multipart Sweep** | Cloudflare R2 incomplete multipart uploads | Every 6h via `retentionJob.js` (`sweepStaleMultipartUploads`) | **48 hours** (`MULTIPART_MAX_AGE_MS`) | **ACTIVE** | None |
| **Node.js R2 Orphaned-Object Sweep** | Cloudflare R2 finalized objects under `uploads/` + `profile/` not referenced by `drive_items.name` / `drive_items.metadata.thumbnail` / `user_profiles.profile_pic_url` | Every 6h via `retentionJob.js` (`sweepStaleOrphanObjects`) | **24 hours** (`ORPHAN_MAX_AGE_MS`) | **ACTIVE** | None |
| **Node.js Partnership Cancellation Sweep** | `public.partnerships` rows with `status = 'cancelled'` | Every 6h via `retentionJob.js` (`sweepExpiredCancellations`) + lazily on `partnership_get_cancellation` | `cancel_expires_at <= now()` (7 days from the request) | **ACTIVE** | Reverts to `accepted`, clears the cancel fields, keeps `cancel_declined_at`; no push |
| **Node.js Partnership Invitation Sweep** | `public.partnerships` rows with `status = 'pending'` | Every 6h via `retentionJob.js` (`sweepExpiredInvitations`) + on startup | `created_at < now() - interval '30 days'` (`INVITATION_RETENTION_DAYS = 30`) | **ACTIVE** | Deletes expired invitations; the read RPC and accept RPC already ignore them; no push |
| **Node.js Notification Outbox Sweep** | `public.notification_outbox` rows with `status = 'sent'` | Every 24h via `retentionJob.js` (`sweepSentNotifications`) + on startup | `updated_at < now() - interval '30 days'` (`NOTIFICATION_OUTBOX_RETENTION_DAYS`, default 30) | **ACTIVE** | Deletes delivered jobs only; `pending`, `processing` and `exhausted` rows are preserved |
| **Node.js Drive Tombstone Purge** | `public.drive_items` rows with `deleted_at IS NOT NULL`, plus their `name` / `metadata.thumbnail` R2 objects | Every 24h via `retentionJob.js` (`sweepExpiredDriveTombstones`) + on startup | **90 days** after `deleted_at` (`DRIVE_TOMBSTONE_RETENTION_DAYS = 90`) | **ACTIVE** | Deletes the R2 original/thumbnail first, then the row (re-asserting `id` + `deleted_at`); missing R2 configuration, an invalid key, a partial/rejected R2 delete or a failed row delete keeps the tombstone and logs `retention.drive_tombstones.failed` for retry |
| **Flutter Media Cache** | Local R2 image/video files | Automated via `MediaCacheManager` (`flutter_cache_manager`) | **30 days** (`stalePeriod`) / **300 objects** | **ACTIVE** | None |
| **Flutter Local Checkpoints** | `SharedPreferences` checkpoint keys | Cleared on user logout / data wipe | Indefinite until manual clear or logout | **ACTIVE** | None |

---

## Detailed Investigation: 30-Day (PostgreSQL) vs 90-Day (Node) Discrepancy

### 1. PostgreSQL Function Analysis

* **SQL File**: [`supabase/schemas/public/functions/logs_cleanup.sql`](file:///f:/JustUS/supabase/schemas/public/functions/logs_cleanup.sql)
* **Defined Policy** (since 2026-09-23, todo 5.1):
  ```sql
  CREATE OR REPLACE FUNCTION public.logs_cleanup(p_days integer DEFAULT 90)
    RETURNS void
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $function$
  DECLARE
    v_cutoff timestamp with time zone;
  BEGIN
    IF p_days IS NULL OR p_days < 1 THEN
      RAISE EXCEPTION 'logs_cleanup: p_days must be a positive integer';
    END IF;
    v_cutoff := now() - make_interval(days => p_days);
    DELETE FROM public.logs_api_access WHERE created_at < v_cutoff;
    DELETE FROM public.logs_api_errors WHERE created_at < v_cutoff;
    DELETE FROM public.logs_security_events WHERE created_at < v_cutoff;
    DELETE FROM public.logs_auth_failures WHERE created_at < v_cutoff;
    DELETE FROM public.logs_notifications WHERE created_at < v_cutoff;
  END;
  $function$;
  ```
* **Cron Registration**: No `pg_cron` schedule migration is committed in `supabase/` (the extension function exists, but `cron.schedule` is not executed via migration script).

### 2. Node.js Retention Job Analysis

* **File**: [`Backend/core/jobs/retentionJob.js`](file:///f:/JustUS/Backend/core/jobs/retentionJob.js#L21-L48)
* **Defined Policy**:
  ```javascript
  `const LOG_RETENTION_DAYS = env.logRetentionDays;` // REQUIRED env var (env.js throws if missing)
  const cutoff = new Date(Date.now() - LOG_RETENTION_DAYS * 24 * 60 * 60 * 1000).toISOString();
  ```
* **Execution**: Started automatically in `index.js` on server startup via `startRetentionJobs()`. Runs every 24 hours.

### 3. Resolution of Discrepancy

* **Which behavior is actually active?**
  - **Node.js 90-day retention is currently ACTIVE** at runtime because `retentionJob.js` runs automatically on server initialization.
  - The PostgreSQL `logs_cleanup()` SQL function exists in the database schema, but is **NOT actively scheduled via `pg_cron`** in code.
* **How was the conflict resolved (2026-09-23, todo 5.1)?**
  - The SQL function was parameterized to `logs_cleanup(p_days integer DEFAULT 90)` and aligned to the Node `LOG_RETENTION_DAYS = 90` window; NULL and `< 1` values raise an exception.
  - A manual or `pg_cron` invocation of the SQL function now honors the **same 90-day default** as the Node job, so it can no longer silently truncate logs to 30 days.

---

## Technical Analysis of All Data Retention Layers

### 1. Database & Security Log Cleanup
* **Target Tables**: `logs_security_events`, `logs_api_access`, `logs_api_errors`, `logs_auth_failures`, `logs_notifications`.
* **Current Active Mechanism**: Node.js `sweepOldLogs()` in `retentionJob.js`.
* **Execution Schedule**: Executed once immediately on server startup, then every 24 hours via `setInterval`.
* **Configuration**: `LOG_RETENTION_DAYS` environment variable (**REQUIRED** — no code default; env.js throws if missing/invalid).
* **Failure Mode**: `logs_cleanup()` now defaults to the same 90-day window (`p_days integer DEFAULT 90`), so a manual/`pg_cron` invocation no longer truncates logs earlier than the backend's configured retention requirement.

---

### 2. Nonce Retention (Replay Attack Prevention)
* **Target Table & Memory**: Supabase `request_nonces` table & `consumedNonces` Map in `nonceStore.js`.
* **Memory Cleanup**: Dual-layer architecture:
  - In-memory `consumedNonces` Map swept every 10 minutes via `_sweepExpiredNonces()` in `nonceStore.js`.
  - Database table `request_nonces` swept every 6 hours via `sweepExpiredNonces()` in Node.js `retentionJob.js` using `.lt("expires_at", now)`.
* **Effectiveness**: **SAFE & CONSISTENT**. Dual-layer cleanup prevents memory leaks while ensuring stale database nonces are purged.

---

### 3. Cloudflare R2 Stale Multipart Upload Cleanup
* **Target Bucket**: Cloudflare R2 `just-us` storage bucket.
* **Mechanism**: `sweepStaleMultipartUploads()` using AWS S3 SDK (`ListMultipartUploadsCommand` and `AbortMultipartUploadCommand`). The listing follows `IsTruncated` using `NextKeyMarker` / `NextUploadIdMarker`, so uploads past the first 1000-entry page are still seen. Each abort is attempted in its own `try` block: a rejected abort is counted and logged as `retention.r2_multipart.abort_failed` without skipping the remaining uploads, and the run logs `retention.r2_multipart` with the `aborted` / `failed` counts.
* **Execution Schedule**: Runs every 6 hours (`MULTIPART_SWEEP_INTERVAL_MS`).
* **Cutoff Period**: 48 hours (`MULTIPART_MAX_AGE_MS = 48 * 60 * 60 * 1000`).
* **Effectiveness**: **ACTIVE & NECESSARY**. Prevents abandoned or interrupted chunked file uploads from consuming storage quota indefinitely.

---

### 3b. Cloudflare R2 Orphaned-Finalized-Object Cleanup
* **Target Bucket**: Cloudflare R2 `just-us` storage bucket — finalized objects under `uploads/` + `profile/`.
* **Mechanism**: `sweepStaleOrphanObjects()` lists objects via `r2.service.listObjects` (returns `LastModified`), compares against referenced keys from `drive_items.name`, `drive_items.metadata.thumbnail` (thumbnail objects from the 5.5 pipeline), and `user_profiles.profile_pic_url`, and batch-deletes unreferenced objects (`deleteObjects`) older than the cutoff. Both reference reads go through `readAllPages()`, which orders by the table key (`drive_items.id`, `user_profiles.user_id`) and reads 1000-row pages until a short page, so the PostgREST `max_rows = 1000` cap can never truncate the referenced-key set.
* **Failure Handling**: a failed referenced-key read (including any page after the first) is logged as `retention.r2_orphan.failed` with the source (`drive_items` / `user_profiles`) and aborts deletion for that run, so a partial key set can never mark live objects as orphans; R2 listing or deletion failures log the same event with source `r2`.
* **Execution Schedule**: Runs every 6 hours (`ORPHAN_SWEEP_INTERVAL_MS`).
* **Cutoff Period**: 24 hours (`ORPHAN_MAX_AGE_MS = 24 * 60 * 60 * 1000`).
* **Grace Window Rationale**: A 24 h cutoff is well above the 300 s presigned-PUT lifetime, so uploads in flight (PUT done, `/complete` pending) are never swept.
* **Effectiveness**: **ACTIVE & NECESSARY**. Acts as the safety net for aborted upload-completions (todo 5.3, done 2026-09-23) and for objects left behind by an incomplete wipe or tombstone purge; tombstone rows keep counting as references until the 90-day purge removes them, so their media is never reclaimed early, and no unbounded orphan accumulation remains.

---

### 3c. Partnership Invitation Expiry
* **Target Table**: `public.partnerships` rows with `status = 'pending'`.
* **Mechanism**: `sweepExpiredInvitations()` in Node.js `retentionJob.js` deletes pending rows whose `created_at` is older than 30 days (`INVITATION_RETENTION_DAYS`). The sweep runs once on startup and then every 6 hours (`INVITATION_SWEEP_INTERVAL_MS`), and logs `retention.invitations` with the deleted count.
* **Read/accept behavior**: `partnership_get_pending_invitations()` returns only pending rows created within the last 30 days, and `partnership_accept()` refuses an older row, so expiry takes effect immediately even before the sweep. `partnership_request()` purges the caller's expired rows before its duplicate check, so an expired invitation cannot block a new request or collide with a re-invite to the same recipient.
* **Failure Mode**: a failed delete logs `retention.invitations.failed` and does not stop the other retention jobs; the expired row remains hidden from the RPC and unactionable through accept in the meantime.
* **Effectiveness**: **ACTIVE**. Bounds the pending-invitation list by a 30-day window instead of relying on the PostgREST 1,000-row cap.

---

### 3d. Delivered Notification Outbox Retention
* **Target Table**: `public.notification_outbox` rows with `status = 'sent'`.
* **Mechanism**: `sweepSentNotifications()` in Node.js `retentionJob.js` deletes delivered rows whose `updated_at` is older than `NOTIFICATION_OUTBOX_RETENTION_DAYS` (optional env var, default 30 days). The sweep runs once on startup and then every 24 hours (`NOTIFICATION_OUTBOX_SWEEP_INTERVAL_MS`), and logs `retention.notification_outbox` with the deleted count.
* **Preserved Rows**: `pending`, `processing` and `exhausted` rows are never purged, so undelivered jobs, in-flight leases and diagnosable exhausted failures remain until the worker resolves them.
* **Failure Mode**: a failed delete logs `retention.notification_outbox.failed` and does not stop the other retention jobs; the sent rows simply survive to the next tick.
* **Effectiveness**: **ACTIVE**. Bounds the outbox table to the retention window instead of letting delivered records accumulate forever.

---

### 3e. Drive Tombstone Purge (90-Day Soft-Delete Retention)
* **Target Table & Objects**: `public.drive_items` rows with `deleted_at IS NOT NULL`, plus the original R2 object (`name`) and its optional `metadata.thumbnail`.
* **Mechanism**: `sweepExpiredDriveTombstones()` in Node.js `retentionJob.js` reads expired tombstones through `readAllPages()` (`select id, partnership_id, name, metadata, deleted_at`, `deleted_at IS NOT NULL AND deleted_at < cutoff`, ordered by `id`, 1000-row pages) and processes each row independently.
* **Object Deletion**: builds a deduplicated key list of the original and the thumbnail, accepting only keys under the row's `uploads/{partnership_id}/` prefix; a missing or foreign original key is a failure that keeps the row. `deleteObjects(keys)` must resolve to exactly `keys.length`; a partial result or thrown error prevents the database delete, and an already-removed object is safely retried.
* **Row Deletion**: only after the R2 objects are gone does it delete the row, re-asserting both `id` and the selected `deleted_at`. A failed row delete keeps the tombstone and logs the failure, so the next run retries the R2 deletion (idempotent) and the row delete.
* **Failure Isolation**: each tombstone has its own `try`, so one failing item does not stop the remaining eligible rows. Failures log `retention.drive_tombstones.failed` with the item ID (or the read source) and successes log `retention.drive_tombstones.purged`; a run with activity logs the `purged` / `failed` counts.
* **Missing R2 Configuration**: `isConfigured()` is checked first; without R2 the sweep returns before reading or deleting anything, so a `deleteObjects()` return of `0` is never mistaken for successful cleanup and no row is removed.
* **Execution Schedule**: Runs once on startup and then every 24 hours (`DRIVE_TOMBSTONE_SWEEP_INTERVAL_MS`); `retention.started` reports `driveTombstoneRetentionDays: 90` and `driveTombstoneSweepIntervalH: 24`.
* **Orphan Interaction**: `sweepStaleOrphanObjects()` is unchanged. A tombstone row keeps counting as a reference until it is purged, so its media is never reclaimed early; after the purge (and once the R2 object is older than the 24 h cutoff) the orphan sweep remains the safety net.
* **Effectiveness**: **ACTIVE**. Bounds soft-deleted rows and their media to the 90-day recovery window instead of retaining tombstones and unreferenced-looking media indefinitely.

---

### 4. Client-Side Media & Storage Cache Retention (Flutter)
* **Media Cache**: Managed by `MediaCacheManager` ([`media_cache_manager.dart`](file:///f:/JustUS/Flutter/lib/core/media/media_cache_manager.dart#L15)).
  - **Stale Period**: 30 days (`stalePeriod: Duration(days: 30)`).
  - **Object Cap**: Maximum 300 objects (`maxNrOfCacheObjects: 300`).
  - **Behavior**: Downloads and caches signed R2 media locally. Older files are automatically purged when exceeding 30 days or when the 300 object limit is breached.
* **Local Checkpoints**: Managed by `CacheService` ([`cache_service.dart`](file:///f:/JustUS/Flutter/lib/core/local_storage/cache_service.dart)).
  - **Keys**: `chk_game_answers`, `chk_moods`, `chk_bucket_items`, `chk_drive_items`, `chk_miss_you`.
  - **Retention**: Persisted in `SharedPreferences` until explicitly cleared via `LogoutUtils.performLogout()` or user data wipe (`ProfileState.debugWipeData()`).

---

## Recommended Remediation Plan

1. **Unify Log Retention Standard**: ✅ DONE (2026-09-23, todo 5.1)
   - `logs_cleanup.sql` was updated to accept an explicit retention parameter defaulting to 90 days matching `LOG_RETENTION_DAYS`:
     ```sql
     CREATE OR REPLACE FUNCTION public.logs_cleanup(p_days integer DEFAULT 90)
       RETURNS void
       LANGUAGE plpgsql
       SET search_path TO 'public'
       AS $function$
     DECLARE
       v_cutoff timestamp with time zone;
     BEGIN
       IF p_days IS NULL OR p_days < 1 THEN
         RAISE EXCEPTION 'logs_cleanup: p_days must be a positive integer';
       END IF;
       v_cutoff := now() - make_interval(days => p_days);
       DELETE FROM public.logs_api_access WHERE created_at < v_cutoff;
       DELETE FROM public.logs_api_errors WHERE created_at < v_cutoff;
       DELETE FROM public.logs_security_events WHERE created_at < v_cutoff;
       DELETE FROM public.logs_auth_failures WHERE created_at < v_cutoff;
       DELETE FROM public.logs_notifications WHERE created_at < v_cutoff;
     END;
     $function$;
     ```
   - Applied to the live remote project and verified via `pg_get_functiondef`.

2. **Single Primary Driver**: ✅ DONE (2026-09-23, todo 5.1)
   - Node.js `retentionJob.js` remains the single active retention driver (`sweepOldLogs()` daily, `LOG_RETENTION_DAYS = 90`).
   - The PostgreSQL `logs_cleanup(p_days)` function is **not** `pg_cron`-scheduled; if it is ever invoked manually it now uses the same 90-day default, so no redundant conflicting window remains.
