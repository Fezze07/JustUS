import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_secure_storage.dart';

class _MockClient extends Mock implements sb.SupabaseClient {}

class _MockFrom extends Mock implements sb.SupabaseQueryBuilder {}

class _FakeEq extends Mock implements sb.PostgrestFilterBuilder<sb.PostgrestList> {
  @override
  Future<R> then<R>(Function(sb.PostgrestList value) onValue,
      {Function? onError}) async {
    try {
      return await onValue(<Map<String, dynamic>>[]) as R;
    } catch (error, stackTrace) {
      if (onError == null) rethrow;
      return onError(error, stackTrace) as R;
    }
  }
}

class _ProbePartnershipRepository extends PartnershipRepository {
  _ProbePartnershipRepository(this.client, {this.partnershipId = 9001});

  final sb.SupabaseClient client;
  final int? partnershipId;

  @override
  sb.SupabaseClient get sbClient => client;

  @override
  Future<Map<String, dynamic>?> getActivePartnership() async =>
      partnershipId == null ? null : {'partnership_id': partnershipId};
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
    test('writes the shared field on the active partnership', () async {
      final client = _MockClient();
      final from = _MockFrom();
      final eq = _FakeEq();

      when(() => client.from('partnerships')).thenAnswer((_) => from);
      when(() => from.update({'couple_emojis': '💜'})).thenAnswer((_) => eq);
      when(() => eq.eq('id', 9001)).thenAnswer((_) => eq);

      final result = await _ProbePartnershipRepository(client)
          .updateCoupleEmojis('💜');

      expect(result.isSuccess, isTrue);
      verify(() => from.update({'couple_emojis': '💜'})).called(1);
      verify(() => eq.eq('id', 9001)).called(1);
    });

    test('fails without writing when there is no active partnership', () async {
      final client = _MockClient();

      final result =
          await _ProbePartnershipRepository(client, partnershipId: null)
              .updateCoupleEmojis('💜');

      expect(result.isSuccess, isFalse);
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
