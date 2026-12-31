import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

class ProfilePreferencesSection extends StatelessWidget {
  final bool? notificationsEnabled;
  final bool notificationsSwitchDisabled;
  final bool isCheckingUpdate;
  final Future<void> Function(bool enabled) onNotificationsChanged;
  final VoidCallback onCheckUpdate;

  const ProfilePreferencesSection({
    super.key,
    required this.notificationsEnabled,
    required this.notificationsSwitchDisabled,
    required this.isCheckingUpdate,
    required this.onNotificationsChanged,
    required this.onCheckUpdate,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      children: [
        VPSectionHeader(title: context.loc.systemOverrideSectionTitle),
        VPSettingGroup(
          children: [
            VPSettingTile(
              icon: Icons.settings,
              title: context.loc.languageSettingTitle,
              subtitle: context.loc.languageSettingSubtitle,
              trailing: Icon(
                Icons.chevron_right,
                color: context.palette.contentTertiary,
              ),
              color: context.palette.accentPurple,
              onTap: () => Navigator.pushNamed(context, AppRoutes.localization),
            ),
            const VPDivider(),
            VPSettingTile(
              icon: Icons.palette_outlined,
              title: context.loc.settings_themeTitle,
              subtitle: context.loc.settings_themeSubtitle,
              trailing: Switch(
                value: !context.watch<ThemeProvider>().isDark,
                onChanged: (isLight) => unawaited(
                  context.read<ThemeProvider>().setThemeMode(
                    isLight ? ThemeMode.light : ThemeMode.dark,
                  ),
                ),
                activeThumbColor: palette.onPrimary,
                activeTrackColor: palette.primary,
                inactiveThumbColor: palette.contentTertiary,
                inactiveTrackColor: palette.track,
              ),
              color: palette.primary,
            ),
            const VPDivider(),
            VPSettingTile(
              icon: Icons.notifications_active,
              title: context.loc.settings_notificationsTitle,
              subtitle: context.loc.settings_notificationsSubtitle,
              trailing: notificationsEnabled == null
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: palette.accentBlue,
                      ),
                    )
                  : Switch(
                      value: notificationsEnabled!,
                      onChanged: notificationsSwitchDisabled
                          ? null
                          : (enabled) =>
                                unawaited(onNotificationsChanged(enabled)),
                      activeThumbColor: palette.onPrimary,
                      activeTrackColor: palette.primary,
                      inactiveThumbColor: palette.contentTertiary,
                      inactiveTrackColor: palette.track,
                    ),
              color: palette.primary,
            ),
            const VPDivider(),
            VPSettingTile(
              icon: Icons.system_update,
              title: context.loc.update_checkTitle,
              subtitle: context.loc.update_checkSubtitle,
              trailing: isCheckingUpdate
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: palette.accentBlue,
                      ),
                    )
                  : Icon(
                      Icons.chevron_right,
                      color: context.palette.contentTertiary,
                    ),
              color: palette.accentBlue,
              onTap: onCheckUpdate,
            ),
          ],
        ),
      ],
    );
  }
}
