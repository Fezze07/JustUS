import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

class CoupleOnboardingScreen extends StatefulWidget {
  const CoupleOnboardingScreen({super.key, this.partnership});

  final PartnershipResponse? partnership;

  static const String successRoute = OnboardingCompleteScreen.routeName;

  static ({DateTime? own, DateTime? partner}) resolveTimestamps({
    required PartnershipResponse partnership,
    required int? userId,
  }) {
    if (userId != null && partnership.userIdA == userId) {
      return (
        own: partnership.coupleOnboardingUser1CompletedAt,
        partner: partnership.coupleOnboardingUser2CompletedAt,
      );
    }
    if (userId != null && partnership.userIdB == userId) {
      return (
        own: partnership.coupleOnboardingUser2CompletedAt,
        partner: partnership.coupleOnboardingUser1CompletedAt,
      );
    }
    return (own: null, partner: null);
  }

  @override
  State<CoupleOnboardingScreen> createState() => _CoupleOnboardingScreenState();
}

class _CoupleOnboardingScreenState extends State<CoupleOnboardingScreen> {
  late final PartnerState _partnerState;
  late PartnershipResponse _partnership;
  late String _coupleEmojis;
  DateTime? _anniversaryDate;
  String? _anniversaryError;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _partnerState = context.read<PartnerState>();
    _partnership =
        widget.partnership ??
        _partnerState.partnershipInfo ??
        PartnershipResponse(success: true);
    _coupleEmojis = _normalizedEmojis(_partnership.coupleEmojis);
    _anniversaryDate = _partnership.anniversaryDate;
    _partnerState.addListener(_handlePartnerStateChanged);
  }

  @override
  void dispose() {
    _partnerState.removeListener(_handlePartnerStateChanged);
    super.dispose();
  }

  String _normalizedEmojis(String emojis) {
    final trimmed = emojis.trim();
    return trimmed.isEmpty ? '❤️' : trimmed;
  }

  void _handlePartnerStateChanged() {
    if (!mounted) return;
    final info = _partnerState.partnershipInfo;
    if (info == null || identical(info, _partnership)) return;
    setState(() {
      _partnership = info;
      _coupleEmojis = _normalizedEmojis(info.coupleEmojis);
      _anniversaryDate = info.anniversaryDate;
      _anniversaryError = null;
    });
  }

  void _showCoupleEmojiPicker() {
    if (_isSubmitting) return;
    FocusScope.of(context).unfocus();

    unawaited(
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (context) => EmojiPickerSheet(
          title: context.loc.profile_coupleEmojiTitle,
          initialEmoji: _coupleEmojis,
          onEmojiSelected: (emoji) {
            if (emoji != _coupleEmojis) {
              setState(() => _coupleEmojis = emoji);
            }
            return true;
          },
        ),
      ),
    );
  }

  Future<void> _pickAnniversaryDate() async {
    if (_isSubmitting) return;
    FocusScope.of(context).unfocus();

    final picked = await showDatePicker(
      context: context,
      initialDate: _anniversaryDate ?? DateTime.now(),
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: Theme.of(context).colorScheme.copyWith(
              primary: context.palette.accentPurple,
              onPrimary: context.palette.onPrimary,
              surface: context.palette.surface,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked == null || !mounted) return;
    setState(() {
      _anniversaryDate = picked;
      _anniversaryError = null;
    });
  }

  Future<void> _onConfirm() async {
    if (_isSubmitting) return;
    final anniversary = _anniversaryDate;
    if (anniversary == null) {
      setState(
        () => _anniversaryError =
            context.loc.onboarding_coupleAnniversaryRequired,
      );
      return;
    }
    FocusScope.of(context).unfocus();

    final partnershipId = _partnership.partnershipId;
    if (partnershipId == null) {
      ErrorHandler.handle(
        const GenericError<void>(
          details: AppError(
            code: ErrorCodes.apiValidation007,
            message: 'No active partnership',
          ),
        ),
        context: context,
      );
      return;
    }

    final partnerState = context.read<PartnerState>();
    setState(() {
      _isSubmitting = true;
      _anniversaryError = null;
    });

    try {
      final result = await partnerState.completeCoupleOnboarding(
        partnershipId: partnershipId,
        coupleEmojis: _coupleEmojis,
        anniversaryDate: anniversary,
      );
      if (!mounted) return;
      if (result is Success<void>) {
        Navigator.of(
          context,
        ).pushReplacementNamed(CoupleOnboardingScreen.successRoute);
        return;
      }
      ErrorHandler.handle(result, context: context);
    } catch (e, st) {
      if (mounted) {
        ErrorHandler.handle(e, context: context, stackTrace: st);
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  String? _nonEmpty(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  String _partnerName(
    BuildContext context,
    PartnershipResponse partnership,
    AuthState authState,
  ) {
    return _nonEmpty(partnership.partner?.displayName) ??
        _nonEmpty(authState.partnerDisplayName) ??
        context.loc.common_partner;
  }

  Widget _buildPerson({
    required Key avatarKey,
    required Key nameKey,
    required String name,
    required String? imageUrl,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        VPAvatar(key: avatarKey, imageUrl: imageUrl, size: 88),
        const SizedBox(height: AppSpacing.sm),
        Text(
          name,
          key: nameKey,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.bodyLarge.copyWith(
            fontWeight: FontWeight.bold,
            color: context.palette.contentPrimary,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = context.palette;
    final authState = context.watch<AuthState>();
    final profileState = context.watch<ProfileState>();
    final timestamps = CoupleOnboardingScreen.resolveTimestamps(
      partnership: _partnership,
      userId: authState.userId,
    );
    final partnerCompleted = timestamps.partner != null;
    final ownName =
        _nonEmpty(profileState.userProfile?.displayName) ??
        _nonEmpty(authState.username) ??
        loc.common_youTitle;
    final partnerName = _partnerName(context, _partnership, authState);

    return VPScaffold(
      showAppBar: false,
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.md,
          ),
          child: SizedBox(
            width: double.infinity,
            child: VPButton(
              key: const ValueKey('couple-onboarding-confirm'),
              label: loc.onboarding_coupleConfirm,
              isLoading: _isSubmitting,
              onPressed: _isSubmitting ? null : _onConfirm,
            ),
          ),
        ),
      ),
      body: SafeArea(
        bottom: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: AppSpacing.sm),
              Text(
                loc.onboarding_coupleTitle,
                textAlign: TextAlign.center,
                style: AppTypography.headline.copyWith(
                  fontWeight: FontWeight.bold,
                  color: palette.contentPrimary,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                loc.onboarding_coupleSubtitle,
                textAlign: TextAlign.center,
                style: AppTypography.body.copyWith(
                  color: palette.contentTertiary,
                ),
              ),
              const SizedBox(height: AppSpacing.xl),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _buildPerson(
                      avatarKey: const ValueKey('couple-onboarding-own-avatar'),
                      nameKey: const ValueKey('couple-onboarding-own-name'),
                      name: ownName,
                      imageUrl: profileState.versionedProfilePicUrl,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                      vertical: AppSpacing.xl,
                    ),
                    child: Icon(
                      Icons.favorite,
                      color: palette.accentPink,
                      size: 24,
                    ),
                  ),
                  Expanded(
                    child: _buildPerson(
                      avatarKey: const ValueKey(
                        'couple-onboarding-partner-avatar',
                      ),
                      nameKey: const ValueKey('couple-onboarding-partner-name'),
                      name: partnerName,
                      imageUrl: _partnership.partner?.profilePicUrl,
                    ),
                  ),
                ],
              ),
              if (partnerCompleted) ...[
                const SizedBox(height: AppSpacing.md),
                VPCard(
                  key: const ValueKey('couple-onboarding-partner-completed'),
                  showShadow: false,
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.info_outline,
                        color: palette.accentBlue,
                        size: 22,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          loc.onboarding_couplePartnerCompleted(partnerName),
                          style: AppTypography.body.copyWith(
                            color: palette.contentPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              VPSectionHeader(
                title: loc.onboarding_coupleSharedSection,
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xs,
                  vertical: AppSpacing.sm,
                ),
              ),
              VPSettingGroup(
                children: [
                  VPSettingTile(
                    key: const ValueKey('couple-onboarding-emoji'),
                    icon: Icons.emoji_emotions_outlined,
                    title: loc.profile_coupleEmojiTitle,
                    subtitle: loc.profile_coupleEmojiSubtitle,
                    trailing: Text(
                      _coupleEmojis,
                      key: const ValueKey('couple-onboarding-emoji-value'),
                      style: AppTypography.emojiMedium.copyWith(),
                    ),
                    color: palette.accentPink,
                    onTap: _isSubmitting ? null : _showCoupleEmojiPicker,
                  ),
                  const VPDivider(),
                  VPSettingTile(
                    key: const ValueKey('couple-onboarding-anniversary'),
                    icon: Icons.calendar_today,
                    title: loc.profile_anniversaryTitle,
                    subtitle: _anniversaryDate != null
                        ? '${_anniversaryDate!.day}/${_anniversaryDate!.month}/${_anniversaryDate!.year}'
                        : loc.profile_anniversaryEmpty,
                    trailing: Icon(Icons.edit, color: palette.contentTertiary),
                    color: palette.accentPurple,
                    onTap: _isSubmitting
                        ? null
                        : () => unawaited(_pickAnniversaryDate()),
                  ),
                ],
              ),
              if (_anniversaryError != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xs,
                  ),
                  child: Text(
                    _anniversaryError!,
                    key: const ValueKey('couple-onboarding-anniversary-error'),
                    style: AppTypography.caption.copyWith(
                      color: palette.danger,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.xl),
            ],
          ),
        ),
      ),
    );
  }
}
