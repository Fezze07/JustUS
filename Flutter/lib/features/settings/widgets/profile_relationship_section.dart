import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

class ProfileRelationshipSection extends StatelessWidget {
  final User? user;
  final DateTime? anniversaryDate;
  final String coupleEmojis;

  const ProfileRelationshipSection({
    super.key,
    required this.user,
    required this.anniversaryDate,
    required this.coupleEmojis,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final partnershipCode = user?.partnershipCode;
    return Column(
      children: [
        VPSectionHeader(title: context.loc.profile_coreConnectionSection),
        VPSettingGroup(
          children: [
            if (partnershipCode != null) ...[
              VPSettingTile(
                icon: Icons.key,
                title: context.loc.profile_yourPartnerCodeTitle,
                subtitle: context.loc.profile_shareToConnect(partnershipCode),
                trailing: Icon(Icons.copy, color: palette.contentTertiary),
                color: palette.accentPink,
                onTap: () {
                  unawaited(
                    Clipboard.setData(ClipboardData(text: partnershipCode)),
                  );
                  ErrorHandler.showSnackBar(
                    context,
                    context.loc.profile_copiedCode(partnershipCode),
                    backgroundColor: palette.accentPink,
                  );
                },
              ),
              const VPDivider(),
            ],
            VPSettingTile(
              icon: Icons.lock,
              title: context.loc.auth_changePasswordTitle,
              subtitle: context.loc.profile_changePasswordSubtitle,
              trailing: Icon(
                Icons.chevron_right,
                color: context.palette.contentTertiary,
              ),
              color: palette.accentPurple,
              onTap: () =>
                  Navigator.pushNamed(context, AppRoutes.changePassword),
            ),
            const VPDivider(),
            VPSettingTile(
              icon: Icons.calendar_today,
              title: context.loc.profile_anniversaryTitle,
              subtitle: anniversaryDate != null
                  ? "${anniversaryDate!.day}/${anniversaryDate!.month}/${anniversaryDate!.year}"
                  : context.loc.profile_anniversaryEmpty,
              trailing: Icon(
                Icons.edit,
                color: context.palette.contentTertiary,
              ),
              color: palette.accentPurple,
              onTap: () async {
                final profileState = context.read<ProfileState>();
                final picked = await showThemedDatePicker(
                  context,
                  initialDate: anniversaryDate ?? DateTime.now(),
                  firstDate: DateTime(1900),
                  lastDate: DateTime.now(),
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
              trailing: Text(
                coupleEmojis,
                style: AppTypography.emojiMedium.copyWith(),
              ),
              color: palette.accentPink,
              onTap: () => _showCoupleEmojiPicker(context, coupleEmojis),
            ),
          ],
        ),
      ],
    );
  }

  void _showCoupleEmojiPicker(BuildContext context, String current) {
    final profileState = context.read<ProfileState>();

    unawaited(
      showModalBottomSheet(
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
      ),
    );
  }
}
