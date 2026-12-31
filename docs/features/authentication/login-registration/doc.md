# Login & Registration Flow - JustUS

## Overview

This document provides a comprehensive reverse-engineered analysis of the **Login** and **Registration** flows in the JustUS application. It traces the complete execution paths from the Flutter mobile frontend UI through client-side validation, Cloudflare Turnstile CAPTCHA challenges, backend middleware and security risk services, to Supabase Auth and database trigger executions.

The authentication subsystem in JustUS relies on a hybrid architecture:
- **Client Application**: Flutter (Android) utilizing Provider (`AuthState`, `AuthRepository`, `CaptchaService`).
- **Identity Provider & Auth DB**: Supabase Auth (`supabase_flutter` SDK) managing credentials, JWT generation, email redirects, and PostgreSQL user profile triggers (`user_create_from_auth`).
- **Security & Risk Backend**: Node.js / Express API (`Backend/features/auth`) enforcing IP and device rate limiting, pre-login risk assessment, device token updates, and session binding tracking.

---

## Registration Flow

### Complete Execution Trace

```
Flutter UI (RegisterScreen)
   │
   ├── 1. Form Input & Parsing (name, email, password)
   │
   ├── 2. Client Validation (Validators.validateRequired, validateEmail, validatePassword)
   │
   ├── 3. CAPTCHA Verification (CaptchaService.getCaptchaToken -> Cloudflare Turnstile modal)
   │
   ├── 4. Supabase Auth Registration (sbClient.auth.signUp)
   │        │
   │        ▼
   │     Supabase Auth Server
   │        │
   │        ├── Inserts record into auth.users
   │        └── Triggers PostgreSQL AFTER INSERT (`user_create_from_auth`)
   │               │
   │               ├── Inserts public.users (auth_id, email)
   │               ├── Inserts public.user_profiles (display_name, partnership_code)
   │               └── Assigns role 'user' in public.user_roles
   │
   ├── 5. Response Processing (AuthResponse returned to Flutter)
   │
   └── 6. State & Navigation Decision
            │
            └── Always: Show VPDialog ("Confirm Email", non-dismissible)
                    -> Pop to LoginScreen (email verification mandatory)
```

### Detailed Component Steps

1. **User Interface (`RegisterScreen`)**
   - File: [register_screen.dart](file:///f:/JustUS/Flutter/lib/features/auth/screens/register_screen.dart)
   - Controls three input fields (`VPTextField`): Name, Email, and Password.
   - On tapping "Create Account" (`VPButton`), inputs are trimmed and validated.

2. **Client-Side Validation**
   - File: [validators.dart](file:///f:/JustUS/Flutter/lib/shared/utils/ui/validators.dart#L5-L54)
   - Executes three synchronous validation checks:
     - `Validators.validateRequired(context, name, 'Name')`
     - `Validators.validateEmail(context, email)`
     - `Validators.validatePassword(context, password)`
   - If any validation fails, the first encountered error message is displayed via `ErrorHandler.showSnackBar` (isError: true) and the flow aborts before making any network calls.

3. **Cloudflare Turnstile CAPTCHA Challenge**
   - File: [captcha_service.dart](file:///f:/JustUS/Flutter/lib/features/auth/captcha_service.dart)
   - `AuthState.register` calls `_getCaptchaToken()`.
   - Reads `TURNSTILE_PUB_SITE_KEY` from environment variables (`flutter_dotenv`).
   - Opens a modal dialog hosting the Turnstile widget in **Managed** mode (`CloudflareTurnstile`): normal users pass automatically with no interaction; Cloudflare only renders an interactive challenge for suspicious traffic.
   - If token generation succeeds, returns the string token.
   - If missing site key, timed out, canceled by user, or exception thrown, returns `null` and throws `AppError`.

4. **Supabase Auth Request**
   - File: [auth_repository.dart](file:///f:/JustUS/Flutter/lib/features/auth/auth_repository.dart#L42-L44)
   - Calls `sbClient.auth.signUp(...)` passing:
     - `email`: user's email address
     - `password`: user's raw password
     - `data`: metadata map `{'username': name}`
     - `emailRedirectTo`: deep link (`justus://auth/callback`)
     - `captchaToken`: token from Turnstile

5. **Database Trigger & Profile Provisioning**
   - Documentation: [users.sql](file:///f:/JustUS/supabase/schemas/auth/tables/users.sql#L1) & [user_create_from_auth.sql](file:///f:/JustUS/supabase/schemas/public/functions/user_create_from_auth.sql)
   - Table: `auth.users`
   - Trigger Event: `AFTER INSERT` calling `user_create_from_auth()`
   - Operation: Atomically creates public user records:
     - Inserts into `public.users` with `auth_id = NEW.id`
     - Inserts into `public.user_profiles` generating an automatic unique `partnership_code` and setting `display_name` to the trimmed `NEW.raw_user_meta_data->>'username'` (the name sent by the client at sign-up), falling back to `split_part(email, '@', 1)` when the metadata is missing or blank
     - Inserts into `public.user_roles` with role `'user'`

6. **Frontend State & Navigation Post-Registration**
   - File: [auth_state.dart](file:///f:/JustUS/Flutter/lib/features/auth/auth_state.dart#L344-L401)
   - `AuthState.register` receives `AuthResponse`. If `res.user == null`, throws `AppError(authFailCred)`. Supabase `AuthException`s (e.g. user already registered) are caught and rethrown as `AppError(authFailCred)`, a client-only code that is not `requiresReauth`.
   - **Email verification is mandatory**: `AuthState.register` never auto-logs-in. If Supabase returns a session anyway (project with email confirmations disabled), the session is **immediately revoked** via `signOut()`, so the verify-email → login path can never be bypassed.
   - `AuthState.register` persists the registered email to `StorageService.savePendingSignupEmail()` before returning. This email survives an app restart and is used to prefill `LoginScreen` after the confirmation deep link reopens the app.
   - In `RegisterScreen` ([register_screen.dart:105](file:///f:/JustUS/Flutter/lib/features/auth/screens/register_screen.dart#L105)), a successful `register(...)` always shows a non-dismissible `VPDialog` informing the user that a confirmation email has been sent to their email address.
   - Upon tapping "Go to Login", the dialog pops and the navigator pops back to `LoginScreen`.

7. **Signup Confirmation Callback & Email Prefill** (25.6, see `docs/fixing-phase-log.md` § Item index)
   - When the user taps the confirmation link, Supabase emits a `signedIn` auth-state event (warm start: app still running) or restores a temporary session at startup (cold start: app relaunched by the deep link).
   - `AuthState.init()` checks for a temporary Supabase session together with a pending signup email in storage. If found and the user is not yet locally logged in, `AuthSessionService.completeSignupConfirmation()` runs: it revokes the temporary session via `signOut()`, clears the pending email from storage and returns the confirmed email; `AuthState` stores it in `_pendingLoginEmail` and calls `setMessage(auth_emailConfirmed)` to queue a success toast.
   - The `onAuthStateChange` stream listener also handles the warm-start path: a `signedIn` event while `!isLoggedIn && !_isSigningIn` triggers the same `completeSignupConfirmation()` + `_applySignupConfirmation()` and then pops the navigator to root so `LoginScreen` is shown.
   - `LoginScreen._LoginScreenState.initState` calls `consumePendingLoginEmail()`, which reads and clears `_pendingLoginEmail` in one shot. The email is set into `_emailController.text`; the password field remains empty. A subsequent `LoginScreen` mount finds no pending email and starts empty (one-shot guarantee).
   - The `auth_emailConfirmed` toast is delivered through the existing `AuthState.setMessage()` → `AuthMessageHost` → `ErrorHandler.showSnackBar()` pipeline.

---

## Login Flow

### Complete Execution Trace

```
Flutter UI (LoginScreen)
   │
   ├── 1. Form Input & Parsing (email, password)
   │
   ├── 2. Client Validation (Validators.validateEmail, validatePassword)
   │
   ├── 3. Pre-Login Risk Assessment (Backend POST /api/v1/auth/login-risk-check)
   │        │
   │        ├── Evaluates IP + Device Fingerprint + Email in-memory strikes
   │        └── If blocked: Throws AppError (secBlock002 - HTTP 429) & Aborts
   │
   ├── 4. CAPTCHA Verification (CaptchaService.getCaptchaToken)
   │
   ├── 5. Supabase Auth Authentication (sbClient.auth.signInWithPassword)
   │        │
   │        ├── Validates credentials + Turnstile against Supabase Auth
   │        ├── On AuthRetryableFetchException: fails with LOCAL-NET-001, no strike
   │        └── On AuthException / null response: reports the attempt
   │                (Backend POST /api/v1/auth/login-attempt) before failing
   │
   ├── 6. Profile Fetching (UserRepository.fetchProfileByAuthId)
   │        │
   │        └── Queries public.users + user_profiles via auth_id (UUID)
   │
   ├── 7. Session Storage (AuthState.setLoginData)
   │        │
   │        └── Keeps `_accessToken` in memory and saves username, userId to StorageService
   │            (the Supabase SDK persists the token pair itself)
   │
   ├── 8. Backend Session Sync (Backend POST /api/v1/auth/session-bind)
   │        │
   │        ├── Generates bindingSecret & tracks auth_sessions
   │        └── Clears failed login counters on backend (clearFailedLogins)
   │
   ├── 9. FCM Installation ID Registration (Backend POST /api/v1/auth/installation-id)
   │
   ├── 10. Partnership Resolution (PartnershipRepository.getPartnership)
   │
   └── 11. Navigation Routing
            │
            ├── If hasPartner == true  -> Navigator.pushReplacementNamed(AppRoutes.mainShell)
            └── If hasPartner == false -> Navigator.pushReplacementNamed(AppRoutes.partner)
```

### Detailed Component Steps

1. **User Interface (`LoginScreen`)**
   - File: [login_screen.dart](file:///f:/JustUS/Flutter/lib/features/auth/screens/login_screen.dart)
   - User inputs Email and Password.
   - On tapping "Login", client-side validation runs.

2. **Pre-Login Risk Assessment**
   - File: [auth_state.dart](file:///f:/JustUS/Flutter/lib/features/auth/auth_state.dart#L479-L495) & [auth.controller.js](file:///f:/JustUS/Backend/features/auth/auth.controller.js#L57-L79)
   - Before attempting authentication, `AuthSessionService.signIn` requests the login-risk check (`_checkLoginRisk(email)`).
   - Sends HTTP `POST /api/v1/auth/login-risk-check` with body `{ email, deviceFingerprint }`.
   - Backend rate-limiting middleware (`loginRiskRateLimit`) and `checkLoginRisk()` service check if the IP / Device / Email key is currently blocked.
   - If blocked, backend returns `429` with error key `SEC_BLOCK_002` ("Login temporarily blocked"). Flutter receives this and aborts authentication immediately.

3. **CAPTCHA Challenge**
   - File: [captcha_service.dart](file:///f:/JustUS/Flutter/lib/features/auth/captcha_service.dart)
   - Flutter displays the Turnstile challenge modal (**Managed** mode) to acquire a fresh `captchaToken`; normal users pass automatically with no interaction.

4. **Supabase Authentication**
   - File: [auth_repository.dart](file:///f:/JustUS/Flutter/lib/features/auth/auth_repository.dart#L38-L40)
   - Invokes `sbClient.auth.signInWithPassword(email: email, password: password, captchaToken: captchaToken)`.
   - A Supabase `AuthException` is caught in `AuthSessionService.signIn`: `code == 'email_not_confirmed'` (a registered account whose confirmation link was never clicked) is rethrown as `AppError(authEmailNotConfirmed)` (`AUTH-EMAIL-NOT-CONFIRMED`, localized `error_authEmailNotConfirmed` SnackBar) with **no** failed-login report; every other `AuthException` (invalid credentials, etc.) is rethrown as `AppError(authFailCred)`; the same applies when `res.user`/`res.session` are null. Both codes are client-only and **not** in `requiresReauth`, so `ErrorHandler` shows a SnackBar on the form (no session-expiry dialog, no stack replacement). A transient `AuthRetryableFetchException` (offline, GoTrue 5xx/429) is caught **before** the generic `AuthException` and rethrown as `AppError.network()` (`LOCAL-NET-001`), so an outage is not presented as a wrong password.
   - The two credential-failure branches call `AuthSessionService`'s failed-login report (`_reportFailedLogin`), which posts `{ email, deviceFingerprint, reason }` (`invalid_credentials` / `no_user_data`) to `POST /api/v1/auth/login-attempt` — this is what feeds the strike engine. The retryable-network branch does **not** report, so an outage never advances the lockout. The report is **best-effort**: it swallows its own errors, so the wrong-password error is always the one the user sees. The device fingerprint is the same one the pre-login risk check uses, so both address the same strike key.
   - Returns a Supabase `AuthResponse` containing `res.user` and `res.session`.

5. **Profile Resolution**
   - File: [auth_state.dart](file:///f:/JustUS/Flutter/lib/features/auth/auth_state.dart#L255-L263)
   - Calls `_userRepo.fetchProfileByAuthId(res.user.id)` querying the PostgreSQL `public.users` table.
   - Converts `auth_id` to internal integer `user.id`.

6. **Local Token & Session Persistence**
   - File: [auth_state.dart](file:///f:/JustUS/Flutter/lib/features/auth/auth_state.dart#L662-L677)
   - Invokes `setLoginData()`:
     - Sets in-memory variables (`_accessToken`, `_username`, `_userId`).
     - Persists username and user id via `StorageService` (`saveUsername`, `saveUserId`); the Supabase SDK owns token persistence.
     - Calls `notifyListeners()`.

7. **Backend Session Synchronization**
   - File: [auth_state.dart](file:///f:/JustUS/Flutter/lib/features/auth/auth_state.dart#L497-L521) & [auth.controller.js](file:///f:/JustUS/Backend/features/auth/auth.controller.js#L108-L131)
   - Sends `POST /api/v1/auth/session-bind` with `deviceFingerprint`.
   - Backend `trackSession()` creates or updates a `session_bindings` table entry (rotating the `binding_secret`) and returns it.
   - Backend calls `clearFailedLogins()` to delete any recorded failed attempt counters for this email/device/IP key.
   - Flutter stores `bindingSecret` in `StorageService` for signing subsequent API requests.

8. **FCM Device Token & Partnership Lookup**
   - Registers Firebase Installation ID (FID) via `POST /api/v1/auth/installation-id`.
   - Calls `PartnershipCoordinator.fetchPartnership()` querying view `v_active_partnership` and reconciles `AuthState` through `_refreshPartnership`. A lookup or sync failure is logged via `ErrorHandler.handle(..., showUI: false)` and sets the non-blocking `auth_partnerSyncFailed` state message, while the successful login session is kept; later routing/refresh reads recover the partnership.

9. **Navigation Routing**
   - File: [login_screen.dart](file:///f:/JustUS/Flutter/lib/features/auth/screens/login_screen.dart#L105-L116)
   - Checks `AuthState.hasPartner` (shared `PartnershipCoordinator.partnerId != null`):
     - `true`: Replaces stack with `AppRoutes.mainShell` (`MainShell`).
     - `false`: Replaces stack with `PartnerScreen()`.

---

## Password Validation

Password requirements and their enforcement locations were empirically verified across all application layers:

### Validation Rules Matrix

| Rule | Requirement | Enforced in Flutter | Enforced in Backend | Enforced in Supabase |
|---|---|---|---|---|
| Minimum Length | >= 8 characters | YES (`password.length < 8`) | NO | YES (`minimum_password_length = 8`) |
| Lowercase Letter | Must contain `[a-z]` | YES (`RegExp(r'[a-z]')`) | NO | YES (`password_requirements`) |
| Uppercase Letter | Must contain `[A-Z]` | YES (`RegExp(r'[A-Z]')`) | NO | YES (`password_requirements`) |
| Number | Must contain `[0-9]` | YES (`RegExp(r'[0-9]')`) | NO | YES (`password_requirements`) |
| Special Symbol | Must contain `[!@#\$%^&*(),.?":{}|<>]` | YES (`RegExp(r'[!@#\$%^&*(),.?":{}|<>]')`) | NO | YES (`password_requirements`, symbol = any non-alphanumeric) |

### Layer Details

1. **Flutter Frontend**
   - File: [validators.dart](file:///f:/JustUS/Flutter/lib/shared/utils/ui/validators.dart#L20-L41)
   - `Validators.validatePassword` runs sequential regex matchers:
     ```dart
     if (password == null || password.isEmpty) return context.loc.auth_validationPasswordRequired;
     if (password.length < 8) return context.loc.auth_validationPasswordMinLength;
     if (!RegExp(r'[a-z]').hasMatch(password)) return context.loc.auth_validationPasswordLowercase;
     if (!RegExp(r'[A-Z]').hasMatch(password)) return context.loc.auth_validationPasswordUppercase;
     if (!RegExp(r'[0-9]').hasMatch(password)) return context.loc.auth_validationPasswordNumber;
     if (!RegExp(r'[!@#\$%^&*(),.?":{}|<>]').hasMatch(password)) return context.loc.auth_validationPasswordSymbol;
     return null;
     ```

2. **Backend Node.js API**
   - Files: [auth.schemas.js](file:///f:/JustUS/Backend/features/auth/auth.schemas.js) & [auth.routes.js](file:///f:/JustUS/Backend/features/auth/auth.routes.js)
   - The Node backend does **not** process user password inputs during registration or login. Zod schemas (`loginRiskSchema`, `loginAttemptSchema`, `sessionBindSchema`) do not include password fields.

3. **Supabase Auth**
   - Handles password storage and hash generation (bcrypt). GoTrue natively evaluates password strength: the linked project is configured with `minimum_password_length = 8` and `password_requirements = "lower_upper_letters_digits_symbols"`, so a registration or password change missing an uppercase letter, a lowercase letter, a digit or a symbol is rejected server-side with a `WeakPasswordError`. This is the authoritative check — a request that bypasses Flutter still hits it.
   - The Flutter regexes are a stricter subset: their symbol class (`[!@#\$%^&*(),.?":{}|<>]`) is smaller than GoTrue's (any non-alphanumeric character), so the client only ever rejects passwords the server would also reject.
   - Both settings are tracked in `supabase/config.toml` (`minimum_password_length` and `password_requirements`) and verified against the linked project.

---

## Turnstile

Cloudflare Turnstile protection is implemented in the Flutter frontend using the widget in **Managed** mode, and the resulting token is verified by Supabase Auth's native Turnstile integration during auth transactions.

### Key Characteristics

- **Token Origin**: Generated on the client using the `cloudflare_turnstile` package (`CloudflareTurnstile` widget in Managed mode: normal users pass automatically with no interaction; Cloudflare only renders an interactive challenge for suspicious traffic).
- **Configuration Key**: `TURNSTILE_PUB_SITE_KEY` loaded via `flutter_dotenv` from `.env`.
- **Target Base URL**: `${ApiConfig.appOrigin}/`.
- **Challenge Lifecycle**:
  - `CaptchaService.getCaptchaToken()` displays a modal `AlertDialog` hosting the Turnstile widget.
  - `onTokenReceived` closes the dialog and returns the token string; `onError` (non-retryable), `onTimeout`, cancel, or a 30-second overall deadline close it and return `null`.
- **Token Transit**: Passed in `sbClient.auth.signInWithPassword(captchaToken:)` and `sbClient.auth.signUp(captchaToken:)`.
- **Verification Owner**: Supabase Auth only. The Turnstile token is **single-use**, so it is consumed exclusively by Supabase Auth's native Turnstile integration (requires the secret key in the Supabase Auth dashboard).
- **Backend Service**: **REMOVED.** The former dead client `services/turnstileService.js` and its config (`TURNSTILE_SECRET_KEY`, `env.turnstileEnabled`) were deleted — it was never wired to any route/middleware, and verifying on the Node backend would conflict with the single-use token already consumed by Supabase Auth.

---

## Login Risk Assessment

JustUS features a backend in-memory risk tracking service designed to prevent brute-force attacks via progressive strikes and temporary IP/device blocks.

### Risk Service Specification

- File: [authRisk.service.js](file:///f:/JustUS/Backend/features/auth/authRisk.service.js)
- Storage Mechanism: In-memory `Map` (`loginAttempts = new Map()`) held in the Node process, so the counter is **per instance** (see § Known Issues). State expires after 15 minutes of inactivity, or when an active lockout ends if that is later; every touch extends the entry to `max(now + 15 * 60_000, blockedUntil)`. An unref'ed 15-minute interval (`sweepExpiredLoginAttempts`) deletes expired entries so unique (email, device, IP) keys cannot grow the map without bound.
- Attempt Key Composition:
  ```js
  const key = [
    sha256(normalizedEmail || "anonymous"),
    sha256(normalizedDevice || "unknown-device"),
    ipAddress || "unknown-ip"
  ].join(":");
  ```

### Progressive Strike Levels & Lockout Schedule

| Total Failures | Strike Level | Action / Lockout Duration | Log Security Event |
|---|---|---|---|
| 0 – 2 | 0 | Allowed | No |
| 3 – 4 | 1 | Allowed (Monitored) | Yes (`login_anomaly`) |
| 5 – 7 | 2 | **Blocked for 10 minutes** (`10 * 60_000` ms) | Yes (`login_anomaly`) |
| 8+ | 3 | **Blocked for 30 minutes** (`30 * 60_000` ms) | Yes (`login_anomaly`) |

### Blocking & Evaluation Order

- Pre-login check (`POST /api/v1/auth/login-risk-check`): Evaluates risk **before** credential verification. If `blocked` is true, throws `AppError(SEC_BLOCK_002)` with HTTP 429 status code.
- Failure report (`POST /api/v1/auth/login-attempt`): Called by `AuthSessionService`'s failed-login report when `signInWithPassword` fails with a credential error (`AuthException` other than `AuthRetryableFetchException` and `email_not_confirmed`, or a null user/session). A transient `AuthRetryableFetchException` (offline, GoTrue 5xx/429) is not reported and surfaces as `LOCAL-NET-001`; an `email_not_confirmed` rejection (valid password, unverified account) also is not reported and surfaces as `AUTH-EMAIL-NOT-CONFIRMED`. The report increments the same key's counter and returns the new `failures` / `strikeLevel`; once the strike level schedules a lockout it answers `429 SEC_BLOCK_002` instead. The client treats that as a normal (ignored) result, since the credential error is what matters.
- Replay safety: the client sends an `X-Idempotency-Key` per report and the route runs `withIdempotency("auth-login-attempt")`, so a redelivered report (e.g. the 401-retry inside `ApiService._safeCall`) replays the cached response instead of counting the same failed login twice. The idempotency cache is in-memory and **per instance** (single-instance deployment; see `docs/backend/security/doc.md` §9). Validation runs before the cache is installed, so a malformed payload is rejected with `400 API-VALIDATION-001` without consuming the key; a corrected payload can reuse the same key and execute. A successful login clears the counter through `clearFailedLogins()` in the session-bind handler.

### Request Validation & Abuse Controls

Both endpoints run `loginRiskSchema`, which requires a well-formed email (`z.string().email()`) and a `deviceFingerprint` of 12–128 characters; a malformed payload is rejected with `400 API-VALIDATION-001` before it reaches the risk engine.

Because the routes are intentionally unsigned, abuse is bounded by a composite rate limiter (`loginRiskRateLimit` in [auth.routes.js](file:///f:/JustUS/Backend/features/auth/auth.routes.js)):

| Rule | Key | Window | Cap |
|---|---|---|---|
| `ip` | client IP | 60 s | 20 requests |
| `device` | `deviceFingerprint` | 60 s | 10 requests |
| `ip-email` | client IP, counting **distinct** emails | 60 s | 5 distinct emails |

The `ip-email` rule counts how many *different* emails one IP presents per window — asking about the same email again is free — so a single source cannot enumerate addresses or inflate counters for many keys. Violations answer `429 SEC-BLOCK-001`.

---

## Error Handling

### Error Transmission Matrix

| Error Scenario | Originating Layer | Backend / Client Exception | Map Code | User Feedback |
|---|---|---|---|---|
| Invalid Email Format | Flutter UI | `Validators.validateEmail` | N/A | Form error SnackBar |
| Invalid Password Format | Flutter UI | `Validators.validatePassword` | N/A | Form error SnackBar |
| Missing Turnstile Config | Flutter Client | `CaptchaService` | `API-VALIDATION-001` | SnackBar error |
| Turnstile Cancel / Timeout | Flutter Client | `CaptchaService` | `LOCAL-UNKNOWN` | SnackBar ("Captcha failed") |
| Risk Blocked (Brute-force) | Backend Node API | `checkLoginRiskController` | `SEC-BLOCK-002` | SnackBar ("Troppi tentativi di login. Riprova tra poco.") |
| Invalid Credentials | Supabase Auth | `AuthException` (caught in `AuthSessionService.signIn`) | `AUTH-FAIL-CRED` | Form error SnackBar (no dialog, no redirect); strike reported |
| Unconfirmed Email | Supabase Auth | `AuthException` with `code: email_not_confirmed` (caught in `AuthSessionService.signIn`) | `AUTH-EMAIL-NOT-CONFIRMED` | Form error SnackBar with check-your-inbox instruction (no dialog, no redirect, no strike) |
| Transient Auth Outage | Supabase Auth / Network | `AuthRetryableFetchException` (caught first in `AuthState.login`) | `LOCAL-NET-001` | Form error SnackBar; no strike reported |
| Profile Missing in DB | Flutter AuthState | `UserRepository` | `DB-NOT_FOUND-001` | SnackBar (`error_dbNotFound001`) |
| Backend Sync Network Error | Node API / Http | `NetworkError` | N/A | Silent log / SnackBar |

---

## Security Notes

- **Unsigned risk-check endpoints (by design)**: `POST /login-risk-check` and `POST /login-attempt` are intentionally unsigned — the single-use Turnstile token is consumed by Supabase Auth and cannot also be verified on the Node backend, so no `signed()` layer applies. Instead the routes rely on `loginRiskSchema` (email-shape + device-fingerprint validation), the composite rate limiter (20/min per IP, 10/min per device) and the 5-distinct-emails/min per-IP cap (see § Request Validation & Abuse Controls).
- **Per-process limits**: the endpoints accept unauthenticated input, so the protections are only as strong as the IP/device rate limits, which are in-memory and per-process. A distributed source (many IPs, or requests spread across backend instances) can still consume the request budget and add `loginAttempts` map entries, and it can observe the strike state of the exact `(email, deviceFingerprint, ip)` triple it presents — never another user's, because that triple is part of the counter key. These per-process semantics are an accepted single-instance constraint, documented in `docs/backend/security/doc.md`.

---

## Edge Cases

1. **Network Disconnection During Session Sync**: If Supabase Auth succeeds but the subsequent `AuthSessionService.syncBackendSession()` call fails due to network loss, the Supabase session is retained locally and `bindingSecret` is not retrieved. The next signed backend request triggers `ApiService` recovery (re-invoking the same session bind via `onMissingBindingSecret`, deduplicated in-flight with a 30s cooldown); if connectivity has returned it signs normally, otherwise it fails closed with `AppError(LOCAL-BINDING-001)` and the user can retry. It is never sent unsigned.
2. **Session Sync Response Lost After the Backend Rotated the Secret**: `/auth/session-bind` always writes a fresh `bindingSecret`, so a client that times out (8 s splash cap, 10 s `ApiService` cap) keeps the previous one. The next signed request is rejected `SEC-AUTH-002`; `ApiService._safeCall` identifies the rejection as a stale binding (not an expired token), re-binds and retries once. Self-healing: a cold restart is no longer required.
3. **Database Trigger Latency/Failure**: If Supabase Auth creates an `auth.users` row but the PostgreSQL `user_create_from_auth()` trigger fails or experiences delay, `fetchProfileByAuthId` returns null, triggering `AppError(DB_NOT_FOUND_001)` and halting login despite valid Supabase credentials.

---

## Operating Constraints

- **In-Memory Risk State is Per-Instance**: Node backend risk state (`loginAttempts`) is held in process memory, so the strike counter is **per backend instance**. Failures, strike levels and the 10/30-minute lockouts are neither shared across instances nor persisted: a credential-stuffing source spread over several nodes divides its attempts below the threshold, and a restart or deploy clears every active lockout counter and strike level. The backend is deployed as a **single instance**, so this is an accepted constraint rather than a defect, and within that instance the lockout fires on the documented schedule (5 failures → 10 min, 8 → 30 min).

---

## Files and Functions

### Flutter Frontend
- [login_screen.dart](file:///f:/JustUS/Flutter/lib/features/auth/screens/login_screen.dart): UI rendering for login form, input controllers, submit triggers.
- [register_screen.dart](file:///f:/JustUS/Flutter/lib/features/auth/screens/register_screen.dart): UI rendering for registration form and email confirmation modal.
- [auth_state.dart](file:///f:/JustUS/Flutter/lib/features/auth/auth_state.dart): UI-facing facade with `login()`, `register()`, `resetPassword()`, `setLoginData()`, `logout()` and the observable auth state.
- [auth_session_service.dart](file:///f:/JustUS/Flutter/lib/features/auth/auth_session_service.dart): auth/session collaborator with `signIn()`, `signUp()`, `changePassword()`, `updatePasswordWithoutCurrent()`, `syncBackendSession()`, `completeSignupConfirmation()` and the captcha/login-risk/failed-login reporting.
- [auth_repository.dart](file:///f:/JustUS/Flutter/lib/features/auth/auth_repository.dart): API wrapper methods `signInWithPassword()`, `signUp()`, `resetPasswordForEmail()`, `checkLoginRisk()`, `reportFailedLogin()`.
- [captcha_service.dart](file:///f:/JustUS/Flutter/lib/features/auth/captcha_service.dart): Turnstile Managed-mode challenge inside a dialog, `getCaptchaToken()`.
- [validators.dart](file:///f:/JustUS/Flutter/lib/shared/utils/ui/validators.dart): Client input validation regex methods `validateEmail()`, `validatePassword()`, `validateRequired()`.

### Backend Node.js
- [auth.routes.js](file:///f:/JustUS/Backend/features/auth/auth.routes.js): Express routes for `/login-risk-check`, `/login-attempt`, `/session-bind`, `/installation-id`.
- [auth.controller.js](file:///f:/JustUS/Backend/features/auth/auth.controller.js): Route handlers `checkLoginRiskController`, `registerFailedLoginController`, `syncSessionController`.
- [authRisk.service.js](file:///f:/JustUS/Backend/features/auth/authRisk.service.js): In-memory risk engine `checkLoginRisk()`, `recordFailedLogin()`, `clearFailedLogins()`.

### Supabase / Database
- `auth.users`: Core identity table managed by Supabase Auth.
- `public.users` & `public.user_profiles`: Public profile tables populated by trigger.
- `user_create_from_auth()`: Stored procedure triggered `AFTER INSERT` on `auth.users`.

---

## Implementation Status

| Feature / Subsystem | Implementation Status | Notes / Caveats |
|---|---|---|
| Registration UI & Form Input | **IMPLEMENTED** | `RegisterScreen` |
| Client Input & Password Validation | **IMPLEMENTED** | `Validators` (client regex) + Supabase GoTrue `minimum_password_length` / `password_requirements` |
| Turnstile CAPTCHA Integration | **IMPLEMENTED** | `CaptchaService` Managed-mode widget; token verified by Supabase Auth native integration |
| Supabase Auth Registration | **IMPLEMENTED** | `signUp()` with metadata & redirect |
| PostgreSQL Profile Trigger | **IMPLEMENTED** | `user_create_from_auth()` trigger |
| Login Risk Pre-Check | **IMPLEMENTED** | `checkLoginRiskController` & `/login-risk-check` |
| Progressive Strike Engine | **IMPLEMENTED** | `AuthSessionService` reports every credential failure to `POST /login-attempt`; counters are per-process (see Known Issues) |
| Backend Session Sync & Binding | **IMPLEMENTED** | `syncSessionController` & `auth_sessions` |
| FCM Installation ID Registration | **IMPLEMENTED** | `updateInstallationId` |
| Post-Login Navigation Routing | **IMPLEMENTED** | Routes to `MainShell` if partnered, else `PartnerScreen` |
| Forgot Password Flow | **IMPLEMENTED** | `AuthState.resetPassword(email)` via `Supabase.client.auth.resetPasswordForEmail` |
