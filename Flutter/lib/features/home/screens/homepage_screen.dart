// =============================================================================
// HomepageScreen - Redesigned with Stitch JustUS "Midnight Glass" Design
// =============================================================================

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

// ── Design tokens ─────────────────────────────────────────────────────────────
class HomepageScreen extends TabScreen {
  const HomepageScreen(
      {super.key, required super.tabIndex, required super.tabNotifier});

  @override
  State<HomepageScreen> createState() => _HomepageScreenState();
}

class _HomepageScreenState extends State<HomepageScreen>
    with
        SingleTickerProviderStateMixin,
        TabScreenMixin<HomepageScreen>,
        StateMessageListener<HomepageState, HomepageScreen> {
  final _updateService = UpdateService();
  bool _updateChecked = false;
  late final AnimationController _pulseCtrl = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 2),
  )..repeat(reverse: true);

  late final Animation<double> _pulseAnim =
      Tween<double>(begin: 1.0, end: 1.1).animate(
    CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut),
  );

  @override
  HomepageState get messageSource => context.read<HomepageState>();

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_updateChecked) {
        unawaited(_updateService.checkVersion(context));
        _updateChecked = true;
      }
    });
  }

  @override
  Future<void> loadData({bool force = false}) async {
    await _loadData(force: force);
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData({bool force = false}) async {
    if (force) {
      await CacheService.clearCheckpoints([
        CacheService.kMoods,
        CacheService.kMissYou,
        CacheService.kBucketItems,
      ]);
    }

    if (!mounted) return;

    final homepageState = context.read<HomepageState>();
    final moodState = context.read<MoodState>();
    final profileState = context.read<ProfileState>();
    await Future.wait([
      homepageState.init(),
      moodState.initHome(),
      profileState.loadProfile(),
      context.read<BucketState>().init(),
    ]);
  }

  // ── Build ──────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return VPScaffold(
      showAppBar: false,
      body: Stack(
        children: [
          // Atmospheric blobs (from Stitch HTML fixed bg elements)
          Positioned(
            top: -80,
            right: -80,
            child: _AtmosphericBlob(
              color: context.palette.homePrimaryContainer.withValues(alpha: 0.05),
              size: MediaQuery.of(context).size.width * 0.7,
            ),
          ),
          Positioned(
            bottom: 60,
            left: -120,
            child: _AtmosphericBlob(
              color: context.palette.homeBlob.withValues(alpha: 0.05),
              size: MediaQuery.of(context).size.width * 0.85,
            ),
          ),
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                _buildAppBar(),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: () => _loadData(force: true),
                    color: context.palette.homePrimaryContainer,
                    backgroundColor: context.palette.homeSurfaceContainer,
                    child: SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 120),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildProfileSection(),
                          const SizedBox(height: 24),
                          _buildMoodCard(context),
                          const SizedBox(height: 24),
                          _buildPendingBucketList(),
                          const SizedBox(height: 24),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── App Bar ────────────────────────────────────────────────────────────────
  Widget _buildAppBar() {
    return ClipRect(
      child: Container(
        height: 64,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: context.palette.homeSurface.withValues(alpha: 0.8),
          border: Border(
            bottom: BorderSide(
              color: context.palette.border,
            ),
          ),
        ),
        child: Row(
          children: [
            // Menu button
            _NavIconButton(
              icon: Icons.menu_rounded,
              color: context.palette.homePrimary,
              onTap: () {
                MainShell.of(context)?.switchToTab(6);
              },
            ),
            const Spacer(),
            // Title
            Text(
              context.loc.appTitle,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: context.palette.homePrimary,
                letterSpacing: -0.5,
              ),
            ),
            const Spacer(),
            // Animated heart button
            ScaleTransition(
              scale: _pulseAnim,
              child: _NavIconButton(
                icon: Icons.favorite_rounded,
                color: context.palette.homeSecondary,
                onTap: () {
                  MainShell.of(context)?.switchToTab(5);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Profile Section ────────────────────────────────────────────────────────
  Widget _buildProfileSection() {
    return Selector<ProfileState, (String?, String?, DateTime?, String)>(
      selector: (_, p) => (
        p.versionedProfilePicUrl,
        p.partnerProfile?.profilePicUrl,
        p.anniversaryDate,
        p.coupleEmojis,
      ),
      builder: (context, profileData, _) {
        final partnerDisplayName = context
            .select<AuthState, String?>((auth) => auth.partnerDisplayName);
        return Container(
          padding: const EdgeInsets.symmetric(vertical: 32),
          child: Column(
            children: [
              Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    width: 240,
                    height: 80,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                      gradient: RadialGradient(
                        colors: [
                          context.palette.homePrimaryContainer
                              .withValues(alpha: 0.15),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 280,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 48),
                          child: Container(
                            height: 2,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  Colors.transparent,
                                  context.palette.homePrimaryContainer,
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            VPUserAvatar(
                              name: context.loc.common_you,
                              imageUrl: profileData.$1,
                              size: 72,
                            ),
                            _GlassLinkNode(emoji: profileData.$4),
                            VPUserAvatar(
                              name: partnerDisplayName ??
                                  context.loc.common_partnerUpper,
                              imageUrl: profileData.$2,
                              size: 72,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (profileData.$3 != null) ...[
                const SizedBox(height: 20),
                _buildDaysTogether(profileData.$3!),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildDaysTogether(DateTime anniversary) {
    final difference = AppDateUtils.daysSince(anniversary);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        color: context.palette.contentPrimary.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(
          color: context.palette.homePrimaryContainer.withValues(alpha: 0.3),
        ),
        boxShadow: [
          BoxShadow(
            color: context.palette.homePrimaryContainer.withValues(alpha: 0.1),
            blurRadius: 12,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$difference',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: context.palette.homePrimary,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            context.loc.home_daysTogether.toUpperCase(),
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: context.palette.homeOnSurfaceVariant,
              letterSpacing: 1.2,
            ),
          ),
        ],
      ),
    );
  }

  // ── Mood Card ──────────────────────────────────────────────────────────────
  Widget _buildMoodCard(BuildContext context) {
    return _GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
            child: Row(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.loc.home_currentMoodTitle.toUpperCase(),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: context.palette.homeOnSurfaceVariant,
                        letterSpacing: 1.5,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Container(
                      width: 32,
                      height: 2,
                      decoration: BoxDecoration(
                        color: context.palette.homePrimaryContainer,
                        borderRadius: BorderRadius.circular(AppRadius.xs),
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                _GlassIconButton(
                  icon: Icons.explore_rounded,
                  color: context.palette.homePrimaryContainer,
                  onTap: () {
                    MainShell.of(context)?.switchToTab(2);
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Selector<MoodState, (String, String)>(
            selector: (_, m) => (
              m.userMood.isNotEmpty ? m.userMood : '😐',
              m.partnerMood.isNotEmpty ? m.partnerMood : '😐',
            ),
            builder: (context, moods, _) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _EmojiDisplay(
                      emoji: moods.$1,
                      glowColor: context.palette.homePrimaryContainer,
                    ),
                    Container(
                      height: 48,
                      width: 1,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.transparent,
                            context.palette.glass,
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                    _EmojiDisplay(
                      emoji: moods.$2,
                      glowColor: context.palette.homeSecondary,
                    ),
                  ],
                ),
              );
            },
          ),
          Selector<HomepageState, (int, bool)>(
            selector: (_, h) => (h.totalMissYou, h.isLoading),
            builder: (context, missYouData, _) {
              final totalMissYou = missYouData.$1;
              final isSending = missYouData.$2;
              final hpState = context.read<HomepageState>();
              return Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: Center(
                  child: GestureDetector(
                    onTap: isSending
                        ? null
                        : () => unawaited(hpState.sendMissYou()),
                    child: _MissYouButton(
                      count: totalMissYou,
                      pulseAnim: _pulseAnim,
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  // ── Bucket List ────────────────────────────────────────────────────────────
  Widget _buildPendingBucketList() {
    return Selector<BucketState, (List<BucketItem>, bool)>(
      selector: (_, s) => (s.items, s.isLoading),
      builder: (context, bucketData, _) {
        final all = bucketData.$1.where((item) => !item.done).toList();
        final pendingItems = all.take(4).toList();
        final totalPending = all.length;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    context.loc.home_bucketListTitle,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: context.palette.homeOnSurface,
                      letterSpacing: -0.3,
                    ),
                  ),
                  GestureDetector(
                    onTap: () {
                      MainShell.of(context)?.switchToTab(3);
                    },
                    child: Text(
                      context.loc.home_bucketListSubtitleDynamic(totalPending),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: context.palette.homePrimary,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (bucketData.$2 && pendingItems.isEmpty)
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: context.palette.homePrimaryContainer,
                    ),
                  ),
                ),
              )
            else if (pendingItems.isEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 4, top: 8),
                child: Text(
                  context.loc.bucket_emptyCategory,
                  style: TextStyle(
                    fontSize: 14,
                    color: context.palette.homeOutlineVariant,
                  ),
                ),
              )
            else
              ...pendingItems.map(
                (item) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _buildBucketTile(item),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildBucketTile(BucketItem item) {
    return GestureDetector(
      onTap: () {
        MainShell.of(context)?.switchToTab(3);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: context.palette.isDark
              ? context.palette.homeGlass
              : context.palette.surfaceGroup,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(
            color: BucketCategory.colorFor(context, item.category)
                .withValues(alpha: 0.3),
          ),
          boxShadow: [
            BoxShadow(
              color: BucketCategory.colorFor(context, item.category)
                  .withValues(alpha: 0.1),
              blurRadius: 10,
            ),
          ],
        ),
        child: Row(
          children: [
            // Category chip
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: BucketCategory.colorFor(context, item.category)
                    .withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(AppRadius.pill),
                border: Border.all(
                  color: BucketCategory.colorFor(context, item.category)
                      .withValues(alpha: 0.35),
                ),
              ),
              child: Text(
                BucketCategory.localizedLabel(item.category, context.loc)
                    .toUpperCase(),
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: BucketCategory.colorFor(context, item.category),
                  letterSpacing: 0.8,
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                item.text,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: context.palette.contentPrimary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              Icons.chevron_right_rounded,
              color: context.palette.homeOutline,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// ── Private reusable sub-widgets ─────────────────────────────────────────────
// =============================================================================

/// Glassmorphic card container — matches `.glass-card` in Stitch HTML.
class _GlassCard extends StatelessWidget {
  final Widget child;

  const _GlassCard({required this.child});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.palette.isDark
            ? context.palette.homeGlass
            : context.palette.surfaceGroup,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(
          color: context.palette.isDark
              ? context.palette.border
              : context.palette.homeOutlineVariant.withValues(alpha: 0.5),
        ),
        gradient: context.palette.isDark
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  context.palette.contentPrimary.withValues(alpha: 0.04),
                  Colors.transparent,
                ],
              )
            : null,
      ),
      child: child,
    );
  }
}

/// Circular icon button used in the app bar.
class _NavIconButton extends StatelessWidget {
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _NavIconButton({
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Icon(icon, color: color, size: 26),
    );
  }
}

/// The glassmorphic link node between the two avatars, showing the shared
/// couple emoji.
class _GlassLinkNode extends StatelessWidget {
  final String emoji;

  const _GlassLinkNode({required this.emoji});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: context.palette.contentPrimary.withValues(alpha: 0.06),
        border: Border.all(
          color: context.palette.homePrimaryContainer.withValues(alpha: 0.2),
        ),
        boxShadow: [
          BoxShadow(
            color: context.palette.homePrimaryContainer.withValues(alpha: 0.3),
            blurRadius: 14,
          ),
        ],
      ),
      child: Text(emoji, style: const TextStyle(fontSize: 20)),
    );
  }
}

/// Large emoji with a radial glow — matches the mood emoji display in Stitch.
class _EmojiDisplay extends StatelessWidget {
  final String emoji;
  final Color glowColor;

  const _EmojiDisplay({required this.emoji, required this.glowColor});

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Container(
          width: 80,
          height: 80,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [
                glowColor.withValues(alpha: 0.2),
                Colors.transparent,
              ],
            ),
          ),
        ),
        Text(emoji, style: const TextStyle(fontSize: 52)),
      ],
    );
  }
}

/// The "Miss You" pill button with gradient + animated heart.
class _MissYouButton extends StatelessWidget {
  final int count;
  final Animation<double> pulseAnim;

  const _MissYouButton({required this.count, required this.pulseAnim});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.pill),
        color: context.palette.border,
        border: Border.all(color: context.palette.overlay),
        gradient: LinearGradient(
          colors: [
            context.palette.homePrimaryContainer.withValues(alpha: 0.2),
            context.palette.homeSecondary.withValues(alpha: 0.2),
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: context.palette.homePrimaryContainer.withValues(alpha: 0.15),
            blurRadius: 20,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ScaleTransition(
            scale: pulseAnim,
            child: Icon(
              Icons.favorite_rounded,
              color: context.palette.homeSecondary,
              size: 18,
            ),
          ),
          const SizedBox(width: 10),
          Text(
            context.loc.home_nudgeTitle.toUpperCase(),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: context.palette.homeOnSurface,
              letterSpacing: 1.5,
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: context.palette.overlay,
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
            child: Text(
              '$count',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: context.palette.homeOnSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Glassmorphic icon button (explore icon in mood card header).
class _GlassIconButton extends StatelessWidget {
  final IconData icon;
  final Color color;
  final VoidCallback? onTap;

  const _GlassIconButton({
    required this.icon,
    required this.color,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          color: context.palette.contentPrimary.withValues(alpha: 0.08),
          border: Border.all(
              color: context.palette.contentPrimary.withValues(alpha: 0.07)),
        ),
        child: Icon(icon, color: color, size: 22),
      ),
    );
  }
}

/// Atmospheric blurred blob for the background ambience.
class _AtmosphericBlob extends StatelessWidget {
  final Color color;
  final double size;

  const _AtmosphericBlob({required this.color, required this.size});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size * 0.75,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color,
      ),
    );
  }
}
