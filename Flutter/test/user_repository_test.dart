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

class _MockMediaService extends Mock implements MediaService {}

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

  final timestamp = DateTime.utc(2026, 2, 3, 4, 5, 6);

  setUpAll(() {
    installMockSecureStorage();
  });

  setUp(() async {
    StorageService.resetForTest();
    SharedPreferences.setMockInitialValues({});
    await StorageService.saveUserId(42);
  });

  test('fetchProfile selects and parses the onboarding timestamp', () async {
    final client = _MockClient();
    final from = _MockFrom();
    final filter = _MockFilter();
    final selected = <String>[];

    when(() => client.from('users')).thenAnswer((_) => from);
    when(() => from.select(any())).thenAnswer((invocation) {
      selected.add(invocation.positionalArguments[0] as String);
      return filter;
    });
    when(() => filter.eq('id', 42)).thenAnswer((_) => filter);
    when(() => filter.maybeSingle()).thenAnswer(
      (_) => _MockMaybeSingle({
        'id': 42,
        'email': 'alex@example.com',
        'auth_id': 'auth-42',
        'created_at': '2026-01-01T00:00:00Z',
        'user_profiles': {
          'display_name': 'Alex',
          'profile_pic_url': 'profile/42/avatar.jpg',
          'partnership_code': 'CODE42',
          'profile_onboarding_completed_at': timestamp.toIso8601String(),
        },
      }),
    );

    final result = await UserRepository(
      sbClient: client,
      mediaService: _MockMediaService(),
    ).fetchProfile();

    final user = result.valueOrNull!;
    expect(user.id, 42);
    expect(user.displayName, 'Alex');
    expect(user.profileOnboardingCompletedAt, timestamp);
    expect(selected, hasLength(1));
    expect(
      selected.single,
      'id, email, auth_id, created_at, user_profiles(display_name, '
      'profile_pic_url, partnership_code, profile_onboarding_completed_at)',
    );
  });

  test('fetchProfile returns null onboarding timestamp when NULL', () async {
    final client = _MockClient();
    final from = _MockFrom();
    final filter = _MockFilter();

    when(() => client.from('users')).thenAnswer((_) => from);
    when(() => from.select(any())).thenAnswer((_) => filter);
    when(() => filter.eq('id', 42)).thenAnswer((_) => filter);
    when(() => filter.maybeSingle()).thenAnswer(
      (_) => _MockMaybeSingle({
        'id': 42,
        'email': 'alex@example.com',
        'auth_id': 'auth-42',
        'created_at': '2026-01-01T00:00:00Z',
        'user_profiles': {
          'display_name': 'Alex',
          'profile_pic_url': null,
          'partnership_code': 'CODE42',
          'profile_onboarding_completed_at': null,
        },
      }),
    );

    final result = await UserRepository(
      sbClient: client,
      mediaService: _MockMediaService(),
    ).fetchProfile();

    expect(result.isSuccess, isTrue);
    expect(result.valueOrNull!.displayName, 'Alex');
    expect(result.valueOrNull!.profileOnboardingCompletedAt, isNull);
  });

  test('fetchProfileByAuthId also selects and parses the timestamp', () async {
    final client = _MockClient();
    final from = _MockFrom();
    final filter = _MockFilter();
    final selected = <String>[];

    when(() => client.from('users')).thenAnswer((_) => from);
    when(() => from.select(any())).thenAnswer((invocation) {
      selected.add(invocation.positionalArguments[0] as String);
      return filter;
    });
    when(() => filter.eq('auth_id', 'auth-42')).thenAnswer((_) => filter);
    when(() => filter.maybeSingle()).thenAnswer(
      (_) => _MockMaybeSingle({
        'id': 42,
        'email': 'alex@example.com',
        'auth_id': 'auth-42',
        'created_at': '2026-01-01T00:00:00Z',
        'user_profiles': {
          'display_name': 'Alex',
          'profile_pic_url': 'profile/42/avatar.jpg',
          'partnership_code': 'CODE42',
          'profile_onboarding_completed_at': timestamp.toIso8601String(),
        },
      }),
    );

    final result = await UserRepository(
      sbClient: client,
      mediaService: _MockMediaService(),
    ).fetchProfileByAuthId('auth-42');

    expect(result.valueOrNull!.profileOnboardingCompletedAt, timestamp);
    expect(selected, hasLength(1));
    expect(
      selected.single,
      'id, email, auth_id, created_at, user_profiles(display_name, '
      'profile_pic_url, partnership_code, profile_onboarding_completed_at)',
    );
  });

  test('updateDisplayName calls profile_update_display_name RPC', () async {
    final client = _MockClient();
    when(
      () => client.rpc(
        'profile_update_display_name',
        params: {'p_display_name': 'Alexis'},
      ),
    ).thenAnswer((_) => _FakeRpc(null));

    final result = await UserRepository(
      sbClient: client,
      mediaService: _MockMediaService(),
    ).updateDisplayName('Alexis');

    expect(result, isA<Success<void>>());
    verify(
      () => client.rpc(
        'profile_update_display_name',
        params: {'p_display_name': 'Alexis'},
      ),
    ).called(1);
    verifyNever(() => client.from(any()));
  });

  test(
    'completeProfileOnboarding calls profile_complete_onboarding RPC',
    () async {
      final client = _MockClient();
      when(
        () => client.rpc(
          'profile_complete_onboarding',
          params: {'p_display_name': 'Alexis'},
        ),
      ).thenAnswer((_) => _FakeRpc(null));

      final result = await UserRepository(
        sbClient: client,
        mediaService: _MockMediaService(),
      ).completeProfileOnboarding('Alexis');

      expect(result, isA<Success<void>>());
      verify(
        () => client.rpc(
          'profile_complete_onboarding',
          params: {'p_display_name': 'Alexis'},
        ),
      ).called(1);
      verifyNever(() => client.from(any()));
    },
  );

  test('updateDisplayName surfaces RPC failures without success', () async {
    final client = _MockClient();
    when(
      () => client.rpc(
        'profile_update_display_name',
        params: {'p_display_name': 'Alexis'},
      ),
    ).thenThrow(
      const sb.PostgrestException(
        message: 'API-VALIDATION-003: User not authenticated or invalid ID',
        code: '42501',
      ),
    );

    final result = await UserRepository(
      sbClient: client,
      mediaService: _MockMediaService(),
    ).updateDisplayName('Alexis');

    expect(result, isA<GenericError<void>>());
    expect(result.isSuccess, isFalse);
    verifyNever(() => client.from(any()));
  });

  test(
    'completeProfileOnboarding surfaces RPC failures without success',
    () async {
      final client = _MockClient();
      when(
        () => client.rpc(
          'profile_complete_onboarding',
          params: {'p_display_name': 'Alexis'},
        ),
      ).thenThrow(
        const sb.PostgrestException(
          message: 'API-VALIDATION-003: User not authenticated or invalid ID',
          code: '42501',
        ),
      );

      final result = await UserRepository(
        sbClient: client,
        mediaService: _MockMediaService(),
      ).completeProfileOnboarding('Alexis');

      expect(result, isA<GenericError<void>>());
      expect(result.isSuccess, isFalse);
      verifyNever(() => client.from(any()));
    },
  );
}
