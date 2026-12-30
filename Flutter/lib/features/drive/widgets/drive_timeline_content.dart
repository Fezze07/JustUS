import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

class DriveTimelineContentSliver extends StatelessWidget {
  const DriveTimelineContentSliver({
    super.key,
    required this.filter,
    required this.timelineController,
    required this.contextManager,
    required this.onOpenItem,
  });

  final DriveFilter filter;
  final DriveTimelineController timelineController;
  final DriveTimelineContextManager contextManager;
  final ValueChanged<DriveItem> onOpenItem;

  @override
  Widget build(BuildContext context) {
    return Selector<DriveState, (bool, List<DriveItem>, bool)>(
      selector: (_, s) => (s.isLoading, s.driveItems, s.hasMore),
      builder: (context, driveData, _) {
        final isLoading = driveData.$1;
        final allItems = driveData.$2;
        final hasMore = driveData.$3;
        final items = allItems.where(filter.matches).toList();

        if (isLoading && allItems.isEmpty) {
          return SliverFillRemaining(
            child: Center(
              child: CircularProgressIndicator(
                color: context.palette.accentPurple,
              ),
            ),
          );
        }

        if (items.isEmpty && hasMore) {
          return const SliverToBoxAdapter(child: SizedBox.shrink());
        }

        if (items.isEmpty) {
          return SliverFillRemaining(
            child: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.photo_library_outlined,
                    size: 64,
                    color: context.palette.contentTertiary,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    allItems.isEmpty
                        ? context.loc.drive_emptyTitle
                        : context.loc.drive_noFilteredResults,
                    style: AppTypography.body.copyWith(
                      color: context.palette.contentSecondary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        final projection = DriveTimelineProjection.fromItems(items);
        return switch (timelineController.level) {
          DriveTimelineLevel.months => DriveTimelineMonthsView(
            groups: projection.monthlyGroups,
            onOpenItem: onOpenItem,
          ),
          DriveTimelineLevel.days => DriveTimelineDaysView(
            groups: projection.dailyGroups,
            onOpenItem: onOpenItem,
          ),
          DriveTimelineLevel.photos => _buildPhotosLevel(projection),
        };
      },
    );
  }

  Widget _buildPhotosLevel(DriveTimelineProjection projection) {
    final day = contextManager.dayGroupFor(projection.dailyGroups);
    if (day == null) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    return DriveTimelinePhotosView(group: day, onOpenItem: onOpenItem);
  }
}
