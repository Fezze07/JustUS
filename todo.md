# JustUS — Fixing Phase · Master Todo List

> **Purpose**: the live worklist for verified defects. Previously archived closed work is recorded in [`docs/fixing-phase-log.md`](docs/fixing-phase-log.md) (§ Outcome by phase, § Item index, § Decisions of record).
> **This file is tracked and committed with each fix.** Rules for working an item: `.agents/skills/fix-workflow/SKILL.md`.
> **How to use**: tick `[ ]` → `[x]` as you complete an item. Each item lists the source doc(s), target `file:line`, the exact defect, the concrete fix and acceptance criteria.
> **Finding-ID prefixes**: `38.x` verified UI correctness issues.
>
> **Priority tags**:
> - 🔴 `CRITICAL` — breaks core flows or leaks data for real users
> - 🟠 `HIGH` — significant functional defect / security gap
> - 🟡 `MEDIUM` — degraded UX / correctness under specific conditions
> - 🟢 `LOW` — cleanup, dead code, docs, test coverage

**Latest audit baseline (2026-11-24, branch `dev`)**: Flutter analysis clean and **439 tests passed**; `Backend/npm test` **305 passed / 27 suites**, lint 0 errors / 4 warnings; backend syntax and circular-dependency checks passed; duplication scan exited 0 (with reported clones). `npm run validate` could not start in this Windows PowerShell environment because `bash` is unavailable. SQL scripts were not run locally (no `bash` or `psql`); read-only checks against the linked Supabase project are documented in the audit. The Android debug build did not complete with the installed JDK 26; a build on the CI's JDK 21 and a signed release build remain unverified.

**Test-suite fidelity audit (2026-12-01, branch `dev`)**: static/read-only review of 85 Flutter test files, 27 Backend Jest test files and 21 SQL test files. No tests were executed during this audit. 

---

## Phase 0 — Ground truth & safety net

- [ ] **0.1 Re-run the baseline before touching anything**
  - Commands: `cd Flutter && flutter analyze && flutter test`; `cd Backend && npm test && npm run check && npm run madge:circular`; root `npm run scan:duplicates`.
  - `npm run validate` currently stops before checks on this Windows host because it invokes `bash`; SQL tests were not run locally.
  - Acceptance: the baseline is reproducible in the chosen CI environment, including SQL tests, and any runner limitations are resolved or documented.

- [ ] **0.2 Confirm the migration/apply path before any SQL item**
  - `supabase/schemas/**` is the source of truth; there are no tracked migrations. Applying a schema change means `npx supabase@3.4.0 db query --remote --yes --file <script>.sql` (fix-workflow §1.9).
  - Acceptance: the linked project is reachable, or every Phase 21 item is explicitly left `Unverified` with the query that still needs to run.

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
- [x] **Status**: ✅ FIXED (2026-12-08, on `dev`) — `_R2FileService` in `media_cache_manager.dart` now disables automatic redirects, sends the initial `GET /api/v1/media/file` with `ApiService.authHeaders`, and follows the `302` with a separate request to the signed R2 URL that carries no auth headers. A directly signed URL is likewise fetched without auth headers. Added a transport-level test with two loopback servers in `media_cache_service_test.dart`: the backend receives `Authorization` + `X-Device-Fingerprint`, R2 receives neither. Updated `docs/features/shared-drive/doc.md` and `docs/app/storage-and-caching/doc.md`. · **Verification**: `flutter analyze` clean on the changed Dart files; targeted `flutter test` 13/13 passed; full `flutter test` 655/655 passed. · **Residual**: only a `302` is followed explicitly (the backend's current response); any other 3xx is surfaced as a normal response. Verified in tests only, no device run.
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
- [x] **Status**: ✅ FIXED (2026-12-08, on `dev`) — `timeoutMiddleware` now registers one socket timeout (`res.setTimeout`) and keeps a single-shot `req.timedOut` flag plus an `AbortController` exposed as `req.signal`; on timeout it aborts the signal and passes `API_TIMEOUT_001` to the error handler. `errorHandler` writes the 504 before awaiting the log and skips writing when the response is sent, ended or destroyed; the middleware then suppresses late `res` writes after the 504. `asyncHandler` no longer calls `next` once `req.timedOut`, so a late failure cannot invoke the handler twice; the handler also ignores any late error after `req.timedOut` (except the timeout error itself), so a route that catches manually and calls `next(err)` cannot log a duplicate entry. The request runs inside an `AsyncLocalStorage` scope carrying `req.signal`, and every Supabase client uses a custom `fetch` (`config/db.js` + `core/infra/requestSignal.js`) that injects it into PostgREST, Auth, Storage and Functions calls; the Resend invite fetch receives `req.signal` directly. Error logging runs outside the request scope so a timeout cannot abort its own log write. Added `Backend/test/timeoutMiddleware.test.js` (delayed controller → exactly one 504 and one log, abort fires; a manually caught late error logs only once; fast controller keeps its 200; already-ended response logs without writing; response is written before async logging resolves) and `Backend/test/requestSignal.test.js` (signal injected into Supabase fetches, untouched outside a request, abort rejects the in-flight fetch). Updated `docs/backend/security/doc.md` and `docs/backend/infrastructure/doc.md`. · **Verification**: `npm run lint` 0 errors (4 pre-existing warnings); `npx jest --runInBand` 34 suites / 380 tests passed. · **Residual**: aborting closes the client HTTP request, but a database statement already executing server-side can still finish. Verified in tests only, no live server run.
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
- [x] **Status**: ✅ FIXED (2026-12-08, on `dev`) — Reordered the `/login-attempt` chain so `validateRequest` runs before `withIdempotency`; a pre-execution validation failure now reaches the global error handler before the patched `res.json` is installed, so `API-VALIDATION-001` is not cached and does not consume the key. Post-validation outcomes, including the `429 SEC-BLOCK-002` lockout, are still cached because the middleware is installed before the controller. Added regression tests in `Backend/test/auth.routes.test.js`: a malformed request followed by a corrected payload under the same key executes (`failures: 1`), and replaying a cached lockout returns the identical body without logging another strike while a fresh key logs exactly one more. Updated `docs/backend/security/doc.md` §9 and `docs/features/authentication/login-registration/doc.md`. · **Verification**: `npx jest test/auth.routes.test.js --runInBand` 29 passed; `npm run lint` 0 errors (4 pre-existing warnings); `npx jest --runInBand` 34 suites / 382 tests passed. · **Residual**: idempotency remains in-memory and per instance (documented single-instance constraint); a replayed request re-runs validation before the cache lookup, so the same key with a different malformed body returns 400 instead of the cached response.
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
- **Backend route middleware stubs** — auth/signing middleware may be stubbed in route-focused tests; `security-integration.test.js` is the suite that verifies the real security middleware pipeline. The mock-terminal finding in 34.1 is archived in `docs/fixing-phase-log.md` § Item index.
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