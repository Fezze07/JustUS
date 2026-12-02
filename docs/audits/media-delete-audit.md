# Media Delete & R2 Orphan Audit

Scope: the drive-item deletion path (`POST /api/v1/media/delete`), its R2 object cleanup, and the storage safety net. Related todo item: **5.2 R2 orphan on drive-item deletion**.

## Current Implementation

### Delete flow

```
DriveScreen context menu → DriveState.deleteItem(id) (optimistic removal + cache rewrite)
  → DriveRepository.deleteDriveItem(id) → ApiService.deleteMediaItem(id)
  → POST /api/v1/media/delete { id } (HMAC-signed, capability can_media_upload)
  → Backend deleteMediaController:
      - Reads drive_items(id, partnership_id, name, metadata) via adminSupabase
      - Idempotent: row already gone → 200 success (no-op)
      - Rejects 403 unless the caller is a member of the item's accepted partnership (AUTH-FAIL-004)
      - Deletes the drive_items row first (favorites/reactions cascade), re-asserting
        the partnership in the DELETE predicate (partnership_id.eq.Y) — defense in depth
      - Best-effort R2 cleanup via purgeR2Object(): deletes the full-size object and
        deletes metadata.thumbnail only when it shares the full-size object's owner
        prefix; failures are logged (media.delete.r2_cleanup_failed) and never block
        the response — an orphaned object is reclaimed by the retention sweep (below)
  → Success → snackbar; failure → local list restored
```

Rationale for the DB-first ordering:

- Deleting the row first means a failed row delete (the only transactional step) never leaves a dangling `drive_items` row pointing at a deleted object.
- R2 is a non-transactional side effect; a best-effort failure leaves an orphaned object, which the safety net below reclaims. An R2 outage therefore no longer blocks the user from deleting media.

Client idempotency: `DriveRepository.deleteDriveItem` maps a `DB-NOT_FOUND-001` response (`_isAlreadyDeleted`) to success, so an optimistic delete is never resurrected by a stale retry.

### Orphan safety net

- `retentionJob.js` runs `sweepStaleOrphanObjects()` every 6 h: lists finalized objects under `uploads/` and `profile/` (via the new `r2.service.listObjects`, which also returns `LastModified`), cross-checks against `drive_items.name`, `drive_items.metadata.thumbnail`, and `user_profiles.profile_pic_url`, and batch-deletes objects older than 24 h that no DB row references. The two reference reads are paginated in 1000-row pages ordered by table key (`readAllPages`), so a set larger than the PostgREST `max_rows` cap is never truncated.
- A grace window (24 h) protects objects uploaded-but-not-yet-registered (in-flight `/complete`).
- Incomplete multipart uploads remain handled by `sweepStaleMultipartUploads()` (48 h).
- Backend helpers exposed through `all_imports.js`: `listObjects` (new), `deleteObjects`, `listObjectKeys`.

## Findings

The following item is intentionally retained — it is a low-severity observation, not a bug in the delete path:

- **F-5. Delete shares the media rate-limit bucket with uploads** — `POST /media/delete` uses the same `mediaRateLimit` (ipMax 60 / userMax 40 per window) as `upload-urls` + `complete` (media.routes.js:25-30, 66-76). A bulk-delete pass burns the same allowance as uploads. Kept as-is for consistency with the other media routes.

Optimistic delete still restores the item locally on a genuine network error when the server state is unknown; an idempotent retry and the next refresh reconcile it.

---

**Tracking**: todo.md item 5.2 (status tracked only there, per the project's documentation rules in `.agents/skills/fix-workflow/SKILL.md`).