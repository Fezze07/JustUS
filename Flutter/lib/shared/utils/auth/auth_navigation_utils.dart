import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:justus/all_imports.dart';

class AuthNavigationUtils {
  static Future<String> _resolvePostAuthRoute(BuildContext context) async {
    final authState = context.read<AuthState>();
    if (!authState.isLoggedIn) {
      return AppRoutes.login;
    }

    final partnerState = context.read<PartnerState>();
    final partnershipResult = await partnerState
        .fetchPartnershipForRouting()
        .timeout(const Duration(seconds: 5));
    if (partnershipResult is! Success<PartnershipResponse>) {
      throw partnershipResult;
    }

    final partnership = partnershipResult.value;
    await authState.syncPartnership(partnership);
    if (!authState.hasPartner) {
      return AppRoutes.partner;
    }

    if (!context.mounted) {
      throw StateError('Navigation context is no longer mounted');
    }
    final profileState = context.read<ProfileState>();
    final profileResult = await profileState.fetchProfileForRouting().timeout(
      const Duration(seconds: 5),
    );
    if (profileResult is! Success<User>) {
      throw profileResult;
    }

    final user = profileResult.value;
    if (user.profileOnboardingCompletedAt == null) {
      return AppRoutes.onboardingProfile;
    }

    final userId = authState.userId;
    final isMember =
        userId != null &&
        (userId == partnership.userIdA || userId == partnership.userIdB);
    if (!isMember) {
      throw StateError(
        'Authenticated user is not part of the accepted partnership',
      );
    }
    final coupleOnboardingCompletedAt =
        CoupleOnboardingScreen.resolveTimestamps(
          partnership: partnership,
          userId: userId,
        ).own;

    if (coupleOnboardingCompletedAt == null) {
      return AppRoutes.onboardingCouple;
    }

    return AppRoutes.mainShell;
  }

  static String fallbackPostAuthRouteName(BuildContext context) {
    final authState = context.read<AuthState>();
    if (!authState.isLoggedIn) {
      return AppRoutes.login;
    }
    return authState.hasPartner ? AppRoutes.mainShell : AppRoutes.partner;
  }

  /// Centralized post-authentication destination decision (F-N10).
  /// Single source of truth for determining whether a user lands on
  /// [LoginScreen], [PartnerScreen], [PersonalOnboardingScreen],
  /// [CoupleOnboardingScreen], [OnboardingCompleteScreen] or [MainShell].
  static Future<Widget> determinePostAuthDestination(BuildContext context) async {
    return switch (await _resolvePostAuthRoute(context)) {
      AppRoutes.login => const LoginScreen(),
      AppRoutes.partner => const PartnerScreen(),
      AppRoutes.onboardingProfile => const PersonalOnboardingScreen(),
      AppRoutes.onboardingCouple => const CoupleOnboardingScreen(),
      AppRoutes.onboardingComplete => const OnboardingCompleteScreen(),
      AppRoutes.mainShell => const MainShell(),
      _ => const PartnerScreen(),
    };
  }

  /// Returns the route name string corresponding to the post-authentication destination.
  static Future<String> determinePostAuthRouteName(BuildContext context) {
    return _resolvePostAuthRoute(context);
  }
}
