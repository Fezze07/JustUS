import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

class ProfileVersionFooter extends StatelessWidget {
  final String appVersion;
  final bool isCheckingUpdate;
  final VoidCallback onTap;

  const ProfileVersionFooter({
    super.key,
    required this.appVersion,
    required this.isCheckingUpdate,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            context.loc.profile_appVersion(appVersion),
            style: AppTypography.caption.copyWith(
              fontWeight: FontWeight.bold,
              color: context.palette.contentPlaceholder,
              letterSpacing: 1.5,
            ),
          ),
          if (isCheckingUpdate) ...[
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
    );
  }
}
