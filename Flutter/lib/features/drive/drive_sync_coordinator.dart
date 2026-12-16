import 'dart:async';

import 'package:justus/all_imports.dart';

enum DrivePaginationOutcome { loaded, failed, skipped }

/// Owns the drive list's paging, cache persistence and change-probe
/// synchronization.
///
/// The UI-facing [DriveState] keeps the loading flags, selection, messages and
/// listener notifications: this class reports state changes through
/// [onChanged], result failures through [onResultError] and the favorite-list
/// follow-up through the three favorite callbacks.
class DriveSyncCoordinator with CheckpointMixin {
  DriveSyncCoordinator({
    required DriveRepository repo,
    required CacheWriteQueue cacheWriteQueue,
    required void Function() onChanged,
    required Future<void> Function(ResultWrapper<dynamic> result) onResultError,
    required void Function(Iterable<DriveItem>) onApplyFavoriteChanges,
    required Future<bool> Function(Iterable<int> ids) onRemoveFavoriteItems,
    required Future<void> Function() onPersistFavorites,
    required void Function() onInvalidateFavoriteProbe,
  })  : _repo = repo,
        _cacheWriteQueue = cacheWriteQueue,
        _onChanged = onChanged,
        _onResultError = onResultError,
        _onApplyFavoriteChanges = onApplyFavoriteChanges,
        _onRemoveFavoriteItems = onRemoveFavoriteItems,
        _onPersistFavorites = onPersistFavorites,
        _onInvalidateFavoriteProbe = onInvalidateFavoriteProbe;

  /// The probe is one RPC instead of the previous `updated_at` GET + `count()`
  /// HEAD pair, and it is memoized for [probeTtl] because re-entering the
  /// drive/favorites tab re-ran the whole gate on every visit, while a
  /// partner's change is already pushed by realtime.
  static const Duration probeTtl = Duration(seconds: 10);

  /// Tombstones are purged after this window, so a device that has not
  /// completed a Drive sync for this long can no longer learn its deletions
  /// from the incremental tombstone read.
  static const Duration staleSyncWindow = Duration(days: 90);

  final DriveRepository _repo;
  final CacheWriteQueue _cacheWriteQueue;
  final void Function() _onChanged;
  final Future<void> Function(ResultWrapper<dynamic> result) _onResultError;
  final void Function(Iterable<DriveItem>) _onApplyFavoriteChanges;
  final Future<bool> Function(Iterable<int> ids) _onRemoveFavoriteItems;
  final Future<void> Function() _onPersistFavorites;
  final void Function() _onInvalidateFavoriteProbe;

  List<DriveItem> _driveItems = [];
  int _driveOffset = 0;
  bool _hasMore = false;
  bool _isLoadingMore = false;
  bool _isSyncing = false;
  final Map<int, DriveItemTombstone> _pendingTombstones = {};
  bool _drainingTombstones = false;
  int? _serverItemCount;

  DriveChangeProbe? _probe;
  DateTime? _probeAt;

  List<DriveItem> get items => _driveItems;
  int get offset => _driveOffset;
  bool get hasMore => _hasMore;
  bool get isLoadingMore => _isLoadingMore;
  bool get isSyncing => _isSyncing;
  int? get serverItemCount => _serverItemCount;

  bool contains(int id) => _driveItems.any((item) => item.id == id);

  DriveItem? find(int id) {
    for (final item in _driveItems) {
      if (item.id == id) return item;
    }
    return null;
  }

  List<DriveItem> snapshot() => List<DriveItem>.from(_driveItems);

  /// Replaces the list without reordering it, used by optimistic mutations
  /// that need to keep the caller's list order (reactions, rollback).
  void replaceItems(List<DriveItem> items, {int? offset}) {
    _driveItems = List<DriveItem>.from(items);
    if (offset != null) _driveOffset = offset;
  }

  /// Merges [incoming] over the current list by id and sorts newest-first.
  void mergeItems(List<DriveItem> incoming) => _mergeDriveItems(incoming);

  void insertItem(DriveItem item) {
    _driveItems = [item, ..._driveItems]..sort(compareDriveItems);
    _driveOffset++;
  }

  void removeItem(int id) {
    _driveItems = _driveItems.where((item) => item.id != id).toList();
  }

  void updateItemAt(int index, DriveItem item) {
    _driveItems[index] = item;
  }

  void setOffset(int offset) => _driveOffset = offset;

  void decrementOffset() {
    if (_driveOffset > 0) _driveOffset--;
  }

  void restore(List<DriveItem> items, int offset) {
    _driveItems = List<DriveItem>.from(items);
    _driveOffset = offset;
  }

  void setHasMore(bool value) => _hasMore = value;

  void setServerItemCount(int? value) => _serverItemCount = value;

  /// Shows the cached first page instantly; the caller runs the change gate
  /// and the network sync afterwards.
  Future<void> loadFromCache() async {
    final cached = await StorageService.getDriveItems();
    if (cached.isNotEmpty) {
      _driveItems = List.from(cached)..sort(compareDriveItems);
      _driveOffset = _driveItems.length;
      _hasMore = cached.length >= DriveRepository.drivePageSize;
      _onChanged();
    }
  }

  /// Returns true when the local list must be re-synced.
  ///
  /// The probe's `updated_at` cursor catches inserts, updates and soft deletes
  /// (tombstones are included in `max_updated_at`); the active-only row count
  /// is kept for the Show-more state, never to infer individual deletions.
  Future<bool> hasChanges() async {
    final epoch = CacheService.checkpointEpoch;
    final probe = await _fetchProbe();
    if (probe == null) return false;

    final serverCount = probe.itemCount;
    if (serverCount != null) {
      _serverItemCount = serverCount;
      _hasMore = _driveItems.length < serverCount;
    }

    final lastSync =
        await CacheService.getCheckpoint(CacheService.kDriveLastSuccessfulSync);
    final staleSync = _isStaleSuccessfulSync(lastSync);
    if (staleSync && await _hasPersistedCaches()) return true;

    final serverMax = probe.maxUpdatedAt;
    // An empty server has nothing to load, and its EMPTY checkpoint must not
    // force a refetch on every visit.
    if (serverMax == null) {
      if (!staleSync) await _recordSuccessfulSync(epoch);
      return false;
    }

    final checkpoint =
        await CacheService.getCheckpoint(CacheService.kDriveItems);
    if (checkpoint == null || checkpoint == CacheService.kCheckpointEmpty) {
      return true;
    }

    final serverDate = DateTime.tryParse(serverMax);
    final checkpointDate = DateTime.tryParse(checkpoint);
    final changed = serverDate != null &&
        checkpointDate != null &&
        serverDate.isAfter(checkpointDate);
    if (!changed && !staleSync) await _recordSuccessfulSync(epoch);

    return changed;
  }

  /// Incremental sync: fetch every changed active page and every tombstone page
  /// since the shared checkpoint, reconcile the tombstones, persist, and only
  /// then advance the checkpoint. Without a usable checkpoint the first active
  /// page is reloaded so the initial load establishes the cursor without
  /// downloading the retained tombstone history.
  Future<void> sync({int? epoch}) async {
    if (_isSyncing) return;
    _isSyncing = true;
    final effectiveEpoch = epoch ?? CacheService.checkpointEpoch;

    try {
      DriveChangeProbe? probe;
      if (await _needsStaleReconciliation()) {
        probe = await _reconcileStaleDriveCache();
        if (probe == null) return;
      } else {
        // Same probe as the change gate: on the initial-load path it is
        // memoized, so this costs no extra round trip.
        probe = await _fetchProbe();
      }
      final serverCount = probe?.itemCount;
      if (serverCount != null) _serverItemCount = serverCount;

      final checkpoint =
          await CacheService.getCheckpoint(CacheService.kDriveItems);
      final hasCheckpoint = checkpoint != null &&
          checkpoint != CacheService.kCheckpointEmpty;
      final needsFullRefresh = _driveItems.isEmpty || !hasCheckpoint;

      if (needsFullRefresh) {
        final tombstones = hasCheckpoint
            ? await _fetchAllTombstones()
            : const <DriveItemTombstone>[];
        if (tombstones == null) return;

        final result = await _repo.fetchDriveItems();
        final value = result.valueOrNull;
        if (value == null) {
          await _onResultError(result);
          return;
        }

        await _reconcileTombstones(tombstones, persist: false);
        _driveItems = List<DriveItem>.from(value)..sort(compareDriveItems);
        _driveOffset = value.length;
        _updateHasMore(pageLength: value.length, serverCount: serverCount);
        _onApplyFavoriteChanges(value);
        await persistDriveCache();
        await _onPersistFavorites();
        _onInvalidateFavoriteProbe();
        _invalidateProbe();
        await _saveDriveCheckpointFromProbe(
          probe,
          value,
          effectiveEpoch,
          tombstones: tombstones,
        );
        await _recordSuccessfulSync(effectiveEpoch);
        return;
      }

      final changes = await _fetchAllActiveChanges();
      if (changes == null) return;
      final tombstones = await _fetchAllTombstones();
      if (tombstones == null) return;

      await _reconcileTombstones(tombstones, persist: false);
      _mergeDriveItems(changes);
      _onApplyFavoriteChanges(changes);
      await persistDriveCache();
      await _onPersistFavorites();
      _onInvalidateFavoriteProbe();
      _invalidateProbe();
      if (serverCount != null) {
        _hasMore = _driveItems.length < serverCount;
      }
      await _saveDriveCheckpointFromProbe(
        probe,
        changes,
        effectiveEpoch,
        tombstones: tombstones,
      );
      await _recordSuccessfulSync(effectiveEpoch);
    } finally {
      _isSyncing = false;
      await _drainPendingTombstones();
      _onChanged();
    }
  }

  Future<DrivePaginationOutcome> loadMore() async {
    if (_isLoadingMore || !_hasMore) return DrivePaginationOutcome.skipped;
    _isLoadingMore = true;
    _onChanged();

    try {
      final serverCount = _serverItemCount;
      final result = await _repo.fetchDriveItems(offset: _driveOffset);
      final value = result.valueOrNull;
      if (value == null) {
        await _onResultError(result);
        return DrivePaginationOutcome.failed;
      }

      _mergeDriveItems(value);
      _driveOffset += value.length;
      _updateHasMore(pageLength: value.length, serverCount: serverCount);
      _onApplyFavoriteChanges(value);
      await persistDriveCache();
      await _onPersistFavorites();
      _onInvalidateFavoriteProbe();
      _invalidateProbe();
      _onChanged();
      return DrivePaginationOutcome.loaded;
    } finally {
      _isLoadingMore = false;
      _onChanged();
    }
  }

  /// Full refetch used by realtime events and polling. Tombstones since the
  /// shared checkpoint are reconciled before the first page replaces the list,
  /// so deleted items keep their locally known media keys.
  Future<void> refreshFromRealtime() async {
    if (_isSyncing) return;
    _isSyncing = true;
    final epoch = CacheService.checkpointEpoch;

    try {
      final probe = await _fetchProbe();
      final serverCount = probe?.itemCount;
      if (serverCount != null) _serverItemCount = serverCount;

      final checkpoint =
          await CacheService.getCheckpoint(CacheService.kDriveItems);
      final hasCheckpoint = checkpoint != null &&
          checkpoint != CacheService.kCheckpointEmpty;
      final tombstones = hasCheckpoint
          ? await _fetchAllTombstones()
          : const <DriveItemTombstone>[];
      if (tombstones == null) return;

      final result = await _repo.fetchDriveItems();
      final value = result.valueOrNull;
      if (value == null) {
        await _onResultError(result);
        return;
      }

      await _reconcileTombstones(tombstones, persist: false);
      _driveItems = List<DriveItem>.from(value)..sort(compareDriveItems);
      _driveOffset = value.length;
      _updateHasMore(pageLength: value.length, serverCount: serverCount);
      _onApplyFavoriteChanges(value);
      await persistDriveCache();
      await _onPersistFavorites();
      _onInvalidateFavoriteProbe();
      _invalidateProbe();
      await _saveDriveCheckpointFromProbe(
        probe,
        value,
        epoch,
        tombstones: tombstones,
      );
    } finally {
      _isSyncing = false;
      await _drainPendingTombstones();
      _onChanged();
    }
  }

  /// Shared reconciliation entry point for realtime batches (41.8) and the
  /// synchronization pipeline. IDs are deduplicated and buffered while a sync
  /// is in flight, then drained by the coordinator that owns the lifecycle.
  Future<void> applyTombstones(Iterable<DriveItemTombstone> tombstones) async {
    for (final tombstone in tombstones) {
      _pendingTombstones[tombstone.id] =
          _mergeTombstone(_pendingTombstones[tombstone.id], tombstone);
    }
    if (_isSyncing) return;
    await _drainPendingTombstones();
    _onInvalidateFavoriteProbe();
    _invalidateProbe();
    _onChanged();
  }

  /// Persists the current items snapshot through the serialized write queue
  /// (F-SC12): the snapshot is captured at call time and every write submitted
  /// later is guaranteed to land after it.
  Future<void> persistDriveCache() {
    final snapshot = List<DriveItem>.from(_driveItems);

    return _cacheWriteQueue.enqueue(
      () => StorageService.saveDriveItems(snapshot),
    );
  }

  void invalidateProbe() => _invalidateProbe();

  /// Drops one deleted item's original and thumbnail from the media cache.
  Future<void> evictMedia(DriveItem? item) async {
    if (item == null) return;
    final cache = MediaCacheService();
    await cache.invalidate(item.content);
    await cache.invalidate(item.contentThumb);
  }

  void clear() {
    _driveItems = [];
    _driveOffset = 0;
    _hasMore = false;
    _isLoadingMore = false;
    _pendingTombstones.clear();
    _serverItemCount = null;
    _invalidateProbe();
  }

  void _invalidateProbe() {
    _probe = null;
    _probeAt = null;
  }

  Future<DriveChangeProbe?> _fetchProbe() async {
    final probe = _probe;
    final at = _probeAt;
    if (probe != null &&
        at != null &&
        DateTime.now().difference(at) < probeTtl) {
      return probe;
    }

    final result = await _repo.fetchChangeProbe();
    final fresh = result.valueOrNull;
    // On error keep serving the cache: an unreachable server must not look like
    // "everything changed" (that would refetch on every tab visit).
    if (fresh == null) return null;

    _probe = fresh;
    _probeAt = DateTime.now();
    return fresh;
  }

  Future<bool> _needsStaleReconciliation() async {
    final lastSync =
        await CacheService.getCheckpoint(CacheService.kDriveLastSuccessfulSync);
    if (!_isStaleSuccessfulSync(lastSync)) return false;

    return _hasPersistedCaches();
  }

  bool _isStaleSuccessfulSync(String? raw) {
    if (raw == null || raw == CacheService.kCheckpointEmpty) return true;
    final lastSync = DateTime.tryParse(raw);
    if (lastSync == null) return true;

    return DateTime.now().toUtc().difference(lastSync.toUtc()) >=
        staleSyncWindow;
  }

  Future<bool> _hasPersistedCaches() async {
    final drive = await StorageService.getDriveItems();
    if (drive.isNotEmpty) return true;
    final (favorites, _, _) = await StorageService.getFavoriteItems();

    return favorites.isNotEmpty;
  }

  Future<void> _recordSuccessfulSync(int epoch) {
    return CacheService.saveCheckpoint(
      CacheService.kDriveLastSuccessfulSync,
      DateTime.now().toUtc().toIso8601String(),
      epoch: epoch,
    );
  }

  Future<DriveChangeProbe?> _reconcileStaleDriveCache() async {
    _invalidateProbe();
    final before = await _fetchProbe();
    if (before == null) return null;

    final activeIds = <int>{};
    var offset = 0;
    while (true) {
      final result = await _repo.fetchActiveDriveItemIds(offset: offset);
      final page = result.valueOrNull;
      if (page == null) {
        await _onResultError(result);
        return null;
      }
      activeIds.addAll(page);
      if (page.length < DriveRepository.drivePageSize) break;
      offset += page.length;
    }

    _invalidateProbe();
    final after = await _fetchProbe();
    if (after == null) return null;
    if (!_probesMatch(before, after)) return null;

    final cachedDrive = await StorageService.getDriveItems();
    final (cachedFavorites, _, _) = await StorageService.getFavoriteItems();
    final localById = <int, DriveItem>{};
    for (final item in cachedDrive) {
      localById[item.id] = item;
    }
    for (final item in cachedFavorites) {
      localById.putIfAbsent(item.id, () => item);
    }

    final staleIds =
        localById.keys.where((id) => !activeIds.contains(id)).toSet();
    if (staleIds.isEmpty) return after;

    final beforeLoaded = _driveItems.length;
    _driveItems =
        _driveItems.where((item) => !staleIds.contains(item.id)).toList();
    final removed = beforeLoaded - _driveItems.length;
    if (removed > 0) {
      _driveOffset -= removed;
      if (_driveOffset < 0) _driveOffset = 0;
    }

    final reconciledDrive =
        cachedDrive.where((item) => !staleIds.contains(item.id)).toList();
    if (reconciledDrive.length != cachedDrive.length) {
      await _cacheWriteQueue.enqueue(
        () => StorageService.saveDriveItems(reconciledDrive),
      );
    }

    final favoritesCacheChanged =
        cachedFavorites.any((item) => staleIds.contains(item.id));
    final favoritesChanged = await _onRemoveFavoriteItems(staleIds);
    if (favoritesChanged || favoritesCacheChanged) {
      await _onPersistFavorites();
    }

    final cache = MediaCacheService();
    for (final id in staleIds) {
      final item = localById[id];
      if (item == null) continue;
      await cache.invalidate(item.content);
      await cache.invalidate(item.contentThumb);
    }

    _onInvalidateFavoriteProbe();

    return after;
  }

  bool _probesMatch(DriveChangeProbe a, DriveChangeProbe b) =>
      a.maxUpdatedAt == b.maxUpdatedAt && a.itemCount == b.itemCount;

  void _mergeDriveItems(List<DriveItem> incoming) {
    final incomingIds = incoming.map((item) => item.id).toSet();
    final kept =
        _driveItems.where((item) => !incomingIds.contains(item.id)).toList();
    _driveItems = [...kept, ...incoming]..sort(compareDriveItems);
  }

  /// Every active change since the checkpoint, read until a short page. A
  /// failed page is reported and aborts the sync without advancing the cursor.
  Future<List<DriveItem>?> _fetchAllActiveChanges() async {
    final changes = <DriveItem>[];
    var offset = 0;
    while (true) {
      final result = await _repo.fetchDriveItemsIncremental(offset: offset);
      final value = result.valueOrNull;
      if (value == null) {
        await _onResultError(result);
        return null;
      }
      changes.addAll(value);
      if (value.length < DriveRepository.drivePageSize) return changes;
      offset += value.length;
    }
  }

  /// Every tombstone since the shared checkpoint, read until a short page. The
  /// repository returns an empty page when no checkpoint exists, so the
  /// retained deletion history is never downloaded on a fresh client.
  Future<List<DriveItemTombstone>?> _fetchAllTombstones() async {
    final tombstones = <DriveItemTombstone>[];
    var offset = 0;
    while (true) {
      final result =
          await _repo.fetchDeletedDriveItemsIncremental(offset: offset);
      final value = result.valueOrNull;
      if (value == null) {
        await _onResultError(result);
        return null;
      }
      tombstones.addAll(value);
      if (value.length < DriveRepository.drivePageSize) return tombstones;
      offset += value.length;
    }
  }

  Future<void> _drainPendingTombstones() async {
    if (_drainingTombstones) return;
    _drainingTombstones = true;
    try {
      while (_pendingTombstones.isNotEmpty) {
        final batch =
            List<DriveItemTombstone>.from(_pendingTombstones.values);
        _pendingTombstones.clear();
        await _reconcileTombstones(batch);
      }
    } finally {
      _drainingTombstones = false;
    }
  }

  DriveItemTombstone _mergeTombstone(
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
  Future<void> _reconcileTombstones(
      Iterable<DriveItemTombstone> tombstones,
      {bool persist = true}) async {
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

    final before = _driveItems.length;
    _driveItems =
        _driveItems.where((item) => !byId.containsKey(item.id)).toList();
    final removed = before - _driveItems.length;
    if (removed > 0) {
      _driveOffset -= removed;
      if (_driveOffset < 0) _driveOffset = 0;
      if (persist) await persistDriveCache();
    }

    final favoritesChanged = await _onRemoveFavoriteItems(byId.keys);
    if (favoritesChanged && persist) await _onPersistFavorites();

    final cache = MediaCacheService();
    for (final key in mediaKeys) {
      await cache.invalidate(key);
    }
  }

  void _updateHasMore({required int pageLength, int? serverCount}) {
    if (pageLength == 0) {
      _hasMore = false;
    } else if (serverCount != null) {
      _hasMore = _driveItems.length < serverCount;
    } else {
      _hasMore = pageLength >= DriveRepository.drivePageSize;
    }
  }

  Future<void> _saveDriveCheckpointFromProbe(
    DriveChangeProbe? probe,
    List<DriveItem> fallbackItems,
    int epoch, {
    List<DriveItemTombstone> tombstones = const [],
  }) async {
    if (probe == null) {
      await saveMaxTimestampCheckpoint(
        checkpointKey: CacheService.kDriveItems,
        timestamps: <String?>[
          ...fallbackItems.map((item) => item.updatedAt),
          ...tombstones.map((tombstone) => tombstone.updatedAt),
        ],
        epoch: epoch,
      );
      return;
    }

    await CacheService.saveCheckpoint(
      CacheService.kDriveItems,
      probe.maxUpdatedAt ?? CacheService.kCheckpointEmpty,
      epoch: epoch,
    );
  }
}
