# Fixing Phase Log

**What this is**: the permanent record of the closed fixing work on `dev` — every item and the decisions of record. Nothing open is tracked here (that lives in `todo.md`).

**Relationship to `todo.md`**: `todo.md` is the *live worklist* (tracked, see `.agents/skills/fix-workflow/SKILL.md`). This file is the *closed history*: what was found, what was decided, and where the reasoning now lives. When `todo.md` is retired, this file plus `git log` are what remain.

**How it was produced**: a layered scan of the codebase (docs-vs-code drift, dead code, RLS/data layer, backend services, client state, cross-layer contracts, test gaps) that produced one item per independently-fixable defect, each with `file:line` evidence, a concrete fix and an observable acceptance criterion. Items were fixed one at a time, each with its own commit.

---

## Outcome by phase

| Phase | Theme | Items | Outcome |
| :--- | :--- | :--- | :--- |
| 1 | Auth & session integrity | 1.1–1.6 | All fixed. Session ownership consolidated on the Supabase SDK; the backend refresh proxy was deleted |
| 2 | Security: RLS + backend | 2.1–2.4, 2.6, 2.8 | All fixed. Policies tightened with explicit `WITH CHECK`; Turnstile moved to Supabase Auth Managed mode; server origins made configurable |
| 3 | Feature-blocking bugs | 3.1–3.10 | All fixed. Change-password, forgot-password, app-update flow, miss-you debounce, camera picker, profile editing, account wipe (R2 orphan) |
| 4 | Sync, caching & realtime | 4.1–4.11 | All fixed. Lossless realtime buffers, `updated_at` triggers, deletion detection, per-partnership namespacing, epoch-gated clears |
| 5 | Data retention & media leaks | 5.1–5.6 | 5 fixed, 5.4 closed as *not a defect* (the 15 MB pre-compression cap is intended). R2 orphan sweep, thumbnails, audio/PDF |
| 6 | Design system, navigation, theming | 6.1–6.8 | All fixed. Tokenized theme, DS adoption, single routing strategy, notification taps, theme persistence, light theme |
| 7 | Dead code & docs hygiene | 7.1–7.9 | All fixed. 7.7 closed as *already clean* (stale item). README rebuilt against the code |
| 8 | Testing gaps | 8.1–8.7, 8.9, 8.10 | 9 fixed. Auth-refresh retry, runnable SQL assertions for RLS and retention, `BaseState` helpers, the realtime pipeline, optimistic rollback, the force-update flow, two suite-hardening sweeps, and the CI gate in `.github/workflows/validate.yml` (Backend and Flutter required, SQL opt-in until a test database is provisioned) |
| 9 | Findings that were never planned | 9.1–9.9 | All fixed. Failed-login reporting plus route idempotency, token and session revocation on logout and password change, server-side password policy, a distinct-email risk cap, a docs reconciliation sweep, and the `user_devices` retention and session-linked prune |
| 10 | Verified defects found in the docs sweep | 10.1–10.5, 10.8–10.21 | 18 fixed, 10.17 closed as *not a defect* (the `debug_` prefix is deliberate). Fingerprint survives logout, media cache cleared on logout, per-process state documented for a single-instance deployment, nonce replay closed by the database `UNIQUE` constraint, log area-split and record fixes, an FCM-less login registers no push identifier, an inclusive drive cursor, a `partnership_reject` RPC, machine-readable RPC error codes, and log records projected onto their table columns |
| 11 | Security & privilege | 11.1–11.13 | All fixed. No client INSERT policy on `partnerships`; immutable membership and identity columns; `DELETE` limited to pending rows; `anon`/`PUBLIC` EXECUTE revoked and ACLs pinned in each function file; notification receivers resolved from the partnership; a DB-authoritative nonce check; server-side session-expiry validation; a signed-route boundary pinned by a route-table test; and an invite-recipient guard |
| 12 | Data integrity, media & routing | 12.1–12.7 | All fixed. Backend migrated to the real `drive_items` contract; the R2 orphan sweep guarded per source; the debug wipe scoped to the accepted couple; named routes resolved by an explicit table; the mood checkpoint taken from the server; the dead `pending_received` path deleted; and cancellation acceptance keyed by profile id |
| 13 | Test safety net, docs & the verification backlog | 13.1–13.7 | All fixed. Tracked test suite and a portable runner; root `test` delegates to `validate`; retention and wipe docs corrected; live docs sweep; the lost specialist backlog triaged into 16.16–16.19 (the CI gate was delivered in `.github/workflows/validate.yml`) |
| 14 | Post-AI-removal dead code & simplification | 14.1–14.12 | All fixed. Dead exports, files, capabilities and error codes removed; orphaned RPC and compose plumbing deleted; 36 orphan l10n keys pruned; AI audit docs corrected |
| 15 | Partner email invite + session-bind resilience | 15.1–15.2 | All fixed. Account-only invite by email for partners without an account; a stale session-binding secret self-heals instead of forcing a login |
| 16 | Client state delivery & the docs-sweep triage | 16.1–16.19 | All fixed. Frame-requesting state notifications, a derived drive detail item, merged mood history, generated grid thumbnails, a PII-free profile cache, server-text notification fallback, no iOS badge, a single iOS foreground renderer (device check not run), app-locale push registration, raw-body request signing, constant-time HMAC comparison, fail-closed session binding, owner-scoped media keys, and realtime resume after a failed wipe |
| 17 | Media delivery & upload lifecycle | 17.1–17.6 | All fixed. Fingerprint headers on protected media, avatar/thumbnail resolution, idempotent completion, an upload-folder allowlist, generated-artifact cleanup, and the dead reaction API deleted |
| 18 | Retention, failures & resource safety | 18.1–18.10 | All fixed. Paginated orphan/multipart sweeps, five-table log pruning, unref'ed map sweeps, `DB-READ-001` propagation, body-parser 4xx mapping, the Express 5 query write-back, fail-closed CORS, the capability-denial code, and the dead `R2_ACCOUNT_ID` config |
| 19 | Auth, session & account state | 19.1–19.12 | All fixed. 19.11 closed as *already clean* (the hint was already correct). Fail-closed session binding, lockout expiry extension, account-switch cache and state teardown, generation-gated profile loads, transient auth errors separated from wrong credentials, and server-side notification-toggle enforcement |
| 20 | Drive, bucket & UI correctness | 20.1–20.11 | All fixed. 20.4 closed as *already clean* (20.1 had removed the `firstWhere`). State-owned optimistic toggles, reaction upserts, working drive filters, localized bucket/mood dates, a working game reminder and paged history, and a reaction-driven sync cursor |
| 21 | Schema, RLS & DB invariants | 21.1–21.12 | All fixed. `users.auth_id` cascade FK, cancellation trigger cooldown/expiry and single-partnership guards, signup username metadata, pgdelta manifest generator, retention and cancellation-FK indexes, dead catalog tables dropped, auth redirect allowlist and iOS scheme, seed disabled, and Supabase docs fixed |
| 22 | Docs & dead-code hygiene | 22.1–22.4 | All fixed. Feature, backend and Supabase docs aligned with code; dead `getReceiverInstallationId` and `LanguageHelper` statics deleted |
| 23 | Regression tests | 23.1–23.4 | All fixed. 23.1–23.3 closed as *already clean* (existing Flutter and Jest suites already covered them). Added `M1` auth-user delete cascade SQL assertion |
| 24 | First-use correctness & security | 24.1–24.4 | All fixed. Atomic `game_get_or_create_question` RPC + partial unique index, fail-closed Android release signing, canonical `AuthState.syncPartnership` post-auth routing, and logout-guarded FID registration |
| 25 | Auth, logout & session lifecycle | 25.1–25.6 | All fixed. Logout and stale-navigation guards, session-guarded partner loading and generation invalidation, signed-out realtime disconnection, and signup-confirmation email prefill |
| 26 | Change Splash Screen Behavior | 26.1–26.12 | All fixed. Shared couple emoji stored, cached, synchronized, editable, and shown across the app; reusable picker and regression coverage |
| 27 | Drive, storage and backend reliability | 27.1–27.14 | All fixed. Partnership-scoped storage and cleanup, durable notification outbox with atomic Drive enqueue and retention, accurate notification results, and media MIME handling |
| 28 | Realtime Synchronization | 28.1–28.7 | All fixed. Limited unpaired/paired modes and transitions, regression coverage and documentation, identity propagation, cancellation-subscription retention, and lifecycle-aware reconnection |
| 29 | Partnership & Notifications | 29.1–29.5 | All fixed. Account invites reject existing users, installation-id registration is deduplicated, partner-specific errors are preserved, and ProfileScreen buttons wrap on narrow layouts |
| 30 | Games | 30.1–30.3 | All fixed. Cold-start empty state, played-question exclusion, and a distinct all-questions-completed state |
| 31 | Mood, Bucket List & Drive | 31.1–31.3 | All fixed. Shorter Italian Bucket List title, valid server-timestamped first-mood entries, and cache/probe-backed Favorites revalidation |
| 32 | Authentication & screen-flow test fidelity | 32.1–32.7 | All fixed. Production login/navigation, logout teardown/UI, realtime-scope wiring and authenticated profile/partner screen flows are exercised |
| 33 | Lifecycle, realtime & async test determinism | 33.1–33.7 | All fixed. Real app/bootstrap and binding entry points; Completer gates replace timing, polling and microtask-counting delays |
| 34 | Backend test infrastructure & suite gates | 34.1–34.9 | All fixed. Fail-closed Supabase mocks, serialized partnership requests and acceptances, the automated CI gate, AuthState/DriveState responsibility decomposition, and corrected SQL test fixtures and role switching |
| 35 | Drive user-facing features and improvements | 35.1–35.4 | All fixed. Audio/PDF filters, an in-app cached PDF viewer, and confirmed profile-photo cropping |
| 36 | Upload pipeline optimization | 36.1–36.3 | All fixed. Validated batch presigning, resilient single-request media uploads, and upload-ID correlation through notification delivery |
| 37 | Unified media caching infrastructure | 37.1–37.8 | All fixed. Protected media uses one cache, with in-use-safe eviction, race-safe invalidation/clears, local playback and cached export |
| 38 | Verified UI correctness issues | 38.1–38.11 | All fixed. Consistent screen backgrounds, safe media redirects, timeout and idempotency handling, sanitized logs, partnership-scoped moods, validated emojis, and cascading game-question cleanup |
| 39 | Restrict anon and authenticated access with RLS Policy | 39.1–39.8 | All fixed. Backend-only table grants, client read-only boundaries, authenticated policy targets, hardened defaults and explicit privilege-matrix tests |
| 40 | Persistent game reminder cooldown | 40.1–40.5 | All fixed. Database-serialized cooldown, API metadata and synchronization, user-scoped persistence, and a lifecycle-synchronized countdown |
| 41 | Soft deletion for media | 41.1–41.11 | All fixed. `deleted_at` and active/deleted views, backend tombstones, incremental/realtime reconciliation, 90-day purge, and offline cache recovery |
| 42 | Drive Timeline Grid | 42.1–42.19 | All fixed. Date projection and localized labels, three-level controller and widgets, context preservation, pinch navigation, progressive pagination, retry handling and synchronized filtering |
| 43 | Fix Flutter/Backend Release Pipeline and Version Publishing | 43.1–43.4 | All fixed. Signed Android releases and atomic metadata updates; Runtime and Backend Sentry releases |
| 44 | Add Sentry HTTP Performance Monitoring and Cron Monitoring | 44.1–44.4 | All fixed. Privacy-safe HTTP spans; explicit retention outcomes; monitored Cron check-ins |
| 45 | Final Onboarding Implementation | 45.1–45.29 | All fixed. Server-stamped per-member onboarding timestamps, RPC-only profile/partnership writes with column-scoped grants, permission-aware notification defaults, onboarding screens and routes, central post-auth routing and realtime refresh, and SQL privilege-matrix coverage; manual two-device E2E remains unverified |
| 46 | Pre-launch APK Auto-Update (launch gate) | 46.1–46.7 | All fixed. Release `sha256` and package identity checks, splash startup check, in-app APK download, checksum gate before the installer boundary, Android installer permission flow, and an app-wide mandatory update gate with single-prompt dedupe; real-device E2E remains unverified |

---

## Item index

`Outcome`: **Fixed** = code changed · **Clean** = the item was stale, nothing to do · **By design** = not a defect.

| ID | Item | Outcome | Date |
| :--- | :--- | :--- | :--- |
| 1.1 | Token refresh desync — retry carries the stale token | Fixed (`refreshSession()` + `tokenRefreshed` listener) | 2026-09-17 |
| 1.2 | Request-binding secret: silent failure + no recovery | Fixed (recovery attempt, fail-closed, `LOCAL-BINDING-001`) | 2026-09-17 |
| 1.3 | Session expiry leaves the user on a stale screen | Fixed (`401` → reauth dialog → `/login`) | 2026-09-17 |
| 1.4 | Reauth dialog fires on ordinary login failures | Fixed (`authFailCred` for credential errors) | 2026-09-17 |
| 1.5 | Access-token lifetime policy mismatch | Fixed (1 h cap, fail-fast env, `.env.example` = 3600) | 2026-09-17 |
| 1.6 | Dual token-refresh race | Fixed (SDK is the single source of truth; `/auth/refresh` retired) | 2026-09-17 |
| 2.1 | RLS: user enumeration & global profile leakage | Fixed | 2026-09-17 |
| 2.2 | RLS: unaccepted partnerships grant data access | Fixed (accepted-only scope) | 2026-09-17 |
| 2.3 | RLS: missing explicit `WITH CHECK` on shared-table policies | Fixed | 2026-09-17 |
| 2.8 | `WITH CHECK` sweep on the remaining write policies | Fixed | 2026-09-17 |
| 2.4 | Turnstile verification is dead code | Fixed (Managed mode via Supabase Auth; service + keys deleted) | 2026-09-17 |
| 2.6 | Server origins hardcoded in the client | Fixed (`--dart-define` overrides) | 2026-09-18 |
| 3.1 | `ChangePasswordScreen` is a pure UI stub | Fixed (re-auth → `updateUser`) | 2026-09-18 |
| 3.2 | App update / APK flow half-wired | Fixed | 2026-09-18 |
| 3.3 | Miss-you button lacks tap debounce | Fixed | 2026-09-18 |
| 3.4 | Game question status update depends on the client | Fixed | 2026-09-18 |
| 3.5 | Forgot-password button is a no-op | Fixed (reset flow) | 2026-09-18 |
| 3.6 | Register → auto-login branch unreachable | Fixed | 2026-09-19 |
| 3.7 | Profile photo picker has no camera option | Fixed | 2026-09-19 |
| 3.8 | Display name & bio editing have no UI | Fixed | 2026-09-19 |
| 3.9 | Mood: dead analytics button + unused `note` field | Fixed | 2026-09-19 |
| 3.10 | Account wipe incomplete (R2 orphan) | Fixed | 2026-09-18 |
| 4.1 | F-RT1 — game debounce drops intermediate events | Fixed (lossless buffer) | 2026-09-20 |
| 4.2 | F-RT2 — mood debounce keeps only last `changedUserId` | Fixed (lossless buffer) | 2026-09-20 |
| 4.3 | Checkpoint update-blindness (game answers, bucket toggle) | Fixed (`updated_at` triggers) | 2026-09-22 |
| 4.4 | Drive deletions invisible to incremental sync | Fixed (`drive_change_probe` revalidation) | 2026-09-22 |
| 4.5 | Cross-partnership checkpoint contamination | Fixed (per-partnership namespacing) | 2026-09-22 |
| 4.6 | Logout wipes the persisted language preference | Fixed (preference survives) | 2026-09-22 |
| 4.7 | Wipe does not clear checkpoints nor media file cache | Fixed | 2026-09-22 |
| 4.8 | Concurrency bugs in cache writes / optimistic rollback | Fixed (serialized writes, full rollback) | 2026-09-22 |
| 4.9 | Feature states not cleared on logout | Fixed (`onClearFeatureStates` hook) | 2026-09-23 |
| 4.10 | Checkpoint writes race logout/wipe clears | Fixed (epoch gating) | 2026-09-23 |
| 4.11 | Realtime follow-ons (F-RT3…F-RT10) | Fixed (idempotency keys, version guards, dedup keys) | 2026-09-20 → 09-23 |
| 5.1 | Log retention conflict (Postgres 30 d vs Node 90 d) | Fixed (aligned to 90 d) | 2026-09-23 |
| 5.2 | R2 orphan on drive-item deletion | Fixed (delete + orphan sweep job) | 2026-09-23 |
| 5.3 | R2 orphan on failed upload completion | Fixed (swept by the 5.2 job) | 2026-09-23 |
| 5.4 | Pre-compression 15 MB fast-fail | **By design** — the cap is intentional | 2026-09-24 |
| 5.5 | Missing thumbnail / video-poster generation | Fixed (client-side image thumbnails) | 2026-09-24 |
| 5.6 | Audio/PDF uploads unreachable from UI | Fixed (pickers exposed) | 2026-09-24 |
| 6.1 | Homepage bypasses the design system | Fixed | 2026-09-24 |
| 6.2 | Design system — components | Fixed (catalog + usage map) | 2026-09-24 |
| 6.3 | Design system — theme and styling | Fixed (token files) | 2026-09-25 |
| 6.4 | Design system — global state and UX | Fixed (single snackbar/dialog) | 2026-09-26 |
| 6.5 | Design system — light theme | Fixed (palette + selector) | 2026-09-26 |
| 6.6 | Navigation — routing and navigation structure | Fixed (single `onGenerateRoute` strategy) | 2026-09-28 |
| 6.7 | Navigation — notifications, realtime events, auth flow | Fixed (notification taps, runtime unpair, post-auth routing) | 2026-09-28 |
| 6.8 | Theme persistence | Fixed (mode survives restart + logout) | 2026-09-26 |
| 7.1 | Remove unused `multer` dependency | Fixed (`npm uninstall`, 11 packages) | 2026-09-28 |
| 7.2 | Fix stale README | Fixed (rebuilt against the code; Ollama → OpenRouter) | 2026-09-28 |
| 7.3 | Remove dead query extensions | Fixed (`maybeGt`, `toSingle`) | 2026-09-28 |
| 7.4 | `can_send_email` capability | Fixed (grant removed; no mailer exists) | 2026-09-28 |
| 7.5 | Dead storage keys | Fixed (`profile_pic_version` given its missing consumer; `_keyDriveThumbCache` deleted) | 2026-09-28 |
| 7.6 | Remove dead `_missYouRefreshTimer` | Fixed (during the realtime refactor) | 2026-09-20 |
| 7.7 | Remove dead mood `note` property | **Clean** — no such property existed; stale item | 2026-09-28 |
| 7.8 | Clean up dead navigation | Fixed (shadowed fields removed from `GameState`) | 2026-09-28 |
| 7.9 | `HomepageState._isLoading` never used | Fixed (it was the debounce guard, shadowing `BaseState`) | 2026-09-28 |
| 8.1 | Auth refresh-retry flow untested | Fixed (real `401` rotation, fail-closed signed calls) | 2026-09-29 → 09-30 |
| 8.2 | RLS policies asserted by nothing | Fixed (SQL suites, superuser pre-flight) | 2026-10-03 |
| 8.3 | `BaseState` helpers and `hasChanges` untested | Fixed (mutation-verified unit suite) | 2026-10-03 |
| 8.4 | Realtime pipeline and two handlers untested | Fixed (pipeline plus per-handler suites) | 2026-10-03 |
| 8.5 | Optimistic rollback and cache-write ordering untested | Fixed (full rollback, `CacheWriteQueue`, both flush triggers) | 2026-10-03 |
| 8.6 | Version and force-update flow untested | Fixed (injectable `VersionRepository` seam) | 2026-10-03 |
| 8.7 | `logs_cleanup(p_days)` boundary unasserted | Fixed (parameterized and default-90 sweeps) | 2026-09-30 |
| 8.9 | Test-suite hardening sweep (Flutter + Backend) | Fixed (non-vacuous scans, shared mocks, tracked `scripts/`) | 2026-09-30 |
| 8.10 | Backend suite could pass for the wrong reasons | Fixed (`resetRateLimitState()`, tracked `.env.test`) | 2026-10-01 |
| 9.1 | Failed logins are never reported — strikes inert | Fixed (best-effort report from `login()`, idempotent route) | 2026-10-04 |
| 9.2 | Device tokens are never revoked on logout | Fixed (hard row delete via `device-token-revoke`) | 2026-10-04 |
| 9.3 | Password change leaves other sessions valid | Fixed (`signOut(scope: others)`) | 2026-10-04 |
| 9.4 | Password complexity enforced only on the client | Fixed (GoTrue policy aligned in `config.toml`) | 2026-10-09 |
| 9.5 | Risk-check endpoints are unsigned | Fixed (design kept; distinct-email IP cap added) | 2026-10-09 |
| 9.6 | Documentation reconciliation sweep | Fixed (stale status rows and findings corrected) | 2026-10-09 |
| 9.7 | Stale `user_devices` rows survive a failed revoke | Fixed (30-day retention sweep) | 2026-10-09 |
| 9.8 | Push rows of password-revoked sessions survive | Fixed (`device-token-revoke-all` on password change) | 2026-10-10 |
| 9.9 | Failed-logout `user_devices` rows linger 30 days | Fixed (session-linked prune RPC) | 2026-10-10 |
| 10.1 | Logout destroys the device fingerprint | Fixed (preserved in `clearAll()`) | 2026-10-10 |
| 10.2 | Media file cache is not cleared on logout | Fixed (`emptyAppMediaCaches()` in logout) | 2026-10-10 |
| 10.3 | Rate limiting and strike bans live in process memory | Fixed (single-instance constraint documented) | 2026-10-11 |
| 10.4 | Login strikes never accumulate across instances | Fixed (per-instance constraint documented) | 2026-10-11 |
| 10.5 | Idempotency cache is per-process | Fixed (per-instance guarantee documented) | 2026-10-11 |
| 10.8 | Nonce store can accept a nonce on two instances | Fixed (atomic DB reservation; superseded by 11.9) | 2026-10-11 |
| 10.9 | `logAppError` splits error codes on the wrong separator | Fixed (`split("-")`) | 2026-10-11 |
| 10.10 | Non-production responses expose `details` and `stack` | Fixed (explicit `ENABLE_ERROR_DETAILS` flag) | 2026-10-12 |
| 10.11 | Invalid-token cleanup deletes rows globally | Fixed (`user_id`-scoped delete) | 2026-10-12 |
| 10.12 | `login()` registers the FCM token without the `supportsFcm` guard | Fixed (one shared registration helper; later replaced by installation IDs) | 2026-10-12 |
| 10.13 | The optimistic rejection filter can never match | Fixed (via 12.6 — the dead path was deleted) | 2026-10-12 |
| 10.14 | `ProfileState.loadProfile()` returns before reading the cache when loading | Fixed (in-flight load coalescing) | 2026-10-12 |
| 10.16 | No backend mailer: an invitation sends no email | Fixed (docs clarification; no code change) | 2026-10-12 |
| 10.15 | The drive cursor is a strict `>`, skipping equal timestamps | Fixed (inclusive `gte` bound) | 2026-10-14 |
| 10.17 | The `debug_`-prefixed wipe RPC is deliberate dev-only tooling | **By design** — the prefix names a debug tool, not a production RPC | 2026-10-14 |
| 10.18 | RPC exception messages are hardcoded Italian | Fixed (`API-VALIDATION-00x` codes resolved client-side) | 2026-10-14 |
| 10.19 | Rejecting a partnership request bypasses the accepting RPC | Fixed (`partnership_reject` RPC) | 2026-10-20 |
| 10.20 | A `hasChanges` failure rejects `loadWithChangeDetection` (F-SM4) | Fixed (error caught; refetch triggered) | 2026-10-20 |
| 10.21 | Structured log records don't match the log-table columns | Fixed (records projected onto their table's columns) | 2026-10-21 |
| 11.9 | `consumeNonce` discards the database's uniqueness result | Fixed (DB-first nonce check; `23505` is a replay) | 2026-10-11 |
| 11.1 | An accepted partnership can be forged with a single INSERT | Fixed (no INSERT policy; per-command policies plus a status guard) | 2026-10-21 |
| 11.2 | An accepted partnership can be re-pointed to a third party | Fixed (membership columns immutable via trigger) | 2026-10-22 |
| 11.3 | Either member can DELETE the couple's shared history | Fixed (`DELETE` restricted to pending rows) | 2026-10-23 |
| 11.4 | `users_update_self` does not pin `auth_id` or `email` | Fixed (identity columns pinned by a trigger) | 2026-10-28 |
| 11.5 | `anon` / `PUBLIC` hold EXECUTE on four partner-revealing functions | Fixed (`anon`/`PUBLIC` EXECUTE revoked) | 2026-10-28 |
| 11.6 | `debug_wipe_user_data` effective ACL is order-dependent | Fixed (ACL pinned in the function file) | 2026-10-28 |
| 11.7 | `override_sender_id` forges a pending invite attributed to a victim | Fixed (via 11.1 — the EXECUTE grant that enabled the forgery was revoked) | 2026-10-28 |
| 11.8 | Unpaired senders bypass the notification receiver check | Fixed (fail closed; receiver resolved from the partnership) | 2026-10-28 |
| 11.10 | Server-side session expiry is never checked | Fixed (`session_is_live` checked server-side) | 2026-10-28 |
| 11.11 | `notify.routes.js` has an unreachable route and a shared rate-limit bucket | Fixed (dead route deleted; `limited()` stays before `validated()`) | 2026-10-28 |
| 11.12 | Three authenticated mutating routes are unsigned | Fixed (all three signed; signed-route table pinned by a test) | 2026-10-28 |
| 11.13 | A partnership request can be addressed to an already-paired user | Fixed (recipient guard; `API-VALIDATION-004` reused) | 2026-10-28 |
| 12.6 | Orphaned `PartnerState` rejection branch is dead code | Fixed (dead `pending_received` path deleted) | 2026-10-12 |
| 12.1 | The media data contract does not match the schema | Fixed (backend migrated to `name`/`partnership_id`) | 2026-10-29 |
| 12.2 | The R2 orphan sweep throws on every run | Fixed (per-source guard; aborts before deletion) | 2026-10-29 |
| 12.3 | The wipe destroys the partner's data and keeps the row | Fixed (`debug_wipe_couple_data` scoped to the accepted couple) | 2026-10-29 |
| 12.4 | Every named route resolves to `SplashScreen` | Fixed (explicit route table; unknown names return `null`) | 2026-10-29 |
| 12.5 | The mood checkpoint is written from the device clock | Fixed (`mood_set` returns the server-stamped row) | 2026-10-29 |
| 12.7 | Cancellation acceptance passes the auth UUID | Fixed (`req.user.profileId`; missing error codes added) | 2026-10-29 |
| 13.1 | `test/` and `scripts/` are git-ignored | Fixed (tracked suite and `scripts/`; `.env.test` placeholders) | 2026-10-01 |
| 13.3 | `test-all.sh` hard-codes a Windows launcher | Fixed (`run()` dispatches natively; `cmd.exe` only for WSL) | 2026-10-14 |
| 13.4 | Retention audits assert a dead orphan sweep is working | Fixed (docs clarification; via 12.1/12.2) | 2026-10-29 |
| 13.5 | `partnership/doc.md` inverts the wipe's partnership effect | Fixed (docs clarification; no code change) | 2026-10-29 |
| 13.2 | Root `npm test` is still the npm-init stub | Fixed (`test` delegates to `validate`) | 2026-10-30 |
| 13.6 | Batched documentation drift (~60 rows) | Fixed (docs clarification; no code change) | 2026-10-30 |
| 13.7 | Verification backlog — five specialist-pass findings | Fixed (triage only; four rows promoted to 16.16–16.19, CI gate added in `.github/workflows/validate.yml`) | 2026-10-30 |
| 14.1 | Five dead Backend exports and an orphaned schema | Fixed (exports and `user.schemas.js` deleted; barrel regenerated) | 2026-10-30 |
| 14.2 | Stale AI config and comments in Backend tests and tooling | Fixed (dead Jest ignores and stale AI comments removed) | 2026-10-30 |
| 14.3 | `API_V1_PATHS` carries 17 unused keys | Fixed (`apiRoutes.js` deleted; two logged paths inlined) | 2026-10-30 |
| 14.4 | Dead compose plumbing and an orphaned compose file | Fixed (dead plumbing and compose file deleted) | 2026-10-30 |
| 14.5 | Orphaned `partnership_get_names` RPC and AI env residue | Fixed (RPC dropped from schema and remote DB; template key removed) | 2026-10-30 |
| 14.6 | Root `package.json` stale metadata | Fixed (`main` and `directories` deleted) | 2026-10-30 |
| 14.7 | Two dead Flutter files, an unused widget and marker classes | Fixed (files, widget and marker classes deleted) | 2026-10-30 |
| 14.8 | 13 dead Flutter methods and getters across 10 files | Fixed (13 symbols plus adjacent orphans deleted) | 2026-10-30 |
| 14.9 | 36 orphan l10n keys in both ARB catalogs | Fixed (36 orphan keys deleted; localizations regenerated) | 2026-10-30 |
| 14.10 | Three capabilities granted but enforced nowhere | Fixed (three unenforced capabilities deleted) | 2026-10-30 |
| 14.11 | Dead backend error codes with unreachable Flutter handlers | Fixed (four dead codes deleted; cross-side drift test added) | 2026-10-30 |
| 14.12 | AI-removal documentation drift | Fixed (docs clarification; no code change) | 2026-10-30 |
| 15.1 | Partner email invite for users without an account | Fixed (signed `/auth/invite-user` → GoTrue hosted invite; `409` when the address exists) | 2026-10-12 |
| 15.2 | A slow or lost `/auth/session-bind` forces a login | Fixed (splash routes by session state; stale binding secret re-binds and retries once) | 2026-10-14 |
| 16.1 | Coalesced notifications are never delivered without a frame source | Fixed (`scheduleFrame()` before the post-frame callback) | 2026-10-21 |
| 16.2 | `DriveState._singleItem` goes stale in two write paths | Fixed (detail item derived from `_driveItems`) | 2026-10-30 |
| 16.3 | Mood timeline collapses to 4 entries on full refetch | Fixed (fresh page merged with loaded pages) | 2026-10-30 |
| 16.4 | Drive grid streams full-size videos and legacy images | Fixed (client-side video posters; no full-size fallback) | 2026-11-02 |
| 16.5 | Profile PII sits unencrypted in `SharedPreferences` | Fixed (cache-only `toCacheJson` omits `email`/`auth_id`) | 2026-11-02 |
| 16.6 | `username` and `partner_display_name` survive a wipe | Fixed (docs clarification; names kept by design) | 2026-11-02 |
| 16.7 | Unknown `notificationKey` renders a notification with an empty body | Fixed (server `title`/`body` fallback) | 2026-11-02 |
| 16.8 | iOS badge is hardcoded to 1 and never cleared | Fixed (`aps.badge` removed from the APNs payload) | 2026-11-02 |
| 16.9 | iOS may present a foreground notification twice | Fixed (local notification owns the foreground; device check not run) | 2026-11-02 |
| 16.10 | Server and client fall back to different locales | Fixed (app locale registered; English kept as legacy fallback) | 2026-11-02 |
| 16.11 | Notifications doc claims notification taps never navigate | Fixed (docs clarification; tap consumer documented) | 2026-11-02 |
| 16.12 | Storage doc's F-SC16 (`resetForTest()` never called) is false | Fixed (docs clarification; false finding deleted) | 2026-11-02 |
| 16.13 | Secrets audit contradicts `.env.test` tracking and plist path | Fixed (docs clarification; one answer and iOS link) | 2026-11-02 |
| 16.14 | `sweepStalMultipartUploads` is misspelled, and three docs repeat it | Fixed (renamed to `sweepStaleMultipartUploads`) | 2026-11-02 |
| 16.15 | Signed-request HMAC comparison is not constant-time | Fixed (`timingSafeEqual` + hex shape guard) | 2026-11-02 |
| 16.16 | Session binding fails open on lookup error or missing fingerprint | Fixed (fail closed with `DB-READ-001` / `AUTH-FAIL-006`) | 2026-11-02 |
| 16.17 | Sanitizer rewrites the body before HMAC verification | Fixed (signature covers `req.rawBody`) | 2026-11-02 |
| 16.18 | Client-supplied `metadata.thumbnail` is deleted without ownership check | Fixed (strict owner-segment check; prefix-guarded purge) | 2026-11-02 |
| 16.19 | A failed data wipe leaves realtime processing suppressed | Fixed (`resume()` on failure; `refreshChannel()` on success) | 2026-11-02 |
| 17.1 | Media requests fail after session binding | Fixed (`X-Device-Fingerprint` in `authHeaders`) | 2026-11-10 |
| 17.2 | Avatars and thumbnails 404 in `/media/file` | Fixed (row-backed, owner-scoped keys) | 2026-11-10 |
| 17.3 | Upload completion duplicates rows on retry | Fixed (UNIQUE `name` + upsert) | 2026-11-10 |
| 17.4 | Upload folder can escape the swept roots | Fixed (`uploads`/`profile` allowlist) | 2026-11-10 |
| 17.5 | Generated compression artifacts are never deleted | Fixed (`finally` cleanup) | 2026-11-10 |
| 17.6 | Dead reaction-fetch API | Fixed (`fetchReactions` + two models deleted) | 2026-11-10 |
| 18.1 | Orphan-sweep reference reads are unpaginated | Fixed (1000-row `readAllPages`) | 2026-11-12 |
| 18.2 | Auth-failure and notification logs never expire | Fixed (five-table prune) | 2026-11-12 |
| 18.3 | Multipart sweep ignores pagination and abort isolation | Fixed (marker loop + per-abort `try`) | 2026-11-12 |
| 18.4 | Expired in-memory maps grow without bound | Fixed (unref'ed 15-minute sweeps) | 2026-11-12 |
| 18.5 | DB read errors mask as auth/not-found | Fixed (`DB-READ-001` propagation) | 2026-11-12 |
| 18.6 | Body-parser 4xx errors become 500s | Fixed (`entity.*` type mapping) | 2026-11-12 |
| 18.7 | Query validation write-back is a silent no-op | Fixed (`Object.defineProperty` write-back) | 2026-11-12 |
| 18.8 | Empty CORS allowlist allows every origin | Fixed (fail closed) | 2026-11-13 |
| 18.9 | Capability denial returns `SEC-AUTH-001` | Fixed (`AUTH-PERMISSION-001`) | 2026-11-13 |
| 18.10 | Dead `R2_ACCOUNT_ID` config | Fixed (field and templates deleted) | 2026-11-13 |
| 19.1 | `trackSession` returns an unpersisted binding secret | Fixed (`assertDbSuccess` + checked revoke RPC) | 2026-11-13 |
| 19.2 | Lockout expiry is fixed at state creation | Fixed (`max(now + 15 min, blockedUntil)`) | 2026-11-13 |
| 19.3 | Partnership cache survives an account switch | Fixed (cleared on logout; cached future keyed by user id) | 2026-11-13 |
| 19.4 | Logout aborts when `signOut()` fails | Fixed (best-effort sign-out; teardown always runs) | 2026-11-13 |
| 19.5 | An in-flight profile load survives `clear()` | Fixed (generation counter discards stale loads) | 2026-11-13 |
| 19.6 | Transient auth failures count as wrong passwords | Fixed (`AuthRetryableFetchException` → network error, no strike) | 2026-11-13 |
| 19.7 | Notification toggle ignored in background/terminated state | Fixed (`user_devices.notifications_enabled` filtered server-side) | 2026-11-13 |
| 19.8 | Invite matching is case-sensitive in the RPC | Fixed (`lower(btrim(...))` on email and code) | 2026-11-13 |
| 19.9 | Relative FCM service-account paths resolve from `config/` | Fixed (`path.resolve` from the Backend root) | 2026-11-13 |
| 19.10 | Login/register controllers are never disposed | Fixed (`dispose()` on every controller) | 2026-11-13 |
| 19.11 | Corrupted password hint in the register screen | **Clean** — both screens already used the same ten bullets | 2026-11-13 |
| 19.12 | Dead `AuthState` members and token getters | Fixed (`user`, both getters and the `_refreshToken` mirror deleted) | 2026-11-13 |
| 20.1 | Bucket optimistic toggles live in the screen | Fixed (`BucketState.toggleDone`; `_pendingChanges` deleted) | 2026-11-13 |
| 20.2 | A second drive reaction raises `23505` | Fixed (upsert on `(user_id, item_id)`) | 2026-11-13 |
| 20.3 | Drive filters and SELECT are inert | Fixed (client-side filter enum; SELECT deleted) | 2026-11-13 |
| 20.4 | Bucket checkbox lookup can throw after a realtime delete | **Clean** — 20.1 had already replaced `firstWhere` with `indexWhere` | 2026-11-18 |
| 20.5 | Bucket dates render as raw ISO strings | Fixed (`formatMediumDate` with a raw fallback) | 2026-11-18 |
| 20.6 | Mood timeline hardcodes the Italian locale | Fixed (`Localizations.localeOf(context)`) | 2026-11-18 |
| 20.7 | Favorites title is invisible in both themes | Fixed (`copyWith(canvas)` override removed) | 2026-11-18 |
| 20.8 | Dead game controls (View all, bell) | Fixed (reminder push and paged history) | 2026-11-18 |
| 20.9 | Avatar picker offers audio and documents | Fixed (`imagesOnly` flag on the picker sheet) | 2026-11-18 |
| 20.10 | App version cached forever after first install | Fixed (cache and storage key removed) | 2026-11-18 |
| 20.11 | Reaction changes bypass the drive sync cursor | Fixed (reaction trigger touches `drive_items.updated_at`) | 2026-11-18 |
| 21.1 | Add the documented `users.auth_id` FK | Fixed (`users_auth_id_fkey` `ON DELETE CASCADE`) | 2026-11-24 |
| 21.2 | Enforce cooldown and expiry in the cancellation trigger | Fixed (24 h cooldown and 7 d bound in `partnership_guard_status`) | 2026-11-24 |
| 21.3 | Enforce one accepted partnership in the trigger | Fixed (`EXISTS` single-partnership guard in `pending → accepted`) | 2026-11-25 |
| 21.4 | Persist the chosen username on signup | Fixed (`raw_user_meta_data->>'username'` with email fallback) | 2026-11-25 |
| 21.5 | Regenerate the pgdelta manifest | Fixed (`generate_pgdelta_manifest.js` + pre-commit hook) | 2026-11-25 |
| 21.6 | Add retention indexes | Fixed (btree indexes on `request_nonces` and four log tables) | 2026-11-25 |
| 21.7 | Drop dead catalog tables and drive-file metadata | Fixed (three catalog tables, `file_type_id` and `ft` join dropped) | 2026-11-25 |
| 21.8 | Fix the auth redirect allow-list | Fixed (`justus://auth/callback` and server callbacks in `config.toml`) | 2026-11-25 |
| 21.9 | Correct the Supabase docs contradictions | Fixed (docs clarification; no code change) | 2026-11-25 |
| 21.10 | Resolve the missing seed file | Fixed (`[db.seed]` disabled in `supabase/config.toml`) | 2026-11-25 |
| 21.11 | Register the `justus://` URL scheme on iOS | Fixed (`CFBundleURLTypes` with `justus` scheme in `Info.plist`) | 2026-11-25 |
| 21.12 | Index the cancellation-requester foreign key | Fixed (`idx_partnerships_cancel_requested_by` btree index) | 2026-11-25 |
| 22.1 | Correct the feature docs | Fixed (docs clarification; no code change) | 2026-11-25 |
| 22.2 | Correct the backend/Supabase docs | Fixed (docs clarification; no code change) | 2026-11-25 |
| 22.3 | Delete the dead notification helper | Fixed (`getReceiverInstallationId` and export deleted) | 2026-11-25 |
| 22.4 | Delete the unused `LanguageHelper` statics | Fixed (`languageForLocale` and `LanguageHelper.isSupported` deleted) | 2026-11-25 |
| 23.1 | Media auth + resolver tests | **Clean** — `ProtectedNetworkImage` and `/media/file` tests already present | 2026-11-25 |
| 23.2 | Retention pagination + five-table prune tests | **Clean** — 1001-row pagination and five-table prune tests already present | 2026-11-25 |
| 23.3 | Cross-account logout state test | **Clean** — logout cache, invitation and profile reset tests already present | 2026-11-25 |
| 23.4 | SQL trigger invariant tests | Fixed (`M1` auth-user delete cascade assertion added) | 2026-11-25 |
| 24.1 | Make active game-question creation atomic | Fixed (`game_get_or_create_question` `FOR UPDATE` + partial unique index) | 2026-11-25 |
| 24.2 | Fail closed when Android release signing is missing | Fixed (`gradle.taskGraph.whenReady` check; debug fallback removed) | 2026-11-25 |
| 24.3 | Keep partnership routing state consistent | Fixed (`AuthState.syncPartnership` + `_resolvePostAuthRoute`) | 2026-11-25 |
| 24.4 | Stop installation-id registration racing the logout revoke | Fixed (`_isLoggingOut` guard + `_waitForPendingRegistrations`) | 2026-11-26 |
| 25.1 | MainShell redirects to PartnerScreen after logout | Fixed (authentication-gated redirect + stale-callback recheck) | 2026-11-26 |
| 25.2 | Logout navigation depends on the caller lifecycle | Fixed (global navigator key replaces the caller context) | 2026-11-26 |
| 25.3 | PartnerScreen loads private data without an active session | Fixed (screen and state session guards) | 2026-11-27 |
| 25.4 | Stale PartnerState requests restore cleared data | Fixed (failed-lookup short-circuit + generation invalidation) | 2026-11-27 |
| 25.5 | RealtimeSync reconnects or polls after signedOut | Fixed (immediate signed-out disconnect and lifecycle guards) | 2026-11-27 |
| 25.6 | Signup confirmation does not prefill the login email | Fixed (pending signup email + one-shot login prefill) | 2026-11-27 |
| 26.1 | Add the shared couple emoji to Supabase schema | Fixed (`couple_emojis` column + active-partnership view) | 2026-11-30 |
| 26.2 | Add couple emoji support to the partnership model and repository | Fixed (model parsing + update method) | 2026-11-30 |
| 26.3 | Add partnership-scoped local storage for the couple emoji | Fixed (partnership-id-scoped preference) | 2026-11-30 |
| 26.4 | Add couple emoji state management to `ProfileState` | Fixed (cached state + repository update flow) | 2026-11-30 |
| 26.5 | Synchronize couple emoji changes through Realtime | Fixed (refresh with cancellation-aware cache retention) | 2026-11-30 |
| 26.6 | Make the existing emoji picker reusable | Fixed (state-agnostic picker callback) | 2026-11-30 |
| 26.7 | Replace the Drive reaction picker with the reusable emoji picker | Fixed (Drive reactions use shared picker) | 2026-11-30 |
| 26.8 | Add the couple emoji setting to ProfileScreen | Fixed (profile setting and translated labels) | 2026-11-30 |
| 26.9 | Display the shared emoji between the avatars | Fixed (emoji rendered in Home and Profile connectors) | 2026-11-30 |
| 26.10 | Display the cached couple emoji on the splash screen | Fixed (partnership-scoped local cache read) | 2026-11-30 |
| 26.11 | Update documentation for the shared couple emoji | Fixed (docs clarification; no code change) | 2026-11-30 |
| 26.12 | Add regression tests for the shared couple emoji flow | Fixed (regression coverage added) | 2026-11-30 |
| 27.1 | Add video selection to the Drive picker | Fixed (gallery video picker + MIME inference) | 2026-11-30 |
| 27.2 | Resolve missing MIME types correctly | Fixed (extension-based MIME inference; reject unknown types) | 2026-11-30 |
| 27.3 | Align video upload metadata with LightCompressor output | Fixed (compressed-file MIME and extension) | 2026-12-01 |
| 27.5 | Update media ownership validation and download authorization | Fixed (exact key-scope and record-membership checks) | 2026-12-02 |
| 27.6 | Update R2 cleanup for partnership-scoped storage | Fixed (partnership-scoped cleanup) | 2026-12-02 |
| 27.7 | Complete storage tests and documentation | Fixed (cross-partner coverage and storage docs) | 2026-12-02 |
| 27.10 | Remove Flutter-side Drive upload notification dispatch | Fixed (backend outbox owns Drive upload notifications) | 2026-12-02 |
| 27.11 | Fix audio MIME detection and classification in Drive | Fixed (shared MIME map + audio classification) | 2026-12-02 |
| 27.4 | Generate partnership-scoped R2 keys for Drive uploads | Fixed (partnership-scoped keys + image-only profile validation) | 2026-12-04 |
| 27.8 | Introduce a durable notification outbox and background worker | Fixed (database-backed outbox + retry worker) | 2026-12-04 |
| 27.9 | Enqueue Drive notifications during backend media completion | Fixed (atomic idempotent enqueue in completion RPC) | 2026-12-04 |
| 27.12 | Centralize notification outbox enqueueing | Fixed (shared SQL enqueue RPC) | 2026-12-04 |
| 27.13 | Add automatic retention for completed notification outbox records | Fixed (retention sweep for sent records) | 2026-12-04 |
| 27.14 | Handle notification API results instead of logging false successes | Fixed (logs distinguish queued, rejected and network failures) | 2026-12-04 |
| 28.1 | Enable limited Realtime synchronization for unpaired users | Fixed (three-mode bindings; unpaired users subscribe only to `partnerships`) | 2026-11-27 |
| 28.2 | Handle automatic transitions between Unpaired and Paired Realtime modes | Fixed (serialized mode transitions; stale profile clear/load) | 2026-11-27 |
| 28.3 | Add regression tests and update Realtime documentation | Fixed (mode-transition, lifecycle and event regression coverage; four docs updated) | 2026-12-01 |
| 28.4 | Prevent redundant Realtime configuration calls | Fixed (`RealtimeSyncScope` identity guard; unchanged IDs return before counters or timers reset) | 2026-12-01 |
| 28.5 | Fix Realtime propagation of anniversary date and partner name | Fixed (single partnership refresh; reactive partner-name observation) | 2026-12-01 |
| 28.6 | Keep Realtime connected while a partnership cancellation is pending | Fixed (`PartnerState.cancellation` identity fallback preserves the channel) | 2026-12-01 |
| 28.7 | Prevent unnecessary Realtime reconnections when opening system pickers | Fixed (lifecycle suspension tracking; picker round trips keep the channel) | 2026-12-01 |
| 29.1 | Show a partner-specific message when no partner is linked | Fixed (dedicated local error code; preserve lookup failures) | 2026-11-27 |
| 29.2 | Block account-invite emails to existing JustUS users | Fixed (existing-account lookup before dispatch) | 2026-11-27 |
| 29.3 | Fix partnership cancellation button overflow | Fixed (wrapped label in constrained row) | 2026-11-27 |
| 29.5 | Prevent logout button overflow on narrow ProfileScreen widths | Fixed (wrapped label in constrained row) | 2026-11-27 |
| 29.4 | Prevent duplicate installation-id requests when changing notification preferences | Fixed (pending FID lookup deduplication) | 2026-11-27 |
| 30.1 | Prevent GameScreen empty-state flicker on cold start | Fixed (`_noQuestionAvailable` initialized and restored to `true`) | 2026-12-01 |
| 30.2 | Stop replaying previously answered game questions | Fixed (`NOT EXISTS` excludes every previously used question code) | 2026-12-01 |
| 30.3 | Show an explicit all-questions-completed state | Fixed (availability probe distinguishes exhausted and empty catalogues) | 2026-12-01 |
| 31.1 | Shorten the Italian Bucket List title | Fixed (`I nostri sogni` replaces the Italian long title) | 2026-12-01 |
| 31.2 | Prevent invalid date labels when adding the first mood | Fixed (timeline entry waits for the server-confirmed timestamp) | 2026-12-01 |
| 31.3 | Prevent unnecessary Favorites reloads | Fixed (partnership-scoped cache plus `favorites_change_probe`) | 2026-12-02 |
| 32.1 | Exercise the production partnership route after login | Fixed (real login flow, production route table and MainShell) | 2026-12-03 |
| 32.2 | Keep real AuthState teardown in the disposal-race test | Fixed (real logout teardown with gated sign-out) | 2026-12-03 |
| 32.3 | Trigger logout through the actual ProfileScreen controls | Fixed (real profile controls and authenticated logout flow) | 2026-12-03 |
| 32.4 | Register logout feature-state cleanup through RealtimeSyncScope | Fixed (scope-wired cleanup and zone-safe cache writes) | 2026-12-04 |
| 32.5 | Start reset coverage from an authenticated AuthState | Fixed (real in-memory session exercises authenticated logout) | 2026-12-04 |
| 32.6 | Exercise PartnerScreen startup with production feature states | Fixed (production states and screen-owned startup loads) | 2026-12-04 |
| 32.7 | Exercise ProfileScreen lifecycle and actions with production state | Fixed (production state, RealtimeSyncScope and screen actions) | 2026-12-04 |
| 33.1 | Let MoodScreen load its own initial mood | Fixed (real app bootstrap loads `MoodState`) | 2026-12-05 |
| 33.2 | Dispatch Bucket lifecycle changes through Flutter's binding | Fixed (binding-dispatched pause/resume lifecycle) | 2026-12-06 |
| 33.3 | Test MoodRealtimeHandler through its registered entry point | Fixed (`handler.handle()` drives production-shaped payloads) | 2026-12-06 |
| 33.4 | Replace BaseState timing delays with completion signals | Fixed (`Completer` gates replace wall-clock waits) | 2026-12-06 |
| 33.5 | Replace GameState polling loops with completion gates | Fixed (repository `Completer` operations replace polling) | 2026-12-06 |
| 33.6 | Replace PartnerState started-flag polling with a Completer | Fixed (`started` Completer coordinates request start) | 2026-12-06 |
| 33.7 | Await signup confirmation event handling | Fixed (repository/listener completion replaces microtask counting) | 2026-12-07 |
| 34.1 | Make unconfigured Supabase mock operations fail closed | Fixed (`MOCK-SUPABASE-UNCONFIGURED` rejects unconfigured terminals) | 2026-12-08 |
| 34.2 | Check both partnership participants before accepting an invitation | Fixed (both-participant conflict check plus direct-UPDATE trigger guard) | 2026-12-08 |
| 34.3 | Serialize partnership acceptance against concurrent requests | Fixed (ordered transaction-scoped per-member advisory locks) | 2026-12-08 |
| 34.4 | Serialize outgoing partnership-request creation | Fixed (per-sender transaction-scoped advisory lock) | 2026-12-08 |
| 34.5 | Restore an automated test gate and reconcile the archived 8.8 reference | Fixed (Backend and Flutter CI jobs; opt-in SQL gate and corrected log reference) | 2026-12-08 |
| 34.6 | Decompose AuthState's unrelated responsibilities | Fixed (`AuthSessionService`, `InstallationRegistrar`, `PartnershipCoordinator`) | 2026-12-08 |
| 34.7 | Separate DriveState synchronization from media and favorite mutations | Fixed (three focused coordinators preserve the shared write queue) | 2026-12-08 |
| 34.8 | Reconcile SQL fixtures with the one-active-game-question index | Fixed (inactive duplicate fixtures plus a negative uniqueness assertion) | 2026-12-08 |
| 34.9 | Fix the missing role switch in rls_user_isolation section E | Fixed (authenticated role restored; fixture counts scoped) | 2026-12-08 |
| 35.1 | Add audio and PDF filters to Drive | Fixed (dedicated audio/PDF filter chips) | 2026-12-06 |
| 35.2 | Implement an in-app PDF viewer for Drive | Fixed (`pdfx` renders protected cached PDFs) | 2026-12-06 |
| 35.3 | Integrate PDF viewing with the unified media cache | Fixed (PDFs open through `MediaCacheService`) | 2026-12-06 |
| 35.4 | Add an interactive profile photo crop and confirmation screen | Fixed (shared `PhotoCropScreen` confirms before upload) | 2026-12-07 |
| 36.1 | Introduce a generic batch presigned upload endpoint | Fixed (shared batch presigning with descriptor validation) | 2026-12-04 |
| 36.2 | Migrate all media uploads to the generic batch endpoint | Fixed (single batch request; thumbnail failures isolated) | 2026-12-04 |
| 36.3 | Add correlated per-stage logging to Drive uploads | Fixed (upload IDs correlated through notification delivery) | 2026-12-04 |
| 37.1 | Introduce a unified `MediaCacheService` | Fixed (shared protected-media service with stable versioned keys) | 2026-12-02 |
| 37.2 | Unify image and thumbnail caching | Fixed (protected images use the shared cache manager) | 2026-12-02 |
| 37.5 | Cache video files before playback | Fixed (video playback uses the cached local file) | 2026-12-03 |
| 37.6 | Cache audio files before playback | Fixed (audio playback uses the cached local file) | 2026-12-03 |
| 37.3 | Deduplicate downloads and keep cache entries consistent | Fixed (invalidation generation discards stale downloads) | 2026-12-04 |
| 37.4 | Centralize cache limits, eviction and cleanup | Fixed (authoritative paged eviction and pinned active entries) | 2026-12-05 |
| 37.7 | Export cached media without downloading it again | Fixed (export filename extension follows stored media format) | 2026-12-05 |
| 37.8 | Discard in-flight media downloads that outlive a cache clear | Fixed (clear generation discards late downloads without retry) | 2026-12-05 |
| 38.1 | Remove the unnecessary first Drive tile highlight | Fixed (uniform tile decoration) | 2026-12-07 |
| 38.2 | Unify screen backgrounds and remove the redundant `surfaceSunken` token | Fixed (`canvas` backgrounds; redundant token removed) | 2026-12-07 |
| 38.3 | Prevent forwarding the device fingerprint to R2 | Fixed (backend auth headers excluded from signed R2 request) | 2026-12-08 |
| 38.4 | Fix backend timeout race and prevent duplicate response attempts | Fixed (single-shot timeout with request-scoped abort signal) | 2026-12-08 |
| 38.5 | Do not cache pre-execution validation errors in idempotency responses | Fixed (validation runs before idempotency caching) | 2026-12-08 |
| 38.6 | Apply custom rate-limit windows consistently across preset rules | Fixed (custom window applied to IP and user rules) | 2026-12-09 |
| 38.7 | Sanitize structured log entries before writing to stdout/stderr | Fixed (complete log records sanitized before serialization) | 2026-12-09 |
| 38.8 | Restrict mood visibility to the current accepted partnership | Fixed (partner reads require a matching non-null partnership id) | 2026-12-09 |
| 38.9 | Validate emoji entries | Fixed (database validator and check constraint) | 2026-12-09 |
| 38.10 | Keep `uploadId` out of Drive metadata and preserve correlation | Fixed (hosted RPC brought in line with tracked definition) | 2026-12-09 |
| 38.11 | Cascade game-question cleanup when a participant is deleted | Fixed (`ON DELETE CASCADE` on participant foreign keys) | 2026-12-09 |
| 39.1 | Restrict `user_devices` access to the backend | Fixed (client grants revoked; backend-only policy) | 2026-12-09 |
| 39.2 | Restrict direct client writes to `drive_items` to the backend | Fixed (authenticated read-only; backend writes retained) | 2026-12-09 |
| 39.3 | Make game, miss-you, mood and emoji tables client read-only | Fixed (read-only grants with controlled RPC write paths) | 2026-12-09 |
| 39.4 | Restrict identity-dependent RLS policies to `authenticated` instead of `PUBLIC` | Fixed (16 policy targets narrowed to `authenticated`) | 2026-12-09 |
| 39.5 | Revoke direct client privileges from backend-only tables | Fixed (client grants removed; service-role grants scoped) | 2026-12-10 |
| 39.6 | Remove unnecessary write privileges from read-only tables and views | Fixed (client grants reduced to `SELECT`) | 2026-12-10 |
| 39.7 | Restrict PostgreSQL default privileges for postgres and supabase_admin | Fixed (postgres defaults restricted; platform baseline verified) | 2026-12-10 |
| 39.8 | Extend RLS tests with explicit privilege and default ACL checks | Fixed (effective table, sequence and default ACL checks) | 2026-12-10 |
| 40.1 | Enforce the `answerReminder` cooldown atomically in the notification outbox | Fixed (sender-scoped advisory lock and outbox cooldown) | 2026-12-10 |
| 40.2 | Return persistent cooldown metadata through the notification API | Fixed (database-derived 429 metadata and retry header) | 2026-12-10 |
| 40.3 | Add an authenticated reminder cooldown synchronization endpoint | Fixed (authenticated sender-scoped cooldown lookup) | 2026-12-10 |
| 40.4 | Replace the local reminder cooldown with API-driven persisted state | Fixed (server timestamp persisted per user) | 2026-12-11 |
| 40.5 | Implement the global reminder countdown and lifecycle synchronization in Flutter | Fixed (countdown timer and existing foreground sync flow) | 2026-12-11 |
| 41.1 | Add a nullable soft-delete timestamp to `drive_items` | Fixed (`deleted_at` column; `updated_at` trigger preserved) | 2026-12-11 |
| 41.2 | Create separate active and deleted Drive views | Fixed (`v_drive_active_items` and `v_drive_deleted_items`) | 2026-12-11 |
| 41.3 | Migrate Drive consumers and remove `v_drive_dashboard` | Fixed (active/deleted views replace dashboard) | 2026-12-11 |
| 41.4 | Replace physical Drive deletion with backend soft deletion | Fixed (backend soft-delete RPC + R2 cleanup guard) | 2026-12-11 |
| 41.5 | Add paginated incremental tombstone reads to `DriveRepository` | Fixed (30-item tombstone pages and pagination) | 2026-12-11 |
| 41.6 | Align Drive and favorites probes with soft-deletion semantics | Fixed (active/deleted probe variants) | 2026-12-11 |
| 41.7 | Reconcile Drive tombstones through incremental synchronization | Fixed (coordinator tombstone reconciliation) | 2026-12-11 |
| 41.8 | Handle Drive tombstones through realtime batching | Fixed (deduplicated tombstone batches) | 2026-12-11 |
| 41.9 | Permanently purge Drive tombstones after 90 days | Fixed (90-day purge job and R2 cleanup) | 2026-12-12 |
| 41.10 | Finalize soft-delete regression coverage and documentation | Fixed (SQL/Flutter coverage and current docs) | 2026-12-12 |
| 41.11 | Recover stale Drive caches after extended offline periods | Fixed (partnership-scoped 90-day authority scan) | 2026-12-12 |
| 42.1 | Add the Drive Timeline Date Projection | Fixed (`createdAt` monthly/daily projection) | 2026-12-13 |
| 42.2 | Add localized Drive Timeline date labels | Fixed (`yMMMM` and `yMMMMEEEEd` formatting) | 2026-12-13 |
| 42.3 | Introduce the Drive Timeline view controller | Fixed (three-level `months`/`days`/`photos` controller) | 2026-12-13 |
| 42.4 | Create a protected Drive Timeline thumbnail widget | Fixed (protected thumbnails in timeline cells) | 2026-12-13 |
| 42.5 | Implement the continuous monthly Timeline grid | Fixed (continuous monthly sliver grid) | 2026-12-13 |
| 42.6 | Implement the continuous daily Timeline grid | Fixed (continuous daily sliver grid) | 2026-12-14 |
| 42.7 | Implement the selected-day Photos grid | Fixed (selected-day filtered photo grid) | 2026-12-14 |
| 42.8 | Integrate the Drive Timeline into `DriveScreen` | Fixed (level-aware Timeline integration) | 2026-12-14 |
| 42.9 | Preserve temporal context across Timeline level changes | Fixed (anchor and viewport context restoration) | 2026-12-15 |
| 42.10 | Implement single-level two-finger pinch navigation | Fixed (one-level pinch zoom transitions) | 2026-12-15 |
| 42.11 | Add the synchronized three-level Timeline slider | Fixed (shared controller synchronization) | 2026-12-15 |
| 42.12 | Replace manual Show More with automatic scroll pagination | Fixed (viewport-threshold pagination listener) | 2026-12-15 |
| 42.13 | Complete temporal groups through progressive pagination | Fixed (group completion via progressive pages) | 2026-12-16 |
| 42.14 | Reevaluate Timeline loading after in-flight zoom changes | Fixed (zoom-gated layout reevaluation) | 2026-12-16 |
| 42.15 | Add retry handling for failed Timeline pagination | Fixed (explicit pagination retry state) | 2026-12-16 |
| 42.16 | Preserve Timeline context across synchronization updates | Fixed (revision-gated context restoration) | 2026-12-16 |
| 42.17 | Replace the Timeline level slider with a minimal control | Fixed (compact zoom rail) | 2026-12-16 |
| 42.18 | Require a non-null Drive item creation timestamp | Fixed (`created_at NOT NULL DEFAULT now()`) | 2026-12-17 |
| 42.19 | Trigger pagination after initial layout and filter changes | Fixed (layout/filter reevaluation listener) | 2026-12-17 |
| 43.1 | Configure and validate GitHub Actions release inputs | Fixed (credential checks and secret/variable separation) | 2026-12-16 |
| 43.2 | Build, publish and atomically register a signed Android release | Fixed (signed APK publication and atomic metadata replacement) | 2026-12-16 |
| 43.3 | Configure the Runtime Sentry Release | Fixed (explicit runtime release; suppress SDK auto-detection) | 2026-12-17 |
| 43.4 | Create the GitHub Actions Release Workflow | Fixed (main-only Backend Sentry release workflow) | 2026-12-17 |
| 44.1 | Instrument existing HTTP requests with privacy-safe Sentry performance spans | Fixed (privacy-safe time-to-response-header spans) | 2026-12-17 |
| 44.2 | Implement the Shared Cron Monitoring Wrapper | Fixed (outcome-aware Cron Monitoring check-ins) | 2026-12-17 |
| 44.3 | Make All Nine Retention Jobs Report Their Actual Outcomes | Fixed (explicit outcomes for all nine retention jobs) | 2026-12-17 |
| 44.4 | Integrate Cron Monitoring and Configure the Nine Sentry Monitors | Fixed (monitored startup and interval executions) | 2026-12-17 |
| 45.1 | Add `profile_onboarding_completed_at` to `user_profiles` | Fixed (nullable column, no backfill) | 2026-12-18 |
| 45.2 | Add individual couple onboarding timestamps to `partnerships` | Fixed (per-member nullable timestamp columns) | 2026-12-18 |
| 45.3 | Extend `v_active_partnership` with both couple onboarding timestamps | Fixed (both timestamps exposed in view) | 2026-12-18 |
| 45.4 | Add `profile_update_display_name(p_display_name)` RPC | Fixed (`SECURITY INVOKER` caller-scoped update RPC) | 2026-12-18 |
| 45.5 | Add `profile_complete_onboarding(p_display_name)` RPC | Fixed (atomic name update and `COALESCE` completion stamp) | 2026-12-18 |
| 45.6 | Add `partnership_update_couple_emojis(p_partnership_id, p_couple_emojis)` RPC | Fixed (accepted-member checked emoji update RPC) | 2026-12-18 |
| 45.7 | Add `partnership_update_anniversary_date(p_partnership_id, p_anniversary_date)` RPC | Fixed (accepted-member checked anniversary update RPC) | 2026-12-18 |
| 45.8 | Add `partnership_complete_onboarding(p_partnership_id, p_couple_emojis, p_anniversary_date)` RPC | Fixed (composite RPC reusing updates and stamping caller) | 2026-12-18 |
| 45.10 | Add `profileOnboardingCompletedAt` to `User` and profile queries | Fixed (model field, JSON/cache round-trip, profile queries) | 2026-12-18 |
| 45.11 | Add couple onboarding timestamps to `PartnershipResponse` | Fixed (parsed timestamp fields and `copyWith`) | 2026-12-18 |
| 45.12 | Replace direct display-name update with RPCs in `UserRepository` | Fixed (`profile_update_display_name` and `profile_complete_onboarding` calls) | 2026-12-18 |
| 45.13 | Route anniversary updates through `partnership_update_anniversary_date` | Fixed (repository calls RPC instead of table update) | 2026-12-18 |
| 45.14 | Route couple emoji updates through `partnership_update_couple_emojis` | Fixed (repository calls RPC instead of table update) | 2026-12-19 |
| 45.15 | Add `PartnershipRepository.completeCoupleOnboarding` RPC call | Fixed (`partnership_complete_onboarding` repository call and cache clear) | 2026-12-19 |
| 45.16 | Align `ProfileState`/`ProfileScreen` with RPC-backed onboarding writes | Fixed (RPC-backed state methods and UI wiring) | 2026-12-19 |
| 45.17 | Decouple notification technical init from OS permission prompts | Fixed (prompt-free initialization; permission only on user action) | 2026-12-19 |
| 45.18 | Default `StorageService.getNotificationsEnabled()` to false | Fixed (missing key returns `false`) | 2026-12-19 |
| 45.19 | Add shared permission-aware notification enable flow | Fixed (shared toggle flow; denial forces OFF) | 2026-12-19 |
| 45.20 | Implement Personal Onboarding screen | Fixed (prefilled onboarding screen with ordered save flow) | 2026-12-19 |
| 45.21 | Implement Couple Onboarding screen | Fixed (role-aware onboarding screen with live refresh) | 2026-12-19 |
| 45.22 | Extend Realtime partnership refresh to update onboarding controls | Fixed (`PartnerState` refresh on every partnership update) | 2026-12-19 |
| 45.28 | Implement Success Screen with three tab destinations | Fixed (`OnboardingCompleteScreen` routing to Drive, Mood and Home) | 2026-12-19 |
| 45.23 | Add onboarding routes to `AppRoutes` and `generateAppRoute` | Fixed (three onboarding routes registered) | 2026-12-19 |
| 45.24 | Extend post-auth resolver with onboarding checks and error handling | Fixed (timestamp-ordered resolver; safe error fallback) | 2026-12-19 |
| 45.25 | Route all `PartnerScreen` completion paths through the central resolver | Fixed (accept, restore and decline use resolver) | 2026-12-20 |
| 45.26 | Add root-level coordinator for online partner acceptance transition | Fixed (`PostAuthNavigationCoordinator` and observer) | 2026-12-20 |
| 45.27 | Guard direct `MainShell` entry against skipping onboarding | Fixed (`MainShellEntryGuard` redirects incomplete onboarding) | 2026-12-20 |
| 45.29 | Run end-to-end validation gate for onboarding | Fixed (SQL, analyze and Flutter gate passed; device E2E unverified) | 2026-12-20 |
| 45.9 | Add SQL tests for onboarding schema, RPCs, permissions and rollback | Fixed (SQL coverage; column-scoped grants and stamp helpers) | 2026-12-21 |
| 46.1 | Include APK SHA-256 in release metadata, server API and Flutter model | Fixed (required lowercase 64-hex `sha256` across metadata, API, model) | 2026-12-18 |
| 46.2 | Harden and execute the release workflow preflight | Fixed (package identity check and verified workflow run) | 2026-12-19 |
| 46.3 | Move the automatic update check into the app startup flow | Fixed (splash startup check shared via root provider) | 2026-12-19 |
| 46.4 | Download APK inside the app with progress and retry | Fixed (streaming downloader with progress and Retry) | 2026-12-19 |
| 46.5 | Verify downloaded APK SHA-256 before allowing installation | Fixed (`VerifiedApk` boundary with streaming SHA-256 verification) | 2026-12-19 |
| 46.6 | Integrate Android package installer and unknown-sources permission flow | Fixed (`MethodChannel` installer, FileProvider and permission flow) | 2026-12-19 |
| 46.7 | Enforce mandatory updates app-wide and suppress duplicate prompts | Fixed (root `UpdateGate` and single in-flight prompt) | 2026-12-20 |

---

## Decisions of record

Non-obvious constraints that still bind the code. Each one now lives in its owning doc; do not "fix" them back without reading the doc.

1. **The Supabase SDK owns the session.** The client refreshes via `auth.refreshSession()`; the Node backend exposes no refresh endpoint (the `POST /api/v1/auth/refresh` proxy was deleted in 1.6). gotrue serializes concurrent refreshes per refresh token, so the 401-retry path and the SDK's auto-refresh spend the one-time token once. → `docs/features/authentication/session-token-security/doc.md` § Refresh Flow.
2. **The token-lifetime cap is a drift guard, not a policy.** `MAX_ACCESS_TOKEN_LIFETIME_SEC` has no default and fails fast at startup; it must be ≥ the Supabase Auth JWT expiry (both 3600 today). → same doc, § Token Lifetime & Policy Enforcement.
3. **Turnstile runs in Managed mode in the app and is validated by Supabase Auth.** The single-use `captchaToken` cannot also be consumed by the backend, so no backend verification exists by design; the backend only does risk assessment (strikes / IP / device locks). → `docs/features/authentication/login-registration/doc.md` § Turnstile.
4. **Partnership-scoped cache keys are an invariant.** Feature caches are `base:<partnership_id>`, checkpoints `chk_x:<partnership_id>`; a partnership transition purges base/old/new scopes. Depends on `partnerships.id` never being reused. → `docs/app/storage-and-caching/doc.md` § Cross-partnership checkpoint namespacing.
5. **Checkpoint writes are epoch-gated.** A checkpoint computed by a fetch is discarded if a `clear()` (logout, wipe, partnership switch) landed while the fetch was in flight, so a stale snapshot cannot resurrect purged data. → same doc, § How checkpoints work.
6. **Theme and language preferences deliberately survive logout and wipe.** They are user preferences, not account data. → `docs/features/authentication/account-lifecycle/doc.md` § Local Storage Cleanup, `docs/app/theming/doc.md`.
7. **The 15 MB upload cap is a pre-compression hard limit, by design.** It rejects large *source* files before compression; it is not a bug. → `docs/features/shared-drive/doc.md` § 15 MB Size Limit.
8. **Own profile photos are cache-versioned; partner avatars are not.** The locally stored `profile_pic_version` is the own avatar's cache key; the partner's avatar has no local version to key on. → `docs/app/storage-and-caching/doc.md`, `docs/features/profile-settings/doc.md`.
9. **One signing secret, recovered on demand.** A signed request with no `request_binding_secret` triggers one deduplicated `/auth/session-sync` retry (30 s cooldown) and otherwise fails closed — a signed call is never sent unsigned. → `docs/features/authentication/session-token-security/doc.md` § Binding Secret & HMAC Request Signing.
10. **A force update is mandatory whatever the local build.** `mandatory = forceUpdate || localBuild < minBuild`, so `forceUpdate` alone blocks dismissal even above `minBuild`. Non-dismissibility needs **both** `barrierDismissible: false` and `PopScope(canPop: false)`: a barrier tap pops through `Navigator.maybePop`, which `PopScope` also blocks, so either flag alone lets the other regress unnoticed. → `docs/features/miss-you/doc.md` § Force Update Dialog Behavior.
11. **Change detection is cursor-based, not payload-diff-based.** No client-side field comparison exists; the tested contract is that an unchanged server timestamp costs zero fetches and zero checkpoint writes. A "payload with no changed field produces no refetch" guarantee does not exist and must not be reintroduced. → `docs/app/storage-and-caching/doc.md` § Tests.
12. **Source-scan tests must fail loudly, never vacuously.** A scan that resolves no files, or accepts a fallback constant when a lookup misses, reports success over nothing; the scan-based tests share `test_helpers/source_scan.dart`, which resolves `lib/` at runtime, throws on an empty file list and strips comments. → `docs/app/architecture/doc.md` § Tests.
13. **A logged-out device token is deleted, not marked inactive.** `user_devices` has no revocation column and delivery reads every row for the user, so removing the row *is* the deactivation; the audit FKs to `user_devices(id)` are `ON DELETE SET NULL`, so the history survives. → `docs/features/authentication/account-lifecycle/doc.md` § Token Revocation.
14. **Only the current session survives a password change — `signOut(scope: others)`, never `global`.** `global` would also sign out the device that changed the password, and `others` fires no `signedOut` event, so the revoke cannot re-enter the logout teardown. → `docs/features/authentication/account-lifecycle/doc.md` § Other-Session Revocation.
15. **A password change also revokes every other device's push registration immediately.** The 30-day age sweep is a backstop only: the change exists to cut off a possibly-stolen device, so FCM must stop within the request, not 30 days later. → `docs/app/notifications/doc.md` § Backend other-device revocation.
16. **`user_devices.session_id` deliberately carries no foreign key.** An `auth.sessions` row is gone before the sweep runs, and an `ON DELETE SET NULL` FK would null the very pointer the prune reads; the session-linked prune runs as a `service_role` RPC instead. → `docs/features/authentication/account-lifecycle/doc.md` § Notification Cleanup.
17. **Password complexity is enforced by the native GoTrue config, not an Auth hook.** Same guarantee with no extra code to drift; the tracked `supabase/config.toml` records the intended policy and `config diff` is the guard, not the deployment mechanism. → `docs/features/authentication/login-registration/doc.md` § Password Validation.
18. **The device fingerprint is a device attribute and survives logout and wipe.** It is not user data; the backend strike key is `sha256(email)+sha256(deviceFingerprint)+ip`, so minting a new UUID per logout silently reset the lockout schedule. → `docs/app/storage-and-caching/doc.md` § Logout Behavior.
19. **No shared store (Redis/KeyDB): the backend is single-instance by design.** Rate-limit buckets, login strikes and idempotency keys are per process and cleared by a restart; the accepted exposure is documented per mechanism rather than fixed, and nonce replay is closed separately by the database `UNIQUE` constraint. → `docs/backend/security/doc.md` § Multi-Instance Vulnerability Analysis Matrix.
20. **Error diagnostics are gated on an explicit `ENABLE_ERROR_DETAILS` flag, not `NODE_ENV`.** The gate covers the message as well as `details`/`stack`, because a copied `err.message` carried the same disclosure class in any non-production container. → `docs/backend/error-handling/doc.md` § End-to-End Error Flow Map.
21. **Partner emails exist only for accounts that do not exist yet.** A pairing request (`POST /auth/invite`, email + 6-char code) never sends an email — the recipient must already have an account, so the request is delivered in-app plus push. The one partnership-related email is the Supabase Auth **"Invite user"** template, sent by `POST /auth/invite-user` (`admin.auth.admin.inviteUserByEmail`, signed + rate-limited 5/user, 10/IP), which is **account-only**: it writes no `partnerships` row, so pairing still needs the invitee's code afterwards. An address that already has an account gets `409 API-VALIDATION-002` (GoTrue `email_exists`/`user_already_exists`); an invited-but-unconfirmed address is re-invited. → `docs/features/partnership/doc.md` § Email Policy, `docs/audits/email.md`.
22. **A device that cannot produce a push identifier is never registered.** The platform guard and the schema check live in one shared registration path, so startup, login and locale sync cannot drift apart; a shared placeholder on the globally-unique registration column would re-point one device's push target between unrelated accounts. (The FCM token was later replaced by a Firebase Installation ID; the guard moved with it.) → `docs/app/notifications/doc.md` § Platform Support, § Installation ID Registration.
23. **A concurrent profile load joins the load already in flight.** `loadProfile()` hands the running load to a second caller instead of skipping it, and a forced caller chains a fresh load after it, so no caller is left with empty state. → `docs/app/architecture/doc.md` § State-scoped observations.
24. **The drive cursor is inclusive (`gte`), not strict.** The merge replaces rows by id, so re-fetching the boundary rows is idempotent, and the `updated_at` trigger writes `NOW()` (transaction start), which makes equal timestamps reachable. → `docs/app/storage-and-caching/doc.md` § Per-checkpoint analysis.
25. **The `debug_` prefix on the wipe RPC is deliberate.** The RPC is `service_role`-only and reachable only from the `kDebugMode` debug tile, so renaming it would advertise a debug-only tool as a production RPC; the developer-only scope is documented instead. → `docs/supabase/database-logic/doc.md` § `debug_wipe_couple_data(p_user_id integer)`.
26. **An RPC error travels as `CODE: text` and the client resolves it.** Every raise carries a stable app error code, the backend keeps the code and the client maps it through `ErrorCodes` to the ARB string; the Postgres text is a developer-facing note and never reaches a release UI. → `docs/app/localization/doc.md` § Alignment Audit & Findings.
27. **A failing change check means "assume changed and refetch".** The `hasChanges()` await is wrapped in `try`/`catch`; the error goes to `ErrorHandler.handle`, the fallback is `changed = true` and the network fetch still runs, so the caller's future never rejects. → `docs/app/state-management/doc.md` § loadWithChangeDetection.
28. **A log record is projected onto exactly the columns of its target table.** One extra key makes Postgres reject the whole row, so each logger function writes only its table's columns and nests the rest in `error_json`; `request_id` is a `uuid` column, so a client-supplied `X-Request-Id` is accepted only when it parses as a uuid. → `docs/backend/error-handling/doc.md` § Backend Logging Infrastructure & Supabase Tables.
29. **A `partnerships` row can never be created by a client.** There is no INSERT policy at all — not even a `status = 'pending'` one — so the backend calling `partnership_request` as `service_role` is the only creator and the table's `'accepted'` default is unreachable through PostgREST. → `docs/supabase/rls/doc.md` § Detailed Policy Categorization & Analysis (`partnerships`).
30. **Partnership membership is immutable on every row and for every caller.** The `partnership_guard_status` trigger rejects any change to `user_id_1` / `user_id_2` instead of carving out an accepted-only or service-role path, because no flow legitimately writes those columns; the unconditional rule is smaller and stronger than a conditional one. → `docs/supabase/rls/doc.md` § Detailed Policy Categorization & Analysis (`partnerships`).
31. **A member may delete only a `pending` partnership row.** The `DELETE` policy carries `status = 'pending'`, so neither member can cascade away the couple's shared history; withdrawing a request stays available to either member. → `docs/supabase/rls/doc.md` § Detailed Policy Categorization & Analysis (`partnerships`).
32. **Identity columns are pinned by a trigger, not a `WITH CHECK`.** A policy cannot read the old row (and a same-table subquery recurses), so `users_guard_identity` rejects client changes to `auth_id` / `email` while `postgres` / `service_role` keep the provisioning and verified-flow path. → `docs/supabase/schema/doc.md` § Database Triggers & Automation.
33. **Every function pins its own ACL in its schema file.** `default_privileges.sql` grants `anon` EXECUTE to functions `postgres` creates after it takes effect, and `REVOKE … FROM PUBLIC` does not remove that named grant, so each function file must revoke `PUBLIC` and `anon` explicitly; apply order is not a security control. → `docs/supabase/database-logic/doc.md` § Non-Obvious Database-Side Behaviors.
34. **`override_sender_id` stays as a backend-only parameter.** The forgery needed client EXECUTE, which 11.1 revoked; the backend supplies the sender from the JWT-verified profile, so removing the parameter would either reopen client execution or duplicate the RPC's validation in Node. → `docs/features/partnership/doc.md` § Security & Authorization Boundaries.
35. **A notification receiver comes from the partnership, never from the body.** A sender without an accepted partner fails closed with `AUTH_FAIL_004` instead of having a body `receiverId` honoured, which closes the partnerless spam / wake-up primitive. → `docs/app/notifications/doc.md` § Backend Dispatch.
36. **The database insert is the authoritative nonce check.** `consumeNonce` inserts into `request_nonces` before writing the in-memory map and treats `23505` as a replay; the map is only a cache of nonces this process has already accepted. → `docs/backend/security/doc.md` § 3. Nonce Store & Replay Prevention.
37. **The `session_is_live` check fails open on an RPC error.** GoTrue already rejects a deleted session and enforces `not_after` at refresh, so the database check is defence in depth; a database outage must not take authentication down. → `docs/backend/security/doc.md` § 4. JWT Verification & Session Binding.
38. **The limiter runs before validation on purpose.** Malformed requests still consume a rate-limit slot, so a typo flood is throttled instead of free; the unreachable `/notify/:type` route was deleted rather than reordered because no client calls it. → `docs/backend/api-architecture/doc.md` § 3. Push Notification Endpoints.
39. **All authenticated mutations are signed, and the boundary is a test.** `/users/wipe`, `/notify/partner` and `/auth/invite` carry `signed(...)` and the client sets `requireSignature: true`; a wipe sends an explicit `{}` because the client hashes the empty string while `express.json()` hands the server `{}`. `signing-boundary.test.js` walks the router so a new route cannot silently join the wrong set. → `docs/backend/security/doc.md` § 1. HMAC-SHA256 Request Signing.
40. **Several `pending` invitations to one recipient are allowed; an `accepted` or `cancelled` row blocks a new request.** Receiving multiple invitations is legitimate, while a recipient who already holds an `accepted` or `cancelled` row could never accept another. → `docs/features/partnership/doc.md` § Transition & Invariant Rules (Recipient Availability).
41. **The debug wipe is per-couple, not per-user.** `debug_wipe_couple_data(p_user_id)` resolves the caller's `accepted` partnership, deletes the couple's shared rows and both members' user-scoped rows, and keeps the `partnerships` row so the debug pair stays connected ("Reset everything except account"). A caller with no accepted partnership clears only their own user-scoped rows; `pending`/`cancelled` rows are not a couple and are left untouched. The `debug_` prefix is still deliberate (decision 25). → `docs/features/profile-settings/doc.md` § Edge Cases, `docs/supabase/database-logic/doc.md` § `debug_wipe_couple_data(p_user_id integer)`.
42. **The mood timestamp and checkpoint come from the server, never the device clock.** `mood_set` returns the inserted `public.moods` row and the client reads `created_at` from it; the `kMoods` checkpoint is the newest `created_at` actually returned. The optimistic entry keeps the previous server timestamp until the response arrives, so an in-flight checkpoint write cannot ingest a future device value, and `_updateMoodsCheckpoint` logs and resets a stored checkpoint that is ahead of the newest returned row (legacy device-clock checkpoints). The guard only runs on a fetch: a legacy future checkpoint can still suppress a cold-start fetch until an update or realtime event triggers one. → `docs/features/mood/doc.md` § Timestamps & Ordering, `docs/supabase/database-logic/doc.md` § `mood_set(p_emoji_char text)`.
43. **The cancellation-accept endpoint identifies the actor by internal profile id, not the auth UUID.** `partnerships.user_id_1`/`user_id_2` and `partnership_cancel_accept(p_actor_id integer)` use `users.id`, so the controller must pass `req.user.profileId`; the Supabase UUID in `req.user.id` belongs only to auth/session concerns. → `docs/backend/api-architecture/doc.md` § `POST /api/v1/partnership/cancel/accept`, `docs/features/partnership/doc.md` § Acceptance.
44. **The backend was migrated to the `drive_items` schema, not the schema to the backend.** `name` (R2 key) and `partnership_id` already back `v_drive_dashboard` and the Flutter model, so adding `filename` / `user_id` / `partner_id` columns would duplicate state and require a data migration. → `docs/features/shared-drive/doc.md` § Architecture & Component Mapping.
45. **An R2 orphan-sweep read failure aborts the run before any deletion.** Treating an unread key source as empty would mark live objects as orphans; the sweep logs `retention.r2_orphan.failed` per source and skips the delete pass instead. → `docs/backend/infrastructure/doc.md` § Background Maintenance & Retention Jobs.
46. **The binding secret rotates on every session-bind and is never reused; a lost response is healed by the client.** The server cannot know whether the previous secret reached the client, so reusing it would weaken the rotation; `_safeCall` treats `SEC-AUTH-002` as a stale secret, re-binds and retries once with the new one. → `docs/features/authentication/session-token-security/doc.md` § Binding Secret & HMAC Request Signing (Secret Lifecycle, Client-side Recovery).
47. **The app's local notification owns the iOS foreground.** `setForegroundNotificationPresentationOptions()` stays at the API defaults (`alert/badge/sound: false`) while `onMessage` posts the localized local notification, so an FCM message cannot render twice. → `docs/app/notifications/doc.md` § Foreground (app in focus).
48. **Push registration records the app locale, not the OS locale.** Every registration path sends `LanguageHelper.currentLocaleCode()`; the server's English `DEFAULT_LOCALE` is only the fallback for legacy rows whose `locale` is null or unsupported, so it is not a mismatch to align with the app's Italian default. → `docs/app/notifications/doc.md` § Localization.
49. **Grid media never falls back to the full-size object.** `DriveItem.contentThumb` returns the stored thumbnail key or `null`, and a missing thumbnail renders a type placeholder; restoring the old `content` fallback would re-introduce one full-file download per grid tile. → `docs/features/shared-drive/doc.md` § Complete Upload Pipeline Trace.
50. **Profile caches use a PII-free serializer.** `saveUserProfile`/`savePartnerProfile` write `User.toCacheJson`, which omits `email`/`auth_id` but keeps `partnershipCode` for the share-code tile; `toJson` remains the network shape. → `docs/app/storage-and-caching/doc.md` § Security Considerations.
51. **Session binding fails closed on a lookup error or a missing fingerprint.** A `session_bindings` read error is `DB_READ_001` (500), not "no row", and a missing `X-Device-Fingerprint` is `AUTH_FAIL_006` when the row has a hash; treating either as "no binding" silently disables the control. → `docs/backend/security/doc.md` § 4. JWT Verification & Session Binding.
52. **Request signatures cover the raw bytes, not the sanitized body.** `express.json({ verify })` stores `req.rawBody`; the HMAC hashes it (falling back to `req.body` only when absent) while handlers still receive the sanitized body, so sanitization cannot invalidate a correctly signed payload. → `docs/backend/security/doc.md` § 1. HMAC-SHA256 Request Signing.
53. **Storage keys are owner-scoped twice.** Completion requires the caller's profile id as the path segment immediately before the file name for both `filename` and `metadata.thumbnail`, and deletion removes a thumbnail only under the main object's directory prefix, so a row cannot point the purge at another user's object. → `docs/features/shared-drive/doc.md` § Item Deletion Flow.
54. **A media upload folder is allowlisted, not free-form.** `POST /media/upload-urls` accepts only `uploads` or `profile`, because those are the two roots the account wipe and the orphan sweep cover; a new folder would create objects that survive deletion. → `docs/backend/api-architecture/doc.md` § `POST /api/v1/media/upload-urls`.
55. **A `/media/file` key is signed only after it resolves to an owned row.** The key must match `drive_items.name`, `drive_items.metadata.thumbnail` or `user_profiles.profile_pic_url` and belong to the caller's accepted partnership (or the caller's own profile); an arbitrary requested key is never signed. → `docs/backend/api-architecture/doc.md` § `GET /api/v1/media/file`.
56. **Orphan-sweep reference reads always paginate.** PostgREST truncates an unpaginated read at `max_rows` (1000), and treating the truncated set as complete deletes live objects, so every reference source goes through `readAllPages()` and a failed page aborts the whole sweep. → `docs/audits/data-retention.md` § 3b. Cloudflare R2 Orphaned-Finalized-Object Cleanup.
57. **A database read error is never a "no partner"/"not found" result.** Partnership and profile helpers surface the failure as `DB-READ-001`, because callers translate `null` into an authorization or not-found response and a wipe would then skip the partnership's Drive prefix or the partner's profile prefix. → `docs/features/partnership/doc.md` § Component Roles.
58. **Express 5 `req.query` is replaced, never assigned.** The prototype getter has no setter, so middleware installs the parsed object with `Object.defineProperty(..., { configurable: true })`; a plain assignment is a silent no-op (and throws only in strict mode). → `docs/backend/security/doc.md` § 7. Input Sanitization.
59. **An empty CORS allowlist denies every origin.** Failing open would let an unset `ALLOWED_ORIGINS` admit any website; only the development private-origin branch (localhost/`192.168.*`) remains unconditional. → `docs/backend/security/doc.md` § 12. Cross-Origin Resource Sharing (CORS).
60. **The notification toggle is enforced on the server, not in the client handler.** A device-local preference cannot be read by FCM, and data-only payloads are not guaranteed to be delivered in the background on iOS, so each installation's `notifications_enabled` column decides delivery and a legacy body that omits it must not reset the stored value. → `docs/app/notifications/doc.md` § Backend Dispatch.
61. **A reaction write is a drive item change.** The parent `drive_items.updated_at` must move on every reaction insert, update and delete, because the incremental cursor keys on `drive_items` and would otherwise miss a reaction made while the app was closed. → `docs/features/shared-drive/doc.md` § Revalidation Probe.
62. **The shared emoji cache survives a reversible cancellation.** Clear it only after the partnership is gone and no pending cancellation exists, so a reversible cancellation does not lose the shared setting. → `docs/app/storage-and-caching/doc.md` § SharedPreferences — Feature Caches.
63. **Treat `supabase_admin` default privileges as a platform baseline, not application-owned configuration.** Hosted Supabase does not permit the project to alter that role's defaults; keep application-created objects under `postgres` defaults and extensions out of `public`. → `docs/supabase/rls/doc.md` § Default Privileges.
64. **SSH release connection details stay in GitHub Secrets, not repository variables.** Variables are unmasked and can be exposed to workflows triggered from forks of this public repository. → `docs/audits/secrets.md` § 5. GitHub Actions Release Configuration.
65. **Backend Sentry must not block startup when release identity or SDK initialization is unavailable.** Telemetry remains optional so a Sentry configuration failure cannot take down the application. → `docs/backend/infrastructure/doc.md` § Application Startup & Initialization Sequence.
66. **The Backend Sentry release workflow does not deploy the Backend.** The existing webhook owns production deployment; this workflow only manages Sentry release metadata. → `docs/backend/error-handling/doc.md` § Backend Sentry release workflow.
67. **Flutter release and runtime events use `justus-flutter@<version>+<build>` with the build as dist.** Keeping the runtime identifier aligned with the release workflow associates events with the uploaded artifacts. → `docs/app/architecture/doc.md` § Entry Point & Bootstrap Sequence.
68. **A legitimate skipped job maps to Sentry `ok`, while an unknown outcome maps to `error`.** Sentry has no skipped check-in status, and an unrecognized result must not make an unsuccessful run look successful. → `docs/backend/error-handling/doc.md` § Cron monitoring wrapper.
69. **Sentry Cron schedules use `interval` to mirror the jobs' `setInterval()` execution.** This avoids representing elapsed-time timers as calendar-based schedules; the recorded timezone is informational. → `docs/backend/infrastructure/doc.md` § Sentry Cron Monitors.
70. **Onboarding timestamps are stamped write-once through column-scoped database grants.** Table-level `UPDATE` is revoked from client roles on `user_profiles` and `partnerships`, only the columns exposed by RLS policies carry column-level `UPDATE`, and the completion timestamps are set by fixed-`search_path` `SECURITY DEFINER` helpers with `COALESCE(existing, now())`; any new client-write column must be added to the explicit grant. → `docs/supabase/rls/doc.md` § Implementation Status.
71. **Notification permission is requested only on an explicit user toggle action, and fresh installs default to off.** Initialization is prompt-free and a missing `notifications_enabled` preference is `false`, so an install registers disabled until the user opts in and denial leaves storage and backend sync off. → `docs/app/notifications/doc.md` § Overview, § Client Rendering.
72. **Only a SHA-256-verified APK can cross the installer boundary.** Metadata `sha256` must be lowercase 64-hex before download, `ApkVerifier` streams the file and compares the digest, and only a match produces the `VerifiedApk` accepted by `ApkInstaller.install`; a mismatch deletes the file and never invokes the installer. → `docs/app/architecture/doc.md` § Version Checking.

## Test isolation boundaries
- **Direct PartnerState method tests** — calling `fetchPartnership()` or `refreshFromRealtime()` directly is valid in state-unit tests that explicitly exercise those methods. Integration tests covering application bootstrap, navigation or screen startup must use the corresponding production entry points (see items 32.1–32.7).
- **DriveItemScreen preloaded item fixtures** — seeding `DriveState.singleItem` before mounting the detail screen represents the parent-to-detail handoff. The screen consumes the selected item rather than owning its initial fetch. Do not remove this setup unless production load ownership changes.
- **RealtimeSyncService unit tests** — direct service configuration with mocked feature states is valid for subscription and payload tests. Application-scope integration must separately exercise `RealtimeSyncScope` provider wiring, callback registration and disposal (see item 32.4).
- **Backend route middleware stubs** — authentication and signing middleware may be stubbed in route-focused tests. The real middleware pipeline must remain covered by `security-integration.test.js`. Do not require every route test to duplicate the full security integration.