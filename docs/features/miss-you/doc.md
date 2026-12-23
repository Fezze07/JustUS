# Homepage & Miss You Functionality - JustUS

## Overview

This document provides a reverse-engineered analysis of the **Homepage** and **Miss You** subsystem in the JustUS application. It traces the full execution flow from user touch interaction on the Miss You pill button, through state management and Supabase PostgreSQL RPCs, over Supabase Realtime WebSocket broadcasts, to UI updates on the partner's device.

Additionally, this document covers the partner avatar display, shared counter calculation, caching mechanics, and the interaction between Miss You initialization and startup app version enforcement (`UpdateService`).

---

## Architecture & Component Mapping

```
┌─────────────────────────────────────────────────────────────────────────┐
│                          FLUTTER FRONTEND LAYER                         │
│  HomepageScreen • _MissYouButton • HomepageState • MissYouRepository    │
│  RealtimeSyncService • ProfileState • UpdateService                     │
└────────────────────┬───────────────────────────────▲────────────────────┘
                     │                               │
          Supabase   │                               │ Supabase Realtime
          RPC call   │                               │ Postgres Changes
                     ▼                               │ (table: missyou)
┌────────────────────────────────────────────────────┴────────────────────┐
│                             SUPABASE LAYER                              │
│  Tables: public.missyou, public.partnerships, public.user_profiles      │
│  RPC: missyou_send                                                      │
│  RLS Policies: SELECT restricted to active partnership members       │
└─────────────────────────────────────────────────────────────────────────┘
```

### Component Roles

1. **Flutter Frontend**:
   - [homepage_screen.dart](file:///f:/JustUS/Flutter/lib/features/home/screens/homepage_screen.dart): UI layout following Midnight Glass aesthetics. Renders top app bar, partner avatars, days together pill, mood display, pending bucket items, and `_MissYouButton`.
   - [homepage_state.dart](file:///f:/JustUS/Flutter/lib/features/home/homepage_state.dart): State manager maintaining `_totalMissYou`, handles cache checks (`loadWithChangeDetection`), network fetches (`fetchTotalMissYou`), and tap execution (`sendMissYou`).
   - [missyou_repository.dart](file:///f:/JustUS/Flutter/lib/features/home/missyou_repository.dart): API repository calling `sbClient.rpc('missyou_send')`, triggering push notifications (`notifyPartnerOnce`), and querying row count on `public.missyou`.
   - [missyou_realtime_handler.dart](file:///f:/JustUS/Flutter/lib/core/realtime/handlers/miss_you_realtime_handler.dart): `MissYouRealtimeHandler` subscribes to Postgres change events on `public.missyou` (wired by `RealtimeSyncService`). On `INSERT`, invokes `_homepageState.addMissYou()`. On `DELETE`, triggers `refreshFromRealtime()`.
   - [update_service.dart](file:///f:/JustUS/Flutter/lib/core/version/update_service.dart): Checks app build version against backend `/api/v1/app-version` and displays mandatory or optional update dialogs.

2. **Backend / Database Layer**:
   - `public.missyou`: PostgreSQL table storing individual "Miss You" signals. Columns: `id` (integer, PK), `partnership_id` (integer, FK to `partnerships.id`), `created_at` (timestamptz).
   - `missyou_send` RPC: PostgreSQL stored procedure that inserts a new row into `public.missyou` bound to the caller's active partnership.
   - `versionService.js`: Express service serving latest app version metadata from server JSON configuration.

---

## End-to-End Execution Trace

### Sequence Diagram

```
User A (Sender)          HomepageState         Supabase DB         Realtime WS        User B (Partner)
      │                        │                    │                  │                      │
      │ ── Taps Miss You ─────>│                    │                  │                      │
      │                        │ ── missyou_send ──>│                  │                      │
      │                        │    (RPC call)      │                  │                      │
      │                        │                    │ ── INSERT row ──>│                      │
      │                        │                    │   into missyou   │                      │
      │                        │                    │                  │ ── Realtime Event ──>│
      │                        │                    │                  │   (table: missyou)   │
      │                        │                    │                  │                      │
      │                        │                    │                  │                      ├── MissYouRealtimeHandler.handle()
      │                        │                    │                  │                      ├── addMissYou() [_totalMissYou += 1]
      │                        │                    │                  │                      └── notifyListeners() -> UI updates
```

### Detailed Component Steps

1. **User Interaction (`HomepageScreen`)**
   - File: [homepage_screen.dart:422-432](file:///f:/JustUS/Flutter/lib/features/home/screens/homepage_screen.dart#L422-L432)
   - User taps the `_MissYouButton` pill in the mood section of `HomepageScreen`.
   - `GestureDetector.onTap` executes `unawaited(hpState.sendMissYou())`. On success `HomepageState` sets `message` to `context.loc.home_missYouSent`; the screen's `StateMessageListener` mixin renders it as a confirmation SnackBar and clears the message. A tap refused by the 1.5 s debounce instead sets `home_missYouTooFast`, so a blocked tap still explains itself.

2. **State Handling (`HomepageState`)**
   - File: [homepage_state.dart:70-88](file:///f:/JustUS/Flutter/lib/features/home/homepage_state.dart#L70-L88)
   - `HomepageState.sendMissYou()` sets `_isLoading = true` and notifies listeners.
   - Invokes `MissYouRepository.sendMissYou()`.

3. **Supabase RPC Execution & Push Notification**
   - File: [missyou_repository.dart:8-16](file:///f:/JustUS/Flutter/lib/features/home/missyou_repository.dart#L8-L16)
   - Calls `sbClient.rpc('missyou_send')`.
   - The database function identifies the user's active partnership ID and inserts a new row into `public.missyou`.
   - Repository asynchronously fires a push notification request to the partner via `notifyPartnerOnce(notificationKey: 'missyou')`.

4. **Realtime Event Broadcast**
   - File: [missyou_realtime_handler.dart](file:///f:/JustUS/Flutter/lib/core/realtime/handlers/miss_you_realtime_handler.dart)
   - Supabase Realtime engine detects the `INSERT` on `public.missyou` and broadcasts the payload to subscribed client channels (`justus-sync-{userId}-{gen}`).
   - On Partner User B's device, `MissYouRealtimeHandler.handle` receives the event.
   - Evaluates relevance via `RealtimeSyncSession.isRelevantMissYou` (verifies `eventPartnershipId == partnershipId`).
   - Deduplicates the event key via `RealtimeSyncSession.markSeen` (`table:eventType:id:commitTimestamp`).
   - If event is `insert`, calls `_homepageState.addMissYou()`.

5. **Partner Device UI Update**
   - File: [homepage_state.dart:64-68](file:///f:/JustUS/Flutter/lib/features/home/homepage_state.dart#L64-L68)
   - `HomepageState.addMissYou()` increments `_totalMissYou += 1`.
   - Asynchronously persists the new total to local storage (`StorageService.saveTotalMissYou(_totalMissYou)`).
   - Calls `notifyListeners()`.
   - `_MissYouButton` re-builds seamlessly displaying the updated count badge.

---

## Miss You Button & Pulse Animation

### UI Rendering (`_MissYouButton`)

- File: [homepage_screen.dart:764-834](file:///f:/JustUS/Flutter/lib/features/home/screens/homepage_screen.dart#L764-L834)
- **Visual Design**: Glassmorphic pill with rounded corners (`BorderRadius.circular(9999)`), linear gradient (`primaryContainer` + `secondary`), subtle box shadow, and a white border.
- **Content**:
  - Animated favorite heart icon (`Icons.favorite_rounded`, color: `secondary`).
  - Localized title (`context.loc.home_nudgeTitle.toUpperCase()`).
  - Badge container displaying current count (`$count`).

### Pulse Animation

- File: [homepage_screen.dart:36-45](file:///f:/JustUS/Flutter/lib/features/home/screens/homepage_screen.dart#L36-L45)
- Managed by `_pulseCtrl` (`AnimationController`, vsync: `SingleTickerProviderStateMixin`, duration: `2 seconds`, `repeat(reverse: true)`).
- `_pulseAnim` interpolates scale from `1.0` to `1.1` using a `Curves.easeInOut` curve.
- Applied to heart icons via `ScaleTransition(scale: _pulseAnim)`.
- Runs continuously on the UI thread while `HomepageScreen` is mounted.

---

## Partner Avatar Rendering & Profile Linking

- File: [homepage_screen.dart:199-280](file:///f:/JustUS/Flutter/lib/features/home/screens/homepage_screen.dart#L199-L280)
- **Layout**: Renders two circular avatar columns (`VPUserAvatar`) connected by a central glass node (`_GlassLinkNode`) that shows the shared couple emoji, plus a gradient line.
- **Data Binding**:
  - `ProfileState` selector listens for changes to user profile picture URL, partner profile picture URL, anniversary date, and the shared couple emoji (`coupleEmojis`).
  - User avatar displays `context.loc.common_you` and user profile picture.
  - Partner avatar displays `AuthState.partnerDisplayName`, observed via `context.select` so a realtime name change rebuilds the avatar without a `ProfileState` mutation, plus the partner profile picture.
  - Images are loaded via `VPAvatar` → `ProtectedNetworkImage` (resolved signed R2 URL + auth headers, cached) with a person-icon placeholder.
- **Days Together Pill**: Below avatars, if `anniversaryDate` is set, calculates days elapsed since anniversary using `AppDateUtils.daysSince(anniversary)` and displays total days together.

---

## Counter, Concurrency & Duplicate Tap Analysis

### Shared Counter Calculation

- Total count is determined by counting total rows in `public.missyou` matching the current `partnership_id` ([missyou_repository.dart:27-32](file:///f:/JustUS/Flutter/lib/features/home/missyou_repository.dart#L27-L32)):
  ```dart
  final count = await sbClient
      .from('missyou')
      .count()
      .eq('partnership_id', partnershipId);
  ```

### Duplicate Tap & Concurrency Behavior

1. **Tap Debouncing and Request Guard**:
   - `HomepageState.sendMissYou()` rejects a tap while `isLoading` is true and ignores a second send within 1500 ms of the previous one (`homepage_state.dart:80-90`).
   - In `homepage_screen.dart:345-358`, the selector reads `(h.totalMissYou, h.isLoading)` and passes `onTap: null` to the button while `isLoading` is true (request in flight; `GestureDetector` disabled), so rapid multi-tapping cannot fire parallel `sendMissYou()` calls from this device.
   - The client-level guard is covered by unit/widget tests; the server-side RPC remains the authority for calls that do reach it.

2. **Concurrency & Database Execution**:
   - Each accepted call executes `sbClient.rpc('missyou_send')`.
   - PostgreSQL executes independent `INSERT` operations into `public.missyou`.
   - Multiple rows are inserted for accepted taps (for example from separate sessions), so the shared counter increments by the number of accepted calls.

3. **Ordering Behavior**:
   - Realtime events are received in commit order over WebSocket channel.
   - Event deduplication in `RealtimeSyncSession.markSeen` uses a composite key: `table:eventType:id:commitTimestamp`. Since each `INSERT` creates a unique row `id` and `commitTimestamp`, all legitimate tap events are processed sequentially.

---

## Caching Strategy & Offline Behavior

### Cache Pipeline

1. **Storage Service Keys**:
   - Total count: `_keyMissYouTotal = 'miss_you'` ([storage_service.dart:35](file:///f:/JustUS/Flutter/lib/core/local_storage/storage_service.dart#L35)).
   - Checkpoint: `kMissYou = 'chk_miss_you'` ([cache_service.dart:8](file:///f:/JustUS/Flutter/lib/core/local_storage/cache_service.dart#L8)).
2. **Initialization (`HomepageState.init`)**:
   - Executes `loadWithChangeDetection()`:
     - Loads cached total from `StorageService.getTotalMissYou()`.
     - Checks `CacheService.needsRefresh(kMissYou)`.
     - If refresh is required or cache is empty, fetches network total via `fetchTotalMissYou()`.
     - On successful fetch, saves count to storage and updates checkpoint timestamp.

### Offline Behavior

- If device is offline when tapping Miss You, `sbClient.rpc('missyou_send')` throws a network exception caught by `BaseRepository.tryCall()`.
- The error is wrapped into `GenericError`. `HomepageState` handles the error safely, `_isLoading` resets to `false`, and local count remains untouched.
- When network connectivity is restored, `HomepageState.init()` or pull-to-refresh syncs total count with Supabase.

---

## App Version Enforcement & Startup Check

### Version Check Pipeline

```
SplashScreen._checkAuth()
   │
   ├── AuthState.init().timeout(8s)
   │
   ├── UpdateService.checkVersionOnStartup(context)  [app-root coordinator; cached on success, retried on foreground resume after transient failure]
   │        │
   │        ├── PackageInfo.fromPlatform() -> Reads local app version & build number
   │        │
   │        ├── VersionRepository.checkAppVersion() -> GET /api/v1/app-version  (5s cap)
   │        │                                             │
   │        │                                             ▼
   │        │                                      Node.js Backend
   │        │                                      (versionService.js -> reads app_version.json)
   │        │
   │        ├── Compares localBuild vs serverBuild
   │        │     - If localBuild >= serverBuild: No action needed.
   │        │     - Errors/timeout/invalid metadata: silent, continue routing; network/timeout failures clear the cached startup future for retry.
   │        │
   │        └── Evaluates Mandatory Status:
   │              mandatory = versionInfo.forceUpdate || localBuild < versionInfo.minBuild
   │              (shows VPDialog; navigation proceeds after optional dismissal)
   │
   └── AuthNavigationUtils.determinePostAuthRouteName(context) -> pushReplacementNamed
```

### Force Update Dialog Behavior

- Files: [update_service.dart](file:///f:/JustUS/Flutter/lib/core/version/update_service.dart), [update_dialog.dart](file:///f:/JustUS/Flutter/lib/core/version/update_dialog.dart), [apk_downloader.dart](file:///f:/JustUS/Flutter/lib/core/version/apk_downloader.dart)
- Displays a `VPDialog`:
  - Title: `update_availableTitle` ("Aggiornamento disponibile! 🚀").
  - Content: `update_newVersion` and `versionInfo.changelog`.
  - **Barrier Dismissible**: `barrierDismissible = !mandatory`. If mandatory update, tapping outside the dialog will **not** dismiss it.
  - **Back gesture**: the body is wrapped in `PopScope(canPop = !mandatory)`, so the system back button is ignored for a mandatory update. Both are set, because a barrier tap pops through `Navigator.maybePop`, which `PopScope` also blocks — either one alone would not survive a later refactor of the other.
  - **Action Buttons**:
    - Optional Update (`mandatory == false`): Shows "Later" (`update_later`) and "Update Now" (`update_now`). Tapping "Later" closes dialog when idle; it is disabled while a download is in flight.
    - Forced Update (`mandatory == true`): **Hides "Later" button**. Only "Update Now" button is available.
    - Tapping "Update Now" starts the single-instance in-app streaming download (`ApkDownloader`) into `<temporaryDirectory>/apk_downloads/justus.apk` and shows percent plus downloaded/total bytes (or indeterminate progress with downloaded bytes when content length is unknown), disabling duplicate taps and keeping the dialog alive. HTTP/network failures show a localized error with Retry; partial files are deleted. Metadata `sha256` must be lowercase 64-hex (fail-closed Retry before downloading) and the downloaded file's chunked SHA-256 must match it; on mismatch the APK is deleted, never reaches the installer and a localized verification error with Retry is shown. Only a `VerifiedApk` can be passed to `ApkInstaller.install`. On Android, `AndroidApkInstaller` checks install permission, guides the user to unknown-sources settings when missing, re-checks on app resume, and launches the system installer via `com.fezze.justus.fileprovider`; denied/cancelled permission, installer failure or an incomplete/cancelled installation deletes the APK and shows a localized error with Retry while preserving session/data. Non-Android platforms use `NoopApkInstaller`. No external browser is launched.

---

## Relationship between Miss You and Version Enforcement

1. **Initialization Order**:
   - `SplashScreen._checkAuth()` runs `AuthState.init()`, then the app-scoped `UpdateService.checkVersionOnStartup(context)` (which awaits user dismissal of an optional dialog and stays up for a mandatory update; a successful startup future stays cached while transient network/timeout failures clear it so a later startup call or `UpdateGateHost`'s foreground resume retry can re-run silently; startup and Profile manual checks share one in-flight request and one prompt), then resolves the post-auth route.
   - `HomepageScreen` no longer runs an update check; once the splash navigates, Homepage's existing post-frame `_loadData()` initializes Miss You state and loads cached counts.

2. **Interaction Blocking**:
   - If a mandatory force update is triggered (`localBuild < minBuild` or `forceUpdate == true`), `UpdateService` publishes a root-level non-dismissible `VPDialog` through `UpdateGateOverlay` above the Navigator while the splash is still active, before Homepage is reached and awaiting its dismissal so no route push/replacement can bypass the gate.
   - Because `barrierDismissible = false` and no cancel/later button is rendered, the user cannot proceed through startup or reach `_MissYouButton` until the application downloads, SHA-256-verifies and hands the APK to the Android installer; denial/cancel/failure shows a localized Retryable error (real-device E2E not yet executed).

---

## Security & RLS Policies

- Table `public.missyou` is read-only for clients: `missyou_related_select` (`FOR SELECT`, `TO authenticated`) returns only rows whose `partnership_id` belongs to an **accepted** partnership of the caller (`USING (partnership_is_member(partnership_id))`, which requires `status = 'accepted'`). `authenticated` holds `SELECT` only, so direct `INSERT`/`UPDATE`/`DELETE`/`TRUNCATE` fail with `42501`.
- **Write path:** the `SECURITY DEFINER` `missyou_send()` RPC (granted to `authenticated` only) inserts the caller's row, so a client cannot forge a row into a pending/cancelled partnership or another pair.

---

## Implementation Status Matrix

| Subsystem / Feature | Status | Notes |
|---|---|---|
| Miss You Button UI & Layout | **IMPLEMENTED** | `_MissYouButton` with glassmorphic styling |
| Heart Icon Pulse Animation | **IMPLEMENTED** | 2s continuous `AnimationController` loop |
| Shared Counter Calculation | **IMPLEMENTED** | PostgreSQL row count via `missyou` table |
| Realtime Event Broadcast & Sync | **IMPLEMENTED** | `RealtimeSyncService` listens to `missyou` INSERTs |
| Partner Avatar & Days Together | **IMPLEMENTED** | `VPUserAvatar` + `AppDateUtils.daysSince()` |
| Local Storage & Cache Checkpoints | **IMPLEMENTED** | `StorageService` + `CacheService` checkpoints |
| Startup App Version Check | **IMPLEMENTED** | App-root `UpdateService.checkVersionOnStartup()` from `SplashScreen` before post-auth navigation, `GET /api/v1/app-version`; successful startup check cached, transient network/timeout failures retried on a later startup call or foreground resume via `UpdateGateHost` |
| Force Update UI Blocking | **IMPLEMENTED** | Root-level non-dismissible `VPDialog` without "Later" button, ignoring barrier/back and blocking route replacement; shared single in-flight check/one prompt; transient startup failure retry on foreground resume; in-app APK streaming download with progress/retry, SHA-256 gate before installer boundary, and Android package installer permission/launch flow with localized Retry on denial/cancel/failure (real-device E2E not yet executed) |
| Tap Debounce Protection | **IMPLEMENTED** | Client-side 1500ms debounce guard in `HomepageState.sendMissYou()` & `GestureDetector` disabled when `isLoading` |
