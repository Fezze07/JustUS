import 'dart:async';

import 'package:justus/all_imports.dart';

/// Owns the drive list's paging, cache persistence and change-probe
/// synchronization. [DriveState] keeps loading flags, selection and messages;
/// this class reports changes through [onChanged], failures through
/// [onResultError] and favorite follow-ups through the callbacks.
class DriveSyncCoordinator {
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
  }) {
    _cache = DriveSyncCache(
      generation: _generation,
      cacheWriteQueue: _cacheWriteQueue,
      driveItems: () => _driveItems,
    );
    _probes = DriveChangeProbeService(
      repo: _repo,
      generation: _generation,
      cache: _cache,
    );
    _pager = DriveSyncPager(
      repo: _repo,
      generation: _generation,
      onResultError: _onResultError,
    );
    _tombstones = DriveTombstoneReconciler(
      generation: _generation,
      driveItems: () => _driveItems,
      find: find,
      replaceItems: (items, offset) => replaceItems(items, offset: offset),
      offset: () => _driveOffset,
      persistDriveCache: ({token}) => persistDriveCache(token: token),
      onRemoveFavoriteItems: _onRemoveFavoriteItems,
      onPersistFavorites: _onPersistFavorites,
    );
    _staleCache = DriveStaleCacheReconciler(
      generation: _generation,
      probes: _probes,
      pager: _pager,
      driveItems: () => _driveItems,
      replaceItems: (items, offset) => replaceItems(items, offset: offset),
      offset: () => _driveOffset,
      persistSnapshot: _cache.persistSnapshot,
      onRemoveFavoriteItems: _onRemoveFavoriteItems,
      onPersistFavorites: _onPersistFavorites,
      onInvalidateFavoriteProbe: _onInvalidateFavoriteProbe,
    );
  }

  /// The probe is one RPC instead of the previous `updated_at` GET + `count()`
  /// HEAD pair, and it is memoized for [probeTtl] because re-entering the
  /// drive/favorites tab re-ran the whole gate on every visit, while a
  /// partner's change is already pushed by realtime.
  static const Duration probeTtl = DriveChangeProbeService.probeTtl;

  static const int maxConsecutiveSyncFailures = 3;

  /// Tombstones are purged after this window, so a device that has not
  /// completed a Drive sync for this long can no longer learn its deletions
  /// from the incremental tombstone read.
  static const Duration staleSyncWindow =
      DriveChangeProbeService.staleSyncWindow;

  final DriveRepository _repo;
  final CacheWriteQueue _cacheWriteQueue;
  final DriveOperationGeneration _generation;
  final void Function() _onChanged;
  final Future<void> Function(ResultWrapper<dynamic> result) _onResultError;
  final void Function(Iterable<DriveItem>) _onApplyFavoriteChanges;
  final Future<bool> Function(Iterable<int> ids) _onRemoveFavoriteItems;
  final Future<void> Function() _onPersistFavorites;
  final void Function() _onInvalidateFavoriteProbe;

  late final DriveChangeProbeService _probes;
  late final DriveSyncPager _pager;
  late final DriveSyncCache _cache;
  late final DriveTombstoneReconciler _tombstones;
  late final DriveStaleCacheReconciler _staleCache;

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
  int? _serverItemCount;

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

  void decrementOffset() {
    if (_driveOffset > 0) _driveOffset--;
  }

  void restore(List<DriveItem> items, int offset) {
    _driveItems = List<DriveItem>.from(items);
    _driveOffset = offset;
  }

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
      await _probes.checkChanges(
        token: token ?? _generation.capture(),
        onServerCount: _updateServerCount,
      ) ==
      DriveChangeOutcome.changed;

  void _updateServerCount(int serverCount) {
    _serverItemCount = serverCount;
    _hasMore = _driveItems.length < serverCount;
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
    if (checkChanges) _probes.invalidate();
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
        final outcome = await _probes.checkChanges(
          token: token,
          onServerCount: _updateServerCount,
        );
        if (!_generation.isCurrent(token)) return;
        if (outcome == DriveChangeOutcome.unchanged) return;
      }
      if (!_generation.isCurrent(token)) return;
      DriveChangeProbe? probe;
      final stale = await _probes.needsStaleReconciliation();
      if (!_generation.isCurrent(token)) return;
      if (stale) {
        probe = await _staleCache.reconcile(token);
        if (probe == null) return;
        if (!_generation.isCurrent(token)) return;
      } else {
        // Same probe as the change gate: on the initial-load path it is
        // memoized, so this costs no extra round trip.
        probe = await _probes.fetch(token);
        if (!_generation.isCurrent(token)) return;
      }
      final serverCount = probe?.itemCount;
      if (serverCount != null) _serverItemCount = serverCount;

      final checkpoint = await CacheService.getCheckpoint(
        CacheService.kDriveItems,
      );
      if (!_generation.isCurrent(token)) return;
      final hasCheckpoint =
          checkpoint != null && checkpoint != CacheService.kCheckpointEmpty;
      final needsFullRefresh = _driveItems.isEmpty || !hasCheckpoint;

      if (needsFullRefresh) {
        await _fullRefresh(
          token: token,
          probe: probe,
          serverCount: serverCount,
          hasCheckpoint: hasCheckpoint,
          effectiveEpoch: effectiveEpoch,
        );
      } else {
        await _incrementalRefresh(
          token: token,
          probe: probe,
          serverCount: serverCount,
          effectiveEpoch: effectiveEpoch,
        );
      }
    } finally {
      if (_generation.isGenerationCurrent(token)) {
        _isSyncing = false;
      }
      if (_generation.isCurrent(token)) {
        await _tombstones.drain(token);
        if (_generation.isCurrent(token)) _onChanged();
      }
    }
  }

  Future<void> _fullRefresh({
    required DriveOperationToken token,
    required DriveChangeProbe? probe,
    required int? serverCount,
    required bool hasCheckpoint,
    required int effectiveEpoch,
  }) async {
    final tombstones = hasCheckpoint
        ? await _pager.fetchAllTombstones(token)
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

    await _tombstones.reconcile(tombstones, persist: false, token: token);
    if (!_generation.isCurrent(token)) return;
    _driveItems = List<DriveItem>.from(value)..sort(compareDriveItems);
    _driveOffset = value.length;
    _updateHasMore(pageLength: value.length, serverCount: serverCount);
    _onApplyFavoriteChanges(value);
    await _cache.persistDriveCache(token: token);
    if (!_generation.isCurrent(token)) return;
    await _onPersistFavorites();
    if (!_generation.isCurrent(token)) return;
    _onInvalidateFavoriteProbe();
    _probes.invalidate();
    await _cache.saveDriveCheckpointFromProbe(
      probe,
      value,
      effectiveEpoch,
      tombstones: tombstones,
      token: token,
    );
    if (!_generation.isCurrent(token)) return;
    await _cache.recordSuccessfulSync(effectiveEpoch, token);
  }

  Future<void> _incrementalRefresh({
    required DriveOperationToken token,
    required DriveChangeProbe? probe,
    required int? serverCount,
    required int effectiveEpoch,
  }) async {
    final changes = await _pager.fetchAllActiveChanges(token);
    if (!_generation.isCurrent(token)) return;
    if (changes == null) return;
    final tombstones = await _pager.fetchAllTombstones(token);
    if (!_generation.isCurrent(token)) return;
    if (tombstones == null) return;

    await _tombstones.reconcile(tombstones, persist: false, token: token);
    if (!_generation.isCurrent(token)) return;
    _mergeDriveItems(changes);
    _onApplyFavoriteChanges(changes);
    await _cache.persistDriveCache(token: token);
    if (!_generation.isCurrent(token)) return;
    await _onPersistFavorites();
    if (!_generation.isCurrent(token)) return;
    _onInvalidateFavoriteProbe();
    _probes.invalidate();
    if (serverCount != null) {
      _hasMore = _driveItems.length < serverCount;
    }
    await _cache.saveDriveCheckpointFromProbe(
      probe,
      changes,
      effectiveEpoch,
      tombstones: tombstones,
      token: token,
    );
    if (!_generation.isCurrent(token)) return;
    await _cache.recordSuccessfulSync(effectiveEpoch, token);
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
      await _cache.persistDriveCache(token: token);
      if (!_generation.isCurrent(token)) return DrivePaginationOutcome.skipped;
      await _onPersistFavorites();
      if (!_generation.isCurrent(token)) return DrivePaginationOutcome.skipped;
      _onInvalidateFavoriteProbe();
      _probes.invalidate();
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
    _tombstones.buffer(tombstones);
    if (_isSyncing) return;
    await _tombstones.drain(token);
    if (!_generation.isCurrent(token)) return;
    _onInvalidateFavoriteProbe();
    _probes.invalidate();
    _onChanged();
  }

  /// Persists the current items snapshot through the serialized write queue
  /// (F-SC12): the snapshot is captured at call time and every write submitted
  /// later is guaranteed to land after it.
  Future<void> persistDriveCache({DriveOperationToken? token}) =>
      _cache.persistDriveCache(token: token);

  void invalidateProbe() => _probes.invalidate();

  /// Drops one deleted item's original and thumbnail from the media cache.
  Future<void> evictMedia(DriveItem? item, {DriveOperationToken? token}) =>
      _cache.evictMedia(item, token: token);

  void clear() {
    _driveItems = [];
    _driveOffset = 0;
    _hasMore = false;
    _isLoadingMore = false;
    _isSyncing = false;
    _tombstones.clear();
    _serverItemCount = null;
    _syncRequested = false;
    _pendingChangeCheck = false;
    _pendingEpoch = null;
    _pendingToken = null;
    _probes.invalidate();
  }

  void _mergeDriveItems(List<DriveItem> incoming) {
    final incomingIds = incoming.map((item) => item.id).toSet();
    final kept = _driveItems
        .where((item) => !incomingIds.contains(item.id))
        .toList();
    _driveItems = [...kept, ...incoming]..sort(compareDriveItems);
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
}
