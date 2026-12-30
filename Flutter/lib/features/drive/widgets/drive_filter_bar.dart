import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

enum DriveFilter { all, photos, videos, audio, pdf, likes }

extension DriveFilterMatch on DriveFilter {
  bool matches(DriveItem item) {
    final type = item.type.toLowerCase();
    return switch (this) {
      DriveFilter.all => true,
      DriveFilter.photos => type == 'image',
      DriveFilter.videos =>
        type == 'video' || item.content.toLowerCase().endsWith('.mp4'),
      DriveFilter.audio => type == 'audio',
      DriveFilter.pdf => type == 'file',
      DriveFilter.likes => item.isFavorite == 1,
    };
  }
}

class DriveFilterBar extends StatelessWidget {
  const DriveFilterBar({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final DriveFilter selected;
  final ValueChanged<DriveFilter> onSelected;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          VPFilterChip(
            label: context.loc.drive_filterAll,
            isActive: selected == DriveFilter.all,
            onTap: () => onSelected(DriveFilter.all),
          ),
          const SizedBox(width: 12),
          VPFilterChip(
            label: context.loc.drive_filterPhotos,
            isActive: selected == DriveFilter.photos,
            onTap: () => onSelected(DriveFilter.photos),
          ),
          const SizedBox(width: 12),
          VPFilterChip(
            label: context.loc.drive_filterVideos,
            isActive: selected == DriveFilter.videos,
            onTap: () => onSelected(DriveFilter.videos),
          ),
          const SizedBox(width: 12),
          VPFilterChip(
            label: context.loc.drive_filterAudio,
            isActive: selected == DriveFilter.audio,
            onTap: () => onSelected(DriveFilter.audio),
          ),
          const SizedBox(width: 12),
          VPFilterChip(
            label: context.loc.drive_filterPdf,
            isActive: selected == DriveFilter.pdf,
            onTap: () => onSelected(DriveFilter.pdf),
          ),
          const SizedBox(width: 12),
          VPFilterChip(
            label: context.loc.drive_filterLikes,
            icon: Icons.favorite,
            iconColor: context.palette.danger,
            isActive: selected == DriveFilter.likes,
            onTap: () => onSelected(DriveFilter.likes),
          ),
        ],
      ),
    );
  }
}
