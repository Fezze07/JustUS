import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

class DriveTimelinePhotosView extends StatelessWidget {
  final DriveTimelineGroup group;
  final ValueChanged<DriveItem> onOpenItem;

  const DriveTimelinePhotosView({
    super.key,
    required this.group,
    required this.onOpenItem,
  });

  @override
  Widget build(BuildContext context) {
    if (group.items.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    return SliverMainAxisGroup(
      key: ValueKey('day-${group.key}'),
      slivers: <Widget>[
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 12),
          sliver: SliverToBoxAdapter(
            child: Row(
              children: [
                Text(
                  DriveTimelineDateFormatter.formatDay(
                    group.periodStart,
                    Localizations.localeOf(context).toLanguageTag(),
                  ),
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    color: context.palette.accentPurple,
                    letterSpacing: 2.0,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Container(
                    height: 1,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          context.palette.accentPurple.withValues(alpha: 0.5),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final item = group.items[index];
                return KeyedSubtree(
                  key: DriveTimelineContextManager.cellKeyFor(item.id),
                  child: Semantics(
                    button: true,
                    label: context.loc.drive_openTooltip,
                    child: GestureDetector(
                      key: ValueKey('item-${group.key}-${item.id}'),
                      onTap: () => onOpenItem(item),
                      child: DriveTimelineThumbnail(item: item),
                    ),
                  ),
                );
              },
              childCount: group.items.length,
            ),
          ),
        ),
      ],
    );
  }
}
