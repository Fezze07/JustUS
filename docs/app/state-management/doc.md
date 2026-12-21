# JustUS Flutter - State Management Architecture

## Overview

JustUS uses the `provider` package on top of plain `ChangeNotifier` classes. There is no custom state-management library, no `ValueNotifier`-based domains, and no Redux/BLoC. All feature state lives in one app-lifetime managed object per feature, created once at the widget root (`main.dart:96-112`) and handed to widgets exclusively through `Provider.of`/`Consumer`/`Selector`. State synchronization with the server is done by each feature state itself (cache-first + checkpoint-driven refresh), plus a global `RealtimeSyncService` that pushes changes into the states.

The five building blocks are:

1. `BaseState` (`Flutter/lib/shared/utils/state/base_state.dart`, 156 lines) — abstract `ChangeNotifier` with frame-coalesced `notifyListeners`, `setLoading`/`setMessage`, `runSafe`, `handleResult`, and `loadWithChangeDetection`.
2. Feature states — nine classes extending `BaseState` (some with `CheckpointMixin`).
3. `ResultWrapper<T>` (`Flutter/lib/core/network/result_wrapper.dart`, 25 lines) — sealed Success / GenericError / NetworkError.
4. `CheckpointMixin` (`Flutter/lib/core/local_storage/checkpoint_mixin.dart`, 57 lines) — writes max-timestamp checkpoints into `CacheService` (SharedPreferences).
5. `StateMessageListener<T extends BaseState, W extends StatefulWidget>` (same file, base_state.dart:118-156) — screen mixin that renders `BaseState.message` through `ErrorHandler.showSnackBar` and clears it; mixed into the eight screens that own a message-bearing state, plus the global `AuthMessageHost` mounted in `MaterialApp.builder` for the shared `AuthState`.

State definition sites:

| State | File | Base | Persistence source |
|---|---|---|---|
| AuthState | `features/auth/auth_state.dart` | BaseState + WidgetsBindingObserver | StorageService (user, partner); tokens owned by Supabase SDK |
| PartnerState | `features/partnership/partner_state.dart` | BaseState | none (reads stored partner via repos) |
| HomepageState | `features/home/homepage_state.dart` | BaseState | StorageService.get/saveTotalMissYou |
| MoodState | `features/mood/mood_state.dart` | BaseState + CheckpointMixin | StorageService (moods, emojis, timeline) |
| BucketState | `features/bucket_list/bucket_state.dart` | BaseState + CheckpointMixin | StorageService.get/saveBucketList |
| GameState | `features/games/game_state.dart` | BaseState + CheckpointMixin | StorageService (question, history) |
| DriveState | `features/drive/state/drive_state.dart` | BaseState (facade; `DriveSyncCoordinator` carries `CheckpointMixin`) | StorageService.get/saveDriveItems and get/saveFavoriteItems through the sync/favorites coordinators |
| ProfileState | `features/settings/profile_state.dart` | BaseState | StorageService (profiles, couple emoji) |
| LanguageProvider | `core/localization/language_provider.dart` | ChangeNotifier (not BaseState) | SharedPreferences (direct) |
| ThemeProvider | `core/theme/theme_provider.dart` | ChangeNotifier (not BaseState) | SharedPreferences (direct) |
| TabIndexNotifier | `shared/widgets/tab_screen.dart` | ChangeNotifier (not BaseState) | none (ephemeral) |

## BaseState

`BaseState` (base_state.dart:10) adds to `ChangeNotifier`:
- `isLoading` getter backed by `_isLoading` (base_state.dart:15).
- `message` getter backed by `_message` (base_state.dart:16); per-screen consumption is centralized in the `StateMessageListener` mixin (below), which renders it and then clears it.
- `notifyListeners()` override (base_state.dart:20-29) — frame coalescing: one delivery at the end of the next frame, and the state schedules that frame itself.
- `setLoading` / `setMessage` / `clearMessage` (base_state.dart:31-44) — mutators that also notify.
- `loadWithChangeDetection` (base_state.dart:46-65) — cache → change-check → optional fire-and-forget fetch.
- `handleResult<T>` (base_state.dart:67-84) — switch over `ResultWrapper`; Success runs optional `onSuccess`, GenericError/NetworkError route to `ErrorHandler` and notify.
- `runSafe` (base_state.dart:86-106) — loading-state + error envelope for async actions; returns `Future<bool>`.

### Frame coalescing analysis

Implementation (base_state.dart:20-29):

```dart
void notifyListeners() {
  if (_pendingNotify) return;                       // (a) dedupe while pending
  _pendingNotify = true;
  WidgetsBinding.instance.scheduleFrame();          // (d) request the delivering frame
  WidgetsBinding.instance.addPostFrameCallback((_) {
    _pendingNotify = false;                         // (b) reset BEFORE delivery
    if (hasListeners) super.notifyListeners();      // (c) deliver once, end of frame
  });
}
```

Behavior:
- Multiple `notifyListeners()` calls in the same synchronous block collapse into one delivery at the end of the current frame (`(a)` drops all subsequent calls). The coalescing is per state — notifications are never merged across providers.
- Delivery is deferred to the post-frame phase (`(c)`), outside build/layout/paint — safe against "setState during build" style issues and safe here because provider's listener (`markNeedsBuild`) is triggered safely post-frame.
- `(d)` schedules the frame the callback runs in. `addPostFrameCallback` only *registers* for the next frame, so without `(d)` a change raised while the UI was idle (a realtime push, a background sync) waited for an unrelated frame that might never come — the notification then stayed undelivered on any screen without a frame source of its own.
- `hasListeners` guard means a notification is silently dropped if no widgets are subscribed at delivery time.

Does it actually prevent redundant rebuilds?
- YES for true same-frame bursts: e.g. `setLoading(true)` + `setMessage(...)` + `notifyListeners()` called back-to-back with no `await` between them deliver exactly one notification.
- NO for the dominant real-world pattern: the typical `setLoading(true); notifyListeners(); await network(); setLoading(false); notifyListeners()`. The `await` interrupts the synchronous block, so the two notifications land in *different* frames (`isLoading=true` frame, then `false` frame) — there is nothing to coalesce across frames, so the widget still rebuilds twice (loading → loaded). Evidence: `homepage_state.dart:70-88` (`sendMissYou`), `game_state.dart:316-371` (`submitAnswer`).
- NO across multiple providers: coalescing is per-instance (`_pendingNotify` is a field of each `BaseState`). Ten providers firing `notifyListeners` in the same frame each individually schedule a post-frame callback and each still rebuild their own dependents — cross-provider storms are *not* prevented, only the bursts inside a single state.

Edge cases / risks:
- `(b)` resets `_pendingNotify` before delivering. If a listener synchronously calls a method that calls `notifyListeners()` again during the delivery, a new callback is scheduled for a later frame — no recursion, but a chain of one-frame-per-batch notifications can span multiple frames.
- **Delivery is guaranteed**: `(d)` requests the frame the callback runs in, so a notification raised while the UI is idle is delivered on the next frame instead of waiting for an unrelated one. Only the homepage had a frame source of its own (the repeating pulse animation, `homepage_screen.dart:28-31`); every other screen has none, so before `(d)` a realtime-driven change there was never drawn.
- Because `notifyListeners` returns before listeners are called, any code that reads observable state immediately after notification still sees the mutated values (mutations happen before notify) — ordering is fine.

## StateMessageListener

`StateMessageListener<T extends BaseState, W extends StatefulWidget> on State<W>` (base_state.dart:118-156) is the single path that turns a state's `message` into user-visible feedback. A screen that owns a message-bearing state mixes it in and supplies the provider read:

```dart
class _MoodScreenState extends State<MoodScreen>
    with TabScreenMixin, StateMessageListener<MoodState, MoodScreen> {
  @override
  MoodState get messageSource => context.read<MoodState>();
```

- `initState` registers a post-frame callback that resolves `messageSource` **once**, caches it in `_messageSource`, then `addListener`s the handler. `dispose` removes the listener from that cached reference.
- The handler reads `state.message`; if it is non-null/non-empty and the widget is still `mounted`, it calls `ErrorHandler.showSnackBar(context, msg)` and then `state.clearMessage()`. The message is cleared after display, so a value set once is shown once.
- Caching the state is required, not cosmetic: `context.read` inside `dispose()` throws "Looking up a deactivated widget's ancestor is unsafe". The mixin is the successor to the earlier per-screen listener that read the provider in both `initState` and `dispose` (as `GameScreen` did before it).
- `showPendingMessage()` is the public escape hatch: it runs the same handler synchronously. A screen that pops right after an action (e.g. `DriveItemScreen` after a delete, which pops the confirm dialog and then itself) must call it *before* the pop — `setMessage` delivers on the next frame, so the listener would be unmounted first and the message lost.
- Screens using it: `GameScreen`, `MoodScreen`, `DriveScreen`, `DriveItemScreen`, `BucketListScreen`, `ProfileScreen`, `HomepageScreen`, `PartnerScreen`.
- Global host: `AuthMessageHost` (`main.dart`) mixes in `StateMessageListener<AuthState, AuthMessageHost>` and lives in `MaterialApp.builder`, i.e. **above** the `Navigator`. `AuthState` is shared by login/register/change-password/reset-password and the invite dialogs, so no single screen owns its feedback; one host at the root shows each `AuthState` message once, and the snackbar survives the `pop`/`pushReplacement` that disposes the screen which triggered the action.
- Contract: **a state owns its user-facing message; the screen only renders it.** Screens no longer raise the same snackbar themselves for a state-emitted message — `home_missYouSent`, `profile_saved`, `profile_dataWiped`, `drive_deleted`, `bucket_enterText`, the `auth_*` and `partner_invite*` confirmations are all set by their state (`HomepageState.sendMissYou`, `ProfileState.updateDisplayName`/`uploadProfilePhoto`/`updateAnniversaryDate`/`wipeAppData`, `DriveState.deleteItem`, `BucketState.addItem`, `AuthState.*`) and shown by the listener. `wipeAppData` in particular now runs the whole flow (wipe → `clear()` → `loadProfile(force: true)`) and sets `profile_dataWiped` **after** the reload, because `runSafe` nulls `_message` on entry — the confirmation therefore survives to the listener instead of being clipped by a screen-side reload.
- Because `runSafe` nulls `_message` on entry, a status set *before* the call is dropped before it can be read; the in-progress statuses that must be visible (`profile_photoUploading`, `drive_uploadInProgress`) are therefore set as the first statement *inside* the `runSafe` action, after the clear.
- Screen-owned feedback stays direct only where the value is not state-carried: local form validation (`partner_fillAllFields`) is raised in the dialog, and screens that must delay a pop read the action's `bool` return (`BucketState.addItem`, `DriveState.deleteItem`) instead of a snackbar.
- `ErrorHandler.showSnackBar` resolves the overlay from the calling context, falling back to `navigatorKey.currentState?.overlay` when the context has no `Navigator` of its own (the global `AuthMessageHost` sits above it), and removes the previous overlay before inserting (`_currentOverlay`), so two listeners can never stack visually.

## loadWithChangeDetection

Real implementation (base_state.dart:46-65):

```dart
await loadFromCache();                 // (1) seed state from disk
bool changed = true;                   // (2) compare checkpoint vs server
try {
  changed = await hasChanges();
} catch (e, st) {                      // a failed check means "assume changed"
  ErrorHandler.handle(e, stackTrace: st);
  changed = true;
}
if (changed) {
  unawaited(fetchFromNetwork()         // (3) fire-and-forget full refresh
    .catchError((e, st) => ErrorHandler.handle(e, stackTrace: st)));
}
```

The user-supplied pipeline "cache → checkpoint → network → comparison → state update" maps to:
1. **cache**: `loadFromCache` populates in-memory state from `StorageService` (SharedPreferences) and is expected to call `notifyListeners()` itself (e.g. `bucket_state.dart:41-45`, `mood_state.dart:81-101`).
2. **checkpoint**: the `<state>Changes()` callback reads the checkpoint and compares against server max-timestamp — via `CheckpointMixin`-persisted values and repository helpers (`base_repository.dart:79-108` `hasChanges`, `CacheService.needsRefresh` `cache_service.dart:66-77`). Some states perform an extra network RPC inside `hasChanges` (e.g. `_hasBucketChanges` calls `getActivePartnership` + `hasNewBucketItems`, bucket_state.dart:47-57).
3. **network**: `fetchFromNetwork` is invoked **unawaited** only if `hasChanges` returned `true`. Each state's `fetchFromNetwork` runs its own repo fetches, writes StorageService, writes the checkpoint (optimistically cleared in some states: `mood_state.dart:63-67`, `bucket_state.dart:52-55`). Checkpoint writes carry the `CacheService.checkpointEpoch` captured at operation start; a logout/wipe `clearAll` bumps the epoch, so an in-flight fetch that completes afterwards drops its write-back instead of re-persisting the previous user's checkpoint (F-SM14 resolved).
4. **comparison**: the ONLY comparison is the boolean `hasChanges` decision. The network result is unconditionally applied — there is no merge, no diff, no conflict resolution. The "comparison" is purely a gate that decides *whether to fetch*, not *how to apply*.
5. **state update**: occurs inside each state's success handler (`handleResult`/`handleAsync` onSuccess) which replaces the whole collection/object, then persists.

Callers: `HomepageState.init` (homepage_state.dart:26-34), `MoodState.initHome`/`initMoodScreen` (mood_state.dart:30-56), `BucketState.init` (bucket_state.dart:27-39), `GameState.init` (game_state.dart:78-86), `DriveState.initialLoad` (drive_state.dart facade; delegates the three callbacks to `DriveSyncCoordinator`).

### Failure cases

1. **Fire-and-forget: no completion signal from `loadWithChangeDetection` — by design** — `fetchFromNetwork()` is unawaited (base_state.dart:61). The cache *is* the UI and the network is a silent revalidation, so the refresh is deliberately not awaited: callers cannot await completion through `loadWithChangeDetection` itself, subsequent operations have no generic completion hook, and `isLoading` is never set by `loadWithChangeDetection`, so there is no loading indicator for the refresh. `DriveState` exposes an explicit awaitable instead of changing that contract: `DriveState.waitForSync()` → `DriveSyncCoordinator.waitForSync()` awaits the coordinator's single-flight `_activeSync` future when present (all pages, tombstone reconciliation, cache writes and queued follow-up included), while the load itself stays cache-first and fire-and-forget. Confidence: HIGH (structural).
2. **`hasChanges` failure no longer skips the refresh** — if `hasChanges` throws (e.g. offline during `_hasBucketChanges` network calls), the exception is caught inside `loadWithChangeDetection` (base_state.dart:53-58) and routed to `ErrorHandler.handle`, and `changed` is set to `true` → the network fetch still runs and the caller's future never rejects → so `BucketState.init`'s `try/finally` still clears `_isInitLoading` and the unhandled-async-error path is gone; the app refreshes instead of silently keeping stale cache, and the user does get a surface (error snackbar/dialog, `error_handler.dart:163-175`) instead of a silent failure. Confidence: HIGH.
3. **Re-`init` duplication / no dedupe** — `loadWithChangeDetection` has no in-flight guard. `HomepageState.init` and `MoodState.initHome` call it with no internal guard (unlike `BucketState._isInitLoading` bucket_state.dart:28, `DriveState._initialLoading` in the facade, `GameState._isFetchingQuestion`). Tab re-activation (TabScreenMixin loadData) and pull-to-refresh can start a second fetch while the first is still running → two concurrent network fetches, last-write-wins, no ordering guarantee. Confidence: HIGH.
4. **Stale-response overwrite (no generation token)** — because fetch is unawaited and un-guarded, a slow first fetch can land *after* a faster second fetch and overwrite the newer data with older data. Partially guarded since 4.11 (F-RT4/F-RT5/F-RT10): `BucketState` skips a snapshot whose version was bumped mid-fetch (bucket_state.dart:80-91, 130-162), `HomepageState` refetches a miss-you total observed stale (homepage_state.dart:64-68), and `CheckpointMixin` write-order tokens drop an older-observed checkpoint write (checkpoint_mixin.dart). Residual: the *in-memory* collection replace on other states (mood/game/drive snapshot sockets) still has no request-id check — a slow fetch landing after a faster one replaces newer data, though checkpoints (and hence cold-start correctness) are protected. Confidence: MEDIUM (possible, not observed in tests).
5. **Checkpoint semantics can force repeated fetches** — optimistic checkpoint resets (`CacheService.kCheckpointEmpty`, `cache_service.dart:9`) are written inside `hasChanges` only when `changed == true` (mood_state.dart:63-67). If the subsequent network fetch fails, the checkpoint stays `EMPTY`, so every subsequent `init()` computes `hasChanges == true` again and refires the network fetch — a retry-every-init loop, and a duplicate fetch per init even while the network is down. Confidence: HIGH (both states do this).
6. **Null/empty server data misread as deletion** — `BaseRepository.hasChanges` returns `checkpoint != kCheckpointEmpty` when the server returns no max row (base_repository.dart:95-98): an `EMPTY` checkpoint plus an empty server table is treated as "no changes", but a *real* timestamp checkpoint plus empty server table is treated as "everything was deleted" → forces a full refetch. Correct in most cases but conflates "server hole / RLS-invisible data" with "deleted". Confidence: MEDIUM.

## ResultWrapper

`ResultWrapper<T>` (result_wrapper.dart:6-25) is a sealed class with `Success<T>.value`, `GenericError<T>.code/message/details`, and `NetworkError<T>.message`. It is consumed through extensions on `Result` types defined in `all_imports.dart` (e.g. `handleAsync`, `handle`, `valueOrNull`, `isSuccess`, `isError`) that are used pervasively in states. BaseState's `handleResult` (base_state.dart:67-84) routes `GenericError`/`NetworkError` into `ErrorHandler.handle` and calls `notifyListeners()`, but does NOT clear data or revert state — errors leave the last good state intact. Note: two states use the raw `handle` while others use `handleAsync`; `GameState.handleAnswerUpdate` uses `result.handle(...)` (game_state.dart:536-555) while `fetchHistory` uses `handleAsync` (game_state.dart:373-387) — inconsistent style, and `ProfileState.loadProfile` reads `valueOrNull` directly (profile_state.dart:79).

## Provider wiring

- Constructed once at root: `MultiProvider` in `main.dart:96-112` with `ChangeNotifierProvider.value` for `LanguageProvider` and `ThemeProvider` (both pre-loaded before `runApp`) and `ChangeNotifierProvider(create: ...)` for `AuthState`, `PartnerState`, `HomepageState`, `MoodState`, `BucketState`, `GameState`, `DriveState`, `ProfileState`. All are created lazily on first `read`/`watch`? No — `create` factories run on first access by a dependent consumer; in practice all are touched during startup (splash) or first tab build.
- `RealtimeSyncScope` (core/realtime/realtime_sync_scope.dart:8-83) reads the states via `context.read`, builds a single `RealtimeSyncService`, starts it, and re-provides it via `Provider<RealtimeSyncService>.value`. It also registers `AuthState.onClearFeatureStates` with the seven feature-state `clear()`s (`PartnerState`, `MoodState`, `HomepageState`, `BucketState`, `GameState`, `DriveState`, `ProfileState`), so `logout()` resets them. It uses `Consumer2<AuthState, PartnerState>` to re-`configure` the service whenever auth/partner identities change; `configure()` derives the subscription mode (`unauthenticated`: no channel, `unpaired`: `partnerships` only, `paired`: nine tables) and switches the bound table set plus the mode-scoped refresh when the ids change. While a cancellation is pending (`v_active_partnership` hides the pair) `resolveRealtimeIdentity()` falls back to `PartnerState.cancellation`'s ids, so the mode stays `paired` and the partner's decline or accept is still received. `ProfileState` is wired in for the partnership-owned profile refresh (`refreshFromRealtime`: anniversary + shared couple emoji) and is loaded on a new partner; the full profile load still runs from `user_profiles` events.
- Consumption pattern: `context.read<State>()` for fire-and-forget mutations (58 usages), `Consumer`/`Consumer2` for rebuild-on-any-change when Selector types get unwieldy (login_screen.dart:83, register_screen.dart:67, partner_screen.dart:69), and `Selector` (7 sites: profile, bucket, homepage×3, mood, game×3, drive×4, localization) to rebuild only slices. Because notifications are deferred (frame-coalesced), every provider-driven rebuild is delayed by one frame relative to plain `ChangeNotifier`.
- Because `AuthState` and `PartnerState` are above `RealtimeSyncScope`, the service keeps direct references to live instances — states are never recreated when screens navigate.

## Session state

- Authoritative in-memory session: `AuthState` (`auth_state.dart`) — `_accessToken/_username/_userId/_partnerId/_partnershipId/_partnerDisplayName`, with `isLoggedIn => _accessToken != null && nonempty`, `hasPartner => _partnerId != null`.
- Disk authority: `StorageService` mirrors identity fields: `setLoginData` writes 2 keys, `setPartner` writes partner keys (both `auth_state.dart`).
- Server authority for tokens: Supabase Auth (`Supabase.instance.client.auth`). The SDK persists the session itself; `AuthState._accessToken` is an in-memory `isLoggedIn` marker seeded from `currentSession` at init and no token is written to `StorageService`. Actual API calls read the live SDK session through `ApiService` headers (session-bind binding secret, documented in architecture scope).
- Init: `AuthState.init` sets `ApiService.onSessionExpired → logout`, is idempotent (cancels subscriptions), loads local identity in parallel, reconciles with `currentSession`, registers the FCM token through `InstallationRegistrar`, subscribes to `onAuthStateChange` and device-token refresh, and registers as a `WidgetsBindingObserver` for locale re-sync on lifecycle events. The "authoritative-state + local cache" reconciliation: if Supabase has a session but local username is empty, it refetches the profile; if Supabase has NO session but local identity data exists, it forces `logout()`. The auth/session calls, device registration and invitation refreshes live in `AuthSessionService`, `InstallationRegistrar` and `PartnershipCoordinator`; `AuthState` keeps the observable fields and sequencing.
- Logout: `logout()` signs out Supabase (best-effort: a `signOut()` failure is logged and the teardown continues), clears the partnership cache, checkpoints (`CacheService.clearAll`), StorageService and both invitation lists (through `PartnershipCoordinator.reset()`), drops all auth/partner fields, then invokes `onClearFeatureStates` — registered by `RealtimeSyncScope` (realtime_sync_scope.dart) to reset the seven feature states (Partner/Homepage/Mood/Bucket/Game/Drive/Profile) **in memory after** storage/checkpoints are cleared, so the next session starts empty and the first `init()` re-fetches instead of showing the previous user's data. `LogoutUtils.performLogout` (logout_utils.dart:37-47) additionally replaces the stack with the LoginScreen through `ErrorHandler.navigatorKey`, so the redirect survives disposal of the initiating screen. The wipe path (`profile_screen.dart:134-150`) clears the other feature states for the same underlying reason.
- Session expiry path: any 401 during API calls triggers `ApiService.onSessionExpired = logout` (auth_state.dart; api_service 401 handling documented in architecture scope), which runs `AuthState.logout`. The returned synthetic `"401"` code is in the `requiresReauth` set (`ErrorCodes.httpUnauthorized`, error_codes.dart), so the same result also opens the reauth dialog (error_handler.dart:145-146) -> redirect to `/login`; the other `requiresReauth` codes are `AUTH-FAIL-001/002/003/006`. The global callback and the reauth dialog both funnel into the same `logout()`.

## Partnership state

- Two overlapping objects: `AuthState` holds partner *identity* (`_partnerId`, `_partnershipId`, `_partnerDisplayName`, auth_state.dart) while `PartnerState` holds the full `_partnershipInfo` (partner + anniversary, partner_state.dart:13-17). `RealtimeSyncScope` treats them as complementary sources and must merge them in `resolveRealtimeIdentity()`: an accepted `_partnershipInfo` wins, else the accepted `AuthState` ids, else the pending `_cancellation` ids (so a cancellation keeps the channel bound to the partnership it will restore).
- Refresh paths that write both: the `RefetchRealtimeHandler` refetch closures in `RealtimeSyncService` (lib/core/realtime/realtime_sync_service.dart) clear the partnership cache first, then run `PartnerState.refreshFromRealtime()` and `AuthState.refreshPartnershipFromRealtime()` in sequence; `partnerships` events additionally run `ProfileState.refreshFromRealtime()` (and the unpaired invitation refresh), while `user_profiles` events run `ProfileState.loadProfile(force: true)`. `authState.refreshPartnershipFromRealtime` re-derives fields from `getPartnership()` and clears partner if status isn't `accepted`. `PartnerState.refreshFromRealtime` re-applies the whole `PartnershipResponse` (emojis, anniversary, both onboarding timestamps) and re-saves partner/partnershipId to StorageService.
- Cancellation state: `PartnerState` also holds `PartnershipCancellation? cancellation`, fetched after `getPartnership()` by both `fetchPartnership()` and `refreshFromRealtime()`. `authState.hasPartner` and `partnerState.partner` stay false/empty while the row is `cancelled`; the cancellation read is the only source for the PartnerScreen state. The three transitions (`requestCancellation`, `revertCancellation`, `acceptCancellation`) clear the static partnership cache, call the RPC/endpoint, then refetch the partnership and the cancellation. `acceptCancellation` reconciles a lost response by checking both reads: no cancellation **and** no accepted partner means the row was deleted; an expired request comes back as `accepted` and keeps the `API-VALIDATION-014` error. When a known cancellation disappears because the row was deleted, `_teleportIfEnded` (after both reads) replaces the stack with `PartnerScreen` via `ErrorHandler.navigatorKey`.
- Couple onboarding confirmation: `PartnerState.completeCoupleOnboarding(partnershipId, coupleEmojis, anniversaryDate)` clears the static partnership cache, calls `PartnershipRepository.completeCoupleOnboarding` (RPC `partnership_complete_onboarding`), refetches `fetchPartnership()` on success, and returns the `ResultWrapper<void>` unchanged so the screen can stay on failure. The refetched `PartnershipResponse` updates `partnershipInfo` with the shared values and both individual timestamps; the RPC itself stamps only the caller's timestamp.
- Post-auth routing read: `PartnerState.fetchPartnershipForRouting()` returns the raw `ResultWrapper<PartnershipResponse>` to `AuthNavigationUtils` (applying `_applyPartnership` and notifying only on `Success`; generation/session re-checked), so fetch errors propagate to the caller instead of being swallowed by `runSafe`/`handleResult`.
- Risk: two independent transitions can run in parallel against the same conceptual object (e.g. `acceptPartner` in PartnerState vs `acceptInvitation` in AuthState) — no shared lock, storage written by both. Convergence depends on whichever notify lands last. Confidence: MEDIUM that a transient mismatch occurs; the app recovers on next realtime/frame because both refresh paths converge to the same backend `getPartnership()`.

## Feature states

### HomepageState (no CheckpointMixin)
- Fields: `_totalMissYou`, `_message`, `_isLoading` (homepage_state.dart:11-13). `_isLoading` is declared but never used by any method — `init`/`fetchTotalMissYou`/`addMissYou` never set it (lines 26-58, 64-68); only `sendMissYou` sets it (line 71). UI never reads `isLoading` on this state. This is dead boilerplate that does not implement "loading state" (see F-SM11-adjacent; here it's simply unused).
- `addMissYou` is an optimistic counter bump + unawaited save (homepage_state.dart:64-68). Realtime `insert` events call `addMissYou()` directly (handlers/miss_you_realtime_handler.dart), i.e. the same code path used for the user's own action — an insert trigger on the user's own row double-counts if the optimistic bump already happened.
- `refreshFromRealtime` just re-fetches the total (homepage_state.dart:60-62).

### MoodState (CheckpointMixin)
- Cache mode `kMoods` checkpoint only records timestamps; two init flavors: `initHome` (my+partner mood, mood_state.dart:30-42) and `initMoodScreen` (emojis+timeline, mood_state.dart:44-56).
- `fetchTimeline` (mood_state.dart:215-256) **merges** the fresh first page into the pages already loaded instead of replacing them (fresh page first, older entries below its tail kept, dedupe by `id`), persists the merged list and sets `_timelineOffset` from its length. A full refetch — `initMoodScreen`, pull-to-refresh, `refreshFromRealtime` on partner activity — therefore no longer truncates the history the user had scrolled back to, in memory or in the cache. Merging only happens when older pages are already loaded; with just the first page in memory the fresh page replaces it, so a shifted cache page cannot leave a gap. Residual: a row deleted server-side can linger in the merged tail until a cache clear.
- `updateMood` (mood_state.dart:304-359): optimistic mutate **in-memory only** — mood and recentEmojis + notify (lines 311-321); `_timeline` is left untouched, so a failed or killed update can never display or persist a phantom `id:0,userId:0` entry with an empty timestamp (F-SC14 resolved, 31.2). On success the server-confirmed entry is prepended to `_timeline` (initial view capped at 5), then mood/recentEmojis/timeline are persisted + checkpoint (lines 326-343); on error the **full** rollback restores mood, timestamp, `_recentEmojis` and the timeline/offset safety copies, with the cache already reflecting the pre-update state (F-SM12 resolved).
- `refreshFromRealtime({changedUserId})` (mood_state.dart:207-231) skips work for own changed id (optimistic already applied), fetches partner mood only for partner activity, everything only when id unknown — a nice targeted-refresh dedupe.

### BucketState (CheckpointMixin)
- Mutations are fire-and-forget: `addItem`/`deleteItem` call the repo and only route **errors** to `handleResult`; the comment says "Realtime is source of truth". `toggleDone` is optimistic — it flips `done` in place and notifies before the UPDATE, then restores the previous item on a failed write unless a realtime event has already replaced it (bucket_state.dart:157-188). The optimistic flip is not cached, and Realtime remains the source of truth (bucket_state.dart:205-239), so add/delete still depend on the realtime channel (fallback: polling) being healthy.
- `_knownIds` (Set<int>) mirrors the id space of `_items` for O(1) dedupe of inserts/updates/deletes (bucket_state.dart:12, 43, 140-153). Rebuilt fully on fetch (lines 72-74). Duplicated state, guarded consistently.
- Cache debounce: `BucketState` mixes in `TrailingEdgeDebounce` with a 2s `debounce`; `_scheduleCacheSave` stores the epoch and calls `schedule()`, and `flush()` → `_flushCache(epoch: _pendingCacheEpoch)` (bucket_state.dart:243-249). Flushes are serialized through `CacheWriteQueue`, and `dispose()` / `didChangeAppLifecycleState` (hidden/paused/detached) `cancelPending()` then flush immediately at the current checkpoint epoch (lines 36-53) — the debounce no longer risks losing the last 2s of changes on dispose or app-pause (F-SC13 resolved).

### GameState (CheckpointMixin)
- Own fields `_currentQuestion`, `_history`, `_noQuestionAvailable`, `_allQuestionsCompleted`, `_isFetchingQuestion`, `_currentUserId` (game_state.dart:66-74). It no longer shadows `BaseState._message`/`_isLoading` - it uses the inherited `setMessage`/`setLoading` helpers directly (e.g. game_state.dart:316-371 `submitAnswer`, 216-262 `fetchNewQuestion`), so the former F-SM11 message/loading dead-slot issue is resolved. It additionally registers a `LanguageProvider` listener that marks a pending locale refresh; the next Games tab `init()` forces one read-only refresh without network calls on the language change itself.
- `init` (game_state.dart:102-110) loads the cached question/history, gates a background refresh on `hasNewGameActivity` or a pending locale change, and runs `_fetchAllInBackground` (lines 170-179) = `Future.wait([fetchHistory, _fetchActiveQuestion])`, then `_checkQuestionAvailability` (lines 212-234) when no active question remains. That read-only check (`GameRepository.checkQuestionAvailability` → bank repository `checkAvailability`) distinguishes an unused question (`allCaughtUp`), an exhausted catalog (`allCompleted`) and an empty catalog (`noQuestionAvailable`); a failed request keeps the previous empty state. `fetchNewQuestion` also re-checks after an unsuccessful creation. Question creation is on demand: `fetchNewQuestion` guards with `_isFetchingQuestion` (lines 216-217).
- Realtime handlers perform surgical state surgery on `_currentQuestion` and `_history` (handleQuestionInsert 424-432, handleQuestionDelete 434-446, handleQuestionUpdate 448-469, handleAnswerInsert 471-521, handleAnswerUpdate 523-556) plus storage sync — a large hand-rolled diff/reconcile layer on top of the checkpoint system.

### DriveState facade (checkpoint pipeline in `DriveSyncCoordinator`)
- UI-facing facade: `DriveState` (drive_state.dart) still owns messages, `isUploading`, `_initialLoading`, `_selectedItemId`, `runSafe` and `notifyListeners`, and delegates to three collaborators: `DriveSyncCoordinator` (drive paging, cache writes, change probe, checkpoint via `CheckpointMixin`, media eviction), `DriveFavoritesCoordinator` (independent favorites paging, cache, probe and refresh merge) and `DriveMutationCoordinator` (R2 upload, optimistic delete, reaction upsert, favorite toggle). It also exposes `containsItem(id)` and `waitForInFlightUploads()`, which awaits the tracked in-flight upload futures (each resolves after the local insertion on success or on failure), so `DriveRealtimeHandler` never reads private fields, plus `waitForSync()`, which delegates to the coordinator's in-flight synchronization awaitable.
- Incremental sync: `DriveSyncCoordinator.sync` (drive_sync_coordinator.dart) uses `fetchDriveItemsIncremental` (server-side `updated_at >= last_sync`), merges by id replace, pages through every 30-item page until a short page with no cap, and advances the checkpoint from the probe's `max_updated_at` (falling back to the max observed active/tombstone `updatedAt` when the probe has none); only the first sync (empty list or absent/`EMPTY` checkpoint) reloads the active first page. Realtime and lifecycle triggers go through `syncIfChanged`: it invalidates the memoized probe, returns without any read when the server reports no change, and otherwise runs `sync`. Concurrent `sync`/`syncIfChanged` requests are single-flight (`_activeSync` plus pending flags): a request arriving during a sync is never dropped and never runs concurrently — it queues at most one follow-up run (change-checked when any queued request came through `syncIfChanged`). `waitForSync()` awaits that `_activeSync` future (including any queued follow-up drained inside it) and resolves immediately when no sync is active; `isLoadingMore` guards `loadMore`.
- Detail selection: `DriveState.loadSingleItem` checks that `itemId` exists in the sync or favorites list before storing `_selectedItemId` (an unknown id or empty list is a no-op); `singleItem` is derived from both collaborators, so incremental/full sync, realtime refresh, reactions, favorites and delete/rollback all update or clear the open detail view by construction. When the selected row is gone, `DriveItemScreen` renders the deleted state (drive_item_screen.dart:277-292) instead of a spinner.
- Optimistic mutation + rollback: `DriveMutationCoordinator.delete` keeps drive/favorites snapshots and restores both on error; `toggleFavorite` restores the item and re-saves both lists on failure; `upload`/`addReaction` apply only after the server confirms, and `addReaction` replaces the emoji the caller sent earlier in the session instead of appending. The strategies intentionally differ by write path.

### ProfileState (no CheckpointMixin)
- Custom pipeline, NOT `loadWithChangeDetection` (`profile_state.dart:61-111`): 1-minute throttle `_lastFetch` (`:27, :62-66`) + cache-first (`:69-83`) + parallel `Future.wait` of 3 fetches (`:85-90`), with per-result success handling (`:93-108`). Concurrent callers share `_inFlightLoad`; `clear()` bumps `_generation` and drops the in-flight reference (`:41-59, :182-192`), and the load re-checks the generation after the cache reads (`:73`) and after the network batch (`:91`), so a stale completion writes neither state nor storage. Setting `_anniversaryDate` from `partnershipResult.valueOrNull` (`:108`) — but if the partnership fetch fails, no anniversary and no error (valueOrNull is null-safe). The cache read also restores `coupleEmojis` when the stored partnership id matches the active one.
- `updateDisplayName`, `completeProfileOnboarding`, `uploadProfilePhoto`, `updateAnniversaryDate`, `wipeAppData`: all `runSafe`-wrapped, updating in-memory copies on success only and rewriting StorageService. `updateDisplayName` and `completeProfileOnboarding` return `Future<bool>` and **throw the failed `ResultWrapper`** inside `runSafe` so a non-success fails loudly instead of being swallowed by `handleResult`; `completeProfileOnboarding` writes `displayName` and sets `profileOnboardingCompletedAt` (keeping an existing timestamp, otherwise `now()`) in the cached `User` only after the RPC succeeds, so a failed call leaves state and cache untouched. `updateDisplayName`, `updateAnniversaryDate` and `updateCoupleEmojis` go through the RPC-backed repository methods and never clear `profileOnboardingCompletedAt`. `isUploading` handled with explicit notify (`:127-150`) but `runSafe(showLoading: false)` — so uploading does not trigger the BaseState loading path.
- Post-auth routing read: `ProfileState.fetchProfileForRouting()` fetches only the own profile for `AuthNavigationUtils`, returns the raw `ResultWrapper<User>` without `runSafe`/`ErrorHandler`, and updates `_userProfile`, `StorageService` and listeners on `Success` only; a failed fetch leaves state unchanged and propagates to the caller, which falls back without onboarding.
- Realtime-refreshed (F-SM6): `user_profiles` is subscribed via `RefetchRealtimeHandler` (lib/core/realtime/refetch_realtime_handler.dart, 150 ms debounce, update-only via its `isRelevant` wiring); self/partner profile `UPDATE`s trigger `loadProfile(force: true)` on `ProfileState` plus partnership/partner refreshes. Regular (non-wipe, non-realtime) loads still depend on the homepage `_loadData` or explicit `loadProfile(force: true)`. Note `profile_screen.dart` does NOT use TabScreenMixin either.
- Partnership-owned values: `anniversaryDate` and `coupleEmojis` (default `❤️`) are owned here. `updateCoupleEmojis()` writes through the `partnership_update_couple_emojis` RPC via `PartnershipRepository` and refreshes the cache; `refreshFromRealtime()` is the same hook the other states expose, called by `RealtimeSyncService` on partnership events and inside `_refreshAll()`, and applies the server anniversary + emoji + cache. A pending cancellation or a failed read keeps the current values; only a gone partnership with no cancellation clears the emoji back to `❤️` and the anniversary to `null`. `SplashScreen` reads the same partnership-scoped cache directly, in parallel with auth.

### Standalone providers (not BaseState)
- `LanguageProvider` (language_provider.dart:6-44): normal `ChangeNotifier`; loads saved locale before `runApp` (main.dart:72-73), notifies listeners immediately on change, clears game caches/checkpoint, then persists to SharedPreferences; dedupes no-op locale sets (lines 32-34).
- `ThemeProvider` (theme_provider.dart:3-45): normal `ChangeNotifier`; loads the saved mode before `runApp` (main.dart:75-76) and persists it to SharedPreferences on change, deduping no-op sets; an unrecognized stored value falls back to `ThemeMode.dark` (the widget root `Selector2` rebuilds MaterialApp themeMode, main.dart:114-128). `StorageService.clearAll()` preserves the key on logout/wipe. `ProfileScreen` and `PersonalOnboardingScreen` provide Light/Dark selection wired to `setThemeMode()`.
- `TabIndexNotifier` (tab_screen.dart:6-15): `index` setter notifies only on actual change; shared by MainShell (`main_shell.dart:15`) and all `TabScreen` widgets.

## Tab state

- Authoritative tab index: `MainShellState._currentIndex` (main_shell.dart:14), mutated via `switchToTab`/`HomeBottomNav.onIndexChanged` (lines 18-22, 57-61), backed by an `IndexedStack` (line 45-49) that keeps all built children alive.
- `_builtPages` set (main_shell.dart:16) records which tabs have been instantiated; unbuilt tabs render `SizedBox.shrink()` (line 48) — lazy build, but pages are never disposed once built.
- `TabIndexNotifier` is a *copy* of the same index for `TabScreenMixin` widgets (tab_screen.dart:49-61): on tab switch with matching index, it resets `_dataLoadedOnce` and re-calls `loadData()` on re-entry (lines 50-53). Five screens use it: Game, Mood, Bucket, Drive, Favorites. **Homepage and Profile do not extend `TabScreen`** and therefore never reload on tab switch-back (F-SM8) — deliberate for homepage (always resident) but makes Profile rely on realtime-less staleness.
- Duplicated index state (`_currentIndex` + `TabIndexNotifier.index`) is always written together in the same code paths (main_shell.dart:18-22, 57-61) — no drift observed, but it is two stores updated in lockstep.

## How state is refreshed (summary)

| Trigger | Mechanism | Affected states |
|---|---|---|
| App start / splash | `AuthState.init` (splash_screen.dart:22-25); then `AuthNavigationUtils.determinePostAuthRouteName` fetches partnership and profile for routing; homepage then fires 4 parallel inits (homepage_screen.dart:79-84) | auth, partner + profile (routing fetches), homepage, mood, profile, bucket |
| Tab activation | `TabScreenMixin._tryLoadData` → `loadData()` (tab_screen.dart:56-61) | game, mood, bucket, drive, favorites |
| Pull-to-refresh | `loadData(force: true)` clears checkpoints first (game_screen.dart, mood_screen.dart:24-26, homepage_screen.dart:66-72, profile loadProfile(force)) | all |
| Realtime insert/update/delete | mode-selected channel (`unpaired`: `partnerships` only, `paired`: nine tables) → per-feature handlers debounced 120-150ms → state methods (`lib/core/realtime/`) | `unpaired`: invitations (`AuthState.fetchInvitations`), partner + auth identity; `paired`: mood, partnership (partner + auth + profile), homepage (missyou), bucket, game, drive |
| Polling fallback (15s) after 3 failures | `RealtimeSyncConnection.activatePollingFallback` → mode-scoped `_refreshAll` (realtime_connection.dart) | `unpaired`: invitations + partner/auth; `paired`: all seven feature states including profile |
| Resume from background | `RealtimeSyncConnection` lifecycle observer → reconnect + mode-scoped `_refreshAll` (realtime_connection.dart) | `unpaired`: invitations + partner/auth; `paired`: all seven feature states including profile. A resume inside an active external-activity scope (Drive camera/picker) skips `_refreshAll` and runs only `DriveState.refreshFromRealtime()` → `syncIfChanged()` |

## How state is persisted

- All feature data → `StorageService` (SharedPreferences-backed; documented in architecture scope) at every mutation success: moods (mood_state.dart:142,156,169,183,271-273), bucket list (bucket_state.dart:199), game question/history (game_state.dart `saveGameQuestion`/`saveGameHistory`), drive items and favorites (`DriveSyncCoordinator.persistDriveCache` / `DriveFavoritesCoordinator.persist` in drive_sync_coordinator.dart and drive_favorites_coordinator.dart), homepage total (homepage_state.dart:50,66), profiles (profile_state.dart:68,77,91,114).
- Sync cursors → `CacheService` checkpoints in SharedPreferences: `chk_game_answers`, `chk_game_questions`, `chk_moods`, `chk_bucket_items`, `chk_drive_items`, `chk_miss_you` (cache_service.dart:4-9).
- Corrupted/partial caches are never validated on load: `StorageService.getBucketList()` returns whatever was stored; decode errors are not caught per-field (loads assume well-formed JSON). Confidence: HIGH (evidenced by absence of any validation in the cache loaders above).

## Errors and their effect on state

- `runSafe` catch (base_state.dart:95-98): logs + `ErrorHandler.handle`; returns `false`; **no rollback by default** — state keeps last good values. Rollbacks exist only where written explicitly (drive delete/favorite, mood update) or where the mutation is skipped until server confirms (bucket).
- `handleResult` on GenericError/NetworkError (base_state.dart:75-83) also notifies — the state rebuilds with unchanged data (a spurious rebuild but no data loss).
- Reauth-critical errors open the reauth dialog (error_handler.dart:145-146); API 401s call global `logout()` (auth_state.dart) and, because the synthetic `"401"` code is `requiresReauth`, also open the reauth dialog with a redirect to `/login`. Both leave feature data in memory untouched.
- An empty question bank is signaled as `Success(null)` by `pickQuestionForGame` (game_question_bank_repository.dart:69-85), so `fetchNewGameQuestion` returns `null` instead of an error (game_repository.dart:94-111): `GameState.fetchNewQuestion` sets `_noQuestionAvailable`, clears `_currentQuestion` and the cache, and the empty state shows `game_noQuestionAvailable` (game_state.dart:226-255). Real repo errors (`GenericError`/`NetworkError`) still reach `ErrorHandler`.
- A failure of any single repo inside `Future.wait` in `ProfileState.loadProfile` (profile_state.dart:85-90) aborts the whole parallel batch unless wrapped — two of the three calls `handleResult` internally but `getPartnership` result is consumed via `valueOrNull` (line 108). If `getPartnership` throws (not returns an error wrapper), `Future.wait` rejects → `runSafe` catches → profile never updated. Confidence: MEDIUM (depends on repo wrapping).

## Concurrent operation handling

- Guards: `BucketState._isInitLoading` (+try/finally, bucket_state.dart:28-38), `DriveState._initialLoading` (facade), `DriveSyncCoordinator`'s single-flight sync queue and `isLoadingMore` guard, `DriveFavoritesCoordinator.isLoadingMore`, `DriveState.loadSingleItem` last-write-wins (facade), `GameState._isFetchingQuestion` (line 65, guarded 217-218), `ProfileState` in-flight load coalescing + `_lastFetch` throttle + generation invalidation in `clear()` (profile_state.dart:41-59, 182-192), `MoodState._isSyncingLocale` in AuthState's locale sync (`InstallationRegistrar.syncLocale`), `_currentUserId ??=` in GameState (line 89) to avoid duplicate reads.
- Debounced: all trailing-edge timers come from the shared `TrailingEdgeDebounce` mixin (`lib/core/realtime/trailing_edge_debounce.dart`) — per-feature realtime handlers 120-150 ms, plus 300 ms lifecycle resume in `RealtimeSyncConnection`; Bucket cache flush 2s (bucket_state.dart:212-218, epoch captured in `_pendingCacheEpoch`); locale sync 500 ms on resume (`auth_state.dart` + `InstallationRegistrar.syncLocale`); `BaseRepository.fetchMaxTimestamp` dedupes concurrent duplicate timestamp queries via a static pending-futures map (base_repository.dart:16-57) — the *only* shared concurrent-operation dedupe in the codebase.
- Absent: no request cancellation, no timeout-abort, no generation tokens for in-flight fetches outside `ProfileState`, no global serialization of init vs realtime (a realtime apply can race a full fetch), no dedupe of `init()` on Homepage/Mood.

## Whether state survives navigation

- YES everywhere: all states live at the app root (`main.dart:96-112`) above `Navigator`; screens are popped/pushed but states never dispose except `AuthState` (which subscribes/unsubscribes from Supabase and never loses data). Navigation never creates or destroys feature state.
- IndexedStack keeps tab widget states alive across tab switches (main_shell.dart:45-49), so local widget state (scroll offsets, TextEditingControllers, `_builtPages`) survives too.
- `ThemeProvider` and `LanguageProvider` are root-level too, so theme/locale survive navigation; both are also persisted, so they survive a process restart as well.

## Whether state survives app lifecycle

- Paused/detached: `RealtimeSyncConnection` unsubscribes (realtime_connection.dart) — in-memory state preserved, channel dropped, events missed while backgrounded are re-fetched on resume via `refreshAfterSubscribe: true`. A resume inside an active external-activity scope (Drive picker/camera) reconnects but skips the global refresh and runs one targeted Drive `syncIfChanged()` instead.
- Process death / restart: all state starts empty and is rebuilt from StorageService on next `init()`; checkpoint system ensures network refresh only happens when server `max(timestamp)` > checkpoint, so a cold start is cheap when nothing changed. The two device-level preferences are the exception: `LanguageProvider` and `ThemeProvider` are rehydrated from `SharedPreferences` before `runApp`, so the first frame already uses the saved locale/theme.
- Missed-events gap: while backgrounded, `RealtimeSyncSession.suppressProcessing` and unsubscribed channel mean missed events are NOT replayed by Supabase realtime — they are recovered only because `_refreshAll()` runs on resume/subscribe (or the targeted Drive `syncIfChanged()` after a Drive picker/camera scope suspension) and `hasCheckpoint` comparisons catch up by timestamp. Confidence: HIGH that refresh-all on resume covers it; LOW that every corner (e.g. wipe-data suppress flow, `RealtimeSyncService.suppress()` in realtime_sync_service.dart) restores resume().

## Findings

- **F-SM5** — Partner identity is duplicated across `AuthState` and `PartnerState` with separate refresh paths. `WHAT`: `_partnerId/_partnershipId` in AuthState vs `_partnershipInfo` in PartnerState; realtime updates both from the same source (lib/core/realtime/refetch_realtime_handler.dart), and `RealtimeSyncScope` must merge them (realtime_sync_scope.dart:46-53). `WHERE`: auth_state.dart, partner_state.dart:13-17, realtime_sync_scope.dart:46-53. `WHY`: Auth owned the identity for routing; Partner owned the full response; never unified. `WHEN`: any realtime partnership/profile refresh that updates both states in the same pass. `IMPACT`: transient divergence, storage written twice; converges next frame. `CONFIDENCE`: MEDIUM.
- **F-SM6** — Profile staleness. `WHAT`: ProfileScreen uses neither TabScreenMixin nor (previously) RealtimeSyncService wiring (realtime_sync_scope.dart omitted the profile state). `WHERE`: profile_screen.dart:16 (plain StatefulWidget), realtime_sync_scope.dart:24-31. `WHY`: loadProfile uses cache+throttle instead (profile_state.dart:35-82). `WHEN`: partner changes profile, user stays on app. `IMPACT`: **PARTIALLY RESOLVED** — the realtime stack now subscribes `user_profiles` (`RefetchRealtimeHandler`, 150 ms debounce, update-only) and refreshes `ProfileState.loadProfile(force: true)` on self/partner updates; remaining gap is the no-refresh-on-tab-switch path for non-realtime stale states. `CONFIDENCE`: HIGH.
- **F-SM8** — Homepage and Profile skip `TabScreenMixin`, so tab re-activation never re-runs their loads. `WHAT`: homepage_screen.dart:25 (plain StatefulWidget, one-shot postFrame load homepage_screen.dart:50-56), profile_screen.dart:16. `WHERE`: main_shell.dart:26-33. `WHY`: homepage assumed always-resident; profile staleness is F-SM6. `WHEN`: switch A-way and back. `IMPACT`: no refresh on return (only pull-to-refresh or external triggers). `CONFIDENCE`: HIGH (matches navigation F-N7).
- **F-SM9** — Homepage `_loadData` launches four concurrent `init()`s with no shared loading state. `WHAT`: `Future.wait([homepageState.init(), moodState.initHome(), profileState.loadProfile(), bucketState.init()])`. `WHERE`: homepage_screen.dart:79-84. `WHY`: init()s are fire-and-forget by design (stale-while-revalidate). `WHEN`: every homepage load/refresh. `IMPACT`: four independent fetches per user-visible refresh, no cancel/dedupe across them, no aggregate loading indicator. `CONFIDENCE`: HIGH.

## Invariants

- Exactly one instance of each feature state exists for the app lifetime; never recreated by navigation.
- A state's in-memory data and StorageService copy are written together in every success path (exceptions: generated/derived slices like `_knownIds`, and the favorites slice held by `DriveFavoritesCoordinator`).
- Checkpoints are the single synchronization cursor per feature; `EMPTY` means "unknown, must re-fetch".
- Init is a screen-driven operation (TabScreenMixin or homepage `_loadData`), never application-global; auth init is the sole exception (splash).
- Logout clears session + checkpoints + storage and resets the seven feature states in memory (via `AuthState.onClearFeatureStates`, registered by `RealtimeSyncScope`), so the next `init()` re-fetches instead of showing stale data. In-flight fetch write-backs cannot resurrect the previous user's checkpoints: every checkpoint write carries the `CacheService.checkpointEpoch` captured when its fetch started, and every clear (`clearAll`/`purge`/`clearCheckpoints`) bumps the epoch, so a fetch that completes after a logout/wipe has its checkpoint write silently dropped. `ProfileState` applies the same rule to its own fields: `clear()` bumps a generation counter and drops the in-flight reference, so a profile load that completes afterwards discards its in-memory and StorageService writes. Wipe is state-owned: `ProfileState.wipeAppData` clears both in-memory and media caches, then re-syncs the profile (`loadProfile(force: true)`) and raises `profile_dataWiped` last; the screen only clears the other feature states and refreshes the realtime channel.
- BaseState notification is deferred to the end of the next frame, and the state schedules that frame itself, so delivery never depends on some other widget's frame source; code must never rely on synchronous listener invocation.
- A state message is user-facing text owned by the state; the owning screen renders it once through `StateMessageListener` and clears it. A screen must not also raise the same snackbar for a state-emitted message.
- `ThemeProvider` and `LanguageProvider` both survive navigation and process restart (SharedPreferences, restored before `runApp`); both are also preserved by `StorageService.clearAll()` on logout/wipe.

## Implementation status

| Concern | Status |
|---|---|
| BaseState hooking into ChangeNotifier | IMPLEMENTED (base_state.dart:10-29) |
| State message → snackbar surfacing | IMPLEMENTED (`StateMessageListener` mixin, 8 screens + the global `AuthMessageHost`; the state owns the message, the screen/root renders and clears it, `showPendingMessage()` drains it before a pop) |
| Frame coalescing | IMPLEMENTED (per-instance only; the state schedules the frame that delivers the notification) |
| loadWithChangeDetection | IMPLEMENTED (base_state.dart:46-65); `hasChanges` exceptions caught and routed to `ErrorHandler.handle`, refetch triggered on failure |
| Change-check via checkpoint vs server max-timestamp | IMPLEMENTED (base_repository.dart:79-108, checkpoint_mixin.dart) |
| Stale-while-revalidate cache pattern | IMPLEMENTED (all cache states) |
| Optimistic updates w/ rollback | IMPLEMENTED (drive: delete/toggle rollback, serialized cache writes; mood: in-memory-only optimistic + full rollback; bucket: done toggle optimistic + rollback) |
| Realtime push into local state | IMPLEMENTED (`lib/core/realtime/` facade + connection + handlers; mode-scoped bindings and refreshes) |
| De-duplication of concurrent fetches | PARTIALLY IMPLEMENTED (per-state guards; homepage/mood unguarded; no shared coordinator) |
| Stale-response handling (ordering) | NOT IMPLEMENTED |
| State survival across navigation | IMPLEMENTED (root-provided) |
| Theme preference persistence | IMPLEMENTED (`ThemeProvider.storageKey`; restored pre-`runApp`; preserved by `clearAll`) |
| State survival across lifecycle | IMPLEMENTED (resume refresh-all; background unsubscribe) |
| Feature state reset on logout + wipe | IMPLEMENTED (`onClearFeatureStates` in AuthState.logout, registered by RealtimeSyncScope; wipe owned by `ProfileState.wipeAppData`, screen only clears the sibling states) |
| In-flight checkpoint write-back dropped on clear (epoch gate) | IMPLEMENTED (`CacheService.checkpointEpoch` bumped by `clearAll`/`purge`/`clearCheckpoints`; every checkpoint write gated on the epoch captured at fetch start) |
| Automated tests for state layer | IMPLEMENTED (`test/base_state_test.dart` — frame coalescing, `runSafe`, `handleResult`, `loadWithChangeDetection`, plus the `BaseRepository.hasChanges` checkpoint comparison; `test/mood_state_test.dart` etc. cover the concrete states; `test/drive_sync_test.dart` + `test/drive_item_screen_test.dart` cover the derived drive detail item and await real Drive sync completion through `DriveState.waitForSync()`) |

## Notes

- Coalescing is per state (`_pendingNotify` is an instance field), so a frame in which several providers notify still rebuilds each provider's dependents — the end-of-frame delivery is not a cross-provider barrier.
- The `hasListeners` guard in the coalescing callback (base_state.dart:27) also makes dispose safe: a state disposed while a coalesced notification is still pending drops that notification instead of notifying a disposed `ChangeNotifier`.
- `handleResult(notifyOnSuccess:)` (base_state.dart:68) is unused across the codebase (no call passes `true`), but reauth-critical `GenericError` results still notify via the error branch (base_state.dart:78,82).
- The `Selector`-based slices mean most widgets rebuild on small typed views of state; combined with the deferred delivery, the effective update pipeline is: mutate → post-frame single notify → provider marks dependents → next frame rebuild.
- `RealtimeSyncService` holds strong references to all feature states, including `ProfileState` (used for the shared couple-emoji refresh; profile data itself still refreshes from `user_profiles` events).
- Drive incremental sync is the only feature using server-side `updated_at` cursoring (drive_repository.dart:24); the other features gate a full refetch on a server `MAX(updated_at)` checkpoint comparison.