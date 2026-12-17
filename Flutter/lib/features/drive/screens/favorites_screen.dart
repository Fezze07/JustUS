// =============================================================================
// FavoritesScreen - Display favorite drive items
// =============================================================================

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

class FavoritesScreen extends TabScreen {
  const FavoritesScreen(
      {super.key, required super.tabIndex, required super.tabNotifier});

  @override
  State<FavoritesScreen> createState() => _FavoritesScreenState();
}

class _FavoritesScreenState extends State<FavoritesScreen> with TabScreenMixin {
  @override
  Future<void> loadData({bool force = false}) async {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(context.read<DriveState>().loadFavorites(force: force));
    });
  }

  @override
  Widget build(BuildContext context) {
    return VPScaffold(
      showAppBar: false,
      body: SafeArea(
        child: Column(
          children: [
            VPHeader(
              title: context.loc.drive_favoritesTitle,
              onBack: () => MainShell.of(context)?.switchToTab(0),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () =>
                    context.read<DriveState>().loadFavorites(force: true),
                color: context.palette.primary,
                backgroundColor: context.palette.canvas,
                child: Selector<DriveState, (List<DriveItem>, bool, bool)>(
                  selector: (_, s) => (
                    s.favoriteItems,
                    s.hasMoreFavorites,
                    s.isLoadingMoreFavorites,
                  ),
                  builder: (context, favData, _) {
                    final favorites = favData.$1;
                    final hasMore = favData.$2;
                    final isLoading = favData.$3;
                    final driveState = context.read<DriveState>();

                    if (isLoading && favorites.isEmpty) {
                      return ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: const [
                          SizedBox(
                            height: 300,
                            child: Center(child: CircularProgressIndicator()),
                          ),
                        ],
                      );
                    }

                    if (favorites.isEmpty) {
                      return ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [
                          SizedBox(
                            height: 400,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.star_outline_rounded,
                                  size: 64,
                                  color: context.palette.contentTertiary,
                                ),
                                const SizedBox(height: 16),
                                Text(
                                  context.loc.drive_noFavorites,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleLarge
                                      ?.copyWith(
                                        color: context.palette.contentSecondary,
                                      ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  context.loc.drive_noFavoritesSubtitle,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodyMedium
                                      ?.copyWith(
                                        color: context.palette.contentSecondary,
                                      ),
                                  textAlign: TextAlign.center,
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    }

                    return Column(
                      children: [
                        Expanded(
                          child: GridView.builder(
                            padding: const EdgeInsets.all(8),
                            physics: const AlwaysScrollableScrollPhysics(),
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 3,
                              mainAxisSpacing: 4,
                              crossAxisSpacing: 4,
                            ),
                            itemCount: favorites.length,
                            itemBuilder: (context, index) {
                              final item = favorites[index];

                              return DriveGridItem(
                                item: item,
                                onTap: () {
                                  driveState.loadSingleItem(item.id);
                                  unawaited(Navigator.pushNamed(
                                    context,
                                    AppRoutes.driveItem,
                                    arguments: item.id,
                                  ));
                                },
                              );
                            },
                          ),
                        ),
                        if (hasMore)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 16),
                            child: TextButton.icon(
                              onPressed: isLoading
                                  ? null
                                  : () =>
                                      unawaited(driveState.loadMoreFavorites()),
                              icon: isLoading
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2),
                                    )
                                  : Icon(Icons.expand_more,
                                      color: context.palette.primary),
                              label: Text(
                                context.loc.mood_showMore,
                                style: AppTypography.body.copyWith(
                                  color: context.palette.primary,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
