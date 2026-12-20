import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import 'package:justus/all_imports.dart';
import 'package:justus/main.dart' show generateAppRoute;
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';

class _SequencePartnerRepository extends PartnershipRepository {
  _SequencePartnerRepository(this.responses);

  final List<ResultWrapper<PartnershipResponse>> responses;
  final List<ResultWrapper<PartnershipResponse>> served = [];
  int _index = 0;

  @override
  Future<ResultWrapper<PartnershipResponse>> getPartnership() async {
    final res = responses[_index < responses.length ? _index : responses.length - 1];
    _index++;
    served.add(res);
    return res;
  }

  @override
  Future<ResultWrapper<PartnershipCancellation?>> getCancellation() async =>
      const Success<PartnershipCancellation?>(null);
}

class _FakeAuthRepository extends AuthRepository {
  static final sb.Session _session = sb.Session(
    accessToken: 'jwt-token',
    refreshToken: 'refresh-token',
    tokenType: 'bearer',
    user: const sb.User(
      id: 'auth-uuid',
      appMetadata: {},
      userMetadata: {},
      aud: 'authenticated',
      email: 'user@example.com',
      createdAt: '2026-05-01T00:00:00.000Z',
    ),
  );

  @override
  sb.Session? get currentSession => _session;

  @override
  Future<ResultWrapper<Map<String, dynamic>>> checkLoginRisk(
          String email, String deviceFingerprint) async =>
      const Success<Map<String, dynamic>>({'success': true});

  @override
  Future<ResultWrapper<Map<String, dynamic>>> bindSession(
          String deviceFingerprint) async =>
      const Success<Map<String, dynamic>>({'bindingSecret': 'secret'});

  @override
  Future<sb.AuthResponse> signInWithPassword({
    required String email,
    required String password,
    required String captchaToken,
  }) async =>
      sb.AuthResponse(session: _session, user: _session.user);
}

class _FakeUserRepository extends UserRepository {
  @override
  Future<ResultWrapper<User>> fetchProfileByAuthId(String authId) async =>
      Success(User(id: 42, displayName: 'Fede'));
}

class _NoopProfileState extends ProfileState {
  static final _completedAt = DateTime.utc(2026);

  @override
  Future<void> loadProfile({bool force = false}) async {}

  @override
  Future<ResultWrapper<User>> fetchProfileForRouting() async => Success(
    User(
      id: 42,
      displayName: 'Fede',
      profileOnboardingCompletedAt: _completedAt,
    ),
  );

  @override
  User? get userProfile => User(
    id: 42,
    displayName: 'Fede',
    profileOnboardingCompletedAt: _completedAt,
  );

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

Future<void> _pumpFrames(WidgetTester tester, [int frames = 8]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    installMockPathProvider();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    PartnershipRepository.clearPartnershipCache();
    InstallationIdService.installationIdOverride = () async => '';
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

  testWidgets(
    'real login with a failed partnership lookup lands on MainShell after the route-time lookup succeeds',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final partner = User(id: 77, displayName: 'Claretta');
      final repo = _SequencePartnerRepository([
        const NetworkError<PartnershipResponse>(),
        Success(PartnershipResponse(
          success: true,
          partnershipId: 9001,
          status: 'accepted',
          partner: partner,
          userIdA: 42,
          userIdB: 77,
          coupleOnboardingUser1CompletedAt: DateTime.utc(2026, 1, 2),
        )),
      ]);

      final authState = AuthState(
        authRepo: _FakeAuthRepository(),
        userRepo: _FakeUserRepository(),
        partnershipRepo: repo,
        captchaTokenProvider: () async => 'captcha-token',
      );
      final partnerState = PartnerState(repository: repo);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthState>.value(value: authState),
            ChangeNotifierProvider<PartnerState>.value(value: partnerState),
            ChangeNotifierProvider<ProfileState>(
                create: (_) => _NoopProfileState()),
            ChangeNotifierProvider<HomepageState>(
                create: (_) => _NoopHomepageState()),
            ChangeNotifierProvider<MoodState>(create: (_) => _NoopMoodState()),
            ChangeNotifierProvider<BucketState>(
                create: (_) => _NoopBucketState()),
          ],
          child: MaterialApp(
            navigatorKey: ErrorHandler.navigatorKey,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            home: const LoginScreen(),
            onGenerateRoute: generateAppRoute,
          ),
        ),
      );
      await _pumpFrames(tester);

      await tester.enterText(
          find.byType(TextField).at(0), 'user@example.com');
      await tester.enterText(find.byType(TextField).at(1), 'Password1!');
      await tester.tap(find.byType(VPButton));
      await _pumpFrames(tester);

      // Login lookup failed first, the route-time resolver lookup then
      // succeeded, and the guarded MainShell entry re-resolved to MainShell.
      expect(repo.served, hasLength(3));
      expect(repo.served.first, isA<NetworkError<PartnershipResponse>>());
      expect(repo.served[1], isA<Success<PartnershipResponse>>());
      expect(repo.served[2], isA<Success<PartnershipResponse>>());
      expect(authState.isLoggedIn, isTrue);
      expect(authState.hasPartner, isTrue);
      expect(authState.partnerId, 77);
      expect(authState.partnershipId, 9001);
      expect(partnerState.partner?.id, 77);
      expect(find.byType(MainShell), findsOneWidget);
      expect(find.byType(PartnerScreen), findsNothing);
    },
  );

  testWidgets(
    'failed route-time lookup does not clear an already known partner',
    (tester) async {
      final repo = _SequencePartnerRepository([
        const NetworkError<PartnershipResponse>(),
      ]);
      final authState = AuthState(partnershipRepo: repo);
      final partnerState = PartnerState(repository: repo);

      await authState.setLoginData(
        accessToken: 'jwt-token',
        user: User(id: 42, displayName: 'Fede'),
      );
      await authState.setPartner(
        partnerId: 77,
        displayName: 'Claretta',
        partnershipId: 9001,
      );

      late String resolvedRoute;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthState>.value(value: authState),
            ChangeNotifierProvider<PartnerState>.value(value: partnerState),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  try {
                    resolvedRoute =
                        await AuthNavigationUtils.determinePostAuthRouteName(
                          context,
                        );
                  } catch (_) {
                    resolvedRoute =
                        AuthNavigationUtils.fallbackPostAuthRouteName(context);
                  }
                },
                child: const Text('Route'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Route'));
      await tester.pumpAndSettle();

      expect(resolvedRoute, AppRoutes.mainShell);
      expect(authState.hasPartner, isTrue);
    },
  );

  testWidgets(
    'successful route-time lookup with no partner clears stale AuthState and routes to PartnerScreen',
    (tester) async {
      final repo = _SequencePartnerRepository([
        Success(PartnershipResponse(success: true)),
      ]);
      final authState = AuthState(partnershipRepo: repo);
      final partnerState = PartnerState(repository: repo);

      await authState.setLoginData(
        accessToken: 'jwt-token',
        user: User(id: 42, displayName: 'Fede'),
      );
      await authState.setPartner(
        partnerId: 77,
        displayName: 'Claretta',
        partnershipId: 9001,
      );

      late String resolvedRoute;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthState>.value(value: authState),
            ChangeNotifierProvider<PartnerState>.value(value: partnerState),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  try {
                    resolvedRoute =
                        await AuthNavigationUtils.determinePostAuthRouteName(
                          context,
                        );
                  } catch (_) {
                    resolvedRoute =
                        AuthNavigationUtils.fallbackPostAuthRouteName(context);
                  }
                },
                child: const Text('Route'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Route'));
      await tester.pumpAndSettle();

      expect(resolvedRoute, AppRoutes.partner);
      expect(authState.hasPartner, isFalse);
      expect(partnerState.partner, isNull);
    },
  );
}
