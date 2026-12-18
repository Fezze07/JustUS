import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_secure_storage.dart';

class _MockClient extends Mock implements sb.SupabaseClient {}

class _MockFrom extends Mock implements sb.SupabaseQueryBuilder {}

class _MockFilter extends Mock
    implements sb.PostgrestFilterBuilder<sb.PostgrestList> {}

class _FakeRpc extends Mock implements sb.PostgrestFilterBuilder<dynamic> {
  _FakeRpc(this.result);

  final Object? result;

  @override
  Future<R> then<R>(
    Function(Object? value) onValue, {
    Function? onError,
  }) async {
    try {
      return await onValue(result) as R;
    } catch (error, stackTrace) {
      if (onError == null) rethrow;
      return onError(error, stackTrace) as R;
    }
  }
}

class _MockMaybeSingle extends Mock
    implements sb.PostgrestTransformBuilder<sb.PostgrestMap?> {
  _MockMaybeSingle(this.row);

  final sb.PostgrestMap? row;

  @override
  Future<R> then<R>(
    Function(sb.PostgrestMap? value) onValue, {
    Function? onError,
  }) async {
    try {
      return await onValue(row) as R;
    } catch (error, stackTrace) {
      if (onError == null) rethrow;
      return onError(error, stackTrace) as R;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    installMockSecureStorage();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    PartnershipRepository.clearPartnershipCache();
    await StorageService.saveUserId(7);
  });

  test(
    'updateAnniversaryDate calls partnership_update_anniversary_date RPC',
    () async {
      final client = _MockClient();
      final from = _MockFrom();
      final filter = _MockFilter();

      when(() => client.from('v_active_partnership')).thenAnswer((_) => from);
      when(() => from.select()).thenAnswer((_) => filter);
      when(() => filter.maybeSingle()).thenAnswer(
        (_) => _MockMaybeSingle({'partnership_id': 9001, 'status': 'accepted'}),
      );
      when(
        () => client.rpc(
          'partnership_update_anniversary_date',
          params: {
            'p_partnership_id': 9001,
            'p_anniversary_date': '2026-12-18',
          },
        ),
      ).thenAnswer((_) => _FakeRpc(null));

      final result = await PartnershipRepository(
        sbClient: client,
      ).updateAnniversaryDate(DateTime(2026, 12, 18));

      expect(result, isA<Success<void>>());
      verify(
        () => client.rpc(
          'partnership_update_anniversary_date',
          params: {
            'p_partnership_id': 9001,
            'p_anniversary_date': '2026-12-18',
          },
        ),
      ).called(1);
      verifyNever(() => client.from('partnerships'));
    },
  );

  test('updateAnniversaryDate invalidates the cache after success', () async {
    final client = _MockClient();
    final from = _MockFrom();
    final filter = _MockFilter();
    final rows = <sb.PostgrestMap>[
      {
        'partnership_id': 9001,
        'status': 'accepted',
        'anniversary_date': '2024-02-14',
      },
      {
        'partnership_id': 9001,
        'status': 'accepted',
        'anniversary_date': '2025-12-18',
      },
    ];

    when(() => client.from('v_active_partnership')).thenAnswer((_) => from);
    when(() => from.select()).thenAnswer((_) => filter);
    when(
      () => filter.maybeSingle(),
    ).thenAnswer((_) => _MockMaybeSingle(rows.removeAt(0)));
    when(
      () => client.rpc(
        'partnership_update_anniversary_date',
        params: {'p_partnership_id': 9001, 'p_anniversary_date': '2025-12-18'},
      ),
    ).thenAnswer((_) => _FakeRpc(null));

    final repository = PartnershipRepository(sbClient: client);
    final result = await repository.updateAnniversaryDate(
      DateTime(2025, 12, 18),
    );
    expect(result, isA<Success<void>>());

    final refreshed = await repository.getPartnership();

    expect(refreshed.valueOrNull?.anniversaryDate, DateTime(2025, 12, 18));
    expect(rows, isEmpty);
    verify(() => client.from('v_active_partnership')).called(2);
  });

  test(
    'updateAnniversaryDate propagates RPC failures without success',
    () async {
      final client = _MockClient();
      final from = _MockFrom();
      final filter = _MockFilter();

      when(() => client.from('v_active_partnership')).thenAnswer((_) => from);
      when(() => from.select()).thenAnswer((_) => filter);
      when(() => filter.maybeSingle()).thenAnswer(
        (_) => _MockMaybeSingle({'partnership_id': 9001, 'status': 'accepted'}),
      );
      when(
        () => client.rpc(
          'partnership_update_anniversary_date',
          params: {
            'p_partnership_id': 9001,
            'p_anniversary_date': '2026-12-18',
          },
        ),
      ).thenThrow(
        const sb.PostgrestException(
          message: 'API-VALIDATION-007: No active partnership found',
          code: '42501',
        ),
      );

      final result = await PartnershipRepository(
        sbClient: client,
      ).updateAnniversaryDate(DateTime(2026, 12, 18));

      expect(result, isA<GenericError<void>>());
      expect(result.isSuccess, isFalse);
      verifyNever(() => client.from('partnerships'));
    },
  );

  test(
    'fails explicitly without an RPC when no active partnership exists',
    () async {
      final client = _MockClient();
      final from = _MockFrom();
      final filter = _MockFilter();

      when(() => client.from('v_active_partnership')).thenAnswer((_) => from);
      when(() => from.select()).thenAnswer((_) => filter);
      when(
        () => filter.maybeSingle(),
      ).thenAnswer((_) => _MockMaybeSingle(null));

      final result = await PartnershipRepository(
        sbClient: client,
      ).updateAnniversaryDate(DateTime(2026, 12, 18));

      expect(result, isA<GenericError<void>>());
      final error = result as GenericError<void>;
      expect(error.details, isA<AppError>());
      expect((error.details as AppError).code, ErrorCodes.dbNotFound001);
      verifyNever(
        () => client.rpc(
          'partnership_update_anniversary_date',
          params: any(named: 'params'),
        ),
      );
      verifyNever(() => client.from('partnerships'));
    },
  );

  test(
    'fails explicitly without an RPC when the partnership lookup fails',
    () async {
      final client = _MockClient();
      final from = _MockFrom();
      final filter = _MockFilter();

      when(() => client.from('v_active_partnership')).thenAnswer((_) => from);
      when(() => from.select()).thenAnswer((_) => filter);
      when(() => filter.maybeSingle()).thenThrow(
        const sb.PostgrestException(
          message: 'partnership lookup failed',
          code: 'DB-READ-001',
        ),
      );

      final result = await PartnershipRepository(
        sbClient: client,
      ).updateAnniversaryDate(DateTime(2026, 12, 18));

      expect(result, isA<GenericError<void>>());
      final error = result as GenericError<void>;
      expect(error.details, isA<AppError>());
      expect((error.details as AppError).code, ErrorCodes.apiValidation007);
      verifyNever(
        () => client.rpc(
          'partnership_update_anniversary_date',
          params: any(named: 'params'),
        ),
      );
      verifyNever(() => client.from('partnerships'));
    },
  );

  test(
    'fails explicitly without an RPC when the partnership id is missing',
    () async {
      final client = _MockClient();
      final from = _MockFrom();
      final filter = _MockFilter();

      when(() => client.from('v_active_partnership')).thenAnswer((_) => from);
      when(() => from.select()).thenAnswer((_) => filter);
      when(
        () => filter.maybeSingle(),
      ).thenAnswer((_) => _MockMaybeSingle({'status': 'accepted'}));

      final result = await PartnershipRepository(
        sbClient: client,
      ).updateAnniversaryDate(DateTime(2026, 12, 18));

      expect(result, isA<GenericError<void>>());
      final error = result as GenericError<void>;
      expect(error.details, isA<AppError>());
      expect((error.details as AppError).code, ErrorCodes.dbNotFound001);
      verifyNever(
        () => client.rpc(
          'partnership_update_anniversary_date',
          params: any(named: 'params'),
        ),
      );
      verifyNever(() => client.from('partnerships'));
    },
  );
}
