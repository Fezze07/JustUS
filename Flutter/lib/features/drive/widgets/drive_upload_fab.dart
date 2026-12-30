import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

class DriveUploadFab extends StatelessWidget {
  const DriveUploadFab({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 64,
      height: 64,
      decoration: BoxDecoration(
        color: context.palette.primary,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: Center(
            child: Icon(
              Icons.add_photo_alternate,
              color: context.palette.onPrimary,
              size: 32,
            ),
          ),
        ),
      ),
    );
  }
}
