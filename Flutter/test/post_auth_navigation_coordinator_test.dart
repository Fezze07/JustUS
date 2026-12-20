import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';

import 'test_helpers/mock_secure_storage.dart';

class _FakePartnershipRepository extends PartnershipRepository {
  _FakePartnershipRepository({
    required this.partnership,
    List<PartnershipInvitation> invitations = const [],
  }) : invitations = List.of(invitations);

  PartnershipResponse partnership;
  List<PartnershipInvitation> invitations;
  PartnershipResponse? partnershipAfterAccept;
  ResultWrapper<PartnershipResponse>? partnershipError;
  int acceptCalls = 0;

  @override
  Future<ResultWrapper<PartnershipResponse>> getPartnership() async {
    final error = partnershipError;
    if (error != null) return error;
    return Success(partnership);
  }

  @override
  Future<ResultWrapper<PartnershipCancellation?>> getCancellation() async {
    return const Success<PartnershipCancellation?>(null);
  }

  @override
  Future<ResultWrapper<User>> fetchPartnerProfile() async {
    final partner = partnership.partner;
    if (partner == null) {
      return const GenericError<User>(
        details: AppError(
          code: ErrorCodes.localPartnerNotFound,
          message: 'No partner',
        ),
      );
    }
    return Success(partner);
  }

  @override
  Future<ResultWrapper<List<PartnershipInvitation>>>
  getPendingInvitations() async {
    return Success(List.of(invitations));
  }

  @override
  Future<ResultWrapper<void>> acceptPartnerRequest(int partnershipId) async {
    acceptCalls++;
    invitations = [];
    final updated = partnershipAfterAccept;
    if (updated != null) partnership = updated;
    return const Success<void>(null);
  }
}

class _FakeUserRepository extends UserRepository {
  _FakeUserRepository(this.profile);

  User profile;
  ResultWrapper<User>? fetchError;
  Completer<void>? fetchGate;
  int profileFetches = 0;

  @override
  Future<ResultWrapper<User>> fetchProfile() async {
    profileFetches++;
    final gate = fetchGate;
    if (gate != null) await gate.future;
    final error = fetchError;
    if (error != null) return error;
    return Success(profile);
  }

  @override
  Future<ResultWrapper<User>> fetchProfileByAuthId(String authId) async =>
      Success(profile);
}

class _NoopAuthRepository extends AuthRepository {}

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

class _CoordinatorHarness {
  _CoordinatorHarness({
    required this.partnershipRepo,
    required this.userRepo,
    required this.auth,
    required this.profile,
    required this.partner,
    required this.recorder,
  });

  final _FakePartnershipRepository partnershipRepo;
  final _FakeUserRepository userRepo;
  final AuthState auth;
  final ProfileState profile;
  final PartnerState partner;
  final _RouteRecorder recorder;
}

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

Future<_CoordinatorHarness> _pumpApp(
  WidgetTester tester, {
  required User profileUser,
  PartnershipResponse? partnership,
  List<PartnershipInvitation> invitations = const [],
  PartnershipResponse? partnershipAfterAccept,
}) async {
  final partnershipRepo = _FakePartnershipRepository(
    partnership: partnership ?? PartnershipResponse(success: true),
    invitations: invitations,
  )..partnershipAfterAccept = partnershipAfterAccept;
  final userRepo = _FakeUserRepository(profileUser);
  final auth = AuthState(
    authRepo: _NoopAuthRepository(),
    partnershipRepo: partnershipRepo,
    userRepo: userRepo,
  );
  final profile = ProfileState(
    partnershipRepo: partnershipRepo,
    userRepo: userRepo,
  );
  final partner = PartnerState(repository: partnershipRepo);
  final recorder = _RouteRecorder();

  tester.view.physicalSize = const Size(800, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await auth.setLoginData(accessToken: 'access-token', user: profileUser);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ProfileState>.value(value: profile),
        ChangeNotifierProvider<AuthState>.value(value: auth),
        ChangeNotifierProvider<PartnerState>.value(value: partner),
        ChangeNotifierProvider<ThemeProvider>.value(value: ThemeProvider()),
      ],
      child: PostAuthNavigationCoordinator(
        builder: (context, navigationObserver) => MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('it'),
          navigatorKey: ErrorHandler.navigatorKey,
          navigatorObservers: [navigationObserver, recorder],
          initialRoute: AppRoutes.partner,
          onGenerateInitialRoutes: (initialRoute) => [
            MaterialPageRoute(
              settings: const RouteSettings(name: AppRoutes.partner),
              builder: (_) => const PartnerScreen(),
            ),
          ],
          onGenerateRoute: (settings) {
            final Widget? child = switch (settings.name) {
              AppRoutes.partner => const PartnerScreen(),
              AppRoutes.login => const Scaffold(body: Text('login-route')),
              AppRoutes.onboardingProfile => const Scaffold(
                body: Text('onboarding-profile'),
              ),
              AppRoutes.onboardingCouple => const Scaffold(
                body: Text('onboarding-couple'),
              ),
              AppRoutes.mainShell => const Scaffold(body: Text('main-shell')),
              _ => null,
            };
            if (child == null) return null;
            return MaterialPageRoute(settings: settings, builder: (_) => child);
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();

  return _CoordinatorHarness(
    partnershipRepo: partnershipRepo,
    userRepo: userRepo,
    auth: auth,
    profile: profile,
    partner: partner,
    recorder: recorder,
  );
}

User _profileUser({bool onboardingCompleted = false}) => User(
  id: 1,
  displayName: 'Me',
  partnershipCode: 'CODE12',
  profileOnboardingCompletedAt: onboardingCompleted
      ? DateTime.utc(2026, 1, 2)
      : null,
);

PartnershipResponse _acceptedPartnership({
  DateTime? user1CompletedAt,
  DateTime? user2CompletedAt,
}) => PartnershipResponse(
  success: true,
  status: 'accepted',
  partnershipId: 5,
  partner: User(id: 7, displayName: 'Alex'),
  userIdA: 1,
  userIdB: 7,
  coupleOnboardingUser1CompletedAt: user1CompletedAt,
  coupleOnboardingUser2CompletedAt: user2CompletedAt,
);

Future<void> _emitRealtimeRefresh(
  WidgetTester tester,
  _CoordinatorHarness harness,
  PartnershipResponse accepted,
) async {
  harness.partnershipRepo.partnership = accepted;
  await tester.runAsync(() async {
    await harness.partner.refreshFromRealtime();
    await harness.auth.refreshPartnershipFromRealtime();
  });
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    installMockSecureStorage();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    PartnershipRepository.clearPartnershipCache();
  });

  testWidgets(
    'accepted realtime transition on PartnerScreen routes once to personal onboarding',
    (tester) async {
      final harness = await _pumpApp(tester, profileUser: _profileUser());
      expect(harness.recorder.replacedRoutes, isEmpty);

      await _emitRealtimeRefresh(
        tester,
        harness,
        _acceptedPartnership(
          user1CompletedAt: DateTime.utc(2026, 1, 3),
          user2CompletedAt: DateTime.utc(2026, 1, 3),
        ),
      );
      await _pumpUntil(
        tester,
        () => harness.recorder.replacedRoutes.contains(
          AppRoutes.onboardingProfile,
        ),
      );
      await _pumpFrames(tester);

      expect(harness.recorder.replacedRoutes, [AppRoutes.onboardingProfile]);

      await _emitRealtimeRefresh(
        tester,
        harness,
        _acceptedPartnership(
          user1CompletedAt: DateTime.utc(2026, 1, 3),
          user2CompletedAt: DateTime.utc(2026, 1, 3),
        ),
      );
      await _pumpFrames(tester);

      expect(harness.recorder.replacedRoutes, [AppRoutes.onboardingProfile]);
    },
  );

  testWidgets(
    'accepted realtime transition routes to couple onboarding when own timestamp is missing',
    (tester) async {
      final harness = await _pumpApp(
        tester,
        profileUser: _profileUser(onboardingCompleted: true),
      );

      await _emitRealtimeRefresh(
        tester,
        harness,
        _acceptedPartnership(user2CompletedAt: DateTime.utc(2026, 1, 3)),
      );
      await _pumpUntil(
        tester,
        () => harness.recorder.replacedRoutes.contains(
          AppRoutes.onboardingCouple,
        ),
      );
      await _pumpFrames(tester);

      expect(harness.recorder.replacedRoutes, [AppRoutes.onboardingCouple]);
    },
  );

  testWidgets(
    'accepted realtime transition routes to main shell only when onboarding is complete',
    (tester) async {
      final harness = await _pumpApp(
        tester,
        profileUser: _profileUser(onboardingCompleted: true),
      );

      await _emitRealtimeRefresh(
        tester,
        harness,
        _acceptedPartnership(
          user1CompletedAt: DateTime.utc(2026, 1, 3),
          user2CompletedAt: DateTime.utc(2026, 1, 3),
        ),
      );
      await _pumpUntil(
        tester,
        () => harness.recorder.replacedRoutes.contains(AppRoutes.mainShell),
      );
      await _pumpFrames(tester);

      expect(harness.recorder.replacedRoutes, [AppRoutes.mainShell]);
    },
  );

  testWidgets(
    'accepted transition with resolver fetch error falls back without onboarding',
    (tester) async {
      final harness = await _pumpApp(
        tester,
        profileUser: _profileUser(onboardingCompleted: true),
      );
      harness.userRepo.fetchError = const NetworkError<User>(
        message: 'offline',
      );

      await _emitRealtimeRefresh(
        tester,
        harness,
        _acceptedPartnership(
          user1CompletedAt: DateTime.utc(2026, 1, 3),
          user2CompletedAt: DateTime.utc(2026, 1, 3),
        ),
      );
      await _pumpUntil(
        tester,
        () => harness.recorder.replacedRoutes.contains(AppRoutes.mainShell),
      );
      await _pumpFrames(tester);

      expect(harness.recorder.replacedRoutes, [AppRoutes.mainShell]);
      expect(
        harness.recorder.replacedRoutes,
        isNot(contains(AppRoutes.onboardingProfile)),
      );
      expect(
        harness.recorder.replacedRoutes,
        isNot(contains(AppRoutes.onboardingCouple)),
      );
    },
  );

  testWidgets(
    'repeated accepted events during an in-flight resolve push no duplicate route',
    (tester) async {
      final harness = await _pumpApp(tester, profileUser: _profileUser());
      final gate = Completer<void>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });
      harness.userRepo.fetchGate = gate;
      final fetchesBefore = harness.userRepo.profileFetches;

      await _emitRealtimeRefresh(
        tester,
        harness,
        _acceptedPartnership(
          user1CompletedAt: DateTime.utc(2026, 1, 3),
          user2CompletedAt: DateTime.utc(2026, 1, 3),
        ),
      );
      await _pumpUntil(
        tester,
        () => harness.userRepo.profileFetches > fetchesBefore,
      );
      expect(harness.recorder.replacedRoutes, isEmpty);

      await _emitRealtimeRefresh(
        tester,
        harness,
        _acceptedPartnership(
          user1CompletedAt: DateTime.utc(2026, 1, 3),
          user2CompletedAt: DateTime.utc(2026, 1, 3),
        ),
      );
      await _pumpFrames(tester, 2);
      expect(harness.recorder.replacedRoutes, isEmpty);

      gate.complete();
      await _pumpUntil(
        tester,
        () => harness.recorder.replacedRoutes.contains(
          AppRoutes.onboardingProfile,
        ),
      );
      await _pumpFrames(tester);

      expect(harness.recorder.replacedRoutes, [AppRoutes.onboardingProfile]);
    },
  );

  testWidgets(
    'local PartnerScreen invitation acceptance navigates once with coordinator mounted',
    (tester) async {
      final harness = await _pumpApp(
        tester,
        profileUser: _profileUser(),
        invitations: [
          PartnershipInvitation(
            id: 9,
            status: 'pending',
            createdAt: DateTime.utc(2026),
            partnerId: 7,
            partnerDisplayName: 'Alex',
            isReceived: true,
          ),
        ],
        partnershipAfterAccept: _acceptedPartnership(
          user1CompletedAt: DateTime.utc(2026, 1, 3),
          user2CompletedAt: DateTime.utc(2026, 1, 3),
        ),
      );
      await _pumpUntil(
        tester,
        () => find.byTooltip('Accetta').evaluate().isNotEmpty,
      );

      await tester.tap(find.byTooltip('Accetta'));
      await _pumpUntil(
        tester,
        () => harness.recorder.replacedRoutes.contains(
          AppRoutes.onboardingProfile,
        ),
      );
      await _pumpFrames(tester);

      expect(harness.partnershipRepo.acceptCalls, 1);
      expect(harness.recorder.replacedRoutes, [AppRoutes.onboardingProfile]);
    },
  );
}
