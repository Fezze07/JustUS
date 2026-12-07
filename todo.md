# JustUS — Fixing Phase · Master Todo List

> **Purpose**: the live worklist for verified defects. Previously archived closed work is recorded in [`docs/fixing-phase-log.md`](docs/fixing-phase-log.md) (§ Outcome by phase, § Item index, § Decisions of record).
> **This file is tracked and committed with each fix.** Rules for working an item: `.agents/skills/fix-workflow/SKILL.md`.
> **How to use**: tick `[ ]` → `[x]` as you complete an item. Each item lists the source doc(s), target `file:line`, the exact defect, the concrete fix and acceptance criteria.
> **Finding-ID prefixes**: `33.x` lifecycle and async test reliability, `34.x` backend test infrastructure, `35.x` Drive user-facing features and improvements, `38.x` verified UI correctness issues.
>
> **Priority tags**:
> - 🔴 `CRITICAL` — breaks core flows or leaks data for real users
> - 🟠 `HIGH` — significant functional defect / security gap
> - 🟡 `MEDIUM` — degraded UX / correctness under specific conditions
> - 🟢 `LOW` — cleanup, dead code, docs, test coverage

**Latest audit baseline (2026-11-24, branch `dev`)**: Flutter analysis clean and **439 tests passed**; `Backend/npm test` **305 passed / 27 suites**, lint 0 errors / 4 warnings; backend syntax and circular-dependency checks passed; duplication scan exited 0 (with reported clones). `npm run validate` could not start in this Windows PowerShell environment because `bash` is unavailable. SQL scripts were not run locally (no `bash` or `psql`); read-only checks against the linked Supabase project are documented in the audit. The Android debug build did not complete with the installed JDK 26; a build on the CI's JDK 21 and a signed release build remain unverified.

**Test-suite fidelity audit (2026-12-01, branch `dev`)**: static/read-only review of 85 Flutter test files, 27 Backend Jest test files and 21 SQL test files. No tests were executed during this audit. Remaining findings and coverage gaps are tracked in Phases 33–34; the SQL runner's optional-skip behavior is tracked in 34.2.

---

## Phase 0 — Ground truth & safety net

- [ ] **0.1 Re-run the baseline before touching anything**
  - Commands: `cd Flutter && flutter analyze && flutter test`; `cd Backend && npm test && npm run check && npm run madge:circular`; root `npm run scan:duplicates`.
  - Latest observed: 439 Flutter tests pass and analysis is clean; 305 backend tests / 27 suites pass, lint has 0 errors / 4 warnings; syntax, circular-dependency and duplication commands exit 0.
  - `npm run validate` currently stops before checks on this Windows host because it invokes `bash`; SQL tests were not run locally.
  - Acceptance: the baseline is reproducible in the chosen CI environment, including SQL tests, and any runner limitations are resolved or documented.

- [ ] **0.2 Confirm the migration/apply path before any SQL item**
  - `supabase/schemas/**` is the source of truth; there are no tracked migrations. Applying a schema change means `npx supabase@3.4.0 db query --remote --yes --file <script>.sql` (fix-workflow §1.9).
  - Acceptance: the linked project is reachable, or every Phase 21 item is explicitly left `Unverified` with the query that still needs to run.

## Phase 33 — Lifecycle, realtime & async test determinism (🟢 LOW)

### 33.1 Let MoodScreen load its own initial mood (🟢 LOW)
- [x] **Status: ✅ FIXED (2026-12-05, on `dev`)** — Rewrote the duplicate-guard case in `mood_screen_test.dart` to mount the real `MainShell` provider tree (real `MoodState` + `AuthState`, fake `MoodRepository` only, no-op `HomepageState`/`ProfileState`/`BucketState`) and drive the real bottom navigation. The homepage bootstrap now performs the initial `MoodState.initHome()` → `fetchMyMood()`, so the pre-pump `state.fetchMyMood()` call is gone; the picker finders are scoped to `EmojiPickerSheet`. Chose the app-bootstrap route because production loads `userMood` through `HomepageScreen.loadData()` → `initHome()`, not `MoodScreen`'s `initMoodScreen()`; `initMoodScreen` was deliberately left unchanged. · **Verification**: red state confirmed by temporarily removing `fetchMyMood()` from `initHome` (test failed at "the app bootstrap must load the current mood"), then reverted; `flutter analyze test/mood_screen_test.dart` clean; `flutter test test/mood_screen_test.dart` 3/3 passed. · **Residual**: the test covers the real bootstrap (home tab → mood tab); a future path that opens `MoodScreen` without the home tab would still show the default mood because `initMoodScreen` does not fetch it. The homepage's `UpdateService.checkVersion()` makes one mocked 400 app-version request during the test.
- **Sources**: Test-suite audit (F-07); current-code review.
- **Files**: `Flutter/test/mood_screen_test.dart:168-184`, `Flutter/lib/features/mood/screens/mood_screen.dart:28-34`, `Flutter/lib/features/mood/mood_state.dart:46-58,174-185`, `Flutter/lib/core/realtime/realtime_sync_service.dart:233-260`.
- **Defect**: The test manually performs the initial fetch that the production screen/bootstrap is responsible for, so it cannot detect a regression that leaves the current mood unloaded when the user opens MoodScreen.
- **Fix**: Mount the screen under the same production bootstrap/scope used by the app and provide only a fake mood repository. Remove the pre-pump `fetchMyMood()` call and let the normal screen lifecycle populate `userMood`.
- **Acceptance**: The duplicate-selection test begins with an empty in-memory `MoodState`, pumps the real screen/provider tree, and observes the initial mood load before tapping the already-selected emoji. No test-only fetch is required.

### 33.2 Dispatch Bucket lifecycle changes through Flutter's binding (🟢 LOW)
- [x] **Status: ✅ FIXED (2026-12-06, on `dev`)** — Rewrote both F-SC13 cases as `testWidgets` that mount the real `BucketState` through a `ChangeNotifierProvider` (`lazy: false`) and dispatch pause/resume with `tester.binding.handleAppLifecycleStateChanged(...)`; the direct `didChangeAppLifecycleState` call is gone. The dispose case unmounts the provider and asserts, via a recording `BucketState` subclass, that the disposed state receives no later lifecycle callback. `StorageService` reads are driven through `tester.runAsync` with a bounded real-async yield because its `compute()` isolate work deadlocks inside the fake-async zone. Production `BucketState` was deliberately left unchanged. · **Verification**: `flutter test --no-pub test/bucket_flush_test.dart` (2/2 passed); `flutter analyze --no-pub test/bucket_flush_test.dart` clean. · **Residual**: the test now covers observer registration and removal through the binding; a regression that stops cleanup would still leave the disposed state's pending flush unobserved by the test.
- **Sources**: Test-suite audit (F-08); current-code review.
- **Files**: `Flutter/test/bucket_flush_test.dart:41`, `Flutter/lib/features/bucket_list/bucket_state.dart:15,51-63`.
- **Defect**: Directly invoking the observer callback tests its implementation but not the registration that makes Flutter deliver the lifecycle event in production.
- **Fix**: Dispatch the pause event through `tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused)` (or the supported binding lifecycle dispatcher) while the real state/provider is mounted. Unmount the provider when verifying observer removal.
- **Acceptance**: A binding-dispatched pause flushes pending bucket data without a direct call to `didChangeAppLifecycleState`; after disposal, later lifecycle events do not reach the state.

### 33.3 Test MoodRealtimeHandler through its registered handle entry point (🟢 LOW)
- [x] **Status: ✅ FIXED (2026-12-06, on `dev`)** — Removed the direct-hook null-ID test whose state is unreachable through production, and routed the remaining user-ID forwarding case through `handler.handle()`; every behavior test in `mood_realtime_handler_test.dart` now enters via the registered entry point, and no test calls `onNewEvent()` directly. Production `MoodRealtimeHandler` was deliberately left unchanged (its null guard remains defensive, not directly covered). · **Verification**: `flutter test --no-pub test/mood_realtime_handler_test.dart` (6/6 passed); `flutter analyze --no-pub test/mood_realtime_handler_test.dart` clean; `grep onNewEvent Flutter/test/mood_realtime_handler_test.dart` returns 0 call sites. · **Residual**: the `changedUserId == null` guard in `MoodRealtimeHandler.onNewEvent` is now unexercised because `isRelevantMood` rejects that payload first; a future relevance change that admits null IDs would need a new test.
- **Sources**: Test-suite audit (F-09); current-code review.
- **Files**: `Flutter/test/mood_realtime_handler_test.dart:88-113`, `Flutter/lib/core/realtime/handlers/mood_realtime_handler.dart:16-28`, `Flutter/lib/core/realtime/realtime_sync_service.dart:74-78`.
- **Defect**: Calling an internal template-method hook bypasses the public event pipeline and creates coverage for a state the production binding cannot deliver.
- **Fix**: Route test payloads through `handler.handle()` and cover only events that pass the production relevance filter. Remove the unreachable direct-hook null-ID test or move any genuinely shared decoding invariant to a separately testable helper; do not call `onNewEvent()` directly.
- **Acceptance**: Every handler behavior test enters through `handle()` with production-shaped payloads. The tests verify relevant-user coalescing and ignored irrelevant events without directly invoking the subclass hook.

### 33.4 Replace BaseState timing delays with observable completion signals (🟢 LOW)
- [x] **Status: ✅ FIXED (2026-12-06, on `dev`)** — Removed every fixed 20–40 ms wait from `base_state_test.dart`. The non-blocking contract is now proven with Completer gates: the fetch reports `started`, the test asserts the public future returned while it is still blocked, then releases the gate and awaits `finished`; the absorbed-error case completes a signal from the captured `ErrorHandler` log stream. The change-gate helper and `MoodState.initHome` await the fetch/checkpoint through a bounded condition helper instead of sleeping. A regression that makes `loadWithChangeDetection` await the fetch now fails fast via a 5 s timeout instead of hanging. · **Verification**: `flutter test --no-pub test/base_state_test.dart` (37/37 passed); `flutter analyze --no-pub test/base_state_test.dart` clean; `grep` shows 0 fixed wall-clock waits (only the zero-duration yield inside `_waitUntil`). · **Residual**: `CacheService` checkpoint writes expose no injectable completion signal, so the changed-`MoodState.initHome` case uses a bounded condition poll; a future cache-write signal can replace it.
- **Sources**: Test-suite audit (F-10); current-code review.
- **Files**: `Flutter/test/base_state_test.dart:472,484-512,631,680,703,721`, `Flutter/lib/core/state/base_state.dart:56-69`.
- **Defect**: The assertions depend on wall-clock timing rather than the completion of the network-fetch/error-handler operation. Slow CI can fail a correct implementation, while a scheduling change can make the test pass before the relevant work finishes.
- **Fix**: Add Completer-backed signals to the fake cache/probe/fetch callbacks and await the exact started/completed/error-handled event. Keep a separate assertion that the public method returns before the fire-and-forget fetch finishes.
- **Acceptance**: The tests deterministically prove both sides of the contract: `loadWithChangeDetection()` returns without waiting for the background fetch, and the test can then await that fetch or its handled error without arbitrary delays.

### 33.5 Replace GameState polling loops with repository completion gates (🟢 LOW)
- [x] **Status: ✅ FIXED (2026-12-06, on `dev`)** — Removed every polling loop and fixed delay from `game_state_test.dart`; the fake `GameRepository` subclasses now expose completion gates (`availabilityChecked`, `activeQuestionFetched`/`historyFetched`, `historyStarted`/`gameAnswersCheckpointFetched`, `gameQuestionsCheckpointFetched`) and each test awaits the exact repository operation before asserting. The locale refresh still runs through the real `LanguageProvider` listener (no internal refresh call from the test), and its question/cache assertions are gated by the history fetch start (which happens only after the question cache write) plus the `game_answers` checkpoint probe (which fires after the history cache write). Cold-start restoration and stale-cache removal gate on the `game_questions` checkpoint probe. `_waitUntil`/`_settle` and the 50×10 ms loops are gone; the single helper `_settled(Completer)` bounds each wait at 5 s and drains the state's continuation. · **Verification**: `flutter test --no-pub test/game_state_test.dart` (22/22 passed); `flutter analyze --no-pub test/game_state_test.dart` clean; `grep` shows 0 polling loops/fixed sleeps. · **Residual**: the cold-start null-question case still lets the unrelated availability probe run unobserved after the test returns (it already did before this change); it does not affect the asserted cache/state.
- **Sources**: Test-suite audit (F-10); current-code review.
- **Files**: `Flutter/test/game_state_test.dart:245-286,326`, `Flutter/lib/features/games/game_state.dart`.
- **Defect**: The tests infer completion from repeated reads and elapsed time instead of synchronizing with the repository operations that cause the state change.
- **Fix**: Give the fake `GameRepository` explicit Completers for active-question and history fetch start/completion, and await those signals before asserting cache and state transitions. Preserve assertions that the production listener starts the requests without the test calling internal refresh methods.
- **Acceptance**: Locale refresh, partner-created cold-start restoration and stale-cache removal tests complete without polling loops or fixed sleeps, and each assertion runs only after the relevant repository operation has settled.

### 33.6 Replace PartnerState started-flag polling with a Completer (🟢 LOW)
- [x] **Status: ✅ FIXED (2026-12-06, on `dev`)** — Replaced the `bool started` flag and the `while (!repository.started) { Future.delayed(Duration.zero) }` loops in `partner_state_test.dart` with a `Completer<void> started` on `_GatedPartnerRepository`, completed at the `getPartnership()` request boundary. All three pending lifecycle tests (`clear()` during a fetch, `clear()` during a realtime refresh, session lost while loading) now `await repository.started.future` before clearing/releasing the existing result gate, so request start and result completion are coordinated through explicit Completers. · **Verification**: `flutter test --no-pub test/partner_state_test.dart` (16/16 passed); `grep` shows 0 `Duration.zero` loops and the `started` flag is gone. · **Residual**: `flutter analyze --no-pub test/partner_state_test.dart` still reports one pre-existing `deprecated_member_use` info for `package:flutter/material.dart` (line 4, untouched by this item); no new analyzer issues.
- **Sources**: Test-suite audit (F-10); current-code review.
- **Files**: `Flutter/test/partner_state_test.dart:309-310,334-335,358-360`.
- **Defect**: The tests spin the event queue to detect request start, obscuring the exact ordering they intend to control.
- **Fix**: Add a `Completer<void> started` to the fake repository and complete it at the request boundary. Await `started.future`, then release the existing result gate to control completion.
- **Acceptance**: All three tests coordinate request start and result completion through explicit Completers and contain no `Duration.zero` polling loop.

### 33.7 Await signup confirmation event handling instead of counting microtask turns (🟢 LOW)
- [x] **Status: ✅ FIXED (2026-12-07, on `dev`)** — Removed the three `await Future<void>.delayed(Duration.zero)` pairs from `signup_confirmation_prefill_test.dart`. The fake `AuthRepository` now exposes `Completer<void> signOutCompleted`, completed one microtask after its `signOut()` body so the confirmation handler has already applied `_pendingLoginEmail`/`setMessage` when the warm-start test resumes. The unrelated-event test waits for both events to be delivered to a second stream listener instead of counting turns. The widget test no longer wraps the event in `tester.runAsync` (whose real-time wait could never flush the consenting listener's fake-async microtasks): it adds the `signedIn` event and awaits a single `tester.pump()`, which runs the microtask-only confirmation path to completion before `LoginScreen` mounts; it also asserts the session was revoked (`signOutCalls == 1`) before mounting. · **Verification**: `flutter test --no-pub test/signup_confirmation_prefill_test.dart` (5/5 passed); `grep` shows 0 `Duration.zero`/`.delayed`/`runAsync`/`Timer` usages in the file (only a comment); `flutter analyze --no-pub test/signup_confirmation_prefill_test.dart` reports only the pre-existing `deprecated_member_use` info for `package:flutter/material.dart` (line 3, untouched). · **Residual**: the widget path is verified against the mocked repositories/storage, not a live Supabase confirmation deep link.
- **Sources**: Test-suite audit (F-10); current-code review.
- **Files**: `Flutter/test/signup_confirmation_prefill_test.dart:15-25,132-138,189-194,216-221`, `Flutter/lib/features/auth/auth_state.dart:884-910`.
- **Defect**: The test relies on an assumed number of event-loop turns rather than knowing when the auth listener has completed the confirmation/revocation work.
- **Fix**: Expose a test-observable completion signal at the fake auth repository/listener boundary, or await a Completer completed by the expected repository operation. Do not add delays or production-only test hooks.
- **Acceptance**: Confirmation and unrelated-event tests await the specific observable event they care about and pass deterministically without double-zero delays.

## Phase 34 — Backend test infrastructure & suite gates (🟡 MEDIUM)

### 34.1 Make unconfigured Supabase mock operations fail closed (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-08, on `dev`)** — `mockSupabase.js` now fails closed: `upsert`, `maybeSingle` and `single` reject with `MOCK-SUPABASE-UNCONFIGURED` unless overridden, and the builder is thenable only when `awaitResult` is supplied, so awaiting an insert/update/delete without an expected result rejects too. Every reachable terminal in `auth.routes.test.js` (installation-id upsert/delete, invite lookups) and `media.routes.test.js` (profile update, drive-item deletes) now configures its result; the `return createQueryBuilder()` fallbacks in `media.routes.test.js`/`security-integration.test.js` stay deliberately unconfigured so an unexpected table/query fails instead of returning a default success. Added `mockSupabase.test.js` covering the four unconfigured terminals and the configured path. · **Verification**: `npx jest --runInBand` in `Backend` (32 suites, 372 tests passed); `npm run lint` 0 errors / 4 pre-existing warnings. · **Residual**: the `adminSupabase.rpc` mock is unchanged; a route that maps the rejection into an already-asserted 500 still passes, and an unexpected table whose terminal is never reached cannot be detected.
- **Sources**: Test-suite audit (F-11); current-code review.
- **Files**: `Backend/test/support/mockSupabase.js:1-57`, `Backend/test/mockSupabase.test.js`, `Backend/test/auth.routes.test.js`, `Backend/test/media.routes.test.js`, `Backend/test/partnership.routes.test.js`, `Backend/test/security-integration.test.js`.
- **Defect**: The shared Supabase fake silently accepts unconfigured query endings, allowing route/security tests to pass when production performs a database operation the test did not explicitly expect.
- **Fix**: Make unconfigured terminal operations (`upsert`, `maybeSingle`, `single`, and equivalent terminal methods) reject or throw by default. Configure the expected result explicitly in each test that reaches the operation; make unexpected table/query usage fail with an actionable message.
- **Acceptance**: An unconfigured terminal call fails the test immediately. Existing route and security tests still pass after every expected query is explicitly configured, and a deliberately unexpected query cannot return a default success.

### 34.2 Check both partnership participants before accepting an invitation (🟠 HIGH)
- [ ] **Status**: 🔴 OPEN — Confirmed in both the acceptance RPC and trigger: the existing-partnership check only examines the current invitee, not the invitation sender. A sender who becomes paired after creating an outgoing pending invitation can still have that older invitation accepted later.
- **Sources**: current SQL contract and invitation-flow review.
- **Files**: `supabase/schemas/public/functions/partnership_accept.sql:14-30`; `supabase/schemas/public/functions/partnership_guard_status.sql:43-57`; `supabase/schemas/public/functions/partnership_request.sql:49-57`; `supabase/test/rls_partnership_cancellation.test.sql:1340-1402`.
- **Defect**: A → B can remain pending while C → A is also allowed. A can accept C → A, then B can accept A → B. The second acceptance checks only B, so A can end up in two accepted partnerships. Incoming pending invitations are deliberately allowed, but that does not make an already-paired sender eligible for acceptance.
- **Fix**: Before any pending-to-accepted transition, verify that neither participant in the target row has a different accepted or cancelled partnership. Enforce the rule in the RPC and the status trigger so direct authenticated UPDATEs cannot bypass it. Preserve legitimate multiple incoming pending invitations.
- **Acceptance**: Add a SQL regression reproducing the A → B / C → A sequence. After A accepts C → A, B's attempt to accept A → B is rejected and only one accepted/cancelled partnership can contain A. Verify the same rejection through both the RPC and a direct UPDATE.

### 34.3 Serialize partnership acceptance against concurrent requests (🟠 HIGH)
- [ ] **Status**: 🔴 OPEN — Confirmed from the current database implementation: the RPC and trigger use ordinary EXISTS checks on different pending rows, with no shared member lock or unique per-member active-partnership invariant. The live database uses READ COMMITTED and has no unique index enforcing one active partnership per user (AUD-01).
- **Sources**: live PostgreSQL catalog and transaction-isolation query.
- **Files**: `supabase/schemas/public/functions/partnership_accept.sql:14-38`; `supabase/schemas/public/functions/partnership_guard_status.sql:43-57`; `supabase/schemas/public/tables/partnerships.sql:1-18`.
- **Defect**: Two transactions can accept different pending rows for the same invitee. Each checks for another accepted/cancelled row before either transaction commits; because the transactions update different rows, both can pass and commit. The unique constraint on `(user_id_1, user_id_2)` does not prevent this.
- **Fix**: Serialize acceptance by locking a stable per-user/member coordination row before checking and updating, using a deterministic lock order for both participants. Alternatively introduce an equivalent database-enforced invariant that safely covers either participant column and the accepted/cancelled states. Do not rely on an application-side pre-check.
- **Acceptance**: Add a two-session SQL concurrency test that starts acceptance of two different pending invitations for the same member at the same time. Exactly one transaction succeeds; the other receives the documented validation error. Re-run the existing sequential I1/I1b cases.

### 34.4 Serialize outgoing partnership-request creation (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the request RPC: the sender's pending/accepted/cancelled check and the INSERT are not serialized. Two concurrent requests from one sender to different recipients can both observe no existing request and insert different pairs (AUD-03).
- **Sources**: current backend route-to-RPC and live transaction-isolation review.
- **Files**: `supabase/schemas/public/functions/partnership_request.sql:26-33,49-57`; `Backend/features/auth/auth.routes.js:132-140`; `Backend/features/auth/auth.controller.js:196-235`; `supabase/schemas/public/tables/partnerships.sql:1-18`.
- **Defect**: The request rule prevents a sender from creating another pending request only when an existing row is visible to the check. Concurrent requests for different recipients can both pass under READ COMMITTED; the pair uniqueness constraint does not conflict because the recipient differs.
- **Fix**: Serialize request creation per sender before the existing-state check and INSERT, or add an equivalent database-level uniqueness mechanism that expresses the one-outgoing-pending-request invariant. Keep the intentional ability to receive multiple incoming pending invitations.
- **Acceptance**: Add a concurrent SQL test with one sender and two different recipients. At most one pending outgoing request commits; the other receives the existing partnership-request validation error. Verify different senders can still invite the same unpaired recipient.

### 34.5 Restore an automated test gate and reconcile the archived 8.8 reference (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — The only current workflow is CodeQL plus a Flutter debug APK build; it does not run Backend Jest tests, Flutter analysis/tests or Supabase SQL tests. The fixing-phase log says 8.8 CI wiring remains open and is carried in todo.md, but no 8.8 item exists in the current worklist (AUD-05).
- **Sources**: `docs/fixing-phase-log.md:22`; `docs/audits/pre-first-couple-readiness-2026-11-24.md:27`; current workflow and runner review.
- **Files**: `.github/workflows/codeql.yml:1-66`; `scripts/test-all.sh:160-215`; `scripts/run-sql-tests.sh:21-22,89-113`; `docs/fixing-phase-log.md:22`.
- **Defect**: Changes can reach the main branch without the repository's Backend, Flutter and SQL regression suites running as an automated required check. The SQL runner can also skip when prerequisites are absent unless SQL_REQUIRED=1 is supplied (tracked separately in 34.2). The archived phase log points to an active task that is no longer present.
- **Fix**: Select the CI provider the project intends to use and configure it to run the existing validation commands: Backend lint/tests, Flutter analyze/tests, and SQL tests with SQL_REQUIRED=1. Keep the task independent of any particular provider. Update the phase-log reference when the gate is restored or formally deferred.
- **Acceptance**: A pull request cannot pass the chosen automated validation gate when any Backend, Flutter or SQL test fails, or when SQL prerequisites are missing. The phase log and active worklist accurately identify the gate's status.

### 34.6 Decompose AuthState's unrelated responsibilities (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed maintainability issue, not a reported runtime defect: AuthState is 1,020 lines and owns app startup/session restoration, auth flows, lifecycle/locale handling, device registration and notification preferences, partnership invitations, login-risk/session binding, and logout/revocation (AUD-06).
- **Sources**:  current source responsibility map.
- **Files**: `Flutter/lib/features/auth/auth_state.dart:114-364,366-630,632-800,801-1019`.
- **Defect**: Multiple independently changing workflows share one state object and lifecycle, increasing coupling and making focused tests and regression diagnosis harder. No incorrect runtime behavior is asserted by this finding.
- **Fix**: Extract device/installation registration and locale-preference synchronization, authentication/session lifecycle operations, and invitation/partnership coordination into narrowly scoped collaborators. Keep AuthState as the public UI-facing facade during the transition; preserve existing observable state and sequencing.
- **Acceptance**: Each extracted responsibility has focused tests; existing auth/navigation/logout tests continue to pass; UI-facing AuthState behavior and production flow remain unchanged; the file no longer owns all of these unrelated workflows.

### 34.7 Separate DriveState synchronization from media and favorite mutations (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed maintainability issue, not a reported runtime defect: DriveState is 653 lines and combines paging/cache/probe synchronization with upload/delete/reaction/favorite mutation behavior (AUD-07).
- **Sources**: current source responsibility map.
- **Files**: `Flutter/lib/features/drive/drive_state.dart:53-130,144-467,470-632`.
- **Defect**: Pagination and change-probe synchronization, favorite-list state, and media/reaction mutations are maintained in one large state class. The responsibilities have distinct data flows and test boundaries; no incorrect runtime behavior is asserted by this finding.
- **Fix**: Extract the synchronization/cache-probe pipeline and favorite-specific state or mutation coordination into focused collaborators while preserving DriveState as the UI-facing facade. Avoid duplicating repository or checkpoint logic.
- **Acceptance**: Focused tests cover paging/checkpoint refresh, favorites, uploads/deletes and reactions independently; the existing Drive test suite remains green; UI-facing DriveState behavior is unchanged.

# Phase 35 — Drive user-facing features and improvements

### 35.1 Add audio and PDF filters to Drive (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-06, on `dev`)** — Added `_DriveFilter.audio` and `_DriveFilter.pdf` with chips in `Flutter/lib/features/drive/screens/drive_screen.dart:15,39-40,141-152`; PDF matches `type == 'file'` (the only drive type accepted for `application/pdf`) and audio matches `type == 'audio'`. New `drive_filterAudio` / `drive_filterPdf` keys in `intl_en.arb` and `intl_it.arb`, regenerated with `flutter gen-l10n`. Chose client-side filtering to match the existing chips; existing ALL/PHOTOS/VIDEOS/LIKES behavior untouched. · **Verification**: `flutter gen-l10n`; `flutter analyze` clean; `flutter test test/drive_filter_test.dart` 5/5 passed (new audio/PDF filtering + empty-state cases). · **Residual**: filters only cover items already loaded, so a matching item can be missing until its page is loaded (pre-existing limit of the client-side filters); no server-side filter.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/drive/screens/drive_screen.dart`, `Flutter/test/drive_filter_test.dart`, relevant localization files.
- **Defect**: Users cannot filter Drive contents by audio or PDF, even though both media types are supported and can be stored in Drive.
- **Fix**: Add dedicated AUDIO and PDF filters to the Drive filter enum and UI. Ensure each filter returns only items matching the corresponding media type (`MediaType.audio` or `MediaType.file`, with the existing PDF restrictions). Preserve the current ALL, PHOTOS, VIDEOS and LIKES behavior. Add the appropriate localized labels for every supported language.
- **Acceptance**: The Drive screen exposes AUDIO and PDF filters. Each filter displays only its corresponding files, including empty states when no matching items exist. Existing filters continue working unchanged. Tests cover audio and PDF filtering, empty results and compatibility with the existing filters.

### 35.2 Implement an in-app PDF viewer for Drive (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-06, on `dev`)** — PDF items (`type == 'file'`, see `Flutter/lib/features/drive/screens/drive_item_screen.dart:73,153-190,497-516`) now download through `MediaCacheService().getFile` and render with the maintained `pdfx` package (`PdfView`, swipe pages + pinch zoom, max 3×) instead of the generic file icon; `pubspec.yaml` adds `pdfx: ^2.11.1`. Chose `pdfx` over `pdfrx` because the compatible `pdfrx` line pulls a Material fork and requires PDFium native assets/Developer Mode on Windows, while `pdfx` uses each platform's renderer and the existing cache. Loading covers cache download + document open; a download failure shows `drive_pdfError`, an unparseable document shows `drive_pdfInvalid` (new en/it ARB keys), and the `PdfDocument` is closed plus the `PdfController` disposed on screen disposal. · **Verification**: `flutter gen-l10n`; `flutter analyze` clean; `flutter test test/drive_item_screen_test.dart` 9/9 (renders a cached page image, swipes to page 2, loading gate, invalid document, download failure); full `flutter test` 592/592 passed. · **Residual**: the native renderer is mocked in tests (no device/desktop run); Android/iOS/Windows builds were not exercised here; on Web `pdfx` cannot open local files, so a PDF shows the invalid-document state there. This implementation already uses the unified `MediaCacheService`, so 35.3's caching acceptance is met — 35.3 is left open for the user to verify/close.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/drive/screens/drive_item_screen.dart`, `Flutter/lib/features/drive/drive_models.dart`, `Flutter/test/drive_item_screen_test.dart`, `Flutter/pubspec.yaml`, relevant localization files.
- **Defect**: Opening a PDF does not display its contents. Users see only the generic file representation and cannot read the document inside the app.
- **Fix**: Implement an actual in-app PDF viewer using a maintained Flutter PDF rendering solution. Retrieve PDF content through the protected media download flow with the required authentication headers. Display document pages with appropriate navigation and zoom controls. Add loading, invalid-document and download-error states, and release temporary resources when the viewer is disposed.
- **Acceptance**: Opening a PDF displays its actual pages inside the app. Users can navigate between pages and zoom in or out. Protected downloads work with the existing authentication system. Loading and error states are handled correctly, and existing image, video and audio detail views remain unaffected. Tests cover PDF loading, rendering, navigation and failure scenarios.

### 35.3 Integrate PDF viewing with the unified media cache (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-06, on `dev`)** — `DriveItemScreen._setupPdf` (`Flutter/lib/features/drive/screens/drive_item_screen.dart:153-190`) already retrieves the PDF through `MediaCacheService().getFile(item.content)`, which exchanges the bare R2 key for a signed URL, downloads once with the existing auth headers and stores the file under the stable R2 cache key; the viewer then renders that local file with `PdfDocument.openFile` and holds an `acquire` pin until dispose. No extra production code was needed beyond 38.2 — this item is confirmed by tests: `media_cache_service_test.dart` now opens a PDF URL twice and asserts the second call returns the same local file with exactly one network request, and the Drive PDF render test asserts the renderer received the cached file's path (not a download). · **Verification**: `flutter analyze` clean for both test files; `flutter test test/drive_item_screen_test.dart test/media_cache_service_test.dart` 20/20 passed. · **Residual**: verified through the mocked pdfx renderer and a loopback HTTP download; no device run.
- **Sources**: Current-code review; agreed caching architecture.
- **Files**: `Flutter/lib/features/drive/screens/drive_item_screen.dart`, `Flutter/lib/core/media/media_cache_service.dart`, `Flutter/pubspec.yaml`, relevant PDF viewer tests.
- **Defect**: PDF documents are not rendered inside the app and do not have a reusable local copy.
- **Fix**: Connect the PDF viewer to `MediaCacheService` and render documents from the returned local file. Reuse cached documents on subsequent openings and preserve existing loading and error handling.
- **Acceptance**: PDFs are downloaded and cached on first access, displayed from local files and reopened without additional network requests when the cache entry is valid.

### 35.4 Add an interactive profile photo crop and confirmation screen (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-07, on `dev`)** — Picking a profile photo no longer uploads immediately: `ProfileScreen._pickProfilePhoto` (`Flutter/lib/features/settings/screens/profile_screen.dart:64-82`) drops the picker's 512px resize and pushes the shared `PhotoCropScreen` (`Flutter/lib/shared/widgets/photo_crop_screen.dart`), a 1:1 editor where `InteractiveViewer` provides pinch zoom (1–4×) and drag repositioning, with a circular avatar guide over the square crop. The same screen is reused by Drive image uploads with `avatarGuide: false`: no circle, the crop keeps the photo's own aspect ratio (square or rectangular) and the longest side is 2048 px, so free zoom/reposition is available there too. Only an explicit confirm rasterizes the painted crop through a `RepaintBoundary` to a PNG temp file and uploads that path; cancel returns `null` and starts no upload. The existing upload pipelines are unchanged (`ProfileState.uploadProfilePhoto` → JPEG/`uploadProfilePicture`; `DriveState.addFileItemR2`), and each temp crop is deleted after the upload with `CompressionService.deleteGenerated`. New localized keys `profile_photoCropTitle/Hint/Confirm/Failed` and `drive_photoCropHint` (en/it). · **Verification**: `flutter gen-l10n`; `flutter analyze` clean (including the raw-color palette guard); `flutter test test/photo_crop_screen_test.dart` 4/4 (512×512 quadrant-accurate avatar crop, Drive 2:1 crop stays 512×256 with no guide, pinch+drag framing, cancel), `flutter test test/profile_screen_test.dart` 12/12 (crop opens before upload, confirmed crop uploaded not the picker file, picker called without resize, cancel uploads nothing, temp crop cleaned up), `flutter test test/drive_filter_test.dart` 6/6 (image pick crops before upload, cropped PNG uploaded not the picked file, temp crop cleaned up), full `flutter test` 600/600 passed. · **Residual**: the crop output is verified through the real `flutter_test` rasterizer, not on a physical device; picker/camera remain mocked in widget tests.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/settings/screens/profile_screen.dart`, `Flutter/lib/shared/utils/ui/media_picker_service.dart`, `Flutter/lib/features/settings/profile_state.dart`, `Flutter/lib/features/settings/user_repository.dart`, `Flutter/lib/core/media/compression_service.dart`, relevant Flutter tests.
- **Defect**: Users cannot choose which portion of a photo appears in their profile avatar. The selected image is uploaded without an interactive cropping and confirmation step, potentially producing an undesirable framing.
- **Fix**: Introduce a reusable image cropping and confirmation screen between image selection and upload:
  - Allow users to zoom in/out and reposition the image through touch gestures.
  - Display a live preview of the resulting crop.
  - Enforce a square (1:1) crop area for profile pictures.
  - Provide explicit confirmation and cancellation actions.
  - Upload only the confirmed cropped image, not the original.
  - Preserve sufficient output resolution and image quality while avoiding unnecessarily large uploads.
  - Do not apply picker-level resizing before cropping in a way that unnecessarily reduces the available image detail.
  - Keep the existing upload, error handling and temporary-file cleanup behavior intact.
- **Acceptance**: Selecting a profile photo opens the crop screen before any upload begins. Users can zoom, reposition, preview, confirm or cancel the crop. The resulting uploaded image matches the confirmed square framing. Cancelling never starts an upload, and existing profile photo upload and error-handling flows continue working correctly. Tests cover cropping, gesture interaction, confirmation, cancellation and upload of the processed image.

# Phase 38 — Verified UI correctness issues

### 38.1 Remove the unnecessary first Drive tile highlight (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-07, on `dev`)** — `DriveScreen._buildGridItem()` (`Flutter/lib/features/drive/screens/drive_screen.dart:344-378`) no longer takes an `index`, computes no `isHighlighted`, and its tile `Container` keeps only the `AppRadius.sm` border radius: the purple `Border.all` and `BoxShadow` for `index == 0` are gone. `AppPalette.accentPurple` is untouched and still used by the Drive header and empty state. New test in `Flutter/test/drive_filter_test.dart` ("no drive tile receives a special border or glow") asserts no `Container` inside the grid carries a border or box shadow. · **Verification**: `flutter analyze lib/features/drive/screens/drive_screen.dart test/drive_filter_test.dart` clean; `flutter test test/drive_filter_test.dart` 7/7 passed. · **Residual**: verified in widget tests only, no device run; no doc described the highlight, so no doc change was needed.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/drive/screens/drive_screen.dart:307-340`, `Flutter/test/drive_filter_test.dart`.
- **Defect**: The first visible Drive tile receives a special purple border and shadow without any selection state or functional reason. The highlight also moves between items when filters or ordering change.
- **Fix**:
  - Remove the `isHighlighted` variable and the `index == 0` condition.
  - Remove the conditional `Border.all` and its purple color.
  - Remove the conditional `boxShadow` and its purple `BoxShadow`.
  - Keep the tile's existing border radius, clipping and media rendering behavior unchanged.
  - Remove any imports or local code that become unused as a result.
  - Do not remove `AppPalette.accentPurple` or its shared theme definition: it is still used by other components and legitimate Drive UI elements.
- **Acceptance**: All Drive tiles have consistent decoration, regardless of their position or active filter. No tile receives a special border or glow. The grid retains its existing appearance apart from the removed highlight. Existing filtering, media rendering and navigation continue working correctly. Tests verify that the first tile is not visually distinguished from subsequent tiles.

### 38.2 Unify screen backgrounds and remove the redundant `surfaceSunken` token (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-07, on `dev`)** — Regular screens now paint `palette.canvas`: removed the `surfaceSunken` overrides from `DriveScreen` and `SplashScreen` (raw `Scaffold` inherits `ThemeData.scaffoldBackgroundColor`) and from `ProfileScreen`/`LocalizationScreen` (`VPScaffold` defaults to canvas). Deleted `surfaceSunken` from `AppPalette` (constructor, dark/light values, field, `copyWith`, `lerp`). Remaining component usages remapped to existing tokens: `InputDecorationTheme.fillColor` → `surface`; `VPSettingTile` icon box → `surfaceElevated`; profile switch inactive track → `track`; date-picker dialog surface → `surface`; profile logout/cancel action containers → `surfaceElevated` (chosen over `surface` because dark `surface` is nearly the canvas, while `surfaceElevated` keeps the outlined buttons distinct in both themes). `backdrop`, the auth hero and other purpose-specific backgrounds untouched. Docs (`theming`, `design-system`, `architecture`) and `app_palette_test` updated. New `Flutter/test/screen_background_test.dart` covers the shared mechanisms for every screen under both themes: `VPScaffold` and `VPAuthLayout` paint `canvas`, a raw `Scaffold` inherits `ThemeData.scaffoldBackgroundColor`, and a source scan over every `features/**/screens/` file rejects any root `Scaffold`/`VPScaffold` background other than `canvas` (the media viewer's `backdrop` is the sole allowed exception). The drive, profile, splash and localization tests also assert their real root color under both themes. · **Verification**: `flutter analyze` clean on the 13 changed files; targeted `flutter test` 57/57 passed; full `flutter test` 616/616 passed; `grep surfaceSunken` finds it only in this todo entry (0 code/doc hits). · **Residual**: the source scan matches a `backgroundColor` that is the first constructor argument, so an override placed after other named arguments would rely on the mechanism tests; verified in widget tests only, no device run.
- **Sources**: Current-code review; design-system documentation.
- **Files**: `Flutter/lib/core/theme/app_palette.dart`, `Flutter/lib/core/theme/app_theme.dart`, `Flutter/lib/shared/design_system/vp_widgets.dart`, `Flutter/lib/features/drive/screens/drive_screen.dart`, `Flutter/lib/features/settings/screens/profile_screen.dart`, `Flutter/lib/features/settings/screens/localization_screen.dart`, `Flutter/lib/features/auth/screens/splash_screen.dart`, `Flutter/test/app_palette_test.dart`, relevant widget tests and theme documentation.
- **Defect**: Screen backgrounds are not consistent across the application. Some screens use `palette.canvas`, while others use `palette.surfaceSunken`. The difference is visible in both dark and light mode. Additionally, `surfaceSunken` introduces a redundant palette role despite existing semantic tokens being suitable for its remaining component-level usages.
- **Fix**:
  - Use `palette.canvas` as the single standard background for regular application screens.
  - Remove the unnecessary `surfaceSunken` background overrides from `DriveScreen`, `ProfileScreen`, `LocalizationScreen` and `SplashScreen`.
  - Let `VPScaffold` use its existing `palette.canvas` default. Raw `Scaffold` instances must inherit `ThemeData.scaffoldBackgroundColor` or explicitly use `palette.canvas`.
  - Remove `surfaceSunken` completely from `AppPalette`, including its constructor field, dark/light definitions, `copyWith`, `lerp` and equality-related properties.
  - Replace every remaining component-level reference with an existing appropriate token:
    - Text field fill: `palette.surface`.
    - Profile setting icon containers: `palette.surfaceElevated`.
    - Inactive profile slider track: `palette.track`.
  - Update affected tests and documentation to reflect the new token usage.
  - Do not introduce replacement palette tokens or duplicate color definitions.
  - Preserve purpose-specific backgrounds, such as the full-screen media viewer's `backdrop` and the branded authentication layouts.
- **Acceptance**: All regular application screens use the exact same root background color in both light and dark mode. `surfaceSunken` is completely removed from the application code, tests and design-system documentation. Existing components use the appropriate remaining semantic tokens. Widget tests verify background consistency under both themes, and existing layout, interaction and theme-switching behavior remains correct.

### 38.3 Prevent forwarding the device fingerprint to R2 (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current `dev` code: protected media requests include both `Authorization` and `X-Device-Fingerprint`. Dart automatically strips sensitive authorization headers on cross-domain redirects, but custom headers such as `X-Device-Fingerprint` are forwarded by default.
- **Sources**: Current-code review; Dart `HttpClient` redirect behavior.
- **Files**: `Flutter/lib/core/media/media_cache_manager.dart`, `Flutter/lib/core/network/api_service.dart`, `Flutter/lib/shared/widgets/protected_network_image.dart`, `Flutter/test/media_cache_service_test.dart`, `Flutter/test/protected_network_image_test.dart`.
- **Defect**: The persistent device fingerprint is sent to the authenticated JustUS media endpoint and can also be forwarded to the external Cloudflare R2 endpoint through the automatic HTTP redirect. R2 does not need this identifier.
- **Fix**:
  - Keep `Authorization` and `X-Device-Fingerprint` on the initial authenticated request to the JustUS backend, because they are required for session binding.
  - Handle the `302` redirect explicitly in the protected media download flow.
  - Follow the redirect using a separate request to the signed R2 URL without forwarding `Authorization`, `X-Device-Fingerprint` or other backend-specific authentication headers.
  - Preserve the existing signed URL expiration, media caching, download handling and error behavior.
  - Avoid duplicating redirect-handling logic across image and other media download paths.
- **Acceptance**: The JustUS backend receives the required authentication and session-binding headers. The R2 endpoint receives the signed download request without the Bearer token or device fingerprint. A transport-level regression test verifies the headers received by both endpoints during a cross-origin redirect. All existing protected media downloads and cache tests continue working.

### 38.4 Fix backend timeout race and prevent duplicate response attempts (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed by current-code inspection: when the socket timeout fires, the middleware forwards an error without stopping the original asynchronous controller. A controller that finishes after the 504 response can attempt to send another response, triggering `ERR_HTTP_HEADERS_SENT`. The error handler also awaits logging before checking whether the response has already been sent, introducing an additional response-ordering race.
- **Sources**: Current-code review; Node.js HTTP timeout documentation.
- **Files**: `Backend/middleware/timeoutMiddleware.js`, `Backend/middleware/errorHandler.js`, `Backend/utils/misc/controllerUtils.js`, `Backend/app.js`, relevant backend tests.
- **Defect**: Timeout handling does not coordinate the lifecycle of the original request handler with the timeout error response. An asynchronous operation can continue after the timeout and attempt to write to an already completed response. Depending on timing, the normal controller response can also win while the timeout error handler is waiting for its log operation.
- **Fix**:
  - Make timeout handling single-shot and use one consistent socket timeout registration.
  - Introduce request-scoped timeout/abort state so downstream asynchronous work can detect that the request has timed out.
  - Abort supported in-flight operations when the timeout occurs, propagating an `AbortSignal` where the underlying operation supports cancellation.
  - Prevent controllers and asynchronous handlers from attempting to write a response after the request has timed out or the response has already ended.
  - Keep the global error handler safe against already-sent, ended or destroyed responses, including while error logging is asynchronous.
  - Preserve the existing structured `API-TIMEOUT-001` response and request error logging behavior.
  - Do not assume that sending a timeout response automatically cancels database operations or other external side effects.
- **Acceptance**: A deterministic integration test uses a deliberately delayed asynchronous controller and a short timeout to reproduce the race. Exactly one HTTP response is sent, no `ERR_HTTP_HEADERS_SENT` or secondary error-handler invocation occurs, and cancellable work is stopped when the timeout fires. Additional tests verify normal completion before the timeout and correct handling when the response has already been sent.

### 38.5 Do not cache pre-execution validation errors in idempotency responses (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed by current-code inspection. `withIdempotency()` wraps `res.json()` before `validated()` runs on `/login-attempt`. The global error handler also uses `res.status(...).json()`, so validation failures (`API_VALIDATION_001`) are stored in the idempotency cache for 24 hours. Reusing the same key after correcting an invalid payload therefore replays the stale validation error without executing the controller.
- **Sources**: Current-code review.
- **Files**: `Backend/features/auth/auth.routes.js`, `Backend/middleware/idempotencyMiddleware.js`, `Backend/middleware/validateRequest.js`, `Backend/middleware/errorHandler.js`, `Backend/test/auth.routes.test.js`.
- **Defect**: Idempotency keys are consumed by validation failures that occur before the operation starts. A corrected request using the same key receives the cached error instead of being processed.
- **Fix**: Complete request validation before enabling response caching. Preserve idempotency for outcomes produced after the validated operation starts, including the expected `429 SEC_BLOCK_002` lockout response, because the failed-login counter has already been updated.
- **Acceptance**: An invalid request with an idempotency key returns a validation error without consuming that key. Reusing the same key with a corrected payload executes the operation successfully. Replaying a valid request returns the original response without executing it twice. Replaying a lockout response does not increment the failed-login counter again. Add regression tests for all these cases.

### 38.6 Apply custom rate-limit windows consistently across preset rules (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed by current-code inspection. `createIpUserRateLimit()` accepts a custom `windowMs`, but applies it only to the IP rule. Its user rule always uses `DEFAULT_WINDOW_MS`, silently ignoring the caller's custom configuration.
- **Sources**: Current-code review.
- **Files**: `Backend/utils/auth/rateLimitPresets.js`, `Backend/middleware/rateLimit.js`, relevant backend rate-limit tests.
- **Defect**: A custom rate-limit window produces inconsistent behavior: IP limits use the requested duration, while per-user limits continue using the default 60-second window.
- **Fix**: Apply the same configured `windowMs` to both IP and user rules generated by `createIpUserRateLimit()`. Preserve the existing default when no custom value is supplied. Do not change the direct `createCompositeRateLimit()` configuration or existing route-specific limits.
- **Acceptance**: Tests verify that both IP and user buckets use a supplied custom window, that the default remains 60 seconds when omitted, and that each bucket resets at the correct time. Also verify that the existing 30-minute `answerReminder` rule continues to enforce and expire its cooldown correctly.

## Known non-bugs & deliberate test isolation

- **Direct PartnerState method tests** — calling `fetchPartnership()` or `refreshFromRealtime()` is valid in state-unit tests that explicitly test those methods. The issue tracked in 32.x is using such calls to replace a screen or app bootstrap flow.
- **DriveItemScreen preloaded item fixtures** — seeding `DriveState.singleItem` before mounting the detail screen represents the parent-to-detail handoff; the detail screen consumes that selected item rather than owning its initial fetch. Do not remove this setup unless the production ownership of the load changes.
- **RealtimeSyncService unit tests** — configuring the service directly and using mocked feature states is valid for service-level subscription/payload tests. The missing coverage is the separate app-scope integration that verifies `RealtimeSyncScope` provider wiring, callback registration and disposal (32.4, see `docs/fixing-phase-log.md` § Item index).
- **Backend route middleware stubs** — auth/signing middleware may be stubbed in route-focused tests; `security-integration.test.js` is the suite that verifies the real security middleware pipeline. The finding in 34.1 concerns only unconfigured Supabase terminal calls returning success by default.
- **Supabase SQL test structure** — the 21 SQL test files use transactional fixtures, role/JWT setup and explicit `RAISE EXCEPTION` assertions. The static audit found no arbitrary sleep-based synchronization; their runtime execution remains unverified in this audit.
- **Shared media rate-limit bucket (40/user/min for reads, uploads and deletes)** — deliberate, recorded in `docs/audits/media-delete-audit.md` §F-5. Do not "fix" without a product decision.
- **15 MB pre-compression upload cap** — deliberate (phase 5.4).
- **Fingerprint survives logout** — deliberate (phase 10.1); `docs/app/storage-and-caching/doc.md:51,207` is correct.
- **Notification preference is device-level across accounts** — documented in `storage_service.dart:446-452`; distinct from the background-delivery bug archived as 19.7.
- **`debug_` table/function prefix** — deliberate (phase 10.17).
- **Nonce fail-open, `session_is_live` fail-open, orphan-sweep read-failure skip** — accepted decisions #36, #37, #45 in `docs/fixing-phase-log.md`.
- **Authenticated `SECURITY DEFINER` partnership read RPCs** — the live advisor flags `partnership_get_cancellation()` and `partnership_get_pending_invitations()`, but both functions filter through `user_current_id()` (`users.auth_id = auth.uid()`) and return only the caller's own partnership rows; anonymous execution is revoked. Do not revoke without preserving the client flow.
- **Supabase RLS status** — a read-only live catalog query found RLS enabled on all 26 public tables. This does not replace per-policy behavior tests.
- **Unused-index advisor notices** — not treated as removal tasks: low/zero usage on this project's current traffic is not proof an index is dead.
- **Supabase leaked password protection unavailable on the current plan** — The feature cannot be enabled with the project's current Supabase plan. This is a platform/plan limitation, not an application defect. Revisit only if the project upgrades to a plan that supports it.

---

## Not confirmed (do not track as fixes until reproduced)

 · S15 logger stdout before sanitization · S16 pre-relationship moods · S17 crafted `drive_items` key (closed by 17.2)· S19 hosted SQL test privileges · S20 `game_questions` FKs without `ON DELETE`