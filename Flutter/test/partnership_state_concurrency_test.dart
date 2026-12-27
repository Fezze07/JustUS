import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';

class _SpySecureStorage {
  static const _channel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  final Map<String, String> _values = {};
  final Map<String, int> writes = {};
  final Map<String, int> deletes = {};

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      final key = call.arguments['key'] as String?;
      switch (call.method) {
        case 'write':
          if (key != null) {
            _values[key] = call.arguments['value'] as String? ?? '';
            writes[key] = (writes[key] ?? 0) + 1;
          }
          return null;
        case 'read':
          return key == null ? null : _values[key];
        case 'delete':
          if (key != null) {
            _values.remove(key);
            deletes[key] = (deletes[key] ?? 0) + 1;
          }
          return null;
        case 'deleteAll':
          _values.clear();
          return null;
        case 'containsKey':
          return key != null && _values.containsKey(key);
        case 'readAll':
          return Map<String, String>.from(_values);
        default:
          return null;
      }
    });
  }
}

class _ScriptedPartnershipRepository extends PartnershipRepository {
  final List<String> log = [];
  int partnershipCalls = 0;

  Future<ResultWrapper<PartnershipResponse>> Function(int call)?
      getPartnershipHandler;
  Future<ResultWrapper<void>> Function()? acceptHandler;
  Future<ResultWrapper<Map<String, dynamic>>> Function(int id)?
      acceptCancellationHandler;

  @override
  Future<ResultWrapper<PartnershipResponse>> getPartnership() {
    partnershipCalls += 1;
    final call = partnershipCalls;
    log.add('getPartnership:$call');
    return getPartnershipHandler?.call(call) ??
        Future.value(Success(PartnershipResponse(success: true)));
  }

  @override
  Future<ResultWrapper<List<PartnershipInvitation>>>
      getPendingInvitations() async {
    log.add('getPendingInvitations');
    return const Success(<PartnershipInvitation>[]);
  }

  @override
  Future<ResultWrapper<PartnershipCancellation?>> getCancellation() async =>
      const Success<PartnershipCancellation?>(null);

  @override
  Future<ResultWrapper<void>> acceptPartnerRequest(int partnershipId) {
    log.add('accept:$partnershipId');
    return acceptHandler?.call() ?? Future.value(const Success<void>(null));
  }

  @override
  Future<ResultWrapper<Map<String, dynamic>>> acceptCancellation(
      int partnershipId) {
    log.add('acceptCancellation:$partnershipId');
    return acceptCancellationHandler?.call(partnershipId) ??
        Future.value(const Success<Map<String, dynamic>>(<String, dynamic>{}));
  }
}

class _ProfileUserRepository extends UserRepository {
  @override
  Future<ResultWrapper<User>> fetchProfile() async =>
      Success(User(id: 1, displayName: 'Me'));
}

class _DissolvedPartnershipRepository extends PartnershipRepository {
  @override
  Future<ResultWrapper<PartnershipResponse>> getPartnership() async =>
      Success(PartnershipResponse(success: true));

  @override
  Future<ResultWrapper<User>> fetchPartnerProfile() async =>
      Success(User(id: 7, displayName: 'Alex'));
}

PartnershipResponse _accepted() => PartnershipResponse(
      success: true,
      status: 'accepted',
      partnershipId: 5,
      partner: User(id: 7, displayName: 'Alex'),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _SpySecureStorage secure;

  setUp(() async {
    secure = _SpySecureStorage()..install();
    installMockPathProvider();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    PartnershipRepository.clearPartnershipCache();
    await StorageService.saveUserId(1);
    await MediaCacheService().clear();
  });

  test(
      'concurrent accept and realtime refreshes converge with a single identity write',
      () async {
    final acceptStarted = Completer<void>();
    final acceptGate = Completer<void>();
    final repo = _ScriptedPartnershipRepository();
    repo
      ..acceptHandler = () async {
        if (!acceptStarted.isCompleted) acceptStarted.complete();
        await acceptGate.future;
        repo.log.add('accept-end');
        return const Success<void>(null);
      }
      ..getPartnershipHandler = (_) async => Success(_accepted());

    final auth = AuthState(partnershipRepo: repo);
    final partner = PartnerState(coordinator: auth.partnershipCoordinator);
    addTearDown(() {
      partner.dispose();
      auth.dispose();
    });
    await auth.setLoginData(
      accessToken: 'token',
      user: User(id: 1, displayName: 'Me'),
    );

    final accept = auth.acceptInvitation(9);
    await acceptStarted.future;
    final authRefresh = auth.refreshPartnershipFromRealtime();
    final partnerRefresh = partner.refreshFromRealtime();
    await Future<void>.delayed(Duration.zero);

    expect(repo.partnershipCalls, 0);
    expect(auth.partnerId, isNull);
    expect(partner.partner, isNull);

    acceptGate.complete();
    expect(await accept, isTrue);
    await Future.wait([authRefresh, partnerRefresh]);

    expect(auth.partnerId, 7);
    expect(auth.partnershipId, 5);
    expect(auth.partnerDisplayName, 'Alex');
    expect(partner.partner?.id, 7);
    expect(partner.partnershipInfo?.partnershipId, 5);
    expect(await StorageService.getPartnerId(), 7);
    expect(await StorageService.getPartnershipId(), 5);
    expect(await StorageService.getPartnerDisplayName(), 'Alex');

    expect(secure.writes['partner_id'], 1);
    expect(secure.writes['partnership_id'], 1);
    expect(secure.deletes['partner_id'] ?? 0, 0);
    expect(repo.partnershipCalls, 3);
    expect(
      repo.log.indexOf('accept-end'),
      lessThan(repo.log.indexOf('getPartnership:1')),
    );
  });

  test(
      'concurrent cancellation accept and realtime refreshes clear once and agree',
      () async {
    final cancelStarted = Completer<void>();
    final cancelGate = Completer<void>();
    final repo = _ScriptedPartnershipRepository();
    repo.getPartnershipHandler = (call) async => call == 1
        ? Success(_accepted())
        : Success(PartnershipResponse(success: true));
    repo.acceptCancellationHandler = (id) async {
      if (!cancelStarted.isCompleted) cancelStarted.complete();
      await cancelGate.future;
      repo.log.add('cancel-end');
      return const Success<Map<String, dynamic>>(<String, dynamic>{});
    };

    final auth = AuthState(partnershipRepo: repo);
    final partner = PartnerState(coordinator: auth.partnershipCoordinator);
    addTearDown(() {
      partner.dispose();
      auth.dispose();
    });
    await auth.setLoginData(
      accessToken: 'token',
      user: User(id: 1, displayName: 'Me'),
    );
    await partner.fetchPartnership();
    expect(auth.partnerId, 7);
    final partnerWritesBefore = secure.writes['partner_id'] ?? 0;
    final partnershipWritesBefore = secure.writes['partnership_id'] ?? 0;

    final cancel = partner.acceptCancellation(5);
    await cancelStarted.future;
    final authRefresh = auth.refreshPartnershipFromRealtime();
    final partnerRefresh = partner.refreshFromRealtime();
    await Future<void>.delayed(Duration.zero);

    expect(repo.partnershipCalls, 1);

    cancelGate.complete();
    expect(await cancel, isA<Success<Map<String, dynamic>>>());
    await Future.wait([authRefresh, partnerRefresh]);

    expect(auth.partnerId, isNull);
    expect(auth.partnershipId, isNull);
    expect(auth.partnerDisplayName, isNull);
    expect(partner.partner, isNull);
    expect(await StorageService.getPartnerId(), isNull);
    expect(await StorageService.getPartnershipId(), isNull);
    expect(await StorageService.getPartnerDisplayName(), isNull);

    expect(secure.writes['partner_id'] ?? 0, partnerWritesBefore);
    expect(secure.writes['partnership_id'] ?? 0, partnershipWritesBefore);
    expect(secure.deletes['partner_id'], 1);
    expect(secure.deletes['partnership_id'], 1);
    expect(
      repo.log.indexOf('acceptCancellation:5'),
      lessThan(repo.log.indexOf('cancel-end')),
    );
    expect(
      repo.log.indexOf('cancel-end'),
      lessThan(repo.log.indexOf('getPartnership:2')),
    );
  });

  test('profile load cannot clear a server-confirmed accepted identity',
      () async {
    final repo = _ScriptedPartnershipRepository();
    final auth = AuthState(partnershipRepo: repo);
    final profile = ProfileState(
      userRepo: _ProfileUserRepository(),
      partnershipRepo: _DissolvedPartnershipRepository(),
      coordinator: auth.partnershipCoordinator,
    );
    addTearDown(() {
      profile.dispose();
      auth.dispose();
    });
    await auth.setLoginData(
      accessToken: 'token',
      user: User(id: 1, displayName: 'Me'),
    );
    await auth.syncPartnership(_accepted());
    expect(await StorageService.getPartnerId(), 7);

    await profile.loadProfile(force: true);

    expect(profile.partnerProfile, isNull);
    expect(auth.partnerId, 7);
    expect(auth.partnershipId, 5);
    expect(await StorageService.getPartnerId(), 7);
    expect(await StorageService.getPartnershipId(), 5);
    expect(secure.deletes['partner_id'] ?? 0, 0);
  });
}
