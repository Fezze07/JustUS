# Authentication Account Lifecycle - JustUS

## Overview

This document provides a detailed reverse-engineered analysis of the **Authentication Account Lifecycle** in the JustUS application. It covers password modifications, push installation id registration and hardware identification, logout protocols, local and realtime state cleanup, state machine transitions, and account wipe effects.

Key architectural boundaries:
- **Password Management**: `ChangePasswordScreen` re-authenticates the current password, then calls `supabase.auth.updateUser(password:)`; every other session of the account is then revoked with `SignOutScope.others`.
- **Push Device Identity**: Firebase Installation IDs (FIDs, Android/iOS) for push delivery, plus a persistent UUID fingerprint for session binding and login-risk checks, backed by PostgreSQL `user_devices` upserts and a logout-time revocation delete.
- **Logout Protocol**: Multi-stage cleanup — best-effort installation-id revoke, `FlutterSecureStorage`, `SharedPreferences`, in-memory `ApiService` headers, and Supabase Realtime channels (`RealtimeSyncService`).
- **Account Wipe**: Debug-only per-couple operation clearing application domain data (`debug_wipe_couple_data` procedure, `StorageService.clearAppCache()`, `CacheService.clearAll()`, `MediaCacheService().clear()`) while maintaining active session authentication and the partnership row.

---

## Password Change

### Implementation Analysis

- UI Screen File: [change_password_screen.dart](file:///f:/JustUS/Flutter/lib/features/auth/screens/change_password_screen.dart)
- Route: `/change-password` declared in [main.dart:142](file:///f:/JustUS/Flutter/lib/main.dart#L142) and pushed from `ProfileRelationshipSection` ([profile_relationship_section.dart:60](file:///f:/JustUS/Flutter/lib/features/settings/widgets/profile_relationship_section.dart#L60)).
- Form Controllers: `_oldController`, `_newController`, `_confirmController`.

### Current Behavior

The change-password flow is implemented end to end, client → Supabase Auth (no backend route is involved):

1. `ChangePasswordScreen` validates required/format/confirmation locally, then calls `AuthState.changePassword(currentPassword:, newPassword:)` with a loading state on the `VPButton`.
2. `AuthState.changePassword` re-authenticates the current password through `AuthSessionService.changePassword`, which calls `signInWithPassword` (fresh Turnstile token included) before changing anything. A wrong current password (`AuthException`, including `AuthApiException`) maps to `ErrorCodes.authFailCurrent` and sets `auth_currentPasswordIncorrect` on `AuthState` instead of opening the generic reauth dialog; a transient `AuthRetryableFetchException` (offline, GoTrue 5xx/429) is caught first, surfaces as `AppError.network()` (`LOCAL-NET-001`) and returns `ChangePasswordResult.failure`, not the wrong-password result. The success case likewise sets `auth_passwordUpdated`. Both messages reach the user through the global `AuthMessageHost` listener, so the screen only pops on success.
3. On success it calls `AuthRepository.changePassword` ([auth_repository.dart:96-104](file:///f:/JustUS/Flutter/lib/features/auth/auth_repository.dart#L96-L104)) → `sbClient.auth.updateUser(UserAttributes(password: …))`.
4. The write is followed by the other-session revoke (see below).
5. Failures are surfaced by `ErrorHandler`; success shows a localized snackbar and pops the screen.

The recovery flow (`ResetPasswordScreen` → `AuthState.updatePasswordNew` → `AuthSessionService.updatePasswordWithoutCurrent` → `AuthRepository.updatePasswordWithoutCurrent` ([auth_repository.dart:71-78](file:///f:/JustUS/Flutter/lib/features/auth/auth_repository.dart#L71-L78))) writes the password without a current-password check and performs the same revokes.

### Other-Session Revocation

Both password writes end with `InstallationRegistrar.revokeOtherSessions()` ([installation_registrar.dart](file:///f:/JustUS/Flutter/lib/features/auth/installation_registrar.dart)), which calls `AuthRepository.revokeOtherSessions()` ([auth_repository.dart](file:///f:/JustUS/Flutter/lib/features/auth/auth_repository.dart)) → `sbClient.auth.signOut(scope: SignOutScope.others)`, immediately followed by `InstallationRegistrar.revokeOtherInstallations()` → `AuthRepository.revokeOtherInstallations()` → `POST /api/v1/auth/installation-id-revoke-all`.

- **Why `others`, not `global`**: `SignOutScope.others` revokes every session of the account **except the one the request is issued with**, so the device that changed the password stays logged in and the SDK fires no `signedOut` event (the teardown in [Logout](#logout) is not triggered). `global` would have logged the current device out as well.
- **What it kills**: Supabase issues `DELETE FROM auth.sessions WHERE id != <current>`, so both the other refresh tokens *and* their already-issued access tokens stop working. GoTrue resolves the JWT's `session_id` on every request, so a deleted session is rejected at once (`session_not_found`) rather than at token expiry — the backend turns that into `AUTH-FAIL-001` (`401`), which is the app's normal "session gone" path.
- **Best-effort, by design**: the password is already changed when the revoke runs, so a failure here is logged and never turns a successful change into a failure:

| Failure | Behavior |
|---|---|
| Offline / DNS / SocketException | caught and logged; the user still gets the success feedback |
| Hanging request | cut off by a 5 s timeout (`sessionRevokeTimeout`), success feedback follows |
| `401` / `403` / `404` from Supabase | swallowed by the SDK itself (it treats these as "already gone") |
| No live session | the SDK sends nothing, so no revoke is attempted |

- **Push registrations die with the sessions**: after revoking the other sessions, the client keeps its **own** installation id and asks the backend to delete every *other* `user_devices` row (`POST /api/v1/auth/installation-id-revoke-all`, middleware stack `authenticated()` → `limited(authRateLimit)` → `signed("auth-installation-id-revoke-all")` → `validated({ body: revokeInstallationSchema })`, same rate-limit bucket as the logout revoke). The delete is scoped `user_id = me AND installation_id != mine`, so the caller's own pushes keep flowing. The deleted rows are **durable**: `POST /api/v1/auth/installation-id` is `authenticated()`, and the other devices' Supabase sessions are already dead, so a revoked device gets `401` and cannot re-register. The same best-effort contract applies — a failure is logged and never fails the change, and a 5 s timeout (`sessionRevokeTimeout`) bounds it.
- **Residual — push registrations survive only when the revoke-all cannot land**: if the local installation id is empty the call is skipped outright (mirroring the logout revoke's `isEmpty` guard), and an offline call or a crash between the two revokes leaves the rows in place. Those rows then stop receiving pushes only when the device itself hits a `401` (and runs the [logout revoke](#logout)), or when the retention sweep prunes them — rows whose `session_id` no longer resolves to a live session at the next sweep run, age-purged rows after `USER_DEVICE_RETENTION_DAYS`.
- **Residual — the in-memory auth marker is stale**: the re-auth `signInWithPassword` creates a *new* session on this device, and the subsequent `others` revoke deletes the older one that `AuthState._accessToken` still holds. Harmless: every authenticated request and the Realtime JWT read the live SDK session, the app persists no tokens, and the stale marker only feeds the `isLoggedIn` check.

---

## Installation ID Registration

JustUS manages push installation ids on Android and iOS, plus a persistent device fingerprint for session binding and login-risk checks.

### Installation ID Resolution by Platform

File: [installation_id_service.dart](file:///f:/JustUS/Flutter/lib/features/auth/installation_id_service.dart)

```dart
static Future<String> getInstallationId() async {
  try {
    if (supportsFcm) { // Android, iOS
      final fcm = FirebaseMessaging.instance;
      final fid = fcm.onRegistered.first
          .timeout(const Duration(seconds: 10), onTimeout: () => '');
      await fcm.register();
      final installationId = await fid;
      if (installationId.isNotEmpty) return installationId;
    }
  } catch (e) { ... }
  return '';
}
```

1. **FID (Android / iOS)**:
   - Evaluates `supportsFcm` (`Android` or `iOS`).
   - Calls `FirebaseMessaging.instance.register()` and awaits the single `onRegistered` stream (10 s timeout) for the Firebase Installation ID.
   - The `InstallationIdService.onRegistered` getter subscribes to the same stream so the backend is updated when FCM rotates the FID. Events are ignored while a logout is running (`_isLoggingOut`), so the `register()` that resolves the FID for the revoke cannot re-register the row being deleted.
2. **Device fingerprint (session binding / login risk)**:
   - `getDeviceFingerprint()` reads/generates a persistent UUID stored in secure storage (`StorageService.getOrCreateDeviceFingerprint()`), used for session binding and login-risk checks and **not** as a Firebase Installation ID.
3. **Unsupported platforms / failures (errors, timeout)**:
   - `getInstallationId()` returns `''`. Callers guard with `installationId.isEmpty` and skip registration; the backend's `min(16)` also rejects it. Explicit `deviceType` values are limited to `android`/`ios`.

### Backend Registration & Database Persistence

- Endpoint: `POST /api/v1/auth/installation-id`
- Controller: `updateInstallationId` in [auth.controller.js](file:///f:/JustUS/Backend/features/auth/auth.controller.js)
- Middleware Stack: `authenticated()`, `limited(authRateLimit)`, `signed("auth-installation-id")`, `validated({ body: updateInstallationSchema })`.

#### Database Upsert Specification
- Target Table: `user_devices` in PostgreSQL.
- Conflict Target: `installation_id` (`onConflict: "installation_id"`).
- Database Write Query:
  ```javascript
  await adminSupabase.from("user_devices").upsert(
    {
      user_id: userId,
      installation_id: installationId,
      user_agent: clientUserAgent,
      device_type: deviceType,
      last_ip: lastIp,
      session_id: req.auth?.claims?.session_id ?? null,
      ...(locale && { locale }),
      ...(typeof notificationsEnabled === "boolean" && {
        notifications_enabled: notificationsEnabled,
      }),
    },
    { onConflict: "installation_id" }
  );
  ```

- The upsert records the session that registered the installation id (`req.auth.claims.session_id`, resolved by the auth middleware) into `user_devices.session_id`. That session link is what lets the retention sweep prune rows whose session is gone even when the client-side logout revoke never lands — see [Logout](#logout) and [Notification Cleanup](#notification-cleanup). No FK constraint on the column: `auth.sessions` rows can disappear before the sweep runs, and a FK would auto-null the very pointer the sweep needs. Registrations from legacy clients without a `session_id` claim store `NULL` and fall back to the age-based purge.
- `notifications_enabled` defaults to `true`. The client sends the device-local toggle on every registration; a legacy body without it omits the column from the upsert, so the stored preference is preserved rather than reset.

#### Multi-User Device Replacement Behavior
Because `onConflict: "installation_id"` is used, if User A logs out and User B logs in on the **same physical device**:
- User B's login triggers `updateInstallationId()`.
- The `user_devices` table row matching `installation_id` is updated to set `user_id = userB.profileId`.
- This automatically transfers push notification targeting to User B.
- The same upsert overwrites `session_id` with User B's live session, so the row stays prunable but never pruned while that session is alive.

### Installation ID Revocation

The registration is removed again when the account logs out, so a device that is later handed to someone else cannot keep receiving the previous account's pushes.

- Endpoint: `POST /api/v1/auth/installation-id-revoke`
- Controller: `revokeInstallationId` in [auth.controller.js](file:///f:/JustUS/Backend/features/auth/auth.controller.js)
- Middleware Stack: `authenticated()`, `limited(authRateLimit)`, `signed("auth-installation-id-revoke")`, `validated({ body: revokeInstallationSchema })`
- Database Write Query:
  ```javascript
  await adminSupabase
    .from("user_devices")
    .delete()
    .eq("installation_id", installationId)
    .eq("user_id", userId);
  ```
- **Hard delete, not a deactivation flag**: `user_devices` has no `is_active`/`revoked_at` column and notification targeting reads every row for the user, so removing the row *is* the deactivation. Audit rows survive: `logs_api_access`, `logs_api_errors` and `logs_security_events` reference `user_devices(id)` `ON DELETE SET NULL`, so the delete nulls the pointer instead of cascading.
- **Scoped to the caller**: because `installation_id` is `UNIQUE`, an unscoped delete could remove a row another account has already re-registered on this device. The `user_id` predicate makes a late logout harmless.
- Idempotent — revoking an already-removed installation id answers `200 { success: true }`; a DB failure raises `500 DB-WRITE-001`.
- Client side: `AuthRepository.revokeInstallationId()` → `ApiService.revokeInstallationId()`, issued by `InstallationRegistrar.revokeCurrent()` (see [Logout](#logout)).

---

## Logout

The logout protocol performs a multi-layer tear-down of local credentials, storage caches, in-memory headers, and realtime WebSocket channels.

### Execution Sequence

Logout is initiated by `LogoutUtils.performLogout(context)` ([logout_utils.dart:37-47](file:///f:/JustUS/Flutter/lib/shared/utils/auth/logout_utils.dart#L37-L47)), which delegates to `AuthState.logout()` ([auth_state.dart](file:///f:/JustUS/Flutter/lib/features/auth/auth_state.dart)):

```
Logout Initiated (Profile / Partner Screen)
   │
   ├── 0. Partnership Cache Clear (PartnershipRepository.clearPartnershipCache())
   │        └── the next account cannot inherit the previous active partnership
   │
   ├── 1. Installation ID Revoke (best-effort, POST /api/v1/auth/installation-id-revoke)
   │        └── deletes this device's user_devices row before the session dies
   │
   ├── 2. Supabase Auth Sign-Out (sbClient.auth.signOut(), best-effort)
   │        └── a failure is logged; the rest of the teardown still runs
   │
   ├── 3. Checkpoint Cache Purge (CacheService.clearAll())
   │
   ├── 4. Storage & Secret Wipe (StorageService.clearAll())
   │        ├── SharedPreferences.clear()
   │        └── FlutterSecureStorage.deleteAll()
   │
   ├── 5. ApiSessionState Header Cache Reset (ApiSessionState.clearHeadersCache())
   │
   ├── 6. AuthState Memory Reset (_accessToken, _userId -> null) + PartnershipCoordinator.reset()
   │
   ├── 7. AuthState.notifyListeners()
   │        │
   │        └── Triggers RealtimeSyncScope -> RealtimeSyncService.configure(userId: null)
   │               └── RealtimeSyncConnection.unsubscribe() closes WebSocket channel
   │
   └── 8. UI Stack Replacement (ErrorHandler.navigatorKey -> pushNamedAndRemoveUntil -> LoginScreen)
```

#### Why the revoke runs first

`InstallationRegistrar.revokeCurrent()` ([installation_registrar.dart](file:///f:/JustUS/Flutter/lib/features/auth/installation_registrar.dart)) is the only network step of the teardown, so it has to run while the JWT, the HMAC binding secret and the device fingerprint are still in storage — the route is `authenticated()` + `signed()`. It is strictly best-effort and cannot affect the local logout:

`logout()` first waits (bounded by the same timeout) for any registration already in flight (`InstallationRegistrar.waitForPendingRegistrations()`), so its upsert lands before the delete, and it sets the logout flag before that wait so no new registration can start. The `register()` inside `getInstallationId()` emits an `onRegistered` event; that event is dropped by the same flag instead of recreating the row.

| Failure | Behavior |
|---|---|
| No session (`isLoggedIn` false) | skipped entirely |
| Installation id empty | skipped entirely |
| Offline / DNS / SocketException | caught and logged; teardown continues |
| Hanging request | cut off by a 5 s timeout (`deviceRevokeTimeout`), teardown continues |
| `401` after a failed refresh | reported as a `401` error result, **without** firing the active `ApiSessionState.onSessionExpired` callback — that callback *is* `logout()`, so escalating here would re-enter the teardown |

If the revoke never lands (offline logout, session already expired, app killed mid-teardown), the row stays in `user_devices` until re-registered or deleted by the retention sweep (`sweepStaleUserDevices` in `retentionJob.js`). The row's `session_id` (recorded at registration from `req.auth.claims.session_id`) is what lets the cleanup converge without the client: the sweep first calls the `device_purge_dead_sessions()` RPC, which deletes rows whose `session_id` has no `auth.sessions` counterpart left (a logout that reached GoTrue deleted it), or no counterpart still live (`not_after IS NULL OR not_after > now()`) — which is where an offline logout lands once its refresh window lapses and GoTrue removes the session. The age purge for rows whose `updated_at` predates `USER_DEVICE_RETENTION_DAYS = 30` remains the backstop for legacy registrations without a session link and for an app killed before `signOut()` ever fired — that session is still genuinely alive, so neither mechanism acts any sooner.

---

## Authentication State Lifecycle

### State Transition Graph

```
                   ┌──────────────────────────┐
                   │     UNAUTHENTICATED      │
                   └────────────┬─────────────┘
                                │ Login / Register Success
                                ▼
                   ┌──────────────────────────┐
                   │       AUTHENTICATED      │
                   └──────┬────────────▲──────┘
                          │            │
             401 Detected │            │ Token Refresh Success
                          ▼            │
                   ┌──────────────────────────┐
                   │        REFRESHING        │
                   └──────┬───────────────────┘
                          │ Refresh Failed / Both Tokens Invalid
                          ▼
                   ┌──────────────────────────┐
                   │    SESSION EXPIRED       │
                   └──────────┬───────────────┘
                               │ AuthState.logout() + reauth dialog redirect
                              ▼
                   ┌──────────────────────────┐
                   │     UNAUTHENTICATED      │
                   └──────────────────────────┘
```

### Transition Specifications

1. **Unauthenticated → Authenticated**:
   - Triggered by `AuthState.login()` or `register()`.
   - Populates `StorageService` with the username and database user id, initializes `_accessToken` from the SDK session, syncs backend session via `/auth/session-bind`, registers the installation id, and fetches active partnership status.
2. **Authenticated → Refreshing → Authenticated**:
   - Triggered when `ApiService._safeCall` receives HTTP 401.
   - Delegates to the Supabase SDK (`auth.refreshSession()`), the single refresh path; if the SDK already refreshed the live session (different token than the failed request), the redundant call is skipped.
   - The SDK updates the live session; the original request is retried with `isRetry = true`. If the refresh fails, `logout()` runs and the synthetic `"401"` code is `requiresReauth`, so the reauth dialog opens and redirects to `LoginScreen` (todo# 1.3).
3. **Authenticated → Logout → Unauthenticated**:
   - User confirms logout dialog.
   - Revokes the device installation id (best-effort), clears storage, invalidates session headers, unsubscribes Realtime channel, and replaces stack with `LoginScreen`.
4. **Authenticated → Account Wipe → Authenticated**:
   - Triggered via `ProfileState.wipeAppData()` ([profile_state.dart:139](file:///f:/JustUS/Flutter/lib/features/settings/profile_state.dart#L139)).
   - Invokes backend `POST /api/v1/user/wipe` (executing PostgreSQL procedure `debug_wipe_couple_data`).
   - Clears local caches via `StorageService.clearAppCache()` + `CacheService.clearAll()` (checkpoints) + `MediaCacheService().clear()` (media file stores).
   - **Authentication Impact**: User session and security tokens remain completely active. Only the accepted couple's domain data (both members' files, moods, game history, miss-you counts, reactions, favorites and notification logs when paired; the caller's own rows when unpaired) is erased from the database and local storage. The `partnerships` row survives.

---

## Session Effects

- **Supabase Session**: Calling `sbClient.auth.signOut()` revokes the local Supabase session.
- **HMAC Request Signing**: `StorageService.clearAll()` deletes `request_binding_secret` from `FlutterSecureStorage`. `AuthState.logout()` clears its `ApiSessionState` header cache, dropping the cached binding secret.
- **Device Fingerprint**: Cleared from `FlutterSecureStorage` during logout, forcing regeneration of a new device UUID on subsequent logins.
- **Push Registration**: `POST /api/v1/auth/installation-id-revoke` deletes this device's `user_devices` row before the session is dropped, so server-initiated pushes stop for the logged-out account. Best-effort — see [Why the revoke runs first](#why-the-revoke-runs-first).

---

## Local Storage Cleanup

Concrete inventory of storage keys cleared versus surviving during `logout()`:

### Secure Storage (`FlutterSecureStorage.deleteAll()`)

| Key Name | Description | Cleared on Logout? |
|---|---|---|
| `user_id` | Database Integer User ID | **YES** |
| `partner_id` | Database Integer Partner ID | **YES** |
| `partnership_id` | Database Integer Partnership ID | **YES** |
| `device_fingerprint` | Client Device UUID | **YES** |
| `request_binding_secret` | HMAC Signing Secret | **YES** |

### SharedPreferences (`SharedPreferences.clear()`)

| Key Name | Description | Cleared on Logout? |
|---|---|---|
| `username` | User Display Name | **YES** |
| `partner_display_name` | Partner Display Name | **YES** |
| `miss_you` | Miss You Count | **YES** |
| `bucket_list` | Cached Bucket Items | **YES** |
| `game_question` | Cached Game Question | **YES** |
| `game_history` | Cached Game History | **YES** |
| `drive_cache` | Cached Drive Items | **YES** |
| `user_profile` | Cached User Profile JSON | **YES** |
| `partner_profile` | Cached Partner Profile JSON | **YES** |
| `profile_pic_version` | Profile Picture Cache Version | **YES** |
| `recent_emojis` | Used Emoji List | **YES** |
| `mood_me` / `mood_partner` | Mood Emojis | **YES** |
| `mood_timeline` | Mood Timeline Entries | **YES** |
| `chk_*` (All Keys) | Cache Checkpoints | **YES** (`CacheService.clearAll()`) |
| `app_language_code` | Selected App Language | **NO** — device-level preference; `StorageService.clearAll()` re-persists it after `p.clear()` |

### Feature-State Cleanup on Logout

`AuthState.logout()` wipes secure storage (`FlutterSecureStorage.deleteAll()`) and SharedPreferences (`SharedPreferences.clear()`), then calls the `onClearFeatureStates` hook wired in `RealtimeSyncScope` (`realtime_sync_scope.dart`). The static active-partnership cache is dropped at the very start of `logout()` by `PartnershipRepository.clearPartnershipCache()`, the shared `PartnershipCoordinator` (canonical partnership identity/info, cancellation and both invitation lists) is reset by `logout()` itself through `PartnershipCoordinator.reset()` (also invalidating in-flight partnership refreshes), and the hook resolves and clears the Provider-held feature states — `PartnerState`, `MoodState`, `HomepageState`, `BucketState`, `GameState`, `DriveState`, `ProfileState` — so no in-memory field survives into a second account in the same process. `ProfileState.clear()` also bumps a generation counter and drops the in-flight load, so a profile fetch that completes after logout discards its state and StorageService writes instead of repopulating the previous account's data.

Two keys deliberately **survive** logout: `app_language_code` and the theme mode (`app_theme_mode`). They are user preferences, not account data, and are re-applied at the next login.

---

## Realtime Cleanup

- **Scope Management**: Managed by `RealtimeSyncScope` in [realtime_sync_scope.dart](file:///f:/JustUS/Flutter/lib/core/realtime/realtime_sync_scope.dart).
- **Logout Behavior**:
  - `AuthState.logout()` resets `_userId = null` and calls `notifyListeners()`.
  - `RealtimeSyncScope` detects the update and passes `userId: null` to `RealtimeSyncService.configure()`.
  - `RealtimeSyncService.configure()` (realtime_sync_service.dart) executes `unawaited(_connection.unsubscribe())` — closing the active WebSocket channel (`justus-sync-{userId}-{gen}`) and canceling background timers.

---

## Notification Cleanup

- **Backend Row**: `logout()` deletes this device's row from `user_devices` via `POST /api/v1/auth/installation-id-revoke` (`InstallationRegistrar.revokeCurrent()`), scoped to the logged-out `user_id`. Once the row is gone the backend has no installation id to target for that account, so server-initiated pushes stop arriving on the device.
- **Local FCM Registration**: `logout()` still does **not** call `FirebaseMessaging.instance.deleteToken()`; the FCM registration itself stays valid on the device. That is harmless for targeting — with no `user_devices` row nothing is sent — and it keeps the next login cheap, since the same FID is re-registered by the upsert. The installation id is re-registered at app start, at login, and when `InstallationIdService.onRegistered` emits, except during the logout teardown, where those events are ignored.
- **Best-Effort**: an offline (or already-expired-session) logout skips the revoke and leaves the row behind. The cleanup then converges server-side without the client: the row still carries the `session_id` of the session it registered, and `sweepStaleUserDevices` prunes rows whose session is gone or lapsed at its next run (see [Logout](#logout)). An app killed before `signOut()` is the one case that outlives both the revoke and the session prune — that session is still alive, so the row waits for the 30-day age purge.

---

## Error Handling

- **Logout Exceptions**: `AuthState.logout()` executes cleanup steps (`revokeInstallationId()`, `signOut()`, `clearAll()`, session-state `clearHeadersCache()`) sequentially without throwing errors if individual sub-tasks encounter network or storage issues, ensuring local logout completion. The revoke is additionally bounded by a 5 s timeout, and the wait for an in-flight registration is bounded by the same timeout.
- **Password Write Exceptions**: `InstallationRegistrar.revokeOtherSessions()` swallows every error (and is bounded by a 5 s timeout), so the result reported for the change itself is never influenced by the revoke. The `updateUser` failures above it are what turn into `ChangePasswordResult.failure` / `false` — and in that case no revoke is attempted at all, since the password was not written.

---

## Edge Cases

1. **Logout During Active HTTP Requests**: In-flight requests failing after `logout()` are handled by `_safeCall`. Since the SDK session and `StorageService` are already cleared, token refresh fails and no re-authentication state is modified.
2. **Account Wipe Operating Without Logout**: `ProfileState.wipeAppData()` executes database purging without touching session tokens or clearing `AuthState`, allowing seamless app usage post-wipe. The push registration survives the wipe, which is correct: the session stays active.
3. **Password Change on a Device with a Pre-existing Session**: the re-auth inside `changePassword` opens a *second* session for this same device, so the `others` revoke deletes the session the app was using before the change. Only the in-memory `AuthState._accessToken` marker is affected — requests and the Realtime JWT read the live SDK session, so nothing breaks; the marker stays non-null and only feeds `isLoggedIn`.
4. **Password Change While Other Devices Are Logged In**: those devices lose API access immediately (their `auth.sessions` rows are gone), and their `user_devices` rows are deleted at once by the revoke-all (`POST /api/v1/auth/installation-id-revoke-all`), so server-initiated pushes stop with the sessions — see [Other-Session Revocation](#other-session-revocation). If that best-effort call cannot land, they keep receiving pushes until they next hit a `401` and run the logout revoke, or until the retention sweep prunes them (dead-session rows at the next sweep run, otherwise the 30-day age window).
5. **No Session Available for the Revoke**: `updatePasswordNew` runs from a recovery deep link; when no live session exists (link opened in a client that never resolved it) the SDK sends no revoke, so the other sessions survive. The password change itself still succeeds.

---

## Files and Functions

### Flutter Frontend
- [change_password_screen.dart](file:///f:/JustUS/Flutter/lib/features/auth/screens/change_password_screen.dart): Password change UI form.
- [reset_password_screen.dart](file:///f:/JustUS/Flutter/lib/features/auth/screens/reset_password_screen.dart): Post-recovery password form (`AuthState.updatePasswordNew`).
- [installation_id_service.dart](file:///f:/JustUS/Flutter/lib/features/auth/installation_id_service.dart): Platform installation id resolution `getInstallationId()`, `getDeviceFingerprint()`.
- [logout_utils.dart](file:///f:/JustUS/Flutter/lib/shared/utils/auth/logout_utils.dart): Logout dialog and `performLogout()` helper.
- [auth_state.dart](file:///f:/JustUS/Flutter/lib/features/auth/auth_state.dart): `logout()`, `setLoginData()`, `updatePasswordNew()`, `changePassword()`.
- [installation_registrar.dart](file:///f:/JustUS/Flutter/lib/features/auth/installation_registrar.dart): `revokeCurrent()`, `revokeOtherSessions()`, `revokeOtherInstallations()`, `register()`, `waitForPendingRegistrations()`.
- [auth_session_service.dart](file:///f:/JustUS/Flutter/lib/features/auth/auth_session_service.dart): `changePassword()`, `updatePasswordWithoutCurrent()`, `signOutQuietly()`.
- [auth_repository.dart](file:///f:/JustUS/Flutter/lib/features/auth/auth_repository.dart): `updateInstallationId()`, `revokeInstallationId()`, `revokeOtherSessions()`, `revokeOtherInstallations()`.
- [storage_service.dart](file:///f:/JustUS/Flutter/lib/core/local_storage/storage_service.dart): Storage purge `clearAll()`, `clearAppCache()`.
- [cache_service.dart](file:///f:/JustUS/Flutter/lib/core/local_storage/cache_service.dart): Checkpoint cache purge `clearAll()`.
- [realtime_connection.dart](file:///f:/JustUS/Flutter/lib/core/realtime/realtime_connection.dart): Channel teardown `unsubscribe()`, lifecycle.
- [realtime_sync_service.dart](file:///f:/JustUS/Flutter/lib/core/realtime/realtime_sync_service.dart): Facade `configure()`, `dispose()`.
- [profile_state.dart](file:///f:/JustUS/Flutter/lib/features/settings/profile_state.dart): `wipeAppData()`.

### Backend Node.js
- [auth.controller.js](file:///f:/JustUS/Backend/features/auth/auth.controller.js): Installation id registration `updateInstallationId()`, revocation `revokeInstallationId()`, other-device revocation `revokeOtherInstallationIds()`.
- [user.controller.js](file:///f:/JustUS/Backend/features/user/user.controller.js): Data wipe controller.

---

## Database Objects

- **Table `user_devices`**: PostgreSQL table storing `user_id`, `installation_id`, `user_agent`, `device_type`, `last_ip`, `locale`, `session_id` (the `auth.sessions` row that registered the installation id; nullable, no FK — the dead-session sweep reads it). Primary conflict target: `installation_id`. No active/revoked flag: deactivation is a row delete, and the `logs_api_access` / `logs_api_errors` / `logs_security_events` foreign keys are `ON DELETE SET NULL`.
- **Function `device_purge_dead_sessions`**: SECURITY DEFINER RPC invoked by the retention job, deletes `user_devices` rows whose `session_id` no longer resolves to a live `auth.sessions` row (gone, or past its `not_after`). Backend-only: revoked from PUBLIC/anon/authenticated, granted to postgres and service_role.
- **Procedure `debug_wipe_couple_data`**: Stored procedure executed during account wipe to erase user domain records.

---

## Implementation Status

| Feature / Lifecycle Stage | Implementation Status | Notes |
|---|---|---|
| Change Password Flow | **IMPLEMENTED** | Re-authenticates the current password, then `updateUser(password:)`; every other session is revoked with `SignOutScope.others` and every other `user_devices` row with `POST /api/v1/auth/installation-id-revoke-all` (both best-effort, 5 s cap) |
| FCM Mobile Installation ID Registration | **IMPLEMENTED** | `InstallationIdService` & `POST /api/v1/auth/installation-id` |
| Device Fingerprint (session binding / login risk) | **IMPLEMENTED** | Uses persistent UUID device fingerprint (not push) |
| Installation ID Reassignment | **IMPLEMENTED** | Database `upsert` on conflict `installation_id` |
| Local Storage Purge on Logout | **IMPLEMENTED** | Clears `FlutterSecureStorage` and `SharedPreferences` |
| Realtime Teardown on Logout | **IMPLEMENTED** | Unsubscribes WebSocket channel via `RealtimeSyncScope` |
| In-Memory State Provider Cleanup | **IMPLEMENTED** | `onClearFeatureStates` hook wired in `RealtimeSyncScope` resets the seven provider singletons, including `PartnerState`; `logout()` also empties both invitation lists |
| Installation ID Unregistration | **IMPLEMENTED** | `InstallationRegistrar.revokeCurrent()` → `POST /api/v1/auth/installation-id-revoke` (best-effort, 5 s cap) |
| Other-Device Push Registration Revocation on Password Write | **IMPLEMENTED** | `InstallationRegistrar.revokeOtherInstallations()` → `POST /api/v1/auth/installation-id-revoke-all` (best-effort, 5 s cap) |
| Stale Registration Cleanup (dead-session + age) | **IMPLEMENTED** | `sweepStaleUserDevices` → `device_purge_dead_sessions()` RPC (rows whose session is gone/lapsed die at the next run) + `USER_DEVICE_RETENTION_DAYS = 30` age purge as fallback |
| Account Wipe (Debug Data Erase) | **IMPLEMENTED** | `debug_wipe_couple_data` procedure |
