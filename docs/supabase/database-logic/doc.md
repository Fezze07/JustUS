# Supabase Database-Side Logic & Automation Analysis

## Overview

This document provides a technical specification and analysis of all **Supabase-side database logic** in the JustUS platform. It details database views, PostgreSQL Stored Procedures (RPCs), triggers, automated maintenance jobs, and integrity enforcement logic running directly on the database engine.

---

## 1. Database Views

### `v_active_partnership`
* **SQL Source:** `supabase/schemas/public/views/v_active_partnership.sql`
* **Purpose:** Provides a single, unified view of the current user's active relationship, including status, anniversary date, the shared couple emoji, both individual couple onboarding timestamps, and the partner's profile details (display name, profile picture). The partner's `users` row is intentionally not read.
* **Security Context:** `WITH (security_invoker = true)`
  - Inherits RLS policies of underlying tables (`partnerships`, `user_profiles`) based on the authenticated caller's JWT token.
* **Inputs:** None (Implicitly uses `public.user_current_id()` derived from `auth.uid()`).
* **Outputs:** `partnership_id`, `status`, `anniversary_date`, `couple_emojis`, `partner_id`, `partner_display_name`, `partner_profile_pic_url`, `user_id_a`, `user_id_b`, `couple_onboarding_user_1_completed_at`, `couple_onboarding_user_2_completed_at`.
* **Tables Touched:** `public.partnerships` (READ), `public.user_profiles` (READ).
* **Execution Condition:** `(user_id_1 = user_current_id() OR user_id_2 = user_current_id()) AND status = 'accepted'`.
* **Caller:** Flutter Frontend ([partnership_repository.dart](file:///f:/JustUS/Flutter/lib/features/partnership/partnership_repository.dart)).
* **Side Effects:** None (Read-only view).
* **Failure Behavior:** Returns 0 rows if no active accepted partnership exists for the executing user.

---

### `v_drive_active_items`
* **SQL Source:** `supabase/schemas/public/views/v_drive_active_items.sql`
* **Purpose:** Gallery view for active Drive rows only; excludes soft-deleted tombstones while preserving `is_favorite` and aggregated `reactions`.
* **Security Context:** `WITH (security_invoker = true)`; `SELECT` granted to `authenticated` only.
* **Outputs:** `id`, `partnership_id`, `name`, `original_name`, `type`, `size`, `created_at`, `updated_at`, `is_favorite` (boolean), `reactions` (JSON array of `{ user_id, emoji_char }`), `metadata` (JSONB).
* **Tables Touched:** `public.drive_items` (READ), `public.favorites` (READ), `public.drive_item_reactions` (READ), `public.emojis` (READ).
* **Execution Condition:** `public.partnership_is_member(d.partnership_id) AND d.deleted_at IS NULL`.
* **Side Effects:** None (Read-only view).

---

### `v_drive_deleted_items`
* **SQL Source:** `supabase/schemas/public/views/v_drive_deleted_items.sql`
* **Purpose:** Lightweight tombstone feed for incremental reconciliation and media-cache invalidation; no favorites or reaction aggregation.
* **Security Context:** `WITH (security_invoker = true)`; `SELECT` granted to `authenticated` only.
* **Outputs:** `id`, `partnership_id`, `name`, `metadata` (JSONB, thumbnail key), `updated_at`, `deleted_at`.
* **Tables Touched:** `public.drive_items` (READ).
* **Execution Condition:** `public.partnership_is_member(d.partnership_id) AND d.deleted_at IS NOT NULL`.
* **Side Effects:** None (Read-only view).

---

## 2. Stored Procedures (RPC Functions)

### `partnership_request(partner_email text, partner_code text, override_sender_id integer)`
* **SQL Source:** `supabase/schemas/public/functions/partnership_request.sql`
* **Purpose:** Initiates a new relationship connection request between two users.
* **Security Context:** `SECURITY INVOKER`, `SET search_path TO 'public'`
  - **Execution Grants:** Revoked from `PUBLIC`, `anon`, `authenticated`. Granted to `postgres`, `service_role`.
  - Invoked only by the backend through the `service_role` client (`adminSupabase.rpc`), which bypasses RLS for the recipient lookup. Clients cannot execute it: they lack the grant, and there is no INSERT policy on `partnerships`.
* **Inputs:** `partner_email` (`text`), `partner_code` (`text`), `override_sender_id` (`integer` DEFAULT NULL, backend-only: supplied from the JWT-verified profile).
* **Outputs:** `integer` (ID of created `partnerships` row).
* **Tables Touched:** `public.partnerships` (READ, INSERT), `public.users` (READ), `public.user_profiles` (READ).
* **Execution Conditions & Validation Rules:**
  1. Identifies the sender via `override_sender_id` (backend-supplied) or `public.user_current_id()`.
  2. Raises EXCEPTION if user is not authenticated (`API-VALIDATION-003`).
  3. Takes a transaction-scoped advisory lock on the sender id, then deletes the caller's `pending` rows older than 30 days and checks whether the user is still in a `'pending'`, `'accepted'` or `'cancelled'` partnership. Raises EXCEPTION if true (`API-VALIDATION-004`). The lock covers the whole purge/check/insert sequence, so two concurrent requests from one sender serialize: the second blocks until the first commits and then raises `API-VALIDATION-004`. An expired invitation therefore neither blocks a new request nor collides with a re-invite to the same recipient. Different senders take different locks, so several people can still invite the same pending-only recipient.
  4. Looks up recipient matching BOTH `lower(btrim(email)) = lower(btrim(partner_email))` and `partnership_code = UPPER(btrim(partner_code))`, so casing and surrounding whitespace in the request never cause a false mismatch. Raises EXCEPTION if not found (`API-VALIDATION-005`).
  5. Prevents self-invitation (`v_partner_id = v_current_user_id`). Raises EXCEPTION (`API-VALIDATION-006`).
  6. Rejects a recipient who already holds an `accepted` or `cancelled` partnership (`API-VALIDATION-004`), because that row could never be accepted. A recipient with only `pending` rows is allowed: several simultaneous invitations are legitimate.
* **Error Contract:** Every raise is `RAISE EXCEPTION '<CODE>: <developer text>';`. `wrapRpc` ([dbUtils.js](file:///f:/JustUS/Backend/utils/db/dbUtils.js)) reads the code prefix and turns it into an `AppError` with that code, so the client localizes it through `ErrorCodes.userMessage` (see [localization/doc.md](file:///f:/JustUS/docs/app/localization/doc.md)). The text after the prefix is a developer-facing note only; it never reaches the UI.
* **Caller:** Node backend (`invitePartnerController` in [auth.controller.js](file:///f:/JustUS/Backend/features/auth/auth.controller.js)) through the `service_role` client.
* **Side Effects:** Inserts a row in `public.partnerships` with `status = 'pending'`.

---

### `partnership_accept(p_partnership_id integer)`
* **SQL Source:** `supabase/schemas/public/functions/partnership_accept.sql`
* **Purpose:** Accepts a pending partnership request and establishes the anniversary date.
* **Security Context:** `SECURITY INVOKER`, `SET search_path TO 'public'`
  - **Execution Grants:** Revoked from `PUBLIC`, `anon`. Granted to `authenticated`, `postgres`, `service_role`.
* **Inputs:** `p_partnership_id` (`integer`).
* **Outputs:** `void`.
* **Tables Touched:** `public.partnerships` (UPDATE).
* **Execution Conditions:** Updates row where `id = p_partnership_id`, caller is member (`user_id_1` or `user_id_2`), `status = 'pending'`, and `created_at >= now() - interval '30 days'`. Sets `status = 'accepted'` and `anniversary_date = CURRENT_DATE`. An expired invitation (older than 30 days) is a no-op. When the row is pending and the caller is `user_id_2`, a different `accepted` or `cancelled` partnership of either participant (sender or recipient) raises `API-VALIDATION-012` with SQLSTATE `42501` and leaves the row pending. The both-participant check (`private.partnership_active_conflict`) first takes transaction-scoped advisory locks on both participant ids in ascending order, so two concurrent acceptances for the same user serialize and only one commits. The `guard_public_partnerships_status` trigger applies the same lock and both-participant check to a direct `UPDATE` of a pending row.
* **Caller:** Flutter Frontend ([partnership_repository.dart](file:///f:/JustUS/Flutter/lib/features/partnership/partnership_repository.dart)).
* **Side Effects:** Mutates partnership state to `'accepted'`.

---

### `partnership_request_cancel(p_partnership_id integer)`
* **SQL Source:** `supabase/schemas/public/functions/partnership_request_cancel.sql`
* **Purpose:** Requests the cancellation of the caller's accepted partnership without deleting anything.
* **Security Context:** `SECURITY INVOKER`, `SET search_path TO 'public'`; RLS limits the row to the two members.
* **Inputs:** `p_partnership_id` (`integer`).
* **Outputs:** `void`.
* **Tables Touched:** `public.partnerships` (SELECT `FOR UPDATE`, UPDATE).
* **Execution Conditions:** Locks the row where `id = p_partnership_id`, `status = 'accepted'`, and the caller is `user_id_1` or `user_id_2`. Zero rows raise `API-VALIDATION-010` with SQLSTATE `42501`. A `cancel_declined_at` inside the last 24 hours raises `API-VALIDATION-013` with SQLSTATE `P0001`. Otherwise sets `status = 'cancelled'`, `cancel_requested_by = caller`, `cancel_expires_at = now() + interval '7 days'`.
* **Caller:** none yet; granted to `authenticated` for the cancellation flow.
* **Side Effects:** Freezes the partnership until a member reverts or the request expires; no row or couple data is deleted.

---

### `partnership_cancel_revert(p_partnership_id integer)`
* **SQL Source:** `supabase/schemas/public/functions/partnership_cancel_revert.sql`
* **Purpose:** Reverts a cancellation request: the requester restores the pair or the partner declines it.
* **Security Context:** `SECURITY INVOKER`, `SET search_path TO 'public'`; RLS limits the row to the two members.
* **Inputs:** `p_partnership_id` (`integer`).
* **Outputs:** `void`.
* **Tables Touched:** `public.partnerships` (UPDATE).
* **Execution Conditions:** Updates the row where `id = p_partnership_id`, `status = 'cancelled'`, and the caller is `user_id_1` or `user_id_2`; sets `status = 'accepted'` and clears `cancel_requested_by` / `cancel_expires_at`. Zero rows raise `API-VALIDATION-011` with SQLSTATE `42501`. `cancel_declined_at` is not written here: the guard trigger records it on a partner decline and preserves it on a requester restore.
* **Caller:** none yet; granted to `authenticated` for the cancellation flow.
* **Side Effects:** Unfreezes the partnership; no data is deleted.

---

### `partnership_expire_cancellations()`
* **SQL Source:** `supabase/schemas/public/functions/partnership_expire_cancellations.sql`
* **Purpose:** Reverts every expired cancellation request in one statement, so a stale request cannot freeze a pair forever.
* **Security Context:** `SECURITY DEFINER`, `SET search_path TO 'public'` (the backend/expiry job calls it without a user JWT). Not executable by `authenticated` or `anon`.
* **Inputs:** none.
* **Outputs:** `integer` — the number of rows reverted.
* **Tables Touched:** `public.partnerships` (UPDATE).
* **Execution Conditions:** Reverts every row with `status = 'cancelled'` and `cancel_expires_at <= now()` to `status = 'accepted'`, clearing `cancel_requested_by` / `cancel_expires_at`. `cancel_declined_at` is not written: the guard trigger preserves it, so an expiry never counts as a decline.
* **Caller:** none yet; intended for the backend expiry job on `service_role`.
* **Side Effects:** Unfreezes expired pairs; no row or couple data is deleted.

---

### `partnership_get_cancellation()`
* **SQL Source:** `supabase/schemas/public/functions/partnership_get_cancellation.sql`
* **Purpose:** One scoped read for both PartnerScreen cancellation states, so the client renders "you requested the cancellation" or "your partner requested it" without touching `partnerships` or `user_profiles` directly.
* **Security Context:** `SECURITY DEFINER`, `SET search_path TO 'public'`. The result is filtered by `public.user_current_id()`, so a non-member (or a caller with no session) gets no row.
* **Inputs:** none.
* **Outputs:** `TABLE (partnership_id integer, partner_id integer, partner_display_name text, partner_profile_pic_url text, requested_by_me boolean)`.
* **Tables Touched:** `public.partnerships` (UPDATE via the expiry sweep, then SELECT), `public.user_profiles` (SELECT).
* **Execution Conditions:** Calls `partnership_expire_cancellations()` first, then returns the caller's `cancelled` row and the counterpart's profile fields. `requested_by_me` is true when `cancel_requested_by` is the caller. An expired request is reverted by the sweep, so the read returns no row and the pair is already back to `accepted`.
* **Caller:** PartnerScreen via the `partnership_get_cancellation` RPC (`authenticated`); granted to `authenticated`, `postgres`, `service_role` and revoked from `PUBLIC`, `anon`.
* **Side Effects:** May revert the caller's expired request (and any other expired request) to `accepted`; deletes nothing.

---

### `partnership_get_cancellation_partner(p_user_id integer)`
* **SQL Source:** `supabase/schemas/public/functions/partnership_get_cancellation_partner.sql`
* **Purpose:** Lets the backend address the cancellation-request push to the other member of a cancelled pair, without a client-readable "who is my ex-partner" lookup.
* **Security Context:** `SECURITY DEFINER`, `SET search_path TO 'public'`, `STABLE`. Backend-only: not executable by `authenticated` or `anon`.
* **Inputs:** `p_user_id integer`.
* **Outputs:** `integer` — the other member's user id, or NULL when the user has no `cancelled` row.
* **Tables Touched:** `public.partnerships` (SELECT).
* **Execution Conditions:** Selects the most recent (`id DESC`) `cancelled` row where `p_user_id` is `user_id_1` or `user_id_2` and returns the opposite member; accepted/pending rows are ignored.
* **Caller:** none yet; intended for the backend request push on `service_role`.
* **Side Effects:** Read-only.

---

### `partnership_cancel_accept(p_partnership_id integer, p_actor_id integer)`
* **SQL Source:** `supabase/schemas/public/functions/partnership_cancel_accept.sql`
* **Purpose:** The only path that destroys couple data. Accepts a cancellation on behalf of the partner who did not request it.
* **Security Context:** `SECURITY DEFINER`, `SET search_path TO 'public'`. Backend-only; not executable by `authenticated` or `anon`.
* **Inputs:** `p_partnership_id integer`, `p_actor_id integer`.
* **Outputs:** `void`.
* **Tables Touched:** `public.partnerships` (SELECT FOR UPDATE, DELETE). Deletions cascade via `ON DELETE CASCADE` to `drive_items`, `bucket_items`, `game_questions`, `game_answers`, `missyou`, `moods` and related tables.
* **Execution Conditions:** Locks the row; requires `status = 'cancelled'`, `p_actor_id` is a member, `p_actor_id <> cancel_requested_by`, and `cancel_expires_at > now()`. Otherwise raises `API-VALIDATION-012` / SQLSTATE `42501` (not found/wrong status/wrong actor/requester) or `API-VALIDATION-014` / SQLSTATE `P0001` (expired). Deletes only that partnership row; unrelated pending rows are not touched.
* **Caller:** backend endpoint on `service_role` (B.6 wiring later).
* **Side Effects:** Permanently deletes the couple and all cascaded couple data; no restore path.

---

### `partnership_update_couple_emojis(p_partnership_id integer, p_couple_emojis text)`
* **SQL Source:** `supabase/schemas/public/functions/partnership_update_couple_emojis.sql`
* **Purpose:** Updates only the shared `couple_emojis` of an accepted partnership the caller belongs to.
* **Security Context:** `SECURITY INVOKER`, `SET search_path TO 'public'`; RLS keeps the `UPDATE` scoped to the two members.
  - **Execution Grants:** Revoked from `PUBLIC`, `anon`. Granted to `authenticated`, `postgres`, `service_role`.
* **Inputs:** `p_partnership_id` (`integer`), `p_couple_emojis` (`text`).
* **Outputs:** `void`.
* **Tables Touched:** `public.partnerships` (UPDATE).
* **Execution Conditions:** Resolves the caller with `public.user_current_id()`; a null id raises `API-VALIDATION-003` / SQLSTATE `42501`. Updates `couple_emojis` where `id = p_partnership_id`, `status = 'accepted'`, and the caller is `user_id_1` or `user_id_2`; zero matching rows raise `API-VALIDATION-007` / SQLSTATE `42501`. Membership, status, cancellation fields, dates and onboarding timestamps are not written (the table's `set_public_partnerships_updated_at` trigger still stamps `updated_at`).
* **Caller:** `PartnershipRepository.updateCoupleEmojis` (Flutter client, `authenticated`).
* **Side Effects:** Emits a `partnerships` UPDATE consumed by realtime handlers.

---

### `partnership_update_anniversary_date(p_partnership_id integer, p_anniversary_date date)`
* **SQL Source:** `supabase/schemas/public/functions/partnership_update_anniversary_date.sql`
* **Purpose:** Updates only the `anniversary_date` of an accepted partnership the caller belongs to.
* **Security Context:** `SECURITY INVOKER`, `SET search_path TO 'public'`; RLS keeps the `UPDATE` scoped to the two members.
  - **Execution Grants:** Revoked from `PUBLIC`, `anon`. Granted to `authenticated`, `postgres`, `service_role`.
* **Inputs:** `p_partnership_id` (`integer`), `p_anniversary_date` (`date`).
* **Outputs:** `void`.
* **Tables Touched:** `public.partnerships` (UPDATE).
* **Execution Conditions:** Resolves the caller with `public.user_current_id()`; a null id raises `API-VALIDATION-003` / SQLSTATE `42501`. Updates `anniversary_date` where `id = p_partnership_id`, `status = 'accepted'`, and the caller is `user_id_1` or `user_id_2`; zero matching rows raise `API-VALIDATION-007` / SQLSTATE `42501`. Membership, status, cancellation fields, emojis and onboarding timestamps are not written (the table's `set_public_partnerships_updated_at` trigger still stamps `updated_at`).
* **Caller:** `PartnershipRepository.updateAnniversaryDate` (Flutter client, `authenticated`).
* **Side Effects:** Emits a `partnerships` UPDATE consumed by realtime handlers.

---

### `partnership_complete_onboarding(p_partnership_id integer, p_couple_emojis text, p_anniversary_date date)`
* **SQL Source:** `supabase/schemas/public/functions/partnership_complete_onboarding.sql`
* **Purpose:** Atomically saves the shared couple emojis and anniversary date and records the calling member's individual couple onboarding confirmation.
* **Security Context:** `SECURITY INVOKER`, `SET search_path TO 'public'`; the internal emoji/anniversary RPCs still run with the caller's RLS and column-level `UPDATE` grants, while the final timestamp write runs through `private.partnership_stamp_onboarding(p_partnership_id)`.
  - **Execution Grants:** Revoked from `PUBLIC`, `anon`. Granted to `authenticated`, `postgres`, `service_role`. The helper is `SECURITY DEFINER`, `SET search_path = public`, revoked from `PUBLIC`/`anon`, and granted to `authenticated`, `postgres`, `service_role` (`private` schema `USAGE` to `authenticated`/`service_role`).
* **Inputs:** `p_partnership_id` (`integer`), `p_couple_emojis` (`text`), `p_anniversary_date` (`date`).
* **Outputs:** `void`.
* **Tables Touched:** `public.partnerships` (SELECT, UPDATE via the two internal RPCs and the helper).
* **Execution Conditions:** Resolves the caller with `public.user_current_id()`; a null id raises `API-VALIDATION-003` / SQLSTATE `42501`. Requires an accepted partnership containing the caller; otherwise raises `API-VALIDATION-007` / SQLSTATE `42501`. Calls `public.partnership_update_couple_emojis(p_partnership_id, p_couple_emojis)` and `public.partnership_update_anniversary_date(p_partnership_id, p_anniversary_date)`, then calls `private.partnership_stamp_onboarding(p_partnership_id)`, which re-validates the caller and accepted membership and sets only the caller's own timestamp (`couple_onboarding_user_1_completed_at` when `user_id_1`, or `couple_onboarding_user_2_completed_at` when `user_id_2`) via `COALESCE(existing, now())`. The partner's timestamp, membership, status and cancellation fields are not written; failure in either internal call or the helper rolls back the whole statement (the `set_public_partnerships_updated_at` trigger still stamps `updated_at`). Table-level `UPDATE` is revoked from client roles and the protected timestamps are outside the `authenticated` column `UPDATE` grant, so direct client `PATCH`es fail with `42501`.
* **Caller:** `PartnershipRepository.completeCoupleOnboarding` (Flutter client, `authenticated`).
* **Side Effects:** Emits `partnerships` UPDATEs consumed by realtime handlers.

---

### `debug_wipe_couple_data(p_user_id integer)`
* **SQL Source:** `supabase/schemas/public/functions/debug_wipe_couple_data.sql`
* **Purpose:** Developer-only per-couple cleanup procedure, invoked from the debug-build profile screen to reset test data. It resolves the caller's `accepted` partnership and permanently deletes that couple's shared content plus both members' user-scoped data; the `partnerships` row is kept, so the pair stays linked. A caller with no accepted partnership clears only their own user-scoped rows, and `pending`/`cancelled` invitations are left untouched. The `debug_` name prefix is deliberate — this is not a production account-deletion feature (10.17, see `docs/fixing-phase-log.md` § Item index).
* **Security Context:** `SECURITY DEFINER`, `SET search_path TO 'public'`
  - **Execution Grants:** Revoked from `PUBLIC`, `anon`, `authenticated`. Granted strictly to `postgres`, `service_role`.
* **Inputs:** `p_user_id` (`integer`).
* **Outputs:** `void`.
* **Tables Touched:** `partnerships` (READ), `drive_items` (DELETE), `bucket_items` (DELETE), `game_questions` (DELETE), `game_answers` (DELETE), `missyou` (DELETE), `favorites` (DELETE), `drive_item_reactions` (DELETE), `moods` (DELETE), `user_profiles` (UPDATE), `logs_notifications` (DELETE).
* **Caller:** Backend `POST /api/v1/users/wipe` (`wipeUserDataController`) via `service_role`; reached from the debug-build profile screen only.
* **Side Effects:** Destructive per-couple purge of the accepted couple's files, games, bucket list items, reactions, moods, notifications, and profile pictures (reset to NULL); the `partnerships` row and both accounts survive.

---

### `partnership_get_pending_invitations()`
* **SQL Source:** `supabase/schemas/public/functions/partnership_get_pending_invitations.sql`
* **Purpose:** Returns the caller's pending partnership invitations (both sent and received) without exposing another user's full `users`/`user_profiles` row.
* **Security Context:** `SECURITY DEFINER`, `SET search_path TO 'public'`
  - **Execution Grants:** Revoked from `PUBLIC`, `anon`. Granted to `authenticated`, `postgres`, `service_role`.
* **Inputs:** None (scoped to `public.user_current_id()`).
* **Outputs:** table rows of `invitation_id`, `status`, `created_at`, `partner_id`, `partner_display_name`, `is_received` (true when the caller is the recipient).
* **Tables Touched:** `partnerships` (READ), `user_profiles` (READ).
* **Execution Condition:** Rows where the caller is `user_id_1` or `user_id_2`, `status = 'pending'`, and `created_at >= now() - interval '30 days'`. Returns 0 rows otherwise. Expired pending rows are permanently removed by the backend retention job (`retentionJob.sweepExpiredInvitations`, startup + every 6 hours).
* **Caller:** Flutter Frontend ([partnership_repository.dart](file:///f:/JustUS/Flutter/lib/features/partnership/partnership_repository.dart), `getPendingInvitations`).
* **Failure Behavior:** Never returns unrelated users; the only identity field exposed is `partner_display_name` of the pending counterpart.

---

### `missyou_send()`
* **SQL Source:** `supabase/schemas/public/functions/missyou_send.sql`
* **Purpose:** Inserts a "Miss You" signal for the caller's active relationship.
* **Security Context:** `SECURITY DEFINER`, `SET search_path TO 'public'`
* **Execution Grants:** Revoked from `PUBLIC`, `anon`; granted to `authenticated`, `postgres`, `service_role`.
* **Inputs:** None.
* **Outputs:** `void`.
* **Tables Touched:** `partnerships` (READ), `missyou` (INSERT).
* **Execution Condition:** Requires active partnership (`status = 'accepted'`). Raises EXCEPTION (`API-VALIDATION-007`) if missing. Called directly from the client, so the code is resolved by `ErrorCodes.resolveServerCode` ([error_codes.dart](file:///f:/JustUS/Flutter/lib/core/error_handling/error_codes.dart)).
* **Caller:** Flutter Frontend ([missyou_repository.dart](file:///f:/JustUS/Flutter/lib/features/home/missyou_repository.dart)).

---

### `mood_set(p_emoji_char text)`
* **SQL Source:** `supabase/schemas/public/functions/mood_set.sql`
* **Purpose:** Records user mood state by looking up or dynamically registering the emoji character and attaching the caller's `accepted` partnership id (NULL when unpaired).
* **Security Context:** `SECURITY DEFINER`, `SET search_path TO 'public'`
* **Execution Grants:** Revoked from `PUBLIC`, `anon`; granted to `authenticated`, `postgres`, `service_role`.
* **Caller Validation:** raises `API-VALIDATION-003` / SQLSTATE `42501` when `user_current_id()` is NULL, so the definer write can only ever target the caller's own row.
* **Inputs:** `p_emoji_char` (`text`).
* **Outputs:** `public.moods` — the inserted row (`id`, `user_id`, `created_at`, `mood_type_id`, `partnership_id`). The client takes the server-generated `created_at` from it.
* **Tables Touched:** `emojis` (READ, INSERT via `emoji_get_or_create`), `partnerships` (READ), `moods` (INSERT).
* **Emoji Validation:** `emoji_get_or_create` rejects anything that is not exactly one emoji grapheme (plain text, empty strings, multiple emojis) with `API-VALIDATION-001` / SQLSTATE `22023`; the `emojis_emoji_char_valid` CHECK constraint applies the same rule to every row it writes.
* **Caller:** Flutter Frontend ([mood_repository.dart](file:///f:/JustUS/Flutter/lib/features/mood/mood_repository.dart)).

---

### `profile_update_display_name(p_display_name text)`
* **SQL Source:** `supabase/schemas/public/functions/profile_update_display_name.sql`
* **Purpose:** Updates only the authenticated caller's `user_profiles.display_name`.
* **Security Context:** `SECURITY INVOKER`, `SET search_path TO 'public'`; the `profiles_update_self` RLS policy keeps the update scoped to the caller's row, and `authenticated` holds the column-level `UPDATE` grant on `display_name` (and `profile_pic_url`) with table-level `UPDATE` revoked.
  - **Execution Grants:** Revoked from `PUBLIC`, `anon`. Granted to `authenticated`, `postgres`, `service_role`.
* **Inputs:** `p_display_name` (`text`).
* **Outputs:** `void`.
* **Tables Touched:** `public.user_profiles` (UPDATE).
* **Execution Conditions:** Resolves the caller with `public.user_current_id()`; a null id raises `API-VALIDATION-003` / SQLSTATE `42501`. Updates `display_name` where `user_id = caller` only; missing profile row is a no-op. No other profile attribute is written by the function (the table's `set_public_user_profiles_updated_at` trigger still stamps `updated_at`).
* **Caller:** none yet; granted to `authenticated` for client display-name updates.
* **Side Effects:** Emits a `user_profiles` UPDATE consumed by realtime handlers.

---

### `profile_complete_onboarding(p_display_name text)`
* **SQL Source:** `supabase/schemas/public/functions/profile_complete_onboarding.sql`
* **Purpose:** Atomically completes the authenticated caller's personal onboarding by updating `user_profiles.display_name` and stamping `profile_onboarding_completed_at` on the same row.
* **Security Context:** `SECURITY INVOKER`, `SET search_path TO 'public'`; the display-name write runs through `public.profile_update_display_name` with the caller's RLS and column-level grant, then `private.profile_stamp_onboarding()` runs as a fixed-path `SECURITY DEFINER` helper for the timestamp write.
  - **Execution Grants:** Revoked from `PUBLIC`, `anon`. Granted to `authenticated`, `postgres`, `service_role`. The helper is revoked from `PUBLIC`/`anon` and granted to `authenticated`, `postgres`, `service_role` (`private` schema `USAGE` to `authenticated`/`service_role`).
* **Inputs:** `p_display_name` (`text`).
* **Outputs:** `void`.
* **Tables Touched:** `public.user_profiles` (UPDATE via `profile_update_display_name`, UPDATE via `private.profile_stamp_onboarding`).
* **Execution Conditions:** Calls `public.profile_update_display_name(p_display_name)`, which resolves the caller with `public.user_current_id()` and raises `API-VALIDATION-003` / SQLSTATE `42501` when null. Then calls `private.profile_stamp_onboarding()`, which resolves `user_current_id()` (raising `API-VALIDATION-003` / `42501` when null) and sets `profile_onboarding_completed_at = COALESCE(profile_onboarding_completed_at, now())` where `user_id = caller` (missing profile row is a no-op). Both writes run in the caller's transaction, so a failure in either rolls back both; repeated completion preserves the original timestamp. No other profile attribute is written by the function (the table's `set_public_user_profiles_updated_at` trigger still stamps `updated_at`). Since `profile_onboarding_completed_at` is outside the client column `UPDATE` grant, direct client `UPDATE`s fail with `42501`.
* **Caller:** none yet; granted to `authenticated` for personal onboarding completion.
* **Side Effects:** Emits up to two `user_profiles` UPDATEs consumed by realtime handlers.

---

### `game_pick_question(p_partnership_id integer, p_locales text[])`
* **SQL Source:** `supabase/schemas/public/functions/game_pick_question.sql`
* **Purpose:** Returns one random `game_question_bank` row for a couple whose `question_code` the couple has not played yet. The one-row result replaces the old client-side "fetch the whole locale catalogue, then filter played codes" path, so the catalogue can grow past the PostgREST 1,000-row cap without hiding questions.
* **Security Context:** `SECURITY INVOKER`, `SET search_path TO 'public'`
  - **Execution Grants:** Revoked from `PUBLIC`, `anon`; granted to `authenticated`, `postgres`, `service_role`.
* **Inputs:** `p_partnership_id` (`integer`), `p_locales` (`text[]`, ordered locale chain).
* **Outputs:** `public.game_question_bank` — one row (`question_code`, `locale`, `text`, `created_at`, `updated_at`), or `NULL` when no unused code remains.
* **Selection Rule:** Rows whose `question_code` already has a `game_questions` row for the partnership are excluded in every locale (`NOT EXISTS`). The remaining rows are ordered by `array_position(p_locales, locale)` (the first locale with an unused code wins), then `random()`; `LIMIT 1`. A locale with no rows or only played codes is skipped, so exhausting the preferred locale falls through to unused codes in the next locale. When no unused code exists in any chained locale, the function returns `NULL`.
* **Execution Condition:** `partnership_is_member(p_partnership_id)` must be true; otherwise the query returns no row. RLS on `game_questions` also limits the played-code lookup to the caller's partnerships.
* **Tables Touched:** `game_question_bank` (READ), `game_questions` (READ), `partnerships` (READ via `partnership_is_member`).
* **Caller:** Flutter Frontend ([game_question_bank_repository.dart](file:///f:/JustUS/Flutter/lib/features/games/game_question_bank_repository.dart)) and `game_get_or_create_question`.

---

### `game_get_or_create_question(p_partnership_id integer, p_locales text[])`
* **SQL Source:** `supabase/schemas/public/functions/game_get_or_create_question.sql`
* **Purpose:** Atomically returns the partnership's active (`status IS DISTINCT FROM 'both_answered'`) `game_questions` row or picks and inserts a new `'pending'` row, preventing concurrent clients from creating two active questions for the same couple.
* **Security Context:** `SECURITY DEFINER`, `SET search_path TO 'public'`
  - **Execution Grants:** Revoked from `PUBLIC`, `anon`; granted to `authenticated`, `postgres`, `service_role`.
* **Inputs:** `p_partnership_id` (`integer`), `p_locales` (`text[]`, ordered locale chain).
* **Outputs:** `jsonb` (`id`, `question_code`, `question`, `status`, `user_id_a`, `user_id_b`, `created`, `has_answered`, `partner_answered`), or `NULL`.
* **Atomicity & Locking:** Acquires `FOR UPDATE` on the `accepted` `partnerships` row for `(p_partnership_id, user_current_id())` before checking `game_questions`; backed by the partial unique index `idx_game_questions_one_active_per_partnership`. If an active row exists, returns it with `created = false` and current answer flags; otherwise calls `game_pick_question(p_partnership_id, p_locales)` and returns `NULL` when it finds no unused code, or randomizes `user_id_a` / `user_id_b`, inserts `'pending'`, and returns `created = true`.
* **Tables Touched:** `partnerships` (READ + `FOR UPDATE`), `game_questions` (READ, INSERT), `game_question_bank` (READ), `game_answers` (READ).
* **Caller:** Flutter Frontend ([game_repository.dart](file:///f:/JustUS/Flutter/lib/features/games/game_repository.dart)).

---

### `partnership_generate_code()`
* **SQL Source:** `supabase/schemas/public/functions/partnership_generate_code.sql`
* **Purpose:** Generates a random 6-character uppercase alphanumeric code and verifies unicity against `user_profiles`.
* **Security Context:** `SECURITY INVOKER`, `SET search_path TO 'public'`
  - **Execution Grants:** Backend-only. Revoked from `PUBLIC`, `anon`, `authenticated`. Granted to `postgres`, `service_role`; `user_create_from_auth()` reaches it as the function owner, so the sign-up trigger is unaffected.
* **Outputs:** `text` (e.g. `'A8F3K9'`).
* **Tables Touched:** `user_profiles` (READ).
* **Caller:** Internal database helper called by `user_create_from_auth()`.

---

### `logs_cleanup(p_days integer DEFAULT 90)`
* **SQL Source:** `supabase/schemas/public/functions/logs_cleanup.sql`
* **Purpose:** Database maintenance. Deletes API access logs, error logs, security events, auth-failure logs, and notification logs older than `p_days` days (default **90**, matching the Node `LOG_RETENTION_DAYS` window).
* **Security Context:** `SECURITY INVOKER`, `SET search_path TO 'public'`
  - **Execution Grants:** Backend-only. Revoked from `PUBLIC`, `anon`, `authenticated`. Granted to `postgres`, `service_role`.
* **Inputs:** `p_days` (default `90`); raises an exception when NULL or `< 1`.
* **Outputs:** `void`.
* **Tables Touched:** `logs_api_access` (DELETE), `logs_api_errors` (DELETE), `logs_security_events` (DELETE), `logs_auth_failures` (DELETE), `logs_notifications` (DELETE).
* **Execution Condition:** `created_at < NOW() - make_interval(days => p_days)`.
* **Caller:** Not `pg_cron`-scheduled. Node.js `retentionJob.js` (`sweepOldLogs`) is the single active retention driver (daily, `LOG_RETENTION_DAYS = 90`); the SQL function may be invoked manually with the same 90-day default.

---

## 3. Database Triggers & System Automation

### Trigger 1: User Sign-Up Automation (`on_auth_user_created`)
* **Event:** `AFTER INSERT ON auth.users`
* **Target Function:** `user_create_from_auth()` (`SECURITY DEFINER`, `SET search_path TO 'public'`)
* **Grants:** Execution REVOKED from `PUBLIC`. Granted to `postgres`, `service_role`.
* **Automated Workflow:**
  1. Inserts new record into `public.users (auth_id, email)` using `NEW.id` and `NEW.email`.
  2. Generates unique 6-character partnership code via `public.partnership_generate_code()`.
  3. Inserts initial profile into `public.user_profiles` setting `display_name` to the trimmed `NEW.raw_user_meta_data->>'username'` (the name sent by the client at sign-up) and falling back to `split_part(email, '@', 1)` when that metadata is missing or blank, plus `partnership_code`.
  4. Fetches ID for role `'user'` from `public.roles`. If missing, inserts default role `'user'`.
  5. Assigns role to user in `public.user_roles (user_id, role_id)`.
* **Side Effects:** Automatically initializes full public profile, partnership code, and RBAC role instantly upon Supabase Auth registration without client interaction.

---

### Trigger 2: Automatic Timestamp Maintenance
* **Event:** `BEFORE UPDATE`
* **Target Function:** `util_set_updated_at()`
* **Applied Tables:** `users`, `user_profiles`, `partnerships`, `user_roles`, `drive_items`.
* **Action:** Automatically updates `NEW.updated_at = NOW()`.

---

### Trigger 3: Game Question Completion (`tr_game_answers_update_question_status`)
* **Event:** `AFTER INSERT OR UPDATE ON public.game_answers`
* **Target Function:** `game_update_question_status()` (`SECURITY DEFINER`, `SET search_path TO 'public'`, returns `trigger`)
* **Grants:** Execution REVOKED from `PUBLIC`, `anon`, `authenticated`. Granted to `postgres`, `service_role` only — PostgreSQL does not check `EXECUTE` when firing a trigger, so no client role requires it.
* **Action:** When `COUNT(game_answers WHERE game_id = NEW.game_id) >= 2`, sets the matching `game_questions.status` to `'both_answered'`.
* **Side Effects:** Moves the `both_answered` transition off the client entirely, so a second player disconnecting before acknowledging no longer leaves the question stuck at `'pending'`. The resulting `game_questions` UPDATE is emitted on the realtime channel and consumed by `handleQuestionUpdate`; the game's answer INSERT and this status UPDATE can land within the same 150 ms burst, which the `GameEventBuffer` FIFO flush replays in delivery order.

---

### Trigger 4: User Identity Immutability (`guard_public_users_identity`)
* **Event:** `BEFORE UPDATE ON public.users`
* **Target Function:** `users_guard_identity()` (`SET search_path TO 'public'`)
* **Grants:** Execution REVOKED from `PUBLIC`, `anon`, `authenticated`. Granted to `postgres`, `service_role`; PostgreSQL does not check `EXECUTE` when firing a trigger.
* **Action:** Raises `API-VALIDATION-015` / SQLSTATE `42501` when a caller other than `postgres` / `service_role` changes `auth_id` or `email`. Other columns (for example `updated_at`) stay writable.
* **Side Effects:** A client can no longer rewrite its `auth_id` (to a random UUID or `NULL`), which would make `public.user_current_id()` return `NULL` and lock the row out of every RLS predicate. Insert-time provisioning by `user_create_from_auth()` is unaffected.

### Trigger 5: Drive Reaction Cursor (`touch_public_drive_items_from_reaction`)
* **Event:** `AFTER INSERT OR UPDATE OR DELETE ON public.drive_item_reactions`
* **Target Function:** `touch_drive_item_from_reaction()` (`SECURITY DEFINER`, `SET search_path TO 'public'`, returns `trigger`)
* **Grants:** Execution REVOKED from `PUBLIC`, `anon`, `authenticated`. Granted to `postgres`, `service_role`; PostgreSQL does not check `EXECUTE` when firing a trigger.
* **Action:** Updates the parent `public.drive_items.updated_at`, choosing `OLD.item_id` on delete and `NEW.item_id` otherwise. The existing `set_public_drive_items_updated_at` trigger sets the final timestamp.
* **Side Effects:** Reaction inserts, emoji changes and deletes move the drive sync cursor, so `drive_change_probe().max_updated_at` and the `updated_at` incremental query see a reaction made while the app was closed. The update runs as the function owner because clients no longer hold `UPDATE` on `drive_items`; a cascade delete from the parent finds no row and is a no-op.

---

## Non-Obvious Database-Side Behaviors

1. **Automatic Partner Code Assignment:**
   - The application client never generates partnership codes. Code generation happens entirely inside PostgreSQL via MD5 random substring loop on user sign-up.

2. **Cascade Deletions:**
   - Deleting a user in `public.users` cascades to `user_profiles`, `user_roles`, `user_devices`, `partnerships`, `moods`, `favorites`, `game_answers`, `drive_item_reactions`, and `logs_notifications` (`logs_auth_failures` uses `ON DELETE SET NULL`).

3. **View Security Invoker Policy Resolution:**
   - Views `v_active_partnership`, `v_drive_active_items` and `v_drive_deleted_items` enforce `security_invoker = true`. If a policy on `partnerships` or `drive_items` changes, view output immediately reflects the modified RLS restriction without rebuilding the view definition.

4. **Change probes split the timestamp and count semantics under soft deletion:**
   - `drive_change_probe()` takes `max(drive_items.updated_at)` over every row of the caller's accepted partnership, tombstones included, so a soft delete is visible to the incremental cursor; its `item_count` is `count(*) FILTER (WHERE deleted_at IS NULL)`, matching `v_drive_active_items`.
   - `favorites_change_probe()` filters both aggregates to favorites whose `drive_items.deleted_at IS NULL`: `max(favorites.created_at)` and the count describe only the active favorites list, so a favorite on a tombstone contributes neither timestamp nor total. Both probes stay `STABLE SECURITY INVOKER` with the same signature and grants.

5. **Function ACLs are pinned in each function's schema file:**
   - `default_privileges.sql` revokes the global `PUBLIC` EXECUTE default from `postgres` and grants `EXECUTE` only to `service_role` in `public`, so a new function starts with no client access. Each function file still revokes `PUBLIC`/`anon` and grants its intended roles explicitly; the default is defence in depth, and apply order is never the control.

---

## Implementation Status

- **Automated Sign-Up Trigger (`user_create_from_auth`):** **100% IMPLEMENTED**
- **Game Completion Trigger (`game_update_question_status`):** **100% IMPLEMENTED**
- **Drive Reaction Cursor Trigger (`touch_drive_item_from_reaction`):** **100% IMPLEMENTED**
- **Security Invoker Views (`v_active_partnership`, `v_drive_active_items`, `v_drive_deleted_items`):** **100% IMPLEMENTED**
- **RPC Stored Procedures & Validation:** **100% IMPLEMENTED**
- **Log Cleanup (`logs_cleanup(p_days)`):** **IMPLEMENTED** (parameterized, `DEFAULT 90`; not `pg_cron`-scheduled — Node `retentionJob.js` is the single active driver)
