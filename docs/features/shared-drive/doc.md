# Shared Drive & Media Gallery Subsystem - JustUS

## Overview

This document provides a comprehensive reverse-engineered analysis of the **Shared Drive & Media Gallery Subsystem** in the JustUS application. It traces the full execution lifecycle of media uploads, client-side validation and compression, Cloudflare R2 presigned URL generation, S3 object storage transfers, backend database registration, real-time synchronization, disk caching, and media playback for images, videos, audio, and documents.

The Shared Drive serves as a private, shared cloud gallery ("Violet Archive") for linked couples, allowing them to store memories, react with emojis, toggle favorite items, and stream media securely.

---

## Architecture & Component Mapping

```
┌─────────────────────────────────────────────────────────────────────────┐
│                          FLUTTER FRONTEND LAYER                         │
│  DriveScreen • DriveItemScreen • FavoritesScreen • DriveGridItem        │
│  DriveUploadProgressBanner • DriveState • DriveRepository               │
│  MediaService • CompressionService • MediaCacheService                  │
└────────────────────┬───────────────────────────────▲────────────────────┘
                     │                               │
       REST API /    │                               │ Supabase Realtime
       Supabase SDK  │                               │ Postgres Changes
                     ▼                               │ (table: drive_items)
┌───────────────────────────────────────┐            │
│       NODE.JS / EXPRESS API LAYER     │            │
│  POST /api/v1/media/upload-urls       │            │
│  POST /api/v1/media/complete          │            │
│  GET /api/v1/media/file               │            │
│  (Validates capability, size & MIME,  │            │
│   generates AWS S3 presigned URLs,    │            │
│   registers DB metadata)              │            │
└────────────────────┬──────────────────┘            │
                     │ AWS S3 Protocol               │
                     ▼ (Presigned PUT)               │
┌───────────────────────────────────────┐            │
│         CLOUDFLARE R2 BUCKET          │            │
│  Direct S3 Object Storage             │            │
│  Keys: uploads/{partnershipId}/{uuid}-{name} │            │
└───────────────────────────────────────┘            │
                                                     │
┌────────────────────────────────────────────────────┴────────────────────┐
│                             SUPABASE LAYER                              │
│  Tables: public.drive_items, public.favorites, drive_item_reactions     │
│  View: v_drive_active_items (security_invoker = true)                      │
│  RPC: emoji_get_or_create                                               │
└─────────────────────────────────────────────────────────────────────────┘
```

### Component Roles

1. **Flutter Frontend**:
   - [drive_screen.dart](file:///f:/JustUS/Flutter/lib/features/drive/screens/drive_screen.dart): UI rendering for the three-level Drive Timeline (Days by default, Months and Photos through the controller), category filters over the loaded items (All, Photos, Videos, Audio, PDF, Likes), automatic scroll pagination for additional 30-item pages with a non-interactive bottom loading indicator and a discreet localized retry control when a page fails, progressive temporal-group completion, FAB upload trigger, pull-to-refresh, and upload progress banner. There is no selection mode and no header action.
   - [drive_item_screen.dart](file:///f:/JustUS/Flutter/lib/features/drive/screens/drive_item_screen.dart): Full-screen viewer supporting interactive zoom for images (`InteractiveViewer`), video playback from the cached local file (`VideoPlayerController.file`), audio playback from the cached local file (`AudioPlayer.setSourceDeviceFile`), PDF rendering from the cached local file (`pdfx` `PdfView` with page swipe and pinch zoom), the shared emoji picker for reactions, and favorite toggling.
   - [favorites_screen.dart](file:///f:/JustUS/Flutter/lib/features/drive/screens/favorites_screen.dart): Independently paged view of media items marked as favorite by the current user.
   - [drive_state.dart](file:///f:/JustUS/Flutter/lib/features/drive/state/drive_state.dart): UI-facing state facade for the gallery/favorites screens (messages, selection, upload flag, `realtimeRefreshRevision`); it delegates to [drive_sync_coordinator.dart](file:///f:/JustUS/Flutter/lib/features/drive/state/drive_sync_coordinator.dart) (30-item drive paging, incremental sync, cache + checkpoints, media eviction), [drive_favorites_coordinator.dart](file:///f:/JustUS/Flutter/lib/features/drive/state/drive_favorites_coordinator.dart) (independent favorites paging/cache/probe) and [drive_mutation_coordinator.dart](file:///f:/JustUS/Flutter/lib/features/drive/state/drive_mutation_coordinator.dart) (optimistic deletions/favorites, reactions, R2 upload triggers).
   - [drive_repository.dart](file:///f:/JustUS/Flutter/lib/features/drive/data/drive_repository.dart): Interacts with `v_drive_active_items` through explicit, deterministically ordered pages, plus `MediaService`.
   - [drive_timeline_projection.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/drive_timeline_projection.dart): Stateless presentation projection that turns the loaded `DriveItem` collection into reusable monthly (`yyyy-MM`) and daily (`yyyy-MM-dd`) temporal groups for the timeline UI; it never touches repositories, providers, storage or network services.
   - [drive_timeline_date_formatter.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/drive_timeline_date_formatter.dart): Stateless locale-aware formatter for the timeline's month and day headings; it only formats the local dates produced by the projection.
   - [drive_timeline_controller.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/drive_timeline_controller.dart): `ChangeNotifier` that owns the timeline navigation level (`months`, `days`, `photos`) and the one-level zoom transitions; it holds no temporal context or screen state.
   - [drive_timeline_context_manager.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/drive_timeline_context_manager.dart): Continuously captures and restores the visible temporal anchor (stable item ID plus viewport-relative offset) and Photos `selectedDayKey` across Timeline level changes, filters and synchronization updates, using monotonic revision counters (`collectionRevision`, `contextRevision`, `userScrollRevision`, `daySelectionRevision`) to discard stale restores; it stores no items, dates or scroll offsets.
   - [drive_timeline_pagination_listener.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/drive_timeline_pagination_listener.dart): Attaches to the Timeline's existing `ScrollController` and requests the next Drive page through `DriveState.loadMore()` when the remaining scroll extent falls below a configurable threshold; it inspects the pagination outcome, owns an explicit failed state that blocks automatic requests, and exposes a single explicit retry without owning items, offsets or repository access.
   - [drive_timeline_group_completion.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/drive_timeline_group_completion.dart): Read-only decision object that resolves the target period for the active Timeline level and compares it with the oldest globally loaded item to decide whether the visible temporal group is complete; it holds no items, offsets, repositories or caches and never requests pages itself.
   - [drive_timeline_pinch_detector.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/widgets/drive_timeline_pinch_detector.dart): Transparent raw-pointer pinch detector around the Timeline content. It recognizes two-or-more-pointer scale changes past a configurable threshold, requests a zoom-in or zoom-out at most once per gesture, resets on release/cancellation and leaves single-pointer scrolling untouched.
   - [drive_timeline_level_slider.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/widgets/drive_timeline_level_slider.dart): Compact always-visible zoom rail ordered Months, Days, Photos: a small pill with a minus icon, three dots and a plus icon, no visible text. It reads the selected position directly from `DriveTimelineController.level`, requests transitions through an `onLevelSelected` callback, exposes localized accessible labels and keeps no authoritative level state of its own.
   - [drive_timeline_thumbnail.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/widgets/drive_timeline_thumbnail.dart): Stateless timeline cell that renders an item's generated thumbnail through `ProtectedNetworkImage` (image/video) or a static type placeholder; it has no tap, favorite or navigation behavior.
   - [drive_timeline_months_view.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/widgets/drive_timeline_months_view.dart): Sliver-based monthly timeline that renders each projection group with a localized heading, divider and three-column thumbnail grid, forwarding cell taps to the caller.
   - [drive_timeline_days_view.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/widgets/drive_timeline_days_view.dart): Sliver-based daily timeline that renders each projection day group with a localized weekday heading, divider and the same three-column thumbnail grid, forwarding cell taps to the caller.
   - [drive_timeline_photos_view.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/widgets/drive_timeline_photos_view.dart): Sliver-based Photos level that renders the caller-supplied selected day with one localized heading and a two-column grid of larger thumbnails, forwarding cell taps to the caller.
   - [media_service.dart](file:///f:/JustUS/Flutter/lib/core/media/media_service.dart): Orchestrates MIME validation, pre-compression size checks, media compression, presigned URL acquisition, direct HTTP PUT to Cloudflare R2, thumbnail generation/upload for image and video items, and backend upload completion.
   - [compression_service.dart](file:///f:/JustUS/Flutter/lib/core/media/compression_service.dart): Performs image compression (~80% quality JPEG), video compression (MediumQuality), video first-frame extraction, and low-res thumbnail generation (~320 px JPEG).
   - [media_cache_manager.dart](file:///f:/JustUS/Flutter/lib/core/media/media_cache_manager.dart): Custom `CacheManager` intercepting R2 storage keys, acquiring fresh signed URLs from backend, and caching media files locally on disk for up to 30 days.

2. **Node.js / Express API**:
   - [r2.service.js](file:///f:/JustUS/Backend/features/media/r2.service.js): AWS S3 SDK (`@aws-sdk/client-s3`) integration for Cloudflare R2. Sanitizes filenames, validates MIME/size, and generates S3 presigned PUT upload and GET download URLs.
   - [mediaWorkflow.service.js](file:///f:/JustUS/Backend/features/media/mediaWorkflow.service.js): Enforces upload permissions (`can_upload_large` capability for files > 5 MB), verifies `filename` and `metadata.thumbnail` ownership (the caller's profile id is the path segment immediately before the file name), updates user profile pictures or upserts `public.drive_items` records on `name`.
   - [media.controller.js](file:///f:/JustUS/Backend/features/media/media.controller.js): Route handlers `presignUploadsController`, `completeUploadController`, and `redirectToSignedDownloadController`.

3. **Database Layer (Supabase / PostgreSQL)**:
   - `public.drive_items`: Main metadata table storing media items. Columns: `id`, `partnership_id`, `name` (R2 storage key), `original_name`, `type`, `mime_type`, `size`, `metadata` (JSONB), `created_at` (`timestamptz` NOT NULL, default `now()`), `updated_at`, `deleted_at` (nullable `timestamptz`, no default). `deleted_at` is the persistence hook for soft deletion: active rows keep it `NULL`, and the existing `set_public_drive_items_updated_at` trigger advances `updated_at` whenever a row is soft-deleted or restored. Do not add `filename` / `user_id` / `partner_id` columns: `name` and `partnership_id` already back `v_drive_active_items` and the Flutter model, so duplicating them would need a data migration. The table is **read-only for clients** (`drive_items_related_select` is the only policy, and `authenticated` holds only `SELECT`); every insert/update/delete goes through the signed backend routes with `service_role`, so a direct client write cannot bypass the media workflow or its soft-delete contract.
   - `public.favorites`: Stores user favorites (`user_id`, `item_id`).
   - `public.drive_item_reactions`: Stores emoji reactions (`id`, `item_id`, `user_id`, `emoji_id`). The `touch_public_drive_items_from_reaction` trigger bumps the parent `drive_items.updated_at` on every insert, update or delete, so reaction changes move the incremental sync cursor. `touch_drive_item_from_reaction()` is `SECURITY DEFINER` because clients no longer hold `UPDATE` on `drive_items`.
   - `v_drive_active_items`: Security invoker database view returning active (`deleted_at IS NULL`) drive items for the calling user's partnership, joined with user favorites (`is_favorite` boolean) and aggregated emoji reactions (`reactions` JSONB array). This is the gallery/favorites interface.
   - `v_drive_deleted_items`: Security invoker database view returning only soft-deleted tombstones (`deleted_at IS NOT NULL`) for the calling user's partnership, exposing `id`, `partnership_id`, `name`, `metadata`, `updated_at` and `deleted_at` for tombstone reconciliation and media-cache invalidation. It performs no favorite or reaction aggregation.

### Flutter Feature Layout

The Drive feature is grouped by responsibility under `Flutter/lib/features/drive/`:

- `data/`: persistence boundary: `drive_models.dart` (`DriveItem`, tombstones, probe) and `drive_repository.dart` (Supabase pages, mutations, upload/download URLs).
- `state/`: UI-facing `drive_state.dart` plus its collaborators: `drive_sync_coordinator.dart` (drive paging, cache, sync, tombstones), `drive_favorites_coordinator.dart` (favorites paging/cache) and `drive_mutation_coordinator.dart` (upload, delete, reaction and favorite writes).
- `timeline/`: Timeline presentation logic: projection, date formatter, level controller, context/anchor manager, group completion and pagination listener.
- `timeline/widgets/`: Timeline-only slivers and controls: months/days/photos views, thumbnail, pinch detector and level slider.
- `screens/`: full-screen routes (`drive_screen.dart`, `drive_item_screen.dart`, `favorites_screen.dart`).
- `widgets/`: shared Drive widgets (`drive_grid_item.dart` for favorites and `drive_upload_progress_banner.dart` for the Drive screen).

All files are consumed through the generated `package:justus/all_imports.dart` barrel; `flutter analyze`, import-hygiene tests and the `drive*` test suite verify the layout.

---

## Complete Upload Pipeline Trace

### Sequence Diagram

```
User App (Flutter)            Node.js Backend             Cloudflare R2          Supabase DB          Partner App
      │                             │                          │                      │                    │
      │ ── 1. Select File ─────────>│                          │                      │                    │
      │    (MediaPickerService)     │                          │                      │                    │
      │                             │                          │                      │                    │
      │ ── 2. MIME & Size Check ───>│                          │                      │                    │
      │    (MIME check + 15MB limit)│                          │                      │                    │
      │                             │                          │                      │                    │
      │ ── 3. Compression ─────────>│                          │                      │                    │
      │    (JPEG / Video Compress)  │                          │                      │                    │
      │                             │                          │                      │                    │
      │ ── 4. POST /upload-urls ───>│                          │                      │                    │
      │                             │ ── Generate PutObject ──>│                      │                    │
      │                             │    (Presigned URL 300s)  │                      │                    │
      │ <─ Returns Presigned URL ───│                          │                      │                    │
      │                             │                          │                      │                    │
      │ ── 5. HTTP PUT Media Bytes ───────────────────────────>│                      │                    │
      │                                (Direct R2 Upload)      │                      │                    │
      │ <─ HTTP 200 OK ────────────────────────────────────────│                      │                    │
      │                             │                          │                      │                    │
      │ ── 5b. PUT Thumbnail JPEG (image/video) ─────────────────>│                      │                    │
      │    (presigned in the same batch, best-effort)          │                      │                    │
      │ ── 6. POST /complete ─────────>                        │                      │                    │
      │                             │ ── Upsert drive_items (name) ───────────────────>│                    │
      │ <─ Returns DB DriveItem ────│                          │                      │                    │
      │                             │                          │                      │                    │
      │ ── 7. Push & Realtime ────────────────────────────────────────────────────────────────────────────>│
      │    (backend notification_outbox + Supabase Realtime row broadcast)                               │ ── Refresh Drive
```

### Detailed Component Steps

1. **File Selection & Picker Bottom Sheet**
   - File: [media_picker_service.dart:27-126](file:///f:/JustUS/Flutter/lib/shared/utils/ui/media_picker_service.dart#L27-L126)
   - User taps the FAB (`+` icon) on `DriveScreen`.
   - `MediaPickerService.showPickerSheet(context)` opens a modal bottom sheet offering "Take Photo" (`ImageSource.camera`), "From Gallery" (`ImageSource.gallery`), "Video" (`ImagePicker.pickVideo` with `ImageSource.gallery`), "Audio" (`FileType.audio`), and "Document (PDF)" (`FileType.custom` with `['pdf']` extensions). The same sheet is used by the profile avatar with `imagesOnly: true`, which hides the video, audio and PDF tiles.
   - Uses `image_picker` for camera/gallery/video; `file_picker` for audio/PDF; returns an `XFile` whose MIME type is resolved from the file extension through `MediaService.inferMimeFromPath` when the platform does not provide one. Unsupported extensions come back with no MIME type, and `DriveScreen` rejects them with the `drive_unsupportedFile` message instead of treating them as images.
   - When the picked file is an image, `DriveScreen._pickFile` pushes the shared `PhotoCropScreen` (`avatarGuide: false`) before uploading: the preview keeps the photo's own aspect ratio (square or rectangular), supports free pinch-zoom and drag, and confirm writes a PNG whose longest side is 2048 px. The temp crop is uploaded instead of the picked file and deleted afterwards; cancelling starts no upload. Non-image picks (video/audio/PDF) skip the editor.

2. **Client Validation & Compression Order**
   - File: [media_service.dart:33-67](file:///f:/JustUS/Flutter/lib/core/media/media_service.dart#L33-L67) & [compression_service.dart:9-93](file:///f:/JustUS/Flutter/lib/core/media/compression_service.dart#L9-L93)
   - **Step A: MIME Inferencing & Validation**: `MediaService.inferMimeFromPath()` resolves the MIME type from the extension (the same map the picker uses); `_inferMime()` falls back to `application/octet-stream` for the generic file type. The **source** MIME is validated against `_allowedMimes`; if invalid, it throws `Invalid MIME type`. The MIME sent to the backend is re-derived from the compressed file in Step D.
   - **Step B: Size Guard BEFORE Compression (Fast-Fail)**: Checks `CompressionService.isWithinSizeLimit(file)`. If the original uncompressed file exceeds 15 MB (`15 * 1024 * 1024` bytes), it throws `Exception('File exceeds 15 MB limit before compression')` immediately.
   - **Step C: Compression Execution**:
     - `MediaType.image`: Compressed via `FlutterImageCompress.compressAndGetFile(quality: 80)` to ~80% quality JPEG. If the generated file is equal in size to or larger than the original, `compressImage` deletes the generated temp file and returns the original unchanged instead.
     - `MediaType.video`: Compressed via `LightCompressor.compressVideo(videoQuality: VideoQuality.medium)`.
     - `MediaType.audio` / `MediaType.file`: No compression applied (returns original file).
   - **Step D: Final Size & Effective Upload Identity**: `finalSize = await compressed.length()`. `MediaService.effectiveUpload()` derives the upload filename's extension and the `Content-Type` from the actually uploaded file (the compressed one when compression succeeds, the original otherwise), so a `.mov` compressed to `.mp4` uploads as `.mp4` / `video/mp4` and a `.png` compressed to `.jpg` uploads as `.jpg` / `image/jpeg`. The original name is kept in `originalName` metadata.
   - Generated compression artifacts (compressed image/video, extracted video frame, thumbnail) are deleted in `finally` blocks when the upload finishes, success or failure; the original picked file is never deleted.

3. **Backend Batch Presigned Upload URL Request**
   - File: [media_service.dart:75-86](file:///f:/JustUS/Flutter/lib/core/media/media_service.dart#L75-L86) & [r2.service.js:76-96](file:///f:/JustUS/Backend/features/media/r2.service.js#L76-L96)
   - Flutter calls `ApiService.createMediaUploadUrls()` sending one `POST /api/v1/media/upload-urls` with one descriptor per file: `original` plus, for Drive image/video items, `thumbnail` (both carry a stable client ID, type, filename, MIME type and size); profile uploads send a single `original` descriptor with `folder: "profile"`. The client rejects a non-image profile source (unsupported image MIME) and a non-image media type in the profile folder with `API-VALIDATION-001` before calling the endpoint.
   - Backend `presignUploadsController` -> `createPresignedUploads()`:
     - Resolves the caller's accepted partnership once for Drive uploads via `getPartnershipId(userId, { acceptedOnly: true })` (rejecting unpaired or cancelled callers with `API-VALIDATION-007`); profile uploads need none.
     - Checks user capability `can_upload_large` per descriptor if `size > 5 MB` (`largeUploadThresholdBytes`), and validates the folder/type matrix, the per-type MIME include-list, the canonical extension → MIME pair and the `maxUploadBytes` (15 MB) limit in `r2.service.js` before signing anything. `profile` accepts only `image`; `uploads` accepts `image`, `video`, `audio` and `file`; `file` accepts only `application/pdf`; a descriptor whose `mimeType` disagrees with its filename extension, or whose extension is not in the canonical map, is rejected.
     - Sanitizes each uploaded filename into a safe base name; its extension comes from the effective upload name (the compressed container), while the `Content-Type` comes from the matching effective MIME.
     - For Drive uploads (`folder` omitted or `"uploads"`), builds `uploads/{partnershipId}/{timestamp}-{uuid}-{basename}{extension}`, ignoring any partnership ID sent by the client.
     - For profile uploads (`folder: "profile"`), builds `profile/{userId}/{timestamp}-{uuid}-{basename}{extension}` without requiring a partnership. Profile descriptors are restricted to `type: "image"` with a supported image MIME type (`image/jpeg`, `image/png`, `image/webp`, `image/gif`); the presigning schema rejects other types or MIME types with `API-VALIDATION-001`, and both `createUploadUrl()` (via `validateUpload()`) and `completeProfileUpload()` re-check independently. The folder is allowlisted to those two roots; `buildObjectKey` maps anything else to `uploads/`.
     - Delegates each descriptor to `createUploadUrl()`, which uses `@aws-sdk/s3-request-presigner` `getSignedUrl` with `PutObjectCommand` to generate an S3 presigned PUT URL valid for **300 seconds (5 minutes)** (`mediaUploadUrlExpiresSeconds`).
     - Returns one result per descriptor matched by `id`; a failed descriptor (for example a thumbnail without the large-upload capability) does not invalidate the others.

4. **Direct R2 S3 HTTP PUT Upload**
   - File: [media_service.dart:91-101](file:///f:/JustUS/Flutter/lib/core/media/media_service.dart#L91-L101)
   - Flutter executes direct binary upload: `_http.put(Uri.parse(uploadUrl), body: await compressed.readAsBytes(), headers: {'Content-Type': upload.mimeType})` — the header always matches the uploaded bytes.
   - Bypasses Node.js backend server memory for heavy file transfers.
   - Verifies response `statusCode == 200`.

4b. **Thumbnail Generation & Upload (image and video drive items, best-effort)**
   - File: [compression_service.dart:26-70](file:///f:/JustUS/Flutter/lib/core/media/compression_service.dart#L26-L70) & [media_service.dart:107-116](file:///f:/JustUS/Flutter/lib/core/media/media_service.dart#L107-L116)
   - For image and video drive uploads (`skipRegistration == false`), `CompressionService.createThumbnail` produces a small (≤320 px, ~70% quality) JPEG. Videos first extract their first frame with `LightCompressor.getVideoThumbnail` (`CompressionService.createVideoThumbnail`), then run the same image thumbnail pipeline.
   - The thumbnail is a descriptor in the same `/media/upload-urls` request, so its presigned URL arrives with the original's (`thumb.jpg`); the thumb is PUT to R2 under the same `uploads/{partnershipId}/...` prefix.
   - Any thumbnail generation, presign or PUT failure is logged and results in **no thumbnail** (never fails the main upload). An unreadable or zero-byte generated thumbnail is discarded before the batch request, so it cannot make the server reject the whole request and take the original with it.
   - The generated thumbnail (and, for videos, the extracted frame) is deleted after the PUT attempt.
   - The thumbnail storage key is passed in `metadata.thumbnail` to `/complete-upload` and stored in `drive_items.metadata` (JSONB) — no new column.

5. **Backend Database Registration**
   - File: [media_service.dart:118-132](file:///f:/JustUS/Flutter/lib/core/media/media_service.dart#L118-L132) & [mediaWorkflow.service.js](file:///f:/JustUS/Backend/features/media/mediaWorkflow.service.js)
   - Flutter sends `POST /api/v1/media/complete` containing `{ kind, type, filename, originalName, mimeType, size, metadata }`, where `mimeType` is the effective (post-compression) type and `originalName` keeps the user's original filename.
   - Backend `registerCompletedUpload()`:
     - Validates exact 3-segment key format (`parseStorageKey()`) and ownership (`assertCompletionKeys()`): `kind === 'profile'` requires `profile/{user.profileId}/...`, while `kind === 'drive'` requires `uploads/{partnershipId}/...` for both `filename` and `metadata.thumbnail`, matching the server-resolved partnership (`getPartnershipId(user.profileId)`), rejecting mismatches with `AUTH-FAIL-004`.
     - **Profile Picture Flow** (`kind === 'profile'`): Updates `user_profiles.profile_pic_url = filename` for `user_id = user.profileId` and never enqueues a Drive notification.
     - **Drive Item Flow** (`kind === 'drive'`): Resolves the caller's partnership via `getPartnershipId()` (accepted first, then the latest `cancelled` partnership) and calls the `media_complete_drive_upload` SQL RPC, which atomically upserts `drive_items` (`ON CONFLICT (name)`) and (when `partnerships.status = 'accepted'`) enqueues a single `driveItemAdded` job through the shared `notification_outbox_enqueue` RPC with `idempotency_key = 'drive_item_added:' || item.id` and `partnerName` resolved from `user_profiles.display_name`. The optional client `uploadId` is forwarded into the outbox `payload` (never stored in `drive_items.metadata`), so the worker logs delivery against the same upload. When a new outbox job is inserted, `triggerNotificationWorker()` wakes the background worker without waiting for FCM, and `/media/complete` returns `{ success: true, item, notification_enqueued }`. A retried completion updates the existing row and returns the same item without duplicating either the row or the notification job.

5b. **Upload Telemetry**
   - File: [media_service.dart](file:///f:/JustUS/Flutter/lib/core/media/media_service.dart)
   - Each `uploadMedia()` call generates a client-side `uploadId` and logs one structured line per stage: `compression`, `thumbnail_generation`, `presign`, `original_upload`, `thumbnail_upload`, `metadata` and `notification`.
   - Every line carries `uploadId`, `stage`, `result` (`success` / `failure` / `skipped`) and `durationMs`; size fields (`originalBytes`, `compressedBytes`, `sizeBytes`, `thumbnailBytes`) and item IDs are added where relevant. Failures also log the same `uploadId`, the failing stage, the total duration and the original error.
   - The same `uploadId` is sent as a top-level `uploadId` on `POST /media/complete`. The backend logs `media.drive_complete` with `upload_id`, item/partnership IDs, `notification_enqueued`, the outbox job id and the completion duration; the outbox logs `notification.outbox_enqueued` / `outbox_sent` / `outbox_retry_scheduled` / `outbox_exhausted` with `upload_id`, and `notification.delivery_summary` carries it to the FCM delivery line. A single upload is therefore traceable from Flutter through notification delivery.
   - Best-effort thumbnail failures are logged without failing the upload; the `notification` line reports the backend-owned `notification_enqueued` flag. Signed URLs, credentials and file contents are never logged.

6. **Realtime Sync & Partner Notification**
   - File: [drive_realtime_handler.dart](file:///f:/JustUS/Flutter/lib/core/realtime/handlers/drive_realtime_handler.dart), [drive_tombstone_batch.dart](file:///f:/JustUS/Flutter/lib/core/realtime/drive_tombstone_batch.dart) & [drive_repository.dart:73-78](file:///f:/JustUS/Flutter/lib/features/drive/data/drive_repository.dart#L73-L78)
   - The `driveItemAdded` push is backend-owned: `/media/complete` enqueues it in `public.notification_outbox` (step 5); Flutter sends no client-side notification after an upload.
   - Supabase Realtime emits an `INSERT` event on `public.drive_items` (an `UPDATE` event on a retried completion). `DriveRealtimeHandler` classifies the burst: inserts, active updates and reactions set a refresh flag, while a soft-delete `UPDATE` (`deleted_at` non-null) or a permanent `DELETE` becomes a tombstone.
   - After the existing 150 ms trailing edge, tombstones are deduplicated by id and applied through `DriveState.applyTombstones` (the 41.7 reconciliation path). Only when the same burst also carried an active item or reaction change does `DriveState.refreshFromRealtime()` → `DriveSyncCoordinator.syncIfChanged()` run: it invalidates the memoized probe, skips every read when the server reports no change, and otherwise runs the shared incremental active/tombstone sync. A tombstone-only burst performs no sync and no full first-page refetch.

7. **Gallery UI Update**
   - File: [drive_mutation_coordinator.dart](file:///f:/JustUS/Flutter/lib/features/drive/state/drive_mutation_coordinator.dart)
   - `DriveState.addFileItemR2` delegates to `DriveMutationCoordinator.upload`, which prepends the newly created `DriveItem` to the loaded gallery page, persists the page to `StorageService.saveDriveItems()`, invalidates the change probe and lets the facade notify UI listeners. Loaded favorites are reconciled by the next sync/refresh.

---

## Item Deletion Flow

- Files: [drive_repository.dart:88-113](file:///f:/JustUS/Flutter/lib/features/drive/data/drive_repository.dart#L88-L113), [drive_mutation_coordinator.dart](file:///f:/JustUS/Flutter/lib/features/drive/state/drive_mutation_coordinator.dart), [media.controller.js](file:///f:/JustUS/Backend/features/media/media.controller.js).
```
DriveScreen context menu → DriveState.deleteItem(id) (optimistic removal + cache rewrite)
  → DriveRepository.deleteDriveItem(id) → ApiService.deleteMediaItem(id)
  → POST /api/v1/media/delete { id } (HMAC-signed, capability can_media_upload)
  → Backend deleteMediaController:
      - Reads drive_items(id, partnership_id, deleted_at) via adminSupabase
      - Idempotent: missing or already soft-deleted row → 200 no-op (stale retries never resurrect the item)
      - Rejects 403 unless the caller is a member of the item's accepted partnership (AUTH-FAIL-004)
      - Soft-deletes with an UPDATE that sets deleted_at and re-asserts both id and
        partnership_id, plus `deleted_at IS NULL` so an existing timestamp is never overwritten
      - Keeps the R2 object and thumbnail in place: favorites and reactions survive (no
        foreign-key cascade) and the media is not deleted, so a soft-deleted item can be
        reconciled and recovered
  → Success → the facade sets `message` to `drive_deleted` and returns `true`, so `DriveItemScreen` drains it with `showPendingMessage()` and only then pops the confirm dialog and itself; failure → `false`, `DriveMutationCoordinator.delete` restores both list snapshots, and the screen stays open with the error toast (drive_mutation_coordinator.dart)
```
- The detail screen's item is derived from the grid list by the selected id; if the row disappears while the screen is open (for example a partner delete arriving through the realtime refresh), the body renders the deleted state instead of a spinner.
- Obsolete direct SQL deletion (`sbClient.from('drive_items').delete()`) was replaced by this backend endpoint so every client deletion goes through the signed route, partnership validation and the `deleted_at` soft-delete contract instead of a physical row delete.
- The client treats a `DB-NOT_FOUND-001` response (`drive_repository.dart` `_isAlreadyDeleted`) as success, so a lost-response retry does not restore an already-deleted item locally.
- `media-complete` also completes a file whose signed URL was issued while the pair was `accepted`: if the partnership is now `cancelled` it resolves the cancelled partnership's id via `getPartnershipId()` and upserts the row against it (cascade-deleted if the partner accepts, kept if they decline). `createUploadUrl` stays accepted-only, so no new upload can start while cancelled; once the row is gone the completion fails and the object is reclaimed by the orphan sweep.
- The same R2 deletion primitive (`deleteObjectsByPrefix`) is reused by the account wipe to purge `uploads/{partnershipId}/` (when paired with an accepted partnership) plus `profile/{userId}/` and `profile/{partnerId}/`, and by the partnership cancellation acceptance endpoint, which sweeps `uploads/{partnershipId}/` for the dissolved partnership — never `profile/{uid}/`. Failures are logged and the orphan sweep catches leftovers; the database delete is not rolled back.
- Tombstones are permanent after the recovery period: `retentionJob.sweepExpiredDriveTombstones` (daily, plus once on startup) selects `drive_items` rows whose `deleted_at` is older than 90 days, deletes the original and `metadata.thumbnail` objects through `deleteObjects`, and only then physically deletes the row re-asserting its `id` and `deleted_at`. R2 is skipped entirely when it is not configured; a missing/invalid key, a partial or rejected R2 delete, or a failed row delete keeps the row and logs `retention.drive_tombstones.failed` so the next run retries, and one failed item never blocks the rest. `sweepStaleOrphanObjects` stays unchanged and keeps treating a tombstone row as a reference until that row is purged.

---

## Media Type Specifications & Format Handling

| Media Type | Supported MIME Types | Client Compression | Gallery Rendering | Full-Screen Viewer Widget |
|---|---|---|---|---|
| **Image** | `image/jpeg`, `image/png`, `image/webp`, `image/gif` | `FlutterImageCompress` (~80% quality JPEG) | `CachedNetworkImage` via `MediaCacheService().manager` | `InteractiveViewer` + `ProtectedNetworkImage` |
| **Video** | `video/mp4`, `video/quicktime`, `video/x-msvideo` | `LightCompressor` (`MediumQuality`) | First-frame thumbnail (`metadata.thumbnail`) via `CachedNetworkImage` with Play Icon overlay; type placeholder if missing | `VideoPlayerController.file` on the local file from `MediaCacheService().getFile` |
| **Audio** | `audio/mpeg`, `audio/mp4`, `audio/aac`, `audio/flac`, `audio/ogg`, `audio/wav` | None (Original file) | Static `Icons.audiotrack` (payload only in the viewer) | `AudioPlayer` on the local file from `MediaCacheService().getFile` (`setSourceDeviceFile`) |
| **PDF / File**| `application/pdf`, `application/octet-stream` | None (Original file) | Static `Icons.picture_as_pdf` (payload only in the viewer) | `pdfx` `PdfView` on the local file from `MediaCacheService().getFile`: swipe pages, pinch zoom, loading / invalid-document / download-error states |

---

## Validation & Compression Order Analysis

### Exact Sequence of Execution

```
[1] MIME Validation  ──>  [2] Size Guard (<=15MB)  ──>  [3] Compression  ──>  [4] Thumbnail (image/video)  ──>  [5] Presign + PUT main  ──>  [6] PUT thumbnail  ──>  [7] Complete
```

1. **MIME Validation**: Executed first in `MediaService.uploadMedia()` ([media_service.dart:44-49](file:///f:/JustUS/Flutter/lib/core/media/media_service.dart#L44-L49)). Resolves the MIME type from the extension through `inferMimeFromPath()` and checks it against the allowed MIME map.
2. **Size Guard**: Executed second in `MediaService.uploadMedia()` ([media_service.dart:54-57](file:///f:/JustUS/Flutter/lib/core/media/media_service.dart#L54-L57)). Calls `CompressionService.isWithinSizeLimit(file)`.
3. **Compression**: Executed third in `MediaService.uploadMedia()` ([media_service.dart:62-67](file:///f:/JustUS/Flutter/lib/core/media/media_service.dart#L62-L67)). Compresses images/videos.
4. **Thumbnail**: For image and video drive items, `CompressionService.createThumbnail` produces a ≤320 px JPEG ([compression_service.dart:26-58](file:///f:/JustUS/Flutter/lib/core/media/compression_service.dart#L26-L58)); videos extract their first frame first with `LightCompressor.getVideoThumbnail`.
5. **Upload**: Presign + PUT of the compressed main file ([media_service.dart:75-105](file:///f:/JustUS/Flutter/lib/core/media/media_service.dart#L75-L105)).
6. **Thumbnail Upload**: Presigned together with the original in the batch request, then PUT (best-effort, image and video items).
7. **Complete**: `POST /media/complete-upload` registers the `drive_items` row (metadata includes `thumbnail` when present).

### 15 MB Size Limit (intended behavior)

The 15 MB limit (`15 * 1024 * 1024` bytes) is a deliberate hard cap on **source files**, evaluated **BEFORE compression** as a fast-fail guard on the client ([media_service.dart:54](file:///f:/JustUS/Flutter/lib/core/media/media_service.dart#L54)). This is intended behavior, not a defect (todo 5.4):

- **Client Guard**: `CompressionService.isWithinSizeLimit(file)` rejects any original file larger than 15 MB immediately, before any compression work is started. Files at or under the cap are then compressed (~80% quality JPEG / medium H.264) so the payload that actually reaches R2 is typically far smaller.
- **Backend Check**: The backend additionally validates the size sent at presign against `env.maxUploadBytes` (15 MB) in `r2.service.js`. That size is the **post-compression** `finalSize`, so the R2 upload itself never exceeds the cap.

---

## Cloudflare R2, Presigned URLs & Caching

### Presigned URL Specifications

- **Upload URL Lifetime**: **300 seconds (5 minutes)** (`MEDIA_UPLOAD_URL_EXPIRES_SECONDS` in [env.js:38](file:///f:/JustUS/Backend/config/env.js#L38)).
- **Download URL Lifetime**: **300 seconds (5 minutes)** (`MEDIA_DOWNLOAD_URL_EXPIRES_SECONDS` in [env.js:39](file:///f:/JustUS/Backend/config/env.js#L39)).
- **Signed Download Route**: `GET /api/v1/media/file?filename=...`
  - Requires `Authorization: Bearer <token>` **and** `X-Device-Fingerprint`: the auth middleware hashes the header and compares it with `session_bindings.device_fingerprint_hash`, rejecting a missing or mismatched value with `AUTH_FAIL_006` (401) once the session is bound. The Flutter client sends both headers on the request to this JustUS endpoint via `ApiService.authHeaders`; the `302` to R2 is followed without them (see `_R2FileService` below).
  - Validates caller authentication.
  - Only accepts exact 3-segment keys rooted at `uploads/{partnershipId}/` or `profile/{userId}/` (positive integer ID, no nested paths); a key outside those formats is rejected with `AUTH-FAIL-004` before any DB lookup or signing.
  - For `uploads/` keys, resolves `drive_items` by `name = filename` **or** `metadata->>thumbnail = filename` (never `user_profiles`), confirms `drive_items.partnership_id` matches the key's partnership ID, and verifies the caller is a member of that accepted partnership (`isPartnershipMember()`).
  - For `profile/` keys, resolves `user_profiles.profile_pic_url = filename` (never `drive_items`), confirms `user_profiles.user_id` matches the key's user ID, and allows only the profile owner or their accepted partner.
  - Generates S3 `GetObjectCommand` presigned URL and returns an HTTP `302 Redirect` to Cloudflare R2.

### Disk Caching Architecture (`MediaCacheService` / `MediaCacheManager`)

- Files: [media_cache_service.dart](file:///f:/JustUS/Flutter/lib/core/media/media_cache_service.dart), [media_cache_manager.dart:1-22](file:///f:/JustUS/Flutter/lib/core/media/media_cache_manager.dart#L1-L22)
- `MediaCacheService` is the application-wide entry point: `getFile` returns a local `File` (downloading on a miss), `getCachedFile` checks the cache without downloading, `acquire`/`release` pin an entry while a consumer needs it, `invalidate` drops one entry and `clear` empties the stores. Cache keys are stable R2 keys with an optional `#v=<version>` suffix for updated content; `cacheKeyFor()` normalizes bare keys and resolved media URLs to that key, so widgets and `getFile()` share one entry and one in-flight download (deduplicated by `flutter_cache_manager`). `invalidate()` bumps a per-key generation, so a download already in flight when the entry is removed cannot repopulate it: the late result is discarded and fetched again. Invalidation of a pinned entry is deferred until its last `release`. `clear()` bumps a separate global generation instead: a `getFile()` download running during a logout, wipe or partnership-change clear deletes its late write and fails without re-fetching, so the previous account's media cannot reappear.
- The drive coordinators keep the cache aligned with the item list: a successful delete drops that item's original and thumbnail (`DriveMutationCoordinator.delete`), and a partner-side delete invalidates them when its tombstone is reconciled (`DriveSyncCoordinator._reconcileTombstones`, from `v_drive_deleted_items` or a realtime batch). The original/thumbnail keys come from the loaded `DriveItem` when present, otherwise from the tombstone's `name`/`metadata.thumbnail`. A sync without a checkpoint reloads only page one and does not page through the rest of the drive to infer deletions, so media merely outside the visible page is left to the cache's 30-day/LRU cleanup. The 90-day offline-recovery path also invalidates the original and thumbnail of every cached item absent from the authoritative active-ID set.
- Full-screen playback also goes through the cache: video uses `MediaCacheService().getFile(item.content)` and plays the returned local file with `VideoPlayerController.file`, so the first open downloads the complete original once and later opens reuse it without a network request. Audio follows the same path: `MediaCacheService().getFile(item.content)` feeds `AudioPlayer.setSourceDeviceFile`, so playback and seeking use the cached file. PDFs also follow it: `MediaCacheService().getFile(item.content)` feeds `PdfDocument.openFile` and the `pdfx` viewer renders that local file, closing the document and disposing its controller on exit. All three hold an `acquire` pin until the detail screen is disposed, so cleanup cannot delete the file mid-view.
- Export (`MediaExportService`, [media_export_service.dart](file:///f:/JustUS/Flutter/lib/core/media/media_export_service.dart)) reuses the same entry point: it reads the local file from `MediaCacheService().getFile`, so a cached item is saved with no network request and a miss downloads once, then hands the bytes to `FilePicker.saveFile` (the native save dialog). The entry stays pinned for the duration of the export. The saved copy uses the item's `original_name` as the base name but takes its extension from the stored object (`DriveItem.fileName`), because compression can change the container (`.mov` -> `.mp4`, `.png` -> `.jpg`); the MIME type is inferred from that same name, so filename, MIME type and contents agree. The app bar exposes it for every type — photo, video, audio and PDF — through the "Save to device" action; a cancelled dialog saves nothing, and success/failure is reported as a localized snackbar.
- Under it, Flutter uses a custom `CacheManager` (`MediaCacheManager`) for gallery grid images:
  - **Stale Period**: **30 days**, the named `MediaCacheManager.stalePeriod` constant — the one policy for all protected media.
  - **Max Cache Objects**: 300 items (`MediaCacheManager.maxObjects`); `flutter_cache_manager` evicts the least-recently-used files above the limit. Its cleanup does not know about open files, so entries pinned through `MediaCacheService.acquire()`/`release()` are filtered out of the over-capacity and stale lists. `ProtectedNetworkImage` pins its entry while mounted.
  - **Custom File Service (`_R2FileService`)**:
    - Intercepts image URLs in `CachedNetworkImage` (passed `MediaCacheService().manager`).
    - If URL starts with an R2 storage key pattern (`uploads/`, `profile/`), it exchanges the key for a fresh protected URL by calling `MediaService.getDownloadUrl(url)`.
    - The request to `GET /api/v1/media/file` carries `ApiService.authHeaders` (`Authorization` + `X-Device-Fingerprint`), including when the widget itself supplied no headers.
    - Automatic redirects are disabled and the backend's `302` is followed explicitly with a second request to the signed R2 URL. That second request carries **no** JustUS auth headers, so the Bearer token and device fingerprint never reach Cloudflare R2; Dart would otherwise forward custom headers such as `X-Device-Fingerprint` across the redirect (only `Authorization` is stripped automatically). A directly signed URL passed in is likewise fetched without auth headers.
    - Streams and caches the binary image file locally on device disk under cache key `justus_media_cache`.
    - Subsequent gallery renders load the image directly from local disk cache without contacting backend or Cloudflare R2, bypassing signed URL expiration issues for cached items.

---

## Incremental Synchronization & Checkpoint Strategy

### Revalidation Probe

- RPC: `public.drive_change_probe()` ([drive_change_probe.sql](file:///f:/JustUS/supabase/schemas/public/functions/drive_change_probe.sql)) — `STABLE SECURITY INVOKER`, returns a single row `{max_updated_at, item_count}`.
- It reads `drive_items` directly (not the gallery view), so the revalidation does not materialize the view (joins over `favorites` and the `drive_item_reactions` aggregate) only to learn two scalars. The partnership filter and RLS are the same as the view's.
- Grants: `authenticated`, `postgres`, `service_role`; `PUBLIC` is revoked, so the function is not callable by `anon`.
- Why both signals: `updated_at >= checkpoint` sees inserts, updates and soft deletes, so `max_updated_at` includes tombstone timestamps; `item_count` counts only `deleted_at IS NULL` rows, matching the gallery, so a soft delete lowers it and an already-tombstoned row never inflates the has-more calculation.
- `favorites_change_probe()` aggregates only favorites whose `drive_items.deleted_at IS NULL`: both `max(favorites.created_at)` and `item_count` filter on the active item, so a favorite on a tombstone contributes neither a phantom timestamp nor a count, matching the active favorites list.
- Reaction changes are real item changes: `touch_public_drive_items_from_reaction` updates the parent `drive_items` row on every reaction insert, emoji change and delete, so the existing `set_public_drive_items_updated_at` trigger moves `max_updated_at` and a reaction made while the app was closed is picked up by the next cold start.
- `DriveRepository.fetchChangeProbe()` calls it directly. A missing or failing RPC propagates as a `ResultWrapper` error; there is no view or direct-query fallback, so a failed probe is never mistaken for an unchanged server.
- `DriveSyncCoordinator` memoizes the probe for 10 s (`probeTtl`) and shares it between the change gate and `sync`, so one revalidation cycle costs **one** round trip. Realtime checks (`syncIfChanged`) invalidate the memo first, so a burst always re-probes fresh and then shares that one probe between the gate and the sync. The memoized value is dropped on every local cache write (upload, delete, favorite, reaction) and in `clear()` (logout / partnership switch), so it can never leak across users.

### Sync Pipeline

- Files: [drive_state.dart](file:///f:/JustUS/Flutter/lib/features/drive/state/drive_state.dart) & [drive_sync_coordinator.dart](file:///f:/JustUS/Flutter/lib/features/drive/state/drive_sync_coordinator.dart) & [drive_repository.dart](file:///f:/JustUS/Flutter/lib/features/drive/data/drive_repository.dart)
- **Checkpoint Key**: `CacheService.kDriveItems` (`chk_drive_items`).
- **Execution Flow**:
  1. `DriveState.initialLoad()` invokes `loadWithChangeDetection()`, wiring its three callbacks to `DriveSyncCoordinator` (`loadFromCache`, `hasChanges`, `sync`).
  2. Checks `DriveSyncCoordinator.hasChanges()` with the single-round-trip probe. A newer `max_updated_at` (which includes tombstones) triggers sync. `item_count` only drives `hasMore` for automatic pagination; it is not used to infer individual deletions or to force a full refresh. A failed probe is treated as "cache still valid" so an unreachable server does not trigger a refetch on every visit.
  3. `DriveState.syncDriveItems()` → `DriveSyncCoordinator.sync()` reuses the memoized probe. A full refresh (empty list or absent/`EMPTY` checkpoint) fetches the first active page; `loadMore()` requests the next 30-item range, de-duplicates by id, and caches the loaded pages. Cold starts continue from the cached length and the Timeline listener triggers `loadMore()` automatically near the end. Concurrent `sync()`/`syncIfChanged()` requests never run in parallel: a request arriving while a sync is in flight sets a pending flag and the coordinator runs at most one follow-up sync after the active sync finishes (change-checked when any queued request used `syncIfChanged`), so no request is dropped.
  4. Normal incremental sync queries `v_drive_active_items` with `updated_at >= lastSyncTimestamp` in explicit 30-item pages and reads **every** page until a short page ends the set; there is no page cap. The same 30-item paging reads the tombstones (step 5). Both reads must succeed before anything is applied.
  5. Tombstone read path: `DriveRepository.fetchDeletedDriveItemsIncremental({limit, offset})` queries `v_drive_deleted_items` with the same `updated_at >= checkpoint` bound, the same `CacheService.kDriveItems` key and 30-item `.range()` pages, ordered by `updated_at` then `id` ascending. It selects only `id, name, metadata, updated_at, deleted_at` and returns a lightweight `DriveItemTombstone` (original `content` key and `metadata.thumbnail` key) — never a gallery `DriveItem`. A `null` or `EMPTY` checkpoint returns an empty page without querying, a malformed one returns a repository error, and the method never writes the checkpoint.
  6. Tombstones are deduplicated by id and reconciled through one path (`DriveSyncCoordinator._reconcileTombstones`, entered from `DriveState.applyTombstones` for realtime batches): the ids leave the loaded drive and favorites lists (loading the persisted favorites cache first if the screen was never opened), each loaded page offset is rewound by the rows actually removed, the original/thumbnail cache entries are invalidated, and only local lists are touched — the `favorites` database rows survive the 90-day recovery period. Unknown ids and duplicates are no-ops.
  7. Active changes and tombstones are persisted together, and the shared checkpoint advances only after both paginated reads, reconciliation and cache persistence finish. A failed or incomplete read reports the error and leaves the previous checkpoint, so the next sync retries. Tombstones that arrive while a sync is in flight are buffered by item id and drained by that sync instead of being discarded.
  8. Realtime (`DriveRealtimeHandler` + `DriveTombstoneBatch`) classifies each `drive_items`/`drive_item_reactions` burst: soft-delete UPDATEs and permanent DELETEs are buffered as deduplicated tombstones and applied through `DriveState.applyTombstones`, so a tombstone-only burst does not refresh the gallery; active items, inserts and reactions set a refresh flag and trigger `DriveState.refreshFromRealtime()` → `DriveSyncCoordinator.syncIfChanged()`, which invalidates the memoized probe, performs no read at all when the server reports no change, and otherwise runs the incremental sync of step 4 (never the full first-page fetch). Realtime and lifecycle requests share the coordinator's single-flight queue: requests arriving during an in-flight sync coalesce into at most one follow-up run (change-checked when queued by realtime/lifecycle). The handler batch is cleared on identity change, suppression and disposal, and an in-flight flush checks the session generation before applying anything.

### Offline Recovery After Tombstone Purging

- **Last-successful-sync timestamp**: `CacheService.kDriveLastSuccessfulSync` (`chk_drive_last_successful_sync`) is independent from the incremental cursor. It records the local UTC time of the last completed Drive synchronization or no-change validation, is partnership-scoped through `CacheService._scoped()`, and is removed by the existing `clearAll()`, `purge()` and partnership-transition paths.
- **Why a second timestamp is needed**: `kDriveItems` stores the maximum observed `updated_at`, not when synchronization last succeeded. `retentionJob.sweepExpiredDriveTombstones` permanently deletes tombstones older than 90 days, so a device that has not completed a Drive sync for 90 days or more can no longer learn those deletions from `v_drive_deleted_items`, and the checkpoint may never move.
- **Change gate**: before `DriveSyncCoordinator.hasChanges()` may return "no sync needed", it checks `kDriveLastSuccessfulSync`. A missing, unparseable or at-least-90-day-old value with persisted Drive or favorites data returns true so `sync()` runs the recovery path; a device with no persisted Drive/favorites cache (fresh installation) stays on the normal initial-load flow. A successful no-change probe refreshes the timestamp only while the previous value is still inside the 90-day window.
- **Exceptional ID-only reconciliation**: on the stale path `sync()`:
  1. invalidates the memoized probe and obtains a fresh `drive_change_probe()` result;
  2. reads `DriveRepository.fetchActiveDriveItemIds({limit = drivePageSize, offset})` — `id` only, ordered by `id`, in the same 30-item pages until a short page;
  3. obtains a second fresh probe and continues only when both `max_updated_at` and `item_count` match the first. A change during the scan aborts the run without advancing either timestamp;
  4. unions the persisted Drive and favorites caches, removes every cached ID absent from the authoritative active set, invalidates each removed item's original and `metadata.thumbnail` through `MediaCacheService`, and persists both reconciled caches through the existing `CacheWriteQueue` paths.
- **Normal continuation**: the usual incremental active and tombstone reads then run from `kDriveItems` (an absent/`EMPTY` checkpoint keeps the first-page initial-load behavior). `kDriveItems` advances to the verified probe watermark, and `kDriveLastSuccessfulSync` advances only after the ID scan, the incremental reads, reconciliation and both cache writes succeeded. A failure leaves both timestamps unchanged so the next attempt retries; partially completed local writes are reconciled idempotently.
- **Cost boundary**: devices whose last successful sync is under 90 days old, ordinary app launches and realtime refreshes never run the ID scan. The scan is ID-only and never downloads full `DriveItem` records or replaces the local cache with a complete server snapshot.

---

## Drive Timeline Projection

- File: [drive_timeline_projection.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/drive_timeline_projection.dart)
- `DriveTimelineProjection.fromItems(List<DriveItem>)` is the single construction entry point. It is a stateless presentation-layer component: it reads no repository, provider, storage or network service, and it neither copies nor mutates the incoming items.
- **Output**: two independent projections built from the same input:
  - `monthlyGroups`: one `DriveTimelineGroup` per local calendar month, key `yyyy-MM`, `periodStart` at the first day of that month.
  - `dailyGroups`: one `DriveTimelineGroup` per local calendar day, key `yyyy-MM-dd`, `periodStart` at midnight of that day.
- Each `DriveTimelineGroup` carries the stable period key, the corresponding local period-start `DateTime`, and immutable references to the `DriveItem`s belonging to that period.
- **Grouping**: every item's `createdAt` is parsed and converted with `DateTime.parse(...).toLocal()`; only the resulting local year/month/day determines membership. `updatedAt`, IDs, upload order and other metadata are not used. Because Timeline grouping requires a creation timestamp, the database requires `drive_items.created_at` (`NOT NULL DEFAULT now()`). Items are not filtered by media type: the Drive screen filters before grouping.
- **Ordering**: both projections list groups newest first, and items inside a group newest first by `createdAt`. Items with identical timestamps keep their incoming relative order; `id` is not a tie-breaker.
- **Completeness**: each input item appears exactly once in the monthly projection and exactly once in the daily projection. Groups are created only for periods that contain items, and an empty input yields empty projections.
- `createdAt` values are treated as valid Supabase timestamps: there is no invalid-date fallback, nullable group or `Undated` bucket.

### Localized Date Labels

- File: [drive_timeline_date_formatter.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/drive_timeline_date_formatter.dart)
- `DriveTimelineDateFormatter` is a stateless utility independent of the projection and the data layer: it does not parse timestamps, convert time zones or mutate the supplied date.
- `formatMonth(DateTime date, String locale)` returns the `DateFormat.yMMMM(locale)` heading (for example `March 2026` / `marzo 2026`). `formatDay(DateTime date, String locale)` returns the `DateFormat.yMMMMEEEEd(locale)` heading with the weekday (for example `Thursday, March 5, 2026` / `giovedì 5 marzo 2026`).
- Callers pass the active locale from `Localizations.localeOf(context).toLanguageTag()`. Only the supported `it` and `en` locales are used, and both come from the existing `intl` date symbols: no ARB entries, month/weekday catalogs or additional dependencies.
- The formatter receives the local `periodStart` supplied by `DriveTimelineProjection` and formats it directly, preserving `intl`'s locale-specific ordering, punctuation, capitalization and names.

---

## Drive Timeline Navigation

- File: [drive_timeline_controller.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/drive_timeline_controller.dart)
- `DriveTimelineLevel` has exactly three values ordered `months`, `days`, `photos`. `DriveTimelineController` is a `ChangeNotifier` that starts on `days` and exposes a read-only `level` getter.
- `zoomIn()` moves exactly one level toward photos (`months → days → photos`) and `zoomOut()` exactly one level toward months (`photos → days → months`). At a boundary the level is unchanged and the method returns `false`; a successful transition returns `true`, increments the monotonic `navigationRevision` and calls `notifyListeners()` exactly once. Blocked transitions leave `navigationRevision` unchanged so callers can detect whether a level actually changed.
- The controller owns only the current navigation level and its revision. It stores no selected dates, group keys, items or scroll offsets and does not reference `DriveState`, repositories, providers, storage, the temporal projection or the date formatter. `DriveScreen` owns one instance for the screen lifecycle (see § Drive Timeline Screen Integration); pinch gestures (§ Drive Timeline Pinch Navigation) delegate to `zoomIn()`/`zoomOut()` on this instance, the three-level slider (§ Drive Timeline Level Slider) reads the same instance and executes non-adjacent selections as sequential one-level controller calls, and that single controller instance is the shared source of truth for both controls and for in-flight pagination reevaluation (see § Drive Timeline In-Flight Navigation Reevaluation).

---

## Drive Timeline Thumbnails

- File: [drive_timeline_thumbnail.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/widgets/drive_timeline_thumbnail.dart)
- `DriveTimelineThumbnail` is a stateless cell that takes an existing `DriveItem` and renders only its thumbnail or a placeholder. It owns no tap handling, favorite indicator, video overlay, date header, selection or timeline navigation.
- Image and video cells with a `contentThumb` render that storage key through `ProtectedNetworkImage` with `BoxFit.cover`. Authentication, protected URL resolution, cache acquisition/release and the shared `MediaCacheManager` stay owned by `ProtectedNetworkImage`; the cell only adds the existing neutral loading surface (blue spinner) and `broken_image` error tile.
- Image/video items without a thumbnail show `image_not_supported` / `play_circle_outline`; `item.content` is never requested or displayed as a fallback.
- Audio renders the static `audiotrack` icon on `infoSurface`; every other type (PDF) renders the static `picture_as_pdf` icon on `neutralMuted`. Neither requests media.
- Loading stays lazy: only mounted cells build their image, with no prefetching or additional download service.

---

## Drive Timeline Grids

### Monthly Grid

- File: [drive_timeline_months_view.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/widgets/drive_timeline_months_view.dart)
- `DriveTimelineMonthsView` is a sliver widget: it takes the `monthlyGroups` from `DriveTimelineProjection` plus an `onOpenItem` callback and builds one keyed `SliverMainAxisGroup` per non-empty month (`ValueKey('month-yyyy-MM')`). Each section holds the localized `yMMMM` heading with its gradient divider and a three-column `SliverGrid` of `DriveTimelineThumbnail` cells.
- Sections and cells render in the supplied projection order (newest first); the view performs no date parsing, grouping, sorting or filtering, and empty groups are skipped. Empty-state handling stays with the caller.
- Headings are non-interactive. Only cells respond to taps, invoking `onOpenItem(item)` and keeping the existing `drive_openTooltip` semantics; each cell is wrapped with the shared `DriveTimelineContextManager.cellKeyFor(item.id)` identity, its tap target is keyed `ValueKey('item-yyyy-MM-id')`, and protected thumbnail rendering stays in `DriveTimelineThumbnail`.
- Geometry matches the Drive grid: three columns, 6 px main/cross spacing and 16 px horizontal padding, with a `16/24/16/12` heading inset. All sections share the parent scrollable as slivers, so there is no nested scroll view.
- The widget has no `DriveState`, repository, provider, storage, network, pagination or synchronization dependency; `DriveScreen` renders it for the `months` level.

### Daily Grid

- File: [drive_timeline_days_view.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/widgets/drive_timeline_days_view.dart)
- `DriveTimelineDaysView` is a sliver widget: it takes the `dailyGroups` from `DriveTimelineProjection` plus an `onOpenItem` callback and builds one keyed `SliverMainAxisGroup` per non-empty day (`ValueKey('day-yyyy-MM-dd')`). Each section holds the localized `yMMMMEEEEd` heading (weekday, day, month and year) with the same accent gradient divider and three-column `SliverGrid` of `DriveTimelineThumbnail` cells used by the monthly grid.
- Sections and cells render in the supplied projection order (newest first); the view performs no date parsing, grouping, sorting or filtering, and empty groups are skipped. Empty-state handling stays with the caller.
- Headings are non-interactive. Only cells respond to taps, invoking `onOpenItem(item)` and keeping the existing `drive_openTooltip` semantics; each cell is wrapped with the shared `DriveTimelineContextManager.cellKeyFor(item.id)` identity, its tap target is keyed `ValueKey('item-yyyy-MM-dd-id')`, and protected thumbnail rendering stays in `DriveTimelineThumbnail`.
- Geometry is identical to the monthly grid: three columns, 6 px main/cross spacing and 16 px horizontal padding, with a `16/24/16/12` heading inset. All days share the parent scrollable as slivers, so there is no nested scroll view.
- The widget has no `DriveState`, repository, provider, storage, network, pagination or synchronization dependency; `DriveScreen` renders it for the `months` level.

### Photos Grid

- File: [drive_timeline_photos_view.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/widgets/drive_timeline_photos_view.dart)
- `DriveTimelinePhotosView` is a sliver widget for the Photos level: it takes one already-selected `DriveTimelineGroup` (a `dailyGroups` entry) plus an `onOpenItem` callback and renders only that day's items. Which day is selected from the scroll position stays with the caller; the view reads no projection, state or data layer.
- The selected day renders as a keyed `SliverMainAxisGroup` (`ValueKey('day-yyyy-MM-dd')`) holding the localized `yMMMMEEEEd` heading with the accent gradient divider and a two-column `SliverGrid` of `DriveTimelineThumbnail` cells, so thumbnails are visibly larger than in the monthly and daily grids. Each cell is wrapped with the shared `DriveTimelineContextManager.cellKeyFor(item.id)` identity and its tap target is keyed `ValueKey('item-yyyy-MM-dd-id')`.
- Spacing stays on the existing convention: 6 px main/cross spacing and 16 px horizontal padding, with the same `16/24/16/12` heading inset and square `BoxFit.cover` cells. Item order and `DriveItem` references are used exactly as supplied — no date parsing, regrouping, sorting, filtering or alternative media model.
- Images and videos render through their protected generated thumbnails; audio and PDF keep their static icons. Full-size originals are never loaded, and no video player is created.
- Headings are non-interactive. Only cells respond to taps, invoking `onOpenItem(item)` with the original item and keeping the existing `drive_openTooltip` semantics. An empty group renders nothing (no heading, no cells), leaving empty-state handling to the caller.
- All slivers share the parent Timeline scrollable, so there is no nested scroll view. The widget has no `DriveState`, repository, provider, storage, network, pagination or synchronization dependency and performs no zoom/slider navigation; `DriveScreen` renders it for the `photos` level with the day resolved by `DriveTimelineContextManager.dayGroupFor`.

---

## Drive Timeline Context Preservation

- File: [drive_timeline_context_manager.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/drive_timeline_context_manager.dart)
- `DriveTimelineContextManager` is stateless with respect to media data: it stores only the latest `DriveTimelineAnchor`, an optional Photos `selectedDayKey` (`yyyy-MM-dd`), monotonic revision counters (`collectionRevision`, `contextRevision`, `userScrollRevision`, `daySelectionRevision`), a restoration generation counter and `isDisposed`, and never queries `DriveState`, repositories, storage or caches. `DriveTimelineAnchor` is a lightweight immutable pair of the reference `DriveItem.id` and its vertical displacement relative to the leading edge of the visible Timeline viewport. It owns no Timeline level state, items or persisted scroll state.
- Every media cell in the monthly, daily and Photos views is wrapped with `DriveTimelineContextManager.cellKeyFor(item.id)` (`ValueKey<String>('timeline-cell-<id>')`), giving the same item a stable, discoverable identity across levels and sync updates. Month/day headings and dividers carry no cell key, so they can never become the temporal reference.
- **Continuous capture**: `DriveScreenState` records the viewport continuously after initial layout, on scroll updates/ends through a `NotificationListener<ScrollNotification>` (`depth == 0`) on the single `CustomScrollView`, and via explicit `capture` before level changes when settled. User drags and ballistic flings invoke `recordViewport(..., userInitiated: true)`, advancing `userScrollRevision`, cancelling any pending restoration or realtime anchor recovery, and keeping the user's newer scroll position. `capture`/`recordViewport` walk the built viewport subtree and select the first media cell intersecting the viewport's leading edge (ignoring headers), recording its stable ID and viewport-relative offset.
- **Viewport-relative restoration across transitions and sync updates**: `DriveScreenState` listens to `DriveState` notifications and tracks the loaded collection signature (`id`, `type`, `content`, `createdAt`, `updatedAt`, `isFavorite`). When the collection changes (incremental sync merges, item updates/reordering, cache hydration, full refreshes, tombstones or realtime refreshes), it calls `notifyCollectionChanged()` and schedules `restore` after layout (unless a user scroll gesture is active or realtime anchor recovery is running). When the cell is built, `restore` adjusts `timelineScrollController` by the difference between the cell's current viewport coordinate and the anchor's `viewportOffset`, clamping to the valid scroll range. When the cell is not yet built (for example a deep scroll with fewer section headers), it performs a bounded bisection (`maxRestoreAttempts` 10) over the scroll extent using the filtered item IDs in rendered order until the anchor comes into view.
- **Realtime refresh replacement and anchor recovery**: `DriveState.realtimeRefreshRevision` increments only when `refreshFromRealtime()` succeeds and `driveItems` is replaced with a new list instance (the incremental merge ran). When `DriveScreenState` observes a new `realtimeRefreshRevision` and the current anchor is no longer in `driveItems` while `hasMore` is true, it enters sequential anchor recovery (`_anchorRecoveryNeeded`): automatic scroll pagination is blocked while a sequential loop invokes `DriveState.loadMore()` page by page, reevaluating after every page until the anchor is loaded again or `hasMore` becomes false. Once the anchor is loaded, recovery exits and `restore` runs after layout; if `hasMore` reaches false without finding the anchor, recovery exits without jumping to the newest item and adopts the currently visible cell at the clamped scroll position. If a recovery page fails, the screen marks `DriveTimelinePaginationListener` failed (`markFailed()`) so the existing localized retry button appears and tapping retry resumes recovery via `onPageSettled`; user scrolling, filter changes, zoom transitions or disposal cancel recovery immediately.
- **Lifecycle, revisions and disposal guard**: `capture`, `recordViewport`, `notifyCollectionChanged`, `notifyContextChanged`, `selectDay` and `dispose` all increment `_generation` and advance the relevant revision counters (`collectionRevision`, `contextRevision`, `userScrollRevision`, `daySelectionRevision`), cancelling any pending restoration (`isRestoring = false`). Outdated post-frame callbacks from earlier sync updates, combined realtime bursts (`applyTombstones` followed by `refreshFromRealtime`) or superseded level/filter transitions observe a stale generation and do nothing, so only the latest valid context determines the final position. Restoration checks `!_disposed`, `scrollController.hasClients` and an attached viewport render box, skipping safely when detached or disposed. `waitForRestoration()` completes when the pending restoration finishes or is invalidated, and the screen's shared transition guard rejects pinch and slider navigation while `isRestoring` is `true`.
- **Missing anchor and empty projections**: if the anchor item was removed (e.g. tombstoned) or excluded by the active filtered projection, `restore` performs no index lookup or scroll jump; it keeps the current clamped scroll position and adopts the currently visible media cell (`finishAtCurrentViewport`), leaving empty projections safe without crashing or resetting to the newest item.
- **Selected Photos day**: entering `Photos` locks `selectedDayKey` (`selectDay`) from `dayGroupFor` using the current anchor, and leaving `Photos` clears it (`selectDay(null)`). While browsing `Photos`, `dayGroupFor(dailyGroups)` prefers `selectedDayKey` independently of the anchor item: if the anchor disappears (e.g. tombstoned or filtered) while other matching media from that day remain, `Photos` keeps that day; if that day no longer contains matching media, `dayGroupFor` returns `null` and the screen renders the existing empty sliver rather than selecting an unrelated day.
- **Filter coordination**: `_selectFilter` applies the active media filter before projections are resolved, cancels any active anchor recovery, calls `notifyContextChanged()` and schedules `restore` so filtered-out items are never references and filter changes preserve the current visible item (or clamped position if filtered out) without resetting the timeline level.
- No second copy of `DriveItem` data, extra repository query, cache storage, persistent viewport anchor or per-level scroll controller is introduced, and `DriveSyncCoordinator` / `DriveRepository` synchronization, page size, offsets, merge, cache, tombstone and retention behavior remain unchanged with zero UI callbacks from `DriveState` or `DriveSyncCoordinator`.

---

## Drive Timeline Pinch Navigation

- File: [drive_timeline_pinch_detector.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/widgets/drive_timeline_pinch_detector.dart)
- `DriveTimelinePinchDetector` is a reusable widget that wraps its `child` with a transparent `Listener` (`HitTestBehavior.translucent`) and requires `onZoomIn` and `onZoomOut` callbacks. It exposes a configurable `scaleThreshold` (default `DriveTimelinePinchDetector.defaultScaleThreshold = 0.2`, asserted strictly between 0 and 1) that is measured as a ratio of the pointer distance rather than an absolute pixel delta.
- **Two-pointer requirement**: the detector tracks raw pointer positions by pointer ID. A single-pointer gesture never requests navigation and is never claimed from the gesture arena, so the child `CustomScrollView` keeps its normal scroll physics and one-finger vertical scrolling. When a second pointer goes down, the distance between the two tracked pointers is recorded as the initial baseline; the first pointer down after all pointers have left resets the per-gesture state. Gestures with additional pointers also satisfy the two-pointer condition.
- **Direction and threshold**: on pointer moves, the current distance between the two pointers is compared with the baseline. Growing distance (`ratio >= 1 + scaleThreshold`, fingers apart) requests `onZoomIn`; shrinking distance (`ratio <= 1 - scaleThreshold`, fingers together) requests `onZoomOut`. Changes inside the threshold band are ignored and leave the baseline unchanged, so a transition happens only after an intentional crossing.
- **At most one transition per gesture**: the first threshold crossing latches the gesture and invokes the matching callback exactly once; subsequent scale changes (including reversing direction) are ignored until all participating pointers are released or cancelled. Any pointer release or cancellation clears the recorded baseline; when the pointer set becomes empty the latch resets, so the next gesture is recognized from a fresh baseline.
- **Controller boundaries**: the callbacks in `DriveScreenState` delegate directly to `DriveTimelineController.zoomIn()` and `zoomOut()`. Each gesture therefore moves at most one level (`months ↔ days ↔ photos`) and the controller returns `false` without notifying at the `months` and `photos` boundaries; no boundary logic is duplicated in the detector.
- **Coordination with temporal context**: `DriveScreenState` wraps the single `CustomScrollView` with `DriveTimelinePinchDetector` inside the existing `RefreshIndicator` and ignores pinch requests through the shared transition guard while `_timelineTransitioning` is true or `DriveTimelineContextManager.isRestoring` is `true`. An accepted pinch goes through the same controller listener path as any other level change: the anchor is captured before `setState` swaps the level view, the single scroll controller keeps serving every level, and restoration runs in a post-frame callback after the new layout completes. Rapid movement within one gesture cannot re-fire, and a second gesture overlapping a pending restoration or a sequential slider transition is ignored rather than queuing another transition. No additional gesture recognizers, independent scrollables, global pointer listeners, platform-specific code or third-party dependencies are introduced.

---

## Drive Timeline Level Slider

- File: [drive_timeline_level_slider.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/widgets/drive_timeline_level_slider.dart)
- **Compact zoom rail**: the control is a small pill (`DriveTimelineLevelSlider.height` = 50, 4 px horizontal padding) filled with the opaque `surface` color and outlined by a single `border`, with no shadow or translucent layer; it lays out a minus icon on the left, three dots in the center and a plus icon on the right. No visible text, continuous `Slider` or intermediate value exists.
- **Three discrete positions**: `DriveTimelineLevelSlider.levels` is fixed to `months`, `days`, `photos` in that order, matching `DriveTimelineLevel` order. Each dot occupies a 40×48 semantic button slot; the active dot is a 10 px `primary` circle with a soft primary glow, inactive dots are 8 px circles of `primary` at 28% alpha (muted purple-gray). Dot size and color animate over 150 ms.
- **Controller binding**: the widget takes the shared `DriveTimelineController` and reads `controller.level` inside an `AnimatedBuilder` bound to that controller. The active dot and the enabled state of both zoom buttons are always derived from the controller notification, so pinch navigation, dot taps and plus/minus all update the same rail immediately. The slider owns no selected-level state, and `DriveScreenState` keeps no second level field either.
- **Selection requests**: tapping a non-selected dot invokes `onLevelSelected(level)`; tapping the active dot produces no request. The minus button requests the previous level and the plus button the next, each disabled at the `months` / `photos` boundary; both are `IconButton`s inside the rail. The widget does not call `zoomIn()`/`zoomOut()` itself; `DriveScreenState` owns transition orchestration through the existing controller and context manager, so dot taps and plus/minus share one path.
- **Disabled and accessible states**: `enabled` dims the whole control and removes dot taps plus both zoom actions while a transition is restoring. Every dot stays a semantic `button` node exposing `selected`, `enabled` and `onTap`, and the zoom buttons expose localized labels (`drive_timelineZoomOut` / `drive_timelineZoomIn`, also used as tooltips) in English (`Zoom out`, `Zoom in`) and Italian (`Riduci`, `Ingrandisci`). Dot labels are not painted but remain available to accessibility services through the existing `drive_timelineMonths` / `drive_timelineDays` / `drive_timelinePhotos` ARB keys in both locales.
- **Sequential non-adjacent transitions**: when the requested level is not adjacent, `DriveScreenState._selectTimelineLevel` repeatedly moves one level toward the target through `DriveTimelineController.zoomIn()`/`zoomOut()`, so Months ↔ Photos always passes through Days (`Months → Days → Photos` and `Photos → Days → Months`). After each step it waits for the next layout frame and for `DriveTimelineContextManager.waitForRestoration()` before requesting the following step, so every intermediate level captures the current reference item before its change and restores its viewport position before the next capture. During the whole sequence `_timelineTransitioning` is true; rail input is disabled and pinch requests are rejected, and no pending selection is queued. The guard clears only after the final restoration completes or the screen unmounts.

---

## Drive Timeline Screen Integration

- File: [drive_screen.dart](file:///f:/JustUS/Flutter/lib/features/drive/screens/drive_screen.dart)
- `DriveScreenState` owns exactly one `DriveTimelineController` (`timelineController`, created with the state), adds its listener in `initState`, and removes the listener and disposes the controller in `dispose`. A level change rebuilds the screen with `setState`; the timeline level and its monotonic navigation revision are the only state the controller owns. The state also owns one `DriveTimelineContextManager` (listening to its restoration and selected-day notifications to rebuild), one `GlobalKey` on the single `CustomScrollView` wrapped in a `NotificationListener<ScrollNotification>` (`depth == 0`) for continuous viewport tracking, and the public `ScrollController` (`timelineScrollController`) shared by every level, disposing the controller, scroll controller and manager with the screen. It also listens to `DriveState` in `initState`/`dispose` to detect collection-signature updates and `realtimeRefreshRevision` changes, and owns one `DriveTimelinePaginationListener`, created in `initState` over `timelineScrollController`, `DriveState` and `() => mounted`, and disposed first in `dispose`. On a controller notification the screen captures the anchor (or preserves the active anchor when a restoration or recovery is already pending) before `setState` swaps the level view, updates `selectedDayKey` for `Photos`, and schedules restoration after the new layout, passing the filtered rendering-order IDs lazily for the bounded fallback. A `_timelineTransitioning` flag spans multi-step slider transitions, and both pinch and slider interaction share the guard `_timelineTransitioning || _contextManager.isRestoring`. The pagination listener is wired with `onPageStarting`/`onPageSettled` hooks that capture and continue the temporal-group target (or resume anchor recovery when `_anchorRecoveryNeeded` is set) plus `shouldContinueAfterPage`, which suppresses automatic post-page continuation when the Photos selected-day group is already complete; it is blocked while `_completingTimelineGroup || _anchorRecoveryNeeded || _timelineTransitionBlocked` is set, and that coordination serializes progressive requests across in-flight level changes (see § Drive Timeline In-Flight Navigation Reevaluation).
- The screen starts on `days` and maps the level to a sliver view: `months` → `DriveTimelineMonthsView`, `days` → `DriveTimelineDaysView`, `photos` → `DriveTimelinePhotosView` built for the day returned by `DriveTimelineContextManager.dayGroupFor`. When no anchor or no matching daily group exists, `photos` renders an empty `SliverToBoxAdapter`; the screen never picks an arbitrary or newest day.
- Data flow stays single-sourced: the existing `Selector<DriveState, (bool, List<DriveItem>, bool)>` reads `isLoading`, the already-loaded `driveItems` and `hasMore`; `_matchesFilter` narrows the items with the active chip (All, Photos, Videos, Audio, PDF, Likes) through `_selectFilter`, and `DriveTimelineProjection.fromItems` groups the filtered list for every level. The screen performs no grouping, sorting or date parsing, adds no repository/state data source, and every filter change re-projects without resetting the level while restoring the preserved anchor and reevaluating pagination after layout. The anchor and selected Photos day are resolved from the same filtered projection, so filtered-out items are never references.
- Initial loading (spinner over an empty list), the empty drive copy and the filtered-empty copy keep their previous conditions and strings, except that while a filter has no currently loaded matches but `hasMore` is true the screen renders a blank sliver and waits for automatic pagination before showing `drive_noFilteredResults`. The old flat grid, its video overlay and the "Latest Memories" section header are gone; the timeline's own month/day headings replace the header, and its `drive_latestVibes` ARB key was removed.
- Media cells open through one screen callback: it calls `context.read<DriveState>().loadSingleItem(item.id)` and pushes `AppRoutes.driveItem` with `item.id`. Detail navigation stays outside the timeline widgets.
- Pull-to-refresh (`loadData(force: true)`, checkpoint invalidation + `initialLoad()`), the upload FAB (`_pickFile`/`_uploadFile`, `DriveUploadProgressBanner`) stay unchanged, and additional pages load automatically through the listener described in § Drive Timeline Automatic Scroll Pagination. The timeline views contribute slivers to the existing `CustomScrollView`; the horizontal filter-chip strip is the only other scrollable.
- **Bottom-overlay slider layout**: `DriveTimelineLevelSlider` is rendered as a persistent `Positioned` overlay in the screen's `Stack`, outside the `CustomScrollView`, inside a bottom-only `SafeArea` with 24 px horizontal and 8 px bottom padding, centered at its own compact 216×50 pill size. The scroll content ends with 160 px of bottom padding so the final media row can scroll fully clear of the overlay, and the upload FAB is lifted by the slider height plus 16 px above its previous bottom offset so it never overlaps the control. Safe-area insets continue to respect the floating navigation bar offset.
- Temporal context across all level transitions and synchronization updates — continuous viewport capture, viewport-relative restoration, realtime anchor recovery, revision/user-scroll-guarded restoration lifecycle and Photos selected-day preservation — is documented in § Drive Timeline Context Preservation and coordinated by `DriveScreenState` with the context manager. Pinch navigation is documented in § Drive Timeline Pinch Navigation: the single `CustomScrollView` is wrapped by `DriveTimelinePinchDetector` inside the existing `RefreshIndicator`, the screen handlers call the shared controller only when the transition guard allows it, and single-pointer scrolling, refresh, filters, uploads, media navigation and automatic pagination stay unchanged. The level slider is documented in § Drive Timeline Level Slider: its three positions are bound directly to the same controller, non-adjacent selections run sequentially with per-step anchor restoration, and it shares the same transition guard with pinch.

---

### Drive Timeline Automatic Scroll Pagination

- File: [drive_timeline_pagination_listener.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/drive_timeline_pagination_listener.dart)
- `DriveTimelinePaginationListener` attaches one listener to `DriveScreenState.timelineScrollController` (the single Timeline `CustomScrollView` controller; no second scrollable or scroll position) and removes it in `dispose`; `DriveScreenState` creates it in `initState` and disposes it with the screen.
- On each scroll notification it calls `DriveState.loadMore()` only when the screen is mounted and not disposed, no listener request is in flight, the listener is not failed, `DriveState.hasMore` is true, `DriveState.isLoadingMore` is false, the controller is attached, and `position.extentAfter < threshold` (`defaultThreshold = 600` logical pixels, configurable per listener). It touches no repository or sync coordinator directly, so the existing 30-item page size, offset management, deduplication, cache writes, incremental sync and tombstone reconciliation remain unchanged.
- A synchronous in-flight guard makes multiple scroll notifications during one request produce a single `loadMore()` call. `reevaluateAfterLayout()` schedules a post-layout near-bottom check through the same mounted/disposed, in-flight, failure, blocked, `hasMore`, `isLoadingMore`, attached-controller and `extentAfter < threshold` guards. After every successful request that increases `DriveState.driveItems.length`, the listener reevaluates after layout even when `maxScrollExtent` does not grow, so consecutive pages that contain only items hidden by the active filter keep loading until the threshold is met or `hasMore` becomes false; a request with no item-count growth or a failed request does not schedule an automatic retry. `DriveScreenState` suppresses this automatic post-page continuation when the Photos selected-day temporal group is already complete, so older hidden pages are not fetched after a successful retry.
- `DriveScreenState` calls `reevaluateAfterLayout()` after the initial Timeline layout, after cache hydration or initial/network collection population or replacement (including realtime refresh), after each filter change once the updated projection is laid out, and after synchronization, anchor recovery, restoration and progressive group-completion updates. Reevaluation waits for `DriveTimelineContextManager.waitForRestoration()` and runs only while the screen is mounted and the existing `ScrollController` is attached; it reuses only `DriveState.loadMore()` and the listener above. While a filtered projection is empty but `hasMore` is true, the screen keeps the pagination sliver available instead of showing the filtered-empty message, displaying `drive_noFilteredResults` only after all available pages are exhausted with no matching items.
- `DrivePaginationOutcome` (`loaded`, `failed`, `skipped`) is the explicit pagination result contract exported with `DriveSyncCoordinator.loadMore()` and returned by `DriveState.loadMore()`. The coordinator returns `skipped` when a request is already active or `hasMore` is false, `failed` when the repository returns an unsuccessful `ResultWrapper` after the existing `_onResultError`, and `loaded` after a page merges; `DriveState.loadMore()` preserves those explicit outcomes and maps exceptions caught by the existing `runSafe()` to `failed`. Repository queries, page size, offsets, merge, cache persistence, synchronization and `BaseState.runSafe()` are unchanged.
- A `failed` outcome stops the current progressive-loading operation, marks the listener failed (`DriveTimelinePaginationListener` is a `ChangeNotifier` exposing `hasFailed`, `canRetry`, `markFailed()` and `retry()`), keeps the already loaded items and temporal context, and blocks every automatic scroll or completion request until explicit retry. Level, pinch, slider and filter changes preserve the failed state and cannot trigger requests. A `skipped` outcome is not a failure and never shows a retry control. When `hasMore` becomes false the failed state is cleared.
- The manual Show more button and its spinner are removed. While `DriveState.isLoadingMore` is true, `DriveScreen` renders an 18×18 `CircularProgressIndicator` (`ValueKey('drive-timeline-pagination-indicator')`) inside a bottom `SliverToBoxAdapter`; it has no tap handler and adds no separate `Scrollable`. It disappears when the request completes and stops appearing once `hasMore` becomes false. When failed with `hasMore` true, the bottom sliver instead shows a discreet localized `TextButton.icon` (`ValueKey('drive-timeline-pagination-retry')`, label `common_retry`) that is disabled while a request is active or no pages remain; the loading indicator replaces it during active retries and normal loading.
- Explicit retry clears the failed state and starts exactly one `DriveState.loadMore()` through the listener without resetting offsets or discarding loaded items. If it fails, the failed state and retry control are restored without automatic retry; if it succeeds, the existing `onPageSettled` continuation reevaluates temporal group completion with the latest level and context and resumes progressive and post-page automatic loading only while the target group remains incomplete or a filter can still match later pages. A `skipped` retry neither marks failure nor retries.
- Pagination is independent of `DriveTimelineController.level`: Months, Days and Photos share the same loaded `DriveItem` collection, listener and scroll controller. Filters still run on loaded items before `DriveTimelineProjection` grouping and share the single global page offset, with no per-filter offsets. Newly loaded older items extend their temporal groups using the existing `item-<groupkey>-<id>` keys. When more pages load, the screen captures the temporal anchor through `DriveTimelineContextManager` before the first page and restores it after each layout, so already loaded media stays visible and the viewport does not jump. Pull-to-refresh, incremental synchronization, tombstone reconciliation, uploads and favorites pagination are unchanged.

---

### Drive Timeline Temporal Group Completion

- File: [drive_timeline_group_completion.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/drive_timeline_group_completion.dart)
- `DriveTimelineGroupCompletion` is a read-only decision object holding only the level, navigation revision, target period key, oldest loaded period key and `hasMore`. It owns no items, offsets, repositories, caches or requests.
- The target period follows the active level: Months uses the oldest non-empty monthly group of the filtered projection (`yyyy-MM`), Days uses the oldest non-empty daily group (`yyyy-MM-dd`) and Photos uses the selected day resolved by `DriveTimelineContextManager.dayGroupFor`. An empty filtered projection or an unresolved Photos day yields no target, so no request starts.
- Period keys and local-date conversion come from `DriveTimelineProjection` (`monthKeyFor`, `dayKeyFor`, `localCreatedAt`); the class performs no independent parsing, timezone conversion, grouping or sorting.
- Completeness is decided from the complete, unfiltered `DriveState.driveItems`: when the oldest globally loaded item belongs to the target period the group may still have unloaded items and stays incomplete; an earlier period means the temporal boundary was crossed and the group is complete; `hasMore == false` completes it even without an earlier period.
- Filters only shape the visible projection. `DriveScreenState` filters `driveItems` before `DriveTimelineProjection` and never renders unfiltered items; the unfiltered collection is read exclusively to establish the pagination boundary. A boundary-crossing item that does not match the active filter still completes the group, and no separate filtered pagination collection, offset or repository exists.
- Progressive loading starts when the existing pagination listener requests a page and when a level or selected-day change produces an incomplete target. `DriveScreenState` reuses `DriveState.loadMore()`, serializes requests behind `_completingTimelineGroup` and `DriveState.isLoadingMore`, reevaluates after every successful page and stops as soon as the period is complete, `hasMore` becomes false or a page produces no item-count progress; failed pages stop the operation, mark the listener failed and are resumed only by explicit retry (§ Drive Timeline Automatic Scroll Pagination). When the level changes while a page is in flight, the decision is recomputed from the latest controller level and temporal context as described in § Drive Timeline In-Flight Navigation Reevaluation.
- The 30-item page size, global offset, merge/sort, cache persistence, incremental sync and tombstone reconciliation remain owned by `DriveSyncCoordinator` and are unchanged. Before the first additional page the screen captures the temporal anchor and restores it after each layout, keeping loaded media visible and the viewport stable.

---

### Drive Timeline In-Flight Navigation Reevaluation

- File: [drive_timeline_group_completion.dart](file:///f:/JustUS/Flutter/lib/features/drive/timeline/drive_timeline_group_completion.dart)
- `DriveTimelineController.navigationRevision` is monotonically increasing and advances only when an active level transition succeeds; blocked boundary calls leave it unchanged. `DriveTimelineGroupCompletion` records the navigation revision alongside its level, and `matchesNavigation(level, navigationRevision)` identifies whether a decision still belongs to the current navigation state.
- `reevaluateLatest` keeps the captured target and recomputes only the oldest loaded period when the level and revision still match. After a navigation revision change it discards the previous completion decision and evaluates the latest level, filtered projection, unfiltered boundary and Photos selected-day context from scratch, so any number of intermediate zoom changes during one request collapses to the latest active state.
- `DriveScreenState` maintains a single progressive-loading operation behind `_completingTimelineGroup`. An in-flight `DriveState.loadMore()` is never cancelled or duplicated by a zoom; its returned items merge exactly once through the existing coordinator and repository offset advances once. After the page completes, the screen reevaluates group completion with the latest `DriveTimelineController.level`, the latest filtered projection and the latest `DriveTimelineContextManager` anchor (`dayGroupFor` for Photos). The page loop checks `isLoadingMore`/`hasMore` and the updated boundary before requesting the next page: it stops when the latest level's group is complete, `hasMore` is false, no items were added, or a request failed (marking the listener failed for explicit retry), and otherwise continues sequentially through `DriveState.loadMore()`.
- During level changes the pagination listener is blocked by `_completingTimelineGroup || _timelineTransitionBlocked`, preventing overlapping requests while the anchor and viewport restoration runs; a failed listener also blocks completion requests until explicit retry. The single active operation captures and restores the temporal anchor across the zoom and after every page, so viewport-relative position stays stable; the 30-item page size, filters, repository queries, offsets, cache writes, synchronization and tombstones remain unchanged.

---

## Favorites & Emoji Reactions Subsystem

Favorites and emoji reactions are architecturally decoupled from media object storage:

### Favorites Subsystem

- Table: `public.favorites` (`user_id`, `item_id`).
- RLS Policy: `favorites_own` (FOR ALL) — users can manage only their own favorites, and the referenced `item_id` must belong to an **accepted** partnership (`WITH CHECK user_id = user_current_id() AND item in accepted partnership`).
- Toggle Execution: `DriveRepository.toggleFavorite(itemId, isFavorite)` ([drive_repository.dart:88-103](file:///f:/JustUS/Flutter/lib/features/drive/data/drive_repository.dart#L88-L103)).
  - If `isFavorite == true`: Inserts row into `public.favorites`.
  - If `isFavorite == false`: Deletes row matching `user_id` and `item_id`.
- View Integration: `v_drive_active_items` performs a `LEFT JOIN favorites` returning `is_favorite` (1 or 0) tailored to the calling user.
- State Management: `DriveMutationCoordinator` performs optimistic toggling while `FavoritesScreen` reads its own 30-item pages from `v_drive_active_items` (paged by `DriveFavoritesCoordinator`); favorites are not derived from the currently loaded drive pages.

### Emoji Reactions Subsystem

- Table: `public.drive_item_reactions` (`id`, `item_id`, `user_id`, `emoji_id`).
- Reaction Picker: `DriveItemScreen._showReactionPicker()` opens the shared `EmojiPickerSheet` (title `drive_reactTooltip`, the previous eight reaction emojis passed as `recentEmojis` so they stay first in the grid, any valid single emoji accepted) and hands the pick to `DriveState.addReaction`, which delegates to `DriveMutationCoordinator.addReaction`.
- Add Reaction Execution: `DriveRepository.addReaction(itemId, emojiChar)` ([drive_repository.dart:224-245](file:///f:/JustUS/Flutter/lib/features/drive/data/drive_repository.dart#L224-L245)).
  - Calls PostgreSQL RPC `emoji_get_or_create(p_emoji_char)` to resolve `emoji_id`; the RPC accepts exactly one emoji grapheme and rejects plain text or multiple emojis.
  - Upserts into `public.drive_item_reactions` on `(user_id, item_id)`, so a new emoji replaces the caller's previous reaction instead of raising `23505`.
  - Fires partner push notification `notifyPartnerOnce('reactionAdded')`.
- State Management: `DriveMutationCoordinator.addReaction` replaces the emoji the caller sent earlier in the current session before adding the new one; the next refresh reconciles the list with `v_drive_active_items`.
- Sync Cursor: the `AFTER INSERT OR UPDATE OR DELETE` trigger `touch_public_drive_items_from_reaction` calls `touch_drive_item_from_reaction()`, which updates the parent `drive_items.updated_at`; insert, emoji change and delete all count as drive item changes for the probe and the incremental query.
- View Integration: `v_drive_active_items` aggregates reactions into a JSONB array of emoji strings returned with each drive item payload.

---

## Profile Picture Upload Integration

Profile picture uploads share the underlying R2 storage pipeline with the Shared Drive:

- File: [media_service.dart:154-165](file:///f:/JustUS/Flutter/lib/core/media/media_service.dart#L154-L165)
- Invokes `uploadMedia()` with `type = MediaType.image`, `customFolder = 'profile'`, and `skipRegistration = true`.
- Object Key: `profile/{userId}/{timestamp}-{uuid}-{basename}.jpg`.
- Backend Completion: `registerCompletedUpload()` detects `kind === 'profile'`, skips `drive_items` table insertion, and updates `user_profiles.profile_pic_url = filename`.

---

## Discovered Bugs, Defects, and Storage Inconsistencies

During reverse-engineering analysis, the following technical findings were identified:

### 1. INFORMATION: Audio and PDF uploads exposed; grid renders static type icons

* **WHAT**: The drive bottom sheet now exposes "Audio" and "Document (PDF)" pickers via `file_picker`, so audio/PDF files can be uploaded through the same R2 presigned flow. `MediaService` treats `MediaType.audio`/`MediaType.file` as already-compressed (no re-compression). In the grid, audio and PDF items render static icons (`Icons.audiotrack` / `Icons.picture_as_pdf`) and never download the payload; the actual payload is only loaded in `DriveItemScreen` (audio is playable with `audioplayers`, PDFs are rendered in-app with `pdfx`, with page swiping, pinch zoom and loading/invalid-document/download-error states).
* **WHERE**: [media_picker_service.dart:92-119](file:///f:/JustUS/Flutter/lib/shared/utils/ui/media_picker_service.dart#L92-L119), [drive_screen.dart:331-361](file:///f:/JustUS/Flutter/lib/features/drive/screens/drive_screen.dart#L331-L361), [drive_grid_item.dart:70-121](file:///f:/JustUS/Flutter/lib/features/drive/widgets/drive_grid_item.dart#L70-L121)
* **WHY**: Gallery tiles deliberately avoid downloading non-image payloads; a dedicated preview would need a generated waveform or PDF thumbnail.
* **WHEN**: Browsing the grid after uploading audio or a PDF.
* **IMPACT**: Audio/PDF items consume a grid cell with a type icon; acceptable for a media gallery, but a dedicated tile (e.g. waveform/PDF preview) would better signal the type.
* **CONFIDENCE**: **HIGH**

---

## Implementation Status Matrix

| Subsystem / Feature | Status | Notes |
|---|---|---|
| Camera / Gallery / Video / Audio / PDF Bottom Sheet | **IMPLEMENTED** | `MediaPickerService`: `image_picker` (camera/gallery/video) + `file_picker` (audio/PDF) |
| Image Upload & Compression | **IMPLEMENTED** | `FlutterImageCompress` (~80% quality JPEG) |
| Video Upload & Compression | **IMPLEMENTED** | `LightCompressor` (`VideoQuality.medium`) |
| Audio & Document Upload API | **IMPLEMENTED** | Supported in `MediaService` & Backend API; now reachable from the bottom sheet via `file_picker` |
| Idempotent Upload Completion | **IMPLEMENTED** | `media_complete_drive_upload` atomically upserts `drive_items` on UNIQUE `name` and enqueues one idempotent `driveItemAdded` outbox job (`drive_item_added:<item_id>`), so timeout retries never duplicate the item or notification |
| Client Drive Writes Denied | **IMPLEMENTED** | `drive_items` is `SELECT`-only for `authenticated`; client roles hold no INSERT/UPDATE/DELETE/TRUNCATE grant. Upload completion and deletion stay on the signed backend routes (`service_role`), and the reaction-cursor trigger is `SECURITY DEFINER` so reactions still move `updated_at` |
| Cloudflare R2 Presigned PUT URLs | **IMPLEMENTED** | S3 `PutObjectCommand` (300s lifetime) |
| Cloudflare R2 Presigned GET Redirect | **IMPLEMENTED** | `GET /api/v1/media/file` (300s lifetime) |
| Local Media Disk Cache | **IMPLEMENTED** | `MediaCacheService` over `MediaCacheManager` (centralized 30-day stale period / 300-object LRU, active entries pinned); deleted items are invalidated |
| Video Playback from Cache | **IMPLEMENTED** | `DriveItemScreen` downloads via `MediaCacheService().getFile` and plays the local file with `VideoPlayerController.file`; later opens reuse the entry |
| PDF Viewing from Cache | **IMPLEMENTED** | `DriveItemScreen` downloads via `MediaCacheService().getFile` and renders the local file with `pdfx` `PdfView` (swipe pages, pinch zoom); the `PdfDocument` is closed on dispose and later opens reuse the cache entry |
| Paginated Drive Sync & Checkpoints | **IMPLEMENTED** | 30-item deterministic pages; active and tombstone reads page to the short page; the shared checkpoint advances only after both reads, reconciliation and persistence; Realtime and lifecycle requests go through `DriveSyncCoordinator.syncIfChanged()` (probe invalidated, no read when unchanged, incremental sync otherwise) and concurrent requests are single-flight with at most one follow-up run |
| Drive Timeline Projection | **IMPLEMENTED** | `DriveTimelineProjection.fromItems()` derives monthly (`yyyy-MM`) and daily (`yyyy-MM-dd`) groups from local `createdAt` values; newest-first groups and items, stable ties, no filtering or data-layer access |
| Drive Timeline Date Labels | **IMPLEMENTED** | `DriveTimelineDateFormatter.formatMonth()` (`yMMMM`) and `formatDay()` (`yMMMMEEEEd`) use `intl` with the active locale; no ARB keys, catalogs or timezone conversion |
| Drive Timeline Navigation | **IMPLEMENTED** | `DriveTimelineController` (`ChangeNotifier`) starts on `days` and zooms one level at a time between `months`, `days` and `photos`; boundaries return `false` without notifying or changing the monotonic `navigationRevision`, while successful transitions return `true`, increment the revision and notify once |
| Drive Timeline Thumbnails | **IMPLEMENTED** | `DriveTimelineThumbnail` renders image/video `contentThumb` through `ProtectedNetworkImage` with `BoxFit.cover` and static audio/PDF placeholders; missing thumbnails never fall back to the original object |
| Drive Timeline Monthly Grid | **IMPLEMENTED** | `DriveTimelineMonthsView` renders non-empty `monthlyGroups` as keyed sliver sections with localized headings, dividers and the three-column thumbnail grid; cells invoke the caller's open callback |
| Drive Timeline Daily Grid | **IMPLEMENTED** | `DriveTimelineDaysView` renders non-empty `dailyGroups` as keyed sliver sections with localized weekday/date headings, dividers and the same three-column thumbnail grid; cells invoke the caller's open callback |
| Drive Timeline Photos Grid | **IMPLEMENTED** | `DriveTimelinePhotosView` renders one caller-supplied selected day with a localized weekday/date heading and a two-column grid of larger `DriveTimelineThumbnail` cells; empty groups render nothing and cells invoke the caller's open callback |
| Drive Timeline Context Preservation | **IMPLEMENTED** | `DriveTimelineContextManager` (a `ChangeNotifier`) continuously captures and restores the first visible media cell's ID and viewport-relative offset (`recordViewport`, ignoring headers) plus Photos `selectedDayKey` (`selectDay`), wraps every cell with `timeline-cell-<id>` identity across all levels, restores it after level transitions, filter changes and sync updates (incremental merges, updates/reordering, cache hydration, full refreshes, tombstones, realtime refreshes) via post-frame offset adjustment with a bounded bisection fallback (`maxRestoreAttempts` 10), invalidates stale restorations by generation and monotonic revision counters (`collectionRevision`, `contextRevision`, `userScrollRevision`, `daySelectionRevision`), skips disposed/detached managers, keeps Photos `selectedDayKey` independently of the anchor (empty sliver when missing with no unrelated fallback), and keeps the clamped position while adopting the visible viewport when an anchor disappears or is filtered out; on `DriveState.realtimeRefreshRevision` replacement when the anchor is no longer loaded and `hasMore` is true, `DriveScreenState` sequentially pages `DriveState.loadMore()` (reusing 42.15 failure/retry and stopping on recovery or exhaustion without jumping to the newest item) |
| Drive Timeline Pinch Navigation | **IMPLEMENTED** | `DriveTimelinePinchDetector` uses a transparent raw-pointer `Listener` to recognize two-or-more-pointer pinches past a configurable distance-ratio threshold (`defaultScaleThreshold = 0.2`), requests zoom-in/zoom-out at most once per gesture and resets on pointer release/cancellation; `DriveScreenState` wraps the single `CustomScrollView` with it, rejects requests through the shared transition guard while a restoration or sequential slider transition is pending, and delegates accepted transitions to `DriveTimelineController.zoomIn()`/`zoomOut()` with the existing temporal-anchor pipeline |
| Drive Timeline Level Slider | **IMPLEMENTED** | `DriveTimelineLevelSlider` renders a compact pill zoom rail with a minus button, three ordered dots (Months, Days, Photos) and a plus button, no visible labels, reads the selection directly from `DriveTimelineController.level` via `AnimatedBuilder` (no local level state), shows the active dot in bright purple and inactive dots in muted purple, disables dot and zoom input and dims while transitions run, keeps ARB-localized labels in accessibility semantics, and requests levels through `onLevelSelected` (plus/minus request the adjacent level and stop at the boundaries); `DriveScreenState` runs non-adjacent selections sequentially through controller one-level calls while waiting for each layout and `waitForRestoration()` so every intermediate transition captures and restores the temporal anchor |
| Drive Timeline Screen Integration | **IMPLEMENTED** | `DriveScreenState` owns one `DriveTimelineController` (listened in `initState`, removed + disposed in `dispose`), starts on `days`, filters with the six chips (`_selectFilter`) before `DriveTimelineProjection`, and swaps months/days/photos sliver views inside the existing `CustomScrollView` wrapped in `NotificationListener<ScrollNotification>` (`depth == 0`); it also listens to `DriveState` for collection-signature and `realtimeRefreshRevision` updates, owns one `DriveTimelineContextManager` (notified for restoration and selected-day state), the shared `timelineScrollController` and one `DriveTimelinePaginationListener` (created in `initState` and disposed with the screen), preserving and restoring context across transitions, filters and sync updates (including sequential realtime anchor recovery), with `photos` resolved from `dayGroupFor`; the scroll view is wrapped by `DriveTimelinePinchDetector` inside `RefreshIndicator`, the slider is a bottom-only safe-area `Positioned` overlay outside the scroll view with 160 px final content padding and a raised FAB, and pinch/slider callbacks share the `_timelineTransitioning || isRestoring` guard |
| Drive Timeline Automatic Scroll Pagination | **IMPLEMENTED** | `DriveTimelinePaginationListener` attaches once to the existing Timeline `ScrollController`, removes itself on `dispose`, and calls only `DriveState.loadMore()` when `extentAfter` drops below `defaultThreshold = 600` logical pixels while mounted, `hasMore` is true, `isLoadingMore` is false, no listener request is in flight and it is not failed; duplicate scroll notifications produce one request; `reevaluateAfterLayout()` reuses the same guards after initial layout, cache/network population or replacement, filter changes, synchronization/restoration updates and every successful page that increases `driveItems.length` even without `maxScrollExtent` growth, allowing pages hidden by the active filter to continue sequentially until the threshold is met or `hasMore` is false while Photos suppresses automatic continuation once its selected-day group is complete; the filtered-empty state waits until `hasMore` is false; the manual Show more control is removed and a non-interactive `ValueKey('drive-timeline-pagination-indicator')` spinner renders in a bottom sliver while loading, with shared global offsets and 30-item pages across all levels and filters |
| Drive Timeline Pagination Retry | **IMPLEMENTED** | `DrivePaginationOutcome` reports `loaded`, `failed` and `skipped` from `DriveSyncCoordinator.loadMore()` and `DriveState.loadMore()` (exceptions through `runSafe()` map to `failed`, `ResultWrapper` failures preserve `_onResultError`, no query/offset/merge/cache/sync changes); the ChangeNotifier listener records failure, stops progressive completion, preserves loaded items/context, blocks automatic requests and exposes `markFailed()`/`canRetry`/`retry()`; `DriveScreenState` shows a localized compact `TextButton.icon` retry control only while failed with `hasMore` true (disabled during active requests/exhaustion, replaced by the normal spinner while loading, cleared when `hasMore` is false); explicit retry issues exactly one `DriveState.loadMore()`, restores failure on repeated failure, never treats `skipped` as failure, and on success reevaluates group completion with the latest level/context, keeping failed state across level, pinch, slider and filter changes |
| Drive Timeline Temporal Group Completion | **IMPLEMENTED** | `DriveTimelineGroupCompletion` targets the oldest non-empty monthly/day group of the filtered projection or the Photos selected day, and compares it with the oldest item in the unfiltered `DriveState.driveItems`: same period stays incomplete, an earlier period completes it, and `hasMore == false` completes the last group; boundary-crossing items that fail the active filter still count, while filters only shape the rendered projection; `DriveScreenState` triggers completion from the pagination hooks and from level/selected-day changes, serializes `DriveState.loadMore()` calls, reevaluates after each page, stops on completion/no pages/failure/no progress without automatic retry (explicit retry resumes with latest level/context), and restores the captured temporal anchor and viewport after every page |
| Drive Timeline In-Flight Navigation Reevaluation | **IMPLEMENTED** | `DriveTimelineController.navigationRevision` increments only on successful level changes; `DriveTimelineGroupCompletion` carries the revision, and `reevaluateLatest` discards stale decisions when it changes to evaluate the latest level, projection and Photos selected-day anchor; `DriveScreenState` keeps one serialized progressive operation across zooms, lets the in-flight `DriveState.loadMore()` finish and merge once without cancellation or overlap, checks the latest boundary/hasMore before continuing, and preserves 30-item pages, offsets, filters, cache, sync and tombstone behavior |
| Incremental Tombstone Reconciliation | **IMPLEMENTED** | `v_drive_deleted_items` tombstones are deduplicated, removed from the drive/favorites lists and caches, and invalidate original/thumbnail media; realtime soft-delete UPDATEs and permanent DELETEs are batched by id and applied through `DriveState.applyTombstones`, tombstone-only bursts skip the refresh while active/reaction bursts run the change-checked incremental `syncIfChanged()` (never a full first-page refetch), in-flight IDs are buffered, and concurrent sync requests coalesce through one single-flight queue with at most one follow-up run |
| Paginated Favorites Subsystem | **IMPLEMENTED** | Dedicated 30-item `v_drive_active_items` pages filtered by `is_favorite` |
| Emoji Reactions Subsystem | **IMPLEMENTED** | `public.drive_item_reactions` + `emoji_get_or_create` |
| Profile Picture Upload | **IMPLEMENTED** | Custom R2 folder `profile/` + `user_profiles` update; backend accepts only `type: "image"` with a supported image MIME type at both presign and completion, rejecting other types/MIME types with `API-VALIDATION-001` |
| R2 Storage Deletion Cleanup | **IMPLEMENTED** | Soft deletion keeps the row, favorites/reactions and the R2 object/thumbnail for the 90-day recovery period; `retentionJob.sweepExpiredDriveTombstones` then deletes the original/thumbnail (only for keys under the item's `uploads/{partnershipId}/` prefix) and the row, re-asserting `id` + `deleted_at`, and keeps the tombstone on any R2/DB failure for retry. Wipe purges the accepted `uploads/{partnershipId}/` prefix plus member `profile/{userId}/` prefixes, and the orphan safety net stays on `retentionJob.sweepStaleOrphanObjects` (24 h) |
| Failed Upload-Completion Orphan Cleanup | **IMPLEMENTED** | PUT-to-R2-then-`/complete-upload` interruption (`media_service.dart`) leaves an object for ≤24 h; `retentionJob.sweepStaleOrphanObjects` (6-hour cadence, `ORPHAN_MAX_AGE_MS` 24 h, `uploads/` + `profile/` prefixes vs `drive_items.name` / `user_profiles.profile_pic_url`) reclaims it — no permanent orphan accumulation (todo 5.3) |
| 15 MB Upload Size Cap | **IMPLEMENTED** | Deliberate 15 MB hard cap on source files: client fast-fail pre-compression (`CompressionService.isWithinSizeLimit`, media_service.dart:54) + backend presign validation on the post-compression `size` (`env.maxUploadBytes`) — intended behavior (todo 5.4), not a defect |
| Media Thumbnail Generation | **IMPLEMENTED** | Client-side ≤320 px JPEG (`CompressionService.createThumbnail`, `FlutterImageCompress`) generated at upload for image and video drive items (videos extract their first frame with `LightCompressor.getVideoThumbnail` first), stored as a `*_thumb.jpg` object in R2 (presigned in the same batch request, best-effort) with its key in `drive_items.metadata.thumbnail` (JSONB); grid + favorites render `DriveItem.contentThumb` and show a type placeholder when it is missing — never the full-size object. Tap loads the full file |
| Video / Audio / PDF Picker Buttons in UI | **IMPLEMENTED** | Video via `image_picker.pickVideo`; audio/PDF via `file_picker` |
