import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_secure_storage.dart';

/// Regression tests for 48.2: login keeps the session when the post-sign-in
/// partner lookup or reconciliation fails, but the failure is logged and
/// surfaced through the non-blocking AuthState message channel.
const String _kInstallationId =
    'fid-registered-by-the-login-partnership-test-0123456789';

class _FakeAuthRepository extends AuthRepository {
  static final sb.Session _session = sb.Session(
    accessToken: 'access-token',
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

  @override
  Future<ResultWrapper<void>> updateInstallationId(String installationId,
          {String? locale}) async =>
      const Success(null);
}

class _FakeUserRepository extends UserRepository {
  @override
  Future<ResultWrapper<User>> fetchProfileByAuthId(String authId) async =>
      Success(User(
        id: 1,
        email: 'user@example.com',
        authId: authId,
        displayName: 'Alex',
      ));
}

class _ScriptedPartnershipRepository extends PartnershipRepository {
  _ScriptedPartnershipRepository(this._responses);

  final List<Future<ResultWrapper<PartnershipResponse>> Function()> _responses;
  int calls = 0;

  @override
  Future<ResultWrapper<PartnershipResponse>> getPartnership() {
    final index = calls < _responses.length ? calls : _responses.length - 1;
    calls++;
    return _responses[index]();
  }
}

class _SyncFailingAuthState extends AuthState {
  _SyncFailingAuthState({
    super.authRepo,
    super.userRepo,
    super.partnershipRepo,
    super.captchaTokenProvider,
  });

  bool failSync = true;

  @override
  Future<void> syncPartnership(PartnershipResponse? partnership) async {
    if (failSync) {
      throw const AppError(
        code: ErrorCodes.localStorageError,
        message: 'storage failed',
      );
    }
    await super.syncPartnership(partnership);
  }
}

PartnershipResponse _acceptedPartnership() => PartnershipResponse(
      success: true,
      status: 'accepted',
      partnershipId: 42,
      partner: User(id: 7, displayName: 'Kim'),
    );

Future<List<String>> _capturingOutput(Future<void> Function() body) async {
  final lines = <String>[];
  await runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      print: (self, parent, zone, line) => lines.add(line),
    ),
  );
  return lines;
}

AuthState _stateWith(
  AuthRepository authRepo,
  PartnershipRepository partnershipRepo,
) =>
    AuthState(
      authRepo: authRepo,
      userRepo: _FakeUserRepository(),
      partnershipRepo: partnershipRepo,
      captchaTokenProvider: () async => 'captcha-token',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    PartnershipRepository.clearPartnershipCache();
    LanguageHelper.setAppLocale(LanguageHelper.fallbackLocale);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    InstallationIdService.installationIdOverride = () async => _kInstallationId;
  });

  tearDown(() {
    InstallationIdService.installationIdOverride = null;
    debugDefaultTargetPlatformOverride = null;
  });

  test('throwing partnership lookup keeps session, logs, notifies and recovers',
      () async {
    final partnershipRepo = _ScriptedPartnershipRepository([
      () async => throw const AppError(
        code: ErrorCodes.dbRead001,
        message: 'lookup failed',
      ),
      () async => Success(_acceptedPartnership()),
    ]);
    final state = _stateWith(_FakeAuthRepository(), partnershipRepo);

    final output = await _capturingOutput(() async {
      expect(await state.login('user@example.com', 'password'), isTrue);
    });

    expect(state.isLoggedIn, isTrue);
    expect(state.hasPartner, isFalse);
    expect(state.message, LanguageHelper.appLoc.auth_partnerSyncFailed);
    expect(output.join('\n'), contains(ErrorCodes.dbRead001));

    await state.refreshPartnershipFromRealtime();
    expect(state.hasPartner, isTrue);
    expect(state.partnerId, 7);
    expect(state.partnershipId, 42);
  });

  test('failed partnership lookup result keeps session, logs, notifies and recovers',
      () async {
    final partnershipRepo = _ScriptedPartnershipRepository([
      () async => const NetworkError<PartnershipResponse>(message: 'offline'),
      () async => Success(_acceptedPartnership()),
    ]);
    final state = _stateWith(_FakeAuthRepository(), partnershipRepo);

    final output = await _capturingOutput(() async {
      expect(await state.login('user@example.com', 'password'), isTrue);
    });

    expect(state.isLoggedIn, isTrue);
    expect(state.hasPartner, isFalse);
    expect(state.message, LanguageHelper.appLoc.auth_partnerSyncFailed);
    expect(output.join('\n'), contains(ErrorCodes.localNetworkError));

    await state.refreshPartnershipFromRealtime();
    expect(state.hasPartner, isTrue);
    expect(state.partnerId, 7);
  });

  test('partnership sync failure keeps session, logs, notifies and recovers',
      () async {
    final partnershipRepo = _ScriptedPartnershipRepository([
      () async => Success(_acceptedPartnership()),
      () async => Success(_acceptedPartnership()),
    ]);
    final state = _SyncFailingAuthState(
      authRepo: _FakeAuthRepository(),
      userRepo: _FakeUserRepository(),
      partnershipRepo: partnershipRepo,
      captchaTokenProvider: () async => 'captcha-token',
    );

    final output = await _capturingOutput(() async {
      expect(await state.login('user@example.com', 'password'), isTrue);
    });

    expect(state.isLoggedIn, isTrue);
    expect(state.hasPartner, isFalse);
    expect(state.message, LanguageHelper.appLoc.auth_partnerSyncFailed);
    expect(output.join('\n'), contains(ErrorCodes.localStorageError));

    state.failSync = false;
    await state.refreshPartnershipFromRealtime();
    expect(state.hasPartner, isTrue);
    expect(state.partnerId, 7);
  });
}
