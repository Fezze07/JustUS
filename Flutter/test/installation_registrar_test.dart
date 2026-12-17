import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:justus/all_imports.dart';

/// Focused tests for the installation/device collaborator extracted from
/// AuthState (34.6): registration guards, locale sync, notification-preference
/// serialization and the bounded revokes.
class _RecordingAuthRepository extends AuthRepository {
  final List<String> registeredIds = [];
  final List<String?> registeredLocales = [];
  final List<String> calls = [];

  Completer<void>? updateGate;
  Completer<void>? revokeGate;
  bool failUpdate = false;
  ResultWrapper<void>? updateResult;

  int _inFlight = 0;
  int maxInFlight = 0;

  @override
  Future<ResultWrapper<void>> updateInstallationId(
    String installationId, {
    String? locale,
  }) async {
    registeredIds.add(installationId);
    registeredLocales.add(locale);

    _inFlight += 1;
    if (_inFlight > maxInFlight) maxInFlight = _inFlight;
    try {
      final gate = updateGate;
      if (gate != null) await gate.future;
      if (failUpdate) throw Exception('offline');
      return updateResult ?? const Success(null);
    } finally {
      _inFlight -= 1;
    }
  }

  @override
  Future<ResultWrapper<Map<String, dynamic>>> revokeInstallationId(
      String installationId) async {
    calls.add('revoke:$installationId');
    final gate = revokeGate;
    if (gate != null) await gate.future;
    return const Success(<String, dynamic>{});
  }
}

InstallationRegistrar _registrar(
  _RecordingAuthRepository repo, {
  bool Function()? isLoggedIn,
  bool Function()? isLoggingOut,
  bool fcm = true,
  Future<String> Function()? installationId,
  Future<String> Function()? locale,
  Duration deviceRevokeTimeout = const Duration(seconds: 5),
}) {
  return InstallationRegistrar(
    authRepo: repo,
    isLoggedIn: isLoggedIn ?? () => true,
    isLoggingOut: isLoggingOut ?? () => false,
    installationIdProvider: installationId ?? () async => 'fid-1',
    localeProvider: locale ?? () async => 'it',
    supportsFcm: () => fcm,
    deviceRevokeTimeout: deviceRevokeTimeout,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('register sends nothing when there is no session', () async {
    final repo = _RecordingAuthRepository();
    final registrar = _registrar(repo, isLoggedIn: () => false);

    expect(await registrar.register(), isNull);
    expect(repo.registeredIds, isEmpty);
  });

  test('register sends nothing when FCM is unsupported', () async {
    final repo = _RecordingAuthRepository();
    final registrar = _registrar(repo, fcm: false);

    expect(await registrar.register(), isNull);
    expect(repo.registeredIds, isEmpty);
  });

  test('register skips an empty installation id', () async {
    final repo = _RecordingAuthRepository();
    final registrar = _registrar(repo, installationId: () async => '');

    expect(await registrar.register(), isNull);
    expect(repo.registeredIds, isEmpty);
  });

  test('register posts the installation id with the resolved locale', () async {
    final repo = _RecordingAuthRepository();
    final registrar = _registrar(repo);

    final result = await registrar.register();

    expect(result, isA<Success<void>>());
    expect(repo.registeredIds, ['fid-1']);
    expect(repo.registeredLocales, ['it']);
  });

  test('register surfaces a failed upsert as a null result', () async {
    final repo = _RecordingAuthRepository()..failUpdate = true;
    final registrar = _registrar(repo);

    expect(await registrar.register(), isNull);
    expect(repo.registeredIds, ['fid-1']);
  });

  test('handleRegistered ignores an empty id and a missing session', () async {
    final repo = _RecordingAuthRepository();
    final registrar = _registrar(repo);

    await registrar.handleRegistered('');
    expect(repo.registeredIds, isEmpty);

    final loggedOut = _registrar(repo, isLoggedIn: () => false);
    await loggedOut.handleRegistered('fid-1');
    expect(repo.registeredIds, isEmpty);
  });

  test('handleRegistered posts a rotated installation id', () async {
    final repo = _RecordingAuthRepository();
    final registrar = _registrar(repo);

    await registrar.handleRegistered('fid-rotated');

    expect(repo.registeredIds, ['fid-rotated']);
  });

  test('handleRegistered ignores the id a pending lookup is already handling',
      () async {
    final repo = _RecordingAuthRepository();
    final lookup = Completer<String>();
    final registrar = _registrar(repo, installationId: () => lookup.future);

    final registration = registrar.register();
    // Let register() reach the in-flight lookup before the FCM event arrives.
    await Future<void>.delayed(Duration.zero);

    final event = registrar.handleRegistered('fid-1');
    lookup.complete('fid-1');
    await registration;
    await event;

    expect(repo.registeredIds, ['fid-1']);
  });

  test('syncLocale registers once and skips an unchanged locale', () async {
    final repo = _RecordingAuthRepository();
    var locale = 'it';
    final registrar = _registrar(repo, locale: () async => locale);

    await registrar.syncLocale();
    await registrar.syncLocale();
    expect(repo.registeredLocales, ['it']);

    locale = 'en';
    await registrar.syncLocale();
    expect(repo.registeredLocales, ['it', 'en']);
  });

  test('syncNotificationPreference keeps one registration in flight', () async {
    final repo = _RecordingAuthRepository();
    final registrar = _registrar(repo);

    final gate = Completer<void>();
    repo.updateGate = gate;

    final first = registrar.syncNotificationPreference();
    await Future<void>.delayed(Duration.zero);
    expect(repo.registeredIds, ['fid-1']);

    // A second request while the first is in flight only marks the preference
    // dirty; the trailing registration sends the latest state.
    final second = registrar.syncNotificationPreference();
    repo.updateGate = null;
    gate.complete();

    final results = await Future.wait([first, second]);

    expect(results, everyElement(isA<Success<void>>()));
    expect(repo.registeredIds, ['fid-1', 'fid-1']);
    expect(repo.maxInFlight, 1);
  });

  test('syncNotificationPreference returns the final backend failure',
      () async {
    final repo = _RecordingAuthRepository()
      ..updateResult = const GenericError<void>(
        code: 429,
        message: 'Too many requests',
        retryAfter: Duration(seconds: 12),
      );
    final registrar = _registrar(repo);

    final result = await registrar.syncNotificationPreference();

    expect(result, isA<GenericError<void>>());
    expect((result as GenericError<void>).code, 429);
    expect(result.retryAfter, const Duration(seconds: 12));
  });

  test('syncNotificationPreference returns null when registration is skipped',
      () async {
    final repo = _RecordingAuthRepository();
    final registrar = _registrar(repo, isLoggedIn: () => false);

    expect(await registrar.syncNotificationPreference(), isNull);
    expect(repo.registeredIds, isEmpty);
  });

  test('revokeCurrent is bounded and never throws', () async {
    final repo = _RecordingAuthRepository()..revokeGate = Completer<void>();
    final registrar = _registrar(
      repo,
      deviceRevokeTimeout: const Duration(milliseconds: 50),
    );

    final stopwatch = Stopwatch()..start();
    await registrar.revokeCurrent();
    stopwatch.stop();

    expect(repo.calls, ['revoke:fid-1']);
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
  });

  test('revokeCurrent skips the call when there is no session', () async {
    final repo = _RecordingAuthRepository();
    final registrar = _registrar(repo, isLoggedIn: () => false);

    await registrar.revokeCurrent();

    expect(repo.calls, isEmpty);
  });
}
