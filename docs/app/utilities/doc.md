# Shared Flutter Utilities Layer Technical Analysis

## Overview

The shared Flutter utilities layer of JustUS provides core foundational abstractions, mixins, extensions, visual feedback helpers, and low-level HTTP/logging utilities. This document contains a reverse-engineering analysis of the utilities layer in accordance with current implementation evidence.

The utilities covered include:
* **BaseState** ([`base_state.dart`](file:///f:/JustUS/Flutter/lib/shared/utils/state/base_state.dart))
* **MediaPickerService** ([`media_picker_service.dart`](file:///f:/JustUS/Flutter/lib/shared/utils/ui/media_picker_service.dart))
* **LogoutUtils** ([`logout_utils.dart`](file:///f:/JustUS/Flutter/lib/shared/utils/auth/logout_utils.dart))
* **Validators** ([`validators.dart`](file:///f:/JustUS/Flutter/lib/shared/utils/ui/validators.dart))
* **DialogUtils** ([`dialog_utils.dart`](file:///f:/JustUS/Flutter/lib/shared/utils/ui/dialog_utils.dart))
* **ResultWrapper & ResultWrapperExtensions** ([`result_wrapper.dart`](file:///f:/JustUS/Flutter/lib/core/network/result_wrapper.dart), [`result_extensions.dart`](file:///f:/JustUS/Flutter/lib/shared/utils/extensions/result_extensions.dart))
* **Supabase Query Extensions** ([`supabase_query_extensions.dart`](file:///f:/JustUS/Flutter/lib/shared/utils/extensions/supabase_query_extensions.dart))
* **AppDateUtils** ([`app_date_utils.dart`](file:///f:/JustUS/Flutter/lib/shared/utils/date/app_date_utils.dart))
* **TabScreen, TabScreenMixin & TabIndexNotifier** ([`tab_screen.dart`](file:///f:/JustUS/Flutter/lib/shared/widgets/tab_screen.dart))
* **ANSI Logger (AnsiLogger)** ([`ansi_logger.dart`](file:///f:/JustUS/Flutter/lib/core/utils/ansi_logger.dart))
* **LoggingHttpClient** ([`logging_http_client.dart`](file:///f:/JustUS/Flutter/lib/core/network/logging_http_client.dart))

---

## Technical Analysis of Utilities

### 1. BaseState

* **Responsibility**: Abstract base class for feature state providers extending `ChangeNotifier`. Manages `isLoading` flags, state messages, post-frame notification coalescing, safe async action execution (`runSafe`), cache/network change detection loading, and `ResultWrapper` handling.
* **API**:
  - `bool get isLoading`
  - `String? get message`
  - `void notifyListeners()` (Overridden to coalesce notifications via `WidgetsBinding.instance.addPostFrameCallback`; the state also calls `scheduleFrame`, so the frame that delivers the notification is always requested)
  - `void setLoading(bool value)`
  - `void setMessage(String? value)` / `void clearMessage()`
  - `Future<void> loadWithChangeDetection({required loadFromCache, required hasChanges, required fetchFromNetwork})`
  - `Future<void> handleResult<T>(ResultWrapper<T> result, {onSuccess, notifyOnSuccess})`
  - `Future<bool> runSafe(Future<void> Function() action, {bool showLoading = true})`
* **Dependencies**: `flutter/widgets.dart`, `ChangeNotifier`, `ErrorHandler`, `ResultWrapper`, `AppError`.
* **Callers**: Injected/extended by state classes across features: `AuthState`, `ProfileState`, `PartnerState`, `MoodState`, `HomepageState`, `GameState`, `DriveState`, `BucketState`.
* **Expected Usage**: Feature providers extend `BaseState` to gain consistent loading flags and error wrapper handlers without duplicating state management boilerplate.
* **Companion mixin — `StateMessageListener<T extends BaseState, W extends StatefulWidget> on State<W>`** (same file): renders the owning state's `message` via `ErrorHandler.showSnackBar` and then clears it (or `showPendingMessage()` synchronously when a screen must drain it before a `pop`). It resolves the state once after the first frame and caches it, because a `context.read` from `dispose()` is unsafe; the screens that own a message-bearing state (Game/Mood/Drive/DriveItem/Bucket/Profile/Homepage/Partner) mix it in and override `messageSource`, and `AuthMessageHost` (`main.dart`) uses it globally for the shared `AuthState`. See `docs/app/state-management/doc.md`.
* **Error Behavior**: Catch-all handling inside `runSafe` forwards caught errors to `ErrorHandler.handle(e, stackTrace: st)`. `handleResult` forwards generic or network errors directly to `ErrorHandler`.
* **Lifecycle Assumptions**: Expects `WidgetsBinding.instance` to be active when `notifyListeners()` is invoked. Post-frame callback ensures UI rebuilds do not trigger during active layout/build phase.

---

### 2. MediaPickerService

* **Responsibility**: Wraps `image_picker` package to provide simple camera, gallery and video selection helpers and a pre-styled modal bottom sheet. Callers that need images only (the profile avatar) hide the video/audio/PDF tiles.
* **API**:
  - `static Future<XFile?> showPickerSheet(BuildContext context, {bool imagesOnly = false, double? maxWidth, double? maxHeight})`
* **Dependencies**: `image_picker`, `file_picker`, `flutter/material.dart`, `VPSheet`, `VpWidgets`, `context.palette`, `context.loc`, `MediaService.inferMimeFromPath`.
* **Callers**: Used in `DriveScreen` ([`drive_screen.dart:70`](file:///f:/JustUS/Flutter/lib/features/drive/screens/drive_screen.dart#L70), all five sources) and `ProfileScreen` ([`profile_screen.dart:85`](file:///f:/JustUS/Flutter/lib/features/settings/screens/profile_screen.dart#L85), passing `imagesOnly: true` with `maxWidth`/`maxHeight` of 512).
* **Expected Usage**: Prompt users with camera/gallery/video choice for uploading assets (e.g. drive items or profile pictures); pass `imagesOnly` for surfaces whose upload endpoint accepts images only.
* **Error Behavior**: Returns `null` if the user cancels or if camera/gallery access fails/denied without internal exception handling. Files with an unknown extension are returned with a null MIME type, and `DriveScreen` rejects them with `drive_unsupportedFile`.
* **Lifecycle Assumptions**: Checks `context.mounted` before dismissing `Navigator.pop(context)` inside bottom sheet tiles.

---

### 3. LogoutUtils

* **Responsibility**: Utility class providing a standardized confirm dialog for logging out and executing auth session tear-down and navigation to `LoginScreen`.
* **API**:
  - `static void showLogoutDialog(BuildContext context, VoidCallback onConfirm)`
  - `static Future<void> performLogout(BuildContext context)`
* **Dependencies**: `flutter/material.dart`, `provider`, `AuthState`, `ErrorHandler`, `LoginScreen`, `VPDialog`, `context.loc`.
* **Callers**: `ProfileScreen` ([`profile_screen.dart:106`](file:///f:/JustUS/Flutter/lib/features/settings/screens/profile_screen.dart#L106)) and `PartnerScreen` ([`partner_screen.dart:168`](file:///f:/JustUS/Flutter/lib/features/partnership/screens/partner_screen.dart#L168)).
* **Expected Usage**: Call `showLogoutDialog` on UI logout tap, passing `() => LogoutUtils.performLogout(context)` as `onConfirm`.
* **Error Behavior**: Assumes `authState.logout()` succeeds gracefully.
* **Lifecycle Assumptions**: After `await authState.logout()` the stack is replaced through `ErrorHandler.navigatorKey.currentState`, not the caller's `BuildContext`; logout navigation therefore still happens if the initiating screen is disposed during the teardown.

---

### 4. Validators

* **Responsibility**: Provides input validation logic for user authentication forms (email syntax, password complexity requirements, and generic required field checks).
* **API**:
  - `static String? validateEmail(BuildContext context, String? email)`
  - `static String? validatePassword(BuildContext context, String? password)`
  - `static String? validateRequired(BuildContext context, String? value, String fieldName)`
* **Dependencies**: `flutter/widgets.dart`, `context.loc` (Localization).
* **Callers**: `RegisterScreen` ([`register_screen.dart:77-84`](file:///f:/JustUS/Flutter/lib/features/auth/screens/register_screen.dart#L77-L84)) and `LoginScreen` ([`login_screen.dart:92-94`](file:///f:/JustUS/Flutter/lib/features/auth/screens/login_screen.dart#L92-L94)).
* **Expected Usage**: Passed to standard Flutter form fields or called manually prior to auth submission. Returns localized error string or `null` if valid.
* **Error Behavior**: Returns localized validation message when regex match or length constraints fail.
* **Lifecycle Assumptions**: Requires valid `BuildContext` with `LocalizationExtensions` active.

---

### 5. ErrorHandler (feedback)

* **Responsibility**: The app's single non-blocking feedback channel. `showSnackBar` displays a floating toast via a raw `OverlayEntry` inserted on the root Navigator's overlay; `ErrorHandler.handle` routes exceptions to a toast / error dialog / reauth dialog by severity. `handleGlobal` is the only Sentry capture path and returns nothing, but forwards the capture's `Future<SentryId?>` to the error dialog (see `UserFeedbackDialog`).
* **API**:
  - `static void showSnackBar(BuildContext? context, String message, {bool isError = false, Color? backgroundColor})`
  - `static void handle(Object error, {BuildContext? context, StackTrace? stackTrace, bool showUI = true})`
* **Dependencies**: `flutter/material.dart`, `flutter/scheduler.dart` (`schedulerPhase` build guard), `flutter/foundation.dart` (`kDebugMode`), `context.palette`/`AppRadius`, `context.loc`.
* **Callers**: every non-blocking feedback site — `ProfileScreen`, `LocalizationScreen`, `PartnerInviteDialog`, `PartnerScreen`, `HomepageScreen`, `RegisterScreen`, `LoginScreen`, `ChangePasswordScreen`, `ResetPasswordScreen`, `UpdateService`.
* **Expected Usage**: Show ephemeral success/info notifications, or non-dismissible debug error toasts.
* **Error Behavior**: `isError = true` paints `context.palette.dangerSurface`; otherwise `context.palette.surfaceElevated`, or `backgroundColor` when supplied. In `kDebugMode` with `isError = true` the toast persists until the user dismisses it; every other case auto-removes after 4 seconds.
* **Lifecycle Assumptions**: A previously shown toast is removed before a new one is inserted. Because the overlay lives on the root Navigator, a toast survives the pop of the route that raised it; an unmounted caller context falls back to a mounted `navigatorKey.currentContext`, and with no mounted context the error is only logged. UI presentation invoked during frame phases is deferred post-frame, and `ErrorHandler` never throws from UI dispatch. This replaces the old per-`Scaffold` `ScaffoldMessenger` path, including its `await route.completed` Hero-tag workaround.

---

### 6. DialogUtils

* **Responsibility**: Helper class to present standardized modal dialogs (`ErrorDialog`, `PartnerInviteDialog` and `PartnerInviteEmailDialog`).
* **API**:
  - `static void showError(BuildContext context, String message, {String? details, String? errorCode, Future<SentryId?>? eventId})`
  - `static void showPartnerInvite(BuildContext context)`
  - `static void showPartnerInviteEmail(BuildContext context)`
* **Dependencies**: `flutter/material.dart`, `ErrorDialog`, `PartnerInviteDialog`, `PartnerInviteEmailDialog`.
* **Callers**:
  - `showError` called by `ErrorHandler._showErrorDialog` ([`error_handler.dart:333`](file:///f:/JustUS/Flutter/lib/core/error_handling/error_handler.dart#L333)).
  - `showPartnerInvite` called by `PartnerScreen` ([`partner_screen.dart:129`](file:///f:/JustUS/Flutter/lib/features/partnership/screens/partner_screen.dart#L129)).
  - `showPartnerInviteEmail` called by `PartnerScreen` (the "Il tuo partner non ha ancora JustUS? Invia un invito." entry point).
* **Expected Usage**: Invoke dialog popups cleanly without having to instantiate `showDialog` boilerplate in screens.
* **Error Behavior**: Uses `unawaited(showDialog(...))` to non-block execution flow.
* **Lifecycle Assumptions**: Assumes `BuildContext` remains valid during dialog presentation call.

---

### 7. ResultWrapper & ResultWrapperExtensions

* **Responsibility**: Sealed class hierarchy (`ResultWrapper<T>`) representing API/repository operation outcomes (`Success`, `GenericError`, `NetworkError`), along with extension methods for functional mapping, safe unwrapping, and pattern-matched handling.
* **API**:
  - Sealed types: `Success<T>`, `GenericError<T>`, `NetworkError<T>`
  - Extension getters: `bool get isSuccess`, `bool get isError`, `T? get valueOrNull`
  - Functional methods: `ResultWrapper<R> map<R>(R Function(T value) transform)`
  - Consumer handlers: `void handle(...)`, `Future<void> handleAsync(...)`
* **Dependencies**: `ErrorHandler`, `AppError`.
* **Callers**: All repositories (`UserRepository`, `PartnershipRepository`, `MissYouRepository`, `MoodRepository`, `DriveRepository`, `GameRepository`, `BucketRepository`, `AuthRepository`) and state objects (`ProfileState`, `BaseState`).
* **Expected Usage**: Standardized return type for asynchronous remote data operations preventing unhandled exception bubbling.
* **Error Behavior**: In `map()`, if `transform(value)` throws an exception, it is caught and wrapped into a `GenericError<R>`. In `handle()` / `handleAsync()`, unhandled generic errors fall back to `ErrorHandler.handle(this)` and network errors to `ErrorHandler.handle(AppError.network())`.
* **Lifecycle Assumptions**: Pure data contracts and stateless functional extension transformations.

---

### 8. Supabase Query Extensions

* **Responsibility**: Extension methods on Supabase Postgrest query builders (`PostgrestFilterBuilder` and `PostgrestTransformBuilder`) to simplify conditional filtering (`maybeFilterIn`) and typed result conversions (`toList`).
* **API**:
  - `PostgrestFilterBuilder<T> maybeFilterIn(String column, List<Object> values)`
  - `Future<List<Map<String, dynamic>>> toList()`
* **Dependencies**: `supabase_flutter` (`PostgrestFilterBuilder`, `PostgrestTransformBuilder`).
* **Callers**: `MoodRepository` (`maybeFilterIn`), `DriveRepository` (`toList`), `BucketRepository` (`toList`).
* **Expected Usage**: Avoid appending query clauses when the value list is empty, and streamline casting Postgrest response lists to `List<Map<String, dynamic>>`.
* **Error Behavior**: `toList()` casts dynamic list results to `List<Map<String, dynamic>>` which may throw a `TypeError` if database output structure differs.
* **Lifecycle Assumptions**: Extensions operate directly on active Postgrest query builder instances.

---

### 9. AppDateUtils

* **Responsibility**: Provides formatting and date difference computation utilities across the application.
* **API**:
  - `static int daysBetween(DateTime from, DateTime to)`
  - `static int daysSince(DateTime date)`
  - `static DateTime? tryParse(String? dateString)`
  - `static String formatToYMD(DateTime date)`
* **Dependencies**: Standard Dart library (`DateTime`).
* **Callers**: `PartnershipRepository`, `partnership_models.dart`, `MoodScreen`, `HomepageScreen`.
* **Expected Usage**: Date string parsing and calculating days elapsed for anniversary counters or daily streaks.
* **Error Behavior**: `tryParse` returns `null` for null or empty strings, or invalid ISO date strings.
* **Lifecycle Assumptions**: Pure stateless utility functions.

---

### 10. TabScreen, TabScreenMixin & TabIndexNotifier

* **Responsibility**: Foundational state-management widgets and mixins for root tab navigation screens (`MainShell`). Tracks active tab index and automatically triggers lazy data reloads when switching tabs.
* **API**:
  - `class TabIndexNotifier extends ChangeNotifier`: Exposes `int get index` and `set index(int value)`.
  - `abstract class TabScreen extends StatefulWidget`: Standard tab widget taking `int tabIndex` and `TabIndexNotifier tabNotifier`.
  - `mixin TabScreenMixin<T extends TabScreen> on State<T>`: Implements lifecycle listener on `tabNotifier` and calls abstract `Future<void> loadData({bool force = false})`.
* **Dependencies**: `flutter/widgets.dart`.
* **Callers**: Implemented by all main application tab screens: `HomepageScreen`, `GameScreen`, `MoodScreen`, `BucketListScreen`, `DriveScreen`, `FavoritesScreen` and `ProfileScreen`, and managed by `MainShell` ([`main_shell.dart:15`](file:///f:/JustUS/Flutter/lib/features/home/screens/main_shell.dart#L15)).
* **Expected Usage**: Extend `TabScreen` and mixin `TabScreenMixin` on screen state to ensure data loads on initial view and refreshes automatically whenever the tab becomes active.
* **Error Behavior**: Uses `unawaited(loadData())` inside `_tryLoadData()`. Any exception in `loadData()` must be handled within the implementing screen's state.
* **Lifecycle Assumptions**: Adds listener in `initState` and removes listener in `dispose`. Triggers initial post-frame load via `WidgetsBinding.instance.addPostFrameCallback`.

---

### 11. ANSI Logger (AnsiLogger)

* **Responsibility**: Colorized terminal output formatting utility using standard ANSI escape codes for developer debugging in Dart CLI / Flutter console.
* **API**:
  - Color constants (`reset`, `red`, `green`, `yellow`, `blue`, `purple`, `cyan`, `white`, `pink`, `orange`)
  - `static void log(String message, {required String color, String? tag})`
  - Specialized loggers: `auth()`, `api()`, `supabase()`, `realtime()`, `notification()`, `error()`
* **Dependencies**: `flutter/foundation.dart` (`kDebugMode`).
* **Callers**: Used globally throughout the codebase (`Main`, `AuthState`, `PartnerScreen`, `CaptchaService`, `RealtimeSyncService`, `LoggingHttpClient`, `UpdateService`, etc.).
* **Expected Usage**: Replace plain `print()` statements with categorized and colored log messages.
* **Error Behavior**: Silent execution. Suppressed automatically when `kDebugMode` is `false`.
* **Lifecycle Assumptions**: Pure utility class operating synchronously.

---

### 12. LoggingHttpClient

* **Responsibility**: Custom HTTP client interceptor extending `http.BaseClient`. Inspects outgoing requests, formats route endpoints (with special parsing for Supabase REST, RPC, Auth, and Storage URLs), logs execution duration through `AnsiLogger`, and emits one privacy-safe Sentry HTTP performance span per request (time-to-response-headers; see [HTTP Performance Spans](file:///f:/JustUS/docs/app/architecture/doc.md#http-performance-spans-sentry)).
* **API**:
  - `LoggingHttpClient(http.Client inner, {required String tag, HttpTelemetry? telemetry})`
  - `Future<http.StreamedResponse> send(http.BaseRequest request)` (Overridden)
* **Dependencies**: `package:http/http.dart`, `sentry_flutter` (streaming spans and attributes), `AnsiLogger`. `HttpTelemetry`/`HttpTelemetrySpan` are the testable telemetry seam; the default implementation wraps Sentry.
* **Callers**: Instantiated in `SupabaseService` (`supabase_service.dart`) and `ApiService` (`api_service.dart`), each wrapping the shared `AppHttpClient.shared` inner `http.Client` unless a test injects its own client; `MediaService`, `_R2FileService` and `ApkDownloader` use `AppHttpClient.shared` directly.
* **Expected Usage**: Wraps underlying `http.Client` to provide visibility into network activity; recorded span data is limited to `service.category`, `http.request.method`, normalized `http.route`, `http.response.status_code`, `http.time_to_headers_ms` and `http.outcome`. Raw URLs, query strings, headers, bodies, tokens, keys, signed URLs, path identifiers, formatted request descriptions and exception messages are never attached.
* **Error Behavior**: Catches network exceptions during `_inner.send()`, logs failure duration and exception details via `AnsiLogger.error()`, marks the span `error` with outcome `internal_error`, and rethrows the caught error unchanged. HTTP responses with status >= 400 are marked `error` with outcome `http_error`. Sentry span creation, attribute/status recording and ending failures are logged via `AnsiLogger.error()` and isolated independently, so the request runs exactly once and its response or original exception is preserved even when telemetry is broken.
* **Lifecycle Assumptions**: Delegates actual transport execution to inner `http.Client`; the span ends when response headers arrive and does not cover response-body consumption.

---

## Architectural Notes & Analysis

### Duplicated Utility Logic Across Application

1. **Date Formatting Utilities**:
   - `AppDateUtils.formatToYMD` provides simple `YYYY-MM-DD` formatting.
   - However, multiple widgets (e.g. `MoodScreen`, `DriveItemScreen`) perform ad-hoc `DateTime` string formatting or manual parsing without relying on `AppDateUtils`.

---

### Utilities Violating Single Responsibility Principle (SRP) / Overly Broad

1. **BaseState**:
   - `BaseState` handles UI loading flags (`isLoading`), message storage (`message`), post-frame notification coalescing (`notifyListeners`), change-detection cache execution (`loadWithChangeDetection`), result mapping (`handleResult`), and safe action execution (`runSafe`). Message *display* is delegated to the `StateMessageListener` mixin rather than baked into the class.
   - *Note*: `BaseState` mixes UI notification optimization with network cache strategy and result handling, making it a heavy base class for every state provider in the application.

2. **ErrorHandler**:
   - `ErrorHandler` mixes error normalization/logging with three UI surfaces (toast, error dialog, reauth dialog). The reauth dialog in particular is a navigation concern (it force-pushes `/login`) living inside a class named for error handling.

---

### Unused / Partially Unused Utilities

*No active unused utilities.*

---

## Utility Evaluation Summary Table

| Utility | Location | Status | Key Notes |
| :--- | :--- | :--- | :--- |
| **BaseState** | `shared/utils/state/base_state.dart` | IMPLEMENTED | Combines notification throttling, result handling, and cache fetching logic into a single base class; the companion `StateMessageListener` mixin renders `message` to a snackbar. |
| **MediaPickerService** | `shared/utils/ui/media_picker_service.dart` | IMPLEMENTED | Shared by `DriveScreen` (camera/gallery/video/audio/PDF) and `ProfileScreen` (`imagesOnly: true`, 512px cap); `imagesOnly` hides the video, audio and PDF tiles. |
| **LogoutUtils** | `shared/utils/auth/logout_utils.dart` | IMPLEMENTED | Clean utility used consistently across `ProfileScreen` and `PartnerScreen`. |
| **Validators** | `shared/utils/ui/validators.dart` | IMPLEMENTED | Used in login and registration screens. Safe regex validation. |
| **DialogUtils** | `shared/utils/ui/dialog_utils.dart` | IMPLEMENTED | Clean wrapper around error and invite dialogs. |
| **ResultWrapper & Extensions** | `core/network/result_wrapper.dart`, `shared/utils/extensions/result_extensions.dart` | IMPLEMENTED | Robust functional error handling pattern used throughout repositories. |
| **Supabase Query Extensions** | `shared/utils/extensions/supabase_query_extensions.dart` | IMPLEMENTED | Provides query building helpers (`maybeFilterIn`, `toList`). |
| **AppDateUtils** | `shared/utils/date/app_date_utils.dart` | IMPLEMENTED | Pure static helpers; some date formatting remains duplicated in feature screens. |
| **TabScreen / TabScreenMixin** | `shared/widgets/tab_screen.dart` | IMPLEMENTED | Used by all seven tab screens — Homepage, Game, Mood, Bucket, Drive, Favorites and Profile — for activation-based loading and switch-back reloads. |
| **AnsiLogger** | `core/utils/ansi_logger.dart` | IMPLEMENTED | Widely used across network, auth, and realtime components; disabled in release builds. |
| **LoggingHttpClient** | `core/network/logging_http_client.dart` | IMPLEMENTED | Injected in `SupabaseService` and `ApiService` over the shared `AppHttpClient.shared` transport with Supabase endpoint parsing; logs locally via `AnsiLogger` and emits privacy-safe Sentry HTTP spans (time-to-response-headers). |

