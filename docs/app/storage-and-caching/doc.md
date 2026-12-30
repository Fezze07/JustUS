# Flutter Storage & Caching — JustUS

## Overview

JustUS persists all local state through two Android/iOS storage backends:

- **SharedPreferences** — non-sensitive feature caches, checkpoints, user preferences.
- **flutter\_secure\_storage** — user/partner IDs, device fingerprint, session binding secret. Tokens live in the Supabase SDK's own session storage.

A third layer, **flutter\_cache\_manager**, handles on-disk file caching of downloaded media images/videos through the `MediaCacheService` entry point (backed by the single `MediaCacheManager`; the default cache is retained only to purge entries written by older app versions).

All JSON encode/decode for the major feature caches is offloaded to isolates via `compute()`.

There are **three coordinated logout/invalidation mechanisms** — `StorageService.clearAll()`, `CacheService.clearAll()`, and `ApiSessionState.clearHeadersCache()` (called through `ApiService.clearHeadersCache()` on the default state or `AuthState`'s injected state) — that must be understood together to reason about cross-account safety.

---

## Architecture

```
┌────────────────────────────────────────────────────────────────────┐
│ UI / Screens                                                       │
│  (read via Provider<FeatureState>)                                 │
└──────────────────────────┬─────────────────────────────────────────┘
                           │ Provider.of / Consumer / Selector
┌──────────────────────────▼─────────────────────────────────────────┐
│ Feature States  (extends BaseState)                                │
│  loadWithChangeDetection: cache → hasChanges → unawaited network   │
│  write-through: every mutation writes cache + updates checkpoint   │
└──────────┬────────────────────┬────────────────────┬───────────────┘
           │                    │                    │
┌──────────▼────────┐ ┌────────▼────────┐ ┌─────────▼──────────────┐
│ StorageService     │ │ CacheService    │ │ MediaCacheService      │
│ (SP + Secure)      │ │ (SP only)       │ │ (flutter_cache_manager)│
└────────────────────┘ └─────────────────┘ └────────────────────────┘
```

---

## Storage Inventory — All Persisted Values

### Secure Storage (flutter\_secure\_storage)

| Key constant | Storage key string | Data type | Producer | Consumer | Lifetime | Logout | Wipe | Notes |
|---|---|---|---|---|---|---|---|---|
| `_keyUserId` | `user_id` | `int?` (stored as string) | `AuthState.setLoginData` | `StorageService.getUserId` (all repos, `BaseRepository`) | Account lifetime | `deleteAll` | `deleteAll` | Legacy sentinel `-1` translated to `null` on read (`:207`) |
| `_keyPartnerId` | `partner_id` | `int?` (stored as string) | `PartnershipCoordinator.setPartner`/`applyPartnership` (shared by `AuthState`/`PartnerState`/`ProfileState` in production) | `StorageService.getPartnerId` (all feature states/repos) | Partnership lifetime | `deleteAll` | `deleteAll` | Sentinel `-1` translated to `null` (`:207`) |
| `_keyPartnershipId` | `partnership_id` | `int?` (stored as string) | `PartnershipCoordinator.setPartner`/`applyPartnership` (shared by `AuthState`/`PartnerState`/`ProfileState` in production) | `StorageService.getPartnershipId`, `AuthState.init` | Partnership lifetime | `deleteAll` | `deleteAll` | |
| `device_fingerprint` | `device_fingerprint` | `String` (UUID v4) | `StorageService.getOrCreateDeviceFingerprint` | `ApiSessionState.ensureDeviceFingerprint` (`ApiService._buildHeaders`, `ApiService.authHeaders` for protected media), `InstallationIdService.getDeviceFingerprint`, `AuthSessionService.syncBackendSession` | Device lifetime — persists logout; regenerates only on app-data clear / reinstall | **preserved** by `clearAll` | kept (wipe never touches secure storage) | Device attribute, not user data. `main()` primes the in-memory cache via `ApiService.primeDeviceFingerprint()` so media requests before the first API call still carry the header |
| `_keyRequestBindingSecret` | `request_binding_secret` | `String?` | `AuthSessionService.syncBackendSession` via `StorageService.saveRequestBindingSecret` | `ApiSessionState.ensureBindingSecret` (`ApiService._buildHeaders`) | Session lifetime | `deleteAll` | `deleteAll` | `StorageService` only persists the value; `AuthSessionService` also updates the active `ApiSessionState` cache. If missing, `_buildHeaders` re-runs session bind through `onMissingBindingSecret` before signing (deduplicated in-flight, 30s cooldown) |

### SharedPreferences — Authentication & Identity

| Key constant | Storage key string | Data type | Producer | Consumer | Lifetime | Logout | Wipe | Notes |
|---|---|---|---|---|---|---|---|---|
| `_keyUsername` | `username` | `String?` | `AuthState.setLoginData` | `GameCacheLoader.loadQuestion`, `GameRepository.submitAnswer`, all `notifyPartnerOnce` calls | Account lifetime | `p.clear()` | `clearAppCache` **does not** remove this | Non-sensitive (display name prefix). |
| `_keyPartnerDisplayName` | `partner_display_name` | `String?` | `PartnershipCoordinator` via `StorageService.savePartner` | `StorageService.getPartnerDisplayName`, `AuthState.init` | Partnership lifetime | `p.clear()` | Not cleared (retained across wipe) | Removed by `clearPartner()` on dissolution. |

### SharedPreferences — Device Preferences

| Key constant | Storage key string | Data type | Producer | Consumer | Lifetime | Logout | Wipe | Notes |
|---|---|---|---|---|---|---|---|---|
| `_keyNotificationsEnabled` | `notifications_enabled` | `bool` | `NotificationService.applyNotificationToggle` via `StorageService.setNotificationsEnabled` (`ProfileScreen` toggle, Personal Onboarding toggle/Continue, and rollback) | `StorageService.getNotificationsEnabled`, `NotificationService.effectivelyEnabled`, `ProfileScreen` effective-on-load, `PersonalOnboardingScreen` default toggle | Device lifetime | **preserved** by `clearAll` | Not removed by `clearAppCache` | A missing key reads as `true`, so a fresh install starts with notifications enabled (onboarding shows it ON); an explicitly stored `true`/`false` is returned unchanged. The shared enable flow writes ON only after OS permission is granted and forces `false` on denial; disabling writes `false` without a permission check. `ProfileScreen` shows the effective state (stored ON plus granted OS permission), rendering a loader until resolved rather than a default switch value. |

### SharedPreferences — Feature Caches

> When a partnership is active, every key below is stored as `base:<partnership_id>` (`StorageService._feat`); with no partnership (single user) the unqualified `base` key is used. All variants are purged on partnership transitions (see §Cross-partnership checkpoint namespacing). `user_profile`, `profile_pic_version` and `couple_emojis` stay account/device-scoped and are never namespaced; `couple_emojis` instead embeds its partnership id in the stored JSON and rejects a mismatch on read.

| Key constant | Storage key string | Data type | Producer | Consumer | Lifetime | Logout | Wipe | Invalidation | Notes |
|---|---|---|---|---|---|---|---|---|---|
| `_keyMissYouTotal` | `miss_you` | `int` | `HomepageState.fetchTotalMissYou`, `HomepageState.addMissYou` | `HomepageState._loadFromCache` | Until overwrite / 60s freshness gate | `p.clear()` | `clearAppCache` | `CacheService.needsRefresh(kMissYou)` time-based (60s) | Not changed by `sendMissYou` checkpoint update |
| `_keyMoodMe` | `mood_me` | `String` (emoji) | `MoodState.fetchMyMood`, `MoodState.updateMood` | `MoodState.loadCache` | Until overwrite | `p.clear()` | `clearAppCache` | `CacheService.kMoods` checkpoint | |
| `_keyMoodPartner` | `mood_partner` | `String` (emoji) | `MoodState.fetchPartnerMood` | `MoodState.loadCache` | Until overwrite | `p.clear()` | `clearAppCache` | `CacheService.kMoods` checkpoint | |
| `_keyRecentEmojis` | `recent_emojis` | `List<String>` | `MoodState.fetchRecentCoupleEmojis`, `MoodState.updateMood` | `MoodState._loadMoodScreenCache` | Until overwrite | `p.clear()` | `clearAppCache` | `CacheService.kMoods` checkpoint | Up to 10 entries, order = recency |
| `_keyTimeline` | `mood_timeline` | `List<MoodEntry>` (JSON) | `MoodState.fetchTimeline`, `MoodState.loadMoreTimeline`, `MoodState.updateMood` | `MoodState._loadMoodScreenCache` | Until overwrite (loaded history) | `p.clear()` | `clearAppCache` | `CacheService.kMoods` checkpoint | **Merged, not replaced**: when older pages are already loaded, a full refetch prepends the fresh first page to them (dedupe by `id`, entries older than the fresh tail kept) and persists the merged list (`:215-256`); with only the first page in memory the fresh page replaces it, so a shifted cache page cannot leave a hole. Residual: a row deleted server-side can linger in the merged tail until a cache clear. |
| `_keyBucketList` | `bucket_list` | `List<BucketItem>` (JSON) | `BucketState.fetchBucket`, `BucketState.loadMore`, `BucketState.applyRealtimeEvent` (debounced 2s, flushed on app-pause/dispose) | `BucketState._loadFromCache` | Until overwrite | `p.clear()` | `clearAppCache` | `CacheService.kBucketItems` checkpoint (created\_at-based) | Paged: default page size is `BucketRepository.bucketPageSize` (50). Cold start renders cached items and derives next offset from loaded length; `loadMore` appends and persists. Initial fetch / realtime resync fetches page 0. |
| `_keyGameQuestion` | `game_question` | `GameNewQuestionResponse` (JSON) | `GameState.fetchNewQuestion`, `GameState.handleQuestionInsert/Update/Delete`, `GameState.submitAnswer` | `GameState._loadFromCache` via `GameCacheLoader.loadQuestion` | Until overwritten or both\_answered | `p.clear()` | `clearAppCache` | Cleared explicitly on `both_answered` / delete (`clearCachedGameQuestion`) | Contains user names (optionA/optionB resolved on cache read by `GameCacheLoader`) |
| `_keyGameHistory` | `game_history` | `List<GameHistoryItem>` (JSON) | `GameHistoryController` (`fetch`, `loadMore`, `applyAnswer`, `removeQuestion`) through `GameState.fetchHistory`, `loadMoreHistory`, `submitAnswer` and the realtime handlers | `GameState._loadFromCache` via `GameHistoryController.restoreCached` | Until overwrite | `p.clear()` | `clearAppCache` | `CacheService.kGameAnswers` checkpoint | Paged: the cache may hold more than the rendered page; a cold start renders the first `GameRepository.historyPageSize` (5) entries and "Show more" fetches the next server page. A full refetch replaces the list with the fresh first page. |
| `_keyDriveCache` | `drive_cache` | `List<DriveItem>` (JSON) | `DriveSyncCoordinator.sync`/`syncIfChanged`/`loadMore` (through `DriveSyncCache`, including tombstone reconciliation), `DriveMutationCoordinator.upload`/`delete`/`toggleFavorite`/`addReaction` | `DriveSyncCoordinator.loadFromCache` | Until overwrite | `p.clear()` | `clearAppCache` | `CacheService.kDriveItems` checkpoint (updated\_at-based) | Full list re-serialized on every mutation; writes serialized through `CacheWriteQueue`. Sync and mutation writes capture a `DriveOperationToken` (generation + partnership + checkpoint epoch) and re-check before enqueuing and inside the queued write, so a cleared/logged-out/old-partnership snapshot is skipped |
| `_keyFavoritesCache` | `favorites_cache` | `List<DriveItem>` (JSON) | `DriveFavoritesCoordinator.load`/`loadMore`/`removeTombstonedItems`/`persist`, `DriveMutationCoordinator.delete`/`toggleFavorite` | `DriveFavoritesCoordinator.load` (cache-first) | Until overwrite | `p.clear()` | `clearAppCache` | `CacheService.kFavoritesItems` checkpoint (`favorites.created_at` + count) | Partnership-scoped first-page/paged snapshot plus `_keyFavoritesHasMore`; tab activation revalidates through `favorites_change_probe()` and skips the full fetch when unchanged; tombstone reconciliation loads this cache even when the screen was never opened; coordinator and mutation persistence are guarded by the same operation token |
| `_keyUserProfile` | `user_profile` | `User` (JSON) | `ProfileState.loadProfile`, `ProfileState.updateDisplayName`, `ProfileState.completeProfileOnboarding`, `ProfileState.uploadProfilePhoto` | `ProfileState.loadProfile` (cache-first) | Until overwrite | `p.clear()` | `clearAppCache` | **None** — only overwritten on explicit `loadProfile(force)` | Plaintext, written by `User.toCacheJson` (`auth_models.dart:69-79`): keeps display metadata, `partnershipCode` and `profileOnboardingCompletedAt`, omits `email`/`auth_id` |
| `_keyPartnerProfile` | `partner_profile` | `User` (JSON) | `ProfileState.loadProfile` | `ProfileState.loadProfile` (cache-first) | Until overwrite | `p.clear()` | `clearAppCache` | **None** | Same cache serializer as `user_profile` |
| `_keyProfilePicVersion` | `profile_pic_version` | `int` (millisecondsSinceEpoch) | `ProfileState.uploadProfilePhoto` | `ProfileState.versionedProfilePicUrl` (via `ApiService.versionedMediaUrl`), rendered by `ProfileScreen`, `HomepageScreen`, `GameScreen` | Until overwrite | `p.clear()` | `clearAppCache` | Appended as `?v=<version>` to the own-avatar media URL so `MediaCacheService` keys on the latest picture; on upload the superseded entry is dropped with `MediaCacheService().invalidate(previousUrl, version: previousVersion)` |
| `_keyCoupleEmojis` | `couple_emojis` | `{partnership_id, emojis}` (JSON) | `ProfileState.updateCoupleEmojis`, `ProfileState.refreshFromRealtime` | `SplashScreen._loadCoupleEmojis`, `ProfileState.loadProfile` | Until overwrite / partnership gone | `p.clear()` | Not removed by `clearAppCache`; the post-wipe `loadProfile` re-saves the current value | Overwritten by `refreshFromRealtime`; cleared (`clearCoupleEmojis`) only when the partnership is gone with no pending cancellation | Read only when the stored `partnership_id` matches the active one, so a stale value from a previous pair is ignored |

### SharedPreferences — Checkpoints (CacheService)

> Checkpoint keys are stored as `chk_x:<partnership_id>` while a partnership is active and purged with the feature caches on partnership transitions. Cold-start compare happens inside a single partnership's namespace only.

| Key constant | Storage key string | Data type | Producer | Consumer | Lifetime | Logout | Wipe | See §Checkpoints |
|---|---|---|---|---|---|---|---|---|
| `kGameAnswers` | `chk_game_answers` | `String` (ISO timestamp or `EMPTY`) | `GameCheckpointWriter.saveGameAnswersCheckpoint` (from `GameHistoryController.fetch`, `GameState.submitAnswer` and `GameState.handleAnswerInsert`) | `BaseRepository.hasChanges` via `GameRepository.hasNewGameActivity` | Until overwritten | `CacheService.clearAll` → `p.remove` | **Not cleared** (survives wipe) | §Checkpoints |
| `kGameQuestions` | `chk_game_questions` | `String` (ISO timestamp or `EMPTY`) | `GameCheckpointWriter.saveQuestionCheckpoint` (from `GameState._fetchActiveQuestion`) | `BaseRepository.hasChanges` via `GameRepository.hasNewGameActivity` | Until overwritten | `CacheService.clearAll` → `p.remove` | **Not cleared** | §Checkpoints |
| `kMoods` | `chk_moods` | `String` (ISO timestamp or `EMPTY`) | `MoodState._updateMoodsCheckpoint` | `BaseRepository.hasChanges` via `MoodRepository.hasNewMoods` | Until overwritten | `CacheService.clearAll` → `p.remove` | **Not cleared** | §Checkpoints; written from the newest server `created_at`, never the device clock |
| `kBucketItems` | `chk_bucket_items` | `String` (ISO timestamp or `EMPTY`) | `BucketState._updateBucketCheckpoint` | `BaseRepository.hasChanges` via `BucketRepository.hasNewBucketItems` | Until overwritten | `CacheService.clearAll` → `p.remove` | **Not cleared** | §Checkpoints |
| `kDriveItems` | `chk_drive_items` | `String` (ISO timestamp or `EMPTY`) | `DriveSyncCache.saveDriveCheckpointFromProbe` (from `DriveSyncCoordinator.sync`/`hasChanges`) | `DriveRepository.fetchChangeProbe` (compared against `public.drive_change_probe()`), `fetchDriveItemsIncremental` and `fetchDeletedDriveItemsIncremental` (as query bound) | Until overwritten | `CacheService.clearAll` → `p.remove` | **Not cleared** | §Checkpoints; the only Drive incremental cursor, shared by the active (`v_drive_active_items`) and tombstone (`v_drive_deleted_items`) reads |
| `kDriveLastSuccessfulSync` | `chk_drive_last_successful_sync` | `String` (ISO device-clock timestamp) | `DriveSyncCache.recordSuccessfulSync` after a completed `sync`, `syncIfChanged` or a no-change validation; also written by `hasChanges` only while the previous value is inside the 90-day window | `DriveChangeProbeService.needsStaleReconciliation`/`isStaleSuccessfulSync` (staleness gate used by `DriveSyncCoordinator.hasChanges`) | Until overwritten | `CacheService.clearAll` → `p.remove` | **Not cleared** | §Checkpoints; not an incremental cursor — it records *when* synchronization last succeeded, while `kDriveItems` records the server watermark. Captured before the probe in `hasChanges`/`sync`, so a late realtime refresh cannot make a stale device look fresh |
| `kFavoritesItems` | `chk_favorite_items` | `String` (`max(updated_at)\|count`) | `DriveFavoritesCoordinator.load` | `DriveRepository.fetchFavoriteChangeProbe` (compared against `public.favorites_change_probe()`) | Until overwritten | `CacheService.clearAll` → `p.remove` | Partnership-scoped; the RPC maps `favorites.created_at` to the uniform `max_updated_at` field and filters both the timestamp and count to favorites whose item is still active. A null timestamp with count 0 is a valid probe result: it is compared against the saved `max\|count` string, so a drop to zero still refreshes |
| `kMissYou` | `chk_miss_you` | `String` (ISO timestamp or `EMPTY`) | `HomepageState.fetchTotalMissYou`, `HomepageState.sendMissYou` | `CacheService.needsRefresh` (time-based freshness gate, 60s) | Until overwritten | `CacheService.clearAll` → `p.remove` | **Not cleared** | §Checkpoints |

### SharedPreferences — App Preferences (outside StorageService)

| Key | Storage key string | Producer | Consumer | Notes |
|---|---|---|---|---|
| `LanguageHelper.storageKey` | `app_language_code` | `LanguageProvider.setLocale` | `LanguageProvider.loadSavedLocale`, `NotificationService.showRemoteMessage` | **Preserved on logout** — `StorageService.clearAll()` re-persists it after `p.clear()` (device-level preference) |
| `ThemeProvider.storageKey` | `app_theme_mode` | `ThemeProvider.setThemeMode` (stores the `ThemeMode` enum name) | `ThemeProvider.loadSavedMode` (before `runApp`), `MaterialApp.themeMode` via the root `Selector2` | **Preserved on logout** — re-persisted by `StorageService.clearAll()` alongside the language key; an unrecognized value falls back to `dark` |

### Media File Cache (flutter\_cache\_manager)

| Manager | Cache key / DB name | Max objects | Stale period | URL keys used | Consumer | Clear on logout/wipe? |
|---|---|---|---|---|---|---|
| `MediaCacheManager` (singleton, reached through `MediaCacheService`) | `justus_media_cache` | 300 | 30 days | Stable R2 key as cache key (bare `uploads/...` / `profile/...`); an optional `#v=<version>` suffix gives updated content its own entry. `MediaCacheService.cacheKeyFor()` normalizes bare keys and resolved `/api/v1/media/file?filename=...&v=...` URLs to that same key, so every consumer of one object shares a single entry. `getFile()`/`getCachedFile()` return local files; `manager` is the default for `ProtectedNetworkImage` and is passed to `CachedNetworkImage` | `DriveGridItem` (favorites grid), `DriveTimelineThumbnail` (Drive timeline image/video cells, through `ProtectedNetworkImage`), `ProtectedNetworkImage` (Drive detail images and `VPAvatar`), `DriveItemScreen` video and audio playback, `MediaExportService` (Drive "Save to device") | **YES** — `MediaCacheService().clear()` from both `logout()` and `wipeAppData()`; single-file `MediaCacheService().invalidate()` on profile-photo upload |

No protected media is written to `DefaultCacheManager`; the app no longer keeps or purges that store at all. The custom file service also handles the backend's `302` to the signed R2 URL explicitly: the follow-up request to R2 carries no `Authorization` or `X-Device-Fingerprint`, so those never leave the JustUS backend (Dart strips only `Authorization` automatically on redirects).

Concurrent requests for the same stable key reuse one download: `flutter_cache_manager`'s `WebHelper` keeps one in-flight `BehaviorSubject` per cache key, so `CachedNetworkImage`, `getFile()` and `getCachedFile()` all join the same request. Failed downloads leave no cache entry (`putFile` runs only after the byte stream completes); version-aware `invalidate(key, version:)` removes the versioned, unversioned and legacy resolved-URL keys. Each removed key also bumps a per-key invalidation counter: a download that started before the removal is discarded and retried when it completes, so a late result cannot restore the entry that was just invalidated. `clear()` instead bumps a global clear generation: a `getFile()` download running at that moment deletes its late write and fails, without downloading again, so previous-account or dissolved-partnership media cannot reappear after logout, wipe or a partnership change.

Retention is one policy on the single `MediaCacheManager`: the named `stalePeriod` (30 days) and `maxObjects` (300) constants in `media_cache_manager.dart`. `flutter_cache_manager` performs the cleanup itself — unused entries past the stale period are removed and, above the object limit, the least-recently-used files are evicted first. Its cleanup does not know whether a file is open, so `MediaCacheService` pins entries in active use: `acquire(key)`/`release(key)` keep a per-entry refcount, and the cache-info repository filters pinned keys out of both cleanup lists. `invalidate()` on a pinned entry is deferred until the last release, and `getFile()` never deletes a pinned entry. `ProtectedNetworkImage` (while mounted), `DriveItemScreen` playback and `MediaExportService` hold pins for as long as they need the file. On top of that, the app invalidates media eagerly: `DriveMutationCoordinator` drops a locally deleted item's original and thumbnail, `DriveSyncCoordinator` does the same when a tombstone (or realtime removal batch) is reconciled, and `PartnerState` empties the whole protected-media cache when a partnership dissolves or changes id. A first-page refresh no longer scans the rest of the drive to guess deletions, so entries for items merely outside the visible page are left to the 30-day/LRU policy. `clear()` (logout, wipe) still empties everything, pinned or not.

---

## JSON Serialization Offloading

All large-structure cache operations use `compute()` to offload JSON encode/decode to background isolates:

| Operation | Isolate function | Location |
|---|---|---|
| `_saveJson(Map)` | `_isolateEncodeMap` | `storage_service.dart:23` |
| `_getJson(Map)` | `_isolateDecodeMap` | `storage_service.dart:17` |
| `_saveJsonList(List)` | `_isolateEncodeList` | `storage_service.dart:25` |
| `_getJsonList(List)` | `_isolateDecodeList` | `storage_service.dart:20` |
| `ApiService._safeCall` | `_isolateDecodeResponse` | `api_service.dart:20` |

On deserialization failure (`fromJson` throws), `_getJson`/`_getJsonList` catch the error and return `null`/`[]` respectively — silent data loss masked as empty cache.

---

## Checkpoint Analysis

### How checkpoints work

`CheckpointMixin.saveMaxTimestampCheckpoint` (`:4–31` of `checkpoint_mixin.dart`) takes a list of ISO-8601 timestamp strings, parses them, sorts descending, and writes the maximum as the new checkpoint. If the list is empty, it writes `CacheService.kCheckpointEmpty = 'EMPTY'`. Every write is epoch-gated: a checkpoint produced by a fetch is dropped if a `clear()` (logout, wipe, partnership switch) happened while that fetch was in flight, so a stale snapshot cannot resurrect a checkpoint for data that has just been purged. Drive sync/favorites additionally check their `DriveOperationToken` (generation, partnership scope and checkpoint epoch) before any checkpoint advance and before persisting caches (47.6).

`BaseRepository.hasChanges` (`:79–108` of `base_repository.dart`) compares the checkpoint against the server's `max(field)` queried from Supabase:
- `checkpoint == null` → true (never synced)
- `serverMax == null` (server has no rows) → true if checkpoint is not `EMPTY` (data was deleted)
- Both parseable → true if `serverDate.isAfter(checkpointDate)` (strict `>`)
- Equal timestamps → **false** (treated as no change)

`loadWithChangeDetection` (`:46–58` of `base_state.dart`) orchestrates: load cache → if `hasChanges` → `unawaited(fetchFromNetwork)` (fire-and-forget, no await).

Checkpoint keys are partnership-scoped (`chk_x:<partnership_id>` via `CacheService._scoped`), so `hasChanges` always compares within the current partnership's namespace; a partnership transition clears all checkpoint variants.

### Per-checkpoint analysis

**chk\_game\_answers** (`CacheService.kGameAnswers`)
- Updated by: `GameCheckpointWriter.saveGameAnswersCheckpoint` (`game_checkpoint_writer.dart`) - max of `game_answers.updated_at` filtered by `[uid, partnerId]`.
- Compared field: `game_answers.updated_at` — bumped on every UPDATE by the `set_public_game_answers_updated_at` BEFORE-UPDATE trigger (including the upsert in `submitAnswer`), so partner answer changes are detected by checkpoint on cold start and polling fallback.

**chk\_game\_questions** (`CacheService.kGameQuestions`)
- Updated by: `GameCheckpointWriter.saveQuestionCheckpoint` (`game_checkpoint_writer.dart`, called from `GameState._fetchActiveQuestion`) - max of `game_questions.created_at` for the active question.
- Compared field: `game_questions.created_at` — detects a partner-created question on cold start / polling, since inserting a question is an INSERT (completion is an UPDATE handled by Realtime and does not advance `created_at`).

**chk\_moods** (`CacheService.kMoods`)
- Updated by: `MoodState._updateMoodsCheckpoint` (`:70–79` of `mood_state.dart`) — max of all timeline entry `createdAt` + `userMoodUpdatedAt` + `partnerMoodUpdatedAt`.
- Compared field: `moods.created_at`.
- Insert-only table → no update-miss issue.
- Boundary miss: new mood row with `created_at` exactly equal to the checkpoint max would be treated as `isAfter` → false → missed. Same-timestamp miss is unlikely in practice.

**chk\_bucket\_items** (`CacheService.kBucketItems`)
- Updated by: `BucketState._updateBucketCheckpoint` (`:59–65` of `bucket_state.dart`) — max of `items[i].updatedAt`.
- Compared field: `bucket_items.updated_at` — bumped on every UPDATE by the `set_public_bucket_items_updated_at` BEFORE-UPDATE trigger (including `toggleBucketItem`), so partner done-toggle changes are detected by checkpoint on cold start and polling fallback.
- Deletion still invisible to the checkpoint (rows disappear without a timestamp to compare) — Realtime DELETE + polling `refreshFromRealtime()` cover it.

**chk\_drive\_items** (`CacheService.kDriveItems`)
- Updated by: `DriveSyncCache.saveDriveCheckpointFromProbe` (invoked by `DriveSyncCoordinator`) after a full first sync (falling back to the max of the existing checkpoint and the newest active + tombstone `updated_at` when the probe has none), or after a completed incremental sync with the probe's `max_updated_at`.
- Compared field: `max(drive_items.updated_at)` over every partnership row including tombstones, returned by the `public.drive_change_probe()` RPC; `item_count` counts only `deleted_at IS NULL` rows. Reaction inserts, emoji changes and deletes bump the parent `drive_items.updated_at` through `touch_public_drive_items_from_reaction`, so reaction-only changes are visible to this cursor.
- Revalidation cost: one RPC per cycle. `DriveChangeProbeService` memoizes the probe for 10 s and shares it between the change gate and `sync`; realtime checks (`syncIfChanged`) invalidate the memo first and then share the fresh probe, so a changed burst still costs one RPC. A failed probe is not memoized and is reported as an `undetermined` `DriveChangeOutcome`; the cache-first `hasChanges()` gate keeps its conservative "no changes" answer, while a realtime/lifecycle `syncIfChanged()` falls back to the incremental sync path. The memo is dropped on every local cache write and in `clear()` (logout / partnership switch), and is tagged with the partnership scope that fetched it so an old-scope probe is not reused in a new namespace.
- Incremental sync: `fetchDriveItemsIncremental` applies `gte('updated_at', checkpoint)` in explicit 30-row pages and reads every page until a short page ends the set; there is no page cap. Equal timestamps are re-fetched and safely replace by id.
- Tombstone read path: `fetchDeletedDriveItemsIncremental` reuses the same checkpoint and 30-row pages against `v_drive_deleted_items`, selecting only `id, name, metadata, updated_at, deleted_at` ordered by `updated_at` then `id`. A `null`/`EMPTY` checkpoint returns an empty page without querying and a malformed one fails; the method never advances the cursor. `DriveSyncCoordinator.sync` (including `syncIfChanged` for realtime and lifecycle triggers) reads every active/tombstone page through `DriveSyncPager` and reconciles them through `DriveTombstoneReconciler`. An unavailable probe does not suppress a realtime/lifecycle sync: the incremental reads still run and the checkpoint advances only to the max of the previous cursor and the observed active/tombstone timestamps.
- **Deletion detection**: a soft delete moves the row into `v_drive_deleted_items`, and the tombstone list is the deletion signal; reconciliation drops the ids from the drive/favorites lists and caches and invalidates their media. The probe's active-only `item_count` is not used to infer deletions (it only drives Show more). A same-count swap (insert + delete between refreshes) is still covered by the tombstone timestamp, so no count heuristic is needed.

**chk\_drive\_last\_successful\_sync** (`CacheService.kDriveLastSuccessfulSync`)
- Written by: `DriveSyncCache.recordSuccessfulSync` (`DateTime.now().toUtc().toIso8601String()` — local clock), after a completed full or incremental sync (including a realtime `syncIfChanged`), or a `hasChanges` validation that found no change. It is not part of a `saveMaxTimestampCheckpoint` comparison.
- Read by: `DriveChangeProbeService.needsStaleReconciliation`/`isStaleSuccessfulSync` (called by `DriveSyncCoordinator.hasChanges`), which treat a missing, unparseable or `>= 90`-day-old value as stale. With persisted Drive or favorites data present this forces a sync even when the probe watermark is unchanged; a fresh install with no persisted caches skips the exceptional path.
- **Why**: `retentionJob.sweepExpiredDriveTombstones` physically removes tombstones after 90 days, so `chk_drive_items` can never advance for a device that stayed offline longer than the recovery window. This timestamp detects that condition instead of relying on a watermark that may never move.
- **Recovery**: `DriveStaleCacheReconciler.reconcile` (invoked by `DriveSyncCoordinator`) reads the authoritative active IDs in 30-row pages through `DriveSyncPager.fetchAllActiveIds` (`fetchActiveDriveItemIds`, `id` only, ordered by `id`), verifies the probe is unchanged before and after (same `max_updated_at` and `item_count`) through `DriveChangeProbeService`, removes every cached ID absent from the active set from both the Drive and favorites caches, and invalidates their media. Both timestamps advance only after the whole run and both cache writes succeed; a failure leaves them unchanged for a retry.
- **Boundary**: a device under 90 days old, ordinary launches and realtime syncs never run the ID scan — the normal incremental path is unchanged.

**chk\_miss\_you** (`CacheService.kMissYou`)
- Updated by: `HomepageState.fetchTotalMissYou` (`:51–54` of `homepage_state.dart`) and `sendMissYou` (`:78–80`) — writes `DateTime.now().toUtc().toIso8601String()` (local clock, not server time).
- Compared field: none — `CacheService.needsRefresh` (`:40–50`) uses this as a **time-based freshness gate** (60-second TTL). Does not compare against server data. Fine as designed.

### Cross-partnership checkpoint namespacing (invariant)

**Invariant**: while a partnership with id `N` is active, no cache or checkpoint key from another partnership can be read or written — feature caches are stored as `base:N` and checkpoints as `chk_x:N` (`StorageService._feat`, `CacheService._scoped`). The active namespace is bound at `AuthState.init` cold start (`storage_service.dart:setActivePartnership`) and after every partnership-id write.

On a genuine partnership transition the old scope is purged — feature caches and checkpoints are removed for the base (legacy unscoped), old, and new scopes, in both `StorageService.savePartnershipId` and `StorageService.clearPartner` (`purgeCacheVariants` + `CacheService.purge`). Writes with an unchanged id (cold start, realtime refresh) never purge, so caching survives app restarts.

In-flight Drive operations capture a `DriveOperationToken` at start containing the Drive generation (`DriveState.clear()` bumps it), the active `StorageService.activePartnershipId`, and `CacheService.checkpointEpoch`. The sync coordinator (with its probe, pager, cache, tombstone and stale-cache collaborators) and the favorites coordinator re-check it after every await and before state, probe, cache, favorites, checkpoint, media-eviction or listener updates; cache persistence re-checks before enqueuing and inside the queued `CacheWriteQueue` closure. A sync started under an old partnership therefore cannot write its late snapshot into the new partnership namespace, including an already-queued write.

1. A new partnership's cache miss → checkpoint `null` → `hasChanges` **true** → refetch.
2. Old-partnership keys are physically removed, so no stale data can be read even if scoping were bypassed.
3. Checkpoint-based hasChanges comparisons stay within a single partnership's namespace.
4. A late old-scope Drive sync/favorite result is discarded and cannot recreate cache/checkpoint keys in the new namespace.

**Tests**: `Flutter/test/partnership_scope_test.dart` covers namespacing, no-purge-on-same-id, purge on transition, `clearPartner` reset, and wipe/logout namespace clearing. `Flutter/test/drive_sync_test.dart` 47.6 covers a mid-flight sync cleared before its gated response arrives (items, favorites cache, drive cache and checkpoints stay clean; a later sync works) and a partnership switch during an incremental sync (the late old-partnership row is not written into the new `:9` namespace).

**Assumption**: `partnerships.id` values are never reused after dissolution; combined with the transition purge this guarantees a fresh namespace per partnership history.

---

## Cache Expiration & Eviction

| Cache | Expiration | Eviction | Max size | Notes |
|---|---|---|---|---|
| `MediaCacheManager` (file cache, via `MediaCacheService`) | `MediaCacheManager.stalePeriod` = 30 days | LRU after `MediaCacheManager.maxObjects` = 300 objects (`maxNrOfCacheObjects`); entries pinned by `MediaCacheService.acquire()`/`release()` are skipped, and their invalidation is deferred until release | 300 objects | `flutter_cache_manager` internal SQLite DB. Single policy for every protected media type. Eager invalidation: deleted Drive item media and dissolved-partnership media; cleared on logout and wipe (`MediaCacheService().clear()`). |
| SharedPreferences feature caches | **No TTL** | Never evicted | N/A | Overwritten on each fetch. Multiple concurrent writes can race (see §Edge Cases). |
| Checkpoints | **No TTL** | Never evicted until overwritten | N/A | Reset on logout (`CacheService.clearAll`), **wipe** (`CacheService.clearAll` from `wipeAppData`), or explicit force-refresh (`clearCheckpoints`). |
| `PartnershipRepository._activePartnershipFuture` | In-memory only | Invalidated by `clearPartnershipCache()`, a user-id mismatch, or logout | 1 future | Static map in `PartnershipRepository` (`:9–10`). Clears on every realtime partnership event and at the start of `AuthState.logout()`; a call for a different user-id also discards it before the cached future is returned. |

---

## Logout Behavior

`AuthState.logout()` (`:777–801` of `auth_state.dart`):

1. `PartnershipRepository.clearPartnershipCache()` — drops the memoized active-partnership future before any teardown work, so the next account always queries the server instead of inheriting the previous user's partnership.
2. `_authRepo.signOut()` — clears the Supabase session in memory. Best-effort: a GoTrue/network failure is logged and the remaining teardown still runs.
3. `CacheService.clearAll()` — removes all 7 checkpoint keys from SharedPreferences.
4. `StorageService.clearAll()` — `p.clear()` removes **all** SharedPreferences keys (feature caches and every constant in StorageService) **except `app_language_code`, `app_theme_mode`, and `notifications_enabled` (when present; its missing-key default is now `true`), which are read before and re-persisted after the clear**; `_secureStorage.deleteAll()` removes the session ids and secrets, but `_keyDeviceFingerprint` is read before the `deleteAll()` and re-persisted after it, so it survives logout.
5. `ApiSessionState.clearHeadersCache()` (via `AuthState`'s injected state or `ApiService.clearHeadersCache()` for the default state) — clears the cached device fingerprint and request binding secret; the next `_buildHeaders` re-reads the preserved fingerprint from secure storage, so no new UUID is ever minted by a logout.
6. `MediaCacheService().clear()` — empties the on-disk `MediaCacheManager` store, so the previous account's profile pictures and drive media never survive into the next session. Best-effort: platform failures are logged and never block logout (same service method `wipeAppData` uses).

**Net effect**: All cached feature data, identity, and tokens are wiped. The language (`app_language_code`), theme (`app_theme_mode`), notifications-enabled and **the device fingerprint** are preserved as device-level state. The media file cache (`MediaCacheManager`) **is** cleared by `MediaCacheService().clear()`.

---

## Wipe Behavior

`ProfileState.wipeAppData()` (`:151–163` of `profile_state.dart`):
1. Backend `POST /api/v1/user/wipe` — server deletes the user's data.
2. `StorageService.clearAppCache()` — removes the feature-cache SharedPreferences keys.
3. `CacheService.clearAll()` — removes all 7 checkpoint keys (base + scoped variants).
4. `MediaCacheService().clear()` — empties the `MediaCacheManager` file store (best-effort; platform failures are logged, never fail the wipe).
5. Feature states `clear()` — resets in-memory state.
6. `RealtimeSyncService.refreshChannel()` — resubscribes after suppress/resume.

**Not wiped by wipe**: `app_language_code`, `username`, `partner_display_name`. `clearAppCache()` deliberately leaves these account-identity keys in place: `username` is read by every `notifyPartnerOnce` call and by cached game labels, so removing it would leave them nameless until the next login; `partner_display_name` self-corrects on the next `setPartner`. Checkpoints and media files *are* cleared, so a fresh login genuinely starts empty and no previous media thumbnails pop from disk.

---

## Edge Cases & Race Conditions

### `StorageService.prefs` lazy initialization

`StorageService.prefs` (`:85–89`) — `_prefs ??= await SharedPreferences.getInstance()`. If `init()` was never called (not expected in production, but possible in tests), `_prefs` is null and the async getter re-initializes lazily. `main()` calls `init()` before any other code runs. Test infrastructure calls `StorageService.resetForTest()` in `setUp` alongside `SharedPreferences.setMockInitialValues({})`.

---

## Security Considerations

1. **Profile caches omit account PII but remain plaintext**: `user_profile` and `partner_profile` are unencrypted SharedPreferences JSON, written with `User.toCacheJson` (`auth_models.dart:69-79`), which drops `email` and `auth_id`. `partnershipCode` is kept because the share-code tile in `ProfileScreen` reads it from the cache before the network refresh; `profileOnboardingCompletedAt` is kept so cached profile state retains the personal onboarding timestamp. Display name, profile-picture URL, `partnershipCode` and `profileOnboardingCompletedAt` remain readable on a rooted/jailbroken device.

2. **Media files not encrypted on disk**: flutter\_cache\_manager stores files in the app cache directory in plaintext. On a compromised device, cached R2 media (including profile pictures) is readable.

---

## Invariants

1. **`StorageService.init()` must be called before any read/write.** Satisfied by `main()` (`:49`). `prefs` lazy-inits as safety net.
2. **`clearAll()` must be called on every logout.** `AuthState.logout` satisfies this (`:537`). No other logout path exists.
3. **Feature caches are partitioned per-partnership, not per-user.** Read/write keys are namespaced with the active partnership id (`base:<partnership_id>`), so one account's cached data under partnership A is never exposed under partnership B; transitions purge all variants. Logout must clear all data — `StorageService.clearAll()` satisfies this by calling `p.clear()`.
4. **Feature caches cannot be read before `loadWithChangeDetection` completes.** This is an architectural invariant — all feature state reads (from UI) occur after `init()` completes. Violated only if realtime events arrive before init finishes (possible during startup).
5. **`MediaCacheService` and `MediaCacheManager` are singletons** (`media_cache_manager.dart:11–12`). Only one instance exists per process. The `Config` (stalePeriod, maxNrOfCacheObjects) is fixed at construction time.
6. **Checkpoints are written after every successful network fetch.** Every `fetchFromNetwork` path writes a checkpoint. Partial failures (e.g. `fetchActiveQuestion` succeeds but `fetchHistory` fails) may leave checkpoints inconsistent with the actual cache state. The checkpoint reflects whatever was fetched, not the full intended fetch.

---

## Tests

| Test file | Storage coverage |
|---|---|
| `Flutter/test/mood_state_test.dart` | Verifies `updateMood` writes to `StorageService.getMood('me')` on success (`:47–54`). On error `updateMood` fully rolls back `_recentEmojis`/timeline and never writes the optimistic `id:0,userId:0` phantom to the cache; the timeline never receives a provisional entry, so the first mood waits for the server timestamp, and success prepends the server-confirmed entry. Verifies `initHome` reads cached moods (`:80–90`). Uses `SharedPreferences.setMockInitialValues({})` + mock secure storage channel. |
| `Flutter/test/game_state_test.dart` | Verifies `fetchNewQuestion` caches the question (`:67–70`). Verifies `submitAnswer` updates history. Locale changes defer the read-only question/history refresh until `init()` and coalesce multiple switches; the refresh test synchronizes on history/checkpoint completion gates. Partner-created cold-start restoration and stale-cache removal synchronize on checkpoint probes instead of polling loops or fixed sleeps. Uses `SharedPreferences.setMockInitialValues({})` + mock secure storage channel. |
| `Flutter/test/test_helpers/mock_secure_storage.dart` | Mocks `flutter_secure_storage` platform channel for test isolation. |
| `Flutter/test/drive_sync_test.dart` | Deletion detection through `v_drive_deleted_items` tombstones (not row-count drops): a partner soft delete moves the probe cursor, the tombstone drops the stale local row and advances the checkpoint; active changes stay on the incremental path; a server total above the loaded page only enables Show more. Also pins the detail item to the grid list: the open item follows an incremental sync (partner reaction) and is null after a realtime delete. `waitForInFlightUploads()` blocks until an upload settles, resolves after a successful upload inserted its item locally (`containsItem` true) and resolves after a failed upload without inserting an item. Background-sync waits await `DriveState.waitForSync()` (the real single-flight completion) instead of fixed `settleMicrotasks()` event-loop turns, including multi-page incremental syncs before asserting items, repository calls and the checkpoint. A full sync cleared while gated leaves `driveItems`, favorites/drive caches and both checkpoints untouched, then a fresh sync succeeds; an incremental sync whose partnership changes while gated cannot write the late row into the new partnership namespace, and a fresh sync writes only that namespace. A cleared upload discards its completion without inserting, caching or showing a completion message, leaves `isUploading` false and `waitForInFlightUploads()` resolvable, a stale failed upload cannot remove or overwrite a newer item, stale delete/reaction/favorite completions and rollbacks cannot restore or overwrite cleared state, favorites or caches, and fresh upload/toggle operations after `clear()` succeed. |
| `Flutter/test/drive_paging_test.dart` | Verifies the first 30-item page, Show more append/termination, independently paged favorites, cache restoration, unchanged-tab probe suppression, and force-refresh behavior. 47.11: both background loads after `state.initialLoad()` await `state.waitForSync()` (the real single-flight completion) instead of fixed `settleMicrotasks()` event-loop turns, with no `settle_helpers.dart` import. |
| `Flutter/test/drive_item_screen_test.dart` | Deleting the open item renders the deleted state (`drive_deleted`) instead of a spinner. A video item is played from the file returned by `MediaCacheService().getFile` (`VideoPlayerController.file`, not a network URL), verified with a fake video platform. An audio item sets its source to the cached local file (`setSourceUrl` with `isLocal: true`), verified through the mocked audioplayers channel. A PDF item opens the cached local file through the mocked pdfx renderer, displays the rendered page image, swipes to page 2, holds a loading state while the document is opening, and shows distinct invalid-document and download-error states. Exporting an item passes the cached bytes to `FilePicker.saveFile` under the item's original filename and MIME type with no network request, verified with a fake file-picker platform. Mocks the audioplayers and pdfx channels because the screen eagerly constructs an `AudioPlayer` and a PDF viewer. |
| `Flutter/test/drive_models_test.dart` | `DriveItem.fileName` uses the stored object's extension, so a transcoded upload (e.g. `clip.mov` stored as `.mp4`) exports as `clip.mp4` with `video/mp4`, while a matching extension is kept and a missing `original_name` falls back to the storage key's basename. |
| `Flutter/test/logout_state_reset_test.dart` | `drive.clear()` drops the memoized change probe, so the next account never inherits it. |
| `Flutter/test/device_fingerprint_persistence_test.dart` | `clearAll()` preserves `_keyDeviceFingerprint` across a logout/login cycle (same UUID returned after `clearAll` + `clearHeadersCache`) while still wiping the session-bound secure storage values (user id, tokens, binding secret) and leaves the fingerprint intact. |
| `Flutter/test/drive_cache_serialization_test.dart` | Concurrent optimistic mutation + trailing refresh serialize their cache writes — the cache ends equal to the final in-memory drive list (no older snapshot clobbering a newer one). |
| `Flutter/test/bucket_flush_test.dart` | A binding-dispatched app-pause and unmounting the mounted provider (`dispose()`) flush the pending 2s-debounced bucket cache write immediately; a disposed state no longer receives later lifecycle events. |
| `Flutter/test/bucket_paging_test.dart` | `BucketRepository.fetchBucketList` range bounding and created_at desc ordering; `BucketState` page-0 initial load, `loadMore` append / stop on short page, cold-start cache resumption, and realtime insert/delete while paged. |
| `Flutter/test/partnership_scope_test.dart` | Per-partnership namespacing of feature caches/checkpoints, no purge on same id, purge on transition, `clearPartner`/`clearAll`/`clearAppCache` namespace clearing. `chk_drive_last_successful_sync` is partnership-scoped and removed by `clearAll()`/`purge()`. |
| `Flutter/test/profile_state_test.dart` | `wipeAppData` clears checkpoints, feature caches and profile keys (runs with `test_helpers/mock_path_provider.dart` so `MediaCacheService().clear()` executes for real). `uploadProfilePhoto` persists a `profile_pic_version` that appears as `?v=` on `versionedProfilePicUrl`, a fresh `ProfileState` restores it, an unversioned profile renders the plain URL, and `clear()` drops it. `clear()` during an in-flight load discards the late result (state and storage stay empty) and the next load queries the server again. Shared couple emoji: `loadProfile` restores the cache only for the active partnership, `updateCoupleEmojis` saves/rolls back, `refreshFromRealtime` applies the server anniversary + emoji, keeps them during a reversible cancellation and clears them once the pair is gone, and `clear()` resets the emoji to `❤️`. Personal onboarding: `completeProfileOnboarding` persists the display name and `profileOnboardingCompletedAt` in state and cache, preserves an existing timestamp on repeat, failure returns `false` leaving state/cache unchanged, and successful display-name/anniversary/emoji edits keep the timestamp. |
| `Flutter/test/couple_emoji_test.dart` | `PartnershipResponse` parses `couple_emojis` and defaults to `❤️`; `PartnershipRepository.updateCoupleEmojis` calls the `partnership_update_couple_emojis` RPC with the active partnership id, invalidates the cache so the next fetch returns the new emoji, propagates RPC failures and fails without calling the RPC when there is none (never updating `partnerships` directly); the cache reads only the matching partnership id, survives `clearPartner()` (reversible cancellation) and is removed by `clearAll()` (logout). |
| `Flutter/test/logout_media_cache_clear_test.dart` | `logout()` — not just `wipeAppData` — empties both on-disk media stores: files seeded into `MediaCacheManager` via `putFile` are verified present before logout and gone after (falsifiable — reverting the `MediaCacheService().clear()` call in logout breaks the test). Runs with `test_helpers/mock_path_provider.dart`. |
| `Flutter/test/media_cache_service_test.dart` | `MediaCacheService` cache-key contract: `getFile` returns a seeded file without a network request, a loopback `getFile` downloads once and later calls return the same local file with no second request, `#v=<version>` entries stay separate from the base key, `cacheKeyFor` normalizes bare keys / resolved URLs / `v=` versions to one stable key, `invalidate` drops the versioned, unversioned and resolved-URL entries, an `invalidate` during an in-flight loopback download makes the completed request discard its result and re-download instead of restoring the removed entry, a `clear` during an in-flight loopback download makes it fail without leaving a cache entry or issuing a second request, `clear` empties the store, and `MediaCacheManager().config` exposes the centralized `stalePeriod` / `maxNrOfCacheObjects` policy. 37.4 (see `docs/fixing-phase-log.md` § Item index) active-file protection: an entry held with `acquire()` survives `invalidate()` until `release()`, and the cleanup repository's `getObjectsOverCapacity` / `getOldObjects` exclude pinned keys until release. Runs with `test_helpers/mock_path_provider.dart`. |
| `Flutter/test/drive_sync_test.dart` | Tombstone reconciliation plus media eviction: a successful local delete drops the item's cached original and thumbnail; a partner delete is reconciled from its tombstone (loaded or fallback media keys) while still-present media is kept; duplicate and unknown IDs are idempotent, one removed row rewinds the page offset once, the open detail item disappears and the persisted drive/favorites caches are filtered; a failed tombstone read leaves the checkpoint and the active changes untouched; a force refresh does not scan the rest of the drive or query tombstone history without a checkpoint. 47.6: clear-during-sync and partnership-switch-during-sync guards keep stale snapshots out of memory, caches, checkpoints and the new partnership namespace. 47.7: clear-during-upload and stale delete/reaction/favorite completions keep cleared/new state, favorites, caches, messages and upload flags untouched while fresh operations succeed. |
| `Flutter/test/drive_sync_coordinator_test.dart` | 41.7 tombstone pipeline at the coordinator level: a partner soft delete is reconciled from the tombstone page after one shared probe; duplicate/unknown IDs remove once and rewind the offset once; an absent checkpoint reloads the first active page without querying tombstone history; tombstones received during an in-flight sync are buffered and drained when it finishes, and only then does the checkpoint advance. 47.2 unified change gate: `syncIfChanged` with no server change issues one probe and zero active/tombstone reads; a changed `syncIfChanged` runs one incremental active page plus its tombstone and advances the checkpoint to the probe watermark; concurrent requests during an in-flight sync coalesce single-flight into one follow-up run (two total fetches, one follow-up probe). 47.5: `waitForSync()` stays pending while the gated in-flight sync and its queued follow-up run are unfinished and resolves only after the follow-up persists items and the advanced checkpoint. 47.9: a transient probe failure during realtime `syncIfChanged()` is not treated as no changes — the incremental active/tombstone path runs and recovers, a persistently failing probe runs one bounded fallback (gate + sync probe, no retry loop), the cache-first `hasChanges()` gate remains conservative with zero fetches, and an unavailable probe with no observed changes preserves the existing checkpoint. 47.10: a request queued during a gated in-flight sync survives when that run fails and is processed as the follow-up run while the failure is still rethrown; repeated failures triggered from the failing hook stop at `maxConsecutiveSyncFailures` (3), and a later manual `syncIfChanged()` starts a fresh drain, persists items and advances the checkpoint. 41.11 offline recovery: a missing, malformed or exactly-90-day-old last-successful-sync with persisted caches forces the ID scan while 89 days 23 hours keeps the incremental path; a fresh install skips the scan; a multi-page (30-item) ID scan preserves active rows and removes purged ones from both caches and media; a probe change during the scan or a failed ID page aborts with both timestamps and caches unchanged; a failed favorites persist leaves both timestamps unchanged and a retry completes; a valid timestamp never scans active IDs. |
| `Flutter/test/drive_favorites_coordinator_test.dart` | 41.7 favorites side: `removeTombstonedItems` loads the persisted favorites cache even when the screen was never opened, deduplicates IDs, rewinds the next offset by the rows actually removed, and reports an unknown-only batch as unchanged. |
| `Flutter/test/partner_state_test.dart` | Partnership lifecycle, including 37.4 (see `docs/fixing-phase-log.md` § Item index): a dissolved partnership clears the protected media cache. |
| `Flutter/test/test_helpers/mock_path_provider.dart` | Mocks `plugins.flutter.io/path_provider` so `flutter_cache_manager` works in widget tests. |
| `Flutter/test/api_service_test.dart` | Covers HTTP error handling and the binding-secret lifecycle (cached / missing / rejected-as-stale) with an injected `ApiSessionState`, plus session isolation (separate caches/callbacks), `StorageService.saveRequestBindingSecret` not mutating any `ApiService` session cache, and the `resetSessionStateForTest()` reset seam. |
| `Flutter/test/base_state_test.dart` | Frame coalescing (`BaseState.notifyListeners`) — same-frame mutations collapse to one notification, a later frame notifies again, the pending flag resets even with no listener attached, and a mutation made with no other frame source scheduled still reaches the listener (the state requests the delivering frame). `runSafe` loading/message contract, `handleResult` per-branch notification + `ErrorHandler` forwarding, `loadWithChangeDetection` ordering, and Completer-gated fire-and-forget behavior: the public future returns before the background fetch finishes, then the test releases the gate and awaits its completion or handled error without fixed delays. Checkpoints: the real `BaseRepository.hasChanges` comparison against a mocked `SharedPreferences` and a stubbed server timestamp — absent checkpoint, unchanged timestamp, newer, older, the `EMPTY` sentinel, emptied table, and unparseable date on either side. Change gate: an unchanged server timestamp performs zero fetches **and** zero checkpoint writes and leaves the stored value byte-identical (with a positive control proving the gated writer is reachable), and `MoodState.initHome` keeps both the network and the `kMoods` checkpoint untouched while `hasNewMoods` is false, fetches both moods and advances the checkpoint when it is true, and stays closed when no user id is stored. |

**Not covered by tests**: `StorageService` direct read/write paths (non-feature) apart from the fingerprint-preservation path, `CheckpointMixin`, `CacheService.needsRefresh`. (Concurrent cache write races and bucket dispose/app-pause flush are covered; `BaseRepository.hasChanges` and `loadWithChangeDetection` are covered by `test/base_state_test.dart`, including the zero-fetch/zero-write outcome for an unchanged checkpoint. Media-cache clearing is covered on both paths — logout by `test/logout_media_cache_clear_test.dart`, wipe by `test/profile_state_test.dart`.)

---

## Implementation Status

| Component | Status |
|---|---|
| `StorageService` (SharedPreferences + secure storage) | IMPLEMENTED |
| `CacheService` (checkpoints + freshness gate) | IMPLEMENTED |
| `CheckpointMixin` (max-timestamp checkpoint) | IMPLEMENTED |
| `loadWithChangeDetection` (cache → checkpoint → fire-and-forget network) | IMPLEMENTED |
| `MediaCacheManager` (R2 file cache; centralized 30-day stale period and 300-object LRU limit) | IMPLEMENTED |
| `MediaCacheService` (single entry point: `getFile`, `getCachedFile`, `acquire`, `release`, `invalidate`, `clear`, `manager`) | IMPLEMENTED |
| `MediaCacheManager.emptyCache()` wired to UI | IMPLEMENTED (`MediaCacheService().clear()` from `logout()` + `wipeAppData`); an in-flight `getFile()` download is discarded by the clear generation |
| JSON encode/decode offloaded via `compute()` | IMPLEMENTED |
| Feature cache invalidation on partnership change | IMPLEMENTED (namespaced + purged on transition) |
| Media cache clearing on wipe | IMPLEMENTED (`MediaCacheService().clear()` from `wipeAppData`) |
| Media cache clearing on logout | IMPLEMENTED (`MediaCacheService().clear()` from `logout()`) |
| `profile_pic_version` used to bust image cache | IMPLEMENTED (`v=` query param on the own-avatar URL + `MediaCacheService().invalidate()` on upload) |
| `reportFailedLogin` wired from UI | IMPLEMENTED (`AuthState.login()` on every credential failure) |
| Language preference persistence across logout | IMPLEMENTED (preserved by `clearAll`) |
| Device fingerprint persistence across logout | IMPLEMENTED (preserved by `clearAll`) |
| Theme preference persistence across restart + logout | IMPLEMENTED (`app_theme_mode`; restored pre-`runApp`, preserved by `clearAll`) |

---

## Notes

- **Feature caches are partnership-namespaced.** Feature caches and checkpoints are stored under `base:<partnership_id>` while paired and as the bare key when unpaired, and all variants are purged on partnership transitions. Account-scoped keys (`user_profile`, `profile_pic_version`, `couple_emojis`, identity keys) rely on `clearAll()` on logout plus `couple_emojis`' embedded partnership-id check.
- **SharedPreferences is not the ideal store for large JSON blobs.** `drive_cache` can grow to contain hundreds of `DriveItem` objects with metadata and reactions, all serialized into a single `p.setString` call on every mutation. On Android, SharedPreferences serializes all pending writes synchronously to disk on app backgrounding — large values cause jank.
- **`flutter_cache_manager` file store is separate from SharedPreferences.** Clearing SharedPreferences (via `p.clear()`) does NOT remove cached media files. Media cleanup runs `MediaCacheService().clear()` from both `logout()` and `wipeAppData()`, emptying `MediaCacheManager`.
- **Supabase owns token persistence.** The SDK stores the access/refresh pair in its own local session storage (`persistSession: true`); the app keeps only the in-memory `AuthState._accessToken` used by `isLoggedIn`. `StorageService` no longer persists tokens, and logout wipes any legacy values via `deleteAll`.
- **`PartnershipRepository._activePartnershipFuture` is a static future-keyed cache.** It persists across tab switches and even across cold starts (the static variable lives for the process lifetime). This is the only in-memory-only cache in the system. All others are persisted to disk.
