# Push Notifications (FCM + Local Notifications) — JustUS

## Overview

JustUS delivers partner-to-partner push notifications using **Firebase Cloud Messaging (FCM)** for delivery via Firebase Installation IDs (FIDs) plus the **Firebase Admin SDK** on the backend to multicast messages, with **flutter_local_notifications** for custom foreground rendering and stable notification IDs on Android/iOS.

The system operates in three OS presentation modes:

1. **Foreground** (Android/iOS): the Dart `FirebaseMessaging.onMessage` handler re-localizes and renders a local notification via `flutter_local_notifications`.
2. **Background / killed** (Android/iOS): the OS system tray renders the notification built from the FCM `notification` field, using the icon/channel metadata declared in the Android manifest and the server-localized title/body.
3. **Background isolate handler** (`main.dart`): registered with `@pragma('vm:entry-point')` for data-only messages — **currently unreachable with the production payload** because the backend always includes a `notification` field (F-PN3).

Because the toggle is device-local, the backend cannot filter it from the FCM payload alone. A fresh install has no stored `notifications_enabled` key, and `StorageService.getNotificationsEnabled()` defaults to `false`, so the installation registers as disabled until the user explicitly enables notifications; an explicitly stored `true`/`false` is preserved. Enabling from the toggle runs the shared permission-aware flow below: a granted OS permission stores ON and syncs the backend, while denial keeps the preference `false` and skips sync. Each installation row stores `user_devices.notifications_enabled` (default `true`), mirrored on every registration from the device preference; `fetchUserDevices` only selects rows where it is `true`, so a disabled device is never targeted in any app state. This is deliberately preferred over data-only payloads, whose background delivery iOS does not guarantee.

**Two localization passes** exist:

1. **Server-side** (`notification.utils.js`): the per-device `locale` stored in `user_devices` selects localized title/body from a `LOCALIZATIONS[locale]` map.
2. **Client-side** (`notification_service.dart`): in foreground, the `notificationKey` is resolved against `LanguageHelper.appLoc` (ARB strings), so the notification text follows the in-app language preference.

The client path wins in foreground; the server path matters only for the system-tray background/killed rendering.

Twelve event types are defined: `requestAccepted`, `missyou`, `moodUpdated`, `answerSubmitted`, `answerReminder`, `newQuestion`, `driveItemAdded`, `reactionAdded`, `bucketItemAdded`, `cancellationRequested`, `cancellationDeclined`, `cancellationAccepted`. Most are sent fire-and-forget after a successful Supabase mutation via `unawaited(notifyPartnerOnce(...))`; `driveItemAdded` and `cancellationAccepted` are enqueued by the backend, and `answerReminder` is sent from the game screen's bell instead.

---

## The Pipeline

```
Feature actions (HTTP client or backend triggers):
  └─ POST /api/v1/notify/partner (JWT + HMAC + rate limit 12/min; answerReminder 1/30 min in the outbox RPC)   notify.routes.js
        └─ sendNotificationController (returns 202 queued immediately)                        notify.controller.js
              └─ dispatchNotification(type='partner', senderId)                               notification.service.js
                    ├─ resolveNotificationTarget → partnership_get_accepted_partner(senderId) notification.service.js
                    ├─ enqueueNotification → notification_outbox_enqueue RPC          notificationOutbox.service.js
                    └─ triggerNotificationWorker() (non-blocking microtask wakeup)            notificationWorker.js

Cooldown read (any authenticated device):
  └─ GET /api/v1/notify/reminder-cooldown (JWT; sender from token)   notify.routes.js
        └─ getReminderCooldownController → latest answerReminder created_at + 30 min, or null   notify.controller.js

Background outbox worker (started/stopped by Backend/index.js lifecycle, 5s poll + immediate wakeup):
  └─ notification_outbox_claim(worker_id, limit, lease_seconds)   [PostgreSQL FOR UPDATE SKIP LOCKED + expired-lease recovery]
        └─ sendNotificationToUser(receiverId, type, key, params)  notification.service.js
              ├─ fetchUserDevices → isDeliverableDevice filter
              ├─ group fids by device.locale ('en' default)
              ├─ per-locale batch ≤ 500 fids
              │     └─ sendMulticastNotification(buildFcmMessage)
              │           - localizes title/body (LOCALIZATIONS)
              │           - android: priority high, apns: priority 10
              │           - in-attempt transient retry up to 3x (500ms * attempt)
              ├─ deleteInvalidInstallations(userId, post-delivery)
              ├─ logs_notifications + notification.delivery_summary
              └─ outcome handling (notificationOutbox.service.js):
                    ├─ delivered / no_devices / skipped_unconfigured / invalid-FID-only → status='sent'
                    └─ throw or 0 delivered with transient failure:
                          ├─ attempts < max_attempts → status='pending' + exponential backoff (5s * 2^(attempts-1), cap 5m)
                          └─ attempts >= max_attempts → status='exhausted' + logError('notification.outbox_exhausted')
Receiver device (FCM delivery):
  ├─ Foreground (Android/iOS): onMessage → showRemoteMessage
  │     ├─ localize via LanguageHelper.appLoc (notificationKey, params)
  │     └─ _notifications.show(id: stable hash, payload: jsonEncode(data))
  └─ Background / Killed (Android/iOS): OS system tray renders
       └─ uses server-localized title/body from the FCM `notification` field
```

---

## Platform Support

| Platform | FID source | `device_type` stored | Foreground rendering | Background/killed rendering | Push functional? |
|---|---|---|---|---|---|
| Android | `FirebaseMessaging.instance.register()` → `onRegistered` | `android` | ✅ `flutter_local_notifications` on channel `justus_channel` | ✅ OS system tray (`default_notification_channel_id=justus_channel`) | **Yes** |
| iOS | `FirebaseMessaging.instance.register()` → `onRegistered` | `ios` | ✅ `flutter_local_notifications` (Darwin) — sole foreground renderer (FCM presentation off) | ✅ OS system tray | **Yes** (minor issues) |
| Web | `FirebaseMessaging.instance.register()` → `onRegistered` | `web` | ❌ early return on `kIsWeb` (`notification_service.dart:118,185`) | ❌ no service worker | **No** (F-PN2) |
| Windows | persistent UUID fingerprint | — (never registered) | Plugin configured, never triggered by FCM | No FCM | **No** |
| macOS | `''` (empty string) | — (never registered) | Plugin configured, never triggered by FCM | No FCM | **No** |
| Linux | `''` (empty string) | — (never registered) | Plugin configured, never triggered by FCM | No FCM | **No** |

- `Firebase.initializeApp` runs only on Android/iOS/web (`main.dart:54-67`). On Linux `DefaultFirebaseOptions.currentPlatform` throws `UnsupportedError` (`firebase_options.dart:32-35`).
- `supportsFcm` is `defaultTargetPlatform == android || ios || kIsWeb` (`installation_id_service.dart`).
- The backend treats a device as deliverable only when it has an `installation_id` and `device.device_type` is `android`, `ios`, or `web` — or missing entirely (`isDeliverableDevice`, `notification.service.js:39-45`). Desktop devices are never registered at all: `InstallationRegistrar.register()` skips them client-side, and the backend rejects the empty string returned by unsupported platforms via `min(16)` (`auth.schemas.js`).

**Desktop note**: Windows/macOS/Linux never receive remote push notifications by design. `flutter_local_notifications` Windows/Linux/Darwin settings exist but no code path ever calls `showNotification` on those platforms.

---

## Lifecycle States

### Foreground (app in focus)

`FirebaseMessaging.onMessage` fires (`notification_service.dart:93-101`) → `showRemoteMessage(message)`:

1. Read `message.data['notificationKey']` (e.g. `moodUpdated`).
2. Decode `message.data['params']` (JSON string → `Map<String, dynamic>`).
3. Resolve ARB string via `_localizeNotification(key, params)`; an unknown key falls back to the server-localized `data['title']`/`data['body']`.
4. Render with `_notifications.show(id: _notificationId(message), payload: jsonEncode(data))`.

On iOS the OS presentation is disabled (`alert: false, badge: false, sound: false`), so only the app's local notification renders in the foreground.

### Background / Killed (app not in focus)

The FCM payload always carries a `notification` field (`buildFcmMessage`), so Android/iOS render a system-tray notification using the server-localized title/body and the Android manifest default channel/icon metadata.

`_firebaseMessagingBackgroundHandler` (`main.dart:13-34`) returns immediately when `message.notification != null` (`main.dart:15-16`) → no custom Dart rendering occurs in this state.

### Background isolate handler (data-only messages)

`@pragma('vm:entry-point')` handler intended for data-only messages:

```
message.notification != null → return (line 15-16)
WidgetsFlutterBinding.ensureInitialized()
Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform)  (try/catch)
LanguageHelper.initFromSystemLocale()
NotificationService().initLocalNotifications(isBackground: true)
NotificationService().showRemoteMessage(message, isBackground: true)
```

**Unreachable with the current backend** — the backend always sends `notification` (F-PN3).

---

## Installation ID Registration

### Installation ID acquisition (`installation_id_service.dart`)

| Platform | Value | Length | Validation (schema: 16–512) |
|---|---|---|---|
| Android/iOS/Web | Firebase Installation ID (FID) | ~variable | ✅ |
| Windows | `getOrCreateDeviceFingerprint()` UUID | 36 | ✅ but never registered (guard skips desktop) |
| macOS/Linux | `''` (empty string) | 0 | ❌ rejected by `min(16)`; never sent (client-side `isEmpty` guard) |

`onRegistered` stream is empty on non-FCM platforms; `getDeviceFingerprint()` powers session binding and login-risk checks separately.

### Registration triggers (Flutter)

| Trigger | Location | Guard | Notes |
|---|---|---|---|
| App startup with a session | `installation_registrar.dart` | `register()` | Skips desktop entirely |
| Successful login | `installation_registrar.dart` | `register()` | Same guard as startup; skips desktop |
| FID change | `installation_registrar.dart` | `installationId.isNotEmpty && isLoggedIn && !isLoggingOut` | Re-registers the new FID; events emitted during logout are dropped |
| App resume / locale change | `installation_registrar.dart` | `register(locale:)` via `syncLocale()` | Debounced 500 ms; sends the app locale, not the system locale |
| Notification toggle | `profile_screen.dart`, `personal_onboarding_screen.dart` | `NotificationService.applyNotificationToggle()` + `syncNotificationPreference()` | Enabling checks OS permission via `ensureNotificationPermission()` and requests it only on the user's toggle action; only a granted result stores the pref ON and re-registers so the backend mirrors it. Denial forces the pref and toggle OFF and skips backend sync. The `onRegistered` event produced by that explicit FID lookup is deduplicated; calls are single-flight, and a second tap while one registration is pending re-sends the latest stored value after it settles |
| **Logout** | `installation_registrar.dart` (`revokeCurrent()`) | `isLoggedIn && installationId.isNotEmpty` | Waits for an in-flight registration, then deletes the row; `onRegistered` events are dropped while the logout is running |

### Backend upsert — `POST /api/v1/auth/installation-id`

`updateInstallationId` (`auth.controller.js`):

```js
assertDbSuccess(await adminSupabase.from("user_devices").upsert(
  {
    user_id, installation_id, user_agent, device_type, last_ip,
    session_id,
    ...(locale && { locale }),
    ...(typeof notificationsEnabled === "boolean" && {
      notifications_enabled: notificationsEnabled,
    }),
  },
  { onConflict: "installation_id" }
));
```

- `installation_id` is `UNIQUE` — if an installation id is registered by a different user, the `user_id` of the existing row is overwritten (a device transfer reassigns ownership).
- `device_type` is inferred from `x-client-user-agent`/`user-agent` when the body omits it.
- `notificationsEnabled` is optional (`auth.schemas.js`); the repository always sends the current device preference. When a legacy client omits it, the column is left untouched, so an upsert never flips a disabled device back on. Because the body carries an absolute value, replaying the same registration is idempotent; `AuthState.syncNotificationPreference()` (delegating to `InstallationRegistrar`) serializes toggle-driven registrations so two rapid taps cannot land out of order.
- Route chain: `authenticated()` → `limited(authRateLimit)` → `signed("auth-installation-id")` → `validated({body})` (`auth.routes.js`).

`authRateLimit`: `{ipMax: 20, userMax: 10, window: 60_000 ms}`.

### Backend revocation — `POST /api/v1/auth/installation-id-revoke`

Registration is undone on logout, so a device that is later handed to another account cannot keep receiving the previous account's pushes.

`revokeInstallationId` (`auth.controller.js`):

```js
await adminSupabase
  .from("user_devices")
  .delete()
  .eq("installation_id", installationId)
  .eq("user_id", userId);
```

- Route chain: `authenticated()` → `limited(authRateLimit)` → `signed("auth-installation-id-revoke")` → `validated({body: revokeInstallationSchema })` (`auth.routes.js`), sharing `authRateLimit`.
- **Row delete, not a flag**: `user_devices` has no `is_active`/`revoked_at` column and `fetchUserDevices` reads every row for the user, so removing the row is the deactivation. The `logs_api_access` / `logs_api_errors` / `logs_security_events` FKs are `ON DELETE SET NULL`, so audit rows survive the delete.
- **Scoped by `user_id`**: `installation_id` is `UNIQUE`, so an unscoped delete could drop a row another account has already re-registered on this device.
- Idempotent — a missing row answers `200 { success: true }`; a DB failure raises `500 DB-WRITE-001`.
- Client side: `AuthRepository.revokeInstallationId()` → `ApiService.revokeInstallationId()`, called by `InstallationRegistrar.revokeCurrent()` as step 0 of `logout()`, while the JWT/binding secret still exist. It is best-effort (5 s cap, errors swallowed) and its `401` path deliberately does not fire `ApiService.onSessionExpired`, which would re-enter `logout()`. `logout()` first lets any registration already in flight settle (bounded by the same timeout) and drops `onRegistered` events while the logout is running, so the FCM `register()` that resolves the FID for the revoke cannot re-upsert the row it is about to delete.
- Unrevoked stale rows (e.g. offline logout, session expiration, or a password-change revoke-all that could not land) converge through the periodic retention job (`sweepStaleUserDevices` in `retentionJob.js`). Every registration records the session that created it (`user_devices.session_id`, from `req.auth.claims.session_id`), so the sweep first runs the `device_purge_dead_sessions()` RPC to delete rows whose session is gone from `auth.sessions` or past its `not_after` — those cases die at the next sweep run instead of waiting out the window — then the age purge (`updated_at` older than `USER_DEVICE_RETENTION_DAYS = 30`) as the fallback for sessionless registrations and for app kills before `signOut()`.
- The local FCM registration is **not** deleted (`FirebaseMessaging.deleteToken()` is never called): with no row the backend has nothing to target, and the next login re-registers the same FID via the upsert.

### Backend other-device revocation — `POST /api/v1/auth/installation-id-revoke-all`

A password change kills every *other* session of the account ([account-lifecycle — Other-Session Revocation](../features/authentication/account-lifecycle/doc.md#other-session-revocation)), and the `user_devices` rows must die with them: otherwise a stolen or abandoned device keeps receiving the account's pushes until it 401s or ages out.

`revokeOtherInstallationIds` (`auth.controller.js`):

```js
await adminSupabase
  .from("user_devices")
  .delete()
  .eq("user_id", userId)
  .neq("installation_id", installationId);
```

- Route chain: `authenticated()` → `limited(authRateLimit)` → `signed("auth-installation-id-revoke-all")` → `validated({body: revokeInstallationSchema })` (`auth.routes.js`), sharing `authRateLimit`.
- **Keeps the caller's own row**: the `installation_id` in the body is the one to keep, so the device changing the password does not lose its pushes.
- **The delete is durable**: the registration route is `authenticated()`, and the other devices' Supabase sessions were already revoked by `signOut(scope: others)`, so a deleted device cannot re-register — its requests answer `401`.
- Idempotent and fail-safe: nothing to delete answers `200 { success: true }`; a DB failure raises `500 DB-WRITE-001`.
- Client side: `AuthRepository.revokeOtherInstallations()` → `ApiService.revokeOtherInstallations()`, called by `InstallationRegistrar.revokeOtherInstallations()` immediately after `revokeOtherSessions()` on both password writes (`changePassword`, `updatePasswordNew`). Best-effort like the logout revoke: 5 s cap, errors swallowed, `401` does not re-enter the teardown, and an empty installation id skips the call — the retention sweep above is the backstop (session-linked prune at the next run, 30-day age purge as fallback).

---

## Endpoint Contract — `POST /api/v1/notify/partner`

### Route (`notify.routes.js:24-33`)

```js
router.post("/partner",
  ...chain(
    authenticated(),
    limited(notifyRateLimit),               // {ipMax: 30, userMax: 12, window: 60_000 ms}
    signed("notify-send"),
    validated({ body: notifySchema })
  ),
  sendNotificationController);
```

`partner` is the only notification type. An unknown type such as `POST /api/v1/notify/nonexistent` is not routed at all and answers `404 API-NOT_FOUND-001`; there is no `/:type` catch-all. A body `receiverId` is ignored on this route: the receiver always comes from the partnership, and a sender without an accepted partner fails closed with `403 AUTH-FAIL-004`.

The route is HMAC-signed (`signed("notify-send")`) and the client sets `requireSignature: true` in `ApiService.notifyPartner()`, so a stolen JWT alone cannot dispatch pushes and a captured request cannot be replayed (the nonce is consumed). Fire-and-forget is unaffected: a signing failure is caught by `notifyPartnerOnce` and logged, exactly like any other delivery failure.

### Validation (`notify.schemas.js`)

```js
notifySchema = z.object({
  notificationKey: z.string().min(1).max(80),
  params: z.record(z.string()).optional(),
  receiverId: z.number().int().optional(),
});
```

### Behavior table

| Scenario | HTTP | Error code | Client-side effect |
|---|---|---|---|
| Unauthenticated | 401 | `AUTH-FAIL-002` | Silently ignored (fire-and-forget) |
| Missing/invalid signature | 401 | `SEC-AUTH-002` | Silently ignored (fire-and-forget) |
| Reused nonce | 429 | `SEC-BLOCK-001` | Silently ignored (fire-and-forget) |
| Rate limited (13th in window) | 429 | `SEC-BLOCK-001` | Silently ignored |
| Invalid payload (missing/empty `notificationKey`) | 400 | `API-VALIDATION-001` | Silently ignored |
| Sender without an accepted partner | 403 | `AUTH-FAIL-004` | Silently ignored |
| Unknown path (e.g. `/notify/nonexistent`) | 404 | `API-NOT_FOUND-001` | Not called (client only uses `/notify/partner`) |
| Valid request accepted for async delivery | 202 | — | Enqueued in `notification_outbox`; returns `{ success: true, queued: true, deduplicated, jobId, status: 'pending' }` without waiting for FCM |
| Accepted `answerReminder` | 202 | — | Same body plus `reminderAvailableAt`, the database-derived end of the 30-minute cooldown |
| `answerReminder` inside its 30-minute cooldown | 429 | `SEC-BLOCK-001` | `Retry-After` header and `error.details: { availableAt, retryAfterSeconds }`; built in the controller, so visible even with `ENABLE_ERROR_DETAILS=false` |
| Receiver has no registered device / FCM unconfigured | 202 (HTTP) | — | Handled asynchronously by the outbox worker; logged (`no_devices` / `skipped_firebase_not_configured`) and marked `sent` without retrying |
| Cooldown lookup with an active reminder | 200 | — | `{ success: true, availableAt }`, where `availableAt` is the latest `answerReminder` `created_at` + 30 minutes |
| Cooldown lookup with no reminder or an expired window | 200 | — | `{ success: true, availableAt: null }` |

### Cooldown synchronization — `GET /api/v1/notify/reminder-cooldown`

```js
router.get("/reminder-cooldown",
  ...chain(authenticated()),
  getReminderCooldownController);
```

The sender is taken exclusively from the verified token (`req.user.profileId`); a `senderId` in the query string or body is ignored, so one account can never read another's cooldown. `getReminderCooldown()` reads the latest `public.notification_outbox.created_at` where `sender_id = me` and `notification_key = 'answerReminder'` — every delivery state counts, and the partial index `idx_notification_outbox_answer_reminder` backs the lookup — then returns that timestamp + 30 minutes while it is still in the future, otherwise `null`. The endpoint is read-only (no outbox job is created or changed), sets no `Retry-After`, and does not reuse the POST notification limiter. `ApiService.getReminderCooldown()` parses `availableAt` into a `DateTime?`; `GameRepository.fetchReminderCooldown()` exposes it.

---

## Backend Dispatch & Durable Outbox

`notification.service.js` (target resolution, enqueue orchestration & FCM delivery), `notification.utils.js` (message building + FCM batching), `notificationOutbox.service.js` (persistence, outcomes & backoff), and `notificationWorker.js` (background polling & lifecycle):

1. **`resolveNotificationTarget(type='partner', body, senderId)`** (`notification.service.js`)
   - Resolves the receiver through RPC `partnership_get_accepted_partner(target_user_id=senderId)` (`partnershipUtils.js`) for accepted partnerships.
   - If `getPartnerId` returns null and `notificationKey === 'cancellationRequested'`, falls back to `getCancellationPartnerId(senderId)` via `partnership_get_cancellation_partner`.
   - `type === 'partner'` → receiver is the active or cancellation partner; otherwise the sender must have an accepted partner and `receiverId` must equal it. The receiver is taken from the partnership, never from the body, so a partnerless sender is rejected synchronously with `403 AUTH-FAIL-004` before any outbox row is written.

2. **Durable Outbox (`public.notification_outbox`, `notification_outbox_enqueue`, `notification_outbox_claim`, `notificationOutbox.service.js`, `notificationWorker.js`)**
   - `dispatchNotification(...)` inserts a durable `pending` job through the backend-only SQL RPC `notification_outbox_enqueue(p_receiver_id, p_sender_id, p_type, p_notification_key, p_payload, p_idempotency_key, p_max_attempts, p_next_attempt_at)` and invokes `triggerNotificationWorker()` without blocking the HTTP response. The RPC is the single enqueue implementation shared with `media_complete_drive_upload()`. A NULL `idempotency_key` always creates a new job (so `missyou` taps remain distinct); a duplicate key returns the existing job with `deduplicated = true` instead of inserting.
   - For `answerReminder`, the RPC is also the persistent cooldown gate: it requires a non-null sender, takes a sender-scoped `pg_advisory_xact_lock` (so concurrent same-sender requests serialize while other senders stay independent), and reads the latest `created_at` for that sender and key across every delivery state (`pending`, `processing`, `sent`, `exhausted`). A reminder younger than 30 minutes returns `{ cooldown: true, available_at }` and inserts nothing; an accepted reminder stores the post-lock `clock_timestamp()` in `created_at` and returns `available_at = created_at + 30 minutes`. An existing idempotency key is resolved before the cooldown check, so a replay still returns its original job even inside the window. The partial index `idx_notification_outbox_answer_reminder` on `(sender_id, created_at DESC)` backs the lookup. `dispatchNotification` wakes `notificationWorker.js` only when a new job was inserted — never for a cooldown rejection or an idempotency duplicate.
   - `notificationWorker.js` is started with the server in `Backend/index.js` (`startNotificationWorker()`) and drained/stopped cleanly on `SIGTERM`/`SIGINT` (`stopNotificationWorker()`). On startup and every 5 s poll tick (plus non-blocking microtask wakeups while running), `claimOutboxBatch` invokes the backend-only SQL RPC `notification_outbox_claim(p_worker_id, p_limit, p_lease_seconds)`.
   - The RPC first recovers expired `processing` rows (`locked_until <= now()`) whose worker crashed—re-queueing rows below `max_attempts` (default 5) and marking rows at/above `max_attempts` as `exhausted`—and then atomically claims up to `p_limit` due rows using `FOR UPDATE SKIP LOCKED`, incrementing `attempts` and setting a 60 s lease (`locked_by`, `locked_until`). Completion/failure updates filter by `(id, status='processing', locked_by)` so a stale stalled worker cannot overwrite another worker's lease.
   - Failed attempts schedule exponential backoff (`5_000 * 2^(attempts - 1)` ms capped at `300_000` ms) until `attempts >= max_attempts`, when the row transitions to `exhausted` (with `exhausted_at`, `last_error`, and `last_result` preserved in Postgres for diagnosis) and logs `notification.outbox_exhausted`. Both HTTP exceptions and all-device transient FCM failures (`delivered === 0` with `failed > invalidInstallationsRemoved`) trigger backoff retries; permanent outcomes (`deviceCount === 0`, `configured === false`, or invalid-FID-only cleanups) mark the row `sent`.
   - Delivered (`sent`) rows are purged by the retention job's `sweepSentNotifications()` once `updated_at` is older than `NOTIFICATION_OUTBOX_RETENTION_DAYS` (optional env var, default 30 days; runs on startup and every 24 h). `pending`, `processing` and `exhausted` rows are never deleted.

3. **`sendNotificationToUser(...)`** (`notification.service.js`) — shared delivery service invoked by the outbox worker (and direct internal callers).
   - `fetchUserDevices(userId)` (`:31-42`): selects `installation_id, device_type, locale` where `notifications_enabled = true` and the row has a non-null installation id, then filters via `isDeliverableDevice` (drops empty/`windows`/`macos`/`linux`). A device whose owner turned the toggle off is therefore excluded in every app state, including background/killed.
   - FIDs grouped by `device.locale || 'en'` in `groupByLocale` (`notification.utils.js:214-224`) — per-locale messages.
   - Delivery in batches of `FCM_BATCH_SIZE = 500` via `deliverToBatches` (`notification.utils.js:272-293`).
   - Retry loop: 3 attempts, `500ms * attempt` backoff, only for transient errors; permanent invalid-FID codes abort immediately (`sendBatchWithRetry`, `notification.utils.js:226-241`).
   - `configured` flag from the FCM response; if Firebase admin is not initialized the loop aborts with status `skipped_firebase_not_configured`.
   - Post-send: `deleteInvalidInstallations(userId, ...)` removes the caller's rows whose installation id returned an invalid-FCM error (`:43-57`).

3. **`buildFcmMessage(...)`** (`notification.utils.js:153-198`)
   - `localizeNotificationText(notificationKey, params, locale)` via the server `LOCALIZATIONS` map (`notification.utils.js:32-132`, fallback locale `'en'`).
   - Output: FCM multicast message containing:
     - `notification: {title, body}` — used by the OS for background/killed rendering.
     - `data` — `{type, title, body, source: 'justus-backend', notificationId, notificationKey, params, senderId}`.
     - `android: {priority: 'high'}`, `apns: {headers: {'apns-priority': '10'}, payload: {aps: {alert, sound: 'default'}}}`, `webpush` block.
   - **No `aps.badge`**: iOS badge counts are unused — the app has no clear-badge path, so a fixed value would stick at that number. The client's `badge: true` presentation option is inert without a badge value.
   - `notificationId` = `` `${Date.now()}-${Math.random().toString(36).slice(2, 10)}` `` — unique per dispatch.

4. **Logging**: `logNotification` → `logs_notifications` (statuses: `no_devices`, `sent`, `partial`, `skipped_firebase_not_configured`); `logInfo` → `notification.delivery_summary` with delivered/failed/invalid-removed counts. Drive uploads carry their client `uploadId` in the outbox `payload`: `notification.outbox_enqueued`, `outbox_sent`, `outbox_retry_scheduled` and `outbox_exhausted` log it as `upload_id`, and `notification.delivery_summary` repeats it, so one upload's enqueue → delivery can be filtered end to end. Other notification sources log `upload_id: null`.

### Invalid installation id cleanup

- `INVALID_FID_CODES = { messaging/invalid-recipient, messaging/installation-id-not-registered }` (`notification.utils.js:4-7`).
- Cleanup is scoped by `user_id` **and** `installation_id`: the FIDs come from that caller's `fetchUserDevices`, and `installation_id` is `UNIQUE`, so an unscoped delete could drop the row another account has since re-registered on the same device.

---

## Notification Types

| # | Key | Event source | Triggering mutation | Params sent | ARB keys | Implemented |
|---|---|---|---|---|---|---|
| 1 | `requestAccepted` | PartnershipRepository | `acceptPartnerRequest` after RPC `partnership_accept` (`partnership_repository.dart:101-104`) | `{partnerName}` | `notif_requestAccepted_title/body({partnerName})` | PARTIALLY IMPLEMENTED |
| 2 | `missyou` | MissYouRepository | `sendMissYou` after RPC `missyou_send` (`missyou_repository.dart:12-15`) | `{partnerName}` | `notif_missyou_title/body({partnerName})` | PARTIALLY IMPLEMENTED |
| 3 | `moodUpdated` | MoodRepository | `updateMood` after RPC `mood_set` (`mood_repository.dart:15-21`) | `{partnerName, emojiChar}` | `notif_moodUpdated_title/body({partnerName})` — emoji param unused | PARTIALLY IMPLEMENTED |
| 4 | `answerSubmitted` | GameRepository | `submitAnswer` after `game_answers` upsert (`game_repository.dart:51-54`) | `{partnerName}` | `notif_answerSubmitted_title/body({partnerName})` | PARTIALLY IMPLEMENTED |
| 5 | `answerReminder` | GameRepository | Game screen bell, only while the user has answered and the partner has not (`game_state.dart`) | `{partnerName}` | `notif_answerReminder_title/body({partnerName})` | IMPLEMENTED |
| 6 | `newQuestion` | GameRepository | `fetchNewGameQuestion` when `game_get_or_create_question` returns `created = true` (`game_repository.dart`) | `{}` (no name) | `notif_newQuestion_title/body` (no params) | PARTIALLY IMPLEMENTED |
| 7 | `driveItemAdded` | Backend (`mediaWorkflow.service.js`) | Enqueued atomically by `media_complete_drive_upload` on `POST /media/complete` (`idempotency_key = drive_item_added:<id>`) | `{partnerName}` (backend resolves from `user_profiles.display_name`) | `notif_driveItemAdded_title/body({partnerName})` | IMPLEMENTED |
| 8 | `reactionAdded` | DriveRepository | `addReaction` after `drive_item_reactions` upsert (`drive_repository.dart:224-245`) | `{partnerName, emojiChar}` | `notif_reactionAdded_title/body({partnerName, emojiChar})` | PARTIALLY IMPLEMENTED |
| 9 | `bucketItemAdded` | BucketRepository | `addBucketItem` after `bucket_items` insert (`bucket_repository.dart:49-52`) | `{partnerName}` | `notif_bucketItemAdded_title/body({partnerName})` | PARTIALLY IMPLEMENTED |
| 10 | `cancellationRequested` | PartnershipRepository | `requestCancellation` after `partnership_request_cancel` RPC success; resolved via `getCancellationPartnerId` (row cancelled) | `{partnerName}` | server + client localized (EN/IT) | IMPLEMENTED |
| 11 | `cancellationDeclined` | PartnershipRepository | `revertCancellation` after `partnership_cancel_revert` (partner decline or requester restore) — normal partner path | `{partnerName}` | server + client localized (EN/IT) | IMPLEMENTED |
| 12 | `cancellationAccepted` | Backend (accept endpoint) | After `partnership_cancel_accept` deletes the row | `{partnerName}` | server + client localized (EN/IT) | IMPLEMENTED |

- All sends are fire-and-forget (`unawaited(notifyPartnerOnce(...))`) and never surface failures to the feature mutation (`base_repository.dart:185-226`). `notifyPartnerOnce` now inspects the returned `ResultWrapper` instead of assuming success: a 2xx logs `accepted/queued` (or `deduplicated` when the backend reports `deduplicated: true`) and never claims FCM delivery, a `GenericError` logs `rejected` with the HTTP status, backend error code, `request_id` and message, and a `NetworkError` logs a dedicated `network failure` line. No notification is retried client-side and the sender gets no feedback that delivery failed.
- **No payload carries an explicit destination**: `MainShellState` maps each `notificationKey` to a tab (tap handling section below).
- **No duplicate suppression**: each send yields a distinct notification with a unique server `notificationId`.

### Per-type notes

- **`requestAccepted`**: fired from `acceptPartnerRequest` (rpc), a UI-triggered accept. The request *creation* (`invite`) and **rejection do not notify** — the architecture doc (F11) records the rejection asymmetry.
- **`missyou`**: no throttling client-side; holding the miss-you button queues one `notifyPartnerOnce` per `sendMissYou` RPC success — the 12/min user rate limit is the only cap.
- **`moodUpdated`**: `emojiChar` is passed in params but the ARB body `notif_moodUpdated_body({partnerName})` does not interpolate it, and the server template omits it too — the emoji payload is effectively unused in both localization passes.
- **`answerReminder`**: user-triggered from the game screen's bell, which is enabled only while the active question is waiting (`hasAnswered && !partnerAnswered`) and no sender cooldown is active. The client gate is global per sender, not per question; the backend enforces one reminder per 30 minutes per sender entirely inside `notification_outbox_enqueue`, so concurrent requests, other backend instances and restarts cannot bypass it. An accepted send returns `202` with `reminderAvailableAt`; a repeat inside the window inserts nothing and returns `429 SEC-BLOCK-001` with `Retry-After` and `error.details: { availableAt, retryAfterSeconds }`. `GameState` applies both timestamps to `_reminderAvailableAt` and persists them per authenticated user through `StorageService`; `GET /notify/reminder-cooldown` restores/corrects the value at startup and on a genuine foreground resume (never during an ordinary Realtime refresh), and a `null` or expired value clears it. The success snackbar uses `game_reminderSent`.
- **`newQuestion`**: the only type sent with **no** `partnerName`; the ARB body is parameter-less (`È disponibile una nuova domanda.` / `A new question is available.`). Fired on `fetchNewGameQuestion` only when `game_get_or_create_question` actually creates the `game_questions` row (`created = true`); a partner's client that discovers the row (via `created = false`, Realtime insert, or cold-start read) returns the existing question without notifying.
- **`reactionAdded`**: the only type whose ARB body uses two params (`{partnerName}`, `{emojiChar}`); rendered with the actual reaction emoji.

---

## Client Rendering

### `NotificationService.init()` (`notification_service.dart:40-102`)

1. `initLocalNotifications()`.
2. `setForegroundNotificationPresentationOptions()` with the API defaults (`alert/badge/sound: false`) for Android/iOS non-web (`:46-49`) — on iOS the FCM foreground presentation is suppressed so the app's local notification is the only renderer.
3. Launch payload detection: `getNotificationAppLaunchDetails()` → if `didNotificationLaunchApp`, store `_pendingPayload` and push the payload to `_onNotificationTapController` after a 500 ms delay (`:51-67`).
4. FCM tap listeners: `FirebaseMessaging.onMessageOpenedApp` stores and emits the tap payload (`:70-75`); `getInitialMessage()` recovers the payload that launched the app from an FCM notification, stores it in `_pendingPayload` and emits it after a 500 ms delay (`:77-85`).
5. Foreground handler registered once: `FirebaseMessaging.onMessage.listen(showRemoteMessage)` (`:93-101`).

`init()` performs technical setup only and never triggers an OS notification permission prompt on Android or iOS. `requestNotificationPermission()` (`:378-393`) calls `FirebaseMessaging.instance.requestPermission()` on web/Android/iOS and returns `true` only for `authorized` or `provisional` (any error returns `false`); on desktop it returns `true` without prompting. `ensureNotificationPermission()` (`:395-413`) checks `getNotificationSettings()` first: Android/iOS return `true` without prompting when the status is already `authorized`/`provisional`, otherwise request permission on the user action; web/desktop return `true` without querying FCM, matching `effectivelyEnabled()`. The shared `applyNotificationToggle()` flow (`:415-427`) used by `ProfileScreen` (and reused by Personal Onboarding) stores ON and invokes the sync callback only when permission is granted; denial forces the stored preference to `false` and skips sync; disabling never requests permission and still syncs.

### `initLocalNotifications({isBackground})` (`:117-181`)

- `kIsWeb` → no-op.
- Wire formats: `AndroidInitializationSettings('ic_notification')`, `DarwinInitializationSettings(requestAlertPermission: false, requestSoundPermission: false, requestBadgePermission: false)` (initialization never prompts on iOS/macOS), `LinuxInitializationSettings(defaultActionName: 'Open notification')`, `WindowsInitializationSettings(appName: 'JustUS', appUserModelId: 'com.justus.app', guid: ...)`.
- `_notifications.initialize(onDidReceiveNotificationResponse: (r) => _onNotificationTapController.add(r.payload))`.
- Android: creates channel `justus_channel` / `'JustUS Notifications'` / `importance: Importance.high` — only when NOT in a background isolate (`:159-180`). No permission request is issued (no Android `requestNotificationsPermission()` call, no Darwin permission flags), so background-handler initialization is non-prompting as well.

### `showRemoteMessage(message, {isBackground})` (`:183-204`)

1. `kIsWeb` → no-op.
2. Load locale from `SharedPreferences` (`LanguageHelper.storageKey = 'app_language_code'`), else `initFromSystemLocale()`.
3. `resolveNotificationContent(message)`: if `notificationKey` is present → `_localizeNotification(key, params)`; an unknown key falls back to `data['title']/['body']`, then to `(title: 'JustUS', body: '')`.
4. If there is no key, fall back to `data['title']/['body']` or `message.notification`; if either text is missing → silently return (notification not shown).
5. `_notifications.show(id: _notificationId(message), payload: jsonEncode(message.data))`.

### `_localizeNotification` (`:241-314`)

Switch over the 11 keys resolving ARB getters (e.g. `loc.notif_missyou_body(partnerName)`). Defaults for missing params: `partnerName = 'Your partner'`, `emojiChar = '❤️'`. Unknown key → `null`, so the caller uses the server title/body.

### `showNotification` (`:316-355`)

Channel `justus_channel`, `importance: high`, `priority: high` (Android); Darwin present-all options; Linux/Windows details.

---

## Tap & Deep-Link Handling

### Stream

```dart
final StreamController<String?> _onNotificationTapController = StreamController<String?>.broadcast();
Stream<String?> get onNotificationTap => _onNotificationTapController.stream;   // :36-38
```

Payloads are pushed from four places:

| Source | Location | Payload |
|---|---|---|
| `onDidReceiveNotificationResponse` (local notification tap) | `notification_service.dart:145-150` | `response.payload` from the foreground local notification |
| `getNotificationAppLaunchDetails` (app launched by a local notification) | `notification_service.dart:52-67` | `response.payload`, stored in `_pendingPayload` and emitted after 500 ms |
| `FirebaseMessaging.onMessageOpenedApp` (FCM tap from background) | `notification_service.dart:70-75` | `jsonEncode(message.data)`, stored in `_pendingPayload` |
| `FirebaseMessaging.getInitialMessage` (app launched by an FCM notification) | `notification_service.dart:77-85` | `jsonEncode(message.data)`, stored in `_pendingPayload` and emitted after 500 ms |

### Consumers

`MainShellState.initState` subscribes to `onNotificationTap` (`main_shell.dart:42`) and drains `NotificationService().consumePendingPayload()` so a payload that arrived before the shell mounted is applied on the next frame (`:43-46`). `_handleNotificationPayload` (`:55-105`) parses the payload and switches tabs:

| Payload | Destination |
|---|---|
| `tabIndex` 0–6 | that tab |
| `moodUpdated`, `/mood` | tab 2 |
| `answerSubmitted`, `answerReminder`, `newQuestion`, `/game` | tab 1 |
| `bucketItemAdded`, `/bucket` | tab 3 |
| `driveItemAdded`, `reactionAdded`, `/drive` | tab 4 |
| `missyou`, `requestAccepted`, `/homepage` | tab 0 |

A non-JSON payload is treated as a bare `notificationKey`. Unknown keys and empty payloads are ignored.

### Behavior on tap today

| Scenario | What happens |
|---|---|
| Foreground tap on local notification | `onNotificationTap` emits the payload → `MainShellState` switches to the mapped tab |
| Background tap on an FCM notification | `onMessageOpenedApp` emits the payload → `MainShellState` switches to the mapped tab |
| App launched by tapping an FCM notification | `getInitialMessage` stores `_pendingPayload`; `MainShellState` drains it and switches to the mapped tab |
| App launched by tapping a local notification | `getNotificationAppLaunchDetails` stores `_pendingPayload`; `MainShellState` drains it and switches to the mapped tab |

---

## Localization

### Pass 1 — Server (`notification.utils.js:32-151`)

`LOCALIZATIONS = { it: {...}, en: {...} }` with one entry per notification key plus a `default` entry. The per-device `user_devices.locale` (fallback `'en'` for null/unknown) selects the language; `params` are merged into the template (`p.partnerName`, `p.emojiChar`). The registered locale is the app's chosen language, not the OS locale. English is the deliberate server fallback for legacy rows whose `locale` is null or unsupported; every registration now writes `'it'` or `'en'`, so those rows switch to the app locale on their next startup/login/resume.

### Pass 2 — Client (`notification_service.dart:241-314`)

`LanguageHelper` holds a static `appLoc`, initialized from the saved `app_language_code` pref or the system locale; `_localizeNotification` maps the key to an ARB getter. Client fallback locale is `it` (`language_helper.dart:27`).

### Fallbacks

| Path | Known key | Unknown key | Unknown locale |
|---|---|---|---|
| Server | localized string | `lang.default` → `'Hai una nuova notifica'` / `'You have a new notification'` | English (`LOCALIZATIONS[locale] ? locale : DEFAULT_LOCALE`, `notification.utils.js:135-151`) |
| Client | ARB string | server `data['title']/['body']`, else `(title: 'JustUS', body: '')` | `it` |

Consequence: a key deployed server-side but not yet in the client switch shows the server-localized text in foreground (client ARB wins once the key is added). The fallback locales still differ on purpose: the app UI is Italian by default, while the server's English fallback only covers legacy rows (`locale` null/unsupported) until their next registration, when the client writes the app locale.

### Params sent but unused

- `moodUpdated.emojiChar` is passed but never interpolated in either the ARB or the server template.
- `newQuestion` sends `params: {}`, so `partnerName` defaults (`'Your partner'` / server fallback) never surface.

---

## Stable IDs & Deduplication

### Notification ID (`notification_service.dart:407-416`)

```dart
final raw = (message.data['notificationId'] ?? message.messageId)?.toString();
if (raw == null || raw.isEmpty) → in-process counter (_nextNotificationId++, wraps at 2^31)
else → _stableStringHash(raw) & 0x7fffffff   // djb2 variant, 31-bit positive
```

The server generates `notificationId` per dispatch (`Date.now()-random`), so nearly every message yields a distinct positive int → each notification is separate, and re-delivery of the *same* message would replace the previous one (same id).

### Deduplication

**No dedup exists.** Rapid identical actions (5× miss-you taps, 3× mood updates in a minute up to the rate limit) produce 5/3 distinct notifications. FCM multicast sends once per registered installation id; `sendNotificationToUser` dedups FIDs only within a single send (`new Set`).

---

## Findings

Findings use the `F-PN` prefix (Push Notifications); navigation findings use `F-N` (navigation doc), storage `F-SC`, realtime `F-RT`, state-management `F-SM`, design-system `F-DS`.

### F-PN2: Web push is non-functional (LOW)

- **WHAT**: `supportsFcm` includes web and the FID is registered, but rendering is a no-op (`initLocalNotifications` and `showRemoteMessage` both early-return on `kIsWeb`) and **no service worker** (`firebase-messaging-sw.js`) exists in `web/`, which the web SDK needs to obtain an installation id.
- **WHERE**: `installation_id_service.dart`, `notification_service.dart:118,185`, `web/index.html` (no SW registration).
- **WHY**: flutter_local_notifications does not support web; the service-worker file was never added.
- **WHEN**: Any web launch that calls `getInstallationId()`.
- **IMPACT**: If an installation id is obtained it is stored with `device_type: 'web'` and delivers server-side sends to a client that cannot render them — wasted FCM quota and stale rows; installation id retrieval itself likely fails without the SW.
- **CONFIDENCE**: HIGH.

### F-PN3: Background isolate handler is unreachable with the current payload (INFO)

- **WHAT**: `_firebaseMessagingBackgroundHandler` returns when `message.notification != null` (`main.dart:15-16`), and `buildFcmMessage` always includes a `notification` field — so the background handler never executes for production messages.
- **WHERE**: `main.dart:13-34`; `notification.utils.js:143-146`.
- **WHY**: The backend intentionally includes `notification` so the OS renders the system tray; the handler was written for data-only messages that are never produced.
- **WHEN**: Every background/killed delivery.
- **IMPACT**: None today — system-tray rendering works. The custom Dart background path (`showRemoteMessage(isBackground: true)`) is dead code.
- **CONFIDENCE**: HIGH (code-path analysis).

### F-PN4: `getNotificationAppLaunchDetails` may not detect FCM-originated launches (LOW)

- **WHAT**: The launch-details check (`notification_service.dart:52-67`) relies on flutter_local_notifications having created the launching intent. System-tray notifications rendered by FCM do not carry the plugin's extras, so `didNotificationLaunchApp` is likely false for those launches and this path pushes no payload.
- **WHERE**: `notification_service.dart:52-67`.
- **WHEN**: App launched by tapping a background/killed FCM notification.
- **IMPACT**: None in practice: `FirebaseMessaging.getInitialMessage` recovers FCM-originated launches (`notification_service.dart:77-85`), and local-notification launches are the ones the plugin reports.
- **CONFIDENCE**: LOW — depends on plugin intent-detection internals; not device-verified.

---

## Implementation Status

| Component | Status |
|---|---|
| FID acquisition (Android/iOS) | IMPLEMENTED |
| FID acquisition (web) | PARTIALLY IMPLEMENTED (FID retrieval depends on missing SW; rendering absent — F-PN2) |
| FID registration at startup (`init`) | IMPLEMENTED (gated on `supportsFcm`) |
| FID registration at login | IMPLEMENTED (same `InstallationRegistrar.register()` guard; `auth.schemas.js` also rejects the empty string via `min(16)`) |
| FID change re-registration | IMPLEMENTED (`onRegistered`) |
| Locale sync on resume / language change | IMPLEMENTED |
| Notification toggle enforcement in background/killed state | IMPLEMENTED (`user_devices.notifications_enabled`, default `true`; `fetchUserDevices` filters it, toggle re-registers via `syncNotificationPreference()`) |
| Permission-aware notification enable flow | IMPLEMENTED (`NotificationService.ensureNotificationPermission()` checks existing OS status and requests only on user action; `applyNotificationToggle()` persists ON + syncs only when granted, forces OFF and skips sync on denial, and disables without prompting; `ProfileScreen` and `PersonalOnboardingScreen` wired to the shared flow) |
| Installation id revocation at logout (`POST /auth/installation-id-revoke`) | IMPLEMENTED (best-effort row delete, scoped to the caller) |
| Other-device installation id revocation on password write (`POST /auth/installation-id-revoke-all`) | IMPLEMENTED (best-effort, keeps caller's row, every other row deleted) |
| Stale registration cleanup (dead-session prune + age fallback) | IMPLEMENTED (`device_purge_dead_sessions()` RPC via the retention job, `USER_DEVICE_RETENTION_DAYS = 30` age purge as fallback) |
| Backend `POST /notify/partner` route + zod validation | IMPLEMENTED |
| Durable notification outbox + background worker (`notification_outbox`, `notification_outbox_enqueue`, `notification_outbox_claim`, `notificationWorker.js`) | IMPLEMENTED |
| JWT auth + rate limiting (30/ip, 12/user per 60 s) | IMPLEMENTED |
| Persistent `answerReminder` cooldown (1/sender per 30 min) | IMPLEMENTED (`notification_outbox_enqueue` advisory lock + partial index; API returns `202 + reminderAvailableAt` or `429 + Retry-After`/`details.availableAt`) |
| `GET /notify/reminder-cooldown` read endpoint | IMPLEMENTED (`authenticated()`, sender from token, latest `answerReminder` `created_at` + 30 min or `null`, every delivery state) |
| Client cooldown synchronization | IMPLEMENTED (`GameState` reads the per-user `StorageService` cache, syncs via `GET /notify/reminder-cooldown`, updates from `202 reminderAvailableAt` and `429 error.details.availableAt`, clears `null`/expired values) |
| Request signing on notify endpoint | IMPLEMENTED (`signed("notify-send")` + `requireSignature: true`) |
| Partner resolution via `partnership_get_accepted_partner` RPC | IMPLEMENTED |
| Server-side localization (server map, it/en) | IMPLEMENTED |
| FCM multicast with 500-FID batching | IMPLEMENTED |
| FCM retry (3 attempts, backoff) | IMPLEMENTED |
| Invalid installation id cleanup | IMPLEMENTED (delete scoped to the caller's `user_id` + `installation_id`) |
| `notification` field for OS system-tray rendering | IMPLEMENTED |
| Client-side ARB localization (12 keys) | IMPLEMENTED (unknown keys fall back to the server text; emoji param unused for `moodUpdated`) |
| Foreground local-notification rendering | IMPLEMENTED (iOS foreground renders only the local notification) |
| Stable notification IDs (hash of server `notificationId`) | IMPLEMENTED |
| Notification tap → destination navigation | IMPLEMENTED (`onNotificationTap` listener in `MainShellState`) |
| `getNotificationAppLaunchDetails` payload consumption | IMPLEMENTED (read at launch, routes via `onNotificationTap`) |
| `FirebaseMessaging.getInitialMessage` consumption | IMPLEMENTED (read at launch, routes via `onNotificationTap`) |
| Web push rendering | NOT IMPLEMENTED (F-PN2) |
| Desktop (Windows/macOS/Linux) push delivery | NOT IMPLEMENTED (local plugin configured; no remote trigger) |
| Background isolate custom rendering | NOT IMPLEMENTED (dead code — F-PN3) |

---

## Tests

### Backend (`Backend/test/notify.routes.test.js`)

The suite exercises `POST /api/v1/notify/partner`:

1. Rejects unauthenticated requests (401, `AUTH-FAIL-002`).
2. Rejects invalid payloads (400, `API-VALIDATION-001`) — sends the legacy `{title, body}` shape, which fails the `notificationKey`-required schema.
3. Rate limit: 12 requests succeed, the 13th is blocked (429, `SEC-BLOCK-001`).
4. Route-level reminder behavior: two consecutive `answerReminder` requests both reach the controller, proving the former in-memory limiter is gone and the cooldown is owned by the database.

`Backend/test/auth.routes.test.js` covers the installation id lifecycle endpoints: the `POST /auth/installation-id-revoke` delete is asserted to be scoped by both `installation_id` and `user_id`, a DB failure surfaces `500 DB-WRITE-001`, and a malformed installation id is rejected with `400 API-VALIDATION-001`. `POST /auth/installation-id-revoke-all` is asserted to delete every row but the one whose installation id is in the body (`eq user_id`, `neq installation_id`), with the same failure and validation cases; `POST /auth/installation-id` is asserted to register the row with the caller's `session_id` so the retention sweep can prune it later, to persist `notificationsEnabled`, to leave the column untouched when a legacy client omits it, to reject the empty string with `400 API-VALIDATION-001` because it fails `min(16)`, and to sniff `device_type` from the client user-agent (ios-before-macos precedence) unless the body sends an explicit `deviceType`. The retention sweep itself (`Backend/test/retentionJob.test.js`) asserts the job calls `device_purge_dead_sessions()` and still ages out unrefreshed rows, and `supabase/test/prune_user_devices_dead_sessions.test.sql` proves the RPC keeps live/sessionless rows and deletes gone/expired-session rows.

The `sendNotificationController` is mocked in `Backend/test/notify.routes.test.js`; `Backend/test/notify.controller.test.js` directly verifies the non-blocking `202` queued response contract (`success`, `queued`, `deduplicated`, `jobId`, `status`), the `reminderAvailableAt` field on accepted reminders, and the cooldown `429` (`Retry-After`, `error.details.availableAt`/`retryAfterSeconds`, still present with `ENABLE_ERROR_DETAILS=false`). The cooldown lookup is covered in the same three suites: the route rejects an unauthenticated `GET` and passes the token's `profileId` (not a query `senderId`) to the controller; the controller returns `{ success, availableAt }` for an active window and `null` otherwise; the service returns the latest `answerReminder` expiration for that sender, ignores other senders and other notification keys, counts every delivery state, and returns `null` for an expired or missing window. `Backend/test/notification.service.test.js` covers the locale fallback (unknown/missing device locale → English), `resolveNotificationTarget`, and `dispatchNotification` persisting a `pending` `notification_outbox` row without invoking FCM synchronously, plus the `answerReminder` cooldown result (`availableAt`, no worker wake on a rejection or idempotency duplicate). `Backend/test/notificationOutbox.test.js` covers idempotency-key deduplication vs null-key preservation, the sender-scoped `answerReminder` cooldown and its idempotency precedence, concurrent claim exclusion, exponential backoff, max-attempt exhaustion with `notification.outbox_exhausted`, expired-lease recovery + stale-worker write rejection, terminal non-retry outcomes (`deviceCount === 0`, `configured === false`, invalid-FID-only), and startup/shutdown lifecycle via `startNotificationWorker()` / `stopNotificationWorker()`. `supabase/test/notification_outbox.test.sql` verifies table RLS/grants, RPC execute grants, unique idempotency index behavior, SQL `FOR UPDATE SKIP LOCKED` claiming, expired-lease recovery, and the `updated_at` trigger on Postgres. `supabase/test/notification_outbox_enqueue.test.sql` verifies the enqueue grants/defaults, NULL-key jobs, idempotency, explicit options and the `answerReminder` cooldown (sender isolation, recipient/question independence, every delivery state, the 30-minute boundary, the sender requirement and the partial index). `scripts/db/concurrency/test-notification-outbox-concurrency.sh` drives two simultaneous sessions for the same sender and asserts that exactly one reminder job is accepted (run by `scripts/db/run-sql-tests.sh` when a database is configured).

`Backend/test/notification.service.test.js` covers `deleteInvalidInstallations` against an in-memory `user_devices` table: an installation id invalidated for user A but reassigned to user B is left untouched (`user_id` scoping), the caller's own row is deleted, and an all-falsy installation id list returns `0` without querying. The scoping assertion is falsifiable — dropping the `.eq("user_id", ...)` predicate makes the first test fail. A send-path case asserts the FCM message carries `fids` and that a `messaging/installation-id-not-registered` per-message error deletes the row, while a non-dead-FID error keeps it; another asserts a row with `notifications_enabled: false` is excluded while an enabled row is sent; further send-path cases cover a transient multicast failure being retried once and then delivered, and a `configured: false` response aborting the remaining locale batches.

### Flutter

`Flutter/test/logout_installation_id_revoke_test.dart` covers the client half of the revocation: `logout()` issues the revoke **before** `signOut()`, skips it when no session or no installation id exists, and still completes the teardown when the revoke fails or never answers (bounded by the injected timeout). It also pins the logout/registration race: an `onRegistered` event delivered during the revoke produces no upsert, and a registration already in flight is awaited before the revoke. `Flutter/test/api_service_test.dart` asserts the revoke's `401` does not re-enter the `onSessionExpired` logout callback. `Flutter/test/login_installation_id_guard_test.dart` pins the registration guard: a successful login registers the installation id when FCM is supported and makes no `updateInstallationId` call on a platform where it is not; it also asserts the posted locale is the app locale when it differs from the system locale. The FID-rotation path (an `onRegistered` event during an active session) is covered in the same logout test file.

`Flutter/test/notification_service_test.dart` covers `resolveNotificationContent`: an unknown `notificationKey` uses the server `title`/`body`, and falls back to `(title: 'JustUS', body: '')` only when the server text is absent.

`Flutter/test/notification_service_permission_test.dart` mocks the local-notifications and Firebase Messaging channels to pin the prompt-free initialization contract: Android `init()` initializes the plugin, creates `justus_channel` and registers the foreground handler without `requestNotificationsPermission` or FCM `Messaging#requestPermission`; iOS `init()` sends false Darwin permission flags and skips `requestPermissions`; background `initLocalNotifications(isBackground: true)` is non-prompting and skips channel creation on both platforms; `requestNotificationPermission()` maps `authorized`/`provisional` to `true` and `denied`/`notDetermined`/`deniedPermanently` or errors to `false`, and returns `true` on desktop without prompting. It also covers `ensureNotificationPermission()` returning `true` without prompting when already authorized/provisional, requesting on not-yet-granted status and mapping denial, and returning `true` on desktop without channel calls; and `applyNotificationToggle()` saving ON + syncing when granted, forcing storage OFF with no sync when denied, and disabling without requesting permission while still syncing.

`Flutter/test/profile_screen_test.dart` covers the permission-gated Profile toggle through the shared flow: enabling requests OS permission, persists ON and syncs the backend when granted (including a repeat off→on toggle reusing the already-granted status without a second prompt), denying permission leaves toggle and storage OFF with zero backend sync calls, and the existing cooldown, rollback and `Retry-After` behavior remains intact. `Flutter/test/personal_onboarding_screen_test.dart` covers the onboarding toggle: no OS settings/permission call on mount, denied permission requests once, keeps toggle and storage OFF and skips backend sync (shows the disabled feedback), granted permission persists ON and syncs once, and Continue does not prompt or sync a second time.

`Flutter/test/notification_preference_sync_test.dart` covers the toggle sync at the `AuthState` level, and `Flutter/test/installation_registrar_test.dart` covers the same guards on the extracted collaborator (registration guards, locale dedupe, single-flight toggle sync, bounded revoke): a second `syncNotificationPreference()` while the first registration is in flight does not start a concurrent request, and once it settles one final registration is sent with the latest stored value (`[false, true]`, max one request in flight). It also verifies that the `onRegistered` event emitted during explicit FID lookup produces no duplicate request, while a later independent FID change still registers.

**Not covered**: real-platform FID acquisition, real-device OS permission prompts (the user-initiated toggle flow is covered with mocked channels in `notification_service_permission_test.dart` and `profile_screen_test.dart`), foreground/background rendering, stable-ID hashing, tap/launch detection, iOS foreground presentation (code-reviewed, not device-verified), and web behavior (F-PN2). `onNotificationTap` payload streams and `_notificationId` have no test; the foreground `onMessage` handler path is exercised through mocked channels in `notification_service_permission_test.dart`.

---

## Notes

- **Async backend delivery + client fire-and-forget**: client repository notifications remain `unawaited(notifyPartnerOnce(...))` (`base_repository.dart`) without client-side offline outbox; once a request reaches `POST /api/v1/notify/partner`, the backend persists the job to `public.notification_outbox` and the background worker delivers/retries it with exponential backoff across backend restarts. Mutation visibility continues to rely on Supabase Realtime echoes as well.
- **iOS push certificates**: the OS FCM flow (background-killed) requires APNs credentials configured in Firebase; they are assumed by the backend config and not verifiable from code.
- **`user_devices` schema**: `supabase/schemas/public/tables/user_devices.sql` is the source of truth; it contains the `locale`, `updated_at`, `session_id` and `notifications_enabled` columns.
- **Cross-doc references**:
  - Navigation: notification taps are handled by `MainShellState` (see Notification-driven navigation in `navigation/doc.md`).
  - Storage **F-SC4** (resolved): `app_language_code` is preserved across logout (`StorageService.clearAll()` re-persists it), so notification localization keeps working after re-login.
  - Architecture **F11**: partnership rejection fires no notification (functional asymmetry).
  - Realtime: mutations that trigger notifications also flow back over the channel — no double-processing arises there (realtime doc, self-echo note).