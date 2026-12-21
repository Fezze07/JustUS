# Supabase Row Level Security (RLS) Policy Analysis

## Overview

This document presents a comprehensive audit and analysis of the **Row Level Security (RLS)** policies configured across all 23 public database tables in the JustUS platform.

The analysis evaluates table-level access controls, user ownership enforcement, partner data sharing rules, backend privilege boundaries, and security vulnerabilities identified in policy logic.

---

## RLS Enforcement Status Matrix

Row Level Security is **ENABLED** on all 23 tables in the `public` schema.

| Table Name | RLS Status | SELECT Policy | INSERT Policy | UPDATE Policy | DELETE Policy | Target Roles |
| :--- | :---: | :--- | :--- | :--- | :--- | :--- |
| `users` | **ENABLED** | Self (`auth_id = auth.uid()`) | Service Role | Denied (no client grant; backend provisioning) | Denied (Default) | `authenticated` (read) / `service_role` |
| `user_profiles` | **ENABLED** | Self + accepted partner | Self (`user_id = user_current_id()`) | Self (`user_id = user_current_id()`); column-scoped UPDATE grant (`display_name`, `profile_pic_url`) | Denied (Default) | `authenticated` |
| `partnerships` | **ENABLED** | Members (`user_1` or `user_2`) | Denied (Default) | Members (`user_1` or `user_2`); column-scoped UPDATE grant (`status`, `anniversary_date`, `couple_emojis`, cancellation fields) | Members (`user_1` or `user_2`), `pending` only | `authenticated` |
| `moods` | **ENABLED** | Self or Partner | Denied (no client grant; `SECURITY DEFINER` `mood_set`) | Denied (no client grant; `SECURITY DEFINER` `mood_set`) | Denied (no client grant; `SECURITY DEFINER` `mood_set`) | `authenticated` (read) |
| `missyou` | **ENABLED** | Partnership Members | Denied (no client grant; `SECURITY DEFINER` `missyou_send`) | Denied (no client grant) | Denied (no client grant) | `authenticated` (read) |
| `bucket_items` | **ENABLED** | Partnership Members | Partnership Members | Partnership Members | Partnership Members | `authenticated` |
| `game_questions` | **ENABLED** | Partnership Members | Denied (no client grant; `SECURITY DEFINER` `game_get_or_create_question`) | Denied (no client grant; `game_update_question_status`) | Denied (no client grant) | `authenticated` (read) |
| `game_answers` | **ENABLED** | Partnership Members | Self (`user_id = user_current_id()`) | Self (`user_id = user_current_id()`) | Self (`user_id = user_current_id()`) | `authenticated` |
| `game_question_bank` | **ENABLED** | Public (`true`) | Denied (Default) | Denied (Default) | Denied (Default) | `anon`, `authenticated` (read) |
| `drive_items` | **ENABLED** | Partnership Members (`partnership_is_member(partnership_id)`) | Denied (no client grant; backend `service_role`) | Denied (no client grant; backend `service_role`) | Denied (no client grant; backend `service_role`) | `authenticated` (read) / `service_role` (write) |
| `drive_item_reactions` | **ENABLED** | Partnership Members | Self (`user_id = user_current_id()`) | Self (`user_id = user_current_id()`) | Self (`user_id = user_current_id()`) | `authenticated` |
| `favorites` | **ENABLED** | Self (`user_id = user_current_id()`) | Self (`user_id = user_current_id()`) | Self (`user_id = user_current_id()`) | Self (`user_id = user_current_id()`) | `authenticated` |
| `user_devices` | **ENABLED** | Denied (`USING (false)`) | Denied (`CHECK (false)`) | Denied (`USING (false)`) | Denied (`USING (false)`) | Backend-only (`service_role`; no `anon`/`authenticated` grants) |
| `user_roles` | **ENABLED** | Self (`user_id = user_current_id()`) | Denied (Default) | Denied (Default) | Denied (Default) | `authenticated` (read) |
| `roles` | **ENABLED** | Public (`true`) | Denied (Default) | Denied (Default) | Denied (Default) | `anon`, `authenticated` (read) |
| `emojis` | **ENABLED** | Public (`true`) | Denied (no client grant; `SECURITY DEFINER` `emoji_get_or_create`) | Denied (no client grant) | Denied (no client grant) | `authenticated` (read) |
| `session_bindings` | **ENABLED** | Denied (`USING (false)`) | Denied (`CHECK (false)`) | Denied (`USING (false)`) | Denied (`USING (false)`) | Backend-only (`service_role`; no `anon`/`authenticated` grants) |
| `request_nonces` | **ENABLED** | Denied (`USING (false)`) | Denied (`CHECK (false)`) | Denied (`USING (false)`) | Denied (`USING (false)`) | Backend-only (`service_role`; no `anon`/`authenticated` grants) |
| `logs_api_access` | **ENABLED** | Denied (`USING (false)`) | Denied (`CHECK (false)`) | Denied (`USING (false)`) | Denied (`USING (false)`) | Backend-only (`service_role`; no `anon`/`authenticated` grants) |
| `logs_api_errors` | **ENABLED** | Denied (`USING (false)`) | Denied (`CHECK (false)`) | Denied (`USING (false)`) | Denied (`USING (false)`) | Backend-only (`service_role`; no `anon`/`authenticated` grants) |
| `logs_security_events` | **ENABLED** | Denied (`USING (false)`) | Denied (`CHECK (false)`) | Denied (`USING (false)`) | Denied (`USING (false)`) | Backend-only (`service_role`; no `anon`/`authenticated` grants) |
| `logs_auth_failures` | **ENABLED** | Service Role Only | Service Role Only | Service Role Only | Service Role Only | Backend-only (`service_role`; no `anon`/`authenticated` grants) |
| `logs_notifications` | **ENABLED** | No policy (RLS default-deny) | Denied (Default) | Denied (Default) | Denied (Default) | Backend-only (`service_role`; no `anon`/`authenticated` grants) |

---

## Detailed Policy Categorization & Analysis

### 1. User & Profile Access Controls

#### `users`
- **Policies:**
  - `users_select_self` (SELECT): `TO authenticated USING (auth_id = (SELECT auth.uid()))`
  - `users_insert_service_role` (INSERT, `TO service_role`): `WITH CHECK (true)`
- **Read-only for clients:** `anon` and `authenticated` hold `SELECT` only (39.6, see `docs/fixing-phase-log.md` § Item index); the former `users_insert_self` and `users_update_self` policies are gone, and user provisioning runs through `user_create_from_auth()`. `service_role` keeps the full table grant and the provisioning policy.
- **Identity columns are immutable:** the `guard_public_users_identity` trigger (`public.users_guard_identity()`) rejects any `UPDATE` that changes `auth_id` or `email` with `API-VALIDATION-015` / SQLSTATE `42501`. `auth_id` is what `user_current_id()` resolves through, so a client rewriting it (or setting it to `NULL`) would lock the account out of every RLS predicate; `email` is provisioned from `auth.users` at sign-up. `postgres` / `service_role` retain the write path for provisioning and verified flows.
- **Assessment:** **SELF-SCOPED SELECT POLICY**. An authenticated user can read only their own row; `service_role` retains full access through its RLS bypass. No other user's email/UUID is reachable by direct query.

#### `user_profiles`
- **Policies:**
  - `profiles_select_self_or_partner` (SELECT): `TO authenticated USING (user_id = public.user_current_id() OR private.is_related_user(user_id))`
  - `profiles_insert_self` (INSERT, `TO authenticated`): `WITH CHECK (user_id = public.user_current_id())`
  - `profiles_update_self` (UPDATE, `TO authenticated`): `USING` + `WITH CHECK (user_id = public.user_current_id())`
- **Grants:** table-level `UPDATE` is revoked from `anon` and `authenticated`. `authenticated` holds `SELECT`/`INSERT`/`DELETE` and column-level `UPDATE` only on `display_name` and `profile_pic_url`; `anon` holds no `UPDATE` (its remaining `SELECT`/`INSERT`/`DELETE` table grants are inert under the `TO authenticated` policies); neither client role holds `TRUNCATE`/`REFERENCES`/`TRIGGER`/`MAINTAIN`. There is no DELETE policy, so the `DELETE` grant removes 0 rows. `postgres`/`service_role` keep the full set. `profile_onboarding_completed_at` is not client-writable: it is stamped only through `profile_complete_onboarding`, whose fixed-path `SECURITY DEFINER` helper `private.profile_stamp_onboarding()` resolves the caller and updates only that caller's row with `COALESCE(existing, now())`.
- **Assessment:** **SELF + ACCEPTED PARTNER**. `private.is_related_user` is a `SECURITY DEFINER`, non-exposed helper that returns true only when the caller and the target share a partnership whose `status = 'accepted'`. `partnership_code` and pictures of unrelated users (and of *pending* invitees) are no longer reachable through table SELECT. Ownership columns (`user_id`, `partnership_code`, `created_at`, `updated_at`) are outside the client UPDATE column grant, and direct client edits to the onboarding timestamp fail with `42501` even when combined with an allowed column.

#### Pending invitation identity
- Pending requests still need the counterpart's display name in the partners screen, but neither `users` nor `user_profiles` exposes pending invitees.
- Instead, `public.partnership_get_pending_invitations()` (SECURITY DEFINER, granted to `authenticated` only, revoked from `PUBLIC`/`anon`) returns the minimum identity fields (`invitation_id`, `status`, `created_at`, `partner_id`, `partner_display_name`, `is_received`) for rows where the caller is `user_id_1` or `user_id_2`, `status = 'pending'`, and `created_at >= now() - interval '30 days'`. The function is scoped by `public.user_current_id()`, never returns an unrelated user's row, and does not expose the counterpart's email.

---

### 2. Shared Relationship & Partnership Boundaries

#### `partnerships`
- **Policies:**
  - `partnerships_select_own` (SELECT, `TO authenticated`): `USING ((user_id_1 = public.user_current_id()) OR (user_id_2 = public.user_current_id()))`
  - `partnerships_update_own` (UPDATE, `TO authenticated`): `USING` + `WITH CHECK` on the same two-member predicate
  - `partnerships_delete_own` (DELETE, `TO authenticated`): `USING` on the same two-member predicate **and `status = 'pending'`**, so a member can only remove a still-pending request; an accepted or cancelled row cannot be destroyed from the client. `anon` holds neither `DELETE` nor `TRUNCATE` on the table.
  - **No INSERT policy exists.** A client can never create a `partnerships` row: `anon` has no `INSERT` grant, and `authenticated` holds the grant but has no policy to use it. Rows are created exclusively by `public.partnership_request(...)`, which is executable only by `postgres` / `service_role` (the backend).
- **Grants:** table-level `UPDATE` is revoked from `anon` and `authenticated`. `authenticated` holds `SELECT`/`INSERT`/`DELETE` and column-level `UPDATE` only on `status`, `anniversary_date`, `couple_emojis`, `cancel_requested_by`, `cancel_expires_at` and `cancel_declined_at`; `anon` holds `SELECT` only; neither client role holds `TRUNCATE`/`REFERENCES`/`TRIGGER`/`MAINTAIN`. `postgres`/`service_role` keep the full set. The onboarding timestamps, membership ids, `created_at` and `updated_at` are not client-writable; the caller's onboarding timestamp is stamped only by `partnership_complete_onboarding` through the fixed-path `SECURITY DEFINER` helper `private.partnership_stamp_onboarding(p_partnership_id)`, which re-checks caller, membership and `accepted` status and uses `COALESCE(existing, now())`.
- **Membership is immutable:** the `guard_public_partnerships_status` trigger (`public.partnership_guard_status()`) rejects any `UPDATE` that changes `user_id_1` or `user_id_2` with `API-VALIDATION-009` / SQLSTATE `42501`, on every row and for every caller, so an existing pair cannot be re-pointed to a third party. Outside the cancellation transitions below, `anniversary_date` remains the only column a member writes.
- **Cancellation transitions are whitelisted:** for signed-in callers the same trigger allows `accepted → cancelled` only from a member, with `cancel_requested_by = caller` and `cancel_expires_at` set (`API-VALIDATION-010`); `cancelled → accepted` only from a member, clearing both cancel fields (`API-VALIDATION-011`); and `cancelled → cancelled` only with the requester and expiry unchanged (`API-VALIDATION-012`). Every other status change is rejected (`-012`), as is any non-status `UPDATE` that touches `cancel_requested_by` / `cancel_expires_at` (`-012`). A caller with no user row (`service_role` backend and expiry job) skips the status checks. The trigger is also the only writer of `cancel_declined_at`: a partner decline (`cancelled → accepted` by a caller other than the requester) records `now()`, while a requester restore, the service-role expiry and every other update keep the stored value, so a raw `PATCH` cannot clear or forge the 24h cooldown.
- **Frozen pairs cannot re-request:** the backend-only `public.partnership_request(...)` first deletes the caller's `pending` rows older than 30 days, then rejects a sender who still holds a `pending`, `accepted` or `cancelled` row (`API-VALIDATION-004` / SQLSTATE `P0001`). A `cancelled` member therefore cannot start a new pairing until the current request is restored or expires; an unpaired member still can, and an expired invitation neither blocks a new request nor collides with a re-invite to the same recipient. The same call rejects a recipient held by an `accepted` or `cancelled` row, so an unpaired sender cannot create a request the recipient could never accept; a recipient with only `pending` rows is still invitable. The delete/check/insert sequence runs under a transaction-scoped advisory lock keyed on the sender id, so two concurrent requests from one sender serialize and the second raises `API-VALIDATION-004`; different senders can still invite the same pending-only recipient.
- **Cancellation request RPC:** `public.partnership_request_cancel(p_partnership_id)` is `SECURITY INVOKER`, so RLS still limits the row to the two members. It locks the caller's `accepted` row (`FOR UPDATE`), returns `API-VALIDATION-010` / SQLSTATE `42501` when no such row exists, rejects a retry while `cancel_declined_at` is inside the last 24 hours (`API-VALIDATION-013` / SQLSTATE `P0001`), and otherwise performs the same `accepted → cancelled` write the trigger allows. Revoked from `PUBLIC`/`anon`; granted to `authenticated`, `postgres`, `service_role`.
- **Cancellation revert RPC:** `public.partnership_cancel_revert(p_partnership_id)` is `SECURITY INVOKER`, so RLS limits the `UPDATE` to the two members. It restores the caller's `cancelled` row to `accepted` with both cancel fields cleared (`API-VALIDATION-011` / SQLSTATE `42501` when no such row matches) and leaves `cancel_declined_at` to the guard trigger: a partner revert records it, a requester restore preserves the stored value. Revoked from `PUBLIC`/`anon`; granted to `authenticated`, `postgres`, `service_role`.
- **Cancellation expiry RPC:** `public.partnership_expire_cancellations()` is `SECURITY DEFINER` (the backend/expiry job writes without a user JWT) and reverts every `cancelled` row whose `cancel_expires_at <= now()`. It keeps `cancel_declined_at`, so an expiry cannot be mistaken for a partner decline and cannot reset the 24h cooldown. Revoked from `PUBLIC`/`anon`/`authenticated`; granted to `postgres`, `service_role`.
- **Cancellation read RPC:** `public.partnership_get_cancellation()` is `SECURITY DEFINER` and scoped by `public.user_current_id()`: it returns only the caller's `cancelled` row (`partnership_id`, `partner_id`, `partner_display_name`, `partner_profile_pic_url`, `requested_by_me`), so neither the counterpart's partnership row nor the profile row is exposed directly. It calls `partnership_expire_cancellations()` first, so an expired request is reverted before the read answers. Revoked from `PUBLIC`/`anon`; granted to `authenticated`, `postgres`, `service_role`.
- **Cancellation partner RPC:** `public.partnership_get_cancellation_partner(p_user_id)` is `SECURITY DEFINER` and backend-only: it returns the other member id of the user's most recent `cancelled` row so the server can address the cancellation-request push, while clients are denied the "who is my ex-partner" lookup. Revoked from `PUBLIC`/`anon`/`authenticated`; granted to `postgres`, `service_role`.
- **Cancellation accept RPC:** `public.partnership_cancel_accept(p_partnership_id, p_actor_id)` is `SECURITY DEFINER` and backend-only (the server accepts on the partner's behalf). It only deletes a `cancelled` row when `p_actor_id` is the member who did not request it and the request has not expired; the requester cannot accept (`API-VALIDATION-012`) and an expired request is rejected (`API-VALIDATION-014`), so acceptance cannot revive a stale cancellation. Deleting the partnership row cascades couple data via FK `ON DELETE CASCADE` and leaves unrelated pending invitations untouched. Revoked from `PUBLIC`/`anon`/`authenticated`; granted to `postgres`, `service_role`.
- **Couple emoji update RPC:** `public.partnership_update_couple_emojis(p_partnership_id, p_couple_emojis)` is `SECURITY INVOKER`, so RLS still limits the `UPDATE` to the two members. It updates only `couple_emojis` where the row is `accepted` and the caller is a member; a missing, non-member or non-accepted row raises `API-VALIDATION-007` / SQLSTATE `42501`, and an unresolved caller raises `API-VALIDATION-003` / SQLSTATE `42501`. Membership, status, cancellation fields, dates and onboarding timestamps are not written. Revoked from `PUBLIC`/`anon`; granted to `authenticated`, `postgres`, `service_role`.
- **Anniversary date update RPC:** `public.partnership_update_anniversary_date(p_partnership_id, p_anniversary_date)` is `SECURITY INVOKER`, so RLS still limits the `UPDATE` to the two members. It updates only `anniversary_date` where the row is `accepted` and the caller is a member; a missing, non-member or non-accepted row raises `API-VALIDATION-007` / SQLSTATE `42501`, and an unresolved caller raises `API-VALIDATION-003` / SQLSTATE `42501`. Membership, status, cancellation fields, emojis and onboarding timestamps are not written. Revoked from `PUBLIC`/`anon`; granted to `authenticated`, `postgres`, `service_role`.
- **Couple onboarding completion RPC:** `public.partnership_complete_onboarding(p_partnership_id, p_couple_emojis, p_anniversary_date)` is `SECURITY INVOKER`, so the internal emoji/anniversary RPCs still use the caller's RLS and EXECUTE grants. It requires an accepted partnership containing the caller (`API-VALIDATION-007` / SQLSTATE `42501` otherwise; `API-VALIDATION-003` for an unresolved caller), calls `partnership_update_couple_emojis` and `partnership_update_anniversary_date`, and then calls `private.partnership_stamp_onboarding(p_partnership_id)`, a fixed-path `SECURITY DEFINER` helper that re-validates the caller and accepted membership and sets only the caller's own onboarding timestamp via `COALESCE(existing, now())` (clients hold no UPDATE grant on those columns, and direct client PATCHes fail with `42501`). A failure in either internal RPC or the stamping helper rolls back the whole statement, and the other member's timestamp, membership, status and cancellation fields are never modified. Revoked from `PUBLIC`/`anon`; granted to `authenticated`, `postgres`, `service_role`.
- **Acceptance is recipient-only:** `public.partnership_accept(p_partnership_id)` matches `WHERE id = p_partnership_id AND user_id_2 = public.user_current_id() AND status = 'pending' AND created_at >= now() - interval '30 days'`, so only the invited user (never the sender) can promote a non-expired request to `accepted`; an invitation older than 30 days is a no-op. It also raises `API-VALIDATION-012` / SQLSTATE `42501` when either participant (sender or recipient) already holds a different `accepted` or `cancelled` row, so neither a paired recipient nor a paired sender can be pulled into a second active partnership by an old invitation. The check runs behind a transaction-scoped advisory lock on both participant ids (`private.partnership_active_conflict`), taken in ascending order, so two concurrent acceptances for the same user serialize: the second blocks until the first commits and then raises `API-VALIDATION-012` instead of both succeeding. The same rule applies to a direct `UPDATE`: the `guard_public_partnerships_status` trigger (`public.partnership_guard_status()`) raises `API-VALIDATION-008` / SQLSTATE `42501` when a signed-in caller promotes a pending row to `accepted` and is not `user_id_2`, so the sender cannot self-accept its own request, and raises `API-VALIDATION-012` / SQLSTATE `42501` when either participant already holds another `accepted` or `cancelled` row, so two direct `PATCH`es cannot create a second active pairing. Other columns (`anniversary_date`) stay writable for a member. Revoked from `PUBLIC`/`anon`; granted to `authenticated`, `postgres`, `service_role`.
- **Assessment:** Read/write access is restricted to `user_id_1` or `user_id_2`, on both the existing and the new row (a member cannot write a partnership they are not part of). Because the table has no INSERT policy and `status` defaults to `'accepted'`, a signed-in client cannot forge an accepted partnership: the only way to obtain an `accepted` row is to be the recipient of a request created by the backend and to accept it.

#### `bucket_items` (writable) & `game_questions` / `missyou` (client read-only)
- **Policies:**
  - `bucket_items_partnership_access` (`FOR ALL`, `TO authenticated`): `USING (public.partnership_is_member(partnership_id))` **with explicit `WITH CHECK (public.partnership_is_member(partnership_id))`** — writes (INSERT/UPDATE) are validated against the caller's accepted partnerships at the DB layer, so a row can never be created in — or moved into — a pending/cancelled partnership.
  - `game_questions_related_select` and `missyou_related_select` (`FOR SELECT`, `TO authenticated`): `USING (public.partnership_is_member(partnership_id))`. `PUBLIC`/`anon`/`authenticated` hold no write privilege; `authenticated` holds `SELECT` only.
- **Grants:** `bucket_items` is client-writable: `authenticated` holds `SELECT`/`INSERT`/`UPDATE`/`DELETE` and `anon` holds `SELECT` (its reads are filtered to 0 rows by the absence of an anon policy). Neither client role holds `TRUNCATE`/`REFERENCES`/`TRIGGER`/`MAINTAIN`, and `postgres`/`service_role` keep the full set. `game_questions`/`missyou` grant `authenticated` `SELECT` only.
- **Write paths:** `game_questions` rows are created by the `SECURITY DEFINER` `game_get_or_create_question()` and transitioned by `game_update_question_status()` (called from the `game_answers` trigger); `missyou` rows are created by the `SECURITY DEFINER` `missyou_send()`. Direct client `INSERT`/`UPDATE`/`DELETE`/`TRUNCATE` fails with `42501`.
- **Helper Function `partnership_is_member` Code:**
  ```sql
  SELECT EXISTS (
    SELECT 1 FROM public.partnerships
    WHERE id = p_partnership_id
    AND status = 'accepted'
    AND (user_id_1 = public.user_current_id() OR user_id_2 = public.user_current_id())
  );
  ```
- **Assessment:** **ACCEPTED-ONLY RELATIONSHIP CHECK**. `partnership_is_member` requires the `partnerships` row to both include the caller and have `status = 'accepted'`. Pending or cancelled requests no longer grant any access. Reads are scoped to the caller's accepted partnership; the two RPCs are the only client write path, so `partnership_id` cannot be forged or moved.

#### `drive_items` (client read-only)
- **Policy:** `drive_items_related_select` (`FOR SELECT`, `TO authenticated`): `USING (public.partnership_is_member(partnership_id))`.
- **Grants:** `PUBLIC`, `anon` and `authenticated` hold no table privilege except `SELECT` for `authenticated`; `postgres` and `service_role` keep the full set. Direct `INSERT`/`UPDATE`/`DELETE`/`TRUNCATE` therefore fail with `42501`, including the metadata mutation that would bypass the delete route and its soft-delete contract.
- **Write path:** upload completion (`media_complete_drive_upload`) and deletion run through the signed backend routes using `service_role`.
- **Assessment:** **READ-ONLY FOR CLIENTS**. Reads stay scoped to the caller's accepted partnership; a client can no longer forge a row that points at a non-existent R2 object or delete a row without going through the backend's soft-delete contract and 90-day retention purge.

#### `moods` (client read-only)
- **Policy:** `moods_related_access` (`FOR SELECT`, `TO authenticated`): `USING ((user_id = public.user_current_id()) OR public.partnership_is_partner(user_id))`.
- **Grants:** `PUBLIC`, `anon` and `authenticated` hold no table privilege except `SELECT` for `authenticated`; `postgres` and `service_role` keep the full set. Direct `INSERT`/`UPDATE`/`DELETE`/`TRUNCATE` fail with `42501`.
- **Write path:** the `SECURITY DEFINER` `mood_set()` RPC inserts the caller's row and attaches only their `accepted` partnership id (or NULL). It raises `API-VALIDATION-003` / `42501` when the caller id cannot be resolved.
- **Assessment:** `partnership_is_partner` filters by `status = 'accepted'`, so only an accepted partner's mood rows are readable. A client cannot write directly, so it can no longer tag a mood with another pair's id, a pending/cancelled partnership, or another user's ownership.

#### `game_answers` & `drive_item_reactions` & `favorites`
- **Policies:**
  - READ: Partnership members (via subquery on parent `game_questions` / `drive_items`). All four `game_answers` and `drive_item_reactions` policies, plus `favorites_own`, are `TO authenticated`; anon has no applicable policy and reads 0 rows.
  - WRITE/UPDATE: Restricted to row owner (`user_id = public.user_current_id()`) and `TO authenticated`.
- **`WITH CHECK`:** INSERT and UPDATE both carry explicit `WITH CHECK` combining self-ownership **and** a parent-in-accepted-partnership subquery — a `game_answers.game_id`, `drive_item_reactions.item_id`, or `favorites.item_id` must reference a row in the caller's **accepted** partnership. `favorites` is a `FOR ALL` policy; `game_answers`/`drive_item_reactions` have per-operation INSERT/UPDATE policies.
- **Grants:** `authenticated` holds `SELECT`/`INSERT`/`UPDATE`/`DELETE` and `anon` holds `SELECT` (its reads are filtered to 0 rows by the absence of an anon policy); neither client role holds `TRUNCATE`/`REFERENCES`/`TRIGGER`/`MAINTAIN`. `postgres`/`service_role` keep the full set.
- **Assessment:** Granular ownership properly enforced on write operations; a row can no longer be created/moved to reference a parent outside the caller's accepted partnership.

#### `game_question_bank` (global question catalog)
- **Policies:** `game_question_bank_read_all` (FOR SELECT, `TO PUBLIC`, `USING (true)`). No INSERT/UPDATE/DELETE policy exists.
- **Assessment:** **WORLD-READABLE STATIC CATALOG**. Any client (including `anon`) can read question text for every locale, while writes are impossible through PostgREST because no write policy grants them — the catalog is maintained out-of-band (`service_role` / SQL). `game_questions.question_code` references a catalog code by convention (no FK), so removing a catalog row never breaks existing game rows or history.

---

### 3. Application Architecture & Access Boundary Mapping

```
+-------------------------------------------------------+
|                 Flutter Application                   |
|  (Authenticated JWT via Anon Client Key)             |
+---------------------------+---------------------------+
                            |
                            | REST / PostgREST (RLS Enforced)
                            v
+-------------------------------------------------------+
|                Supabase Data API / RLS                |
|  - Validates auth.uid() & user_current_id()          |
|  - Blocks session_bindings, request_nonces, logs_*    |
|  - Evaluates table policies & security invoker views  |
+-------------------------------------------------------+

+-------------------------------------------------------+
|                 Node.js Express Backend               |
|  (Privileged Admin Client via Service Role Key)        |
+---------------------------+---------------------------+
                            |
                            | Direct DB Connection / Service Role
                            v
+-------------------------------------------------------+
|              Supabase Database Engine                 |
|  - Bypasses RLS for backend sessions & audit logs     |
|  - Calls SECURITY DEFINER functions                   |
+-------------------------------------------------------+
```

1. **Flutter Client Layer:**
   - Directly queries `v_active_partnership`, `v_drive_active_items`, `moods`, `missyou`, `bucket_items`, `game_question_bank` (read-only catalog), `game_questions`, `game_answers`, `drive_items`, `favorites`, `drive_item_reactions`, and calls the `partnership_get_pending_invitations` RPC for pending-request identity, `game_pick_question` for one-row question selection, and `game_get_or_create_question` for atomic active-question creation.
   - All Flutter direct requests pass through Supabase PostgREST with user JWT context, evaluating RLS policies.

2. **Backend Server Layer:**
   - Operates with `service_role` key to manage `session_bindings`, `request_nonces`, `user_devices`, `drive_items` (writes), API audit logs (`logs_api_access`, `logs_api_errors`, `logs_security_events`, `logs_auth_failures`), and execute SECURITY DEFINER procedures (`debug_wipe_couple_data`).
   - Bypasses RLS by design for platform security middleware.

---

## Default Privileges

Two roles create objects in this database, and only one of them is application-owned:

- **`postgres` — application-owned.** `supabase/schemas/public/default_privileges.sql` revokes every default table and sequence privilege, and default function `EXECUTE`, from `PUBLIC`, `anon` and `authenticated`, both globally (no `IN SCHEMA`) and in `public`. The global function revoke is required because PostgreSQL's built-in `PUBLIC` `EXECUTE` applies to every schema; a `public`-only `REVOKE` cannot remove it. `service_role` keeps its `public` defaults (`SELECT`/`INSERT`/`UPDATE`/`DELETE`/`TRUNCATE`/`REFERENCES`/`TRIGGER`/`MAINTAIN` on tables, `SELECT`/`UPDATE`/`USAGE` on sequences, `EXECUTE` on functions) for backend-created objects. Schema-specific `postgres` defaults in Supabase-managed schemas (`storage`) are left untouched because no application object is created there.
- **`supabase_admin` — Supabase-managed.** Supabase creates this role's `public` default ACLs and reserves membership in it; `postgres` cannot alter them (`42501: permission denied to change default privileges`), and `SET ROLE` / `GRANT supabase_admin` do not work. They grant `anon`, `authenticated` and `service_role` the full set on tables, sequences and functions created by `supabase_admin`, plus PostgreSQL's built-in `PUBLIC` `EXECUTE` on new functions. They matter only for objects `supabase_admin` creates in `public`; this project has none, because every extension is installed in `extensions`, `pg_catalog` or `vault` (the invariant 14 test asserts that). Keep new extensions out of `public` (`CREATE EXTENSION … WITH SCHEMA extensions`); the official explanation is https://supabase.com/kb/troubleshooting/cant-change-the-default-privileges-of-supabase_admin-in-the-public-schema-448af9.
- **Existing objects are not changed by these defaults.** The GRANTs on current tables, views, sequences and functions are pinned in their own schema files; the default ACLs apply only to objects created afterwards.

---

## Implementation Status

- **RLS Activation on All Tables:** **100% IMPLEMENTED** (23/23 tables)
- **Restrictive Default Privileges for Application Objects:** **IMPLEMENTED** (new objects created by `postgres` inherit no `PUBLIC`/`anon`/`authenticated` privilege on tables, sequences or functions, globally and in `public`; `service_role` keeps the grants the backend needs in `public`. The `supabase_admin` defaults are platform-managed and unchanged, and `supabase_admin` owns no objects in `public`; see 39.7 in `docs/fixing-phase-log.md` § Item index)
- **Backend Infrastructure Protection:** **100% IMPLEMENTED** (`session_bindings`, `request_nonces`, the five `logs_*` tables and `user_devices` are backend-only: `anon` and `authenticated` hold no table privilege, RLS keeps the deny policies on five of them, `logs_notifications` has no policy, and `logs_auth_failures` targets `service_role` only. `service_role` keeps just the privileges its flows use — `SELECT`/`INSERT`/`DELETE` on `request_nonces` and the five `logs_*` tables (`SELECT` is required by the retention `DELETE ... WHERE created_at/expires_at` filters), and `SELECT`/`INSERT`/`UPDATE` on `session_bindings`. The `notifications_logs_id_seq` sequence is closed to client roles and grants `USAGE` to `service_role` only)
- **Security Invoker Views:** **100% IMPLEMENTED** (`v_active_partnership`, `v_drive_active_items` and `v_drive_deleted_items` are `SELECT`-only for clients; `anon` and `authenticated` hold no write grant)
- **Strict Relationship Validation (`status = 'accepted'`):** **IMPLEMENTED** (`partnership_is_member`, `partnership_is_partner`, and `private.is_related_user` all require `status = 'accepted'`)
- **Client-Uncreatable Partnerships:** **IMPLEMENTED** (`partnerships` has no INSERT policy and no `anon` INSERT grant — rows are created only by the backend through `partnership_request`; `partnership_accept` accepts only when the caller is `user_id_2`, the `guard_public_partnerships_status` trigger rejects a `status` change by the sender and any change to `user_id_1` / `user_id_2`, and it only permits the cancellation transitions (member request `-010`, member revert `-011`, unchanged cancelled row `-012`), so a client can neither forge nor re-point an `accepted` partnership)
- **Explicit `WITH CHECK` on Shared-Table Mutation:** **IMPLEMENTED** (`bucket_items_partnership_access` carries `WITH CHECK (partnership_is_member(partnership_id))`; INSERT/UPDATE outside the caller's accepted partnership is rejected at the DB layer. `game_questions` and `missyou` are client read-only since 39.3, so their writes go through the `SECURITY DEFINER` RPCs instead)
- **Read-Only Drive Items for Clients:** **IMPLEMENTED** (`drive_items_related_select` is the only policy; `authenticated` keeps `SELECT` only, `anon`/`authenticated` have no INSERT/UPDATE/DELETE/TRUNCATE grant, and the backend continues to write through `service_role`)
- **Read-Only Game/Miss-You/Mood/Emoji Tables for Clients:** **IMPLEMENTED** (`game_questions_related_select`, `missyou_related_select`, `moods_related_access` and the `emojis` `Public read access` policy are the only policies; `authenticated` keeps `SELECT` only, `anon`/`authenticated` have no INSERT/UPDATE/DELETE/TRUNCATE grant, and writes run through the `SECURITY DEFINER` `game_get_or_create_question` / `missyou_send` / `mood_set` / `emoji_get_or_create` RPCs)
- **Read-Only Catalogs, Identity Tables & Views for Clients:** **IMPLEMENTED** (`game_question_bank`, `roles`, `user_roles`, `users` and `v_active_partnership` grant `anon`/`authenticated` `SELECT` only (39.6, see `docs/fixing-phase-log.md` § Item index); the purpose-specific `v_drive_active_items` and `v_drive_deleted_items` grant `SELECT` to `authenticated` only and are closed to `anon`; `users_id_seq` is closed to client roles, and `postgres`/`service_role` keep their full privileges for provisioning, triggers and the backend)
- **Explicit `WITH CHECK` on Self & Parent-Scoped Writes:** **IMPLEMENTED** (every write-capable policy without an explicit new-row check now carries one: self-ownership on `profiles_update_self`; self + parent-in-accepted-partnership on `game_answers_manage_own`/`game_answers_update_own`, `drive_item_reactions_manage_own`/`drive_item_reactions_update_own`, `favorites_own`; member-scope on `partnerships_update_own`; backend-only on `logs_auth_failures`)
- **Strict User & Profile Isolation:** **IMPLEMENTED** (`users` self-only; `user_profiles` self + accepted partner via `private.is_related_user`; non-expired pending invitation identity exposed only through the scoped `partnership_get_pending_invitations` RPC)
- **Client-Immutable User Identity:** **IMPLEMENTED** (`users.auth_id` / `users.email` cannot be changed by a client `UPDATE`; `guard_public_users_identity` / `users_guard_identity()` raises `API-VALIDATION-015`, while `postgres` / `service_role` keep the provisioning and verified-flow path)
- **Read-Only Question Catalog:** **IMPLEMENTED** (`game_question_bank` carries only a `FOR SELECT TO PUBLIC USING (true)` policy, so it is world-readable and client-unwritable)
- **Identity-Only Policy Targets:** **IMPLEMENTED** (every identity-dependent policy on `bucket_items`, `drive_item_reactions`, `favorites`, `game_answers`, `user_profiles`, `user_roles` and `users` is `TO authenticated`; `anon` is denied by the absence of an applicable policy, while the `roles`, `emojis` and `game_question_bank` catalogs stay `TO PUBLIC`)
- **Explicit Client-Writable Privilege Surface:** **IMPLEMENTED** (matrix invariant 15 pins the six tables clients still write to: `bucket_items`, `drive_item_reactions`, `favorites`, `game_answers`, `user_profiles` and `partnerships` keep the DML their policies expose for `authenticated`; `user_profiles` and `partnerships` revoke table-level `UPDATE` and grant column-level `UPDATE` only on the writable fields, so onboarding timestamps stay closed to clients; `anon` holds no `UPDATE` and is filtered/denied by RLS; neither client role holds `TRUNCATE`/`REFERENCES`/`TRIGGER`/`MAINTAIN`; `postgres`/`service_role` keep the full set. Invariants 8-10 also extend the backend-only and read-only tables to `REFERENCES`/`TRIGGER`/`MAINTAIN`, and `rls_anon_blocked` keeps the grant-layer `42501` assertions separate from the RLS-filtered zero-row sweep)
