import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_secure_storage.dart';

class _FakePartnershipRepository extends PartnershipRepository {
  _FakePartnershipRepository(this.result);

  ResultWrapper<PartnershipResponse> result;
  int calls = 0;

  @override
  Future<ResultWrapper<PartnershipResponse>> getPartnership() async {
    calls += 1;
    return result;
  }
}

class _FakeUserRepository extends UserRepository {
  _FakeUserRepository(this.result);

  ResultWrapper<User> result;
  int calls = 0;

  @override
  Future<ResultWrapper<User>> fetchProfile() async {
    calls += 1;
    return result;
  }
}

class _Harness {
  _Harness({
    required this.authState,
    required this.partnerState,
    required this.profileState,
    required this.partnershipRepo,
    required this.userRepo,
  });

  final AuthState authState;
  final PartnerState partnerState;
  final ProfileState profileState;
  final _FakePartnershipRepository partnershipRepo;
  final _FakeUserRepository userRepo;
}

Future<_Harness> _buildHarness({
  bool loggedIn = true,
  ResultWrapper<PartnershipResponse>? partnership,
  ResultWrapper<User>? profile,
}) async {
  final partnershipRepo = _FakePartnershipRepository(
    partnership ?? Success(PartnershipResponse(success: true)),
  );
  final userRepo = _FakeUserRepository(
    profile ??
        Success(User(id: 42, profileOnboardingCompletedAt: DateTime.utc(2026))),
  );
  final authState = AuthState();
  if (loggedIn) {
    await authState.setLoginData(
      accessToken: 'jwt-token',
      user: User(id: 42, displayName: 'Fede'),
    );
  }

  return _Harness(
    authState: authState,
    partnerState: PartnerState(repository: partnershipRepo),
    profileState: ProfileState(
      userRepo: userRepo,
      partnershipRepo: partnershipRepo,
    ),
    partnershipRepo: partnershipRepo,
    userRepo: userRepo,
  );
}

PartnershipResponse _acceptedPartnership({
  int userIdA = 42,
  int userIdB = 77,
  DateTime? user1CompletedAt,
  DateTime? user2CompletedAt,
}) {
  return PartnershipResponse(
    success: true,
    partnershipId: 9001,
    status: 'accepted',
    partner: User(
      id: userIdA == 42 ? userIdB : userIdA,
      displayName: 'Partner',
    ),
    userIdA: userIdA,
    userIdB: userIdB,
    coupleOnboardingUser1CompletedAt: user1CompletedAt,
    coupleOnboardingUser2CompletedAt: user2CompletedAt,
  );
}

Future<Object?> _resolve(
  WidgetTester tester,
  _Harness harness, {
  bool destination = false,
}) async {
  late BuildContext context;
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthState>.value(value: harness.authState),
        ChangeNotifierProvider<PartnerState>.value(value: harness.partnerState),
        ChangeNotifierProvider<ProfileState>.value(value: harness.profileState),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (ctx) {
            context = ctx;
            return const SizedBox.shrink();
          },
        ),
      ),
    ),
  );
  return tester.runAsync(() async {
    try {
      return destination
          ? await AuthNavigationUtils.determinePostAuthDestination(context)
          : await AuthNavigationUtils.determinePostAuthRouteName(context);
    } catch (error) {
      return error;
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    PartnershipRepository.clearPartnershipCache();
  });

  testWidgets('unauthenticated user resolves to login without fetching', (
    tester,
  ) async {
    final harness = await _buildHarness(loggedIn: false);

    final result = await _resolve(tester, harness);

    expect(result, AppRoutes.login);
    expect(harness.partnershipRepo.calls, 0);
    expect(harness.userRepo.calls, 0);
  });

  testWidgets('user without an accepted partnership resolves to partner', (
    tester,
  ) async {
    final harness = await _buildHarness(
      partnership: Success(PartnershipResponse(success: true)),
    );

    final result = await _resolve(tester, harness);

    expect(result, AppRoutes.partner);
    expect(harness.partnershipRepo.calls, 1);
    expect(harness.userRepo.calls, 0);
  });

  testWidgets('partnership fetch error propagates without onboarding route', (
    tester,
  ) async {
    final harness = await _buildHarness(
      partnership: const NetworkError<PartnershipResponse>(),
    );

    final result = await _resolve(tester, harness);

    expect(result, isA<NetworkError<PartnershipResponse>>());
    expect(harness.userRepo.calls, 0);
  });

  testWidgets('profile fetch error propagates without onboarding route', (
    tester,
  ) async {
    final harness = await _buildHarness(
      partnership: Success(_acceptedPartnership()),
      profile: const NetworkError<User>(),
    );

    final result = await _resolve(tester, harness);

    expect(result, isA<NetworkError<User>>());
    expect(harness.partnershipRepo.calls, 1);
    expect(harness.userRepo.calls, 1);
  });

  testWidgets(
    'missing personal onboarding timestamp resolves to personal onboarding',
    (tester) async {
      final harness = await _buildHarness(
        partnership: Success(
          _acceptedPartnership(
            user1CompletedAt: DateTime.utc(2026, 1, 2),
            user2CompletedAt: DateTime.utc(2026, 1, 2),
          ),
        ),
        profile: Success(User(id: 42)),
      );

      final result = await _resolve(tester, harness);

      expect(result, AppRoutes.onboardingProfile);
    },
  );

  testWidgets('user_1 missing couple timestamp resolves to couple onboarding', (
    tester,
  ) async {
    final harness = await _buildHarness(
      partnership: Success(
        _acceptedPartnership(user2CompletedAt: DateTime.utc(2026, 1, 2)),
      ),
    );

    final result = await _resolve(tester, harness);

    expect(result, AppRoutes.onboardingCouple);
  });

  testWidgets('user_2 missing couple timestamp resolves to couple onboarding', (
    tester,
  ) async {
    final harness = await _buildHarness(
      partnership: Success(
        _acceptedPartnership(
          userIdA: 77,
          userIdB: 42,
          user1CompletedAt: DateTime.utc(2026, 1, 2),
        ),
      ),
    );

    final result = await _resolve(tester, harness);

    expect(result, AppRoutes.onboardingCouple);
  });

  testWidgets('user_1 completed couple timestamp resolves to main shell', (
    tester,
  ) async {
    final harness = await _buildHarness(
      partnership: Success(
        _acceptedPartnership(user1CompletedAt: DateTime.utc(2026, 1, 2)),
      ),
    );

    final result = await _resolve(tester, harness);

    expect(result, AppRoutes.mainShell);
  });

  testWidgets('user_2 completed couple timestamp resolves to main shell', (
    tester,
  ) async {
    final harness = await _buildHarness(
      partnership: Success(
        _acceptedPartnership(
          userIdA: 77,
          userIdB: 42,
          user2CompletedAt: DateTime.utc(2026, 1, 2),
        ),
      ),
    );

    final result = await _resolve(tester, harness);

    expect(result, AppRoutes.mainShell);
  });

  testWidgets('completed onboarding resolves to main shell', (tester) async {
    final harness = await _buildHarness(
      partnership: Success(
        _acceptedPartnership(
          user1CompletedAt: DateTime.utc(2026, 1, 2),
          user2CompletedAt: DateTime.utc(2026, 1, 2),
        ),
      ),
    );

    final result = await _resolve(tester, harness);

    expect(result, AppRoutes.mainShell);
  });

  testWidgets(
    'accepted partnership without the current user propagates error',
    (tester) async {
      final harness = await _buildHarness(
        partnership: Success(_acceptedPartnership(userIdA: 77, userIdB: 88)),
      );

      final result = await _resolve(tester, harness);

      expect(result, isA<StateError>());
    },
  );

  testWidgets('destination maps personal onboarding', (tester) async {
    final harness = await _buildHarness(
      partnership: Success(_acceptedPartnership()),
      profile: Success(User(id: 42)),
    );

    final destination = await _resolve(tester, harness, destination: true);

    expect(destination, isA<PersonalOnboardingScreen>());
  });

  testWidgets('destination maps couple onboarding', (tester) async {
    final harness = await _buildHarness(
      partnership: Success(_acceptedPartnership()),
    );

    final destination = await _resolve(tester, harness, destination: true);

    expect(destination, isA<CoupleOnboardingScreen>());
  });
}
