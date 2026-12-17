import 'dart:async';

import 'package:justus/all_imports.dart';

/// Owns this installation's device registration, locale sync, notification
/// preference sync and installation/session revokes.
///
/// [AuthState] supplies the session flags through callbacks and stays the
/// public facade; this class never touches the UI-facing auth fields.
class InstallationRegistrar with TrailingEdgeDebounce {
  InstallationRegistrar({
    required AuthRepository authRepo,
    required bool Function() isLoggedIn,
    required bool Function() isLoggingOut,
    Future<String> Function()? installationIdProvider,
    Future<String> Function()? localeProvider,
    bool Function()? supportsFcm,
    Duration deviceRevokeTimeout = const Duration(seconds: 5),
    Duration sessionRevokeTimeout = const Duration(seconds: 5),
  })  : _authRepo = authRepo,
        _isLoggedIn = isLoggedIn,
        _isLoggingOut = isLoggingOut,
        _installationId =
            installationIdProvider ?? InstallationIdService.getInstallationId,
        _locale = localeProvider ?? LanguageHelper.currentLocaleCode,
        _supportsFcm = supportsFcm ?? (() => InstallationIdService.supportsFcm),
        _deviceRevokeTimeout = deviceRevokeTimeout,
        _sessionRevokeTimeout = sessionRevokeTimeout;

  @override
  Duration get debounce => const Duration(milliseconds: 500);

  final AuthRepository _authRepo;
  final bool Function() _isLoggedIn;
  final bool Function() _isLoggingOut;
  final Future<String> Function() _installationId;
  final Future<String> Function() _locale;
  final bool Function() _supportsFcm;
  final Duration _deviceRevokeTimeout;
  final Duration _sessionRevokeTimeout;

  String? _lastSyncedLocale;
  bool _isSyncingLocale = false;
  Future<ResultWrapper<void>?>? _notificationSyncInFlight;
  bool _notificationPreferenceChangedWhileSyncing = false;
  final Set<Future<void>> _registrationsInFlight = {};
  final Set<Future<String>> _installationIdLookupsInFlight = {};

  /// Registers (or refreshes) this installation's FID through the backend.
  ///
  /// The guard lives here so no call site can drift: on a platform without FCM,
  /// or when the installation id is empty, it returns `null` and sends no
  /// request. Registering the empty string would collide on the globally-UNIQUE
  /// `user_devices.installation_id` column across unrelated accounts as they
  /// log in and out (F-PN5).
  Future<ResultWrapper<void>?> register({String? locale}) async {
    if (!_isLoggedIn() || _isLoggingOut() || !_supportsFcm()) {
      return null;
    }

    final installationIdLookup = Future<String>.microtask(_installationId);
    _installationIdLookupsInFlight.add(installationIdLookup);
    final installationId = await installationIdLookup.whenComplete(() {
      _installationIdLookupsInFlight.remove(installationIdLookup);
    });
    if (installationId.isEmpty || _isLoggingOut()) return null;

    return _upsert(installationId, locale: locale);
  }

  /// Handles an FID emitted by FCM. A `register()` triggered by the logout
  /// revoke emits one too, so the logout guard is what keeps it from recreating
  /// the row the revoke is about to delete.
  Future<void> handleRegistered(String installationId) async {
    if (installationId.isEmpty || !_isLoggedIn() || _isLoggingOut()) return;
    final pendingLookups = _installationIdLookupsInFlight.toList();
    if (pendingLookups.isNotEmpty) {
      final resolvedIds = await Future.wait(pendingLookups);
      if (resolvedIds.contains(installationId)) return;
    }
    if (!_isLoggedIn() || _isLoggingOut()) return;
    await _upsert(installationId);
  }

  /// Single funnel for installation-id upserts. The settled future is tracked
  /// so logout can let an in-flight registration land before revoking.
  Future<ResultWrapper<void>?> _upsert(
    String installationId, {
    String? locale,
  }) async {
    if (_isLoggingOut()) return null;
    final resolvedLocale = locale ?? await _locale();
    if (_isLoggingOut()) return null;

    try {
      final request = _authRepo.updateInstallationId(
        installationId,
        locale: resolvedLocale,
      );
      final settled = request.then<void>((_) {}, onError: (_, __) {});
      _registrationsInFlight.add(settled);
      unawaited(settled.whenComplete(() {
        _registrationsInFlight.remove(settled);
      }));
      return await request;
    } catch (e) {
      AnsiLogger.error('updateInstallationId error: $e', tag: 'AuthState');
      return null;
    }
  }

  /// Pushes the device-local notification toggle to the backend by
  /// re-registering this installation, so disabled devices stop receiving push.
  ///
  /// A call made while a registration is in flight only marks the preference
  /// dirty, and one final registration sends the latest stored value after the
  /// current one settles — the server's last write then matches the switch's
  /// last position. Returns that final registration's result (`null` when the
  /// registration was skipped), so the caller can distinguish a confirmed
  /// backend write from a skipped or failed one.
  Future<ResultWrapper<void>?> syncNotificationPreference() {
    final pending = _notificationSyncInFlight;
    if (pending != null) {
      _notificationPreferenceChangedWhileSyncing = true;
      return pending;
    }

    late final Future<ResultWrapper<void>?> future;
    future = _runNotificationPreferenceSync().whenComplete(() {
      if (identical(_notificationSyncInFlight, future)) {
        _notificationSyncInFlight = null;
      }
    });
    _notificationSyncInFlight = future;
    return future;
  }

  Future<ResultWrapper<void>?> _runNotificationPreferenceSync() async {
    ResultWrapper<void>? result;
    do {
      _notificationPreferenceChangedWhileSyncing = false;
      result = await register();
    } while (_notificationPreferenceChangedWhileSyncing);
    return result;
  }

  @override
  Future<void> flush() => syncLocale();

  Future<void> syncLocale() async {
    if (_isSyncingLocale) return;
    _isSyncingLocale = true;
    try {
      final currentLocale = await _locale();
      if (currentLocale == _lastSyncedLocale) return;

      final result = await register(locale: currentLocale);
      if (result is Success<void>) {
        _lastSyncedLocale = currentLocale;
        AnsiLogger.notification('Locale synced: $currentLocale',
            tag: 'AuthState');
      } else if (result != null) {
        AnsiLogger.error('Locale sync failed: $result', tag: 'AuthState');
      }
    } catch (e) {
      AnsiLogger.error('Locale sync error: $e', tag: 'AuthState');
    } finally {
      _isSyncingLocale = false;
    }
  }

  /// Lets a registration already in flight settle before the revoke, so its
  /// upsert cannot land after the delete and recreate the row. Bounded so a
  /// stalled request never delays the teardown.
  Future<void> waitForPendingRegistrations() async {
    if (_registrationsInFlight.isEmpty) return;
    try {
      await Future.wait(_registrationsInFlight.toList())
          .timeout(_deviceRevokeTimeout);
    } catch (_) {}
  }

  /// Strictly best-effort: it runs before `signOut()`, so the JWT, the binding
  /// secret and the installation id are all still available. Offline it must
  /// not delay or fail the logout — the next login re-registers the same row
  /// (upsert on `installation_id`).
  Future<void> revokeCurrent() async {
    if (!_isLoggedIn()) return;

    try {
      final installationId = await _installationId();
      if (installationId.isEmpty) return;

      final result = await _authRepo
          .revokeInstallationId(installationId)
          .timeout(_deviceRevokeTimeout);
      AnsiLogger.notification('Installation id revoked: $result',
          tag: 'AuthState');
    } catch (e) {
      AnsiLogger.error('Installation id revoke failed: $e', tag: 'AuthState');
    }
  }

  /// Strictly best-effort: the password is already changed when this runs, so a
  /// failure here must never be reported as a failed change. Offline the user
  /// waits at most [sessionRevokeTimeout] and gets the success feedback; the
  /// other sessions then survive until their tokens expire.
  Future<void> revokeOtherSessions() async {
    try {
      await _authRepo.revokeOtherSessions().timeout(_sessionRevokeTimeout);
      AnsiLogger.auth('Other sessions revoked after password change',
          tag: 'AuthState');
    } catch (e) {
      AnsiLogger.error('Other session revoke failed: $e', tag: 'AuthState');
    }
  }

  /// Keeps the caller's own row and deletes every other `user_devices` row, so
  /// the push registrations die with the sessions just killed. Strictly
  /// best-effort and bounded by [sessionRevokeTimeout]; an unresolvable local
  /// installation id skips the call and leaves the retention sweep as the
  /// backstop.
  Future<void> revokeOtherInstallations() async {
    try {
      final keepInstallationId = await _installationId();
      if (keepInstallationId.isEmpty) return;

      final result = await _authRepo
          .revokeOtherInstallations(keepInstallationId)
          .timeout(_sessionRevokeTimeout);
      if (result is Success) {
        AnsiLogger.auth('Other installation ids revoked after password change',
            tag: 'AuthState');
      } else {
        AnsiLogger.error('Other installation id revoke failed: $result',
            tag: 'AuthState');
      }
    } catch (e) {
      AnsiLogger.error('Other installation id revoke failed: $e',
          tag: 'AuthState');
    }
  }

  void dispose() => cancelPending();
}
