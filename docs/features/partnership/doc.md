# Partnership System - JustUS

## Overview

This document provides a reverse-engineered analysis of the **Partnership Subsystem** in the JustUS application. It traces the full lifecycles, data flows, state transitions, validation logic, database objects, API boundaries, and real-time synchronization loops for partner linking.

The partnership subsystem is the foundation of the JustUS platform: it links two users together in a 1:1 relationship, enabling shared features such as mood updates, bucket list items, joint memory drive files, and interactive couple games.

---

## Architecture & Component Mapping

The partnership architecture spans three main layers:

```
┌─────────────────────────────────────────────────────────────────────────┐
│                          FLUTTER FRONTEND LAYER                         │
│  PartnerScreen • PartnerInviteDialog • PartnerState • AuthState          │
│  PartnershipRepository • RealtimeSyncService • SplashScreen               │
└────────────────────┬───────────────────────────────▲────────────────────┘
                     │                               │
       REST API /    │                               │ Supabase Realtime
       Supabase SDK  │                               │ Postgres Changes
                     ▼                               │ (table: partnerships)
┌───────────────────────────────────────┐            │
│          NODE.JS / EXPRESS API        │            │
│  POST /api/v1/auth/invite             │            │
│  (validate; partnership_request RPC)  │            │
│  POST /api/v1/auth/invite-user        │            │
│  (Resend HTTP invite, no Auth)        │            │
└────────────────────┬──────────────────┘            │
                     │ Service Role /                │
                     │ RPC Delegation                │
                     ▼                               │
┌────────────────────────────────────────────────────┴────────────────────┐
│                             SUPABASE LAYER                              │
│  Tables: public.partnerships, public.users, public.user_profiles        │
│  View: v_active_partnership (security_invoker = true)                   │
│  RPCs: partnership_request, partnership_accept, partnership_cancel_*    │
│  Triggers: user_create_from_auth, guard_public_partnerships_status      │
└─────────────────────────────────────────────────────────────────────────┘
```

### Component Roles

1. **Flutter Frontend**:
   - [partner_screen.dart](file:///f:/JustUS/Flutter/lib/features/partnership/screens/partner_screen.dart): UI rendering for personal partnership code, partner card, pending received requests, pending sent requests, add partner action, and the "your partner doesn't have JustUS yet? Send an invitation." entry point.
   - [partner_state.dart](file:///f:/JustUS/Flutter/lib/features/partnership/partner_state.dart): State manager for fetching partnership data, sending/accepting/rejecting requests, performing optimistic state updates, and completing couple onboarding (`completeCoupleOnboarding`, which clears the partnership cache, calls the RPC and refetches the partnership on success).
   - [couple_onboarding_screen.dart](file:///f:/JustUS/Flutter/lib/features/onboarding/screens/couple_onboarding_screen.dart): Couple Onboarding screen (45.21): shows both member names/photos (empty `VPAvatar` when missing), prefills shared `couple_emojis`/`anniversary_date`, shows the partner-completed notice only when the partner timestamp is non-null, and confirms via `PartnerState.completeCoupleOnboarding` -> `partnership_complete_onboarding`.
   - [partner_invite_dialog.dart](file:///f:/JustUS/Flutter/lib/features/partnership/widgets/partner_invite_dialog.dart): email + 6-char code pairing request. [partner_invite_email_dialog.dart](file:///f:/JustUS/Flutter/lib/features/partnership/widgets/partner_invite_email_dialog.dart): account-only email invite (download + autonomous registration, no Auth account).
   - [partnership_repository.dart](file:///f:/JustUS/Flutter/lib/features/partnership/partnership_repository.dart): Network client interacting with Supabase client (direct query on `v_active_partnership`, `partnership_get_pending_invitations` RPC, `partnership_accept` RPC, `partnership_reject` RPC for rejection, cancellation RPCs) and Node Express API (`_api.inviteUser`, `_api.inviteUnregisteredPartner`, `_api.acceptPartnershipCancellation`).
   - [auth_state.dart](file:///f:/JustUS/Flutter/lib/features/auth/auth_state.dart): `AuthState.invitePartner(email, code)` (pairing request) and `AuthState.inviteUnregisteredPartner(email)` (plain email invite; no Auth account, no redirect).
   - [partnership_models.dart](file:///f:/JustUS/Flutter/lib/features/partnership/partnership_models.dart): Data models `PartnershipResponse` (including the two individual couple onboarding timestamps `coupleOnboardingUser1CompletedAt`/`coupleOnboardingUser2CompletedAt` alongside `userIdA`/`userIdB`, partner info, anniversary and emojis), `PendingRequests`, and `PartnershipInvitation`.
   - [refetch_realtime_handler.dart](file:///f:/JustUS/Flutter/lib/core/realtime/refetch_realtime_handler.dart): `RefetchRealtimeHandler` (unified debounced-refetch strategy) subscribes to Postgres change events on `public.partnerships` (and `user_profiles`), debounces 150 ms, invalidates `BaseRepository` cache, and updates `PartnerState` / `AuthState` / `ProfileState`. Wired by `RealtimeSyncService` (`lib/core/realtime/realtime_sync_service.dart`) with an `isRelevant` predicate + `refetch` closure.

2. **Backend API (Node.js / Express)**:
   - [auth.controller.js](file:///f:/JustUS/Backend/features/auth/auth.controller.js): `invitePartnerController` resolves recipient email + partnership code via `resolveRequestedPartnerOrNull`, checks self-invitation, and calls `adminSupabase.rpc('partnership_request')`. `inviteUserController` rejects case-insensitive matches in `public.users` with `API-VALIDATION-002` before sending a plain invite email via `sendPartnerInviteEmail()` (Resend HTTP API, informational `/auth/invite` link); lookup failures return `DB-READ-001`, and the handler never touches Supabase Auth.
   - [auth.schemas.js](file:///f:/JustUS/Backend/features/auth/auth.schemas.js): Zod schemas `inviteSchema` (email format + 6-character partnership code) and `inviteUserSchema` (`email` only).
   - [partnershipUtils.js](file:///f:/JustUS/Backend/utils/misc/partnershipUtils.js): Single source of truth for backend partnership lookups — `getPartnerId()`, `getCancellationPartnerId()`, `getPartnershipId()`, `getPartnershipById()`, `isPartnershipParticipant()` and `isPartnershipMember()`. Database read errors surface as `DB-READ-001` (`assertDbSuccess`) instead of being returned as "no partner"/"not found"; only a genuinely missing row returns `null`. No other backend module queries `public.partnerships` directly; `partnership.service.js` validates cancellation acceptance through these helpers.

3. **Database Layer (Supabase / PostgreSQL)**:
   - `public.partnerships`: Main database table storing pair relationships with columns `id`, `user_id_1`, `user_id_2`, `status`, `anniversary_date`, `couple_emojis` (`text NOT NULL DEFAULT '❤️'`), `created_at`, `updated_at`, plus the cancellation state fields `cancel_requested_by`, `cancel_expires_at`, `cancel_declined_at` and the individual couple onboarding timestamps `couple_onboarding_user_1_completed_at` / `couple_onboarding_user_2_completed_at` (`timestamp with time zone NULL DEFAULT NULL`, tied to `user_id_1` / `user_id_2` and removed with the row). Table-level `UPDATE` is revoked from `anon`/`authenticated`; `authenticated` holds column-level `UPDATE` only on `status`, `anniversary_date`, `couple_emojis`, `cancel_requested_by`, `cancel_expires_at` and `cancel_declined_at`, so the onboarding timestamps, membership ids, `created_at` and `updated_at` are not client-writable. The cancellation fields are constrained (`status IN ('pending', 'accepted', 'cancelled')`, requester must be a member, requester and expiry set only while `cancelled`), and the `guard_public_partnerships_status` trigger enforces the request/revert transition whitelist (`API-VALIDATION-010` / `-011` / `-012` / `-013` / `-014`) with the cancellation fields read-only outside those transitions. An accepted-to-cancelled transition enforces the 24h decline cooldown and requires `cancel_expires_at` to be after the current time and no more than 7 days ahead. `partnership_request_cancel(p_partnership_id)` writes a request for either member, subject to the 24h cooldown, `partnership_cancel_revert(p_partnership_id)` restores the row for either member, and `partnership_expire_cancellations()` reverts every expired request (service-role/backend only); `partnership_get_cancellation()` is the scoped read for the PartnerScreen cancellation state, with lazy expiry.
   - `public.user_profiles`: Stores user profile metadata including unique `partnership_code`; table-level `UPDATE` is revoked from `anon`/`authenticated`, `authenticated` holds column-level `UPDATE` only on `display_name` and `profile_pic_url`, and the personal onboarding timestamp is stamped only by the onboarding RPC's fixed-path `SECURITY DEFINER` helper `private.profile_stamp_onboarding()`.
   - `public.moods`: Mood rows carry `partnership_id` (`FK -> public.partnerships(id) ON DELETE CASCADE`, indexed). The table is read-only for clients (`SELECT` for `authenticated`; the `moods_related_access` policy returns own rows and the accepted partner's shared rows). `mood_set` is `SECURITY DEFINER` and writes the caller's `accepted` partnership (NULL when the caller has none), so a client cannot attach a mood to another pair. Historical NULL moods are never joined to a later partnership, so they stay private to their owner. The table was empty at rollout, so no backfill was needed.
   - `v_active_partnership`: PostgreSQL view returning the accepted partner's profile details (`partner_id`, `partner_display_name`, `partner_profile_pic_url`), the shared `couple_emojis`, the member ids (`user_id_a`, `user_id_b`) and both individual couple onboarding timestamps (`couple_onboarding_user_1_completed_at`, `couple_onboarding_user_2_completed_at`).
   - Stored Procedures: `partnership_request(partner_email, partner_code, override_sender_id)`, `partnership_accept(p_partnership_id)`, `partnership_request_cancel(p_partnership_id)`, `partnership_cancel_revert(p_partnership_id)`, `partnership_expire_cancellations()`, `partnership_get_cancellation()`, `partnership_get_cancellation_partner(p_user_id)`, `partnership_cancel_accept(p_partnership_id, p_actor_id)`, `partnership_update_couple_emojis(p_partnership_id, p_couple_emojis)`, `partnership_update_anniversary_date(p_partnership_id, p_anniversary_date)`, `partnership_complete_onboarding(p_partnership_id, p_couple_emojis, p_anniversary_date)`, and `partnership_get_pending_invitations()` (non-expired pending-request identity for the caller only).

---

## Partnership State Machine & Transitions

### Partnership States

The partnership subsystem defines four logical states per user:

| State | Status Column | Description |
|---|---|---|
| **None** | `none` (or no row) | User has no active partnership and no pending invitations (sent or received). |
| **Pending** | `pending` | A partnership request has been created in `public.partnerships` with `status = 'pending'`, waiting for acceptance or rejection. |
| **Accepted** | `accepted` | An active partnership is established (`status = 'accepted'`). Both users are linked. |
| **Cancelled** | `cancelled` | One member asked to end the pair. Both are frozen out of couple features until reverts/declines/expiry return the row to `accepted`, or the partner accepts and the row (with the couple data) is deleted. |

### State Transition Diagram

```
                ┌────────────────────────────────────────┐
                │                  NONE                  │
                └───────────────────┬────────────────────┘
                                    │
                                    │ Send Request (partnership_request RPC)
                                    ▼
                ┌────────────────────────────────────────┐
                │                PENDING                 │
                └───────┬────────────────────────┬───────┘
                        │                        │
  Reject Request        │                        │ Accept Request
  (partnership_reject)  │                        │ (partnership_accept RPC)
                        ▼                        ▼
                ┌───────────────┐        ┌───────────────┐
                │     NONE      │        │   ACCEPTED    │
                └───────────────┘        └───────────────┘
```

An `accepted` pair can additionally move to `cancelled` (see §6–§8): a member requests it, the pair returns to `accepted` on restore/decline/expiry, and the row plus couple data are deleted when the other member accepts.

### Transition & Invariant Rules

1. **Request Initiation**:
   - **Who can initiate**: Any authenticated user who does not already have a pending, accepted or cancelled partnership.
   - **Self-Invitation Prevention**: A user who names their own email + code is rejected by the backend controller ([auth.controller.js:210](file:///f:/JustUS/Backend/features/auth/auth.controller.js#L210)) with `API-VALIDATION-006`; the same code is raised by the `partnership_request` RPC guard for any direct caller. The client localizes it via `ErrorCodes.userMessage`.
   - **Duplicate Requests**: Prevented by checking existing non-expired `pending`, `accepted` and `cancelled` records for the sender in `partnership_request` RPC (raises `API-VALIDATION-004`), so a member whose partnership is frozen by a cancellation request cannot start a new pairing until it is restored or expires. The RPC deletes the caller's `pending` rows older than 30 days first. The purge/check/insert sequence runs behind a transaction-scoped advisory lock keyed on the sender, so two concurrent requests from the same sender cannot both commit: the second blocks until the first commits and then raises `API-VALIDATION-004`.
   - **Recipient Availability**: The same RPC also rejects a request whose *recipient* already holds an `accepted` or `cancelled` row (`API-VALIDATION-004`), so an unpaired user cannot send a phantom invitation to someone who could never accept it. Recipient `pending` rows are deliberately allowed: receiving several invitations at once is legitimate.
   - **Recipient Matching**: Initiator must provide **both** the target email (matched case-insensitively, surrounding whitespace ignored) and the exact 6-character `partnership_code` (case-insensitive, trimmed); a mismatch raises `API-VALIDATION-005`.

2. **Rejection Handling**:
   - When a user rejects an incoming request or withdraws a sent one, Flutter invokes `partnership_reject(p_partnership_id)` ([partnership_repository.dart:119](file:///f:/JustUS/Flutter/lib/features/partnership/partnership_repository.dart#L119)). The RPC deletes a row only where the caller is a member and `status = 'pending'`, and the `partnerships_delete_own` policy enforces the same `status = 'pending'` condition on a raw `DELETE`.
   - The row is permanently removed from the database. The system transitions back to the **None** state.

3. **Acceptance Handling**:
   - When a recipient accepts a request, Flutter invokes PostgreSQL stored procedure `partnership_accept(p_partnership_id)` ([partnership_repository.dart:97](file:///f:/JustUS/Flutter/lib/features/partnership/partnership_repository.dart#L97)).
   - The RPC updates `public.partnerships`:
     - Sets `status = 'accepted'`.
     - Sets `anniversary_date = CURRENT_DATE`.
     - Updates `updated_at = CURRENT_TIMESTAMP`.
   - The system transitions to the **Accepted** state.

4. **Multiple Active Partnerships**:
   - **NOT PERMITTED**. The system architecture enforces a strict 1:1 pairing constraint. Both `partnership_accept` and the `guard_public_partnerships_status` trigger refuse a request whose sender or recipient already holds another `accepted` or `cancelled` row (`API-VALIDATION-012`), and the per-member advisory lock behind that check serializes concurrent acceptances so two simultaneous invitations for one user cannot both be accepted. The database view `v_active_partnership` and application logic treat partnership as a single 1:1 relationship.

5. **`v_active_partnership` Resolution Logic**:
   - The view filters `public.partnerships` where the querying user is either `user_id_1` or `user_id_2` and `status = 'accepted'`.
   - It returns the partner's profile (`partner_id`, `partner_display_name`, `partner_profile_pic_url`), both member ids (`user_id_a`, `user_id_b`) and the two individual couple onboarding timestamps (`couple_onboarding_user_1_completed_at` for `user_id_1`, `couple_onboarding_user_2_completed_at` for `user_id_2`). The partner's `users` row is not read: `partner_id` is derived from `user_id_1`/`user_id_2` and joined directly to `user_profiles`.
   - Pending invitations are **not** part of this view. They are fetched separately through the scoped `partnership_get_pending_invitations()` RPC, which returns only the caller's non-expired pending rows.

6. **Invitation Expiry**:
   - A `pending` request expires 30 days after `created_at`. `partnership_get_pending_invitations()` omits expired rows and `partnership_accept()` cannot promote them.
   - The backend retention job (`sweepExpiredInvitations`, on startup and every 6 hours) permanently deletes pending rows older than 30 days; no push is sent.
   - `partnership_request()` purges the caller's expired pending rows before its duplicate check, so an expired invitation neither blocks a new request nor collides with a re-invite to the same person.

---

## Partnership Code Specification & Security

Each user profile automatically receives a unique **Partnership Code** upon registration.

### Properties & Constraints

- **Length**: Exactly 6 characters ([auth.schemas.js:25](file:///f:/JustUS/Backend/features/auth/auth.schemas.js#L25)).
- **Allowed Characters**: Upper-case alphanumeric strings (e.g., `ABC123`).
- **Generation**: Created automatically inside database trigger `user_create_from_auth()` on user profile creation.
- **Uniqueness**: Enforced at the database schema level by a `UNIQUE` constraint on `user_profiles.partnership_code` ([user_profiles.sql:8](file:///f:/JustUS/supabase/schemas/public/tables/user_profiles.sql#L8)).
- **Expiration & Reuse**: The code is static and tied permanently to the `user_profiles` record. It does not expire and cannot be changed or reused by another user.
- **Brute-Force Resistance**:
  - A partnership code alone is insufficient to send a request.
  - The request payload requires **both** `email` AND `partnershipCode`.
   - In `auth.controller.js`, `resolveRequestedPartnerOrNull` queries `users` by email and `user_profiles` by `partnership_code` through the backend's `service_role` client (RLS-bypassing). If either fails to match, the request fails silently or returns null, preventing code enumeration attacks. Direct `authenticated` access to `public.users` is self-only, so this lookup is not possible from the client.

---

## Email Policy: Account Invites by Email, Pairing Requests In-App

The partnership feature uses two distinct channels, by design:

| Layer | Component | Capability | Actual Implementation |
|---|---|---|---|
| **Flutter Frontend** | `PartnershipRepository.inviteUser()` / `PartnerInviteDialog` | Ask an existing account to connect | HTTP POST to `/api/v1/auth/invite` (email + 6-char code), signed |
| **Flutter Frontend** | `PartnershipRepository.inviteUnregisteredPartner()` / `PartnerInviteEmailDialog` | Invite a partner who has no account yet | HTTP POST to `/api/v1/auth/invite-user` (email only), signed |
| **Backend API** | `POST /api/v1/auth/invite` | Create the pending pairing request | Validates input, resolves user in DB, invokes RPC `partnership_request`; **no email** |
| **Backend API** | `POST /api/v1/auth/invite-user` | Send the download/registration invite | Rejects existing `public.users` emails (`API-VALIDATION-002`); otherwise calls Resend; no Auth account is created |
| **Supabase** | `partnership_request` RPC | Database request creation | Inserts row into `public.partnerships` with `status = 'pending'` |

> [!IMPORTANT]
> **Decision (2026-10-12, invite reworked 2026-11-04)**: pairing requests never send an email. Every pairing request requires the recipient to already have a JustUS account (email + 6-char code), so the request itself is delivered in-app: the recipient sees it on `PartnerScreen` and is notified by push. The only partnership-related email is the plain **invite email**, sent by `/api/v1/auth/invite-user` to someone who has no account yet. It only asks them to download JustUS and register autonomously (password + confirmation email), and creates no Auth account or session. No `partnerships` row is written; the pairing still happens through email + code once the invitee registers.

### The invite email (`POST /api/v1/auth/invite-user`)

- **Middleware chain**: `authenticated()` → `limited(inviteUserRateLimit)` (10/IP, 5/user per window) → `signed("auth-invite-user")` → `validated({ body: inviteUserSchema })`.
- **Request body**: `{ email }` only. No `redirectTo`: there is no GoTrue link, so no redirect allow-list entry is involved.
- **Account check**: before dispatch, the backend looks up an exact case-insensitive email match in `public.users`. An existing account returns `409 API-VALIDATION-002` so the sender can use the email + 6-character partnership code flow; a database error returns `500 DB-READ-001` and prevents dispatch.
- **Dispatch**: `sendPartnerInviteEmail()` POSTs to the Resend API (`https://api.resend.com/emails`) from `JustUS <team@mail.justus.serverfede.eu>`, with a link to `${APP_URL}/auth/invite`.
- **Success**: `200 { success: true }` after Resend accepted the email.
- **Failure**: a missing `RESEND_API_KEY` becomes `500 SYS-FAIL-001`; a non-2xx Resend response becomes `500 API-FAIL-001`.
- **No Auth side effects**: no `auth.users` row is created or confirmed, no session is issued, and opening the email on any device does nothing. The account is created only by the invitee's own `signUp` in the app.
- **Template**: `Backend/templates/inviteEmail.js` (plain transactional HTML, Italian copy). Auth templates remain hosted by the Supabase project (see `docs/audits/email.md`).

---

## Functional Behavior & User Flow

### 1. Sending a Request
- **User Action**: User opens `PartnerInviteDialog`, enters the partner's email and 6-character code, and taps "Send".
- **Validation**: Client validates inputs are non-empty (`partner_fillAllFields`). Backend validates schema (`email`, `partnershipCode.length(6)`).
- **Execution**: Calls `POST /api/v1/auth/invite` -> Backend checks `resolveRequestedPartnerOrNull` -> Checks self-invitation -> Calls `adminSupabase.rpc('partnership_request')`.
- **UI Update**: Flutter receives the success response; `AuthState.invitePartner` refreshes the sent-invitations list (`fetchSentInvitations`), sets the confirmation message (`partner_inviteSuccess`), and the dialog pops. The global `AuthMessageHost` listener in `MaterialApp.builder` renders the message, so it survives the dialog's pop.

### 2. Receiving & Viewing Requests
- **Data Source**: `PartnershipRepository.getPendingInvitations()` calls the `partnership_get_pending_invitations()` RPC, which returns only the caller's pending rows created within the last 30 days (`invitation_id`, `partner_id`, `partner_display_name`, `is_received`). Expired invitations are omitted and deleted by the retention job. No direct read of the counterpart's `users`/`user_profiles` row occurs.
- **UI Element**: `PartnerScreen` renders `_buildInvitationsList` with `receivedInvitations` and `sentInvitations`.
- **Item Cards**: Display partner display name and timestamp. Provides "Accept" (Check icon) and "Reject" (Close icon) buttons.

### 3. Accepting a Request
- **User Action**: User taps "Accept" on a received invitation tile.
- **Execution**: Calls `AuthState.acceptInvitation(invite.id)` -> Invokes `PartnershipRepository.acceptPartnerRequest(invite.id)` -> Runs Supabase RPC `partnership_accept(p_partnership_id = invite.id)`.
- **Side Effects**:
  - Triggers asynchronous partner push notification (`notifyPartnerOnce`, key `requestAccepted`).
  - Calls `fetchPartnership()` and `ProfileState.loadProfile(force: true)`.
  - Calls `StorageService.savePartner` to store partner ID and username locally.
  - Routes through the post-auth resolver (`Personal`/`Couple` onboarding when incomplete, `MainShell` only when complete).

### 4. Rejecting a Request
- **User Action**: User taps "Decline" or "Cancel Request".
- **Execution**: Calls `AuthState.rejectInvitation(invite.id)` -> Runs `PartnershipRepository.rejectPartnerRequest(invite.id)` -> Calls RPC `partnership_reject(p_partnership_id = invite.id)`, deleting a pending row where the caller is a member (either sender or recipient).
- **UI Update**: Pending invitation is removed from local list. (Direct `DELETE` from Flutter is not used; the flow goes through the `partnership_reject` RPC.)

### 5. Inviting a Partner Who Has No Account
- **Entry Point**: `PartnerScreen` shows "Il tuo partner non ha ancora JustUS? Invia un invito." (`partner_inviteEmailPrompt`) whenever the caller has no partner.
- **User Action**: Opens `PartnerInviteEmailDialog`, enters the partner's email, taps "Send".
- **Execution**: `AuthState.inviteUnregisteredPartner(email)` -> `PartnershipRepository.inviteUnregisteredPartner(email)` -> `POST /api/v1/auth/invite-user` -> case-insensitive account lookup in `public.users` -> `sendPartnerInviteEmail()` (Resend HTTP API) only when no account exists.
- **Side Effects**: the partner receives a plain email asking them to download JustUS and register autonomously; **no** Auth account is created or confirmed, and no `partnerships` row is written.
- **Error**: an existing account returns `409 API-VALIDATION-002`, which the dialog displays in the current locale with instructions to use the 6-character partnership code. Lookup failures return `500 DB-READ-001` without dispatch; config failures return `500 SYS-FAIL-001`, and a failed Resend dispatch returns `500 API-FAIL-001`.

### 6. Partnership Cancellation (Flutter)
- **Model**: `PartnershipCancellation` (`partnership_repository.dart` / `partnership_models.dart`) carries `partnershipId`, `partnerId`, `partnerDisplayName`, `partnerProfilePicUrl` and `requestedByMe`, mapped from `partnership_get_cancellation()`.
- **Repository**: `PartnershipRepository.requestCancellation(id)` -> `partnership_request_cancel` + fire-and-forget `cancellationRequested` push; `revertCancellation(id)` -> `partnership_cancel_revert` + `cancellationDeclined` push; `acceptCancellation(id)` -> signed `POST /api/v1/partnership/cancel/accept` (`ApiService.acceptPartnershipCancellation`, `requireSignature: true`); `getCancellation()` -> `partnership_get_cancellation` (the only call that exposes the cancelled state, because `v_active_partnership`/`AuthState.hasPartner` stay empty while cancelled). Every mutation clears the static `_activePartnershipFuture` cache before calling the server.
- **State**: `PartnerState` holds `PartnershipCancellation? cancellation`, fetches it after `getPartnership()` in both `fetchPartnership()` and `refreshFromRealtime()`, and clears it when the read returns no row. A cancelled row must not populate `partner`/`partnershipInfo` as an active pair.
- **Reconciliation**: `acceptCancellation` treats the deletion as successful only when the read finds no cancellation *and* no accepted partner; an expired request (row back to `accepted`) keeps the original `API-VALIDATION-014` error instead of the "ended" copy. The screen refreshes `AuthState` on that path as well.
- **Realtime**: `isRelevantPartnership` accepts sparse DELETE payloads (PK-only under the default replica identity), and a delete that removes a known cancellation routes to `PartnerScreen` through `ErrorHandler.navigatorKey` so it also works above pushed routes. `RealtimeSyncScope.resolveRealtimeIdentity()` keeps the realtime identity on `cancellation.partnershipId`/`partnerId` while the pair is hidden, so the decline (`UPDATE` back to `accepted`) or accept (`DELETE`) is still delivered to both devices.

### 7. Requesting Cancellation from Profile
- **Entry point**: `ProfileScreen` renders a danger-styled `InkWell` tile (`Icons.heart_broken_outlined`, `profile_cancelRequest`) above the logout tile, only when `AuthState.hasPartner` is true. It is not debug-gated.
- **Confirmation**: a simple `VPDialog` (`profile_cancelRequestTitle` / `profile_cancelRequestContent` / `profile_cancelRequestConfirm`) explaining that the partner must approve and the pair is paused until then; no type-to-confirm.
- **Execution**: `PartnerState.requestCancellation(partnershipId)` -> `partnership_request_cancel`. On success the repository sends the `cancellationRequested` push, then the screen clears the partnership cache, refreshes `AuthState` + `PartnerState` (the no-partner refresh also clears cached partner storage), shows `profile_cancelRequestSent` and `pushReplacementNamed(AppRoutes.partner)`.
- **Failure**: the mapped error (including the 24h `API-VALIDATION-013` cooldown) is shown and the user stays on Profile.

### 8. PartnerScreen Cancellation States
- **Requested by me**: a waiting card (`partner_cancellationWaiting(partnerName)`, no countdown or expiry date) plus a plain `partner_restorePartnership` button. The personal-code card, "Connect a partner" and both invitation lists are hidden. Restore calls `revertCancellation`, refreshes both states, and continues through `AuthNavigationUtils.determinePostAuthRouteName` with the pair `accepted` (Personal/Couple onboarding when incomplete, `MainShell` only when complete; resolver errors fall back without onboarding).
- **Requested by partner**: the reusable `InvitationTile` (`partner_cancellationRequested(partnerName)` / `partner_cancellationSubtitle`) with accept and decline actions; its optional title, subtitle, leading icon, tooltips and per-action visibility default to the normal invitation copy, so existing invitation cards are unchanged. Decline calls `revertCancellation`, refreshes both states, and continues through the same post-auth resolver (Personal/Couple onboarding when incomplete, `MainShell` only when complete); the trigger records `cancel_declined_at`.
- **Accept**: a simple confirmation (`partner_cancellationEndTitle` / `partner_cancellationEndContent`) followed by `PartnerState.acceptCancellation` (the signed backend endpoint). On success (or a lost response whose row is gone) the screen shows `partner_cancellationEnded` and the empty PartnerScreen, so the user can pair again. If the request is still present, the error is shown and the state stays cancelled. There is no server tombstone: the ended copy is local to the session.
- **Requester cannot accept**: only the `requestedByMe == false` branch renders accept/decline; this mirrors `partnership_cancel_accept` rejecting the requester.
- **Logout** stays available in the footer while cancelled, and lazy expiry refreshes the same screen back to the accepted/normal state.

### 9. Cancellation Lifecycle & Acceptance Endpoint
- **Freeze**: while a row is `cancelled`, `partnership_is_member()` requires `status = 'accepted'`, so both members lose access to every couple feature and the couple's data. A frozen member cannot start a new pairing (`partnership_request` treats `cancelled` like `accepted` for the sender) or accept a different invitation (`partnership_accept` rejects it with `API-VALIDATION-012`), and an old invitation they sent cannot be accepted by its recipient either. Logout, app close and restart change nothing.
- **Request**: one cancellation request per partnership, created by either member. It stores `cancel_requested_by = caller` and `cancel_expires_at = now() + 7 days`; the partner receives the `cancellationRequested` push and the requester waits on `PartnerScreen`. No data is deleted on request, restore/decline, expiry, logout or app close — only acceptance deletes.
- **Restore / decline**: either member may revert a non-expired request to `accepted`, clearing both cancel fields. A non-requester revert is a decline and records `cancel_declined_at`; the requester can re-request immediately, while a declined pair must wait 24 hours (`API-VALIDATION-013`).
- **Expiry**: after 7 days the row returns to `accepted` with no grace window — acceptance at that point is rejected and the request is reverted. Expiry is silent (no push) and runs both in the 6-hourly `sweepExpiredCancellations()` retention job and lazily inside `partnership_get_cancellation()`. The UI shows no expiry date or countdown.
- **Acceptance**: only the member who did not request the cancellation may accept, before `cancel_expires_at`. The client calls the signed `POST /api/v1/partnership/cancel/accept` endpoint (`authenticated()` -> `limited(cancelRateLimit)` -> `signed("partnership-cancel-accept")` -> `validated({ body: { partnershipId } })`, `requireSignature: true` in Flutter). The service loads the row through `getPartnershipById()` (service_role), rejects a non-cancelled row, a non-member or the requester (`API-VALIDATION-012`), and on an expired request runs `partnership_expire_cancellations()` then returns `API-VALIDATION-014`. Otherwise it calls `partnership_cancel_accept(partnershipId, profileId)` with the caller's internal `users.id` (`req.user.profileId`, never the Supabase auth UUID), deletes `uploads/{partnershipId}/` from R2 (never `profile/{uid}/`), sends the `cancellationAccepted` push to the requester and returns `{ success: true }`. R2 failures are logged and do not roll back the database delete; the orphan sweep removes leftovers.
- **What acceptance deletes**: the partnership row cascades `drive_items` (with favourites and reactions), `bucket_items`, `game_questions` (with answers), `missyou` and `moods`. There is no tombstone and no restore. Unrelated pending invitations for either user are not touched, and profile pictures plus non-partnership objects are kept.
- **In-flight uploads**: only `media-complete` may finish a file whose signed URL was issued while the pair was `accepted`; if the row is now `cancelled` it resolves the cancelled partnership's id through `getPartnershipId()` and inserts the drive item against it. The item is cascade-deleted if the partner accepts and kept if they decline. `createUploadUrl` stays accepted-only, so no new upload can start while cancelled; if the row is already gone, completion fails normally and the object is reclaimed by the orphan sweep. The presigned-URL lifetime bounds how long this in-flight exception can apply; the `cancellationRequested` push resolves the recipient separately through `getCancellationPartnerId()`.
- **Notifications**: `cancellationRequested` is sent by the requester's client to the partner, `cancellationDeclined` by the client after a revert to the other member, and `cancellationAccepted` by the backend endpoint to the requester. Expiry sends nothing. Notification taps add no new tab: the app opens its normal destination — `PartnerScreen` while the row is cancelled or after acceptance (no active partner), or the post-auth resolver destination after a decline or restore (Personal/Couple onboarding when incomplete, `MainShell` only when complete) — and a cold start follows the same resolver routing.

### 10. Shared Couple Emoji

- **Field**: `public.partnerships.couple_emojis` (`text NOT NULL DEFAULT '❤️'`) stores one shared emoji for the pair; it is exposed to clients through `v_active_partnership.couple_emojis`.
- **Ownership**: `ProfileState.coupleEmojis` is the single in-memory owner (default `❤️`). `ProfileScreen` shows it in the connection header and in the "Couple emoji" setting tile, and `HomepageScreen` renders it in the link node between the avatars.
- **Editing**: the Profile setting opens the reusable `EmojiPickerSheet`; a pick calls `ProfileState.updateCoupleEmojis`, which writes through the `partnership_update_couple_emojis` RPC on the active partnership via `PartnershipRepository.updateCoupleEmojis`, updates the in-memory value and persists the partnership-scoped cache.
- **Realtime**: a `partnerships` event (or a full refresh) runs `PartnerState.refreshFromRealtime()`, `AuthState.refreshPartnershipFromRealtime()` and `ProfileState.refreshFromRealtime()`, which re-read the active partnership and apply the updated `PartnershipResponse`, anniversary date and `couple_emojis` + cache on both devices. If the partnership is gone, `ProfileState` first checks `partnership_get_cancellation`: a pending cancellation or a failed read keeps the current values, and only a gone row with no cancellation resets the emoji to `❤️` and clears the anniversary.
- **Cache & splash**: `StorageService.saveCoupleEmojis(partnershipId, emojis)` stores the value together with its partnership id; `getCoupleEmojis(partnershipId)` returns `null` on a mismatch. `SplashScreen` reads it in parallel with auth to paint the hero emoji immediately and falls back to `❤️` when no valid cache exists, so the splash never waits for Supabase.

### 11. Couple Onboarding Screen (45.21)

- **Entry**: `CoupleOnboardingScreen` receives a `PartnershipResponse` (or falls back to `PartnerState.partnershipInfo`) and listens to `PartnerState`, so a realtime-refreshed partnership immediately replaces the local emoji/anniversary/timestamp-derived UI (including the partner-completed notice); database values overwrite local unsaved control edits.
- **Role resolution**: `CoupleOnboardingScreen.resolveTimestamps` compares `AuthState.userId` with `PartnershipResponse.userIdA`/`userIdB`; `user_id_1` maps to `coupleOnboardingUser1CompletedAt` and `user_id_2` to `coupleOnboardingUser2CompletedAt`. A NULL own timestamp means the user still has to complete couple onboarding.
- **Header & values**: own name/photo come from `ProfileState`/`AuthState`; partner name/photo come from `PartnershipResponse.partner` (with `AuthState.partnerDisplayName` and the localized partner label as fallbacks). Missing photos render the `VPAvatar` empty placeholder. The shared emoji tile reuses `EmojiPickerSheet` and the anniversary tile reuses the profile `showDatePicker` pattern; both are prefilled from the saved `couple_emojis` (default `❤️`) and `anniversary_date`.
- **Partner notice**: when the partner's resolved timestamp is non-null, the screen shows `onboarding_couplePartnerCompleted(partnerName)` (e.g. "Federico ha già inserito questi valori. Procedi se sono corretti."); it is omitted when the partner timestamp is NULL, so an offline partner returning later still sees the saved values without the notice.
- **Confirm**: validates that an anniversary date is present (inline `onboarding_coupleAnniversaryRequired`), then calls `PartnerState.completeCoupleOnboarding` -> `PartnershipRepository.completeCoupleOnboarding` -> `partnership_complete_onboarding` with `p_partnership_id`, `p_couple_emojis`, `p_anniversary_date`. The state clears the partnership cache and refetches `getPartnership()` on success; failure leaves the user on the screen and surfaces the error. Success replaces the route with `AppRoutes.onboardingComplete` (`/onboarding/complete`), which renders `OnboardingCompleteScreen`. The RPC stamps only the caller's timestamp; the partner's timestamp is never modified.
- **Success Screen**: `OnboardingCompleteScreen` shows a celebratory hero with the couple's avatars and names, “JustUS è pronto per voi” with its subtitle, and exactly three action cards with descriptions: “Aggiungi foto ora” opens `MainShell` tab 4 (Drive), “Cambia il tuo mood” tab 2 (Mood), “Home” tab 0 (Homepage). No onboarding-success timestamp/column is stored.

---

## Realtime Synchronization & Redirection Rules

### Realtime Event Pipeline

```
Database Event on public.partnerships (INSERT / UPDATE / DELETE)
                           │
                           ▼
Supabase Realtime Channel ('justus-sync-{userId}-{gen}')
                           │
                           ▼
RefetchRealtimeHandler.handle()
                            │
                            ├── 1. Filters relevance (RealtimeSyncSession.isRelevantPartnership: checks user_id_1, user_id_2; a DELETE is kept even when the payload is PK-only)
                            ├── 2. Deduplicates event key (RealtimeSyncSession.markSeen)
                            ├── 3. Debounces execution (150ms timer)
                           │
                           ▼
Clear local cache (BaseRepository.clearPartnershipCache())
                           │
                           ▼
Trigger UI state refreshes:
  ├── AuthState.fetchInvitations()          (unpaired mode: pending sent/received lists, generation-guarded)
  ├── PartnerState.refreshFromRealtime()    (partnership + cancellation read)
  ├── AuthState.refreshPartnershipFromRealtime()
  └── ProfileState.refreshFromRealtime()    (anniversary + shared emoji + cache)
```

When the refresh proves that a known cancellation is gone because the partner accepted (no accepted partnership and no cancellation row), `PartnerState` replaces the stack with `PartnerScreen` through `ErrorHandler.navigatorKey`; the redirect is not limited to `MainShell` and shows no dialog. The redirect lands on the empty PartnerScreen — the `partner_cancellationEnded` snackbar is only shown to the member who accepts (or whose lost response proves the row is gone), while the requester is informed by the `cancellationAccepted` push. A requester restore/partner decline keeps the pair `accepted`, and an expiry reverts the same way, so neither triggers the redirect.

When a partnership is dissolved (removed or the cancellation is accepted), the Realtime service automatically transitions from `PAIRED` to `UNPAIRED`: `configure()` detects the mode change, tears down the 9-table channel, starts a `partnerships`-only channel, and calls `ProfileState.clearPartnerProfile()`. `PartnerState._applyPartnership` also empties the protected media cache (`MediaCacheService().clear()`) whenever the previous partner disappears or the partnership id changes, so the ex-partner's profile picture and Drive media cannot be read from disk afterwards. While a cancellation is still pending the pair stays `PAIRED` in Realtime terms — `resolveRealtimeIdentity()` falls back to the `PartnershipCancellation` ids — so the resolution event keeps arriving; it only drops to `UNPAIRED` once no cancellation remains. Accepting an invitation triggers the reverse: once `AuthState.syncPartnership` sets a valid `partnershipId`, `configure()` switches to `PAIRED`, opens the full 9-table channel, and loads the partner profile.

### Automatic Redirection to PartnerScreen

App entry navigation routing is governed by `SplashScreen` ([splash_screen.dart:22-41](file:///f:/JustUS/Flutter/lib/features/auth/screens/splash_screen.dart#L22-L41)) and the centralized `AuthNavigationUtils.determinePostAuthRouteName`:

1. App launches and calls `AuthState.init()` (capped at 8 s; a timeout or initialization error is logged only and does not change the destination).
2. `AuthNavigationUtils` checks `AuthState.isLoggedIn`:
   - `false` -> `AppRoutes.login`.
   - `true` -> calls `PartnerState.fetchPartnershipForRouting()` (raw `ResultWrapper`, 5 s cap) and, on success, reconciles `AuthState.syncPartnership(partnership)`.
3. Checks `AuthState.hasPartner`:
   - `false` (no accepted partnership) -> `AppRoutes.partner`.
   - `true` -> calls `ProfileState.fetchProfileForRouting()` (raw `ResultWrapper`, 5 s cap).
4. Checks `profileOnboardingCompletedAt`:
   - `null` -> `AppRoutes.onboardingProfile`.
   - non-null -> selects the current user's own couple timestamp via `CoupleOnboardingScreen.resolveTimestamps` (`userIdA` -> `coupleOnboardingUser1CompletedAt`, `userIdB` -> `coupleOnboardingUser2CompletedAt`; a user in neither role raises an error).
5. Checks the own couple timestamp:
   - `null` -> `AppRoutes.onboardingCouple`.
   - non-null -> `AppRoutes.mainShell`.
6. Any partnership/profile fetch error, timeout or non-member inconsistency propagates out of the resolver; `SplashScreen`, `LoginScreen`, `ResetPasswordScreen`, `PartnerScreen` and `MainShellEntryGuard` catch it, report through `ErrorHandler.handle`, and route by `AuthNavigationUtils.fallbackPostAuthRouteName` (logged out -> login; known partner -> MainShell; otherwise Partner) — never to an onboarding route. `PartnerScreen` uses the same resolver for invitation acceptance, the existing-partner card and cancellation restore/decline.
7. The caller calls `Navigator.pushReplacementNamed` with the returned name.
8. When B accepts the invitation while A is already online on `/partner`, the `partnerships` Realtime refresh updates `PartnerState`/`AuthState`; the root `PostAuthNavigationCoordinator` (`Flutter/lib/core/navigation/post_auth_navigation_coordinator.dart`) detects the accepted-partnership transition edge, calls the same `determinePostAuthRouteName` resolver, and navigates once via `ErrorHandler.navigatorKey` (resolver errors use `ErrorHandler.handle` + `fallbackPostAuthRouteName`, never onboarding). `PostAuthNavigationGuard` and current-route checks prevent duplicate navigation with `PartnerScreen` completion paths; repeated accepted events do not push duplicates.
9. Direct entry to `/main` is wrapped by `MainShellEntryGuard` (`Flutter/lib/core/navigation/main_shell_entry_guard.dart`), which builds `MainShell` only after re-running `determinePostAuthRouteName`: incomplete personal or own couple onboarding replaces `/main` with the matching onboarding route, logged-out/unpaired entries go to Login/Partner, completed onboarding renders `MainShell` (preserving `initialTab`) without navigating, fetch errors fall back without onboarding, and an already-current/resolved `/main` never redirects again (no loop).

---

## Security & Authorization Boundaries

1. **Row Level Security (RLS)**:
   - `public.partnerships`: SELECT and UPDATE policies restrict access strictly to the two members of the partnership (`user_id_1 = user_current_id() OR user_id_2 = user_current_id()`). Table-level `UPDATE` is revoked from `anon`/`authenticated`; `authenticated` holds column-level `UPDATE` only on the writable fields, so direct client writes to onboarding timestamps, membership ids or audit columns fail with `42501` regardless of RLS. The DELETE policy adds `status = 'pending'`, so a member can only withdraw a still-pending request; an accepted or cancelled row (and the couple data that cascades from it) cannot be destroyed from the client, and `anon` holds no `UPDATE`/`DELETE`/`TRUNCATE` grant on the table.
   - `v_active_partnership`: Configured with `security_invoker = true`, enforcing that view execution inherits the RLS credentials of the calling user.
2. **RPC Function Restrictions**:
   - `partnership_request(partner_email, partner_code, override_sender_id)`: `SECURITY INVOKER`. **Not executable by clients** — `GRANT EXECUTE` revoked from `PUBLIC`/`anon`/`authenticated` and granted only to `postgres`, `service_role`. The Node backend calls it as `service_role` to create pending rows; clients cannot call it directly. The backend supplies `override_sender_id` from the JWT-verified profile (`auth.controller.js:218`), so an app user cannot choose the sender. The RPC first deletes the caller's pending rows older than 30 days. A sender who then still has a `pending`, `accepted` or `cancelled` row is rejected (`API-VALIDATION-004`), so a cancellation request freezes the member out of new pairings too; the recipient is rejected with the same code when they already hold an `accepted` or `cancelled` row, while several pending invitations to one recipient remain allowed. The purge/check/insert sequence runs under a transaction-scoped advisory lock keyed on the sender id, so two concurrent requests from the same sender serialize.
   - `partnership_accept(p_partnership_id)`: `SECURITY INVOKER`. It only updates a non-expired pending row where `id = p_partnership_id AND user_id_2 = public.user_current_id() AND status = 'pending' AND created_at >= now() - interval '30 days'` — **recipient-only** (the sender cannot accept their own request), and an expired invitation is a no-op. Before that update it refuses a request whose sender or recipient already holds a different `accepted` or `cancelled` partnership (`API-VALIDATION-012`), so a paired or frozen user cannot end up with a second active row. The check is serialized by transaction-scoped advisory locks on both participant ids (`private.partnership_active_conflict`, ascending order), so two concurrent acceptances for the same user cannot both observe a clean state; the loser waits for the winner to commit and then fails with `API-VALIDATION-012`. RLS provides no INSERT policy on `partnerships`, so there is no way for a client to forge an `accepted` row, and the `guard_public_partnerships_status` trigger rejects a direct `UPDATE` of `status` by the sender (`API-VALIDATION-008`), a direct promotion whose sender or recipient already holds another `accepted` or `cancelled` row (`API-VALIDATION-012`) under the same lock, and any `UPDATE` that changes `user_id_1` / `user_id_2` on any row (`API-VALIDATION-009`), so an accepted pair cannot be re-pointed to a third party and two direct `PATCH`es cannot create a second active pairing. The same trigger now whitelists the cancellation states: a member may request (`accepted → cancelled` with themselves as requester and an expiry, `API-VALIDATION-010`) and either member may revert (`cancelled → accepted` with both fields cleared, `API-VALIDATION-011`), while a cancelled row's requester/expiry are immutable (`-012`). The trigger is also the only writer of `cancel_declined_at`: a partner decline (a non-requester revert) records `now()` for the 24h cooldown, while a requester restore, the service-role expiry and every other update keep the stored value. The whitelist applies to raw PostgREST `PATCH` writes as well as the RPCs, so no client can bypass the state rules by writing the table directly.
   - `partnership_reject(p_partnership_id)`: `SECURITY INVOKER`. Deletes a pending row only if the caller is `user_id_1` or `user_id_2` and `status = 'pending'`; the same restriction is enforced on a raw `DELETE` by the `partnerships_delete_own` policy.
   - `partnership_request_cancel(p_partnership_id)`: `SECURITY INVOKER`. It locks the caller's `accepted` row (`FOR UPDATE`), takes `p_partnership_id` only when the caller is `user_id_1` or `user_id_2`, and writes `status = 'cancelled'`, `cancel_requested_by = caller` and `cancel_expires_at = now() + interval '7 days'`. A missing/non-accepted/non-member row raises `API-VALIDATION-010` / SQLSTATE `42501`; a partner decline inside the last 24 hours raises `API-VALIDATION-013` / SQLSTATE `P0001`. Revoked from `PUBLIC`/`anon`; granted to `authenticated`, `postgres`, `service_role`.
   - `partnership_cancel_revert(p_partnership_id)`: `SECURITY INVOKER`. It updates the caller's own `cancelled` row to `accepted` and clears `cancel_requested_by` and `cancel_expires_at`; `cancel_declined_at` is left to the `guard_public_partnerships_status` trigger, which records it when the caller is not the requester and preserves it on a requester restore. A non-member or a row that is not `cancelled` raises `API-VALIDATION-011` / SQLSTATE `42501`. Revoked from `PUBLIC`/`anon`; granted to `authenticated`, `postgres`, `service_role`.
   - `partnership_update_couple_emojis(p_partnership_id, p_couple_emojis)`: `SECURITY INVOKER`. It updates only `couple_emojis` on a row where the caller is `user_id_1` or `user_id_2` and `status = 'accepted'`; a missing, non-member or non-accepted row raises `API-VALIDATION-007` / SQLSTATE `42501`, and an unresolved caller raises `API-VALIDATION-003` / SQLSTATE `42501`. Membership, status, cancellation fields, dates and onboarding timestamps are not written (the table's `set_public_partnerships_updated_at` trigger still stamps `updated_at`). Revoked from `PUBLIC`/`anon`; granted to `authenticated`, `postgres`, `service_role`.
   - `partnership_update_anniversary_date(p_partnership_id, p_anniversary_date)`: `SECURITY INVOKER`. It updates only `anniversary_date` on a row where the caller is `user_id_1` or `user_id_2` and `status = 'accepted'`; a missing, non-member or non-accepted row raises `API-VALIDATION-007` / SQLSTATE `42501`, and an unresolved caller raises `API-VALIDATION-003` / SQLSTATE `42501`. Membership, status, cancellation fields, emojis and onboarding timestamps are not written (the table's `set_public_partnerships_updated_at` trigger still stamps `updated_at`). Revoked from `PUBLIC`/`anon`; granted to `authenticated`, `postgres`, `service_role`.
   - `partnership_complete_onboarding(p_partnership_id, p_couple_emojis, p_anniversary_date)`: `SECURITY INVOKER`. It validates an accepted partnership containing the caller (`API-VALIDATION-007` / SQLSTATE `42501` otherwise; `API-VALIDATION-003` for an unresolved caller), calls `partnership_update_couple_emojis` and `partnership_update_anniversary_date` so shared-field logic is reused, then calls `private.partnership_stamp_onboarding(p_partnership_id)` (fixed-path `SECURITY DEFINER`, revoked from `PUBLIC`/`anon`), which re-validates the caller and accepted membership and sets only the caller's `couple_onboarding_user_1_completed_at` (for `user_id_1`) or `couple_onboarding_user_2_completed_at` (for `user_id_2`) with `COALESCE(existing, now())`. Direct client updates to either protected timestamp fail with `42501` because those columns are outside the `authenticated` column `UPDATE` grant. A failure in either internal RPC or the helper rolls back the whole update, and repeated or later calls preserve both original timestamps. Membership, status, cancellation fields and the partner's timestamp are never modified. Revoked from `PUBLIC`/`anon`; granted to `authenticated`, `postgres`, `service_role`. Called by `PartnershipRepository.completeCoupleOnboarding`.
   - `partnership_expire_cancellations()`: `SECURITY DEFINER`, returns the number of rows reverted. Reverts every row with `status = 'cancelled' AND cancel_expires_at <= now()` to `accepted`, clearing both cancel fields and leaving `cancel_declined_at` to the guard trigger (an expiry is not a decline). Backend-only: revoked from `PUBLIC`/`anon`/`authenticated`; granted to `postgres`, `service_role`.
   - `partnership_get_cancellation()`: `SECURITY DEFINER`, the single read for both PartnerScreen cancellation states. Runs `partnership_expire_cancellations()` first (lazy expiry), then returns the caller's `cancelled` row only: `partnership_id`, `partner_id`, `partner_display_name`, `partner_profile_pic_url`, `requested_by_me`. A non-member gets no row, and an expired request is already back to `accepted` by the time the read returns. Revoked from `PUBLIC`/`anon`; granted to `authenticated`, `postgres`, `service_role`.
   - `partnership_cancel_accept(p_partnership_id integer, p_actor_id integer)`: `SECURITY DEFINER`. Validates the row is `cancelled`, `p_actor_id` is a member but not `cancel_requested_by`, and `cancel_expires_at > now()`. Deletes the partnership row (`DELETE FROM partnerships`), which cascades the couple data via existing FK `ON DELETE CASCADE`. Unrelated pending rows are not touched. Invalid/non-member/requester or expired → `API-VALIDATION-012` / SQLSTATE `42501` or `API-VALIDATION-014` / SQLSTATE `P0001`. Backend-only: revoked from `PUBLIC`/`anon`/`authenticated`; granted to `postgres`, `service_role`.
   - `partnership_get_cancellation_partner(p_user_id)`: `SECURITY DEFINER`, backend-only (`postgres`/`service_role`), returns the other member of the `cancelled` row involving `p_user_id`. The Node helper `getCancellationPartnerId()` uses it for the `cancellationRequested` push. `media-complete` resolves the partnership row directly via `getPartnershipId()` (accepted first, then cancelled); `getPartnerId()` stays accepted-only for upload authorization.
3. **Backend Middleware Enforcement**:
   - Endpoint `POST /api/v1/auth/invite` requires `authenticated()`, `limited(authRateLimit)` and `signed("auth-invite")`; the signature stops a stolen JWT from creating pairing rows or spam requests on the caller's behalf.
   - Endpoint `POST /api/v1/auth/invite-user` requires `authenticated()`, `limited(inviteUserRateLimit)` and `signed("auth-invite-user")`; the signature stops a stolen JWT from being used to spray the invite email.

---

## Discovered Bugs, Defects, and Inconsistencies

During the reverse-engineering analysis, the following technical findings and bugs were identified:

### 1. NOTE: Pairing Requests Deliberately Send No Email

* **WHAT**: The "Invite Partner" flow (email + 6-char code) creates a pending `partnerships` row via `partnership_request` RPC; it does **not** send an email.
* **WHERE**: `invitePartnerController` ([auth.controller.js](file:///f:/JustUS/Backend/features/auth/auth.controller.js)) and `PartnershipRepository.inviteUser` ([partnership_repository.dart](file:///f:/JustUS/Flutter/lib/features/partnership/partnership_repository.dart)).
* **WHY**: By design — a pairing request requires the recipient to already have a JustUS account, so the request is delivered in-app (PartnerScreen + push notification) instead of by email. Email is reserved for the account-only invite (`/api/v1/auth/invite-user`), which is the only way to reach someone without an account. See § Email Policy.
* **WHEN**: Anytime a user sends a pairing request through the in-app dialog.
* **IMPACT**: The recipient learns about the request from the app or a push notification; the 6-char code is still shared out-of-band.
* **CONFIDENCE**: **HIGH**

---



## Edge Cases

1. **Simultaneous Mutual Invitations**: If User A sends a request to User B, and User B simultaneously sends a request to User A, the per-sender serialization does not cover this cross pair, so two pending rows (A→B and B→A) can coexist. The first acceptance wins; the other acceptance then fails with `API-VALIDATION-012`, and the leftover pending row can be rejected or left to expire.
2. **Realtime Disconnection during Acceptance**: If Realtime socket drops when partner accepts an invitation, `RealtimeSyncService` fallback timer (polling every 15s) or pull-to-refresh on `PartnerScreen` ensures eventual consistency.
3. **User Deletion / Account Wipe**: `debug_wipe_couple_data` is a debug-only, per-couple reset. It resolves the caller's `accepted` partnership and deletes that couple's shared rows plus both members' user-scoped rows, but it does **not** delete the `partnerships` row — the couple stays linked (login and connection are preserved). A caller with no accepted partnership clears only their own user-scoped rows; pending/cancelled invitations are not a couple and are left untouched.
4. **Third-Party Invitations**: An unpaired user cannot create a pending invitation addressed to someone who already has an `accepted` or `cancelled` partnership: `partnership_request` rejects it with `API-VALIDATION-004` and writes no row, so no phantom invitation reaches the recipient's pending list or fires a push. Pending recipients are still allowed (several simultaneous invitations are legitimate). This closes the old gap where only `partnership_accept` refused the row at accept time (`API-VALIDATION-012`).
5. **Simultaneous Acceptances**: Two pending invitations for one recipient accepted at the same time serialize on the per-member advisory lock in `private.partnership_active_conflict`. Exactly one commits; the other blocks until the winner's transaction ends, then fails with `API-VALIDATION-012` and stays pending.
6. **Simultaneous Outgoing Requests**: Two requests from one sender to different recipients at the same time serialize on the sender's transaction-scoped advisory lock. Exactly one pending outgoing row commits; the second blocks until the first commits and then fails with `API-VALIDATION-004`. Two different senders inviting the same pending-only recipient still create separate pending rows.

---

## Rollout Notes

### Pre-flight check: duplicate accepted rows (2026-10-28)

The old double-accept hole could leave a user holding two `accepted` rows. Before relying on the paired-participant guard in `partnership_accept`, the linked project was checked with:

```sql
SELECT user_id, count(*) FROM (
  SELECT user_id_1 AS user_id FROM partnerships WHERE status = 'accepted'
  UNION ALL
  SELECT user_id_2 AS user_id FROM partnerships WHERE status = 'accepted'
) t GROUP BY user_id HAVING count(*) > 1;
```

Result: **no rows**. No manual repair was needed, so the guard applies to a clean dataset.

---

## Dependencies

- **Flutter**: `provider`, `supabase_flutter`, `flutter_dotenv`.
- **Backend**: `express`, `zod`, `@supabase/supabase-js`.
- **Database**: PostgreSQL 15+ with Supabase RLS and `pg_graphql` extensions.

---

## Implementation Status Matrix

| Subsystem / Feature | Status | Notes |
|---|---|---|
| Personal Code Display & Clipboard Copy | **IMPLEMENTED** | `PartnerScreen._buildYourCodeCard` |
| Pending Request Identity | **IMPLEMENTED** | `partnership_get_pending_invitations` RPC (scoped `SECURITY DEFINER`, no direct `users`/`user_profiles` read) |
| Send Request (Email + 6-Char Code) | **IMPLEMENTED** | `partnership_request` RPC; per-sender advisory lock serializes concurrent creates |
| View Pending Sent & Received Requests | **IMPLEMENTED** | `partnership_get_pending_invitations` RPC, non-expired rows only |
| Invitation Expiry | **IMPLEMENTED** | 30-day window in `partnership_get_pending_invitations` / `partnership_accept`; `partnership_request` purges the caller's expired rows; `retentionJob.sweepExpiredInvitations` deletes them |
| Accept Request Flow | **IMPLEMENTED** | `partnership_accept` RPC + notification; concurrent acceptances serialize on per-member advisory locks |
| Reject Request Flow | **IMPLEMENTED** | `partnership_reject` RPC deletes pending row for caller only |
| Request Cancellation (RPC) | **IMPLEMENTED** | `partnership_request_cancel` RPC: either member, `accepted` only, 24h cooldown (`API-VALIDATION-013`) |
| Cancellation Revert (RPC) | **IMPLEMENTED** | `partnership_cancel_revert` RPC: either member restores `cancelled -> accepted`; a partner revert records the cooldown timestamp |
| Cancellation Expiry (RPC) | **IMPLEMENTED** | `partnership_expire_cancellations` RPC: reverts every expired request; backend-only |
| Cancellation Read (RPC) | **IMPLEMENTED** | `partnership_get_cancellation` RPC: caller's cancelled row + counterpart identity + `requested_by_me`, with lazy expiry |
| Cancellation Push Partner (RPC) | **IMPLEMENTED** | `partnership_get_cancellation_partner` RPC: resolves the ex-partner for the request push; backend-only |
| Cancellation Accept (RPC) | **IMPLEMENTED** | `partnership_cancel_accept` RPC: partner deletes the row and cascades couple data; backend-only |
| Cancellation Acceptance Endpoint | **IMPLEMENTED** | Signed `POST /api/v1/partnership/cancel/accept`: member-but-not-requester only, expired requests revert and return `API-VALIDATION-014`, R2 sweep of `uploads/{partnershipId}/` only, `cancellationAccepted` push, DB delete never rolled back |
| Couple-scoped Moods | **IMPLEMENTED** | `moods.partnership_id` FK with `ON DELETE CASCADE`; `mood_set` stores the caller's accepted pair; insert/update require membership; SELECT exposes partner rows only inside the shared accepted pair, so pre-relationship NULL moods stay private; no backfill needed |
| Cancellation Client Calls | **IMPLEMENTED** | `PartnershipRepository.requestCancellation` / `revertCancellation` (RPCs + `cancellationRequested` / `cancellationDeclined` pushes), `acceptCancellation` (signed backend endpoint), `getCancellation` (read RPC); cache cleared before each mutation |
| Cancellation State | **IMPLEMENTED** | `PartnerState.cancellation` fetched with the partnership (fetch + realtime); `AuthState.hasPartner` stays false while cancelled; `resolveRealtimeIdentity()` keeps the realtime identity on the cancelled ids until the request resolves |
| Cancellation Request UI | **IMPLEMENTED** | `ProfileScreen` danger tile (visible only with a partner) -> simple `VPDialog` -> `requestCancellation` -> PartnerScreen; cooldown/errors stay on Profile |
| Cancellation Result UI | **IMPLEMENTED** | Reusable `InvitationTile` for the partner branch (accept with final-deletion dialog, decline), waiting card + restore for the requester, ended copy on deletion/lost response |
| Cancellation Realtime / Reverse Redirect | **IMPLEMENTED** | PK-only DELETE relevance, `ErrorHandler.navigatorKey` redirect from pushed routes once a known request resolves, lost accept response resolved against the accepted-partnership read |
| Invite Partner With No Account | **IMPLEMENTED** | `POST /auth/invite-user` rejects existing accounts (`API-VALIDATION-002`) and lookup failures (`DB-READ-001`) before Resend; otherwise sends a plain download/registration email; no Auth account or `partnerships` row |
| Shared Couple Emoji | **IMPLEMENTED** | `partnerships.couple_emojis`; `ProfileState` owner, edited from ProfileScreen via `EmojiPickerSheet`; realtime `refreshFromRealtime()` + partnership-scoped cache read by the splash |
| Couple Onboarding Screen | **IMPLEMENTED** | `CoupleOnboardingScreen` (45.21): `user_id_1`/`user_id_2` timestamp resolution, empty avatars, prefilled emoji/anniversary, dynamic partner-completed notice, live `PartnerState` refresh overwriting unsaved edits, confirm via `partnership_complete_onboarding`; covered by `test/couple_onboarding_screen_test.dart`; route `AppRoutes.onboardingCouple` registered in `generateAppRoute` (45.23) |
| Post-auth Onboarding Resolver | **IMPLEMENTED** | `AuthNavigationUtils` (45.24) selects Login -> Partner -> Personal Onboarding -> Couple Onboarding (own `user_1`/`user_2` timestamp) -> MainShell; routing fetches propagate errors and callers fall back without onboarding; covered by `test/auth_navigation_utils_test.dart` and `test/auth_navigation_consistency_test.dart` |
| PartnerScreen Completion Routing | **IMPLEMENTED** | Invitation accept, existing-partner card and cancellation restore/decline route through `AuthNavigationUtils.determinePostAuthRouteName`; incomplete onboarding goes to Personal/Couple Onboarding and `MainShell` only when complete; resolver errors fall back without onboarding; covered by `test/partner_screen_routing_test.dart` (45.25) |
| Root Online Acceptance Coordinator | **IMPLEMENTED** | `PostAuthNavigationCoordinator` (`lib/core/navigation/post_auth_navigation_coordinator.dart`) + `PostAuthNavigationObserver` detect the accepted Realtime transition on `/partner`, resolve through `AuthNavigationUtils`, share `PostAuthNavigationGuard` with `PartnerScreen`, avoid duplicate pushes/current-route navigation, and fall back on resolver errors without onboarding; covered by `test/post_auth_navigation_coordinator_test.dart` (45.26) |
| MainShell Entry Guard | **IMPLEMENTED** | `MainShellEntryGuard` (`lib/core/navigation/main_shell_entry_guard.dart`) wraps direct `/main` entries, re-runs `AuthNavigationUtils.determinePostAuthRouteName` to redirect incomplete personal/couple onboarding (or Login/Partner), renders `MainShell` with `initialTab` without navigating when complete, falls back without onboarding on resolver errors, and prevents redirect loops; covered by `test/main_shell_entry_guard_test.dart` (45.27) |
| Onboarding Success Screen | **IMPLEMENTED** | `OnboardingCompleteScreen` (45.28): celebratory hero with own/partner avatars and names, “JustUS è pronto per voi” + subtitle, and three action cards with descriptions routing to `MainShell` tabs 4 (Drive), 2 (Mood) and 0 (Homepage); light-theme and small-phone layouts covered; shown after couple onboarding confirmation; covered by `test/onboarding_complete_screen_test.dart` |
| Realtime State Sync | **IMPLEMENTED** | `RealtimeSyncService` binds `partnerships` in `unpaired` mode (invitation/partnership updates) and the nine-table set in `paired` mode |
| Automatic Redirection on Login | **IMPLEMENTED** | `SplashScreen` routes based on `partnerState.partner` |
