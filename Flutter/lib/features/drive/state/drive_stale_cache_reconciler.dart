import 'package:justus/all_imports.dart';

class DriveStaleCacheReconciler {
  DriveStaleCacheReconciler({
    required this.generation,
    required this.probes,
    required this.pager,
    required this.driveItems,
    required this.replaceItems,
    required this.offset,
    required this.persistSnapshot,
    required this.onRemoveFavoriteItems,
    required this.onPersistFavorites,
    required this.onInvalidateFavoriteProbe,
  });

  final DriveOperationGeneration generation;
  final DriveChangeProbeService probes;
  final DriveSyncPager pager;
  final List<DriveItem> Function() driveItems;
  final void Function(List<DriveItem> items, int offset) replaceItems;
  final int Function() offset;
  final Future<void> Function(
    List<DriveItem> snapshot,
    DriveOperationToken token,
  )
  persistSnapshot;
  final Future<bool> Function(Iterable<int> ids) onRemoveFavoriteItems;
  final Future<void> Function() onPersistFavorites;
  final void Function() onInvalidateFavoriteProbe;

  Future<DriveChangeProbe?> reconcile(DriveOperationToken token) async {
    if (!generation.isCurrent(token)) return null;
    probes.invalidate();
    final before = await probes.fetch(token);
    if (!generation.isCurrent(token)) return null;
    if (before == null) return null;

    final activeIds = await pager.fetchAllActiveIds(token);
    if (!generation.isCurrent(token)) return null;
    if (activeIds == null) return null;

    probes.invalidate();
    final after = await probes.fetch(token);
    if (!generation.isCurrent(token)) return null;
    if (after == null) return null;
    if (!_probesMatch(before, after)) return null;

    final cachedDrive = await StorageService.getDriveItems();
    if (!generation.isCurrent(token)) return null;
    final (cachedFavorites, _, _) = await StorageService.getFavoriteItems();
    if (!generation.isCurrent(token)) return null;
    final localById = <int, DriveItem>{};
    for (final item in cachedDrive) {
      localById[item.id] = item;
    }
    for (final item in cachedFavorites) {
      localById.putIfAbsent(item.id, () => item);
    }

    final staleIds = localById.keys
        .where((id) => !activeIds.contains(id))
        .toSet();
    if (staleIds.isEmpty) return after;

    final beforeLoaded = driveItems().length;
    final filtered = driveItems()
        .where((item) => !staleIds.contains(item.id))
        .toList();
    final removed = beforeLoaded - filtered.length;
    var nextOffset = offset();
    if (removed > 0) {
      nextOffset -= removed;
      if (nextOffset < 0) nextOffset = 0;
    }
    replaceItems(filtered, nextOffset);

    final reconciledDrive = cachedDrive
        .where((item) => !staleIds.contains(item.id))
        .toList();
    if (reconciledDrive.length != cachedDrive.length) {
      await persistSnapshot(reconciledDrive, token);
      if (!generation.isCurrent(token)) return null;
    }

    final favoritesCacheChanged = cachedFavorites.any(
      (item) => staleIds.contains(item.id),
    );
    if (!generation.isCurrent(token)) return null;
    final favoritesChanged = await onRemoveFavoriteItems(staleIds);
    if (!generation.isCurrent(token)) return null;
    if (favoritesChanged || favoritesCacheChanged) {
      await onPersistFavorites();
      if (!generation.isCurrent(token)) return null;
    }

    final cache = MediaCacheService();
    for (final id in staleIds) {
      if (!generation.isCurrent(token)) return null;
      final item = localById[id];
      if (item == null) continue;
      await cache.invalidate(item.content);
      await cache.invalidate(item.contentThumb);
    }

    if (!generation.isCurrent(token)) return null;
    onInvalidateFavoriteProbe();

    return after;
  }

  bool _probesMatch(DriveChangeProbe a, DriveChangeProbe b) =>
      a.maxUpdatedAt == b.maxUpdatedAt && a.itemCount == b.itemCount;
}
