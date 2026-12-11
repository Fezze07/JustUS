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

---

## Phase 0 — Ground truth & safety net

- [ ] **0.1 Re-run the baseline before touching anything**
  - Commands: `cd Flutter && flutter analyze && flutter test`; `cd Backend && npm test && npm run check && npm run madge:circular`; root `npm run scan:duplicates`.
  - `npm run validate` currently stops before checks on this Windows host because it invokes `bash`; SQL tests were not run locally.
  - Acceptance: the baseline is reproducible in the chosen CI environment, including SQL tests, and any runner limitations are resolved or documented.

- [ ] **0.2 Confirm the migration/apply path before any SQL item**
  - `supabase/schemas/**` is the source of truth; there are no tracked migrations. Applying a schema change means `npx supabase@3.5.0 db query --remote --yes --file <script>.sql` (fix-workflow §1.9).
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
- [x] **Status: ✅ FIXED (2026-12-09, on `dev`)** — `createIpUserRateLimit()` now passes the configured `windowMs` to both the IP and user rules (`Backend/utils/auth/rateLimitPresets.js:8`), so a custom window no longer silently falls back to `DEFAULT_WINDOW_MS` for the per-user bucket; the omitted-argument default is unchanged. Added `Backend/test/rateLimitPresets.test.js` covering a custom window on each bucket and the default 60-second window on each, plus a cooldown-expiry case for `answerReminder` in `Backend/test/notify.routes.test.js`. · **Verification**: `npx jest test/rateLimitPresets.test.js test/notify.routes.test.js --runInBand` 13/13 passed; `npm test` 35 suites / 386 tests passed, lint 0 errors (4 pre-existing warnings). · **Residual**: no caller currently supplies a custom `windowMs`; verified with unit-level middleware calls and route tests, not against a live multi-instance deployment (rate-limit state remains per process).
- **Sources**: Current-code review.
- **Files**: `Backend/utils/auth/rateLimitPresets.js`, `Backend/middleware/rateLimit.js`, relevant backend rate-limit tests.
- **Defect**: A custom rate-limit window produces inconsistent behavior: IP limits use the requested duration, while per-user limits continue using the default 60-second window.
- **Fix**: Apply the same configured `windowMs` to both IP and user rules generated by `createIpUserRateLimit()`. Preserve the existing default when no custom value is supplied. Do not change the direct `createCompositeRateLimit()` configuration or existing route-specific limits.
- **Acceptance**: Tests verify that both IP and user buckets use a supplied custom window, that the default remains 60 seconds when omitted, and that each bucket resets at the correct time. Also verify that the existing 30-minute `answerReminder` rule continues to enforce and expire its cooldown correctly.

### 38.7 Sanitize structured log entries before writing to stdout/stderr (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-09, on `dev`)** — `write()` now runs the complete entry through the existing `sanitizePayload()` before JSON serialization, so stdout and stderr use the same redaction as database persistence (`Backend/core/logger.js:84`). `sanitizePayload()` replaces objects and arrays nested beyond four levels with `"[TRUNCATED]"` instead of returning them unsanitized (`:39-41`). `routeLogByArea()` no longer accepts `rawPayload`; it forwards the already-sanitized `base.payload` to the AUTH/SEC loggers and derives `email`/`identifier` from it (`:328,357-375`). Added stdout/stderr regressions in `Backend/test/logger.test.js` for `logError`, `logSecurity` and both `logAppError` routing paths, covering shallow and deeply nested `password`/`token`/`authorization` values plus continued database redaction; updated `docs/backend/error-handling/doc.md`. · **Verification**: `npx jest test/logger.test.js --runInBand` 42/42 passed; `npm test` 35 suites / 389 tests passed, lint 0 errors (4 pre-existing warnings). · **Residual**: values nested beyond four levels are truncated rather than preserved; `ENABLE_ERROR_DETAILS=true` still intentionally exposes payloads/stacks in HTTP error responses (documented debug switch) while logs remain sanitized.
- **Sources**: Current-code review (S15).
- **Files**: `Backend/core/logger.js:39-51,75-88,171-174,214-225,256-269,323-375`, `Backend/middleware/errorHandler.js:62-75`, `Backend/test/logger.test.js:64-67,125-180`, `.env.example:4-8`.
- **Defect**: `write()` serializes the supplied log record directly using `JSON.stringify()`, without sanitizing sensitive fields. `logError()`, `logSecurity()` and `logAuthFailure()` invoke it before sanitizing payloads for Supabase persistence. Additionally, `routeLogByArea()` explicitly passes `rawPayload` to the AUTH and SEC loggers, overriding the sanitized payload already present in `base`.
  Consequently, sensitive values such as passwords, tokens and authorization credentials can appear in process logs even when their corresponding database records contain `[REDACTED]`. The existing recursion limit in `sanitizePayload()` also returns nested objects unchanged beyond depth 4, allowing deeply nested secrets to bypass the existing sanitization.
  The current logger tests verify database redaction but do not inspect stdout/stderr, leaving this behavior undetected.
- **Fix**:
  1. Apply the existing `sanitizePayload()` to the complete structured log entry inside the centralized `write()` function, before serialization. This must cover both stdout and stderr and all logging functions without duplicating sanitization logic.
  2. Ensure the recursion-depth limit never returns an unsanitized nested object. Preserve bounded processing by omitting or replacing content beyond the supported depth.
  3. In `routeLogByArea()`, forward the already-sanitized `base.payload` to AUTH/SEC loggers instead of reintroducing `rawPayload`.
  4. Preserve existing log formats, safe metadata, database persistence and logging behavior. Do not disable stdout logging or introduce another logging abstraction.
- **Acceptance**:
  - Add regression tests capturing `console.log` and `console.error` for `logError()`, `logSecurity()`, `logAuthFailure()` and the AUTH/SEC paths of `logAppError()`.
  - Verify that shallow and deeply nested `password`, `token` and `authorization` values never appear in plaintext in stdout/stderr.
  - Verify that sensitive values are redacted or the excessively nested content is omitted.
  - Confirm that database records remain correctly sanitized, existing log metadata is preserved, and all logger tests pass

### 38.8 Restrict mood visibility to the current accepted partnership (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-09, on `dev`)** — `moods_related_access` in `supabase/schemas/public/tables/moods.sql:35-41` now keeps the caller's own rows readable but exposes another user's mood only when `partnership_id IS NOT NULL`, `partnership_is_member(partnership_id)` and `partnership_is_partner(user_id)` are all true; `mood_set()` and `partnership_accept()` are unchanged, so historical NULL-partnership moods are not backfilled or attached to a later relationship. Updated `supabase/test/rls_accepted_partnership_only.test.sql` with six mood fixtures split between pre-partnership NULL rows and accepted-couple rows, asserting owner-only access to historical moods from both sides and couple visibility only inside partnership 9001. Updated `docs/features/mood/doc.md` and `docs/features/partnership/doc.md`. · **Verification**: applied the policy to the linked hosted project with `npx supabase@3.4.0 db query --remote --yes`; `pg_policies.qual` matches the tracked predicate; `rls_accepted_partnership_only.test.sql` and `rls_partnership_cancellation.test.sql` both passed against the hosted database. · **Residual**: pending and cancelled partnerships still grant no mood access; no Flutter change was needed because the client already reads through RLS, so a pre-relationship partner mood simply returns no row.
- **Sources**: Current-code review; `docs/features/mood/doc.md:8,43-44,58-65`; `docs/features/partnership/doc.md:401-402`.
- **Files**: `supabase/schemas/public/tables/moods.sql:30-39`, `supabase/schemas/public/functions/mood_set.sql:17-24`, `supabase/schemas/public/functions/partnership_accept.sql:30-37`, `Flutter/lib/features/mood/mood_repository.dart:32-55,72-93,122-139`, `supabase/test/rls_accepted_partnership_only.test.sql:100-104,193-201`, `supabase/test/rls_partnership_cancellation.test.sql:1622-1635`.
- **Defect**: `mood_set()` correctly attaches the caller's accepted partnership ID to new mood entries, using `NULL` when the caller has no accepted partnership. However, `moods_related_access` currently uses:
  `USING ((user_id = public.user_current_id()) OR public.partnership_is_partner(user_id))`
  The `partnership_is_partner()` function only checks whether the caller and mood owner currently share an accepted partnership. It does not check the mood's `partnership_id`.
  Consequently, when two previously unpaired users become partners, each can read the other's historical moods recorded before their relationship. These entries can appear in the partner's current mood, recent emoji history and couple timeline because Flutter fetches moods by user IDs and relies on RLS for access control.
  `partnership_accept()` only changes the partnership status; it does not associate existing NULL-partnership moods with the new relationship. The existing RLS test also explicitly permits a NULL-partnership mood belonging to an accepted partner.
  **Impact**: Historical personal mood activity becomes visible to a newly accepted partner without having been recorded within that relationship.
- **Fix**:
  1. Update `moods_related_access` in `supabase/schemas/public/tables/moods.sql`: preserve unrestricted access to the caller's own moods, but allow access to another user's moods only when `partnership_id IS NOT NULL`, `public.partnership_is_member(partnership_id)` and `public.partnership_is_partner(user_id)` are all true.
  2. Keep the existing `mood_set()` behavior unchanged: unpaired users must still be able to record personal moods with `partnership_id = NULL`.
  3. Do not backfill or automatically attach historical NULL-partnership moods when a partnership is accepted.
  4. Update `supabase/test/rls_accepted_partnership_only.test.sql`: accepted-partner moods must belong to the accepted partnership, and historical NULL-partnership moods must remain invisible to the partner.
  5. Add regression coverage proving that users retain access to their own historical moods, while their new partner can only read moods belonging to their shared accepted partnership.
  6. Preserve visibility restrictions for pending and cancelled partnerships.
  7. Apply the updated schema policy to the linked Supabase project and verify the resulting hosted policy.
- **Acceptance**:
  - A user can record moods while unpaired; their `partnership_id` remains NULL.
  - After accepting a partnership, the new partner cannot read those historical moods.
  - The original owner can still read their own historical moods.
  - Moods recorded after acceptance are visible to both members of that partnership.
  - Pending and cancelled partnerships never grant mood access.
  - Flutter's partner mood, recent emojis and historical timeline do not expose pre-relationship moods.
  - SQL regression tests pass under the appropriate authenticated user contexts, and the hosted Supabase policy matches the repository.

### 38.9 Validate emoji entries (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-09, on `dev`)** — Added `public.emoji_is_valid(text)` (`supabase/schemas/public/functions/emoji_is_valid.sql`), a codepoint tokenizer that accepts exactly one emoji grapheme: it allows a single emoji base with variation selectors/skin tones/tags, ZWJ sequences, regional-indicator flags and keycap sequences, and rejects empty input, plain text, a bare digit/hash and adjacent emojis. `emoji_get_or_create()` now rejects invalid input before inserting with `API-VALIDATION-001` / SQLSTATE `22023`, and the new `emojis_emoji_char_valid` CHECK constraint (`supabase/schemas/public/tables/emojis.sql`) blocks direct table inserts with SQLSTATE `23514`; valid direct inserts remain allowed and `mood_set()` is unchanged because it delegates to the RPC. The Flutter picker already enforced one grapheme client-side, so no Dart change was needed. Added `supabase/test/emoji_validation.test.sql` covering valid/invalid shapes, compound/flag/keycap/ZWJ sequences, duplicate resolution and both rejection paths; replaced placeholder catalog values in the `supabase/test/drive_reaction_touch.test.sql` and `supabase/test/rls_anon_blocked.test.sql` fixtures with real emoji so they satisfy the new constraint; updated `docs/supabase/schema/doc.md`, `docs/supabase/database-logic/doc.md`, `docs/features/mood/doc.md` and `docs/features/shared-drive/doc.md`. · **Verification**: applied the function, constraint and updated RPC to the linked hosted project with `npx supabase@3.4.0 db query --remote --yes`; `pg_constraint` shows `emojis_emoji_char_valid`; `emoji_validation.test.sql`, `rpc_execute_grants.test.sql`, `mood_set.test.sql`, `drive_reaction_touch.test.sql` and `rls_anon_blocked.test.sql` all passed against the hosted database. · **Residual**: the validator recognises emoji by curated Unicode ranges and component tokens, so an obscure non-emoji codepoint inside those blocks could be accepted and a future emoji outside the ranges would be rejected; direct valid inserts are still permitted (only invalid ones are blocked), with a full read-only catalog restriction deferred to 39.3.
- **Sources**: Current-code review and live Supabase policy inspection.
- **Files**: `supabase/schemas/public/tables/emojis.sql`, `supabase/schemas/public/functions/emoji_get_or_create.sql`, `supabase/schemas/public/functions/mood_set.sql`, `Flutter/lib/features/mood/widgets/emoji_picker_sheet.dart`, `Flutter/lib/features/mood/mood_repository.dart`, `Flutter/lib/features/drive/drive_repository.dart`.
- **Defect**: `emojis.emoji_char` only has `NOT NULL` and `UNIQUE` constraints. The existing `emoji_get_or_create()` function inserts any supplied text without validation, and authenticated clients can also insert directly into the table. Flutter's picker checks `input.characters.length == 1`, but this validation can be bypassed by calling the RPC or inserting directly through Supabase.
  Consequently, arbitrary text or multiple emojis can enter the shared catalog, even though the application expects a single emoji character.
- **Fix**:
  1. Add server-side validation so `emoji_char` accepts exactly one valid emoji grapheme, matching Flutter's existing behavior.
  2. Apply validation through the existing `emoji_get_or_create()` path, which is already shared by Mood and Drive reactions.
  3. Prevent direct table inserts from bypassing validation, using database-level enforcement or by restricting direct INSERT access to the validated write path.
  4. Support compound emojis, including skin tones, flags, variation selectors and ZWJ sequences. Do not rely on `char_length() = 1`, which would reject valid compound emojis.
  5. Preserve the existing unique constraint and `ON CONFLICT` behavior.
- **Acceptance**:
  - Verify that valid single and compound emojis are accepted.
  - Verify that empty strings, plain text and multiple emojis are rejected.
  - Verify that direct table inserts cannot bypass validation.
  - Confirm that `mood_set()` and Drive reactions continue using the shared catalog correctly.
  - Confirm that duplicate emoji values resolve to the existing row without creating duplicates.

### 38.10 Keep uploadId out of stored Drive metadata and preserve notification correlation (🟢 LOW)
- [x] **Status: ✅ FIXED (2026-12-09, on `dev`)** — The defect was hosted/repository drift, not a source defect: the tracked definition already extracted `uploadId` into `v_upload_id`, removed it from the persisted `metadata`, and merged it into the outbox payload (`supabase/schemas/public/functions/media_complete_drive_upload.sql:34-38,117-119`). Applied that tracked definition to the linked hosted project with `npx supabase@3.4.0 db query --remote --yes`; no repository code, test, backend or doc change was required because they already describe and test the correct behavior. · **Verification**: before the apply, `supabase/test/media_complete_drive_upload.test.sql` failed with `2 failed: uploadId leaked into stored drive_items.metadata`; after the apply it passed all four sections (grants, enqueue/idempotency, membership/prefix guards, rollback atomicity). `pg_get_functiondef` confirms the live function strips `uploadId` from metadata and forwards it in the outbox payload; privilege checks show `anon=false`, `authenticated=false`, `service_role=true`. · **Residual**: this was deployment drift, so future changes to this RPC must still be applied to the hosted project; the hosted `drive_items` table had 0 rows, so no cleanup was needed.
- **Sources**: Hosted database inspection (`pg_get_functiondef`); `supabase/test/media_complete_drive_upload.test.sql:75-117`; `docs/features/shared-drive/doc.md:161,165-167`.
- **Files**: `supabase/schemas/public/functions/media_complete_drive_upload.sql:24-38,80-83,117-118`, `supabase/test/media_complete_drive_upload.test.sql:75-117`, `Backend/features/media/mediaWorkflow.service.js:188-218`, `Backend/test/media.routes.test.js:683-712`, `docs/features/shared-drive/doc.md:161-167`.
- **Defect**: The hosted RPC is outdated compared with the repository's source-of-truth definition. The backend intentionally sends the operational `uploadId` inside `p_metadata`, but the hosted function persists it in `drive_items.metadata` instead of treating it as a temporary correlation identifier. It also omits the identifier from the notification outbox payload, breaking the documented upload-to-notification traceability used by delivery diagnostics.
- **Fix**:
  - Apply the tracked `supabase/schemas/public/functions/media_complete_drive_upload.sql` definition to the linked hosted project using `npx supabase@3.4.0 db query --remote --yes --file supabase/schemas/public/functions/media_complete_drive_upload.sql`.
  - Extract `uploadId` from `p_metadata` into a dedicated local variable.
  - Remove `uploadId` from the metadata persisted in `drive_items`.
  - Forward the extracted identifier into the notification outbox payload when present.
  - Keep the existing backend upload contract and logging behavior unchanged.
  - Do not introduce additional tables, migrations or abstractions for this correction.
- **Acceptance**: `supabase/test/media_complete_drive_upload.test.sql` passes against the hosted database, including the uploadId separation, outbox idempotency, grants, membership/prefix and atomic-rollback assertions. A runtime assertion confirms that `drive_items.metadata` does not contain `uploadId`, while the corresponding notification outbox payload does. Upload completion and notification-delivery diagnostics retain the same correlation identifier.

### 38.11 Cascade game-question cleanup when a participant is deleted (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-09, on `dev`)** — Added `ON DELETE CASCADE` to `game_questions_user_id_a_fkey` and `game_questions_user_id_b_fkey` in `supabase/schemas/public/tables/game_questions.sql:11-12`; the `partnership_id` cascade is unchanged. Added `supabase/test/game_question_user_delete_cascade.test.sql`, a rolled-back fixture with two couples that deletes the `user_id_a` participant in one pair and the `user_id_b` participant in the other, asserting `auth.users` → `public.users` → `partnerships` → `game_questions` → `game_answers` for the affected couple while the unrelated couple survives. Updated `docs/supabase/schema/doc.md` and `docs/features/game/doc.md` to describe both direct FKs as cascading. · **Verification**: reproduced the defect on the hosted DB before the change (`23503` on `game_questions_user_id_a_fkey`); applied the two FK replacements with `npx supabase@3.4.0 db query --remote --yes`; `pg_constraint` now shows `confdeltype = 'c'` for both direct FKs and the partnership FK; the new test, `game_get_or_create_question.test.sql` and `rls_partnership_cancellation.test.sql` all passed against the hosted database. · **Residual**: deleting a user permanently removes that user's game questions and answers for both participants (no tombstone), which matches the existing partnership-cascade behavior; the hosted `game_questions` table had 0 rows, so no cleanup was needed.
- **Sources**: Hosted Supabase catalog inspection; isolated PostgreSQL FK deletion test; current schema definitions.
- **Files**: `supabase/schemas/public/tables/users.sql`, `supabase/schemas/public/tables/partnerships.sql`, `supabase/schemas/public/tables/game_questions.sql`, `supabase/schemas/public/tables/game_answers.sql`, `supabase/test/game_get_or_create_question.test.sql`.
- **Defect**: Deleting an `auth.users` record cascades to `public.users`, which should also remove the user's partnerships and their associated game questions. However, the direct foreign keys from `game_questions.user_id_a` and `user_id_b` use PostgreSQL's default `NO ACTION` behavior. These references prevent the deletion from completing, even though the corresponding partnership and game-question rows are supposed to be removed through the existing cascade chain.
- **Fix**:
  - Add `ON DELETE CASCADE` to `game_questions_user_id_a_fkey`.
  - Add `ON DELETE CASCADE` to `game_questions_user_id_b_fkey`.
  - Keep the existing `partnership_id` cascade unchanged.
  - Add a transactional SQL regression test that creates two users, their partnership, a game question and associated answers, then deletes one user's `auth.users` record.
  - Assert that the user profile, partnership, game question and associated answers are all removed.
  - Keep the test transactional and roll back all fixtures.
  - Apply the updated tracked schema to the hosted project using the established SQL workflow.
- **Acceptance**: Deleting either participant successfully cascades through `auth.users` → `public.users` → `partnerships` → `game_questions` → `game_answers`. The regression test passes, and the hosted foreign-key definitions match the repository. No unrelated game-question creation, voting, history or RLS behavior changes.

# Phase 39 — Restrict anon and authenticated access with RLS Policy

### 39.1 Restrict user_devices access to backend (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-09, on `dev`)** — Replaced the four self-scoped policies on `user_devices` with `backend_only_user_devices` (`FOR ALL TO authenticated USING (false) WITH CHECK (false)`), following the existing backend-only table pattern, and revoked every table privilege from `PUBLIC`, `anon` and `authenticated` in `supabase/schemas/public/tables/user_devices.sql`; `postgres` and `service_role` keep the full privilege set. Flutter already routes registration, revocation and preference sync through the signed backend endpoints, so no Dart change was needed. Updated `supabase/test/rls_policy_matrix.test.sql` (new invariant 9 pins the deny-all policy and the grant matrix), `supabase/test/rls_anon_blocked.test.sql` (A2 asserts anon direct SELECT/INSERT/UPDATE/DELETE now fail with `42501`), `docs/supabase/rls/doc.md` and `docs/supabase/schema/doc.md`. · **Verification**: live inspection before the change showed all four self policies and `anon`/`authenticated` allowed SELECT/INSERT/UPDATE/DELETE/TRUNCATE; after applying the policy/grant delta with `npx supabase@3.4.0 db query --remote --yes`, `rls_policy_matrix.test.sql`, `rls_anon_blocked.test.sql`, `prune_user_devices_dead_sessions.test.sql` and `rpc_execute_grants.test.sql` all passed against the hosted database, and the matrix confirms `anon`/`authenticated` have none of the five privileges while `service_role`/`postgres` retain them. · **Residual**: any future direct client device access would need a new backend route or RPC, because the table now rejects it at the privilege layer; the backend continues to use `service_role` for registration, revocation, notification targeting, request logging and retention cleanup.
- **Sources**: Current-code review, live Supabase policy and privilege inspection.
- **Files**: `supabase/schemas/public/tables/user_devices.sql`, `supabase/test/rls_policy_matrix.test.sql`, `supabase/test/rls_anon_blocked.test.sql`, `Backend/features/auth/auth.controller.js`, `Backend/features/notifications/notification.service.js`, `Backend/core/logger.js`, `Backend/core/jobs/retentionJob.js`, `supabase/schemas/public/functions/device_purge_dead_sessions.sql`, `docs/supabase/rls/doc.md`, `docs/supabase/schema/doc.md`.
- **Defect**: `user_devices` currently grants SELECT, INSERT, UPDATE and DELETE privileges to `anon` and `authenticated`. Its RLS policies allow authenticated users to access and modify their own device rows.
  However, Flutter already uses authenticated and signed backend endpoints for device registration and revocation. Database operations are performed through `adminSupabase` using the backend's `service_role` credentials. Direct client access is therefore unnecessary and exposes an additional write surface.
- **Fix**:
  1. Remove the client-facing RLS policies for SELECT, INSERT, UPDATE and DELETE on `user_devices`.
  2. Revoke table privileges from `PUBLIC`, `anon` and `authenticated`.
  3. Preserve the necessary privileges for `service_role` and `postgres`. The backend relies on `service_role` for device registration, revocation, notification targeting, logging and retention cleanup.
  4. Keep the existing backend routes, authentication, request signing, validation and rate limits unchanged.
  5. Do not introduce new RPCs or additional abstractions.
  6. Update the RLS policy matrix, relevant tests and documentation to describe `user_devices` as backend-only.
- **Acceptance**:
  - Verify that authenticated clients cannot directly SELECT, INSERT, UPDATE or DELETE `user_devices`, even for their own user ID.
  - Verify that `anon` has no direct table privileges.
  - Confirm that `service_role` retains the access required by all existing backend operations.
  - Confirm that device registration, revocation, notification targeting and retention cleanup continue working.
  - Ensure the updated RLS tests and policy matrix pass.

### 39.2 Restrict direct client writes to `drive_items` to the backend (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-09, on `dev`)** — Replaced `drive_items_related` (`FOR ALL`) with `drive_items_related_select` (`FOR SELECT TO authenticated USING (public.partnership_is_member(partnership_id))`) and revoked all table privileges on `public.drive_items` from `PUBLIC`, `anon` and `authenticated`, granting only `SELECT` to `authenticated` while `postgres` and `service_role` keep the full set (`supabase/schemas/public/tables/drive_items.sql:29-36`). Switched `touch_drive_item_from_reaction()` to `SECURITY DEFINER` with `SET search_path TO 'public'` and restricted `EXECUTE` to `postgres`/`service_role` (`supabase/schemas/public/functions/touch_drive_item_from_reaction.sql:1-17`), so reaction insert/update/delete triggers still bump `drive_items.updated_at` without client `UPDATE` grants. Backend upload completion and deletion stay on `service_role` (`Backend/features/media/mediaWorkflow.service.js`); no new RPCs or Flutter changes were added. Added `supabase/test/drive_items_client_read_only.test.sql` and updated `rls_policy_matrix.test.sql` (invariant 10), `rls_accepted_partnership_only.test.sql`, `rls_anon_blocked.test.sql` (A3 asserts `42501` for `drive_items` and for `anon` reads on `drive_item_reactions` whose `TO PUBLIC` policy subqueries `drive_items`), `rls_shared_table_with_check.test.sql`, `rpc_execute_grants.test.sql`, `docs/features/shared-drive/doc.md`, `docs/supabase/database-logic/doc.md`, `docs/supabase/rls/doc.md`, and `docs/supabase/schema/doc.md`. · **Verification**: applied to linked remote DB via `npx supabase@3.4.0 db query --remote --yes`; passed on remote: `drive_items_client_read_only.test.sql`, `drive_reaction_touch.test.sql`, `rls_policy_matrix.test.sql`, `rls_accepted_partnership_only.test.sql`, `rls_anon_blocked.test.sql`, `rls_shared_table_with_check.test.sql`, `rpc_execute_grants.test.sql`, `media_complete_drive_upload.test.sql`, `updated_at_triggers.test.sql`, `rls_self_scoped_with_check.test.sql`, `drive_items_name_unique.test.sql`, `debug_wipe_couple_data.test.sql`, `rls_user_isolation.test.sql`, `rls_partnership_cancellation.test.sql`; `npx supabase@3.4.0 db advisors --remote` clean for `drive_items`/`touch_drive_item_from_reaction`; `node scripts/generate_pgdelta_manifest.js --check` up to date; `cd Backend && npm test` 35/35 suites (389 tests, lint 0 errors / 4 pre-existing warnings); `flutter test test/drive_sync_coordinator_test.dart` 3/3 passed (`drive_filter_test.dart` failed in this environment on `google_fonts` network font fetch / `it` `MaterialLocalizations`, unrelated to 39.2). · **Residual**: `drive_item_reactions` policies stay `TO PUBLIC` until 39.4, so `anon` queries against `drive_item_reactions` fail with `42501` on the `drive_items` subquery rather than returning 0 rows.
- **Sources**: Current-code review; Supabase table grants and RLS policies.
- **Files**: `supabase/schemas/public/tables/drive_items.sql`, `supabase/schemas/public/functions/touch_drive_item_from_reaction.sql`, `supabase/schemas/public/tables/drive_item_reactions.sql`, `supabase/test/`, `Backend/features/media/mediaWorkflow.service.js`, relevant media route tests.
- **Defect**: A user belonging to a partnership can bypass the backend media workflow and directly insert synthetic `drive_items` rows, modify shared metadata or delete rows without triggering the corresponding R2 cleanup. This can create entries pointing to files that do not exist in storage or leave orphaned R2 objects. The existing membership check prevents cross-partnership access but does not prevent these direct mutations.
- **Fix**:
  1. Replace `drive_items_related` (`FOR ALL`) with a `SELECT`-only policy for `authenticated`, preserving the existing `partnership_is_member(partnership_id)` condition.
  2. Revoke all direct table privileges from `PUBLIC`, `anon` and `authenticated`, then grant `SELECT` only to `authenticated`. This must also remove `TRUNCATE`, which is not protected by RLS.
  3. Keep the existing write path through the backend using `service_role`, including upload completion and deletion. Do not introduce new RPCs or change the Flutter read flow.
  4. Before removing client `UPDATE` privileges, change `touch_drive_item_from_reaction()` to `SECURITY DEFINER` with a pinned safe `search_path`. Its current `SECURITY INVOKER` implementation updates the parent `drive_items` row when a reaction changes, so it would otherwise fail after revoking client update access. Keep this function narrowly scoped to updating the parent row.
  5. Preserve the existing `drive_items` membership checks and ensure the backend retains its required write privileges.
- **Acceptance**:
  - Authenticated users can still read only Drive items belonging to their accepted partnership.
  - Direct client `INSERT`, `UPDATE`, `DELETE` and `TRUNCATE` operations on `drive_items` are denied.
  - Backend upload completion and deletion continue working through `service_role`.
  - Adding, changing or deleting a reaction still updates the parent item's `updated_at` and advances the Drive sync cursor.
  - Existing Drive dashboard, active-item views, synchronization and media tests continue passing.
  - SQL tests verify both the new grants/policies and the continued behavior of the reaction trigger.

### 39.3 Restrict Flutter access to read-only on `game_questions`, `missyou`, `moods` and `emojis` (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-09, on `dev`)** — Replaced the write policies with SELECT-only `game_questions_related_select`, `missyou_related_select` and `moods_related_access` (`FOR SELECT TO authenticated`), kept `emojis`' `Public read access` policy, and removed every write policy. All four tables now `REVOKE ALL ... FROM PUBLIC, "anon", "authenticated"`, grant only `SELECT` to `authenticated`, and keep the full privilege set for `postgres`/`service_role` (`supabase/schemas/public/tables/*.sql`). Switched `game_get_or_create_question()`, `missyou_send()`, `mood_set()` and `emoji_get_or_create()` to `SECURITY DEFINER` with a pinned `search_path = public`, revoked `EXECUTE` from `PUBLIC`/`anon` and granted it to `authenticated`/`postgres`/`service_role`; `mood_set()` now raises `API-VALIDATION-003` / SQLSTATE `42501` when `user_current_id()` is NULL, and `emoji_get_or_create()` dropped `pg_temp` from its `search_path`. `game_update_question_status()` was already `SECURITY DEFINER`, so the `game_answers` trigger still transitions `game_questions` without a client `UPDATE` grant; no Dart change was needed because the repositories already write only through these RPCs. Updated `rls_policy_matrix.test.sql` (new invariant 10), `rls_anon_blocked.test.sql` (A4 + section C/D), `rls_accepted_partnership_only.test.sql`, `rls_shared_table_with_check.test.sql`, `rls_self_scoped_with_check.test.sql`, `rls_partnership_cancellation.test.sql` (J4/J5), `rpc_execute_grants.test.sql`, `emoji_validation.test.sql`, `game_get_or_create_question.test.sql`, `game_pick_question.test.sql`, `docs/supabase/{rls,schema,database-logic}/doc.md`, `docs/features/{game,miss-you,mood,partnership}/doc.md`. · **Verification**: applied the table/policy delta and the four RPC definitions to the linked remote DB with `npx supabase@3.4.0 db query --remote --yes`; live catalogs confirm one `SELECT` policy per table, `authenticated` holding `SELECT` only, no `anon` privilege, full `postgres`/`service_role` privileges, and `prosecdef = true` / `search_path=public` / `anon=false` / `authenticated=true` on all four RPCs. Passed on remote: `rls_policy_matrix`, `rls_anon_blocked`, `rls_accepted_partnership_only`, `rls_shared_table_with_check`, `rls_self_scoped_with_check`, `rls_partnership_cancellation`, `rpc_execute_grants`, `rpc_error_codes`, `emoji_validation`, `game_get_or_create_question`, `game_pick_question`, `mood_set`, `drive_items_client_read_only`, `drive_reaction_touch`, `debug_wipe_couple_data`, and the rest of the suite (26/27 test files pass; `rpc_error_codes` emits no result line but ran without error); `node scripts/generate_pgdelta_manifest.js --check` up to date. `rls_partnership_creation.test.sql` fails at A-post only because production now holds a real accepted partnership (id 387, created 2026-11-25) while that test asserts the table is empty; unrelated to this change. · **Residual**: `anon` reads of these four tables now raise `42501` (grant layer) instead of returning 0 rows. `game_answers` stays `TO PUBLIC` until 39.4, but its SELECT policy subqueries `game_questions`, so an `anon` read of `game_answers` also raises `42501`.
- **Sources**: Current-code inspection of Supabase RLS policies, table grants, RPCs and Flutter repositories.
- **Files**: `supabase/schemas/public/tables/game_questions.sql`, `supabase/schemas/public/tables/missyou.sql`, `supabase/schemas/public/tables/moods.sql`, `supabase/schemas/public/tables/emojis.sql`, `supabase/schemas/public/functions/game_get_or_create_question.sql`, `supabase/schemas/public/functions/missyou_send.sql`, `supabase/schemas/public/functions/mood_set.sql`, `supabase/schemas/public/functions/emoji_get_or_create.sql`, related trigger functions and SQL tests.
- **Defect**: Authenticated Flutter clients have unnecessary direct INSERT, UPDATE and DELETE privileges on tables whose writes should be controlled by database functions. Direct table access bypasses the intended application workflows and allows clients to manipulate records outside those workflows.
- **Fix**:
  1. Replace the write-capable RLS policies on all four tables with SELECT-only policies for `authenticated`, preserving their current read restrictions:
     - `game_questions`: accepted partnership members.
     - `missyou`: accepted partnership members.
     - `moods`: own entries and accepted partner entries.
     - `emojis`: public read access.
  2. Revoke direct `INSERT`, `UPDATE`, `DELETE` and `TRUNCATE` privileges from `anon` and `authenticated` on these tables; grant `SELECT` only to `authenticated`. Remove other unnecessary client privileges while preserving backend and migration access.
  3. Preserve the existing controlled write paths through `game_get_or_create_question()`, `missyou_send()`, `mood_set()` and `emoji_get_or_create()`. Adapt their security context where necessary, using `SECURITY DEFINER`, a fixed safe `search_path`, explicit caller/partnership validation and restricted EXECUTE grants. Flutter must retain access only to the RPCs it actually uses.
  4. Preserve the `game_answers` workflow: its trigger `game_update_question_status()` currently updates `game_questions` when answers change. Ensure this controlled status transition continues working after direct client UPDATE privileges are revoked, without granting Flutter direct write access.
  5. Keep `emoji_get_or_create()` available to authenticated Flutter clients for Drive reactions and Mood creation, but enforce the server-side emoji validation planned separately.
- **Acceptance**:
  - Flutter can SELECT from all four tables, including the existing Realtime subscriptions.
  - Direct client INSERT, UPDATE, DELETE and TRUNCATE operations are denied.
  - Game question creation still works through `game_get_or_create_question()`, and answer submissions still update question status correctly.
  - Miss-You signals can still be created through `missyou_send()`.
  - Mood entries can still be created through `mood_set()`, including personal moods without an accepted partnership.
  - Drive reactions and Mood creation can still resolve emoji IDs through `emoji_get_or_create()`.
  - SQL tests verify table privileges, RLS policies, RPC permissions and all affected trigger workflows.

### 39.4 Restrict identity-dependent RLS policies to `authenticated` instead of `PUBLIC` (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-09, on `dev`)** — Changed the target role from `PUBLIC` to `authenticated` on all 16 listed policies without touching their `USING`/`WITH CHECK` predicates: `bucket_items_partnership_access`, the four `drive_item_reactions_*` policies, `favorites_own`, the four `game_answers_*` policies, `notifications_select_own`, `profiles_insert_self`/`profiles_update_self`, `Users can view their own roles`, and `users_insert_self`/`users_update_self` (`supabase/schemas/public/tables/*.sql`). The `roles`, `emojis` and `game_question_bank` catalogs stay `TO PUBLIC`; `users_insert_service_role` stays `TO service_role`; `logs_auth_failures` was left for the 39.5 backend-only restriction. Added invariant 11 to `rls_policy_matrix.test.sql` (each policy exists once and targets `authenticated` only, no `PUBLIC`/`anon`), moved `game_answers` and `drive_item_reactions` into the anon empty-read sweep in `rls_anon_blocked.test.sql` (they now return 0 rows instead of `42501` via the parent subquery), and updated the anon expectations in `rls_accepted_partnership_only.test.sql`. Updated `docs/supabase/rls/doc.md`: matrix target-role column, per-policy detail entries and a new implementation-status bullet. · **Verification**: applied the 16 `ALTER POLICY ... TO "authenticated"` statements to the linked remote DB with `npx supabase@3.4.0 db query --remote --yes`; live `pg_policies` shows every listed policy as `{authenticated}`, `users_insert_service_role` as `{service_role}`, and the three catalogs unchanged. `rls_policy_matrix.test.sql` passes all 11 invariants; `rls_anon_blocked.test.sql` and `rls_accepted_partnership_only.test.sql` pass; full SQL suite 26/27 files pass (`rpc_error_codes` emits no result line but ran without error), with only the pre-existing `rls_partnership_creation` A-post failure caused by the real production partnership row 387; `node scripts/generate_pgdelta_manifest.js --check` up to date. · **Residual**: table grants are unchanged, so `anon` still holds `SELECT`/`INSERT` privileges on most of these tables and is denied by RLS (reads return 0 rows, writes raise `42501`); 39.5/39.6 revoke those grants. `logs_notifications` still grants `SELECT` to `anon` but its only policy is now authenticated-only, so anon reads 0 rows until 39.5 makes it backend-only.
- **Sources**: Current-code inspection; live Supabase `pg_policies` verification.
- **Files**: `supabase/schemas/public/tables/bucket_items.sql`, `supabase/schemas/public/tables/drive_item_reactions.sql`, `supabase/schemas/public/tables/favorites.sql`, `supabase/schemas/public/tables/game_answers.sql`, `supabase/schemas/public/tables/logs_notifications.sql`, `supabase/schemas/public/tables/user_profiles.sql`, `supabase/schemas/public/tables/user_roles.sql`, `supabase/schemas/public/tables/users.sql`, `supabase/test/rls_policy_matrix.test.sql`, `supabase/test/rls_anon_blocked.test.sql`, `docs/supabase/rls/doc.md`.
- **Defect**: Identity-dependent policies are unnecessarily assigned to `PUBLIC`, making them applicable to both `anon` and `authenticated`. Their existing predicates currently prevent anonymous access, but the policy target does not reflect the intended access boundary.
- **Fix**:
  1. Change `TO PUBLIC` to `TO authenticated` on the following existing policies, preserving their current commands, `USING` and `WITH CHECK` expressions:
     - `bucket_items_partnership_access`.
     - All four `drive_item_reactions` policies: `delete_own`, `manage_own`, `related_select` and `update_own`.
     - `favorites_own`.
     - All four `game_answers` policies: `delete_own`, `manage_own`, `related_select` and `update_own`.
     - `notifications_select_own`.
     - `profiles_insert_self` and `profiles_update_self`.
     - `Users can view their own roles`.
     - `users_insert_self` and `users_update_self`.
  2. Do not change the existing ownership, user identity or accepted-partnership checks. This item only changes the policy target role.
  3. Preserve intentionally public catalog policies on `roles`, `emojis` and `game_question_bank`.
  4. Leave `logs_auth_failures` for a separate backend-only restriction: its policy should ultimately target `service_role`, not `authenticated`.
  5. Do not duplicate the policy changes already covered by items 38.7 (`drive_items`), 38.8 (`game_questions`, `missyou`, `moods`, `emojis`) and 38.10 (`user_devices`).
  6. Update the RLS documentation and extend the policy matrix test with an explicit assertion that the listed identity-dependent policies target only `authenticated`.
- **Acceptance**:
  - Every listed policy targets `authenticated`, with no change to its existing authorization predicates.
  - Anonymous clients cannot use these policies to read or mutate user data.
  - Authenticated users retain the same permitted operations and partnership restrictions as before.
  - The three intentionally public catalogs remain publicly readable.
  - `rls_policy_matrix.test.sql` verifies the expected policy target roles and preserves the existing RLS invariants.
  - `rls_anon_blocked.test.sql` continues to pass, and the affected authenticated-user workflows remain functional.

### 39.5 Revoke direct client privileges from backend-only tables (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-09, on `dev`)** — Revoked every direct privilege from `PUBLIC`, `anon`, `authenticated` and `service_role` on the seven backend-only tables (`request_nonces`, `session_bindings`, `logs_api_access`, `logs_api_errors`, `logs_auth_failures`, `logs_security_events`, `logs_notifications`) and re-granted `service_role` only the access its flows need: `SELECT`/`INSERT`/`DELETE` on `request_nonces` and the five `logs_*` tables (`SELECT` is required because a `DELETE ... WHERE created_at/expires_at` filter reads those columns — without it the retention job and `logs_cleanup()` fail with `42501`), and `SELECT`/`INSERT`/`UPDATE` on `session_bindings` (`supabase/schemas/public/tables/*.sql`). Dropped `notifications_select_own` (the table now has no policy and relies on RLS default-deny), changed `service_role_only` on `logs_auth_failures` from `TO PUBLIC` to `TO service_role` with its predicate unchanged, and revoked `SELECT`/`UPDATE`/`USAGE` on `notifications_logs_id_seq` from `PUBLIC`, `anon`, `authenticated` and `service_role`, granting `USAGE` back to `service_role` only (`supabase/schemas/public/sequences/notifications_logs_id_seq.sql`). The five pre-existing deny policies on `request_nonces`, `session_bindings`, `logs_api_access`, `logs_api_errors` and `logs_security_events` are untouched; `notification_outbox` and `user_devices` were not modified. Tests: new invariant 12 in `rls_policy_matrix.test.sql` uses `has_table_privilege`/`has_sequence_privilege` to pin the exact role/privilege matrix, the preserved deny policies, the missing `logs_notifications` policy and the `service_role`-only auth-failure policy; invariant 2 now exempts backend-only tables with no client `SELECT`; invariant 11 no longer lists the removed policy. `rls_anon_blocked.test.sql` adds section A5 asserting `42501` for anon `SELECT`/`INSERT`/`UPDATE`/`DELETE` on all seven tables and drops `logs_notifications` from the empty-read sweep. Updated `docs/supabase/rls/doc.md` and `docs/supabase/schema/doc.md`. · **Verification**: applied the revoke/grant/alter/drop statements to the linked remote DB with `npx supabase@3.4.0 db query --remote --yes`; live `pg_class.relacl` shows `service_role=ard` on `request_nonces` and the five `logs_*` tables, `arw` on `session_bindings`, and `U` on `notifications_logs_id_seq`; live `pg_policies` shows `logs_notifications` with no policy and `service_role_only` targeting `{service_role}`. Full SQL suite 26/27 files pass (`rpc_error_codes` emits no result line but ran without error); `rpc_execute_grants`, `retention_cleanup_old_logs`, `rls_policy_matrix`, `rls_anon_blocked` and `debug_wipe_couple_data` all pass; only the pre-existing `rls_partnership_creation` A-post failure (real production partnership row 387) remains; `node scripts/generate_pgdelta_manifest.js --check` up to date. · **Residual**: the identity sequences owned by `logs_api_access`, `logs_api_errors` and `logs_security_events` still grant `anon`/`authenticated` sequence privileges; existing objects were outside 39.7's default-privilege scope, which changes only future objects. Client roles cannot insert into those tables, so the sequence access is not currently reachable through the tables.
- **Sources**: `Backend/core/infra/nonceStore.js`, `Backend/features/auth/authRisk.service.js`, `Backend/core/logger.js`, `Backend/core/jobs/retentionJob.js`
- **Files**: `supabase/schemas/public/tables/request_nonces.sql`, `supabase/schemas/public/tables/session_bindings.sql`, `supabase/schemas/public/tables/logs_api_access.sql`, `supabase/schemas/public/tables/logs_api_errors.sql`, `supabase/schemas/public/tables/logs_auth_failures.sql`, `supabase/schemas/public/tables/logs_security_events.sql`, `supabase/schemas/public/tables/logs_notifications.sql`,`supabase/schemas/public/sequences/notifications_logs_id_seq.sql`, `supabase/test/rls_anon_blocked.test.sql`, `supabase/test/rls_policy_matrix.test.sql`, `docs/supabase/rls/doc.md`
- **Defect**:
  - The seven backend-only tables currently grant privileges such as `SELECT`, `INSERT`, `UPDATE`, `DELETE`, `TRUNCATE`, `REFERENCES`, `TRIGGER` and `MAINTAIN` to `anon` and `authenticated`.
  - `logs_notifications` also grants read access through the `notifications_select_own` policy, and its associated sequence grants `USAGE` to client roles.
  - `logs_auth_failures` uses a policy targeting `PUBLIC`, even though its predicate restricts access to `service_role`.
- **Fix**:
  1. Revoke all direct privileges from `PUBLIC`, `anon` and `authenticated` on the seven tables using `REVOKE ALL PRIVILEGES ON TABLE ...`.
  2. Grant `service_role` only the privileges required by the existing flows:
     - `request_nonces`: `INSERT`, `DELETE`.
     - `session_bindings`: `SELECT`, `INSERT`, `UPDATE`.
     - The five `logs_*` tables: `INSERT`, `DELETE`.
     - `postgres` remains the owner of the tables.
  3. Revoke `SELECT`, `UPDATE` and `USAGE` from `PUBLIC`, `anon` and `authenticated` on the `notifications_logs_id_seq` sequence, while retaining `USAGE` for `service_role`.
  4. Remove the `notifications_select_own` policy from `logs_notifications`, since the table is used exclusively by the backend. Also restrict `service_role_only` on `logs_auth_failures` to `TO service_role`, preserving the existing predicate.
  5. Keep the existing deny policies on `request_nonces`, `session_bindings`, `logs_api_access`, `logs_api_errors` and `logs_security_events` as an additional layer of protection; do not introduce alternative client access.
  6. Do not modify `notification_outbox`: its client privileges have already been correctly revoked. Verify that `user_devices` remains covered by item 38.10.
  7. Update the tests and RLS documentation. Do not modify global default privileges in this change: they will be handled separately.
- **Acceptance**:
  - `anon` and `authenticated` have no direct privileges on the seven tables, including privileges inherited through `PUBLIC`.
  - The same roles have no privileges on the `notifications_logs_id_seq` sequence.
  - `service_role` retains only the privileges required for nonce handling, session binding, logging and retention.
  - Backend flows continue to work without unnecessary changes to application logic.
  - The permissive policies on `user_devices` and `logs_notifications` no longer allow direct client access.
  - `notification_outbox` and `user_devices` retain their existing restrictions.
  - Tests explicitly verify effective privileges using `has_table_privilege` and `has_sequence_privilege`, in addition to backend flows.

### 39.6 Remove unnecessary write privileges from read-only tables and views (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-10, on `dev`)** — Made `game_question_bank`, `roles`, `user_roles`, `users`, `v_active_partnership` and `v_drive_dashboard` read-only for clients: each schema file now revokes every privilege from `PUBLIC`, `anon` and `authenticated` and grants back `SELECT` only, leaving the `postgres`/`service_role` default grants untouched (`supabase/schemas/public/tables/*.sql`, `supabase/schemas/public/views/*.sql`). Dropped `users_insert_self` and `users_update_self`; `users` keeps `users_select_self` and the `service_role` provisioning policy, and rows are created only by the `SECURITY DEFINER` `user_create_from_auth()` trigger. Revoked `SELECT`/`UPDATE`/`USAGE` on `users_id_seq` from `PUBLIC`, `anon` and `authenticated`, keeping the full sequence grant for `postgres` and `service_role` (`supabase/schemas/public/sequences/users_id_seq.sql`). `default_privileges.sql` was not modified, per the item. Tests: new invariant 13 in `rls_policy_matrix.test.sql` uses `has_table_privilege`/`has_sequence_privilege` to pin `SELECT`-only for `anon`/`authenticated`, the full privilege set for `postgres`/`service_role`, the removed self-write policies, the surviving policies and the closed sequence; `rls_self_scoped_with_check.test.sql` and `rls_user_isolation.test.sql` now expect `42501` for client `users` writes and updates instead of silent RLS filtering. Updated `docs/supabase/rls/doc.md` (matrix rows, `users` policy section, views and a new implementation-status bullet) and `docs/supabase/schema/doc.md` (`users`, the catalogs, `roles`/`user_roles`, the two views and the sequence). · **Verification**: applied the revoke/grant/drop statements to the linked remote DB with `npx supabase@3.4.0 db query --remote --yes`; live `pg_class.relacl` shows `anon=r`/`authenticated=r` on the four tables and two views (with `postgres`/`service_role` still full), `users_id_seq` granted only to `postgres`/`service_role`, and `pg_policies` confirms `users_insert_self`/`users_update_self` are gone while `users_insert_service_role` and `users_select_self` remain. Full SQL suite 26/27 files pass (`rpc_error_codes` emits no result line but ran without error), with only the pre-existing `rls_partnership_creation` A-post failure (real production partnership row 387); `rpc_execute_grants`, `rls_policy_matrix`, `rls_anon_blocked`, `rls_self_scoped_with_check`, `rls_user_isolation`, `user_signup_provisioning` and `updated_at_triggers` all pass; `node scripts/generate_pgdelta_manifest.js --check` up to date. · **Residual**: the global default privileges still grant full table/sequence access to `anon`/`authenticated` on newly created objects, and the `users` identity trigger stays as defense-in-depth even though clients can no longer write the table; both are intentional (default privileges are item 39.7).
- **Sources**: `Flutter/lib/features/games/game_question_bank_repository.dart`, `Flutter/lib/features/settings/user_repository.dart`, `Flutter/lib/features/partnership/partnership_repository.dart`, `Flutter/lib/features/drive/drive_repository.dart`, `supabase/schemas/public/tables/`, `supabase/schemas/public/views/`
- **Files**: `supabase/schemas/public/tables/game_question_bank.sql`, `supabase/schemas/public/tables/roles.sql`, `supabase/schemas/public/tables/user_roles.sql`, `supabase/schemas/public/tables/users.sql`, `supabase/schemas/public/views/v_active_partnership.sql`, `supabase/schemas/public/views/v_drive_dashboard.sql`, `supabase/schemas/public/sequences/users_id_seq.sql`, `supabase/test/rls_policy_matrix.test.sql`, `docs/supabase/rls/doc.md`
- **Defect**:
  - `game_question_bank`, `roles`, `user_roles` and `users` retain unnecessary DML privileges for client access.
  - `v_active_partnership` and `v_drive_dashboard` also grant write privileges, despite being used exclusively for SELECT operations.
  - `users_id_seq` grants `SELECT`, `UPDATE` and `USAGE` to client roles, even though user creation is handled through the `user_create_from_auth()` trigger.
  - `users` retains the `users_insert_self` and `users_update_self` policies, which are no longer necessary for the current Flutter flow.
- **Fix**:
  1. Revoke all privileges other than `SELECT` from `PUBLIC`, `anon` and `authenticated` on the four tables and two views. Retain `SELECT` for the required roles, without modifying existing read policies unless their adjustment is already covered by phase 39.4.
  2. Keep the privileges of `postgres` and `service_role` unchanged to avoid interfering with provisioning, functions and backend operations.
  3. Remove the `users_insert_self` and `users_update_self` policies: user creation is already handled by `user_create_from_auth()`, while Flutter uses `users` exclusively to retrieve the profile. Keep `users_select_self` and `users_insert_service_role`.
  4. Revoke all privileges on the `users_id_seq` sequence from `PUBLIC`, `anon` and `authenticated`, while retaining those required by `postgres` and `service_role`.
  5. Do not modify the readability of the three public catalogs (`game_question_bank`, `roles` and `emojis`). `user_roles` must continue to enforce its per-user access control.
  6. Update the tests and RLS documentation to explicitly represent tables and views that are accessible in read-only mode.
  7. Do not modify `default_privileges.sql`: restrictions on default privileges will be handled separately.
- **Acceptance**:
  - `anon` and `authenticated` retain only `SELECT` on the four table objects and two views.
  - Neither role retains `INSERT`, `UPDATE`, `DELETE`, `TRUNCATE`, `REFERENCES`, `TRIGGER` or `MAINTAIN` on these objects.
  - `users_id_seq` is no longer accessible to client roles.
  - The `user_create_from_auth()` trigger continues to create `users`, `user_profiles` and `user_roles` correctly.
  - Flutter continues to retrieve profiles, the question catalog, partnerships and Drive data without regressions.
  - RLS checks continue to prevent access to data belonging to other users or partnerships.
  - Tests verify effective privileges through `has_table_privilege()` and `has_sequence_privilege()`.

### 39.7 Restrict PostgreSQL default privileges for postgres and supabase_admin (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-10, on `dev`)** — Restricted the application-owned creator only: `supabase/schemas/public/default_privileges.sql` now revokes every default table and sequence privilege, and function `EXECUTE`, from `PUBLIC`, `anon` and `authenticated`, both globally (no `IN SCHEMA`) and in `public`, for `postgres`; `service_role` keeps the `public` table (`SELECT`/`INSERT`/`UPDATE`/`DELETE`/`TRUNCATE`/`REFERENCES`/`TRIGGER`/`MAINTAIN`), sequence (`SELECT`/`UPDATE`/`USAGE`) and function (`EXECUTE`) defaults the backend needs. The global `REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC` is required because PostgreSQL's built-in `PUBLIC` `EXECUTE` applies in every schema and a `public`-only revoke cannot remove it. `supabase_admin` is treated as Supabase-managed: `postgres` cannot alter its defaults (`42501`), membership in it is reserved and `SET ROLE` is denied, so its public ACLs are asserted as the documented platform baseline instead of being modified. It owns no objects in `public`; every extension is already in `extensions`, `pg_catalog` or `vault`, so no extension move was needed. Existing object grants, explicit RPC grants and the `service_role` privileges are untouched. The global function revoke also removed the built-in `PUBLIC` execute from the `pg_temp` test helpers created by `postgres`, so every test that calls one under a role now grants `EXECUTE` on it explicitly. Tests: new invariant 14 in `rls_policy_matrix.test.sql` creates probe tables/sequences/functions in a fresh schema and in `public` and checks effective inherited privileges, the global/public `pg_default_acl` entries, the `service_role` grants, the `supabase_admin` baseline and the absence of `supabase_admin`-owned objects in `public`. Updated `docs/supabase/rls/doc.md` (new Default Privileges section + status bullet) and `docs/supabase/database-logic/doc.md`. · **Verification**: applied `default_privileges.sql` to the linked remote DB with `npx supabase@3.4.0 db query --remote --yes --file supabase/schemas/public/default_privileges.sql`; live `pg_default_acl` shows `{postgres=X/postgres}` for the global function default, `{postgres=arwdDxtm/postgres,service_role=arwdDxtm/postgres}`, `{postgres=rwU/postgres,service_role=rwU/postgres}` and `{postgres=X/postgres,service_role=X/postgres}` for the public table/sequence/function defaults, and no `anon`/`authenticated` entries; `rls_policy_matrix.test.sql` passes all 14 invariants against the hosted database; `rls_anon_blocked`, `rls_partnership_cancellation`, `rls_self_scoped_with_check`, `rls_shared_table_with_check`, `bucket_items_category_check`, `drive_items_client_read_only`, `drive_items_name_unique`, `emoji_validation`, `media_complete_drive_upload`, `notification_outbox` and `rpc_execute_grants` also pass; `rls_partnership_creation` still fails only its pre-existing A-post assertion (production partnership row 387); `node scripts/generate_pgdelta_manifest.js --check` up to date. · **Residual**: the platform-managed `supabase_admin` public defaults still grant `anon`/`authenticated` on objects that role creates, so future extensions must stay out of `public` (invariant 14 fails if one lands there); the Supabase-managed `storage`/`graphql` schema-specific `postgres` defaults are left untouched because no application object is created there; a Supabase platform update can change the asserted baseline. See https://supabase.com/kb/troubleshooting/cant-change-the-default-privileges-of-supabase_admin-in-the-public-schema-448af9.
- **Sources**: `supabase/schemas/public/default_privileges.sql`, PostgreSQL catalog `pg_default_acl`, https://supabase.com/kb/troubleshooting/cant-change-the-default-privileges-of-supabase_admin-in-the-public-schema-448af9
- **Files**: `supabase/schemas/public/default_privileges.sql`, `supabase/test/rls_policy_matrix.test.sql`, `supabase/test/rls_anon_blocked.test.sql`, `supabase/test/rls_partnership_cancellation.test.sql`, `supabase/test/rls_partnership_creation.test.sql`, `supabase/test/rls_self_scoped_with_check.test.sql`, `supabase/test/rls_shared_table_with_check.test.sql`, `supabase/test/bucket_items_category_check.test.sql`, `supabase/test/drive_items_client_read_only.test.sql`, `supabase/test/drive_items_name_unique.test.sql`, `supabase/test/emoji_validation.test.sql`, `supabase/test/media_complete_drive_upload.test.sql`, `supabase/test/notification_outbox.test.sql`, `docs/supabase/rls/doc.md`, `docs/supabase/database-logic/doc.md`
- **Defect**:
  - Default privileges for `postgres` automatically granted:
    - **Tables**: `DELETE`, `INSERT`, `MAINTAIN`, `REFERENCES`, `SELECT`, `TRIGGER`, `TRUNCATE`, `UPDATE` to `anon` and `authenticated`.
    - **Sequences**: `SELECT`, `UPDATE`, `USAGE` to `anon` and `authenticated`.
    - **Functions**: `EXECUTE` to `anon` and `authenticated`, in addition to PostgreSQL's built-in `PUBLIC` `EXECUTE`.
  - The repository only configured `postgres`, while the live database also has `supabase_admin` defaults. Those are platform-managed and cannot be changed by `postgres`; the configuration in the repository could not make the two creators consistent.
- **Fix**:
  1. Standardize the default privileges owned by `postgres` with `ALTER DEFAULT PRIVILEGES FOR ROLE`, both globally and in `public`.
  2. For new tables, revoke all default privileges from `PUBLIC`, `anon` and `authenticated`.
  3. For new sequences, revoke `SELECT`, `UPDATE` and `USAGE` from `PUBLIC`, `anon` and `authenticated`.
  4. For new functions, revoke `EXECUTE` from `PUBLIC`, `anon` and `authenticated`, including a global `REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC` so schema-specific revokes cannot leave the built-in grant in place. Retain `EXECUTE` for `service_role` in `public`.
  5. Retain the `public` default privileges required by `service_role`, without adding global grants to `postgres` or `supabase_admin`.
  6. Treat `supabase_admin` as Supabase-managed: do not attempt `ALTER DEFAULT PRIVILEGES FOR ROLE`, role membership or `SET ROLE`; verify its documented baseline and that it owns no objects in `public`.
  7. Keep relocatable extensions in `extensions`; do not drop or recreate non-relocatable extensions (`plpgsql`, `supabase_vault`).
  8. Preserve explicit GRANTs on individual functions and do not modify the privileges of existing objects: defaults apply only to objects created afterwards.
  9. Update tests and documentation to distinguish application-owned defaults from Supabase-managed defaults.
- **Acceptance**:
  - New tables, sequences and functions created by `postgres` grant nothing to `PUBLIC`, `anon` or `authenticated`, both globally and in `public`, verified by creating probe objects in a rolled-back transaction.
  - New functions created by `postgres` in any schema do not inherit PostgreSQL's `PUBLIC` `EXECUTE`.
  - `service_role` retains the `public` defaults required by the backend, and RPCs with explicit grants continue to work.
  - `supabase_admin` remains the documented Supabase-managed baseline: no global default ACLs and no owned objects in `public`. It is not synchronized with `postgres`, because hosted Supabase does not allow that.
  - No existing object privileges change.
  - Tests verify effective default privileges for `postgres` and the platform-managed `supabase_admin` baseline, and Supabase documentation reflects the distinction.

### 39.8 Extend RLS tests with explicit privilege and default ACL checks (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-10, on `dev`)** — Added matrix invariant 15, which pins the six client-writable tables (`bucket_items`, `drive_item_reactions`, `favorites`, `game_answers`, `user_profiles`, `partnerships`): `authenticated` keeps the DML its RLS policies expose, `anon` keeps `SELECT` and is filtered by RLS, neither client role holds `TRUNCATE`/`REFERENCES`/`TRIGGER`/`MAINTAIN`, and `postgres`/`service_role` keep all eight. The check exposed those four unused grants on all six tables; revoked them from `anon`/`authenticated` in the six table files and on the linked remote, because `TRUNCATE` bypasses RLS and no client flow uses any of the four. Extended invariants 8-10 to cover the same eight privilege types, closing the `REFERENCES`/`TRIGGER`/`MAINTAIN` gap on `user_devices`, `drive_items`, `game_questions`, `missyou`, `moods` and `emojis`. `rls_anon_blocked.test.sql` already asserted `42501` for the backend-only tables (A2 from 39.1, A5 from 39.5); added A0 so the section-A zero-row sweep proves anon holds `SELECT` and the result is RLS filtering, not a missing privilege. Updated `docs/supabase/rls/doc.md` with the writable-table grant surface and a status bullet. · **Verification**: applied the six `REVOKE` statements to the linked remote with `npx supabase@3.4.0 db query --remote --yes`; `rls_policy_matrix.test.sql` passes all 15 invariants, `rls_anon_blocked.test.sql`, `rls_self_scoped_with_check.test.sql`, `rls_shared_table_with_check.test.sql` and `rls_accepted_partnership_only.test.sql` pass; `node scripts/generate_pgdelta_manifest.js --check` up to date. · **Residual**: `anon` still holds `SELECT`/`INSERT`/`UPDATE`/`DELETE` on the five writable tables and `SELECT`/`UPDATE` on `partnerships`; those paths are RLS-denied rather than grant-denied, and invariant 15 pins that shape. The identity sequences of those tables still grant client roles `USAGE`/`SELECT`/`UPDATE` because client inserts need `nextval`, and sequence privileges are not covered by RLS.
- **Files**: `supabase/test/rls_policy_matrix.test.sql`, `supabase/test/rls_anon_blocked.test.sql`, `supabase/schemas/public/tables/bucket_items.sql`, `supabase/schemas/public/tables/drive_item_reactions.sql`, `supabase/schemas/public/tables/favorites.sql`, `supabase/schemas/public/tables/game_answers.sql`, `supabase/schemas/public/tables/user_profiles.sql`, `supabase/schemas/public/tables/partnerships.sql`, `docs/supabase/rls/doc.md`
- **Defect**:
  - Tests can pass even when `anon` or `authenticated` retain privileges such as `INSERT`, `UPDATE`, `DELETE`, `TRUNCATE`, `REFERENCES`, `TRIGGER` and `MAINTAIN`.
  - Default ACLs are now pinned by 39.7's invariant 14; the remaining gap is the per-object privilege surface (tables, views and sequences) beyond the objects already covered by invariants 8-13.
  - `rls_anon_blocked.test.sql` still considers receiving zero rows from backend-only tables sufficient, whereas after privilege revocation the query must be rejected directly by the database.
- **Fix**:
  1. Extend `rls_policy_matrix.test.sql` with explicit checks using `has_table_privilege()` for `anon` and `authenticated`:
     - **Backend-only tables**: no privileges whatsoever, including `SELECT`, on the tables covered by phase 39.5 and `user_devices` (38.10).
     - **Read-only tables**: only `SELECT` on the tables and views covered by phase 39.6.
     - **Tables where client-side writes are still expected**: retain the privileges required by existing flows, avoiding regressions.
  2. Add checks using `has_sequence_privilege()` for sequences that have already been made inaccessible to clients, including `users_id_seq` and `notifications_logs_id_seq`.
  3. Keep 39.7's default-ACL checks: restrictive for `postgres` (tables, sequences, functions; global and `public`) and the documented platform baseline for `supabase_admin`. Do not expect `supabase_admin` to become restrictive; extend the check only when a creator or object type is added.
  4. Extend `rls_anon_blocked.test.sql` to verify that read queries against backend-only tables are rejected with SQLSTATE `42501`, instead of merely expecting zero rows. Apply this check to `user_devices` and `logs_notifications` as well.
  5. Keep the existing RLS behavior checks: protected tables must continue to hide unauthorized rows, and the three public catalogs (`roles`, `emojis`, `game_question_bank`) must remain readable.
  6. Ensure that tests distinguish between a missing privilege and an RLS policy returning zero rows: these are two different conditions and must be verified separately.
- **Acceptance**:
  - `rls_policy_matrix.test.sql` verifies the effective privileges of `anon` and `authenticated` on the relevant tables, views and sequences.
  - Default privileges for `postgres` remain verified as restrictive, and the `supabase_admin` platform baseline is verified; both cover global and `public` ACLs.
  - No unintended `postgres` default grant to `PUBLIC`, `anon` or `authenticated` can go undetected; `supabase_admin` is asserted against its documented baseline, not as restricted.
  - `service_role` retains the intended default privileges.
  - `rls_anon_blocked.test.sql` verifies that operations on backend-only tables are effectively rejected.
  - Tests continue to verify the readability of public catalogs and RLS isolation on other tables.
  - Both files remain executable within a transaction with rollback of test data, without modifying real data.

# Phase 40 — Persistent game reminder cooldown

### **40.1 Enforce the `answerReminder` cooldown atomically in the notification outbox (🟡 MEDIUM)**
- [x] **Status: ✅ FIXED (2026-12-10, on `dev`)** — `notification_outbox_enqueue()` (`supabase/schemas/public/functions/notification_outbox_enqueue.sql:22-66`) now gates only `answerReminder`: it requires a sender, takes `pg_advisory_xact_lock(hashtext('notification_outbox_enqueue.answerReminder'), sender)`, checks the latest `created_at` for that sender/key across all delivery states after `clock_timestamp()`, returns `{cooldown: true, available_at}` without inserting when younger than 30 minutes, and stores the post-lock timestamp as `created_at` plus `available_at` on acceptance. An existing idempotency key is resolved before the cooldown and returned with `deduplicated: true`. Added the partial index `idx_notification_outbox_answer_reminder` (`notification_outbox.sql:45-47`). `notificationOutbox.service.js` propagates `cooldown`/`availableAt`; `notification.service.js` returns a cooldown result and calls `triggerNotificationWorker()` only for a newly inserted job. Reused the existing RPC (no new table/RPC) as required; deliberately left the route limiter and the controller's `202` mapping for 40.2. · **Verification**: applied the function and index to the linked remote with `npx supabase@3.4.0 db query --remote --yes --file …`; `notification_outbox_enqueue.test.sql` passes all 13 sections on the remote (cooldown, idempotency precedence, sender isolation, recipient/question independence, all four delivery states, 30-minute boundary, sender requirement, partial index); an equivalent two-session remote run for one sender accepted exactly one job and returned `cooldown: true` on the second; `cd Backend && npx jest test/notificationOutbox.test.js test/notification.service.test.js --runInBand` 26/26 passed; `npm test` 35 suites / 394 tests passed; `npm run lint` 0 errors / 4 pre-existing warnings; `node scripts/generate_pgdelta_manifest.js --check` up to date. · **Residual**: until 40.2, a database cooldown rejection still reaches the client as the controller's `202` (`queued: false`) and the key-scoped in-memory limiter still applies; 40.2 owns the explicit `429`/details and limiter removal. `scripts/concurrency/test-notification-outbox-concurrency.sh` is wired into `scripts/run-sql-tests.sh` for full runs but could not be executed on this host (no `bash`/`psql`); its logic was exercised through the equivalent two-session remote run.
- **Sources**: `notification_outbox_enqueue.sql`, `notificationOutbox.service.js`, existing outbox SQL and backend tests.
- **Files**: `supabase/schemas/public/functions/notification_outbox_enqueue.sql`, `supabase/schemas/public/tables/notification_outbox.sql`, `supabase/test/notification_outbox_enqueue.test.sql`, `Backend/features/notifications/notificationOutbox.service.js`, `Backend/features/notifications/notification.service.js`, `Backend/test/notificationOutbox.test.js`, `Backend/test/notification.service.test.js`, `scripts/concurrency/test-notification-outbox-concurrency.sh` (new), `scripts/run-sql-tests.sh`, `docs/app/notifications/doc.md`.
- **Defect**: The 30-minute `answerReminder` cooldown is currently enforced by an in-memory limiter. Concurrent requests or multiple backend instances can bypass it, and the cooldown does not survive backend restarts.
- **Fix**:
  1. Extend the existing `notification_outbox_enqueue()` RPC to enforce the cooldown only when `p_notification_key = 'answerReminder'`. Do not introduce another RPC, table, column, or separate cooldown mechanism.
  2. Require a non-null `p_sender_id` for `answerReminder` and acquire a namespaced `pg_advisory_xact_lock()` using the sender ID, so concurrent requests from the same sender are serialized while different senders remain independent.
  3. Preserve idempotency before applying the cooldown: an existing `p_idempotency_key` must still return its original job with `deduplicated = true`, even when the sender is currently inside the cooldown.
  4. After acquiring the lock, use `clock_timestamp()` as the reference time. Check the latest `created_at` for that sender and `notification_key = 'answerReminder'`, without filtering by recipient, question, or delivery status. If the last reminder is less than 30 minutes old, return a cooldown result with `available_at` and do not insert a job.
  5. For an accepted reminder, explicitly store the same post-lock database timestamp in `created_at` and return the resulting `available_at` (30 minutes after that timestamp). Keep the existing `{ job, deduplicated }` behavior unchanged for other notification types and preserve NULL idempotency-key behavior.
  6. Extend `notificationOutbox.service.js` and `notification.service.js` to propagate the cooldown result. Trigger `triggerNotificationWorker()` only when a new job was inserted; never wake it for cooldown rejections or idempotency duplicates.
  7. Add a partial index on `(sender_id, created_at DESC)` restricted to `notification_key = 'answerReminder'` and non-null `sender_id`.
  8. Extend the existing SQL tests for idempotency, NULL keys, different senders, different recipients and questions, every delivery state (`pending`, `processing`, `sent`, `exhausted`), and the exact 30-minute boundary.
  9. Create a two-session concurrency test that issues simultaneous reminders for the same sender and verifies that only one is accepted. Wire the new script into the existing SQL-test runner so `scripts/test-all.sh` executes it when a database is configured, while preserving the runner's existing offline skip behavior.
  10. Update the notification architecture documentation to describe the database-enforced cooldown and its relationship with the outbox worker.
- **Acceptance**: Concurrent reminders from the same sender produce at most one new job within 30 minutes. Different senders remain independent. Repeated requests with the same idempotency key return the original job. All delivery states count toward the cooldown, backend restarts do not reset it, and existing outbox behavior remains unchanged for other notification types.

### **40.2 Return persistent cooldown metadata through the notification API (🟡 MEDIUM)**
- [x] **Status: ✅ FIXED (2026-12-10, on `dev`)** — Removed `reminderRateLimit` and its now-unused `createCompositeRateLimit` import from `notify.routes.js`, leaving the general `notifyRateLimit` unchanged. `sendNotificationController` (`Backend/features/notifications/notify.controller.js`) now turns the service cooldown result into an explicit `429`: `SEC-BLOCK-001`, `Retry-After` = `ceil((availableAt − now) / 1000)` (minimum 1), and `error.details: { availableAt, retryAfterSeconds }` built directly in the controller, so the metadata survives `ENABLE_ERROR_DETAILS=false`. A successful `answerReminder` keeps the `202` contract and adds `reminderAvailableAt` from the database result; other notification types are unchanged, and a deduplicated reminder remains a `202` rather than a cooldown rejection. · **Verification**: `cd Backend && npx jest test/notify.controller.test.js test/notify.routes.test.js test/notification.service.test.js test/notificationOutbox.test.js --runInBand` 40/40 passed; `npm test` 35 suites / 397 tests passed; `npm run lint` 0 errors / 4 pre-existing warnings (no new warning); `node scripts/generate_pgdelta_manifest.js --check` up to date (no SQL changed). · **Residual**: the Flutter client still applies its local per-question 30-minute cooldown until 40.4; 40.3 adds the authenticated GET synchronization endpoint.
- **Sources**: `notify.routes.js`, `notify.controller.js`, `notification.service.js`, existing API response and error-handling conventions.
- **Files**: `Backend/features/notifications/notify.routes.js`, `Backend/features/notifications/notify.controller.js`, `Backend/test/notify.routes.test.js`, `Backend/test/notify.controller.test.js`, `Backend/test/notification.service.test.js`, `docs/backend/api-architecture/doc.md`, `docs/features/game/doc.md`, `docs/app/notifications/doc.md`.
- **Defect**: The API currently relies on the in-memory `reminderRateLimit`, which is not persistent or shared between backend instances. The existing error handler also hides `AppError.details` when `ENABLE_ERROR_DETAILS` is disabled.
- **Fix**:
  1. Remove `reminderRateLimit` and its now-unused `createCompositeRateLimit` import from `notify.routes.js`. Keep the existing general `notifyRateLimit` unchanged.
  2. Handle the cooldown result returned by `dispatchNotification()` directly in `sendNotificationController`.
  3. Return HTTP `429` with code `SEC-BLOCK-001`, the `Retry-After` header, and `availableAt` plus `retryAfterSeconds` inside `error.details`. Build this response explicitly in the controller rather than relying on the global error handler, so the metadata remains available even when `ENABLE_ERROR_DETAILS` is disabled.
  4. Preserve the existing HTTP `202` response for successfully enqueued notifications. For `answerReminder`, add `reminderAvailableAt`, derived from the database result. Do not change the response contract for other notification types.
  5. Preserve the existing idempotency response behavior: a duplicate request returns the original job as deduplicated and is not treated as a cooldown rejection.
  6. Add regression tests for accepted reminders, cooldown rejections, idempotency duplicates, `Retry-After`, and metadata visibility with error details disabled.
  7. Update the API and Game documentation to describe the persistent cooldown and the response fields.
- **Acceptance**: Reminder requests rely exclusively on the database cooldown. The API returns the correct `202` or `429` response with database-derived timestamps, while the general notification rate limit and all other rate-limited routes remain unchanged.

### **40.3 Add an authenticated reminder cooldown synchronization endpoint (🟡 MEDIUM)**
- [x] **Status: ✅ FIXED (2026-12-10, on `dev`)** — Added `GET /notify/reminder-cooldown` behind `authenticated()` only (no signature, no limiter) in `notify.routes.js`; `getReminderCooldownController` (`notify.controller.js`) passes `req.user.profileId`, so a query/body `senderId` is ignored. `getReminderCooldown()` (`notification.service.js:143-163`) reads the latest `notification_outbox.created_at` for that sender and `answerReminder` with `order created_at desc` + `limit 1` + `maybeSingle` (no status filter, so every delivery state counts, backed by `idx_notification_outbox_answer_reminder`) and returns `{ availableAt }` = timestamp + 30 minutes, or `null` when missing/expired. No new RPC, table or mutation. Client plumbing: `ApiRoutes.notifyReminderCooldown`, `ApiService.getReminderCooldown()` (parses `availableAt` to `DateTime?`), `GameRepository.fetchReminderCooldown()`. · **Verification**: `cd Backend && npx jest test/notify.routes.test.js test/notify.controller.test.js test/notification.service.test.js test/signing-boundary.test.js --runInBand` 60/60 passed; `npm test` 35 suites / 411 tests passed; `npm run lint` 0 errors / 4 pre-existing warnings; `flutter analyze` no issues. · **Residual**: the game screen does not consume the endpoint yet (`GameState` keeps its local per-question 30-minute cooldown until 40.4); the read endpoint has authentication only, by design — no per-route limiter was added and the POST `notifyRateLimit` is not reused.
- **Sources**: Existing notification routes, authentication middleware, and `notification_outbox` schema.
- **Files**: `Backend/features/notifications/notify.routes.js`, `Backend/features/notifications/notify.controller.js`, `Backend/features/notifications/notification.service.js`, `Backend/test/notify.routes.test.js`, `Backend/test/notify.controller.test.js`, `Backend/test/notification.service.test.js`, `docs/backend/api-architecture/doc.md`, `Flutter/lib/core/network/api_routes.dart`, `Flutter/lib/core/network/api_service.dart`, `Flutter/lib/features/games/game_repository.dart`.
- **Defect**: A device cannot currently retrieve the cooldown established by another device or recover the authoritative expiration after an app restart.
- **Fix**:
  1. Add `GET /notify/reminder-cooldown`, protected by the existing authentication middleware.
  2. Scope the lookup exclusively to `req.user.profileId`. Never accept a sender ID from query parameters or the request body.
  3. Read the latest `answerReminder` `created_at` directly from `notification_outbox`, considering all delivery states and using the partial index introduced in 40.1.
  4. Calculate the 30-minute expiration and return `{ success: true, availableAt }`. Return `availableAt: null` when no active cooldown exists or the last cooldown has expired.
  5. Do not add a separate cooldown RPC or table. Avoid reusing the POST notification limiter for this read endpoint.
  6. Add route, controller, and service tests for authentication, user isolation, all delivery states, expired cooldowns, and `null` results.
  7. Add the GET route to `ApiRoutes` and expose it through `ApiService` and `GameRepository`.
- **Acceptance**: Any authenticated device can retrieve the current sender's authoritative cooldown without exposing or accepting another user's ID. The endpoint correctly returns an expiration or `null` and does not create or modify outbox jobs.

### **40.4 Replace the local reminder cooldown with API-driven persisted state (🟡 MEDIUM)**
- [x] **Status: ✅ FIXED (2026-12-11, on `dev`)** — `GameState` no longer has `_remindedQuestionId` or the fixed 30-minute `Timer`; the gate is the single `DateTime? _reminderAvailableAt` (`canRemindPartner` no longer depends on the question id). Startup reads the cached value through `StorageService` (`game_reminder_available_at:<userId>`, SharedPreferences, user-scoped) and drops/erases it when already expired; `init()` then syncs with `GameRepository.fetchReminderCooldown()` (40.3 GET). `remindPartner()` still sends via `ApiService.notifyPartner()` and applies `reminderAvailableAt` from the `202` or `error.details.availableAt` from the `429` (parsed from `AppError.details`), with the existing `ErrorHandler` localization preserved; a `null`/past timestamp clears both memory and storage. `clear()` resets the in-memory value. Updated `game_state_test.dart` (server timestamps, `429` metadata, expired cleanup, per-user persistence/restart, account isolation, question change during an in-flight send) and stubbed `fetchReminderCooldown` in the other `GameState` test repositories so no test reaches the network. Docs: `docs/features/game/doc.md` and `docs/app/notifications/doc.md`. · **Verification**: `flutter analyze` no issues; `flutter test` 668/668 passed (targeted reminder/state/screen/logout files 45/45). · **Residual**: the bell still only rebuilds when something calls `notifyListeners()`, so an expiration that lands while the screen sits idle re-enables on the next rebuild — the countdown/foreground lifecycle is 40.5; no device run.
- **Sources**: Existing `GameState`, `GameRepository`, `ApiService`, and `StorageService`.
- **Files**: `Flutter/lib/features/games/game_state.dart`, `Flutter/lib/features/games/game_repository.dart`, `Flutter/lib/core/network/api_service.dart`, `Flutter/lib/core/network/api_routes.dart`, `Flutter/lib/core/local_storage/storage_service.dart`, `Flutter/test/game_state_test.dart`, relevant StorageService tests.
- **Defect**: `_remindedQuestionId` and the fixed 30-minute client-side cooldown duplicate backend logic, are tied to individual questions, and can become inconsistent across devices.
- **Fix**:
  1. Remove `_remindedQuestionId` and the fixed 30-minute cooldown timer from `GameState`.
  2. Use a single `DateTime? _reminderAvailableAt` as the authoritative client-side representation of the cooldown.
  3. Read the cached value at startup, then synchronize it through the GET endpoint from 40.3. Also update it from successful `202` responses (`reminderAvailableAt`) and cooldown `429` responses (`error.details.availableAt`).
  4. Preserve the existing localized error handling for failed requests while extracting the cooldown metadata from the parsed `AppError.details`. Updating the cooldown must not depend on the active question still having the same ID when the request completes.
  5. Persist the timestamp through the existing `StorageService` using a key scoped to the authenticated user ID, not the partnership ID. Use the existing SharedPreferences storage; no new storage abstraction or secure-storage secret is needed.
  6. Clear the stored value when the server returns `null` or an expired cooldown. Keep different user accounts isolated.
  7. Update `GameRepository` to expose the synchronization endpoint and keep reminder sending through the existing `ApiService.notifyPartner()` call.
  8. Update the existing reminder tests to cover server-provided timestamps, persistence, account isolation, question changes during an in-flight request, and cooldown metadata returned with HTTP `429`.
- **Acceptance**: The cooldown is global per sender, independent of question and recipient. It survives app restarts, stays isolated between accounts, and is always corrected by the server response rather than calculated as a new fixed 30-minute duration on the client.

### **40.5 Implement the global reminder countdown and lifecycle synchronization in Flutter (🟡 MEDIUM)**
- [x] **Status: ✅ FIXED (2026-12-11, on `dev`)** — `GameState` now exposes `reminderRemaining`, recomputed from the absolute `_reminderAvailableAt` on every read, and a 1-second UI-only `Timer.periodic` that calls `notifyListeners()` while active and clears memory + storage on expiry; the timer is cancelled on expiry, `clear()` and `dispose()`. The disabled bell in `game_screen.dart` shows a localized `mm:ss` badge with the new `game_reminderAvailableIn` tooltip (EN/IT) and re-enables automatically when the countdown reaches zero; the blue dot remains for the ready state. Foreground/init sync reuses the existing flow: `init()` and `refreshFromRealtime()` already call `_fetchAllInBackground()`, which syncs `GET /notify/reminder-cooldown` — no new `WidgetsBindingObserver` and no GET from UI rebuilds. · **Verification**: `flutter analyze` no issues; `flutter test` 671/671 passed (new state tests for automatic expiry and another-device cooldown via `refreshFromRealtime`, plus a new `game_screen_reminder_test.dart` widget test for the badge/disabled→enabled transition). · **Residual**: the countdown badge is `mm:ss` and updates once per second; app-resume synchronization is exercised through `refreshFromRealtime` (the existing realtime resume path) rather than a simulated lifecycle event, and no device run was performed.
- **Sources**: Existing `GameState`, `GameScreen`, `RealtimeSyncConnection`, and `RealtimeSyncService`.
- **Files**: `Flutter/lib/features/games/game_state.dart`, `Flutter/lib/features/games/screens/game_screen.dart`, `Flutter/lib/core/realtime/realtime_connection.dart` only if required by the existing refresh flow, `Flutter/test/game_state_test.dart`, relevant GameScreen tests, localization ARB files, `docs/features/game/doc.md`.
- **Defect**: The reminder button does not currently reflect a persistent global cooldown, and its state can become stale after app suspension, restart, or activity on another device.
- **Fix**:
  1. Disable the reminder button whenever `_reminderAvailableAt` is in the future, regardless of the active question ID.
  2. Display the remaining cooldown time using localized UI text. Update the countdown while active and automatically re-enable the button when the expiration is reached.
  3. Recalculate the remaining duration from the absolute server-provided expiration at startup and after synchronization; do not rely on a timer that assumes the app remained active for the whole 30-minute period.
  4. Synchronize the cooldown when `GameState` initializes and when the existing Realtime refresh flow runs after the app returns to the foreground. Reuse `RealtimeSyncConnection` and `RealtimeSyncService`; do not add another `WidgetsBindingObserver` to `GameState`.
  5. Keep the countdown timer limited to UI updates. The server remains authoritative, and a fresh GET synchronization must correct local state after foregrounding or when another device sends a reminder.
  6. Cancel countdown timers on expiration, state clearing, and disposal. Do not issue unnecessary GET requests from every UI rebuild.
  7. Add tests for countdown updates, automatic expiration, app resume synchronization, and a cooldown created on another device.
- **Acceptance**: The countdown updates and expires automatically, the button is disabled across all questions while the cooldown is active, and startup/foreground synchronization restores the correct state without adding another lifecycle observer or duplicating the existing realtime system.

# Phase 41 - Implement a soft delele mechanism for media

### 41.1 Add a nullable soft-delete timestamp to `drive_items` (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-11, on `dev`)** — Added `deleted_at timestamp with time zone` (nullable, no default) to `supabase/schemas/public/tables/drive_items.sql`, between `updated_at` and `partnership_id`. No new trigger: the existing `set_public_drive_items_updated_at` still owns `updated_at`. Extended `supabase/test/updated_at_triggers.test.sql`: section A now pins the column type/nullability/no-default and an enabled `set_public_drive_items_updated_at`; new section F proves existing and newly inserted rows keep `deleted_at = NULL` and that setting it through `service_role` advances `updated_at`. Updated `docs/supabase/schema/doc.md` and `docs/features/shared-drive/doc.md`. · **Verification**: remote defect confirmed before the change (`information_schema` had no `deleted_at`); applied `ALTER TABLE public.drive_items ADD COLUMN deleted_at timestamp with time zone` to the linked project with `npx supabase@3.4.0 db query --remote --yes --file …`; `updated_at_triggers.test.sql` passed on the remote (sections pre-flight, A, A2, B–F); live `information_schema` reports `timestamp with time zone` / `YES` / no default and `pg_trigger` reports `set_public_drive_items_updated_at` enabled (`O`); `node scripts/generate_pgdelta_manifest.js --check` up to date. · **Residual**: this item only persists the timestamp — existing delete routes still hard-delete, and `v_drive_dashboard`/`drive_change_probe` still return soft-deleted rows until 41.2/41.3; no Flutter or backend behavior changed, and no local `psql` run was possible (remote only).
- **Sources**:
  - `supabase/schemas/public/tables/drive_items.sql`
  - `docs/supabase/schema/doc.md` — `drive_items` schema.
  - `docs/features/shared-drive/doc.md` — Database Layer.
- **Files**:
  - `supabase/schemas/public/tables/drive_items.sql`
  - `supabase/test/updated_at_triggers.test.sql`
  - `docs/supabase/schema/doc.md`
  - `docs/features/shared-drive/doc.md`
- **Defect**:
  - `public.drive_items` currently has no `deleted_at` column.
  - The database cannot persist a deletion timestamp while retaining the original row.
  - The table already has an existing `BEFORE UPDATE` trigger (`set_public_drive_items_updated_at`) that automatically updates `updated_at` through `util_set_updated_at()`.
- **Fix**:
  1. Add a nullable `deleted_at TIMESTAMPTZ` column to `public.drive_items`, following the existing schema formatting conventions.
  2. Do not assign a non-NULL default. Existing rows and newly inserted rows must have `deleted_at = NULL` unless explicitly updated.
  3. Preserve the existing `set_public_drive_items_updated_at` trigger without introducing another trigger or manually managing `updated_at`.
  4. Extend `supabase/test/updated_at_triggers.test.sql` to verify:
     - `deleted_at` exists with type `timestamp with time zone`.
     - The column is nullable and has no default value.
     - Existing and newly inserted records have `deleted_at = NULL` when no value is supplied.
     - Updating `deleted_at` automatically advances `updated_at` through the existing trigger.
     - The existing trigger remains enabled.
  5. Update the Supabase schema documentation and Shared Drive documentation to include the new nullable column and its purpose.
  6. Apply the schema change to the linked Supabase database and verify that the remote schema matches the repository definition.
  7. Do not modify existing deletion routes, RLS policies, views or client-side filtering in this item; those changes belong to separate phases.
- **Acceptance**:
  - `public.drive_items.deleted_at` exists as a nullable `TIMESTAMPTZ` column without a non-NULL default.
  - Existing records remain unchanged and have `deleted_at = NULL`.
  - New records default to `deleted_at = NULL`.
  - Updating `deleted_at` automatically updates `updated_at` through `set_public_drive_items_updated_at`.
  - No additional timestamp trigger or duplicated timestamp-management logic is introduced.
  - `supabase/test/updated_at_triggers.test.sql` passes, with all test fixtures rolled back.
  - The linked Supabase database and repository schema are consistent.
  - Both affected documentation files accurately describe the new column.

  ### 41.2 Create separate active and deleted Drive views (🟡 MEDIUM)
- [ ] **Status: OPEN — `v_drive_dashboard` does not distinguish active and soft-deleted Drive items.**
- **Sources**:
  - `supabase/schemas/public/views/v_drive_dashboard.sql`
  - `supabase/schemas/public/tables/drive_items.sql` (41.1)
- **Files**:
  - `supabase/schemas/public/views/v_drive_active_items.sql`
  - `supabase/schemas/public/views/v_drive_deleted_items.sql`
  - `supabase/test/rls_accepted_partnership_only.test.sql`
  - `supabase/test/rls_anon_blocked.test.sql`
  - `docs/supabase/schema/doc.md`
  - `docs/supabase/database-logic/doc.md`
- **Defect**: The existing `v_drive_dashboard` returns all partnership items without distinguishing active and soft-deleted records. The application needs separate, purpose-specific views so normal Drive queries never retrieve tombstones and synchronization can retrieve only deleted item IDs and the metadata needed for cache invalidation.
- **Fix**:
  1. Create `v_drive_active_items` by reusing the existing `v_drive_dashboard` query and preserving its current output structure, including `is_favorite`, aggregated `reactions` and `metadata`. Add `d.deleted_at IS NULL` to its filters.
  2. Create `v_drive_deleted_items` with `d.deleted_at IS NOT NULL`. Keep this view lightweight: expose only the columns required for tombstone synchronization and media-cache invalidation:
     - `id`
     - `partnership_id`
     - `name`
     - `metadata` (to obtain the thumbnail key)
     - `updated_at` (for incremental checkpoint filtering and deterministic ordering)
     - `deleted_at` (the deletion timestamp).
     Do not include favorite calculations, reaction aggregation or other gallery-only fields.
  3. Set `security_invoker = true` on both views and preserve the existing partnership membership condition (`public.partnership_is_member(d.partnership_id)`). The underlying `drive_items` RLS policies must continue enforcing partnership isolation.
  4. Revoke unnecessary access from `PUBLIC` and `anon`. Grant `SELECT` to `authenticated` only, following the existing authenticated-client and RLS access model. Do not introduce additional client write permissions.
  5. Extend the existing SQL RLS tests to verify:
     - `v_drive_active_items` returns only rows with `deleted_at IS NULL`.
     - `v_drive_deleted_items` returns only rows with `deleted_at IS NOT NULL`.
     - The active view preserves its existing columns, favorite status and reaction aggregation.
     - The deleted view exposes the required tombstone and media-key fields without unnecessary aggregations.
     - Both views enforce accepted-partnership isolation.
     - Both views use `security_invoker = true`.
     - Anonymous users cannot access either view.
  6. Update Supabase schema and database-logic documentation to describe both views, their distinct purposes, exposed columns and access restrictions.
  7. Keep `v_drive_dashboard` temporarily, unchanged, so existing Flutter consumers continue working until Phase 41.3 migrates them. Remove the legacy view in 41.3, after all active consumers have moved to the replacement views.
  8. Do not modify `drive_change_probe()` or `favorites_change_probe()` in this item. Their soft-delete semantics are handled separately in Phase 41.7.

- **Acceptance**:
  - `v_drive_active_items` returns exclusively active Drive items and preserves the existing gallery output structure, including favorites and reactions.
  - `v_drive_deleted_items` returns exclusively soft-deleted items and exposes only the fields required for incremental tombstone reconciliation and media-cache invalidation.
  - Both views use `security_invoker = true` and enforce the existing partnership RLS restrictions.
  - Only authenticated clients receive the required read access; anonymous access is denied.
  - No client write permissions, additional RPCs or unnecessary view aggregations are introduced.
  - `v_drive_dashboard` remains available temporarily until Phase 41.3.
  - Relevant SQL RLS tests pass and documentation accurately describes both views.
  - `drive_change_probe()` and `favorites_change_probe()` remain unchanged in this phase.

  ### 41.3 Migrate Drive consumers and remove `v_drive_dashboard` (🟡 MEDIUM)
- [ ] **Status: OPEN — Flutter, tests, documentation and schema metadata still reference the legacy Drive view.**
- **Sources**:
  - `Flutter/lib/features/drive/drive_repository.dart`
  - `supabase/schemas/public/views/v_drive_dashboard.sql`
  - `.pgdelta-export.json`
- **Files**:
  - `Flutter/lib/features/drive/drive_repository.dart`
  - `Flutter/lib/features/drive/drive_models.dart`
  - `Flutter/test/drive_incremental_cursor_test.dart`
  - `supabase/test/drive_reaction_touch.test.sql`
  - `supabase/test/rls_accepted_partnership_only.test.sql`
  - `supabase/test/rls_anon_blocked.test.sql`
  - `supabase/schemas/public/views/v_drive_dashboard.sql` (remove)
  - `supabase/schemas/.pgdelta-export.json`
  - `docs/features/shared-drive/doc.md`
  - `docs/supabase/rls/doc.md`
  - `docs/app/realtime/doc.md`
  - `docs/app/architecture/doc.md`
  - `docs/backend/api-architecture/doc.md`
- **Defect**: Existing application consumers and project metadata still depend on `v_drive_dashboard`, preventing the new views from becoming the canonical Drive data interface.
- **Fix**:
  1. Migrate all active Drive gallery, incremental synchronization, favorites and fallback probe queries in Flutter to `v_drive_active_items`.
  2. Update model comments and repository tests to reference the new active view.
  3. Update SQL tests and documentation to use the replacement views.
  4. Remove `v_drive_dashboard.sql`.
  5. Remove the old view from `loadOrder` and `files` in `.pgdelta-export.json`, adding both replacement views in the correct order.
  6. Remove obsolete references from current documentation, tests and application code. Preserve historical references in `docs/fixing-phase-log.md`.
  7. Regenerate and validate the pgdelta manifest.
  8. Apply the final schema changes to the linked Supabase database and verify both replacement views.
- **Acceptance**:
  - All existing active Drive functionality uses `v_drive_active_items`.
  - No active application, test, documentation or schema metadata references to `v_drive_dashboard` remain.
  - Both replacement views are present in the pgdelta manifest.
  - The remote database no longer contains the legacy view.
  - Flutter tests, SQL tests and manifest validation pass.
  - Current documentation accurately describes the new database architecture.

  ### 41.4 Replace physical Drive deletion with backend soft deletion (🟡 MEDIUM)
- [ ] **Status: OPEN — `deleteMediaController` permanently deletes Drive database rows and their R2 objects instead of marking them as deleted.**
- **Sources**:
  - `Backend/features/media/media.controller.js` — `deleteMediaController()`.
  - `Backend/features/media/media.routes.js` — existing DELETE endpoint middleware chain.
  - `docs/audits/media-delete-audit.md`.
- **Files**:
  - `Backend/features/media/media.controller.js`
  - `Backend/test/media.routes.test.js`
  - `docs/features/shared-drive/doc.md`
  - `docs/backend/api-architecture/doc.md`
- **Defect**:
  - `deleteMediaController()` currently executes a physical `DELETE` on `drive_items`, triggering cascades on related records.
  - It subsequently calls `purgeR2Object()`, permanently deleting the original media file and its thumbnail.
  - This behavior is incompatible with the new soft-delete model introduced by `deleted_at` (41.1), which must preserve deleted records and their media until permanent cleanup.
- **Fix**:
  1. Include `deleted_at` in the initial `drive_items` lookup.
  2. Preserve the existing idempotent behavior: a missing or already soft-deleted item must return HTTP 200 without repeating deletion operations.
  3. Preserve the existing partnership membership validation (`isPartnershipMember`) and `AUTH-FAIL-004` error handling.
  4. Replace the database `DELETE` with an `UPDATE` setting `deleted_at` to a non-NULL timestamp. Reassert both the item ID and partnership ID in the update predicate, and avoid overwriting an existing deletion timestamp.
  5. Preserve the existing `DB-WRITE-001` error handling for failed database updates.
  6. Remove the immediate `purgeR2Object()` call from the soft-delete operation. Preserve the original R2 object and thumbnail for the deleted-items lifecycle and subsequent permanent cleanup.
  7. Keep the existing endpoint, request payload, response contract and middleware chain unchanged: authentication, capability, rate limiting, HMAC signature and request validation.
  8. Extend `Backend/test/media.routes.test.js` to verify successful soft deletion, idempotency, partnership isolation, database errors and the absence of R2 deletion.
  9. Update the Shared Drive and backend API documentation to describe the new behavior.
- **Acceptance**:
  - `POST /api/v1/media/delete` continues using the same endpoint and security middleware.
  - Authorized requests update `deleted_at` instead of physically deleting the database row.
  - The partnership ID is reasserted in the UPDATE predicate.
  - Missing and already deleted records return HTTP 200 without additional mutations.
  - Unauthorized requests return `AUTH-FAIL-004` without modifying database records or R2 objects.
  - The original R2 object and thumbnail remain available after soft deletion.
  - Existing favorites and reactions are not removed through foreign-key cascades.
  - Database failures preserve the existing structured error response.
  - Backend regression tests pass and affected documentation reflects the new lifecycle.

  ### 41.5 Add paginated incremental tombstone reads to DriveRepository (🟡 MEDIUM)
- [ ] **Status: OPEN — `DriveRepository` has no dedicated incremental query for soft-deleted Drive items, so tombstones cannot be retrieved separately from active gallery records.**
- **Sources**:
  - `Flutter/lib/features/drive/drive_repository.dart` — `fetchDriveItems()`, `fetchDriveItemsIncremental()`, `fetchFavoriteDriveItems()`.
  - `Flutter/lib/features/drive/drive_models.dart` — existing `DriveItem` model.
  - `Flutter/lib/core/local_storage/cache_service.dart` — `CacheService.kDriveItems`.
  - `supabase/schemas/public/views/v_drive_active_items.sql` and `v_drive_deleted_items.sql` — views introduced in 41.2.
- **Files**:
  - `Flutter/lib/features/drive/drive_repository.dart`
  - `Flutter/lib/features/drive/drive_models.dart` — add a lightweight typed tombstone model if needed.
  - `Flutter/test/drive_incremental_cursor_test.dart`
  - `docs/features/shared-drive/doc.md`
  - `docs/app/storage-and-caching/doc.md`
- **Defect**:
  - The current repository has no dedicated query for deleted Drive records.
  - Once normal Drive queries use `v_drive_active_items`, soft-deleted records are no longer returned by the active incremental query and cannot notify the synchronization layer.
  - The existing `CacheService.kDriveItems` checkpoint and 30-item pagination already provide the required synchronization infrastructure; separate checkpoint storage or pagination abstractions would duplicate existing code.
- **Fix**:
  1. Keep regular gallery, full-refresh and favorites queries restricted to `v_drive_active_items`, as migrated in 41.3. Do not expose tombstones through those methods.
  2. Add `fetchDeletedDriveItemsIncremental({limit = drivePageSize, offset = 0})` to `DriveRepository`. Query exclusively `v_drive_deleted_items` and explicitly select only the fields required for reconciliation and cache invalidation: `id`, `name`, `metadata`, `updated_at` and `deleted_at`.
  3. Return tombstones separately from `DriveItem` results. Reuse `drive_models.dart` for a small typed `DriveItemTombstone` model if needed, containing the item ID, original storage key (`name`), thumbnail key derived from `metadata`, and timestamps. Do not construct a regular `DriveItem` from the reduced tombstone projection or include tombstones in gallery and favorites lists.
  4. Reuse `CacheService.kDriveItems` as the sole incremental cursor. Read the existing checkpoint using the same logic as `fetchDriveItemsIncremental()` and apply the inclusive `gte('updated_at', checkpoint)` filter when it contains a valid timestamp. Preserve the existing `null` and `CacheService.kCheckpointEmpty` handling: do not apply a timestamp filter when the checkpoint is absent or represents an empty initial state.
  5. Reuse `DriveRepository.drivePageSize` (30 by default), the supplied offset and bounded `.range(offset, offset + limit - 1)` pagination. Use deterministic ordering by `updated_at` ascending and then `id` ascending, ensuring records sharing the same timestamp are traversed consistently.
  6. Keep this repository method read-only: it must not advance, clear or otherwise modify the checkpoint. Checkpoint advancement remains owned by the existing Drive synchronization layer and is handled in 41.6, which must account for both active changes and tombstones before saving it.
  7. Do not introduce a second checkpoint key, tombstone-specific cursor, pagination helper or cache mechanism. The existing active and deleted incremental reads must share the same checkpoint and page-size configuration.
  8. Extend `Flutter/test/drive_incremental_cursor_test.dart` to verify:
     - The tombstone method queries exclusively `v_drive_deleted_items`.
     - Only the required tombstone and media-key fields are selected.
     - A valid checkpoint applies the inclusive `gte('updated_at', checkpoint)` filter.
     - `null` and `CacheService.kCheckpointEmpty` preserve the existing no-filter behavior.
     - The default page size is 30 and custom limits and offsets are respected.
     - Ordering uses `updated_at` followed by `id`.
     - The returned tombstone model preserves the original storage key and thumbnail key needed for media-cache invalidation.
     - Active gallery and favorites queries continue using only `v_drive_active_items` and never return tombstones.
     - The repository method does not modify the shared checkpoint.
  9. Update the Shared Drive and caching documentation to describe the two repository read paths, the lightweight tombstone result and the single shared incremental checkpoint.
- **Acceptance**:
  - Active gallery, full-refresh and favorites queries read exclusively from `v_drive_active_items`.
  - The dedicated tombstone method reads exclusively from `v_drive_deleted_items`.
  - Tombstone results contain the ID, update/deletion timestamps and storage keys required for local reconciliation and original/thumbnail cache invalidation.
  - Tombstones are returned separately and are never parsed as regular gallery or favorite `DriveItem` objects.
  - Both active and deleted incremental read paths reuse `CacheService.kDriveItems` and the inclusive `updated_at` checkpoint semantics.
  - Missing and empty checkpoints preserve the existing no-filter behavior.
  - Tombstone pagination defaults to 30 records, respects custom limits and offsets, and uses deterministic ordering by `updated_at` and `id`.
  - The repository does not advance the checkpoint; synchronization remains responsible for advancing it only after both active and tombstone reads complete successfully.
  - No additional checkpoint key, pagination abstraction, synchronization service or duplicated cache mechanism is introduced.
  - Relevant Flutter tests pass and documentation reflects the repository behavior.

### 41.6 Align Drive and favorites probes with soft-deletion semantics (🟡 MEDIUM)
- [ ] **Status: OPEN — The Drive and favorites change probes still count soft-deleted records, producing totals that do not match the active items exposed by the application.**
- **Sources**:
  - `supabase/schemas/public/functions/drive_change_probe.sql` — `drive_change_probe()`.
  - `supabase/schemas/public/functions/favorites_change_probe.sql` — `favorites_change_probe()`.
  - `Flutter/lib/features/drive/drive_repository.dart` — both RPC consumers.
  - `Flutter/lib/features/drive/drive_favorites_coordinator.dart` — favorites revalidation using `max_updated_at` and `item_count`.
- **Files**:
  - `supabase/schemas/public/functions/drive_change_probe.sql`
  - `supabase/schemas/public/functions/favorites_change_probe.sql`
  - `supabase/test/drive_change_probes.test.sql`
  - `docs/supabase/schema/doc.md`
  - `docs/supabase/database-logic/doc.md`
  - `docs/features/shared-drive/doc.md`
  - `docs/app/storage-and-caching/doc.md`
- **Defect**:
  - `drive_change_probe()` currently calculates both `max_updated_at` and `item_count` over all partnership items. After soft deletion, the count no longer represents the active gallery, while excluding tombstones from the timestamp would make offline deletions invisible to the incremental checkpoint.
  - `favorites_change_probe()` currently counts favorites whose items belong to the caller's partnership without checking whether those items are still active. Its count can therefore exceed the number of favorites returned by the active-items view.
- **Fix**:
  1. Update `drive_change_probe()` so `max_updated_at` considers every item belonging to the caller's accepted partnership, including tombstones.
  2. Calculate `item_count` using only rows where `deleted_at IS NULL`. Prefer a filtered aggregate so both values are obtained in the same query without introducing another round trip.
  3. Update `favorites_change_probe()` so `item_count` includes only the caller's favorites whose associated `drive_items` row has `deleted_at IS NULL`.
  4. Preserve the existing `max(created_at)` behavior and the caller-specific and partnership-membership restrictions in `favorites_change_probe()`.
  5. Preserve both functions' return signatures, `STABLE SECURITY INVOKER` behavior, `search_path`, and existing execution grants. Do not introduce new RPCs or additional client requests.
  6. Add `supabase/test/drive_change_probes.test.sql` with transactional fixtures covering:
     - Drive timestamp detection when the newest update belongs to a tombstone.
     - Drive `item_count` excluding tombstones while including all active partnership items.
     - Favorites `item_count` excluding favorites associated with tombstones.
     - Preservation of caller and partnership isolation.
     - Correct zero counts when no active Drive items or favorites remain.
  7. Update the Supabase schema, database logic, Shared Drive and caching documentation to describe the distinct timestamp and count semantics.
  8. Apply the updated function definitions to the linked Supabase database and verify that their signatures, security settings and grants remain unchanged.
- **Acceptance**:
  - `drive_change_probe().max_updated_at` includes updates to both active items and tombstones.
  - `drive_change_probe().item_count` counts only active Drive items in the caller's accepted partnership.
  - `favorites_change_probe().item_count` counts only the caller's favorites associated with active Drive items.
  - `favorites_change_probe().max_updated_at` retains its existing `created_at` semantics.
  - Both probes preserve caller isolation, partnership restrictions and existing RPC security.
  - Both functions continue returning exactly one row with the existing column names and types.
  - The new transactional SQL tests pass and roll back their fixtures.
  - The linked database definitions and documentation match the repository.

  ### 41.7 Reconcile Drive tombstones through incremental synchronization (🟡 MEDIUM)
- [ ] **Status: OPEN — Drive synchronization does not yet retrieve soft-deleted item IDs or reconcile them across local Drive, favorites and media caches.**
- **Dependencies**:
  - 41.2 — `v_drive_active_items` and `v_drive_deleted_items`.
  - 41.3 — Migration of active Drive consumers.
  - 41.5 — Paginated incremental tombstone repository query.
  - 41.6 — Drive and favorites probe semantics, including tombstones in `max_updated_at`.
- **Sources**:
  - `Flutter/lib/features/drive/drive_sync_coordinator.dart`
  - `Flutter/lib/features/drive/drive_favorites_coordinator.dart`
  - `Flutter/lib/features/drive/drive_state.dart`
  - `Flutter/lib/features/drive/drive_repository.dart`
  - `Flutter/lib/core/local_storage/cache_service.dart`
  - `Flutter/lib/core/media/media_cache_service.dart`
- **Files**:
  - `Flutter/lib/features/drive/drive_state.dart`
  - `Flutter/lib/features/drive/drive_sync_coordinator.dart`
  - `Flutter/lib/features/drive/drive_favorites_coordinator.dart`
  - `Flutter/test/drive_sync_test.dart`
  - `Flutter/test/drive_sync_coordinator_test.dart`
  - `Flutter/test/drive_favorites_coordinator_test.dart`
  - `Flutter/test/drive_incremental_cursor_test.dart`
  - `docs/features/shared-drive/doc.md`
  - `docs/app/storage-and-caching/doc.md`
- **Defect**:
  - The active incremental query cannot retrieve items excluded by `v_drive_active_items` after soft deletion.
  - The local Drive and favorites caches can therefore retain deleted records.
  - The current full-refresh cleanup scans every active page through `_fetchAllDriveItemIds()` to infer deletions.
  - Tombstone IDs received while synchronization is already running must not be discarded.
  - The existing Drive checkpoint must account for both active changes and tombstones.
- **Fix**:
  1. Add one shared tombstone reconciliation path through `DriveState`, reusing the existing `DriveSyncCoordinator` and `DriveFavoritesCoordinator`. Accept tombstone records from `fetchDeletedDriveItemsIncremental()` and deduplicate them by item ID.
  2. Remove matching IDs from the loaded Drive and favorites lists. Load the existing persisted favorites cache through its current loading method when necessary, even if the favorites screen has not been opened during the session.
  3. Preserve the existing favorites database rows during soft deletion. Remove favorites only from local active lists and caches; do not physically delete their database relationships during the 90-day recovery period.
  4. Before removing locally loaded items, retain their `DriveItem` data where available. Invalidate the original (`content`) and thumbnail (`contentThumb`) through the existing `MediaCacheService`. Use tombstone `name` and `metadata` as the fallback source when the item is not loaded locally.
  5. Ensure a selected detail item no longer resolves after its ID is tombstoned. Reuse the existing ID-derived selection rather than introducing another selection state.
  6. Adjust Drive and favorites pagination offsets by the number of records actually removed from each loaded list. Prevent negative offsets and ensure duplicate or unknown tombstone IDs do not decrement offsets again. Preserve existing `hasMore` behavior unless current server-count information requires recalculation.
  7. Wire `DriveSyncCoordinator.sync()` to retrieve active incremental changes and deleted incremental tombstones through the existing repository methods. Reuse the same 30-item page size and `CacheService.kDriveItems` checkpoint. Read both result sets through all pages until a short page is returned; do not introduce a fixed page cap that can leave large change sets permanently incomplete.
  8. Apply active changes and tombstone removals separately. Never merge tombstones into regular `DriveItem` gallery or favorites results.
  9. Advance the shared Drive checkpoint only after both active and tombstone pagination, reconciliation and local cache persistence complete successfully. If either query or any page fails, preserve the previous checkpoint and allow the next synchronization to retry.
  10. Reuse the `drive_change_probe().max_updated_at` watermark established in 41.6. Do not introduce a tombstone-specific checkpoint, additional timestamp store or duplicate pagination mechanism.
  11. When the checkpoint is absent or `CacheService.kCheckpointEmpty`, do not issue an unfiltered tombstone query that downloads the entire retained deletion history. Let the existing initial active-Drive load establish the checkpoint; extended-offline cache recovery is handled separately in 41.10.
  12. Remove the server item-count decrease heuristic as a reason to infer individual deletions or trigger a full refresh. Keep `item_count` for active Drive totals and pagination state; use tombstone IDs to identify soft deletions.
  13. Remove `_evictDeletedMedia()` and `_fetchAllDriveItemIds()` after ID-based reconciliation is fully wired. Normal refreshes may continue reloading the first active page, but must not scan all remaining pages to infer deletions.
  14. Do not silently discard tombstones received while synchronization is running. Keep pending IDs in memory through the existing coordinator lifecycle and drain them after the active synchronization completes. Deduplicate pending IDs and do not persist a separate tombstone queue.
  15. Add tests for multi-ID and duplicate tombstone reconciliation, Drive/favorites cache persistence, unloaded favorites cache handling, original/thumbnail invalidation, selected-item disappearance, pagination offsets, shared checkpoint behavior, failed/incomplete reads, empty initial checkpoints and tombstones arriving during an in-flight synchronization.
  16. Update Shared Drive and caching documentation to describe incremental tombstone reconciliation and the shared checkpoint.
- **Acceptance**:
  - Tombstone IDs remove matching items from Drive, favorites and their persisted local caches.
  - Favorite database relationships remain intact during the recovery period.
  - Original media and thumbnails are invalidated through the existing `MediaCacheService`.
  - Selected detail items disappear when their IDs are tombstoned.
  - Duplicate and unknown IDs are idempotent and do not corrupt pagination.
  - Active and deleted incremental reads use the same checkpoint and 30-item pagination.
  - The checkpoint advances only after both reads, reconciliation and persistence succeed.
  - Failed or incomplete reads preserve the previous checkpoint and can be retried.
  - No unfiltered tombstone-history query occurs for an absent or empty initial checkpoint.
  - Tombstones received during an in-flight synchronization are eventually applied.
  - Server item-count changes are not used to infer individual deletions or trigger unnecessary full scans.
  - `_fetchAllDriveItemIds()` and `_evictDeletedMedia()` are removed.
  - No additional checkpoint, persistent tombstone cache, pagination

  ### 41.8 Handle Drive tombstones through realtime batching (🟡 MEDIUM)
- [ ] **Status: OPEN — The existing Drive realtime handler performs a full refresh for every relevant event burst, including bursts containing only soft-delete events.**
- **Dependencies**:
  - 41.7 — Incremental tombstone reconciliation through `DriveState`.
- **Sources**:
  - `Flutter/lib/core/realtime/realtime_sync_service.dart` — `_driveHandler`.
  - `Flutter/lib/core/realtime/refetch_realtime_handler.dart` — existing trailing-edge debounce.
  - `Flutter/lib/core/realtime/realtime_sync_session.dart` — event relevance and identity lifecycle.
  - `Flutter/lib/features/drive/drive_state.dart` — tombstone reconciliation entry point.
- **Files**:
  - `Flutter/lib/core/realtime/realtime_sync_service.dart`
  - `Flutter/lib/core/realtime/refetch_realtime_handler.dart`
  - `Flutter/test/realtime_sync_service_test.dart`
  - `Flutter/test/drive_sync_test.dart`
  - `docs/app/realtime/doc.md`
  - `docs/features/shared-drive/doc.md`
- **Defect**:
  - `RefetchRealtimeHandler` currently schedules its refetch for every relevant event, regardless of whether the event is a soft-delete update.
  - A tombstone-only event burst therefore causes an unnecessary full Drive refresh.
  - Permanent retention DELETE events must also remove their IDs from local Drive and favorites caches.
  - Buffered tombstones must not survive identity changes or be applied to a different partnership.
- **Fix**:
  1. Reuse the existing 150 ms trailing-edge debounce. Extend its behavior for Drive events without introducing a second timer or duplicating the debounce implementation.
  2. Collect and deduplicate relevant `drive_items` UPDATE events whose new record has a non-NULL `deleted_at`. Buffer their item IDs and available media-key metadata as tombstones.
  3. Collect relevant `drive_items` DELETE events as permanent-removal IDs. Use old-record metadata when available; otherwise let the existing Drive state provide locally known media keys.
  4. Treat active `drive_items` INSERT/UPDATE events and `drive_item_reactions` events as normal changes that require the existing full Drive refresh.
  5. At debounce flush, apply the buffered soft-delete and permanent-removal IDs through the shared reconciliation path introduced in 41.7.
  6. A tombstone-only or permanent-delete-only burst must not invoke `DriveState.refreshFromRealtime()`. If the burst also contains active Drive changes or reaction events, apply the tombstone batch and perform exactly one normal refresh for the remaining changes.
  7. Clear buffered events after successful processing. Preserve pending IDs when the reconciliation cannot run because a Drive synchronization is already active; let the existing state/coordinator lifecycle drain them rather than discarding them.
  8. Clear all buffered IDs and pending event classifications when the handler is cleared, the service is disposed, processing is suppressed, or the user/partnership identity changes. Ensure an in-flight flush cannot apply events belonging to a previous identity or partnership.
  9. Keep the existing session relevance checks and event deduplication behavior. Do not add a separate Realtime subscription, synchronization service, persistent queue or tombstone checkpoint.
  10. Add tests covering:
      - Tombstone-only UPDATE bursts with multiple and duplicate IDs.
      - Permanent DELETE events from the 90-day retention job.
      - Tombstones containing metadata and sparse DELETE payloads containing only IDs.
      - Tombstone-only bursts performing no full Drive refresh.
      - Mixed tombstone and active/reaction bursts applying tombstones and performing exactly one normal refresh.
      - Existing 150 ms trailing-edge debounce behavior.
      - Events arriving while reconciliation or synchronization is in progress.
      - Buffer clearing on handler clear, disposal, processing suppression and identity/partnership changes.
  11. Update Realtime and Shared Drive documentation to describe the distinction between soft-delete UPDATE events and permanent DELETE events, batch reconciliation and conditional full refresh behavior.
- **Acceptance**:
  - Relevant soft-delete UPDATE events are collected and deduplicated during the existing 150 ms debounce window.
  - Permanent DELETE events are reconciled locally as well.
  - Tombstone-only bursts do not trigger a full Drive refresh.
  - Mixed bursts apply tombstones and trigger at most one full refresh for active Drive or reaction changes.
  - Tombstones received during an in-flight synchronization are not lost.
  - Buffered events cannot leak across identity or partnership changes.
  - The existing session relevance and deduplication checks remain effective.
  - No additional timer, Realtime subscription, persistent queue or synchronization service is introduced.
  - Relevant Realtime and Drive tests pass and documentation matches the implemented behavior.

### 41.9 Permanently purge Drive tombstones after 90 days (🟡 MEDIUM)
- [ ] **Status: OPEN — `retentionJob.js` has no permanent cleanup for soft-deleted Drive records, leaving their database rows and R2 media referenced indefinitely.**
- **Sources**:
  - `Backend/core/jobs/retentionJob.js` — `startRetentionJobs()`, `readAllPages()`, `sweepStaleOrphanObjects()`.
  - `Backend/features/media/r2.service.js` — existing `deleteObjects()` and `isConfigured()`.
  - `Backend/features/media/media.controller.js` — `storageKeysToPurge()` partnership-prefix validation.
  - `supabase/schemas/public/tables/drive_items.sql` — `deleted_at` introduced in 41.1.
- **Files**:
  - `Backend/core/jobs/retentionJob.js`
  - `Backend/test/retentionJob.test.js`
  - `docs/audits/data-retention.md`
  - `docs/backend/infrastructure/doc.md`
  - `docs/features/shared-drive/doc.md`
- **Defect**:
  - Soft-deleted Drive rows and their original media remain permanently stored because the existing retention jobs do not purge old tombstones.
  - `sweepStaleOrphanObjects()` deliberately considers every `drive_items` row a reference, including tombstones, so their original files and thumbnails cannot become eligible for orphan cleanup while the database row remains.
  - The existing `deleteObjects()` silently returns `0` when R2 is not configured, so its return value alone cannot guarantee successful file deletion.
- **Fix**:
  1. Add `DRIVE_TOMBSTONE_RETENTION_DAYS = 90` and a daily `DRIVE_TOMBSTONE_SWEEP_INTERVAL_MS`.
  2. Implement `sweepExpiredDriveTombstones()` in `retentionJob.js`, using the existing `adminSupabase`, `readAllPages()` and `assertDbSuccess()` infrastructure.
  3. Retrieve rows from `drive_items` where `deleted_at IS NOT NULL AND deleted_at < cutoff`, selecting `id`, `partnership_id`, `name`, `metadata` and `deleted_at`. Order by `id` and reuse the existing paginated read helper.
  4. Check `isConfigured()` before processing tombstones. If R2 is unavailable, skip the purge and preserve every database row; never interpret `deleteObjects()` returning `0` because of missing configuration as successful cleanup.
  5. Process each tombstone independently. Build a deduplicated list containing the original object (`name`) and optional thumbnail (`metadata.thumbnail`), accepting only keys belonging to the item's `uploads/{partnership_id}/` prefix. Treat a missing or invalid original key as a cleanup failure and retain the row.
  6. Call the existing `deleteObjects(keys)` for each item. Consider the operation successful only when it resolves without errors and returns exactly the number of requested keys. A partial result or thrown error must prevent database deletion.
  7. Only after successful R2 cleanup, physically delete the corresponding `drive_items` row, reasserting both its `id` and the selected `deleted_at` timestamp in the DELETE predicate.
  8. If the database deletion fails, retain the tombstone and log the failure. A subsequent run must safely retry the R2 deletion, including keys already removed by a previous attempt.
  9. Isolate failures per tombstone so an R2 or database error for one item does not prevent processing the remaining eligible rows. Log successful purges and failures with the item ID and useful error context.
  10. Run the new sweep immediately during `startRetentionJobs()` and schedule it every 24 hours using the existing interval lifecycle. Include the retention period and interval in `retention.started` logging.
  11. Leave `sweepStaleOrphanObjects()` unchanged: tombstone objects remain referenced until their row is successfully removed, after which the existing orphan sweep remains a safety net.
  12. Extend `Backend/test/retentionJob.test.js` to cover the 90-day `deleted_at` cutoff, pagination, original and thumbnail deletion, duplicate keys, partnership-prefix validation, missing R2 configuration, partial/failed R2 deletion, database deletion failure, retry safety and isolation between tombstones.
  13. Update the retention, backend infrastructure and Shared Drive documentation to describe the 90-day permanent cleanup lifecycle.
- **Acceptance**:
  - Only tombstones whose `deleted_at` is older than 90 days are eligible.
  - The job runs once at startup and subsequently every 24 hours.
  - Original media and valid thumbnails are deleted through the existing `deleteObjects()` implementation.
  - No database row is physically deleted before all its requested R2 objects are successfully removed.
  - Missing R2 configuration, partial deletion, R2 errors and database errors leave the tombstone available for retry.
  - A failed item does not prevent other eligible tombstones from being processed.
  - Database deletion reasserts the item's ID and original `deleted_at` timestamp.
  - Retries safely handle R2 objects already removed by an earlier attempt.
  - Existing orphan cleanup continues working without prematurely removing tombstone media.
  - Backend regression tests pass and retention documentation reflects the actual schedule and behavior.

### 41.10 Finalize soft-delete regression coverage and documentation (🟢 LOW)
- [ ] **Status: OPEN — Existing tests and documentation still contain assumptions from the legacy Drive view and immediate physical-deletion lifecycle, and the complete soft-delete workflow needs cross-layer regression verification.**
- **Sources**:
  - `supabase/test/rls_policy_matrix.test.sql` — client permissions and table access.
  - `Backend/test/media.routes.test.js` — media deletion endpoint.
  - `Backend/test/retentionJob.test.js` — R2 and database retention jobs.
  - `Flutter/test/drive_sync_coordinator_test.dart` — incremental Drive synchronization.
  - `Flutter/test/media_cache_service_test.dart` — local media cache invalidation.
  - `docs/features/shared-drive/doc.md` — current Drive architecture and lifecycle.
  - `docs/audits/media-delete-audit.md` — legacy physical-deletion and immediate R2 cleanup description.
- **Files**:
  - `supabase/test/drive_items_client_read_only.test.sql`
  - `supabase/test/rls_policy_matrix.test.sql`
  - `supabase/test/rls_accepted_partnership_only.test.sql`
  - `supabase/test/rls_anon_blocked.test.sql`
  - `supabase/test/drive_change_probes.test.sql`
  - `Backend/test/media.routes.test.js`
  - `Backend/test/retentionJob.test.js`
  - `Flutter/test/drive_incremental_cursor_test.dart`
  - `Flutter/test/drive_sync_coordinator_test.dart`
  - `Flutter/test/drive_sync_test.dart`
  - `Flutter/test/drive_favorites_coordinator_test.dart`
  - `Flutter/test/drive_cache_serialization_test.dart`
  - `Flutter/test/cache_write_queue_test.dart`
  - `Flutter/test/media_cache_service_test.dart`
  - `Flutter/test/realtime_sync_service_test.dart`
  - `docs/features/shared-drive/doc.md`
  - `docs/supabase/schema/doc.md`
  - `docs/supabase/rls/doc.md`
  - `docs/supabase/database-logic/doc.md`
  - `docs/app/architecture/doc.md`
  - `docs/app/realtime/doc.md`
  - `docs/app/storage-and-caching/doc.md`
  - `docs/backend/api-architecture/doc.md`
  - `docs/backend/infrastructure/doc.md`
  - `docs/audits/media-delete-audit.md`
  - `docs/audits/data-retention.md`
- **Defect**:
  - Several current documents still describe `v_drive_dashboard` as the canonical Drive view, despite its replacement with separate active-items and deleted-items views.
  - The Shared Drive, backend API and media-delete audit documentation still describe physical row deletion followed by immediate best-effort R2 cleanup.
  - The complete lifecycle spans Supabase permissions, backend soft deletion, Flutter tombstone reconciliation and delayed R2 cleanup. These contracts must remain consistent across their regression tests and documentation.
- **Fix**:
  1. Review the tests introduced or modified by 41.1–41.8. Add only missing coverage; do not duplicate existing assertions or introduce parallel test infrastructure.
  2. Verify SQL coverage for:
     - `v_drive_active_items` and `v_drive_deleted_items` filtering.
     - `security_invoker`, partnership isolation and anonymous access denial.
     - Client read-only permissions on `drive_items`.
     - Drive and favorites probe timestamp/count semantics.
  3. Verify backend coverage for:
     - Soft deletion through the unchanged media endpoint.
     - Idempotency and partnership isolation.
     - Preservation of original and thumbnail objects after soft deletion.
     - Permanent retention cleanup after 90 days, including failure handling and retry behavior.
  4. Verify Flutter coverage for:
     - Separate active-item and tombstone repository queries.
     - Shared checkpoint and 30-item pagination behavior.
     - ID-based removal from Drive, favorites and persisted caches.
     - Original and thumbnail invalidation in `MediaCacheService`.
     - Realtime debounce batching, including tombstone-only events without a full Drive refetch.
  5. Update all current documentation to describe the canonical views, `deleted_at`, the shared incremental checkpoint, tombstone reconciliation and the 90-day permanent cleanup lifecycle.
  6. Rewrite `docs/audits/media-delete-audit.md` so it describes the current implementation rather than the old immediate-delete flow. Align `docs/audits/data-retention.md` and `docs/backend/infrastructure/doc.md` with the new tombstone retention job and existing orphan sweep.
  7. Search the repository for active references to `v_drive_dashboard`, immediate `drive_items` deletion and immediate R2 cleanup. Remove or correct obsolete references in current code, tests, manifests and documentation. Preserve intentional historical references in `docs/fixing-phase-log.md`.
  8. Run the repository-level `npm test` validation script and verify the backend, Flutter and SQL results individually. If SQL tests are skipped because no test database is configured, explicitly record them as unverified rather than passed.
- **Acceptance**:
  - SQL tests verify the new views, RLS restrictions, read-only client permissions and probe semantics.
  - Backend tests verify soft deletion and the 90-day R2/database cleanup lifecycle.
  - Flutter tests verify incremental tombstone reconciliation, favorites/cache removal and realtime batching.
  - No current application code, tests or documentation depend on `v_drive_dashboard`; only intentional historical references remain.
  - No current documentation describes immediate physical deletion or immediate R2 cleanup as the normal Drive deletion behavior.
  - Shared Drive, Supabase, backend, realtime, caching and retention documents describe a consistent lifecycle.
  - `npm test` passes, and any SQL tests not executed against a configured database are explicitly reported as unverified.
  - No duplicate synchronization, checkpoint, retention or caching implementation is introduced.

  ### 41.11 Recover stale Drive caches after extended offline periods (🟡 MEDIUM)
- [ ] **Status: OPEN — Devices returning after more than 90 days offline may retain Drive items whose tombstones have already been permanently purged, because the existing incremental checkpoint cannot detect those missing deletion records.**
- **Sources**:
  - `Flutter/lib/core/local_storage/cache_service.dart` — `kDriveItems`, `_allKeys`, `needsRefresh()`.
  - `Flutter/lib/features/drive/drive_sync_coordinator.dart` — `hasChanges()`, `sync()`, full-refresh path.
  - `Flutter/lib/features/drive/drive_repository.dart` — `fetchDriveItems()` and its 30-item pagination.
  - `Backend/core/jobs/retentionJob.js` — 90-day permanent tombstone cleanup introduced in 41.8.
- **Files**:
  - `Flutter/lib/core/local_storage/cache_service.dart`
  - `Flutter/lib/features/drive/drive_sync_coordinator.dart`
  - `Flutter/lib/features/drive/drive_state.dart`
  - `Flutter/lib/features/drive/drive_favorites_coordinator.dart`
  - `Flutter/lib/test/drive_sync_coordinator_test.dart`
  - `Flutter/test/drive_sync_test.dart`
  - `Flutter/test/drive_favorites_coordinator_test.dart`
  - `Flutter/test/media_cache_service_test.dart`
  - `docs/features/shared-drive/doc.md`
  - `docs/app/storage-and-caching/doc.md`
- **Defect**:
  - `kDriveItems` stores the maximum observed `updated_at`, not when synchronization last completed successfully.
  - After 90 days, a tombstone may have been permanently removed from Supabase. An incremental query can no longer retrieve its ID.
  - A device restarting after a long offline period may therefore retain deleted records in its persisted Drive and favorites caches, including media files that no longer exist in R2.
  - The current full-refresh path retrieves only the first page and cannot authoritatively reconcile the entire local cache.
- **Fix**:
  1. Add a dedicated partnership-scoped `kDriveLastSuccessfulSync` timestamp to `CacheService`. Store it separately from `kDriveItems`, use the existing `_scoped()` mechanism and include it in `_allKeys` so normal checkpoint clearing and partnership transitions handle it correctly.
  2. Record the UTC completion time only after a successful synchronization, or after a successful change probe confirms that no synchronization is necessary. Do not advance it after failed requests, incomplete pagination or partially persisted reconciliation.
  3. Before relying on incremental synchronization, check whether the last successful Drive synchronization is missing, invalid or at least 90 days old. In those cases, force an authoritative full reconciliation.
  4. Fetch every page from `v_drive_active_items`, reusing the existing 30-item page size, deterministic ordering and repository pagination. Do not introduce a separate pagination implementation.
  5. Build the complete active snapshot before replacing local state. Compare its IDs against the previously persisted Drive and favorites caches to identify records that are no longer active.
  6. Remove absent IDs from Drive state, favorites state and their persisted caches. Invalidate the corresponding original media and thumbnail through the existing `MediaCacheService`.
  7. Replace the local Drive snapshot with the complete active result, update pagination state and persist the reconciled caches.
  8. Advance the existing Drive checkpoint and the new successful-sync timestamp only after the complete reconciliation succeeds. On any page or persistence failure, preserve the previous authoritative cache and timestamps so the operation can be retried.
  9. Keep ordinary incremental synchronization unchanged for devices whose last successful sync is still within the 90-day window. Do not perform full scans on normal app launches.
  10. Do not introduce `last_app_open_at`, a general cache reset, or changes to unrelated feature caches.
  11. Add tests covering missing and invalid timestamps, the 90-day boundary, offline periods exceeding the retention window, already-purged tombstones, multi-page reconciliation, cache/media invalidation, partnership isolation and failure recovery.
  12. Update Shared Drive and caching documentation to describe the exceptional full-reconciliation path.
- **Acceptance**:
  - The last successful Drive synchronization is tracked independently from the `updated_at` checkpoint.
  - Devices at or beyond the 90-day retention boundary perform a complete paginated reconciliation against `v_drive_active_items`.
  - Items absent from the authoritative active snapshot are removed from Drive, favorites and persisted caches.
  - Their original media and thumbnails are invalidated locally.
  - Failed or incomplete reconciliation never replaces the existing cache or advances either timestamp.
  - Devices within the retention window continue using normal incremental synchronization.
  - No `last_app_open_at`, general cache reset or duplicate checkpoint/pagination mechanism is introduced.
  - Tests pass and documentation reflects the offline recovery behavior.