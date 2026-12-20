import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'package:justus/main.dart' show generateAppRoute;
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';

class _FakePartnershipRepository extends PartnershipRepository {
  _FakePartnershipRepository(this.result);

  ResultWrapper<PartnershipResponse> result;
  int partnershipFetches = 0;

  @override
  Future<ResultWrapper<PartnershipResponse>> getPartnership() async {
    partnershipFetches++;
    return result;
  }

  @override
  Future<ResultWrapper<PartnershipCancellation?>> getCancellation() async =>
      const Success<PartnershipCancellation?>(null);

  @override
  Future<ResultWrapper<List<PartnershipInvitation>>>
  getPendingInvitations() async => const Success<List<PartnershipInvitation>>([]);
}

class _FakeUserRepository extends UserRepository {
  _FakeUserRepository(this.result);

  ResultWrapper<User> result;
  int profileFetches = 0;

  @override
  Future<ResultWrapper<User>> fetchProfile() async {
    profileFetches++;
    return result;
  }
}

class _NoopAuthRepository extends AuthRepository {}

class _TestProfileState extends ProfileState {
  _TestProfileState({
    required super.partnershipRepo,
    required super.userRepo,
  });

  @override
  Future<void> loadProfile({bool force = false}) async {}

  @override
  String get coupleEmojis => '❤️';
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

class _NoopDriveState extends DriveState {
  @override
  Future<void> initialLoad() async {}
}

class _RouteRecorder extends NavigatorObserver {
  final List<String> pushedRoutes = [];
  final List<String> replacedRoutes = [];

  void _recordPush(Route<dynamic>? route) {
    final name = route?.settings.name;
    if (name != null) pushedRoutes.add(name);
  }

  void _recordReplace(Route<dynamic>? route) {
    final name = route?.settings.name;
    if (name != null) replacedRoutes.add(name);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _recordPush(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _recordReplace(newRoute);
  }
}

class _Harness {
  _Harness({
    required this.partnershipRepo,
    required this.userRepo,
    required this.recorder,
  });

  final _FakePartnershipRepository partnershipRepo;
  final _FakeUserRepository userRepo;
  final _RouteRecorder recorder;
}

User _profileUser({bool personalOnboardingCompleted = false}) => User(
  id: 42,
  displayName: 'Fede',
  profileOnboardingCompletedAt:
      personalOnboardingCompleted ? DateTime.utc(2026, 1, 2) : null,
);

PartnershipResponse _acceptedPartnership({
  DateTime? user1CompletedAt,
  DateTime? user2CompletedAt,
}) => PartnershipResponse(
  success: true,
  partnershipId: 9001,
  status: 'accepted',
  partner: User(id: 77, displayName: 'Alex'),
  userIdA: 42,
  userIdB: 77,
  coupleOnboardingUser1CompletedAt: user1CompletedAt,
  coupleOnboardingUser2CompletedAt: user2CompletedAt,
);

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final stopwatch = Stopwatch()..start();
  while (!done() && stopwatch.elapsed < timeout) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
    await tester.pump();
  }
  expect(done(), isTrue, reason: 'condition not met within $timeout');
}

Future<void> _pumpFrames(WidgetTester tester, [int frames = 4]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<_Harness> _pumpMainShellRoute(
  WidgetTester tester, {
  bool loggedIn = true,
  bool knownPartner = false,
  ResultWrapper<PartnershipResponse>? partnershipResult,
  ResultWrapper<User>? profileResult,
  int? initialTab,
}) async {
  final partnershipRepo = _FakePartnershipRepository(
    partnershipResult ?? Success(_acceptedPartnership()),
  );
  final userRepo = _FakeUserRepository(
    profileResult ?? Success(_profileUser()),
  );
  final auth = AuthState(
    authRepo: _NoopAuthRepository(),
    partnershipRepo: partnershipRepo,
    userRepo: userRepo,
  );
  if (loggedIn) {
    await auth.setLoginData(
      accessToken: 'access-token',
      user: User(id: 42, displayName: 'Fede'),
    );
  }
  if (knownPartner) {
    await auth.setPartner(
      partnerId: 77,
      displayName: 'Alex',
      partnershipId: 9001,
    );
  }
  final partner = PartnerState(repository: partnershipRepo);
  final profile = _TestProfileState(
    partnershipRepo: partnershipRepo,
    userRepo: userRepo,
  );
  final recorder = _RouteRecorder();

  tester.view.physicalSize = const Size(1200, 2000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<LanguageProvider>(
          create: (_) => LanguageProvider(),
        ),
        ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
        ChangeNotifierProvider<AuthState>.value(value: auth),
        ChangeNotifierProvider<PartnerState>.value(value: partner),
        ChangeNotifierProvider<ProfileState>.value(value: profile),
        ChangeNotifierProvider<HomepageState>(
          create: (_) => _NoopHomepageState(),
        ),
        ChangeNotifierProvider<MoodState>(create: (_) => _NoopMoodState()),
        ChangeNotifierProvider<BucketState>(create: (_) => _NoopBucketState()),
        ChangeNotifierProvider<DriveState>(create: (_) => _NoopDriveState()),
      ],
      child: MaterialApp(
        navigatorKey: ErrorHandler.navigatorKey,
        localizationsDelegates: LanguageHelper.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('it'),
        navigatorObservers: [recorder],
        onGenerateInitialRoutes: (_) {
          final route = generateAppRoute(
            RouteSettings(name: AppRoutes.mainShell, arguments: initialTab),
          );
          return <Route<dynamic>>[route!];
        },
        onGenerateRoute: generateAppRoute,
      ),
    ),
  );
  await tester.pump();

  return _Harness(
    partnershipRepo: partnershipRepo,
    userRepo: userRepo,
    recorder: recorder,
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
    PackageInfo.setMockInitialValues(
      appName: 'JustUS',
      packageName: 'com.fezze.justus',
      version: '2.0.0',
      buildNumber: '10',
      buildSignature: '',
    );
  });

  testWidgets('direct mainShell entry while logged out redirects to Login', (
    tester,
  ) async {
    final harness = await _pumpMainShellRoute(tester, loggedIn: false);

    await _pumpUntil(
      tester,
      () => find.byType(LoginScreen).evaluate().isNotEmpty,
    );

    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(MainShell), findsNothing);
    expect(harness.recorder.replacedRoutes, [AppRoutes.login]);
    expect(harness.partnershipRepo.partnershipFetches, 0);
  });

  testWidgets(
    'direct mainShell entry without an accepted partnership redirects to PartnerScreen',
    (tester) async {
      final harness = await _pumpMainShellRoute(
        tester,
        partnershipResult: Success<PartnershipResponse>(
          PartnershipResponse(success: true),
        ),
        profileResult: Success(
          _profileUser(personalOnboardingCompleted: true),
        ),
      );

      await _pumpUntil(
        tester,
        () => find.byType(PartnerScreen).evaluate().isNotEmpty,
      );

      expect(find.byType(PartnerScreen), findsOneWidget);
      expect(find.byType(MainShell), findsNothing);
      expect(harness.recorder.replacedRoutes, [AppRoutes.partner]);
      expect(harness.userRepo.profileFetches, 0);
    },
  );

  testWidgets(
    'direct mainShell entry with incomplete personal onboarding redirects to PersonalOnboardingScreen',
    (tester) async {
      final harness = await _pumpMainShellRoute(
        tester,
        partnershipResult: Success(
          _acceptedPartnership(
            user1CompletedAt: DateTime.utc(2026, 1, 3),
            user2CompletedAt: DateTime.utc(2026, 1, 3),
          ),
        ),
        profileResult: Success(_profileUser()),
      );

      await _pumpUntil(
        tester,
        () => find.byType(PersonalOnboardingScreen).evaluate().isNotEmpty,
      );

      expect(find.byType(PersonalOnboardingScreen), findsOneWidget);
      expect(find.byType(CoupleOnboardingScreen), findsNothing);
      expect(find.byType(MainShell), findsNothing);
      expect(harness.recorder.replacedRoutes, [AppRoutes.onboardingProfile]);
      expect(harness.partnershipRepo.partnershipFetches, 1);
      expect(harness.userRepo.profileFetches, 1);
    },
  );

  testWidgets(
    'direct mainShell entry with incomplete own couple onboarding redirects to CoupleOnboardingScreen',
    (tester) async {
      final harness = await _pumpMainShellRoute(
        tester,
        partnershipResult: Success(
          _acceptedPartnership(user2CompletedAt: DateTime.utc(2026, 1, 3)),
        ),
        profileResult: Success(
          _profileUser(personalOnboardingCompleted: true),
        ),
      );

      await _pumpUntil(
        tester,
        () => find.byType(CoupleOnboardingScreen).evaluate().isNotEmpty,
      );

      expect(find.byType(CoupleOnboardingScreen), findsOneWidget);
      expect(find.byType(PersonalOnboardingScreen), findsNothing);
      expect(find.byType(MainShell), findsNothing);
      expect(harness.recorder.replacedRoutes, [AppRoutes.onboardingCouple]);
    },
  );

  testWidgets(
    'direct mainShell entry renders MainShell once onboarding is complete without redirecting',
    (tester) async {
      final harness = await _pumpMainShellRoute(
        tester,
        partnershipResult: Success(
          _acceptedPartnership(
            user1CompletedAt: DateTime.utc(2026, 1, 3),
            user2CompletedAt: DateTime.utc(2026, 1, 3),
          ),
        ),
        profileResult: Success(
          _profileUser(personalOnboardingCompleted: true),
        ),
        initialTab: 4,
      );

      await _pumpUntil(
        tester,
        () => find.byType(MainShell).evaluate().isNotEmpty,
      );
      await _pumpFrames(tester);

      expect(find.byType(MainShell), findsOneWidget);
      expect(find.byType(PersonalOnboardingScreen), findsNothing);
      expect(find.byType(CoupleOnboardingScreen), findsNothing);
      expect(
        tester.widget<MainShell>(find.byType(MainShell)).initialTab,
        4,
      );
      expect(harness.recorder.replacedRoutes, isEmpty);
      expect(harness.partnershipRepo.partnershipFetches, 1);
      expect(harness.userRepo.profileFetches, 1);

      await _pumpFrames(tester);
      expect(find.byType(MainShell), findsOneWidget);
      expect(harness.recorder.replacedRoutes, isEmpty);
    },
  );

  testWidgets(
    'direct mainShell entry falls back to MainShell without onboarding on profile fetch error',
    (tester) async {
      final harness = await _pumpMainShellRoute(
        tester,
        partnershipResult: Success(_acceptedPartnership()),
        profileResult: const NetworkError<User>(message: 'offline'),
      );

      await _pumpUntil(
        tester,
        () => find.byType(MainShell).evaluate().isNotEmpty,
      );
      await _pumpFrames(tester);

      expect(find.byType(MainShell), findsOneWidget);
      expect(find.byType(PersonalOnboardingScreen), findsNothing);
      expect(find.byType(CoupleOnboardingScreen), findsNothing);
      expect(harness.recorder.replacedRoutes, isEmpty);
      expect(harness.userRepo.profileFetches, 1);

      await tester.pump(const Duration(seconds: 5));
    },
  );

  testWidgets(
    'direct mainShell entry falls back to MainShell without onboarding on partnership fetch error',
    (tester) async {
      final harness = await _pumpMainShellRoute(
        tester,
        knownPartner: true,
        partnershipResult: const NetworkError<PartnershipResponse>(
          message: 'offline',
        ),
      );

      await _pumpUntil(
        tester,
        () => find.byType(MainShell).evaluate().isNotEmpty,
      );
      await _pumpFrames(tester);

      expect(find.byType(MainShell), findsOneWidget);
      expect(find.byType(PersonalOnboardingScreen), findsNothing);
      expect(find.byType(CoupleOnboardingScreen), findsNothing);
      expect(harness.recorder.replacedRoutes, isEmpty);
      expect(harness.partnershipRepo.partnershipFetches, 1);
      expect(harness.userRepo.profileFetches, 0);

      await tester.pump(const Duration(seconds: 5));
    },
  );
}
