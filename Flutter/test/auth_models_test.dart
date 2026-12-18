import 'package:flutter_test/flutter_test.dart';
import 'package:justus/all_imports.dart';

void main() {
  final timestamp = DateTime.utc(2026, 2, 3, 4, 5, 6);

  group('User.profileOnboardingCompletedAt', () {
    test('parses the joined user_profiles timestamp', () {
      final user = User.fromJson({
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
      });

      expect(user.id, 42);
      expect(user.email, 'alex@example.com');
      expect(user.authId, 'auth-42');
      expect(user.displayName, 'Alex');
      expect(user.profilePicUrl, 'profile/42/avatar.jpg');
      expect(user.partnershipCode, 'CODE42');
      expect(user.profileOnboardingCompletedAt, timestamp);
    });

    test('parses a flat timestamp and treats missing or NULL as null', () {
      final flat = User.fromJson({
        'id': 42,
        'profile_onboarding_completed_at': timestamp.toIso8601String(),
      });
      final missing = User.fromJson({
        'id': 42,
        'user_profiles': {'display_name': 'Alex'},
      });
      final explicitNull = User.fromJson({
        'id': 42,
        'user_profiles': {
          'display_name': 'Alex',
          'profile_onboarding_completed_at': null,
        },
      });

      expect(flat.profileOnboardingCompletedAt, timestamp);
      expect(missing.profileOnboardingCompletedAt, isNull);
      expect(explicitNull.profileOnboardingCompletedAt, isNull);
    });

    test('toJson and toCacheJson round-trip the timestamp', () {
      final user = User(
        id: 42,
        email: 'alex@example.com',
        authId: 'auth-42',
        createdAt: '2026-01-01T00:00:00Z',
        displayName: 'Alex',
        profilePicUrl: 'profile/42/avatar.jpg',
        partnershipCode: 'CODE42',
        profileOnboardingCompletedAt: timestamp,
      );

      final json = user.toJson();
      expect(
        json['profile_onboarding_completed_at'],
        timestamp.toIso8601String(),
      );
      final fromJson = User.fromJson(json);
      expect(fromJson.profileOnboardingCompletedAt, timestamp);
      expect(fromJson.email, 'alex@example.com');
      expect(fromJson.authId, 'auth-42');

      final cacheJson = user.toCacheJson();
      expect(
        cacheJson['profile_onboarding_completed_at'],
        timestamp.toIso8601String(),
      );
      final fromCache = User.fromJson(cacheJson);
      expect(fromCache.profileOnboardingCompletedAt, timestamp);
      expect(fromCache.displayName, 'Alex');
      expect(fromCache.profilePicUrl, 'profile/42/avatar.jpg');
      expect(fromCache.partnershipCode, 'CODE42');
      expect(fromCache.createdAt, '2026-01-01T00:00:00Z');
      expect(fromCache.email, isNull);
      expect(fromCache.authId, isNull);
    });

    test('copyWith sets and preserves the timestamp', () {
      final initial = User(id: 42, displayName: 'Alex');
      final updated = initial.copyWith(
        displayName: 'Alex Updated',
        profileOnboardingCompletedAt: timestamp,
      );
      final preserved = updated.copyWith(partnershipCode: 'NEW123');

      expect(initial.profileOnboardingCompletedAt, isNull);
      expect(updated.profileOnboardingCompletedAt, timestamp);
      expect(updated.displayName, 'Alex Updated');
      expect(preserved.profileOnboardingCompletedAt, timestamp);
      expect(preserved.displayName, 'Alex Updated');
      expect(preserved.partnershipCode, 'NEW123');
    });

    test('a null timestamp serializes and parses as null', () {
      final user = User(id: 42, displayName: 'Alex');

      expect(user.toJson()['profile_onboarding_completed_at'], isNull);
      expect(user.toCacheJson()['profile_onboarding_completed_at'], isNull);
      expect(User.fromJson(user.toJson()).profileOnboardingCompletedAt, isNull);
      expect(
        User.fromJson(user.toCacheJson()).profileOnboardingCompletedAt,
        isNull,
      );
    });
  });
}
