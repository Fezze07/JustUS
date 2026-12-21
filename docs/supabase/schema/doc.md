# Supabase Database Schema & Architecture Analysis

## Overview

This document presents the reverse-engineering analysis of the **Supabase PostgreSQL Database Schema** for the JustUS platform. 

> [!NOTE]
> **Authoritative Remote Database Schema Synchronized**
> The full database schema is exported declaratively to `supabase/schemas/public/`, which is the source of truth. All objects, data types, constraints, functions, triggers, and RLS policies documented herein are **100% verified against real database SQL definitions**.

---

## Database Source & Verification Status

- **Declarative Schema Path:** `supabase/schemas/public/` (source of truth)
- **Verification Status:** **100% VERIFIED FROM REAL DATABASE DEFINITION**

---

## Table & Constraint Specifications (23 Tables)

### 1. Core Users & Partnership Domain

#### `users`
- **SQL Source:** `supabase/schemas/public/tables/users.sql`
- **Columns:**
  - `id`: `integer` NOT NULL DEFAULT `nextval('users_id_seq'::regclass)`
  - `auth_id`: `uuid` UNIQUE
  - `email`: `character varying(255)` UNIQUE
  - `created_at`: `timestamp with time zone` DEFAULT `now()`
  - `updated_at`: `timestamp with time zone` DEFAULT `now()`
- **Constraints:**
  - `users_pkey` (PRIMARY KEY: `id`)
  - `users_auth_id_key` (UNIQUE: `auth_id`)
  - `users_email_key` (UNIQUE: `email`)
  - `users_auth_id_fkey` (FOREIGN KEY: `auth_id` REFERENCES `auth.users(id)` ON DELETE CASCADE)
- **Triggers:** `set_public_users_updated_at` (BEFORE UPDATE EXECUTE `util_set_updated_at()`), `guard_public_users_identity` (BEFORE UPDATE EXECUTE `users_guard_identity()`) — rejects any client change to `auth_id` or `email` (`API-VALIDATION-015` / SQLSTATE `42501`); `postgres` and `service_role` may still write them
- **RLS Policies:**
  - `users_select_self` (FOR SELECT, `TO authenticated`, USING `auth_id = (SELECT auth.uid())`)
  - `users_insert_service_role` (FOR INSERT, `TO service_role`, WITH CHECK `true`)
- **Grants:** read-only for clients (39.6, see `docs/fixing-phase-log.md` § Item index) — `anon` and `authenticated` hold `SELECT` only; `user_create_from_auth()` provisions rows, and `postgres`/`service_role` keep full access. `users_id_seq` is closed to client roles.

#### `user_profiles`
- **SQL Source:** `supabase/schemas/public/tables/user_profiles.sql`
- **Columns:**
  - `user_id`: `integer` NOT NULL
  - `display_name`: `text`
  - `profile_pic_url`: `text`
  - `partnership_code`: `text` UNIQUE
  - `profile_onboarding_completed_at`: `timestamp with time zone` DEFAULT `NULL` — personal onboarding completion timestamp; nullable and not tied to partnership lifecycle
  - `created_at`: `timestamp with time zone` DEFAULT `now()`
  - `updated_at`: `timestamp with time zone` DEFAULT `now()`
- **Constraints:**
  - `user_profiles_pkey` (PRIMARY KEY: `user_id`)
  - `user_profiles_partnership_code_key` (UNIQUE: `partnership_code`)
  - `user_profiles_user_id_fkey` (FOREIGN KEY: `user_id` REFERENCES `users(id)` ON DELETE CASCADE)
- **Triggers:** `set_public_user_profiles_updated_at` (BEFORE UPDATE EXECUTE `util_set_updated_at()`)
- **RLS Policies:**
  - `profiles_insert_self` (FOR INSERT WITH CHECK `user_id = user_current_id()`)
  - `profiles_select_self_or_partner` (FOR SELECT, `TO authenticated`, USING `user_id = user_current_id() OR private.is_related_user(user_id)`)
  - `profiles_update_self` (FOR UPDATE USING + WITH CHECK `user_id = user_current_id()`)
- **Grants:** table-level `UPDATE` is revoked from `anon` and `authenticated`; `authenticated` holds `SELECT`, `INSERT`, `DELETE` and column-level `UPDATE` only on `display_name` and `profile_pic_url`; `anon` holds no `UPDATE` (its other table grants are inert under the `TO authenticated` RLS policies); `postgres`/`service_role` keep full access. `profile_onboarding_completed_at` is not client-writable and is stamped only by `private.profile_stamp_onboarding()`.

#### `partnerships`
- **SQL Source:** `supabase/schemas/public/tables/partnerships.sql`
- **Columns:**
  - `id`: `integer` NOT NULL DEFAULT `nextval('partnerships_id_seq'::regclass)`
  - `user_id_1`: `integer`
  - `user_id_2`: `integer`
  - `status`: `character varying(50)` DEFAULT `'accepted'`
  - `anniversary_date`: `date`
  - `couple_emojis`: `text` NOT NULL DEFAULT `'❤️'` — shared couple emoji shown between the avatars
  - `created_at`: `timestamp with time zone` DEFAULT `now()`
  - `updated_at`: `timestamp with time zone` DEFAULT `now()`
  - `cancel_requested_by`: `integer` (FK -> `users.id` ON DELETE CASCADE) — member who requested cancellation
  - `cancel_expires_at`: `timestamp with time zone` — request deadline; the row reverts to `accepted` when it passes
  - `cancel_declined_at`: `timestamp with time zone` — last partner decline, drives the 24h re-request cooldown
  - `couple_onboarding_user_1_completed_at`: `timestamp with time zone` DEFAULT `NULL` — individual couple onboarding confirmation for `user_id_1`; preserved with the partnership row, NULL for new partnerships
  - `couple_onboarding_user_2_completed_at`: `timestamp with time zone` DEFAULT `NULL` — individual couple onboarding confirmation for `user_id_2`; preserved with the partnership row, NULL for new partnerships
- **Constraints:**
  - `partnerships_pkey` (PRIMARY KEY: `id`)
  - `partnerships_user_id_1_fkey` (FOREIGN KEY: `user_id_1` REFERENCES `users(id)` ON DELETE CASCADE)
  - `partnerships_user_id_2_fkey` (FOREIGN KEY: `user_id_2` REFERENCES `users(id)` ON DELETE CASCADE)
  - `partnerships_cancel_requested_by_fkey` (FOREIGN KEY: `cancel_requested_by` REFERENCES `users(id)` ON DELETE CASCADE)
  - `partnerships_status_check` (CHECK: `status IN ('pending', 'accepted', 'cancelled')`)
  - `partnerships_cancel_requester_check` (CHECK: `cancel_requested_by IS NULL OR cancel_requested_by = user_id_1 OR cancel_requested_by = user_id_2`)
  - `partnerships_cancel_state_check` (CHECK: `status = 'cancelled'` ⇔ `cancel_requested_by` and `cancel_expires_at` are both non-NULL)
- **Triggers:** `set_public_partnerships_updated_at` (BEFORE UPDATE EXECUTE `util_set_updated_at()`), `guard_public_partnerships_status` (BEFORE UPDATE EXECUTE `partnership_guard_status()`) — rejects any change to `user_id_1` / `user_id_2` (`API-VALIDATION-009`), then enforces a status whitelist for signed-in callers: `pending → accepted` only by `user_id_2` (`-008`) and only when the caller holds no other `accepted` / `cancelled` row (`-012`); `accepted → cancelled` only by a member, with `cancel_requested_by = caller`, no active 24h decline cooldown (`-013`), and `cancel_expires_at` after `now()` and no more than 7 days ahead (`-010` / `-014`); `cancelled → accepted` only by a member, clearing both cancel fields (`-011`); `cancelled → cancelled` only with the requester and expiry unchanged (`-012`); any other status change (`-012`). A non-status update may not change `cancel_requested_by` / `cancel_expires_at` (`-012`). Callers with no user row (`service_role` backend and expiry job) skip the status checks. The trigger is also the only writer of `cancel_declined_at`: a partner decline (`cancelled → accepted` by a caller other than `OLD.cancel_requested_by`) sets it to `now()`, while a requester restore, the service-role expiry and every other update keep the stored value.
- **RLS Policies:**
  - `partnerships_select_own` (FOR SELECT, `TO authenticated`, USING `user_id_1 = user_current_id() OR user_id_2 = user_current_id()`)
  - `partnerships_update_own` (FOR UPDATE, `TO authenticated`, USING + WITH CHECK `user_id_1 = user_current_id() OR user_id_2 = user_current_id()`)
  - `partnerships_delete_own` (FOR DELETE, `TO authenticated`, USING `(user_id_1 = user_current_id() OR user_id_2 = user_current_id()) AND status = 'pending'`) - only a pending request can be deleted from the client; accepted/cancelled rows survive, and `anon` holds no `DELETE`/`TRUNCATE` grant.
  - **No INSERT policy** - the `INSERT` grant is held by `authenticated`, `postgres`, `service_role` only, and RLS still denies the insert to `authenticated` (no policy). Rows are created only through the `partnership_request` RPC, executed by the backend with the `service_role` key.
- **Grants:** table-level `UPDATE` is revoked from `anon` and `authenticated`; `authenticated` holds `SELECT`, `INSERT`, `DELETE` and column-level `UPDATE` only on `status`, `anniversary_date`, `couple_emojis`, `cancel_requested_by`, `cancel_expires_at` and `cancel_declined_at`; `anon` holds `SELECT` only; `postgres`/`service_role` keep full access. The onboarding timestamps, membership ids, `created_at` and `updated_at` are not client-writable; the caller's own timestamp is stamped only by `private.partnership_stamp_onboarding(p_partnership_id)`.

---

### 2. Feature Domain Tables

#### `moods`
- **SQL Source:** `supabase/schemas/public/tables/moods.sql`
- **Columns:** `id` (`integer`, PK, DEFAULT `nextval('moods_id_seq')`), `user_id` (`integer`, FK -> `users.id` ON DELETE CASCADE), `mood_type_id` (`bigint`, FK -> `emojis.id`), `partnership_id` (`integer`, FK -> `partnerships.id` ON DELETE CASCADE, indexed), `created_at` (`timestamp with time zone`, DEFAULT `now()`).
- **RLS:** `moods_related_access` (SELECT user or accepted partner). Direct client writes are denied: the table grants only `SELECT` to `authenticated`, and rows are written only by the `SECURITY DEFINER` `mood_set()` RPC (or `postgres`/`service_role`).

#### `missyou`
- **SQL Source:** `supabase/schemas/public/tables/missyou.sql`
- **Columns:** `id` (`integer`, PK, DEFAULT `nextval('missyou_id_seq')`), `partnership_id` (`integer`, FK -> `partnerships.id` ON DELETE CASCADE), `created_at` (`timestamp with time zone`, DEFAULT `now()`).
- **RLS:** `missyou_related_select` (SELECT, `TO authenticated`, `USING public.partnership_is_member(partnership_id)`). Direct client writes are denied: the table grants only `SELECT` to `authenticated`, and rows are written only by the `SECURITY DEFINER` `missyou_send()` RPC (or `postgres`/`service_role`).

#### `bucket_items`
- **SQL Source:** `supabase/schemas/public/tables/bucket_items.sql`
- **Columns:** `id` (`integer`, PK, DEFAULT `nextval('bucket_items_id_seq')`), `partnership_id` (`integer`, FK -> `partnerships.id` ON DELETE CASCADE), `text` (`text` NOT NULL), `category` (`character varying`), `done` (`boolean` DEFAULT `false`), `created_at` (`timestamp with time zone`, DEFAULT `now()`).
- **RLS:** `bucket_items_partnership_access` (FOR ALL, `USING` + `WITH CHECK` on `partnership_is_member(partnership_id)`).

#### `game_question_bank`, `game_questions` & `game_answers`
- **SQL Source:** `game_question_bank.sql`, `game_questions.sql`, `game_answers.sql`
- **`game_question_bank`:** `question_code` (`text` NOT NULL), `locale` (`text` NOT NULL), `text` (`text` NOT NULL), `created_at` (`timestamp with time zone`, DEFAULT `now()`), `updated_at` (`timestamp with time zone`, DEFAULT `now()`). PRIMARY KEY `(question_code, locale)`. Trigger `set_public_game_question_bank_updated_at` (BEFORE UPDATE).
- **`game_question_bank` RLS:** `game_question_bank_read_all` (FOR SELECT, `TO PUBLIC`, `USING (true)`) — the static, world-readable question catalog. No INSERT/UPDATE/DELETE policy exists, and `anon`/`authenticated` hold `SELECT` only, so client roles cannot write it.
- **`game_questions`:** `id` (`integer`, PK, DEFAULT `nextval('game_questions_id_seq'::regclass)`), `created_at` (`timestamp with time zone`, DEFAULT `now()`), `partnership_id` (`integer`, FK -> `partnerships.id` ON DELETE CASCADE), `question_code` (`text`), `status` (`text`, DEFAULT `'pending'`), `user_id_a` / `user_id_b` (`integer`, FK -> `users.id` ON DELETE CASCADE). Indexes on `partnership_id`, `user_id_a`, `user_id_b`, `question_code`, plus partial unique index `idx_game_questions_one_active_per_partnership` on `(partnership_id) WHERE (status IS DISTINCT FROM 'both_answered')`.
- **`game_questions` RLS:** `game_questions_related_select` (SELECT, `TO authenticated`, `USING public.partnership_is_member(partnership_id)`). Direct client writes are denied: the table grants only `SELECT` to `authenticated`, and rows are written only by the `SECURITY DEFINER` `game_get_or_create_question()` RPC. `game_update_question_status()` is `SECURITY DEFINER`, so the `game_answers` trigger can still set the parent status to `both_answered`.
- **`game_answers`:** `game_id` (`integer`, FK -> `game_questions.id` ON DELETE CASCADE), `user_id` (`integer`, FK -> `users.id` ON DELETE CASCADE), `selected_option` (`integer`), `created_at` / `updated_at` (`timestamp with time zone`). PRIMARY KEY: `(game_id, user_id)`. Trigger `tr_game_answers_update_question_status` (AFTER INSERT OR UPDATE -> `game_update_question_status()` sets the parent `game_questions.status` to `'both_answered'` once both partners have answered).
- **`game_answers` RLS:** `game_answers_manage_own` (INSERT WITH CHECK self + game in accepted partnership), `game_answers_update_own` (UPDATE USING self, WITH CHECK self + game in accepted partnership), `game_answers_delete_own` (DELETE self), `game_answers_related_select` (SELECT through the parent game in an accepted partnership).

#### `drive_items`, `drive_item_reactions`, `favorites`, `emojis`
- **`drive_items`:** `id` (`integer`, PK), `partnership_id` (`integer`, FK -> `partnerships.id` ON DELETE CASCADE), `name` (`text` NOT NULL, UNIQUE), `original_name`, `type` (`character varying`), `mime_type`, `size` (`bigint`), `metadata` (`jsonb`), `created_at` (`timestamp with time zone` NOT NULL DEFAULT `now()`), `updated_at` (`timestamp with time zone` DEFAULT `now()`), `deleted_at` (`timestamp with time zone`, nullable, no default). `deleted_at` marks a soft-deleted item while retaining the row; active rows keep it `NULL`, and the existing `set_public_drive_items_updated_at` trigger advances `updated_at` when it is set. UNIQUE `(name)` (`drive_items_name_key`) makes `/media/complete` idempotent.
- **`drive_items` RLS:** `drive_items_related_select` (`FOR SELECT TO authenticated`, `USING partnership_is_member(partnership_id)`). Client roles hold `SELECT` only (plus `authenticated` has no INSERT/UPDATE/DELETE/TRUNCATE grant); upload completion and deletion use `service_role`, so the media workflow and its soft-delete/retention contract cannot be bypassed with a direct table write.
- **`drive_item_reactions`:** `id` (`integer`, PK), `user_id` (FK -> `users.id`), `item_id` (FK -> `drive_items.id` ON DELETE CASCADE), `emoji_id` (FK -> `emojis.id` ON DELETE CASCADE), `created_at`. UNIQUE `(user_id, item_id)`; the client upserts on this constraint so changing an emoji updates the caller's existing reaction instead of raising `23505`. Trigger `touch_public_drive_items_from_reaction` (AFTER INSERT OR UPDATE OR DELETE) runs `touch_drive_item_from_reaction()`, which touches the parent `drive_items` row so the `updated_at` cursor sees reaction changes.
- **`drive_item_reactions` RLS:** `drive_item_reactions_manage_own` (INSERT WITH CHECK self + item in accepted partnership), `drive_item_reactions_update_own` (UPDATE USING self, WITH CHECK self + item in accepted partnership), `drive_item_reactions_delete_own` (DELETE self), `drive_item_reactions_related_select` (SELECT through the parent item in an accepted partnership).
- **`favorites`:** `user_id` (FK -> `users.id`), `item_id` (FK -> `drive_items.id` ON DELETE CASCADE), PRIMARY KEY `(user_id, item_id)`.
- **`favorites` RLS:** `favorites_own` (FOR ALL, USING + WITH CHECK self AND item in accepted partnership).
- **`emojis`:** `id` (`bigint`, PK), `emoji_char` (`text` NOT NULL UNIQUE). `emoji_char` is constrained by `emojis_emoji_char_valid` to exactly one emoji grapheme via `public.emoji_is_valid()`, so a direct insert cannot store arbitrary text or multiple emojis. RLS keeps the `Public read access` policy, but only `authenticated` holds `SELECT` on the table; direct writes are denied and the catalog is written only by the `SECURITY DEFINER` `emoji_get_or_create()` RPC (or `postgres`/`service_role`).

---

### 3. Security, Authentication & Session Tables

#### `session_bindings`
- **SQL Source:** `supabase/schemas/public/tables/session_bindings.sql`
- **Columns:** `session_id` (`uuid`, PK, FK -> `auth.sessions(id)` ON DELETE CASCADE), `device_fingerprint_hash` (`text` NOT NULL), `binding_secret` (`text` NOT NULL), `country_code` (`text`), `created_at` (`timestamptz`), `last_seen_at` (`timestamptz`).
- **RLS and grants:** backend-only. `backend_only_session_bindings` denies every client row, and `PUBLIC`/`anon`/`authenticated` hold no table privilege; `service_role` keeps `SELECT`, `INSERT` and `UPDATE`.
- **Liveness RPC:** `session_is_live(p_session_id uuid)` (`SECURITY DEFINER`, `STABLE`, backend-only) returns whether the linked `auth.sessions` row exists and its `not_after` is null or in the future. `authenticateToken` rejects a false result with `AUTH-FAIL-001`, so a session past its timebox expiry cannot outlive it on the strength of an unexpired access token.

#### `request_nonces`
- **SQL Source:** `supabase/schemas/public/tables/request_nonces.sql`
- **Columns:** `id` (`bigint`, PK), `nonce` (`text` NOT NULL UNIQUE), `namespace` (`text` NOT NULL), `user_id` (`integer`), `created_at`, `expires_at`.
- **RLS and grants:** backend-only. `backend_only_request_nonces` denies every client row, and `PUBLIC`/`anon`/`authenticated` hold no table privilege; `service_role` keeps `SELECT`, `INSERT` and `DELETE` (the retention sweep needs `SELECT` on `expires_at` for its `DELETE ... WHERE` filter).

#### `user_devices`
- **SQL Source:** `supabase/schemas/public/tables/user_devices.sql`
- **Columns:** `id` (`bigint`, PK), `user_id` (`integer`, FK -> `users.id` ON DELETE CASCADE), `installation_id` (`text` UNIQUE), `device_type`, `user_agent`, `last_ip`, `locale`, `session_id`, `notifications_enabled` (`boolean`, default `true`), `created_at`, `updated_at`.
- **RLS:** backend-only. The four self-scoped policies were replaced by `backend_only_user_devices` (`FOR ALL TO authenticated USING (false) WITH CHECK (false)`), and all table privileges were revoked from `PUBLIC`, `anon` and `authenticated`; only `postgres` and `service_role` retain access. The Flutter client manages devices exclusively through the signed backend routes.

#### `roles`, `user_roles`
- **`roles`:** `id` (`bigint`, PK), `name` (`text` NOT NULL UNIQUE).
- **`user_roles`:** `user_id` (FK -> `users.id` ON DELETE CASCADE), `role_id` (FK -> `roles.id` ON DELETE CASCADE), PRIMARY KEY `(user_id, role_id)`.
- **RLS & grants:** `roles` (`Public read access`) and `user_roles` (`Users can view their own roles`) are read-only for clients (39.6, see `docs/fixing-phase-log.md` § Item index): `anon`/`authenticated` hold `SELECT` only, and role assignment runs through `user_create_from_auth()` / `service_role`.

---

### 4. Audit & Logging Tables

- `logs_api_access`: `id` (`bigint`, PK), `request_id` (`uuid`), `device_id` (FK -> `user_devices.id`), `method`, `path`, `status_code`, `duration_ms`, `created_at`.
- `logs_api_errors`: `id` (`bigint`, PK), `request_id` (`uuid`), `device_id` (FK -> `user_devices.id`), `method`, `path`, `error_json` (`jsonb`), `created_at`.
- `logs_auth_failures`: `id` (`uuid`, PK), `request_id` (`text`), `user_id` (FK -> `users.id`), `ip_address`, `path`, `error_code` (`text` NOT NULL), `error_message`, `reason`, `severity` (`text` NOT NULL), `payload` (`jsonb`), `stack`, `created_at`. RLS: `service_role_only` (`FOR ALL TO service_role`, USING + WITH CHECK `auth.role() = 'service_role'`).
- `logs_notifications`: `id` (`integer`, PK), `user_id` (FK -> `users.id` ON DELETE SET NULL), `type`, `status`, `created_at`. RLS: no policy; the table is backend-only and RLS default-denies any client row.
- `logs_security_events`: `id` (`bigint`, PK), `request_id` (`uuid`), `device_id` (FK -> `user_devices.id`), `type` (`text` NOT NULL), `path`, `error_json` (`jsonb`), `created_at`.

All five log tables carry a btree index on `created_at`, and `request_nonces` carries one on `expires_at`, so the retention sweeps filter without a sequential scan. They are backend-only: `PUBLIC`, `anon` and `authenticated` hold no table privilege; `service_role` keeps `SELECT`, `INSERT` and `DELETE` (the retention `DELETE ... WHERE created_at` filters need `SELECT` on the filter columns), and `notifications_logs_id_seq` grants `USAGE` to `service_role` only.

---

## Database Views

### 1. `v_active_partnership`
- **SQL Source:** `supabase/schemas/public/views/v_active_partnership.sql`
- **Security:** `WITH (security_invoker = true)`.
- **Query:** Joins `partnerships` and `user_profiles` to expose active partner details for `user_current_id()`, including the shared `couple_emojis` value and both individual couple onboarding timestamps (`couple_onboarding_user_1_completed_at`, `couple_onboarding_user_2_completed_at`). The partner's `users` row is not read; `partner_id` is derived from `user_id_1`/`user_id_2`.
- **Grants:** read-only for clients (39.6, see `docs/fixing-phase-log.md` § Item index) — `anon`/`authenticated` hold `SELECT` only.

### 2. `v_drive_active_items`
- **SQL Source:** `supabase/schemas/public/views/v_drive_active_items.sql`
- **Security:** `WITH (security_invoker = true)`.
- **Query:** Joins `drive_items` with `favorites` and the aggregated `drive_item_reactions` / `emojis` reactions, filtered by the caller's active partnership and `drive_items.deleted_at IS NULL`; exposes `id`, `partnership_id`, `name`, `original_name`, `type`, `size`, `created_at`, `updated_at`, `is_favorite`, `reactions`, `metadata`.
- **Grants:** `authenticated` holds `SELECT` only; `PUBLIC`/`anon` hold no privilege.

### 3. `v_drive_deleted_items`
- **SQL Source:** `supabase/schemas/public/views/v_drive_deleted_items.sql`
- **Security:** `WITH (security_invoker = true)`.
- **Query:** Tombstones from `drive_items` (`deleted_at IS NOT NULL`) for the caller's accepted partnership; exposes only `id`, `partnership_id`, `name`, `metadata`, `updated_at`, `deleted_at` for incremental tombstone reconciliation and media-cache invalidation.
- **Grants:** `authenticated` holds `SELECT` only; `PUBLIC`/`anon` hold no privilege.

---

## Stored Procedures (RPC Functions)

PostgreSQL functions in `supabase/schemas/public/functions/`:

1. `partnership_accept(p_partnership_id integer)`: Updates the recipient's `pending` partnership created within the last 30 days to `'accepted'` and sets `anniversary_date = CURRENT_DATE`; an older invitation is a no-op. Raises `API-VALIDATION-012` / SQLSTATE `42501` when the sender or recipient already holds another `accepted` or `cancelled` partnership. The both-participant check takes a per-member advisory lock first, so two simultaneous acceptances for the same user serialize and only one commits. Revoked from `PUBLIC`, `anon`; granted to `authenticated`, `postgres`, `service_role`.
2. `partnership_request(partner_email text, partner_code text, override_sender_id integer)`: `SECURITY INVOKER` SET `search_path = public`. Deletes the caller's `pending` rows older than 30 days, matches the recipient case-insensitively and trims both inputs (`lower(btrim(email))`, `upper(btrim(partner_code))`). Rejects a sender already in a non-expired `pending`, `accepted` or `cancelled` partnership (`API-VALIDATION-004`), so a frozen pair cannot start a new one, and rejects a recipient who already holds an `accepted` or `cancelled` row with the same code, so a phantom request never reaches a paired user; recipient `pending` rows are allowed. The purge/check/insert sequence runs under a transaction-scoped advisory lock keyed on the sender id, so two concurrent requests from one sender serialize and only one pending outgoing row commits. Revoked from `PUBLIC`, `anon`, `authenticated`; granted to `postgres`, `service_role`.
3. `user_current_id()`: Converts `auth.uid()` (`uuid`) to internal `users.id` (`integer`).
4. `partnership_generate_code()`: Generates random 6-character uppercase alphanumeric code checking unicity against `user_profiles`. Backend-only: revoked from `PUBLIC`, `anon`, `authenticated`; granted to `postgres`, `service_role`.
5. `partnership_get_accepted_partner(target_user_id integer)`: STABLE function returning single active partner user ID. Revoked from `PUBLIC`, `anon`; granted to `authenticated`, `postgres`, `service_role`.
6. `emoji_get_or_create(p_emoji_char text)`: `SECURITY DEFINER` SET `search_path = public`. Validates the value with `public.emoji_is_valid(text)` (one emoji grapheme, including skin tones, flags, variation selectors, keycaps and ZWJ sequences), inserts it into `emojis` if missing and returns the ID; invalid input raises `API-VALIDATION-001` with SQLSTATE `22023`. The helper is revoked from `PUBLIC`/`anon` and granted to `authenticated`, `postgres`, `service_role`; the table CHECK constraint still guards every row it writes.
7. `partnership_get_pending_invitations()`: `SECURITY DEFINER` SET `search_path = public`. Returns the caller's non-expired pending invitations (scoped by `user_current_id()`, `created_at >= now() - interval '30 days'`) exposing only `invitation_id`, `status`, `created_at`, `partner_id`, `partner_display_name`, `is_received`. Revoked from `PUBLIC`, `anon`; granted to `authenticated`, `postgres`, `service_role`.
8. `user_create_from_auth()`: `SECURITY DEFINER` trigger function on `auth.users` insert. Revoked from `PUBLIC`, granted only to `postgres`, `service_role`.
9. `partnership_is_member(p_partnership_id integer)`: RLS validation helper returning `true` only when the caller is a member of the partnership **and** its `status = 'accepted'`.
10. `partnership_is_partner(other_user_id integer)`: RLS validation helper returning `true` only when the caller and the target share a partnership whose `status = 'accepted'`.
11. `missyou_send()`: `SECURITY DEFINER` SET `search_path = public`. Inserts a `missyou` record for the caller's accepted partnership. Revoked from `PUBLIC`, `anon`; granted to `authenticated`, `postgres`, `service_role`.
12. `mood_set(p_emoji_char text)`: `SECURITY DEFINER` SET `search_path = public`. Rejects a caller with no resolvable user id (`API-VALIDATION-003` / SQLSTATE `42501`), inserts a `moods` record looking up or creating the emoji, attaches the caller's `accepted` partnership id (NULL when unpaired), and returns the inserted row (including the server-generated `created_at`). Revoked from `PUBLIC`, `anon`; granted to `authenticated`, `postgres`, `service_role`.
13. `logs_cleanup(p_days integer DEFAULT 90)`: `SECURITY INVOKER` maintenance function deleting logs older than `p_days` days (default 90, guarding NULL/`< 1`); not `pg_cron`-scheduled — Node `retentionJob.js` is the single active retention driver. Revoked from `PUBLIC`, `anon`, `authenticated`; granted to `postgres`, `service_role`.
14. `debug_wipe_couple_data(p_user_id integer)`: `SECURITY DEFINER` admin procedure. Revoked from `PUBLIC`, `anon`, `authenticated`; granted to `postgres`, `service_role`.
15. `util_set_updated_at()`: Trigger function setting `NEW.updated_at = now()`.
16. `util_update_updated_at()`: Trigger function setting `NEW.updated_at = now()`.
17. `drive_change_probe()`: `STABLE SECURITY INVOKER`, returns a single row `{ max_updated_at timestamptz, item_count bigint }` over `drive_items` for the caller's active partnership. Powers the Drive revalidation gate: `max_updated_at` detects inserts/updates since the client checkpoint **including tombstone updates** (so an offline soft delete is revalidated), while `item_count` is a filtered count of `deleted_at IS NULL` rows matching `v_drive_active_items`, so tombstones never inflate the Show-more/deletion gate. Reading the table directly avoids materializing the gallery view (joins + reaction aggregate) to obtain two scalars. Revoked from `PUBLIC`, `anon`; granted to `authenticated`, `postgres`, `service_role`.
18. `game_update_question_status()`: `SECURITY DEFINER` SET `search_path = public` trigger function (returns `trigger`) on `game_answers`; sets `game_questions.status = 'both_answered'` when `COUNT(game_answers WHERE game_id = NEW.game_id) >= 2`. Revoked from `PUBLIC`, `anon`, `authenticated`; granted only to `postgres`, `service_role`. PostgreSQL performs no `EXECUTE` privilege check when firing a trigger, so no client role needs the grant and the function is not reachable over PostgREST RPC.
19. `partnership_request_cancel(p_partnership_id integer)`: `SECURITY INVOKER` SET `search_path = public`. Locks (`FOR UPDATE`) the caller's `accepted` partnership and sets `status = 'cancelled'`, `cancel_requested_by = caller`, `cancel_expires_at = now() + interval '7 days'`. A row that is missing, not `accepted`, or not the caller's raises `API-VALIDATION-010` / SQLSTATE `42501`; a partner decline inside the last 24 hours (`cancel_declined_at`) raises `API-VALIDATION-013` / SQLSTATE `P0001`. Revoked from `PUBLIC`, `anon`; granted to `authenticated`, `postgres`, `service_role`.
20. `partnership_cancel_revert(p_partnership_id integer)`: `SECURITY INVOKER` SET `search_path = public`. Updates the caller's `cancelled` partnership to `accepted` and clears `cancel_requested_by` / `cancel_expires_at`; `cancel_declined_at` stays with the guard trigger (recorded on a partner decline, preserved on a requester restore). A row that is missing, not `cancelled`, or not the caller's raises `API-VALIDATION-011` / SQLSTATE `42501`. Revoked from `PUBLIC`, `anon`; granted to `authenticated`, `postgres`, `service_role`.
21. `partnership_expire_cancellations()`: `SECURITY DEFINER` SET `search_path = public`, returns the number of reverted rows (`integer`). Reverts every `cancelled` partnership whose `cancel_expires_at <= now()` to `accepted`, clearing both cancel fields; `cancel_declined_at` is left to the guard trigger. Revoked from `PUBLIC`, `anon`, `authenticated`; granted to `postgres`, `service_role`.
22. `partnership_get_cancellation()`: `SECURITY DEFINER` SET `search_path = public`, returns `TABLE (partnership_id integer, partner_id integer, partner_display_name text, partner_profile_pic_url text, requested_by_me boolean)`. Calls `partnership_expire_cancellations()` first (lazy expiry), then returns only the caller's `cancelled` row with the counterpart's profile fields and whether the caller is the requester. Revoked from `PUBLIC`, `anon`; granted to `authenticated`, `postgres`, `service_role`.
23. `partnership_get_cancellation_partner(p_user_id integer)`: `SECURITY DEFINER` SET `search_path = public`, `STABLE`, returns `integer`. Returns the other member id of the user's most recent `cancelled` row (NULL when there is none). Backend-only: revoked from `PUBLIC`, `anon`, `authenticated`; granted to `postgres`, `service_role`.
24. `partnership_cancel_accept(p_partnership_id integer, p_actor_id integer)`: `SECURITY DEFINER` SET `search_path = public`. Locks the row, requires it to be `cancelled`, `p_actor_id` to be a member but not the requester, and `cancel_expires_at > now()`; otherwise raises `API-VALIDATION-012` / SQLSTATE `42501` or `API-VALIDATION-014` / SQLSTATE `P0001`. Deletes the partnership row (FK cascades couple data). Backend-only: revoked from `PUBLIC`, `anon`, `authenticated`; granted to `postgres`, `service_role`.
25. `touch_drive_item_from_reaction()`: `SECURITY DEFINER` trigger function on `drive_item_reactions` (AFTER INSERT OR UPDATE OR DELETE), with `SET search_path TO 'public'`. It updates the parent `drive_items.updated_at` using `OLD.item_id` on delete and `NEW.item_id` otherwise, so the existing `set_public_drive_items_updated_at` trigger moves the drive sync cursor. Running as the definer is required because clients no longer hold `UPDATE` on `drive_items`. Revoked from `PUBLIC`, `anon`, `authenticated`; granted to `postgres`, `service_role` (trigger firing does not check `EXECUTE`).
26. `game_pick_question(p_partnership_id integer, p_locales text[])`: `SECURITY INVOKER` SET `search_path = public`. Returns one `game_question_bank` row whose `question_code` has no `game_questions` row for the partnership (excluded across every locale), preferring the first locale in `p_locales` with an unused code and using `random()` within it; returns `NULL` when no unused code remains. Requires accepted partnership membership; returns `NULL` for a non-member or an empty catalogue. Revoked from `PUBLIC`, `anon`; granted to `authenticated`, `postgres`, `service_role`.
27. `game_get_or_create_question(p_partnership_id integer, p_locales text[])`: `SECURITY DEFINER` SET `search_path = public`. Locks (`FOR UPDATE`) the caller's accepted partnership row, returns the active (`status IS DISTINCT FROM 'both_answered'`) `game_questions` row if one exists (`created = false`, with `has_answered` / `partner_answered` and localized `question`), or calls `game_pick_question` and inserts a new `'pending'` row with randomized `user_id_a` / `user_id_b` (`created = true`). Returns `NULL` for a non-member, an empty catalogue, or when every available `question_code` has already been played. Revoked from `PUBLIC`, `anon`; granted to `authenticated`, `postgres`, `service_role`.
28. `profile_update_display_name(p_display_name text)`: `SECURITY INVOKER` SET `search_path = public`. Resolves the caller with `public.user_current_id()`; a null id raises `API-VALIDATION-003` / SQLSTATE `42501`. Updates only `user_profiles.display_name` on the caller's row (no-op when the profile row is missing), relying on the self-update RLS policy and the `authenticated` column-level `UPDATE` grant on `display_name`/`profile_pic_url` (table-level `UPDATE` is revoked from both client roles). Revoked from `PUBLIC`, `anon`; granted to `authenticated`, `postgres`, `service_role`.
29. `profile_complete_onboarding(p_display_name text)`: `SECURITY INVOKER` SET `search_path = public`. Calls `public.profile_update_display_name(p_display_name)` and then calls `private.profile_stamp_onboarding()`, a fixed-path `SECURITY DEFINER` helper that resolves the caller and sets `user_profiles.profile_onboarding_completed_at = COALESCE(profile_onboarding_completed_at, now())` on that caller's row, all in the same transaction so a failure in either step leaves no partial completion and repeated calls preserve the original timestamp. `profile_onboarding_completed_at` is outside the client column `UPDATE` grant, so direct client `PATCH`es fail with `42501`. Revoked from `PUBLIC`, `anon`; granted to `authenticated`, `postgres`, `service_role`.
30. `partnership_update_couple_emojis(p_partnership_id integer, p_couple_emojis text)`: `SECURITY INVOKER` SET `search_path = public`. Resolves the caller with `public.user_current_id()`; a null id raises `API-VALIDATION-003` / SQLSTATE `42501`. Updates only `partnerships.couple_emojis` where the row is `status = 'accepted'` and the caller is `user_id_1` or `user_id_2`; a missing, non-member or non-accepted row raises `API-VALIDATION-007` / SQLSTATE `42501`. The `authenticated` column-level `UPDATE` grant on `partnerships` covers `couple_emojis` (table-level `UPDATE` is revoked). Revoked from `PUBLIC`, `anon`; granted to `authenticated`, `postgres`, `service_role`.
31. `partnership_update_anniversary_date(p_partnership_id integer, p_anniversary_date date)`: `SECURITY INVOKER` SET `search_path = public`. Resolves the caller with `public.user_current_id()`; a null id raises `API-VALIDATION-003` / SQLSTATE `42501`. Updates only `partnerships.anniversary_date` where the row is `status = 'accepted'` and the caller is `user_id_1` or `user_id_2`; a missing, non-member or non-accepted row raises `API-VALIDATION-007` / SQLSTATE `42501`. The `authenticated` column-level `UPDATE` grant on `partnerships` covers `anniversary_date` (table-level `UPDATE` is revoked). Revoked from `PUBLIC`, `anon`; granted to `authenticated`, `postgres`, `service_role`.
32. `partnership_complete_onboarding(p_partnership_id integer, p_couple_emojis text, p_anniversary_date date)`: `SECURITY INVOKER` SET `search_path = public`. Resolves the caller with `public.user_current_id()`; a null id raises `API-VALIDATION-003` / SQLSTATE `42501`. Rejects a missing, non-member or non-accepted partnership with `API-VALIDATION-007` / SQLSTATE `42501`. Calls `public.partnership_update_couple_emojis` and `public.partnership_update_anniversary_date`, then calls `private.partnership_stamp_onboarding(p_partnership_id)`, a fixed-path `SECURITY DEFINER` helper that re-validates the caller and accepted membership and sets only the caller's onboarding timestamp (`couple_onboarding_user_1_completed_at` for `user_id_1`, `couple_onboarding_user_2_completed_at` for `user_id_2`) to `COALESCE(existing, now())`, all in one transaction so a failure in any step leaves no partial update. The protected timestamp columns, membership ids, `created_at` and `updated_at` are outside the client column `UPDATE` grant, so direct client `PATCH`es fail with `42501`. Revoked from `PUBLIC`, `anon`; granted to `authenticated`, `postgres`, `service_role`.

> `private.is_related_user(target_user_id integer)` (`SECURITY DEFINER`, non-exposed `private` schema, `USAGE` granted to `authenticated`) backs `profiles_select_self_or_partner` and returns true only for an `accepted` partnership.

> `private.partnership_active_conflict(p_partnership_id integer, p_user_id_1 integer, p_user_id_2 integer)` (`SECURITY DEFINER`, `VOLATILE`, non-exposed `private` schema, granted to `authenticated` / `postgres`) takes transaction-scoped advisory locks on both participant ids (in ascending order, so two acceptances cannot deadlock on the advisory locks) and then returns true when either participant already has a different `accepted` or `cancelled` row. It backs the both-participant check in `partnership_accept` and the `guard_public_partnerships_status` trigger, which need cross-user visibility that RLS otherwise hides from the invitee. The lock serializes those callers, so two transactions accepting different pending rows for the same user cannot both pass the check; the loser blocks until the winner commits and then sees the committed row. The function is `VOLATILE` so the post-lock `EXISTS` reads a fresh snapshot.

> `private.profile_stamp_onboarding()` (`SECURITY DEFINER`, `SET search_path = public`, non-exposed `private` schema, `USAGE` on `private` and `EXECUTE` granted to `authenticated`/`postgres`/`service_role`, revoked from `PUBLIC`/`anon`) resolves `public.user_current_id()`, raises `API-VALIDATION-003` / SQLSTATE `42501` when it is null, and updates only the caller's `user_profiles.profile_onboarding_completed_at` with `COALESCE(existing, now())`; a missing profile row is a no-op. It runs with definer rights because the caller holds no `UPDATE` grant on the timestamp column.

> `private.partnership_stamp_onboarding(p_partnership_id integer)` (`SECURITY DEFINER`, `SET search_path = public`, same `private` schema and function grants) resolves `public.user_current_id()`, raises `API-VALIDATION-003` / SQLSTATE `42501` when it is null, requires an `accepted` partnership containing the caller (`API-VALIDATION-007` / SQLSTATE `42501` otherwise), and updates only the caller's own `couple_onboarding_user_1_completed_at` or `couple_onboarding_user_2_completed_at` with `COALESCE(existing, now())`. It runs with definer rights because the caller holds no `UPDATE` grant on either timestamp column.

---

## Database Triggers & Automation

- **`on_auth_user_created`:** `AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION user_create_from_auth();`
- **`set_public_users_updated_at`:** `BEFORE UPDATE ON public.users FOR EACH ROW EXECUTE FUNCTION util_set_updated_at();`
- **`guard_public_users_identity`:** `BEFORE UPDATE ON public.users FOR EACH ROW EXECUTE FUNCTION users_guard_identity();` - rejects a client `UPDATE` that changes `auth_id` or `email` with `API-VALIDATION-015` / SQLSTATE `42501`; `postgres` / `service_role` keep the write path for provisioning and verified flows. The insert-time provisioner `user_create_from_auth` is unaffected.
- **`set_public_user_profiles_updated_at`:** `BEFORE UPDATE ON public.user_profiles FOR EACH ROW EXECUTE FUNCTION util_set_updated_at();`
- **`set_public_partnerships_updated_at`:** `BEFORE UPDATE ON public.partnerships FOR EACH ROW EXECUTE FUNCTION util_set_updated_at();`
- **`set_public_user_roles_updated_at`:** `BEFORE UPDATE ON public.user_roles FOR EACH ROW EXECUTE FUNCTION util_set_updated_at();`
- **`set_public_drive_items_updated_at`:** `BEFORE UPDATE ON public.drive_items FOR EACH ROW EXECUTE FUNCTION util_set_updated_at();`
- **`tr_game_answers_update_question_status`:** `AFTER INSERT OR UPDATE ON public.game_answers FOR EACH ROW EXECUTE FUNCTION game_update_question_status();` - flips `game_questions.status` to `'both_answered'` once both players have answered, so the transition no longer depends on a client call. Emits a `game_questions` UPDATE that the Flutter realtime layer already handles.

---

## Implementation Status

- **Database Tables & Definitions:** **100% IMPLEMENTED & VERIFIED**
- **Views & Security Invoker Settings:** **100% IMPLEMENTED & VERIFIED**
- **RPC Stored Procedures & Grants:** **100% IMPLEMENTED & VERIFIED**
- **Triggers & Updated At Handlers:** **100% IMPLEMENTED & VERIFIED**
- **Declarative Schema Repositoried:** **100% IMPLEMENTED & VERIFIED** (`supabase/schemas/public/`)
