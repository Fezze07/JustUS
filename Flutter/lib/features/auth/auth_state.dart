// =============================================================================
// AuthState - Global authentication state
// Manages token, current user, and partner info
// =============================================================================

import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User;

import 'package:justus/all_imports.dart';

/// Esito del cambio password, per distinguere il caso specifico in cui la
/// password attuale è errata dagli altri fallimenti (rete, captcha, …).
enum ChangePasswordResult {
  success,
  currentPasswordWrong,
  failure,
}

/// Global authentication state.
///
/// The state itself owns the UI-facing fields (identity, partner, messages,
/// loading) and the sequencing the screens rely on. The work behind them lives
/// in three collaborators: [AuthSessionService] for authentication and session
/// operations, [InstallationRegistrar] for this device's registration, locale
/// and notification-preference sync, and [PartnershipCoordinator] for the
/// pending invitations and the partnership RPCs.
class AuthState extends BaseState
    with WidgetsBindingObserver, TrailingEdgeDebounce {
  late final ApiSessionState _apiSession;
  late final AuthSessionService _session;
  late final InstallationRegistrar _installations;
  late final PartnershipCoordinator _partnerships;

  StreamSubscription<dynamic>? _authSubscription;
  StreamSubscription<String>? _installationIdSubscription;

  /// Trailing-edge window coalescing lifecycle-driven locale syncs.
  @override
  Duration get debounce => const Duration(milliseconds: 500);

  AuthState({
    AuthRepository? authRepo,
    PartnershipRepository? partnershipRepo,
    UserRepository? userRepo,
    Future<String?> Function()? captchaTokenProvider,
    Duration deviceRevokeTimeout = const Duration(seconds: 5),
    Duration sessionRevokeTimeout = const Duration(seconds: 5),
    ApiSessionState? apiSession,
  }) {
    _apiSession = apiSession ?? ApiService.defaultSessionState;
    final resolvedAuthRepo = authRepo ??
        AuthRepository(api: ApiService(sessionState: _apiSession));
    _session = AuthSessionService(
      authRepo: resolvedAuthRepo,
      userRepo: userRepo ?? UserRepository(),
      captchaTokenProvider: captchaTokenProvider,
      apiSession: _apiSession,
    );
    _installations = InstallationRegistrar(
      authRepo: resolvedAuthRepo,
      isLoggedIn: () => isLoggedIn,
      isLoggingOut: () => _isLoggingOut,
      deviceRevokeTimeout: deviceRevokeTimeout,
      sessionRevokeTimeout: sessionRevokeTimeout,
    );
    _partnerships = PartnershipCoordinator(
      repo: partnershipRepo ??
          PartnershipRepository(api: ApiService(sessionState: _apiSession)),
      isLoggedIn: () => isLoggedIn,
      isLoggingOut: () => _isLoggingOut,
      onInvitationsChanged: notifyListeners,
    );
    _partnerships.addPartnershipListener(_handlePartnershipChanged);
  }

  PartnershipCoordinator get partnershipCoordinator => _partnerships;

  void _handlePartnershipChanged() => notifyListeners();

  String? _accessToken;
  String? _username;
  int? _userId;
  String? _pendingLoginEmail;
  bool _isSigningIn = false;
  bool _isLoggingOut = false;

  /// Invoked at the end of [logout] once auth data, storage and checkpoints are
  /// cleared, so the app root can reset the feature states (F-SM7).
  void Function()? onClearFeatureStates;

  /// Returns and clears the confirmed signup email waiting to prefill
  /// [LoginScreen].
  String? consumePendingLoginEmail() {
    final email = _pendingLoginEmail;
    _pendingLoginEmail = null;
    return email;
  }

  String? get username => _username;
  int? get userId => _userId;
  int? get partnerId => _partnerships.partnerId;
  int? get partnershipId => _partnerships.partnershipId;
  String? get partnerDisplayName => _partnerships.partnerDisplayName;
  List<PartnershipInvitation> get sentInvitations =>
      _partnerships.sentInvitations;
  List<PartnershipInvitation> get receivedInvitations =>
      _partnerships.receivedInvitations;

  bool get isLoggedIn => _accessToken != null && _accessToken!.isNotEmpty;
  bool get hasPartner => _partnerships.partnerId != null;

  Future<void> init() async {
    _apiSession.onSessionExpired = () async {
      AnsiLogger.auth(
          'Session expired signal received from ApiService. Forcing logout.',
          tag: 'AuthState');
      await logout();
    };
    _apiSession.onMissingBindingSecret = _session.syncBackendSession;

    // Make init idempotent (A3)
    await _authSubscription?.cancel();
    _authSubscription = null;
    await _installationIdSubscription?.cancel();
    _installationIdSubscription = null;

    // 1. Get local identity data; the SDK owns the token pair.
    final session = _session.currentSession;
    final results = await Future.wait([
      StorageService.getUsername(),
      StorageService.getUserId(),
      StorageService.getPartnerId(),
      StorageService.getPartnerDisplayName(),
      StorageService.getPartnershipId(),
    ]);

    _accessToken = session?.accessToken;
    _username = results[0] as String?;
    _userId = results[1] as int?;
    _partnerships.restoreIdentity(
      partnerId: results[2] as int?,
      partnershipId: results[4] as int?,
      partnerDisplayName: results[3] as String?,
    );

    // Bind the storage namespace to the persisted partnership so feature
    // caches and checkpoints are never read under a different partnership
    // (F-SC8). No cache clearing at cold start — the same partnership.
    StorageService.setActivePartnership(_partnerships.partnershipId);

    // 2. Check Supabase session
    if (session == null) {
      if (_username != null ||
          _userId != null ||
          _partnerships.partnerId != null ||
          _partnerships.partnershipId != null) {
        await logout();
      }
    } else {
      final pendingSignupEmail = await StorageService.getPendingSignupEmail();
      if (_userId == null && pendingSignupEmail != null) {
        final confirmed = await _session.completeSignupConfirmation(
          session,
          fallbackEmail: pendingSignupEmail,
        );
        _applySignupConfirmation(confirmed);
      } else {
        if (_username == null || _username!.isEmpty) {
          final user = await _session.fetchProfileByAuthId(session.user.id);
          if (user != null) {
            await setLoginData(
              accessToken: session.accessToken,
              user: user,
            );
          }
        }
        await _session.syncBackendSession();

        // Register (or refresh) this installation's FID on every app start
        final installationResult = await _installations.register();
        if (installationResult != null) {
          AnsiLogger.auth('updateInstallationId (init): $installationResult',
              tag: 'AuthState');
        }
      }
    }

    // Gestisci passwordRecovery, conferma signup da link email e signedOut remoto
    _authSubscription = _session.onAuthStateChange.listen((rawData) async {
      // The stream is Stream<dynamic> at repo level; each event is AuthState
      // from supabase_flutter (imported as `sb` via the hide User alias).
      final event = (rawData as dynamic).event as AuthChangeEvent;
      final session = (rawData as dynamic).session as Session?;
      if (event == AuthChangeEvent.passwordRecovery) {
        AnsiLogger.auth('Password recovery event received from deep link',
            tag: 'AuthState');
        final navContext = ErrorHandler.navigatorKey.currentContext;
        if (navContext != null && navContext.mounted) {
          unawaited(Navigator.pushNamed(
            navContext,
            AppRoutes.resetPassword,
          ));
        }
      } else if (event == AuthChangeEvent.signedIn) {
        if (!isLoggedIn && !_isSigningIn) {
          final pendingEmail = await StorageService.getPendingSignupEmail();
          final sessionEmail = session?.user.email?.trim();
          if (pendingEmail != null ||
              (sessionEmail != null && sessionEmail.isNotEmpty)) {
            final confirmed = await _session.completeSignupConfirmation(
              session,
              fallbackEmail: pendingEmail,
            );
            _applySignupConfirmation(confirmed);
            ErrorHandler.navigatorKey.currentState
                ?.popUntil((route) => route.isFirst);
          }
        }
      } else if (event == AuthChangeEvent.signedOut) {
        if (isLoggedIn && !_isLoggingOut) {
          AnsiLogger.auth('Remote signedOut event received. Forcing logout.',
              tag: 'AuthState');
          await logout();
        }
      }
    });
    _installationIdSubscription = InstallationIdService.onRegistered
        .listen(handleInstallationIdRegistered);

    // Observe app lifecycle to sync locale changes at runtime
    WidgetsBinding.instance.addObserver(this);

    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && isLoggedIn) {
      schedule();
    }
  }

  @override
  void didChangeLocales(List<ui.Locale>? locales) {
    if (isLoggedIn && locales != null && locales.isNotEmpty) {
      unawaited(_installations.syncLocale());
    }
  }

  @override
  Future<void> flush() => _installations.syncLocale();

  /// Handles an FID emitted by FCM. A `register()` triggered by the logout
  /// revoke emits one too, so the logout guard is what keeps it from recreating
  /// the row the revoke is about to delete.
  @visibleForTesting
  Future<void> handleInstallationIdRegistered(String installationId) =>
      _installations.handleRegistered(installationId);

  /// Pushes the device-local notification toggle to the backend so disabled
  /// devices stop receiving push. Returns the registration result (`null` when
  /// skipped) so callers only confirm a persisted backend write.
  Future<ResultWrapper<void>?> syncNotificationPreference() =>
      _installations.syncNotificationPreference();

  Future<bool> login(String email, String password) async {
    return runSafe(() async {
      _isSigningIn = true;
      try {
        await StorageService.clearPendingSignupEmail();
        _pendingLoginEmail = null;

        final authenticated = await _session.signIn(email, password);

        // Step 3: Set local data
        await setLoginData(
          accessToken: authenticated.accessToken,
          user: authenticated.user,
        );

        // Step 4: Sync session and register the installation id through the backend
        await _session.syncBackendSession();
        final installationResult = await _installations.register();
        if (installationResult != null) {
          AnsiLogger.auth('updateInstallationId (login): $installationResult',
              tag: 'AuthState');
        }

        // Step 5: Fetch partner info via v_active_partnership (single source of truth)
        await _refreshPartnership(notifyOnFailure: true);
      } finally {
        _isSigningIn = false;
      }
    });
  }

  Future<bool> register(String email, String password, String name) async {
    setLoading(true);
    try {
      await _session.signUp(
        email: email,
        password: password,
        name: name,
      );

      await StorageService.savePendingSignupEmail(email);
      AnsiLogger.auth('Email di conferma inviata a $email', tag: 'Register');
      return true;
    } catch (e, st) {
      ErrorHandler.handle(e, stackTrace: st);
      return false;
    } finally {
      setLoading(false);
    }
  }

  Future<bool> resetPassword(String email) async {
    return runSafe(() async {
      await _session.resetPassword(email);
      setMessage(LanguageHelper.appLoc.auth_passwordResetSent);
    });
  }

  Future<bool> updatePasswordNew(String newPassword) async {
    return runSafe(() async {
      await _session.updatePasswordWithoutCurrent(newPassword);

      await _installations.revokeOtherSessions();
      await _installations.revokeOtherInstallations();
      setMessage(LanguageHelper.appLoc.auth_passwordUpdated);
    });
  }

  Future<ChangePasswordResult> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    setLoading(true);
    try {
      await _session.changePassword(
        currentPassword: currentPassword,
        newPassword: newPassword,
      );

      await _installations.revokeOtherSessions();
      await _installations.revokeOtherInstallations();

      setMessage(LanguageHelper.appLoc.auth_passwordUpdated);
      return ChangePasswordResult.success;
    } catch (e, st) {
      if (e is AppError && e.code == ErrorCodes.authFailCurrent) {
        // Solo log, senza UI generica: il messaggio specifico lo mostra il
        // listener globale di AuthState.
        ErrorHandler.handle(e, stackTrace: st, showUI: false);
        setMessage(LanguageHelper.appLoc.auth_currentPasswordIncorrect);
        return ChangePasswordResult.currentPasswordWrong;
      }
      ErrorHandler.handle(e, stackTrace: st);
      return ChangePasswordResult.failure;
    } finally {
      setLoading(false);
    }
  }

  Future<bool> invitePartner(String email, String partnershipCode) async {
    return runSafe(() async {
      final res = await _partnerships.inviteUser(email, partnershipCode);

      if (res is Success) {
        await _partnerships.fetchInvitations();
        setMessage(LanguageHelper.appLoc.partner_inviteSuccess);
      } else {
        throw res;
      }
    });
  }

  /// Invites a partner who has no JustUS account yet: the backend sends a plain
  /// email asking them to install the app and register autonomously. No Auth
  /// account is created — the pairing request itself still needs the partner's
  /// code (see [invitePartner]).
  Future<bool> inviteUnregisteredPartner(String email) async {
    return runSafe(() async {
      final res = await _partnerships.inviteUnregistered(email);

      if (res is! Success) {
        throw res;
      }
      setMessage(LanguageHelper.appLoc.partner_inviteEmailSuccess);
    });
  }

  /// Fetches all pending partnership invitations (sent and received) from
  /// Supabase in a single RPC call, splitting the result into the two lists.
  Future<void> fetchInvitations() => _partnerships.fetchInvitations();

  /// Fetches pending outgoing (sent) partnership requests from Supabase.
  Future<void> fetchSentInvitations() => _partnerships.fetchInvitations();

  Future<bool> acceptInvitation(int invitationId) async {
    return runSafe(() async {
      await _partnerships.serialize(() async {
        final result = await _partnerships.accept(invitationId);
        if (result.isError) {
          throw result;
        }
        AnsiLogger.auth('RPC partnership_accept success', tag: 'AuthState');
        await _partnerships.fetchInvitations();

        AnsiLogger.auth('Fetching active partnership info...', tag: 'AuthState');
        final partnership = await _partnerships.fetchPartnership();

        AnsiLogger.auth('Partnership data: $partnership', tag: 'AuthState');

        await syncPartnership(partnership);
        if (hasPartner) {
          AnsiLogger.auth('Partner set successfully', tag: 'AuthState');
        }
      });
      setMessage(LanguageHelper.appLoc.partner_requestAccepted);
    });
  }

  Future<bool> rejectInvitation(int invitationId) async {
    return runSafe(() async {
      final result = await _partnerships.reject(invitationId);
      if (result.isError) {
        throw result;
      }
      await _partnerships.fetchInvitations();
      setMessage(LanguageHelper.appLoc.partner_requestRejected);
    });
  }

  Future<void> setLoginData({
    required String accessToken,
    required User user,
  }) async {
    _accessToken = accessToken;
    _username = user.username;
    _userId = user.id;

    await StorageService.saveUsername(user.username);
    await StorageService.saveUserId(user.id);

    notifyListeners();
  }

  Future<void> setPartner({
    required int partnerId,
    required String displayName,
    int? partnershipId,
  }) =>
      _partnerships.setPartner(
        partnerId: partnerId,
        displayName: displayName,
        partnershipId: partnershipId,
      );

  /// Reconciles [AuthState] with a fetched [PartnershipResponse]. A null
  /// response (e.g. a failed lookup) is ignored so transient errors never
  /// clear an existing partner.
  Future<void> syncPartnership(PartnershipResponse? partnership) async {
    if (partnership == null) return;
    await _partnerships.applyPartnership(partnership);
  }

  Future<void> _refreshPartnership({bool notifyOnFailure = false}) async {
    try {
      await _partnerships.serialize(() async {
        final generation = _partnerships.generation;
        final partnership = await _partnerships.fetchPartnership();
        if (generation != _partnerships.generation) return;
        await syncPartnership(partnership);
      });
    } catch (e, st) {
      ErrorHandler.handle(e, stackTrace: st, showUI: false);
      if (notifyOnFailure) {
        setMessage(LanguageHelper.appLoc.auth_partnerSyncFailed);
      }
    }
  }

  Future<void> refreshPartnershipFromRealtime() => _refreshPartnership();

  /// Applies the one-shot state left by a completed signup confirmation: the
  /// confirmed email prefills [LoginScreen] and the local token is dropped.
  void _applySignupConfirmation(String? confirmedEmail) {
    if (confirmedEmail == null || confirmedEmail.isEmpty) return;
    _accessToken = null;
    _pendingLoginEmail = confirmedEmail;
    setMessage(LanguageHelper.appLoc.auth_emailConfirmed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    cancelPending();
    _partnerships.removePartnershipListener(_handlePartnershipChanged);
    _installations.dispose();
    unawaited(_authSubscription?.cancel());
    unawaited(_installationIdSubscription?.cancel());
    super.dispose();
  }

  Future<void> logout() async {
    if (_isLoggingOut) return;
    _isLoggingOut = true;
    try {
      PartnershipRepository.clearPartnershipCache();
      await _installations.waitForPendingRegistrations();
      await _installations.revokeCurrent();
      await _session.signOutQuietly();
      await CacheService.clearAll();
      await StorageService.clearAll();
      _apiSession.clearHeadersCache();
      await MediaCacheService().clear();
      _accessToken = null;
      _username = null;
      _userId = null;
      _pendingLoginEmail = null;
      _partnerships.reset();
      onClearFeatureStates?.call();
      notifyListeners();
    } finally {
      _isLoggingOut = false;
    }
  }
}
