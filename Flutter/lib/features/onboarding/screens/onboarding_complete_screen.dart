import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

class OnboardingCompleteScreen extends StatelessWidget {
  const OnboardingCompleteScreen({super.key});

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

  String? _nonEmpty(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = context.palette;
    final authState = context.watch<AuthState>();
    final profileState = context.watch<ProfileState>();
    final partnerState = context.watch<PartnerState>();

    final ownName =
        _nonEmpty(profileState.userProfile?.displayName) ??
        _nonEmpty(authState.username) ??
        loc.common_youTitle;
    final partner = partnerState.partner ?? profileState.partnerProfile;
    final partnerName =
        _nonEmpty(partner?.displayName) ??
        _nonEmpty(authState.partnerDisplayName) ??
        loc.common_partner;
    final ownPhotoUrl = profileState.versionedProfilePicUrl;
    final partnerPhotoUrl = partner?.profilePicUrl;

    return VPScaffold(
      showAppBar: false,
      body: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    palette.homeBlob.withValues(
                      alpha: palette.isDark ? 0.95 : 1,
                    ),
                    palette.canvas,
                    palette.canvas,
                  ],
                  stops: const [0, 0.58, 1],
                ),
              ),
            ),
          ),
          Positioned(
            top: -70,
            right: -50,
            child: _GlowOrb(
              size: 220,
              color: palette.accentPurple.withValues(
                alpha: palette.isDark ? 0.28 : 0.18,
              ),
            ),
          ),
          Positioned(
            bottom: 36,
            left: -72,
            child: _GlowOrb(
              size: 220,
              color: palette.accentPink.withValues(
                alpha: palette.isDark ? 0.14 : 0.1,
              ),
            ),
          ),
          Positioned(
            top: AppSpacing.xl + AppSpacing.lg,
            left: AppSpacing.lg,
            child: IgnorePointer(
              child: Icon(
                Icons.favorite_rounded,
                size: 18,
                color: palette.accentPink.withValues(
                  alpha: palette.isDark ? 0.32 : 0.24,
                ),
              ),
            ),
          ),
          Positioned(
            bottom: AppSpacing.xl + AppSpacing.xl,
            right: AppSpacing.md,
            child: IgnorePointer(
              child: Icon(
                Icons.favorite_rounded,
                size: 96,
                color: palette.accentPink.withValues(
                  alpha: palette.isDark ? 0.08 : 0.06,
                ),
              ),
            ),
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 360;
                final baseHorizontalPadding = compact
                    ? AppSpacing.md
                    : AppSpacing.lg;
                final centeredHorizontalPadding =
                    (constraints.maxWidth - 440) / 2;
                final horizontalPadding =
                    centeredHorizontalPadding > baseHorizontalPadding
                    ? centeredHorizontalPadding
                    : baseHorizontalPadding;
                final avatarSize = compact ? 78.0 : 94.0;
                final sectionGap = compact ? AppSpacing.lg : AppSpacing.xl;
                final verticalPadding = AppSpacing.lg;

                return SingleChildScrollView(
                  padding: EdgeInsets.symmetric(
                    horizontal: horizontalPadding,
                    vertical: verticalPadding,
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight - verticalPadding * 2,
                    ),
                    child: IntrinsicHeight(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _Hero(
                            ownName: ownName,
                            partnerName: partnerName,
                            ownPhotoUrl: ownPhotoUrl,
                            partnerPhotoUrl: partnerPhotoUrl,
                            avatarSize: avatarSize,
                          ),
                          SizedBox(height: sectionGap),
                          Text(
                            loc.onboarding_completeTitle,
                            textAlign: TextAlign.center,
                            style: AppTypography.headline.copyWith(
                              fontWeight: FontWeight.bold,
                              color: palette.contentPrimary,
                              height: 1.15,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          Text(
                            loc.onboarding_completeSubtitle,
                            textAlign: TextAlign.center,
                            style: AppTypography.bodyLarge.copyWith(
                              color: palette.contentSecondary,
                              height: 1.4,
                            ),
                          ),
                          SizedBox(height: sectionGap),
                          _ActionCard(
                            actionKey: const ValueKey(
                              'onboarding-complete-add-photo',
                            ),
                            icon: Icons.add_photo_alternate_rounded,
                            title: loc.onboarding_completeAddPhoto,
                            description:
                                loc.onboarding_completeAddPhotoDescription,
                            emphasis: _ActionEmphasis.primary,
                            onTap: () => _openTab(context, driveTabIndex),
                          ),
                          const SizedBox(height: AppSpacing.md),
                          _ActionCard(
                            actionKey: const ValueKey(
                              'onboarding-complete-change-mood',
                            ),
                            icon: Icons.mood_rounded,
                            title: loc.onboarding_completeChangeMood,
                            description:
                                loc.onboarding_completeChangeMoodDescription,
                            emphasis: _ActionEmphasis.secondary,
                            onTap: () => _openTab(context, moodTabIndex),
                          ),
                          SizedBox(height: sectionGap),
                          const Spacer(),
                          _ActionCard(
                            actionKey: const ValueKey(
                              'onboarding-complete-home',
                            ),
                            icon: Icons.home_rounded,
                            title: loc.onboarding_completeHome,
                            description: loc.onboarding_completeHomeDescription,
                            emphasis: _ActionEmphasis.ghost,
                            onTap: () => _openTab(context, homeTabIndex),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({
    required this.ownName,
    required this.partnerName,
    required this.ownPhotoUrl,
    required this.partnerPhotoUrl,
    required this.avatarSize,
  });

  final String ownName;
  final String partnerName;
  final String? ownPhotoUrl;
  final String? partnerPhotoUrl;
  final double avatarSize;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final stackWidth = avatarSize * 1.42;
    final stackHeight = avatarSize + AppSpacing.md;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: stackWidth,
          height: stackHeight,
          child: Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                child: _HeroAvatar(
                  avatarKey: const ValueKey('onboarding-complete-own-avatar'),
                  imageUrl: ownPhotoUrl,
                  size: avatarSize,
                  accent: palette.primary,
                ),
              ),
              Positioned(
                right: 0,
                top: 0,
                child: _HeroAvatar(
                  avatarKey: const ValueKey(
                    'onboarding-complete-partner-avatar',
                  ),
                  imageUrl: partnerPhotoUrl,
                  size: avatarSize,
                  accent: palette.accentPink,
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: Container(
                  key: const ValueKey('onboarding-complete-heart'),
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  decoration: BoxDecoration(
                    color: palette.primary,
                    shape: BoxShape.circle,
                    border: Border.all(color: palette.surface, width: 2),
                    boxShadow: [
                      VpWidgets.boxShadow(
                        context,
                        color: palette.primary.withValues(alpha: 0.35),
                        blurRadius: 14,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Icon(
                    Icons.favorite_rounded,
                    size: 16,
                    color: palette.onPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                ownName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: AppTypography.label.copyWith(
                  fontWeight: FontWeight.bold,
                  color: palette.contentPrimary,
                  letterSpacing: 0.4,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
              child: Icon(
                Icons.favorite_rounded,
                size: 12,
                color: palette.accentPink,
              ),
            ),
            Flexible(
              child: Text(
                partnerName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.label.copyWith(
                  fontWeight: FontWeight.bold,
                  color: palette.contentPrimary,
                  letterSpacing: 0.4,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _HeroAvatar extends StatelessWidget {
  const _HeroAvatar({
    required this.avatarKey,
    required this.imageUrl,
    required this.size,
    required this.accent,
  });

  final Key avatarKey;
  final String? imageUrl;
  final double size;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.xs),
      decoration: BoxDecoration(
        color: palette.surface,
        shape: BoxShape.circle,
        boxShadow: [
          VpWidgets.boxShadow(
            context,
            color: accent.withValues(alpha: palette.isDark ? 0.4 : 0.24),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: VPAvatar(
        key: avatarKey,
        imageUrl: imageUrl,
        size: size,
        borderColor: accent,
        showGlow: false,
      ),
    );
  }
}

enum _ActionEmphasis { primary, secondary, ghost }

class _ActionCard extends StatelessWidget {
  const _ActionCard({
    required this.actionKey,
    required this.icon,
    required this.title,
    required this.description,
    required this.emphasis,
    required this.onTap,
  });

  final Key actionKey;
  final IconData icon;
  final String title;
  final String description;
  final _ActionEmphasis emphasis;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isPrimary = emphasis == _ActionEmphasis.primary;
    final isGhost = emphasis == _ActionEmphasis.ghost;

    final foreground = isPrimary ? palette.onPrimary : palette.contentPrimary;
    final supporting = isPrimary
        ? palette.onPrimary.withValues(alpha: 0.84)
        : isGhost
        ? palette.contentTertiary
        : palette.contentSecondary;
    final iconForeground = isPrimary
        ? palette.onPrimary
        : isGhost
        ? palette.contentTertiary
        : palette.primaryVariant;
    final iconBackground = isPrimary
        ? palette.onPrimary.withValues(alpha: 0.18)
        : isGhost
        ? palette.overlay
        : palette.primary.withValues(alpha: 0.12);
    final chevronColor = isPrimary
        ? palette.onPrimary
        : isGhost
        ? palette.contentTertiary
        : palette.contentSecondary;
    final radius = BorderRadius.circular(isGhost ? AppRadius.md : AppRadius.lg);

    final BoxDecoration decoration;
    if (isPrimary) {
      decoration = BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [palette.primary, palette.accentPurple],
        ),
        border: Border.all(color: palette.onPrimary.withValues(alpha: 0.14)),
        boxShadow: [
          VpWidgets.boxShadow(
            context,
            color: palette.primary.withValues(
              alpha: palette.isDark ? 0.42 : 0.28,
            ),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      );
    } else {
      decoration = VpWidgets.cardDecoration(
        context,
        color: isGhost
            ? palette.surface.withValues(alpha: palette.isDark ? 0.45 : 0.65)
            : palette.surface,
        borderRadius: isGhost ? AppRadius.md : AppRadius.lg,
        borderColor: isGhost
            ? palette.border
            : palette.primary.withValues(alpha: 0.18),
        boxShadow: isGhost
            ? const []
            : [
                VpWidgets.boxShadow(
                  context,
                  color: palette.shadowSoft,
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
      );
    }

    final padding = isGhost
        ? const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          )
        : const EdgeInsets.all(AppSpacing.md);
    final iconBoxSize = isGhost ? AppDims.circleButton : AppDims.iconBox;

    return Semantics(
      button: true,
      label: title,
      child: DecoratedBox(
        decoration: decoration,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: actionKey,
            onTap: onTap,
            borderRadius: radius,
            child: Padding(
              padding: padding,
              child: Row(
                children: [
                  Container(
                    width: iconBoxSize,
                    height: iconBoxSize,
                    decoration: BoxDecoration(
                      color: iconBackground,
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                    child: Icon(
                      icon,
                      color: iconForeground,
                      size: isGhost ? 20 : 24,
                    ),
                  ),
                  SizedBox(width: isGhost ? AppSpacing.sm : AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style:
                              (isGhost
                                      ? AppTypography.body
                                      : AppTypography.bodyLarge)
                                  .copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: foreground,
                                  ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          description,
                          style:
                              (isGhost
                                      ? AppTypography.label
                                      : AppTypography.body)
                                  .copyWith(color: supporting),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Icon(
                    Icons.arrow_forward_ios_rounded,
                    size: isGhost ? 14 : 16,
                    color: chevronColor,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GlowOrb extends StatelessWidget {
  const _GlowOrb({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(colors: [color, color.withValues(alpha: 0)]),
        ),
        child: SizedBox(width: size, height: size),
      ),
    );
  }
}
