# JustUS — Fixing Phase · Master Todo List

> **Purpose**: the live worklist for verified defects. Everything already closed is archived in [`docs/fixing-phase-log.md`](docs/fixing-phase-log.md) (→ Outcome by phase, → Item index, → Decisions of record).
> **This file is tracked and committed with each fix.** Rules for working an item: `.agents/skills/fix-workflow/SKILL.md`.
> **How to use**: tick `[ ]` → `[x]` as you complete an item. Each item lists the source doc(s), target `file:line`, the exact defect, the concrete fix and acceptance criteria.
> **Finding-ID prefixes**: `17.x` media delivery, `18.x` retention/backend safety, `21.x` schema/RLS/DB invariants, `22.x` docs/dead code, `23.x` regression tests, `24.x` first-use correctness/security, `25.x` auth/logout/session lifecycle, `32.x` auth/navigation test fidelity, `33.x` lifecycle and async test reliability, `34.x` backend test infrastructure.
>
> **Priority tags**:
> - 🔴 `CRITICAL` — breaks core flows or leaks data for real users
> - 🟠 `HIGH` — significant functional defect / security gap
> - 🟡 `MEDIUM` — degraded UX / correctness under specific conditions
> - 🟢 `LOW` — cleanup, dead code, docs, test coverage

**Latest audit baseline (2026-11-24, branch `dev`)**: Flutter analysis clean and **439 tests passed**; `Backend/npm test` **305 passed / 27 suites**, lint 0 errors / 4 warnings; backend syntax and circular-dependency checks passed; duplication scan exited 0 (with reported clones). `npm run validate` could not start in this Windows PowerShell environment because `bash` is unavailable. SQL scripts were not run locally (no `bash` or `psql`); read-only checks against the linked Supabase project are documented in the audit. The Android debug build did not complete with the installed JDK 26; a build on the CI's JDK 21 and a signed release build remain unverified.

**Test-suite fidelity audit (2026-12-01, branch `dev`)**: static/read-only review of 85 Flutter test files, 27 Backend Jest test files and 21 SQL test files. No tests were executed during this audit. Findings and coverage gaps are tracked in Phases 32–34; the SQL runner's optional-skip behavior is tracked in 34.2.

---

## Phase 0 — Ground truth & safety net

- [ ] **0.1 Re-run the baseline before touching anything**
  - Commands: `cd Flutter && flutter analyze && flutter test`; `cd Backend && npm test && npm run check && npm run madge:circular`; root `npm run scan:duplicates`.
  - Latest observed: 439 Flutter tests pass and analysis is clean; 305 backend tests / 27 suites pass, lint has 0 errors / 4 warnings; syntax, circular-dependency and duplication commands exit 0.
  - `npm run validate` currently stops before checks on this Windows host because it invokes `bash`; SQL tests were not run locally.
  - Acceptance: the baseline is reproducible in the chosen CI environment, including SQL tests, and any runner limitations are resolved or documented.

- [ ] **0.2 Confirm the migration/apply path before any SQL item**
  - `supabase/schemas/**` is the source of truth; there are no tracked migrations. Applying a schema change means `npx supabase@3.4.0 db query --remote --yes --file <script>.sql` (fix-workflow §1.9).
  - Acceptance: the linked project is reachable, or every Phase 21 item is explicitly left `Unverified` with the query that still needs to run.

# Phase 27 — Drive, storage and backend reliability

## Completed items retained for history

### 27.1 Add video selection to the Drive picker (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-11-30, on `dev`)** — `MediaPickerService.showPickerSheet()` now offers a "Video" tile inside the existing `!imagesOnly` block, calling `ImagePicker.pickVideo(source: ImageSource.gallery)` and wrapping the result in `XFile(video.path, mimeType: _mimeFromName(video.name))`; `_mimeFromName` gained the video extensions so `DriveState.addFileItemR2` classifies the pick as `MediaType.video` instead of falling back to `image/jpeg` (the platform returns `XFile(path)` with no MIME). New `drive_fromVideo` key in EN/IT + regenerated l10n; the profile avatar's `imagesOnly: true` sheet still shows only camera/gallery · **Verification**: `flutter analyze` clean; `flutter test test/media_picker_service_test.dart` 2 passed (default sheet shows Take Photo / From Gallery / Video / Audio / Document (PDF); `imagesOnly` hides Video, Audio and Document); full `flutter test` 510 passed · **Residual**: `pickVideo` can return `.m4v`/`.webm`/`.mkv`/`.3gp`, which now carry their true MIME and are rejected by `MediaService`'s existing `video` allow-list (mp4/quicktime/avi) with the standard invalid-MIME error; `DriveScreen._uploadFile`'s null-MIME `image/jpeg` fallback remains tracked as 27.2; the platform picker itself is not exercised by a test (`_picker` is static)
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/shared/utils/ui/media_picker_service.dart`, `Flutter/lib/features/drive/screens/drive_screen.dart`, `Flutter/lib/core/localization/intl_it.arb`, `Flutter/lib/core/localization/intl_en.arb`, `Flutter/test/media_picker_service_test.dart`.
- **Defect**: Users cannot select existing videos from the Drive picker despite the application already supporting video uploads and playback.
- **Fix**: Add a video selection option using `ImagePicker.pickVideo()` with `ImageSource.gallery`. Preserve the existing image, audio and PDF options and keep `imagesOnly: true` restricted to images for profile-picture selection. Add the corresponding Italian and English translations.
- **Acceptance**: Videos can be selected from the Drive picker and passed to the existing upload flow. All existing picker options continue working, and the profile-picture picker remains image-only.

### 27.2 Resolve missing MIME types correctly (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-11-30, on `dev`)** — removed the unconditional `image/jpeg` fallback from `DriveScreen._uploadFile()`. `MediaService.inferMimeFromPath()` is now the single nullable extension→MIME map (images, video, audio, PDF), used by both `MediaService._inferMime()` (which keeps `application/octet-stream` only for the generic file type) and `MediaPickerService` when the platform returns no MIME. Unknown extensions arrive at `DriveScreen` with a null MIME and are rejected with the new `drive_unsupportedFile` message instead of being uploaded as images · **Verification**: `flutter gen-l10n`; `flutter analyze` clean; `flutter test test/media_mime_test.dart test/media_picker_service_test.dart` 4 passed; full `flutter test` 512 passed; grep `image/jpeg` 0 fallback call sites in `drive_screen.dart` · **Residual**: the platform picker itself is still not exercised by a test (`_picker` is static); formats outside the upload allow-list (`.m4v`, `.webm`, `.mkv`, `.3gp`, `.aac`, `.flac`, HEIC) are now rejected client-side before upload; `MediaType.file` still accepts `application/octet-stream` from other callers that pass it explicitly
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/drive/screens/drive_screen.dart`, `Flutter/lib/features/drive/drive_state.dart`, `Flutter/lib/shared/utils/ui/media_picker_service.dart`, `Flutter/lib/core/media/media_service.dart`, relevant media upload tests.
- **Defect**: Files without MIME metadata can be incorrectly classified as images, causing videos and other supported formats to enter the wrong upload path.
- **Fix**: Remove the unconditional `image/jpeg` fallback. Resolve missing MIME types from the actual file extension using a shared mapping, preserving the existing supported image, video, audio and PDF formats. Reject unsupported or unrecognized formats instead of silently treating them as images.
- **Acceptance**: Missing MIME metadata is resolved correctly for supported formats. Videos reach `MediaType.video`, and unknown formats never default to `image/jpeg`.

### 27.3 Align video upload metadata with LightCompressor output (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-01, on `dev`)** — `MediaService.uploadMedia()` now describes the bytes it actually uploads: after compression, `effectiveUpload()` (`media_service.dart:238-258`) derives the upload filename's extension and the `Content-Type` from `compressed.path` (falling back to the source MIME only when the path has no known extension), so a `.mov` compressed to `.mp4` is presigned/PUT/completed as `video/mp4` with a `.mp4` key, and a `.png` compressed to `.jpg` as `image/jpeg`; the original name still goes in `originalName` metadata. The source format is still validated before compression (`sourceMime`), and a compression fallback returns the original path so its own extension/MIME are preserved. · **Verification**: `flutter analyze` clean; `flutter test test/media_mime_test.dart` 5 passed (new `effectiveUpload` cases: mov→mp4, png→jpg, fallback unchanged); full `flutter test` 527 passed. · **Residual**: no end-to-end `uploadMedia()` test (LightCompressor/FlutterImageCompress are static platform calls), so the presign/PUT/complete threading is covered by the helper test plus code review only.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/core/media/media_service.dart`, `Flutter/lib/core/media/compression_service.dart`, relevant media upload tests.
- **Defect**: When LightCompressor produces an MP4 from an input with another extension, the uploaded content can have a different format from the MIME type and extension used for its R2 object.
- **Fix**: Determine the effective MIME type and upload filename extension from the actual file returned by compression. Keep the original filename separately in metadata. When compression falls back to the original file, preserve its actual format and extension.
- **Acceptance**: The uploaded file's actual format, R2 object extension and `Content-Type` always agree, both when compression succeeds and when it falls back to the original file. Original filename metadata remains preserved.

### 27.4 Generate partnership-scoped R2 keys for Drive uploads (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-04, on `dev`)** — Profile uploads are now image-only at both entry points. `media.schemas.js:3` owns the shared `imageMimeTypes` list, reused by `r2.service`'s image allow-list so the two cannot drift; `presignBatchSchema`'s `superRefine` (`media.schemas.js:25-36`) rejects a `folder: "profile"` batch whose descriptors are not `type: "image"` with a supported MIME (`image/jpeg`, `image/png`, `image/webp`, `image/gif`) with `API-VALIDATION-001`, and `completeProfileUpload()` (`mediaWorkflow.service.js:129-134`) re-checks type + MIME before any DB write, so completion never trusts the presign result. Chose schema rejection over per-descriptor failures because a profile batch is a single descriptor and should fail before `createUploadUrl`; Drive validation is unchanged. **Verification**: `cd Backend && npm test` (eslint 0 errors / 4 pre-existing warnings; Jest 30 suites / 343 tests passed, including new presign non-image/unsupported-MIME and completion video/`image/svg+xml` cases in `test/media.routes.test.js`), `npm run check` exit 0, `npm run madge:circular` exit 0. **Residual**: Flutter still restricts the profile picker with `imagesOnly: true`, which is now a UX convenience rather than the security boundary; no end-to-end R2 PUT test (mock-only backend tests).
- **Sources**: Current-code review.
- **Files**: `Backend/features/media/media.schemas.js`, `Backend/features/media/mediaWorkflow.service.js`, `Backend/features/media/r2.service.js`, relevant backend routes and tests.
- **Original Defect (resolved)**: Each partner uploaded Drive objects into a separate user-scoped R2 prefix, despite all Drive items belonging to a shared `partnership_id`.
- **Remaining Defect**: The profile upload workflow accepts media types other than images because the backend does not enforce an image-only restriction.
- **Fix**: Drive storage keys use `uploads/{partnershipId}/`, with the accepted partnership resolved server-side. Original files and thumbnails share the same partnership prefix. Profile pictures remain under `profile/{userId}/`. Complete the implementation by enforcing image-only uploads for the profile folder at both presigning and metadata registration. Do not rely on Flutter-side restrictions or trust previously issued upload descriptors.
- **Acceptance**:
  - New Drive images, videos, audio files, PDFs and thumbnails are stored under the correct partnership prefix.
  - Profile pictures remain user-scoped under `profile/{userId}/`.
  - Profile upload presigning accepts only supported image types and image MIME types.
  - Profile completion independently rejects non-image types and unsupported MIME types.
  - Requests attempting to register videos, audio files, PDFs or generic files as profile pictures are rejected.
  - Upload authorization, size restrictions and existing Drive MIME validation remain enforced.

### 27.5 Update media ownership validation and download authorization (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-02, on `dev`)** — Replaced `isOwnedStorageKey()` and `parseStorageKeyOwner()` with `parseStorageKey()` + `assertStorageKeyScope()` (`Backend/features/media/mediaWorkflow.service.js:63-95`), enforcing exact `uploads/{partnershipId}/{file}` vs `profile/{userId}/{file}` structure. `registerCompletedUpload()` (`mediaWorkflow.service.js:97-173`) now validates `kind === "profile"` keys against `profile/{user.profileId}/` and `kind === "drive"` keys (main + `metadata.thumbnail`) against `uploads/{partnershipId}/` using server-resolved `getPartnershipId(user.profileId)` (preserving in-flight `cancelled` completion). `getSignedDownloadUrl()` (`mediaWorkflow.service.js:204-246`) routes `uploads/` strictly to `drive_items` (requiring `driveItem.partnership_id === parsed.scopeId` and `isPartnershipMember(partnershipId, userId)`) and `profile/` strictly to `user_profiles` (owner or accepted partner), with zero user-scoped Drive fallback. Left `media.schemas.js` and `media.controller.js` (`storageKeysToPurge`) untouched (schema rejections would mask 403 `AUTH-FAIL-004`; delete cleanup belongs to 27.6). · **Verification**: `cd Backend && npm test` (eslint 0 errors / 4 pre-existing warnings; Jest 28 suites / 322 tests passed including updated `test/media.routes.test.js`), `npm run check` exit 0, `npm run madge:circular` exit 0 · **Residual**: R2 cleanup prefixes remain tracked in 27.6; docs remain tracked in 27.7.
- **Sources**: Current-code review.
- **Files**: `Backend/features/media/mediaWorkflow.service.js`, `Backend/features/media/media.schemas.js`, `Backend/features/media/media.controller.js`, relevant backend tests.
- **Defect**: Existing upload completion and download authorization rules are incompatible with partnership-scoped Drive object keys.
- **Fix**: Update storage-key validation according to media ownership:
  - Drive objects must belong to the partnership associated with the upload and its `drive_items` record.
  - Only members of that partnership may access its original files and thumbnails.
  - Profile objects must continue matching their individual profile owner.
  - Resolve all ownership information server-side and never authorize access based only on the numeric ID contained in an R2 key.
  - Remove obsolete user-scoped Drive ownership assumptions and compatibility logic.
- **Acceptance**: Both partners can access all authorized objects in their shared Drive. Users outside the partnership cannot access its files or thumbnails. Profile-picture ownership rules remain unchanged.

### 27.6 Update R2 cleanup for partnership-scoped storage (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-02, on `dev`)** — Updated all R2 cleanup paths for partnership-scoped storage: `storageKeysToPurge()` (`Backend/features/media/media.controller.js:43-51`) now enforces the `uploads/{item.partnership_id}/` prefix for both main and `metadata.thumbnail` keys on `/media/delete` (preserving DB-first delete + `media.delete.r2_cleanup_failed` logging); `deletePartnershipMedia()` (`Backend/features/partnership/partnership.service.js:5-13,59`) now deletes only `uploads/{partnershipId}/` (best-effort with `console.error`) on cancellation acceptance; `deleteUserR2Objects()` (`Backend/features/user/user.controller.js:13-32`) resolves `getPartnershipId(userId, { acceptedOnly: true })` and `getPartnerId(userId)` before deleting anything, removing `uploads/{partnershipId}/` (when accepted) plus `profile/{userId}/` and `profile/{partnerId}/` without touching `uploads/{userId}/` or `uploads/{partnerId}/`. Verified `retentionJob.js` (`sweepStaleOrphanObjects` / `fetchReferencedKeys`) and `r2.service.js` (`deleteObject` / `deleteObjects` / `deleteObjectsByPrefix`) already handle `uploads/{partnershipId}/` + `profile/{userId}/` without user-scoped assumptions, so neither needed code changes. · **Verification**: `cd Backend && npm test` (eslint 0 errors / 4 pre-existing warnings; Jest 28 suites / 326 tests passed across updated `media.routes.test.js`, `partnership.routes.test.js`, `user.routes.test.js`, `retentionJob.test.js`), `npm run check` exit 0, `npm run madge:circular` exit 0 · **Residual**: documentation updates remain tracked in 27.7.
- **Sources**: Current-code review.
- **Files**: `Backend/features/media/media.controller.js`, `Backend/features/user/user.controller.js`, `Backend/features/partnership/partnership.service.js`, `Backend/core/jobs/retentionJob.js`, `Backend/features/media/r2.service.js`, relevant backend tests.
- **Defect**: Existing cleanup operations target individual Drive prefixes and are incompatible with the new partnership-scoped storage layout.
- **Fix**: Update storage cleanup according to the new ownership model:
  - Individual Drive deletion removes the original object and its thumbnail.
  - Partnership dissolution acceptance removes the entire `uploads/{partnershipId}/` prefix.
  - Account wipe removes the shared Drive prefix and the appropriate individual profile-picture prefixes.
  - Keep the orphan sweep consistent with the new key structure.
  - Preserve best-effort cleanup, retryability and failure logging.
- **Acceptance**: Drive deletion, partnership dissolution, account wipe and orphan cleanup remove the correct objects without deleting unrelated profile pictures or media belonging to another partnership. Cleanup remains safe to retry.

### 27.7 Complete storage tests and documentation (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-02, on `dev`)** — Added explicit cross-partner download coverage (partner `77` accessing shared Drive item and thumbnail under `uploads/5/`) in `Backend/test/media.routes.test.js` (completing full acceptance coverage across `r2.service.test.js`, `media.routes.test.js`, `partnership.routes.test.js`, `user.routes.test.js`, and `retentionJob.test.js`), and updated `docs/features/shared-drive/doc.md`, `docs/backend/api-architecture/doc.md`, `docs/features/partnership/doc.md`, `docs/features/profile-settings/doc.md`, and `docs/fixing-phase-log.md` (#57) to document partnership-scoped `uploads/{partnershipId}/` Drive storage, individual `profile/{userId}/` storage, strict route/DB ownership verification, and cleanup rules; removed all stale user-scoped Drive assumptions. · **Verification**: `cd Backend && npm test` (eslint 0 errors / 4 pre-existing warnings; Jest 28 suites / 327 tests passed), `npm run check` exit 0, `npm run madge:circular` exit 0; `rg` across `docs/` and `Backend/{features,utils}` confirms 0 stale `uploads/{userId}` / `parseStorageKeyOwner` / `isOwnedStorageKey` references · **Residual**: none for the R2 partnership-scoped storage refactor (27.4–27.7 complete).
- **Sources**: Current-code review.
- **Files**: Relevant tests under `Backend/test/`, `docs/features/shared-drive/doc.md`, `docs/backend/api-architecture/doc.md`, `docs/features/partnership/doc.md`, `docs/features/profile-settings/doc.md`, `docs/audits/data-retention.md`, `docs/fixing-phase-log.md`.
- **Defect**: Existing tests and documentation describe a storage layout that will no longer be used.
- **Fix**: Update tests and documentation to describe partnership-scoped Drive storage, individual profile-picture storage, authorization rules, upload completion and cleanup behavior. Remove obsolete user-scoped Drive assumptions and migration requirements.
- **Acceptance**: Tests cover uploads, completion, thumbnail access, cross-partner access, unauthorized access, individual deletion, partnership cleanup and account wipe. Documentation consistently describes the final storage architecture.

### 27.8 Introduce a durable notification outbox and background worker  (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-04, on `dev`)** — Broke the CommonJS initialization cycle by removing the module-load destructuring of `sendNotificationToUser` in `notificationOutbox.service.js`; `processOutboxJob()` now resolves the default delivery handler lazily through the `all_imports` getter (`notificationOutbox.service.js:246`). Production starts with `index.js` requiring `notificationWorker`, which loads `notificationOutbox.service` and previously triggered `all_imports` -> `notification.service` while `notificationOutbox.service` was still initializing, so `notification.service` captured `enqueueNotification`/`triggerNotificationWorker` as `undefined` from the partial modules. With the lazy resolution the load graph is acyclic (service -> outbox/worker, worker -> outbox, outbox -> nothing from notifications), so every handler is defined regardless of entry order; outbox persistence, claiming, retry/backoff, worker lifecycle, HTTP `202` dispatch and SQL coverage are unchanged. **Verification**: new `Backend/test/notificationInitialization.test.js` loads the worker first, spies on the outbox enqueue and asserts `dispatchNotification()` reaches it; confirmed the test reproduces the old failure (`TypeError: enqueueNotification is not a function`) when the module-load destructuring is restored; `cd Backend && npm test` (eslint 0 errors / 4 pre-existing warnings; Jest 31 suites / 344 tests passed), `npm run check` exit 0, `npm run madge:circular` exit 0. **Residual**: other modules still destructure `all_imports` getters at load time; no notification module participates in a load cycle now, but the same pattern elsewhere remains a latent version of this bug class.
- **Sources**: Current-code review.
- **Files**: `Backend/features/notifications/`, `Backend/index.js`, `Backend/all_imports.js`, `supabase/migrations/`, relevant backend tests.
- **Defect**: Fire-and-forget notification dispatch can lose events when requests fail or the backend shuts down before delivery.
- **Fix**: Implement a database-backed notification outbox and a background worker. Support atomic job claiming, delivery status, retry attempts, exponential backoff, expired-job recovery and a maximum retry limit. Reuse the existing notification delivery service. Start and stop the worker through the backend lifecycle. Do not rely exclusively on in-memory queues or timers.
- **Acceptance**: Pending notifications survive backend restarts, are processed without blocking HTTP requests, and are retried after temporary failures. Concurrent workers cannot claim the same active job. Exhausted jobs remain observable for diagnosis.

### 27.9 Enqueue Drive notifications during backend media completion (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-04, on `dev`)** — Re-verified the previously implemented flow end to end. `media_complete_drive_upload()` (`supabase/schemas/public/functions/media_complete_drive_upload.sql`) validates `uploads/{partnershipId}/...` key scope and partnership membership, upserts `drive_items`, and in the same transaction enqueues one `driveItemAdded` outbox job only for accepted partnerships, using the server-resolved partner and trusted sender display name with `idempotency_key = 'drive_item_added:' || item.id`; client-supplied partner/name metadata is ignored. `completeDriveUpload()` invokes the RPC, wakes the worker non-blockingly only when a job was inserted, and returns without waiting for FCM; `completeProfileUpload()` never enqueues. Every acceptance criterion is met in the current code, so the item is closed; the only outstanding work is the duplicated outbox-insert logic, already tracked as separate item 27.12. **Verification**: `npx supabase@3.4.0 db query --remote --yes --file supabase/test/media_complete_drive_upload.test.sql` passed (`1 grants, 2 atomic enqueue + trusted params + retry idempotency, 3 membership/prefix guards, 4 rollback atomicity`); `cd Backend && npm test` 31 suites / 344 tests passed (lint 0 errors / 4 pre-existing warnings, including `test/media.routes.test.js` completion RPC mapping, retry deduplication and profile-no-notification cases); `npm run check` exit 0, `npm run madge:circular` exit 0. **Residual**: shared `notification_outbox_enqueue` refactor remains open as 27.12 (no behavior gap in this item).
- **Sources**: Current-code review.
- **Files**: `Backend/features/media/mediaWorkflow.service.js`, `Backend/features/media/media.controller.js`, `Backend/features/notifications/`, `supabase/schemas/public/functions/`, relevant backend and SQL tests.
- **Defect**: Drive upload persistence and partner notification dispatch are separate operations. A successful upload can therefore remain unannounced when the client notification request fails.
- **Fix**: Enqueue `driveItemAdded` from the backend media completion flow only for Drive uploads, never profile-picture uploads. Persist the Drive item and its notification outbox event atomically. Use a unique idempotency key so repeated media completion requests cannot enqueue duplicate notifications. Resolve the authorized partner and notification parameters using trusted backend data. Return successful media completion without waiting for FCM delivery.
- **Acceptance**: Every newly completed Drive upload creates exactly one durable notification job. Retried completion requests do not create duplicate jobs. Profile uploads never generate Drive notifications. Database failures cannot leave the Drive item persisted without its corresponding notification job.

### 27.10 Remove Flutter-side Drive upload notification dispatch (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-02, on `dev`)** — Removed the client-side `driveItemAdded` dispatch from `DriveRepository.uploadDriveItemToR2()` (`Flutter/lib/features/drive/drive_repository.dart`); `notifyPartnerOnce` remains for `reactionAdded` and the other client-triggered events. Drive upload notifications are now enqueued only by the backend outbox (`media_complete_drive_upload`). Updated `docs/app/notifications/doc.md` (type table row 7 now backend-only / IMPLEMENTED, reaction line refs) and `docs/features/shared-drive/doc.md` (upload diagram + step 6 describe backend-owned notification, reaction line refs). · **Verification**: `flutter analyze` clean; `flutter test test/drive_reaction_upsert_test.dart test/drive_incremental_cursor_test.dart test/drive_paging_test.dart test/drive_sync_test.dart` 20/20 passed. · **Residual**: none; `reactionAdded` stays client-triggered by design.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/drive/drive_repository.dart`, relevant Flutter repository tests, `docs/features/shared-drive/doc.md`, `docs/app/notifications/doc.md`.
- **Defect**: Flutter remains responsible for notifying the partner after media uploads, duplicating responsibility that should belong to the backend and potentially producing missing or duplicate notifications.
- **Fix**: Remove the client-side `driveItemAdded` notification dispatch. Keep the shared `notifyPartnerOnce()` functionality for unrelated features that still use client-triggered notifications. Update documentation and tests to reflect backend-owned Drive upload notifications.
- **Acceptance**: Flutter no longer sends a separate partner notification after Drive uploads. Successful uploads rely exclusively on the backend notification outbox, and temporary FCM failures do not cause upload failures or duplicate client-side notifications.

### 27.11 Fix audio MIME detection and classification in Drive (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-02, on `dev`)** — Added AAC/FLAC to the shared extension→MIME map and to both audio allowlists (`MediaService._allowedMimes`, `r2.service.js`), and added `MediaService.mediaTypeForMime()` as the single classifier used by `DriveState.addFileItemR2()` and `DriveScreen._uploadFile()`; `application/octet-stream` and other unknown types are now rejected with `drive_unsupportedFile` instead of silently stored as `file`, while `application/pdf` stays `file`. Updated the audio MIME row in `docs/features/shared-drive/doc.md` and added Flutter/backend tests. · **Verification**: `flutter analyze` clean; `flutter test test/media_mime_test.dart test/drive_item_screen_test.dart test/drive_sync_test.dart test/drive_reaction_upsert_test.dart` 23/23 passed; `cd Backend && npm test` 30 suites / 340 tests passed (lint 0 errors / 4 pre-existing warnings). · **Residual**: AAC/FLAC playback still depends on `audioplayers` platform codecs; Flutter and backend now accept the same audio MIME list.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/shared/utils/ui/media_picker_service.dart`, `Flutter/lib/features/drive/screens/drive_screen.dart`, `Flutter/lib/features/drive/drive_state.dart`, `Flutter/lib/core/media/media_service.dart`, `Flutter/lib/features/drive/drive_repository.dart`, `Flutter/lib/features/drive/drive_models.dart`, `Flutter/lib/features/drive/widgets/drive_grid_item.dart`, `Flutter/lib/features/drive/screens/drive_item_screen.dart`, relevant Flutter tests.
- **Defect**: Audio files with missing or incorrectly mapped MIME types are registered as generic files instead of audio. The Drive grid consequently displays the PDF icon, and the detail screen uses the generic file view instead of the audio player. Audio MIME mappings and accepted MIME types are also inconsistent: AAC and FLAC are not included in the current audio MIME validation list.
- **Fix**: Centralize and correct file-extension-to-MIME detection. Ensure all supported audio extensions resolve to their actual audio MIME types and are consistently classified as `MediaType.audio` throughout upload, backend validation, metadata registration and retrieval. Align the accepted audio MIME types between Flutter and the backend. Do not silently classify unknown formats as PDFs or generic files when their actual type cannot be established; reject unsupported formats with a clear error. Preserve actual PDFs as `MediaType.file`.
- **Acceptance**: Supported audio formats, including AAC and FLAC where supported by the backend and player, are registered as audio and display the audio icon and audio player. PDFs continue displaying as documents. Unknown formats are handled explicitly. Tests cover MIME inference, media classification, upload validation, database metadata and detail-screen rendering.

### 27.12 Centralize notification outbox enqueueing (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-04, on `dev`)** — Added `public.notification_outbox_enqueue(...)` (`supabase/schemas/public/functions/notification_outbox_enqueue.sql`) as the single outbox-persistence implementation. One `INSERT ... ON CONFLICT (idempotency_key) DO NOTHING` handles both cases: a NULL key always creates a new pending job, while a duplicate key returns the existing row with `deduplicated = true`; `max_attempts` and `next_attempt_at` are parameters with table defaults. `enqueueNotification()` (`Backend/features/notifications/notificationOutbox.service.js:62-82`) now calls the RPC instead of issuing insert/upsert queries, and `media_complete_drive_upload()` calls it inside its transaction, preserving atomicity and the existing `notification_enqueued` semantics (job id still returned only for a new job). Function EXECUTE is restricted to `postgres`/`service_role`. **Verification**: both functions applied to the linked remote project; `supabase/test/notification_outbox_enqueue.test.sql` passed (grants, defaults, NULL-key jobs, key idempotency, explicit options), `media_complete_drive_upload.test.sql` passed (atomic enqueue, trusted params, retry dedup, rollback), and `rpc_execute_grants.test.sql` passed after adding its missing `auth.users` fixture rows; `cd Backend && npm test` 31 suites / 344 tests passed (lint 0 errors / 4 pre-existing warnings), `npm run check` exit 0, `npm run madge:circular` exit 0, `node scripts/generate_pgdelta_manifest.js --check` up to date. **Residual**: no behavior change intended; `media_complete_drive_upload` deliberately keeps returning a null job id on dedup to preserve its previous response contract.
- **Sources**: Current-code review.
- **Files**: `Backend/features/notifications/notificationOutbox.service.js`, `supabase/schemas/public/functions/`, `supabase/test/`.
- **Defect**: The backend service and `media_complete_drive_upload()` currently implement outbox insertion separately, creating duplicated persistence and idempotency logic.
- **Fix**:
  - Implement a shared SQL enqueue function with safe idempotency handling.
  - Replace the direct INSERT/UPSERT implementation in `notificationOutbox.service.js` with the shared RPC.
  - Reuse the same function in `media_complete_drive_upload()`, preserving transaction atomicity.
  - Restrict RPC execution to `postgres` and `service_role`.
- **Acceptance**: Both backend notification enqueueing and Drive completion use the same SQL implementation. Duplicate idempotency keys are handled correctly, and SQL tests verify persistence, deduplication and permissions.

### 27.13 Add automatic retention for completed notification outbox records (🟡 LOW)
- [x] **Status: ✅ FIXED (2026-12-04, on `dev`)** — Added `sweepSentNotifications()` to `Backend/core/jobs/retentionJob.js` (startup + every 24 h) which deletes `notification_outbox` rows with `status = 'sent'` and `updated_at` older than `NOTIFICATION_OUTBOX_RETENTION_DAYS` (new optional env var, default 30). `pending`, `processing` and `exhausted` rows are never touched, and the delete is served by the existing `idx_notification_outbox_status_updated_at` index. Failures log `retention.notification_outbox.failed` without stopping the other sweeps. **Verification**: `cd Backend && npm test` 31 suites / 346 tests passed (new cases assert the `status = 'sent'` + 30-day `updated_at` cutoff, the retention log, and that a failed purge is logged while other sweeps still run; lint 0 errors / 4 pre-existing warnings), `npm run check` exit 0, `npm run madge:circular` exit 0, pgdelta manifest `--check` up to date. **Residual**: none; `NOTIFICATION_OUTBOX_RETENTION_DAYS` is documented in `.env.example` / `.env.test`.
- **Sources**: Current-code review.
- **Files**: `Backend/core/jobs/retentionJob.js`, `Backend/test/retentionJob.test.js`, relevant notification outbox SQL files and documentation.
- **Defect**: Successfully delivered notification records accumulate indefinitely in `notification_outbox`.
- **Fix**:
  - Define a configurable retention period for completed `sent` records.
  - Automatically delete expired `sent` records through the existing retention job.
  - Preserve `pending`, `processing` and `exhausted` records.
- **Acceptance**: Old `sent` records are automatically purged according to the retention policy. Active and exhausted jobs remain untouched. Tests verify the cleanup criteria and retention job integration.

### 27.14 Handle notification API results instead of logging false successes (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-04, on `dev`)** — `BaseRepository.notifyPartnerOnce()` (`Flutter/lib/core/network/base_repository.dart:185-226`) now inspects the `ResultWrapper` returned by `ApiService.notifyPartner()` instead of logging blindly. `Success` (HTTP 202) logs `accepted/queued` and logs `deduplicated` when the backend reports `deduplicated: true`; it never claims FCM delivery. `GenericError` logs `rejected` with the HTTP status, backend error code, `request_id` and diagnostic message, and `NetworkError` logs a dedicated `network failure` line. The method still catches everything (fire-and-forget contract preserved) so a failed notification can never surface or undo the game/Drive/etc. mutation that triggered it. Added a `createApiService()` seam (overridable in tests, default unchanged) so the full `ApiService` → `_safeCall` → log path runs against a mocked `http.Client`. **Verification**: new `Flutter/test/notify_partner_result_test.dart` 5/5 passed (202 queued, 202 deduplicated, 429 with code/requestId/message, 500, SocketException network); full `flutter test` 568 passed; `flutter analyze` clean. **Residual**: none.
- **Sources**: Runtime Flutter logs from 2026-12-03; current-code review.
- **Files**: `Flutter/lib/core/network/base_repository.dart`, `Flutter/lib/core/network/api_service.dart`, `Flutter/lib/shared/utils/extensions/result_extensions.dart`, relevant notification tests.
- **Defect**: Fire-and-forget notification requests can fail without producing an exception, while Flutter still records them as successfully sent. This makes notification failures difficult to diagnose and incorrectly suggests that the backend accepted requests that actually failed.
- **Fix**: Explicitly inspect the `ResultWrapper` returned by `ApiService.notifyPartner()`:
  - Log success only when the backend returns a successful response confirming that the notification was accepted or deduplicated.
  - Distinguish an accepted/queued notification from an actually delivered FCM notification.
  - Handle `GenericError` by logging its HTTP status, application error code, request ID and relevant diagnostic message.
  - Handle `NetworkError` with a dedicated network-failure log.
  - Preserve the fire-and-forget contract: notification failures must not undo an already successful feature mutation or propagate as failures to the game, Drive or other repositories.
  - Never classify an HTTP 4xx or 5xx response as a successful notification request.
- **Acceptance**: HTTP 202 produces an accurate accepted/queued log. HTTP 400, 429 and 500 responses never produce success logs and retain their diagnostic information. Network failures are distinguishable from backend failures. Notification failures remain isolated from the original feature operation.

## Phase 32 — Authentication & screen-flow test fidelity (🟡 MEDIUM)

### 32.1 Exercise the production partnership route after login (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-03, on `dev`)** — Rewrote the first scenario to drive the real `LoginScreen` form through the real login path (`AuthState.login()`): the sequenced `PartnershipRepository` fails the login-time lookup and succeeds on the route-time one, `AuthNavigationUtils.determinePostAuthRouteName` is the production resolver, and `generateAppRoute` + the real `MainShell` handle the push. `AuthState`/`PartnerState` stay real; only `AuthRepository`/`UserRepository` external boundaries and the partnership response are faked. Removed the manual `getPartnership()`/`syncPartnership()` setup and the custom `MaterialApp` redirect route. · **Verification**: `flutter analyze` clean; `flutter test test/auth_navigation_consistency_test.dart` 3/3 passed (asserts two served lookups, first `NetworkError`, final `MainShell`, no `PartnerScreen`, `partnerId` 77 / `partnershipId` 9001 reconciled). · **Residual**: unrelated feature states (homepage/profile/mood/bucket) are no-op stubs to keep the widget tree honest without network; the two remaining scenarios still call `determinePostAuthRouteName` directly for resolver-only coverage.
- **Sources**: Test-suite audit (F-01); current-code review.
- **Files**: `Flutter/test/auth_navigation_consistency_test.dart:58,68-86`, `Flutter/lib/shared/utils/auth/auth_navigation_utils.dart:9-31`, `Flutter/lib/features/home/screens/main_shell.dart:131-136`.
- **Defect**: The test prepares the state and reproduces production navigation logic inside the test, so a regression in the real route table or `MainShell` redirect can remain undetected.
- **Fix**: Drive the test through the production route table and real `MainShell`. Keep `AuthState`, `PartnerState` and their lifecycle behavior real; fake only the partnership repository response. Remove the manual `getPartnership()`/`syncPartnership()` setup and the custom redirect route.
- **Acceptance**: The test starts from the real login/navigation flow, exercises the failed initial partnership lookup and subsequent successful route-time lookup, and verifies the actual app settles on the correct screen with `AuthState` and `PartnerState` reconciled.

### 32.2 Keep the real AuthState logout teardown in the disposal-race test (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-03, on `dev`)** — Removed `_ControllableLogoutAuthState`: the test now uses the real `AuthState.logout()` with a Completer-backed `_GatedAuthRepository` that records the installation revocation and blocks only `signOut()`. The teardown is started in the real async zone (`tester.runAsync`) so cache/storage/media clearing can progress, the calling route is replaced while sign-out is still gated, and releasing the gate completes the production sequence. Assertions cover the revocation call, `signOut()` execution, session/partner clearing, cleared stored user id and the final Login route without the disposed context. · **Verification**: `flutter analyze` clean; `flutter test test/logout_navigation_lifecycle_test.dart` 1/1 passed. · **Residual**: `onClearFeatureStates` is not registered in this scenario (RealtimeSyncScope wiring is tracked by 32.4); file/platform caches are exercised only through the installed test mocks.
- **Sources**: Test-suite audit (F-02); current-code review.
- **Files**: `Flutter/test/logout_navigation_lifecycle_test.dart:14-25,71`, `Flutter/lib/features/auth/auth_state.dart:884-911`, `Flutter/lib/shared/utils/auth/logout_utils.dart:37-40`.
- **Defect**: The test verifies navigation around a fake teardown, not whether the real logout sequence remains safe when the initiating screen is disposed during an awaited operation.
- **Fix**: Use the production `AuthState.logout()` implementation and control only the external repository operation with a Completer-backed fake `AuthRepository`. Preserve the screen-disposal timing and assert the real teardown completes before navigation.
- **Acceptance**: The test blocks the real sign-out/revocation boundary, disposes the caller screen, releases the Completer, and verifies that the production logout sequence clears the session and still reaches Login without using the disposed context.

### 32.3 Trigger logout through the actual ProfileScreen controls (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-03, on `dev`)** — Replaced `MainShellState.switchToTab(6)` and the direct `LogoutUtils.performLogout(profileContext)` call with the real UI: the test taps the `Profilo` bottom-nav item, taps the `DISCONNETTI SESSIONE` tile, and confirms the `Disconnetti` dialog button. The production `AuthState.logout()` runs against a Completer-backed `_GatedAuthRepository` that records the installation revocation and blocks only `signOut()`; the confirmation is dispatched inside `tester.runAsync` so the shared media cache is created on the root zone (a fake-async-created cache never completes its second clear). A `NavigatorObserver` on the production route table waits for the Login push. The stale-redirect test now starts the same real teardown, lets `MainShell` redirect to Partner while sign-out is still gated, then releases it and asserts logout wins. · **Verification**: `flutter analyze` clean on the changed files; `flutter test test/main_shell_partner_redirect_test.dart` 5/5 passed (asserts revocation of `install-id`, `signOut()` reached, session still valid before the gate, final Login route, no Partner route, `MainShell`/`ProfileScreen` gone, session and partner cleared). · **Residual**: feature states stay no-op stubs; the redirect test drives `LogoutUtils.performLogout` from a boot route rather than the Profile tile (the tile flow is covered by the first test).
- **Sources**: Test-suite audit (F-03); current-code review.
- **Files**: `Flutter/test/main_shell_partner_redirect_test.dart:161-300`, `Flutter/lib/features/settings/screens/profile_screen.dart:99-100`, `Flutter/lib/shared/utils/auth/logout_utils.dart:9-40`, `Flutter/lib/features/home/screens/main_shell.dart:131-136`.
- **Defect**: These tests bypass the user's tab selection, logout button, confirmation dialog and production `AuthState.logout()` transition. They cannot catch a broken UI callback or a redirect that runs against a stale session.
- **Fix**: Exercise the real tab control, tap the ProfileScreen logout action, confirm the dialog, and use real `AuthState` with only external auth/repository boundaries faked. Coordinate the in-flight teardown with Completers instead of toggling `isLoggedIn` manually.
- **Acceptance**: A widget test reaches Profile through the actual tab UI, confirms logout through the visible dialog, waits for the real logout operation, and verifies that Login is the final route and no queued partnership redirect runs afterward.

### 32.4 Register logout feature-state cleanup through RealtimeSyncScope (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `logout_state_reset_test.dart:180-188` and `logout_unconditional_test.dart:142` assign `auth.onClearFeatureStates` directly. Production registers this callback inside `RealtimeSyncScope.didChangeDependencies()` and creates/starts the realtime service there.
- **Sources**: Test-suite audit (F-04); missing RealtimeSyncScope integration coverage.
- **Files**: `Flutter/test/logout_state_reset_test.dart:180-188`, `Flutter/test/logout_unconditional_test.dart:142-144`, `Flutter/test/realtime_sync_service_test.dart:239-270,370-454`, `Flutter/lib/core/realtime/realtime_sync_scope.dart:22-46,104-110`, `Flutter/lib/features/auth/auth_state.dart:910`.
- **Defect**: Manually assigning the callback duplicates production wiring and allows the logout tests to pass even if the app root stops registering feature-state cleanup or fails to dispose the realtime service.
- **Fix**: Mount the real `RealtimeSyncScope` in the logout integration tests and let it register `onClearFeatureStates`. Add focused scope-level coverage for provider wiring, service startup and disposal. Keep only external Supabase/realtime boundaries fake; do not recreate the callback in test setup.
- **Acceptance**: With the production scope mounted, a real `AuthState.logout()` clears the registered feature states without test-assigned callbacks. Unmounting the scope disposes its service and subscriptions, and the test fails if either registration or cleanup is removed.

### 32.5 Start logout reset coverage from a genuinely authenticated AuthState (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `logout_state_reset_test.dart` saves `userId` to `StorageService` in setup (`:160-162`) but never establishes an access token in `AuthState`. `AuthState.isLoggedIn` is derived from `_accessToken`, not the stored user ID, so the test enters `logout()` already logged out and its final `isLoggedIn == false` assertion is vacuous. `_revokeInstallationId()` is skipped by its logged-in guard.
- **Sources**: Test-suite audit (F-06); current-code review.
- **Files**: `Flutter/test/logout_state_reset_test.dart:160-162,190-190,250-252`, `Flutter/lib/features/auth/auth_state.dart:92,735-746,961-963`.
- **Defect**: The reset test does not exercise the authenticated logout path even though its storage fixture appears to represent a logged-in user; installation revocation and the before/after session transition are not verified.
- **Fix**: Establish the session through `AuthState.setLoginData()` (or the same production login path used by the app), then configure the fake repository/installation-ID boundary to observe revocation. Keep stored profile data as test fixtures, not as a substitute for the in-memory auth session.
- **Acceptance**: Assert `auth.isLoggedIn == true` before logout, verify the authenticated revoke/sign-out path is reached exactly as configured, and assert `auth.isLoggedIn == false` only after the real teardown completes. The test must fail if logout begins without a valid in-memory session.

### 32.6 Exercise PartnerScreen startup with production feature states (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `partner_screen_test.dart` supplies `_FakeAuthState` and `_FakeProfileState` (`:98-134`) even though `PartnerScreen.initState()` is responsible for calling `ProfileState.loadProfile()`, `AuthState.fetchInvitations()` and `PartnerState.fetchPartnership()` (`partner_screen.dart:29-36`). Its setup also writes a stored user ID for every test, including the signed-out case (`:172-174`).
- **Sources**: Test-suite audit (F-05); current-code review.
- **Files**: `Flutter/test/partner_screen_test.dart:98-134,172-190,218-220`, `Flutter/lib/features/partnership/screens/partner_screen.dart:29-36`.
- **Defect**: Lifecycle-sensitive widget coverage bypasses the real auth/profile state implementations, and the signed-out fixture combines a stored user ID with a fake unauthenticated state. This can hide missing startup loads and inconsistent session bootstrap.
- **Fix**: Add production-flow widget coverage using real `AuthState`, `ProfileState` and `PartnerState`, with fake external repositories only. Keep isolated presentation tests separate where useful, and seed stored user identity only in scenarios whose real auth session is authenticated.
- **Acceptance**: Pumping `PartnerScreen` through the normal provider tree triggers the expected profile, invitation and partnership loads. The signed-out scenario has no authenticated storage/session residue and remains on the correct route without manual state preparation.

### 32.7 Exercise ProfileScreen lifecycle and actions with production state (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `profile_screen_test.dart` replaces `AuthState` and `ProfileState` with fakes and `RealtimeSyncService` with a mock (`:34-76,94-116`). Production `ProfileScreen.initState()` loads the profile, while the logout and wipe actions depend on the real auth, profile and realtime state contracts.
- **Sources**: Test-suite audit (F-05); current-code review.
- **Files**: `Flutter/test/profile_screen_test.dart:34-76,94-116,327-352`, `Flutter/lib/features/settings/screens/profile_screen.dart:43-47,99-100`, `Flutter/lib/core/realtime/realtime_sync_scope.dart:22-46`.
- **Defect**: The screen tests can verify rendered controls against fake behavior while missing regressions in profile loading, session state, wipe/logout side effects and realtime-scope integration.
- **Fix**: Add production-state widget scenarios for profile startup and the lifecycle-sensitive actions. Use real `AuthState`, `ProfileState` and the real scope; fake external repositories, storage plugins and platform services only. Retain narrow fake-backed tests only for presentation-only cases.
- **Acceptance**: Mounting the screen triggers the real profile load; tapping the relevant actions runs the production state methods and produces the expected repository calls and state transitions. No test manually calls the state load method to compensate for a missing screen lifecycle.

## Phase 33 — Lifecycle, realtime & async test determinism (🟢 LOW)

### 33.1 Let MoodScreen load its own initial mood (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `mood_screen_test.dart:168-172` calls `state.fetchMyMood()` before mounting `MoodScreen` so the picker duplicate guard sees an existing mood. Production screen loading goes through `MoodScreen.loadData()` and `MoodState.initMoodScreen()`.
- **Sources**: Test-suite audit (F-07); current-code review.
- **Files**: `Flutter/test/mood_screen_test.dart:168-184`, `Flutter/lib/features/mood/screens/mood_screen.dart:28-34`, `Flutter/lib/features/mood/mood_state.dart:46-58,174-185`, `Flutter/lib/core/realtime/realtime_sync_service.dart:233-260`.
- **Defect**: The test manually performs the initial fetch that the production screen/bootstrap is responsible for, so it cannot detect a regression that leaves the current mood unloaded when the user opens MoodScreen.
- **Fix**: Mount the screen under the same production bootstrap/scope used by the app and provide only a fake mood repository. Remove the pre-pump `fetchMyMood()` call and let the normal screen lifecycle populate `userMood`.
- **Acceptance**: The duplicate-selection test begins with an empty in-memory `MoodState`, pumps the real screen/provider tree, and observes the initial mood load before tapping the already-selected emoji. No test-only fetch is required.

### 33.2 Dispatch Bucket lifecycle changes through Flutter's binding (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `bucket_flush_test.dart:41` directly calls `state.didChangeAppLifecycleState(AppLifecycleState.paused)`. Production relies on `BucketState` registering itself as a `WidgetsBindingObserver` in its constructor.
- **Sources**: Test-suite audit (F-08); current-code review.
- **Files**: `Flutter/test/bucket_flush_test.dart:41`, `Flutter/lib/features/bucket_list/bucket_state.dart:15,51-63`.
- **Defect**: Directly invoking the observer callback tests its implementation but not the registration that makes Flutter deliver the lifecycle event in production.
- **Fix**: Dispatch the pause event through `tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused)` (or the supported binding lifecycle dispatcher) while the real state/provider is mounted. Unmount the provider when verifying observer removal.
- **Acceptance**: A binding-dispatched pause flushes pending bucket data without a direct call to `didChangeAppLifecycleState`; after disposal, later lifecycle events do not reach the state.

### 33.3 Test MoodRealtimeHandler through its registered handle entry point (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: two tests call `MoodRealtimeHandler.onNewEvent()` directly (`mood_realtime_handler_test.dart:88-113`). The production `RealtimeSyncService` registers `MoodRealtimeHandler.handle`, whose relevance filter returns before `onNewEvent` for a payload without a relevant `user_id`; the test comment explicitly acknowledges that its null-ID case is unreachable through `handle()`.
- **Sources**: Test-suite audit (F-09); current-code review.
- **Files**: `Flutter/test/mood_realtime_handler_test.dart:88-113`, `Flutter/lib/core/realtime/handlers/mood_realtime_handler.dart:16-28`, `Flutter/lib/core/realtime/realtime_sync_service.dart:74-78`.
- **Defect**: Calling an internal template-method hook bypasses the public event pipeline and creates coverage for a state the production binding cannot deliver.
- **Fix**: Route test payloads through `handler.handle()` and cover only events that pass the production relevance filter. Remove the unreachable direct-hook null-ID test or move any genuinely shared decoding invariant to a separately testable helper; do not call `onNewEvent()` directly.
- **Acceptance**: Every handler behavior test enters through `handle()` with production-shaped payloads. The tests verify relevant-user coalescing and ignored irrelevant events without directly invoking the subclass hook.

### 33.4 Replace BaseState timing delays with observable completion signals (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `base_state_test.dart` uses fixed `Future.delayed` waits (20–40 ms and repeated 20 ms waits at lines 489, 498, 512, 631, 680, 703 and 721) to observe fire-and-forget `loadWithChangeDetection()` work.
- **Sources**: Test-suite audit (F-10); current-code review.
- **Files**: `Flutter/test/base_state_test.dart:472,484-512,631,680,703,721`, `Flutter/lib/core/state/base_state.dart:56-69`.
- **Defect**: The assertions depend on wall-clock timing rather than the completion of the network-fetch/error-handler operation. Slow CI can fail a correct implementation, while a scheduling change can make the test pass before the relevant work finishes.
- **Fix**: Add Completer-backed signals to the fake cache/probe/fetch callbacks and await the exact started/completed/error-handled event. Keep a separate assertion that the public method returns before the fire-and-forget fetch finishes.
- **Acceptance**: The tests deterministically prove both sides of the contract: `loadWithChangeDetection()` returns without waiting for the background fetch, and the test can then await that fetch or its handled error without arbitrary delays.

### 33.5 Replace GameState polling loops with repository completion gates (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `game_state_test.dart:245,262,286,326` polls cache/state up to 50 times with 10 ms delays while locale refresh and cold-start network work run in the background.
- **Sources**: Test-suite audit (F-10); current-code review.
- **Files**: `Flutter/test/game_state_test.dart:245-286,326`, `Flutter/lib/features/games/game_state.dart`.
- **Defect**: The tests infer completion from repeated reads and elapsed time instead of synchronizing with the repository operations that cause the state change.
- **Fix**: Give the fake `GameRepository` explicit Completers for active-question and history fetch start/completion, and await those signals before asserting cache and state transitions. Preserve assertions that the production listener starts the requests without the test calling internal refresh methods.
- **Acceptance**: Locale refresh, partner-created cold-start restoration and stale-cache removal tests complete without polling loops or fixed sleeps, and each assertion runs only after the relevant repository operation has settled.

### 33.6 Replace PartnerState started-flag polling with a Completer (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `partner_state_test.dart:309-310,334-335,358-360` repeatedly yields with `Future.delayed(Duration.zero)` until `repository.started` becomes true, even though each operation already uses a result gate.
- **Sources**: Test-suite audit (F-10); current-code review.
- **Files**: `Flutter/test/partner_state_test.dart:309-310,334-335,358-360`.
- **Defect**: The tests spin the event queue to detect request start, obscuring the exact ordering they intend to control.
- **Fix**: Add a `Completer<void> started` to the fake repository and complete it at the request boundary. Await `started.future`, then release the existing result gate to control completion.
- **Acceptance**: All three tests coordinate request start and result completion through explicit Completers and contain no `Duration.zero` polling loop.

### 33.7 Await signup confirmation event handling instead of counting microtask turns (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `signup_confirmation_prefill_test.dart:137-138,193-194,220-221` awaits two `Future.delayed(Duration.zero)` turns after emitting Supabase auth events to give the asynchronous listener time to run.
- **Sources**: Test-suite audit (F-10); current-code review.
- **Files**: `Flutter/test/signup_confirmation_prefill_test.dart:15-25,132-138,189-194,216-221`, `Flutter/lib/features/auth/auth_state.dart:884-910`.
- **Defect**: The test relies on an assumed number of event-loop turns rather than knowing when the auth listener has completed the confirmation/revocation work.
- **Fix**: Expose a test-observable completion signal at the fake auth repository/listener boundary, or await a Completer completed by the expected repository operation. Do not add delays or production-only test hooks.
- **Acceptance**: Confirmation and unrelated-event tests await the specific observable event they care about and pass deterministically without double-zero delays.

## Phase 34 — Backend test infrastructure & suite gates (🟡 MEDIUM)

### 34.1 Make unconfigured Supabase mock operations fail closed (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test helper: `mockSupabase.js` gives `upsert`, `maybeSingle` and `single` successful default results (`data: null, error: null`). An unexpected terminal database call can therefore look like a valid empty/successful response instead of failing the test.
- **Sources**: Test-suite audit (F-11); current-code review.
- **Files**: `Backend/test/support/mockSupabase.js:1-16`, `Backend/test/auth.routes.test.js`, `Backend/test/media.routes.test.js`, `Backend/test/partnership.routes.test.js`, `Backend/test/security-integration.test.js`.
- **Defect**: The shared Supabase fake silently accepts unconfigured query endings, allowing route/security tests to pass when production performs a database operation the test did not explicitly expect.
- **Fix**: Make unconfigured terminal operations (`upsert`, `maybeSingle`, `single`, and equivalent terminal methods) reject or throw by default. Configure the expected result explicitly in each test that reaches the operation; make unexpected table/query usage fail with an actionable message.
- **Acceptance**: An unconfigured terminal call fails the test immediately. Existing route and security tests still pass after every expected query is explicitly configured, and a deliberately unexpected query cannot return a default success.

### 34.2 Make full validation fail when the SQL suite is skipped (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current runner: `scripts/test-all.sh` invokes `run-sql-tests.sh` without setting `SQL_REQUIRED=1` (`:191`). When no database URL or `psql` is available, the SQL runner exits with status 0 and reports the SQL tests as skipped (`run-sql-tests.sh:21-22,89-113`). A green `npm run validate` can therefore omit all 21 SQL test files.
- **Sources**: Test-suite audit; current-code review of the root test runner.
- **Files**: `package.json:6-9`, `scripts/test-all.sh:187-196`, `scripts/run-sql-tests.sh:21-22,89-113`.
- **Defect**: The full validation command does not distinguish an intentional offline run from a complete test run at its exit status; missing SQL prerequisites can leave the SQL suite unexecuted while validation succeeds.
- **Fix**: Preserve an explicit offline/local mode, but make CI and the full validation path set `SQL_REQUIRED=1` when SQL coverage is expected. Ensure the final summary distinguishes `SKIPPED` from `PASSED`; do not silently treat a skipped SQL suite as a complete validation.
- **Acceptance**: CI/full validation fails when SQL tests are required but the database URL or `psql` is unavailable, and passes only after all SQL files have run successfully. An explicitly selected offline run remains usable and reports the SQL stage as skipped.

### 35.1 Check both partnership participants before accepting an invitation (🟠 HIGH)
- [ ] **Status**: 🔴 OPEN — Confirmed in both the acceptance RPC and trigger: the existing-partnership check only examines the current invitee, not the invitation sender. A sender who becomes paired after creating an outgoing pending invitation can still have that older invitation accepted later.
- **Sources**: current SQL contract and invitation-flow review.
- **Files**: `supabase/schemas/public/functions/partnership_accept.sql:14-30`; `supabase/schemas/public/functions/partnership_guard_status.sql:43-57`; `supabase/schemas/public/functions/partnership_request.sql:49-57`; `supabase/test/rls_partnership_cancellation.test.sql:1340-1402`.
- **Defect**: A → B can remain pending while C → A is also allowed. A can accept C → A, then B can accept A → B. The second acceptance checks only B, so A can end up in two accepted partnerships. Incoming pending invitations are deliberately allowed, but that does not make an already-paired sender eligible for acceptance.
- **Fix**: Before any pending-to-accepted transition, verify that neither participant in the target row has a different accepted or cancelled partnership. Enforce the rule in the RPC and the status trigger so direct authenticated UPDATEs cannot bypass it. Preserve legitimate multiple incoming pending invitations.
- **Acceptance**: Add a SQL regression reproducing the A → B / C → A sequence. After A accepts C → A, B's attempt to accept A → B is rejected and only one accepted/cancelled partnership can contain A. Verify the same rejection through both the RPC and a direct UPDATE.

### 35.2 Serialize partnership acceptance against concurrent requests (🟠 HIGH)
- [ ] **Status**: 🔴 OPEN — Confirmed from the current database implementation: the RPC and trigger use ordinary EXISTS checks on different pending rows, with no shared member lock or unique per-member active-partnership invariant. The live database uses READ COMMITTED and has no unique index enforcing one active partnership per user (AUD-01).
- **Sources**: live PostgreSQL catalog and transaction-isolation query.
- **Files**: `supabase/schemas/public/functions/partnership_accept.sql:14-38`; `supabase/schemas/public/functions/partnership_guard_status.sql:43-57`; `supabase/schemas/public/tables/partnerships.sql:1-18`.
- **Defect**: Two transactions can accept different pending rows for the same invitee. Each checks for another accepted/cancelled row before either transaction commits; because the transactions update different rows, both can pass and commit. The unique constraint on `(user_id_1, user_id_2)` does not prevent this.
- **Fix**: Serialize acceptance by locking a stable per-user/member coordination row before checking and updating, using a deterministic lock order for both participants. Alternatively introduce an equivalent database-enforced invariant that safely covers either participant column and the accepted/cancelled states. Do not rely on an application-side pre-check.
- **Acceptance**: Add a two-session SQL concurrency test that starts acceptance of two different pending invitations for the same member at the same time. Exactly one transaction succeeds; the other receives the documented validation error. Re-run the existing sequential I1/I1b cases.

### 35.3 Serialize outgoing partnership-request creation (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the request RPC: the sender's pending/accepted/cancelled check and the INSERT are not serialized. Two concurrent requests from one sender to different recipients can both observe no existing request and insert different pairs (AUD-03).
- **Sources**: current backend route-to-RPC and live transaction-isolation review.
- **Files**: `supabase/schemas/public/functions/partnership_request.sql:26-33,49-57`; `Backend/features/auth/auth.routes.js:132-140`; `Backend/features/auth/auth.controller.js:196-235`; `supabase/schemas/public/tables/partnerships.sql:1-18`.
- **Defect**: The request rule prevents a sender from creating another pending request only when an existing row is visible to the check. Concurrent requests for different recipients can both pass under READ COMMITTED; the pair uniqueness constraint does not conflict because the recipient differs.
- **Fix**: Serialize request creation per sender before the existing-state check and INSERT, or add an equivalent database-level uniqueness mechanism that expresses the one-outgoing-pending-request invariant. Keep the intentional ability to receive multiple incoming pending invitations.
- **Acceptance**: Add a concurrent SQL test with one sender and two different recipients. At most one pending outgoing request commits; the other receives the existing partnership-request validation error. Verify different senders can still invite the same unpaired recipient.

### 35.4 Restore an automated test gate and reconcile the archived 8.8 reference (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — The only current workflow is CodeQL plus a Flutter debug APK build; it does not run Backend Jest tests, Flutter analysis/tests or Supabase SQL tests. The fixing-phase log says 8.8 CI wiring remains open and is carried in todo.md, but no 8.8 item exists in the current worklist (AUD-05).
- **Sources**: `docs/fixing-phase-log.md:22`; `docs/audits/pre-first-couple-readiness-2026-11-24.md:27`; current workflow and runner review.
- **Files**: `.github/workflows/codeql.yml:1-66`; `scripts/test-all.sh:160-215`; `scripts/run-sql-tests.sh:21-22,89-113`; `docs/fixing-phase-log.md:22`.
- **Defect**: Changes can reach the main branch without the repository's Backend, Flutter and SQL regression suites running as an automated required check. The SQL runner can also skip when prerequisites are absent unless SQL_REQUIRED=1 is supplied (tracked separately in 34.2). The archived phase log points to an active task that is no longer present.
- **Fix**: Select the CI provider the project intends to use and configure it to run the existing validation commands: Backend lint/tests, Flutter analyze/tests, and SQL tests with SQL_REQUIRED=1. Keep the task independent of any particular provider. Update the phase-log reference when the gate is restored or formally deferred.
- **Acceptance**: A pull request cannot pass the chosen automated validation gate when any Backend, Flutter or SQL test fails, or when SQL prerequisites are missing. The phase log and active worklist accurately identify the gate's status.

### 35.5 Decompose AuthState's unrelated responsibilities (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed maintainability issue, not a reported runtime defect: AuthState is 1,020 lines and owns app startup/session restoration, auth flows, lifecycle/locale handling, device registration and notification preferences, partnership invitations, login-risk/session binding, and logout/revocation (AUD-06).
- **Sources**:  current source responsibility map.
- **Files**: `Flutter/lib/features/auth/auth_state.dart:114-364,366-630,632-800,801-1019`.
- **Defect**: Multiple independently changing workflows share one state object and lifecycle, increasing coupling and making focused tests and regression diagnosis harder. No incorrect runtime behavior is asserted by this finding.
- **Fix**: Extract device/installation registration and locale-preference synchronization, authentication/session lifecycle operations, and invitation/partnership coordination into narrowly scoped collaborators. Keep AuthState as the public UI-facing facade during the transition; preserve existing observable state and sequencing.
- **Acceptance**: Each extracted responsibility has focused tests; existing auth/navigation/logout tests continue to pass; UI-facing AuthState behavior and production flow remain unchanged; the file no longer owns all of these unrelated workflows.

### 35.6 Separate DriveState synchronization from media and favorite mutations (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed maintainability issue, not a reported runtime defect: DriveState is 653 lines and combines paging/cache/probe synchronization with upload/delete/reaction/favorite mutation behavior (AUD-07).
- **Sources**: current source responsibility map.
- **Files**: `Flutter/lib/features/drive/drive_state.dart:53-130,144-467,470-632`.
- **Defect**: Pagination and change-probe synchronization, favorite-list state, and media/reaction mutations are maintained in one large state class. The responsibilities have distinct data flows and test boundaries; no incorrect runtime behavior is asserted by this finding.
- **Fix**: Extract the synchronization/cache-probe pipeline and favorite-specific state or mutation coordination into focused collaborators while preserving DriveState as the UI-facing facade. Avoid duplicating repository or checkpoint logic.
- **Acceptance**: Focused tests cover paging/checkpoint refresh, favorites, uploads/deletes and reactions independently; the existing Drive test suite remains green; UI-facing DriveState behavior is unchanged.

# Phase 36 — Upload pipeline optimization

### 36.1 Introduce a generic batch presigned upload endpoint (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-04, on `dev`)** — Completes the remaining server-side validation on top of the batch endpoint. `media.schemas.js` now owns a canonical extension → MIME map (`jpg`/`jpeg`, `png`, `webp`, `gif`, `mp4`, `mov`, `avi`, `mp3`, `m4a`, `aac`, `flac`, `ogg`, `wav`, `pdf`) and `presignBatchSchema`'s `superRefine` rejects missing/unknown extensions and any descriptor whose declared `mimeType` disagrees with its filename extension with `API-VALIDATION-001`, before the controller runs. `validateUpload()` in `r2.service.js` independently enforces the same rules plus an explicit folder → type matrix (`profile` → `image` only; `uploads` → `image`, `video`, `audio`, `file`), so the restriction survives even if the schema is bypassed. The per-type MIME allow-list now accepts only `application/pdf` for `file` (`application/octet-stream` removed), and profile types are re-checked at presign time. Uppercase extensions are normalized (`PHOTO.JPG` → `photo.jpg`). **Verification**: `npx jest test/r2.service.test.js test/media.routes.test.js` 69 passed (including new mismatch/unsupported/generic-octet-stream/profile-folder cases and `getSignedUrl` not called on rejection); full backend suite 31 suites / 366 tests passed. Updated `docs/backend/api-architecture/doc.md` and `docs/features/shared-drive/doc.md`. **Residual**: `POST /media/complete` still stores the client-declared `mimeType`/`type` without re-deriving them from the stored key extension; the object itself cannot be re-uploaded under a different `Content-Type` because the PUT URL was signed with the validated pair, but completion metadata could be inconsistent. The legacy single-file route (`POST /media/upload-url`, namespace `media-upload-url`) was already removed in `ce37bb7`, so pre-batch app builds cannot presign any more; that contradicts the original backward-compatibility note and is left as a separate decision.
- **Sources**: Current-code review; agreed batch upload architecture.
- **Files**: `Backend/features/media/media.routes.js`, `Backend/features/media/media.controller.js`, `Backend/features/media/mediaWorkflow.service.js`, `Backend/features/media/media.schemas.js`, `Backend/features/media/r2.service.js`, `Backend/all_imports.js`, `Backend/test/media.routes.test.js`, `Backend/test/signing-boundary.test.js`, `docs/backend/api-architecture/doc.md`, `docs/features/shared-drive/doc.md`.
- **Defect**: The API exposes only a single-file presigning operation, requiring multiple HTTP requests when an upload includes both original media and a thumbnail. Implementing a separate batch workflow without sharing the existing validation and URL-generation logic would duplicate the same backend behavior.
- **Fix**: Introduce one generic `POST /api/v1/media/upload-urls` endpoint accepting an `uploads` array, including arrays containing only one file. Each descriptor must contain a stable client-generated ID, media type, filename, MIME type and size. Support the existing `uploads` and `profile` storage folders through a validated shared folder setting. Implement one shared presigning workflow that validates each descriptor, checks `can_upload_large` when required, enforces existing MIME and size restrictions, and delegates actual URL generation to the existing `createUploadUrl()` implementation. Return results associated with their original descriptor IDs. Handle individual presigning failures independently so one failed thumbnail does not invalidate a successfully generated original URL. Preserve authentication, capability checks, rate limiting and HMAC signing. Keep a temporary backward-compatible single-file wrapper around the shared implementation, without duplicating business logic, so older installed app versions continue working. Update the signing-boundary test and API documentation.
- **Acceptance**: The new endpoint generates presigned URLs for one or multiple files in a single request. Results can be matched reliably through descriptor IDs, including partial failures. Existing security, capability, MIME, size and folder restrictions remain enforced. The legacy endpoint continues working through the shared implementation, and backend tests cover single-file, multi-file, invalid descriptors, permission failures and partial presigning failures.

### 36.2 Migrate all media uploads to the generic batch endpoint (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-04, on `dev`)** — Completes the two remaining gaps. **Thumbnail resilience**: `MediaService._createThumbnail()` now returns the generated file together with its validated byte size and treats any read/size failure or a zero-byte result as "no thumbnail", so an invalid thumbnail is dropped before the batch request instead of making the server reject the whole `upload-urls` call and taking the original with it. Per-descriptor presign failures and PUT failures still complete the original without `metadata.thumbnail`. **Profile validation**: `uploadMedia()` rejects a non-image media type in the `profile` folder with `API-VALIDATION-001` before compression or presigning, in addition to the existing supported-image MIME check, so an invalid profile source never reaches the endpoint. **Verification**: five new regression tests in `Flutter/test/media_temp_cleanup_test.dart` cover thumbnail generation failure, an empty thumbnail (excluded from the single batch, original still uploaded), a failed thumbnail PUT, unsupported profile sources (`.pdf`, `.heic`) and a non-image type in the profile folder — all assert the presign call count/PUT count and `metadata.thumbnail`; full `flutter test` 573 passed and `flutter analyze` is clean. Updated `docs/features/shared-drive/doc.md` and `docs/features/profile-settings/doc.md`. **Residual**: if `FlutterImageCompress` returns `null`, `CompressionService.createThumbnail()` falls back to the source file, so the stored "thumbnail" can be the full-size original; and client-side validation is extension-based (a `.jpg` containing non-image bytes passes).
- **Sources**: Current-code review; agreed batch upload architecture.
- **Files**: `Flutter/lib/core/media/media_service.dart`, `Flutter/lib/core/network/api_service.dart`, `Flutter/lib/core/network/api_routes.dart`, `Flutter/lib/features/drive/drive_repository.dart`, `Flutter/lib/features/settings/user_repository.dart`, `Flutter/test/media_temp_cleanup_test.dart`, relevant media upload and profile-picture tests, `docs/features/shared-drive/doc.md`, `docs/features/profile-settings/doc.md`.
- **Defect**: Flutter still performs separate presigning requests for original media and thumbnails and uses the single-file API for uploads that do not require thumbnails. The upload flow does not yet support the generic batch response or independently handle individual descriptor results.
- **Fix**: Replace the Flutter single-file presigning calls with the new `upload-urls` API for every media upload:
  - Profile pictures: one descriptor for the original image, stored under `profile/`, without a thumbnail.
  - Drive images and videos: prepare the compressed original and thumbnail before requesting both presigned URLs together.
  - Drive audio and PDF files: one descriptor for the original file, without a thumbnail.
  Match returned URLs using descriptor IDs rather than relying on array order. Upload the original media and register its metadata normally. Keep thumbnail generation and upload best-effort: if thumbnail generation, presigning or R2 upload fails, continue with the original media and register it without `metadata.thumbnail`. If the original presigning or upload fails, do not register an incomplete item. Preserve existing compression, file-size limits, temporary-file cleanup, profile registration and Drive metadata behavior. Remove the obsolete Flutter single-file API method and route constant once all current callers have migrated. Update relevant tests and documentation.
- **Acceptance**: Every new Flutter media upload uses exactly one `POST /media/upload-urls` request, regardless of whether it contains one or two files. Profile pictures, Drive images, videos, audio and PDFs all retain their existing behavior. Original uploads succeed independently of thumbnail failures, and failed original uploads never produce incomplete database records. Existing installed app versions remain compatible through the backend legacy route. Relevant Flutter tests and analysis pass.

### 36.3 Add correlated per-stage logging to Drive uploads (🟡 MEDIUM)
- [ ] **Status: 🟡 PARTIALLY DONE (2026-12-03, on `dev`)** — Implemented client-side `uploadId` generation and structured per-stage logging in Flutter, including operation results, durations, file sizes and failure details. Added notification enqueue outcome logging and ensured sensitive data is never logged. **Remaining**: `uploadId` is still client-side and is not propagated through backend media completion, notification outbox processing and worker delivery. Extend correlation across these backend stages so a single upload can be traced from the Flutter client through final notification delivery.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/core/media/media_service.dart`, `Flutter/lib/core/media/compression_service.dart`, `Flutter/lib/features/drive/drive_repository.dart`, `Flutter/lib/core/network/base_repository.dart`, relevant Flutter upload and repository tests.
- **Defect**: Upload logs cannot reliably identify or correlate individual upload operations, distinguish the duration of each stage, or determine which stage failed. Notification execution is also not independently observable.
- **Fix**: Generate a unique `uploadId` for each Drive upload and propagate it through the complete upload and notification flow. Add distinct structured logs for compression, original media upload to R2, thumbnail generation/upload, metadata registration and partner notification. Include the `uploadId`, operation result, duration in milliseconds and relevant file size in bytes for each stage. Log both successful and failed operations, including best-effort thumbnail failures. Preserve the existing asynchronous notification behavior and ensure logging never exposes signed URLs, credentials or file contents.
- **Acceptance**: A single upload can be traced through every stage using the same `uploadId`. Logs report individual durations and relevant original, compressed and thumbnail file sizes. Failures identify the exact stage and retain the original error details. Notification success and failure are independently visible without blocking or failing an otherwise successful upload.

# Phase 37 — Unified media caching infrastructure

### 37.1 Introduce a unified MediaCacheService (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-02, on `dev`)** — Added `MediaCacheService` (`Flutter/lib/core/media/media_cache_service.dart`) as the single entry point for protected media: `getFile(key, version:)` returns a local `File` through the existing `MediaCacheManager` signed-URL workflow, `getCachedFile` checks availability without downloading, `invalidate` drops one entry, `clear` empties the custom and default stores, and `manager` supplies the `BaseCacheManager` to `CachedNetworkImage`. Cache keys are stable R2 keys with an optional `#v=<version>` suffix. Moved cache clearing/eviction out of the top-level `emptyAppMediaCaches`/`evictAppMediaFile` helpers into the service and migrated `AuthState.logout()`, `ProfileState.wipeAppData()`/`uploadProfilePhoto()`, `DriveScreen` and `VPAvatar`. Updated `docs/app/storage-and-caching/doc.md`, `docs/app/architecture/doc.md`, `docs/app/design-system/doc.md`, `docs/features/shared-drive/doc.md`, `docs/features/profile-settings/doc.md` and `docs/features/authentication/account-lifecycle/doc.md`. · **Verification**: `flutter analyze` clean; `flutter test` 556 passed (new `media_cache_service_test.dart` covers cache hits, versioned keys, invalidation and clear; existing logout/profile/drive tests pass). · **Residual**: `DriveGridItem`/`ProtectedNetworkImage` still fall back to `DefaultCacheManager` until 37.2; video/audio playback and export consumers arrive in 37.5–37.7; concurrent-request deduplication (37.3) and centralized retention (37.4) remain.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/core/media/media_cache_manager.dart`, `Flutter/lib/core/media/media_service.dart`, new `Flutter/lib/core/media/media_cache_service.dart`.
- **Defect**: Media retrieval and caching are handled differently depending on the widget or media type, creating duplicated logic and preventing consistent local file reuse.
- **Fix**: Introduce one `MediaCacheService` as the application-wide entry point for protected media. Provide shared operations to retrieve a local file, check cache availability, invalidate an entry and clear the cache. Reuse the existing `MediaCacheManager` and protected signed-URL workflow instead of creating parallel download implementations. Use stable R2 storage keys and optional content versions as cache identifiers.
- **Acceptance**: All media types can be retrieved through one service returning local `File` instances. Widgets and repositories do not implement their own download or cache logic.

### 37.2 Unify image and thumbnail caching (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-02, on `dev`)** — `ProtectedNetworkImage` now always uses `MediaCacheService().manager` (`MediaCacheManager`), so profile avatars and Drive detail images share the protected-media cache; removed the now-unused `cacheManager` override parameter. `DriveGridItem` passes the same manager to its `CachedNetworkImage`, and `VPAvatar` relies on the new default. No protected media is written to `DefaultCacheManager` anymore; `MediaCacheService().clear()` still empties it on logout/wipe to purge entries cached by older app versions. Loading placeholders, error states and `?v=<profile_pic_version>` cache busting are unchanged. Updated `docs/app/storage-and-caching/doc.md` and `docs/app/design-system/doc.md`. · **Verification**: `flutter analyze` clean; `flutter test` 556 passed, including new assertions that both `DriveGridItem` and `ProtectedNetworkImage` receive `MediaCacheService().manager`. · **Residual**: `DefaultCacheManager` is retained only as legacy cleanup; removing it entirely belongs to 37.4 (centralized eviction/cleanup).
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/shared/widgets/protected_network_image.dart`, `Flutter/lib/shared/widgets/vp_avatars.dart`, `Flutter/lib/features/drive/widgets/drive_grid_item.dart`, `Flutter/lib/core/media/media_cache_manager.dart`.
- **Defect**: Protected images and thumbnails are not consistently stored and retrieved through the same cache.
- **Fix**: Route profile images, Drive originals and thumbnails through the unified media cache. Remove unnecessary use of `DefaultCacheManager` for protected media and preserve existing loading placeholders, error states and image versioning.
- **Acceptance**: All protected images and thumbnails use the same cache infrastructure and can be retrieved locally without additional network requests when already cached.

### 37.3 Deduplicate downloads and keep cache entries consistent (🟡 MEDIUM)
- [ ] **Status: 🟡 PARTIALLY DONE (2026-12-03, on `dev`)** — Implemented stable, version-aware cache keys shared by protected-image consumers and unified download deduplication through `flutter_cache_manager`'s existing per-key in-flight mechanism. Added consistent invalidation for versioned, unversioned and legacy URL keys. Failed downloads do not create accessible cache entries. **Remaining**: Invalidating a cache key while its download is already in flight can allow the completed request to repopulate the deleted entry. Prevent stale in-flight downloads from restoring invalidated entries and add regression tests for this race condition.
- **Sources**: Current-code review; agreed caching architecture.
- **Files**: `Flutter/lib/core/media/media_cache_service.dart`, `Flutter/lib/core/media/media_cache_manager.dart`, relevant media cache tests.
- **Defect**: Multiple consumers requesting the same uncached media could trigger unnecessary concurrent network operations. Cache entries also need consistent invalidation when media changes or is deleted.
- **Fix**: Guarantee one in-flight download per stable media cache key and let concurrent callers await the same result. Reuse `CacheManager`'s existing request deduplication where sufficient instead of implementing a second mechanism. Support version-aware cache invalidation and remove incomplete or failed downloads.
- **Acceptance**: Concurrent requests for the same media reuse one download. Updated or deleted media cannot leave stale cache entries accessible.

### 37.4 Centralize cache limits, eviction and cleanup (🟡 MEDIUM)
- [ ] **Status: 🟡 PARTIALLY DONE (2026-12-03, on `dev`)** — Centralized protected-media cache policy with a 30-day stale period and a 300-object limit. Added LRU eviction, deletion invalidation, full-refresh cleanup and partnership-change cache clearing. **Remaining**: Page-limited refreshes can incorrectly treat items outside the current page as deleted and evict their cached media. Ensure eviction only occurs after a complete authoritative refresh. Also guarantee that files currently in use cannot be evicted or invalidated during active playback, viewing or export; do not rely on assumed cache-manager behavior without verifying it. Add regression tests for paginated refreshes and active-file protection.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/core/media/media_cache_manager.dart`, `Flutter/lib/core/media/media_cache_service.dart`, `Flutter/lib/features/drive/drive_state.dart`, existing logout and app-data cleanup flows, relevant cache tests.
- **Defect**: Cache retention, storage limits and invalidation are not managed through one consistent policy for all media types.
- **Fix**: Define centralized cache retention and storage limits, using LRU eviction and removing expired entries without evicting files currently in use. Ensure deleted Drive items and dissolved partnerships invalidate their cached media. Clear the complete protected media cache during logout and app-data wipe.
- **Acceptance**: All media types follow the same configurable cache policy. Storage remains bounded, active files remain accessible during use, and logout, wipe, deletion and partnership dissolution correctly invalidate protected local media.

### 37.5 Cache video files before playback (🟡 MEDIUM)
- [x] **Status**: 🟢 FIXED (2026-12-03, on `dev`) — `DriveItemScreen` now obtains the video with `MediaCacheService().getFile(item.content)` and initializes `VideoPlayerController.file` with the returned local `File`, so the first open downloads the complete original through `MediaCacheManager` (signed URL) and later opens reuse the cached entry without a network request. The controller is created only after the file is available; the existing spinner, error state, tap-to-play/pause controls and disposal are unchanged. Updated `docs/features/shared-drive/doc.md` and `docs/app/storage-and-caching/doc.md`. ✅ **Verification**: `flutter analyze` clean; `flutter test` 562 passed (new `drive_item_screen_test.dart` case mounts a video with a seeded cache entry and asserts the controller's `dataSourceType` is `file` and its source is the cached file, using a fake `VideoPlayerPlatform`). ⚠️ **Residual**: audio still streams over the network until 37.6; the first video open waits for the full download before playback (no progressive streaming by design).
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/drive/screens/drive_item_screen.dart`, `Flutter/lib/core/media/media_cache_service.dart`, relevant video playback tests.
- **Defect**: Video playback depends on network availability and does not guarantee that the complete original video is available locally for subsequent playback or export.
- **Fix**: Retrieve videos through `MediaCacheService` before playback and initialize `VideoPlayerController.file` with the returned local file. Reuse cached files on subsequent openings and preserve existing playback controls and lifecycle handling.
- **Acceptance**: Videos are downloaded and cached on first access, then played from local files on subsequent openings without additional network requests when the cache entry is valid.

### 37.6 Cache audio files before playback (🟡 MEDIUM)
- [x] **Status**: 🟢 FIXED (2026-12-03, on `dev`) — `DriveItemScreen` now obtains audio with `MediaCacheService().getFile(item.content)` and calls `AudioPlayer.setSourceDeviceFile` with the returned local `File`, so the first open downloads the complete original through `MediaCacheManager` (signed URL) and later opens reuse the cached entry without a network request. The play/pause button resumes the prepared local source (`DeviceFileSource`) instead of streaming a URL; seeking, duration/position/completion listeners and player disposal are unchanged. Updated `docs/features/shared-drive/doc.md` and `docs/app/storage-and-caching/doc.md`. ✅ **Verification**: `flutter analyze` clean; `flutter test` 562 passed (the `drive_item_screen_test.dart` audio case seeds a cache entry and asserts the platform receives `setSourceUrl` with `isLocal: true` and the cached file path, and still checks the audio UI renders). ⚠️ **Residual**: the first audio open waits for the full download before playback (no progressive streaming by design); a tap before the download finishes is a no-op.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/drive/screens/drive_item_screen.dart`, `Flutter/lib/core/media/media_cache_service.dart`, relevant audio playback tests.
- **Defect**: Audio playback depends on a remote source and does not guarantee local availability for subsequent playback or export.
- **Fix**: Retrieve audio files through `MediaCacheService` and configure `audioplayers` to use the cached local file. Preserve playback controls, seeking, completion handling and player disposal.
- **Acceptance**: Audio files are cached on first access and subsequent playback uses local files without additional network requests when the cache entry is valid.

### 37.7 Export cached media without downloading it again (🟡 MEDIUM)
- [ ] **Status: 🟡 PARTIALLY DONE (2026-12-03, on `dev`)** — Implemented `MediaExportService` with cache reuse, download fallback, native file saving, original filename preservation and MIME inference. Added the Drive detail-screen export action for photos, videos, audio and PDFs, with localized feedback and tests. **Remaining**: Transcoded media can be exported using an extension that does not match the actual encoded format. Ensure the exported filename extension and MIME type correspond to the media format actually being saved, rather than blindly preserving the original extension. Add regression tests for transcoded media exports.
- **Sources**: Current-code review; agreed caching architecture.
- **Files**: `Flutter/lib/core/media/media_cache_service.dart`, new `Flutter/lib/core/media/media_export_service.dart`, `Flutter/lib/features/drive/screens/drive_item_screen.dart`, relevant localization files and Flutter tests.
- **Defect**: Users cannot save Drive items to an accessible device location, even when the original file is already available in the app's local cache.
- **Fix**: Add a shared export operation that obtains the file through `MediaCacheService` and saves a copy using the native file-saving interface. Reuse the cached file whenever available and download it only on a cache miss. Preserve the original filename, extension and contents.
- **Acceptance**: Users can export photos, videos, audio and PDFs. Cached files are exported without additional network requests. Missing files are retrieved through the existing protected signed-URL workflow before export.

# Phase 38 — Drive user-facing features and improvements

### 38.1 Add audio and PDF filters to Drive (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: the Drive filter enum and UI expose only `all`, `photos`, `videos` and `likes`. Audio and PDF files are supported by the upload and display flows but cannot be filtered independently.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/drive/screens/drive_screen.dart`, `Flutter/test/drive_filter_test.dart`, relevant localization files.
- **Defect**: Users cannot filter Drive contents by audio or PDF, even though both media types are supported and can be stored in Drive.
- **Fix**: Add dedicated AUDIO and PDF filters to the Drive filter enum and UI. Ensure each filter returns only items matching the corresponding media type (`MediaType.audio` or `MediaType.file`, with the existing PDF restrictions). Preserve the current ALL, PHOTOS, VIDEOS and LIKES behavior. Add the appropriate localized labels for every supported language.
- **Acceptance**: The Drive screen exposes AUDIO and PDF filters. Each filter displays only its corresponding files, including empty states when no matching items exist. Existing filters continue working unchanged. Tests cover audio and PDF filtering, empty results and compatibility with the existing filters.

### 38.2 Implement an in-app PDF viewer for Drive (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: `DriveItemScreen._buildContent()` sends PDF items through the default branch, which displays only a generic file icon and filename. No PDF rendering or document preview is implemented.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/drive/screens/drive_item_screen.dart`, `Flutter/lib/features/drive/drive_models.dart`, `Flutter/test/drive_item_screen_test.dart`, `Flutter/pubspec.yaml`, relevant localization files.
- **Defect**: Opening a PDF does not display its contents. Users see only the generic file representation and cannot read the document inside the app.
- **Fix**: Implement an actual in-app PDF viewer using a maintained Flutter PDF rendering solution. Retrieve PDF content through the protected media download flow with the required authentication headers. Display document pages with appropriate navigation and zoom controls. Add loading, invalid-document and download-error states, and release temporary resources when the viewer is disposed.
- **Acceptance**: Opening a PDF displays its actual pages inside the app. Users can navigate between pages and zoom in or out. Protected downloads work with the existing authentication system. Loading and error states are handled correctly, and existing image, video and audio detail views remain unaffected. Tests cover PDF loading, rendering, navigation and failure scenarios.

### 38.3 Integrate PDF viewing with the unified media cache (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Depends on PDF viewer implementation in 38.2 and the unified `MediaCacheService` in 37.1. The current generic file display does not retrieve or render PDF contents.
- **Sources**: Current-code review; agreed caching architecture.
- **Files**: `Flutter/lib/features/drive/screens/drive_item_screen.dart`, `Flutter/lib/core/media/media_cache_service.dart`, `Flutter/pubspec.yaml`, relevant PDF viewer tests.
- **Defect**: PDF documents are not rendered inside the app and do not have a reusable local copy.
- **Fix**: Connect the PDF viewer to `MediaCacheService` and render documents from the returned local file. Reuse cached documents on subsequent openings and preserve existing loading and error handling.
- **Acceptance**: PDFs are downloaded and cached on first access, displayed from local files and reopened without additional network requests when the cache entry is valid.

### 38.4 Add an interactive profile photo crop and confirmation screen (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: profile photo selection passes `maxWidth: 512` and `maxHeight: 512` to `MediaPickerService`, then immediately uploads the selected image through `ProfileState.uploadProfilePhoto()`. No screen allows users to adjust the image framing, zoom or crop before uploading.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/settings/screens/profile_screen.dart`, `Flutter/lib/shared/utils/ui/media_picker_service.dart`, `Flutter/lib/features/settings/profile_state.dart`, `Flutter/lib/features/settings/user_repository.dart`, `Flutter/lib/core/media/compression_service.dart`, relevant Flutter tests.
- **Defect**: Users cannot choose which portion of a photo appears in their profile avatar. The selected image is uploaded without an interactive cropping and confirmation step, potentially producing an undesirable framing.
- **Fix**: Introduce a reusable image cropping and confirmation screen between image selection and upload:
  - Allow users to zoom in/out and reposition the image through touch gestures.
  - Display a live preview of the resulting crop.
  - Enforce a square (1:1) crop area for profile pictures.
  - Provide explicit confirmation and cancellation actions.
  - Upload only the confirmed cropped image, not the original.
  - Preserve sufficient output resolution and image quality while avoiding unnecessarily large uploads.
  - Do not apply picker-level resizing before cropping in a way that unnecessarily reduces the available image detail.
  - Keep the existing upload, error handling and temporary-file cleanup behavior intact.
- **Acceptance**: Selecting a profile photo opens the crop screen before any upload begins. Users can zoom, reposition, preview, confirm or cancel the crop. The resulting uploaded image matches the confirmed square framing. Cancelling never starts an upload, and existing profile photo upload and error-handling flows continue working correctly. Tests cover cropping, gesture interaction, confirmation, cancellation and upload of the processed image.

# Phase 39 — Verified UI correctness issues

### 39.1 Remove the unnecessary first Drive tile highlight (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current `dev` code: `DriveScreen._buildGridItem()` sets `isHighlighted = index == 0`, applying an unnecessary purple border and glow to the first grid item.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/drive/screens/drive_screen.dart:307-340`, `Flutter/test/drive_filter_test.dart`.
- **Defect**: The first visible Drive tile receives a special purple border and shadow without any selection state or functional reason. The highlight also moves between items when filters or ordering change.
- **Fix**:
  - Remove the `isHighlighted` variable and the `index == 0` condition.
  - Remove the conditional `Border.all` and its purple color.
  - Remove the conditional `boxShadow` and its purple `BoxShadow`.
  - Keep the tile's existing border radius, clipping and media rendering behavior unchanged.
  - Remove any imports or local code that become unused as a result.
  - Do not remove `AppPalette.accentPurple` or its shared theme definition: it is still used by other components and legitimate Drive UI elements.
- **Acceptance**: All Drive tiles have consistent decoration, regardless of their position or active filter. No tile receives a special border or glow. The grid retains its existing appearance apart from the removed highlight. Existing filtering, media rendering and navigation continue working correctly. Tests verify that the first tile is not visually distinguished from subsequent tiles.

### 39.2 Unify screen backgrounds and remove the redundant `surfaceSunken` token (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current `dev` code: regular screens use different background tokens (`canvas` and `surfaceSunken`). The latter is also referenced by a small number of components, but its usages can be replaced with existing, more appropriate semantic tokens.
- **Sources**: Current-code review; design-system documentation.
- **Files**: `Flutter/lib/core/theme/app_palette.dart`, `Flutter/lib/core/theme/app_theme.dart`, `Flutter/lib/shared/design_system/vp_widgets.dart`, `Flutter/lib/features/drive/screens/drive_screen.dart`, `Flutter/lib/features/settings/screens/profile_screen.dart`, `Flutter/lib/features/settings/screens/localization_screen.dart`, `Flutter/lib/features/auth/screens/splash_screen.dart`, `Flutter/test/app_palette_test.dart`, relevant widget tests and theme documentation.
- **Defect**: Screen backgrounds are not consistent across the application. Some screens use `palette.canvas`, while others use `palette.surfaceSunken`. The difference is visible in both dark and light mode. Additionally, `surfaceSunken` introduces a redundant palette role despite existing semantic tokens being suitable for its remaining component-level usages.
- **Fix**:
  - Use `palette.canvas` as the single standard background for regular application screens.
  - Remove the unnecessary `surfaceSunken` background overrides from `DriveScreen`, `ProfileScreen`, `LocalizationScreen` and `SplashScreen`.
  - Let `VPScaffold` use its existing `palette.canvas` default. Raw `Scaffold` instances must inherit `ThemeData.scaffoldBackgroundColor` or explicitly use `palette.canvas`.
  - Remove `surfaceSunken` completely from `AppPalette`, including its constructor field, dark/light definitions, `copyWith`, `lerp` and equality-related properties.
  - Replace every remaining component-level reference with an existing appropriate token:
    - Text field fill: `palette.surface`.
    - Profile setting icon containers: `palette.surfaceElevated`.
    - Inactive profile slider track: `palette.track`.
  - Update affected tests and documentation to reflect the new token usage.
  - Do not introduce replacement palette tokens or duplicate color definitions.
  - Preserve purpose-specific backgrounds, such as the full-screen media viewer's `backdrop` and the branded authentication layouts.
- **Acceptance**: All regular application screens use the exact same root background color in both light and dark mode. `surfaceSunken` is completely removed from the application code, tests and design-system documentation. Existing components use the appropriate remaining semantic tokens. Widget tests verify background consistency under both themes, and existing layout, interaction and theme-switching behavior remains correct.

### 39.3 Prevent forwarding the device fingerprint to R2 (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current `dev` code: protected media requests include both `Authorization` and `X-Device-Fingerprint`. Dart automatically strips sensitive authorization headers on cross-domain redirects, but custom headers such as `X-Device-Fingerprint` are forwarded by default.
- **Sources**: Current-code review; Dart `HttpClient` redirect behavior.
- **Files**: `Flutter/lib/core/media/media_cache_manager.dart`, `Flutter/lib/core/network/api_service.dart`, `Flutter/lib/shared/widgets/protected_network_image.dart`, `Flutter/test/media_cache_service_test.dart`, `Flutter/test/protected_network_image_test.dart`.
- **Defect**: The persistent device fingerprint is sent to the authenticated JustUS media endpoint and can also be forwarded to the external Cloudflare R2 endpoint through the automatic HTTP redirect. R2 does not need this identifier.
- **Fix**:
  - Keep `Authorization` and `X-Device-Fingerprint` on the initial authenticated request to the JustUS backend, because they are required for session binding.
  - Handle the `302` redirect explicitly in the protected media download flow.
  - Follow the redirect using a separate request to the signed R2 URL without forwarding `Authorization`, `X-Device-Fingerprint` or other backend-specific authentication headers.
  - Preserve the existing signed URL expiration, media caching, download handling and error behavior.
  - Avoid duplicating redirect-handling logic across image and other media download paths.
- **Acceptance**: The JustUS backend receives the required authentication and session-binding headers. The R2 endpoint receives the signed download request without the Bearer token or device fingerprint. A transport-level regression test verifies the headers received by both endpoints during a cross-origin redirect. All existing protected media downloads and cache tests continue working.

### 39.4 Fix backend timeout race and prevent duplicate response attempts (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed by current-code inspection: when the socket timeout fires, the middleware forwards an error without stopping the original asynchronous controller. A controller that finishes after the 504 response can attempt to send another response, triggering `ERR_HTTP_HEADERS_SENT`. The error handler also awaits logging before checking whether the response has already been sent, introducing an additional response-ordering race.
- **Sources**: Current-code review; Node.js HTTP timeout documentation.
- **Files**: `Backend/middleware/timeoutMiddleware.js`, `Backend/middleware/errorHandler.js`, `Backend/utils/misc/controllerUtils.js`, `Backend/app.js`, relevant backend tests.
- **Defect**: Timeout handling does not coordinate the lifecycle of the original request handler with the timeout error response. An asynchronous operation can continue after the timeout and attempt to write to an already completed response. Depending on timing, the normal controller response can also win while the timeout error handler is waiting for its log operation.
- **Fix**:
  - Make timeout handling single-shot and use one consistent socket timeout registration.
  - Introduce request-scoped timeout/abort state so downstream asynchronous work can detect that the request has timed out.
  - Abort supported in-flight operations when the timeout occurs, propagating an `AbortSignal` where the underlying operation supports cancellation.
  - Prevent controllers and asynchronous handlers from attempting to write a response after the request has timed out or the response has already ended.
  - Keep the global error handler safe against already-sent, ended or destroyed responses, including while error logging is asynchronous.
  - Preserve the existing structured `API-TIMEOUT-001` response and request error logging behavior.
  - Do not assume that sending a timeout response automatically cancels database operations or other external side effects.
- **Acceptance**: A deterministic integration test uses a deliberately delayed asynchronous controller and a short timeout to reproduce the race. Exactly one HTTP response is sent, no `ERR_HTTP_HEADERS_SENT` or secondary error-handler invocation occurs, and cancellable work is stopped when the timeout fires. Additional tests verify normal completion before the timeout and correct handling when the response has already been sent.

### 39.5 Do not cache pre-execution validation errors in idempotency responses (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed by current-code inspection. `withIdempotency()` wraps `res.json()` before `validated()` runs on `/login-attempt`. The global error handler also uses `res.status(...).json()`, so validation failures (`API_VALIDATION_001`) are stored in the idempotency cache for 24 hours. Reusing the same key after correcting an invalid payload therefore replays the stale validation error without executing the controller.
- **Sources**: Current-code review.
- **Files**: `Backend/features/auth/auth.routes.js`, `Backend/middleware/idempotencyMiddleware.js`, `Backend/middleware/validateRequest.js`, `Backend/middleware/errorHandler.js`, `Backend/test/auth.routes.test.js`.
- **Defect**: Idempotency keys are consumed by validation failures that occur before the operation starts. A corrected request using the same key receives the cached error instead of being processed.
- **Fix**: Complete request validation before enabling response caching. Preserve idempotency for outcomes produced after the validated operation starts, including the expected `429 SEC_BLOCK_002` lockout response, because the failed-login counter has already been updated.
- **Acceptance**: An invalid request with an idempotency key returns a validation error without consuming that key. Reusing the same key with a corrected payload executes the operation successfully. Replaying a valid request returns the original response without executing it twice. Replaying a lockout response does not increment the failed-login counter again. Add regression tests for all these cases.

### 39.6 Apply custom rate-limit windows consistently across preset rules (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed by current-code inspection. `createIpUserRateLimit()` accepts a custom `windowMs`, but applies it only to the IP rule. Its user rule always uses `DEFAULT_WINDOW_MS`, silently ignoring the caller's custom configuration.
- **Sources**: Current-code review.
- **Files**: `Backend/utils/auth/rateLimitPresets.js`, `Backend/middleware/rateLimit.js`, relevant backend rate-limit tests.
- **Defect**: A custom rate-limit window produces inconsistent behavior: IP limits use the requested duration, while per-user limits continue using the default 60-second window.
- **Fix**: Apply the same configured `windowMs` to both IP and user rules generated by `createIpUserRateLimit()`. Preserve the existing default when no custom value is supplied. Do not change the direct `createCompositeRateLimit()` configuration or existing route-specific limits.
- **Acceptance**: Tests verify that both IP and user buckets use a supplied custom window, that the default remains 60 seconds when omitted, and that each bucket resets at the correct time. Also verify that the existing 30-minute `answerReminder` rule continues to enforce and expire its cooldown correctly.

## Known non-bugs & deliberate test isolation

- **Direct PartnerState method tests** — calling `fetchPartnership()` or `refreshFromRealtime()` is valid in state-unit tests that explicitly test those methods. The issue tracked in 32.x is using such calls to replace a screen or app bootstrap flow.
- **DriveItemScreen preloaded item fixtures** — seeding `DriveState.singleItem` before mounting the detail screen represents the parent-to-detail handoff; the detail screen consumes that selected item rather than owning its initial fetch. Do not remove this setup unless the production ownership of the load changes.
- **RealtimeSyncService unit tests** — configuring the service directly and using mocked feature states is valid for service-level subscription/payload tests. The missing coverage is the separate app-scope integration that verifies `RealtimeSyncScope` provider wiring, callback registration and disposal (32.4).
- **Backend route middleware stubs** — auth/signing middleware may be stubbed in route-focused tests; `security-integration.test.js` is the suite that verifies the real security middleware pipeline. The finding in 34.1 concerns only unconfigured Supabase terminal calls returning success by default.
- **Supabase SQL test structure** — the 21 SQL test files use transactional fixtures, role/JWT setup and explicit `RAISE EXCEPTION` assertions. The static audit found no arbitrary sleep-based synchronization; their runtime execution remains unverified in this audit.
- **Shared media rate-limit bucket (40/user/min for reads, uploads and deletes)** — deliberate, recorded in `docs/audits/media-delete-audit.md` §F-5. Do not "fix" without a product decision.
- **15 MB pre-compression upload cap** — deliberate (phase 5.4).
- **Fingerprint survives logout** — deliberate (phase 10.1); `docs/app/storage-and-caching/doc.md:51,207` is correct.
- **Notification preference is device-level across accounts** — documented in `storage_service.dart:446-452`; distinct from the background-delivery bug archived as 19.7.
- **`debug_` table/function prefix** — deliberate (phase 10.17).
- **Nonce fail-open, `session_is_live` fail-open, orphan-sweep read-failure skip** — accepted decisions #36, #37, #45 in `docs/fixing-phase-log.md`.
- **Authenticated `SECURITY DEFINER` partnership read RPCs** — the live advisor flags `partnership_get_cancellation()` and `partnership_get_pending_invitations()`, but both functions filter through `user_current_id()` (`users.auth_id = auth.uid()`) and return only the caller's own partnership rows; anonymous execution is revoked. Do not revoke without preserving the client flow.
- **Supabase RLS status** — a read-only live catalog query found RLS enabled on all 26 public tables. This does not replace per-policy behavior tests.
- **Unused-index advisor notices** — not treated as removal tasks: low/zero usage on this project's current traffic is not proof an index is dead.
- **Supabase leaked password protection unavailable on the current plan** — The feature cannot be enabled with the project's current Supabase plan. This is a platform/plan limitation, not an application defect. Revisit only if the project upgrades to a plan that supports it.

---

## Not confirmed (do not track as fixes until reproduced)

 · S15 logger stdout before sanitization · S16 pre-relationship moods · S17 crafted `drive_items` key (closed by 17.2)· S19 hosted SQL test privileges · S20 `game_questions` FKs without `ON DELETE`