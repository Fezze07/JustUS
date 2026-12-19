import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

class OnboardingCompleteScreen extends StatelessWidget {
  const OnboardingCompleteScreen({super.key});

  static const String routeName = '/onboarding/complete';
  static const int driveTabIndex = 4;
  static const int moodTabIndex = 2;
  static const int homeTabIndex = 0;

  void _openTab(BuildContext context, int tabIndex) {
    Navigator.of(context).pushNamedAndRemoveUntil(
      AppRoutes.mainShell,
      (route) => false,
      arguments: tabIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = context.palette;

    return VPScaffold(
      showAppBar: false,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  loc.onboarding_completeTitle,
                  textAlign: TextAlign.center,
                  style: AppTypography.headline.copyWith(
                    fontWeight: FontWeight.bold,
                    color: palette.contentPrimary,
                  ),
                ),
                const SizedBox(height: AppSpacing.xl),
                VPButton(
                  key: const ValueKey('onboarding-complete-add-photo'),
                  label: loc.onboarding_completeAddPhoto,
                  onPressed: () => _openTab(context, driveTabIndex),
                ),
                const SizedBox(height: AppSpacing.md),
                VPButton(
                  key: const ValueKey('onboarding-complete-change-mood'),
                  label: loc.onboarding_completeChangeMood,
                  onPressed: () => _openTab(context, moodTabIndex),
                ),
                const SizedBox(height: AppSpacing.md),
                VPButton(
                  key: const ValueKey('onboarding-complete-home'),
                  label: loc.onboarding_completeHome,
                  onPressed: () => _openTab(context, homeTabIndex),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
