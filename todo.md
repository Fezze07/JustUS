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
- [x] **Status: ✅ FIXED (2026-12-18, on `dev`)** — Added `public.profile_complete_onboarding(p_display_name text)` as `SECURITY INVOKER` with `search_path = public` (`supabase/schemas/public/functions/profile_complete_onboarding.sql:1-24`): calls `public.profile_update_display_name(p_display_name)` and then sets `profile_onboarding_completed_at = COALESCE(profile_onboarding_completed_at, now())` on `public.user_current_id()`'s row in the same transaction, so a failed name update stops before the timestamp write and a timestamp-step failure rolls back the name update. Revoked from `PUBLIC`/`anon`, granted to `authenticated`/`postgres`/`service_role`; added to both allowlists in `supabase/test/rpc_execute_grants.test.sql:79,111`. Documented in `docs/supabase/schema/doc.md:224`, `docs/supabase/database-logic/doc.md:232-242` and `docs/features/profile-settings/doc.md:154`. Applied to the linked remote Supabase project (`lkzkeczogxttloflskex`) with `npx -y supabase@3.6.0 db query --remote --yes --file ...` · **Verification**: transactional remote test (fixtures 9411/9412, `SET LOCAL ROLE authenticated` + JWT sub) returned `profile-complete-onboarding: passed`: caller name and timestamp set, `profile_pic_url`/`partnership_code` unchanged, partner row untouched, repeated completion preserved the original timestamp, forced trigger failure on the timestamp UPDATE rolled back the name update, revoked `profile_update_display_name` EXECUTE failed with SQLSTATE `42501` without recording a timestamp, unknown caller raised `API-VALIDATION-003`, anon denied, `prosecdef=false` and `search_path=public` confirmed, grant matrix verified; `npx -y supabase@3.6.0 db query --remote --yes --file supabase/test/rpc_execute_grants.test.sql` → `rpc-execute-grants: passed (...)`; `node scripts/db/generate_pgdelta_manifest.js` then `--check` → `pgdelta manifest is up to date` · **Residual**: Flutter is not wired to this RPC yet (tracked in 45.12); broader authorization/rollback SQL assertions are tracked in 45.9; the existing `set_public_user_profiles_updated_at` trigger still stamps `updated_at` on each write.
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
- [x] **Status: ✅ FIXED (2026-12-18, on `dev`)** — Added `public.partnership_update_couple_emojis(p_partnership_id integer, p_couple_emojis text)` as `SECURITY INVOKER` with `search_path = public` (`supabase/schemas/public/functions/partnership_update_couple_emojis.sql:1-34`): raises `API-VALIDATION-003` / SQLSTATE `42501` when `public.user_current_id()` is null, updates only `partnerships.couple_emojis` where `id = p_partnership_id AND status = 'accepted'` and the caller is `user_id_1`/`user_id_2`, and raises `API-VALIDATION-007` / SQLSTATE `42501` when no such row matches (chose the existing `-007` code because it is already in the client `serverCodes` allowlist and localized, matching `missyou_send`'s no-accepted-partnership rejection; deliberately no new code or localization change). Revoked from `PUBLIC`/`anon`, granted to `authenticated`/`postgres`/`service_role`; added to both allowlists in `supabase/test/rpc_execute_grants.test.sql:80,113` and the error-code contract in `supabase/test/rpc_error_codes.test.sql:21-23,134-152`. Documented in `docs/supabase/schema/doc.md:225`, `docs/supabase/database-logic/doc.md:164-174`, `docs/features/partnership/doc.md:65,319` and `docs/supabase/rls/doc.md:87`. Applied to the linked remote Supabase project (`lkzkeczogxttloflskex`) with `npx -y supabase@3.6.0 db query --remote --yes --file ...` · **Verification**: transactional remote test (fixtures 9421-9427/9430-9432, `SET LOCAL ROLE authenticated` + JWT sub) returned `partnership-update-couple-emojis: passed`: both accepted members updated only `couple_emojis` (subsequent call allowed), membership/status/anniversary/created_at/cancellation fields/onboarding timestamps/other rows unchanged, anon, stranger, pending member and cancelled member rejected with SQLSTATE `42501`, unresolved caller raised `API-VALIDATION-003`, `prosecdef=false` and `search_path=public` confirmed; `npx -y supabase@3.6.0 db query --remote --yes --file supabase/test/rpc_execute_grants.test.sql` → `rpc-execute-grants: passed (...)`; same for `supabase/test/rpc_error_codes.test.sql` → completed with no assertion error; `node scripts/db/generate_pgdelta_manifest.js` then `--check` → `pgdelta manifest is up to date` · **Residual**: Flutter still writes `partnerships.couple_emojis` directly until 45.14; the existing `set_public_partnerships_updated_at` trigger still stamps `updated_at` on the RPC update; broader onboarding SQL assertions are tracked in 45.9.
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
- [x] **Status: ✅ FIXED (2026-12-18, on `dev`)** — Added `public.partnership_update_anniversary_date(p_partnership_id integer, p_anniversary_date date)` as `SECURITY INVOKER` with `search_path = public` (`supabase/schemas/public/functions/partnership_update_anniversary_date.sql:1-34`): raises `API-VALIDATION-003` / SQLSTATE `42501` when `public.user_current_id()` is null, updates only `partnerships.anniversary_date` where `id = p_partnership_id AND status = 'accepted'` and the caller is `user_id_1`/`user_id_2`, and raises `API-VALIDATION-007` / SQLSTATE `42501` when no such row matches (same existing allowlisted, localized codes as 45.6; no new code or localization change). Revoked from `PUBLIC`/`anon`, granted to `authenticated`/`postgres`/`service_role`; added to both allowlists in `supabase/test/rpc_execute_grants.test.sql:81,115` and the error-code contract in `supabase/test/rpc_error_codes.test.sql:24-26,143-166`. Documented in `docs/supabase/schema/doc.md:226`, `docs/supabase/database-logic/doc.md:178-188`, `docs/features/partnership/doc.md:65,320` and `docs/supabase/rls/doc.md:88`. Applied to the linked remote Supabase project (`lkzkeczogxttloflskex`) with `npx -y supabase@3.6.0 db query --remote --yes --file ...` · **Verification**: transactional remote test (fixtures 9521-9529/9530-9533, `SET LOCAL ROLE authenticated` + JWT sub) returned `partnership-update-anniversary-date: passed`: both accepted members updated only `anniversary_date` (subsequent call allowed), emojis/membership/status/created_at/cancellation fields/onboarding timestamps/other rows unchanged, anon, stranger, pending member, cancelled member and accepted non-member rejected with SQLSTATE `42501`, unresolved caller raised `API-VALIDATION-003`, `prosecdef=false` and `search_path=public` confirmed; `npx -y supabase@3.6.0 db query --remote --yes --file supabase/test/rpc_execute_grants.test.sql` → `rpc-execute-grants: passed (...)`; same for `supabase/test/rpc_error_codes.test.sql` → completed with no assertion error; `node scripts/db/generate_pgdelta_manifest.js` then `--check` → `pgdelta manifest is up to date` · **Residual**: Flutter still writes `partnerships.anniversary_date` directly until 45.13; the existing `set_public_partnerships_updated_at` trigger still stamps `updated_at` on the RPC update; broader onboarding SQL assertions are tracked in 45.9.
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
- [x] **Status: ✅ FIXED (2026-12-18, on `dev`)** — Added `public.partnership_complete_onboarding(p_partnership_id integer, p_couple_emojis text, p_anniversary_date date)` as `SECURITY INVOKER` with `search_path = public` (`supabase/schemas/public/functions/partnership_complete_onboarding.sql:1-53`): raises `API-VALIDATION-003` / SQLSTATE `42501` when `public.user_current_id()` is null, rejects a missing/non-member/non-accepted partnership with `API-VALIDATION-007` / SQLSTATE `42501`, calls the existing `public.partnership_update_couple_emojis` and `public.partnership_update_anniversary_date` RPCs to reuse shared-field logic, then sets only the caller's onboarding timestamp (`couple_onboarding_user_1_completed_at` for `user_id_1`, `couple_onboarding_user_2_completed_at` for `user_id_2`) with `COALESCE(existing, now())` in the same transaction. Revoked from `PUBLIC`/`anon`, granted to `authenticated`/`postgres`/`service_role`; added to both allowlists in `supabase/test/rpc_execute_grants.test.sql:82,117` and the error-code contract in `supabase/test/rpc_error_codes.test.sql:27-29,152-156,178-182`. Documented in `docs/supabase/schema/doc.md:227`, `docs/supabase/database-logic/doc.md:192-202`, `docs/features/partnership/doc.md:65,321` and `docs/supabase/rls/doc.md:89`. Applied to the linked remote Supabase project (`lkzkeczogxttloflskex`) with `npx -y supabase@3.6.0 db query --remote --yes --file ...` · **Verification**: transactional remote test (fixtures 9621-9631/9630-9634, `SET LOCAL ROLE authenticated` + JWT sub) returned `partnership-complete-onboarding: passed`: `user_id_1` confirmation saved emojis/anniversary and set only user_1's timestamp; `user_id_2` confirmation saved new values, preserved user_1's timestamp and set only user_2's timestamp; pre-seeded user_1 timestamp (`2025-02-01T10:00:00Z`) and a seeded user_2 timestamp (`2020-01-01T00:00:00Z`) were preserved across repeated confirmations; membership/status/created_at/cancellation fields and other rows stayed unchanged; anon, stranger, pending member, cancelled member and accepted non-member rejected with SQLSTATE `42501` (`API-VALIDATION-007` except anon grant denial), unresolved caller raised `API-VALIDATION-003`; forcing the anniversary internal RPC to fail (temporary stub inside the transaction) rolled back emojis and onboarding timestamps on 9634; `prosecdef=false` and `search_path=public` confirmed (no fixture residue; original anniversary function restored after rollback); `npx -y supabase@3.6.0 db query --remote --yes --file supabase/test/rpc_execute_grants.test.sql` → `rpc-execute-grants: passed (...)`; same for `supabase/test/rpc_error_codes.test.sql` → completed with no assertion error; `node scripts/db/generate_pgdelta_manifest.js` then `--check` → `pgdelta manifest is up to date` · **Residual**: no Flutter caller yet (tracked in 45.15); the existing `set_public_partnerships_updated_at` trigger still stamps `updated_at` on each internal update; broader onboarding SQL assertions are tracked in 45.9.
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
- [x] **Status: ✅ FIXED (2026-12-18, on `dev`)** — Added `supabase/test/onboarding_complete.test.sql` (self-contained `BEGIN`/`ROLLBACK` fixtures 9701–9715, partnerships 9750–9756) covering all acceptance targets: nullable columns with NULL defaults (`user_profiles.profile_onboarding_completed_at`, both `partnerships.couple_onboarding_user_*_completed_at`); `profile_update_display_name`; atomic `profile_complete_onboarding` with `COALESCE` timestamp preservation and forced timestamp-step rollback; `partnership_update_couple_emojis`; `partnership_update_anniversary_date`; `partnership_complete_onboarding` requiring both internal RPCs (verified by revoking each internal EXECUTE in turn) and rolling back emojis/anniversary/timestamp on failure inside any step; `user_id_1`/`user_id_2` timestamp isolation (first confirmations, `user_id_2`-first on a fresh partnership, distinct seeded past timestamps) so subsequent confirmations and later single-field edits never overwrite original timestamps; unresolved-caller (`API-VALIDATION-003`), stranger, pending/cancelled member, accepted non-member (`API-VALIDATION-007`) and anon rejection for all five onboarding RPCs; updated `v_active_partnership` fields (`partner_id`, `partner_display_name`, `partner_profile_pic_url`, `user_id_a`, `user_id_b`, both onboarding timestamps, `partnership_id`, `status`, `anniversary_date`, `couple_emojis`) with `security_invoker=true` and member/stranger/anon scoping; restored partnership retaining timestamps (`partnership_cancel_revert`), deleted partnership losing them (`partnership_cancel_accept`), and a new partnership starting both NULL without resetting personal completion. `supabase/test/rpc_execute_grants.test.sql` already allowlisted all onboarding RPCs from 45.4–45.8 and `supabase/test/rpc_error_codes.test.sql` already covered their codes, so no test-allowlist change was needed; no doc changes required because behavior docs were updated in 45.1–45.8. · **Verification**: live remote run `npx -y supabase@3.6.0 db query --remote --yes --file supabase/test/onboarding_complete.test.sql` against `lkzkeczogxttloflskex` returned `onboarding-complete: passed (A schema+view shape, B profile RPCs+COALESCE+rollback, C rejections+composite dependencies, D emoji RPC, E anniversary RPC, F composite+timestamp isolation+COALESCE, G view fields, H restored/deleted/new partnership, I internal-update rollback)`; follow-up query confirmed 0 residual `onb-*@verify.local` auth users, 0 fixture `users`/`user_profiles`/`partnerships`, 0 `test_onb_fail*` triggers and 0 helper functions after rollback; `npx -y supabase@3.6.0 db query --remote --yes --file supabase/test/rpc_execute_grants.test.sql` → `rpc-execute-grants: passed (...)`; same for `supabase/test/rpc_error_codes.test.sql` → completed with no assertion error; `node scripts/db/generate_pgdelta_manifest.js --check` → `pgdelta manifest is up to date` · **Residual**: none; `scripts/db/run-sql-tests.sh` auto-discovers `supabase/test/*.test.sql`, so the new test runs in the SQL suite by default.
- **Sources**: `onboarding_implementations.md` §11 (Database), §12 (item 45.5).
- **Files**: new `supabase/test/onboarding_complete.test.sql` (transaction `BEGIN`/`ROLLBACK` pattern like existing tests); update `supabase/test/rpc_execute_grants.test.sql` only if not already covered by 45.4–45.8.
- **Dependencies**: 45.1–45.8.
- **Defect**: there is no SQL coverage for the onboarding columns, view fields, RPC authorization, independent partner timestamps or rollback behavior.
- **Fix**:
  1. Add transactional SQL tests covering: nullable column defaults; `profile_update_display_name`; atomic personal completion and COALESCE timestamp preservation; emoji RPC; anniversary RPC; composite RPC calling both internal RPCs; `user_id_1`/`user_id_2` timestamp isolation; second confirmation and later edits not rewriting timestamps; stranger/non-accepted/anon rejection; full rollback when an internal operation fails; updated view fields; restored/deleted/new partnership timestamp behavior.
  2. Run the SQL test file against the linked Supabase database and record the command/result.
- **Acceptance**: the new SQL test file passes remotely with rollback leaving no test rows; each timestamp-isolation and rollback assertion fails if the corresponding RPC behavior regresses. Label live SQL execution `Unverified — needs linked Supabase credentials` until run.

### 45.10 Add `profileOnboardingCompletedAt` to `User` and profile queries (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-18, on `dev`)** — Added nullable `DateTime? profileOnboardingCompletedAt` to `User` (`Flutter/lib/features/auth/auth_models.dart:14,24,46-51,64-65,76-77,89,99-100`): parses `user_profiles.profile_onboarding_completed_at` from the joined profile (falling back to a flat key for JSON/cache round-trips, null when missing/NULL via `DateTime.tryParse`), serializes it as ISO-8601 in both `toJson` and `toCacheJson`, and updates/preserves it in `copyWith` (existing `??` copy semantics retained). Added `profile_onboarding_completed_at` to the `user_profiles(...)` select in both `fetchProfileByAuthId` and `fetchProfile` (`Flutter/lib/features/settings/user_repository.dart:16,37`). Updated docs: `docs/features/profile-settings/doc.md:126-127` now describes both selects and mapping; `docs/app/storage-and-caching/doc.md:75,260` notes the cached timestamp and updated `User.toCacheJson` line reference (`auth_models.dart:69-79`). Added focused tests `Flutter/test/auth_models_test.dart` (5 tests: joined/flat/missing/null parsing, JSON/cache round-trips, `copyWith`) and `Flutter/test/user_repository_test.dart` (3 tests: both selects include the field, `fetchProfile` returns the timestamp when set and null when NULL, `fetchProfileByAuthId` parses it). · **Verification**: `flutter analyze` → `No issues found!`; `flutter test test/auth_models_test.dart test/user_repository_test.dart` → 8 passed; `flutter test` → 997 passed · **Residual**: routing/onboarding UI and state still do not consume `profileOnboardingCompletedAt` (tracked in 45.16+); `User.updateDisplayName` remains a direct `user_profiles` write until 45.12; `copyWith` retains `??` semantics so an existing timestamp cannot be explicitly cleared (not required by completion flow).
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
- [x] **Status: ✅ FIXED (2026-12-18, on `dev`)** — Added nullable `coupleOnboardingUser1CompletedAt` and `coupleOnboardingUser2CompletedAt` to `PartnershipResponse` (`Flutter/lib/features/partnership/partnership_models.dart:21-22,35-36,61-66,79-82,93-100`), parsed from `couple_onboarding_user_1_completed_at` / `couple_onboarding_user_2_completed_at` via `AppDateUtils.tryParse` (missing/NULL/invalid → null) with no shared `coupleOnboardingCompletedAt` field. Extended `copyWith` to preserve/update `userIdA`/`userIdB` and both timestamps alongside all existing fields (partner, anniversary, emojis, message/error/status). Updated `docs/features/partnership/doc.md:52`. Added focused model tests `Flutter/test/partnership_models_test.dart` (5 tests: `fromJson` parsing with existing fields, missing/NULL/invalid timestamps, shared key ignored, `copyWith` preservation of ids/timestamps/existing fields and explicit updates). · **Verification**: `flutter analyze` → `No issues found!`; `flutter test test/partnership_models_test.dart test/couple_emoji_test.dart` → 12 passed; `flutter test` → 1002 passed (initial run hit the known timing-flaky `game_screen_reminder_test.dart`; targeted and full rerun passed) · **Residual**: none for the model; state/routing still need to consume the new timestamps (tracked in 45.16+).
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
- [x] **Status: ✅ FIXED (2026-12-18, on `dev`)** — Replaced the direct `user_profiles` UPDATE in `UserRepository.updateDisplayName` with `sbClient.rpc('profile_update_display_name', params: {'p_display_name': displayName})` inside `withUser` (`Flutter/lib/features/settings/user_repository.dart:52-59`), and added `completeProfileOnboarding(displayName)` calling `profile_complete_onboarding` with the same param and returning `ResultWrapper<void>` (`user_repository.dart:61-69`). Both go through `withUser`/`tryCall`, so RPC errors surface as `GenericError` without partial success. Grep confirms no `user_profiles` update remains in `Flutter/lib` (only joins/selects and realtime table names). Updated `docs/features/profile-settings/doc.md:46,128-129,154-155,285,288` to describe the RPC-backed methods and remove the stale direct-write/not-called notes. Extended `Flutter/test/user_repository_test.dart` with `_FakeRpc` (`:18`) and 4 tests (`:190-290`): both RPC names/params asserted and no `.from(...)` used, plus PostgrestException failures returning non-success `GenericError<void>`. · **Verification**: `flutter analyze` → `No issues found!`; `flutter test test/user_repository_test.dart test/profile_state_test.dart` → 28 passed; `flutter test` → 1005 passed, 1 pre-existing timing-flaky failure (`game_screen_reminder_test.dart`, passed on targeted rerun; same line 101 flake seen in 45.11) · **Residual**: `ProfileState.completeProfileOnboarding` and onboarding UI wiring remain pending (tracked in 45.16); `ProfileState.updateDisplayName` keeps its existing optimistic-update-after-success behavior; backend/SQL behavior was already covered by 45.4/45.5/45.9.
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
- [x] **Status: ✅ FIXED (2026-12-18, on `dev`)** — Replaced the direct `partnerships` UPDATE in `PartnershipRepository.updateAnniversaryDate` with `sbClient.rpc('partnership_update_anniversary_date', params: {'p_partnership_id': partnershipId, 'p_anniversary_date': AppDateUtils.formatToYMD(date)})` (`Flutter/lib/features/partnership/partnership_repository.dart:149-155`), keeping the existing explicit failures when the partnership lookup fails (API-VALIDATION-007) or no active partnership/id exists (DB-NOT_FOUND-001). Cleared the partnership cache after a successful RPC so the static active-partnership future is dropped and subsequent `getPartnership()`/state reads fetch updated `v_active_partnership` values (`:154`). Grep confirms no `partnerships` table update remains for anniversary (only the emoji update at `:162`, tracked in 45.14). Updated `docs/supabase/database-logic/doc.md:187` and `docs/app/architecture/doc.md:163`. Added `Flutter/test/partnership_anniversary_test.dart` (6 tests: RPC name/params with no table update, cache invalidation yielding the updated date on the next read, RPC failure propagation, and explicit no-RPC failures for no row, failed lookup and missing partnership id) and `Flutter/test/profile_state_test.dart:59-83,538-579` (fake repository override + 2 state tests: success updates state/message, failure keeps previous date without saved message). · **Verification**: `flutter analyze` → `No issues found!`; `flutter test test/partnership_anniversary_test.dart test/profile_state_test.dart test/couple_emoji_test.dart` → 36 passed; `flutter test` → 1014 passed · **Residual**: `ProfileState.updateAnniversaryDate` remains optimistic in memory and relies on server/realtime for other devices; no SQL changes (RPC covered by 45.7/45.9); direct couple-emoji update still pending 45.14.
- **Sources**: `onboarding_implementations.md` §4.4, §12 (item 45.6).
- **Files**: `Flutter/lib/features/partnership/partnership_repository.dart:128-154`.
- **Dependencies**: 45.7.
- **Defect**: `updateAnniversaryDate` writes directly to `partnerships` (`partnership_repository.dart:152-153`).
- **Fix**:
  1. Replace the direct table UPDATE with `sbClient.rpc('partnership_update_anniversary_date', params: {'p_partnership_id': partnershipId, 'p_anniversary_date': AppDateUtils.formatToYMD(date)})`, keeping explicit failure when no active partnership/id exists.
  2. After a successful update, invalidate the partnership cache and ensure subsequent reads/refresh use the updated `v_active_partnership` values.
- **Acceptance**: repository test asserts the RPC name/params; no direct `partnerships` update remains for anniversary; cache invalidation occurs; state reads reflect the new date; failure propagates without claiming success.

### 45.14 Route couple emoji updates through `partnership_update_couple_emojis` (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-19, on `dev`)** — Replaced the direct `partnerships` UPDATE in `PartnershipRepository.updateCoupleEmojis` with `sbClient.rpc('partnership_update_couple_emojis', params: {'p_partnership_id': partnershipId, 'p_couple_emojis': emojis})` inside `withPartnership` (`Flutter/lib/features/partnership/partnership_repository.dart:158-167`), clearing the partnership cache before the lookup and again after a successful RPC so the next `getPartnership()` reads fresh `v_active_partnership` values; no explicit no-partnership branch was added because `withPartnership` already raises `API-VALIDATION-007`. Updated docs to the RPC path: `docs/supabase/database-logic/doc.md:173` (caller), `docs/app/architecture/doc.md:143,163` (state note + repository list), `docs/app/state-management/doc.md:193`, `docs/features/profile-settings/doc.md:17,339`, `docs/features/partnership/doc.md:255` and `docs/app/storage-and-caching/doc.md:297`. Reworked `Flutter/test/couple_emoji_test.dart` (4 repository tests: RPC name/params with no `partnerships` write, cache invalidation returning the new emoji on the next fetch, RPC failure propagation, no RPC without an active partnership) and added `_FakeRpc`. · **Verification**: `flutter analyze` → `No issues found!`; `flutter test test/couple_emoji_test.dart test/profile_state_test.dart test/profile_screen_test.dart test/partnership_anniversary_test.dart` → 62 passed; `flutter test` → 1016 passed · **Residual**: `ProfileState.updateCoupleEmojis` remains optimistic in memory and relies on realtime for other devices (state alignment tracked in 45.16); no SQL changes (RPC covered by 45.6/45.9).
- **Sources**: `onboarding_implementations.md` §4.4, §12 (item 45.6).
- **Files**: `Flutter/lib/features/partnership/partnership_repository.dart:157-164`.
- **Dependencies**: 45.6.
- **Defect**: `updateCoupleEmojis` writes directly to `partnerships` (`partnership_repository.dart:161-162`).
- **Fix**:
  1. Replace the direct table UPDATE with `sbClient.rpc('partnership_update_couple_emojis', params: {'p_partnership_id': partnershipId, 'p_couple_emojis': emojis})` using the existing `withPartnership` helper.
  2. After a successful update, invalidate the partnership cache and ensure subsequent reads/refresh use the updated `v_active_partnership` values.
- **Acceptance**: repository test asserts the RPC name/params; no direct `partnerships` update remains for emojis; cache invalidation occurs; updated emojis are returned on the next fetch; failure propagates.

### 45.15 Add `PartnershipRepository.completeCoupleOnboarding` RPC call (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-19, on `dev`)** — Added `PartnershipRepository.completeCoupleOnboarding({required int partnershipId, required String coupleEmojis, required DateTime anniversaryDate})` returning `ResultWrapper<void>` (`Flutter/lib/features/partnership/partnership_repository.dart:169-183`): clears the partnership cache, calls `sbClient.rpc('partnership_complete_onboarding', params: {'p_partnership_id': partnershipId, 'p_couple_emojis': coupleEmojis, 'p_anniversary_date': AppDateUtils.formatToYMD(anniversaryDate)})` inside `tryCall`, and clears the cache again after success so the next `getPartnership()` reads fresh `v_active_partnership` values (including the caller's onboarding timestamp). Deliberately did not re-read the partnership inside the repository because the item's contract returns `ResultWrapper<void>`; the refreshed response is loaded by the caller/state. Updated docs: `docs/supabase/database-logic/doc.md:201` (caller), `docs/app/architecture/doc.md:163` (repository list) and `docs/features/partnership/doc.md:321` (RPC caller). Added `Flutter/test/partnership_complete_onboarding_test.dart` (3 tests: RPC name and all three params with no table access, cache invalidation where the next `getPartnership()` returns updated emojis/anniversary/caller timestamp with the partner timestamp unchanged, RPC failure propagation with a fresh read on the next call). · **Verification**: `flutter analyze` → `No issues found!`; `flutter test test/partnership_complete_onboarding_test.dart test/partnership_anniversary_test.dart test/couple_emoji_test.dart test/partnership_models_test.dart` → 23 passed · **Residual**: no state/UI caller yet (`ProfileState` alignment in 45.16, Couple Onboarding screen in 45.21); no SQL changes (RPC covered by 45.8/45.9).
- **Sources**: `onboarding_implementations.md` §4.4, §12 (item 45.6).
- **Files**: `Flutter/lib/features/partnership/partnership_repository.dart` (add method near the update methods).
- **Dependencies**: 45.8, 45.11.
- **Defect**: no repository method calls the composite `partnership_complete_onboarding` RPC or refreshes the partnership model/timestamps after confirmation.
- **Fix**:
  1. Add a method (e.g. `completeCoupleOnboarding({required int partnershipId, required String coupleEmojis, required DateTime anniversaryDate})`) returning `ResultWrapper<void>` and calling `sbClient.rpc('partnership_complete_onboarding', params: {'p_partnership_id': partnershipId, 'p_couple_emojis': coupleEmojis, 'p_anniversary_date': AppDateUtils.formatToYMD(anniversaryDate)})`.
  2. Invalidate partnership cache after the call and ensure the refreshed `v_active_partnership` response (including the caller's timestamp) is loaded by the caller/state.
- **Acceptance**: repository test asserts the RPC name and all three params; cache invalidated; next `getPartnership()` returns updated emojis, anniversary and caller timestamp while partner timestamp is unchanged; failure returns an error and refreshes state without false success.

### 45.16 Align `ProfileState`/`ProfileScreen` with RPC-backed writes and onboarding completion (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-19, on `dev`)** — Added `ProfileState.completeProfileOnboarding(String displayName)` (`Flutter/lib/features/settings/profile_state.dart:148-163`): `runSafe`-wrapped, returns `Future<bool>`, calls `UserRepository.completeProfileOnboarding`, throws a non-success result so state/cache stay untouched and returns `false`, and on success updates the cached `User` (`displayName` and `profileOnboardingCompletedAt`, keeping an existing timestamp or stamping `DateTime.now()` when null) plus the `user_profile`/`username` caches. Verified `updateDisplayName`, `updateAnniversaryDate` and `updateCoupleEmojis` already use the RPC-backed repository methods and update local state/cache only in their success handlers without clearing onboarding timestamps; `ProfileScreen` only calls state methods and no `user_profiles`/`partnerships` table access remains anywhere in `Flutter/lib` (`grep` 0 matches), so no direct write path needed removal. Updated docs: `docs/features/profile-settings/doc.md:123,155,170,286`, `docs/app/state-management/doc.md:191` and `docs/app/storage-and-caching/doc.md:75,296`. Extended `Flutter/test/profile_state_test.dart` with 4 tests (persist name + timestamp in state/cache, preserve an existing timestamp on repeat, failure returns false leaving state/cache unchanged, successful display-name/anniversary/emoji edits keep the timestamp). · **Verification**: `flutter analyze` → `No issues found!`; `flutter test test/profile_state_test.dart test/profile_screen_test.dart` → 45 passed; `grep` for `from('user_profiles')`/`from('partnerships')` in `Flutter/lib` → 0 matches · **Residual**: onboarding screens/resolver wiring remain pending (45.20/45.21+); `profileOnboardingCompletedAt` is stamped client-side with `DateTime.now()` in the local cache on first completion (server value refreshes on the next profile fetch); a failed call logs via `ErrorHandler` (same pattern as `updateDisplayName`).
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
- [x] **Status: ✅ FIXED (2026-12-19, on `dev`)** — Removed the automatic permission calls from `NotificationService.init()` and `initLocalNotifications()` (`Flutter/lib/core/notifications/notification_service.dart:40-102,117-181`), set `DarwinInitializationSettings` alert/sound/badge request flags to `false` so iOS/macOS initialization never prompts, and kept Android `justus_channel` creation (foreground only), launch/tap listeners and the foreground handler intact; background `initLocalNotifications(isBackground: true)` stays non-prompting. Replaced the private `_requestRemoteNotificationPermission()` with public `Future<bool> requestNotificationPermission()` (`:378-393`): calls FCM `requestPermission()` on web/Android/iOS and returns `true` only for `authorized`/`provisional` (denial/error → `false`), while desktop returns `true` without prompting; ready for 45.19. Added `@visibleForTesting resetForTest()` and `Flutter/test/notification_service_permission_test.dart` (9 tests with mocked local-notification/FCM channels asserting no permission calls on Android/iOS `init()` and background init, Darwin flags false, channel creation and foreground handling intact, explicit permission outcomes); added `firebase_core_platform_interface` as a dev dependency. Updated docs: `docs/app/notifications/doc.md:351-393,568-572` and `docs/app/architecture/doc.md:36,304-324,529-535`. · **Verification**: `flutter analyze` → `No issues found!`; `flutter test test/notification_service_permission_test.dart test/notification_service_test.dart` → 12 passed (9 new + 3 existing) · **Residual**: UI toggle wiring and the shared permission-aware enable flow remain pending in 45.19; real-device OS prompt behavior is not device-verified.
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
- [x] **Status: ✅ FIXED (2026-12-19, on `dev`)** — Changed `StorageService.getNotificationsEnabled()` to return `false` when no `notifications_enabled` key is stored (`Flutter/lib/core/local_storage/storage_service.dart:418-419`), while preserving any explicitly stored `true`/`false` value (including existing installations). Added `Flutter/test/storage_service_notifications_test.dart` (4 tests: fresh storage returns `false`, explicit `true`/`false` preserved, setter persistence round-trip); pinned the existing `ProfileScreen` notification tests to an explicitly stored `true` (`Flutter/test/profile_screen_test.dart:519,569,601,628`) so they still exercise the enabled→disabled transition without relying on the old fallback. Updated docs: `docs/app/storage-and-caching/doc.md:63,228` (device preference row + logout preservation), `docs/features/profile-settings/doc.md:19,188` and `docs/app/notifications/doc.md:13`. · **Verification**: `flutter analyze` → `No issues found!`; `flutter test test/storage_service_notifications_test.dart test/profile_screen_test.dart test/notification_service_permission_test.dart test/notification_service_test.dart` → 34 passed · **Residual**: none; the shared permission-aware enable flow remains in 45.19.
- **Sources**: `onboarding_implementations.md` §6, §12 (item 45.8).
- **Files**: `Flutter/lib/core/local_storage/storage_service.dart:416-422`.
- **Defect**: `getNotificationsEnabled()` returns `prefs.getBool(...) ?? true` (`storage_service.dart:419`), so a fresh install enables notifications automatically.
- **Fix**:
  1. Change the fallback from `true` to `false`.
  2. Preserve any explicitly stored value for existing installations.
- **Acceptance**: fresh storage returns false; stored `true`/`false` values are returned unchanged; focused storage test passes.

### 45.19 Add shared permission-aware notification enable flow for onboarding and ProfileScreen (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-19, on `dev`)** — Added the shared permission-aware flow in `NotificationService` (`Flutter/lib/core/notifications/notification_service.dart:395-427`): `ensureNotificationPermission()` returns true on web/desktop or when Android/iOS `getNotificationSettings()` is already `authorized`/`provisional`, and otherwise calls `requestNotificationPermission()` only on the user-initiated toggle; `applyNotificationToggle(enabled, syncPreference:)` stores ON and invokes the sync callback only when permission is granted, forces storage OFF and skips sync on denial, and disables without prompting. Wired `ProfileScreen._onNotificationsChanged` (`Flutter/lib/features/settings/screens/profile_screen.dart:78-140`) through the shared flow while preserving the 5s cooldown, `Retry-After` handling and rollback on sync failure/exception; denial reverts the toggle OFF and shows the disabled feedback. Personal Onboarding will reuse the same helper (screen not yet implemented, 45.20). Updated docs: `docs/app/notifications/doc.md:13,143,359,517,569-572`, `docs/app/architecture/doc.md:316,522,529`, `docs/features/profile-settings/doc.md:19` and `docs/app/storage-and-caching/doc.md:63`. Extended `Flutter/test/notification_service_permission_test.dart` with 7 tests (already-granted no prompt, request + denial + desktop, apply toggle granted/denied/disable) and `Flutter/test/profile_screen_test.dart` with 2 tests (permission granted + repeat toggle, denial stays OFF/no sync); existing cooldown/rollback/Retry-After tests remain green. · **Verification**: `flutter analyze` → `No issues found!`; `flutter test test/notification_service_permission_test.dart test/profile_screen_test.dart` → 36 passed · **Residual**: Personal Onboarding screen and its shared-flow wiring remain in 45.20; real-device OS permission prompts and web/browser permission behavior are not device-verified.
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

---

# Phase 46 — Pre-launch APK Auto-Update (launch gate)

> Source plan: `update_implementations.md` §§1–5 and "Architettura finale desiderata". Phase 45 already tracks onboarding; this phase is the pre-launch release and in-app update work from that plan.
>
> Suggested order: release metadata and workflow (46.1–46.2) → startup check (46.3) → download/SHA-256/installer (46.4–46.6) → mandatory gate and dedupe (46.7) → Flutter tests (46.8) → real-device E2E (46.9–46.10) → docs (46.11). Items 46.9–46.10 are launch gates and must run on a physical Android device, not only in CI.
>
> Already verified in current tree (keep, do not re-raise): build-number comparison already exists (`update_service.dart:27-28,52-62`); the release workflow already verifies the signer certificate, versionCode and versionName (`release-android.yml:162-191`), publishes `justus.apk` and checks the release asset before updating metadata (`release-android.yml:273-310`), validates `min_build <= build` and the `dev` branch (`scripts/release/release-android.js:10-14,31-48`), and writes `app_version.json` atomically with read-back (`scripts/release/update-app-version-remote.js:102-130`).

### 46.1 Include APK SHA-256 in release metadata, server API and Flutter model (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-18, on `dev`)** — Final release metadata now requires a lowercase 64-hex `sha256` (`scripts/release/release-android.js:74-79,126-183`, `scripts/release/update-app-version-remote.js:4-14,75-80`); the workflow hashes `dist/justus.apk`, uploads the digest artifact, merges it into metadata before publication, and verifies the uploaded release asset digest before the remote metadata update (`.github/workflows/release-android.yml:192-196,217-221,247-257,302-310`); the backend rejects missing/malformed hashes and exposes `sha256` (`Backend/services/versionService.js:9-17,58-67`), and `AppVersionResponse` parses it (`Flutter/lib/core/version/version_models.dart:12-32`). The pre-build `validate` artifact stays six-field and is completed in `publish`; Flutter still only parses the hash until 46.5 enforces it before install. · **Verification**: `node --test scripts/release/release-android.test.js scripts/release/sentry-backend-release.test.js` (25 pass), `cd Backend && npm test` (461 pass; lint 0 errors / 4 pre-existing warnings), `flutter analyze` (clean), `flutter test` (989 pass), workflow YAML parsed. · **Residual**: the real GitHub release/asset/SSH metadata write remains `Unverified — needs GitHub repo secrets/variables, release keystore, SSH host and reachable server` until 46.2; checksum verification before install is tracked in 46.5; docs update remains in 46.11.
- **Sources**: `update_implementations.md:26,32-37,58-86` (§3 integrity, §4, architecture).
- **Files**: `.github/workflows/release-android.yml:155-191,245-310`; `scripts/release/release-android.js:91-107`; `scripts/release/update-app-version-remote.js:4-11,66-71`; `scripts/release/release-android.test.js`; `Backend/services/versionService.js:34-55`; `Flutter/lib/core/version/version_models.dart:5-31`.
- **Defect**: release metadata has only version/build/min_build/force_update/apk_url/changelog; no `sha256` exists in `buildMetadata` (`release-android.js:91-107`), the remote writer whitelist (`update-app-version-remote.js:4-11`), the backend response (`versionService.js:48-55`) or the Flutter model (`version_models.dart:5-31`). The app cannot verify downloaded APK integrity.
- **Fix**:
  1. In the build job compute the lowercase SHA-256 of `dist/justus.apk` and upload it as an artifact. Because `validate` runs before the APK exists, inject/merge `sha256` into `release-metadata/app_version.json` in `publish` after the APK is built, then re-verify the uploaded release asset hash before updating the server.
  2. Require `sha256` (`^[0-9a-f]{64}$`) in `update-app-version-remote.js` REQUIRED_KEYS/validation, in `release-android.js` metadata validation, and in `Backend/services/versionService.js`; reject old metadata without it.
  3. Add `sha256` to `AppVersionResponse` (`fromJson`); missing/malformed values fail closed in the Flutter update flow before any install (46.5).
  4. Extend `scripts/release/release-android.test.js` and backend tests for valid/missing/malformed `sha256`.
- **Acceptance**: release metadata contains `sha256` equal to `sha256sum dist/justus.apk` and the uploaded asset digest; `GET /api/v1/app-version` exposes it; remote metadata update rejects missing/malformed hash; Flutter parses it; release and backend tests pass. `Unverified — needs GitHub release run and server` for the real workflow/remote step until 46.2/46.9 run.

### 46.2 Harden and execute the release workflow preflight (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-18, on `dev`)** — The APK identity step now rejects any build whose `aapt dump badging` package is not `com.fezze.justus`, alongside the existing signer certificate, versionCode and versionName checks (`.github/workflows/release-android.yml:188-192`), and the release documentation states the package and SHA-256 checks (`README.md:183`). Required repository configuration was verified by name only with `gh secret list`/`gh variable list`: 11/11 secret names and 6/6 variable names present. · **Verification**: `node --test scripts/release/release-android.test.js scripts/release/sentry-backend-release.test.js` (25 pass); workflow YAML parsed; `gh secret list --repo Fezze07/JustUS --app actions` and `gh variable list --repo Fezze07/JustUS` name checks passed. · **Residual**: the live `workflow_dispatch` preflight remains `Unverified` — `gh workflow run release-android.yml --ref dev` returns HTTP 404 because `release-android.yml` is not present on the default branch `main`, and current `dev` HEAD `f95794c` differs from the existing `v1.0.0` tag (`d8926d0`), so a real release requires a new version plus workflow availability on `main`; runtime validation of secret values and APK installation/device E2E remain for 46.9–46.10.
- **Sources**: `update_implementations.md:7-11,86` (§1 and final consideration).
- **Files**: `.github/workflows/release-android.yml:3-17,44-63,155-191,245-310`; `scripts/release/release-android.js`; `scripts/release/validate-release-signing.sh`; `README.md:178-185`.
- **Defect**: the workflow verifies signer certificate, versionCode and versionName (`release-android.yml:177-190`) but never asserts the APK package/applicationId is `com.fezze.justus`; repository evidence does not prove the required signing/SSH secrets and variables are configured or that the published APK installs (the workflow is manual `workflow_dispatch`, `:3-17`). A wrong package or missing secret could break updates after a green build.
- **Fix**:
  1. Extend `Verify release APK signing and identity` to assert `aapt dump badging` reports package `com.fezze.justus` in addition to the existing signer digest, versionCode and versionName checks; fail on mismatch. Keep `Flutter/android/app/build.gradle.kts:21,26,29-30` as the identity/version source.
  2. Verify required secrets (`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`, `SENTRY_AUTH_TOKEN`, `SSH_PRIVATE_KEY`, `SSH_KNOWN_HOSTS`, `SSH_HOST`, `SSH_PORT`, `SSH_USER`, `JUSTUS_DATA_DIR`) and variables (`SENTRY_ORG`, `SENTRY_FLUTTER_PROJECT`, `SENTRY_BACKEND_PROJECT`, `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `TURNSTILE_PUB_SITE_KEY`) with `gh secret list`/`gh variable list` (names only, never values), matching `README.md:185`.
  3. Run `workflow_dispatch` from `dev` with the updated workflow (after 46.1) and confirm release creation, asset verification, SHA-256 check and remote metadata write in order; keep existing `min_build`/branch/idempotent-tag/atomic-write safeguards.
- **Acceptance**: workflow run from `dev` passes validate/checks/build/publish; `aapt dump badging justus.apk` shows package `com.fezze.justus`, expected versionCode/versionName and the configured keystore certificate; missing/invalid secret fails before publication; remote metadata updates only after release asset URL and SHA-256 checks pass; `node --test scripts/release/release-android.test.js` passes. `Unverified — needs GitHub repo secrets/variables, release keystore, SSH host and a real Android device`.

### 46.3 Move the automatic update check into the app startup flow (🔴 CRITICAL)
- [ ] **Status: OPEN**
- **Sources**: `update_implementations.md:13-20,74-76` (§2 and architecture).
- **Files**: `Flutter/lib/features/auth/screens/splash_screen.dart:18-51`; `Flutter/lib/features/home/screens/homepage_screen.dart:26-27,42-51`; `Flutter/lib/core/version/update_service.dart:22-67`; `Flutter/lib/features/settings/screens/profile_screen.dart:45-53`; `Flutter/test/version_update_test.dart:663-700`.
- **Defect**: the only automatic check runs in `HomepageScreen.initState` (`homepage_screen.dart:45-50`) once per Homepage lifecycle; users routed to login, partner/invite, onboarding or other non-home surfaces never check for updates. Checking must happen on every cold start before post-auth navigation, not depend on reaching Homepage. Current build-number comparison (`packageInfo.buildNumber` vs `versionInfo.build`, `update_service.dart:27-28,52-62`) and silent return on network failure (`:37-43`) must be preserved.
- **Fix**:
  1. Run one startup update check from the splash/bootstrap path before `AuthNavigationUtils.determinePostAuthRouteName`/`pushReplacementNamed` (`splash_screen.dart:35-51`) for every cold launch and every post-auth destination. Remove the automatic check from `HomepageScreen` (`homepage_screen.dart:26-27,42-51`).
  2. Use one app-scoped update coordinator for startup and manual checks, guarding repeated startup calls/rebuilds; keep `showNoUpdateToast` semantics for the manual Profile trigger. Do not block indefinitely while fetching; on timeout/network error/invalid metadata continue to the normal auth route without crash and without showing a mandatory gate, reporting an error only for manual checks.
  3. Keep build-number comparison (`localBuild` vs `serverBuild`, `min_build`), never compare version strings as the decision, and keep the `kIsWeb` no-op.
- **Acceptance**: cold start on login/partner/onboarding/main paths calls `GET /api/v1/app-version` once before navigation; every new app launch checks again; server offline/5xx/invalid JSON does not crash, hang or force onboarding; newer build with equal/greater textual version is detected by build number; manual Profile check still reports "up to date"/network error; focused tests cover startup timing and failures (update source-scan assertions at `version_update_test.dart:663-700`).

### 46.4 Download APK inside the app with progress and retry (🔴 CRITICAL)
- [ ] **Status: OPEN**
- **Sources**: `update_implementations.md:22-25,74-84` (§3 and architecture).
- **Files**: `Flutter/lib/core/version/update_service.dart:111-137`; new downloader/service under `Flutter/lib/core/version/` and download UI; `Flutter/lib/core/localization/intl_en.arb:290-297`, `Flutter/lib/core/localization/intl_it.arb:320-327`; `Flutter/pubspec.yaml:24,39` (`http`, `path_provider` already present).
- **Defect**: "Update now" calls `_launchUpdateUrl`, which opens `apk_url` in the external browser via `url_launcher` (`update_service.dart:111-137`); there is no in-app HTTP download, progress (percent/received/total), temporary-file lifecycle or retryable error UI.
- **Fix**:
  1. Implement in-app streaming download using existing `http` + `path_provider` into a private temporary/cache file; handle HTTP errors, unknown content length (indeterminate progress), timeouts, cancellation/disposal and partial-file cleanup; reject non-HTTPS or malformed URLs.
  2. Replace the external-browser action with a single-instance download flow showing percent plus downloaded/total bytes, disabling duplicate taps, and showing a localized error with Retry on failure. Do not open a browser for the APK; keep the update dialog/gate alive during download/install.
  3. Add localized strings to both ARB files and regenerate localizations.
- **Acceptance**: tapping Update now downloads `justus.apk` inside the app; UI shows percent/received/total bytes progressively; HTTP/network failure shows a retryable error without crash or browser launch; no APK download path calls `launchUrl`/external application; fake-`http.Client` tests cover progress, unknown length, failure and retry.

### 46.5 Verify downloaded APK SHA-256 before allowing installation (🔴 CRITICAL)
- [ ] **Status: OPEN**
- **Sources**: `update_implementations.md:26,72,78-84` (§3 integrity and architecture).
- **Files**: `Flutter/lib/core/version/version_models.dart:5-31`; `Flutter/lib/core/version/update_service.dart`; downloader from 46.4; `Flutter/pubspec.yaml:49` (`crypto` already present).
- **Dependencies**: 46.1, 46.4.
- **Defect**: `AppVersionResponse` has no checksum field and the update flow never hashes the downloaded file; it launches the URL directly (`update_service.dart:111-137`). A corrupted or tampered APK would be offered to the installer.
- **Fix**:
  1. Parse `sha256` into `AppVersionResponse` from 46.1 and fail closed when metadata has no valid 64-hex hash (show retryable error, never invoke installer).
  2. After download, compute the file's SHA-256 (chunked hashing via existing `crypto`/`dart:io`) and compare lowercase hex with metadata before any install call; on mismatch delete the file, do not install and show a clear retryable error.
  3. Ensure the installer bridge (46.6) only accepts paths that passed verification.
- **Acceptance**: unit tests prove matching hash reaches the installer boundary; mismatched hash or missing/malformed metadata hash aborts, deletes/blocks the file and shows an error; corrupted-APK device test in 46.10 blocks install visibly; normal download installs only after hash match.

### 46.6 Integrate Android package installer and unknown-sources permission flow (🔴 CRITICAL)
- [ ] **Status: OPEN**
- **Sources**: `update_implementations.md:27-30,78-84` (§3 installation and architecture).
- **Files**: `Flutter/android/app/src/main/AndroidManifest.xml:1-9`; `Flutter/android/app/src/main/kotlin/com/fezze/justus/MainActivity.kt:1-5`; new `Flutter/android/app/src/main/res/xml/apk_file_paths.xml`; new Flutter platform-channel installer service; `Flutter/lib/core/version/update_service.dart` and download UI from 46.4.
- **Dependencies**: 46.4, 46.5.
- **Defect**: the manifest declares only `INTERNET`/`POST_NOTIFICATIONS` (`AndroidManifest.xml:1-4`) with no `REQUEST_INSTALL_PACKAGES`, `FileProvider` or install intent; `MainActivity` is a bare `FlutterActivity` (`MainActivity.kt:1-5`). Android cannot install the downloaded APK, and there is no unknown-sources permission or installer-failure handling.
- **Fix**:
  1. Add `REQUEST_INSTALL_PACKAGES` to the manifest and configure `androidx.core.content.FileProvider` with an authority unique to `com.fezze.justus` and `apk_file_paths.xml` exposing only the download directory.
  2. Add a platform channel in `MainActivity.kt` to check install permission, open unknown-sources settings for JustUS, and launch the system package installer with a FileProvider URI (`ACTION_VIEW`, type `application/vnd.android.package-archive`, `FLAG_GRANT_READ_URI_PERMISSION`, or a PackageInstaller session). Handle API 24–25 global unknown sources and Android 8+ `canRequestPackageInstalls`/`ACTION_MANAGE_UNKNOWN_APP_SOURCES`, re-checking permission when returning to the app.
  3. If permission is missing, explain why and open settings, proceeding to install once granted. On denied permission, user cancel, invalid APK or installer failure, keep the app usable with a localized error and retry. Keep applicationId `com.fezze.justus` and the same signing certificate (`build.gradle.kts:21,26`) so updates preserve data; do not clear session/tokens on update.
- **Acceptance**: on a real device (46.10) a verified APK triggers unknown-sources flow when needed then the system installer; granting installs the update; denying/cancel/failure returns a clear retryable error; mocked platform-channel tests cover permission granted/denied and install failure; relaunch keeps the existing logged-in session/data.

### 46.7 Enforce mandatory updates app-wide and suppress duplicate prompts (🔴 CRITICAL)
- [ ] **Status: OPEN**
- **Sources**: `update_implementations.md:32-37,80-84` (§4 and architecture).
- **Files**: `Flutter/lib/core/version/update_service.dart:20-25,54-66,69-128`; `Flutter/lib/features/home/screens/homepage_screen.dart:26-27,42-51`; `Flutter/lib/features/settings/screens/profile_screen.dart:45-53,363-380`; startup coordinator from 46.3.
- **Dependencies**: 46.3, 46.4, 46.5, 46.6.
- **Defect**: `mandatory = forceUpdate || localBuild < minBuild` exists (`update_service.dart:61-62`), but its dialog is only shown from HomepageScreen after initialization (`homepage_screen.dart:42-51`) and overlays only that route; login/partner/onboarding routes remain usable without seeing it. `_isDialogShowing` is per-instance (`update_service.dart:20,74`) and never resets for mandatory dialogs (`:125-127`), while `ProfileScreen._checkUpdate` creates a fresh `UpdateService()` each time (`profile_screen.dart:49,379`), so startup and manual checks can nest/duplicate prompts.
- **Fix**:
  1. Move prompt state into the single app-root update coordinator from 46.3: one in-flight check and at most one dialog/gate at a time across startup, navigation and Profile manual checks; use the coordinator in `ProfileScreen` instead of new `UpdateService()` instances (adjust source-scan tests).
  2. For `force_update == true` or `localBuild < min_build` when a newer build exists, show a root-level non-dismissible gate that blocks every route (login, partner, onboarding, main, deep links) with only the update action: no Later, no back/barrier dismissal, no route bypass on relaunch while required. For optional updates keep Later, which closes the prompt and lets the user continue.
  3. Preserve decision semantics: no prompt when `localBuild >= serverBuild`; mandatory when `forceUpdate` or `localBuild < minBuild`; compare build numbers only. Prevent concurrent manual checks or route replacement from bypassing the gate.
- **Acceptance**: widget tests with forced metadata block every entry route and ignore back/barrier; optional update can be dismissed with Later and the app continues; `min_build` blocks old builds and not new ones; startup + Profile manual check together shows exactly one dialog; no duplicate dialog remains after Retry/close; update existing `version_update_test.dart` expectations for the shared coordinator.

### 46.8 Add/update Flutter tests for the complete update flow (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `update_implementations.md:17-20,34-37,74-86`.
- **Files**: `Flutter/test/version_update_test.dart:69-160,284-410,439-700`; new/extended tests for downloader, installer channel and startup/gate coordinator.
- **Dependencies**: 46.3–46.7.
- **Defect**: current tests cover payload parsing, the mandatory truth table, dialog dismissal and old `url_launcher` external-link behavior (`version_update_test.dart:521-551`), but there is no coverage for startup ordering, network-failure non-blocking across routes, app-wide mandatory gate/dedupe, streaming download progress/retry, SHA-256 failure or Android permission/installer branches; old source-scan tests assert Homepage/Profile call sites (`:663-700`) and will break after moving to the coordinator.
- **Fix**:
  1. Add startup tests proving one check per cold launch before navigation for login/partner/onboarding/main destinations, and offline/error paths complete navigation without crash or gate.
  2. Add single-coordinator/dedupe, forced vs optional and `min_build` tests across routes; update old external-launch expectations to verified download/install behavior.
  3. Add fake-HTTP download tests (progress, unknown length, failure, retry, partial cleanup), SHA-256 match/mismatch/missing tests, and mocked MethodChannel tests for permission granted/denied, installer success/failure/cancel.
- **Acceptance**: `flutter test` passes including all new tests; no test expects `url_launcher`/external browser for APK download; tests fail if startup check returns to Homepage, mandatory gate becomes dismissible/bypassable, checksum verification is skipped or duplicate prompts return.

### 46.9 Real-device E2E: startup check, optional/forced updates and offline behavior (🔴 CRITICAL — launch gate)
- [ ] **Status: OPEN**
- **Sources**: `update_implementations.md:39-56` (§5 rows: Prima installazione, Nessuna nuova versione, Nuova versione disponibile, Aggiornamento facoltativo, Aggiornamento obbligatorio, Server temporaneamente offline).
- **Files**: signed release artifacts from 46.2/46.4–46.7; `app_version.json` on the live server; physical Android device.
- **Dependencies**: 46.2, 46.3, 46.7.
- **Defect**: there is no executed proof that a newly installed signed release APK follows the startup/update decision matrix on a real device; CI/tests cannot prove device, installer and network behavior.
- **Fix**:
  1. Install the signed release APK (build N) as a first installation on a physical Android device and verify normal login/main access when `app_version.json` advertises no newer build.
  2. Publish metadata for N+1 with `force_update=false`, `min_build<=N`: verify the update dialog appears before normal navigation and Later allows continued use. Publish `force_update=true` (and separately `min_build=N+1`): verify every route is blocked and no skip/back bypass exists.
  3. Put the device offline/stop the test server and launch: verify no crash, no hang, normal login/home access and no false mandatory update. Restore server and verify the next launch checks again.
  4. Record device/model, Android version, installed build, metadata values and observed outcomes in this item's status line.
- **Acceptance**: every listed row passes on the physical device with recorded evidence; first installation installs correctly, optional can be skipped, mandatory/min_build cannot be bypassed, offline causes no crash. `Unverified — needs a real Android device, signed release APK, GitHub release and reachable server/SSH` until executed.

### 46.10 Real-device E2E: in-app download, checksum rejection, upgrade and session/data retention (🔴 CRITICAL — launch gate)
- [ ] **Status: OPEN**
- **Sources**: `update_implementations.md:45-56,86` (§5 rows: Download APK, APK con checksum errato, Installazione nuova versione, Riavvio applicazione; §3 and final consideration).
- **Files**: release APK builds N and N+1 signed with the same keystore/applicationId `com.fezze.justus`; `app_version.json` with `sha256`; physical Android device.
- **Dependencies**: 46.1, 46.2, 46.4, 46.5, 46.6, 46.9.
- **Defect**: there is no executed proof that the app downloads internally, verifies SHA-256, invokes Android's installer and upgrades an existing installation without losing session/data; corrupt-APK and installer-failure paths are unverified on device.
- **Fix**:
  1. From build N installed and logged in, publish build N+1 metadata with matching `sha256`; tap Update now; verify in-app progress (percent/bytes), SHA-256 verification, unknown-sources flow if applicable, system installer completion and relaunch on build N+1 with session/local data intact.
  2. Test rejection: serve a tampered/corrupted APK or wrong `sha256`; verify the app refuses to install with a clear error and retry. Test installer cancel/failure on device and verify clear error/retry.
  3. Verify both APKs have package `com.fezze.justus`, the same signing certificate digest and expected versionCode/versionName; verify first install from the published APK also works. Record results in the status line.
- **Acceptance**: all listed rows pass on the physical device: first install works, in-app download completes with progress, bad checksum blocks installation, upgrade installs N+1, relaunch preserves login/session/local data, failure paths show retryable messages. `Unverified — needs a real Android device, two signed release builds with the same keystore, GitHub release and reachable server/SSH` until executed.

### 46.11 Update user/architecture/release docs for the APK update behavior (🟢 LOW)
- [ ] **Status: OPEN**
- **Sources**: `update_implementations.md:58-86`.
- **Files**: `README.md:178-185`; `docs/features/miss-you/doc.md:230-237,264-265`; `docs/features/profile-settings/doc.md:133,340-341`; `docs/app/architecture/doc.md:175,419-422,563`; `docs/backend/api-architecture/doc.md:171-172` (only files whose behavior changed).
- **Dependencies**: 46.1–46.10.
- **Defect**: docs describe the pre-launch implementation: automatic check only on `HomepageScreen` with `_updateChecked`, Update now launching the APK URL via `url_launcher`, and `app_version.json` without SHA-256; these become false once 46.1–46.7 land.
- **Fix**:
  1. Update docs to describe current behavior: startup check before navigation, app-wide mandatory/optional gate, in-app download progress, SHA-256 verification, Android installer/permissions/session retention, and release metadata `sha256` plus package-name verification.
  2. Remove stale statements about Homepage-only checking and external-browser APK launch; do not add history/status notes.
- **Acceptance**: grep for old claims (Homepage automatic check, `url_launcher` APK launch, metadata field list without `sha256`) returns no stale matches; docs match live code and links/sections remain valid.

---

# Phase 47 — Drive Realtime/Sync Corrections & Parallel Media Upload

### 47.1 Avoid Drive refetch triggered by the device's own upload INSERT (🟡 MEDIUM)
- [ ] **Status: OPEN**
- **Sources**: `drive_corrections.md` §1 (lines 1-42).
- **Files**: `Flutter/lib/core/realtime/handlers/drive_realtime_handler.dart:29-67`; `Flutter/lib/core/realtime/drive_tombstone_batch.dart:7-11,31-85`; `Flutter/lib/features/drive/state/drive_state.dart:50,144-175`; `Flutter/lib/features/drive/state/drive_mutation_coordinator.dart:30-50`; tests `Flutter/test/drive_realtime_handler_test.dart:190-218,255-273`, `Flutter/test/realtime_sync_service_test.dart:442-517`.
- **Dependencies**: 47.2.
- **Defect**: `DriveRealtimeHandler.onNewEvent()` treats every `drive_items` INSERT as a refresh (`drive_realtime_handler.dart:38-43`: `eventType == sb.PostgresChangeEvent.insert ... _batch.markRefresh()`), and `_applyBatch()` then calls `DriveState.refreshFromRealtime()` (`:53-66`). After a local upload, `DriveMutationCoordinator.upload()` inserts the returned item locally only after the upload HTTP request completes (`drive_mutation_coordinator.dart:35-49`, `_sync.insertItem(value)` at `:46`); the backend row INSERT Realtime event can arrive before that and always causes a redundant Drive refresh on the uploading device. `DriveTombstoneBatch` accumulates only tombstones and a refresh flag (`drive_tombstone_batch.dart:7-11,31-34`), and `DriveState` exposes no public way to await in-flight local uploads (`drive_state.dart:50,144-175` only toggles `_isUploading`). Partner devices must still sync; `drive_items` has no author column, so ownership must be recognized only by whether the INSERT ID is already in the local list after uploads settle.
- **Fix**:
  1. Extend `DriveTombstoneBatch` (and its sink signature) to accumulate deduplicated `drive_items` INSERT item IDs separately from tombstones and the refresh flag, preserving debounce (150 ms), `useGeneration`/`configGeneration` checks, `clear`/`dispose` behavior and error re-buffering/merge (including pending insert IDs) on flush failure.
  2. In `DriveRealtimeHandler.onNewEvent()`, route `drive_items` INSERT rows with a parseable `id` to the new insert-ID bucket instead of `markRefresh()`; keep UPDATE (active refresh, soft-delete tombstone), reactions (refresh), DELETE (tombstone) and missing-ID fallback behavior working as today.
  3. Add a public `DriveState` facade API to await in-flight local uploads (track the active upload future through `addFileItemR2()`/`_mutations.upload()` including the local insertion, resolving on success and failure) so `DriveRealtimeHandler` never reads private fields.
  4. In `_applyBatch()`, after applying tombstones and respecting the generation check, if the batch has INSERT IDs: wait for in-flight local uploads, then check each received ID against the loaded Drive/Favorites lists via the facade/coordinator. If all IDs are already present, perform no sync. If at least one ID is missing (partner insert, or a failed local upload whose row exists on the server), trigger one Drive sync through the unified changed-check flow (`syncIfChanged()`, i.e. the 47.2-backed `DriveState.refreshFromRealtime()` path). Also preserve the refresh flag path for UPDATE/reactions, so a mixed batch triggers at most one sync request.
  5. Keep dedupe, debounce, error handling and generation protection; do not use any event-author field (`drive_items` has none).
- **Acceptance**: an uploading device receiving its own INSERT performs no refetch; the partner device receiving that INSERT syncs the new element; an INSERT arriving before upload completion waits for the upload and then recognizes the local element; a failed upload whose ID is not local afterwards still triggers a sync; a batch with multiple local and remote IDs produces one sync request; UPDATE, reactions and tombstone behavior is unchanged; tests updated in `drive_realtime_handler_test.dart` (existing insert-refresh expectations at `:190-218,255-273`) and `realtime_sync_service_test.dart` (`:473-488`) plus new regression cases; `flutter analyze` and full `flutter test` pass.

### 47.2 Unify Drive synchronization behind `syncIfChanged()` with incremental sync and single-flight coalescing (🟠 HIGH)
- [ ] **Status: OPEN**
- **Sources**: `drive_corrections.md` §2 (lines 44-107).
- **Files**: `Flutter/lib/features/drive/state/drive_sync_coordinator.dart:30-35,50,126-169,171-259,291-340,393-411`; `Flutter/lib/features/drive/state/drive_state.dart:69-89,117-125`; `Flutter/lib/features/drive/data/drive_repository.dart:7,47-70,78-110`; tests `Flutter/test/drive_sync_coordinator_test.dart`, `Flutter/test/drive_realtime_handler_test.dart`, `Flutter/test/realtime_sync_service_test.dart`, `Flutter/test/drive_sync_test.dart:318-351,390-430`.
- **Defect**: `DriveSyncCoordinator.refreshFromRealtime()` (`drive_sync_coordinator.dart:294-340`) runs a full refresh: it probes (`:300`), reads tombstones (`:308-310`), calls `_repo.fetchDriveItems()` (`:313`) and replaces the list with the first page (`:321-323`), even though incremental `sync()` (`:176-259`) and the repository's `fetchDriveItemsIncremental()`/`fetchDeletedDriveItemsIncremental()` (`drive_repository.dart:47-70,78-110`) already exist. `sync()` and `refreshFromRealtime()` return immediately when `_isSyncing` is true (`drive_sync_coordinator.dart:177-178,295-296`), and `DriveState.syncDriveItems()`/`refreshFromRealtime()` also drop requests while syncing (`drive_state.dart:86-89,117-125`): a request arriving during a sync is lost and no pending/coalescing flag exists. A single reaction, insert or lifecycle resume therefore costs a full first-page refetch instead of the probe-gated incremental path, and simultaneous requests can be silently ignored.
- **Fix**:
  1. Add `DriveSyncCoordinator.syncIfChanged()` as the single entry point for changed-check-driven synchronization (Realtime and lifecycle): when triggered by a new Realtime event invalidate the probe first, run `hasChanges()`, return immediately when no server changes exist, and call `sync()` only when changes are reported. Keep the 10-second memoized probe (`probeTtl`, `:30`) reused from `hasChanges()` by `sync()` so no second probe RPC is issued.
  2. Change `DriveState.refreshFromRealtime()` (facade) and the coordinator's realtime path to use `syncIfChanged()` instead of the full first-page body; remove the `refreshFromRealtime()` full refetch for normal Realtime events. Keep the existing full initial fetch in `sync()` only for the no-list/no-checkpoint first sync (`:194-230`) and use the incremental branch (`:232-253`) once a checkpoint exists.
  3. Implement single-flight handling for all sync requests: no concurrent synchronizations, no dropped requests while `_isSyncing` — accumulate an in-flight `Future` and a pending-request flag (or equivalent) on the coordinator; when the current sync finishes (success or failure), run at most one follow-up incremental check if requests arrived meanwhile. Coalesce near-simultaneous Realtime and lifecycle requests into one check/sync; remove/avoid early `isSyncing` returns that drop the request at `DriveState`/coordinator level.
  4. Keep error handling, checkpoints, cache/favorites persistence, tombstone reconciliation, stale-cache reconciliation (90 days), `configGeneration`/identity resets and `realtimeRefreshRevision` semantics unchanged; keep 30-item page size and existing incremental queries/RPCs (no schema/backend/new query changes).
  5. Update callers/tests: `drive_sync_coordinator_test.dart`, `drive_realtime_handler_test.dart`, `realtime_sync_service_test.dart`, and `drive_sync_test.dart` cases that call `refreshFromRealtime()` expecting a full first-page refetch (`:318-351,390-430`) so they advance `maxUpdatedAt` and assert incremental behavior/tombstone reconciliation.
- **Acceptance**: no server change → one change-probe call and zero active/tombstone queries; one server change → incremental sync without reloading the full first active page; a first sync without checkpoint still uses the initial fetch; tombstones are still applied correctly; two simultaneous requests never start concurrent syncs; an event arriving during a sync is processed and not lost; nearby requests are coalesced; existing error/checkpoint/cache/favorites/stale-reconciliation behavior is preserved; `flutter analyze` and full `flutter test` pass.

### 47.3 Skip the global refresh when returning from the Drive camera/picker (🟡 MEDIUM)
- [ ] **Status: OPEN**
- **Sources**: `drive_corrections.md` §3 (lines 109-158).
- **Files**: `Flutter/lib/core/realtime/realtime_connection.dart:110-143,145-215,246-371`; `Flutter/lib/core/realtime/realtime_sync_service.dart:153-177,251-279`; `Flutter/lib/core/realtime/realtime_sync_scope.dart:135-138`; `Flutter/lib/features/drive/screens/drive_screen.dart:692-717`; `Flutter/lib/shared/utils/ui/media_picker_service.dart:27-131`; `Flutter/lib/features/settings/screens/profile_screen.dart:158`; tests `Flutter/test/realtime_sync_service_test.dart:519-646` (+ targeted DriveScreen integration test).
- **Dependencies**: 47.2.
- **Defect**: `DriveScreen._pickFile()` awaits `MediaPickerService.showPickerSheet(context)` directly (`drive_screen.dart:692-694`). On Android the camera/picker can send the app through `paused`/`hidden`; `RealtimeSyncConnection.didChangeAppLifecycleState()` then unsubscribes (`realtime_connection.dart:127-133`), and on resume `flush()` schedules reconnect with `refreshAfterSubscribe: true` (`:118-126,139-143`). When the channel reports `subscribed`, `subscribe()` calls `_refreshAll()` (`:322-324`), which refetches mood, homepage, partner, auth partnership, bucket, game, drive and profile (`realtime_sync_service.dart:266-278`). Opening the Drive picker/camera therefore triggers an unnecessary global app refresh. `MediaPickerService.showPickerSheet()` is shared with `ProfileScreen` (`profile_screen.dart:158`), so global picker behavior must not change.
- **Fix**:
  1. Add a scoped external-activity marker to the existing Realtime stack (`RealtimeSyncService`/`RealtimeSyncConnection`, already exposed via `RealtimeSyncScope`'s `Provider<RealtimeSyncService>.value` at `realtime_sync_scope.dart:135-138`) — no new service/dependency. It records whether the app actually entered `paused`, `hidden` or `detached` while the scope was active.
  2. Activate this scope only around `MediaPickerService.showPickerSheet()` in `DriveScreen._pickFile()`, ending it reliably in `finally` (picker cancel, error and normal completion) so no flag can stick and suppress later refreshes. Do not modify `MediaPickerService` globally; ProfileScreen picker behavior stays unchanged.
  3. On resume during an active scope that recorded a real suspension: reconnect the channel normally, skip `_refreshAll()` for that specific resume, and run one targeted Drive synchronization via `syncIfChanged()` (47.2) to recover missed events. If no real suspension occurred, preserve current behavior (no extra sync); normal background resume still runs `_refreshAll()`, and `inactive → resumed` still does not reconnect or refresh.
  4. Clear the scope/consumed-suspension state on resume completion, picker end, identity/config changes and dispose; handle multiple lifecycle transitions while the scope is active safely.
- **Acceptance**: Drive camera/picker open reconnects Realtime without `_refreshAll()`; on return one targeted Drive sync runs; a normal background resume still runs `_refreshAll()` as before; `inactive → resumed` still produces no reconnect/refresh; a cancelled picker without suspension triggers no additional sync; ProfileScreen picker behavior is unchanged; the scope is always closed even on exceptions; `realtime_sync_service_test.dart` lifecycle tests (including added camera-scope cases) and targeted DriveScreen integration test pass; `flutter analyze` and full `flutter test` pass.

### 47.4 Upload the original file and thumbnail to R2 concurrently (🟡 MEDIUM)
- [ ] **Status: OPEN**
- **Sources**: `drive_corrections.md` §4 (lines 160-215).
- **Files**: `Flutter/lib/core/media/media_service.dart:26-315,356-381,424-476`; new dedicated test (e.g. `Flutter/test/media_service_upload_test.dart`; verified no existing test covers `uploadMedia` — only `media_mime_test.dart`, `drive_models_test.dart`, `media_temp_cleanup_test.dart` reference `MediaService`).
- **Defect**: After one batch presign request (`media_service.dart:131-167`), `uploadMedia()` PUTs the original synchronously (`:181-206`, `_http.put` at `:183`) and only then reads the thumbnail presigned URL and PUTs the thumbnail (`:208-229` via `_putThumbnail()` `:424-476`), although both signed URLs are already available. Both operations also share the single mutable stage/`Stopwatch` logging state (`:37-42`), which cannot measure the two parallel uploads independently.
- **Fix**:
  1. Keep thumbnail generation (`:110-128`), the single batch `createMediaUploadUrls()` request/payload/contract (`:131-151`) and `skipRegistration` (profile) behavior unchanged.
  2. After presign, start the original PUT and the thumbnail PUT concurrently (thumbnail only when generated and its presigned entry has `success == true`; otherwise skip as today). Original remains mandatory: its failure fails the whole upload and must not call `completeMediaUpload()`. Thumbnail remains best-effort: presign failure skips its upload, PUT non-200/exception yields `null`, and thumbnail failure never blocks original completion. Await both outcomes before continuing; ensure temp-file cleanup in `finally` still runs after both operations finish.
  3. Call `completeMediaUpload()` only after the original upload succeeds and the thumbnail outcome is known; include `metadata.thumbnail` only when the thumbnail was uploaded successfully. Preserve payload format, compression, backend notification handling and exception/log behavior.
  4. Give each parallel upload independent timing (no shared `Stopwatch` for concurrent operations) so `original_upload` and `thumbnail_upload` logs report correct independent durations and failure stages.
  5. Add a dedicated test with a fake `http.Client` and `Completer` gates (plus mocked `ApiService`/presign responses) covering: both PUTs start before either completes; both succeed → `completeMediaUpload()` receives thumbnail key; thumbnail PUT failure → original registered without `metadata.thumbnail`; thumbnail presign failure → original still uploaded; original failure → `completeMediaUpload()` not called; independent duration logs.
- **Acceptance**: original and thumbnail PUTs start without waiting for each other; both succeed → metadata carries thumbnail key; thumbnail failure still registers original without thumbnail key; original failure prevents `completeMediaUpload()`; thumbnail presign failure does not block original; logs report correct independent durations; new upload tests pass alongside `flutter analyze` and full `flutter test`.

### 47.5 Make the incremental Drive sync test deterministic by awaiting the actual sync (🟡 MEDIUM)
- [ ] **Status: OPEN**
- **Sources**: `drive_corrections.md` §5 (lines 217-256).
- **Files**: `Flutter/test/drive_sync_test.dart:540-572` (and sibling tests using the same fixed-turn wait if touched); `Flutter/lib/shared/utils/state/base_state.dart:52-71`; `Flutter/lib/features/drive/state/drive_state.dart:69-89`; `Flutter/lib/features/drive/state/drive_sync_coordinator.dart:176-259`; `Flutter/test/test_helpers/settle_helpers.dart:10-12`.
- **Dependencies**: 47.2.
- **Defect**: `DriveState.initialLoad()` calls `loadWithChangeDetection()`, which loads the cache, checks changes and starts the network sync with `unawaited(fetchFromNetwork())` (`base_state.dart:52-71`, `drive_state.dart:71-84`), so `await state.initialLoad()` returns before synchronization finishes. The test `incremental sync pages through a full first response before advancing the checkpoint` (`drive_sync_test.dart:540-572`) waits with `await settleMicrotasks()` (`:560-561`), a fixed `pumpEventQueue(times: 100)` (`settle_helpers.dart:10-12`), then asserts the checkpoint (`:568-569`); on a loaded CI runner such as GitHub Actions Windows those 100 turns can finish before the sync pipeline does, leaving the stale `2026-01-31` checkpoint. The next test (`:574-611`) already waits on the observable checkpoint change rather than only fixed turns.
- **Fix**:
  1. Expose an awaitable for the currently in-flight synchronization from `DriveSyncCoordinator` using the same in-flight `Future`/single-flight mechanism introduced by 47.2 (e.g. a public `waitForSync()`/`activeSync` future, surfaced through the `DriveState` facade if needed); do not add a second independent tracking mechanism.
  2. Update the failing test (and sibling tests in `drive_sync_test.dart` that rely on the same fixed-turn wait for background sync) to await actual completion of the whole sync pipeline — all incremental pages, tombstone reconciliation and cache writes — before checking items, repository call counts and the checkpoint; ensure no sync remains running when the test ends.
  3. Remove the `settleMicrotasks()`/arbitrary-turn reliance from that test; do not add artificial delays or retries, and do not make `loadWithChangeDetection()` synchronous/blocking — preserve the intentional cache-first background network load.
- **Acceptance**: the test awaits the real end of the synchronization; both incremental calls complete (30-item first page plus the next empty page); the checkpoint advances only after the whole pipeline finishes; assertions on item count, repository calls and checkpoint are stable across repeated runs on GitHub Actions Windows; `flutter analyze` and full `flutter test` pass.
