import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

class DriveTimelinePaginationSliver extends StatelessWidget {
  const DriveTimelinePaginationSliver({super.key, required this.listener});

  final DriveTimelinePaginationListener listener;

  @override
  Widget build(BuildContext context) {
    return Selector<DriveState, (bool, bool)>(
      selector: (_, s) => (s.isLoadingMore, s.hasMore),
      builder: (context, paginationData, _) {
        final isLoadingMore = paginationData.$1;
        final hasMore = paginationData.$2;
        return ListenableBuilder(
          listenable: listener,
          builder: (context, _) {
            if (isLoadingMore) {
              return SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        key: const ValueKey(
                          'drive-timeline-pagination-indicator',
                        ),
                        strokeWidth: 2,
                        color: context.palette.primary,
                      ),
                    ),
                  ),
                ),
              );
            }

            if (!listener.hasFailed || !hasMore) {
              return const SliverToBoxAdapter(child: SizedBox.shrink());
            }

            final canRetry = listener.canRetry && hasMore;
            return SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Center(
                  child: TextButton.icon(
                    key: const ValueKey('drive-timeline-pagination-retry'),
                    onPressed: canRetry
                        ? () => unawaited(listener.retry())
                        : null,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: Text(context.loc.common_retry),
                    style: TextButton.styleFrom(
                      foregroundColor: context.palette.contentSecondary,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
