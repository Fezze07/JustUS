import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User, AuthState;

import 'package:justus/all_imports.dart';

/// A successfully authenticated identity, ready for [AuthState.setLoginData].
class AuthenticatedSession {
  const AuthenticatedSession({
    required this.accessToken,
    required this.user,
  });

  final String accessToken;
  final User user;
}

/// Low-level authentication and session operations.
///
/// It owns the Supabase calls, captcha and login-risk reporting, error mapping
/// and session binding. [AuthState] keeps the observable fields, loading state,
/// messages and orchestration; this class never touches them.
class AuthSessionService {
  AuthSessionService({
    required AuthRepository authRepo,
    required UserRepository userRepo,
    Future<String?> Function()? captchaTokenProvider,
  })  : _authRepo = authRepo,
        _userRepo = userRepo,
        _captchaTokenProvider = captchaTokenProvider;

  final AuthRepository _authRepo;
  final UserRepository _userRepo;
  final Future<String?> Function()? _captchaTokenProvider;

  Session? get currentSession => _authRepo.currentSession;
  Stream<dynamic> get onAuthStateChange => _authRepo.onAuthStateChange;

  /// Determines the correct redirect URL based on the platform.
  /// - Mobile apps use deep links (justus://)
  /// - Web and Desktop use the server-side callback URL
  String get emailRedirectTo {
    if (kIsWeb) return ApiConfig.appUrl(ApiRoutes.authCallbackPath);

    if (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS) {
      return 'justus://auth/callback';
    }

    return ApiConfig.appUrl(ApiRoutes.authCallbackPath);
  }

  Future<String> _requireCaptchaToken() async {
    final token =
        await (_captchaTokenProvider?.call() ?? CaptchaService.getCaptchaToken());
    if (token == null) {
      throw const AppError(
          code: ErrorCodes.localUnknown, message: 'Captcha failed');
    }
    return token;
  }

  Future<void> _checkLoginRisk(String email) async {
    try {
      final deviceFingerprint =
          await InstallationIdService.getDeviceFingerprint();
      final result = await _authRepo.checkLoginRisk(email, deviceFingerprint);

      if (result is GenericError<Map<String, dynamic>> && result.code == 429) {
        throw const AppError(
          code: ErrorCodes.secBlock002,
          message: 'Troppi tentativi di login. Riprova tra poco.',
        );
      }
    } catch (e) {
      if (e is AppError) rethrow;
      // Other errors (network, etc) are ignored here to allow login attempt
      // but if it's a specific block, we want to stop.
    }
  }

  /// Feeds the backend strike engine after a credential failure. Best-effort by
  /// design: a report that fails must never replace the wrong-password error.
  Future<void> _reportFailedLogin(String email, String reason) async {
    try {
      final deviceFingerprint =
          await InstallationIdService.getDeviceFingerprint();
      final result = await _authRepo.reportFailedLogin(
        email,
        deviceFingerprint,
        reason,
      );
      if (result is GenericError<Map<String, dynamic>>) {
        AnsiLogger.error('Failed login not recorded (${result.code}): $result',
            tag: 'AuthState');
      }
    } catch (e) {
      AnsiLogger.error('Failed login report error: $e', tag: 'AuthState');
    }
  }

  Future<AuthenticatedSession> signIn(String email, String password) async {
    await _checkLoginRisk(email);
    final captchaToken = await _requireCaptchaToken();

    final AuthResponse res;
    try {
      res = await _authRepo.signInWithPassword(
        email: email,
        password: password,
        captchaToken: captchaToken,
      );
    } on AuthRetryableFetchException {
      // Offline / GoTrue 5xx / 429: a transient outage must not be counted as
      // a wrong password or feed the backend lockout.
      throw AppError.network();
    } on AuthException catch (e) {
      await _reportFailedLogin(email, 'invalid_credentials');
      throw AppError(
          code: ErrorCodes.authFailCred,
          message: e.message,
          severity: ErrorSeverity.high);
    }

    if (res.user == null || res.session == null) {
      await _reportFailedLogin(email, 'no_user_data');
      throw const AppError(
          code: ErrorCodes.authFailCred,
          message: 'Login failed: no user data');
    }

    final user = await fetchProfileByAuthId(res.user!.id);
    if (user == null) {
      throw const AppError(
          code: ErrorCodes.dbNotFound001,
          message: 'Profilo utente non trovato nel database');
    }

    return AuthenticatedSession(
      accessToken: res.session!.accessToken,
      user: user,
    );
  }

  Future<void> signUp({
    required String email,
    required String password,
    required String name,
  }) async {
    final captchaToken = await _requireCaptchaToken();

    final AuthResponse res;
    try {
      res = await _authRepo.signUp(
        email: email,
        password: password,
        data: {'username': name},
        emailRedirectTo: emailRedirectTo,
        captchaToken: captchaToken,
      );
    } on AuthException catch (e) {
      throw AppError(
          code: ErrorCodes.authFailCred,
          message: e.message,
          severity: ErrorSeverity.high);
    }

    if (res.user == null) {
      throw const AppError(
          code: ErrorCodes.authFailCred,
          message: 'Registrazione fallita: utente non creato');
    }

    // Supabase answers an already-confirmed email with a fake success
    // (`identities: []`): no email is sent and the password is ignored.
    if (res.user!.identities?.isEmpty ?? false) {
      throw AppError(
          code: ErrorCodes.authEmailExists,
          message: LanguageHelper.appLoc.error_authEmailExists,
          severity: ErrorSeverity.medium);
    }

    AnsiLogger.auth('Auth user creato: ${res.user!.id}', tag: 'Register');

    // Email verification is mandatory: if Supabase still returns a session
    // (confirmations disabled on the project), revoke it immediately so the
    // email confirmation cannot be bypassed.
    if (res.session != null) {
      AnsiLogger.auth(
          'Sessione non attesa alla registrazione: signOut per imporre la verifica email',
          tag: 'Register');
      try {
        await _authRepo.signOut();
      } catch (e) {
        AnsiLogger.error('SignOut dopo registrazione fallito: $e',
            tag: 'Register');
      }
    }
  }

  Future<void> resetPassword(String email) async {
    await _authRepo.resetPassword(
      email: email,
      redirectTo: emailRedirectTo,
    );
  }

  Future<void> updatePasswordWithoutCurrent(String newPassword) async {
    final result = await _authRepo.updatePasswordWithoutCurrent(newPassword);
    if (result is GenericError<void>) {
      final detail = result.details;
      throw detail is AppError
          ? detail
          : AppError(
              code: result.code?.toString() ?? ErrorCodes.authFailCred,
              message: result.message ?? 'Password update failed',
            );
    } else if (result is NetworkError<void>) {
      throw AppError.network();
    }
  }

  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final email = _authRepo.currentSession?.user.email;
    if (email == null || email.isEmpty) {
      throw const AppError(
        code: ErrorCodes.authFail001,
        message: 'No active session',
      );
    }

    final captchaToken = await _requireCaptchaToken();

    final AuthResponse res;
    try {
      res = await _authRepo.signInWithPassword(
        email: email,
        password: currentPassword,
        captchaToken: captchaToken,
      );
    } on AuthRetryableFetchException {
      throw AppError.network();
    } on AuthException catch (e) {
      throw AppError(
        code: ErrorCodes.authFailCurrent,
        message: e.message,
        severity: ErrorSeverity.high,
      );
    }

    if (res.user == null || res.session == null) {
      throw const AppError(
        code: ErrorCodes.authFailCred,
        message: 'Re-authentication failed',
      );
    }

    final result =
        await _authRepo.changePassword(currentPassword, newPassword);
    if (result is GenericError<void>) {
      final detail = result.details;
      throw detail is AppError
          ? detail
          : AppError(
              code: result.code?.toString() ?? ErrorCodes.authFailCred,
              message: result.message ?? 'Password change failed',
            );
    } else if (result is NetworkError<void>) {
      throw AppError.network();
    }
  }

  /// Binds the current session to this device and caches the binding secret so
  /// subsequent signed requests can prove the session/installation pair.
  Future<void> syncBackendSession() async {
    if (_authRepo.currentSession == null) {
      return;
    }

    try {
      final deviceFingerprint =
          await InstallationIdService.getDeviceFingerprint();
      final result = await _authRepo.bindSession(deviceFingerprint);

      final value = result.valueOrNull;
      if (value != null) {
        final bindingSecret = value['bindingSecret'];
        if (bindingSecret is String && bindingSecret.isNotEmpty) {
          ApiService.setCachedRequestBindingSecret(bindingSecret);
          await StorageService.saveRequestBindingSecret(bindingSecret);
          AnsiLogger.auth('Session bound, binding secret saved.',
              tag: 'AuthState');
        }
      } else if (result.isError) {
        AnsiLogger.error('Session bind network error', tag: 'AuthState');
      }
    } catch (e) {
      AnsiLogger.error('_syncBackendSession exception: $e', tag: 'AuthState');
    }
  }

  /// Completes a signup confirmation, returning the confirmed email to prefill
  /// the login screen. The caller applies the pending-email state and message.
  Future<String?> completeSignupConfirmation(
    Session? session, {
    String? fallbackEmail,
  }) async {
    final storedEmail =
        fallbackEmail ?? await StorageService.getPendingSignupEmail();
    await StorageService.clearPendingSignupEmail();

    final rawEmail = session?.user.email ?? storedEmail;
    final confirmedEmail = rawEmail?.trim();
    if (confirmedEmail == null || confirmedEmail.isEmpty) {
      return null;
    }

    if (session != null) {
      try {
        await _authRepo.signOut();
      } catch (e) {
        AnsiLogger.error('SignOut after signup confirmation failed: $e',
            tag: 'AuthState');
      }
    }

    return confirmedEmail;
  }

  Future<User?> fetchProfileByAuthId(String authId) async {
    final result = await _userRepo.fetchProfileByAuthId(authId);
    return result.valueOrNull;
  }

  Future<void> signOutQuietly() async {
    try {
      await _authRepo.signOut();
    } catch (e) {
      AnsiLogger.error('Sign out failed: $e', tag: 'AuthState');
    }
  }
}
