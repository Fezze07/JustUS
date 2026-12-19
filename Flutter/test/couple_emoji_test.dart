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
  Future<R> then<R>(Function(sb.PostgrestMap? value) onValue,
      {Function? onError}) async {
    try {
      return await onValue(row) as R;
    } catch (error, stackTrace) {
      if (onError == null) rethrow;
      return onError(error, stackTrace) as R;
    }
  }
}

class _ProbePartnershipRepository extends PartnershipRepository {
  _ProbePartnershipRepository(this.client);

  final sb.SupabaseClient client;

  @override
  sb.SupabaseClient get sbClient => client;
}

/// Stubs the real `v_active_partnership.select().maybeSingle()` chain.
void _stubActivePartnership(sb.SupabaseClient client, sb.PostgrestMap? row) {
  final from = _MockFrom();
  final filter = _MockFilter();

  when(() => client.from('v_active_partnership')).thenAnswer((_) => from);
  when(() => from.select()).thenAnswer((_) => filter);
  when(() => filter.maybeSingle()).thenAnswer((_) => _MockMaybeSingle(row));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    PartnershipRepository.clearPartnershipCache();
  });

  group('PartnershipResponse parsing', () {
    test('reads couple_emojis from the view row', () {
      final parsed = PartnershipResponse.fromJson({
        'partnership_id': 5,
        'couple_emojis': '💜',
      });

      expect(parsed.coupleEmojis, '💜');
    });

    test('defaults to ❤️ when the row has no couple_emojis', () {
      final parsed = PartnershipResponse.fromJson({'partnership_id': 5});

      expect(parsed.coupleEmojis, '❤️');
    });
  });

  group('PartnershipRepository.updateCoupleEmojis', () {
    test('calls partnership_update_couple_emojis for the active partnership',
        () async {
      await StorageService.saveUserId(7);
      final client = _MockClient();
      _stubActivePartnership(client, {'partnership_id': 9001});

      when(
        () => client.rpc(
          'partnership_update_couple_emojis',
          params: {'p_partnership_id': 9001, 'p_couple_emojis': '💜'},
        ),
      ).thenAnswer((_) => _FakeRpc(null));

      final result = await _ProbePartnershipRepository(client)
          .updateCoupleEmojis('💜');

      expect(result, isA<Success<void>>());
      verify(
        () => client.rpc(
          'partnership_update_couple_emojis',
          params: {'p_partnership_id': 9001, 'p_couple_emojis': '💜'},
        ),
      ).called(1);
      verifyNever(() => client.from('partnerships'));
    });

    test('invalidates the cache so the next fetch returns the new emojis',
        () async {
      await StorageService.saveUserId(7);
      final client = _MockClient();
      final from = _MockFrom();
      final filter = _MockFilter();
      final rows = <sb.PostgrestMap>[
        {'partnership_id': 9001, 'couple_emojis': '💜'},
        {'partnership_id': 9001, 'couple_emojis': '🔥'},
      ];

      when(() => client.from('v_active_partnership')).thenAnswer((_) => from);
      when(() => from.select()).thenAnswer((_) => filter);
      when(
        () => filter.maybeSingle(),
      ).thenAnswer((_) => _MockMaybeSingle(rows.removeAt(0)));
      when(
        () => client.rpc(
          'partnership_update_couple_emojis',
          params: {'p_partnership_id': 9001, 'p_couple_emojis': '🔥'},
        ),
      ).thenAnswer((_) => _FakeRpc(null));

      final repository = _ProbePartnershipRepository(client);
      final result = await repository.updateCoupleEmojis('🔥');
      expect(result, isA<Success<void>>());

      final refreshed = await repository.getPartnership();

      expect(refreshed.valueOrNull?.coupleEmojis, '🔥');
      expect(rows, isEmpty);
      verify(() => client.from('v_active_partnership')).called(2);
    });

    test('propagates RPC failures without success', () async {
      await StorageService.saveUserId(7);
      final client = _MockClient();
      _stubActivePartnership(client, {'partnership_id': 9001});

      when(
        () => client.rpc(
          'partnership_update_couple_emojis',
          params: {'p_partnership_id': 9001, 'p_couple_emojis': '💜'},
        ),
      ).thenThrow(
        const sb.PostgrestException(
          message: 'API-VALIDATION-007: No active partnership found',
          code: '42501',
        ),
      );

      final result = await _ProbePartnershipRepository(client)
          .updateCoupleEmojis('💜');

      expect(result, isA<GenericError<void>>());
      expect(result.isSuccess, isFalse);
      verifyNever(() => client.from('partnerships'));
    });

    test('fails without calling the RPC when there is no active partnership',
        () async {
      await StorageService.saveUserId(7);
      final client = _MockClient();
      _stubActivePartnership(client, null);

      final result = await _ProbePartnershipRepository(client)
          .updateCoupleEmojis('💜');

      expect(result.isSuccess, isFalse);
      verifyNever(
        () => client.rpc(
          'partnership_update_couple_emojis',
          params: any(named: 'params'),
        ),
      );
      verifyNever(() => client.from('partnerships'));
    });
  });

  group('couple emoji cache scoping', () {
    test('reads only the value stored for the requested partnership', () async {
      await StorageService.saveCoupleEmojis(5, '💜');

      expect(await StorageService.getCoupleEmojis(5), '💜');
      expect(await StorageService.getCoupleEmojis(9), isNull);
    });

    test('a reversible cancellation keeps the cached value', () async {
      await StorageService.savePartnershipId(5);
      await StorageService.saveCoupleEmojis(5, '💜');

      await StorageService.clearPartner();

      expect(await StorageService.getCoupleEmojis(5), '💜');
    });

    test('logout removes the cached value', () async {
      await StorageService.saveCoupleEmojis(5, '💜');

      await StorageService.clearAll();

      expect(await StorageService.getCoupleEmojis(5), isNull);
    });
  });
}
