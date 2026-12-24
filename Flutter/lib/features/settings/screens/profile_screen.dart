// =============================================================================
// ProfileScreen - Violet-Punk Style
// =============================================================================

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

class ProfileScreen extends TabScreen {
  const ProfileScreen(
      {super.key, required super.tabIndex, required super.tabNotifier});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen>
    with
        TabScreenMixin<ProfileScreen>,
        StateMessageListener<ProfileState, ProfileScreen> {
  static const _notificationToggleCooldown = Duration(seconds: 5);

  String _appVersion = '';
  bool? _notificationsEnabled;
  bool _isCheckingUpdate = false;
  bool _isSyncingNotification = false;
  bool _isNotificationToggleCoolingDown = false;
  bool _isNotificationRetryAfterActive = false;
  Timer? _notificationToggleCooldownTimer;
  Timer? _notificationRetryAfterTimer;

  bool get _notificationsSwitchDisabled =>
      _notificationsEnabled == null ||
      _isSyncingNotification ||
      _isNotificationToggleCoolingDown ||
      _isNotificationRetryAfterActive;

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
      await context
          .read<UpdateService>()
          .checkVersion(context, showNoUpdateToast: true);
    } finally {
      if (mounted) setState(() => _isCheckingUpdate = false);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_loadAppVersion());
      unawaited(_loadNotificationSettings());
    });
  }

  @override
  void dispose() {
    _notificationToggleCooldownTimer?.cancel();
    _notificationRetryAfterTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadNotificationSettings() async {
    final enabled = await NotificationService.effectivelyEnabled();
    if (mounted) setState(() => _notificationsEnabled = enabled);
  }

  Future<void> _onNotificationsChanged(bool enabled) async {
    final current = _notificationsEnabled;
    if (_notificationsSwitchDisabled ||
        current == null ||
        enabled == current) {
      return;
    }
    final previous = current;
    setState(() {
      _notificationsEnabled = enabled;
      _isSyncingNotification = true;
      _isNotificationToggleCoolingDown = true;
    });
    _notificationToggleCooldownTimer?.cancel();
    _notificationToggleCooldownTimer = Timer(_notificationToggleCooldown, () {
      if (!mounted) return;
      setState(() => _isNotificationToggleCoolingDown = false);
    });

    final authState = context.read<AuthState>();
    try {
      final outcome = await NotificationService().applyNotificationToggle(
        enabled,
        syncPreference: authState.syncNotificationPreference,
      );
      if (!outcome.applied) {
        if (!mounted) return;
        setState(() => _notificationsEnabled = false);
        ErrorHandler.showSnackBar(
          context,
          context.loc.settings_notificationsDisabled,
        );
        return;
      }
      final result = outcome.result;
      if (result is Success<void>) {
        if (!mounted) return;
        ErrorHandler.showSnackBar(
          context,
          enabled
              ? context.loc.settings_notificationsEnabled
              : context.loc.settings_notificationsDisabled,
        );
        return;
      }

      await _rollbackNotifications(previous);
      final retryAfter =
          result is GenericError<void> ? result.retryAfter : null;
      if (mounted) {
        _startNotificationRetryAfter(retryAfter);
      }
      if (result != null && mounted) {
        ErrorHandler.handle(result, context: context);
      }
    } catch (e, st) {
      await _rollbackNotifications(previous);
      if (mounted) {
        ErrorHandler.handle(e, context: context, stackTrace: st);
      }
    } finally {
      if (mounted) {
        setState(() => _isSyncingNotification = false);
      }
    }
  }

  Future<void> _rollbackNotifications(bool previous) async {
    try {
      await StorageService.setNotificationsEnabled(previous);
    } catch (e, st) {
      ErrorHandler.handle(e, stackTrace: st, showUI: false);
    }
    if (mounted) {
      setState(() => _notificationsEnabled = previous);
    }
  }

  void _startNotificationRetryAfter(Duration? retryAfter) {
    _notificationRetryAfterTimer?.cancel();
    if (retryAfter == null || retryAfter <= Duration.zero) {
      setState(() => _isNotificationRetryAfterActive = false);
      return;
    }
    setState(() => _isNotificationRetryAfterActive = true);
    _notificationRetryAfterTimer = Timer(retryAfter, () {
      if (!mounted) return;
      setState(() => _isNotificationRetryAfterActive = false);
    });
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
          File(croppedPath), File(image.path));
    }
  }

  void _showCoupleEmojiPicker(String current) {
    final profileState = context.read<ProfileState>();

    unawaited(showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => EmojiPickerSheet(
        title: context.loc.profile_coupleEmojiTitle,
        initialEmoji: current,
        onEmojiSelected: (emoji) {
          if (emoji != current) {
            unawaited(profileState.updateCoupleEmojis(emoji));
          }

          return true;
        },
      ),
    ));
  }

  void _logout() {
    LogoutUtils.showLogoutDialog(
        context, () => LogoutUtils.performLogout(context));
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
              disabledBackgroundColor:
                  AppButtonStyle.disabledBackground(context.palette.danger),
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

  @override
  Widget build(BuildContext context) {
    return VPScaffold(
      showAppBar: false,
      body: Selector<ProfileState, (User?, bool, DateTime?, String)>(
        selector: (_, s) => (
          s.userProfile,
          s.isUploading,
          s.anniversaryDate,
          s.coupleEmojis,
        ),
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
                  // Header
                  VPHeader(
                    title: context.loc.profileSettingsTitle,
                    onBack: () => MainShell.of(context)?.switchToTab(0),
                  ),

                  // Settings Sections
                  VPSectionHeader(
                      title: context.loc.systemOverrideSectionTitle),
                  VPSettingGroup(children: [
                    VPSettingTile(
                      icon: Icons.settings,
                      title: context.loc.languageSettingTitle,
                      subtitle: context.loc.languageSettingSubtitle,
                      trailing: Icon(Icons.chevron_right,
                          color: context.palette.contentTertiary),
                      color: context.palette.accentPurple,
                      onTap: () =>
                          Navigator.pushNamed(context, AppRoutes.localization),
                    ),
                    const VPDivider(),
                    VPSettingTile(
                      icon: Icons.palette_outlined,
                      title: context.loc.settings_themeTitle,
                      subtitle: context.loc.settings_themeSubtitle,
                      trailing: Switch(
                        value: !context.watch<ThemeProvider>().isDark,
                        onChanged: (isLight) => unawaited(context
                            .read<ThemeProvider>()
                            .setThemeMode(
                                isLight ? ThemeMode.light : ThemeMode.dark)),
                        activeThumbColor: context.palette.onPrimary,
                        activeTrackColor: context.palette.primary,
                        inactiveThumbColor: context.palette.contentTertiary,
                        inactiveTrackColor: context.palette.track,
                      ),
                      color: context.palette.primary,
                    ),
                    const VPDivider(),
                    VPSettingTile(
                      icon: Icons.notifications_active,
                      title: context.loc.settings_notificationsTitle,
                      subtitle: context.loc.settings_notificationsSubtitle,
                      trailing: _notificationsEnabled == null
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: context.palette.accentBlue,
                              ),
                            )
                          : Switch(
                              value: _notificationsEnabled!,
                              onChanged: _notificationsSwitchDisabled
                                  ? null
                                  : (enabled) => unawaited(
                                        _onNotificationsChanged(enabled)),
                              activeThumbColor: context.palette.onPrimary,
                              activeTrackColor: context.palette.primary,
                              inactiveThumbColor:
                                  context.palette.contentTertiary,
                              inactiveTrackColor: context.palette.track,
                            ),
                      color: context.palette.primary,
                    ),
                    const VPDivider(),
                    VPSettingTile(
                      icon: Icons.system_update,
                      title: context.loc.update_checkTitle,
                      subtitle: context.loc.update_checkSubtitle,
                      trailing: _isCheckingUpdate
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: context.palette.accentBlue,
                              ),
                            )
                          : Icon(Icons.chevron_right,
                              color: context.palette.contentTertiary),
                      color: context.palette.accentBlue,
                      onTap: _checkUpdate,
                    ),
                  ]),

                  const SizedBox(height: 24),

                  VPSectionHeader(
                      title: context.loc.profile_coreConnectionSection),
                  VPSettingGroup(children: [
                    if (user?.partnershipCode != null) ...[
                      VPSettingTile(
                        icon: Icons.key,
                        title: context.loc.profile_yourPartnerCodeTitle,
                        subtitle: context.loc
                            .profile_shareToConnect(user!.partnershipCode!),
                        trailing: Icon(Icons.copy,
                            color: context.palette.contentTertiary),
                        color: context.palette.accentPink,
                        onTap: () {
                          unawaited(Clipboard.setData(
                              ClipboardData(text: user.partnershipCode!)));
                          ErrorHandler.showSnackBar(
                              context,
                              context.loc
                                  .profile_copiedCode(user.partnershipCode!),
                              backgroundColor: context.palette.accentPink);
                        },
                      ),
                      const VPDivider(),
                    ],
                    VPSettingTile(
                      icon: Icons.lock,
                      title: context.loc.auth_changePasswordTitle,
                      subtitle: context.loc.profile_changePasswordSubtitle,
                      trailing: Icon(Icons.chevron_right,
                          color: context.palette.contentTertiary),
                      color: context.palette.accentPurple,
                      onTap: () => Navigator.pushNamed(
                          context, AppRoutes.changePassword),
                    ),
                    const VPDivider(),
                    VPSettingTile(
                      icon: Icons.calendar_today,
                      title: context.loc.profile_anniversaryTitle,
                      subtitle: profileData.$3 != null
                          ? "${profileData.$3!.day}/${profileData.$3!.month}/${profileData.$3!.year}"
                          : context.loc.profile_anniversaryEmpty,
                      trailing: Icon(Icons.edit,
                          color: context.palette.contentTertiary),
                      color: context.palette.accentPurple,
                      onTap: () async {
                        final profileState = context.read<ProfileState>();
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: profileData.$3 ?? DateTime.now(),
                          firstDate: DateTime(1900),
                          lastDate: DateTime.now(),
                          builder: (context, child) {
                            return Theme(
                              data: Theme.of(context).copyWith(
                                colorScheme:
                                    Theme.of(context).colorScheme.copyWith(
                                          primary: context.palette.accentPurple,
                                          onPrimary: context.palette.onPrimary,
                                          surface: context.palette.surface,
                                        ),
                              ),
                              child: child!,
                            );
                          },
                        );
                        if (picked != null) {
                          unawaited(profileState.updateAnniversaryDate(picked));
                        }
                      },
                    ),
                    const VPDivider(),
                    VPSettingTile(
                      icon: Icons.emoji_emotions_outlined,
                      title: context.loc.profile_coupleEmojiTitle,
                      subtitle: context.loc.profile_coupleEmojiSubtitle,
                      trailing: Text(profileData.$4,
                          style: AppTypography.emojiMedium.copyWith()),
                      color: context.palette.accentPink,
                      onTap: () => _showCoupleEmojiPicker(profileData.$4),
                    ),
                  ]),

                  const SizedBox(height: 24),

                  VPSectionHeader(title: context.loc.profile_identitySection),
                  VPSettingGroup(children: [
                    VPSettingTile(
                      icon: Icons.badge_outlined,
                      title: context.loc.profile_displayNameTitle,
                      subtitle: user?.username ?? context.loc.common_youTitle,
                      trailing: Icon(Icons.edit,
                          color: context.palette.contentTertiary),
                      color: context.palette.accentGreen,
                      onTap: () {
                        if (user != null) unawaited(_editDisplayName(user));
                      },
                    ),
                    const VPDivider(),
                    VPSettingTile(
                      icon: Icons.photo_camera_outlined,
                      title: context.loc.profile_photoTitle,
                      subtitle: context.loc.profile_photoSubtitle,
                      trailing: isUploading
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: context.palette.accentGreen,
                              ),
                            )
                          : Icon(Icons.edit,
                              color: context.palette.contentTertiary),
                      color: context.palette.accentGreen,
                      onTap: isUploading ? null : _pickProfilePhoto,
                    ),
                  ]),

                  if (authState.hasPartner) ...[
                    const SizedBox(height: 24),
                    InkWell(
                      onTap: () async {
                        final confirmed = await showDialog<bool>(
                          context: context,
                          builder: (context) => VPDialog(
                            title: context.loc.profile_cancelRequestTitle,
                            content:
                                Text(context.loc.profile_cancelRequestContent),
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
                                child: Text(
                                    context.loc.profile_cancelRequestConfirm),
                              ),
                            ],
                          ),
                        );
                        if (confirmed != true || !context.mounted) return;
                        final pid =
                            partnerState.partnershipInfo?.partnershipId ??
                                authState.partnershipId;
                        if (pid == null) return;
                        final res = await partnerState.requestCancellation(pid);
                        if (!context.mounted) return;
                        if (res is Success<void>) {
                          PartnershipRepository.clearPartnershipCache();
                          await context
                              .read<AuthState>()
                              .refreshPartnershipFromRealtime();
                          await partnerState.fetchPartnership();
                          if (!context.mounted) return;
                          ErrorHandler.showSnackBar(
                              context, context.loc.profile_cancelRequestSent);
                          Navigator.pushReplacementNamed(
                              context, AppRoutes.partner);
                        } else {
                          ErrorHandler.handle(res, context: context);
                        }
                      },
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      child: Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: context.palette.surfaceElevated,
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          border: Border.all(
                              color: context.palette.danger
                                  .withValues(alpha: 0.5)),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.heart_broken_outlined,
                                color: context.palette.danger),
                            const SizedBox(width: 12),
                            Flexible(
                              child: Text(
                                context.loc.profile_cancelRequest,
                                textAlign: TextAlign.center,
                                style: AppTypography.label.copyWith(
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 2,
                                  color: context.palette.danger,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],

                  if (kDebugMode) ...[
                    const SizedBox(height: 48),
                    VPSectionHeader(
                        title: context.loc.profile_debugUtilitiesSection),
                    VPSettingGroup(children: [
                      VPSettingTile(
                        icon: Icons.delete_forever,
                        title: context.loc.profile_wipeDataTitle,
                        subtitle: context.loc.profile_wipeDataSubtitle,
                        trailing: Icon(Icons.warning_amber_rounded,
                            color: context.palette.warning),
                        color: context.palette.warning,
                        onTap: _showWipeConfirmation,
                      ),
                    ]),
                  ],

                  const SizedBox(height: 32),

                  // Logout Button
                  InkWell(
                    onTap: _logout,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    child: Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: context.palette.surfaceElevated,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        border: Border.all(
                            color:
                                context.palette.danger.withValues(alpha: 0.5)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.power_settings_new,
                              color: context.palette.danger),
                          const SizedBox(width: 12),
                          Flexible(
                            child: Text(
                              context.loc.profile_disconnectSession,
                              textAlign: TextAlign.center,
                              style: AppTypography.label.copyWith(
                                fontWeight: FontWeight.w900,
                                letterSpacing: 2,
                                color: context.palette.danger,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 32),
                  GestureDetector(
                    onTap: _checkUpdate,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          context.loc.profile_appVersion(_appVersion),
                          style: AppTypography.caption.copyWith(
                            fontWeight: FontWeight.bold,
                            color: context.palette.contentPlaceholder,
                            letterSpacing: 1.5,
                          ),
                        ),
                        if (_isCheckingUpdate) ...[
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 10,
                            height: 10,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.5,
                              color: context.palette.contentPlaceholder,
                            ),
                          ),
                        ],
                      ],
                    ),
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
                color: context.palette.accentPurple.withValues(alpha: 0.3)),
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
