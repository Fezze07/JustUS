import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';

class FakePartnerRepository extends PartnershipRepository {
  FakePartnerRepository({
    required this.partnershipResponse,
    this.cancellation,
    this.acceptResult = const NetworkError<Map<String, dynamic>>(),
  });

  PartnershipResponse partnershipResponse;
  PartnershipCancellation? cancellation;
  ResultWrapper<Map<String, dynamic>> acceptResult;
  int partnershipFetches = 0;
  int cancellationFetches = 0;

  @override
  Future<ResultWrapper<PartnershipResponse>> getPartnership() async {
    partnershipFetches += 1;

    return Success(partnershipResponse);
  }

  @override
  Future<ResultWrapper<PartnershipCancellation?>> getCancellation() async {
    cancellationFetches += 1;

    return Success(cancellation);
  }

  @override
  Future<ResultWrapper<Map<String, dynamic>>> acceptCancellation(
      int partnershipId) async {
    return acceptResult;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    installMockSecureStorage();
    installMockPathProvider();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    await StorageService.saveUserId(1);
    await MediaCacheService().clear();
  });

  test('fetchPartnership stores the active partner in local cache', () async {
    final repository = FakePartnerRepository(
      partnershipResponse: PartnershipResponse(
        success: true,
        status: 'accepted',
        partner: User(id: 7, displayName: 'Alex'),
      ),
    );
    final state = PartnerState(repository: repository);

    await state.fetchPartnership();

    expect(state.partner?.id, 7);
    expect(state.partner?.username, 'Alex');
    expect(state.cancellation, isNull);
    expect(await StorageService.getPartnerId(), 7);
    expect(await StorageService.getPartnerDisplayName(), 'Alex');
  });

  test('fetchPartnership failure never clobbers the persisted partner',
      () async {
    await StorageService.savePartner(7, 'Alex');
    final state = PartnerState(repository: _FailingPartnerRepository());

    await state.fetchPartnership();

    // A network error must not be mistaken for "no partnership": the in-memory
    // view stays empty and the persisted partner survives untouched.
    expect(state.partnershipInfo, isNull);
    expect(state.partner, isNull);
    expect(await StorageService.getPartnerId(), 7);
    expect(await StorageService.getPartnerDisplayName(), 'Alex');
  });

  test('fetchPartnership exposes a cancellation requested by me', () async {
    final cancellation = PartnershipCancellation(
      partnershipId: 5,
      partnerId: 7,
      partnerDisplayName: 'Alex',
      requestedByMe: true,
    );
    final repository = FakePartnerRepository(
      partnershipResponse: PartnershipResponse(success: true),
      cancellation: cancellation,
    );
    final state = PartnerState(repository: repository);

    await state.fetchPartnership();

    expect(state.partner, isNull);
    expect(state.cancellation, same(cancellation));
    expect(await StorageService.getPartnerId(), isNull);
  });

  test('fetchPartnership exposes a cancellation requested by the partner',
      () async {
    final cancellation = PartnershipCancellation(
      partnershipId: 5,
      partnerId: 7,
      partnerDisplayName: 'Alex',
      requestedByMe: false,
    );
    final repository = FakePartnerRepository(
      partnershipResponse: PartnershipResponse(success: true),
      cancellation: cancellation,
    );
    final state = PartnerState(repository: repository);

    await state.fetchPartnership();

    expect(state.partner, isNull);
    expect(state.cancellation?.requestedByMe, isFalse);
  });

  test(
    'refreshFromRealtime applies updated shared values and onboarding timestamps',
    () async {
      final repository = FakePartnerRepository(
        partnershipResponse: PartnershipResponse(
          success: true,
          status: 'accepted',
          partnershipId: 5,
          partner: User(id: 7, displayName: 'Alex'),
          coupleEmojis: '🐻',
          anniversaryDate: DateTime(2022, 5, 9),
        ),
      );
      final state = PartnerState(repository: repository);
      await state.fetchPartnership();
      expect(state.partnershipInfo?.coupleEmojis, '🐻');

      final user2CompletedAt = DateTime.utc(2026, 12, 19, 9);
      repository.partnershipResponse = PartnershipResponse(
        success: true,
        status: 'accepted',
        partnershipId: 5,
        partner: User(id: 7, displayName: 'Alex'),
        coupleEmojis: '🐼',
        anniversaryDate: DateTime(2023, 1, 2),
        userIdA: 1,
        userIdB: 7,
        coupleOnboardingUser2CompletedAt: user2CompletedAt,
      );
      await state.refreshFromRealtime();

      expect(state.partnershipInfo?.coupleEmojis, '🐼');
      expect(state.partnershipInfo?.anniversaryDate, DateTime(2023, 1, 2));
      expect(state.partnershipInfo?.userIdA, 1);
      expect(state.partnershipInfo?.userIdB, 7);
      expect(
        state.partnershipInfo?.coupleOnboardingUser2CompletedAt,
        user2CompletedAt,
      );
    },
  );

  test('a deleted partnership clears the cancellation and the partner cache',
      () async {
    final cancellation = PartnershipCancellation(
      partnershipId: 5,
      partnerId: 7,
      requestedByMe: true,
    );
    final repository = FakePartnerRepository(
      partnershipResponse: PartnershipResponse(
        success: true,
        status: 'accepted',
        partner: User(id: 7, displayName: 'Alex'),
      ),
    );
    final state = PartnerState(repository: repository);

    await state.fetchPartnership();
    repository.partnershipResponse = PartnershipResponse(success: true);
    repository.cancellation = cancellation;
    await state.fetchPartnership();

    expect(state.cancellation, same(cancellation));

    repository.cancellation = null;
    await state.refreshFromRealtime();

    expect(state.partner, isNull);
    expect(state.cancellation, isNull);
    expect(await StorageService.getPartnerId(), isNull);
    expect(await StorageService.getPartnershipId(), isNull);
  });

  test('a dissolved partnership clears the protected media cache', () async {
    final repository = FakePartnerRepository(
      partnershipResponse: PartnershipResponse(
        success: true,
        status: 'accepted',
        partnershipId: 5,
        partner: User(id: 7, displayName: 'Alex'),
      ),
    );
    final state = PartnerState(repository: repository);
    await state.fetchPartnership();
    expect(state.partner?.id, 7);

    final cache = MediaCacheService();
    await cache.manager.putFile('uploads/5/a.png',
        Uint8List.fromList(List<int>.generate(64, (i) => i)));

    repository.partnershipResponse = PartnershipResponse(success: true);
    await state.refreshFromRealtime();

    expect(state.partner, isNull);
    expect(await cache.getCachedFile('uploads/5/a.png'), isNull,
        reason: 'the dissolved partnership media must not survive');
  });

  test('a declined cancellation restores the accepted pair', () async {
    final repository = FakePartnerRepository(
      partnershipResponse: PartnershipResponse(success: true),
      cancellation: PartnershipCancellation(
        partnershipId: 5,
        partnerId: 7,
        requestedByMe: true,
      ),
    );
    final state = PartnerState(repository: repository);

    await state.fetchPartnership();

    expect(state.partner, isNull);
    expect(state.cancellation?.partnershipId, 5);

    // The partner declines: the row is accepted again and the request is gone.
    repository.partnershipResponse = PartnershipResponse(
      success: true,
      status: 'accepted',
      partnershipId: 5,
      partner: User(id: 7, displayName: 'Alex'),
    );
    repository.cancellation = null;

    await state.refreshFromRealtime();

    expect(state.partner?.id, 7);
    expect(state.cancellation, isNull);
    expect(await StorageService.getPartnerId(), 7);
    expect(await StorageService.getPartnershipId(), 5);
  });

  test('a lost accept response reports the deleted row as ended', () async {
    final repository = FakePartnerRepository(
      partnershipResponse: PartnershipResponse(success: true),
    );
    final state = PartnerState(repository: repository);

    final result = await state.acceptCancellation(5);

    expect(result, isA<Success<Map<String, dynamic>>>());
    expect((result as Success<Map<String, dynamic>>).value['ended'], isTrue);
    expect(state.cancellation, isNull);
  });

  test('an expired accept returns the error and keeps the accepted pair',
      () async {
    final repository = FakePartnerRepository(
      partnershipResponse: PartnershipResponse(
        success: true,
        status: 'accepted',
        partner: User(id: 7, displayName: 'Alex'),
      ),
      acceptResult: const GenericError<Map<String, dynamic>>(
        details: AppError(
          code: ErrorCodes.apiValidation014,
          message: 'Expired',
        ),
      ),
    );
    final state = PartnerState(repository: repository);

    final result = await state.acceptCancellation(5);

    expect(result, isA<GenericError<Map<String, dynamic>>>());
    expect(state.cancellation, isNull);
    expect(state.partner?.id, 7);
  });

  testWidgets('an accepted cancellation teleports from a pushed route',
      (tester) async {
    final repository = FakePartnerRepository(
      partnershipResponse: PartnershipResponse(
        success: true,
        status: 'accepted',
        partner: User(id: 7, displayName: 'Alex'),
      ),
    );
    final state = PartnerState(repository: repository);

    await state.fetchPartnership();
    repository.partnershipResponse = PartnershipResponse(success: true);
    // Dissolution clears the media cache (real file I/O), so run it outside
    // the FakeAsync zone that pumpAndSettle would otherwise stall on.
    await tester.runAsync(state.fetchPartnership);
    repository.cancellation = PartnershipCancellation(
      partnershipId: 5,
      partnerId: 7,
      requestedByMe: true,
    );
    await state.fetchCancellation();

    await tester.pumpWidget(MaterialApp(
      navigatorKey: ErrorHandler.navigatorKey,
      initialRoute: '/main',
      onGenerateRoute: (settings) => MaterialPageRoute<void>(
        settings: settings,
        builder: (_) => Scaffold(body: Text(settings.name ?? '')),
      ),
    ));
    ErrorHandler.navigatorKey.currentState!.push(MaterialPageRoute<void>(
      settings: const RouteSettings(name: '/media'),
      builder: (_) => const Scaffold(body: Text('/media')),
    ));
    await tester.pumpAndSettle();
    expect(find.text('/media'), findsOneWidget);

    repository.cancellation = null;
    await state.refreshFromRealtime();
    await tester.pumpAndSettle();

    expect(find.text(AppRoutes.partner), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('a still-pending cancellation does not teleport', (tester) async {
    final repository = FakePartnerRepository(
      partnershipResponse: PartnershipResponse(
        success: true,
        status: 'accepted',
        partner: User(id: 7, displayName: 'Alex'),
      ),
    );
    final state = PartnerState(repository: repository);

    await state.fetchPartnership();
    repository.partnershipResponse = PartnershipResponse(success: true);
    repository.cancellation = PartnershipCancellation(
      partnershipId: 5,
      partnerId: 7,
      requestedByMe: false,
    );
    // Dissolution clears the media cache (real file I/O), so run it outside
    // the FakeAsync zone that pumpAndSettle would otherwise stall on.
    await tester.runAsync(state.refreshFromRealtime);

    await tester.pumpWidget(MaterialApp(
      navigatorKey: ErrorHandler.navigatorKey,
      initialRoute: '/main',
      onGenerateRoute: (settings) => MaterialPageRoute<void>(
        settings: settings,
        builder: (_) => Scaffold(body: Text(settings.name ?? '')),
      ),
    ));
    ErrorHandler.navigatorKey.currentState!.push(MaterialPageRoute<void>(
      settings: const RouteSettings(name: '/media'),
      builder: (_) => const Scaffold(body: Text('/media')),
    ));
    await tester.pumpAndSettle();

    await state.refreshFromRealtime();
    await tester.pumpAndSettle();

    expect(find.text('/media'), findsOneWidget);
    expect(find.text(AppRoutes.partner), findsNothing);
  });

  test('fetchPartnership sends no request without a session', () async {
    await StorageService.clearAll();
    final repository = FakePartnerRepository(
      partnershipResponse: PartnershipResponse(success: true),
    );
    final state = PartnerState(repository: repository);

    await state.fetchPartnership();
    await state.fetchCancellation();

    expect(repository.partnershipFetches, 0);
    expect(repository.cancellationFetches, 0);
  });

  test('a failed partnership lookup skips the cancellation request', () async {
    final repository = _FailingPartnerRepository();
    final state = PartnerState(repository: repository);

    await state.fetchPartnership();

    expect(repository.cancellationFetches, 0);
  });

  test('clear() discards a pending partnership response', () async {
    final repository = _GatedPartnerRepository();
    final state = PartnerState(repository: repository);

    final load = state.fetchPartnership();
    await repository.started.future;

    state.clear();
    repository.gate.complete(Success(PartnershipResponse(
      success: true,
      status: 'accepted',
      partnershipId: 5,
      partner: User(id: 7, displayName: 'Alex'),
    )));
    await load;

    expect(state.partnershipInfo, isNull);
    expect(state.cancellation, isNull);
    expect(repository.cancellationFetches, 0);
    expect(await StorageService.getPartnerId(), isNull);
    expect(await StorageService.getPartnershipId(), isNull);
  });

  test('clear() discards a pending realtime refresh', () async {
    final repository = _GatedPartnerRepository();
    final state = PartnerState(repository: repository);

    final refresh = state.refreshFromRealtime();
    await repository.started.future;

    state.clear();
    repository.gate.complete(Success(PartnershipResponse(
      success: true,
      status: 'accepted',
      partnershipId: 5,
      partner: User(id: 7, displayName: 'Alex'),
    )));
    await refresh;

    expect(state.partnershipInfo, isNull);
    expect(repository.cancellationFetches, 0);
    expect(await StorageService.getPartnerId(), isNull);
  });

  test('a session lost while loading stops the fetch and drops the result',
      () async {
    final repository = _GatedPartnerRepository();
    final state = PartnerState(repository: repository);

    final load = state.fetchPartnership();
    await repository.started.future;

    await StorageService.clearAll();
    state.clear();
    repository.gate.complete(Success(PartnershipResponse(
      success: true,
      status: 'accepted',
      partnershipId: 5,
      partner: User(id: 7, displayName: 'Alex'),
    )));
    await load;

    expect(repository.cancellationFetches, 0);
    expect(state.partner, isNull);
    expect(await StorageService.getPartnerId(), isNull);
  });
}

/// Repository whose partnership fetch always fails, to prove a network error
/// does not wipe an already-cached partner.
class _FailingPartnerRepository extends PartnershipRepository {
  int cancellationFetches = 0;

  @override
  Future<ResultWrapper<PartnershipResponse>> getPartnership() async {
    return const NetworkError();
  }

  @override
  Future<ResultWrapper<PartnershipCancellation?>> getCancellation() async {
    cancellationFetches += 1;
    return const Success<PartnershipCancellation?>(null);
  }
}

/// Repository whose partnership lookup stays pending until the test releases
/// it, so a session can be lost while the request is in flight.
class _GatedPartnerRepository extends PartnershipRepository {
  final Completer<ResultWrapper<PartnershipResponse>> gate =
      Completer<ResultWrapper<PartnershipResponse>>();
  final Completer<void> started = Completer<void>();
  int cancellationFetches = 0;

  @override
  Future<ResultWrapper<PartnershipResponse>> getPartnership() {
    if (!started.isCompleted) started.complete();
    return gate.future;
  }

  @override
  Future<ResultWrapper<PartnershipCancellation?>> getCancellation() async {
    cancellationFetches += 1;
    return const Success<PartnershipCancellation?>(null);
  }
}
