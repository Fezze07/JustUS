import 'dart:async';

import 'package:justus/all_imports.dart';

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
    required Future<void> Function() onPersistFavorites,
    required void Function() onInvalidateFavoriteProbe,
  })  : _repo = repo,
        _cacheWriteQueue = cacheWriteQueue,
        _onChanged = onChanged,
        _onResultError = onResultError,
        _onApplyFavoriteChanges = onApplyFavoriteChanges,
        _onPersistFavorites = onPersistFavorites,
        _onInvalidateFavoriteProbe = onInvalidateFavoriteProbe;

  static const int _maxIncrementalPages = 10;

  /// The probe is one RPC instead of the previous `updated_at` GET + `count()`
  /// HEAD pair, and it is memoized for [probeTtl] because re-entering the
  /// drive/favorites tab re-ran the whole gate on every visit, while a
  /// partner's change is already pushed by realtime.
  static const Duration probeTtl = Duration(seconds: 10);

  final DriveRepository _repo;
  final CacheWriteQueue _cacheWriteQueue;
  final void Function() _onChanged;
  final Future<void> Function(ResultWrapper<dynamic> result) _onResultError;
  final void Function(Iterable<DriveItem>) _onApplyFavoriteChanges;
  final Future<void> Function() _onPersistFavorites;
  final void Function() _onInvalidateFavoriteProbe;

  List<DriveItem> _driveItems = [];
  int _driveOffset = 0;
  bool _hasMore = false;
  bool _isLoadingMore = false;
  bool _isSyncing = false;
  bool _pendingFullRefresh = false;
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
  /// The probe's `updated_at` cursor catches inserts/updates; its row count
  /// catches deletions, which the cursor cannot see (F-SC7). A loaded page is
  /// smaller than the server total by design, so only a drop below the loaded
  /// count or the previously known server total is a deletion.
  Future<bool> hasChanges() async {
    final probe = await _fetchProbe();
    if (probe == null) return false;

    final checkpoint =
        await CacheService.getCheckpoint(CacheService.kDriveItems);
    final serverCount = probe.itemCount;
    final previousServerCount = _serverItemCount;
    if (serverCount != null) _serverItemCount = serverCount;

    final loadedExceedsServer = serverCount != null &&
        _driveItems.isNotEmpty &&
        serverCount < _driveItems.length;
    final serverCountDropped = serverCount != null &&
        previousServerCount != null &&
        serverCount < previousServerCount;
    if (loadedExceedsServer || serverCountDropped) {
      _pendingFullRefresh = true;
    }
    if (serverCount != null) {
      _hasMore = _driveItems.length < serverCount;
    }

    final serverMax = probe.maxUpdatedAt;
    // An empty server has nothing to load, and its EMPTY checkpoint must not
    // force a refetch on every visit.
    if (serverMax == null) return _pendingFullRefresh;

    if (checkpoint == null || checkpoint == CacheService.kCheckpointEmpty) {
      return true;
    }

    final serverDate = DateTime.tryParse(serverMax);
    final checkpointDate = DateTime.tryParse(checkpoint);
    if (serverDate != null &&
        checkpointDate != null &&
        serverDate.isAfter(checkpointDate)) {
      return true;
    }

    return _pendingFullRefresh;
  }

  /// Incremental sync: only fetch records with updated_at >= the checkpoint,
  /// falling back to a replacing full refresh when a deletion or the page cap
  /// makes an incremental merge insufficient.
  Future<void> sync({int? epoch}) async {
    if (_isSyncing) return;
    _isSyncing = true;
    final effectiveEpoch = epoch ?? CacheService.checkpointEpoch;

    try {
      // Same probe as the change gate: on the initial-load path it is memoized,
      // so the deletion check costs no extra round trip.
      final probe = await _fetchProbe();
      final serverCount = probe?.itemCount;
      final previousServerCount = _serverItemCount;
      if (serverCount != null) _serverItemCount = serverCount;

      final serverCountDropped = serverCount != null &&
          previousServerCount != null &&
          serverCount < previousServerCount;
      final loadedExceedsServer = serverCount != null &&
          _driveItems.isNotEmpty &&
          serverCount < _driveItems.length;
      var needsFullRefresh = _driveItems.isEmpty ||
          _pendingFullRefresh ||
          serverCountDropped ||
          loadedExceedsServer;
      var incrementalCapReached = false;
      _pendingFullRefresh = false;

      if (!needsFullRefresh) {
        final changes = <DriveItem>[];
        var offset = 0;

        for (var page = 0; page < _maxIncrementalPages; page++) {
          final incremental =
              await _repo.fetchDriveItemsIncremental(offset: offset);
          final value = incremental.valueOrNull;
          if (value == null) {
            await _onResultError(incremental);
            return;
          }

          changes.addAll(value);
          if (value.length < DriveRepository.drivePageSize) {
            if (changes.isNotEmpty) {
              _mergeDriveItems(changes);
              _onApplyFavoriteChanges(changes);
              await persistDriveCache();
              await _onPersistFavorites();
              _onInvalidateFavoriteProbe();
              _invalidateProbe();

              await saveMaxTimestampCheckpointFromItems(
                checkpointKey: CacheService.kDriveItems,
                items: changes,
                timestampField: (item) => (item as DriveItem).updatedAt,
                epoch: effectiveEpoch,
              );
            } else if (await CacheService.getCheckpoint(
                    CacheService.kDriveItems) ==
                null) {
              await CacheService.saveCheckpoint(
                CacheService.kDriveItems,
                DateTime.now().toUtc().toIso8601String(),
                epoch: effectiveEpoch,
              );
            }

            if (serverCount != null) {
              _hasMore = _driveItems.length < serverCount;
            }
            return;
          }

          offset += value.length;
        }

        // Do not advance the checkpoint: the cap means some changed rows were
        // not observed. Page one refreshes the visible gallery while a later
        // sync safely retries from the previous cursor.
        incrementalCapReached = true;
        needsFullRefresh = true;
      }

      final result = await _repo.fetchDriveItems();
      final value = result.valueOrNull;
      if (value == null) {
        await _onResultError(result);
        return;
      }

      final previousItems = snapshot();
      _driveItems = List<DriveItem>.from(value)..sort(compareDriveItems);
      _driveOffset = value.length;
      _updateHasMore(pageLength: value.length, serverCount: serverCount);
      _onApplyFavoriteChanges(value);
      await _evictDeletedMedia(previousItems, value);
      await persistDriveCache();
      await _onPersistFavorites();
      _onInvalidateFavoriteProbe();
      _invalidateProbe();
      if (!incrementalCapReached) {
        await _saveDriveCheckpointFromProbe(probe, value, effectiveEpoch);
      }
    } finally {
      _isSyncing = false;
      _onChanged();
    }
  }

  Future<void> loadMore() async {
    if (_isLoadingMore || !_hasMore) return;
    _isLoadingMore = true;
    _onChanged();

    try {
      final serverCount = _serverItemCount;
      final result = await _repo.fetchDriveItems(offset: _driveOffset);
      final value = result.valueOrNull;
      if (value == null) {
        await _onResultError(result);
        return;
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
    } finally {
      _isLoadingMore = false;
      _onChanged();
    }
  }

  /// Full refetch used by realtime events and polling.
  Future<void> refreshFromRealtime() async {
    if (_isSyncing) return;
    _isSyncing = true;
    final epoch = CacheService.checkpointEpoch;

    try {
      final probe = await _fetchProbe();
      final serverCount = probe?.itemCount;
      if (serverCount != null) _serverItemCount = serverCount;

      final result = await _repo.fetchDriveItems();
      final value = result.valueOrNull;
      if (value == null) {
        await _onResultError(result);
        return;
      }

      final previousItems = snapshot();
      _driveItems = List<DriveItem>.from(value)..sort(compareDriveItems);
      _driveOffset = value.length;
      _updateHasMore(pageLength: value.length, serverCount: serverCount);
      _onApplyFavoriteChanges(value);
      await _evictDeletedMedia(previousItems, value);
      await persistDriveCache();
      await _onPersistFavorites();
      _onInvalidateFavoriteProbe();
      _invalidateProbe();
      await _saveDriveCheckpointFromProbe(probe, value, epoch);
    } finally {
      _isSyncing = false;
      _onChanged();
    }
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
    _pendingFullRefresh = false;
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

  void _mergeDriveItems(List<DriveItem> incoming) {
    final incomingIds = incoming.map((item) => item.id).toSet();
    final kept =
        _driveItems.where((item) => !incomingIds.contains(item.id)).toList();
    _driveItems = [...kept, ...incoming]..sort(compareDriveItems);
  }

  /// Evicts media for previously loaded items that a full refresh no longer
  /// contains. The refresh only fetched its first page, so a complete id scan
  /// runs before anything is treated as deleted (37.4).
  Future<void> _evictDeletedMedia(
      Iterable<DriveItem> previousItems, List<DriveItem> firstPage) async {
    final firstPageIds = firstPage.map((item) => item.id).toSet();
    final notOnFirstPage =
        previousItems.where((item) => !firstPageIds.contains(item.id)).toList();
    if (notOnFirstPage.isEmpty) return;

    final ids = await _fetchAllDriveItemIds(firstPage);
    if (ids == null) return;
    for (final item in notOnFirstPage) {
      if (!ids.contains(item.id)) await evictMedia(item);
    }
  }

  /// Every item id on the server, paging past [firstPage]. Returns `null` when
  /// a page fails, so eviction is skipped rather than guessed.
  Future<Set<int>?> _fetchAllDriveItemIds(List<DriveItem> firstPage) async {
    final ids = firstPage.map((item) => item.id).toSet();
    var page = firstPage;
    var offset = firstPage.length;
    while (page.length >= DriveRepository.drivePageSize) {
      final result = await _repo.fetchDriveItems(offset: offset);
      final value = result.valueOrNull;
      if (value == null) return null;
      ids.addAll(value.map((item) => item.id));
      page = value;
      offset += value.length;
    }
    return ids;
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
    int epoch,
  ) async {
    if (probe == null) {
      await saveMaxTimestampCheckpointFromItems(
        checkpointKey: CacheService.kDriveItems,
        items: fallbackItems,
        timestampField: (item) => (item as DriveItem).updatedAt,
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
