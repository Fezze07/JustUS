// =============================================================================
// ProfileScreen - Violet-Punk Style
// =============================================================================

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

class ProfileScreen extends TabScreen {
  const ProfileScreen({
    super.key,
    required super.tabIndex,
    required super.tabNotifier,
  });

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen>
    with
        TabScreenMixin<ProfileScreen>,
        StateMessageListener<ProfileState, ProfileScreen>,
        NotificationToggleMixin {
  static const _notificationToggleCooldown = Duration(seconds: 5);

  String _appVersion = '';
  bool _isCheckingUpdate = false;

  @override
  ProfileState get messageSource => context.read<ProfileState>();

  @override
  Future<void> loadData({bool force = false}) async {
    await context.read<ProfileState>().loadProfile(force: force);
  }

  Future<void> _checkUpdate() async {
    if (_isCheckingUpdate) return;
    setState(() => _isCheckingUpdate = true);
    try {
      await context.read<UpdateService>().checkVersion(
        context,
        showNoUpdateToast: true,
      );
    } finally {
      if (mounted) setState(() => _isCheckingUpdate = false);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_loadAppVersion());
      unawaited(loadEffectiveNotificationPreference());
    });
  }

  Future<void> _onNotificationsChanged(bool enabled) async {
    final current = notificationsEnabled;
    if (notificationsSwitchDisabled || current == null || enabled == current) {
      return;
    }
    await applyNotificationPreference(
      enabled,
      showFeedback: true,
      cooldown: _notificationToggleCooldown,
    );
  }

  Future<void> _loadAppVersion() async {
    final version = 'v${(await PackageInfo.fromPlatform()).version}';
    if (mounted) setState(() => _appVersion = version);
  }

  Future<void> _pickProfilePhoto() async {
    final XFile? image = await MediaPickerService.showPickerSheet(
      context,
      imagesOnly: true,
    );
    if (image == null || !mounted) return;

    // Crop before uploading, keeping the picked file's full detail available.
    final croppedPath = await PhotoCropScreen.show(context, image.path);
    if (croppedPath == null || !mounted) return;

    try {
      await context.read<ProfileState>().uploadProfilePhoto(croppedPath);
    } finally {
      // The crop only exists for this upload; the picker's copy is its own.
      await CompressionService.deleteGenerated(
        File(croppedPath),
        File(image.path),
      );
    }
  }

  void _logout() {
    LogoutUtils.showLogoutDialog(
      context,
      () => LogoutUtils.performLogout(context),
    );
  }

  Future<String?> _showTextEditDialog({
    required String title,
    required String initialValue,
    required String fieldHint,
    required int maxLines,
    required bool allowEmpty,
    required String emptyMessage,
  }) async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _TextEditDialog(
        title: title,
        initialValue: initialValue,
        fieldHint: fieldHint,
        maxLength: maxLines > 1 ? 280 : 60,
        maxLines: maxLines,
        allowEmpty: allowEmpty,
        emptyMessage: emptyMessage,
      ),
    );

    return result?.trim();
  }

  Future<void> _editDisplayName(User user) async {
    final value = await _showTextEditDialog(
      title: context.loc.profile_displayNameTitle,
      fieldHint: context.loc.profile_displayNameTitle,
      initialValue: user.username,
      maxLines: 1,
      allowEmpty: false,
      emptyMessage: context.loc.profile_displayNameEmpty,
    );
    if (!mounted || value == null || value == user.username) return;

    await context.read<ProfileState>().updateDisplayName(value);
  }

  Future<void> _showWipeConfirmation() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => VPDialog(
        title: context.loc.profile_wipeConfirmTitle,
        content: Text(context.loc.profile_wipeConfirmContent),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.loc.profile_wipeCancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: context.palette.danger,
              disabledBackgroundColor: AppButtonStyle.disabledBackground(
                context.palette.danger,
              ),
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.loc.profile_wipeConfirm),
          ),
        ],
      ),
    );

    if ((confirmed ?? false) && mounted) {
      final rt = context.read<RealtimeSyncService>();
      rt.suppress();

      final success = await context.read<ProfileState>().wipeAppData();
      if (!success) {
        rt.resume();
      } else if (mounted) {
        context.read<GameState>().clear();
        context.read<BucketState>().clear();
        context.read<DriveState>().clear();
        context.read<MoodState>().clear();
        context.read<HomepageState>().clear();
        // ProfileState owns its own reset and confirmation message (wipeAppData).
        unawaited(rt.refreshChannel());
      }
    }
  }

  Future<void> _requestCancellation(
    AuthState authState,
    PartnerState partnerState,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => VPDialog(
        title: context.loc.profile_cancelRequestTitle,
        content: Text(context.loc.profile_cancelRequestContent),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.loc.common_cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: context.palette.danger,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.loc.profile_cancelRequestConfirm),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final pid =
        partnerState.partnershipInfo?.partnershipId ?? authState.partnershipId;
    if (pid == null) return;
    final res = await partnerState.requestCancellation(pid);
    if (!mounted) return;
    if (res is Success<void>) {
      PartnershipRepository.clearPartnershipCache();
      await context.read<AuthState>().refreshPartnershipFromRealtime();
      await partnerState.fetchPartnership();
      if (!mounted) return;
      ErrorHandler.showSnackBar(context, context.loc.profile_cancelRequestSent);
      Navigator.pushReplacementNamed(context, AppRoutes.partner);
    } else {
      ErrorHandler.handle(res, context: context);
    }
  }

  @override
  Widget build(BuildContext context) {
    return VPScaffold(
      showAppBar: false,
      body: Selector<ProfileState, (User?, bool, DateTime?, String)>(
        selector: (_, s) =>
            (s.userProfile, s.isUploading, s.anniversaryDate, s.coupleEmojis),
        builder: (context, profileData, _) {
          final user = profileData.$1;
          final isUploading = profileData.$2;
          final authState = context.watch<AuthState>();
          final partnerState = context.watch<PartnerState>();

          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Column(
                children: [
                  VPHeader(
                    title: context.loc.profileSettingsTitle,
                    onBack: () => MainShell.of(context)?.switchToTab(0),
                  ),
                  ProfilePreferencesSection(
                    notificationsEnabled: notificationsEnabled,
                    notificationsSwitchDisabled: notificationsSwitchDisabled,
                    isCheckingUpdate: _isCheckingUpdate,
                    onNotificationsChanged: _onNotificationsChanged,
                    onCheckUpdate: _checkUpdate,
                  ),
                  const SizedBox(height: 24),
                  ProfileRelationshipSection(
                    user: user,
                    anniversaryDate: profileData.$3,
                    coupleEmojis: profileData.$4,
                  ),
                  const SizedBox(height: 24),
                  ProfileIdentitySection(
                    user: user,
                    isUploading: isUploading,
                    onEditDisplayName: _editDisplayName,
                    onPickPhoto: _pickProfilePhoto,
                  ),
                  if (authState.hasPartner) ...[
                    const SizedBox(height: 24),
                    ProfileDangerAction(
                      icon: Icons.heart_broken_outlined,
                      label: context.loc.profile_cancelRequest,
                      onTap: () => unawaited(
                        _requestCancellation(authState, partnerState),
                      ),
                    ),
                  ],
                  if (kDebugMode) ...[
                    const SizedBox(height: 48),
                    VPSectionHeader(
                      title: context.loc.profile_debugUtilitiesSection,
                    ),
                    VPSettingGroup(
                      children: [
                        VPSettingTile(
                          icon: Icons.delete_forever,
                          title: context.loc.profile_wipeDataTitle,
                          subtitle: context.loc.profile_wipeDataSubtitle,
                          trailing: Icon(
                            Icons.warning_amber_rounded,
                            color: context.palette.warning,
                          ),
                          color: context.palette.warning,
                          onTap: _showWipeConfirmation,
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 32),
                  ProfileDangerAction(
                    icon: Icons.power_settings_new,
                    label: context.loc.profile_disconnectSession,
                    onTap: _logout,
                  ),
                  const SizedBox(height: 32),
                  ProfileVersionFooter(
                    appVersion: _appVersion,
                    isCheckingUpdate: _isCheckingUpdate,
                    onTap: _checkUpdate,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _TextEditDialog extends StatefulWidget {
  const _TextEditDialog({
    required this.title,
    required this.initialValue,
    required this.fieldHint,
    required this.maxLength,
    required this.maxLines,
    required this.allowEmpty,
    required this.emptyMessage,
  });

  final String title;
  final String initialValue;
  final String fieldHint;
  final int maxLength;
  final int maxLines;
  final bool allowEmpty;
  final String emptyMessage;

  @override
  State<_TextEditDialog> createState() => _TextEditDialogState();
}

class _TextEditDialogState extends State<_TextEditDialog> {
  late final TextEditingController _controller;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return VPDialog(
      title: widget.title,
      content: TextField(
        key: const ValueKey('edit-text-field'),
        controller: _controller,
        autofocus: true,
        maxLines: widget.maxLines,
        minLines: widget.maxLines > 1 ? 2 : 1,
        maxLength: widget.maxLength,
        style: AppTypography.bodyLarge.copyWith(
          color: context.palette.contentPrimary,
        ),
        decoration: InputDecoration(
          hintText: widget.fieldHint,
          hintStyle: AppTypography.bodyLarge.copyWith(
            color: context.palette.contentDisabled,
          ),
          errorText: _errorText,
          counterStyle: AppTypography.label.copyWith(
            color: context.palette.contentDisabled,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            borderSide: BorderSide(
              color: context.palette.accentPurple.withValues(alpha: 0.3),
            ),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            borderSide: BorderSide(color: context.palette.accentPurple),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.loc.common_cancel),
        ),
        FilledButton(
          onPressed: () {
            final value = _controller.text.trim();
            if (!widget.allowEmpty && value.isEmpty) {
              setState(() => _errorText = widget.emptyMessage);
              return;
            }
            Navigator.pop(context, value);
          },
          child: Text(context.loc.common_save),
        ),
      ],
    );
  }
}
