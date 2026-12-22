import 'dart:async';

import 'package:justus/all_imports.dart';

enum DrivePaginationOutcome { loaded, failed, skipped }

enum _DriveChangeOutcome { changed, unchanged, undetermined }

/// Owns the drive list's paging, cache persistence and change-probe
/// synchronization.
///
/// The UI-facing [DriveState] keeps the loading flags, selection, messages and
/// listener notifications: this class reports state changes through
/// [onChanged], result failures through [onResultError] and the favorite-list
/// follow-up through the three favorite callbacks.
class DriveSyncCoordinator with CheckpointMixin {
  DriveSyncCoordinator({
    required this._repo,
    required this._cacheWriteQueue,
    required this._generation,
    required this._onChanged,
    required this._onResultError,
    required this._onApplyFavoriteChanges,
    required this._onRemoveFavoriteItems,
    required this._onPersistFavorites,
    required this._onInvalidateFavoriteProbe,
  });

  /// The probe is one RPC instead of the previous `updated_at` GET + `count()`
  /// HEAD pair, and it is memoized for [probeTtl] because re-entering the
  /// drive/favorites tab re-ran the whole gate on every visit, while a
  /// partner's change is already pushed by realtime.
  static const Duration probeTtl = Duration(seconds: 10);

  static const int maxConsecutiveSyncFailures = 3;

  /// Tombstones are purged after this window, so a device that has not
  /// completed a Drive sync for this long can no longer learn its deletions
  /// from the incremental tombstone read.
  static const Duration staleSyncWindow = Duration(days: 90);

  final DriveRepository _repo;
  final CacheWriteQueue _cacheWriteQueue;
  final DriveOperationGeneration _generation;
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
  Future<void>? _activeSync;
  bool _syncRequested = false;
  bool _pendingChangeCheck = false;
  int? _pendingEpoch;
  DriveOperationToken? _pendingToken;
  final Map<int, DriveItemTombstone> _pendingTombstones = {};
  bool _drainingTombstones = false;
  int? _serverItemCount;

  DriveChangeProbe? _probe;
  DateTime? _probeAt;
  int? _probePartnershipId;

  List<DriveItem> get items => _driveItems;
  int get offset => _driveOffset;
  bool get hasMore => _hasMore;
  bool get isLoadingMore => _isLoadingMore;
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
  Future<void> loadFromCache({DriveOperationToken? token}) async {
    final operation = token ?? _generation.capture();
    final cached = await StorageService.getDriveItems();
    if (!_generation.isCurrent(operation)) return;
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
  Future<bool> hasChanges({DriveOperationToken? token}) async =>
      await _checkChanges(token ?? _generation.capture()) ==
      _DriveChangeOutcome.changed;

  Future<_DriveChangeOutcome> _checkChanges(DriveOperationToken token) async {
    if (!_generation.isCurrent(token)) return _DriveChangeOutcome.unchanged;
    final epoch = CacheService.checkpointEpoch;
    final probe = await _fetchProbe(token);
    if (!_generation.isCurrent(token)) return _DriveChangeOutcome.unchanged;
    if (probe == null) return _DriveChangeOutcome.undetermined;

    final serverCount = probe.itemCount;
    if (serverCount != null) {
      _serverItemCount = serverCount;
      _hasMore = _driveItems.length < serverCount;
    }

    final lastSync =
        await CacheService.getCheckpoint(CacheService.kDriveLastSuccessfulSync);
    if (!_generation.isCurrent(token)) return _DriveChangeOutcome.unchanged;
    final staleSync = _isStaleSuccessfulSync(lastSync);
    if (staleSync) {
      final hasCaches = await _hasPersistedCaches();
      if (!_generation.isCurrent(token)) return _DriveChangeOutcome.unchanged;
      if (hasCaches) return _DriveChangeOutcome.changed;
    }

    final serverMax = probe.maxUpdatedAt;
    // An empty server has nothing to load, and its EMPTY checkpoint must not
    // force a refetch on every visit.
    if (serverMax == null) {
      if (!staleSync) await _recordSuccessfulSync(epoch, token);
      return _DriveChangeOutcome.unchanged;
    }

    final checkpoint =
        await CacheService.getCheckpoint(CacheService.kDriveItems);
    if (!_generation.isCurrent(token)) return _DriveChangeOutcome.unchanged;
    if (checkpoint == null || checkpoint == CacheService.kCheckpointEmpty) {
      return _DriveChangeOutcome.changed;
    }

    final serverDate = DateTime.tryParse(serverMax);
    final checkpointDate = DateTime.tryParse(checkpoint);
    final changed = serverDate != null &&
        checkpointDate != null &&
        serverDate.isAfter(checkpointDate);
    if (!changed && !staleSync) await _recordSuccessfulSync(epoch, token);

    return _generation.isCurrent(token) && changed
        ? _DriveChangeOutcome.changed
        : _DriveChangeOutcome.unchanged;
  }

  /// Incremental sync: fetch every changed active page and every tombstone page
  /// since the shared checkpoint, reconcile the tombstones, persist, and only
  /// then advance the checkpoint. Without a usable checkpoint the first active
  /// page is reloaded so the initial load establishes the cursor without
  /// downloading the retained tombstone history.
  Future<void> sync({int? epoch}) =>
      _requestSync(epoch: epoch, checkChanges: false);

  /// Re-checks the change probe and runs [sync] only when the server reports a
  /// change. Realtime events invalidate the memoized probe first so a burst
  /// never reuses a probe result that predates it.
  Future<void> syncIfChanged({int? epoch}) =>
      _requestSync(epoch: epoch, checkChanges: true);

  Future<void> waitForSync() async {
    final active = _activeSync;
    if (active != null) await active;
  }

  Future<void> _requestSync({int? epoch, required bool checkChanges}) {
    if (checkChanges) _invalidateProbe();
    _syncRequested = true;
    _pendingChangeCheck = _pendingChangeCheck || checkChanges;
    _pendingEpoch ??= epoch;
    _pendingToken = _generation.capture();
    final active = _activeSync;
    if (active != null) return active;

    final future = _drainSyncRequests();
    _activeSync = future;
    return future;
  }

  Future<void> _drainSyncRequests() async {
    Object? firstError;
    StackTrace? firstStackTrace;
    var consecutiveFailures = 0;
    try {
      while (_syncRequested) {
        final checkChanges = _pendingChangeCheck;
        final epoch = _pendingEpoch;
        final token = _pendingToken;
        _syncRequested = false;
        _pendingChangeCheck = false;
        _pendingEpoch = null;
        _pendingToken = null;
        if (token == null || !_generation.isCurrent(token)) continue;
        try {
          await _syncOnce(
            token: token,
            epoch: epoch,
            checkChanges: checkChanges,
          );
          consecutiveFailures = 0;
        } catch (error, stackTrace) {
          firstError ??= error;
          firstStackTrace ??= stackTrace;
          consecutiveFailures++;
          if (consecutiveFailures >= maxConsecutiveSyncFailures) {
            _syncRequested = false;
            _pendingChangeCheck = false;
            _pendingEpoch = null;
            _pendingToken = null;
            break;
          }
        }
      }
      final error = firstError;
      if (error != null) {
        Error.throwWithStackTrace(error, firstStackTrace!);
      }
    } finally {
      _activeSync = null;
    }
  }

  Future<void> _syncOnce({
    required DriveOperationToken token,
    int? epoch,
    required bool checkChanges,
  }) async {
    _isSyncing = true;
    final effectiveEpoch = epoch ?? CacheService.checkpointEpoch;

    try {
      if (checkChanges) {
        final outcome = await _checkChanges(token);
        if (!_generation.isCurrent(token)) return;
        if (outcome == _DriveChangeOutcome.unchanged) return;
      }
      if (!_generation.isCurrent(token)) return;
      DriveChangeProbe? probe;
      final stale = await _needsStaleReconciliation();
      if (!_generation.isCurrent(token)) return;
      if (stale) {
        probe = await _reconcileStaleDriveCache(token);
        if (probe == null) return;
        if (!_generation.isCurrent(token)) return;
      } else {
        // Same probe as the change gate: on the initial-load path it is
        // memoized, so this costs no extra round trip.
        probe = await _fetchProbe(token);
        if (!_generation.isCurrent(token)) return;
      }
      final serverCount = probe?.itemCount;
      if (serverCount != null) _serverItemCount = serverCount;

      final checkpoint =
          await CacheService.getCheckpoint(CacheService.kDriveItems);
      if (!_generation.isCurrent(token)) return;
      final hasCheckpoint = checkpoint != null &&
          checkpoint != CacheService.kCheckpointEmpty;
      final needsFullRefresh = _driveItems.isEmpty || !hasCheckpoint;

      if (needsFullRefresh) {
        final tombstones = hasCheckpoint
            ? await _fetchAllTombstones(token)
            : const <DriveItemTombstone>[];
        if (!_generation.isCurrent(token)) return;
        if (tombstones == null) return;

        final result = await _repo.fetchDriveItems();
        if (!_generation.isCurrent(token)) return;
        final value = result.valueOrNull;
        if (value == null) {
          await _onResultError(result);
          return;
        }

        await _reconcileTombstones(tombstones, persist: false, token: token);
        if (!_generation.isCurrent(token)) return;
        _driveItems = List<DriveItem>.from(value)..sort(compareDriveItems);
        _driveOffset = value.length;
        _updateHasMore(pageLength: value.length, serverCount: serverCount);
        _onApplyFavoriteChanges(value);
        await persistDriveCache(token: token);
        if (!_generation.isCurrent(token)) return;
        await _onPersistFavorites();
        if (!_generation.isCurrent(token)) return;
        _onInvalidateFavoriteProbe();
        _invalidateProbe();
        await _saveDriveCheckpointFromProbe(
          probe,
          value,
          effectiveEpoch,
          tombstones: tombstones,
          token: token,
        );
        if (!_generation.isCurrent(token)) return;
        await _recordSuccessfulSync(effectiveEpoch, token);
        return;
      }

      final changes = await _fetchAllActiveChanges(token);
      if (!_generation.isCurrent(token)) return;
      if (changes == null) return;
      final tombstones = await _fetchAllTombstones(token);
      if (!_generation.isCurrent(token)) return;
      if (tombstones == null) return;

      await _reconcileTombstones(tombstones, persist: false, token: token);
      if (!_generation.isCurrent(token)) return;
      _mergeDriveItems(changes);
      _onApplyFavoriteChanges(changes);
      await persistDriveCache(token: token);
      if (!_generation.isCurrent(token)) return;
      await _onPersistFavorites();
      if (!_generation.isCurrent(token)) return;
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
        token: token,
      );
      if (!_generation.isCurrent(token)) return;
      await _recordSuccessfulSync(effectiveEpoch, token);
    } finally {
      if (_generation.isGenerationCurrent(token)) {
        _isSyncing = false;
      }
      if (_generation.isCurrent(token)) {
        await _drainPendingTombstones(token);
        if (_generation.isCurrent(token)) _onChanged();
      }
    }
  }

  Future<DrivePaginationOutcome> loadMore() async {
    final token = _generation.capture();
    if (_isLoadingMore || !_hasMore) return DrivePaginationOutcome.skipped;
    _isLoadingMore = true;
    _onChanged();

    try {
      final serverCount = _serverItemCount;
      final result = await _repo.fetchDriveItems(offset: _driveOffset);
      if (!_generation.isCurrent(token)) return DrivePaginationOutcome.skipped;
      final value = result.valueOrNull;
      if (value == null) {
        await _onResultError(result);
        return DrivePaginationOutcome.failed;
      }

      _mergeDriveItems(value);
      _driveOffset += value.length;
      _updateHasMore(pageLength: value.length, serverCount: serverCount);
      _onApplyFavoriteChanges(value);
      await persistDriveCache(token: token);
      if (!_generation.isCurrent(token)) return DrivePaginationOutcome.skipped;
      await _onPersistFavorites();
      if (!_generation.isCurrent(token)) return DrivePaginationOutcome.skipped;
      _onInvalidateFavoriteProbe();
      _invalidateProbe();
      _onChanged();
      return DrivePaginationOutcome.loaded;
    } finally {
      if (_generation.isGenerationCurrent(token)) {
        _isLoadingMore = false;
        _onChanged();
      }
    }
  }

  /// Shared reconciliation entry point for realtime batches (41.8) and the
  /// synchronization pipeline. IDs are deduplicated and buffered while a sync
  /// is in flight, then drained by the coordinator that owns the lifecycle.
  Future<void> applyTombstones(Iterable<DriveItemTombstone> tombstones) async {
    final token = _generation.capture();
    for (final tombstone in tombstones) {
      _pendingTombstones[tombstone.id] =
          _mergeTombstone(_pendingTombstones[tombstone.id], tombstone);
    }
    if (_isSyncing) return;
    await _drainPendingTombstones(token);
    if (!_generation.isCurrent(token)) return;
    _onInvalidateFavoriteProbe();
    _invalidateProbe();
    _onChanged();
  }

  bool _canPersist(DriveOperationToken token) =>
      _generation.isCurrent(token);

  Future<void> _persistDriveSnapshot(
    List<DriveItem> snapshot,
    DriveOperationToken token,
  ) {
    if (!_canPersist(token)) return Future.value();

    return _cacheWriteQueue.enqueue(() async {
      if (!_canPersist(token)) return;
      await StorageService.saveDriveItems(snapshot);
    });
  }

  /// Persists the current items snapshot through the serialized write queue
  /// (F-SC12): the snapshot is captured at call time and every write submitted
  /// later is guaranteed to land after it.
  Future<void> persistDriveCache({DriveOperationToken? token}) {
    final operation = token ?? _generation.capture();
    final snapshot = List<DriveItem>.from(_driveItems);

    return _persistDriveSnapshot(snapshot, operation);
  }

  void invalidateProbe() => _invalidateProbe();

  /// Drops one deleted item's original and thumbnail from the media cache.
  Future<void> evictMedia(
    DriveItem? item, {
    DriveOperationToken? token,
  }) async {
    if (item == null) return;
    final operation = token ?? _generation.capture();
    if (!_canPersist(operation)) return;
    final cache = MediaCacheService();
    await cache.invalidate(item.content);
    if (!_canPersist(operation)) return;
    await cache.invalidate(item.contentThumb);
  }

  void clear() {
    _driveItems = [];
    _driveOffset = 0;
    _hasMore = false;
    _isLoadingMore = false;
    _isSyncing = false;
    _pendingTombstones.clear();
    _serverItemCount = null;
    _syncRequested = false;
    _pendingChangeCheck = false;
    _pendingEpoch = null;
    _pendingToken = null;
    _invalidateProbe();
  }

  void _invalidateProbe() {
    _probe = null;
    _probeAt = null;
    _probePartnershipId = null;
  }

  Future<DriveChangeProbe?> _fetchProbe(DriveOperationToken token) async {
    if (!_generation.isCurrent(token)) return null;
    final probe = _probe;
    final at = _probeAt;
    if (probe != null &&
        at != null &&
        _probePartnershipId == token.partnershipId &&
        DateTime.now().difference(at) < probeTtl) {
      return probe;
    }

    final result = await _repo.fetchChangeProbe();
    if (!_generation.isCurrent(token)) return null;
    final fresh = result.valueOrNull;
    // On error keep serving the cache: an unreachable server must not look like
    // "everything changed" (that would refetch on every tab visit).
    if (fresh == null) return null;

    _probe = fresh;
    _probeAt = DateTime.now();
    _probePartnershipId = token.partnershipId;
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

  Future<void> _recordSuccessfulSync(
    int epoch,
    DriveOperationToken token,
  ) {
    if (!_canPersist(token)) return Future.value();
    return CacheService.saveCheckpoint(
      CacheService.kDriveLastSuccessfulSync,
      DateTime.now().toUtc().toIso8601String(),
      epoch: epoch,
    );
  }

  Future<DriveChangeProbe?> _reconcileStaleDriveCache(
    DriveOperationToken token,
  ) async {
    if (!_generation.isCurrent(token)) return null;
    _invalidateProbe();
    final before = await _fetchProbe(token);
    if (!_generation.isCurrent(token)) return null;
    if (before == null) return null;

    final activeIds = <int>{};
    var offset = 0;
    while (true) {
      final result = await _repo.fetchActiveDriveItemIds(offset: offset);
      if (!_generation.isCurrent(token)) return null;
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
    final after = await _fetchProbe(token);
    if (!_generation.isCurrent(token)) return null;
    if (after == null) return null;
    if (!_probesMatch(before, after)) return null;

    final cachedDrive = await StorageService.getDriveItems();
    if (!_generation.isCurrent(token)) return null;
    final (cachedFavorites, _, _) = await StorageService.getFavoriteItems();
    if (!_generation.isCurrent(token)) return null;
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
      await _persistDriveSnapshot(reconciledDrive, token);
      if (!_generation.isCurrent(token)) return null;
    }

    final favoritesCacheChanged =
        cachedFavorites.any((item) => staleIds.contains(item.id));
    if (!_generation.isCurrent(token)) return null;
    final favoritesChanged = await _onRemoveFavoriteItems(staleIds);
    if (!_generation.isCurrent(token)) return null;
    if (favoritesChanged || favoritesCacheChanged) {
      await _onPersistFavorites();
      if (!_generation.isCurrent(token)) return null;
    }

    final cache = MediaCacheService();
    for (final id in staleIds) {
      if (!_generation.isCurrent(token)) return null;
      final item = localById[id];
      if (item == null) continue;
      await cache.invalidate(item.content);
      await cache.invalidate(item.contentThumb);
    }

    if (!_generation.isCurrent(token)) return null;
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
  Future<List<DriveItem>?> _fetchAllActiveChanges(
    DriveOperationToken token,
  ) async {
    final changes = <DriveItem>[];
    var offset = 0;
    while (true) {
      final result = await _repo.fetchDriveItemsIncremental(offset: offset);
      if (!_generation.isCurrent(token)) return null;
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
  Future<List<DriveItemTombstone>?> _fetchAllTombstones(
    DriveOperationToken token,
  ) async {
    final tombstones = <DriveItemTombstone>[];
    var offset = 0;
    while (true) {
      final result =
          await _repo.fetchDeletedDriveItemsIncremental(offset: offset);
      if (!_generation.isCurrent(token)) return null;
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

  Future<void> _drainPendingTombstones(DriveOperationToken token) async {
    if (_drainingTombstones) return;
    _drainingTombstones = true;
    try {
      while (_pendingTombstones.isNotEmpty) {
        if (!_generation.isCurrent(token)) return;
        final batch =
            List<DriveItemTombstone>.from(_pendingTombstones.values);
        _pendingTombstones.clear();
        await _reconcileTombstones(batch, token: token);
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
      {bool persist = true,
      required DriveOperationToken token}) async {
    if (!_generation.isCurrent(token)) return;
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
      if (persist) {
        await persistDriveCache(token: token);
        if (!_generation.isCurrent(token)) return;
      }
    }

    final favoritesChanged = await _onRemoveFavoriteItems(byId.keys);
    if (!_generation.isCurrent(token)) return;
    if (favoritesChanged && persist) {
      await _onPersistFavorites();
      if (!_generation.isCurrent(token)) return;
    }

    final cache = MediaCacheService();
    for (final key in mediaKeys) {
      if (!_generation.isCurrent(token)) return;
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
    required DriveOperationToken token,
  }) async {
    if (!_canPersist(token)) return;
    if (probe == null) {
      final existing =
          await CacheService.getCheckpoint(CacheService.kDriveItems);
      if (!_canPersist(token)) return;
      await saveMaxTimestampCheckpoint(
        checkpointKey: CacheService.kDriveItems,
        timestamps: <String?>[
          existing,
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
