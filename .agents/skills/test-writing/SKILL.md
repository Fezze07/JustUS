---
name: test-writing
description: Rules for writing reliable JustUS tests that reproduce actual production behavior - real widgets, real state, real navigation, deterministic concurrency, lifecycle and teardown. Includes the Flutter widget-test hang fix (fake-async zone vs. real I/O, tester.runAsync, Completer gates, pumpAndSettle traps). Use when asked to write, add, rewrite or debug a test, reproduce a bug with a test, fix a hanging/timeouting test, or review test fidelity. Triggers on "write a test", "add a regression test", "rewrite this test", "the test hangs", "test times out", "pumpAndSettle never settles", "runAsync", "fake async", "Completer", "widget test", "flutter test", "backend test".
risk: unknown
source: local
version: "1.0"
tags: [testing, flutter, widget-test, async, fake-async, run-async, completer, navigation, lifecycle, backend, jest, regression]
---

# Test Writing Skill

How tests are written in this repo. Read this before writing, rewriting or debugging a test. The hang section (§3) is the one that costs hours when skipped.

## 1. Commands and layout

| Target | Command | Notes |
| :--- | :--- | :--- |
| Flutter widget/unit tests | `cd Flutter && flutter test test/<file>.dart` | Always run the **whole file**, see §3.1 and §3.3 |
| Flutter analyzer | `cd Flutter && flutter analyze test/<file>.dart` | Must be clean |
| Full Flutter suite | `cd Flutter && flutter test` | Run when a test touches a shared singleton or the app root |
| Backend (Jest + Supertest) | `cd Backend && npm test` | `npm run lint` if style-sensitive |
| Unified | `bash scripts/ci/test-all.sh` | Runs Backend, Flutter, `jscpd`, and optional SQL tests (`npm run validate`); see `.agents/skills/testing-implementation` |

Flutter tests live in `Flutter/test/` and import `package:justus/all_imports.dart` plus `test_helpers/*`. Backend tests live in `Backend/test/` and are colocated with the backend.

## 2. Core principle

**Behavioral fidelity: reproduce the production execution flow, not a simplified copy of it.**

A test that re-implements the production logic can pass while production is broken. A test that fakes the outcome of the operation it claims to verify proves nothing about that operation. Fake only the process boundary (network, disk, platform, third-party SDKs), and even then assert how production used it.

## 3. The recurring hang (read this first)

### 3.1 What actually happens

`testWidgets` runs the test body inside a **fake-async zone**. Timers are fake; they only advance when you call `tester.pump(...)`. Real asynchronous I/O — `dart:io` file/socket/process operations, disk-backed caches, and isolates — completes on the real async event loop outside the fake-async zone.

Flutter **platform-channel operations** are a distinct boundary: `flutter test` has no native host runner, so `tester.runAsync` is **not** a universal solution for platform channels. Mock platform channels at the messenger or plugin boundary using `TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger` (`setMockMethodCallHandler` / `setMockStreamHandler`, as in `installMockSecureStorage` and `installMockPathProvider`) or plugin platform fakes (`PlatformInterface.instance` such as `FakeFilePickerPlatform`, `SharedPreferences.setMockInitialValues`, `PackageInfo.setMockInitialValues`). Note that a mocked platform channel can still trigger real `dart:io` work downstream (for example, `installMockPathProvider` supplies a real temp directory path that `MediaCacheManager` then reads and writes on disk), which still requires a real async zone.

Two failure modes follow when real asynchronous I/O meets the fake-async zone.

**A. Awaiting real I/O from the fake zone deadlocks.**
The test `await`s a production future that is waiting on real asynchronous I/O (`dart:io`, disk operations, or isolates). Nothing pumps the fake zone while the test is suspended, so the continuation never runs and the test hangs until the suite timeout.

**B. A long-lived singleton is first touched inside the fake zone (the "second test hangs" bug).**
Libraries that cache futures in a process-wide object — such as `flutter_cache_manager`, where `CacheStore` owns `_cacheInfoRepository` (`_cacheInfoRepository = config.repo.open().then(...)`) and `JsonCacheInfoRepository` owns `_writeQueue` (`_writeQueue = _writeQueue.then((_) => _flushIfDirty())`) — bind callbacks chained inside the fake-async zone to that zone. If a test ends and tears down its fake-async zone while an underlying `dart:io` operation or chained future on `_cacheInfoRepository` or `_writeQueue` is still pending (or unable to complete across zone teardown), that future remains unresolved and poisons any `.then(...)` chain attached to it. Subsequent tests in the same process that await `_cacheInfoRepository` or enqueue onto `_writeQueue` on that singleton can then hang indefinitely (while tests that do not touch the poisoned future, or runs where the prior operation completed cleanly in a real async zone, do not necessarily hang). This is why the hang often appears only when the **whole file** runs, or only from a **later** logout/cache test, while an isolated `--plain-name` test passes.

In this repo the concrete offender is `AuthState.logout()` → `MediaCacheService().clear()` → `emptyCache()`. If an earlier logout is triggered inside the fake zone and leaves `CacheStore._cacheInfoRepository` (or `JsonCacheInfoRepository._writeQueue`) unresolved across zone teardown, a later test that logs out can hang permanently.

A second offender is `StorageService._saveJson` / `_saveJsonList` / `_getJson`, which run `compute()` on an isolate. `ProfileState.loadProfile()` assigns `_userProfile` and then awaits `StorageService.saveUserProfile()`; inside the fake zone that await never resumes, so `_partnerProfile` and the final coalesced `notifyListeners()` never arrive. `pumpAndSettle` still returns because no frame is scheduled — the test then reads a half-loaded state (e.g. profile user set, partner still null, UI not rebuilt). Treat this as failure mode A and drive it with the `runAsync` + `pump` loop, waiting on the rendered fact (the partner card / `find.text(...)`), not just the in-memory getter.

### 3.2 Symptoms

- The suite stops at the same test every run, with no error and no progress.
- A test passes with `--plain-name` but fails/hangs in the full file.
- `pumpAndSettle` throws "timed out" or the test hits the 10-minute timeout.
- Adding `await` before a teardown never returns; adding a longer delay does not help.
- Debug prints show every step of production logging except the first real-I/O step after `await`.

### 3.3 The fix

1. **Start the production operation that performs real I/O in a real async zone outside the fake-async zone**: call the triggering production entry point (or dispatch the user gesture that calls it) inside `tester.runAsync`. (For platform channels, install the appropriate `BinaryMessenger` handler or plugin mock first — `runAsync` alone will not supply missing native implementations.)
2. **Never `await` that whole future from the fake zone.** Drive it to the observable boundary with a pump loop that alternates `runAsync` (to let real I/O complete) and `pump` (to drain the fake zone and advance frames).
3. **Guard the await with a timeout** so a regression fails fast with a stack trace instead of hanging the suite.
4. **Wait for an observable fact, not a fixed delay**: a `Completer` completed by your gated fake, a `NavigatorObserver` callback, a recorded request. Fixed `pump` counts are only for settling animations after the fact.
5. **Run the whole test file** (and the suite when shared state is involved) to prove the singleton was not poisoned for later tests.

### 3.4 Canonical pattern

Gated fake at the external boundary:

```dart
class _GatedAuthRepository extends AuthRepository {
  final Completer<void> signOutStarted = Completer<void>();
  final Completer<void> signOutGate = Completer<void>();
  final List<String> revokedInstallationIds = [];

  @override
  Future<ResultWrapper<Map<String, dynamic>>> revokeInstallationId(
      String installationId) async {
    revokedInstallationIds.add(installationId);
    return const Success<Map<String, dynamic>>({'success': true});
  }

  @override
  Future<void> signOut() async {
    signOutStarted.complete();
    await signOutGate.future;
  }
}
```

Wait for real progress without hanging:

```dart
/// Yield to the real async event loop, then drain the fake zone / advance a frame.
Future<void> _yieldToRealAsync(WidgetTester tester) async {
  await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)));
  await tester.pump();
}

/// Pump until [done] returns true or [timeout] elapses.
///
/// Uses an explicit wall-clock bound (rather than a small fixed iteration
/// count such as 200 × 2 ms ≈ 400 ms, which can falsely fail on slow CI)
/// while still exiting as soon as the deterministic signal is observed.
Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  Duration timeout = const Duration(seconds: 5),
  String? reason,
}) async {
  final stopwatch = Stopwatch()..start();
  while (!done() && stopwatch.elapsed < timeout) {
    await _yieldToRealAsync(tester);
  }
  expect(done(), isTrue, reason: reason ?? 'Condition not met within $timeout');
}
```

Drive the real UI, start the teardown in the real async zone, gate it, then finish:

```dart
// 1. Real tree, real tab, real logout tile (no direct state mutation).
await tester.pumpWidget(_app(auth));
await _pumpFrames(tester);
await tester.tap(find.byTooltip('Profilo'));
await _pumpFrames(tester);
await tester.tap(find.text('DISCONNETTI SESSIONE'));
await _pumpFrames(tester);

// 2. The confirm tap starts AuthState.logout(); dispatch it inside runAsync
//    so the shared media cache runs in a real async zone outside the fake-async zone.
await tester.runAsync(() => tester.tap(find.text('Disconnetti')));
await tester.pump();

// 3. Wait for the gated boundary; assert the in-flight state.
await _pumpUntil(tester, () => repo.signOutStarted.isCompleted);
expect(repo.revokedInstallationIds, ['install-id']);
expect(auth.isLoggedIn, isTrue);

// 4. Release, then pump until the observer confirms Login was pushed.
repo.signOutGate.complete();
await _pumpUntil(tester, () => observer.loginPushed.isCompleted);
await _pumpFrames(tester);

// 5. Assert the outcome, including what must NOT have happened.
expect(find.byType(ProfileScreen), findsNothing);
expect(find.text('partner-route'), findsNothing);
expect(auth.isLoggedIn, isFalse);
```

When the test holds the teardown future itself, await it inside `runAsync` with a timeout guard so a regression fails fast instead of hanging the suite:

```dart
final context = tester.element(find.text('boot'));
late Future<void> logout;
await tester.runAsync(() async {
  logout = LogoutUtils.performLogout(context);
});
await _pumpUntil(tester, () => repo.signOutStarted.isCompleted);
// ...assert the gated in-flight state...
repo.signOutGate.complete();
await tester.runAsync(() => logout.timeout(const Duration(seconds: 5)));
await _pumpUntil(tester, () => observer.loginPushed.isCompleted);
```

Observe navigation instead of guessing frames:

```dart
class _LoginRouteObserver extends NavigatorObserver {
  final Completer<void> loginPushed = Completer<void>();

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route.settings.name == AppRoutes.login && !loginPushed.isCompleted) {
      loginPushed.complete();
    }
  }
}
// MaterialApp(navigatorKey: ErrorHandler.navigatorKey,
//            navigatorObservers: [observer], ...)
```

### 3.5 `runAsync` rules of thumb

- Never call `tester.pump`/`pumpAndSettle` inside `runAsync`; never nest `runAsync`.
- Keep the callback short. Use it to start a real-I/O operation or await one already running in the real async zone outside the fake-async zone.
- Only gestures that **start real asynchronous I/O** (`dart:io`, disk operations, isolates) need `runAsync`. Ordinary taps/typing stay in the fake zone followed by pumps.
- Do **not** use `tester.runAsync` as a substitute for mocking platform channels; use `TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger` handlers or plugin platform mocks.
- Prefer starting real I/O in a real async zone (via `tester.runAsync`) over adding a test-only reset API to production. If a `resetForTest()` hook already exists (`StorageService.resetForTest()`), use it; do not invent one just to dodge the zone problem.
- A `Future.delayed` used as an event-loop yield inside `runAsync` is fine. A `Future.delayed` used to "wait long enough" for a result is not - wait on the `Completer`/observer.

### 3.6 `pumpAndSettle` traps

`pumpAndSettle` never settles while any animation repeats. `HomepageScreen` has a pulse animation, so tests that mount `MainShell` cannot use it. Pump fixed frames instead:

```dart
Future<void> _pumpFrames(WidgetTester tester, [int frames = 6]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
```

Also never `pumpAndSettle` across a gated operation - it can never complete while the gate is closed.

### 3.7 Real loopback HTTP and the binding's `HttpOverrides`

`TestWidgetsFlutterBinding.ensureInitialized()` installs `_MockHttpOverrides`, so every `HttpClient` a test creates returns **400 without making a network request**. A plain `test()` that intentionally drives a real loopback `HttpServer` (for example to reproduce `flutter_cache_manager`'s in-flight download race) must turn that override off:

```dart
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // before the first MediaCacheService() use
  ...
}
```

Four gotchas:

- `HttpFileService` builds and keeps its `http.Client`/`HttpClient` in the `MediaCacheManager` constructor (`IOClient() : _inner = inner ?? HttpClient()`), so setting the override inside a test is too late once `setUp` has touched `MediaCacheService()`: the already-created client keeps returning 400. Set it at the top of `main()`, before any test or `setUp` builds the singleton.
- The real symptom is a **hang that looks unrelated**: the server request never arrives, so `await firstRequest.future` never completes and the test times out; the 400 surfaces only later as `HttpException: Invalid statusCode: 400`. Wrap the first-request `Completer` in a timeout so a regression fails with a stack instead of the suite timeout.
- Each Flutter test file runs in its own process/isolate, so clearing the global in one file does not un-mock HTTP for the rest. Never do this in production code or in `testWidgets` flow tests.
- Bind the server to a loopback ephemeral port (`HttpServer.bind(InternetAddress.loopbackIPv4, 0)`) and hold the first response open with a `Completer`; release it with `complete()`, never `Future.delayed`. Assert an observable fact such as the number of requests the server received.

## 4. Rules

### Flow fidelity

1. **Follow the production flow.** Invoke the same public entry points production does: real widgets, real gestures (`tap`, `enterText`), real state classes, real router/route table, real navigation. Do not manually call `fetch`, `load`, `init`, lifecycle callbacks (such as `didChangeAppLifecycleState()`), or state transitions that production is responsible for.
2. **Direct calls are allowed only for production entry points as a last resort** when a UI path is impractical (e.g. `LogoutUtils.performLogout(context)` from a boot route), and the test must still go through the real implementation. Never re-implement the logic in the test.
3. **Keep implementation real.** Use the actual production classes and business logic. Fake only external boundaries: Supabase, Firebase, HTTP, disk/platform channels, third-party SDKs.
4. **No artificial preparation.** Do not pre-populate state, invoke lifecycle callbacks by hand, or add test-only callbacks to compensate for missing production behavior. Every setup action must be genuinely necessary; if production should trigger it, make production trigger it and let the test fail otherwise. When testing lifecycle registration, dispatch lifecycle events through Flutter's binding (`tester.binding.handleAppLifecycleStateChanged(...)`) followed by `await tester.pump()` instead of calling `didChangeAppLifecycleState()` directly.

### Isolation and fakes

5. **Strict test doubles.** A Dart fake that `extends` a concrete class inherits its real methods - an unoverridden method can hit the network. Override every method the flow can reach, return deterministic values, and make unexpected invocations throw (`UnimplementedError`) instead of silently succeeding. Never accept missing, duplicate or out-of-order calls.
6. **Record the boundary.** Record calls, arguments, counts and order, and assert them. This is how fidelity is proven when the double is in the path.
7. **Reset shared state.** Call the existing reset hooks in `setUp` (`installMockSecureStorage`, `installMockPathProvider`, `SharedPreferences.setMockInitialValues({})`, `StorageService.resetForTest()`, `PartnershipRepository.clearPartnershipCache()`) and undo overrides in `tearDown` (e.g. `InstallationIdService.installationIdOverride = null`).

### Async determinism

8. **Use `Completer` for control, not delays.** Gate the request/teardown boundary with a `Completer`; assert the intermediate state while it is held; release it explicitly. Never use `Future.delayed` as a synchronization mechanism.
9. **Start real I/O in a real async zone outside the fake-async zone** (§3) whenever production performs `dart:io`, disk operations, or isolate work (including via singletons like `MediaCacheManager`). Mock platform channels with `BinaryMessenger` handlers or plugin mocks rather than relying on `runAsync`.
10. **Wait on facts.** Loop on a `Completer`/observer/recorded call with an explicit timeout bound (`_pumpUntil`) and assert completion. Fixed frame counts are for animation settling only.
11. **Guard long awaits with a timeout** so a bug becomes a fast, diagnosable failure instead of a suite hang.

### Lifecycle and navigation

12. **Test real UI behavior.** For navigation, teardown and screen initialization, mount the real widgets from the real route table and drive real interactions.
13. **Assert the final route stack**, not just visible text: use a `NavigatorObserver` to know that Login was actually pushed, and assert the screens that must be gone.
14. **Verify forbidden operations.** Explicitly assert that unexpected calls did not happen, especially after logout, disposal, cancellation or invalidation (e.g. no Partner redirect, no request after cancel).
15. **Protect state integrity.** Verify late responses cannot restore stale state or leak into the next session (e.g. release a gate after logout and assert the session stays cleared).

### Regression discipline

16. **Reproduce first.** For a bug fix, write the test so it fails on the current code for the intended reason, then fix production and watch it pass. If the red state cannot be observed, say why in the status line.
17. **Add assertions, never weaken them.** Do not delete or loosen existing assertions to make a change pass. If one is wrong, replace it with a stronger true one and say so.
18. **Run the file, then the suite.** A test that isolates cleanly can still poison shared singletons. The full-file run is the minimum; the suite is the backstop for root-level state.
19. **Do not modify test setup to hide incorrect production behavior.** If production skips an operation, orders it wrong or performs an unexpected one, the test must fail.

## 5. Flutter checklist

- `TestWidgetsFlutterBinding.ensureInitialized()` in `main`.
- Real `MaterialApp` with `navigatorKey: ErrorHandler.navigatorKey`, real localized strings (`Locale('it')` in this repo), real route table.
- Provider graph carries the real `AuthState`/`PartnerState`; feature states may be no-op stubs only when the flow does not touch them - state that in the test.
- `_useLargeSurface(tester)` for wide layouts, with `addTearDown(tester.view.resetPhysicalSize)` and `resetDevicePixelRatio`.
- `PackageInfo.setMockInitialValues(...)` before pumping a tree that reads it.
- Use ARB text (`context.loc...`, e.g. `DISCONNETTI SESSIONE`, `Disconnetti`) - hardcoded strings that drift from the ARB are a test bug.
- Plain `test()` + real loopback HTTP: set `HttpOverrides.global = null` at the top of `main()` **before** the first `MediaCacheService()`/`MediaCacheManager` use, or the binding's mock client returns 400 for every request (see §3.7).
- Run `flutter analyze` before `flutter test`.

## 6. Backend checklist (Jest + Supertest)

- Mount the real Express handler/route; mock only external modules (`Supabase`, `r2Service`, Firebase) with `jest.mock`.
- Return deterministic fixtures; assert status, body and the mocked module's call arguments/order.
- `await` the real request promise; no `setTimeout`/sleep. Reset modules and in-memory state in `beforeEach`.
- Run `cd Backend && npm test` (it lints first).

## 7. Anti-patterns

| Anti-pattern | Why it hides bugs | Do instead |
| :--- | :--- | :--- |
| `state.switchToTab(6)` / direct state mutation instead of tapping | Skips the real callback the bug lives in | Tap the real nav item/tile |
| Calling `fetch`/`load`/`init` from the test | Production may never call it | Let the screen/product flow trigger it |
| `await Future.delayed(...)` to "wait" | Flaky or slow; hides ordering bugs | Gate with `Completer`, wait on the recorded fact |
| `pumpAndSettle` with repeating animations | Never settles; 10-minute timeout | Fixed `_pumpFrames` |
| Toggling `isLoggedIn` to simulate logout | Tests a fake transition, not `AuthState.logout()` | Gated fake repo + real `logout()` |
| Awaiting real-I/O teardown from the fake zone | Deadlocks (§3) | `runAsync` start + pump loop + timeout |
| `pumpAndSettle` after a flow that persists through `StorageService` `compute()` | State stops after the in-memory assignment; `pumpAndSettle` returns with no frame scheduled and the UI half-loaded | `_pumpUntil` on the rendered fact (`runAsync` + `pump`), then assert the state |
| Reading `find.text('login-route')` after arbitrary frames | Passes/fails on timing, not navigation | `NavigatorObserver` + `Completer` |
| Fake silently returning `null` for unexpected calls | Production misuse goes unnoticed | Throw `UnimplementedError` |
| Calling `didChangeAppLifecycleState()` directly | Bypasses `WidgetsBinding` observer registration; passes even if `addObserver` is missing | `tester.binding.handleAppLifecycleStateChanged(...)` + `pump()` |
| Wrapping platform-channel calls in `runAsync` without mocks | `flutter test` has no native host; channels still fail or return null | `BinaryMessenger` handler or plugin platform mock |
| Expecting real HTTP under `flutter_test`'s default `HttpOverrides` | The binding returns 400 for every request and the test hangs waiting for a request the server never receives | For intentional loopback tests (plain `test()`, not `testWidgets`) set `HttpOverrides.global = null` at the top of `main()` before the singleton builds its `HttpClient`; otherwise mock the HTTP boundary (§3.7) |
| Running only `--plain-name` | Misses cross-test singleton poisoning | Run the whole file and the suite |

## 8. Final requirement

When production fails to invoke a required operation, performs operations in the wrong order, or allows an unexpected operation, the test must expose that failure.

**Never modify the test setup to make incorrect production behavior appear correct.**
