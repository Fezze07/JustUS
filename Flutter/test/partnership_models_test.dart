import 'package:flutter_test/flutter_test.dart';
import 'package:justus/all_imports.dart';

void main() {
  final user1Timestamp = DateTime.utc(2026, 3, 4, 5, 6, 7);
  final user2Timestamp = DateTime.utc(2026, 3, 5, 8, 9, 10);
  final updatedTimestamp = DateTime.utc(2026, 4, 6, 7, 8, 9);

  group('PartnershipResponse onboarding timestamps', () {
    test('fromJson parses both individual timestamps and existing fields', () {
      final parsed = PartnershipResponse.fromJson({
        'success': true,
        'partnership_id': 12,
        'status': 'accepted',
        'partner_id': 9,
        'partner_display_name': 'Alex',
        'partner_profile_pic_url': 'profile/9/avatar.jpg',
        'anniversary_date': '2026-02-14',
        'couple_emojis': '💜',
        'user_id_a': 4,
        'user_id_b': 9,
        'couple_onboarding_user_1_completed_at': user1Timestamp
            .toIso8601String(),
        'couple_onboarding_user_2_completed_at': user2Timestamp
            .toIso8601String(),
      });

      expect(parsed.success, isTrue);
      expect(parsed.partnershipId, 12);
      expect(parsed.status, 'accepted');
      expect(parsed.partner?.id, 9);
      expect(parsed.partner?.displayName, 'Alex');
      expect(parsed.partner?.profilePicUrl, 'profile/9/avatar.jpg');
      expect(parsed.anniversaryDate, DateTime(2026, 2, 14));
      expect(parsed.coupleEmojis, '💜');
      expect(parsed.userIdA, 4);
      expect(parsed.userIdB, 9);
      expect(parsed.coupleOnboardingUser1CompletedAt, user1Timestamp);
      expect(parsed.coupleOnboardingUser2CompletedAt, user2Timestamp);
    });

    test('fromJson leaves missing, NULL or invalid timestamps null', () {
      final missing = PartnershipResponse.fromJson({'partnership_id': 12});
      final explicitNull = PartnershipResponse.fromJson({
        'partnership_id': 12,
        'couple_onboarding_user_1_completed_at': null,
        'couple_onboarding_user_2_completed_at': null,
      });
      final invalid = PartnershipResponse.fromJson({
        'partnership_id': 12,
        'couple_onboarding_user_1_completed_at': '',
        'couple_onboarding_user_2_completed_at': 'not-a-timestamp',
      });

      expect(missing.coupleOnboardingUser1CompletedAt, isNull);
      expect(missing.coupleOnboardingUser2CompletedAt, isNull);
      expect(explicitNull.coupleOnboardingUser1CompletedAt, isNull);
      expect(explicitNull.coupleOnboardingUser2CompletedAt, isNull);
      expect(invalid.coupleOnboardingUser1CompletedAt, isNull);
      expect(invalid.coupleOnboardingUser2CompletedAt, isNull);
    });

    test('fromJson does not map a shared couple onboarding timestamp', () {
      final parsed = PartnershipResponse.fromJson({
        'partnership_id': 12,
        'couple_onboarding_completed_at': user1Timestamp.toIso8601String(),
      });

      expect(parsed.coupleOnboardingUser1CompletedAt, isNull);
      expect(parsed.coupleOnboardingUser2CompletedAt, isNull);
    });

    test('copyWith preserves ids, timestamps and existing fields', () {
      final partner = User(id: 9, displayName: 'Alex');
      final original = PartnershipResponse(
        success: true,
        partnershipId: 12,
        status: 'accepted',
        partner: partner,
        message: 'ok',
        error: 'none',
        anniversaryDate: DateTime(2026, 2, 14),
        coupleEmojis: '💜',
        userIdA: 4,
        userIdB: 9,
        coupleOnboardingUser1CompletedAt: user1Timestamp,
        coupleOnboardingUser2CompletedAt: user2Timestamp,
      );

      final updated = original.copyWith(coupleEmojis: '💙');

      expect(updated.success, isTrue);
      expect(updated.partnershipId, 12);
      expect(updated.status, 'accepted');
      expect(updated.partner, same(partner));
      expect(updated.message, 'ok');
      expect(updated.error, 'none');
      expect(updated.anniversaryDate, DateTime(2026, 2, 14));
      expect(updated.coupleEmojis, '💙');
      expect(updated.userIdA, 4);
      expect(updated.userIdB, 9);
      expect(updated.coupleOnboardingUser1CompletedAt, user1Timestamp);
      expect(updated.coupleOnboardingUser2CompletedAt, user2Timestamp);
    });

    test('copyWith allows updating ids and both timestamps', () {
      final original = PartnershipResponse(
        success: true,
        userIdA: 4,
        userIdB: 9,
        coupleOnboardingUser1CompletedAt: user1Timestamp,
        coupleOnboardingUser2CompletedAt: user2Timestamp,
      );

      final updated = original.copyWith(
        userIdA: 10,
        userIdB: 11,
        coupleOnboardingUser1CompletedAt: updatedTimestamp,
        coupleOnboardingUser2CompletedAt: updatedTimestamp,
      );

      expect(updated.userIdA, 10);
      expect(updated.userIdB, 11);
      expect(updated.coupleOnboardingUser1CompletedAt, updatedTimestamp);
      expect(updated.coupleOnboardingUser2CompletedAt, updatedTimestamp);
    });
  });
}
