import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_secure_storage.dart';

class _FakePartnershipRepository extends PartnershipRepository {
  _FakePartnershipRepository({
    required this.partnership,
    this.cancellation,
    List<PartnershipInvitation> invitations = const [],
  }) : invitations = List.of(invitations);

  PartnershipResponse partnership;
  PartnershipCancellation? cancellation;
  List<PartnershipInvitation> invitations;
  PartnershipResponse? partnershipAfterAccept;
  PartnershipResponse? partnershipAfterRevert;
  ResultWrapper<PartnershipResponse>? getPartnershipError;

  int partnershipFetches = 0;
  int cancellationFetches = 0;
  int invitationFetches = 0;
  int acceptCalls = 0;
  int revertCalls = 0;

  @override
  Future<ResultWrapper<PartnershipResponse>> getPartnership() async {
    partnershipFetches++;
    final error = getPartnershipError;
    if (error != null) return error;
    return Success(partnership);
  }

  @override
  Future<ResultWrapper<PartnershipCancellation?>> getCancellation() async {
    cancellationFetches++;
    return Success(cancellation);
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
    invitationFetches++;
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

  @override
  Future<ResultWrapper<void>> revertCancellation(int partnershipId) async {
    revertCalls++;
    cancellation = null;
    final updated = partnershipAfterRevert;
    if (updated != null) partnership = updated;
    return const Success<void>(null);
  }
}

class _FakeUserRepository extends UserRepository {
  _FakeUserRepository(this.profile);

  User profile;
  ResultWrapper<User>? fetchError;
  int profileFetches = 0;

  @override
  Future<ResultWrapper<User>> fetchProfile() async {
    profileFetches++;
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
  final List<String> routes = [];

  void _record(Route<dynamic>? route) {
    final name = route?.settings.name;
    if (name != null && name != '/') routes.add(name);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _record(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _record(newRoute);
  }
}

class _Harness {
  _Harness({
    required this.partnershipRepo,
    required this.userRepo,
    required this.auth,
    required this.profile,
    required this.partner,
    required this.observer,
  });

  final _FakePartnershipRepository partnershipRepo;
  final _FakeUserRepository userRepo;
  final AuthState auth;
  final ProfileState profile;
  final PartnerState partner;
  final _RouteRecorder observer;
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

Future<_Harness> _pumpPartnerScreen(
  WidgetTester tester, {
  required User profileUser,
  required PartnershipResponse partnership,
  PartnershipCancellation? cancellation,
  List<PartnershipInvitation> invitations = const [],
  PartnershipResponse? partnershipAfterAccept,
  PartnershipResponse? partnershipAfterRevert,
}) async {
  final partnershipRepo =
      _FakePartnershipRepository(
          partnership: partnership,
          cancellation: cancellation,
          invitations: invitations,
        )
        ..partnershipAfterAccept = partnershipAfterAccept
        ..partnershipAfterRevert = partnershipAfterRevert;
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
  final observer = _RouteRecorder();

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
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('it'),
        navigatorKey: ErrorHandler.navigatorKey,
        navigatorObservers: [observer],
        home: const PartnerScreen(),
        routes: {
          AppRoutes.mainShell: (_) => const Scaffold(body: Text('main-shell')),
          AppRoutes.partner: (_) => const Scaffold(body: Text('partner-route')),
          AppRoutes.onboardingProfile: (_) =>
              const Scaffold(body: Text('onboarding-profile')),
          AppRoutes.onboardingCouple: (_) =>
              const Scaffold(body: Text('onboarding-couple')),
        },
      ),
    ),
  );
  await tester.pumpAndSettle();

  return _Harness(
    partnershipRepo: partnershipRepo,
    userRepo: userRepo,
    auth: auth,
    profile: profile,
    partner: partner,
    observer: observer,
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

PartnershipResponse _emptyPartnership() => PartnershipResponse(success: true);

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

PartnershipCancellation _cancellation({required bool requestedByMe}) =>
    PartnershipCancellation(
      partnershipId: 5,
      partnerId: 7,
      partnerDisplayName: 'Alex',
      requestedByMe: requestedByMe,
    );

PartnershipInvitation _receivedInvitation() => PartnershipInvitation(
  id: 9,
  status: 'pending',
  createdAt: DateTime.utc(2026),
  partnerId: 7,
  partnerDisplayName: 'Alex',
  isReceived: true,
);

Future<void> _expectRoute(
  WidgetTester tester,
  _Harness harness,
  String routeName,
) async {
  await _pumpUntil(tester, () => harness.observer.routes.isNotEmpty);
  await _pumpFrames(tester, 2);
  expect(harness.observer.routes, [routeName]);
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
    'existing partner card routes to personal onboarding when incomplete',
    (tester) async {
      final harness = await _pumpPartnerScreen(
        tester,
        profileUser: _profileUser(),
        partnership: _acceptedPartnership(),
      );
      await _pumpUntil(tester, () => find.text('Alex').evaluate().isNotEmpty);

      await tester.tap(find.text('Alex'));

      await _expectRoute(tester, harness, AppRoutes.onboardingProfile);
    },
  );

  testWidgets(
    'existing partner card routes to couple onboarding when incomplete',
    (tester) async {
      final harness = await _pumpPartnerScreen(
        tester,
        profileUser: _profileUser(onboardingCompleted: true),
        partnership: _acceptedPartnership(
          user2CompletedAt: DateTime.utc(2026, 1, 3),
        ),
      );
      await _pumpUntil(tester, () => find.text('Alex').evaluate().isNotEmpty);

      await tester.tap(find.text('Alex'));

      await _expectRoute(tester, harness, AppRoutes.onboardingCouple);
    },
  );

  testWidgets('existing partner card routes to main shell only when complete', (
    tester,
  ) async {
    final harness = await _pumpPartnerScreen(
      tester,
      profileUser: _profileUser(onboardingCompleted: true),
      partnership: _acceptedPartnership(
        user1CompletedAt: DateTime.utc(2026, 1, 3),
        user2CompletedAt: DateTime.utc(2026, 1, 3),
      ),
    );
    await _pumpUntil(tester, () => find.text('Alex').evaluate().isNotEmpty);

    await tester.tap(find.text('Alex'));

    await _expectRoute(tester, harness, AppRoutes.mainShell);
  });

  testWidgets('requester restore routes to couple onboarding when incomplete', (
    tester,
  ) async {
    final harness = await _pumpPartnerScreen(
      tester,
      profileUser: _profileUser(onboardingCompleted: true),
      partnership: _emptyPartnership(),
      cancellation: _cancellation(requestedByMe: true),
      partnershipAfterRevert: _acceptedPartnership(
        user2CompletedAt: DateTime.utc(2026, 1, 3),
      ),
    );
    await _pumpUntil(
      tester,
      () => find.text('Ripristina partnership').evaluate().isNotEmpty,
    );

    await tester.tap(find.text('Ripristina partnership'));

    await _expectRoute(tester, harness, AppRoutes.onboardingCouple);
    expect(harness.partnershipRepo.revertCalls, 1);
  });

  testWidgets('requester restore routes to main shell only when complete', (
    tester,
  ) async {
    final harness = await _pumpPartnerScreen(
      tester,
      profileUser: _profileUser(onboardingCompleted: true),
      partnership: _emptyPartnership(),
      cancellation: _cancellation(requestedByMe: true),
      partnershipAfterRevert: _acceptedPartnership(
        user1CompletedAt: DateTime.utc(2026, 1, 3),
        user2CompletedAt: DateTime.utc(2026, 1, 3),
      ),
    );
    await _pumpUntil(
      tester,
      () => find.text('Ripristina partnership').evaluate().isNotEmpty,
    );

    await tester.tap(find.text('Ripristina partnership'));

    await _expectRoute(tester, harness, AppRoutes.mainShell);
    expect(harness.partnershipRepo.revertCalls, 1);
  });

  testWidgets('partner decline routes to personal onboarding when incomplete', (
    tester,
  ) async {
    final harness = await _pumpPartnerScreen(
      tester,
      profileUser: _profileUser(),
      partnership: _emptyPartnership(),
      cancellation: _cancellation(requestedByMe: false),
      partnershipAfterRevert: _acceptedPartnership(
        user1CompletedAt: DateTime.utc(2026, 1, 3),
        user2CompletedAt: DateTime.utc(2026, 1, 3),
      ),
    );
    await _pumpUntil(
      tester,
      () => find.byTooltip('Rifiuta').evaluate().isNotEmpty,
    );

    await tester.tap(find.byTooltip('Rifiuta'));

    await _expectRoute(tester, harness, AppRoutes.onboardingProfile);
    expect(harness.partnershipRepo.revertCalls, 1);
  });

  testWidgets('partner decline routes to main shell only when complete', (
    tester,
  ) async {
    final harness = await _pumpPartnerScreen(
      tester,
      profileUser: _profileUser(onboardingCompleted: true),
      partnership: _emptyPartnership(),
      cancellation: _cancellation(requestedByMe: false),
      partnershipAfterRevert: _acceptedPartnership(
        user1CompletedAt: DateTime.utc(2026, 1, 3),
        user2CompletedAt: DateTime.utc(2026, 1, 3),
      ),
    );
    await _pumpUntil(
      tester,
      () => find.byTooltip('Rifiuta').evaluate().isNotEmpty,
    );

    await tester.tap(find.byTooltip('Rifiuta'));

    await _expectRoute(tester, harness, AppRoutes.mainShell);
    expect(harness.partnershipRepo.revertCalls, 1);
  });

  testWidgets(
    'accepting an invitation routes to personal onboarding when incomplete',
    (tester) async {
      final harness = await _pumpPartnerScreen(
        tester,
        profileUser: _profileUser(),
        partnership: _emptyPartnership(),
        invitations: [_receivedInvitation()],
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

      await _expectRoute(tester, harness, AppRoutes.onboardingProfile);
      expect(harness.partnershipRepo.acceptCalls, 1);
    },
  );

  testWidgets(
    'accepting an invitation routes to main shell only when complete',
    (tester) async {
      final harness = await _pumpPartnerScreen(
        tester,
        profileUser: _profileUser(onboardingCompleted: true),
        partnership: _emptyPartnership(),
        invitations: [_receivedInvitation()],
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

      await _expectRoute(tester, harness, AppRoutes.mainShell);
      expect(harness.partnershipRepo.acceptCalls, 1);
    },
  );

  testWidgets('resolver fetch error falls back without onboarding', (
    tester,
  ) async {
    final harness = await _pumpPartnerScreen(
      tester,
      profileUser: _profileUser(onboardingCompleted: true),
      partnership: _acceptedPartnership(
        user1CompletedAt: DateTime.utc(2026, 1, 3),
        user2CompletedAt: DateTime.utc(2026, 1, 3),
      ),
    );
    await _pumpUntil(tester, () => find.text('Alex').evaluate().isNotEmpty);
    harness.userRepo.fetchError = const NetworkError<User>(message: 'offline');

    await tester.tap(find.text('Alex'));

    await _expectRoute(tester, harness, AppRoutes.mainShell);
    expect(
      harness.observer.routes,
      isNot(contains(AppRoutes.onboardingProfile)),
    );
    expect(
      harness.observer.routes,
      isNot(contains(AppRoutes.onboardingCouple)),
    );
  });
}
