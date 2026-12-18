# JustUS — Fixing Phase · Master Todo List

> **Purpose**: the live worklist for verified defects. Previously archived closed work is recorded in [`docs/fixing-phase-log.md`](docs/fixing-phase-log.md) (§ Outcome by phase, § Item index, § Decisions of record).
> **This file is tracked and committed with each fix.** Rules for working an item: `.agents/skills/fix-workflow/SKILL.md`.
> **How to use**: tick `[ ]` → `[x]` as you complete an item. Each item lists the source doc(s), target `file:line`, the exact defect, the concrete fix and acceptance criteria.
>
> **Priority tags**:
> - 🔴 `CRITICAL` — breaks core flows or leaks data for real users
> - 🟠 `HIGH` — significant functional defect / security gap
> - 🟡 `MEDIUM` — degraded UX / correctness under specific conditions
> - 🟢 `LOW` — cleanup, dead code, docs, test coverage

**Latest audit baseline (2026-11-24, branch `dev`)**: Flutter analysis clean and **439 tests passed**; `Backend/npm test` **305 passed / 27 suites**, lint 0 errors / 4 warnings; backend syntax and circular-dependency checks passed; duplication scan exited 0 (with reported clones). `npm run validate` could not start in this Windows PowerShell environment because `bash` is unavailable. SQL scripts were not run locally (no `bash` or `psql`); read-only checks against the linked Supabase project are documented in the audit. The Android debug build did not complete with the installed JDK 26; a build on the CI's JDK 21 and a signed release build remain unverified.

---

## Phase 0 — Ground truth & safety net

- [ ] **0.1 Re-run the baseline before touching anything**
  - Commands: `cd Flutter && flutter analyze && flutter test`; `cd Backend && npm test && npm run check && npm run madge:circular`; root `npm run scan:duplicates`.
  - `npm run validate` currently stops before checks on this Windows host because it invokes `bash`; SQL tests were not run locally.
  - Acceptance: the baseline is reproducible in the chosen CI environment, including SQL tests, and any runner limitations are resolved or documented.

- [ ] **0.2 Confirm the migration/apply path before any SQL item**
  - `supabase/schemas/**` is the source of truth; there are no tracked migrations. Applying a schema change means `npx supabase@3.5.0 db query --remote --yes --file <script>.sql` (fix-workflow §1.9).
  - Acceptance: the linked project is reachable, or every Phase 21 item is explicitly left `Unverified` with the query that still needs to run.

# Phase 45 — Final Onboarding Implementation

> Source plan: `onboarding_implementations.md` (sections cited per item). This phase expands the plan's proposed 45.1–45.14 into atomic, independently verifiable items. Work in dependency order; each DB item must also be applied to the linked remote Supabase project (`supabase/schemas/**` is the source of truth, no tracked migrations).


### 45.1 Add `profile_onboarding_completed_at` to `user_profiles` (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-18, on `dev`)** — Added nullable `profile_onboarding_completed_at timestamp with time zone DEFAULT NULL` to `public.user_profiles` (`supabase/schemas/public/tables/user_profiles.sql:8`), leaving existing RLS policies/grants unchanged and adding no backfill. Updated the schema column list (`docs/supabase/schema/doc.md:50`) and profile-settings column lists (`docs/features/profile-settings/doc.md:150,306`). Applied to the linked remote Supabase project (`lkzkeczogxttloflskex`) with `npx -y supabase@3.6.0 db query --remote --yes --file ...` · **Verification**: remote `information_schema.columns` query returned `column_name=profile_onboarding_completed_at`, `data_type=timestamp with time zone`, `is_nullable=YES`, `column_default=null`; `node scripts/db/generate_pgdelta_manifest.js --check` → `pgdelta manifest is up to date` · **Residual**: no backfill added intentionally (no real users); existing SQL test suite was not executed locally, and runtime/behavioral coverage for the column is tracked in 45.9.
- **Sources**: `onboarding_implementations.md` §2.1, §12 (item 45.1).
- **Files**: `supabase/schemas/public/tables/user_profiles.sql:1-12`.
- **Defect**: `user_profiles` stores `display_name` and `profile_pic_url` but no completion marker for personal onboarding; post-auth routing cannot distinguish a user who has never configured their profile.
- **Fix**:
  1. Add `profile_onboarding_completed_at TIMESTAMPTZ NULL DEFAULT NULL` to `user_profiles`.
  2. Keep existing RLS policies and grants unchanged; the column must not be tied to partnership lifecycle and must not be cleared when the user changes partnership.
  3. Do not add a backfill (no real users currently exist).
  4. Apply the schema change to the linked Supabase project.
- **Acceptance**: new column exists as nullable timestamptz with default NULL; changing/removing a partnership does not reset it; existing SQL tests still pass; remote schema matches the local schema file.

### 45.2 Add individual couple onboarding timestamps to `partnerships` (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-18, on `dev`)** — Added `couple_onboarding_user_1_completed_at` and `couple_onboarding_user_2_completed_at` (`timestamp with time zone DEFAULT NULL`) to `public.partnerships` (`supabase/schemas/public/tables/partnerships.sql:13-14`), mapped to `user_id_1`/`user_id_2`, with no shared timestamp and no backfill. Documented in `docs/supabase/schema/doc.md:77-78` and `docs/features/partnership/doc.md:61`. Applied to the linked remote Supabase project (`lkzkeczogxttloflskex`) with `npx -y supabase@3.6.0 db query --remote --yes --file ...` · **Verification**: remote `information_schema.columns` query returned both columns as nullable `timestamp with time zone` with `column_default=null` and returned no third shared timestamp; `node scripts/db/generate_pgdelta_manifest.js --check` → `pgdelta manifest is up to date` · **Residual**: no backfill intentionally (no real users); existing SQL test suite not executed locally, behavioral/default/restore/delete assertions tracked in 45.9.
- **Sources**: `onboarding_implementations.md` §2.2, §12 (item 45.1).
- **Files**: `supabase/schemas/public/tables/partnerships.sql:1-22`.
- **Defect**: `partnerships` has no per-partner onboarding completion timestamps, so the system cannot identify which partner confirmed the shared values.
- **Fix**:
  1. Add `couple_onboarding_user_1_completed_at TIMESTAMPTZ NULL DEFAULT NULL` and `couple_onboarding_user_2_completed_at TIMESTAMPTZ NULL DEFAULT NULL`.
  2. Map `user_1` to `partnerships.user_id_1` and `user_2` to `partnerships.user_id_2`.
  3. Do not add a shared couple-onboarding timestamp or backfill; a restored partnership keeps its row and timestamps, a deleted partnership loses them with the row, a new partnership starts with both NULL.
  4. Apply the schema change to the linked Supabase project.
- **Acceptance**: both columns exist with correct defaults; new partnership has both NULL; restore preserves values; row deletion removes them; no third shared timestamp exists; existing SQL tests still pass.

### 45.3 Extend `v_active_partnership` with both couple onboarding timestamps (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-18, on `dev`)** — Appended `p.couple_onboarding_user_1_completed_at` and `p.couple_onboarding_user_2_completed_at` to `v_active_partnership` (`supabase/schemas/public/views/v_active_partnership.sql:16-17`), preserving all existing columns in their original order, `security_invoker=true` and the existing revoke/grant setup. Updated documentation in `docs/supabase/schema/doc.md:175`, `docs/supabase/database-logic/doc.md:13,17` and `docs/features/partnership/doc.md:61,64,131`. Applied to the linked remote Supabase project (`lkzkeczogxttloflskex`) with `CREATE OR REPLACE VIEW` via `npx -y supabase@3.6.0 db query --remote --yes --file ...` · **Verification**: remote `information_schema.columns` query returned 11 columns in order: 9 existing fields plus both onboarding timestamps as `timestamp with time zone` at positions 10 and 11; `node scripts/db/generate_pgdelta_manifest.js --check` → `pgdelta manifest is up to date` · **Residual**: view behavioral live-member query and authorization/RLS assertions are covered by 45.9; no other onboarding columns were added.
- **Sources**: `onboarding_implementations.md` §2.3, §12 (item 45.1).
- **Files**: `supabase/schemas/public/views/v_active_partnership.sql:1-30`.
- **Dependencies**: 45.2.
- **Defect**: the view exposes `partnership_id`, `status`, `anniversary_date`, `couple_emojis`, partner fields and `user_id_a`/`user_id_b` but not the two onboarding timestamps; Flutter cannot determine the current user's or partner's timestamp from one fetch.
- **Fix**:
  1. Add `p.couple_onboarding_user_1_completed_at` and `p.couple_onboarding_user_2_completed_at` to the view's `SELECT`.
  2. Preserve every existing field (`partnership_id`, `anniversary_date`, `couple_emojis`, `partner_id`, `partner_display_name`, `partner_profile_pic_url`, `user_id_a`, `user_id_b`) and the existing `security_invoker=true`/grant setup.
  3. Do not add other onboarding columns.
  4. Apply the schema change to the linked Supabase project.
- **Acceptance**: selecting the view as an accepted member returns all existing fields plus both timestamps; anonymous/non-member access behavior is unchanged; Flutter can map `user_id_a`/`user_id_b` to the current user and partner.

### 45.4 Add `profile_update_display_name(p_display_name)` RPC (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-18, on `dev`)** — Added `public.profile_update_display_name(p_display_name text)` as `SECURITY INVOKER` with `search_path = public` (`supabase/schemas/public/functions/profile_update_display_name.sql:1-26`): resolves the caller with `public.user_current_id()`, raises `API-VALIDATION-003` / SQLSTATE `42501` when null, and updates only `user_profiles.display_name` on the caller's row (missing profile row is a no-op). Revoked from `PUBLIC`/`anon`, granted to `authenticated`/`postgres`/`service_role`; added to both authenticated allowlists in `supabase/test/rpc_execute_grants.test.sql:78,109`. Documented in `docs/supabase/schema/doc.md:223`, `docs/supabase/database-logic/doc.md:218-228` and `docs/features/profile-settings/doc.md:153`. Applied to the linked remote Supabase project (`lkzkeczogxttloflskex`) with `npx -y supabase@3.6.0 db query --remote --yes --file ...` · **Verification**: transactional remote test (fixtures 9401/9402, `SET LOCAL ROLE authenticated` + JWT sub 9401) returned no assertion error: caller name became `Alice Updated`, user 9402 stayed `Bob`, other profile columns unchanged, and anon/authenticated/service_role grants matched; `npx -y supabase@3.6.0 db query --remote --yes --file supabase/test/rpc_execute_grants.test.sql` → `rpc-execute-grants: passed (...)`; `node scripts/db/generate_pgdelta_manifest.js --check` → `pgdelta manifest is up to date` · **Residual**: Flutter still writes `user_profiles` directly until 45.12; the table's existing `set_public_user_profiles_updated_at` trigger still stamps `updated_at` on the RPC update; broader authorization/rollback assertions are tracked in 45.9.
- **Sources**: `onboarding_implementations.md` §3.1, §12 (item 45.2).
- **Files**: new `supabase/schemas/public/functions/profile_update_display_name.sql`; `supabase/test/rpc_execute_grants.test.sql`.
- **Defect**: display-name changes go through a direct `user_profiles` UPDATE in `Flutter/lib/features/settings/user_repository.dart:48-55`; the plan requires a single RPC responsible for the authenticated user's display name.
- **Fix**:
  1. Create `public.profile_update_display_name(p_display_name text)` following the existing RPC pattern (`partnership_accept.sql`): `public.user_current_id()` identifies the caller; update only `user_profiles.display_name` for that caller's row; reject unauthenticated callers/no-op if no profile row; no other columns.
  2. Restrict execution like existing RPCs (`REVOKE ALL FROM PUBLIC, anon`; `GRANT EXECUTE TO authenticated, postgres, service_role`).
  3. Add the function to the authenticated client-RPC allowlist in `supabase/test/rpc_execute_grants.test.sql`.
  4. Apply the function to the linked Supabase project.
- **Acceptance**: an authenticated user updates only their own `display_name`; anon and other users cannot modify the row; no other `user_profiles` column changes; grant matrix SQL test passes; function exists remotely.

### 45.5 Add `profile_complete_onboarding(p_display_name)` RPC (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §3.1, §12 (item 45.2).
- **Files**: new `supabase/schemas/public/functions/profile_complete_onboarding.sql`; `supabase/test/rpc_execute_grants.test.sql`; depends on 45.1 and 45.4.
- **Dependencies**: 45.1, 45.4.
- **Defect**: no atomic operation completes personal onboarding; separate name update and timestamp write could leave partial completion.
- **Fix**:
  1. Create `public.profile_complete_onboarding(p_display_name text)` that calls `public.profile_update_display_name(p_display_name)` and then sets `profile_onboarding_completed_at = COALESCE(profile_onboarding_completed_at, now())` for the authenticated user's row in the same transaction.
  2. If either operation fails, no partial completion is recorded.
  3. Restrict execution and update the grant matrix test as in 45.4.
  4. Apply the function to the linked Supabase project.
- **Acceptance**: success atomically updates display name and timestamp; repeated completion preserves the original timestamp (COALESCE); a forced failure of the name update rolls back the timestamp; anon denied; only the caller's row changes; grant matrix passes.

### 45.6 Add `partnership_update_couple_emojis(p_partnership_id, p_couple_emojis)` RPC (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §3.2, §12 (item 45.3).
- **Files**: new `supabase/schemas/public/functions/partnership_update_couple_emojis.sql`; `Flutter/lib/features/partnership/partnership_repository.dart:157-164`; `supabase/test/rpc_execute_grants.test.sql`.
- **Defect**: couple emojis are currently written by a direct `partnerships` UPDATE (`partnership_repository.dart:157-164`); no RPC enforces membership/status for this field.
- **Fix**:
  1. Create `public.partnership_update_couple_emojis(p_partnership_id integer, p_couple_emojis text)` using `public.user_current_id()`: verify the caller is a member of the partnership and that `status = 'accepted'`; update only `partnerships.couple_emojis` on that row; reject non-members and non-accepted partnerships.
  2. Never modify membership (`user_id_1`/`user_id_2`), `status`, cancellation fields, dates or timestamps.
  3. Restrict execution and update the grant matrix test as in 45.4.
  4. Apply the function to the linked Supabase project.
- **Acceptance**: an accepted member updates only `couple_emojis`; all other columns remain unchanged; strangers, pending/cancelled partnerships and anon are rejected; subsequent calls remain allowed; grant matrix passes.

### 45.7 Add `partnership_update_anniversary_date(p_partnership_id, p_anniversary_date)` RPC (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §3.3, §12 (item 45.3).
- **Files**: new `supabase/schemas/public/functions/partnership_update_anniversary_date.sql`; `Flutter/lib/features/partnership/partnership_repository.dart:128-154`; `supabase/test/rpc_execute_grants.test.sql`.
- **Defect**: the anniversary date is currently written by a direct `partnerships` UPDATE (`partnership_repository.dart:128-154`); no RPC enforces membership/status for this field.
- **Fix**:
  1. Create `public.partnership_update_anniversary_date(p_partnership_id integer, p_anniversary_date date)` using `public.user_current_id()`: verify membership and `status = 'accepted'`; update only `partnerships.anniversary_date` on that row; reject strangers and non-accepted partnerships.
  2. Never modify membership, status, cancellation fields, emojis or timestamps.
  3. Restrict execution and update the grant matrix test as in 45.4.
  4. Apply the function to the linked Supabase project.
- **Acceptance**: an accepted member updates only `anniversary_date`; all other columns remain unchanged; strangers, non-accepted partnerships and anon are rejected; grant matrix passes.

### 45.8 Add `partnership_complete_onboarding(p_partnership_id, p_couple_emojis, p_anniversary_date)` RPC (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §3.4, §12 (item 45.4).
- **Files**: new `supabase/schemas/public/functions/partnership_complete_onboarding.sql`; `supabase/test/rpc_execute_grants.test.sql`; depends on 45.2, 45.6 and 45.7.
- **Dependencies**: 45.2, 45.6, 45.7.
- **Defect**: no composite RPC saves shared emojis/anniversary and records the caller's individual couple onboarding confirmation atomically.
- **Fix**:
  1. Create `public.partnership_complete_onboarding(p_partnership_id integer, p_couple_emojis text, p_anniversary_date date)`.
  2. Identify the caller with `public.user_current_id()`; verify membership in the partnership and `status = 'accepted'`; reject otherwise.
  3. Call `public.partnership_update_couple_emojis(p_partnership_id, p_couple_emojis)` and `public.partnership_update_anniversary_date(p_partnership_id, p_anniversary_date)` so shared-field logic is not duplicated; all calls execute in the same transaction.
  4. Set only the caller's timestamp with `COALESCE(existing, now())`: `user_id_1` updates `couple_onboarding_user_1_completed_at`, `user_id_2` updates `couple_onboarding_user_2_completed_at`; never modify the other partner's timestamp, membership, status or cancellation fields.
  5. Restrict execution and update the grant matrix test as in 45.4.
  6. Apply the function to the linked Supabase project.
- **Acceptance**: `user_id_1` confirmation sets only user_1's timestamp; `user_id_2` confirmation sets only user_2's timestamp; a second confirmation or later change does not overwrite either original timestamp; unauthorized/non-accepted callers are rejected; failure inside either internal RPC rolls back emojis, anniversary and timestamp together; grant matrix passes.

### 45.9 Add SQL tests for onboarding schema, RPCs, permissions and rollback (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §11 (Database), §12 (item 45.5).
- **Files**: new `supabase/test/onboarding_complete.test.sql` (transaction `BEGIN`/`ROLLBACK` pattern like existing tests); update `supabase/test/rpc_execute_grants.test.sql` only if not already covered by 45.4–45.8.
- **Dependencies**: 45.1–45.8.
- **Defect**: there is no SQL coverage for the onboarding columns, view fields, RPC authorization, independent partner timestamps or rollback behavior.
- **Fix**:
  1. Add transactional SQL tests covering: nullable column defaults; `profile_update_display_name`; atomic personal completion and COALESCE timestamp preservation; emoji RPC; anniversary RPC; composite RPC calling both internal RPCs; `user_id_1`/`user_id_2` timestamp isolation; second confirmation and later edits not rewriting timestamps; stranger/non-accepted/anon rejection; full rollback when an internal operation fails; updated view fields; restored/deleted/new partnership timestamp behavior.
  2. Run the SQL test file against the linked Supabase database and record the command/result.
- **Acceptance**: the new SQL test file passes remotely with rollback leaving no test rows; each timestamp-isolation and rollback assertion fails if the corresponding RPC behavior regresses. Label live SQL execution `Unverified — needs linked Supabase credentials` until run.

### 45.10 Add `profileOnboardingCompletedAt` to `User` and profile queries (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §4.1, §12 (item 45.6).
- **Files**: `Flutter/lib/features/auth/auth_models.dart:5-88`; `Flutter/lib/features/settings/user_repository.dart:11-46`.
- **Dependencies**: 45.1.
- **Defect**: `User` has no personal onboarding timestamp (`auth_models.dart:11-23`) and both profile queries select only `display_name, profile_pic_url, partnership_code` (`user_repository.dart:15,34`), so routing and state cannot read the new column.
- **Fix**:
  1. Add `DateTime? profileOnboardingCompletedAt` to `User` constructor, `fromJson`, `toJson`, `toCacheJson` and `copyWith`.
  2. Parse the `user_profiles(profile_onboarding_completed_at)` field from the joined profile (null when missing).
  3. Add `profile_onboarding_completed_at` to the `user_profiles(...)` select in both `fetchProfileByAuthId` and `fetchProfile`.
- **Acceptance**: `fetchProfile` returns the timestamp when set and null when NULL; JSON/cache round-trips preserve it; `copyWith` updates it; existing `User` tests still pass and new focused model tests cover the field.

### 45.11 Add couple onboarding timestamps to `PartnershipResponse` (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §4.2, §12 (item 45.6).
- **Files**: `Flutter/lib/features/partnership/partnership_models.dart:10-81`.
- **Dependencies**: 45.3.
- **Defect**: `PartnershipResponse` does not expose the two individual onboarding timestamps; its `copyWith` (`partnership_models.dart:60-80`) also drops `userIdA`/`userIdB`, which would lose the identity mapping used to choose timestamps.
- **Fix**:
  1. Add `coupleOnboardingUser1CompletedAt` and `coupleOnboardingUser2CompletedAt` (`DateTime?`) to constructor, `fromJson` (parse `couple_onboarding_user_1_completed_at` / `couple_onboarding_user_2_completed_at`) and `copyWith`.
  2. Preserve all existing fields, including `userIdA`/`userIdB`, partner info, anniversary and emojis, in `copyWith`.
  3. Do not introduce a shared `coupleOnboardingCompletedAt` field.
- **Acceptance**: `fromJson` parses both timestamps; `copyWith` preserves user A/B ids and both timestamps while allowing updates; no shared timestamp field exists; focused model tests pass.

### 45.12 Replace direct display-name update with RPCs in `UserRepository` (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §4.3, §12 (item 45.6).
- **Files**: `Flutter/lib/features/settings/user_repository.dart:48-55`; depends on 45.5 and 45.10.
- **Dependencies**: 45.4, 45.5, 45.10.
- **Defect**: `UserRepository.updateDisplayName` writes `user_profiles` directly (`user_repository.dart:48-55`) and there is no repository method for completing personal onboarding.
- **Fix**:
  1. Change `updateDisplayName(String displayName)` to call `sbClient.rpc('profile_update_display_name', params: {'p_display_name': displayName})` inside the existing `withUser`/result wrapper.
  2. Add `completeProfileOnboarding(String displayName)` calling `sbClient.rpc('profile_complete_onboarding', params: {'p_display_name': displayName})` and returning `ResultWrapper<void>`.
  3. Remove the direct `user_profiles` UPDATE path.
- **Acceptance**: repository tests assert both RPC names/params; no `.from('user_profiles').update` remains for display name (grep); errors surface as `ResultWrapper` failures without partial success.

### 45.13 Route anniversary updates through `partnership_update_anniversary_date` (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §4.4, §12 (item 45.6).
- **Files**: `Flutter/lib/features/partnership/partnership_repository.dart:128-154`.
- **Dependencies**: 45.7.
- **Defect**: `updateAnniversaryDate` writes directly to `partnerships` (`partnership_repository.dart:152-153`).
- **Fix**:
  1. Replace the direct table UPDATE with `sbClient.rpc('partnership_update_anniversary_date', params: {'p_partnership_id': partnershipId, 'p_anniversary_date': AppDateUtils.formatToYMD(date)})`, keeping explicit failure when no active partnership/id exists.
  2. After a successful update, invalidate the partnership cache and ensure subsequent reads/refresh use the updated `v_active_partnership` values.
- **Acceptance**: repository test asserts the RPC name/params; no direct `partnerships` update remains for anniversary; cache invalidation occurs; state reads reflect the new date; failure propagates without claiming success.

### 45.14 Route couple emoji updates through `partnership_update_couple_emojis` (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §4.4, §12 (item 45.6).
- **Files**: `Flutter/lib/features/partnership/partnership_repository.dart:157-164`.
- **Dependencies**: 45.6.
- **Defect**: `updateCoupleEmojis` writes directly to `partnerships` (`partnership_repository.dart:161-162`).
- **Fix**:
  1. Replace the direct table UPDATE with `sbClient.rpc('partnership_update_couple_emojis', params: {'p_partnership_id': partnershipId, 'p_couple_emojis': emojis})` using the existing `withPartnership` helper.
  2. After a successful update, invalidate the partnership cache and ensure subsequent reads/refresh use the updated `v_active_partnership` values.
- **Acceptance**: repository test asserts the RPC name/params; no direct `partnerships` update remains for emojis; cache invalidation occurs; updated emojis are returned on the next fetch; failure propagates.

### 45.15 Add `PartnershipRepository.completeCoupleOnboarding` RPC call (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §4.4, §12 (item 45.6).
- **Files**: `Flutter/lib/features/partnership/partnership_repository.dart` (add method near the update methods).
- **Dependencies**: 45.8, 45.11.
- **Defect**: no repository method calls the composite `partnership_complete_onboarding` RPC or refreshes the partnership model/timestamps after confirmation.
- **Fix**:
  1. Add a method (e.g. `completeCoupleOnboarding({required int partnershipId, required String coupleEmojis, required DateTime anniversaryDate})`) returning `ResultWrapper<void>` and calling `sbClient.rpc('partnership_complete_onboarding', params: {'p_partnership_id': partnershipId, 'p_couple_emojis': coupleEmojis, 'p_anniversary_date': AppDateUtils.formatToYMD(anniversaryDate)})`.
  2. Invalidate partnership cache after the call and ensure the refreshed `v_active_partnership` response (including the caller's timestamp) is loaded by the caller/state.
- **Acceptance**: repository test asserts the RPC name and all three params; cache invalidated; next `getPartnership()` returns updated emojis, anniversary and caller timestamp while partner timestamp is unchanged; failure returns an error and refreshes state without false success.

### 45.16 Align `ProfileState`/`ProfileScreen` with RPC-backed writes and onboarding completion (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §4, §5, §12 (item 45.7).
- **Files**: `Flutter/lib/features/settings/profile_state.dart:134-198`; `Flutter/lib/features/settings/screens/profile_screen.dart:177-189,238,431-451`.
- **Dependencies**: 45.10, 45.12, 45.13, 45.14, 45.15.
- **Defect**: profile edits currently go through repository methods that wrote tables directly, and `ProfileState` has no method that completes personal onboarding and persists the new timestamp in memory/cache.
- **Fix**:
  1. Add `ProfileState.completeProfileOnboarding(String displayName)` that calls `UserRepository.completeProfileOnboarding`, and on success updates the cached `User` (`displayName` and `profileOnboardingCompletedAt`) and `StorageService` user profile cache; on failure leaves state/cache unchanged.
  2. Verify `ProfileState.updateDisplayName`, `updateAnniversaryDate` and `updateCoupleEmojis` use the RPC-backed repository methods and update local state/cache only after success (do not clear onboarding timestamps).
  3. Remove or gate any remaining direct table-write path used by `ProfileScreen`; future edits use the same RPCs.
- **Acceptance**: after a successful edit, local state/cache and DB agree and no onboarding timestamp is cleared; a failed edit leaves previous values intact; grep shows no Flutter direct writes to `user_profiles`/`partnerships` for display name, emojis or anniversary; focused state/screen tests pass.

### 45.17 Decouple notification technical init from OS permission prompts (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §6, §12 (item 45.8).
- **Files**: `Flutter/lib/core/notifications/notification_service.dart:40-42,110-160,369-381`; `Flutter/lib/main.dart:32`.
- **Defect**: `NotificationService.init()` automatically calls `_requestRemoteNotificationPermission()` (`notification_service.dart:41`) and `initLocalNotifications()` calls Android `requestNotificationsPermission()` (`notification_service.dart:155`); iOS `DarwinInitializationSettings` defaults can also trigger a prompt during initialization. OS permission is requested during app startup instead of only when the user enables notifications.
- **Fix**:
  1. Remove the automatic permission request from `init()` and local notification initialization.
  2. Configure Darwin initialization settings so initialization does not request alert/badge/sound permission automatically; keep FCM/local technical setup, channel creation and foreground handlers intact.
  3. Keep background handler initialization (`main.dart:32`) non-prompting.
  4. Leave an explicit permission-request API for item 45.19.
- **Acceptance**: cold app launch, splash/login and background handler initialization show no OS notification permission prompt on Android or iOS; technical notification initialization and foreground handling still work; tests/mocks assert `init` does not invoke permission requests.

### 45.18 Default `StorageService.getNotificationsEnabled()` to false (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §6, §12 (item 45.8).
- **Files**: `Flutter/lib/core/local_storage/storage_service.dart:416-422`.
- **Defect**: `getNotificationsEnabled()` returns `prefs.getBool(...) ?? true` (`storage_service.dart:419`), so a fresh install enables notifications automatically.
- **Fix**:
  1. Change the fallback from `true` to `false`.
  2. Preserve any explicitly stored value for existing installations.
- **Acceptance**: fresh storage returns false; stored `true`/`false` values are returned unchanged; focused storage test passes.

### 45.19 Add shared permission-aware notification enable flow for onboarding and ProfileScreen (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §6, §12 (item 45.8).
- **Files**: `Flutter/lib/core/notifications/notification_service.dart`; `Flutter/lib/features/settings/screens/profile_screen.dart:78-137`; new onboarding screen (45.20).
- **Dependencies**: 45.17, 45.18.
- **Defect**: `ProfileScreen._onNotificationsChanged` saves and syncs the toggle without checking/requesting OS permission (`profile_screen.dart:78-127`), and there is no shared helper for the onboarding toggle.
- **Fix**:
  1. Add a shared notification-service method that, when enabling notifications, checks OS permission state and requests permission only on user action; returns granted/denied on Android/iOS and treats supported desktop/web per existing `effectivelyEnabled` semantics.
  2. Implement the shared flow used by both `ProfileScreen` and Personal Onboarding: on toggle ON → request permission → if granted save ON and sync backend; if denied keep/set toggle OFF and do not activate notifications or sync ON.
  3. Preserve `ProfileScreen` existing cooldown, retry-after and rollback behavior; use the same flow in onboarding.
- **Acceptance**: enabling with granted permission persists ON and syncs backend; denying permission leaves storage OFF, toggle OFF and no backend activation; repeat toggle works; both `ProfileScreen` and onboarding use the same helper; focused tests pass.

### 45.20 Implement Personal Onboarding screen (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §5, §11 (Personal Onboarding), §12 (item 45.9).
- **Files**: new `Flutter/lib/features/onboarding/screens/personal_onboarding_screen.dart` (and localization strings as needed); reuses `ProfileState`, `MediaPickerService` (`Flutter/lib/shared/utils/ui/media_picker_service.dart`), `PhotoCropScreen` (`Flutter/lib/shared/widgets/photo_crop_screen.dart`), R2 upload, `LanguageProvider` (`Flutter/lib/core/localization/language_provider.dart`), `ThemeProvider` (`Flutter/lib/core/theme/theme_provider.dart`), notification flow (45.19).
- **Dependencies**: 45.10, 45.16, 45.19.
- **Defect**: no dedicated personal onboarding screen exists; a new user cannot configure the required personal fields and complete personal onboarding atomically.
- **Fix**:
  1. Build the screen with only: generic welcome message, prefilled editable display name, optional profile photo (existing picker/crop/upload flow, empty avatar/placeholder when absent), language selector, Light/Dark theme selector, and notifications ON/OFF toggle using 45.19. No other preferences.
  2. Continue button order: validate name → save language/theme → if notifications enabled save their state (permission flow) → upload selected photo → call `profile_complete_onboarding(p_display_name)` via state/repository → on success navigate to Couple Onboarding.
  3. On any required-step failure, do not mark onboarding complete and do not advance; show the error.
- **Acceptance**: name is prefilled and editable; photo optional; language/theme saved; notifications OS permission requested only when toggle enabled and denied returns toggle OFF; save failure leaves personal onboarding incomplete; successful Continue advances to phase 2; widget tests cover these cases.

### 45.21 Implement Couple Onboarding screen (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §7.1-7.4, §11 (Couple Onboarding), §12 (item 45.10).
- **Files**: new `Flutter/lib/features/onboarding/screens/couple_onboarding_screen.dart`; reuse `EmojiPickerSheet` (`Flutter/lib/features/mood/widgets/emoji_picker_sheet.dart`) and existing date picker components; state/repository from 45.15.
- **Dependencies**: 45.11, 45.15, 45.16.
- **Defect**: no couple onboarding screen exists; users cannot identify their role in the partnership, recover shared values saved by the other partner, or confirm individually.
- **Fix**:
  1. Receive `PartnershipResponse`; compare `AuthState.userId` with `userIdA`/`userIdB` to select the current user's timestamp and partner timestamp. If the current user's timestamp is NULL, completion is required.
  2. Top area shows current user name/photo and partner name/photo; use an empty avatar when a photo is missing (never require photos).
  3. Center area reuses emoji picker and anniversary picker; prefill from the view's saved `couple_emojis`/`anniversary_date`.
  4. If partner timestamp is non-null, show the dynamic localized message with the partner's display name (e.g. “Federico ha già inserito questi valori. Procedi se sono corretti.”); if partner timestamp is NULL, show saved values without that message.
  5. Confirm calls the repository/state method backed by `partnership_complete_onboarding`; on success navigate to Success Screen; never modify the partner's timestamp; on failure stay on the screen and show the error.
- **Acceptance**: correct identification for `user_id_1`/`user_id_2`; empty avatars when no photo; prefilled emoji/anniversary; dynamic partner message only when partner completed; confirm without changes and with edits both succeed; offline partner returning the next day recovers previous values; each partner's individual timestamp is set correctly; widget tests pass.

### 45.22 Extend Realtime partnership refresh to update `PartnerState` and couple onboarding controls (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §8, §12 (item 45.11).
- **Files**: `Flutter/lib/core/realtime/realtime_sync_service.dart:37-61,73-84,150-159`; `Flutter/lib/core/realtime/refetch_realtime_handler.dart`; `Flutter/lib/features/partnership/partner_state.dart:44-57`; `Flutter/lib/features/settings/profile_state.dart:205-245`; couple onboarding screen (45.21).
- **Dependencies**: 45.11, 45.21.
- **Defect**: the optimized metadata-only partnership path (`realtime_sync_service.dart:50-53`) only calls `ProfileState.refreshFromRealtime()` and returns before refreshing `PartnerState`/`AuthState`, so the `PartnershipResponse` used by the couple screen is stale and emojis/anniversary/timestamps/message do not update live.
- **Fix**:
  1. Extend the optimized refetch branch to refresh `PartnerState` (updated `v_active_partnership` including both timestamps), align `AuthState`/`ProfileState` and invalidate the partnership cache as needed; use the existing `RefetchRealtimeHandler` dedupe/debounce, no second Realtime infrastructure.
  2. Ensure the couple onboarding screen listens to the refreshed partnership state and immediately replaces emoji/anniversary/timestamp-derived UI (including showing the partner-completed message when the partner timestamp becomes non-null); DB values overwrite local unsaved control edits.
  3. Keep `ProfileState` and partnership cache coherent with the refreshed values.
- **Acceptance**: when partner A modifies/confirms values while user B is on the couple screen, B's emojis, anniversary, timestamps and informational message update without leaving/reopening; local unsaved edits are overwritten by latest DB values; ProfileState/cache match; focused realtime/state/widget tests pass.

### 45.23 Add onboarding routes to `AppRoutes` and `generateAppRoute` (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §9 (Nuove route), §12 (item 45.12).
- **Files**: `Flutter/lib/core/navigation/app_routes.dart`; `Flutter/lib/main.dart:93-108`.
- **Dependencies**: 45.20, 45.21, 45.28.
- **Defect**: `AppRoutes` and `generateAppRoute` only expose splashes/login/register/reset/change/localization/partner/mainShell/driveItem; the three onboarding destinations cannot be navigated.
- **Fix**:
  1. Add `AppRoutes.onboardingProfile`, `onboardingCouple`, `onboardingComplete` constants (e.g. `/onboarding/profile`, `/onboarding/couple`, `/onboarding/complete`).
  2. Map them in `generateAppRoute` to the Personal, Couple and Success screens respectively, preserving existing routes.
- **Acceptance**: each new route constant resolves to the correct screen in `generateAppRoute`; existing route tests still pass; new route tests cover all three.

### 45.24 Extend centralized post-auth resolver with onboarding checks and safe error handling (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §9 (Ordine dei controlli), §11 (Navigazione), §12 (item 45.12).
- **Files**: `Flutter/lib/shared/utils/auth/auth_navigation_utils.dart:6-40`; callers `login_screen.dart:148`, `reset_password_screen.dart:122`, `splash_screen.dart:46`.
- **Dependencies**: 45.10, 45.11, 45.23.
- **Defect**: `_resolvePostAuthRoute` only checks login/partnership and returns partner or MainShell (`auth_navigation_utils.dart:6-20`); it swallows partnership fetch errors (`catch (_) {}` line 17), so incomplete onboarding is never detected and fetch failures can be misrouted.
- **Fix**:
  1. Implement the order in `determinePostAuthRouteName` (and map the new routes in `determinePostAuthDestination`): 1) not authenticated → Login; 2) no accepted partnership → Partner; 3) `profile_onboarding_completed_at` is NULL → Personal Onboarding; 4) current user's individual couple timestamp is NULL (select user_1 or user_2 using `userIdA`/`userIdB`) → Couple Onboarding; 5) otherwise MainShell.
  2. Fetch/load the authenticated user's profile timestamp and accepted partnership explicitly; do not treat a fetch error as missing onboarding completion — propagate/handle the error at the caller so the user is not wrongly routed to an onboarding screen.
- **Acceptance**: resolver tests cover every branch, both `user_1` and `user_2` timestamp selection, completed state, and fetch-error behavior (no onboarding route on error); existing navigation consistency tests pass.

### 45.25 Route all `PartnerScreen` completion paths through the central resolver (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §9 (Percorsi da aggiornare), §12 (item 45.12).
- **Files**: `Flutter/lib/features/partnership/screens/partner_screen.dart:135-136,173,238-250,274-276,487-507`.
- **Dependencies**: 45.24.
- **Defect**: `PartnerScreen` directly navigates to `AppRoutes.mainShell` after invitation acceptance, restore/revert and existing-partner paths (`partner_screen.dart:135-136,249-250,274-276,503-505`), bypassing onboarding.
- **Fix**:
  1. Replace each direct `pushReplacementNamed(AppRoutes.mainShell)` with the route returned by `AuthNavigationUtils.determinePostAuthRouteName(context)` (handling resolver errors without routing to onboarding).
  2. Cover invitation acceptance, already-associated partner display and cancellation revert/restore paths.
- **Acceptance**: accepting an invitation/restoring or viewing an existing accepted partnership lands on Personal or Couple Onboarding when incomplete and MainShell only when complete; grep shows no direct `AppRoutes.mainShell` navigation left in `partner_screen.dart`; widget tests cover all paths.

### 45.26 Add root-level coordinator for online partner acceptance transition (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §9 (Partner A già online), §12 (item 45.12).
- **Files**: `Flutter/lib/main.dart` and/or new coordinator under `Flutter/lib/core/navigation/`; consumes `AuthState`/`PartnerState`/Realtime accepted transition.
- **Dependencies**: 45.22, 45.24, 45.23.
- **Defect**: when B accepts the invitation while A is online, A receives the Realtime partnership transition but nothing at root re-evaluates A's destination, so A stays on `PartnerScreen`.
- **Fix**:
  1. Add one root-level listener/coordinator that detects the transition to an accepted partnership from Realtime/state and calls `AuthNavigationUtils.determinePostAuthRouteName`; it must not duplicate routing conditions.
  2. Avoid repeated or double navigation (in-flight guard, current-route check/idempotence) and do not navigate if the user is already on the resolved route.
- **Acceptance**: simulated A online on `PartnerScreen` receiving the accepted transition navigates once to the resolver's target; repeated events do not push duplicates; error fetching data does not misroute; coordinator unit/widget test passes.

### 45.27 Guard direct `MainShell` entry against skipping onboarding (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §9 (MainShell), §11 (Navigazione), §12 (item 45.12).
- **Files**: `Flutter/lib/main.dart:93-108`; `Flutter/lib/features/home/screens/main_shell.dart:131-153`.
- **Dependencies**: 45.24.
- **Defect**: `generateAppRoute` maps `AppRoutes.mainShell` straight to `MainShell` (`main.dart:102`), and `MainShell` only redirects when not paired (`main_shell.dart:131-153`); direct access can bypass missing personal/couple onboarding.
- **Fix**:
  1. Add a centralized guard for the `mainShell` route/MainShell entry that evaluates the same resolver conditions; if incomplete, redirect to the returned onboarding route; otherwise show MainShell. Reuse the central resolver rather than duplicating conditions, and keep existing not-paired redirect behavior.
  2. Prevent redirect loops when the resolver/route is already the target.
- **Acceptance**: direct navigation to `AppRoutes.mainShell` with incomplete personal or couple onboarding redirects to the correct onboarding route; with both complete it renders MainShell; resolver fetch error does not route to onboarding; tests cover each state.

### 45.28 Implement Success Screen with three tab destinations (🟡 MEDIUM)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §10, §12 (item 45.13).
- **Files**: new `Flutter/lib/features/onboarding/screens/onboarding_complete_screen.dart`; `Flutter/lib/features/home/screens/main_shell.dart:33-36,109-126`; `Flutter/lib/main.dart:93-108`.
- **Dependencies**: 45.21, 45.23.
- **Defect**: no Success Screen exists; the agreed end-of-onboarding actions cannot be presented or routed to the correct existing tabs.
- **Fix**:
  1. Create the screen with title “JustUS è pronto per voi” and exactly three buttons: “Aggiungi foto ora” → Drive tab index 4, “Cambia il tuo mood” → Mood tab index 2, “Home” → Homepage tab index 0.
  2. Add a way to open `MainShell` on a requested initial tab (e.g. `MainShell` optional initial-tab parameter/route argument using existing `switchToTab`/`_currentIndex`), with existing verified tab indices 0 Homepage, 1 Game, 2 Mood, 3 Bucket List, 4 Drive, 5 Favorites, 6 Profile.
  3. Show this screen immediately after successful Couple Onboarding confirmation; add no success timestamp (closing the app before display means next login resolves to MainShell).
- **Acceptance**: all three buttons navigate to MainShell with indices 4, 2 and 0 respectively and render the matching tab; title/button labels match; no onboarding-success timestamp/column is introduced; widget tests cover screen and destinations.

### 45.29 Add Flutter unit tests for onboarding models, repositories and state (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §11 (Personal, Couple, Database client behavior), §12 (item 45.14).
- **Files**: new/extended tests under `Flutter/test/` for `User`, `PartnershipResponse`, `UserRepository`, `PartnershipRepository`, `ProfileState`.
- **Dependencies**: 45.10–45.16.
- **Defect**: no tests pin the new timestamp parsing, RPC call contracts, absence of direct table writes or state/cache consistency.
- **Fix**:
  1. Test `User` field JSON/cache/copyWith round-trip and `fetchProfile` select includes the new column.
  2. Test `PartnershipResponse` parses both timestamps and `copyWith` preserves `userIdA`/`userIdB` and both timestamps.
  3. Test repository RPC names/params for all five new/modified RPC calls, cache invalidation/refresh behavior and failure propagation; assert no direct Flutter table update for display name/emojis/anniversary.
  4. Test `ProfileState.completeProfileOnboarding` success updates user/cache and failure leaves state unchanged.
- **Acceptance**: all new focused tests pass with `flutter test`; they fail if an RPC name/param, timestamp field or direct-write regression is introduced.

### 45.30 Add Flutter tests for notification permission gating and ProfileScreen (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §6, §11 (Personal Onboarding), §12 (item 45.14).
- **Files**: new/extended tests under `Flutter/test/` for `NotificationService`, `StorageService`, `ProfileScreen`.
- **Dependencies**: 45.17–45.19.
- **Defect**: no tests verify default-OFF storage, no prompts during init, or permission-denied rollback shared with onboarding.
- **Fix**:
  1. Test fresh `StorageService.getNotificationsEnabled()` is false and stored values persist.
  2. Test `NotificationService.init()`/local/background initialization invokes no OS permission request on Android/iOS mocks.
  3. Test permission-aware toggle: granted → ON persisted and backend sync; denied → toggle OFF, storage OFF, no backend activation; `ProfileScreen` uses the shared flow and preserves cooldown/rollback behavior.
- **Acceptance**: focused notification/ProfileScreen tests pass; iOS and Android initialization cases are both covered.

### 45.31 Add Flutter widget tests for onboarding flow, navigation and realtime (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §11 (Personal, Couple, Navigazione), §12 (item 45.14).
- **Files**: new/extended tests under `Flutter/test/` covering Personal/Couple/Success screens and navigation/realtime coordinators.
- **Dependencies**: 45.20–45.28.
- **Defect**: no widget/integration coverage protects the new onboarding flow, role-based timestamps, route resolver, direct-entry guard or realtime updates.
- **Fix**:
  1. Personal Onboarding: prefilled/editable name, optional photo, language/theme save, permission toggle behavior, save failure does not complete/advance.
  2. Couple Onboarding: user_1/user_2 identification, empty avatars, prefilled emoji/anniversary, dynamic partner-completed message, confirm without edits and with edits, offline partner returning later, realtime overwrite while editing.
  3. Navigation: unassociated user → PartnerScreen; both partners enter onboarding after acceptance; online partner A redirects once after B accepts; completed personal skips to phase 2; completed couple goes to MainShell; logout/login does not repeat completed stages; restored partnership keeps timestamps; new partnership NULL; no direct path skips onboarding; Success buttons open tabs 0/2/4.
- **Acceptance**: all listed widget/integration tests pass with `flutter test`; resolver/coordinator/guard tests include duplicate-navigation and fetch-error cases.

### 45.32 Update documentation for onboarding behavior (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §2–§10, §12 (item 45.14).
- **Files**: `docs/supabase/schema/doc.md`, `docs/supabase/database-logic/doc.md`, `docs/supabase/rls/doc.md`, `docs/features/partnership/doc.md`, `docs/features/profile-settings/doc.md`, `docs/app/navigation/doc.md`, `docs/app/notifications/doc.md`, `docs/app/realtime/doc.md`, `docs/app/state-management/doc.md`, `docs/app/storage-and-caching/doc.md`, `docs/app/architecture/doc.md` (only files whose described behavior changed).
- **Dependencies**: 45.1–45.31.
- **Defect**: current docs describe direct table updates for profile/partnership fields, automatic notification permission prompts and default-ON notifications, and do not describe the onboarding timestamps/RPCs/screens/routes/realtime refresh.
- **Fix**:
  1. Update each affected doc to describe the implemented current behavior: schema columns/view, the five RPCs and security checks, model/repository/state flow, notification default OFF and permission-on-toggle behavior, onboarding screens and central navigation order, realtime partner refresh, success screen tabs.
  2. Do not add history or status notes to docs; no stale references to removed direct updates or old routing/prompt behavior.
- **Acceptance**: docs match the live code with no stale claims (grep for old direct update/default-true/prompt-on-init descriptions returns none); references/sections remain valid.

### 45.33 Run end-to-end validation gate for onboarding (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `onboarding_implementations.md` §11, §12 (item 45.14).
- **Files**: all Phase 45 files; linked Supabase project; device/emulator test environment.
- **Dependencies**: 45.1–45.32.
- **Defect**: no consolidated verification proves the two-partner day-one/day-two scenario and all gates work together.
- **Fix**:
  1. Apply all schema/RPC changes to the linked Supabase project and run the SQL tests (`supabase/test/onboarding_complete.test.sql`, `supabase/test/rpc_execute_grants.test.sql`).
  2. Run `flutter analyze`, all focused tests and the full `flutter test` suite.
  3. Run/verify end-to-end: A completes personal + couple onboarding on day 1; B offline logs in next day, completes personal if needed, sees prefilled shared values and the partner-completed message, confirms, sees Success; A online receives realtime updates; logout/login does not repeat completed stages; restored partnership keeps timestamps; new partnership starts NULL; direct route entry cannot skip onboarding; Success buttons open Drive/Mood/Homepage tabs. Label live device/Supabase verification `Unverified — needs linked Supabase credentials and a device/emulator` until executed.
- **Acceptance**: schema applied remotely and SQL tests pass; `flutter analyze` clean; full `flutter test` passes; recorded manual/automated E2E results confirm every scenario above (or the unverified items are explicitly listed with the missing prerequisite).
