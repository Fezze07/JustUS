import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

class GameStatusSection extends StatelessWidget {
  final bool userDone;
  final bool partnerDone;
  final User? userProfile;
  final User? partnerProfile;
  final String? userPicUrl;

  const GameStatusSection({
    super.key,
    required this.userDone,
    required this.partnerDone,
    required this.userProfile,
    required this.partnerProfile,
    this.userPicUrl,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _StatusAvatar(
          name: userProfile?.username ?? context.loc.common_youTitle,
          imageUrl: userPicUrl,
          isDone: userDone,
        ),
        _StatusAvatar(
          name: partnerProfile?.username ?? context.loc.common_partner,
          imageUrl: partnerProfile?.profilePicUrl,
          isDone: partnerDone,
        ),
      ],
    );
  }
}

class _StatusAvatar extends StatelessWidget {
  final String name;
  final String? imageUrl;
  final bool isDone;

  const _StatusAvatar({
    required this.name,
    required this.imageUrl,
    required this.isDone,
  });

  @override
  Widget build(BuildContext context) {
    return VPUserAvatar(
      name: name,
      imageUrl: imageUrl,
      showGlow: false,
      indicator: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: context.palette.canvas,
          shape: BoxShape.circle,
        ),
        child: Icon(
          isDone ? Icons.check_circle : Icons.access_time,
          color: isDone
              ? context.palette.accentPurple
              : context.palette.contentDisabled,
          size: 24,
        ),
      ),
    );
  }
}
