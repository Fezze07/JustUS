import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';

class PersonalOnboardingScreen extends StatefulWidget {
  const PersonalOnboardingScreen({super.key});

  static const String coupleOnboardingRoute = AppRoutes.onboardingCouple;

  @override
  State<PersonalOnboardingScreen> createState() =>
      _PersonalOnboardingScreenState();
}

class _PersonalOnboardingScreenState
    extends State<PersonalOnboardingScreen> {
  late final TextEditingController _nameController;
  late String _languageCode;
  late ThemeMode _themeMode;

  String? _nameError;
  String? _selectedPhotoPath;
  String? _selectedPhotoOriginalPath;
  bool _isSubmitting = false;
  bool _notificationsEnabled = false;
  bool _notificationsLoaded = false;
  bool _notificationsApplying = false;
  bool _notificationPreferenceApplied = false;

  @override
  void initState() {
    super.initState();
    final profileState = context.read<ProfileState>();
    final authState = context.read<AuthState>();
    _nameController = TextEditingController(
      text: profileState.userProfile?.displayName ?? authState.username ?? '',
    );
    _languageCode = context.read<LanguageProvider>().locale.languageCode;
    _themeMode = context.read<ThemeProvider>().mode;
    unawaited(_loadNotificationPreference(profileState));
  }

  @override
  void dispose() {
    _nameController.dispose();
    final photoPath = _selectedPhotoPath;
    if (photoPath != null) {
      unawaited(
        CompressionService.deleteGenerated(
          File(photoPath),
          File(_selectedPhotoOriginalPath ?? photoPath),
        ),
      );
    }
    super.dispose();
  }

  Future<void> _loadNotificationPreference(ProfileState profileState) async {
    final loadStoredPreference = StorageService.getNotificationsEnabled();
    final needsProfile = profileState.userProfile == null;
    final enabled = await loadStoredPreference;
    if (!mounted) return;
    setState(() {
      _notificationsEnabled = enabled;
      _notificationsLoaded = true;
    });

    if (needsProfile) {
      await profileState.loadProfile();
      if (!mounted) return;
      if (_nameController.text.trim().isEmpty) {
        final loadedName = profileState.userProfile?.displayName;
        if (loadedName != null && loadedName.isNotEmpty) {
          _nameController.text = loadedName;
        }
      }
    }
  }

  Future<void> _onLanguageSelected(String code) async {
    if (_isSubmitting) return;
    setState(() => _languageCode = code);
    try {
      await context.read<LanguageProvider>().setLanguageCode(code);
    } catch (e, st) {
      if (mounted) {
        ErrorHandler.handle(e, context: context, stackTrace: st);
      }
    }
  }

  Future<void> _onThemeSelected(ThemeMode mode) async {
    if (_isSubmitting) return;
    setState(() => _themeMode = mode);
    try {
      await context.read<ThemeProvider>().setThemeMode(mode);
    } catch (e, st) {
      if (mounted) {
        ErrorHandler.handle(e, context: context, stackTrace: st);
      }
    }
  }

  Future<void> _pickProfilePhoto() async {
    if (_isSubmitting || _notificationsApplying) return;
    final image = await MediaPickerService.showPickerSheet(
      context,
      imagesOnly: true,
    );
    if (image == null || !mounted) return;

    final croppedPath = await PhotoCropScreen.show(context, image.path);
    if (croppedPath == null || !mounted) return;

    final previousPath = _selectedPhotoPath;
    final previousOriginalPath = _selectedPhotoOriginalPath;
    setState(() {
      _selectedPhotoPath = croppedPath;
      _selectedPhotoOriginalPath = image.path;
    });

    if (previousPath != null) {
      await CompressionService.deleteGenerated(
        File(previousPath),
        File(previousOriginalPath ?? previousPath),
      );
    }
  }

  Future<void> _onNotificationsChanged(bool enabled) async {
    if (_notificationsApplying ||
        _isSubmitting ||
        !_notificationsLoaded ||
        enabled == _notificationsEnabled) {
      return;
    }
    await _applyNotificationPreference(enabled, showFeedback: true);
  }

  Future<bool> _applyNotificationPreference(
    bool enabled, {
    required bool showFeedback,
  }) async {
    final previous = _notificationsEnabled;
    final authState = context.read<AuthState>();
    setState(() {
      _notificationsEnabled = enabled;
      _notificationsApplying = true;
    });

    try {
      final outcome = await NotificationService().applyNotificationToggle(
        enabled,
        syncPreference: authState.syncNotificationPreference,
      );
      if (!mounted) return false;
      if (!outcome.applied) {
        setState(() => _notificationsEnabled = false);
        if (showFeedback) {
          ErrorHandler.showSnackBar(
            context,
            context.loc.settings_notificationsDisabled,
          );
        }
        return true;
      }

      final result = outcome.result;
      if (result == null || result is Success<void>) {
        _notificationPreferenceApplied = true;
        if (showFeedback) {
          ErrorHandler.showSnackBar(
            context,
            enabled
                ? context.loc.settings_notificationsEnabled
                : context.loc.settings_notificationsDisabled,
          );
        }
        return true;
      }

      await _rollbackNotificationPreference(previous);
      if (mounted) {
        ErrorHandler.handle(result, context: context);
      }
      return false;
    } catch (e, st) {
      await _rollbackNotificationPreference(previous);
      if (mounted) {
        ErrorHandler.handle(e, context: context, stackTrace: st);
      }
      return false;
    } finally {
      if (mounted) {
        setState(() => _notificationsApplying = false);
      }
    }
  }

  Future<void> _rollbackNotificationPreference(bool previous) async {
    try {
      await StorageService.setNotificationsEnabled(previous);
    } catch (e, st) {
      ErrorHandler.handle(e, stackTrace: st, showUI: false);
    }
    if (mounted) {
      setState(() => _notificationsEnabled = previous);
    }
  }

  Future<void> _onContinue() async {
    if (_isSubmitting) return;
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _nameError = context.loc.profile_displayNameEmpty);
      return;
    }
    FocusScope.of(context).unfocus();

    final languageProvider = context.read<LanguageProvider>();
    final themeProvider = context.read<ThemeProvider>();
    final profileState = context.read<ProfileState>();
    setState(() {
      _isSubmitting = true;
      _nameError = null;
    });

    try {
      try {
        await languageProvider.setLanguageCode(_languageCode);
        await themeProvider.setThemeMode(_themeMode);
        final prefs = await SharedPreferences.getInstance();
        if (prefs.getString(LanguageHelper.storageKey) != _languageCode) {
          await prefs.setString(LanguageHelper.storageKey, _languageCode);
        }
        if (prefs.getString(ThemeProvider.storageKey) != _themeMode.name) {
          await prefs.setString(ThemeProvider.storageKey, _themeMode.name);
        }
      } catch (e, st) {
        if (mounted) {
          ErrorHandler.handle(e, context: context, stackTrace: st);
        }
        return;
      }

      if (!mounted) return;
      if (_notificationsEnabled && !_notificationPreferenceApplied) {
        final applied = await _applyNotificationPreference(
          true,
          showFeedback: false,
        );
        if (!applied || !mounted) return;
      }

      final photoPath = _selectedPhotoPath;
      final photoOriginalPath = _selectedPhotoOriginalPath;
      if (photoPath != null) {
        final uploaded = await profileState.uploadProfilePhoto(photoPath);
        if (!uploaded || !mounted) return;
        await CompressionService.deleteGenerated(
          File(photoPath),
          File(photoOriginalPath ?? photoPath),
        );
        if (mounted) {
          setState(() {
            _selectedPhotoPath = null;
            _selectedPhotoOriginalPath = null;
          });
        }
      }

      final completed = await profileState.completeProfileOnboarding(name);
      if (!completed || !mounted) return;
      profileState.clearMessage();
      if (!mounted) return;
      Navigator.of(context).pushReplacementNamed(
        PersonalOnboardingScreen.coupleOnboardingRoute,
      );
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  Widget _buildAvatar(BuildContext context, ProfileState profileState) {
    final selectedPath = _selectedPhotoPath;
    if (selectedPath != null) {
      return Container(
        width: 96,
        height: 96,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: context.palette.accentPink, width: 2),
        ),
        child: ClipOval(
          child: Image.file(
            File(selectedPath),
            width: 96,
            height: 96,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (context, error, stackTrace) => SizedBox(
              width: 96,
              height: 96,
              child: Icon(
                Icons.person,
                size: 48,
                color: context.palette.contentTertiary,
              ),
            ),
          ),
        ),
      );
    }

    return VPAvatar(
      imageUrl: profileState.versionedProfilePicUrl,
      size: 96,
      isUploading: profileState.isUploading,
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = context.palette;
    final profileState = context.watch<ProfileState>();
    final languages = context.watch<LanguageProvider>().supportedLanguages;
    final switchEnabled =
        _notificationsLoaded && !_notificationsApplying && !_isSubmitting;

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
              key: const ValueKey('personal-onboarding-continue'),
              label: loc.onboarding_continue,
              isLoading: _isSubmitting,
              onPressed: _isSubmitting ? null : _onContinue,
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
                loc.onboarding_personalWelcomeTitle,
                textAlign: TextAlign.center,
                style: AppTypography.headline.copyWith(
                  fontWeight: FontWeight.bold,
                  color: palette.contentPrimary,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                loc.onboarding_personalWelcomeSubtitle,
                textAlign: TextAlign.center,
                style: AppTypography.body.copyWith(
                  color: palette.contentTertiary,
                ),
              ),
              const SizedBox(height: AppSpacing.xl),
              Center(
                child: _buildAvatar(context, profileState),
              ),
              const SizedBox(height: AppSpacing.sm),
              Center(
                child: TextButton.icon(
                  key: const ValueKey('personal-onboarding-photo'),
                  onPressed:
                      _isSubmitting ? null : () => unawaited(_pickProfilePhoto()),
                  icon: Icon(
                    Icons.photo_camera_outlined,
                    color: palette.accentPink,
                  ),
                  label: Text(
                    loc.onboarding_personalPhotoCta,
                    style: AppTypography.body.copyWith(
                      color: palette.accentPink,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              VPSectionHeader(
                title: loc.profile_identitySection,
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xs,
                  vertical: AppSpacing.sm,
                ),
              ),
              VPCard(
                showShadow: false,
                child: IgnorePointer(
                  ignoring: _isSubmitting,
                  child: VPTextField(
                    controller: _nameController,
                    label: loc.profile_displayNameTitle,
                    hint: loc.onboarding_personalNameHint,
                    icon: Icons.badge_outlined,
                    errorText: _nameError,
                    onChanged: (_) {
                      if (_nameError != null) {
                        setState(() => _nameError = null);
                      }
                    },
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              VPSectionHeader(
                title: loc.languageSectionTitle,
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xs,
                  vertical: AppSpacing.sm,
                ),
              ),
              VPSettingGroup(
                children: [
                  for (var i = 0; i < languages.length; i++) ...[
                    VPSettingTile(
                      key: ValueKey(
                        'onboarding-language-${languages[i].code}',
                      ),
                      icon: Icons.language,
                      title:
                          '${languages[i].flagEmoji} ${languages[i].nativeName}',
                      subtitle: languages[i].englishName,
                      trailing: Icon(
                        _languageCode == languages[i].code
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        color: _languageCode == languages[i].code
                            ? palette.accentGreen
                            : palette.contentDisabled,
                      ),
                      color: _languageCode == languages[i].code
                          ? palette.accentGreen
                          : palette.accentBlue,
                      onTap: _isSubmitting
                          ? null
                          : () => unawaited(
                                _onLanguageSelected(languages[i].code),
                              ),
                    ),
                    if (i < languages.length - 1) const VPDivider(),
                  ],
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              VPSectionHeader(
                title: loc.onboarding_personalPreferencesSection,
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xs,
                  vertical: AppSpacing.sm,
                ),
              ),
              VPSettingGroup(
                children: [
                  VPSettingTile(
                    key: const ValueKey('onboarding-theme-light'),
                    icon: Icons.light_mode_outlined,
                    title: loc.onboarding_themeLight,
                    subtitle: loc.settings_themeSubtitle,
                    trailing: Icon(
                      _themeMode == ThemeMode.light
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      color: _themeMode == ThemeMode.light
                          ? palette.accentGreen
                          : palette.contentDisabled,
                    ),
                    color: _themeMode == ThemeMode.light
                        ? palette.accentGreen
                        : palette.accentBlue,
                    onTap: _isSubmitting
                        ? null
                        : () => unawaited(
                              _onThemeSelected(ThemeMode.light),
                            ),
                  ),
                  const VPDivider(),
                  VPSettingTile(
                    key: const ValueKey('onboarding-theme-dark'),
                    icon: Icons.dark_mode_outlined,
                    title: loc.onboarding_themeDark,
                    subtitle: loc.settings_themeSubtitle,
                    trailing: Icon(
                      _themeMode == ThemeMode.dark
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      color: _themeMode == ThemeMode.dark
                          ? palette.accentGreen
                          : palette.contentDisabled,
                    ),
                    color: _themeMode == ThemeMode.dark
                        ? palette.accentGreen
                        : palette.accentBlue,
                    onTap: _isSubmitting
                        ? null
                        : () => unawaited(
                              _onThemeSelected(ThemeMode.dark),
                            ),
                  ),
                  const VPDivider(),
                  VPSettingTile(
                    key: const ValueKey('onboarding-notifications'),
                    icon: Icons.notifications_active,
                    title: loc.settings_notificationsTitle,
                    subtitle: loc.settings_notificationsSubtitle,
                    trailing: Switch(
                      key: const ValueKey(
                        'onboarding-notifications-switch',
                      ),
                      value: _notificationsEnabled,
                      onChanged: switchEnabled
                          ? (enabled) => unawaited(
                                _onNotificationsChanged(enabled),
                              )
                          : null,
                      activeThumbColor: palette.onPrimary,
                      activeTrackColor: palette.primary,
                      inactiveThumbColor: palette.contentTertiary,
                      inactiveTrackColor: palette.track,
                    ),
                    color: palette.primary,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xl),
            ],
          ),
        ),
      ),
    );
  }
}
