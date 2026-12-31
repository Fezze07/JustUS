# Couple Game Subsystem - JustUS

## Overview

This document describes the **Couple Game subsystem** in the JustUS application. Question text is served from a static Supabase catalog (`game_question_bank`) — there is **no AI generation, no backend route and no external provider**. The subsystem selects a question for the couple, tracks each partner's vote (Option A vs Option B, where the options are the two partners), computes agreement, synchronizes partner answers in realtime, and keeps a local history.

The game engages linked couples with relationship quiz questions ("Who is more likely to…"). Each question is an instance row in `game_questions` referencing a catalog entry by stable `question_code`; each vote is a row in `game_answers`.

---

## Architecture & Component Mapping

```
┌─────────────────────────────────────────────────────────────┐
│                      FLUTTER FRONTEND                        │
│  GameScreen • GameState • GameRepository                     │
│  GameQuestionBankRepository • GameModels                     │
│  RealtimeSyncService (GameRealtimeHandler + GameEventBuffer) │
└───────────────┬──────────────────────────────▲──────────────┘
                │ Supabase SDK (PostgREST)      │ Supabase Realtime
                │ RLS-scoped reads + RPC writes │ (game_questions, game_answers)
                ▼                               │
┌───────────────────────────────────────────────┴─────────────┐
│                    SUPABASE (PostgreSQL)                     │
│  game_question_bank  (static catalog, SELECT-only)           │
│  game_questions      (per-couple question instance)          │
│  game_answers        (per-user vote)                         │
│  trigger: game_update_question_status → 'both_answered'      │
└──────────────────────────────────────────────────────────────┘
```

### Component Roles

1. **Flutter Frontend**:
   - [game_screen.dart](file:///f:/JustUS/Flutter/lib/features/games/screens/game_screen.dart): Game tab UI. Composes the header bell, current-question card, status avatars and history section. Renders the current-question card (`GameNewQuestionResponse`), the Option A / Option B voting buttons, the "you vs partner" answer status avatars, and the history entries (`GameHistoryItem`) via `GameHistoryCard`: the first page (five games), then a `mood_showMore` button ("Show more") fetches and appends the next page from the server. Empty states: `game_noQuestionAvailable` when the catalog is empty for the couple's locale chain, `game_allQuestionsCompleted` when every catalog code was already played (no "new question" action), `game_allCaughtUp` otherwise. Header bell: sends an `answerReminder` push while the user is waiting for the partner and no server cooldown is active, disabled the rest of the time.
   - [game_daily_card.dart](file:///f:/JustUS/Flutter/lib/features/games/widgets/game_daily_card.dart): `GameDailyCard` renders the loading, active-question or empty-state card and delegates each answer option to `GameOptionButton`.
   - [game_status_section.dart](file:///f:/JustUS/Flutter/lib/features/games/widgets/game_status_section.dart): `GameStatusSection` renders the user and partner avatar columns with their answered/pending indicators.
   - [game_notification_button.dart](file:///f:/JustUS/Flutter/lib/features/games/widgets/game_notification_button.dart): `GameNotificationButton` renders the header bell, its enabled state, cooldown countdown badge and reminder action.
   - [game_state.dart](file:///f:/JustUS/Flutter/lib/features/games/game_state.dart): `GameState extends BaseState with WidgetsBindingObserver`. Public UI-facing facade: owns `_currentQuestion`, `_noQuestionAvailable`, `_allQuestionsCompleted`, `_isFetchingQuestion` and the realtime handlers, and delegates history, reminder cooldown, checkpoints, cache loading, availability and locale-refresh state to the collaborators below. `loadMoreHistory()` fetches the next page; the offset is the number of games already loaded, so local inserts/deletes cannot make the next page skip a game. Defers the read-only active-question + history refresh until the next Games tab activation after a language change, so language changes never trigger background network calls; never inserts a question on a locale switch. Owns the reminder gate (`canRemindPartner`) and exposes the server-provided cooldown expiration (`reminderAvailableAt`) and 1-second countdown (`reminderRemaining`, cancelled on expiry/clear/dispose), recomputed from the absolute expiration using an injectable `now` clock defaulting to `DateTime.now` (so tests can drive it deterministically); the cooldown is synchronized from `GET /notify/reminder-cooldown` at `init()` and on a genuine foreground resume (lifecycle observer), never during an ordinary Realtime refresh.
   - [game_history_controller.dart](file:///f:/JustUS/Flutter/lib/features/games/game_history_controller.dart): `GameHistoryController` owns the history list, offset, has-more/loading-more flags and `RequestGuard`, merges answer inserts/updates/deletes into the history, persists through `StorageService`, and runs the answers checkpoint callback after a full refresh.
   - [game_reminder_cooldown.dart](file:///f:/JustUS/Flutter/lib/features/games/game_reminder_cooldown.dart): `GameReminderCooldown` owns the server-provided cooldown expiration, per-user cached value, serialized `GET /notify/reminder-cooldown` sync, foreground-resume lifecycle hook, countdown timer and reminder send (202/429 cooldown application). Cache and expiration are scoped to the authenticated user.
   - [game_checkpoint_writer.dart](file:///f:/JustUS/Flutter/lib/features/games/game_checkpoint_writer.dart): `GameCheckpointWriter with CheckpointMixin` writes the max-timestamp `kGameQuestions` and `kGameAnswers` checkpoints using the write-order token.
   - [game_cache_loader.dart](file:///f:/JustUS/Flutter/lib/features/games/game_cache_loader.dart): `GameCacheLoader` loads the cached active question while re-resolving option labels for the current locale and evaluates the game-activity change gate (`hasNewGameActivity`).
   - [game_availability_checker.dart](file:///f:/JustUS/Flutter/lib/features/games/game_availability_checker.dart): `GameAvailabilityChecker` runs the read-only availability probe with a `RequestGuard` and returns the availability outcome.
   - [game_locale_refresh.dart](file:///f:/JustUS/Flutter/lib/features/games/game_locale_refresh.dart): `GameLocaleRefresh` listens to `LanguageProvider` and marks a pending locale refresh without network calls; `GameState.init()` consumes it once.
   - [game_repository.dart](file:///f:/JustUS/Flutter/lib/features/games/game_repository.dart): `GameRepository extends BaseRepository`. Game data access goes through Supabase (no backend route): `fetchActiveQuestion` (read-only), `fetchNewGameQuestion` (create-from-catalog-if-missing), `submitAnswer`, `fetchAnswerStatus`, `hasNewGameActivity` (checkpoint gate), `fetchGameHistory` (paged by game, newest first: `game_questions` page of `historyPageSize` = 5 with embedded `game_answers`, `.range(offset, offset + limit - 1)`). `sendAnswerReminder` is the exception: it posts to the backend `/notify/partner` endpoint. `fetchReminderCooldown` reads the backend's authoritative reminder expiration through `GET /notify/reminder-cooldown`.
   - [game_question_bank_repository.dart](file:///f:/JustUS/Flutter/lib/features/games/game_question_bank_repository.dart): `GameQuestionBankRepository` — catalog access: `fetchQuestionText`, `fetchTextsForCodes`, `pickQuestionForGame` (one-row `game_pick_question` RPC) and `checkAvailability` (same RPC, then a catalog count to tell "all played" from "empty"), all with locale fallback.
   - [game_models.dart](file:///f:/JustUS/Flutter/lib/features/games/game_models.dart): `GameQuestionBankItem` (catalog row), `GameNewQuestionResponse` (active question), `GameHistoryItem` (history row, with `isMatched`/`isDisagreed`), plus the shared helpers `resolvePlayerName` and `optionLabelFor`.
   - Realtime: [game_realtime_handler.dart](file:///f:/JustUS/Flutter/lib/core/realtime/handlers/game_realtime_handler.dart) routes `game_questions`/`game_answers` events into `GameState`; `game_questions` **insert/delete** dispatch immediately, every other game event is buffered FIFO in `game_event_buffer.dart` and flushed in delivery order.

2. **Database Layer (Supabase / PostgreSQL)**: see the schema section below. Game data has no Node.js/Express involvement; the only backend call is the reminder push through the shared `/notify/partner` endpoint.

---

## Database Schema

### `game_question_bank` (catalog)

- **SQL Source:** [game_question_bank.sql](file:///f:/JustUS/supabase/schemas/public/tables/game_question_bank.sql)
- **Columns:** `question_code` (`text`, NOT NULL), `locale` (`text`, NOT NULL), `text` (`text`, NOT NULL), `created_at` / `updated_at` (`timestamptz`, DEFAULT `now()`).
- **Primary Key:** `(question_code, locale)` — the same question code may have one row per locale, so new translations are added without touching Flutter.
- **RLS:** `game_question_bank_read_all` — `FOR SELECT TO PUBLIC USING (true)`. The catalog is world-readable; no client role can write it (the broad table GRANT is not exercised because no INSERT/UPDATE policy exists).
- **Trigger:** `set_public_game_question_bank_updated_at` (BEFORE UPDATE → `util_set_updated_at()`).
- **Seed:** the repository contains **no seed** for this table (only the SQL tests insert rows), so a fresh database starts with an empty catalog and the app shows the "no question available" state until rows are loaded.

### `game_questions` (per-couple instance)

- **SQL Source:** [game_questions.sql](file:///f:/JustUS/supabase/schemas/public/tables/game_questions.sql)
- **Columns:** `id` (`integer`, PK, DEFAULT `nextval('game_questions_id_seq')`), `created_at` (`timestamptz`), `partnership_id` (`integer`, FK → `partnerships.id` ON DELETE CASCADE), `question_code` (`text`), `status` (`text`, DEFAULT `'pending'`), `user_id_a` / `user_id_b` (`integer`, FK → `users.id` ON DELETE CASCADE).
- **Indexes:** `idx_game_questions_partnership_id`, `idx_game_questions_user_id_a`, `idx_game_questions_user_id_b`, `idx_game_questions_question_code`.
- **RLS:** `game_questions_related_select` (`FOR SELECT TO authenticated`, `USING partnership_is_member(partnership_id)`). Direct client writes are denied: `authenticated` holds `SELECT` only and `PUBLIC`/`anon` hold nothing; rows are created by the `SECURITY DEFINER` `game_get_or_create_question()` and transitioned by `game_update_question_status()`.
- There is **no `text`/`question` column** and **no `active` flag**: text lives in the catalog and the active question is the couple's newest row whose `status != 'both_answered'`.

### `game_answers` (votes)

- **SQL Source:** [game_answers.sql](file:///f:/JustUS/supabase/schemas/public/tables/game_answers.sql)
- **Columns:** `game_id` (`integer`, FK → `game_questions.id` ON DELETE CASCADE), `user_id` (`integer`, FK → `users.id` ON DELETE CASCADE), `selected_option` (`integer`), `created_at` / `updated_at` (`timestamptz`).
- **Primary Key:** `(game_id, user_id)` — one vote per user per question; re-voting is an upsert. Index `idx_game_answers_user_id`.
- **Triggers:**
  - `set_public_game_answers_updated_at` (BEFORE UPDATE) — bumps `updated_at` on every vote change (the checkpoint compares on this field).
  - `tr_game_answers_update_question_status` (AFTER INSERT OR UPDATE) → `game_update_question_status()`: flips the parent `game_questions.status` to `'both_answered'` once `COUNT(game_answers WHERE game_id = NEW.game_id) >= 2`.
- **RLS:** `game_answers_delete_own`, `game_answers_manage_own` (INSERT: self + parent game in an accepted partnership), `game_answers_related_select` (SELECT through the parent game in an accepted partnership), `game_answers_update_own`.

---

## End-to-End Execution Trace

```
1. Cold start / tab activation (GameScreen.loadData → GameState.init)
   │
   └── loadWithChangeDetection:
         ├── _loadFromCache: restore _currentQuestion (GameNewQuestionResponse) via
         │     GameCacheLoader (re-resolving option labels for the current locale) and
         │     _history via GameHistoryController.restoreCached.
         ├── GameCacheLoader.hasChanges → GameRepository.hasNewGameActivity(uid, partnerId, partnershipId):
         │     ├── game_answers.updated_at (user_id IN [uid, partnerId]) via CacheService.kGameAnswers
         │     └── else game_questions.created_at (partnership_id) via CacheService.kGameQuestions
         └── _fetchAllInBackground (unawaited): Future.wait([fetchHistory, _fetchActiveQuestion])
               └── if no active question remains → _checkQuestionAvailability()
                     (distinguishes unused / all-played / empty catalog)

2. Read the active question (read-only, never inserts)
   │
   └── GameRepository.fetchActiveQuestion → _fetchActiveQuestionFor(ctx):
         ├── getActivePartnership() → partnershipId + partnerId (throws if none)
         ├── SELECT game_questions WHERE partnership_id = ? AND status != 'both_answered'
         │     ORDER BY created_at DESC LIMIT 1
         ├── if none → return null (GameState sets _noQuestionAvailable, then
         │     refines it via _checkQuestionAvailability)
         ├── SELECT game_answers.user_id WHERE game_id = ? → hasAnswered / partnerAnswered
         ├── resolve text via GameQuestionBankRepository.fetchQuestionText(question_code, locale)
         │     (walks LanguageHelper.localeChain: requested locale → app fallback)
         └── build GameNewQuestionResponse with optionA/optionB = partner display names

2b. Refine the empty state (read-only)
   │
   └── GameState._checkQuestionAvailability → GameAvailabilityChecker.check →
         GameRepository.checkQuestionAvailability → GameQuestionBankRepository.checkAvailability:
           ├── game_pick_question(partnership_id, locale chain) returns a row → available
           ├── no row, catalog count > 0 → allCompleted (every code was played)
           └── no row, catalog count = 0 → emptyCatalogue
         A failed request keeps the current empty state (never assumes exhausted).

3. Create a question if the couple has none (user taps "find another one")
   │
   └── GameState.fetchNewQuestion → GameRepository.fetchNewGameQuestion:
         ├── if an active question already exists → return it (no insert, no notification)
         ├── RPC game_pick_question(partnership_id, locale chain):
         │     one unused row, preferring the first locale with an unused code;
         │     codes already played by the couple are excluded in every locale
         ├── if no unused question remains (or no catalogue row) → Success(null)
         │     → GameState sets noQuestionAvailable, clears any cached question and
         │       re-checks availability (all-completed vs empty catalog)
         ├── random swap: userIdA / userIdB = (child, partner) or (partner, child)
         ├── INSERT game_questions (partnership_id, question_code, status: 'pending',
         │     user_id_a, user_id_b) → RETURN id, status, users
         └── notifyPartnerOnce('newQuestion') (fire-and-forget)

4. Voting
   │
   └── GameState.submitAnswer('A' | 'B') → maps the code to userIdA / userIdB
         → GameRepository.submitAnswer(questionId, selectedOption):
               UPSERT game_answers { game_id, user_id, selected_option }
                 ON CONFLICT (game_id, user_id)
               unawaited(notifyPartnerOnce('answerSubmitted', {partnerName}))
         → GameState optimistically sets hasAnswered, updates _history and its checkpoint,
           and clears the active question once the partner had already answered.

5. Realtime synchronization
   │
   └── GameRealtimeHandler (subscription scoped to the active partnership):
         ├── game_questions INSERT → handleQuestionInsert → fetchNewQuestion(showLoading: false)
         ├── game_questions DELETE → handleQuestionDelete → clear question + scrub history
         ├── game_questions UPDATE → handleQuestionUpdate → update status only;
         │     on 'both_answered' clear the question + cache
         └── game_answers INSERT/UPDATE/DELETE → buffered FIFO → handleAnswerInsert /
               handleAnswerUpdate (re-fetch authoritative status) / handleAnswerDelete

6. Completion & match evaluation
   │
   └── When both partners have answered, the DB trigger sets status = 'both_answered'
         and emits a game_questions UPDATE (clears the waiting device's active question).
         GameHistoryItem.isMatched  → userOption == partnerOption
         GameHistoryItem.isDisagreed → userOption != partnerOption
```

---

## Question Selection, Locale Fallback & Catalog

### Selection rule (`pickQuestionForGame`)

- Calls `game_pick_question(p_partnership_id, p_locales)` once. The SQL function returns **one** random catalog row, so the catalogue size never enters the response and cannot be truncated by the PostgREST 1,000-row cap.
- Walks the locale chain in order (e.g. `en → it`). Every `question_code` the couple already has a `game_questions` row for is excluded, regardless of locale, so a code is never assigned twice. Among the remaining unused rows, the requested locale wins; a locale with no rows (or only played codes) is skipped and the next locale is tried. When no unused code remains in any chained locale, the function returns `null` and no game is created.
- The RPC is `SECURITY INVOKER` and requires an accepted partnership membership; a non-member or an empty chain returns `null`, which the repository maps to `Success(null)`.
- A code with no translation in any chained locale stays empty in history.

### Text resolution

- `fetchQuestionText(questionCode, locale)` — one `(question_code, locale)` lookup per chained locale until a non-empty text is found.
- `fetchTextsForCodes(codes, locale)` — history path: one `IN (...)` query per chained locale, resolving as many codes as possible per pass and stopping when all are resolved (avoids per-code round trips).

### Language change at runtime

`GameLocaleRefresh` (used by `GameState`) registers the `LanguageProvider` listener. On a real language change it only marks a pending refresh and issues no network calls; the next Games tab activation (`GameState.init()`) consumes the flag and runs the **read-only** `fetchActiveQuestion` and `fetchHistory` once in the current locale, coalescing multiple language switches into one refresh. No question is inserted or partner notified on a locale switch. `setLanguageCode` clears the game question/history cache and the `kGameAnswers` checkpoint so the next `init()` fetches fresh localized data.

---

## Game Mechanics: A/B Options, Voting & Realtime Sync

### 1. A/B option mapping

- Options do **not** represent arbitrary answers; each represents one partner.
- `fetchNewGameQuestion` delegates to `game_get_or_create_question`, which assigns `userIdA`/`userIdB` to the two partners in a **random** order (`random() < 0.5`), so neither partner is always Option A.
- Labels come from `resolvePlayerName` (self → own name / `common_youTitle`; partner → partner display name / `common_partner`) wrapped by `optionLabelFor` (falls back to `game_optionA`/`game_optionB` when a user id is null).

### 2. Voting

- `GameState.submitAnswer` maps `'A'`/`'B'` to the corresponding user id and calls `GameRepository.submitAnswer`.
- The repository upserts `game_answers` with conflict target `(game_id, user_id)` and fires `notifyPartnerOnce('answerSubmitted', {partnerName})`.
- `game_answers_update_own` / `game_answers_manage_own` RLS restrict each member to their own row, validated against the parent game's accepted partnership.

### 3. Realtime synchronization

- The subscription is configured per active partnership (both `game_questions` and `game_answers` are in the `supabase_realtime` publication).
- `game_questions` INSERT/DELETE are applied immediately; all other events go through the `GameEventBuffer` FIFO flush (trailing-edge 150 ms). This keeps a partner's answer INSERT and the subsequent `both_answered` UPDATE — which routinely land within the debounce window — applied in delivery order rather than keeping only the last event.
- Self echoes are guarded: `handleQuestionInsert` ignores the client's own question id, and `handleAnswerInsert` ignores the current user's own insert.

### 4. Partner answer reminder

- The header bell is enabled only when the active question has `hasAnswered == true`, `partnerAnswered == false`, no send is in flight, and the server-provided cooldown is not active (`GameState.canRemindPartner`). The gate is global per sender: it does not depend on the active question id.
- Tap → `GameState.remindPartner()` → `GameRepository.sendAnswerReminder()` → `POST /notify/partner` with `notificationKey: 'answerReminder'` and `{partnerName}`. Success shows `game_reminderSent`; the bell re-enables when the expiration returned by the backend is reached.
- While the cooldown is active the disabled bell shows a `mm:ss` badge (and the localized `game_reminderAvailableIn` tooltip). The countdown comes from `GameState.reminderRemaining`, recomputed from the absolute expiration, so it updates once per second and expires automatically; no timer assumes the app stayed active.
- The backend enforces one reminder per 30 minutes per sender in the `notification_outbox_enqueue` RPC (persistent across restarts and backend instances, serialized by an advisory lock), so a modified client cannot nudge faster. An accepted send returns `202` with `reminderAvailableAt`; a repeat inside the window inserts nothing and returns `429 SEC-BLOCK-001` with a `Retry-After` header and `error.details.availableAt`. `GameReminderCooldown` applies both values to its available-at state (exposed through `GameState.reminderAvailableAt`) without an extra GET, and `GET /notify/reminder-cooldown` (`GameRepository.fetchReminderCooldown`) corrects it at app initialization (`init()`) and on a genuine foreground resume (a `paused`/`hidden`/`detached` → `resumed` lifecycle transition). Ordinary Realtime refreshes, reconnections and polling fallback reuse the in-memory/cached value and never call the endpoint. The expiration is persisted through `StorageService` under a key scoped to the authenticated user id, so it survives restarts and stays isolated between accounts; missing or already-expired values are erased.
- The receiver gets the localized push (server map + client ARB) and tapping it opens the Game tab.

---

## Implementation Status Matrix

| Subsystem / Feature | Status | Notes |
|---|---|---|
| Static Supabase question catalog (`game_question_bank`) | **IMPLEMENTED** | PK `(question_code, locale)`, SELECT-only RLS |
| No AI / no external provider / no backend route | **IMPLEMENTED** | `Backend/features/ai/**` deleted; `api_service.dart` has no `generateAiQuestion` |
| `question_code` stable reference | **IMPLEMENTED** | Written only on insert (`game_repository.dart`), never regenerated |
| Random question without repeats | **IMPLEMENTED** | `game_pick_question` RPC excludes every played `question_code` across the locale chain; returns `NULL` when none remain |
| Atomic active-question creation | **IMPLEMENTED** | `game_get_or_create_question` RPC locks the partnership (`FOR UPDATE`) + partial unique index `idx_game_questions_one_active_per_partnership` |
| Locale-aware text with fallback chain | **IMPLEMENTED** | `LanguageHelper.localeChain` in the bank repository |
| Runtime language switch | **IMPLEMENTED** | `GameState` defers the read-only refresh until the next Games tab activation |
| Read-only active-question fetch | **IMPLEMENTED** | `fetchActiveQuestion` never inserts/notifies |
| Empty-catalog state | **IMPLEMENTED** | `pickQuestionForGame` → `Success(null)` → `noQuestionAvailable` |
| All-questions-completed state | **IMPLEMENTED** | `checkQuestionAvailability` → `allCompleted` → `game_allQuestionsCompleted` with no "new question" action |
| Partner A/B option mapping | **IMPLEMENTED** | Random creator/partner order; display names |
| Realtime answer sync + FIFO burst handling | **IMPLEMENTED** | `GameRealtimeHandler` + `GameEventBuffer` |
| Server-side completion trigger | **IMPLEMENTED** | `tr_game_answers_update_question_status` → `'both_answered'` |
| Partner answer reminder (bell) | **IMPLEMENTED** | Waiting-state gate, server-provided cooldown persisted per user (`202`/`429`/GET sync), localized `mm:ss` countdown with automatic expiry, startup + genuine foreground-resume sync, backend persistent 1/30 min cooldown (`429` + `Retry-After`) |
| History "Show more" | **IMPLEMENTED** | Server-side paging by game: 5 per page, next page fetched on tap (`mood_showMore` label) |
| Catalog seed in the repository | **NOT IMPLEMENTED** | Rows must be loaded into `game_question_bank` out-of-band |
