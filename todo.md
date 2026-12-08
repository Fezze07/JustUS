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

**Test-suite fidelity audit (2026-12-01, branch `dev`)**: static/read-only review of 85 Flutter test files, 27 Backend Jest test files and 21 SQL test files. No tests were executed during this audit. Remaining findings and coverage gaps are tracked in Phase 34; the SQL runner's optional-skip behavior is tracked in 34.5.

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

## Phase 34 — Backend test infrastructure & suite gates (🟡 MEDIUM)

### 34.1 Make unconfigured Supabase mock operations fail closed (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-08, on `dev`)** — `mockSupabase.js` now fails closed: `upsert`, `maybeSingle` and `single` reject with `MOCK-SUPABASE-UNCONFIGURED` unless overridden, and the builder is thenable only when `awaitResult` is supplied, so awaiting an insert/update/delete without an expected result rejects too. Every reachable terminal in `auth.routes.test.js` (installation-id upsert/delete, invite lookups) and `media.routes.test.js` (profile update, drive-item deletes) now configures its result; the `return createQueryBuilder()` fallbacks in `media.routes.test.js`/`security-integration.test.js` stay deliberately unconfigured so an unexpected table/query fails instead of returning a default success. Added `mockSupabase.test.js` covering the four unconfigured terminals and the configured path. · **Verification**: `npx jest --runInBand` in `Backend` (32 suites, 372 tests passed); `npm run lint` 0 errors / 4 pre-existing warnings. · **Residual**: the `adminSupabase.rpc` mock is unchanged; a route that maps the rejection into an already-asserted 500 still passes, and an unexpected table whose terminal is never reached cannot be detected.
- **Sources**: Test-suite audit (F-11); current-code review.
- **Files**: `Backend/test/support/mockSupabase.js:1-57`, `Backend/test/mockSupabase.test.js`, `Backend/test/auth.routes.test.js`, `Backend/test/media.routes.test.js`, `Backend/test/partnership.routes.test.js`, `Backend/test/security-integration.test.js`.
- **Defect**: The shared Supabase fake silently accepts unconfigured query endings, allowing route/security tests to pass when production performs a database operation the test did not explicitly expect.
- **Fix**: Make unconfigured terminal operations (`upsert`, `maybeSingle`, `single`, and equivalent terminal methods) reject or throw by default. Configure the expected result explicitly in each test that reaches the operation; make unexpected table/query usage fail with an actionable message.
- **Acceptance**: An unconfigured terminal call fails the test immediately. Existing route and security tests still pass after every expected query is explicitly configured, and a deliberately unexpected query cannot return a default success.

### 34.2 Check both partnership participants before accepting an invitation (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-08, on `dev`)** — Both `partnership_accept` and the `partnership_guard_status` trigger now reject a `pending → accepted` transition when either participant (sender or recipient) already holds a different `accepted`/`cancelled` row. Because the RPC is `SECURITY INVOKER`, RLS hid the sender's rows from the invitee, so the cross-user predicate lives in a new `private.partnership_active_conflict` (`SECURITY DEFINER`, `STABLE`, non-exposed `private` schema, granted to `authenticated`/`postgres`); both call sites use it. The RPC guard also requires the invitation to be inside the 30-day window so an expired invitation stays a no-op. Added I1c to `rls_partnership_cancellation.test.sql` (A→B pending, C→A accepted by A, then B's RPC and direct UPDATE of A→B both rejected; A ends with exactly one accepted/cancelled row), moved I1b to free senders 9108/9109, added fixture users 9108-9110, and corrected a pre-existing `auth_user_id`→`auth_id` typo in M1. · **Verification**: applied the helper and both functions to the linked remote (`npx supabase db query --remote=lkzkeczogxttloflskex --yes --file …`); the committed `rls_partnership_cancellation.test.sql` failed at I1c before the fix and now passes end-to-end; `node scripts/generate_pgdelta_manifest.js --check` is up to date. · **Residual**: concurrent acceptance is still guarded only by ordinary checks (34.3). The SQL fixtures now provision matching `auth.users` rows, so the suites clear the old `users_auth_id_fkey` failure; running them exposed two unrelated pre-existing defects, tracked as 34.8 (game_questions fixture/index conflicts) and 34.9 (`rls_user_isolation` section E runs as `postgres`).
- **Sources**: current SQL contract and invitation-flow review.
- **Files**: `supabase/schemas/public/functions/partnership_accept.sql:18-27`; `supabase/schemas/public/functions/partnership_guard_status.sql:43-54`; `supabase/schemas/private/functions/partnership_active_conflict.sql`; `supabase/schemas/public/functions/partnership_request.sql:49-57`; `supabase/test/rls_partnership_cancellation.test.sql:1355-1482`.
- **Defect**: A → B can remain pending while C → A is also allowed. A can accept C → A, then B can accept A → B. The second acceptance checks only B, so A can end up in two accepted partnerships. Incoming pending invitations are deliberately allowed, but that does not make an already-paired sender eligible for acceptance.
- **Fix**: Before any pending-to-accepted transition, verify that neither participant in the target row has a different accepted or cancelled partnership. Enforce the rule in the RPC and the status trigger so direct authenticated UPDATEs cannot bypass it. Preserve legitimate multiple incoming pending invitations.
- **Acceptance**: Add a SQL regression reproducing the A → B / C → A sequence. After A accepts C → A, B's attempt to accept A → B is rejected and only one accepted/cancelled partnership can contain A. Verify the same rejection through both the RPC and a direct UPDATE.

### 34.3 Serialize partnership acceptance against concurrent requests (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-08, on `dev`)** — Chose the advisory-lock option over a unique per-member invariant: `private.partnership_active_conflict` is now `LANGUAGE plpgsql`, `VOLATILE` (required so the post-lock `EXISTS` gets a fresh READ COMMITTED snapshot) and takes two transaction-scoped `pg_advisory_xact_lock` calls on the participant ids in ascending order before checking; both `partnership_accept` and the `guard_public_partnerships_status` trigger already call the helper, so no call site changed and no table or index was added. Added `scripts/test-partnership-concurrency.sh` (two parallel `psql` sessions ordered by a `pg_stat_activity` probe, fixture users 9301-9303, cleanup on exit). · **Verification**: reproduced the race on the linked project before the fix (two parallel sessions, both committed, the invitee held two `accepted` rows); applied the helper to the linked remote; the same two-session run then committed one and failed the other with `42501 API-VALIDATION-012`, final state one accepted + one pending; the committed `scripts/test-partnership-concurrency.sh` passed end-to-end against the remote through a temporary `psql`→CLI shim; `rls_partnership_cancellation.test.sql` (I1/I1b/I1c) passed end-to-end against the remote; `node scripts/generate_pgdelta_manifest.js --check` up to date; `bash -n` clean on the new script. · **Residual**: the new script has not run under a real `psql` client (none installed on this host); a shim proxied its `-f`/`-tA -c` calls to the linked project and the fixture rows were removed afterwards. A direct authenticated `UPDATE` racing the RPC for the same row can deadlock (row lock then advisory lock vs. advisory lock then row lock) and is resolved by Postgres aborting one session; two RPCs or two direct `UPDATE`s are serialized. Outgoing-request creation was serialized in 34.4.
- **Sources**: live PostgreSQL catalog and transaction-isolation query.
- **Files**: `supabase/schemas/public/functions/partnership_accept.sql:14-38`; `supabase/schemas/public/functions/partnership_guard_status.sql:43-57`; `supabase/schemas/private/functions/partnership_active_conflict.sql:1-32`; `supabase/schemas/public/tables/partnerships.sql:1-18`; `scripts/test-partnership-concurrency.sh`.
- **Defect**: Two transactions can accept different pending rows for the same invitee. Each checks for another accepted/cancelled row before either transaction commits; because the transactions update different rows, both can pass and commit. The unique constraint on `(user_id_1, user_id_2)` does not prevent this.
- **Fix**: Serialize acceptance by locking a stable per-user/member coordination row before checking and updating, using a deterministic lock order for both participants. Alternatively introduce an equivalent database-enforced invariant that safely covers either participant column and the accepted/cancelled states. Do not rely on an application-side pre-check.
- **Acceptance**: Add a two-session SQL concurrency test that starts acceptance of two different pending invitations for the same member at the same time. Exactly one transaction succeeds; the other receives the documented validation error. Re-run the existing sequential I1/I1b cases.

### 34.4 Serialize outgoing partnership-request creation (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-08, on `dev`)** — Chose a transaction-scoped advisory lock keyed on the sender id over a new uniqueness constraint: a plain unique index cannot express "one active outgoing row per sender" across `pending`/`accepted`/`cancelled` and either participant column, and the 34.3 acceptance path already uses the same advisory-lock namespace. `partnership_request` now calls `pg_advisory_xact_lock(hashtext('public.partnerships'), v_current_user_id)` before the expired-row purge, so the purge/check/insert sequence serializes per sender while different senders still invite the same pending-only recipient. · **Verification**: extended `scripts/test-partnership-concurrency.sh` with scenario B (one sender, two recipients); it failed before the fix (both requests committed, the sender held two pending rows) and passed after the fix (one commit, the other `42501 API-VALIDATION-004`, the sender holds one row; a different sender's request to the same recipient still commits); applied the RPC to the linked remote; `node scripts/generate_pgdelta_manifest.js --check` up to date; `bash -n` clean. `rls_partnership_creation.test.sql` was not run: its A-post asserts `public.partnerships` is empty and the linked project holds one legitimate row, so it is only valid against a fresh database. · **Residual**: the script ran through a temporary `psql`→CLI shim (no real `psql` on this host). A direct authenticated `UPDATE` racing `partnership_request` on the same row can still deadlock (row lock then advisory lock vs. advisory lock then row lock) and Postgres aborts one session, the same narrow mixed-write residual recorded in 34.3; two RPCs from one sender are serialized. Simultaneous mutual invitations (A→B and B→A) are owned by different sender locks, so both pending rows can exist; the first acceptance wins and the other fails with `API-VALIDATION-012`.
- **Sources**: current backend route-to-RPC and live transaction-isolation review.
- **Files**: `supabase/schemas/public/functions/partnership_request.sql:26-61`; `Backend/features/auth/auth.routes.js:132-140`; `Backend/features/auth/auth.controller.js:196-235`; `supabase/schemas/public/tables/partnerships.sql:1-18`; `scripts/test-partnership-concurrency.sh`.
- **Defect**: The request rule prevents a sender from creating another pending request only when an existing row is visible to the check. Concurrent requests for different recipients can both pass under READ COMMITTED; the pair uniqueness constraint does not conflict because the recipient differs.
- **Fix**: Serialize request creation per sender before the existing-state check and INSERT, or add an equivalent database-level uniqueness mechanism that expresses the one-outgoing-pending-request invariant. Keep the intentional ability to receive multiple incoming pending invitations.
- **Acceptance**: Add a concurrent SQL test with one sender and two different recipients. At most one pending outgoing request commits; the other receives the existing partnership-request validation error. Verify different senders can still invite the same unpaired recipient.

### 34.5 Restore an automated test gate and reconcile the archived 8.8 reference (🟡 MEDIUM)
- [x] **Status: ⚠️ PARTIAL (2026-12-08, on `dev`)** — Added `.github/workflows/validate.yml`: the Backend job runs `npm ci`, `npm test` (ESLint + Jest) and `npm run madge:circular`; the Flutter job runs `flutter pub get`, the same hardcoded-string scan as `test-all.sh`, `flutter analyze` and `flutter test`; both trigger on pushes to `main`/`dev` and pull requests to `main`. The SQL job is opt-in behind the `SQL_TESTS_ENABLED` repository variable and runs `scripts/run-sql-tests.sh` with `SQL_REQUIRED=1` against the `SUPABASE_DB_URL` secret, so it stays skipped while no test database is provisioned, as requested. The first CI run on Ubuntu failed six PDF tests because `pdfx` 2.11.1 throws `PlatformNotSupportedException` on Linux even with its native channel mocked, so the Flutter job now runs on `windows-latest` (where `pdfx` is supported) using `bash`. Updated `README.md`, `.agents/skills/testing-implementation/SKILL.md`, and replaced the dangling phase-log `8.8` references (`docs/fixing-phase-log.md:22,179`) with the delivered gate. · **Verification**: `.github/workflows/validate.yml` parsed with `npx js-yaml`; `bash -n` clean on `scripts/test-all.sh` and `scripts/run-sql-tests.sh`; `flutter analyze` clean and `flutter test` 616/616 passed on Windows (`drive_item_screen_test.dart` 9/9); `grep` confirms no dangling `8.8` reference remains outside this item. The workflow has not been re-run on GitHub after moving the Flutter job, and branch protection was not changed. · **Residual**: SQL failures do not block a pull request until the SQL job is enabled and marked required; branch protection/required checks are repository settings, not workflow code. The SQL suite needs a disposable, schema-provisioned database because several tests assert an empty `public.partnerships`.
- **Sources**: `docs/fixing-phase-log.md:22,179`; current workflow and runner review.
- **Files**: `.github/workflows/validate.yml`; `.github/workflows/codeql.yml:1-69`; `scripts/test-all.sh:138-241`; `scripts/run-sql-tests.sh:20-23,92-114`; `docs/fixing-phase-log.md:22,179`.
- **Defect**: Changes can reach the main branch without the repository's Backend, Flutter and SQL regression suites running as an automated required check. The SQL runner can also skip when prerequisites are absent unless SQL_REQUIRED=1 is supplied (covered by this item). The archived phase log points to an active task that is no longer present.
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

### 34.8 Reconcile SQL fixtures with the one-active-game-question index (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed against the remote after the `auth_id` fixture fix. `rls_self_scoped_with_check` seeds two `pending` questions for partnership 9001 (9040/9043) and aborts at the fixture insert; `rls_shared_table_with_check` seeds 9040 as `pending` and section A then inserts 9113 for the same partnership. Both violate `idx_game_questions_one_active_per_partnership` (`supabase/schemas/public/tables/game_questions.sql:28`), added in `801975e` after these tests were written.
- **Sources**: live SQL test run and commit `801975e`.
- **Files**: `supabase/test/rls_self_scoped_with_check.test.sql:85-88`; `supabase/test/rls_shared_table_with_check.test.sql:94-97,160-165`.
- **Defect**: The fixtures assume several active questions can share one partnership, but the later unique partial index allows only one non-`both_answered` row per partnership, so the suites fail before reaching their RLS assertions.
- **Fix**: Mark the pre-existing fixture question as `both_answered` (or otherwise inactive) so only one active question remains per partnership, preserving the write paths each section exercises. Keep a negative assertion that a second active question is still rejected.
- **Acceptance**: Both suites run past the fixture and section A; a duplicate active question for one partnership still raises `23505`.

### 34.9 Fix the missing role switch in rls_user_isolation section E (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed against the remote: after `RESET ROLE` at line 217 the session runs as `postgres` (`rolbypassrls = true`), but section E only sets `request.jwt.claims` and never `SET LOCAL ROLE authenticated`, so the direct `public.users`/`public.user_profiles` reads bypass RLS and the "pending sender row is directly readable" assertion fails.
- **Sources**: live SQL test run and `pg_roles`.
- **Files**: `supabase/test/rls_user_isolation.test.sql:217-237`.
- **Defect**: The section intends to prove a pending counterpart is invisible to the caller, but it executes as the bypassing owner role, so it always sees the row.
- **Fix**: Re-enter `authenticated` before the section E assertions, as sections A–D do, and keep the `v_active_partnership` check.
- **Acceptance**: Section E runs as `authenticated`; the pending counterpart's `users` and `user_profiles` rows stay invisible while `v_active_partnership` reports exactly one accepted row.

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