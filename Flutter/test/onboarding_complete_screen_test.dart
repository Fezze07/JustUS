import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'package:justus/main.dart' show generateAppRoute;
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';

class _NoopAuthRepository extends AuthRepository {
  @override
  Future<void> signOut() async {}
}

class _NoopHomepageState extends HomepageState {
  @override
  Future<void> init() async {}
}

class _NoopMoodState extends MoodState {
  @override
  Future<void> initHome() async {}

  @override
  Future<void> initMoodScreen() async {}
}

class _NoopBucketState extends BucketState {
  @override
  Future<void> init() async {}
}

class _NoopProfileState extends ProfileState {
  @override
  Future<void> loadProfile({bool force = false}) async {}

  @override
  User? get userProfile => User(id: 1, displayName: 'Me');

  @override
  String get coupleEmojis => '❤️';

  @override
  Future<ResultWrapper<User>> fetchProfileForRouting() async => Success(
        User(
          id: 1,
          displayName: 'Me',
          profileOnboardingCompletedAt: DateTime.utc(2026, 1, 2),
        ),
      );
}

class _CompletedPartnerState extends PartnerState {
  @override
  Future<ResultWrapper<PartnershipResponse>> fetchPartnershipForRouting() async =>
      Success(
        PartnershipResponse(
          success: true,
          partnershipId: 5,
          status: 'accepted',
          partner: User(id: 7, displayName: 'Alex'),
          userIdA: 1,
          userIdB: 7,
          coupleOnboardingUser1CompletedAt: DateTime.utc(2026, 1, 2),
          coupleOnboardingUser2CompletedAt: DateTime.utc(2026, 1, 2),
        ),
      );
}

class _NoopDriveState extends DriveState {
  @override
  Future<void> initialLoad() async {}
}

void _useLargeSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 2000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _pumpFrames(WidgetTester tester, [int frames = 6]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _pumpSuccessScreen(WidgetTester tester) async {
  final auth = AuthState(authRepo: _NoopAuthRepository());
  await auth.setLoginData(
    accessToken: 'access-token',
    user: User(id: 1, email: 'user@example.com', displayName: 'Me'),
  );
  await auth.setPartner(partnerId: 7, displayName: 'Alex', partnershipId: 5);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthState>.value(value: auth),
        ChangeNotifierProvider<PartnerState>(
          create: (_) => _CompletedPartnerState(),
        ),
        ChangeNotifierProvider<ProfileState>(
          create: (_) => _NoopProfileState(),
        ),
        ChangeNotifierProvider<HomepageState>(
          create: (_) => _NoopHomepageState(),
        ),
        ChangeNotifierProvider<MoodState>(create: (_) => _NoopMoodState()),
        ChangeNotifierProvider<BucketState>(create: (_) => _NoopBucketState()),
        ChangeNotifierProvider<DriveState>(create: (_) => _NoopDriveState()),
        ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
      ],
      child: MaterialApp(
        navigatorKey: ErrorHandler.navigatorKey,
        theme: AppTheme.dark,
        localizationsDelegates: LanguageHelper.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('it'),
        home: const OnboardingCompleteScreen(),
        onGenerateRoute: generateAppRoute,
      ),
    ),
  );
  await tester.pump();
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

  testWidgets('shows the agreed title and exactly three action buttons',
      (tester) async {
    _useLargeSurface(tester);
    await _pumpSuccessScreen(tester);

    expect(find.text('JustUS è pronto per voi'), findsOneWidget);
    expect(find.byType(VPButton), findsNWidgets(3));
    expect(find.text('Aggiungi foto ora'), findsOneWidget);
    expect(find.text('Cambia il tuo mood'), findsOneWidget);
    expect(find.text('Home'), findsOneWidget);
  });

  for (final destination in [
    (
      label: 'Aggiungi foto ora',
      key: 'onboarding-complete-add-photo',
      tabIndex: 4,
      screenType: DriveScreen,
    ),
    (
      label: 'Cambia il tuo mood',
      key: 'onboarding-complete-change-mood',
      tabIndex: 2,
      screenType: MoodScreen,
    ),
    (
      label: 'Home',
      key: 'onboarding-complete-home',
      tabIndex: 0,
      screenType: HomepageScreen,
    ),
  ]) {
    testWidgets(
      '${destination.label} opens MainShell on tab ${destination.tabIndex}',
      (tester) async {
        _useLargeSurface(tester);
        await _pumpSuccessScreen(tester);

        await tester.tap(find.byKey(ValueKey(destination.key)));
        await _pumpFrames(tester);

        expect(find.byType(OnboardingCompleteScreen), findsNothing);
        expect(find.byType(MainShell), findsOneWidget);
        expect(
          tester
              .widget<HomeBottomNav>(find.byType(HomeBottomNav))
              .currentIndex,
          destination.tabIndex,
        );
        expect(
          tester
              .widget<IndexedStack>(
                find
                    .descendant(
                      of: find.byType(MainShell),
                      matching: find.byType(IndexedStack),
                    )
                    .first,
              )
              .index,
          destination.tabIndex,
        );
        expect(find.byType(destination.screenType), findsOneWidget);
      },
    );
  }
}
