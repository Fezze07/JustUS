import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_secure_storage.dart';

/// Production-state coverage for `PartnerScreen.initState()`: the screen is
/// responsible for loading the profile, invitations and partnership. Only the
/// external repositories are faked; `AuthState`, `ProfileState` and
/// `PartnerState` are the real implementations.
class _RecordingPartnershipRepository extends PartnershipRepository {
  int partnershipFetches = 0;
  int cancellationFetches = 0;
  int partnerProfileFetches = 0;
  int invitationFetches = 0;

  final PartnershipResponse partnership = PartnershipResponse(
    success: true,
    status: 'accepted',
    partnershipId: 5,
    partner: User(id: 7, displayName: 'Alex'),
  );

  @override
  Future<ResultWrapper<PartnershipResponse>> getPartnership() async {
    partnershipFetches += 1;
    return Success(partnership);
  }

  @override
  Future<ResultWrapper<PartnershipCancellation?>> getCancellation() async {
    cancellationFetches += 1;
    return const Success<PartnershipCancellation?>(null);
  }

  @override
  Future<ResultWrapper<User>> fetchPartnerProfile() async {
    partnerProfileFetches += 1;
    return Success(partnership.partner!);
  }

  @override
  Future<ResultWrapper<List<PartnershipInvitation>>>
      getPendingInvitations() async {
    invitationFetches += 1;
    return const Success<List<PartnershipInvitation>>(
        <PartnershipInvitation>[]);
  }
}

class _RecordingUserRepository extends UserRepository {
  int profileFetches = 0;

  @override
  Future<ResultWrapper<User>> fetchProfile() async {
    profileFetches += 1;
    return Success(
      User(id: 1, displayName: 'Me', partnershipCode: 'CODE12'),
    );
  }
}

class _NoopAuthRepository extends AuthRepository {}

class _RouteRecorder extends NavigatorObserver {
  final List<String?> pushed = [];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushed.add(route.settings.name);
  }
}

/// Yields to the real async event loop, then drains the fake zone.
///
/// `ProfileState` persists through `StorageService._saveJson`, which runs
/// `compute()` on an isolate. An isolate is real asynchronous work, so the
/// future never resolves inside the fake-async zone; the profile load stalls
/// after `_userProfile` is set until the real event loop runs.
Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final stopwatch = Stopwatch()..start();
  while (!done() && stopwatch.elapsed < timeout) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
    await tester.pump();
  }
  expect(done(), isTrue, reason: 'condition not met within $timeout');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    installMockSecureStorage();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    PartnershipRepository.clearPartnershipCache();
  });

  Future<void> pumpPartnerScreen(
    WidgetTester tester, {
    required AuthState auth,
    required ProfileState profile,
    required PartnerState partner,
    NavigatorObserver? observer,
  }) async {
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
          navigatorObservers: [if (observer != null) observer],
          home: const PartnerScreen(),
          routes: {
            AppRoutes.mainShell: (_) =>
                const Scaffold(body: Text('main-shell')),
            AppRoutes.partner: (_) => const PartnerScreen(),
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('an authenticated session drives the real startup loads',
      (tester) async {
    final partnershipRepo = _RecordingPartnershipRepository();
    final userRepo = _RecordingUserRepository();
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

    await auth.setLoginData(
      accessToken: 'access-token',
      user: User(id: 1, displayName: 'Me', partnershipCode: 'CODE12'),
    );

    await pumpPartnerScreen(
      tester,
      auth: auth,
      profile: profile,
      partner: partner,
    );
    // Let the real isolate-backed cache write inside the profile load finish
    // and the coalesced state notification reach the tree.
    await _pumpUntil(
      tester,
      () =>
          profile.partnerProfile?.id == 7 &&
          find.text('Alex').evaluate().isNotEmpty,
    );

    expect(auth.isLoggedIn, isTrue);
    expect(profile.userProfile?.id, 1);
    expect(profile.partnerProfile?.displayName, 'Alex');
    expect(partner.partner?.id, 7);

    // initState is the only caller: the screen loads the profile, invitations
    // and partnership exactly once, and ProfileState loads its partner too.
    expect(userRepo.profileFetches, 1);
    expect(partnershipRepo.partnerProfileFetches, 1);
    expect(partnershipRepo.invitationFetches, 1);
    expect(partnershipRepo.partnershipFetches, 2);
    expect(partnershipRepo.cancellationFetches, 1);

    expect(find.text('Alex'), findsOneWidget);
    expect(find.text('CODE12'), findsOneWidget);
    expect(find.text('Collega un partner'), findsNothing);
  });

  testWidgets(
      'a signed-out session issues no private request and keeps no '
      'authenticated residue', (tester) async {
    final partnershipRepo = _RecordingPartnershipRepository();
    final userRepo = _RecordingUserRepository();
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

    await pumpPartnerScreen(
      tester,
      auth: auth,
      profile: profile,
      partner: partner,
      observer: observer,
    );

    expect(auth.isLoggedIn, isFalse);
    expect(await StorageService.getUserId(), isNull);

    expect(userRepo.profileFetches, 0);
    expect(partnershipRepo.partnerProfileFetches, 0);
    expect(partnershipRepo.invitationFetches, 0);
    expect(partnershipRepo.partnershipFetches, 0);
    expect(partnershipRepo.cancellationFetches, 0);

    expect(find.byType(PartnerScreen), findsOneWidget);
    expect(find.text('Collega un partner'), findsOneWidget);
    expect(find.text('main-shell'), findsNothing);
    expect(observer.pushed, isNot(contains(AppRoutes.mainShell)));
  });
}
