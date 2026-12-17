import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

class DriveTimelineThumbnail extends StatelessWidget {
  final DriveItem item;

  const DriveTimelineThumbnail({
    super.key,
    required this.item,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRect(child: _buildContent(context));
  }

  Widget _buildContent(BuildContext context) {
    switch (item.type) {
      case 'image':
      case 'video':
        final thumbnail = item.contentThumb;
        if (thumbnail == null) {
          return Container(
            color: context.palette.neutralMuted,
            child: Icon(
              item.type == 'video'
                  ? Icons.play_circle_outline
                  : Icons.image_not_supported,
              color: context.palette.contentTertiary,
            ),
          );
        }
        return ProtectedNetworkImage(
          url: thumbnail,
          fit: BoxFit.cover,
          placeholder: (_, __) => Container(
            color: context.palette.neutralMuted,
            child: Center(
              child:
                  CircularProgressIndicator(color: context.palette.accentBlue),
            ),
          ),
          errorWidget: (_, __, ___) => Container(
            color: context.palette.neutralMuted,
            child: Icon(Icons.broken_image,
                color: context.palette.contentTertiary),
          ),
        );
      case 'audio':
        return Container(
          color: context.palette.infoSurface,
          child: Center(
            child:
                Icon(Icons.audiotrack, size: 48, color: context.palette.info),
          ),
        );
      default:
        return Container(
          color: context.palette.neutralMuted,
          child: Center(
            child: Icon(Icons.picture_as_pdf,
                size: 48, color: context.palette.contentTertiary),
          ),
        );
    }
  }
}
