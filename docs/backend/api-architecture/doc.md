# System Communication Architecture & Service Dependency Map

## Overview

This document provides a reverse-engineering analysis of the communication topology, service interaction patterns, API endpoints, backend middleware chains, external third-party integrations, and direct Supabase database access boundaries in JustUS.

---

## High-Level Communication Topology

```
                  ┌─────────────────────────────────────────────────────────┐
                  │                      Flutter Client                     │
                  └──────────┬──────────────────┬─────────────────┬─────────┘
                             │                  │                 │
              Direct RLS API │                  │ Custom Express  │ WebSocket
              (PostgREST /   │                  │ API (/api/v1)   │ Realtime
              Stored RPCs)   │                  │                 │ Channel
                             ▼                  ▼                 │
                   ┌──────────────────┐  ┌───────────────┐        │
                   │ Supabase Cloud   │  │ Node.js/      │        │
                   │ PostgreSQL /     │  │ Express       │        │
                   │ Auth Service     │  │ Backend Server│        │
                   └─────────▲────────┘  └───────┬───────┘        │
                             │                   │                │
                             │ Admin ServiceRole │                │
                             └───────────────────┼────────────────┘
                                                 │
                   ┌─────────────────────────────┼──────────────────────────────┐
                   │                             │                              │
                   ▼                             ▼                              ▼
      ┌─────────────────────────┐   ┌────────────────────────────────────────────┐
      │   Cloudflare R2 Bucket   │   │            Firebase Admin FCM API          │
      │  (Pre-signed PUT / GET) │   │           (Push Notification SDK)          │
      └─────────────────────────┘   └────────────────────────────────────────────┘
```

---

## Service Inventory & Base URLs

| Service / System | Role / Purpose | Base URL / Entry Point | Auth Mechanism |
|---|---|---|---|
| **Node.js Express Backend** | Custom API business logic, media signing, push dispatch | `https://api.justus.app/api/v1` (or local port) | Supabase JWT Bearer + HMAC Signatures |
| **Supabase Auth & Database** | Primary DB, Auth sessions, Row Level Security (RLS), Realtime WS | `https://<ref>.supabase.co` | JWT Bearer (`anon` / `authenticated` / `service_role`) |
| **Cloudflare R2 Storage** | Object storage for Drive media & Profile pictures | `https://<bucket>.<account>.r2.cloudflarestorage.com` | AWS S3 V4 Pre-signed URLs |
| **Firebase Cloud Messaging** | Mobile Push Notifications (Android/iOS) | Firebase Admin Node.js SDK v14 | Service Account Private Key JSON |

---

## Hybrid Architectural Boundary: Direct Supabase vs. Backend API

The Flutter client uses a **hybrid architecture** by design:

1. **Direct Supabase Access (PostgREST / RLS / RPC)**:
   - Used for domain CRUD operations that map directly to single tables or PostgreSQL views with strict Row-Level Security (RLS) policies.
   - **Direct Access Features**: Mood tracking (`moods`, RPC `mood_set`), Miss-You signals (`missyou`, RPC `missyou_send`), Bucket List (`bucket_items`), Game questions & answers (`game_questions`, `game_answers`, `game_question_bank`), Drive metadata & favorites (`drive_items`, `favorites`, `v_drive_active_items`, RPC `emoji_get_or_create`), Partnership acceptance (`rpc/partnership_accept`).
   - **Architectural Justification**: Eliminates backend boilerplate for simple CRUD while leveraging PostgreSQL RLS for multi-tenant isolation.

2. **Node.js Express Backend API (`/api/v1`)**:
   - Used for operations requiring elevated privileges, third-party API orchestration, HMAC signing, heavy rate limiting, or atomic domain wipes.
   - **Backend API Features**: Pre-signed media upload/download (`/api/v1/media/*`), Push notification dispatch (`/api/v1/notify/*`), Installation ID registration and revocation (`/api/v1/auth/installation-id`, `/api/v1/auth/installation-id-revoke`, `/api/v1/auth/installation-id-revoke-all`), Session binding (`/api/v1/auth/session-bind`), Account data wipe (`/api/v1/users/wipe`), Partnership cancellation acceptance (`/api/v1/partnership/cancel/accept`).

---

## Endpoints Inventory (`/api/v1`)

### 1. Media & Cloudflare R2 Endpoints

#### `POST /api/v1/media/upload-urls`
- **Controller**: `presignUploadsController` ([`media.routes.js`](file:///f:/JustUS/Backend/features/media/media.routes.js))
- **Middleware Chain**: `authenticated()` $\rightarrow$ `capability("can_media_upload")` $\rightarrow$ `limited(mediaRateLimit)` $\rightarrow$ `signed("media-upload-urls")` $\rightarrow$ `validated({ body: presignBatchSchema })`
- **Request Body**: `{ uploads: [{ id, type, filename, mimeType, size }], folder? }` with 1–10 descriptors and unique `id`s. `folder` is shared by every descriptor and allowlisted to `uploads` (default) or `profile`; any other value is rejected with `API-VALIDATION-001`, so a client cannot write objects outside the roots covered by the retention sweep and account wipe. When `folder` is `profile`, every descriptor must have `type: "image"` and a supported image MIME type (`image/jpeg`, `image/png`, `image/webp`, `image/gif`); any other descriptor is rejected with `API-VALIDATION-001`. Every descriptor's `mimeType` must also match the canonical MIME for its filename extension (`jpg`/`jpeg` → `image/jpeg`, `png`, `webp`, `gif`, `mp4`, `mov`, `avi`, `mp3`, `m4a`, `aac`, `flac`, `ogg`, `wav`, `pdf`); an unknown extension, a missing extension or a mismatch is rejected with `API-VALIDATION-001` before any URL is signed.
- **Behavior**: Validates the accepted partnership once for `uploads` (profile uploads need none), then presigns each descriptor through the shared `createUploadUrl()` workflow with the existing MIME, size and `can_upload_large` checks. `createUploadUrl()` calls `validateUpload()`, which independently enforces the folder/type matrix (`profile` → `image` only; `uploads` → `image`, `video`, `audio`, `file`), the per-type MIME include-list (`file` accepts only `application/pdf`), the canonical extension → MIME pair and the maximum size, so a caller cannot bypass the schema-level checks. A descriptor that fails (for example a large thumbnail without the capability, or a MIME/extension mismatch caught at presign time) does not invalidate the others.
- **Response**: `{ success: true, results: [{ id, success: true, uploadUrl, filename, expiresIn } | { id, success: false, error: { code, message } }] }`; results are matched by the client-supplied `id`, and the request itself is `200` even when individual descriptors fail.
- **External Dependencies**: AWS S3 SDK / Cloudflare R2 API generating pre-signed `PUT` URLs.

#### `POST /api/v1/media/complete`
- **Controller**: `completeUploadController` ([`media.routes.js`](file:///f:/JustUS/Backend/features/media/media.routes.js))
- **Middleware Chain**: `authenticated()` $\rightarrow$ `capability("can_media_upload")` $\rightarrow$ `limited(mediaRateLimit)` $\rightarrow$ `signed("media-complete")` $\rightarrow$ `validated({ body: completeSchema })`
- **Behavior**: If `kind === "profile"`, updates `user_profiles.profile_pic_url` without enqueuing any notification. Profile completion accepts only `type: "image"` with a supported image MIME type and rejects anything else with `API-VALIDATION-001` independently of presigning, so a video, audio file, PDF or unknown MIME cannot be registered as a profile picture. If `kind === "drive"`, validates `uploads/{partnershipId}/...` scope and calls the `media_complete_drive_upload` RPC to atomically upsert `drive_items` (on UNIQUE `name`) and enqueue one idempotent `driveItemAdded` job (`idempotency_key = 'drive_item_added:' || item.id`) through the shared `notification_outbox_enqueue` RPC for the accepted partner using `user_profiles.display_name` resolved server-side; if `notification_enqueued` is true, wakes `notificationWorker.js` asynchronously and returns `{ success: true, item, notification_enqueued }` without waiting for FCM. The flag lets the client log whether the partner notification was actually enqueued for that upload. The optional body `uploadId` (1–64 chars) is forwarded into the outbox payload for correlation and removed from the stored `drive_items.metadata`; `media.drive_complete` logs it with the item id, enqueue flag, outbox job id and RPC duration.

#### `GET /api/v1/media/file`
- **Controller**: `redirectToSignedDownloadController` ([`media.routes.js`](file:///f:/JustUS/Backend/features/media/media.routes.js))
- **Middleware Chain**: `authenticated()` $\rightarrow$ `limited(mediaRateLimit)` $\rightarrow$ `validated({ query: fileQuerySchema })`
- **Behavior**: Routes `uploads/{partnershipId}/...` keys strictly to `drive_items.name` / `drive_items.metadata.thumbnail` (verifying `drive_items.partnership_id` matches the key and the caller is a member of that accepted partnership) and `profile/{userId}/...` keys strictly to `user_profiles.profile_pic_url` (matching owner ID; owner or accepted partner only). Keys outside exact 3-segment `uploads/` and `profile/` formats are rejected. Generates an S3/R2 pre-signed download URL and responds with HTTP 302 redirect.

#### `POST /api/v1/media/delete`
- **Controller**: `deleteMediaController` ([`media.routes.js`](file:///f:/JustUS/Backend/features/media/media.routes.js))
- **Middleware Chain**: `authenticated()` $\rightarrow$ `capability("can_media_upload")` $\rightarrow$ `limited(mediaRateLimit)` $\rightarrow$ `signed("media-delete")` $\rightarrow$ `validated({ body: deleteSchema })`
- **Request Body**: `{ id }` (positive integer drive item id).
- **Behavior**: Reads the `drive_items` row (`id`, `partnership_id`, `deleted_at`); idempotent (missing or already soft-deleted row → `200` no-op); rejects `403 AUTH-FAIL-004` unless the caller is a member of the item's accepted partnership; soft-deletes with an `UPDATE ... SET deleted_at` that re-asserts `id` and `partnership_id` and adds `deleted_at IS NULL`, so an existing deletion timestamp is never overwritten. It performs no physical row delete and no R2 cleanup: favorites/reactions are preserved (no cascade) and the object/thumbnail stay in R2.
- **Flutter Consumer**: `DriveRepository.deleteDriveItem(id)` → `ApiService.deleteMediaItem(id)` — replaces the old direct SQL delete; a `DB-NOT_FOUND-001` response is treated as success so optimistic deletes are not resurrected on stale retries.

---

### 2. Authentication & Device Endpoints

#### `POST /api/v1/auth/installation-id`
- **Middleware Chain**: `authenticated()` $\rightarrow$ `limited(authRateLimit)` $\rightarrow$ `signed("auth-installation-id")` $\rightarrow$ `validated({ body: updateInstallationSchema })`
- **Database Behavior**: Upserts `user_devices` table with `installation_id`, `user_id`, `locale`, `user_agent`, `last_ip`, and `notifications_enabled` when the body carries the optional toggle. Omitting `notificationsEnabled` leaves the existing value untouched.

#### `POST /api/v1/auth/installation-id-revoke`
- **Middleware Chain**: `authenticated()` $\rightarrow$ `limited(authRateLimit)` $\rightarrow$ `signed("auth-installation-id-revoke")` $\rightarrow$ `validated({ body: revokeInstallationSchema })`
- **Request Body**: `{ installationId }` (same 16–512 char constraint as the registration schema).
- **Database Behavior**: Deletes the caller's own `user_devices` row — `installation_id` **and** `user_id` must match, so a late logout can never remove a row another account has already re-registered on the same device. Idempotent (row already gone → `200`); a DB failure surfaces as `500 DB-WRITE-001` instead of a silent success.
- **Flutter Consumer**: `AuthRepository.revokeInstallationId()` → `ApiService.revokeInstallationId()`, called by `InstallationRegistrar.revokeCurrent()` as the first step of `logout()` while the JWT and binding secret still exist. Best-effort: bounded by a 5 s timeout, never blocks the local teardown, and a `401` does not re-enter the logout callback.

#### `POST /api/v1/auth/installation-id-revoke-all`
- **Controller**: `revokeOtherInstallationIds` ([`auth.routes.js`](file:///f:/JustUS/Backend/features/auth/auth.routes.js), [`auth.controller.js`](file:///f:/JustUS/Backend/features/auth/auth.controller.js))
- **Middleware Chain**: `authenticated()` $\rightarrow$ `limited(authRateLimit)` $\rightarrow$ `signed("auth-installation-id-revoke-all")` $\rightarrow$ `validated({ body: revokeInstallationSchema })`
- **Request Body**: `{ installationId }` (same 16–512 char constraint; here it is the installation id to **keep**).
- **Database Behavior**: Deletes every `user_devices` row of the caller except the one whose `installation_id` matches the body — `user_id = me AND installation_id != mine` — so the password change that triggers it stops pushes to all other devices at once while the caller's own registration survives. Durable: a deleted device cannot re-register, because the registration route is `authenticated()` and its Supabase session was already revoked. A DB failure surfaces as `500 DB-WRITE-001`.
- **Flutter Consumer**: `AuthRepository.revokeOtherInstallations()` → `ApiService.revokeOtherInstallations()`, called by `InstallationRegistrar.revokeOtherInstallations()` right after `revokeOtherSessions()` on both password writes. Best-effort (5 s cap, `401` does not re-enter the teardown, an empty local installation id skips the call); the 30-day retention sweep is the backstop.

#### `POST /api/v1/auth/session-bind`
- **Middleware Chain**: `authenticated()` $\rightarrow$ `limited(authRateLimit)` $\rightarrow$ `freshNonce("auth-session-bind")` $\rightarrow$ `validated({ body: sessionBindSchema })`
- **Behavior**: generates a fresh `binding_secret`, hashes `device_fingerprint`, upserts `session_bindings` (revoking any stale session of the same user + device first), returns `{ success, anomalies, bindingSecret }`. The secret is rotated on **every** call; the client stores it only if the response arrives, so a lost response leaves the client signing with the previous secret until `ApiService` re-binds on the resulting `SEC-AUTH-002`. It fails closed: a token without a `session_id` returns `400 API-VALIDATION-001`; a failed stale-session revocation or `session_bindings` upsert returns `500 DB-WRITE-001` and no `bindingSecret`.

#### `POST /api/v1/auth/invite-user`
- **Controller**: `inviteUserController` ([`auth.routes.js`](file:///f:/JustUS/Backend/features/auth/auth.routes.js), [`auth.controller.js`](file:///f:/JustUS/Backend/features/auth/auth.controller.js))
- **Middleware Chain**: `authenticated()` $\rightarrow$ `limited(inviteUserRateLimit)` $\rightarrow$ `signed("auth-invite-user")` $\rightarrow$ `validated({ body: inviteUserSchema })`
- **Request Body**: `{ email }` only.
- **Behavior**: `sendPartnerInviteEmail()` POSTs to the Resend API (`https://api.resend.com/emails`) and sends a plain email linking to `${APP_URL}/auth/invite`; it asks the partner to install JustUS and register autonomously. **No Auth account is created or confirmed** — the invitee's own `signUp` (password + confirmation email) is the only account-creation path. Account-only — no `partnerships` row. Rate-limited to 5/user and 10/IP per window because each call sends an email. A missing `RESEND_API_KEY` returns `500 SYS-FAIL-001`; a non-2xx Resend response returns `500 API-FAIL-001`.
- **Flutter Consumer**: `PartnershipRepository.inviteUnregisteredPartner()` → `ApiService.inviteUnregisteredPartner()`, called by `AuthState.inviteUnregisteredPartner()` from `PartnerInviteEmailDialog`.

---

### 3. Push Notification Endpoints

#### `POST /api/v1/notify/partner`
- **Controller**: `sendNotificationController` ([`notify.routes.js`](file:///f:/JustUS/Backend/features/notifications/notify.routes.js), [`notify.controller.js`](file:///f:/JustUS/Backend/features/notifications/notify.controller.js))
- **Middleware Chain**: `authenticated()` $\rightarrow$ `limited(notifyRateLimit)` $\rightarrow$ `signed("notify-send")` $\rightarrow$ `validated({ body: notifySchema })`
- **Rate limiting**: the limiter runs before `validated(...)`, so a malformed request still spends one of the per-minute user slots — deliberate, so a typo flood is throttled instead of free. `answerReminder` has no route-level limiter: its 30-minute cooldown is enforced and persisted by `notification_outbox_enqueue` (see below).
- **Behavior**: Resolves the authorized receiver synchronously, persists a durable `pending` job to `public.notification_outbox`, triggers the background outbox worker (`notificationWorker.js`) without waiting on FCM, and returns `202` (`{ success: true, queued: true, deduplicated, jobId, status }`). An accepted `answerReminder` also carries `reminderAvailableAt`, the database-derived end of its cooldown. A reminder still inside the cooldown inserts nothing and returns `429` with `SEC-BLOCK-001`, the `Retry-After` header and `error.details: { availableAt, retryAfterSeconds }`; the controller builds that response directly, so the metadata is present even when `ENABLE_ERROR_DETAILS=false`. A duplicate idempotency key still returns `202` with the original job (`deduplicated: true`), never the cooldown `429`.
- **External Dependencies**: The background worker delivers via `sendNotificationToUser(...)` and Firebase Admin SDK (`messaging.sendEachForMulticast`) from `user_devices`, retrying transient failures with exponential backoff and preserving `exhausted` rows for diagnosis.
- **Receiver authorization**: the receiver is resolved from the partnership, never from the request body — a sender without an accepted partner gets `403 AUTH-FAIL-004`; a body `receiverId` is ignored.
- **Cancellation Push Partner**: `cancellationRequested` resolves via `getCancellationPartnerId` (uses `partnership_get_cancellation_partner`); `cancellationAccepted` is dispatched directly by the acceptance endpoint via `sendNotificationToUser`.

#### `GET /api/v1/notify/reminder-cooldown`
- **Controller**: `getReminderCooldownController` ([`notify.routes.js`](file:///f:/JustUS/Backend/features/notifications/notify.routes.js), [`notify.controller.js`](file:///f:/JustUS/Backend/features/notifications/notify.controller.js))
- **Middleware Chain**: `authenticated()` only — a read, so no signature, rate limiter or body validation.
- **Behavior**: reads the latest `public.notification_outbox.created_at` for `req.user.profileId` and `notification_key = 'answerReminder'` across every delivery state, using the partial index `idx_notification_outbox_answer_reminder`. Adds the 30-minute cooldown and returns `200 { success: true, availableAt }`; `availableAt` is ISO-8601, or `null` when the sender has no reminder or the window already expired. The sender is taken exclusively from the verified token (query/body `senderId` is ignored), and the read never inserts or modifies an outbox job.
- **Flutter Consumer**: `GameRepository.fetchReminderCooldown()` → `ApiService.getReminderCooldown()`; the game screen does not call it yet.

---

### 4. User Domain Operations

#### `POST /api/v1/partnership/cancel/accept`
- **Controller/Service**: `acceptCancellation` in `features/partnership/*` ([`partnership.routes.js`](file:///f:/JustUS/Backend/features/partnership/partnership.routes.js))
- **Middleware Chain**: `authenticated()` $\rightarrow$ `limited(cancelRateLimit)` $\rightarrow$ `signed("partnership-cancel-accept")` $\rightarrow$ `validated({ body: { partnershipId } })`
- **Behavior**: Loads the cancelled row as service_role, validates the caller is the non-requester member and not expired (calls `partnership_expire_cancellations()` on expiry → `API-VALIDATION-014`), calls `partnership_cancel_accept(partnershipId, profileId)` (service_role RPC) with the caller's internal `users.id` (`req.user.profileId`, never the auth UUID), best-effort deletes `uploads/{partnershipId}/` via `deleteObjectsByPrefix` (never `profile/`), sends `cancellationAccepted` to the requester, returns `{ success: true }`. R2 failure does not roll back the DB delete.
- **Flutter caller**: `ApiService.acceptPartnershipCancellation({required int partnershipId})` posts `{ partnershipId }` to `ApiRoutes.partnershipCancelAccept` with `requireSignature: true`; `PartnershipRepository.acceptCancellation` wraps it after clearing the partnership cache.

#### `POST /api/v1/users/wipe`
- **Controller**: `wipeUserDataController` ([`user.routes.js`](file:///f:/JustUS/Backend/features/user/user.routes.js))
- **Middleware Chain**: `authenticated()` $\rightarrow$ `limited(userRateLimit)` $\rightarrow$ `signed("user-wipe")`
- **Flutter caller**: `ApiService.wipeUserData()` posts an empty JSON object with `requireSignature: true`, so a request without a valid HMAC (or with a replayed nonce) is rejected before the RPC runs.
- **Database Dependencies**: Invokes `adminSupabase.rpc("debug_wipe_couple_data", { p_user_id: userId })`.
- **Scope — developer-only**: test-data reset tool, not a production account-deletion feature. The only Flutter entry point is the wipe tile inside the `kDebugMode` block (`profile_screen.dart:289-309`), so a release build cannot reach it; the `debug_` prefix on the RPC is deliberate and documents that intent (10.17, see `docs/fixing-phase-log.md` § Item index). The route itself carries no env gate — a release-build client that called it directly would still be served.
- **R2 Cleanup**: after the RPC succeeds, `deleteUserR2Objects(userId)` resolves the accepted partnership id (`getPartnershipId(userId, { acceptedOnly: true })`) and accepted partner id (`getPartnerId(userId)`) and deletes all objects under `uploads/{partnershipId}/` (when paired), `profile/{userId}/`, and `profile/{partnerId}/` (`r2.service` `listObjectKeys` + batched `DeleteObjectsCommand`). Never touches `uploads/{userId}/` or `uploads/{partnerId}/`. A partnership- or partner-lookup read error is never swallowed: the wipe stops before deleting anything and returns `DB-READ-001` (500, retryable), because partial knowledge would leave shared or partner media in R2 while reporting success. Other cleanup failures use `SYS-FAIL-001` (DB rows are already purged; re-running the wipe retries the R2 sweep).

---

### 5. System & Health Routes

#### `GET /api/v1/ping`
- Returns `{ status: "ok" }` health check.

#### `GET /api/v1/app-version`
- Reads `data/versions/app_version.json` (via `versionService.js`) for latest app version info (`version`, `build`, `min_build`, `force_update`, `apk_url`, `changelog`, `sha256`) and minimum supported build number. Requires `version`, `apk_url`, a numeric `build` and a lowercase 64-hex `sha256`; invalid metadata fails closed.

---

## Document Status

Document created and saved to [`docs/backend/api-architecture/doc.md`](file:///f:/JustUS/docs/backend/api-architecture/doc.md).
