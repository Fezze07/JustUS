# Media Delete & Tombstone Retention Audit

Scope: the drive-item deletion path (`POST /api/v1/media/delete`), its soft-delete/tombstone lifecycle, the 90-day permanent purge, and the R2 orphan safety net. Closed history: `docs/fixing-phase-log.md` § Item index, items 41.1–41.11.

## Current Implementation

### Delete flow (soft delete)

```
DriveScreen context menu → DriveState.deleteItem(id) (optimistic removal + cache rewrite)
  → DriveRepository.deleteDriveItem(id) → ApiService.deleteMediaItem(id)
  → POST /api/v1/media/delete { id } (HMAC-signed, capability can_media_upload)
  → Backend deleteMediaController:
      - Reads drive_items(id, partnership_id, deleted_at) via adminSupabase
      - Idempotent: missing or already soft-deleted row → 200 no-op
      - Rejects 403 unless the caller is a member of the item's accepted partnership (AUTH-FAIL-004)
      - Soft-deletes with UPDATE drive_items SET deleted_at = now(), re-asserting
        id and partnership_id and adding `deleted_at IS NULL` (no timestamp overwrite);
        a failed update returns DB-WRITE-001
      - Performs no physical row delete and no R2 cleanup: favorites/reactions survive
        (no cascade) and the original object plus metadata.thumbnail stay in R2
  → Success → the facade sets `drive_deleted`; failure → DriveMutationCoordinator.delete
    restores both list snapshots and the screen stays open with the error toast
```

The row leaves the gallery through `v_drive_active_items` (`deleted_at IS NULL`) and appears in `v_drive_deleted_items`, the tombstone view the client synchronizes for local removal and media-cache invalidation. `drive_change_probe()` keeps tombstone timestamps in `max_updated_at`, so an offline soft delete is revalidated, while its `item_count` counts only active rows.

Client idempotency: `DriveRepository.deleteDriveItem` maps a `DB-NOT-FOUND-001` response (`_isAlreadyDeleted`) to success, so an optimistic delete is never resurrected by a stale retry. On a genuine network error the item is restored locally; the next sync reconciles the server state.

### Tombstone retention (90-day permanent purge)

- `retentionJob.js` runs `sweepExpiredDriveTombstones()` once at startup and every 24 h. It reads expired tombstones through `readAllPages()` (`select id, partnership_id, name, metadata, deleted_at`, `deleted_at IS NOT NULL AND deleted_at < now() - 90 days`, ordered by `id` in 1000-row pages).
- Per tombstone it builds a deduplicated key list from `name` and `metadata.thumbnail`, accepting only keys under the row's `uploads/{partnership_id}/` prefix. A missing or foreign original key is a cleanup failure that keeps the row.
- `deleteObjects(keys)` must resolve to exactly `keys.length`; a partial result or thrown error prevents the row delete. The R2 delete is idempotent, so a retry after a failed row delete safely re-requests already-removed keys.
- Only after the objects are gone does the job delete the row, re-asserting `id` and the selected `deleted_at`.
- `isConfigured()` is checked first: without R2 the sweep returns before reading anything, so a `deleteObjects()` return of `0` is never treated as successful cleanup and no row is removed.
- Each tombstone has its own `try`, so one R2 or database failure logs `retention.drive_tombstones.failed` with the item id and does not block the remaining eligible rows. Successful purges log `retention.drive_tombstones.purged`; a run with activity logs the `purged` / `failed` counts.

### R2 orphan safety net

- `retentionJob.js` runs `sweepStaleOrphanObjects()` every 6 h: lists finalized objects under `uploads/` and `profile/` (via `r2.service.listObjects`, which also returns `LastModified`), cross-checks against `drive_items.name`, `drive_items.metadata.thumbnail`, and `user_profiles.profile_pic_url`, and batch-deletes objects older than 24 h that no DB row references. Both reference reads are paginated in 1000-row pages ordered by table key (`readAllPages`), so a set larger than the PostgREST `max_rows` cap is never truncated.
- A tombstone row keeps counting as a reference until the purge removes it, so its media is never reclaimed early; the sweep remains the safety net for failed upload completions and for objects left behind when a wipe or purge could not finish.
- A grace window (24 h) protects objects uploaded-but-not-yet-registered (in-flight `/complete`).
- Incomplete multipart uploads remain handled by `sweepStaleMultipartUploads()` (48 h).
- Backend helpers exposed through `all_imports.js`: `listObjects`, `deleteObjects`, `listObjectKeys`.

## Findings

The following item is intentionally retained — it is a low-severity observation, not a bug in the delete path:

- **F-5. Delete shares the media rate-limit bucket with uploads** — `POST /media/delete` uses the same `mediaRateLimit` (ipMax 60 / userMax 40 per window) as `upload-urls` + `complete` (media.routes.js:25-30, 66-76). A bulk-delete pass burns the same allowance as uploads. Kept as-is for consistency with the other media routes.

Optimistic delete still restores the item locally on a genuine network error when the server state is unknown; an idempotent retry and the next refresh reconcile it.

---

**Tracking**: `todo.md` Phase 41 (status tracked only there, per the project's documentation rules in `.agents/skills/fix-workflow/SKILL.md`).
