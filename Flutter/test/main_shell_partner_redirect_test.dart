import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';

// Logout must be driven through the real
// ProfileScreen controls and the production AuthState teardown, and the shell
// must revalidate the session so logout always ends on Login.
class _GatedAuthRepository extends AuthRepository {
  final Completer<void> signOutStarted = Completer<void>();
  final Completer<void> signOutGate = Completer<void>();
  final List<String> revokedInstallationIds = [];
  bool signedOut = false;

  @override
  Future<ResultWrapper<Map<String, dynamic>>> revokeInstallationId(
      String installationId) async {
    revokedInstallationIds.add(installationId);
    return const Success<Map<String, dynamic>>({'success': true});
  }

  @override
  Future<void> signOut() async {
    signedOut = true;
    signOutStarted.complete();
    await signOutGate.future;
  }
}

class _NoopProfileState extends ProfileState {
  @override
  Future<void> loadProfile({bool force = false}) async {}

  @override
  User? get userProfile => User(id: 1, displayName: 'Me');

  @override
  String get coupleEmojis => '💜';
}

class _NoopHomepageState extends HomepageState {
  @override
  Future<void> init() async {}
}

class _NoopMoodState extends MoodState {
  @override
  Future<void> initHome() async {}
}

class _NoopBucketState extends BucketState {
  @override
  Future<void> init() async {}
}

Future<void> _login(AuthState auth) => auth.setLoginData(
      accessToken: 'access-token',
      user: User(id: 1, email: 'user@example.com', displayName: 'Me'),
    );

class _LoginRouteObserver extends NavigatorObserver {
  final Completer<void> loginPushed = Completer<void>();

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route.settings.name == AppRoutes.login && !loginPushed.isCompleted) {
      loginPushed.complete();
    }
  }
}

void _useLargeSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 2000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// HomepageScreen runs a repeating pulse animation, so `pumpAndSettle` never
/// settles. Pump a fixed number of frames instead.
Future<void> _pumpFrames(WidgetTester tester, [int frames = 6]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// The real teardown runs file and storage I/O in the test's async zone. Yield
/// to the real event loop and pump in alternation so every awaited operation
/// can complete.
Future<void> _yieldToRealAsync(WidgetTester tester) async {
  await tester
      .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
  await tester.pump();
}

/// Pump until the production teardown reaches its sign-out call.
Future<void> _waitForSignOutStart(
    WidgetTester tester, _GatedAuthRepository repo) async {
  for (var i = 0; i < 200 && !repo.signOutStarted.isCompleted; i++) {
    await _yieldToRealAsync(tester);
  }
  expect(repo.signOutStarted.isCompleted, isTrue);
}

/// Pump until the Login route has been pushed, then let it settle visually.
Future<void> _waitForLogin(
    WidgetTester tester, _LoginRouteObserver observer) async {
  for (var i = 0; i < 200 && !observer.loginPushed.isCompleted; i++) {
    await _yieldToRealAsync(tester);
  }
  expect(observer.loginPushed.isCompleted, isTrue);
  await _pumpFrames(tester);
}

Widget _app(AuthState auth, {Widget? home, NavigatorObserver? observer}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthState>.value(value: auth),
      ChangeNotifierProvider<PartnerState>(create: (_) => PartnerState()),
      ChangeNotifierProvider<ProfileState>(create: (_) => _NoopProfileState()),
      ChangeNotifierProvider<HomepageState>(
          create: (_) => _NoopHomepageState()),
      ChangeNotifierProvider<MoodState>(create: (_) => _NoopMoodState()),
      ChangeNotifierProvider<BucketState>(create: (_) => _NoopBucketState()),
      ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
    ],
    child: MaterialApp(
      navigatorKey: ErrorHandler.navigatorKey,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('it'),
      navigatorObservers: [if (observer != null) observer],
      home: home,
      initialRoute: home == null ? AppRoutes.mainShell : null,
      routes: {
        AppRoutes.mainShell: (_) => const MainShell(),
        AppRoutes.login: (_) => const Scaffold(body: Text('login-route')),
        AppRoutes.partner: (_) => const Scaffold(body: Text('partner-route')),
      },
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    installMockPathProvider();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    PartnershipRepository.clearPartnershipCache();
    InstallationIdService.installationIdOverride = () async => 'install-id';
    PackageInfo.setMockInitialValues(
      appName: 'JustUS',
      packageName: 'com.fezze.justus',
      version: '2.0.0',
      buildNumber: '10',
      buildSignature: '',
    );
  });

  tearDown(() {
    InstallationIdService.installationIdOverride = null;
  });

  testWidgets('logging out from ProfileScreen ends on Login, never Partner',
      (tester) async {
    _useLargeSurface(tester);
    final repo = _GatedAuthRepository();
    final auth = AuthState(authRepo: repo);
    final observer = _LoginRouteObserver();
    await _login(auth);
    await auth.setPartner(partnerId: 7, displayName: 'Alex', partnershipId: 5);

    await tester.pumpWidget(_app(auth, observer: observer));
    await _pumpFrames(tester);

    // Reach Profile through the real bottom navigation.
    await tester.tap(find.byTooltip('Profilo'));
    await _pumpFrames(tester);
    expect(find.byType(ProfileScreen), findsOneWidget);

    // Open the real logout dialog and confirm it.
    await tester.tap(find.text('DISCONNETTI SESSIONE'));
    await _pumpFrames(tester);
    expect(find.text('Disconnetti'), findsOneWidget);
    // Confirm inside the real async zone so the production teardown (and the
    // shared media cache it touches) runs on the root zone instead of the
    // widget-test fake-async zone, which cannot complete file I/O.
    await tester.runAsync(() => tester.tap(find.text('Disconnetti')));
    await tester.pump();
    await _waitForSignOutStart(tester, repo);

    expect(repo.revokedInstallationIds, ['install-id']);
    expect(auth.isLoggedIn, isTrue);

    repo.signOutGate.complete();
    await _waitForLogin(tester, observer);

    expect(find.text('partner-route'), findsNothing);
    expect(find.byType(ProfileScreen), findsNothing);
    expect(repo.signedOut, isTrue);
    expect(auth.isLoggedIn, isFalse);
    expect(auth.hasPartner, isFalse);
  });

  testWidgets('the homepage link node shows the shared couple emoji',
      (tester) async {
    _useLargeSurface(tester);
    final auth = AuthState(authRepo: _GatedAuthRepository());
    await _login(auth);
    await auth.setPartner(partnerId: 7, displayName: 'Alex', partnershipId: 5);

    await tester.pumpWidget(_app(auth));
    await _pumpFrames(tester);

    expect(find.text('💜'), findsOneWidget);
  });

  testWidgets('the homepage partner name rebuilds on an AuthState change',
      (tester) async {
    _useLargeSurface(tester);
    final auth = AuthState(authRepo: _GatedAuthRepository());
    await _login(auth);
    await auth.setPartner(partnerId: 7, displayName: 'Alex', partnershipId: 5);

    await tester.pumpWidget(_app(auth));
    await _pumpFrames(tester);

    expect(find.text('Alex'), findsOneWidget);

    await auth.setPartner(
        partnerId: 7, displayName: 'Bianca', partnershipId: 5);
    await _pumpFrames(tester);

    // No ProfileState mutation: only the AuthState name changed.
    expect(find.text('Bianca'), findsOneWidget);
    expect(find.text('Alex'), findsNothing);
  });

  testWidgets('an authenticated user who loses the partner lands on Partner',
      (tester) async {
    _useLargeSurface(tester);
    final auth = AuthState(authRepo: _GatedAuthRepository());
    await _login(auth);
    await auth.setPartner(partnerId: 7, displayName: 'Alex', partnershipId: 5);

    await tester.pumpWidget(_app(auth));
    await _pumpFrames(tester);

    expect(find.byType(MainShell), findsOneWidget);

    await auth.syncPartnership(PartnershipResponse(success: true));
    await _pumpFrames(tester);

    expect(find.text('partner-route'), findsOneWidget);
  });

  testWidgets('logout wins over a partnership redirect during the teardown',
      (tester) async {
    _useLargeSurface(tester);
    final repo = _GatedAuthRepository();
    final auth = AuthState(authRepo: repo);
    final observer = _LoginRouteObserver();
    await _login(auth);

    await tester.pumpWidget(
      _app(auth, home: const Scaffold(body: Text('boot')), observer: observer),
    );

    // Start the production teardown in the real async zone and hold it at the
    // sign-out boundary while the session is still valid. Starting it inside
    // the widget-test fake-async zone would leave its file and storage I/O
    // unable to complete.
    final bootContext = tester.element(find.text('boot'));
    late Future<void> logout;
    await tester.runAsync(() async {
      logout = LogoutUtils.performLogout(bootContext);
    });
    await _waitForSignOutStart(tester, repo);

    // MainShell sees the still-authenticated user without a partner and
    // redirects to Partner while the teardown is in flight.
    unawaited(
        ErrorHandler.navigatorKey.currentState!.pushNamed(AppRoutes.mainShell));
    await _pumpFrames(tester, 8);
    expect(find.text('partner-route'), findsOneWidget);

    repo.signOutGate.complete();
    await tester.runAsync(() => logout.timeout(const Duration(seconds: 5)));
    await _waitForLogin(tester, observer);

    expect(find.text('login-route'), findsOneWidget);
    expect(find.text('partner-route'), findsNothing);
    expect(find.byType(MainShell), findsNothing);
    expect(auth.isLoggedIn, isFalse);
  });
}
