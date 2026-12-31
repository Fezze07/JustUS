# Flutter Navigation System - JustUS

## Overview

The JustUS Flutter app uses **imperative navigation by name**: `MaterialApp.onGenerateRoute` maps the `AppRoutes` constants to screens, and call sites use `Navigator.pushNamed` / `pushReplacementNamed` / `pushNamedAndRemoveUntil`. There is **no routing package** (`go_router`, `auto_route`) and no `Router`/`onGenerateInitialRoutes`; the route table in `main.dart` is the single source of named destinations. Unknown names return `null`; Flutter's built-in deep-link routing is disabled, so auth callbacks are handled by Supabase instead of the Navigator.

The post-authentication decision (which screen to show after startup, login, password reset or a `PartnerScreen` completion path) is centralized in `AuthNavigationUtils.determinePostAuthRouteName` / `determinePostAuthDestination`, which return one of `AppRoutes.login`, `AppRoutes.partner`, `AppRoutes.onboardingProfile`, `AppRoutes.onboardingCouple` or `AppRoutes.mainShell` (with `onboardingComplete` mapped for the destination builder). Runtime partnership loss adds a reverse redirect in `MainShell` and `PartnerState`. No `AuthState`/`PartnerState` provider performs forward navigation - the state layer stops at exposing `isLoggedIn` / `hasPartner`, and the callers navigate after awaiting them. A single root-level `PostAuthNavigationCoordinator` (`lib/core/navigation/post_auth_navigation_coordinator.dart`) listens to `AuthState`/`PartnerState` only to detect an accepted-partnership transition arriving while `/partner` is current and re-run the central resolver through the global navigator key. The `/main` route is wrapped in a one-shot `MainShellEntryGuard` (`lib/core/navigation/main_shell_entry_guard.dart`) that re-runs the same resolver before rendering `MainShell`. The only state-layer navigation is the cancellation reverse teleport in `PartnerState` (through the global navigator key) and the password-recovery push in `AuthState`.

The navigation graph consists of exactly two "shells":

- **Auth shell**: `LoginScreen` / `RegisterScreen` / `SplashScreen` / `PartnerScreen`.
- **App shell**: `MainShell` with a 7-tab `IndexedStack`; it publishes `MainShellScope` so descendants call `MainShell.of(context)?.switchToTab(...)`.

Everything else (`LocalizationScreen`, `ChangePasswordScreen`, `ProfileScreen` pushed from the home menu, `DriveItemScreen`) is pushed **on top** of `MainShell` or `PartnerScreen` and has a back affordance (`VPHeader.onBack`/`Navigator.pop`).

---

## Navigation technology

| Mechanism | Used for | Evidence |
|---|---|---|
| `MaterialApp.home` | `home: SplashScreen()` | `main.dart` |
| `MaterialApp.onGenerateRoute` | `AppRoutes` table: `/`, `/login`, `/register`, `/reset-password`, `/change-password`, `/localization`, `/partner`, `/onboarding/profile`, `/onboarding/couple`, `/onboarding/complete`, `/main` (optional integer initial tab), `/drive/item` (integer argument) | `main.dart` `generateAppRoute` |
| `pushNamed` | `/register`, `/reset-password` (password-recovery event), `/localization`, `/change-password`, `/drive/item` | login_screen.dart, auth_state.dart, profile_screen.dart, drive_screen.dart, favorites_screen.dart |
| `pushReplacementNamed` | Splash/Login/ResetPassword -> post-auth destination; Root coordinator accepted realtime transition on `/partner` -> post-auth destination; Profile cancellation request -> PartnerScreen; PartnerScreen completion paths (accept invitation, existing-partner card, restore/decline) -> post-auth destination; Personal Onboarding Continue -> Couple Onboarding; Couple Onboarding confirm -> Success Screen | splash_screen.dart, login_screen.dart, reset_password_screen.dart, post_auth_navigation_coordinator.dart, profile_screen.dart, partner_screen.dart, personal_onboarding_screen.dart, couple_onboarding_screen.dart |
| `pushNamedAndRemoveUntil` | Logout -> LoginScreen; reauth -> LoginScreen; runtime partnership loss -> PartnerScreen (`MainShell`/`PartnerState`, through the global navigator); Success Screen actions -> MainShell | logout_utils.dart, error_handler.dart, main_shell.dart, partner_state.dart, onboarding_complete_screen.dart |
| `pop` | Back buttons, dialogs, register->login footer | register_screen.dart, profile_screen.dart, etc. |
| `MainShell.of(context)` | Cross-tab jumps from content screens (`MainShellScope`) | main_shell.dart, homepage_screen.dart |

Every screen push is by name; the only `MaterialPageRoute` in `lib/` is the one `generateAppRoute` returns. Unknown names return `null`.

`MaterialApp.navigatorKey` is `ErrorHandler.navigatorKey` (error_handler.dart:27) - used by `ErrorHandler` and `CaptchaService` to navigate/show dialogs without a widget context, and by `PartnerState` for the cancellation reverse teleport above pushed routes.

---

## Application entry

`Flutter/lib/main.dart`:

1. `main()` -> `runZonedGuarded` -> ensures binding, `dotenv`, `StorageService.init`, `SupabaseService.initialize`, optional Firebase, `NotificationService.init`, `LanguageProvider.loadSavedLocale`.
2. `runApp(JustUsApp(...))` -> `MultiProvider` (11 providers; feature states lazy) -> `PostAuthNavigationCoordinator` -> `RealtimeSyncScope` -> `Selector2` -> `MaterialApp`.
3. `MaterialApp`: `home: SplashScreen()`, `navigatorKey: ErrorHandler.navigatorKey`, `navigatorObservers: [PostAuthNavigationObserver, FirebaseAnalyticsObserver?]`, `onGenerateRoute: generateAppRoute`. **Every app start begins at `SplashScreen`**; `initState` fires `unawaited(_checkAuth())`. The coordinator's observer tracks the active route stack so it knows when `/partner` is current.

There is no `onGenerateInitialRoutes`; a cold-start deep link would be resolved by the default initial-route algorithm, but Flutter's built-in deep-link routing is disabled on Android (`flutter_deeplinking_enabled=false`) so the Supabase SDK's `app_links` listener consumes auth callbacks instead of the Navigator. `NotificationService.init()` consumes both `getNotificationAppLaunchDetails` (local-notification launches) and `FirebaseMessaging.getInitialMessage` (FCM launches) at startup; their payloads reach `onNotificationTap`/`consumePendingPayload()` and are handled by `MainShellState` (see Notification-driven navigation).

---

## SplashScreen

`splash_screen.dart:15-41`:

```
initState -> unawaited(_loadCoupleEmojis()); unawaited(_checkAuth())
_loadCoupleEmojis:
  partnershipId = await StorageService.getPartnershipId()
  if partnershipId == null return
  emojis = await StorageService.getCoupleEmojis(partnershipId)
  if emojis != null -> setState (hero emoji)
_checkAuth:
  try { await authState.init().timeout(8s) } catch { log only }
  if !mounted return
  await context.read<UpdateService>().checkVersionOnStartup(context)
  if !mounted return
  try {
    destination = await AuthNavigationUtils.determinePostAuthRouteName(context)
  } catch (e, st) {
    if !mounted return
    ErrorHandler.handle(e, context: context, stackTrace: st)
    destination = AuthNavigationUtils.fallbackPostAuthRouteName(context)
  }
  if !mounted return
  pushReplacementNamed(destination)
```

Observations:

- The hero emoji comes from the partnership-scoped local cache (`StorageService.getCoupleEmojis`); the read runs alongside `_checkAuth` and never blocks or delays routing. With no cached value for the active partnership the hero falls back to `❤️`, so the splash works offline.
- The splash **blocks navigation until `AuthState.init()` completes** (secure-storage reads + optional session-bind + optional device-token registration), capped at 8 s.
- After auth init, the splash awaits the app-scoped `UpdateService.checkVersionOnStartup` before computing the post-auth destination, so every cold launch and every destination checks `GET /api/v1/app-version` once. The fetch is capped at 5 s; timeout, network/server errors and invalid metadata are logged and skipped silently so routing continues normally without a mandatory gate. A newer build shows the root-level `VPDialog` before navigation continues: optional updates can be dismissed with Later, while mandatory updates show no Later, ignore barrier/back and render through `UpdateGateOverlay` above the Navigator so route push/replacement to any entry route cannot bypass the gate. A new app launch creates a new coordinator and checks again; repeated startup/manual checks on the same instance share one in-flight request and at most one prompt. The startup future stays cached after a completed check, but a transient network or timeout failure clears it so a later startup call or `UpdateGateHost`'s foreground-resume retry can run the check again silently.
- `_checkAuth()` wraps only `init()` in a `try/catch`: an initialization error (slow session-bind, lost connection) is **logged and then routed by the same post-auth decision as the happy path**. The catch does **not** force `LoginScreen`; the session state decides. A user whose local session is still valid keeps it (the runtime symptom of the old forced-login was a slow `/auth/session-bind` timing out at 8 s while the JWT was still good).
- The 8 s cap does not cancel the in-flight `init()`: the abandoned future still completes, and a later `session-bind` response is still stored.
- The post-auth decision lives in `AuthNavigationUtils.determinePostAuthRouteName` (and the same routes are mapped in `determinePostAuthDestination`): not authenticated -> `AppRoutes.login`; no accepted partnership -> `AppRoutes.partner`; `profileOnboardingCompletedAt == null` -> `AppRoutes.onboardingProfile`; the current user's own couple timestamp is `null` (selected against `userIdA`/`userIdB` via `CoupleOnboardingScreen.resolveTimestamps`) -> `AppRoutes.onboardingCouple`; otherwise -> `AppRoutes.mainShell`.
- Routing fetches use explicit methods (`PartnerState.fetchPartnershipForRouting`, `ProfileState.fetchProfileForRouting`) that return the `ResultWrapper` without `runSafe`/`ErrorHandler` swallowing errors; each fetch is capped at 5 s. A failed fetch or timeout propagates to the caller, which reports it through `ErrorHandler.handle` and routes by `AuthNavigationUtils.fallbackPostAuthRouteName` (logged out -> `AppRoutes.login`; known partner -> `AppRoutes.mainShell`; otherwise `AppRoutes.partner`), so a fetch error never routes to an onboarding screen. State is updated only on `Success`.
- Navigates by name: `AuthNavigationUtils.determinePostAuthRouteName` returns `AppRoutes.login`, `AppRoutes.partner`, `AppRoutes.onboardingProfile`, `AppRoutes.onboardingCouple` or `AppRoutes.mainShell`, and the splash calls `pushReplacementNamed` (falling back as above on resolver errors).

### Failed session restoration behavior (reconstruction)

- `init()` (auth_state.dart): identity storage reads parallelized; `_accessToken` is seeded from the Supabase session. If the session is null but leftover local identity (username/user/partner ids) exists -> `logout()`. Then `isLoggedIn == false` -> splash routes to `LoginScreen`. (Reachable, correct.)
- If session exists but username missing -> `fetchProfileByAuthId`; on **network failure** `user` stays null, but `isLoggedIn` remains **true** (marker seeded from the session). Splash then calls `fetchPartnership()` (likely also failing) -> `partner null` -> `PartnerScreen`. The user lands on partnering UI with no visible session data until `loadProfile` catches up.
- The 401/refresh-failure path never reaches the splash (see Authentication-driven navigation).

---

## Session-based routing

The destination decision ("MainShell vs PartnerScreen vs onboarding vs LoginScreen") is centralized in `AuthNavigationUtils` and used by every forward auth flow:

| Site | Condition | Destination | Evidence |
|---|---|---|---|
| SplashScreen._checkAuth | `init()` completes, then `checkVersionOnStartup` completes, then `determinePostAuthRouteName`; on error `ErrorHandler.handle` + `fallbackPostAuthRouteName` | Login / Partner / Personal or Couple Onboarding / MainShell via `pushReplacementNamed` | splash_screen.dart |
| LoginScreen onPressed | `login()` success, then `determinePostAuthRouteName`; on error `ErrorHandler.handle` + `fallbackPostAuthRouteName` | same decision via `pushReplacementNamed` | login_screen.dart |
| ResetPasswordScreen onPressed | `updatePasswordNew()` success, then `determinePostAuthRouteName`; on error `ErrorHandler.handle` + `fallbackPostAuthRouteName` | same decision via `pushReplacementNamed` | reset_password_screen.dart |
| PartnerScreen accept invitation | acceptInvitation success, then `PartnerState.fetchPartnership` and `ProfileState.loadProfile(force: true)`, then `determinePostAuthRouteName`; on error `ErrorHandler.handle` + `fallbackPostAuthRouteName` | same decision via `pushReplacementNamed` | partner_screen.dart |
| PartnerScreen existing-partner card tap | partner != null, then `determinePostAuthRouteName`; on error `ErrorHandler.handle` + `fallbackPostAuthRouteName` | same decision via `pushReplacementNamed` | partner_screen.dart |
| PartnerScreen cancellation restore/decline | `revertCancellation` success, refresh, then `determinePostAuthRouteName`; on error `ErrorHandler.handle` + `fallbackPostAuthRouteName` | same decision via `pushReplacementNamed` | partner_screen.dart |
| Root PostAuthNavigationCoordinator | accepted partnership transition via Realtime/state while current route is `/partner`, then `determinePostAuthRouteName`; on error `ErrorHandler.handle` + `fallbackPostAuthRouteName` | same decision via `ErrorHandler.navigatorKey` `pushReplacementNamed` | post_auth_navigation_coordinator.dart |
| RegisterScreen onPressed | register() success | confirm-email dialog -> pop,pop -> Login (email verification mandatory) | register_screen.dart |

Conditions map to the getters `AuthState.isLoggedIn => _accessToken != null && _accessToken!.isNotEmpty` and `AuthState.hasPartner => PartnershipCoordinator.partnerId != null` (delegated from `auth_state.dart` to the shared coordinator). Requirement: **an authenticated user without partnership goes to `PartnerScreen`; with partnership and incomplete personal onboarding goes to `PersonalOnboardingScreen`; with incomplete own couple onboarding goes to `CoupleOnboardingScreen`; otherwise `MainShell`.** The resolver fetches partnership and profile explicitly so onboarding completion is never inferred from a failed request; on error the caller falls back to Login (logged out), MainShell (known partner) or Partner, never an onboarding route. `PartnerScreen` completion paths all go through this resolver; the screen has no direct `AppRoutes.mainShell` transition left. The root coordinator calls the same resolver when the other partner accepts while this user is online on `PartnerScreen`.

**Covered at runtime**: a partnership that stops being active (cancellation requested, accepted and deleted, or otherwise removed) makes `AuthState.hasPartner` false. `MainShell` redirects only while the user is still authenticated (`isLoggedIn && !hasPartner`) and revalidates both flags inside its post-frame callback, so a redirect scheduled before logout cannot fire; it replaces the stack with `PartnerScreen` through `ErrorHandler.navigatorKey`. `PartnerState` also teleports when a known cancellation resolves to no partner, which covers pushed routes where the shell is offstage. Forward one-shot decisions remain as described above.

---

## LoginScreen

`login_screen.dart`:

- Footer `VPAuthLink` -> `Navigator.pushNamed(AppRoutes.register)` (line 33). Return path: `RegisterScreen` footer pops back (register_screen.dart:34); the confirm-email dialog pops twice (line 125-126).
- "Forgot Password" `TextButton` has an **empty `onPressed: () {}`** (line 68) - no forgot-password flow or navigation.
- On successful `AuthState.login(...)`: `AuthNavigationUtils.determinePostAuthRouteName` decides `AppRoutes.mainShell`, `AppRoutes.partner`, `AppRoutes.onboardingProfile` or `AppRoutes.onboardingCouple`, and the screen calls `pushReplacementNamed`. A resolver error is routed through `ErrorHandler.handle` and navigates to `AuthNavigationUtils.fallbackPostAuthRouteName` (never an onboarding route).
- `LoginScreen` never re-runs `AuthState.init()`; it relies on `login()` doing full bootstrap (profile fetch + session sync + device token). When the screen is reached via the **reauth dialog** while `AuthState` is still logged in, `login()` re-runs cleanly (init-like steps are idempotent).
- No "already logged in" redirect: visiting `/login` while authenticated is possible via the reauth dialog; nothing bounces authed users away.

---

## RegisterScreen

`register_screen.dart`:

- Footer -> `Navigator.pop(context)` back to Login (line 34).
- On successful `register(...)` (`register_screen.dart:97-130`): always shows the non-dismissible "confirm your email" `VPDialog`; OK pops the dialog then pops **the register route** ("Torna al login", line 118-119) -> back to `LoginScreen`. Email verification is mandatory by product decision: `AuthState.register()` never auto-logs-in; if Supabase returns a session anyway, the session is immediately revoked via `signOut()` in `AuthSessionService.signUp()`, so the verify-email -> login path can never be bypassed.

---

## PartnerScreen

`partner_screen.dart`:

- `initState` post-frame: `ProfileState.loadProfile()`, `fetchSentInvitations()`, `fetchReceivedInvitations()` (lines 25-29).
- **Existing-partner card** tap -> `determinePostAuthRouteName` -> `pushReplacementNamed` (Personal/Couple onboarding when incomplete, `MainShell` only when complete; resolver errors report via `ErrorHandler.handle` and use `fallbackPostAuthRouteName`, never onboarding). This is the self-heal path for users miss-routed by a failed splash routing lookup.
- **Add-partner card** -> `DialogUtils.showPartnerInvite(context)` (line 129) - a dialog, no route.
- **Invitation accept** (line 344-368): `AuthState.acceptInvitation` -> `fetchPartnership` -> `ProfileState.loadProfile(force:true)` -> `determinePostAuthRouteName` -> `pushReplacementNamed`. On failure shows snackbar, stays.
- **Invitation reject** (line 370-371): direct state call, no navigation.
- **Cancellation cards**: while `PartnerState.cancellation != null`, the normal pairing content is hidden. The requester sees the waiting card; `Restore partnership` calls `revertCancellation` -> refresh -> `determinePostAuthRouteName` -> `pushReplacementNamed`. The partner sees the reusable `InvitationTile`; decline follows the same restore path, while accept confirms, calls the signed endpoint, shows the ended copy and stays on `PartnerScreen` (now empty, ready for a new pairing). The requester never sees the accept action.
- **Logout** is available in the footer on every `PartnerScreen` state, including while cancelled.

---

## MainShell

`main_shell.dart`:

- `MainShellScope` (an `InheritedWidget`) exposes the live `MainShellState`; `MainShell.of(context)` reads it. No global `GlobalKey` is used.
- `_currentIndex` (0-6) + `TabIndexNotifier` + `Set<int> _builtPages = {0}`. The optional `initialTab` parameter (default 0, supplied by the `/main` route argument) seeds `_currentIndex`, `_tabNotifier.index` and `_builtPages` so a requested destination tab is built immediately.
- `switchToTab(int index)` (line 18): marks built, notifies notifier, setState. Used by content screens via `MainShell.of(context)?.switchToTab`.
- Build: `Stack[ Padding(bottom:110) > IndexedStack(index:_currentIndex, children: List.generate(7,...)), Positioned HomeBottomNav ]`.
- Tab mapping (line 124-134): 0 Homepage, 1 Game, 2 Mood, 3 BucketList, 4 Drive, 5 Favorites, 6 Profile (each `TabScreen` with `tabIndex` and the shared `tabNotifier`).
- **System back**: no `PopScope`/`PopScope` handling. `MainShell` is the root route after `pushReplacementNamed`, so Android back at tab 0 exits the app; at other tabs, back **switches nothing** (the OS back is not wired to tab switching, unlike typical bottom-nav apps).

---

## IndexedStack

- `IndexedStack` keeps all **visited** tabs alive (state preserved; disposed only when `MainShell` is disposed). Unvisited tabs are represented by `SizedBox.shrink()` (main_shell.dart:47-48).
- The `HomeBottomNav` is a **custom overlay** in the same `Stack` (bottom-aligned, height 90 + margin, main_shell.dart:51-63) - not a `BottomNavigationBar`. The `IndexedStack` content is padded by 110px (bottom) to avoid the floating nav (line 44).
- `HomeBottomNav` (home_bottom_nav.dart) renders 7 items: Games(1) Mood(2) List(3) [center Home(0)] Our memories(4) Favorites(5) Profile(6). The center home is a raised circle that doubles as the Home tab.

---

## Lazy tab loading

- **Widget / data laziness**: `_builtPages` starts `{0}` (or `{initialTab}` when `/main` is opened on a requested tab); a tab's widget subtree is only materialized (and its state's `initState`/`loadData` run) the first time it is selected. `TabScreenMixin` (tab_screen.dart) loads on first activation AND on every **switch-back** (`_onTabChanged` sets `_dataLoadedOnce=false`), so returning tabs refresh. All seven tabs use `TabScreen`/`TabScreenMixin`: Homepage, Game, Mood, Bucket, Drive, Favorites and Profile:
  - `HomepageScreen` extends `TabScreen` and uses `TabScreenMixin`; each activation runs `_loadData()`, which `Future.wait`s `HomepageState.init()`, `MoodState.initHome()`, `ProfileState.loadProfile()` and `BucketState.init()` (homepage_screen.dart:50-69).
  - `ProfileScreen` extends `TabScreen` and uses `TabScreenMixin`; its `loadData()` calls `ProfileState.loadProfile(force: force)`, so first activation and every switch-back trigger the throttled, coalesced load. Its `initState` post-frame runs `_loadAppVersion()` and `loadEffectiveNotificationPreference()` once (`profile_screen.dart:59-65`).
- **State creation is lazy**: `MultiProvider` wires 11 providers (main.dart:137-164), but the six feature states use lazy `ChangeNotifierProvider(create:)` entries. `RealtimeSyncScope` reads only `AuthState`/`PartnerState` at startup and passes lazy resolvers to `RealtimeSyncService`, which resolves feature states and handlers on demand. A signed-out startup creates no feature states; `configure()` resolves `ProfileState` for partner-profile clear/load, and the paired-mode realtime refresh resolves all seven once subscribed. Default `ApiService`/service instances still keep their own `LoggingHttpClient` wrappers but share one `AppHttpClient.shared` transport. Lazy tab wiring continues to defer widget construction and data fetching.
- Profile lives in exactly one place: `ProfileScreen` is the resident `Tab 6` inside `MainShell` (main_shell.dart:122); the home menu reaches it via `MainShell.of(context)?.switchToTab(6)` (homepage_screen.dart:160), not a second route. Both `HomepageScreen` and `ProfileScreen` call `ProfileState.loadProfile()` on startup; `ProfileState` coalesces concurrent loads (one cache read + fetch shared, every caller awaits the same result), so the double call leaves both screens with a populated state.

---

## Named routes and route arguments

Declared in `AppRoutes` and mapped by `generateAppRoute` (main.dart): `/` (splash), `/login`, `/register`, `/reset-password`, `/change-password`, `/localization`, `/partner`, `/onboarding/profile` (Personal Onboarding), `/onboarding/couple` (Couple Onboarding), `/onboarding/complete` (Onboarding Success Screen), `/main` (MainShell), `/drive/item`.

`/drive/item` takes a required `int` (or a string that parses to one) and builds `DriveItemScreen(itemId:)`; a missing or non-numeric argument leaves the route unrecognised (`null`). `/main` accepts an optional `int` (or numeric string) `initialTab` argument to open `MainShell` on tabs 0-6; invalid or missing values fall back to tab 0. The `/main` route builds `MainShellEntryGuard(initialTab:)` rather than `MainShell` directly: while the resolver runs it shows a loading placeholder, and it passes the requested tab through when rendering `MainShell`. All other screens take zero-argument `const` constructors and read their data from providers.

Unknown names return `null`. A programmatic `pushNamed` of an unknown name is a developer error and Flutter reports the missing generator; an unknown cold-start deep link falls back to the home route.

---

## Redirects

- **No global auth-guard/router redirect layer.** `AuthNavigationUtils` centralizes the forward post-auth decision; each caller performs the navigation by name. The root `PostAuthNavigationCoordinator` is a one-shot accepted-transition listener, and `MainShellEntryGuard` is a route-level guard for `/main` only.
- `MainShellEntryGuard` re-runs `AuthNavigationUtils.determinePostAuthRouteName` on entry to `/main` before rendering `MainShell`. Incomplete personal onboarding redirects to `/onboarding/profile`; an incomplete own couple timestamp redirects to `/onboarding/couple`; logged-out or unpaired entries redirect to `/login` or `/partner`. Once onboarding is complete it renders `MainShell` with the requested `initialTab` without navigating. Resolver fetch errors are reported through `ErrorHandler.handle` and fall back through `AuthNavigationUtils.fallbackPostAuthRouteName` without routing to onboarding. It never replaces the route when the resolved name is `/main` or already current, preventing redirect loops.
- A screen entered with the wrong auth state is not auto-redirected otherwise:
  - An authenticated user reaching `/login` (via the reauth dialog) stays on `LoginScreen`.
  - `/partner` remains reachable by name without a route guard.

---

## Deep links / Android App Links

- **Custom Scheme & HTTPS App Links**: the app receives URLs through the custom scheme `justus://auth/callback` and the Android App Link (HTTPS) `https://justus.serverfede.eu/auth/callback`, both declared in `AndroidManifest.xml` (`android:autoVerify="true"`).
- Flutter's built-in deep-link routing is disabled (`flutter_deeplinking_enabled=false`), so the Navigator never pushes `/callback` as an app route. `supabase_flutter` owns the callback through its `app_links` listener and emits the corresponding auth events; `AuthState` listens for `passwordRecovery` and pushes `AppRoutes.resetPassword`.
- No external routing package (`go_router`, `uni_links`) is used for deep-link navigation.

---

## Notification-driven navigation

Implemented in `MainShellState`:

- `NotificationService` exposes `Stream<String?> get onNotificationTap` (notification_service.dart:36-38). Payloads are pushed from local-notification taps, `getNotificationAppLaunchDetails`, `FirebaseMessaging.onMessageOpenedApp` and `getInitialMessage`.
- `MainShellState.initState` subscribes to `onNotificationTap` and drains `consumePendingPayload()` (main_shell.dart:42-46). `_handleNotificationPayload` (:55-105) switches tabs from `tabIndex`, from the notification key (`missyou`, `requestAccepted`, `moodUpdated`, `answerSubmitted`, `answerReminder`, `newQuestion`, `bucketItemAdded`, `driveItemAdded`, `reactionAdded`) or from a route alias (`/homepage`, `/game`, `/bucket`, `/mood`, `/drive`). No screen-level deep link is attached.

---

## Authentication-driven navigation

Two mechanisms:

1. **Session expiry via `ApiService` (auth-driven, navigates):** on 401 after a failed refresh, `ApiService._safeCall` calls the active `ApiSessionState.onSessionExpired?.call()`. `AuthState.init` registers that callback as `() => logout()` on its session state. `logout()` clears storage/caches/state but does **not** navigate itself. The resulting `GenericError(code: 401)` — carrying `AppError(authFail001)` in `details` — then propagates through `BaseState.handleResult`/`runSafe` -> `ErrorHandler.handle`:
   - `toAppError` resolves the `details` `AppError(authFail001)` -> `AppError(code: "AUTH-FAIL-001")` (error_handler.dart:72-84),
   - `ErrorCodes.requiresReauth("AUTH-FAIL-001") == true` (error_codes.dart),
   - -> **reauth dialog** (error_handler.dart:145-146) -> OK -> `pushNamedAndRemoveUntil('/login', (r)=>false)` (error_handler.dart:249-273).

   **Effect**: after a session expiry the user is logged out (state cleared) and shown a non-dismissible "Session expired" dialog whose action redirects to `LoginScreen`, clearing the stale `MainShell` stack. (todo# 1.3)

2. **Reauth dialog (auth-driven, navigates):** triggered for `AppError.code` in {`"401"`, `authFail001`, `authFail002`, `authFail006`} (error_codes.dart; error_handler.dart:145-146). The `authFailXXX` codes originate from backend auth endpoint errors / `AuthException` mapping (`_toAppError`, error_handler.dart:83-89); `"401"` is the synthetic code for a failed refresh. Flow: `showDialog` (non-dismissible) -> OK -> `navigatorKey.currentState?.pushNamedAndRemoveUntil('/login', (r)=>false)` (error_handler.dart:249-273).
   - Credential failures during login/registration are **excluded** from this path: `AuthState.login`/`register` catch the Supabase `AuthException` (and the "no user/session" outcomes) and rethrow `AppError(authFailCred)` — or `AppError(authEmailNotConfirmed)` when GoTrue returns `email_not_confirmed` — both client-only codes that are not in `requiresReauth`, so `ErrorHandler` shows a plain SnackBar on the form instead of the "session expired" dialog and never replaces the stack with the LoginScreen itself. A transient `AuthRetryableFetchException` during login is caught first and mapped to `LOCAL-NET-001`, which also only shows a SnackBar. Genuine token/session validation failures keep mapping to `authFail001`/`"401"`.
   - The comment at error_handler.dart:261 claims "l'AuthState gestirà il logout vero e proprio", but `logout()` is only wired to `onSessionExpired`; a `authFailXXX` error arriving from a non-ApiService source does **not** reset `AuthState`, so after navigation the `LoginScreen` may be shown while the user is still logically logged in.

---

## Partnership-driven navigation

- Forward: accept invitation, tap the existing-partner card or restore/decline a cancellation on `PartnerScreen` -> `determinePostAuthRouteName` -> `pushReplacementNamed` (Personal or Couple onboarding when incomplete, `MainShell` only when complete; resolver errors fall back without onboarding) (partner_screen.dart). When B accepts while A is already online on `/partner`, A's Realtime `partnerships` refresh marks the pair accepted; the root `PostAuthNavigationCoordinator` detects that transition, calls the same resolver once, and replaces `/partner` -> target route. It tracks route history through `PostAuthNavigationObserver`, arms on the transition edge, shares `PostAuthNavigationGuard` with `PartnerScreen` to prevent in-flight/double navigation, skips when the resolved route is already current, and resolver errors use `ErrorHandler.handle` + `fallbackPostAuthRouteName` (never onboarding); repeated accepted events do not push duplicates. Direct entry to `AppRoutes.mainShell` is guarded by `MainShellEntryGuard` (main_shell_entry_guard.dart), which re-runs the same resolver before showing `MainShell`, redirecting incomplete onboarding and falling back without onboarding on resolver errors; it renders `MainShell` without navigating when the resolved target is already `/main`, so it cannot loop. The cancellation request from Profile is also forward: `pushReplacementNamed(AppRoutes.partner)` after `partnership_request_cancel` succeeds.
- Reverse: a `partnerships` realtime event refreshes `PartnerState` + `AuthState`; once the pair stops being active (cancellation requested or row deleted) `AuthState.hasPartner` turns false. `MainShell.build` schedules a `pushNamedAndRemoveUntil(AppRoutes.partner)` through `ErrorHandler.navigatorKey` only when `AuthState.isLoggedIn` is still true, and the callback rechecks `isLoggedIn`/`hasPartner` before navigating so a stale callback cannot redirect a logged-out user; `PartnerState` performs the same redirect (`_teleportIfEnded`, after both reads) when a known cancellation resolves to no partner, so it also works above pushed routes such as `ProfileScreen`. No dialog is shown. `PartnerScreen` then renders the cancellation card from `PartnerState.cancellation` (requester sees the waiting card; the partner can accept or decline). Revert, decline and lazy expiry restore the accepted pair and no redirect fires.
- Homepage cross-tab jumps use `MainShell.of(context)?.switchToTab(2|3|5)` (homepage_screen.dart) through `MainShellScope`.

---

## Logout navigation

- Single official path: `ProfileScreen._logout()` (`profile_screen.dart:106-109`) -> `LogoutUtils.showLogoutDialog` -> `LogoutUtils.performLogout` (logout_utils.dart:37-47): `await AuthState.logout()` then `ErrorHandler.navigatorKey.currentState?.pushNamedAndRemoveUntil(AppRoutes.login, (r)=>false)` - clears the whole stack. Navigation does not depend on the initiating screen's `BuildContext`, so it still runs if that screen is disposed during the teardown.
- Mandatory-force-update downloads the APK in-app from the non-dismissible dialog (no external browser or store launch), verifies its SHA-256 before the installer boundary, runs the Android install-permission/system-installer flow (localized Retry on denial/cancel/failure), and does not log out.
- Session-expiry "logout" (see Authentication-driven navigation) also navigates: the 401 maps to the reauth dialog, which redirects to `LoginScreen`.

---

## Navigation after account wipe

- `ProfileScreen._showWipeConfirmation()` (debug-only, `profile_screen.dart:151-193`): confirm dialog -> `RealtimeSyncService.suppress()` -> `ProfileState.wipeAppData()` (which wipes, clears its own cache, reloads the profile, and sets `profile_dataWiped`) -> clears the sibling feature states -> `rt.refreshChannel()`. The confirmation snackbar is shown by the state's listener.
- **No navigation**: the user stays on the current `ProfileScreen`/`MainShell`; the same session/partnership continues. (Wipe clears app data, not the account partnership.)

---

## Navigation after password change

- `ChangePasswordScreen` (change_password_screen.dart): reached via `/change-password` (`profile_relationship_section.dart:60`). On submit: validates inputs, reauthenticates with current password, invokes `AuthState.changePassword(...)`, shows success snackbar, and pops back to Profile.

---

## Required flow reconstruction

| # | Flow | Path | Status |
|---|---|---|---|
| 1 | Application startup | main() bootstrap -> SplashScreen -> init -> route by state | IMPLEMENTED |
| 2 | Authenticated user with partnership | Splash -> AuthState.init OK -> resolver -> `pushReplacement` (Onboarding when incomplete / MainShell when complete) | IMPLEMENTED |
| 3 | Authenticated user without partnership | Splash -> resolver -> `pushReplacement` PartnerScreen | IMPLEMENTED |
| 4 | Unauthenticated user | Splash -> init isLoggedIn false -> `pushReplacement` LoginScreen | IMPLEMENTED |
| 5 | Fresh registration | Register -> confirm-email dialog -> pop,pop -> Login | IMPLEMENTED (email verification mandatory) |
| 6 | Login success | Login -> resolver -> `pushReplacement` (Personal/Couple Onboarding / MainShell / PartnerScreen) | IMPLEMENTED |
| 7 | Invitation accept | PartnerScreen -> accept -> fetch -> resolver -> `pushReplacement` (Personal/Couple Onboarding / MainShell) | IMPLEMENTED |
| 8 | Notification tap (foreground/background) | tap -> payload on `onNotificationTap` -> `MainShellState` listener -> tab switch / route | IMPLEMENTED |
| 9 | Launch-from-notification | `getNotificationAppLaunchDetails` -> payload stream -> `MainShellState` listener -> tab switch | IMPLEMENTED |
| 10 | Logout (Profile button) | dialog -> AuthState.logout -> `pushAndRemoveUntil` LoginScreen | IMPLEMENTED |
| 11 | Session expiry (401, refresh failed) | onSessionExpired -> logout (state) -> GenericError(401) -> reauth dialog -> `pushNamedAndRemoveUntil('/login')` | IMPLEMENTED |
| 12 | Reauth-required error (authFail001/002/003/006 or "401") | ErrorHandler dialog -> `pushNamedAndRemoveUntil('/login')` | IMPLEMENTED |
| 13 | Forced update | Splash startup check (`checkVersionOnStartup`) -> root non-dismissible VPDialog blocking route replacement -> in-app streaming APK download -> SHA-256 verification -> Android permission/system installer (progress/retry) before post-auth navigation; transient startup failures retry on foreground resume | IMPLEMENTED (app-wide gate + dedupe, in-app download + hash gate + Android installer, foreground retry of failed startup checks; real-device E2E not yet executed) |
| 14 | Failed session restoration (no session) | init -> logout -> LoginScreen | IMPLEMENTED |
| 15 | Failed session restoration (network) | init partial -> still isLoggedIn -> PartnerScreen (possible mis-route + degraded UI) | IMPLEMENTED (edge behavior) |
| 16 | Partnership cancelled/ended at runtime | realtime status/DELETE -> refresh -> `MainShell`/`PartnerState` redirect -> PartnerScreen (cancellation card or ended state) | IMPLEMENTED |
| 17 | Account wipe | no navigation; stays in shell | IMPLEMENTED |
| 18 | Password change | submit form -> reauthenticate -> `changePassword` -> pop | IMPLEMENTED |

---

## Centralized navigation

**Centralized forward decision, imperative call sites.** `AuthNavigationUtils.determinePostAuthRouteName` is the single source of truth for the post-auth destination and is used by `SplashScreen`, `LoginScreen`, `ResetPasswordScreen`, the root `PostAuthNavigationCoordinator`, `MainShellEntryGuard` and every `PartnerScreen` completion path (invitation acceptance, existing-partner card tap, cancellation restore/decline). On a resolver error each caller reports through `ErrorHandler.handle` and navigates to `fallbackPostAuthRouteName` without routing to onboarding. `PostAuthNavigationGuard` serializes resolver/navigation attempts across `PartnerScreen` and the coordinator, and `PartnerScreen` also checks `ModalRoute.of(context)?.isCurrent` before and after awaiting the resolver so a disposed/backgrounded screen cannot navigate over a newer route. `MainShellEntryGuard` runs one-shot resolution when `/main` is mounted, renders `MainShell` when the target is `/main` or already current (no loop), and otherwise replaces `/main` with the resolved route. The reverse redirect lives in `MainShell` (`isLoggedIn && !hasPartner`) and `PartnerState._teleportIfEnded` (cancellation teleport through the global navigator).

There is no `NavigationService` and no router. The resolver explicitly fetches partnership and profile so a failed fetch propagates to the caller instead of silently routing to onboarding; the existing-partner card remains the self-heal path by re-running the resolver.

---

## Implementation status

| Component | Status |
|---|---|
| Root `MaterialApp` + navigator key | IMPLEMENTED |
| Named routes | IMPLEMENTED (`AppRoutes` + `MaterialApp.onGenerateRoute`) |
| Route arguments | IMPLEMENTED (`/drive/item` takes an integer; `/main` takes an optional initial tab) |
| Redirects | IMPLEMENTED (`AuthNavigationUtils` centralized post-auth decision; `MainShellEntryGuard` guards direct `/main` entry) |
| Deep links / App links | IMPLEMENTED (`justus://` custom scheme + Android App Links; Supabase `app_links`, Flutter's built-in handler disabled) |
| Notification-driven navigation | IMPLEMENTED (`NotificationService.onNotificationTap` -> `MainShell`) |
| Launch-from-notification navigation | IMPLEMENTED (`getNotificationAppLaunchDetails` + `getInitialMessage`) |
| Session-expiry redirect | IMPLEMENTED (401 -> reauth dialog -> `/login`) |
| Reauth dialog navigation | IMPLEMENTED |
| Partnership-driven navigation (forward) | IMPLEMENTED (local completion paths + root coordinator for online partner acceptance) |
| Partnership-driven navigation (reverse) | IMPLEMENTED (`MainShell` + `PartnerState` redirect to `PartnerScreen` on cancellation/loss) |
| Logout navigation | IMPLEMENTED |
| Wipe navigation | IMPLEMENTED (stays in shell) |
| Password-change navigation | IMPLEMENTED |
| Lazy tab building | IMPLEMENTED (widgets) |
| Lazy state creation | IMPLEMENTED (feature states Provider-lazy; loaded on demand by screens or realtime; signed-out startup creates none) |
| Tab switch-back reload | IMPLEMENTED (all seven tabs use `TabScreenMixin` — Homepage, Game, Mood, Bucket, Drive, Favorites, Profile; Profile switch-back calls `ProfileState.loadProfile()` within the 1-minute throttle) |
| Onboarding success navigation | IMPLEMENTED (`/onboarding/complete` shows `OnboardingCompleteScreen`; its three action cards open `MainShell` tabs 4/2/0) |
| Onboarding routes | IMPLEMENTED (`AppRoutes.onboardingProfile` -> `PersonalOnboardingScreen`, `onboardingCouple` -> `CoupleOnboardingScreen`, `onboardingComplete` -> `OnboardingCompleteScreen`) |
| MainShell entry guard | IMPLEMENTED (`MainShellEntryGuard` wraps `/main`, reuses `AuthNavigationUtils`, redirects incomplete onboarding, falls back without onboarding on errors, and avoids loops) |
| Forced-update dialog | IMPLEMENTED (root non-dismissible mandatory gate with duplicate-prompt suppression + transient startup failure retry on foreground resume + in-app APK download + SHA-256 gate + Android installer permission/launch flow; real-device E2E not yet executed) |

---

## Notes

- All main destination screens are pushed by name; the only `MaterialPageRoute` in `lib/` is the one `generateAppRoute` returns.
- The **only** navigation that originates outside widgets is `ErrorHandler._showReauthDialog`, the cancellation reverse teleport in `PartnerState`, the password-recovery push in `AuthState`, and logout (`LogoutUtils.performLogout`, through `ErrorHandler.navigatorKey` so it survives the caller's disposal) — all use `ErrorHandler.navigatorKey`. Feature state classes otherwise do not navigate - which is correct. The session-expiry path funnels into that same dialog: the synthetic `"401"` code is classified as `requiresReauth`, so `logout()` (state) is followed by the reauth dialog + redirect to `LoginScreen`.
- `CaptchaService.getCaptchaToken()` uses `ErrorHandler.navigatorKey.currentContext` to host the Turnstile (Managed-mode) dialog - a second core-layer consumer of the global navigator.
- `Flutter/test/app_routes_test.dart` covers the route table: a known name builds its real screen, an unknown name returns `null`, `/drive/item` requires an integer argument, and the three onboarding routes build their matching screens.
- `Flutter/test/post_auth_navigation_coordinator_test.dart` drives the real `PostAuthNavigationCoordinator`, `AuthState`/`PartnerState`/`ProfileState` and `PartnerScreen` on `/partner`: an accepted Realtime transition routes once to Personal/Couple Onboarding when incomplete and `MainShell` only when complete; repeated accepted events and in-flight resolves add no duplicate push; resolver fetch errors fall back without onboarding; local `PartnerScreen` acceptance with the coordinator mounted navigates only once.
- `Flutter/test/main_shell_entry_guard_test.dart` drives direct `/main` entry through `generateAppRoute`: logged out -> `LoginScreen`, no accepted partnership -> `PartnerScreen`, incomplete personal onboarding -> `PersonalOnboardingScreen`, incomplete own couple onboarding -> `CoupleOnboardingScreen`, complete onboarding -> `MainShell` with the requested `initialTab` and no replacement, and partnership/profile fetch errors -> fallback `MainShell` without onboarding.
- Recommendation if navigation is ever refactored: introduce a single `go_router` (or a `navigator` service) with auth/partner redirect rules as the single source of truth for "MainShell vs PartnerScreen vs LoginScreen", use `MainShellScope.of(context)` for tab switching, and keep the existing `onNotificationTap` subscription as the content-navigation entry point.