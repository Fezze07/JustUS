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
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: `buildObjectKey()` generates Drive object keys under `uploads/{userId}/`, using the uploading user's profile ID instead of the shared partnership ID.
- **Sources**: Current-code review.
- **Files**: `Backend/features/media/r2.service.js`, `Backend/features/media/mediaWorkflow.service.js`, relevant backend tests.
- **Defect**: Each partner uploads Drive objects into a separate user-scoped R2 prefix, despite all Drive items belonging to a shared `partnership_id`.
- **Fix**: Generate all new Drive object keys under `uploads/{partnershipId}/`. Resolve the accepted partnership server-side during upload URL generation; never trust a partnership ID supplied by Flutter. Ensure original files and thumbnails use the same partnership prefix. Keep profile pictures under `profile/{userId}/`.
- **Acceptance**: New Drive images, videos, audio files, PDFs and thumbnails are stored under the correct partnership prefix. Profile pictures remain user-scoped. Upload authorization and existing MIME, size and folder restrictions remain enforced.

### 27.5 Update media ownership validation and download authorization (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: `isOwnedStorageKey()` and `parseStorageKeyOwner()` assume the second R2 path segment always identifies an individual user.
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
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: individual deletion, account wipe and partnership cancellation cleanup currently operate on user-scoped `uploads/{userId}/` prefixes.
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
- [ ] **Status**: 🔴 OPEN — The current backend tests and documentation describe user-scoped Drive object ownership and cleanup.
- **Sources**: Current-code review.
- **Files**: Relevant tests under `Backend/test/`, `docs/features/shared-drive/doc.md`, `docs/backend/api-architecture/doc.md`, `docs/features/partnership/doc.md`, `docs/features/profile-settings/doc.md`, `docs/audits/data-retention.md`, `docs/fixing-phase-log.md`.
- **Defect**: Existing tests and documentation describe a storage layout that will no longer be used.
- **Fix**: Update tests and documentation to describe partnership-scoped Drive storage, individual profile-picture storage, authorization rules, upload completion and cleanup behavior. Remove obsolete user-scoped Drive assumptions and migration requirements.
- **Acceptance**: Tests cover uploads, completion, thumbnail access, cross-partner access, unauthorized access, individual deletion, partnership cleanup and account wipe. Documentation consistently describes the final storage architecture.

### 27.8 Introduce a durable notification outbox and background worker (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: notifications are dispatched directly through HTTP requests, without a persistent background job queue. Existing FCM retries do not guarantee that pending notifications survive backend restarts.
- **Sources**: Current-code review.
- **Files**: `Backend/features/notifications/`, `Backend/index.js`, `Backend/all_imports.js`, `supabase/migrations/`, relevant backend tests.
- **Defect**: Fire-and-forget notification dispatch can lose events when requests fail or the backend shuts down before delivery.
- **Fix**: Implement a database-backed notification outbox and a background worker. Support atomic job claiming, delivery status, retry attempts, exponential backoff, expired-job recovery and a maximum retry limit. Reuse the existing notification delivery service. Start and stop the worker through the backend lifecycle. Do not rely exclusively on in-memory queues or timers.
- **Acceptance**: Pending notifications survive backend restarts, are processed without blocking HTTP requests, and are retried after temporary failures. Concurrent workers cannot claim the same active job. Exhausted jobs remain observable for diagnosis.

### 27.9 Enqueue Drive notifications during backend media completion (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: `registerCompletedUpload()` persists Drive items but does not enqueue partner notifications. Notification dispatch currently happens separately in Flutter after upload completion.
- **Sources**: Current-code review.
- **Files**: `Backend/features/media/mediaWorkflow.service.js`, `Backend/features/media/media.controller.js`, `Backend/features/notifications/`, `supabase/migrations/`, relevant backend tests.
- **Defect**: Drive upload persistence and partner notification dispatch are separate operations. A successful upload can therefore remain unannounced when the client notification request fails.
- **Fix**: Enqueue `driveItemAdded` from the backend media completion flow only for Drive uploads, never profile-picture uploads. Persist the Drive item and its notification outbox event atomically using a database transaction or RPC. Use a unique idempotency key so repeated media completion requests cannot enqueue duplicate notifications. Resolve the authorized partner and notification parameters using trusted backend data. Return successful media completion without waiting for FCM delivery.
- **Acceptance**: Every newly completed Drive upload creates exactly one durable notification job. Retried completion requests do not create duplicate jobs. Profile uploads never generate Drive notifications. Database failures cannot leave the Drive item persisted without its corresponding notification job.

### 27.10 Remove Flutter-side Drive upload notification dispatch (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: `DriveRepository.uploadDriveItemToR2()` calls `unawaited(notifyPartnerOnce(notificationKey: 'driveItemAdded'))` after successful upload.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/drive/drive_repository.dart`, relevant Flutter repository tests, `docs/features/shared-drive/doc.md`, `docs/app/notifications/doc.md`.
- **Defect**: Flutter remains responsible for notifying the partner after media uploads, duplicating responsibility that should belong to the backend and potentially producing missing or duplicate notifications.
- **Fix**: Remove the client-side `driveItemAdded` notification dispatch. Keep the shared `notifyPartnerOnce()` functionality for unrelated features that still use client-triggered notifications. Update documentation and tests to reflect backend-owned Drive upload notifications.
- **Acceptance**: Flutter no longer sends a separate partner notification after Drive uploads. Successful uploads rely exclusively on the backend notification outbox, and temporary FCM failures do not cause upload failures or duplicate client-side notifications.

### 27.11 Fix audio MIME detection and classification in Drive (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: `MediaPickerService._mimeFromName()` maps AAC and FLAC extensions to `application/octet-stream` instead of audio MIME types. `DriveState.addFileItemR2()` classifies files as `MediaType.file` whenever their MIME type does not start with `audio/`, causing audio files to be displayed as generic files with the PDF icon.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/shared/utils/ui/media_picker_service.dart`, `Flutter/lib/features/drive/screens/drive_screen.dart`, `Flutter/lib/features/drive/drive_state.dart`, `Flutter/lib/core/media/media_service.dart`, `Flutter/lib/features/drive/drive_repository.dart`, `Flutter/lib/features/drive/drive_models.dart`, `Flutter/lib/features/drive/widgets/drive_grid_item.dart`, `Flutter/lib/features/drive/screens/drive_item_screen.dart`, relevant Flutter tests.
- **Defect**: Audio files with missing or incorrectly mapped MIME types are registered as generic files instead of audio. The Drive grid consequently displays the PDF icon, and the detail screen uses the generic file view instead of the audio player. Audio MIME mappings and accepted MIME types are also inconsistent: AAC and FLAC are not included in the current audio MIME validation list.
- **Fix**: Centralize and correct file-extension-to-MIME detection. Ensure all supported audio extensions resolve to their actual audio MIME types and are consistently classified as `MediaType.audio` throughout upload, backend validation, metadata registration and retrieval. Align the accepted audio MIME types between Flutter and the backend. Do not silently classify unknown formats as PDFs or generic files when their actual type cannot be established; reject unsupported formats with a clear error. Preserve actual PDFs as `MediaType.file`.
- **Acceptance**: Supported audio formats, including AAC and FLAC where supported by the backend and player, are registered as audio and display the audio icon and audio player. PDFs continue displaying as documents. Unknown formats are handled explicitly. Tests cover MIME inference, media classification, upload validation, database metadata and detail-screen rendering.

## Phase 28 — Realtime Synchronization

**### 28.1 Enable limited Realtime synchronization for unpaired users (🟡 MEDIUM)**
- [x] **Status: ✅ FIXED (2026-11-27, on `dev`)** — Added `RealtimeSyncMode` (`unauthenticated`, `unpaired`, `paired`) in `realtime_sync_session.dart:6-27`, switched `RealtimeSyncConnection` to `bindingsForMode` in `realtime_connection.dart:14-262`, updated `RealtimeSyncService.configure()`, `_partnershipHandler`, and `_refreshAll()` in `realtime_sync_service.dart:37-232` so unpaired users subscribe exclusively to `public.partnerships` and refresh invitations + partnership/cancellation state without fetching couple-specific data, and added `_invitationsGeneration` in `auth_state.dart:72,661-689,897` so overlapping `fetchInvitations()` responses cannot overwrite newer lists. · **Verification**: `flutter analyze` clean; `flutter test test/realtime_sync_service_test.dart test/partner_state_test.dart test/partner_screen_test.dart` 38/38 passed. · **Residual**: Full mode transitions and connection lifecycle hardening remain tracked in 28.2.
- **Sources**: `Flutter/lib/core/realtime/realtime_sync_service.dart:34-45,67-90,151-204`, `Flutter/lib/core/realtime/realtime_sync_scope.dart:57-69`, `Flutter/lib/core/realtime/realtime_sync_session.dart:84-130`, `Flutter/lib/core/realtime/realtime_connection.dart:107-184,194-245`, `Flutter/lib/features/auth/auth_state.dart:583-617`, `Flutter/lib/features/partnership/partner_state.dart:25-45`, `Flutter/lib/features/partnership/screens/partner_screen.dart:25-35,78-96,255-300`, `supabase/schemas/_cluster/publications.sql:15-17`, `supabase/schemas/public/tables/partnerships.sql:34-50`.
- **Files**: `Flutter/lib/core/realtime/realtime_sync_service.dart`, `Flutter/lib/core/realtime/realtime_connection.dart`, `Flutter/lib/core/realtime/realtime_sync_scope.dart`, `Flutter/lib/core/realtime/realtime_sync_session.dart`, `Flutter/lib/core/realtime/realtime_table_binding.dart`, `Flutter/lib/core/realtime/realtime_handler.dart`, `Flutter/lib/core/realtime/refetch_realtime_handler.dart`, `Flutter/lib/features/auth/auth_state.dart`, `Flutter/lib/features/partnership/partner_state.dart`, `Flutter/lib/features/partnership/partnership_repository.dart`, `Flutter/lib/features/partnership/screens/partner_screen.dart`, `Flutter/test/realtime_sync_service_test.dart`, `Flutter/test/partner_screen_test.dart`, `Flutter/test/partner_state_test.dart`, `supabase/schemas/_cluster/publications.sql`, `supabase/schemas/public/tables/partnerships.sql`, `docs/app/realtime/doc.md`, `docs/features/partnership/doc.md`.
- **Defect**:
  - `RealtimeSyncService.configure()` unsubscribes and defers subscription whenever `partnershipId` is null. This leaves authenticated unpaired users without Realtime synchronization.
  - The existing partnership handler only refreshes `PartnerState` and partnership identity in `AuthState`. It never calls `AuthState.fetchInvitations()`, so `sentInvitations` and `receivedInvitations` remain unchanged after remote requests.
  - `PartnerScreen` renders its invitation lists directly from those collections, requiring a manual refresh to display incoming, accepted or rejected requests.
- **Fix**: Implement the limited Realtime configuration within the existing architecture, without introducing another `RealtimeSyncService`, `RealtimeSyncConnection`, independent channel or subscription manager.
  - Introduce explicit subscription modes:
    - `UNAUTHENTICATED`: no active channel when `userId == null`.
    - `UNPAIRED`: authenticated user without an active partnership; subscribe exclusively to `public.partnerships`.
    - `PAIRED`: authenticated user with an active partnership; preserve the existing nine-table configuration.
  - Make the existing `RealtimeTableBinding` configuration selectable by mode. Reuse the current `RefetchRealtimeHandler`, `RealtimeHandler`, session filtering, deduplication and debounce infrastructure.
  - In `UNPAIRED` mode, relevant partnership INSERT, UPDATE and DELETE events must trigger a debounced refresh of:
    - `AuthState.fetchInvitations()` for sent and received requests.
    - `PartnerState.refreshFromRealtime()` for partnership and cancellation state.
    - `AuthState.refreshPartnershipFromRealtime()` for partnership identity reconciliation.
  - Ensure `AuthState.fetchInvitations()` safely handles overlapping requests. Realtime refreshes must not allow older responses to overwrite newer invitation lists after a request has been sent, accepted, rejected or withdrawn.
  - Preserve the existing `isRelevantPartnership()` filtering for INSERT and UPDATE events. Handle DELETE payloads containing only the primary key, including when `partnershipId` is null. Since such payloads cannot identify the original members, use them only to trigger a scoped refresh; never expose or infer deleted row contents.
  - Keep the existing authenticated Supabase client, JWT and RLS policies. The limited configuration restricts subscribed tables and client-side processing; it does not introduce a new privilege level.
  - Do not add unnecessary database permissions or publication entries. `public.partnerships` is already included in `supabase_realtime` and has an existing member-scoped SELECT policy.
  - Preserve the current paired-mode bindings and handlers. The full mode transition and connection lifecycle hardening are handled in 28.2.
- **Acceptance**:
  - An unauthenticated user never establishes a Realtime channel.
  - An authenticated unpaired user maintains exactly one active channel with only the `public.partnerships` binding.
  - A paired user continues using the existing nine-table configuration.
  - Sending a request automatically updates the sender's pending sent list and the recipient's pending received list.
  - Rejecting or withdrawing a request automatically removes it from the affected pending lists.
  - Repeated or simultaneous partnership events are deduplicated and coalesced without causing duplicate or stale invitation entries.
  - PK-only DELETE events trigger the necessary scoped refresh without requiring a locally known partnership ID.
  - Realtime refreshes do not fetch couple-specific data in `UNPAIRED` mode.
  - Manual pull-to-refresh continues working and no longer becomes necessary for ordinary invitation updates.
  - Existing paired-mode Realtime and invitation-flow tests continue passing.

**### 28.2 Handle automatic transitions between Unpaired and Paired Realtime modes (🟡 MEDIUM)**
- [x] **Status: ✅ FIXED (2026-11-27, on `dev`)** — Added `configGeneration` and serialized subscribe via `_resubscribePending`/`_pendingRefreshAfterSubscribe` in `realtime_connection.dart:34-36,224-350`; updated `configure()` in `realtime_sync_service.dart:176-232` to unsubscribe stale channel on mode/partnershipId change, call `ProfileState.clearPartnerProfile()` on transition to unpaired, and `ProfileState.loadProfile(force: true)` on new partner; tightened `syncPartnership()` and `_applyPartnership()` to gate `PAIRED` on `status == 'accepted' && partnershipId > 0 && partner != null`; added `clearPartnerProfile()` to `profile_state.dart:184-191`; updated `RealtimeSyncScope` to pass only confirmed accepted `partnershipId`; cleared partner profile storage on `clearPartner()`. · **Verification**: `flutter analyze` clean; `flutter test test/realtime_sync_service_test.dart test/partner_state_test.dart test/partner_screen_test.dart` 42/42 passed. · **Residual**: Regression test suite and final doc pass handled in 28.3.
- **Sources**: `Flutter/lib/core/realtime/realtime_sync_scope.dart`, `Flutter/lib/core/realtime/realtime_sync_service.dart`, `Flutter/lib/core/realtime/realtime_connection.dart`, `Flutter/lib/features/auth/auth_state.dart`, `Flutter/lib/features/partnership/partner_state.dart`, `Flutter/lib/features/partnership/partnership_repository.dart`.
- **Files**: `Flutter/lib/core/realtime/realtime_sync_scope.dart`, `Flutter/lib/core/realtime/realtime_sync_service.dart`, `Flutter/lib/core/realtime/realtime_connection.dart`, `Flutter/lib/core/realtime/realtime_sync_session.dart`, `Flutter/lib/features/auth/auth_state.dart`, `Flutter/lib/features/partnership/partner_state.dart`, `Flutter/lib/features/partnership/partnership_repository.dart`, `Flutter/lib/features/settings/profile_state.dart`, `Flutter/test/realtime_sync_service_test.dart`, `Flutter/test/partner_state_test.dart`.
- **Defect**:
  - The current configuration does not dynamically switch between limited and full Realtime synchronization.
  - Temporary or incomplete partnership state can cause incorrect configuration decisions.
  - Configuration changes during an active subscription may be ignored, leaving an obsolete channel active.
- **Fix**:
  - Automatically switch the existing Realtime service between `UNPAIRED` and `PAIRED` after verifying the partnership through the authoritative active-partnership query.
  - Activate `PAIRED` only when an accepted partnership with a valid `partnershipId` is confirmed. Never rely solely on `partnerId` or cached IDs.
  - Return to `UNPAIRED` when the server confirms that no active partnership exists.
  - Ensure acceptance, removal and cancellation transitions trigger the appropriate configuration change.
  - Serialize subscription changes so the latest requested configuration always wins, without creating overlapping channels or ignoring changes during an ongoing subscription.
  - Make reconnects, lifecycle resume and polling fallback preserve the current mode.
  - Refresh or clear `ProfileState.partnerProfile` when the active partner changes or is removed.
  - Ignore obsolete callbacks and refresh operations from previous configurations.
- **Acceptance**:
  - Accepting a partnership automatically activates the full nine-table configuration on both devices.
  - Removing or cancelling an active partnership restores the limited `partnerships`-only configuration.
  - Incomplete or stale partnership data never activates `PAIRED`.
  - Only one Realtime channel remains active during and after transitions.
  - Reconnect and lifecycle recovery preserve the correct configuration.
  - Existing partnership and cancellation behavior remains functional.

**### 28.3 Add regression tests and update Realtime documentation (🟡 MEDIUM)**
- [x] **Status: ✅ FIXED (2026-12-01, on `dev`)** — Regression coverage in `Flutter/test/realtime_sync_service_test.dart`: the unpaired event test now drives sender-role INSERT, recipient-role accepted UPDATE, PK-only DELETE (reject/withdraw) and burst coalescing; new tests cover a debounced refresh dropped when the mode changes and lifecycle pause/resume (reconnect keeps the nine paired bindings and refreshes). Docs updated: `docs/app/realtime/doc.md` (mode-selected bindings, status matrix, tests table, covered gaps), `docs/app/architecture/doc.md` (mode-selected wiring, mode-scoped refresh/polling, invariant 4), `docs/app/state-management/doc.md` (mode-scoped refresh rows, scope mode), `docs/features/partnership/doc.md` (mode-dependent bindings). · **Verification**: `flutter analyze` clean; `flutter test` 514 passed; the five item test files 55 passed. · **Residual**: the real WebSocket transport and the 15 s polling-fallback timer remain uncovered (documented in the realtime doc); no production code changed.
- **Sources**: `Flutter/test/realtime_sync_service_test.dart`, `Flutter/test/partner_screen_test.dart`, `Flutter/test/partner_state_test.dart`, `docs/app/realtime/doc.md`, `docs/app/architecture/doc.md`, `docs/app/state-management/doc.md`, `docs/features/partnership/doc.md`.
- **Files**: `Flutter/test/realtime_sync_service_test.dart`, `Flutter/test/partner_screen_test.dart`, `Flutter/test/partner_state_test.dart`, `Flutter/test/partnership_scope_test.dart`, `Flutter/test/partnership_cancellation_test.dart`, `docs/app/realtime/doc.md`, `docs/app/architecture/doc.md`, `docs/app/state-management/doc.md`, `docs/features/partnership/doc.md`.
- **Defect**:
  - Existing tests do not cover the complete `UNAUTHENTICATED`, `UNPAIRED` and `PAIRED` subscription behavior or their transitions.
  - Realtime documentation describes only the previous paired-mode configuration and must reflect the new architecture.
- **Fix**:
  - Add focused regression tests covering:
    - Correct bindings for all three subscription modes.
    - Automatic invitation-list updates on both devices after sending, accepting, rejecting or withdrawing a request.
    - Automatic transitions between `UNPAIRED` and `PAIRED` after partnership acceptance or removal.
    - Correct behavior during reconnect, lifecycle resume and logout.
    - Prevention of duplicate channels and stale state after mode changes.
  - Update the four documentation files to describe the subscription modes, their bindings, transition conditions and mode-aware refresh behavior.
  - Remove outdated statements claiming that authenticated users without an active partnership have no Realtime subscription.
  - Run the relevant Flutter tests and fix any regressions introduced by the implementation.
- **Acceptance**:
  - Focused tests cover the three modes and their main transitions.
  - Invitation updates work automatically on both devices.
  - Existing paired-mode synchronization and partnership cancellation tests continue passing.
  - Documentation matches the implemented behavior.
  - Relevant Flutter tests pass.

**### 28.4 Prevent redundant Realtime configuration calls (🟢 LOW)**
- [x] **Status: ✅ FIXED (2026-12-01, on `dev`)** — `RealtimeSyncScope` resolves the effective identity (`userId`, `partnerId`, `partnershipId`) in `build` and only schedules the post-frame `configure()` when it differs from the last configured identity, re-checking the latest values inside the callback (`realtime_sync_scope.dart:8,22-48,90-110`); `configure()` now returns early for identical ids before `resetRetryCounters()`, session mutation, logging, reconnect or unsubscribe (`realtime_sync_service.dart:185-192`), so retry/failure counters and polling-fallback activation survive redundant calls. · **Verification**: `flutter analyze` clean; `flutter test test/realtime_sync_service_test.dart` 27 passed; full `flutter test` 516 passed. · **Residual**: the scope scheduling has no direct widget test (the scope constructs its own `RealtimeSyncService`, so no injectable spy), so the regression test asserts the service-level effect; the scope still re-resolves the identity on each rebuild (cheap field reads, no timers).
- **Sources**: `Flutter/lib/core/realtime/realtime_sync_scope.dart:58-81`, `Flutter/lib/core/realtime/realtime_sync_service.dart:143-160`, `Flutter/lib/core/realtime/realtime_connection.dart:68-76`.
- **Files**: `Flutter/lib/core/realtime/realtime_sync_scope.dart`, `Flutter/lib/core/realtime/realtime_sync_service.dart`, `Flutter/lib/core/realtime/realtime_connection.dart`, `Flutter/test/realtime_sync_service_test.dart`.
- **Defect**:
  - `Consumer2<AuthState, PartnerState>` schedules `configure()` after every notification, including unrelated state updates.
  - Although `configure()` correctly avoids recreating the channel when IDs are unchanged, it resets reconnect and failure counters before returning.
  - Repeated calls therefore cannot directly cause unnecessary subscriptions, but can interfere with exponential backoff and polling-fallback activation.
- **Fix**:
  - Prevent `RealtimeSyncScope` from scheduling `configure()` when `userId`, `partnerId` and `partnershipId` have not changed.
  - Move `resetRetryCounters()` after the identity-change check so retry state is reset only after a genuine configuration change.
  - Keep `configure()` idempotent as a safeguard, without modifying connection or session state on unchanged parameters.
- **Acceptance**:
  - Unrelated `AuthState` and `PartnerState` notifications do not trigger redundant configuration calls.
  - Repeated calls with identical IDs do not reset retry counters, recreate channels, unsubscribe or schedule reconnections.
  - Genuine identity changes still trigger the required Realtime reconfiguration.
  - Existing retry, polling-fallback and Realtime synchronization behavior remains unchanged.

### 28.5 Fix realtime propagation of anniversary date and partner name (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-01, on `dev`)** — The partnership refresh is unified: `ProfileState.refreshFromRealtime()` replaces the bespoke `refreshCoupleEmojis()` and applies both `anniversary_date` and `couple_emojis` from one `getPartnership()` read (cancellation-aware, generation-guarded, emoji cache updated), and `RealtimeSyncService` calls it from the partnership handler and inside `_refreshAll()`. The homepage partner avatar now observes `AuthState.partnerDisplayName` via `context.select<AuthState, String?>` inside `_buildProfileSection()` (`homepage_screen.dart:208-209,261`), replacing the non-reactive `context.read`, so a realtime name change rebuilds it without a `ProfileState` mutation. New regression test in `main_shell_partner_redirect_test.dart` changes the partner name (`Alex` → `Bianca`) and asserts the avatar label updates. · **Verification**: `flutter analyze` clean; `flutter test test/main_shell_partner_redirect_test.dart` 5 passed (the new test fails when the homepage goes back to `context.read`); full `flutter test` 517 passed. · **Residual**: profile-image propagation still runs through the `user_profiles` event → `ProfileState.loadProfile(force: true)` path (unchanged); the homepage rebuild is covered through `MainShell`, not a standalone `HomepageScreen` test.
- **Sources**:
  - `RealtimeSyncService` partnership and user-profile handlers.
  - `ProfileState.loadProfile()` and `_anniversaryDate`.
  - `HomepageScreen._buildProfileSection()` and `ProfileScreen.build()`.
- **Files**:
  - `Flutter/lib/features/home/screens/homepage_screen.dart`
  - Add a focused homepage realtime widget test under `Flutter/test/`.
- **Defect**: The homepage does not subscribe to `AuthState` changes, leaving the partner's displayed name stale even when the realtime handler successfully updates it.
- **Fix**:
  - Make the homepage observe `AuthState.partnerDisplayName`, including it in the selector or using an equivalent reactive provider subscription.
  - Preserve the existing realtime flow for profile images and display names.
- **Acceptance**:
  - Changing the display name updates the partner's name on the homepage and profile screen in realtime.
  - Tests verify homepage rebuild after an `AuthState` name change, without requiring an unrelated `ProfileState` mutation.

### 28.6 Keep Realtime connected while a partnership cancellation is pending (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-01, on `dev`)** — `RealtimeSyncScope` resolves the realtime identity through `resolveRealtimeIdentity()` (`realtime_sync_scope.dart:8-53`): an accepted `partnerState.partnershipInfo` wins, then the accepted `AuthState` ids, then — while a cancellation is pending and `v_active_partnership` hides the pair — `PartnerState.cancellation.partnershipId`/`partnerId`. Both devices therefore keep the subscription bound to the cancelled partnership and receive the partner's decline (`UPDATE` back to `accepted`) or accept (`DELETE`), with no channel teardown in between. · **Verification**: `flutter analyze` clean; new regression tests (identity fallback, pending-cancellation decline UPDATE, accepted DELETE → `unpaired`, declined cancellation restoring the pair in `PartnerState`); full `flutter test` 522 passed. · **Residual**: delivery still relies on the server sending `partnerships` changes (RLS allows both members on every status); the paired bindings stay subscribed to the couple tables while the request is pending, but the identity does not change, so no `_refreshAll` runs on the cancellation itself. · Original defect (as reported):
  - `v_active_partnership` returns only `accepted` rows. When a cancellation is requested, `getPartnership()` therefore returns no active partner.
  - `AuthState.syncPartnership()` clears `_partnerId`, `_partnershipId` and `_partnerDisplayName` when no accepted partner is returned.
  - `PartnerState` retains the cancelled partnership's `partnershipId` and `partnerId` inside `PartnershipCancellation`.
  - `RealtimeSyncScope` resolves the Realtime identity only from `AuthState` and `PartnerState.partnershipInfo`, ignoring `PartnerState.cancellation`. It consequently calls `configure()` with a null partnership ID, causing `RealtimeSyncService` to unsubscribe.
  - The partner's subsequent `partnership_cancel_revert` changes the database row back to `accepted`, but the requester is no longer subscribed and cannot receive the UPDATE. The reported recovery after restarting the app is consistent with this behavior.
  - Existing tests cover cancellation and deletion separately, but not the complete decline-and-restore flow across Realtime.
- **Sources**:
  - `v_active_partnership` filters for `status = 'accepted'`.
  - `AuthState.syncPartnership()` clears the active partnership identity.
  - `RealtimeSyncScope` resolves the subscription identity.
  - `RealtimeSyncService.configure()` unsubscribes when the partnership ID is null.
  - `partnership_cancel_revert.sql` restores the row to `accepted`.
- **Files**:
  - `Flutter/lib/core/realtime/realtime_sync_scope.dart`
  - `Flutter/lib/core/realtime/realtime_sync_service.dart`
  - `Flutter/lib/features/auth/auth_state.dart`
  - `Flutter/lib/features/partnership/partner_state.dart`
  - `Flutter/lib/features/partnership/partnership_models.dart`
  - `supabase/schemas/public/views/v_active_partnership.sql`
  - `supabase/schemas/public/functions/partnership_cancel_revert.sql`
  - `Flutter/test/partner_state_test.dart`
  - `Flutter/test/realtime_sync_service_test.dart`
- **Defect**: Realtime loses the partnership subscription while a cancellation is pending, precisely when it is still needed to receive the partner's decision.
- **Fix**: Keep the Realtime subscription bound to the pending cancellation by falling back to `PartnerState.cancellation.partnershipId` and `partnerId` when no active partnership is available. Restore the normal active-partnership identity after a decline, while preserving the existing deletion flow when cancellation is accepted.
- **Acceptance**:
  - When either user requests cancellation, both devices remain subscribed to the cancelled partnership.
  - When the other user declines, the requester receives the UPDATE, restores `AuthState` and `PartnerState`, and returns to the normal app state without restarting the app.
  - When cancellation is accepted, the DELETE event is still received and both users correctly transition to the no-partnership state.
  - Tests cover the full request → decline → realtime restoration flow and the request → accept → deletion flow.

### 28.7 Prevent unnecessary Realtime reconnections when opening system pickers (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-01, on `dev`)** — `RealtimeSyncConnection` now sets `_suspended` in `paused`/`detached`/`hidden` (the states that tear the channel down) and clears it in `resumed`; the 300 ms resume debounce and the `scheduleReconnect(refreshAfterSubscribe: true)` fire only when `_suspended` was set. An `inactive → resumed` round trip (system photo/video/audio/PDF pickers, permission dialogs) keeps the existing channel and runs no `_refreshAll` (`realtime_connection.dart:39-42,112-137`). · **Verification**: `flutter analyze` clean; new lifecycle tests (picker round trip: no `channel`/`removeChannel`, no state refresh; `hidden → resumed`: one reconnect on the current mode + exactly one refresh) and the full `flutter test` 524 passed; the picker test fails against the previous unconditional `schedule()`. · **Residual**: a picker that fully obscures the app still reports `paused`/`hidden` on some platform versions, so it reconnects — correct there because the channel was torn down. Genuine channel errors keep the existing backoff/polling path, untested locally.
- **Sources**: Current-code review; user-provided Android lifecycle and Realtime logs.
- **Files**: `Flutter/lib/core/realtime/realtime_connection.dart`, `Flutter/test/realtime_sync_service_test.dart`.
- **Defect**: Opening or closing Android system pickers (photo, video, audio and PDF) triggers `inactive → resumed`. The app unnecessarily removes and recreates its Realtime channel, then executes `_refreshAll()`, refetching multiple feature states despite no actual background suspension or connection loss.
- **Fix**: Track whether the app actually entered a background lifecycle state. Only schedule the resume reconnection when returning from `paused`, `hidden` or another state that caused the channel to disconnect. An `inactive → resumed` transition must preserve the existing channel without reconnecting or refreshing. Preserve the existing reconnection and refresh behavior after genuine background suspension and actual Realtime errors.
- **Acceptance**: Opening and closing system pickers does not recreate the Realtime channel or trigger `_refreshAll()`. Returning from `paused` or `hidden` reconnects and performs exactly one refresh. Genuine channel errors continue using the existing retry mechanism. Add lifecycle regression tests covering both transitions.

## Phase 30 — Games

### 30.1 Prevent GameScreen empty-state flicker on cold start (🟢 LOW)
- [x] **Status: ✅ FIXED (2026-12-01, on `dev`)** — `GameState._noQuestionAvailable` now starts at `true` and `clear()` restores that default (`game_state.dart:70,651`), so a cold start with no cached question renders `game_noQuestionAvailable` from the first frame instead of flipping from `game_allCaughtUp`. `_loadFromCache()` sets the flag to `false` when a cached question is restored (`game_state.dart:111-113`), and the existing success paths (`_fetchActiveQuestion`, `_refreshForLocaleChange`, `fetchNewQuestion`) already set it to `false` when a question is loaded or created. A question completed during the session leaves the flag at `false`, so `game_allCaughtUp` still shows as before. · **Verification**: `flutter analyze` clean; `flutter test test/game_state_test.dart` 15 passed (4 new: initial state, cached-question load, `clear()`, in-session completion); full `flutter test` 531 passed (the first run hit an unrelated timing flake in `bucket_flush_test.dart`, which passes in isolation and on rerun). · **Residual**: on a cold start that does have a cached question, the empty state is visible for one frame until `_loadFromCache()` restores the cache, because the flag defaults to `true`; separating the empty-catalogue state from the all-completed state remains 30.3.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/games/game_state.dart`, `Flutter/test/game_state_test.dart`.
- **Defect**: The initial empty state incorrectly assumes the couple has already completed a game, before the first active-question fetch has established the actual state.
- **Fix**: Initialize `_noQuestionAvailable` to `true` and preserve that default when clearing the game state. Set it to `false` when an active question is successfully loaded or created. Keep the existing `game_allCaughtUp` behavior after a question is completed during the current session.
- **Acceptance**: A cold start with no cached question immediately displays `Nessuna domanda disponibile`, without first displaying `Pronti per una nuova domanda?`. A remotely loaded or newly created active question replaces the empty state correctly. Completing a question during the current session still displays `Pronti per una nuova domanda?`. Add regression tests for initial state, `clear()`, and these transitions.

### 30.2 Stop replaying previously answered game questions (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-01, on `dev`)** — `game_pick_question.sql` now excludes every `question_code` that already has a `game_questions` row for the partnership (`NOT EXISTS`, regardless of locale) and orders the remaining unused rows by `array_position(p_locales, qb.locale)` then `random()`, so the preferred locale wins but an exhausted locale falls through to unused codes in the next one; when no unused code remains it returns `NULL` and `game_get_or_create_question` returns `NULL` without inserting (that function already handled a null bank row, so it was left unchanged). The SQL test was rewritten for the new rule: played fixtures use `both_answered` (the old test inserted a second `pending` row and would collide with `idx_game_questions_one_active_per_partnership`), and new assertions cover locale fallback without replay, cross-locale exclusion of a shared code, and the exhausted → `NULL` case. Removed the replay fallback from the game docs, the schema/database-logic function references and the repository comment. · **Verification**: applied the function to the linked remote DB (`npx supabase@3.4.0 db query --remote --yes --file supabase/schemas/public/functions/game_pick_question.sql`); `supabase/test/game_pick_question.test.sql` passed on the remote project (A–G, rolled back); `supabase/test/game_get_or_create_question.test.sql` passed; `flutter analyze` clean; `flutter test test/game_question_bank_locale_fallback_test.dart` 7 passed. · **Residual**: the client still shows the generic empty-catalogue message (`game_noQuestionAvailable`) when the catalogue is exhausted; the distinct "all questions completed" state is 30.3. A `question_code` reused across locales is excluded in every locale, so a translation of a played question is never served. The SQL tests were run against the remote production project inside a rolled-back transaction, not in CI.
- **Sources**: Current-code review; `supabase/test/game_pick_question.test.sql`.
- **Files**: `supabase/schemas/public/functions/game_pick_question.sql`, `supabase/test/game_pick_question.test.sql`, `docs/features/game/doc.md`.
- **Defect**: The question-selection function allows the same question to be assigned repeatedly to the same partnership, creating an endless cycle after the available catalogue has been completed.
- **Fix**: Exclude every `question_code` already used by the partnership, regardless of locale. Select only unused questions across the entire locale fallback chain, preferring the requested locale when multiple unused choices exist. Return `NULL` when no unused questions remain. Update the SQL tests and remove the documented replay fallback.
- **Acceptance**: A partnership never receives the same question code twice. Exhausting the preferred locale correctly falls back to unused questions in another supported locale. Once all available question codes have been used, the selection function returns `NULL` without creating another game.

### 30.3 Show an explicit all-questions-completed state (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-01, on `dev`)** — added a read-only availability probe: `GameQuestionBankRepository.checkAvailability` (`game_question_bank_repository.dart:106-126`) reuses `game_pick_question` and, only when it returns nothing, counts `game_question_bank` rows for the locale chain to distinguish an unused question, an exhausted catalogue (`allCompleted`) and an empty one (`emptyCatalogue`). `GameRepository.checkQuestionAvailability` (`game_repository.dart:90-101`) unwraps the nested result. `GameState` now owns `_allQuestionsCompleted` (`game_state.dart:73,88`), re-checks after `_fetchAllInBackground` finds no active question (`:170-179`), after an unsuccessful `fetchNewQuestion` (`:326-328`) and on the read-only locale refresh (`:46-50`); success paths and `clear()` reset it. A failed check leaves the previous state untouched. `GameScreen` selects the new flag and renders `game_allQuestionsCompleted` with no "new question" action (`game_screen.dart:335-356`). Added `game_allQuestionsCompleted` to both ARB files and regenerated the localizations. · **Verification**: `flutter analyze` clean; `flutter test test/game_state_test.dart test/game_screen_empty_state_test.dart` 25 passed (7 new state tests + 3 new widget tests in `Flutter/test/game_screen_empty_state_test.dart`); full `flutter test` 541 passed. · **Residual**: the probe is an extra read on empty states (one RPC when a question remains, RPC + count when none does); the count relies on the world-readable `game_question_bank` RLS. A cold start with a cached question can still show the empty state for one frame (30.1 residual). Availability is re-checked on load/new-question/refresh, not pushed by Realtime when catalogue rows are added.
- **Sources**: Current-code review; agreed UI behavior.
- **Files**: `Flutter/lib/features/games/game_question_bank_repository.dart`, `Flutter/lib/features/games/game_repository.dart`, `Flutter/lib/features/games/game_state.dart`, `Flutter/lib/features/games/screens/game_screen.dart`, `Flutter/lib/core/localization/intl_it.arb`, `Flutter/lib/core/localization/intl_en.arb`, `Flutter/test/game_state_test.dart`, `Flutter/test/game_screen_empty_state_test.dart`, `docs/features/game/doc.md`, `docs/app/state-management/doc.md`.
- **Defect**: The UI does not represent question exhaustion separately, and can continue offering the `Nuova domanda` action even when the partnership has no unused questions.
- **Fix**: Introduce a distinct `allQuestionsCompleted` state and check question availability when loading the Game screen and after an unsuccessful new-question request. Preserve the existing empty-catalog state separately. When all questions are completed, display `Avete terminato tutte le domande, attendete nuovi aggiornamenti.` and hide the `Nuova domanda` button. Recheck availability on screen refresh so newly added questions become available without requiring an app update. Do not mark the catalogue as exhausted when the availability request fails.
- **Acceptance**: When unused questions remain, the existing `Pronti per una nuova domanda?` state and action remain available. When all questions have been completed, the new message is displayed and no further question can be requested. An actually empty catalogue retains its separate message, and newly added questions restore the normal flow after refreshing.

## Phase 31 — Mood, Bucket List & Drive

**### 31.1 Shorten the Italian Bucket List title (🟢 LOW)**
- [x] **Status: ✅ FIXED (2026-12-01, on `dev`)** — replaced `La nostra lista dei desideri` with `I nostri sogni` for both `home_bucketListTitle` and `bucket_title` in `intl_it.arb` (`:118`, `:259`) and regenerated `app_localizations.dart` / `app_localizations_it.dart` with `flutter gen-l10n`; English and the other locales were left untouched. Updated the Bucket List doc's Home-preview section to the new title and corrected its stale `homepage_screen.dart` line reference (443 → 457). · **Verification**: `flutter gen-l10n` regenerated the Italian getters with the new value; `flutter analyze` clean; full `flutter test` 541 passed. · **Residual**: the Italian notification title `notif_bucketItemAdded_title` (`Nuovo obiettivo nella lista dei desideri`) still uses the long phrase; out of scope for this item. No layout/overflow test exists, so the shorter string is verified by inspection only.
- **Sources**: `Flutter/lib/core/localization/intl_it.arb` (`home_bucketListTitle`, `bucket_title`), `Flutter/lib/features/home/screens/homepage_screen.dart:443`, `Flutter/lib/features/bucket_list/screens/bucket_list_screen.dart` (header).
- **Files**: `Flutter/lib/core/localization/intl_it.arb`, `Flutter/lib/core/localization/generated/app_localizations_it.dart`, `Flutter/lib/core/localization/generated/app_localizations.dart`, `docs/features/bucket-list/doc.md`.
- **Defect**:
  - The Italian title `La nostra lista dei desideri` is unnecessarily long and can compromise the layout in the Home section and Bucket List screen header.
- **Fix**:
  - Replace `La nostra lista dei desideri` with `I nostri sogni` in both `home_bucketListTitle` and `bucket_title`.
  - Regenerate the localization files using the existing localization generation workflow.
  - Keep the English translation and all other locales unchanged.
- **Acceptance**:
  - Both the Home section and Bucket List screen display `I nostri sogni` in Italian.
  - The shorter title fits the existing layouts without overflow.
  - Other languages remain unchanged.

### 31.2 Prevent invalid date labels when adding the first mood (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-01, on `dev`)** — `MoodState.updateMood` no longer prepends a provisional timeline entry: the optimistic phase updates only `_userMood` and `_recentEmojis` (`mood_state.dart:311-321`), and the server-confirmed `MoodEntry` is prepended in the success handler with its real `createdAt` (`:326-343`), keeping the 5-item cap and offset rule unchanged. This removes the `createdAt: previousTimestamp ?? ''` row that rendered `mood_noneSet` for the first mood. The failure rollback still restores mood, timestamp, recents and the timeline/offset safety copies (`:346-358`). · **Verification**: `flutter analyze` clean; `flutter test test/mood_server_timestamp_test.dart test/mood_state_test.dart test/mood_screen_test.dart` 19 passed (new first-mood regression test; the optimistic-window assertion now expects an empty timeline and the success timestamp); full `flutter test` 542 passed (one known `bucket_flush_test.dart` timing flake on the first parallel run, passes in isolation). · **Residual**: the timeline/offset rollback copies are now redundant but kept as a safety net; a concurrent `fetchTimeline` could still duplicate a row with the same id (pre-existing).
- **Sources**: User-reported behavior; current-code review.
- **Files**: `Flutter/lib/features/mood/mood_state.dart`, `Flutter/lib/features/mood/widgets/emoji_picker_sheet.dart`, `Flutter/lib/features/mood/screens/mood_screen.dart`, `Flutter/test/mood_state_test.dart`, `Flutter/test/mood_screen_test.dart`, `Flutter/test/mood_server_timestamp_test.dart`, `docs/features/mood/doc.md`, `docs/app/state-management/doc.md`, `docs/app/storage-and-caching/doc.md`.
- **Defect**: The optimistic timeline entry has no valid date when the user adds their first mood, causing the timeline to display `Nessun mood inserito` next to an emoji that was just selected.
- **Fix**: Stop inserting an invalid provisional entry into the timeline. Keep the current mood and recent emojis optimistic, but add the timeline entry only after the repository returns the server-confirmed `MoodEntry` with its actual timestamp. Preserve the existing rollback behavior when the update fails.
- **Acceptance**: Adding the first mood never displays `Nessun mood inserito` as its date. The timeline receives the new entry with the server timestamp after a successful update, and a failed update never leaves a phantom entry. Existing mood updates and timeline pagination continue working correctly.

### 31.3 Prevent unnecessary Favorites reloads (🟢 LOW)
- [x] **Status: ✅ FIXED (2026-12-02, on `dev`)** — `DriveState.loadFavorites()` now restores a partnership-scoped Favorites snapshot immediately, and uses the dedicated `favorites_change_probe()` RPC with the same `max_updated_at`/`item_count` contract as `drive_change_probe()` plus `CacheService.kFavoritesItems` to skip the full view request when unchanged; pull-to-refresh forces `fetchFavoriteDriveItems()`, while pagination and optimistic add/remove/cache rollback remain independent. Repository/state code now reuses `DriveChangeProbe` for both RPCs. Added persistent empty/cache state and a favorites refresh scroll surface in `FavoritesScreen`. · **Verification**: `flutter analyze` clean; `flutter test test/drive_paging_test.dart` 3 passed (including cache restore, unchanged visit, force refresh); remote `public.favorites_change_probe()` replaced and exercised with the uniform `max_updated_at`/`item_count` contract (returned `item_count=0`, `max_updated_at=null` under `postgres`). · **Residual**: the probe cannot catch a same-count replacement with an identical newest timestamp under extreme timestamp/clock precision, and the direct fallback remains two requests until RPC is always available; item deletion and partner realtime updates still share the existing optimistic/cache synchronization.
- **Sources**: User-reported network logs; current-code review.
- **Files**: `Flutter/lib/features/drive/screens/favorites_screen.dart`, `Flutter/lib/features/drive/drive_state.dart`, `Flutter/lib/features/drive/drive_repository.dart`, `Flutter/lib/core/local_storage/storage_service.dart`, `Flutter/test/drive_paging_test.dart`, `Flutter/test/drive_sync_test.dart`.
- **Defect**: Returning to Favorites always triggers a full `v_drive_dashboard` request, causing an unnecessary loading cycle even when the list has not changed.
- **Fix**: Add a persistent, partnership-scoped cache for favorites and a lightweight revalidation mechanism that detects changes in `public.favorites`. Restore cached favorites immediately and fetch the list again only when changes are detected or an explicit refresh is requested. Preserve independent pagination and optimistic favorite updates. Do not rely exclusively on `drive_change_probe()` unless it is extended to cover favorite changes.
- **Acceptance**: The first Favorites visit loads and caches the list. Returning without changes displays cached content without another full favorites request. When favorites change, the list refreshes correctly. Pull-to-refresh forces a full fetch, and pagination, adding and removing favorites continue working correctly.


## Phase 32 — Authentication & screen-flow test fidelity (🟡 MEDIUM)

### 32.1 Exercise the production partnership route after login (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `Flutter/test/auth_navigation_consistency_test.dart` manually calls `repo.getPartnership()` and `authState.syncPartnership(...)`, then supplies a custom `MaterialApp` route that reimplements `MainShell`'s post-frame redirect. The test can pass without exercising the production route resolver and `MainShell` together.
- **Sources**: Test-suite audit (F-01); current-code review.
- **Files**: `Flutter/test/auth_navigation_consistency_test.dart:58,68-86`, `Flutter/lib/shared/utils/auth/auth_navigation_utils.dart:9-31`, `Flutter/lib/features/home/screens/main_shell.dart:131-136`.
- **Defect**: The test prepares the state and reproduces production navigation logic inside the test, so a regression in the real route table or `MainShell` redirect can remain undetected.
- **Fix**: Drive the test through the production route table and real `MainShell`. Keep `AuthState`, `PartnerState` and their lifecycle behavior real; fake only the partnership repository response. Remove the manual `getPartnership()`/`syncPartnership()` setup and the custom redirect route.
- **Acceptance**: The test starts from the real login/navigation flow, exercises the failed initial partnership lookup and subsequent successful route-time lookup, and verifies the actual app settles on the correct screen with `AuthState` and `PartnerState` reconciled.

### 32.2 Keep the real AuthState logout teardown in the disposal-race test (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `_ControllableLogoutAuthState.logout()` (`Flutter/test/logout_navigation_lifecycle_test.dart:14-25`) replaces the production method with a Completer gate and a boolean. The test therefore never runs installation revocation, Supabase sign-out, cache/storage clearing, identity invalidation or feature-state reset.
- **Sources**: Test-suite audit (F-02); current-code review.
- **Files**: `Flutter/test/logout_navigation_lifecycle_test.dart:14-25,71`, `Flutter/lib/features/auth/auth_state.dart:884-911`, `Flutter/lib/shared/utils/auth/logout_utils.dart:37-40`.
- **Defect**: The test verifies navigation around a fake teardown, not whether the real logout sequence remains safe when the initiating screen is disposed during an awaited operation.
- **Fix**: Use the production `AuthState.logout()` implementation and control only the external repository operation with a Completer-backed fake `AuthRepository`. Preserve the screen-disposal timing and assert the real teardown completes before navigation.
- **Acceptance**: The test blocks the real sign-out/revocation boundary, disposes the caller screen, releases the Completer, and verifies that the production logout sequence clears the session and still reaches Login without using the disposed context.

### 32.3 Trigger logout through the actual ProfileScreen controls (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `main_shell_partner_redirect_test.dart` selects Profile using `MainShellState.switchToTab(6)` and invokes `LogoutUtils.performLogout(profileContext)` directly (`:141-149`). The stale-redirect test also changes a fake auth boolean in a post-frame callback instead of performing logout (`:191-203`).
- **Sources**: Test-suite audit (F-03); current-code review.
- **Files**: `Flutter/test/main_shell_partner_redirect_test.dart:141-149,191-203`, `Flutter/lib/features/settings/screens/profile_screen.dart:99-100`, `Flutter/lib/shared/utils/auth/logout_utils.dart:9-40`, `Flutter/lib/features/home/screens/main_shell.dart:131-136`.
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
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: `POST /api/v1/media/upload-url` generates one presigned URL per request through `createPresignedUpload()`, while original media and thumbnails independently invoke the same workflow and R2 URL-generation logic.
- **Sources**: Current-code review; agreed batch upload architecture.
- **Files**: `Backend/features/media/media.routes.js`, `Backend/features/media/media.controller.js`, `Backend/features/media/mediaWorkflow.service.js`, `Backend/features/media/media.schemas.js`, `Backend/features/media/r2.service.js`, `Backend/all_imports.js`, `Backend/test/media.routes.test.js`, `Backend/test/signing-boundary.test.js`, `docs/backend/api-architecture/doc.md`, `docs/features/shared-drive/doc.md`.
- **Defect**: The API exposes only a single-file presigning operation, requiring multiple HTTP requests when an upload includes both original media and a thumbnail. Implementing a separate batch workflow without sharing the existing validation and URL-generation logic would duplicate the same backend behavior.
- **Fix**: Introduce one generic `POST /api/v1/media/upload-urls` endpoint accepting an `uploads` array, including arrays containing only one file. Each descriptor must contain a stable client-generated ID, media type, filename, MIME type and size. Support the existing `uploads` and `profile` storage folders through a validated shared folder setting. Implement one shared presigning workflow that validates each descriptor, checks `can_upload_large` when required, enforces existing MIME and size restrictions, and delegates actual URL generation to the existing `createUploadUrl()` implementation. Return results associated with their original descriptor IDs. Handle individual presigning failures independently so one failed thumbnail does not invalidate a successfully generated original URL. Preserve authentication, capability checks, rate limiting and HMAC signing. Keep `/upload-url` temporarily as a backward-compatible single-file wrapper around the shared implementation, without duplicating business logic, so older installed app versions continue working. Update the signing-boundary test and API documentation.
- **Acceptance**: The new endpoint generates presigned URLs for one or multiple files in a single request. Results can be matched reliably through descriptor IDs, including partial failures. Existing security, capability, MIME, size and folder restrictions remain enforced. The legacy endpoint continues working through the shared implementation, and backend tests cover single-file, multi-file, invalid descriptors, permission failures and partial presigning failures.

### 36.2 Migrate all media uploads to the generic batch endpoint (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Depends on 36.1. Confirmed in the current code: `MediaService.uploadMedia()` separately requests presigned URLs for original media and thumbnails, while profile pictures use the same single-file endpoint without generating thumbnails.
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
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: `MediaService` logs generic compression, R2 upload and metadata-registration messages without durations, file sizes or a shared upload identifier. Thumbnail failures have separate error messages but lack correlation data. The Drive notification is fire-and-forget, and `notifyPartnerOnce()` only logs failures.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/core/media/media_service.dart`, `Flutter/lib/core/media/compression_service.dart`, `Flutter/lib/features/drive/drive_repository.dart`, `Flutter/lib/core/network/base_repository.dart`, relevant Flutter upload and repository tests.
- **Defect**: Upload logs cannot reliably identify or correlate individual upload operations, distinguish the duration of each stage, or determine which stage failed. Notification execution is also not independently observable.
- **Fix**: Generate a unique `uploadId` for each Drive upload and propagate it through the complete upload and notification flow. Add distinct structured logs for compression, original media upload to R2, thumbnail generation/upload, metadata registration and partner notification. Include the `uploadId`, operation result, duration in milliseconds and relevant file size in bytes for each stage. Log both successful and failed operations, including best-effort thumbnail failures. Preserve the existing asynchronous notification behavior and ensure logging never exposes signed URLs, credentials or file contents.
- **Acceptance**: A single upload can be traced through every stage using the same `uploadId`. Logs report individual durations and relevant original, compressed and thumbnail file sizes. Failures identify the exact stage and retain the original error details. Notification success and failure are independently visible without blocking or failing an otherwise successful upload.

# Phase 37 — Unified media caching infrastructure

### 37.1 Introduce a unified MediaCacheService (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: media caching is split between `MediaCacheManager`, `DefaultCacheManager` and direct network-based media players. There is no single API for retrieving, caching and exporting media files.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/core/media/media_cache_manager.dart`, `Flutter/lib/core/media/media_service.dart`, new `Flutter/lib/core/media/media_cache_service.dart`.
- **Defect**: Media retrieval and caching are handled differently depending on the widget or media type, creating duplicated logic and preventing consistent local file reuse.
- **Fix**: Introduce one `MediaCacheService` as the application-wide entry point for protected media. Provide shared operations to retrieve a local file, check cache availability, invalidate an entry and clear the cache. Reuse the existing `MediaCacheManager` and protected signed-URL workflow instead of creating parallel download implementations. Use stable R2 storage keys and optional content versions as cache identifiers.
- **Acceptance**: All media types can be retrieved through one service returning local `File` instances. Widgets and repositories do not implement their own download or cache logic.

### 37.2 Unify image and thumbnail caching (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: `DriveGridItem` and `ProtectedNetworkImage` use the default cache manager, while `MediaCacheManager` is explicitly used by profile avatars.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/shared/widgets/protected_network_image.dart`, `Flutter/lib/shared/widgets/vp_avatars.dart`, `Flutter/lib/features/drive/widgets/drive_grid_item.dart`, `Flutter/lib/core/media/media_cache_manager.dart`.
- **Defect**: Protected images and thumbnails are not consistently stored and retrieved through the same cache.
- **Fix**: Route profile images, Drive originals and thumbnails through the unified media cache. Remove unnecessary use of `DefaultCacheManager` for protected media and preserve existing loading placeholders, error states and image versioning.
- **Acceptance**: All protected images and thumbnails use the same cache infrastructure and can be retrieved locally without additional network requests when already cached.

### 37.3 Deduplicate downloads and keep cache entries consistent (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — The application does not currently expose a shared mechanism guaranteeing that concurrent media consumers reuse the same download operation.
- **Sources**: Current-code review; agreed caching architecture.
- **Files**: `Flutter/lib/core/media/media_cache_service.dart`, `Flutter/lib/core/media/media_cache_manager.dart`, relevant media cache tests.
- **Defect**: Multiple consumers requesting the same uncached media could trigger unnecessary concurrent network operations. Cache entries also need consistent invalidation when media changes or is deleted.
- **Fix**: Guarantee one in-flight download per stable media cache key and let concurrent callers await the same result. Reuse `CacheManager`'s existing request deduplication where sufficient instead of implementing a second mechanism. Support version-aware cache invalidation and remove incomplete or failed downloads.
- **Acceptance**: Concurrent requests for the same media reuse one download. Updated or deleted media cannot leave stale cache entries accessible.

### 37.4 Centralize cache limits, eviction and cleanup (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: `MediaCacheManager` uses a 30-day stale period and a 300-object limit, while other media can reside in a separate default cache. Cache lifecycle must be extended consistently to all media types.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/core/media/media_cache_manager.dart`, `Flutter/lib/core/media/media_cache_service.dart`, `Flutter/lib/features/drive/drive_state.dart`, existing logout and app-data cleanup flows, relevant cache tests.
- **Defect**: Cache retention, storage limits and invalidation are not managed through one consistent policy for all media types.
- **Fix**: Define centralized cache retention and storage limits, using LRU eviction and removing expired entries without evicting files currently in use. Ensure deleted Drive items and dissolved partnerships invalidate their cached media. Clear the complete protected media cache during logout and app-data wipe.
- **Acceptance**: All media types follow the same configurable cache policy. Storage remains bounded, active files remain accessible during use, and logout, wipe, deletion and partnership dissolution correctly invalidate protected local media.

### 37.5 Cache video files before playback (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: `DriveItemScreen` initializes videos using `VideoPlayerController.networkUrl`, without first obtaining a persistent local cached file.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/drive/screens/drive_item_screen.dart`, `Flutter/lib/core/media/media_cache_service.dart`, relevant video playback tests.
- **Defect**: Video playback depends on network availability and does not guarantee that the complete original video is available locally for subsequent playback or export.
- **Fix**: Retrieve videos through `MediaCacheService` before playback and initialize `VideoPlayerController.file` with the returned local file. Reuse cached files on subsequent openings and preserve existing playback controls and lifecycle handling.
- **Acceptance**: Videos are downloaded and cached on first access, then played from local files on subsequent openings without additional network requests when the cache entry is valid.

### 37.6 Cache audio files before playback (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: `DriveItemScreen` initializes audio through `AudioPlayer.setSourceUrl`, without retrieving the complete file through a shared local cache.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/drive/screens/drive_item_screen.dart`, `Flutter/lib/core/media/media_cache_service.dart`, relevant audio playback tests.
- **Defect**: Audio playback depends on a remote source and does not guarantee local availability for subsequent playback or export.
- **Fix**: Retrieve audio files through `MediaCacheService` and configure `audioplayers` to use the cached local file. Preserve playback controls, seeking, completion handling and player disposal.
- **Acceptance**: Audio files are cached on first access and subsequent playback uses local files without additional network requests when the cache entry is valid.

### 37.7 Export cached media without downloading it again (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Depends on 37.1 and the media-specific cache integrations. The current Drive detail screen has no user-facing media export action.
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

S6 mood recent chips · S7 first drive tile highlight · S9 302 forwards `Authorization` to R2 · S11 cancellation cleanup race · S12 timeout double-response · S13 idempotency caches errors · S14 custom rate-limit window · S15 logger stdout before sanitization · S16 pre-relationship moods · S17 crafted `drive_items` key (closed by 17.2)· S19 hosted SQL test privileges · S20 `game_questions` FKs without `ON DELETE`