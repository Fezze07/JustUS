# Profile & Settings

## Overview

The **Profile & Settings** feature in JustUS manages user profile attributes (avatar photo, display name), system preferences (language/localization, notifications, theme), security actions (password change navigation, logout), app version display, and debug maintenance operations (account domain wipe).

This document provides a reverse-engineering technical analysis of the end-to-end implementation across the Flutter mobile app, Node.js/Express backend server, and Supabase PostgreSQL database.

---

## Functional Behavior

1. **Profile Image Picker & Upload**: Tapping the "Profile photo" tile in the "IDENTITY" setting group opens a camera/gallery bottom sheet (`MediaPickerService`), crops/resizes the image to max 512x512 pixels, compresses it to 80% JPEG quality, uploads it directly to Cloudflare R2 via a backend-signed PUT URL, and updates the `user_profiles` database record. The tile shows a loading spinner while the upload runs.
2. **Display Name Editing**: An "IDENTITY" setting group lets the user edit their display name (required, max 60 chars) through an edit dialog wired to `ProfileState.updateDisplayName`. Edits persist to `user_profiles`, update local caches, and propagate to partner devices in realtime.
3. **Partner Code Sharing**: Displays the user's unique partnership code with a single-tap copy action to the system clipboard.
4. **Anniversary Date Selection**: Interactive date picker allowing users to set or update their partnership anniversary date.
5. **Couple Emoji Selection**: A "Couple emoji" tile under the "CONNECTION" group shows the shared emoji and opens the reusable `EmojiPickerSheet`; a pick calls `ProfileState.updateCoupleEmojis`, which writes through the `partnership_update_couple_emojis` RPC on the active partnership, updates the in-memory value and refreshes the partnership-scoped local cache.
6. **Language & Localization Management**: Navigates to `/localization` to select between supported languages (Italian and English), persisting the preference across app restarts and dynamically switching localized string lookup.
7. **Notification Preference Toggle**: VPSettingTile switch allowing users to toggle push/local notifications on or off, persisted locally via `StorageService` (`notifications_enabled`; a missing key defaults to `true`, so fresh installs start with notifications enabled) and mirrored to `user_devices.notifications_enabled` so the backend stops targeting a disabled installation in foreground, background and terminated state. On Profile load, the screen shows a loader with no default switch value until `NotificationService.effectivelyEnabled()` (stored preference ON and OS permission authorized/provisional) resolves, so the switch always represents the real state and starts OFF whenever either condition is missing without prompting. Enabling runs the shared `NotificationService.applyNotificationToggle()` flow: it checks the OS permission via `ensureNotificationPermission()`, requests permission on the user action (including when Profile enables it before permission was ever granted), and only stores ON and syncs the backend when granted; denial forces toggle and storage OFF and skips backend sync. Backend failures roll back the stored preference and keep the cooldown/`Retry-After` behavior.
8. **Password Change Navigation**: Navigates to `/change-password` screen with current, new, and confirm password fields.
9. **Session Disconnection (Logout)**: Displays confirmation dialog and terminates the active session, clearing the SDK session, cached data, and real-time WebSocket subscriptions.
10. **App Version Display & Interactive Update Check**: Displays the live app version (`v{version}`) read from `package_info_plus` on every screen load, with no local cache. Manual update checks display an immediate inline loading spinner on the tile and footer.
11. **Account Data Wipe (Debug)**: In debug builds (`kDebugMode`), provides an operation to purge all user domain data (drive files, moods, game history, bucket items, miss-you records) from PostgreSQL, Cloudflare R2, and local storage without invalidating authentication tokens.
12. **Partnership Cancellation Request**: When paired (`AuthState.hasPartner`), a danger-styled tile above Logout opens a simple confirmation dialog and calls `partnership_request_cancel`. The couple is frozen, the partner is pushed, and the requester lands on `PartnerScreen` in the waiting state; a cooldown/error response keeps the user on Profile.
13. **Personal Onboarding**: `PersonalOnboardingScreen` is the first onboarding step. It shows a generic welcome, a prefilled editable display name, an optional profile photo (empty placeholder avatar when absent; picker → 1:1 crop → deferred R2 upload on Continue), a language selector, a Light/Dark theme selector, and a notifications ON/OFF toggle reusing the shared permission-aware flow. Continue runs validate name → save language/theme → apply notifications if enabled → upload selected photo if any → `ProfileState.completeProfileOnboarding(name)` (`profile_complete_onboarding`), and on success replaces the route with Couple Onboarding (`/onboarding/couple`). Any required-step failure stops the flow, shows the error and leaves `profileOnboardingCompletedAt` unset.
14. **Couple Onboarding**: `CoupleOnboardingScreen` is the second onboarding step. It resolves the current user's role from `AuthState.userId` against `PartnershipResponse.userIdA`/`userIdB`, shows both partner names/photos (empty avatar placeholders when a photo is missing), prefills the shared couple emoji (`EmojiPickerSheet`) and anniversary (`showThemedDatePicker`), and shows the localized partner-completed notice only when the partner's individual timestamp is non-null. Confirm validates the anniversary, calls `PartnerState.completeCoupleOnboarding` -> `partnership_complete_onboarding` (which stamps only the caller's timestamp), and on success replaces the route with the Success Screen (`/onboarding/complete`); on failure it stays on the screen and shows the error.
15. **Onboarding Success Screen**: `OnboardingCompleteScreen` shows a celebratory hero with the couple's avatars and names, the title “JustUS è pronto per voi” with its subtitle, and exactly three action cards with descriptions: “Aggiungi foto ora” opens `MainShell` on tab 4 (Drive), “Cambia il tuo mood” on tab 2 (Mood), and “Home” on tab 0 (Homepage), clearing the onboarding routes. No success timestamp/column is stored; closing the app before this screen means the next login resolves to `MainShell`.

---

## User Flow

### Profile Photo Update Flow
```
Profile Screen → Identity Group → Tap Profile photo → Camera/Gallery Picker (no resize) → Image Selected → Crop Screen (square 1:1, pinch zoom + drag, circular avatar guide)
  → Confirm → 512x512 PNG temp file (cancel discards it, no upload)
  → CompressionService (80% JPEG) → POST /api/v1/media/upload-urls (one `original` descriptor, `folder: "profile"`, signed R2 PUT URL)
  → HTTP PUT to Cloudflare R2 → POST /api/v1/media/complete (kind: 'profile')
  → UPDATE user_profiles SET profile_pic_url = filename
  → Local Storage & ProfileState Updated (user_profile + profile_pic_version)
  → MediaCacheService().invalidate(previous URL) drops the superseded file from the media cache
  → Avatar Refreshed under a new ?v=<profile_pic_version> cache key
```

### Display Name Edit Flow
```
Profile Screen → Identity Group → Tap Display name → Edit Dialog (TextField)
  → Save → ProfileState.updateDisplayName
  → UserRepository.updateDisplayName → RPC profile_update_display_name(p_display_name)
  → ProfileState updates in-memory model + StorageService caches (user_profile, username)
  → Realtime: user_profiles UPDATE → RefetchRealtimeHandler (lib/core/realtime/refetch_realtime_handler.dart)
      → clearPartnershipCache + ProfileState.loadProfile(force: true)
      → PartnerState/AuthState.refreshFromRealtime → partner device UI + storage updated
```

### Language Selection Flow
```
Profile Screen → Tap Language → LocalizationScreen
  → Select Language (e.g. English) → LanguageProvider.setLanguageCode('en')
  → SharedPreferences.setString('app_language_code', 'en')
  → LanguageHelper.setAppLocale(Locale('en')) → AppLocalizations Lookup Updated
  → notifyListeners() → MaterialApp Rebuilds UI in English
```

### Personal Onboarding Continue Flow
```
Personal Onboarding Screen → Edit/prefill Display Name, optional photo, language, theme, notifications toggle
  → tapping language/theme applies and persists immediately via LanguageProvider.setLanguageCode + ThemeProvider.setThemeMode
  → Continue → validate trimmed non-empty name (empty shows inline validation, stays on screen)
  → ensures selected language + theme are persisted (no-op if already applied)
  → if notifications toggle ON and not already applied by the toggle: NotificationService.applyNotificationToggle(true)
      → granted: store ON + sync backend; denied: force OFF and skip sync (toggle action itself applies the shared flow)
  → fresh install defaults the toggle ON and requests permission here on Continue; denial leaves notifications OFF and still continues
  → if selected photo: ProfileState.uploadProfilePhoto(croppedPath) → R2 upload + profile update; delete temp crop
      → failure returns false and stops before completion
  → ProfileState.completeProfileOnboarding(name) → RPC profile_complete_onboarding
      → ProfileState updates cached display name + profileOnboardingCompletedAt
      → failure returns false, error shown, stays on screen with completion unset
  → success → pushReplacementNamed('/onboarding/couple')
```

### Couple Onboarding Confirm Flow
```
Couple Onboarding Screen → PartnershipResponse from route/PartnerState
  → resolveTimestamps(AuthState.userId vs userIdA/userIdB)
      → user_id_1: own = coupleOnboardingUser1CompletedAt, partner = coupleOnboardingUser2CompletedAt
      → user_id_2: own = coupleOnboardingUser2CompletedAt, partner = coupleOnboardingUser1CompletedAt
  → prefill couple_emojis (default ❤️) + anniversary_date; show partner notice only when partner timestamp != null
  → Confirm → validate anniversary (inline error if missing)
  → PartnerState.completeCoupleOnboarding(partnershipId, coupleEmojis, anniversaryDate)
      → clear partnership cache → RPC partnership_complete_onboarding (stamps only caller's timestamp)
      → success: fetchPartnership() refreshes PartnerState.partnershipInfo → pushReplacementNamed('/onboarding/complete') → OnboardingCompleteScreen
      → failure: ErrorHandler.handle → stays on screen with values intact
```

### Onboarding Success Screen Actions
```
OnboardingCompleteScreen → hero with own/partner avatars + names, title "JustUS è pronto per voi" + subtitle + three action cards
  → "Aggiungi foto ora" → pushNamedAndRemoveUntil('/main', arguments: 4) → MainShell Drive tab
  → "Cambia il tuo mood" → pushNamedAndRemoveUntil('/main', arguments: 2) → MainShell Mood tab
  → "Home" → pushNamedAndRemoveUntil('/main', arguments: 0) → MainShell Homepage tab
```

### Partnership Cancellation Request Flow
```
Profile Screen (paired) → Tap "REQUEST PARTNERSHIP CANCELLATION" → Simple VPDialog
  → Confirm → PartnerState.requestCancellation(partnershipId)
  → RPC partnership_request_cancel(p_partnership_id)
  → Fire-and-forget cancellationRequested push to the partner
  → Clear partnership cache → Refresh AuthState + PartnerState
  → Snackbar profile_cancelRequestSent → pushReplacementNamed(PartnerScreen)
  → Requester waits on the cancellation card (Restore partnership available)
```
Failure (including the 24h cooldown `API-VALIDATION-013`) closes nothing and stays on Profile with the mapped error.

### Account Data Wipe Flow (Debug)
```
Profile Screen (Debug) → Tap Wipe Data → Confirmation Dialog → User Confirms
  → RealtimeSyncService.suppress() → POST /api/v1/users/wipe
  → Backend Executes RPC debug_wipe_couple_data(userId)
  → PostgreSQL deletes the accepted couple's shared rows and both members'
    user-scoped rows (an unpaired caller clears only their own user-scoped rows)
  → Backend enumerates & deletes R2 objects under profile/{userId}/ and, when paired
    (accepted partnership), uploads/{partnershipId}/ and profile/{partnerId}/ (r2.service deleteObjectsByPrefix)
  → StorageService.clearAppCache() → CacheService.clearAll() → MediaCacheService().clear() → Clear In-Memory Providers
  → RealtimeSyncService.refreshChannel() → Profile Reloaded (Empty State)
  → On failure: RealtimeSyncService.resume() → processing restored + full state refresh
```

---

## Architecture

The Profile & Settings subsystem crosses all architectural layers:

```
[ Flutter UI (ProfileScreen / LocalizationScreen / ChangePasswordScreen) ]
                               │
                [ ProfileState / LanguageProvider / AuthState ]
                               │
            ┌──────────────────┴──────────────────┐
            ▼                                     ▼
 [ Local Storage & Cache ]              [ Repositories & Services ]
(SharedPreferences / SecureStorage)    (UserRepository / MediaService / ApiService)
                                                  │
                                                  ▼
                                      [ Node.js Express Backend ]
                                      (user.routes / mediaWorkflow.service)
                                                  │
                                                  ▼
                                      [ Supabase PostgreSQL & R2 ]
                                   (user_profiles / RPC debug_wipe_couple_data)
```

---

## Frontend

### Screens & Widgets
- [`profile_screen.dart`](file:///f:/JustUS/Flutter/lib/features/settings/screens/profile_screen.dart): Main violet-punk styled screen orchestrating the header, settings sections, partner-only cancellation dialog, debug utilities, logout and version footer. It delegates preferences, relationship, identity, danger actions and version footer to widgets under `features/settings/widgets/`, and shares notification load/apply/rollback state through `NotificationToggleMixin`.
- [`profile_preferences_section.dart`](file:///f:/JustUS/Flutter/lib/features/settings/widgets/profile_preferences_section.dart): System preferences group (language, Light/Dark theme, notification switch with loading spinner, manual update check tile).
- [`profile_relationship_section.dart`](file:///f:/JustUS/Flutter/lib/features/settings/widgets/profile_relationship_section.dart): Partnership code copy, change-password navigation, anniversary selection via shared `showThemedDatePicker`, and couple-emoji picker tile.
- [`profile_identity_section.dart`](file:///f:/JustUS/Flutter/lib/features/settings/widgets/profile_identity_section.dart): Display-name edit tile and profile-photo tile with upload spinner/disabled state.
- [`profile_danger_action.dart`](file:///f:/JustUS/Flutter/lib/features/settings/widgets/profile_danger_action.dart): Shared danger-outlined action used by the cancellation and logout buttons.
- [`profile_version_footer.dart`](file:///f:/JustUS/Flutter/lib/features/settings/widgets/profile_version_footer.dart): App version label with manual update check spinner.
- [`personal_onboarding_screen.dart`](file:///f:/JustUS/Flutter/lib/features/onboarding/screens/personal_onboarding_screen.dart): Personal onboarding screen (45.20) with welcome copy, prefilled editable display-name field, optional avatar picker/crop (local preview, deferred upload), language selector and Light/Dark theme selector that apply and persist immediately on tap, notifications toggle defaulting ON for fresh installs (requests OS permission on toggle or on Continue when still ON) wired to `NotificationService.applyNotificationToggle` through `NotificationToggleMixin`, and a bottom Continue button that runs the ordered save flow and advances to `/onboarding/couple` on success.
- [`couple_onboarding_screen.dart`](file:///f:/JustUS/Flutter/lib/features/onboarding/screens/couple_onboarding_screen.dart): Couple onboarding screen (45.21) receiving a `PartnershipResponse`, resolving own/partner timestamps via `AuthState.userId` vs `userIdA`/`userIdB`, showing names and empty-avatar placeholders, prefilled emoji picker and anniversary date picker (`showThemedDatePicker`), conditional dynamic partner-completed notice, and a bottom Confirm button that calls `PartnerState.completeCoupleOnboarding` and advances to the Success Screen on success.
- [`onboarding_complete_screen.dart`](file:///f:/JustUS/Flutter/lib/features/onboarding/screens/onboarding_complete_screen.dart): Success Screen (45.28) with a celebratory hero showing the couple's avatars and names, the localized “JustUS è pronto per voi” title and subtitle, and three action cards with descriptions opening `MainShell` on tabs 4 (Drive), 2 (Mood) and 0 (Homepage); no success timestamp is stored.
- [`localization_screen.dart`](file:///f:/JustUS/Flutter/lib/features/settings/screens/localization_screen.dart): Screen listing supported languages (`_LanguageTile`); selecting a language calls `LanguageProvider.setLanguageCode`.
- [`change_password_screen.dart`](file:///f:/JustUS/Flutter/lib/features/auth/screens/change_password_screen.dart): Form with text fields for current password, new password, and confirmation password.

### Key Logic & Repositories
- [`profile_state.dart`](file:///f:/JustUS/Flutter/lib/features/settings/profile_state.dart): Manages `_userProfile`, `_partnerProfile`, `_isUploading`, `_anniversaryDate`, `_coupleEmojis`, throttling server profile fetches (1-minute window), uploading profile photos, updating the display name, completing personal onboarding (`completeProfileOnboarding`, which stamps `profileOnboardingCompletedAt` in memory/cache), updating the anniversary date and the couple emoji, and calling `wipeAppData()`. `uploadProfilePhoto` returns `Future<bool>` (the `runSafe` outcome) so onboarding can stop before completion when the upload fails.
- `PartnerState` / `PartnershipRepository` (partnership feature): the cancellation call `requestCancellation(partnershipId)` runs the RPC and fires the `cancellationRequested` push; the screen then refreshes both states and navigates to `PartnerScreen`. `completeCoupleOnboarding(partnershipId, coupleEmojis, anniversaryDate)` clears the static partnership cache, RPCs `partnership_complete_onboarding`, and refetches the partnership on success so `partnershipInfo` carries the updated timestamps.
- [`user_repository.dart`](file:///f:/JustUS/Flutter/lib/features/settings/user_repository.dart): Contains API calls:
  - `fetchProfileByAuthId(authId)`: Queries `users` joined with `user_profiles` (`display_name`, `profile_pic_url`, `partnership_code`, `profile_onboarding_completed_at`) and maps the nullable onboarding timestamp into `User.profileOnboardingCompletedAt`.
  - `fetchProfile()`: Queries `users` for the current authenticated user with the same `user_profiles(...)` fields and maps `profileOnboardingCompletedAt` (null when unset).
  - `updateDisplayName(displayName)`: Calls RPC `profile_update_display_name` with `p_display_name` (updates the authenticated caller's `user_profiles.display_name`).
  - `completeProfileOnboarding(displayName)`: Calls RPC `profile_complete_onboarding` with `p_display_name` (updates the display name and stamps `profile_onboarding_completed_at` once on the authenticated caller's row).
  - `uploadProfilePicture(file)`: Delegates upload to `MediaService`.
  - `debugWipeData()`: Invokes `ApiService.wipeUserData()`.
- [`language_provider.dart`](file:///f:/JustUS/Flutter/lib/core/localization/language_provider.dart): Manages current `Locale`, reads/writes `app_language_code` in `SharedPreferences`, updates `LanguageHelper.setAppLocale()`.
- [`language_helper.dart`](file:///f:/JustUS/Flutter/lib/core/localization/language_helper.dart): Contains fallback locale (`it`), supported languages catalog (`it`, `en`), locale resolution callbacks, and global `AppLocalizations` lookup reference (`LanguageHelper.appLoc`).
- [`update_service.dart`](file:///f:/JustUS/Flutter/lib/core/version/update_service.dart): Checks server app version against local build number (`package_info_plus`), displaying mandatory or optional update dialogs.

---

## Backend

### Controllers & Routes
- [`user.routes.js`](file:///f:/JustUS/Backend/features/user/user.routes.js): Defines `POST /api/v1/users/wipe`, guarded by authentication (`authenticated()`), rate limiting (`userRateLimit`: max 5 requests per window) and HMAC signing (`signed("user-wipe")`).
- [`user.controller.js`](file:///f:/JustUS/Backend/features/user/user.controller.js): Implements `wipeUserDataController`, extracting `userId = req.user.profileId`, executing RPC `debug_wipe_couple_data`, then deleting R2 objects via `deleteUserR2Objects` (`profile/{userId}/`, plus `uploads/{partnershipId}/` and `profile/{partnerId}/` when paired with an accepted partnership; never `uploads/{userId}/`). A partnership- or partner-lookup read error stops the wipe with `DB-READ-001` (500) before deleting any R2 prefix.
- [`mediaWorkflow.service.js`](file:///f:/JustUS/Backend/features/media/mediaWorkflow.service.js): Implements batch signed upload creation (`createPresignedUploads`) and registration (`registerCompletedUpload`). When `kind === 'profile'`, updates `user_profiles.profile_pic_url` directly; both the presign schema and the completion service accept only `type: 'image'` with a supported image MIME type (`image/jpeg`, `image/png`, `image/webp`, `image/gif`), independently of each other.

---

## Supabase

### Tables
- `public.users`: Holds core account details (`id`, `email`, `auth_id`, `created_at`).
- `public.user_profiles`: Holds profile attributes (`user_id`, `display_name`, `profile_pic_url`, `partnership_code`, `profile_onboarding_completed_at`, `created_at`, `updated_at`). Table-level `UPDATE` is revoked from `anon`/`authenticated`; `authenticated` holds column-level `UPDATE` only on `display_name` and `profile_pic_url`, while `profile_onboarding_completed_at` is stamped only through the onboarding RPC's `SECURITY DEFINER` helper.

### Stored Procedures & RPCs
- `profile_update_display_name(p_display_name text)`: `SECURITY INVOKER` RPC that updates only the authenticated caller's `user_profiles.display_name` (no-op if the profile row is missing; raises `API-VALIDATION-003` / SQLSTATE `42501` when the caller cannot be resolved), using the self-update RLS policy and the `authenticated` column-level `UPDATE` grant. Revoked from `PUBLIC`/`anon`; granted to `authenticated`, `postgres`, `service_role`. Called by `UserRepository.updateDisplayName`.
- `profile_complete_onboarding(p_display_name text)`: `SECURITY INVOKER` RPC that calls `profile_update_display_name(p_display_name)` and then calls `private.profile_stamp_onboarding()` (`SECURITY DEFINER`, fixed `search_path`, revoked from `PUBLIC`/`anon`) to set `user_profiles.profile_onboarding_completed_at = COALESCE(profile_onboarding_completed_at, now())` on the caller's row in the same transaction, so failures leave no partial completion, repeated calls preserve the original timestamp, and direct client updates to the timestamp fail with `42501`. Revoked from `PUBLIC`/`anon`; granted to `authenticated`, `postgres`, `service_role`. Called by `UserRepository.completeProfileOnboarding` via `ProfileState.completeProfileOnboarding`.
- `debug_wipe_couple_data(p_user_id integer)`: Debug-only administrative stored procedure executing the per-couple data reset. It resolves the caller's `accepted` partnership, deletes that couple's shared rows and both members' user-scoped rows, and keeps the `partnerships` row; a caller with no accepted partnership clears only their own user-scoped rows. Pending/cancelled invitations are not a couple and are left untouched. Configured with `SECURITY DEFINER` and restricted execution rights (revoked from `PUBLIC`/`anon`/`authenticated`, granted to `postgres`/`service_role` only, invoked by the backend via `adminSupabase`).

---

## Authentication & Authorization

- **Backend Route Protection**: `POST /api/v1/users/wipe`, `POST /api/v1/media/upload-urls`, `POST /api/v1/media/complete`, and `POST /api/v1/media/delete` require valid JWT Bearer tokens verified by backend middleware (`authenticated()`).
- **HMAC Request Signing**: The wipe route and the media endpoints (`upload-urls`, `complete`, `delete`) require cryptographic request signatures (`X-Request-Signature`) generated with the session's `binding_secret`; `ApiService.wipeUserData()` sends an empty JSON object so the signed bytes match the server's `{}` body.
- **RPC Privileges**: Direct execution of `debug_wipe_couple_data` from client Supabase SDK is revoked for `anon` and `authenticated` roles. It can only be invoked by the backend via `adminSupabase` (`service_role`).

---

## State Management

- `ProfileState`: Listens to user profile data, partner profile data, upload states, anniversary date, the shared couple emoji (`coupleEmojis`), the personal onboarding timestamp (`profileOnboardingCompletedAt`), and the own-avatar cache version (`profilePicVersion`). `completeProfileOnboarding(displayName)` calls `UserRepository.completeProfileOnboarding` and, on success only, updates the cached `User` display name and onboarding timestamp (keeping an existing timestamp) and `StorageService`; failure leaves state and cache unchanged and returns `false`. `versionedProfilePicUrl` returns the user's `profilePicUrl` with `?v=<profile_pic_version>` appended (via `ApiService.versionedMediaUrl`) and is what `HomepageScreen` and `GameScreen` render. Notifies listeners on profile changes.
- `LanguageProvider`: Extends `ChangeNotifier`, providing `locale` and notifying UI components when language changes.
- `AuthState`: Manages session tokens and credentials. Provides `logout()` which revokes sessions and clears local storage.

---

## Caching & Local Storage

### Local Storage Key Inventory

| Storage Level | Key | Purpose | Cleared on Logout? | Cleared on Account Wipe? |
|---|---|---|---|---|
| `FlutterSecureStorage` | `user_id` | DB User Integer ID | **YES** | NO |
| `FlutterSecureStorage` | `partner_id` | DB Partner Integer ID | **YES** | NO |
| `FlutterSecureStorage` | `partnership_id` | DB Partnership Integer ID | **YES** | NO |
| `FlutterSecureStorage` | `device_fingerprint` | Client Device UUID | **YES** | NO |
| `FlutterSecureStorage` | `request_binding_secret` | HMAC Signing Secret | **YES** | NO |
| `SharedPreferences` | `app_language_code` | Selected App Language Code | NO | NO |
| `SharedPreferences` | `notifications_enabled` | Notification Toggle Preference (missing key defaults to `true`) | NO | NO |
| `SharedPreferences` | `user_profile` | Cached User Profile JSON | **YES** | **YES** |
| `SharedPreferences` | `partner_profile` | Cached Partner Profile JSON | **YES** | **YES** |
| `SharedPreferences` | `profile_pic_version` | Profile Pic Cache Version (appended as `?v=` to the own-avatar URL) | **YES** | **YES** |
| `SharedPreferences` | `username` / `partner_display_name` | Profile Names | **YES** | NO |

> **Deliberate retention**: the wipe intentionally does **not** clear `FlutterSecureStorage` (`user_id`, `partner_id`, `partnership_id`, `device_fingerprint`, `request_binding_secret`) nor the display-name keys. Authentication must remain active after the wipe (invariant 3), so session identity is always preserved; the Supabase SDK's own token storage is untouched as well. Names are kept only as a cosmetic convenience for the post-wipe reload.
| `SharedPreferences` | `bucket_list`, `drive_cache`, etc. | App Feature Caches | **YES** | **YES** |

---

## Realtime / Synchronization

- **Profile Edit Propagation**: `user_profiles` is part of the `supabase_realtime` publication; `RefetchRealtimeHandler` (150 ms debounce, update-only) reacts to self/partner `UPDATE`s by clearing the partnership cache and refreshing `ProfileState.loadProfile(force: true)` + `PartnerState.refreshFromRealtime()` + `AuthState.refreshPartnershipFromRealtime()`. Display name/profile pic changes appear on the partner device without re-entering the screen.
- **Partnership Field Propagation**: `partnerships` events refresh `PartnerState.refreshFromRealtime()`, `AuthState.refreshPartnershipFromRealtime()` and `ProfileState.refreshFromRealtime()`, which applies `anniversary_date` and `couple_emojis` to the state (and the emoji to the partnership-scoped cache), so the anniversary and couple-emoji setting tiles, the homepage link node and the couple onboarding controls update on both devices. A pending cancellation or a failed read keeps the current values; only a gone partnership with no cancellation resets the emoji to `❤️` and clears the anniversary.
- **Account Wipe Suppression**: Prior to executing account wipe, `ProfileScreen` calls `RealtimeSyncService.suppress()` to prevent incoming database change events from triggering state re-syncs mid-deletion.
- **Post-Wipe Refresh**: On success, `RealtimeSyncService.refreshChannel()` re-establishes the WebSocket sync channel. If the wipe fails, `RealtimeSyncService.resume()` clears the suppression flag and runs a full state refresh, so realtime processing resumes without waiting for a foreground/reconnect.

---

## Notifications / Events

- Device token registration (`updateInstallationId`) occurs at boot, login, and on the debounced resume/locale-change sync, and always sends the **app** locale (`LanguageHelper.currentLocaleCode()`), not the OS locale.
- A system locale change (`didChangeLocales`) triggers the same sync, which no-ops while the app locale is unchanged; an app language change reaches `user_devices` on the next resume/startup/login. Legacy rows with a null/unknown `locale` keep the server's English fallback until then.
- The cancellation request sends one fire-and-forget `cancellationRequested` push to the partner after the RPC succeeds; the backend resolves the target through `partnership_get_cancellation_partner` because the row is already `cancelled`.

---

## Error Handling

- **Media Upload Failures**: Caught in `MediaService.uploadMedia()` with logging and exception rethrowing. `ProfileState` catches errors via `runSafe()`, clearing uploading status and presenting user feedback.
- **Status Messages**: `ProfileState` owns the user-facing status text — `profile_photoUploading` while the photo upload runs, `profile_saved` on a completed display-name, photo, anniversary or couple-emoji update, and `profile_dataWiped` after a wipe — and `ProfileScreen` renders it through the `StateMessageListener` mixin (`clearMessage` after display). The wipe confirmation is state-owned too: `wipeAppData` runs the whole flow (wipe → `clear()` → `loadProfile(force: true)`) and sets `profile_dataWiped` last, so the reload no longer clips the message before the listener fires.
- **Wipe Failures**: Handled via `ResultWrapper`. If backend returns non-success, an exception is thrown and an error SnackBar is displayed without clearing local state.
- **Cancellation Request Failures**: `PartnerState.requestCancellation` returns the RPC error; `ErrorHandler` maps `API-VALIDATION-010` (not requestable) and `-013` (24h cooldown) to EN/IT messages and the screen stays on Profile.
- **No Linked Partner**: `PartnershipRepository.fetchPartnerProfile()` raises `LOCAL-PARTNER-001` (`Partner non trovato.` / `Partner not found.`) only when the partnership lookup succeeds but contains no partner. A failed lookup keeps its original error (`DB-READ-001` etc.), and unrelated `DB-NOT_FOUND-001` cases still show the generic resource message.

---

## Validation

- **Image Picker Boundaries**: Constrained by `maxWidth: 512` and `maxHeight: 512` in `ImagePicker.pickImage()`.
- **Display Name**: Required (non-empty), trimmed, max 60 chars; empty submissions rejected in the edit dialog.
- **MIME & File Size Guards**:
  - `MediaService`: Validates MIME against `['image/jpeg', 'image/png', 'image/webp', 'image/gif']`, and rejects a profile upload whose media type is not `image` with `API-VALIDATION-001`, so an invalid profile source never reaches the presign endpoint.
  - `CompressionService.isWithinSizeLimit()`: Enforces hard limit of 15 MB prior to compression.
- **Rate Limiting**: `POST /api/v1/users/wipe` is rate limited to max 5 requests per window (`userRateLimit`).

---

## Edge Cases

1. **Per-Couple Wipe Keeps the Partnership**: `debug_wipe_couple_data` is a debug-only, per-couple reset. It resolves the caller's `accepted` partnership and deletes that couple's shared rows (drive, bucket, game questions/answers, miss-you) plus both members' user-scoped rows (moods, reactions, favorites, notification logs, profile pictures), but does **not** delete the `partnerships` row itself — the couple stays linked and the wipe is recoverable; the partner's in-memory Flutter state refreshes via realtime. A caller with no accepted partnership clears only their own user-scoped rows. A `pending` or `cancelled` row is not a couple: its shared rows and the counterpart's data are untouched.
2. **Offline Language Switch**: Language switching operates entirely locally via `SharedPreferences` and generated ARB assets, working seamlessly without network connectivity.

---

## Detailed Account Data Wipe Analysis

### Reconstruction of Purged vs. Surviving System Data

| System Layer | Target / Object | Status | Description |
|---|---|---|---|
| **Supabase PostgreSQL** | `partnerships` | **SURVIVES** | Partnership row is kept; the wipe only clears its domain rows. |
| **Supabase PostgreSQL** | `drive_items`, `bucket_items`, `missyou`, `game_questions`, `game_answers` | **DELETED** | Deleted explicitly by `debug_wipe_couple_data` for the caller's accepted couple (not via partnership cascade). An unpaired caller has no shared rows to clear. |
| **Supabase PostgreSQL** | `moods`, `drive_item_reactions`, `favorites` | **DELETED** | Deletes both members' user-authored records when paired; only the caller's when unpaired. |
| **Supabase PostgreSQL** | `logs_notifications` | **DELETED** | Deletes both members' notification log rows when paired; only the caller's when unpaired. |
| **Supabase PostgreSQL** | `pending` / `cancelled` partnership rows and their shared data | **SURVIVES** | Only an `accepted` partnership is a couple; invitations and frozen cancellations are not wiped. |
| **Supabase PostgreSQL** | `public.users` / `public.user_profiles` | **SURVIVES** | User account and profile rows are **NOT** deleted (profile picture URL is reset to `NULL`). Auth credentials remain valid. |
| **Supabase Auth** | `auth.users` / `auth.sessions` | **SURVIVES** | Active auth user and JWT sessions remain active. |
| **Cloudflare R2** | Physical Storage Files (`profile/{userId}/`, plus `uploads/{partnershipId}/` and `profile/{partnerId}/` when paired) | **DELETED** | `wipeUserDataController` enumerates objects by prefix (`r2.service` `listObjectKeys` + batched `DeleteObjectsCommand`) after the DB RPC succeeds. |
| **Local Storage** | `SharedPreferences` (App Cache) | **DELETED** | `StorageService.clearAppCache()` removes feature-cache keys (`bucket_list`, `drive_cache`, `mood_*`, etc.). |
| **Local Storage** | `SharedPreferences` (`chk_*` checkpoints) | **DELETED** | `wipeAppData` also calls `CacheService.clearAll()`. |
| **Local Storage** | `SharedPreferences` (`username`, `partner_display_name`) | **SURVIVES** | Deliberate — display names are a cosmetic convenience; tokens stay for an active session. |
| **Media Cache** | `MediaCacheManager` (on-disk files) | **DELETED** | `wipeAppData` calls `MediaCacheService().clear()`. |
| **Secure Storage** | `FlutterSecureStorage` | **SURVIVES** | Deliberate — session identity (`user_id`, `binding_secret`, `device_fingerprint`) is kept, and the Supabase SDK's own token storage is untouched, so the session remains valid after the wipe. |
| **Cached State** | In-Memory Providers (`GameState`, `BucketState`, `DriveState`, `MoodState`, `HomepageState`) | **CLEARED** | Explicitly cleared in UI callback (`context.read<State>().clear()`). |

---

## Files, Classes and Functions

### Frontend
- [`profile_screen.dart`](file:///f:/JustUS/Flutter/lib/features/settings/screens/profile_screen.dart)
  - `_pickProfilePhoto()`: Triggered by the "Profile photo" tile in `ProfileIdentitySection`. Opens the `MediaPickerService` bottom sheet with `imagesOnly: true` (camera + gallery only, no picker-level resize), pushes `PhotoCropScreen` (square, avatar guide), then uploads the confirmed 512x512 crop and deletes that temp file afterwards. Cancelling the crop starts no upload.
  - `_showTextEditDialog()`: Generic localized edit dialog (TextField, validation, max length 60).
  - `_editDisplayName()`: Opens the edit dialog and calls `ProfileState.updateDisplayName`.
  - `_requestCancellation()`: Shows the cancellation confirmation, calls `PartnerState.requestCancellation`, clears/refreshes partnership state on success and replaces the route with `PartnerScreen`.
  - `_showWipeConfirmation()`: Displays wipe dialog, suppresses realtime sync, invokes wipe, then either refreshes the channel (success) or resumes realtime processing (failure), clearing provider states only on success.
  - `_logout()`: Invokes `LogoutUtils.showLogoutDialog()`.
- [`notification_toggle_mixin.dart`](file:///f:/JustUS/Flutter/lib/core/notifications/notification_toggle_mixin.dart)
  - `NotificationToggleMixin`: Shared nullable notification toggle state, effective/stored preference load, apply/rollback, permission-denial handling, 5-second cooldown and `Retry-After` timer for `ProfileScreen` and `PersonalOnboardingScreen`. Profile feedback/cooldown and onboarding nullable-success semantics are preserved by parameters; onboarding still starts its storage read before any profile load.
- [`date_picker_utils.dart`](file:///f:/JustUS/Flutter/lib/shared/utils/ui/date_picker_utils.dart)
  - `showThemedDatePicker()`: Shared `showDatePicker` wrapper applying the violet-punk `accentPurple`/`onPrimary`/`surface` color scheme; called by profile anniversary and couple onboarding.
- [`photo_crop_screen.dart`](file:///f:/JustUS/Flutter/lib/shared/widgets/photo_crop_screen.dart)
  - `PhotoCropScreen.show()`: Shared editor over an `InteractiveViewer` (pan + pinch, 1×–4×). With `avatarGuide: true` the crop is 1:1 with a circular avatar guide (profile photo, 512×512 PNG); with `avatarGuide: false` the crop keeps the photo's aspect ratio and shows no circle (Drive photo upload, longest side 2048 px). Confirm rasterizes the painted crop to a temp PNG and returns its path; cancel returns `null`.
- [`localization_screen.dart`](file:///f:/JustUS/Flutter/lib/features/settings/screens/localization_screen.dart)
  - `_LanguageTile`: Renders language option and calls `LanguageProvider.setLanguageCode()`.
- [`change_password_screen.dart`](file:///f:/JustUS/Flutter/lib/features/auth/screens/change_password_screen.dart)
  - `_ChangePasswordScreenState`: Password change form with reauthentication, loading state, localized validation & error handling.
- [`profile_state.dart`](file:///f:/JustUS/Flutter/lib/features/settings/profile_state.dart)
  - `loadProfile()`: Throttled fetch of user and partner profile data; `clear()` invalidates any load still in flight so its late result is discarded.
  - `fetchProfileForRouting()`: Post-auth resolver lookup of the own profile; returns the raw `ResultWrapper<User>`, updates state/storage/listeners on success only, and lets failures reach the navigation caller's safe fallback.
  - `uploadProfilePhoto()`: Uploads image file, updates local profile version (`saveProfilePicVersion`) and evicts the previous picture from the media cache (`MediaCacheService().invalidate`); returns `true` on success and `false` on a failed upload (`runSafe`), leaving the profile untouched on failure.
  - `updateDisplayName()`: Calls the `profile_update_display_name` RPC via `UserRepository.updateDisplayName`, refreshes in-memory model + `user_profile`/`username` caches.
  - `completeProfileOnboarding()`: Calls the `profile_complete_onboarding` RPC via `UserRepository.completeProfileOnboarding`; on success updates the cached `User` display name and `profileOnboardingCompletedAt` (preserving an existing timestamp) plus the `user_profile`/`username` caches, and returns `true`; on failure throws the failed result inside `runSafe` (returns `false`) leaving state and cache untouched.
  - `wipeAppData()`: Triggers backend wipe API, then clears local app cache + checkpoints + media file caches (`clearAppCache`, `CacheService.clearAll`, `MediaCacheService().clear`).
- [`user_repository.dart`](file:///f:/JustUS/Flutter/lib/features/settings/user_repository.dart)
  - `fetchProfile()`, `updateDisplayName()`, `completeProfileOnboarding()`, `uploadProfilePicture()`, `debugWipeData()`.
- [`language_provider.dart`](file:///f:/JustUS/Flutter/lib/core/localization/language_provider.dart)
  - `loadSavedLocale()`, `setLanguageCode()`, `setLocale()`.
- [`language_helper.dart`](file:///f:/JustUS/Flutter/lib/core/localization/language_helper.dart)
  - `supportedLanguages`, `resolveLocale()`, `setAppLocale()`.
- [`update_service.dart`](file:///f:/JustUS/Flutter/lib/core/version/update_service.dart)
  - `checkVersionOnStartup(context)`: Startup coordinator entry used by `SplashScreen`; caches the startup future while in flight and after a completed check, sharing it on repeated calls. A transient failure (network error, 5 s timeout or thrown transport error) clears the cached future so a later startup call can retry, while server/invalid-metadata/package-info failures stay cached as completed. Failures/timeouts are silent. Startup and manual calls share one in-flight check and at most one prompt.
  - `retryFailedStartupCheckOnResume(context)`: Retries the startup check on foreground resume only when the previous startup check ended with a retryable transient failure; no-op otherwise.
  - `checkVersion(context, {showNoUpdateToast})`: Manual check on the same app-root `Provider<UpdateService>` instance. Compares build numbers and presents the update prompt; it returns immediately while a prompt or mandatory gate is already showing. Optional updates use a root-navigator dialog; mandatory updates publish the app-wide gate. Nothing is shown when `localBuild >= serverBuild`; with `showNoUpdateToast: true` (the manual path) the up-to-date case and a failed request both report back to the user.
- [`update_gate.dart`](file:///f:/JustUS/Flutter/lib/core/version/update_gate.dart)
  - `UpdateGateOverlay` mounts via `MaterialApp.builder` above the Navigator and paints a non-dismissible `ModalBarrier` plus mandatory `UpdateDialog` over every route, so route replacement/deep links cannot bypass the gate. `UpdateGateHost` wraps the root `MaterialApp`, consumes the system back action while the gate is active, and observes app lifecycle to call `retryFailedStartupCheckOnResume` on foreground resume using the root-navigator context when available.
- [`update_dialog.dart`](file:///f:/JustUS/Flutter/lib/core/version/update_dialog.dart) / [`apk_downloader.dart`](file:///f:/JustUS/Flutter/lib/core/version/apk_downloader.dart) / [`apk_verifier.dart`](file:///f:/JustUS/Flutter/lib/core/version/apk_verifier.dart) / [`apk_installer.dart`](file:///f:/JustUS/Flutter/lib/core/version/apk_installer.dart)
  - Single-instance in-app APK download inside the update `VPDialog`: HTTPS validation, streaming GET into `<temporaryDirectory>/apk_downloads/justus.apk` via a `.part` file, percent/downloaded/total bytes for known length or indeterminate bar plus bytes for unknown length, duplicate-tap blocking, localized failure with Retry, and partial-file cleanup on failure/timeout/cancel/dispose. The dialog stays up during download; no external browser is launched.
  - Metadata `sha256` must be lowercase 64-hex or the flow fails closed before downloading with a localized Retry; after download `ApkVerifier` streams the file through chunked SHA-256 and compares it with metadata. On mismatch the APK is deleted, no installer is called and a localized verification error with Retry is shown. Only a verified file (wrapped as `VerifiedApk`) reaches `ApkInstaller.install`.
  - Installer boundary on Android: `AndroidApkInstaller` calls `MethodChannel('com.fezze.justus/apk_installer')`. `MainActivity.kt` checks install permission (`canRequestPackageInstalls` on Android 8+, `INSTALL_NON_MARKET_APPS` on API 24-25), opens `ACTION_MANAGE_UNKNOWN_APP_SOURCES` (or security settings on API 24-25), re-checks permission on app resume, validates the canonical file path inside `cacheDir/apk_downloads`, and launches `ACTION_VIEW` with the `com.fezze.justus.fileprovider` URI (`res/xml/apk_file_paths.xml` exposes only that cache path; manifest declares `REQUEST_INSTALL_PACKAGES`). Missing permission shows why and opens settings; denied/cancelled permission, settings/launch failure, invalid APK, installer failure or an incomplete/cancelled installation deletes the APK and shows a localized error with Retry without touching session/data. Non-Android platforms use `NoopApkInstaller`.

### Backend
- [`user.routes.js`](file:///f:/JustUS/Backend/features/user/user.routes.js)
  - `POST /wipe`: Rate-limited authenticated endpoint.
- [`user.controller.js`](file:///f:/JustUS/Backend/features/user/user.controller.js)
  - `wipeUserDataController`: Calls Supabase RPC `debug_wipe_couple_data`.
- [`mediaWorkflow.service.js`](file:///f:/JustUS/Backend/features/media/mediaWorkflow.service.js)
  - `registerCompletedUpload`: Handles `kind === 'profile'` updates to `user_profiles.profile_pic_url`.

---

## Database Objects

- `public.users`: User accounts table.
- `public.user_profiles`: User profile metadata table (`user_id`, `display_name`, `profile_pic_url`, `partnership_code`, `profile_onboarding_completed_at`). Client `authenticated` may only `UPDATE` `display_name`/`profile_pic_url` (table-level `UPDATE` revoked; `profile_onboarding_completed_at` set only through the onboarding RPC's `private.profile_stamp_onboarding()` helper).
- `debug_wipe_couple_data`: Stored procedure purging user domain records.

---

## Invariants

1. **Profile Picture Resolution**: Profile pictures are always uploaded with `kind = 'profile'`, storing relative R2 filenames in `user_profiles.profile_pic_url`. `GET /api/v1/media/file` serves them to the profile owner and their accepted partner only.
2. **Language Preference Persistence**: The active locale code is strictly persisted in `SharedPreferences` under key `app_language_code`.
3. **Session Integrity During Data Wipe**: Account wipe only affects application domain data; authentication sessions and security tokens remain completely active.

---

## Account-Wipe Behavior Notes

The R2 object cleanup is best-effort and the deliberate secure-storage retention is documented above (see "Deliberate retention" under local storage, and invariant 3).

---

## Implementation Status

| Feature / Component | Status | Notes |
|---|---|---|
| Profile Photo Setting Tile | **IMPLEMENTED** | "Profile photo" tile in the "IDENTITY" group next to "Display name" launches the photo picker/crop/upload flow; shows a spinner and disables taps while uploading |
| Profile Photo Crop & Resize | **IMPLEMENTED** | After picking (and before any upload) a 1:1 crop screen allows pinch-zoom and drag; confirming writes a 512x512 PNG that is uploaded, cancelling uploads nothing |
| Profile Image Camera Selection | **IMPLEMENTED** | `MediaPickerService` bottom sheet (camera + gallery) shared with the drive; the profile flow crops after picking |
| R2 Profile Image Direct Upload | **IMPLEMENTED** | Uploads via signed PUT URL & updates `user_profiles` |
| Profile Picture Cache Busting | **IMPLEMENTED** | `profile_pic_version` appended as `?v=` to the own-avatar URL; superseded file invalidated through `MediaCacheService` on upload |
| Display Name Viewing | **IMPLEMENTED** | Displayed on profile screen |
| Display Name Editing UI | **IMPLEMENTED** | "IDENTITY" setting group on the profile screen: edit dialog wired to `ProfileState.updateDisplayName`; partner devices see the change in realtime (`user_profiles` subscription) |
| Couple Emoji Selection | **IMPLEMENTED** | "CONNECTION" setting tile shows `ProfileState.coupleEmojis` and opens the shared `EmojiPickerSheet`; `updateCoupleEmojis` writes through the `partnership_update_couple_emojis` RPC, refreshes the partnership-scoped cache and syncs to the partner via the `partnerships` realtime event |
| Language Selection & Persistence | **IMPLEMENTED** | `/localization` screen, `SharedPreferences`, dynamic locale |
| App Version Display | **IMPLEMENTED** | `v{info.version}` read fresh from `package_info_plus` on every load; no cache |
| Automatic Update Checker & Mandatory Gate | **IMPLEMENTED** | Executed from `SplashScreen._checkAuth` before post-auth navigation via the app-root `Provider<UpdateService>` startup check; shared single in-flight check and one root-level prompt across startup/Profile; successful startup checks stay cached while transient network/timeout failures clear the cached future and retry on foreground resume (via `UpdateGateHost`) or a later startup call; mandatory gate ignores Later/barrier/back and blocks route replacement; silent on failure; covered by `test/version_update_test.dart` |
| Manual Update Check from Profile | **IMPLEMENTED** | Setting tile & app version tap trigger manual update check on the shared app-root `UpdateService` with `showNoUpdateToast: true`, so an up-to-date answer is reported instead of silently ignored; covered by `test/version_update_test.dart` |
| In-App APK Download, SHA-256 Gate & Android Installer | **IMPLEMENTED** | Streaming HTTPS download to temp `apk_downloads/justus.apk` with percent/byte progress, unknown-length indeterminate mode, duplicate-tap blocking, localized Retry on failure and partial-file cleanup; chunked SHA-256 must match metadata or the file is deleted and a localized Retry error is shown before the installer boundary; Android `AndroidApkInstaller` handles install permission/unknown-sources settings, re-checks on resume, and launches the system installer via FileProvider; denial/cancel/failure keeps session/data and shows localized Retry; dialog stays up and no browser is launched (real-device E2E not yet executed); covered by `test/version_update_test.dart` |
| Session Logout | **IMPLEMENTED** | Clears tokens, local storage, closes WebSocket connection |
| Password Change Navigation | **IMPLEMENTED** | Wired submit form with reauthentication, loading state, localized validation & error handling |
| Account Data Wipe (Debug) | **IMPLEMENTED** | Purges PostgreSQL, R2 objects (`uploads/{partnershipId}/` for accepted couples + member `profile/` prefixes), & local app cache; secure storage (tokens) intentionally retained |
| Partnership Cancellation Request | **IMPLEMENTED** | Danger tile shown only when paired; simple confirmation dialog; `partnership_request_cancel` + `cancellationRequested` push; success replaces the route with `PartnerScreen`; cooldown/errors stay on Profile |
| Personal Onboarding Screen | **IMPLEMENTED** | `PersonalOnboardingScreen` (45.20): welcome, prefilled editable name, optional photo, language/theme selectors, permission-aware notifications toggle, ordered Continue flow (`profile_complete_onboarding`) and navigation to `AppRoutes.onboardingCouple`; covered by `test/personal_onboarding_screen_test.dart`; route `AppRoutes.onboardingProfile` registered in `generateAppRoute` (45.23) |
| Couple Onboarding Screen | **IMPLEMENTED** | `CoupleOnboardingScreen` (45.21): shared name/photo header with empty avatars, prefilled couple emoji and anniversary, dynamic partner-completed message, live realtime replacement of controls and message, Confirm through `partnership_complete_onboarding` and navigation to the Success Screen; covered by `test/couple_onboarding_screen_test.dart`; route `AppRoutes.onboardingCouple` registered in `generateAppRoute` (45.23) |
| Onboarding Success Screen | **IMPLEMENTED** | `OnboardingCompleteScreen` (45.28): celebratory hero with own/partner avatars and names, title “JustUS è pronto per voi” + subtitle, and exactly three action cards with descriptions routing to `MainShell` tabs 4 (Drive), 2 (Mood) and 0 (Homepage); light-theme and small-phone layouts covered; covered by `test/onboarding_complete_screen_test.dart`; route `AppRoutes.onboardingComplete` registered in `generateAppRoute` (45.23) |
| Post-auth Onboarding Routing | **IMPLEMENTED** | `AuthNavigationUtils` (45.24) routes login/splash/reset-password by profile + own couple onboarding timestamps (`userIdA`/`userIdB`), propagating routing fetch errors to callers that fall back without onboarding; covered by `test/auth_navigation_utils_test.dart` and `test/auth_navigation_consistency_test.dart` |

---

## Notes

- All analysis conducted directly from current source code files in `Flutter/`, `Backend/`, and `.agents/skills/`.
