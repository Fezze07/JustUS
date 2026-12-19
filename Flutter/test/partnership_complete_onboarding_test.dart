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
    'completeCoupleOnboarding calls partnership_complete_onboarding with all params',
    () async {
      final client = _MockClient();
      when(
        () => client.rpc(
          'partnership_complete_onboarding',
          params: {
            'p_partnership_id': 9001,
            'p_couple_emojis': '🔥',
            'p_anniversary_date': '2025-12-20',
          },
        ),
      ).thenAnswer((_) => _FakeRpc(null));

      final result = await PartnershipRepository(
        sbClient: client,
      ).completeCoupleOnboarding(
        partnershipId: 9001,
        coupleEmojis: '🔥',
        anniversaryDate: DateTime(2025, 12, 20),
      );

      expect(result, isA<Success<void>>());
      verify(
        () => client.rpc(
          'partnership_complete_onboarding',
          params: {
            'p_partnership_id': 9001,
            'p_couple_emojis': '🔥',
            'p_anniversary_date': '2025-12-20',
          },
        ),
      ).called(1);
      verifyNever(() => client.from(any()));
    },
  );

  test('completeCoupleOnboarding invalidates the cache and refreshes fields',
      () async {
    final client = _MockClient();
    final from = _MockFrom();
    final filter = _MockFilter();
    final rows = <sb.PostgrestMap>[
      {
        'partnership_id': 9001,
        'status': 'accepted',
        'user_id_a': 7,
        'user_id_b': 8,
        'anniversary_date': '2024-01-01',
        'couple_emojis': '❤️',
        'couple_onboarding_user_1_completed_at': null,
        'couple_onboarding_user_2_completed_at': '2024-01-01T00:00:00Z',
      },
      {
        'partnership_id': 9001,
        'status': 'accepted',
        'user_id_a': 7,
        'user_id_b': 8,
        'anniversary_date': '2025-12-20',
        'couple_emojis': '🔥',
        'couple_onboarding_user_1_completed_at': '2026-12-19T12:00:00Z',
        'couple_onboarding_user_2_completed_at': '2024-01-01T00:00:00Z',
      },
    ];

    when(() => client.from('v_active_partnership')).thenAnswer((_) => from);
    when(() => from.select()).thenAnswer((_) => filter);
    when(
      () => filter.maybeSingle(),
    ).thenAnswer((_) => _MockMaybeSingle(rows.removeAt(0)));
    when(
      () => client.rpc(
        'partnership_complete_onboarding',
        params: {
          'p_partnership_id': 9001,
          'p_couple_emojis': '🔥',
          'p_anniversary_date': '2025-12-20',
        },
      ),
    ).thenAnswer((_) => _FakeRpc(null));

    final repository = PartnershipRepository(sbClient: client);
    final before = await repository.getPartnership();
    expect(before.valueOrNull?.coupleEmojis, '❤️');
    expect(before.valueOrNull?.coupleOnboardingUser1CompletedAt, isNull);

    final result = await repository.completeCoupleOnboarding(
      partnershipId: 9001,
      coupleEmojis: '🔥',
      anniversaryDate: DateTime(2025, 12, 20),
    );
    expect(result, isA<Success<void>>());

    final refreshed = await repository.getPartnership();

    expect(refreshed.valueOrNull?.coupleEmojis, '🔥');
    expect(refreshed.valueOrNull?.anniversaryDate, DateTime(2025, 12, 20));
    expect(
      refreshed.valueOrNull?.coupleOnboardingUser1CompletedAt,
      DateTime.utc(2026, 12, 19, 12),
    );
    expect(
      refreshed.valueOrNull?.coupleOnboardingUser2CompletedAt,
      DateTime.utc(2024),
    );
    expect(rows, isEmpty);
    verify(() => client.from('v_active_partnership')).called(2);
  });

  test(
    'completeCoupleOnboarding propagates RPC failures and refreshes on next read',
    () async {
      final client = _MockClient();
      final from = _MockFrom();
      final filter = _MockFilter();
      final rows = <sb.PostgrestMap>[
        {
          'partnership_id': 9001,
          'status': 'accepted',
          'couple_emojis': '❤️',
          'anniversary_date': '2024-01-01',
          'couple_onboarding_user_1_completed_at': null,
        },
        {
          'partnership_id': 9001,
          'status': 'accepted',
          'couple_emojis': '🔥',
          'anniversary_date': '2025-12-20',
          'couple_onboarding_user_1_completed_at': '2026-12-19T12:00:00Z',
        },
      ];

      when(() => client.from('v_active_partnership')).thenAnswer((_) => from);
      when(() => from.select()).thenAnswer((_) => filter);
      when(
        () => filter.maybeSingle(),
      ).thenAnswer((_) => _MockMaybeSingle(rows.removeAt(0)));
      when(
        () => client.rpc(
          'partnership_complete_onboarding',
          params: any(named: 'params'),
        ),
      ).thenThrow(
        const sb.PostgrestException(
          message: 'API-VALIDATION-007: No active partnership found',
          code: '42501',
        ),
      );

      final repository = PartnershipRepository(sbClient: client);
      await repository.getPartnership();

      final result = await repository.completeCoupleOnboarding(
        partnershipId: 9001,
        coupleEmojis: '🔥',
        anniversaryDate: DateTime(2025, 12, 20),
      );

      expect(result, isA<GenericError<void>>());
      expect(result.isSuccess, isFalse);

      final refreshed = await repository.getPartnership();
      expect(refreshed.valueOrNull?.coupleEmojis, '🔥');
      expect(rows, isEmpty);
      verify(() => client.from('v_active_partnership')).called(2);
      verifyNever(() => client.from('partnerships'));
    },
  );
}
