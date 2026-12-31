import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_secure_storage.dart';

/// Focused tests for the authentication/session collaborator extracted from
/// AuthState (34.6): credential and risk-error mapping, signup confirmation and
/// re-authentication for a password change.
class _FakeAuthRepository extends AuthRepository {
  sb.Session? session;
  Object? signInError;
  sb.AuthResponse? signInResponse;
  sb.AuthResponse? signUpResponse;
  Object? signUpError;

  final List<String> reports = [];
  int signOutCalls = 0;
  int changePasswordCalls = 0;

  @override
  sb.Session? get currentSession => session;

  @override
  Future<sb.AuthResponse> signInWithPassword({
    required String email,
    required String password,
    required String captchaToken,
  }) async {
    final error = signInError;
    if (error != null) throw error;
    return signInResponse ?? sb.AuthResponse();
  }

  @override
  Future<sb.AuthResponse> signUp({
    required String email,
    required String password,
    required Map<String, dynamic> data,
    required String emailRedirectTo,
    required String captchaToken,
  }) async {
    final error = signUpError;
    if (error != null) throw error;
    return signUpResponse ?? sb.AuthResponse();
  }

  @override
  Future<ResultWrapper<Map<String, dynamic>>> checkLoginRisk(
          String email, String deviceFingerprint) async =>
      const Success<Map<String, dynamic>>({'success': true, 'strikeLevel': 0});

  @override
  Future<ResultWrapper<Map<String, dynamic>>> reportFailedLogin(
      String email, String deviceFingerprint, String? reason) async {
    reports.add(reason ?? '');
    return const Success<Map<String, dynamic>>({'success': true});
  }

  @override
  Future<void> signOut() async {
    signOutCalls += 1;
    session = null;
  }

  @override
  Future<ResultWrapper<void>> changePassword(
      String currentPassword, String newPassword) async {
    changePasswordCalls += 1;
    return const Success(null);
  }
}

class _FakeUserRepository extends UserRepository {
  ResultWrapper<User> profileResult = const GenericError(message: 'missing');

  @override
  Future<ResultWrapper<User>> fetchProfileByAuthId(String authId) async =>
      profileResult;
}

sb.Session _session(String email) => sb.Session(
      accessToken: 'access-token',
      refreshToken: 'refresh-token',
      tokenType: 'bearer',
      user: sb.User(
        id: 'auth-1',
        appMetadata: const {},
        userMetadata: const {},
        aud: 'authenticated',
        createdAt: DateTime(2026).toIso8601String(),
        email: email,
      ),
    );

sb.AuthResponse _signInResponse(String email) => sb.AuthResponse(
      user: _session(email).user,
      session: _session(email),
    );

AuthSessionService _service(
  _FakeAuthRepository repo, {
  _FakeUserRepository? users,
  Future<String?> Function()? captcha,
}) =>
    AuthSessionService(
      authRepo: repo,
      userRepo: users ?? _FakeUserRepository(),
      captchaTokenProvider: captcha ?? () async => 'captcha-ok',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    LanguageHelper.setAppLocale(LanguageHelper.fallbackLocale);
  });

  test('signIn returns the authenticated identity and its profile', () async {
    final repo = _FakeAuthRepository()
      ..signInResponse = _signInResponse('user@example.com');
    final users = _FakeUserRepository()
      ..profileResult = Success(User(
        id: 1,
        email: 'user@example.com',
        authId: 'auth-1',
        displayName: 'Alex',
      ));

    final authenticated =
        await _service(repo, users: users).signIn('user@example.com', 'pw');

    expect(authenticated.accessToken, 'access-token');
    expect(authenticated.user.username, 'Alex');
    expect(repo.reports, isEmpty);
  });

  test('a wrong password is mapped to authFailCred and reported once',
      () async {
    final repo = _FakeAuthRepository()
      ..signInError = const sb.AuthException('Invalid login credentials');

    await expectLater(
      _service(repo).signIn('user@example.com', 'wrong'),
      throwsA(isA<AppError>()
          .having((e) => e.code, 'code', ErrorCodes.authFailCred)),
    );

    expect(repo.reports, ['invalid_credentials']);
  });

  test('an unconfirmed email maps to authEmailNotConfirmed and is not reported',
      () async {
    final repo = _FakeAuthRepository()
      ..signInError = const sb.AuthException(
        'Email not confirmed',
        code: 'email_not_confirmed',
      );

    await expectLater(
      _service(repo).signIn('user@example.com', 'pw'),
      throwsA(isA<AppError>()
          .having((e) => e.code, 'code', ErrorCodes.authEmailNotConfirmed)),
    );

    expect(repo.reports, isEmpty);
    expect(
      ErrorCodes.userMessage(
          ErrorCodes.authEmailNotConfirmed, AppLocalizationsEn()),
      'Your email is not confirmed yet. Check your inbox and click the '
      'confirmation link, then log in again.',
    );
    expect(
      ErrorCodes.userMessage(
          ErrorCodes.authEmailNotConfirmed, AppLocalizationsIt()),
      'La tua email non è ancora confermata. Controlla la tua casella di '
      'posta e clicca il link di conferma, poi accedi di nuovo.',
    );
  });

  test('a transient outage is a network error and is not reported', () async {
    final repo = _FakeAuthRepository()
      ..signInError = sb.AuthRetryableFetchException();

    await expectLater(
      _service(repo).signIn('user@example.com', 'pw'),
      throwsA(isA<AppError>()
          .having((e) => e.code, 'code', ErrorCodes.localNetworkError)),
    );

    expect(repo.reports, isEmpty);
  });

  test('signIn requires a captcha token before hitting Supabase', () async {
    final repo = _FakeAuthRepository()
      ..signInResponse = _signInResponse('user@example.com');
    final users = _FakeUserRepository()
      ..profileResult = Success(User(id: 1, displayName: 'Alex'));

    await expectLater(
      _service(repo, users: users, captcha: () async => null)
          .signIn('user@example.com', 'pw'),
      throwsA(isA<AppError>()
          .having((e) => e.code, 'code', ErrorCodes.localUnknown)),
    );

    expect(repo.reports, isEmpty);
  });

  test('signIn fails when the auth user has no local profile', () async {
    final repo = _FakeAuthRepository()
      ..signInResponse = _signInResponse('user@example.com');

    await expectLater(
      _service(repo).signIn('user@example.com', 'pw'),
      throwsA(isA<AppError>()
          .having((e) => e.code, 'code', ErrorCodes.dbNotFound001)),
    );
  });

  test('signUp rejects an email that already has a confirmed account',
      () async {
    final user = sb.User(
      id: 'auth-1',
      appMetadata: const {},
      userMetadata: const {},
      aud: 'authenticated',
      createdAt: DateTime(2026).toIso8601String(),
      email: 'taken@example.com',
      identities: const [],
    );
    final repo = _FakeAuthRepository()
      ..signUpResponse = sb.AuthResponse(user: user);

    await expectLater(
      _service(repo).signUp(
        email: 'taken@example.com',
        password: 'pw',
        name: 'Taken',
      ),
      throwsA(isA<AppError>()
          .having((e) => e.code, 'code', ErrorCodes.authEmailExists)),
    );
  });

  test('changePassword maps a wrong current password to authFailCurrent',
      () async {
    final repo = _FakeAuthRepository()
      ..session = _session('user@example.com')
      ..signInError = const sb.AuthException('Invalid credentials');

    await expectLater(
      _service(repo).changePassword(
        currentPassword: 'old',
        newPassword: 'new',
      ),
      throwsA(isA<AppError>()
          .having((e) => e.code, 'code', ErrorCodes.authFailCurrent)),
    );

    expect(repo.changePasswordCalls, 0);
  });

  test('completeSignupConfirmation clears storage, revokes and returns the email',
      () async {
    await StorageService.savePendingSignupEmail('mario@example.com');
    final repo = _FakeAuthRepository()..session = _session('mario@example.com');

    final email = await _service(repo).completeSignupConfirmation(
      repo.session,
      fallbackEmail: 'mario@example.com',
    );

    expect(email, 'mario@example.com');
    expect(repo.signOutCalls, 1);
    expect(await StorageService.getPendingSignupEmail(), isNull);
  });
}
