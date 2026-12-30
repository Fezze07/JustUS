# Supabase Realtime Synchronization — JustUS

## Overview

JustUS uses a single Supabase Realtime channel per user (`justus-sync-$userId-$generation`) whose bindings depend on `RealtimeSyncSession.mode` (`unauthenticated` -> no channel, `unpaired` -> `public.partnerships` only, `paired` -> **nine** Postgres Change subscriptions, all event types, no server-side logical filters). Events are pushed to the client, filtered against the local user/partner/partnership identity, deduplicated via a bounded LRU, optionally debounced, and dispatched through a shared `RealtimeHandler` template to per-feature strategies that mutate in-memory state and persist caches.

A **polling fallback** (15 s interval) and **exponential-backoff resubscription** (max 20 attempts) guarantee eventual synchronization when the WebSocket is unstable. Realtime is the fast path; the checkpoint-based `loadWithChangeDetection` cold-start path is the slow path.

Two layers of isolation are enforced:

1. **Server-side RLS** — Supabase filters which rows each JWT can read/write before an event is delivered on the WebSocket.
2. **Client-side relevance filters** — `RealtimeSyncSession.isRelevant*()`/`isPartnershipRecord()` re-verify the payload against the session ids (`userId`, `partnerId`, `partnershipId`) before processing.

## File map (post-refactor split)

The old single-file service was split by responsibility. `RealtimeSyncService` is now a thin facade; all connection and routing logic lives in six modules plus feature handlers that extend one shared base.

| File | Responsibility |
|---|---|
| `lib/core/realtime/realtime_sync_service.dart` | Facade: holds `AuthState`/`PartnerState` and lazy resolvers for the six feature states, the shared `RealtimeSyncSession` (ids/dedup), the `RealtimeSyncConnection`, and the mode-selected table->handler wiring (1 binding `unpaired`, 9 `paired`). Each feature's handler strategy (immediate / debounced-refetch / FIFO / distinct) and its state are constructed lazily on first use, so a signed-out startup creates no feature states. Public API: `start`, `configure`, `suppress`, `resume`, `refreshChannel`, `beginExternalActivity`, `endExternalActivity`, `dispose`; owns `_refreshAll()` and `_syncDrive()`. |
| `lib/core/realtime/realtime_sync_session.dart` | `RealtimeSyncSession`: user/partner/partnership ids, `suppressProcessing`, dedup LRU (`markSeen`), row decoding (`currentRecord`, `rowInt`, `rowUserId`), relevance predicates (`isRelevant*`, `isPartnershipRecord`). |
| `lib/core/realtime/realtime_connection.dart` | `RealtimeSyncConnection (WidgetsBindingObserver)`: channel build + subscribe status handling, auth token-refresh listener, lifecycle resume/pause/unsubscribe, external-activity scope (a suspension recorded while a system picker/camera scope is active reconnects and runs only the targeted Drive sync instead of `_refreshAll()`), persistent refresh-after-subscribe intent (full refresh vs targeted Drive sync retained across failed/timed-out/errored/queued reconnect attempts and consumed once on `subscribed`; cleared on consumption, sign-out, identity change and dispose), reconnect backoff, polling fallback, lazy `_refreshAll`/`_syncDrive` hooks. |
| `lib/core/realtime/realtime_table_binding.dart` | `RealtimeTableBinding` (+ `RealtimePayloadCallback` typedef): declarative table -> handler wiring, selected by mode (`unpaired`: 1, `paired`: 9, `unauthenticated`: 0). |
| `lib/core/realtime/realtime_handler.dart` | `RealtimeHandler` (abstract base, template method). Owns the shared preamble — suppression guard, relevance filter, `markSeen` dedup, plus `clear()`/`dispose()` — applied to every payload. Every feature handler extends it, so a change to suppress/relevance/dedup propagates to all features at once. |
| `lib/core/realtime/refetch_realtime_handler.dart` | `RefetchRealtimeHandler`: trailing-edge debounce (150 ms) collapsing a burst into **one** `refetch()` call. Replaces the former `PartnershipRealtimeHandler` / `UserProfilesRealtimeHandler` (structurally identical full-refetch handlers). Wired with an `isRelevant` predicate + `refetch` closure in the facade. |
| `lib/core/realtime/handlers/drive_realtime_handler.dart` | `DriveRealtimeHandler` (extends base): classifies `drive_items` / `drive_item_reactions` events into a `DriveTombstoneBatch`. Soft-delete UPDATEs (`deleted_at` non-null) and permanent DELETEs become deduplicated tombstones applied through `DriveState.applyTombstones`; `drive_items` INSERTs with a parseable id are buffered as deduplicated insert ids and checked against the loaded Drive/Favorites lists after `DriveState.waitForInFlightUploads()` (local own uploads skip the sync, missing ids refresh); active updates and reactions set the burst's refresh flag. |
| `lib/core/realtime/drive_tombstone_batch.dart` | `DriveTombstoneBatch` (150 ms trailing-edge): buffers tombstones by item id and INSERT item ids separately (both deduplicated), then at the trailing edge delivers tombstones, insert ids and the refresh flag to the handler, which applies tombstones and performs at most one `DriveState.refreshFromRealtime()` → `DriveSyncCoordinator.syncIfChanged()` (change-checked incremental sync, no read when unchanged) when required by an active/reaction change or a missing insert id. Cleared on identity change, suppression and disposal; generation-guarded so an in-flight flush cannot cross identities, and a failed flush re-buffers tombstones, insert ids and the refresh flag. |
| `lib/core/realtime/handlers/mood_realtime_handler.dart` | `MoodRealtimeHandler` (extends base): `MoodChangeBatch` distinct-user coalescing (120 ms). |
| `lib/core/realtime/handlers/miss_you_realtime_handler.dart` | `MissYouRealtimeHandler` (extends base): immediate `addMissYou()` (insert) / `refreshFromRealtime()` (delete). |
| `lib/core/realtime/handlers/bucket_realtime_handler.dart` | `BucketRealtimeHandler` (extends base): immediate `BucketState.applyRealtimeEvent`. |
| `lib/core/realtime/handlers/game_realtime_handler.dart` | `GameRealtimeHandler` (extends base): immediate question insert/delete + `GameEventBuffer` FIFO flush (150 ms). |
| `lib/core/realtime/game_event_buffer.dart`, `mood_change_batch.dart` | Reusable coalescing primitives consumed by the game (FIFO) / mood (distinct-user) strategies. |

---

## Unified Handler Template

Every handler runs the same [template method](file:///f:/JustUS/Flutter/lib/core/realtime/realtime_handler.dart):

```
RealtimeHandler.handle(payload)
  └─ log (table + eventType)
  └─ if session.suppressProcessing → drop          🔒 suppression (wipe flow)
  └─ if !isRelevant(payload) → drop                🎯 per-feature session predicate
  └─ if !session.markSeen(payload) → drop          🪞 80-entry dedup LRU
  └─ onNewEvent(payload) → feature strategy
```

The strategy is the only per-feature difference, and it is one of four shapes:

| Strategy | Owner | Applies to |
|---|---|---|
| **Immediate** (fire-and-forget in commit order) | `BucketRealtimeHandler`, `MissYouRealtimeHandler`, game question insert/delete | granular/instant apply, no coalescing possible or wanted |
| **Debounced refetch** (trailing edge -> one full refresh) | `RefetchRealtimeHandler` | partnerships, user_profiles — expensive order-insensitive refetches |
| **Debounced batch + conditional refresh** (trailing edge -> tombstone reconciliation, local-insert check, then at most one change-checked incremental sync) | `DriveRealtimeHandler` via `drive_tombstone_batch.dart` | drive_items/drive_item_reactions — soft deletes and permanent removals reconcile locally; active changes and missing INSERT ids need the change-checked incremental sync |
| **FIFO buffer** (burst applied whole, in delivery order) | `GameRealtimeHandler` via `game_event_buffer.dart` | game_answers + question update — every intermediate event matters |
| **Distinct set** (burst collapsed to union of keys) | `MoodRealtimeHandler` via `mood_change_batch.dart` | moods — a mixed self+partner burst must refresh *both* users |

**Consequence**: the suppress flag, relevance rules and dedup are enforced exactly once; adding a feature is "one binding + one strategy wiring" in `RealtimeSyncService`, and touching the preamble touches every feature identically.

---

## The Pipeline

```
Supabase Postgres commit
  └─ (WAL → Realtime server)
        └─ WebSocket delivers PostgresChangePayload (RLS-filtered by JWT)
              └─ Channel: justus-sync-$userId-$generation
                    └─ onPostgresChanges(event: all, schema: public, table: <9 tables>)
                        └─ RealtimeHandler.handle (template): suppress guard, then
                            └─ relevance filter  (RealtimeSyncSession.isRelevant* / isPartnershipRecord)
                                ├─ dropped if not user/partner/partnership
                                └─ dedup            (RealtimeSyncSession.markSeen, 80-entry FIFO LRU)
                                      └─ if duplicate → dropped
                                      └─ if new → feature strategy (immediate | debounced refetch | FIFO | distinct set)
                                            └─ state update (feature state method)
                                                  └─ cache write (StorageService)
                                                        └─ notifyListeners()
                                                              └─ UI rebuild (Provider consumers)
```

| Stage | Where | Mechanism |
|---|---|---|
| Supabase event | Postgres WAL | `PostgresChangeEvent.all` (INSERT/UPDATE/DELETE) |
| Subscription | `realtime_connection.dart` `subscribe()` | 1 channel; mode-selected `.onPostgresChanges` bindings (1 `unpaired`, 9 `paired`, 0 `unauthenticated`; wiring in `realtime_sync_service.dart`) |
| Filtering | `realtime_sync_session.dart` | Client relevance: user/partner/partnership |
| Deduplication | `realtime_sync_session.dart` `markSeen()` | FIFO LRU of 80 event keys |
| Debounce | `trailing_edge_debounce.dart` mixin | shared 120/150 ms trailing-edge timer + buffered flush |
| State update | feature states | `refreshFromRealtime()` / granular handlers |
| UI update | `notifyListeners()` | Provider consumers (screens/tabs) |

---

## Subscription Configuration

Channel name: `justus-sync-$userId-$generation` — the generation counter (`RealtimeSyncConnection._generation`) is incremented on every `subscribe()`, so every (re)subscription gets a unique channel name. Supabase treats each as a brand-new subscription; the `subscribedGeneration != _generation` guard discards status callbacks from superseded channels.

| # | Table | Event types | Callback | Debounce | Dispatches to |
|---|---|---|---|---|---|
| 1 | `moods` | all | `MoodRealtimeHandler.handle` | 120 ms | `MoodState.refreshFromRealtime(changedUserId)` per **distinct** changed user (`mood_change_batch.dart`) |
| 2 | `partnerships` | all (INSERT, UPDATE, and DELETE, including PK-only DELETE) | `RefetchRealtimeHandler.handle` | 150 ms | In `unpaired` mode: `AuthState.fetchInvitations()` + `PartnerState.refreshFromRealtime` + `AuthState.refreshPartnershipFromRealtime` + `ProfileState.refreshFromRealtime` + `BaseRepository.clearPartnershipCache`. In `paired` mode: `PartnerState.refreshFromRealtime` + `AuthState.refreshPartnershipFromRealtime` + `ProfileState.refreshFromRealtime` + `BaseRepository.clearPartnershipCache` |
| 3 | `missyou` | all | `MissYouRealtimeHandler.handle` | **none** (immediate) | `HomepageState.addMissYou` (insert) / `refreshFromRealtime` (delete) |
| 4 | `bucket_items` | all | `BucketRealtimeHandler.handle` | **none** (immediate) | `BucketState.applyRealtimeEvent` (granular insert/update/delete) |
| 5 | `game_questions` | all | `GameRealtimeHandler.handle` | **none** for insert/delete (immediate); 150 ms FIFO flush for update | `GameState.handleQuestionInsert/Delete` (immediate), `handleQuestionUpdate` (via `game_event_buffer.dart`) |
| 6 | `game_answers` | all | `GameRealtimeHandler.handle` | 150 ms FIFO flush (burst preserved) | `GameState.handleAnswerInsert/Update/Delete` (via `game_event_buffer.dart`) |
| 7 | `drive_items` | all | `DriveRealtimeHandler.handle` | 150 ms | `drive_items` UPDATE with `deleted_at` / DELETE → buffered `DriveItemTombstone` batched by id → `DriveState.applyTombstones`. INSERT with parseable id → buffered deduplicated insert id checked after `DriveState.waitForInFlightUploads()` via `containsItem(id)` (loaded own upload → no sync; missing id → refresh); active UPDATE → `DriveState.refreshFromRealtime` (change-checked incremental sync via `syncIfChanged()`) |
| 8 | `drive_item_reactions` | all | `DriveRealtimeHandler.handle` | 150 ms | Always an active change → change-checked `DriveState.refreshFromRealtime` (`syncIfChanged()`) |
| 9 | `user_profiles` | all (update handled) | `RefetchRealtimeHandler.handle` | 150 ms | `ProfileState.loadProfile(force)` + `PartnerState.refreshFromRealtime` + `AuthState.refreshPartnershipFromRealtime` + `BaseRepository.clearPartnershipCache` |

All bindings register with `event: sb.PostgresChangeEvent.all`, `schema: 'public'`, and **no logical filters**. Row relevance is decided post-delivery in Dart. In `unpaired` mode the channel has only the `partnerships` binding; the remaining eight are added in `paired` mode.

---

## Debounce Timing

All debounces are **trailing-edge**: each incoming event cancels the pending timer and restarts it, so a burst collapses into one activation. The game debouncer additionally **buffers** its burst and flushes it FIFO, so no intermediate game event is dropped.

Every trailing-edge timer in the app is provided by one shared mixin, `TrailingEdgeDebounce` (`lib/core/realtime/trailing_edge_debounce.dart`), which owns the `Timer`/cancel/restart scaffolding: a host sets `debounce`, calls `schedule()` on each event, implements `flush()` (the trailing-edge action) and may implement `discard()` (drop buffered work). There are **no per-file timer reimplementations** — the mixin is mixed into the handlers, the two realtime coalescers, `BucketState` (cache write), `AuthState` (locale sync) and `RealtimeSyncConnection` (lifecycle resume).

| Debouncer | Host (`with TrailingEdgeDebounce`) | Delay | Coalesces | Consequence of coalescing |
|---|---|---|---|---|
| Mood | `MoodChangeBatch` (`mood_change_batch.dart`) | 120 ms | multiple mood events | The **union** of distinct `changedUserId`s in the burst is flushed; a same-window burst from BOTH users refreshes both sides — nothing is skipped. |
| Partnership | `RefetchRealtimeHandler` | 150 ms | partnership events | One full partnership refresh (including the cancellation read) + shared couple-emoji sync + cache clear. Order-insensitive (full refetch). |
| Game (answers + question updates) | `GameEventBuffer` (`game_event_buffer.dart`) | 150 ms | multiple game events | Full burst is buffered **FIFO** and every event is applied in delivery order — nothing is dropped. |
| Game (question insert/delete) | — | **none** | n/a | Immediate dispatch to `handleQuestionInsert/Delete` — explicitly bypasses the debounce "so events aren't dropped by debounce". |
| Drive | `DriveTombstoneBatch` (`drive_tombstone_batch.dart`) | 150 ms | drive soft-delete/permanent-delete, INSERT ids + active item/reaction events | Tombstones deduplicated by id and applied once through `DriveState.applyTombstones`; INSERT ids deduplicated and checked after `DriveState.waitForInFlightUploads()` via `DriveState.containsItem(id)` — loaded own uploads skip the sync, missing partner/failed-upload ids request one change-checked `DriveState.refreshFromRealtime()` → `syncIfChanged()`. UPDATEs/reactions keep the refresh flag path, so mixed bursts issue at most one sync request; tombstone-only bursts perform no sync, a changed burst runs the incremental sync instead of a full first-page refetch, and concurrent sync requests coalesce single-flight. |
| User profile | `RefetchRealtimeHandler` | 150 ms | `user_profiles` updates (self or partner row) | One refresh pass: partnership cache cleared, then `ProfileState.loadProfile(force: true)` + `PartnerState.refreshFromRealtime()` + `AuthState.refreshPartnershipFromRealtime()`. Full refetch, order-insensitive. |
| Bucket | — | **none** | n/a | Immediate granular `applyRealtimeEvent` in commit order. |
| Bucket cache write | `BucketState` (2 s) | 2 s | a burst of realtime mutations | One coalesced cache write (`flush()`); paused/dispose force an immediate flush at the current checkpoint epoch. |
| MissYou | — | **none** | n/a | Immediate `addMissYou()` / `refreshFromRealtime()`. |
| Lifecycle resume | `RealtimeSyncConnection` | 300 ms | app-resume bursts (task switcher) | One reconnect + full `_refreshAll`, only after `paused`/`hidden`/`detached` tore the channel down; `inactive -> resumed` (system pickers) does nothing. A suspension recorded inside an external-activity scope (Drive camera/picker) reconnects without `_refreshAll` and runs one targeted `DriveState.refreshFromRealtime()` → `syncIfChanged()` instead. The pending refresh/Drive-only intent survives failed or queued reconnect retries and is consumed once on `subscribed`. |
| Locale sync | `AuthState` | 500 ms | app-resume bursts | One `InstallationRegistrar.syncLocale()` (backend device token `locale` field). |

---

## Deduplication — `RealtimeSyncSession.markSeen`

Data structures (`realtime_sync_session.dart`):

```dart
final Queue<String> _recentEventKeys = Queue<String>();
final Set<String> _recentEventKeySet = <String>{};
```

Event identity:

```dart
final row = currentRecord(payload);
final id = row['id'] ?? row['partnership_id'] ?? row['user_id'] ?? '';
final key = [
  payload.table,
  payload.eventType.name,
  id,
  payload.commitTimestamp.toUtc().toIso8601String(),
].join(':');
```

- Max tracked events: **80** (`const maxTrackedEvents = 80`). Oldest keys are evicted FIFO.
- Purpose: realtime platforms re-deliver events after a reconnect. Because every resubscription uses a *new* channel name, Supabase may replay recent committed events; the dedup absorbs replays within the 80-event window.
- The queue is **not** cleared on reconnect — it persists for the service lifetime, so replays across generations are deduplicated.

### Identity weaknesses

| Table | PK | `row['id']` present? | Dedup key identity |
|---|---|---|---|
| moods | `id` | yes | `moods:<event>:<id>:<commitTs>` — good |
| partnerships | `id` | yes | good |
| missyou | `id` | yes | good |
| bucket_items | `id` | yes | good |
| game_questions | `id` | yes | good |
| game_answers | composite `(game_id, user_id)` | **no** | composite `game_id:user_id` → `game_answers:<event>:<game_id>:<user_id>:<commitTs>` (`markSeen`) |
| drive_items | `id` | yes | good |
| drive_item_reactions | `id` | yes | good |

`payload.commitTimestamp` is identical for every row committed in the **same transaction**. `game_answers` includes both PK columns (`game_id:user_id`) in the key so same-user answers for different questions in one transaction do not collide; two events for the same `(game_id, user_id)` in one transaction still collapse.

**Duplicate-risk window**: if more than 80 *other* events stream between the original delivery and a replay, the replay passes dedup and is processed again. Most handlers are idempotent (full refetches, `_knownIds` guards, per-row-idempotent `addMissYou`).

---

## Relevance Filtering

All filters gate on the session ids (`RealtimeSyncSession.userId/partnerId/partnershipId`, set by `configure()`).

| Filter | Rule | Notes |
|---|---|---|
| `RealtimeSyncSession.isRelevantMood` | `user_id == userId \|\| user_id == partnerId` | Guards self + partner moods |
| `isRelevantPartnership` | Membership: any of `user_id_1/user_id_2` in row == `userId` (`user_id_a/b` also checked, unused columns, harmless). A DELETE is kept when the payload id equals the session `partnershipId`, when it has no id (PK-only), or when `userId` is set — delete payloads cannot be attributed reliably | Any DELETE while a user is configured is processed; the debounced full refresh resolves the state |
| `isRelevantMissYou` | → `isPartnershipRecord` | partnership_id match |
| `isPartnershipRecord` | `partnershipId == null` → `false` (strict); else `eventPartnershipId == partnershipId`. Sparse DELETE payloads (REPLICA IDENTITY DEFAULT → only PK delivered, no `partnership_id`) are exempt | Used by bucket, missyou, game_questions, drive_items |
| `isRelevantGame` | questions → partnership; answers → `user_id` self/partner | |
| `isRelevantDrive` | drive_items → partnership; reactions → the reacting `user_id` is self or partner (RLS already scopes items to the active partnership) | Reactions on not-yet-loaded items are kept and resolved by the follow-up refresh |

### Note on the strict fallback

`isPartnershipRecord` returns `false` when the session `partnershipId == null` — incoming records are rejected, not "filtered everything in". In `unpaired` mode (`userId != null && partnershipId == null`), the channel binds exclusively to `public.partnerships`; the strict fallback is defense-in-depth for the pathological window where a paired channel outlives a partnership reset. The only accepted null-payload case is a DELETE event, whose `oldRecord` carries just the PK under the default `REPLICA IDENTITY` — feature-level `_knownIds` dedup and RLS still govern those events.

---

## Lifecycle

### start / auth events (`RealtimeSyncConnection.start`)

- `RealtimeSyncService.start()` → `RealtimeSyncConnection.start()` adds a `WidgetsBindingObserver` and subscribes to `_client.auth.onAuthStateChange`.
- `tokenRefreshed` → ignored by the connection: the Supabase client already forwards the rotated JWT to Realtime on the existing channel. No reconnect is triggered.
- `signedOut` → `handleSignedOut()`: sets the connection's signed-out flag, bumps `_generation`, cancels the lifecycle debounce and reconnect timer, deactivates polling and removes the channel. The session still holds the old user id until `configure(userId: null)` runs, so subscribe, reconnect and polling paths all check the flag and stay idle.
- Any other auth event with `_foreground && userId != null` → `scheduleReconnect()`.

### configure (`RealtimeSyncService.configure`)

- Called post-frame by `RealtimeSyncScope` only when the resolved identity (`userId`, `partnerId`, `partnershipId`) differs from the last configured values (login, logout, partnership accepted/rejected); unrelated `AuthState`/`PartnerState` notifications schedule no call.
- The identity merges both states in `resolveRealtimeIdentity()` (`realtime_sync_scope.dart`): an accepted `PartnerState.partnershipInfo` wins, otherwise the accepted `AuthState` ids, otherwise — while a cancellation is pending and `v_active_partnership` hides the pair — `PartnerState.cancellation.partnershipId`/`partnerId`. The last fallback keeps the channel bound to the cancelled partnership so the partner's decline/accept UPDATE/DELETE still arrives (28.6).
- **No-op when IDs are unchanged**: `configure()` returns before resetting retry counters, mutating the session ids, logging, reconnecting or unsubscribing — so a repeated call with identical parameters cannot disturb exponential backoff or polling-fallback activation.
- On a real change: logs `configure() - CHANGE: ...`, resets `_reconnectAttempt` and `_consecutiveFailures`, bumps `configGeneration`, clears all handler debounce buffers (game-event FIFO, mood batch, partnership/drive/userProfile debounce timers and the buffered drive tombstones), deactivates polling fallback, and resets the external-activity scope together with any pending refresh-after-subscribe/Drive-only intent (`resetExternalActivity()`) so a failed-resume refresh cannot replay under the new identity. A drive flush already in flight checks the generation before applying tombstones or refreshing, so it cannot cross into the new identity.
- `userId == null` → `handleSignedOut()` (immediate disconnect; no work while signed out) + `ProfileState.clearPartnerProfile()` (resolved through the lazy provider callback).
- `userId != null` → clears the signed-out flag (`handleSignedIn()`), determines mode from `partnershipId`:
  - Mode change (`unpaired` ↔ `paired`) or `partnershipId` change → `unsubscribe()` immediately to drop the stale channel, then `scheduleReconnect(refreshAfterSubscribe: true)`.
  - Transitioning to `unpaired` → `ProfileState.clearPartnerProfile()` (resolved through the lazy provider callback).
  - Transitioning to `paired` with a new partner → `ProfileState.loadProfile(force: true)`.
- `_refreshAll()` is mode-scoped: `unauthenticated` is a no-op; `unpaired` refreshes only `AuthState.fetchInvitations()`, `PartnerState.refreshFromRealtime()`, and `AuthState.refreshPartnershipFromRealtime()` (never couple-specific data); `paired` resolves and refreshes all seven feature states in one `Future.wait`, including `ProfileState.refreshFromRealtime()` for the anniversary date and shared couple emoji.
- A previously signed-out connection counts as changed, so the next authenticated `configure()` reconnects.

### subscribe (`RealtimeSyncConnection.subscribe`)

- Guarded by `_disposed || !_foreground || _signedOut || userId == null`.
- If a subscribe is already in-flight (`_subscribing == true`), the new call sets `_resubscribePending = true` and bumps `_generation`, then returns. When the in-flight subscribe finishes, it checks `_resubscribePending` and re-runs `subscribe()` with the latest mode — ensuring the most recently requested configuration always wins without overlapping channels. The pending refresh intent stays in connection state and is neither cleared by queuing nor by the `finally` retry.
- Increments `_generation`, calls `unsubscribe()`, then picks bindings via `_bindingsForMode()` (1 binding for `unpaired`, 9 for `paired`, 0 for `unauthenticated`). If bindings are empty the method returns without creating a channel.
- Builds the channel as `justus-sync-{userId}-{generation}` and calls `subscribe` with a status callback.
- Status handling:
  - `subscribed` → reset attempt/failure counters, cancel and clear any pending reconnect timer (the channel recovered before the backoff fired), deactivate polling, then consume the stored refresh intent exactly once: capture whether a refresh is pending and whether it is Drive-only, clear both flags, and run `_syncDrive()` or `_refreshAll()` accordingly. A later `subscribed` callback with no new request performs no refresh.
  - `channelError` + `RealtimeCloseEvent` → `scheduleReconnect(closeEvent: ...)` (code-1002 → 3 s base delay). The pending refresh intent is retained for the retry chain.
  - `closed` / `channelError` / `timedOut` → `scheduleReconnect()`, also retaining the pending refresh intent; try/catch failures and the slow retry (`subscribe(refreshAfterSubscribe: false)`) rely on the retained state rather than re-passing `true`.
- Stale-generation guard: a status callback whose captured `subscribedGeneration != _generation` is ignored.

### unsubscribe (`RealtimeSyncConnection.unsubscribe`)

- Cancels `_reconnectTimer`, removes channel via `_client.removeChannel`. Guarded against no-op. If a remove is already in-flight (`_inFlightUnsubscribe`), awaits it instead of issuing a duplicate call.

### Resume / Pause / Detach (`RealtimeSyncConnection.didChangeAppLifecycleState`)

- `paused` / `detached` / `hidden` → `_foreground = false`; sets `_suspended`, cancels the debounce and `unsubscribe()`. The WebSocket is torn down while backgrounded. On return to foreground the app **resubscribes and performs a full refresh** — the recovery mechanism for any events missed while backgrounded. If an external-activity scope is active, the connection also records that this suspension happened inside it.
- `resumed` → `_foreground = true`; only when `_suspended` was set by one of those background states and a user exists, the **300 ms lifecycle debounce timer** fires → `_reconnectAttempt = 0`, then `scheduleReconnect(refreshAfterSubscribe: true)` (reconnect + full `_refreshAll`). The refresh intent lives in connection state (`_pendingRefreshAfterSubscribe`, with `_driveSyncOnNextSubscribe` selecting the Drive-only path), so a first subscription failure or timeout does not drop it: the backoff chain retries and the first `subscribed` consumes it once. It is cleared on consumption, sign-out, `configure()` identity change and dispose. An `inactive -> resumed` round trip (system pickers, permission dialogs) leaves the channel and the states untouched: no reconnect, no `_refreshAll`.
  - When the suspension was recorded inside an active external-activity scope, that resume consumes the recorded suspension and marks `_driveSyncOnNextSubscribe` so the next subscribe runs the targeted Drive sync (`RealtimeSyncService._syncDrive()` → `DriveState.refreshFromRealtime()` → `syncIfChanged()` in `paired` mode; `_refreshAll()` in other modes) instead of `_refreshAll()`. A resume without a recorded in-scope suspension clears any pending targeted sync and keeps the full refresh. The Drive-only intent is equally retained across failed subscriptions and consumed once on subscribe.
- `inactive` → no-op.

### External-activity scope (`RealtimeSyncService.beginExternalActivity`/`endExternalActivity`)

- A depth-counted marker owned by `RealtimeSyncConnection` for app-initiated system picker/camera round trips that may suspend the app without being a real background leave. `DriveScreen._pickFile()` wraps only `MediaPickerService.showPickerSheet(context)` in it (`begin` before, `end` in `finally`) so cancels, errors and normal completion all close the scope; `ProfileScreen` and the shared `MediaPickerService` are unchanged.
- `endExternalActivity()` closes one scope level and, at depth 0, clears the recorded in-scope suspension. The pending targeted Drive sync flag is consumed by the next successful subscribe after any reconnect retries; a normal `resumed` (outside any in-scope suspension) clears it. `configure()` on an identity change and `dispose()` reset the scope depth, recorded suspension and pending Drive-only/full-refresh intent.
- A picker that never suspends (an `inactive -> resumed` round trip) records nothing and triggers no extra sync.

### JWT refresh

- Handled internally by Supabase on the existing connection; the connection listens only to skip a reconnect on `tokenRefreshed`. RLS stays authorized after token rotation with no app-side `setAuth` call, no reconnect and no event loss by design.

---

## Reconnection & Exponential Backoff (`RealtimeSyncConnection.scheduleReconnect`)

```
delayMs = clamp(baseDelay * 2^(reconnectAttempt-1), 1000, 60000)
  baseDelay  = 1000 ms  (normal)
             = 3000 ms  (close error code 1002 — WebSocket protocol error)
finalDelay  = delayMs + jitter,  jitter = ±25%
```

| Attempt | Shift | Normal base | Code-1002 base | Range |
|---|---|---|---|---|
| 1 | 0 | 1000 ms | 3000 ms | 1000–60000 |
| 2 | 1 | 2000 ms | 6000 ms | 1000–60000 |
| 3 | 2 | 4000 ms | 12000 ms | 1000–60000 |
| 4 | 3 | 8000 ms | 24000 ms | 1000–60000 |
| 5 | 4 | 16000 ms | 48000 ms | 1000–60000 |
| ≥6 | 5–7 | 32000–60000 ms | 60000 ms | 60000 |

- **Max attempts: 20.** When `_reconnectAttempt > 20`, reconnect stops; the counters reset on the next `configure()` or resume (with polling fallback active, the slow retry keeps going instead).
- **Refresh-after-subscribe**: `scheduleReconnect(refreshAfterSubscribe: true)`, `subscribe(refreshAfterSubscribe: true)` and `flush()` (lifecycle resume) record `_pendingRefreshAfterSubscribe = true` in the connection rather than keeping the flag only on the call that happened to request it. It survives failed/closed/timed-out/channel-error attempts, queued `_resubscribePending` retries, catch-block reconnects and the post-20 slow retry (`subscribe(refreshAfterSubscribe: false)`); existing intent is never overwritten by a later retry passing `false`. A successful `subscribed` consumes the stored intent exactly once (clearing it) and runs `_syncDrive()` instead of `_refreshAll()` when `_driveSyncOnNextSubscribe` marked a resume inside an external-activity scope (Drive camera/picker); normal resume runs `_refreshAll()`. Consumption, sign-out, `configure()` identity change and `dispose()` clear the intent. `refreshChannel()` (`refreshAfterSubscribe: true`) follows the same path.
- **Code-1002 penalty**: base delay tripled for WebSocket protocol errors.
- **Stale timer**: the channel can recover on its own before the timer fires. A `subscribed` status therefore cancels and clears `_reconnectTimer` and marks the schedule stale; if a timer that was already due fires anyway, it returns without calling `subscribe()`. Backoff counters still reset on `subscribed`, and a later genuine failure schedules a fresh reconnect normally.

---

## Polling Fallback (`RealtimeSyncConnection.activatePollingFallback`)

- Activated when `_consecutiveFailures >= 3` — i.e. after three failed subscribe/reconnect cycles.
- `Timer.periodic(15 s)` calling `_refreshAll()` (full paired-mode refresh resolving and refreshing all seven feature states, including `ProfileState.refreshFromRealtime()` for the anniversary date and shared couple emoji) plus an immediate `_refreshAll()` on activation.
- Stops when `_disposed || !_foreground || _signedOut`; deactivated on `subscribed` or on `configure()`.
- **Result**: even with Realtime completely down, data converges within 15 s. This is the eventual-synchronization guarantee.

---

## Wipe Suppression (`RealtimeSyncService.suppress`/`resume`/`refreshChannel`, `profile_screen.dart:145-161`)

- `suppress()` sets `RealtimeSyncSession.suppressProcessing = true` and clears the game-event FIFO buffer, mood batch and drive tombstone batch; every handler checks the flag **before** dedup/filtering (so nothing is marked seen during the wipe).
- `resume(refresh: true)` clears the flag and runs `_refreshAll()`.
- The app-data wipe flow (`profile_screen.dart:145-161`) calls `suppress()` → `wipeAppData()`, then branches:
  - **Success**: clears the provider states and calls **`refreshChannel()`** (never `resume()`). `refreshChannel()` → `unsubscribe()` → `subscribe(refreshAfterSubscribe: true)`. Since `subscribe()` also resets `suppressProcessing = false` and grants `refreshAfterSubscribe`, the post-wipe full refresh resets suppression.
  - **Failure**: the app calls `resume(refresh: true)`, so `suppressProcessing` is cleared and the paired-mode states are resolved and refreshed immediately; processing does not wait for a foreground/reconnect or a later `subscribe()`.
  - Events arriving during the wipe are not marked seen and are re-delivered on the fresh channel or the `resume()` refresh — **no events are lost by suppression**.

---

## Per-Topic Deep Dive

### moods

- **Flow**: mood event → relevance (`user_id` self/partner) → dedup → `MoodChangeBatch` (120 ms trailing-edge, distinct-`changedUserId` union) → `MoodState.refreshFromRealtime(changedUserId)` for each distinct user in the burst. (`MoodRealtimeHandler`)
- `changedUserId == self` → only `_updateMoodsCheckpoint()` runs (the optimistic `updateMood` path already handled the local state — **no duplicate work**).
- `changedUserId == partner` → `fetchRecentEmojis()` + `fetchTimeline()` + `fetchPartnerMood()`.
- `null` → full fallback: `fetchMyMood()` + `fetchPartnerMood()` + shared fetches.
- Always ends with `_updateMoodsCheckpoint()`.
- Comment in `mood_state.dart:210`: *"Own action: optimistic update already handled everything"*.
- **Burst handling**: a same-window burst from BOTH users coalesces into the union of their ids, so each partition-owned refresh runs exactly once — neither side is skipped.

### partnerships

- **Flow**: partnership event → `isRelevantPartnership` (membership; sparse DELETE payloads accepted) → dedup → 150 ms debounce → `BaseRepository.clearPartnershipCache()` + `PartnerState.refreshFromRealtime()` + `AuthState.refreshPartnershipFromRealtime()` + `ProfileState.refreshFromRealtime()`. (`RefetchRealtimeHandler` instance)
- Refresh re-reads `getActivePartnership` (now uncached) and `partnership_get_cancellation`, applies the response to the shared `PartnershipCoordinator` canonical snapshot (partner/partnership identity and cancellation), persists changed identity via `StorageService.savePartner`/`savePartnershipId` from that single writer, and notifies `AuthState`/`PartnerState` listeners → `RealtimeSyncScope` Consumer2 → `configure(new ids)` → channel replaced and re-bound to the correct partnership. Both state refresh calls are serialized by the coordinator and a duplicate refresh with unchanged identity does not rewrite storage.
- **Partnership-owned profile values**: the same refresh applies `anniversary_date` and `couple_emojis` to `ProfileState` and persists the emoji through `saveCoupleEmojis(partnershipId, …)`. When the view has no row the state re-reads `partnership_get_cancellation` first: a still-cancelled pair keeps the current values (the request is reversible), a failed read keeps them too, and only a gone row with no cancellation clears the emoji to `❤️` and the anniversary to `null`. The same sync runs inside the `_refreshAll()` `Future.wait`. `BaseRepository.clearPartnershipCache()` runs first so the read is fresh; `fetchInvitations` is only pulled in `unpaired` mode.
- **Acceptance path**: a status change `pending → accepted` is received by both users; each reconfigures and resubscribes. The accepting user's `refreshPartnershipFromRealtime` (spawned by `acceptPartner`) and the event-driven one are coalesced by the same `_partnershipRefreshTimer`. When the other partner is already online on `/partner`, the state notifications after this refresh are observed by the root `PostAuthNavigationCoordinator`, which detects the accepted-partnership transition and invokes `AuthNavigationUtils.determinePostAuthRouteName` once (fallback on fetch error, no duplicate navigation on repeated events).
- **DELETE path**: the default `REPLICA IDENTITY` delivers only the primary key on DELETE. `isRelevantPartnership` keeps a delete when its id matches the session `partnershipId` or when the payload has no id at all, so a PK-only delete still reaches the debounced full refresh; the refresh then observes the missing row and clears both caches.
- **Cancellation path**: while a request is `cancelled`, `v_active_partnership` returns no active row, so `AuthState.hasPartner` becomes false and `PartnerState.cancellation` carries the requester/partner view. `RealtimeSyncScope` keeps the subscription bound to that partnership by falling back to the cancellation ids, so the mode stays `paired` and both devices still receive the resolution event. `MainShell` redirects to `PartnerScreen` when `hasPartner` goes false; `PartnerState` additionally teleports through `ErrorHandler.navigatorKey` when a known cancellation resolves to no partner, so the redirect also works above pushed routes (`ProfileScreen`) and shows no dialog. A requester revert, partner decline or lazy expiry restores the accepted pair (the `partnerships` UPDATE re-reads both sources), so both branches keep the user in place; accepting the cancellation deletes the row, the DELETE clears both states, and the identity then drops to `unpaired`. The accept screen reconciles a lost response by re-reading both sources: a deleted row yields the ended state, an expired request yields `API-VALIDATION-014`.

### user_profiles

- **Purpose**: propagates self/partner profile edits (display name, profile picture) in realtime. Enabled by adding `user_profiles` to the `supabase_realtime` publication (`supabase/schemas/_cluster/publications.sql`) and the `user_profiles` binding in `realtime_sync_service.dart`. (update-only `RefetchRealtimeHandler` instance — event-type filter in the `isRelevant` wiring)
- **Flow**: `UPDATE` on `user_profiles` → `isRelevantUserProfile` (`user_id` == `userId` or `partnerId`) → dedup → 150 ms debounce → `BaseRepository.clearPartnershipCache()` + `Future.wait([ProfileState.loadProfile(force: true), PartnerState.refreshFromRealtime(), AuthState.refreshPartnershipFromRealtime()])`.
- `INSERT`/`DELETE` events are ignored (only `update` is processed) — profile rows are inserted at signup (before the channel is bound) and never deleted.
- `loadProfile(force: true)` bypasses the 1-minute throttle (`force` param) and refreshes both `_userProfile` and `_partnerProfile` plus the `user_profile`/`partner_profile` caches; the partnership refetches re-read uncached `v_active_partnership` and update the shared `PartnershipCoordinator`/`AuthState` and changed-only `StorageService` identity so `partner_display_name` stays in sync for games/homepage.
- **Self-edits**: the editing device also receives its own `UPDATE`; the refresh is idempotent (re-reads the same values).
- Same-channel dedup via `markSeen` prevents double-processing when a burst of `user_profiles` events for the same row arrives.

### missyou

- **Flow**: `isRelevantMissYou` (partnership) → dedup → **immediate**. (`MissYouRealtimeHandler`)
  - insert → `HomepageState.addMissYou()`: local `_totalMissYou += 1` + `saveTotalMissYou`, idempotent per `missyou` row id via a bounded 200-key FIFO (`homepage_state.dart:64-90`).
  - delete → `HomepageState.refreshFromRealtime()` → full `fetchMissYouTotal()`.
- Local counter overwritten by authoritative count on every full refetch (`fetchTotalMissYou`), so drift self-heals at the 60 s `CacheService.needsRefresh(kMissYou)` cadence or on any refresh.
- **Risk**: `addMissYou()` racing an in-flight `fetchTotalMissYou()` — a fetch snapshot taken before the insert can overwrite the increment; `HomepageState` re-fetches when the total was observed stale, and the authoritative total also refreshes at the 60 s `kMissYou` cadence (transient, LOW).

### bucket_items

- **Flow**: `isPartnershipRecord` → dedup → **immediate** `BucketState.applyRealtimeEvent(eventType, newRecord, oldRecord)`. (`BucketRealtimeHandler`)
- Granular, ordered application:
  - insert → guard `_knownIds.add(id)` (no-ops on duplicates) → prepend to `_items`.
  - update → guard `_knownIds.contains(id)` → replace item in place.
  - delete → guard `_knownIds.remove(id)` → remove from `_items`.
- State is kept in sync with server per event; debounced cache flush (`_flushCache`); `notifyListeners()` when changed.
- Because application is **immediate and in order**, no dedup false-positive beyond the 80-item replay window.
- **Concurrent refresh guard**: `BucketState` captures a version at snapshot start and drops the replace if realtime events landed in between, so a full-refetch snapshot (from `_refreshAll`, polling, resume) cannot overwrite an applied event (`bucket_state.dart`).

### game_questions

- insert → **immediate** `handleQuestionInsert` → `fetchNewQuestion(showLoading: false)` (fresh question). (`GameRealtimeHandler`)
- delete → **immediate** `handleQuestionDelete` → clears the question if it matches and scrubs history by `questionId`.
- update → 150 ms FIFO flush → `handleQuestionUpdate`: updates `status` only (the question text comes from the catalog); on `both_answered` clears the question + cache.

### game_answers

- insert → **150 ms trailing-edge debounce + FIFO flush** → `handleAnswerInsert`.
- update → **150 ms trailing-edge debounce + FIFO flush** → `handleAnswerUpdate` (re-fetches authoritative status).
- delete → **150 ms trailing-edge debounce + FIFO flush** → `handleAnswerDelete` (clears per-user answer flags + history options).
- The DB trigger `game_update_question_status` sets `game_questions.status = 'both_answered'` once both rows exist, emitting a `game_questions` UPDATE back on the channel. On the waiting device both events (answer INSERT + status UPDATE) routinely land within 150 ms; the FIFO flush applies both in delivery order, so the INSERT is never dropped.

### drive_items / drive_item_reactions

- **Flow**: `isRelevantDrive` → dedup → `DriveTombstoneBatch` 150 ms trailing-edge debounce. An `UPDATE` whose new record has a non-null `deleted_at` (soft delete) or a `DELETE` (permanent removal by the 90-day retention job) is buffered as a `DriveItemTombstone` keyed by item id; duplicates merge the available media metadata. A `drive_items` INSERT with a parseable id is buffered as a deduplicated insert id; an INSERT with a missing/unparseable id falls back to the refresh flag. Active UPDATEs and every `drive_item_reactions` event set the burst's refresh flag.
- At the trailing edge: `DriveState.applyTombstones` reconciles the deduplicated tombstones through the shared `DriveSyncCoordinator` path (remove from drive/favorites lists, load the persisted favorites cache if needed, rewind paging offsets, invalidate the original/thumbnail media cache). If the burst carried insert ids, the handler awaits `DriveState.waitForInFlightUploads()` and checks each id with `DriveState.containsItem(id)`: ids already loaded (the device's own upload, including an upload that inserted locally while waiting) need no sync, while any missing id (partner upload or failed local upload) requests a refresh. A sync runs only when required by a refresh flag or a missing insert id; it calls `DriveState.refreshFromRealtime()` once: invalidates the memoized probe and runs `DriveSyncCoordinator.syncIfChanged()` — no read is issued when the server reports no change, otherwise (or when the probe fails and the outcome is `undetermined`) the same incremental active/tombstone sync as the normal path runs (never the full first-page fetch), persists the cache and updates `chk_drive_items`. Tombstone-only and own-upload-only bursts perform **no** sync.
- **In-flight synchronization**: `DriveSyncCoordinator.applyTombstones` buffers ids while a sync is already running instead of dropping them; the coordinator drains them when that sync finishes (41.7). Sync requests (`sync()`/`syncIfChanged()`) are single-flight: a request arriving during an in-flight sync is never dropped and never runs concurrently — it queues at most one follow-up check after the active sync finishes (change-checked when any queued request came from `syncIfChanged()`). If the active run throws, a request queued during it is preserved and processed, the failure is rethrown after the drain, and consecutive failures are capped at `maxConsecutiveSyncFailures` (3) per drain cycle before clearing pending flags; a later event/manual request starts a fresh cycle. An in-flight batch flush is generation-guarded: after an identity change it applies nothing, skipping tombstones, the upload wait/insert check and the refresh.
- **Lifecycle**: the batch is dropped on `clear()`, `dispose()`, `suppress()` and every identity/partnership change; flushing clears the applied batch before awaiting reconciliation, so events arriving during the flush are collected for the next window.
- **Deletion**: both signal shapes are handled — the normal client delete is a soft-delete UPDATE that also arrives through the incremental tombstone read, while the retention job's physical DELETE is reconciled from the event payload alone (sparse PK-only payloads still carry the id; media keys fall back to the locally known item). Outside Realtime, `DriveState.syncDriveItems` → `DriveSyncCoordinator.sync` reconciles `v_drive_deleted_items` incrementally (storage doc; 41.7).

---

## Guarantees Assessment

### No duplicate processing — PARTIAL

- Dedup (80-entry LRU) absorbs replay-after-reconnect within the window; all resubscribes use a new channel name, so replays are expected and filtered.
- Most handlers are idempotent: full-refetch handlers (mood, drive, partnership, missyou-delete, game question insert), guarded handlers (`_knownIds` in bucket, per-row idempotent `addMissYou`), keyed replace/remove in game history.
- **Dedup-key correctness**: `game_answers` dedup keys composite on `game_id:user_id` so same-user multi-answer transactions cannot collide (`realtime_sync_session.dart` markSeen); `addMissYou` is idempotent per `missyou` row id via a bounded 200-key FIFO that backs the 80-event LRU (`homepage_state.dart:64-90`).
- **Residual dedup edge**: only the bounded windows themselves — a replay of >200 distinct miss-you rows or >80 intervening events beyond the window is re-processed; both are self-healing (`kMissYou` 60 s authoritative total / checkpoint refetch) and err in the *duplicate* direction, never *missed events*.
- `BaseState.notifyListeners()` coalesces same-frame rebuild storms (frame-by-frame), not event-level — this is UI coalescing, separate from event dedup.

### No missed events — PARTIAL

Events are dropped in normal operation in three ways:

1. **Debounce coalescing (trailing-edge)** — bursts collapse into one activation, but the buffered payload is flushed **entirely** (FIFO), so intermediate events are no longer lost:
   - Game answers: all events of a burst are buffered and applied in delivery order via `game_event_buffer.dart`. In the common two-player flow, the partner's `game_answers` INSERT and the `both_answered` `game_questions` UPDATE landing within 150 ms are both applied — history and question status stay in sync.
   - Mood: the distinct `changedUserId` union of the burst is refreshed; a mixed-user burst refreshes both sides (`mood_change_batch.dart`).
2. **Reaction scoping** — `drive_item_reactions` are processed whenever the *reacting user* is self or partner (independent of the in-memory drive list), then trigger a trailing-edge change-checked drive sync (`refreshFromRealtime()` → `syncIfChanged()`) that runs when the probe reports a change or fails to resolve (falling back to the incremental path) and loads the item and its reaction state once it completes. Residual cost: every reaction lands as a debounced probe + incremental drive sync rather than a surgical update.
3. **Replay/dedup boundary** — events older than the 80-entry window on a replay are re-processed (duplicate) or lost only in the sense described above.

**Backstops that recover dropped events** (eventual sync):
- Polling fallback `_refreshAll()` every 15 s while Realtime is degraded.
- `resume()` → clear suppression + `_refreshAll`.
- `refreshAfterSubscribe` full refresh after lifecycle resume / `refreshChannel` (resubscribe), except a resume inside an active external-activity scope (Drive picker/camera), which runs one targeted `syncIfChanged()` Drive sync instead. The pending refresh intent is retained across failed/timed-out/errored/queued reconnect attempts and consumed once on `subscribed`, so a first subscription failure does not skip the resume refresh.
- Cold-start `loadWithChangeDetection` per feature (checkpoint-based).

Because every handler converges to *server current state* on refetch, dropped intermediate events are eventually reflected — hence **eventual synchronization is achieved** even though per-event delivery is not lossless.

### Eventual synchronization — YES

Convergence is guaranteed (given connectivity) by the combination of: 15 s polling fallback, `refreshChannel()` → resubscribe + `_refreshAll`, subscribe-success refreshes, and checkpoint-gated cold-start refetches. The worst-case staleness bound is ~15 s when Realtime is down, ~0 s when healthy (game-answer bursts are fully lossless).

### Correct account isolation — YES

Enforced server-side by RLS on the WebSocket (a JWT only receives rows its policies allow: self/own-partnership rows on every subscribed table) and re-verified client-side by `isRelevant*`. Account-level data is destroyed on logout (`clearAll()` removes all caches), and partnership-level cached state is namespaced per-partnership (storage doc) — see below.

### Correct partnership isolation — YES

`configure()` binds the channel keys and filters to the active partnership; `isPartnershipRecord` gates bucket/missyou/questions/drive; RLS gates server-side; re-partnering replaces the channel via `configure`. The Realtime layer converges to server state regardless of cache, and the caching layer does not leak across partnerships: feature caches + checkpoints are namespaced per-partnership and purged on partnership transition (storage doc), so a stale cold-start cannot suppress the refetch that would show previous-partner data.

---

## Timestamp Checkpoint Races

The Realtime layer interacts with the partnership-scoped checkpoint keys (`chk_moods`, `chk_game_answers`, `chk_game_questions`, `chk_bucket_items`, `chk_drive_items`, `chk_miss_you`). Relevant races:

### R-1: Checkpoint write-back vs. concurrent Realtime refresh (LOW)

Every refresh writes a checkpoint computed from *its own* SELECT snapshot (`fetchTimeline` → `_updateMoodsCheckpoint`, `DriveSyncCoordinator.sync`/`syncIfChanged` → `DriveSyncCache.saveDriveCheckpointFromProbe`, etc.). A fast refresh completing **after** a slower one that observed newer data would regress the checkpoint. `CheckpointMixin.saveMaxTimestampCheckpoint(…, writerToken:, currentToken:)` skips the write when the writer's token was superseded, so an older-observed snapshot cannot land after a newer one. Because `checkpoint == null → hasChanges → true` and `serverDate.isAfter(checkpoint)` triggers refetch, any residual corner only causes a **redundant refetch**, never data loss. Net: self-healing; wasted round-trips prevented at the write.

### R-2: Checkpoint covering undelivered events (LOW)

A full refresh whose checkpoint `max(timestamp)` is *ahead* of the events the channel has delivered suppresses cold-start refetches for those rows. Since Realtime delivers the events independently, the UI still receives them in-session; only a *restart before delivery* would rely on the (too-far-ahead) checkpoint — mitigated by the fact that Realtime re-delivers recent commits after resubscribe (post-resume full refresh).

### R-3: Mood "optimistic" EMPTY checkpoint (`mood_state.dart:58-68`)

`_hasMoodChanges` writes `kCheckpointEmpty` when changes exist, *before* the fetch. `hasChanges` then returns `true` on the next cycle until a real fetch writes a real timestamp — i.e. it **forces** retries after failed fetches (good) but also forces one redundant cycle after every successful one (harmless).

### R-5: `chk_drive_items` and deletions

`fetchDriveItemsIncremental` returns only active rows, so a deletion never appears in the active incremental read. Tombstones are recovered separately: 41.7 reads `v_drive_deleted_items` with the same checkpoint and 30-item pages and reconciles them before applying the active page, while 41.8 batches realtime soft-delete UPDATEs and permanent DELETEs through the same `DriveState.applyTombstones` path. Polling `_refreshAll` remains the final backstop. The checkpoint advances only after both reads and reconciliation succeed.

---

## Event Ordering

- Supabase delivers events per channel in commit order. The client does not re-sort.
- **Order-insensitive consumers** (full-refetch handlers): mood, drive, partnership, missyou-delete — safe under reordering/replay.
- **Order-sensitive consumers**:
  - `bucket applyRealtimeEvent` — applied immediately in delivery order; correct while the channel is healthy. A concurrent full-refresh snapshot cannot overwrite applied events: `BucketState` captures a version at snapshot start and drops the replace if realtime events landed in between.
  - `game` granular handlers — buffered FIFO (`game_event_buffer.dart`) and drained in delivery order, so bursts are applied without reordering or loss. The immediate question insert/delete paths bypass the buffer and preserve order.
- **Reconnect replay ordering**: Supabase replays recent commits after resubscribe; the dedup + post-resume `_refreshAll` normalize any out-of-order application.

---

## Current behavior caveats

- Dedup is bounded to the 80-event LRU (plus the 200-key miss-you FIFO); a replay beyond the window is re-processed and self-heals on the next authoritative refetch.
- Bucket has a snapshot-version gate against concurrent full refreshes; other full-refetch handlers (mood, drive, partnership, miss-you delete) are idempotent by re-reading server state. In-memory collection replaces on those states have no request-id ordering guard.
- `addMissYou()` can still race an in-flight `fetchTotalMissYou()`; a stale snapshot is detected and re-fetched, and the 60 s `kMissYou` cadence backstops it.

---

## Implementation Status

| Component | Status |
|---|---|
| Single channel with mode-selected bindings (all events) | IMPLEMENTED (`unauthenticated`: no channel, `unpaired`: `partnerships` only, `paired`: 9 tables) |
| Idempotent `configure()` (identical ids: no counter reset, session mutation, reconnect or unsubscribe) | IMPLEMENTED (`realtime_sync_scope.dart` schedules only on identity change; `realtime_sync_service.dart` returns early) |
| Subscription stays bound during a pending cancellation | IMPLEMENTED (`resolveRealtimeIdentity` falls back to `PartnerState.cancellation` ids, so the decline/accept event is still delivered) |
| Client-side user/partner/partnership relevance filtering | IMPLEMENTED (`realtime_sync_session.dart`) |
| 80-event dedup LRU | IMPLEMENTED (`realtime_sync_session.dart`) |
| Per-table debounce (120/150 ms) + lifecycle debounce (300 ms) | IMPLEMENTED (handlers + `realtime_connection.dart`) |
| Generation counter stale-channel guard | IMPLEMENTED |
| Exponential backoff with jitter, code-1002 penalty, max 20 attempts | IMPLEMENTED |
| Polling fallback at 15 s after 3 consecutive failures | IMPLEMENTED |
| Resume → resubscribe + full `_refreshAll` | IMPLEMENTED (only after `paused`/`hidden`/`detached`; `inactive → resumed` keeps the channel and skips the refresh; a resume inside an external-activity scope reconnects and runs one targeted Drive `syncIfChanged()` without `_refreshAll`; pending refresh/Drive intent survives failed or queued retries and is consumed once on `subscribed`) |
| Refresh intent preserved across reconnect retries (47.8) | IMPLEMENTED (`RealtimeSyncConnection` stores `_pendingRefreshAfterSubscribe` and `_driveSyncOnNextSubscribe` for the whole reconnect/backoff chain, retains them across failed/timed-out/errored/queued attempts without overwriting, consumes them once on `subscribed`, and clears them on consumption, sign-out, `configure()` identity change and dispose) |
| Drive picker/camera resume skips the global refresh (47.3) | IMPLEMENTED (`RealtimeSyncService.beginExternalActivity`/`endExternalActivity`, `RealtimeSyncConnection` in-scope suspension tracking, `DriveScreen._pickFile` scope, `_syncDrive()` → `DriveState.refreshFromRealtime()`) |
| Pause/detach/hidden → unsubscribe | IMPLEMENTED |
| JWT refresh handed to Supabase (no client `setAuth`, no reconnect) | IMPLEMENTED |
| Wipe suppression (`suppress`/`resume`/`refreshChannel`) | IMPLEMENTED |
| Bucket granular in-order application | IMPLEMENTED |
| Bucket version gate vs concurrent refresh | IMPLEMENTED (`bucket_state.dart`) |
| Game question insert/delete bypassing debounce | IMPLEMENTED |
| Game answer debounce lossless in bursts (FIFO buffer) | IMPLEMENTED |
| Mood debounce distinct-user burst handling | IMPLEMENTED |
| Lazy feature-state and handler resolution | IMPLEMENTED (`RealtimeSyncService.lazy` resolves states/handlers on demand; `RealtimeSyncScope` reads only auth/partner at startup) |
| Service split into facade + connection + session + handlers | IMPLEMENTED |
| Unified `RealtimeHandler` template (shared suppress/relevance/dedup preamble) | IMPLEMENTED |
| `RefetchRealtimeHandler` unifies partnership/user_profiles full-refetch strategy | IMPLEMENTED |
| Drive soft-delete/permanent-delete realtime batches reconcile without a full refresh (41.8) | IMPLEMENTED (`drive_realtime_handler.dart`, `drive_tombstone_batch.dart`, `DriveState.applyTombstones`) |
| Drive own-upload realtime INSERT avoids a refetch (47.1) | IMPLEMENTED (`DriveTombstoneBatch` insert ids, `DriveState.waitForInFlightUploads()`/`containsItem(id)`, `drive_realtime_handler.dart`) |
| Realtime auto-recovery while polling fallback active | IMPLEMENTED (~60 s flat retry with jitter past attempt 20, `realtime_connection.dart`) |
| Idempotent miss-you per row id | IMPLEMENTED (bounded 200-key FIFO, `homepage_state.dart`) |
| `game_answers` composite dedup key | IMPLEMENTED (`game_id:user_id`, `realtime_sync_session.dart`) |
| Drive-reaction relevance on reacting user, not in-memory list | IMPLEMENTED (`realtime_sync_session.dart`) |
| Checkpoint write-order guard | IMPLEMENTED (`CheckpointMixin` writer token, `game_checkpoint_writer.dart`, `mood_state.dart`) |
| Partnership DELETE relevance (PK-only payloads) | IMPLEMENTED (`realtime_sync_session.dart` delete branch) |
| Partnership cancellation refresh + reverse teleport | IMPLEMENTED (`partner_state.dart`, `main_shell.dart`, `ErrorHandler.navigatorKey`) |
| Online partner acceptance forward navigation | IMPLEMENTED (`post_auth_navigation_coordinator.dart` root listener resolves the accepted transition through `AuthNavigationUtils` once; guarded against duplicate pushes) |

---

## Tests

| Test file | Realtime coverage |
|---|---|
| `Flutter/test/realtime_sync_service_test.dart` | Service-level pipeline against a mocked `SupabaseClient`/`RealtimeChannel`: the three modes (no channel, `partnerships` only, nine tables) and their bindings, a redundant `configure()` with identical ids keeps the retry budget/channel/timers (a third failure still activates polling), `configure()` transitions both ways with partner-profile clear/load, lazy resolution resolves feature states only for their own events, a mode change during an in-flight subscribe (one channel, latest mode wins) and a debounced refresh dropped when the mode changes, lifecycle pause/resume (reconnect keeps the paired bindings and refreshes), an `inactive -> resumed` picker round trip (channel kept, no refresh), a `hidden -> resumed` round trip (one reconnect, one refresh), the 47.3 external-activity scope cases (a Drive picker `paused -> resumed` reconnects without `_refreshAll` and syncs only Drive once, a picker round trip without suspension syncs nothing extra, the scope does not suppress a later normal resume refresh, and an identity change clears a pending scope), the 47.8 refresh-intent retry cases (a normal lifecycle resume whose first subscribe reports `closed` retries and runs `_refreshAll` exactly once on the second `subscribed`, a Drive picker resume retry preserves the targeted Drive-only sync and never runs `_refreshAll`, a pending resume refresh is cleared by an identity change and never replays, and a pending resume refresh is discarded on dispose), sign-out teardown, sender/recipient invitation refreshes for send/accept/withdraw plus burst coalescing, the stale-overlap `fetchInvitations()` guard, a `moods` insert flowing channel → real `MoodRealtimeHandler` → real `MoodState` → repository (one partner refresh, own mood untouched), a burst of partner mood inserts coalescing into exactly one refetch, a `game_questions` insert reaching the game state with no debounce, a replayed `missyou` insert reaching the counter once, a foreign-partnership `bucket_items` row never reaching the state, a PK-only `partnerships` DELETE triggering exactly one `PartnerState.refreshFromRealtime`, `partnerships` metadata and anniversary UPDATEs each triggering exactly one `PartnerState.refreshFromRealtime`, `AuthState.refreshPartnershipFromRealtime` and `ProfileState.refreshFromRealtime` (anniversary + shared emoji), a token refresh ignored without resubscribing or calling `setAuth`, and `dispose()` removing the channel. The reconnect-backoff group asserts that a channel error schedules a reconnect that resubscribes, that a recovery before the timer fires cancels the pending reconnect (no extra channel or teardown), and that a genuine failure after a recovery reconnects again. The 28.6 group resolves the identity from `PartnerState.cancellation` while the pair is hidden, asserts a pending cancellation keeps the paired channel (no teardown) and that the decline UPDATE refreshes auth/partner/profile, and that an accepted DELETEs the row before the identity drops to `unpaired`. The 41.8/47.1 group drives `drive_items` through the whole pipeline: a tombstone-only burst reaches `DriveState.applyTombstones` with both ids and never refreshes, a mixed tombstone+partner insert burst applies, waits for in-flight uploads and refreshes once, an own-upload insert whose id is already local performs no refresh, and `suppress()`/`configure()` drop a pending batch. |
| `Flutter/test/partner_state_test.dart` | Partner/cancellation state: paired, cancelled-by-me, cancelled-by-partner, a declined cancellation restoring the accepted pair (cache written), deleted-row cleanup, lost accept response (`ended`) vs expired accept (`-014`), the reverse teleport from a pushed route when a known cancellation resolves to no partner, and no teleport while the request is still pending. The pending lifecycle cases (clear, realtime refresh, lost session) now synchronize on an explicit `started` Completer instead of spinning the event queue. |
| `Flutter/test/bucket_realtime_handler_test.dart` | `BucketRealtimeHandler`: insert/update/delete are forwarded immediately (no debounce) with the correct record (update reads `newRecord`, delete reads `oldRecord`), foreign-partnership rows are dropped, sparse PK-only deletes are still applied, replays are dropped before the state is touched. The second group drives a real `BucketState`: insert lands without any full refetch, update toggles in place without duplicating, delete removes the row, an update for an unknown row is ignored. |
| `Flutter/test/miss_you_realtime_handler_test.dart` | `MissYouRealtimeHandler`: insert increments with the decoded row id (and with a null id when the key is absent), delete refetches instead of incrementing, update does neither, foreign-partnership rows are dropped, sparse PK-only deletes are still refetched, replays are dropped. The second group drives a real `HomepageState`: the optimistic counter is persisted without a refetch, a replay does not double count, and a delete replaces the counter with the server total. |
| `Flutter/test/game_realtime_handler_test.dart` | `GameRealtimeHandler`: question insert/delete stay immediate, every other event is buffered and flushed FIFO, `clear()` cancels a pending flush, answer insert/update/delete routing by record. |
| `Flutter/test/mood_realtime_handler_test.dart` | `MoodRealtimeHandler` through its registered `handle()` entry point: distinct-user coalescing, relevant user_id forwarding, and null/foreign user_id rejection by the relevance filter. |
| `Flutter/test/mood_change_batch_test.dart` | `MoodChangeBatch` trailing-edge debounce (120 ms) and drain semantics. |
| `Flutter/test/base_handler_realtime_test.dart` | `RealtimeHandler` preamble: suppression, relevance gate, dedup LRU. |
| `Flutter/test/mark_seen_realtime_test.dart` | Dedup key construction, including the `game_answers` `game_id:user_id` composite. |
| `Flutter/test/debounce_refetch_test.dart` | `RefetchRealtimeHandler`: trailing-edge full refetch, follow-up when one is in flight, `clear()` cancelling it. |
| `Flutter/test/drive_realtime_handler_test.dart` | `DriveRealtimeHandler` burst classification: duplicate/multi soft-delete UPDATEs dedupe into one `applyTombstones` call with no full refresh, permanent DELETEs keep their media metadata, sparse PK-only DELETEs keep the id and defer media keys to the state, partner inserts/active updates/reactions collapse into exactly one refresh, own upload INSERTs (numeric or parseable string id) already local perform no refresh, an INSERT arriving before upload completion waits via `waitForInFlightUploads` then recognizes the local item, a still-missing id after waiting triggers one refresh, duplicate local+remote insert ids produce one refresh, missing-id inserts fall back to refresh, mixed bursts with local inserts apply tombstones without refreshing while partner inserts apply and refresh once, the 150 ms window separates bursts, a tombstone arriving during an in-flight reconciliation is not lost, identity changes discard pending/stale batches, `clear()`/`dispose()` drop pending tombstone+insert batches, and foreign-partnership rows never reach it. A direct `DriveTombstoneBatch` group proves a failed flush re-buffers tombstones, deduplicated insert ids and the refresh flag. |
| `Flutter/test/game_event_buffer_test.dart` | The FIFO buffer in isolation. |
| `Flutter/test/game_burst_flow_test.dart` | both-answered burst semantics at state level. |
| `Flutter/test/bucket_realtime_race_test.dart` | The version gate against a concurrent full refresh. |
| `Flutter/test/missyou_idempotent_test.dart` | Per-row-key counting, bounded FIFO, `clear()` reset, stale-snapshot guard. |

**Still not covered**: the real WebSocket transport (the backoff ladder is exercised through mocked channel status callbacks, not a live socket) and the polling-fallback 15 s timer. These need a live client or fake-async around the binding, and are not part of the current test budget.

---

## Notes

- **Single channel caps 9 tables**: all bindings share one WebSocket channel. A failure of one table's filter (e.g. malformed payload) is isolated per-callback, but a channel-level failure drops all nine simultaneously (designed). Binding order is preserved: the facade builds the `RealtimeTableBinding` list in table order and the connection iterates it when building the channel.
- **Mutations are fire-and-forget from the UI**: `submitAnswer`, `addBucketItem`, `toggleDone`, `uploadDriveItemToR2`, `deleteItem`, `addReaction` are not awaited by the screen; state reconciliation relies on Realtime echoes + periodic refetches. Bucket's done toggle and drive's delete/favorite mutate optimistically and roll back when the write fails (`bucket_state.dart:157-188`, `drive_mutation_coordinator.dart`); mood implements an in-memory-only optimistic update with full rollback (`mood_state.dart:233-282`).
- **Realtime echo self-loop is handled**: the app receives its **own** mutations back on the channel. Bucket uses `_knownIds`; game uses `isOwnInsert`; mood uses the `changedUserId == self` no-op; drive deduplicates tombstone ids before reconciliation (or refreshes for active items); missyou uses an idempotent increment. No duplicates arise from the self-echo path.
- **`notifyListeners()` is frame-coalesced** (`base_state.dart:20-29`): bursts of state writes during realtime refreshes produce a single rebuild per frame — this is UI coalescing, not event coalescing. The state schedules the frame that delivers the notification, so a realtime write that lands while the screen is idle is still drawn.
- **Realtime is the fast path, not the source of truth**: every consumer eventually re-fetches from the server (refresh handlers, polling, checkpoint-gated init). The system is eventually consistent by construction; per-event losslessness is not guaranteed in general, but game-answer bursts are lossless via the FIFO buffer, mood bursts refresh every distinct changed user, bucket events apply in-order without snapshot clobbering, and checkpoint writes do not regress under concurrent refreshes.