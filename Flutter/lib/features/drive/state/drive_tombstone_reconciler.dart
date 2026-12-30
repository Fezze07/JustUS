import 'package:justus/all_imports.dart';

class DriveTombstoneReconciler {
  DriveTombstoneReconciler({
    required this.generation,
    required this.driveItems,
    required this.find,
    required this.replaceItems,
    required this.offset,
    required this.persistDriveCache,
    required this.onRemoveFavoriteItems,
    required this.onPersistFavorites,
  });

  final DriveOperationGeneration generation;
  final List<DriveItem> Function() driveItems;
  final DriveItem? Function(int id) find;
  final void Function(List<DriveItem> items, int offset) replaceItems;
  final int Function() offset;
  final Future<void> Function({DriveOperationToken? token}) persistDriveCache;
  final Future<bool> Function(Iterable<int> ids) onRemoveFavoriteItems;
  final Future<void> Function() onPersistFavorites;

  final Map<int, DriveItemTombstone> _pending = {};
  bool _draining = false;

  void buffer(Iterable<DriveItemTombstone> tombstones) {
    for (final tombstone in tombstones) {
      _pending[tombstone.id] = _merge(_pending[tombstone.id], tombstone);
    }
  }

  Future<void> drain(DriveOperationToken token) async {
    if (_draining) return;
    _draining = true;
    try {
      while (_pending.isNotEmpty) {
        if (!generation.isCurrent(token)) return;
        final batch = List<DriveItemTombstone>.from(_pending.values);
        _pending.clear();
        await reconcile(batch, token: token);
      }
    } finally {
      _draining = false;
    }
  }

  DriveItemTombstone _merge(
    DriveItemTombstone? existing,
    DriveItemTombstone incoming,
  ) {
    if (existing == null) return incoming;
    return DriveItemTombstone(
      id: incoming.id,
      content: incoming.content ?? existing.content,
      contentThumb: incoming.contentThumb ?? existing.contentThumb,
      updatedAt: incoming.updatedAt.isNotEmpty
          ? incoming.updatedAt
          : existing.updatedAt,
      deletedAt: incoming.deletedAt ?? existing.deletedAt,
    );
  }

  /// One path for soft-delete and permanent-removal IDs: drop them from the
  /// drive and favorites lists, rewind each loaded window by what was actually
  /// removed, and invalidate the original/thumbnail cache entries. The sync
  /// pipeline persists once after merging its active changes, so it opts out
  /// of the per-batch write.
  Future<void> reconcile(
    Iterable<DriveItemTombstone> tombstones, {
    bool persist = true,
    required DriveOperationToken token,
  }) async {
    if (!generation.isCurrent(token)) return;
    final byId = <int, DriveItemTombstone>{};
    for (final tombstone in tombstones) {
      byId[tombstone.id] = tombstone;
    }
    if (byId.isEmpty) return;

    final mediaKeys = <String>{};
    for (final tombstone in byId.values) {
      final local = find(tombstone.id);
      final content = local?.content ?? tombstone.content;
      final thumb = local?.contentThumb ?? tombstone.contentThumb;
      if (content != null && content.isNotEmpty) mediaKeys.add(content);
      if (thumb != null && thumb.isNotEmpty) mediaKeys.add(thumb);
    }

    final before = driveItems().length;
    final filtered = driveItems()
        .where((item) => !byId.containsKey(item.id))
        .toList();
    final removed = before - filtered.length;
    var nextOffset = offset();
    if (removed > 0) {
      nextOffset -= removed;
      if (nextOffset < 0) nextOffset = 0;
    }
    replaceItems(filtered, nextOffset);
    if (removed > 0 && persist) {
      await persistDriveCache(token: token);
      if (!generation.isCurrent(token)) return;
    }

    final favoritesChanged = await onRemoveFavoriteItems(byId.keys);
    if (!generation.isCurrent(token)) return;
    if (favoritesChanged && persist) {
      await onPersistFavorites();
      if (!generation.isCurrent(token)) return;
    }

    final cache = MediaCacheService();
    for (final key in mediaKeys) {
      if (!generation.isCurrent(token)) return;
      await cache.invalidate(key);
    }
  }

  void clear() {
    _pending.clear();
  }
}
