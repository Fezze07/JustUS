import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

class ProfileIdentitySection extends StatelessWidget {
  final User? user;
  final bool isUploading;
  final Future<void> Function(User user) onEditDisplayName;
  final Future<void> Function() onPickPhoto;

  const ProfileIdentitySection({
    super.key,
    required this.user,
    required this.isUploading,
    required this.onEditDisplayName,
    required this.onPickPhoto,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      children: [
        VPSectionHeader(title: context.loc.profile_identitySection),
        VPSettingGroup(
          children: [
            VPSettingTile(
              icon: Icons.badge_outlined,
              title: context.loc.profile_displayNameTitle,
              subtitle: user?.username ?? context.loc.common_youTitle,
              trailing: Icon(Icons.edit, color: palette.contentTertiary),
              color: palette.accentGreen,
              onTap: () {
                final current = user;
                if (current != null) unawaited(onEditDisplayName(current));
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
                        color: palette.accentGreen,
                      ),
                    )
                  : Icon(Icons.edit, color: palette.contentTertiary),
              color: palette.accentGreen,
              onTap: isUploading ? null : () => unawaited(onPickPhoto()),
            ),
          ],
        ),
      ],
    );
  }
}
