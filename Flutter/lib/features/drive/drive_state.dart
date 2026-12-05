// =============================================================================
// DriveState - Drive/Gallery screen state management
// Uses Supabase incremental sync + Cloudflare R2 signed-URL upload
// =============================================================================

import 'package:justus/all_imports.dart';

class DriveState extends BaseState with CheckpointMixin {
  static const int _maxIncrementalPages = 10;

  DriveState({DriveRepository? repository})
      : _repo = repository ?? DriveRepository();

  final DriveRepository _repo;

  List<DriveItem> _driveItems = [];
  int _driveOffset = 0;
  bool _hasMore = false;
  bool _isLoadingMore = false;
  int? _selectedItemId;
  bool _isUploading = false;
  bool _isSyncing = false;
  List<DriveItem> _favoriteItems = [];
  int _favoriteOffset = 0;
  bool _hasMoreFavorites = false;
  bool _isLoadingMoreFavorites = false;
  bool _favoritesLoaded = false;
  bool _pendingFullRefresh = false;
  int? _serverItemCount;
  final CacheWriteQueue _cacheWriteQueue = CacheWriteQueue();
  final Map<int, String> _myReactionEmoji = {};

  List<DriveItem> get driveItems => _driveItems;
  bool get hasMore => _hasMore;
  bool get isLoadingMore => _isLoadingMore;
  DriveItem? get singleItem {
    final id = _selectedItemId;
    if (id == null) return null;
    for (final item in _driveItems) {
      if (item.id == id) return item;
    }
    for (final item in _favoriteItems) {
      if (item.id == id) return item;
    }
    return null;
  }

  bool get isUploading => _isUploading;
  List<DriveItem> get favoriteItems => _favoriteItems;
  bool get hasMoreFavorites => _hasMoreFavorites;
  bool get isLoadingMoreFavorites => _isLoadingMoreFavorites;

  int _compareDriveItems(DriveItem a, DriveItem b) {
    final byCreated = b.createdAt.compareTo(a.createdAt);
    return byCreated != 0 ? byCreated : b.id.compareTo(a.id);
  }

  void _mergeDriveItems(List<DriveItem> incoming) {
    final incomingIds = incoming.map((item) => item.id).toSet();
    final kept =
        _driveItems.where((item) => !incomingIds.contains(item.id)).toList();
    _driveItems = [...kept, ...incoming]..sort(_compareDriveItems);
  }

  void _applyToFavorites(Iterable<DriveItem> changed) {
    if (_favoriteItems.isEmpty) return;

    final before = _favoriteItems.length;
    final byId = {for (final item in changed) item.id: item};
    _favoriteItems = _favoriteItems
        .map((item) => byId[item.id] ?? item)
        .where((item) => item.isFavorite == 1)
        .toList()
      ..sort(_compareDriveItems);

    // Removed rows shrink the server-side page window: keep the next offset
    // aligned so a later page does not skip a favorite.
    final removed = before - _favoriteItems.length;
    if (removed > 0) {
      _favoriteOffset -= removed;
      if (_favoriteOffset < 0) _favoriteOffset = 0;
    }
  }

  void _addFavorite(DriveItem item) {
    if (_favoriteItems.any((favorite) => favorite.id == item.id)) {
      _applyToFavorites([item]);
      return;
    }

    final withinLoadedWindow = !_favoritesLoaded ||
        !_hasMoreFavorites ||
        _favoriteItems.isEmpty ||
        _compareDriveItems(item, _favoriteItems.last) <= 0;
    if (!withinLoadedWindow) return;

    _favoriteItems = [..._favoriteItems, item]..sort(_compareDriveItems);
    if (_favoritesLoaded) _favoriteOffset = _favoriteItems.length;
  }

  void _removeFavorite(int itemId) {
    final before = _favoriteItems.length;
    _favoriteItems = _favoriteItems.where((item) => item.id != itemId).toList();
    if (_favoriteItems.length < before && _favoriteOffset > 0) {
      _favoriteOffset--;
    }
  }

  DriveItem? _findItem(int id) {
    for (final item in _driveItems) {
      if (item.id == id) return item;
    }
    for (final item in _favoriteItems) {
      if (item.id == id) return item;
    }
    return null;
  }

  /// Drops one deleted item's original and thumbnail from the media cache.
  Future<void> _evictMedia(DriveItem? item) async {
    if (item == null) return;
    final cache = MediaCacheService();
    await cache.invalidate(item.content);
    await cache.invalidate(item.contentThumb);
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
      if (!ids.contains(item.id)) await _evictMedia(item);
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

  /// Persists the current `_driveItems` snapshot through the serialized write
  /// queue (F-SC12): the snapshot is captured at call time and every write
  /// submitted later is guaranteed to land after it, so a concurrent sync can
  /// never let an older snapshot clobber a newer mutation.
  Future<void> _persistDriveCache() {
    final snapshot = List<DriveItem>.from(_driveItems);

    return _cacheWriteQueue.enqueue(
      () => StorageService.saveDriveItems(snapshot),
    );
  }

  Future<void> _persistFavoritesCache() {
    final snapshot = List<DriveItem>.from(_favoriteItems);
    final hasMore = _hasMoreFavorites;

    return _cacheWriteQueue.enqueue(
      () => StorageService.saveFavoriteItems(snapshot, hasMore),
    );
  }

  Future<void> _loadFavoritesFromCache() async {
    if (_favoritesLoaded) return;
    final (items, hasMore, cached) = await StorageService.getFavoriteItems();
    if (!cached) return;
    _favoriteItems = List<DriveItem>.from(items)..sort(_compareDriveItems);
    _favoriteOffset = items.length;
    _hasMoreFavorites = hasMore;
    _favoritesLoaded = true;
  }

  // ---------------------------------------------------------------------------
  // Initial load: show cache instantly, then run incremental sync
  // ---------------------------------------------------------------------------
  bool _initialLoading = false;

  /// Revalidation probe cache. The probe is one RPC instead of the previous
  /// `updated_at` GET + `count()` HEAD pair, and it is memoized for [_probeTtl]
  /// because re-entering the drive/favorites tab re-ran the whole gate on every
  /// visit, while a partner's change is already pushed by realtime.
  static const Duration _probeTtl = Duration(seconds: 10);
  DriveChangeProbe? _probe;
  DateTime? _probeAt;

  void _invalidateProbe() {
    _probe = null;
    _probeAt = null;
  }

  Future<DriveChangeProbe?> _fetchProbe() async {
    final probe = _probe;
    final at = _probeAt;
    if (probe != null &&
        at != null &&
        DateTime.now().difference(at) < _probeTtl) {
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

  Future<void> initialLoad() async {
    if (_initialLoading) return;
    _initialLoading = true;
    final epoch = CacheService.checkpointEpoch;
    try {
      await loadWithChangeDetection(
        loadFromCache: _loadFromCache,
        hasChanges: _hasDriveChanges,
        fetchFromNetwork: () => syncDriveItems(epoch: epoch),
      );
    } finally {
      _initialLoading = false;
    }
  }

  /// Returns true when the local list must be re-synced.
  ///
  /// The probe's `updated_at` cursor catches inserts/updates; its row count
  /// catches deletions, which the cursor cannot see (F-SC7). A loaded page is
  /// smaller than the server total by design, so only a drop below the loaded
  /// count or the previously known server total is a deletion.
  Future<bool> _hasDriveChanges() async {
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

  Future<void> _loadFromCache() async {
    final cached = await StorageService.getDriveItems();
    if (cached.isNotEmpty) {
      _driveItems = List.from(cached)..sort(_compareDriveItems);
      _driveOffset = _driveItems.length;
      _hasMore = cached.length >= DriveRepository.drivePageSize;
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------------------
  // Incremental sync: only fetch records with updated_at >= last_sync_timestamp
  // ---------------------------------------------------------------------------
  Future<void> syncDriveItems({int? epoch}) async {
    if (_isSyncing) return; // Debounce multiple simultaneous sync calls
    _isSyncing = true;
    final effectiveEpoch = epoch ?? CacheService.checkpointEpoch;

    await runSafe(() async {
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
            await handleResult(incremental);
            return;
          }

          changes.addAll(value);
          if (value.length < DriveRepository.drivePageSize) {
            if (changes.isNotEmpty) {
              _mergeDriveItems(changes);
              _applyToFavorites(changes);
              await _persistDriveCache();
              await _persistFavoritesCache();
              _invalidateFavoriteProbe();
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
      await handleResult(result, onSuccess: (value) async {
        final previousItems = List<DriveItem>.from(_driveItems);
        _driveItems = List<DriveItem>.from(value)..sort(_compareDriveItems);
        _driveOffset = value.length;
        _updateHasMore(pageLength: value.length, serverCount: serverCount);
        _applyToFavorites(value);
        await _evictDeletedMedia(previousItems, value);
        await _persistDriveCache();
        await _persistFavoritesCache();
        _invalidateFavoriteProbe();
        _invalidateProbe();
        if (!incrementalCapReached) {
          await _saveDriveCheckpointFromProbe(probe, value, effectiveEpoch);
        }
      });
    }, showLoading: false);

    _isSyncing = false;
    notifyListeners();
  }

  Future<void> loadMore() async {
    if (_isLoadingMore || !_hasMore) return;
    _isLoadingMore = true;
    notifyListeners();

    await runSafe(() async {
      final serverCount = _serverItemCount;
      final result = await _repo.fetchDriveItems(offset: _driveOffset);

      await handleResult(result, onSuccess: (value) async {
        _mergeDriveItems(value);
        _driveOffset += value.length;
        _updateHasMore(pageLength: value.length, serverCount: serverCount);
        _applyToFavorites(value);
        await _persistDriveCache();
        await _persistFavoritesCache();
        _invalidateFavoriteProbe();
        _invalidateProbe();
        notifyListeners();
      });
    }, showLoading: false);

    _isLoadingMore = false;
    notifyListeners();
  }

  DriveChangeProbe? _favoriteProbe;
  DateTime? _favoriteProbeAt;

  void _invalidateFavoriteProbe() {
    _favoriteProbe = null;
    _favoriteProbeAt = null;
  }

  Future<DriveChangeProbe?> _fetchFavoriteProbe() async {
    final probe = _favoriteProbe;
    final at = _favoriteProbeAt;
    if (probe != null &&
        at != null &&
        DateTime.now().difference(at) < _probeTtl) {
      return probe;
    }

    final result = await _repo.fetchFavoriteChangeProbe();
    final fresh = result.valueOrNull;
    if (fresh == null) return null;
    _favoriteProbe = fresh;
    _favoriteProbeAt = DateTime.now();
    return fresh;
  }

  Future<bool> _hasFavoriteChanges() async {
    final probe = await _fetchFavoriteProbe();
    if (probe == null) return false;

    final checkpoint =
        await CacheService.getCheckpoint(CacheService.kFavoritesItems);
    final serverMax = probe.maxUpdatedAt;
    final serverCount = probe.itemCount;

    if (checkpoint == null || checkpoint == CacheService.kCheckpointEmpty) {
      return true;
    }
    if (serverMax == null) return false;
    return checkpoint != '$serverMax|${serverCount ?? ''}';
  }

  Future<void> loadFavorites({bool force = false}) async {
    if (_isLoadingMoreFavorites) return;
    await _loadFavoritesFromCache();
    if (force) _invalidateFavoriteProbe();
    if (!force) {
      final hasChanges = await _hasFavoriteChanges();
      if (_favoritesLoaded && !hasChanges) {
        notifyListeners();
        return;
      }
    }
    _isLoadingMoreFavorites = true;
    notifyListeners();

    await runSafe(() async {
      final result = await _repo.fetchFavoriteDriveItems();

      await handleResult(result, onSuccess: (value) async {
        // Refetch the first page on every favorites visit: a partner's toggle
        // can land outside the loaded window, and the reset keeps the list
        // fresh the same way the drive grid resets on realtime events.
        _favoriteItems = List<DriveItem>.from(value)..sort(_compareDriveItems);
        _favoriteOffset = value.length;
        _hasMoreFavorites = value.length >= DriveRepository.drivePageSize;
        _favoritesLoaded = true;
        await _persistFavoritesCache();
        final probe = await _fetchFavoriteProbe();
        final epoch = CacheService.checkpointEpoch;
        await CacheService.saveCheckpoint(
          CacheService.kFavoritesItems,
          '${probe?.maxUpdatedAt ?? ''}|${probe?.itemCount ?? ''}',
          epoch: epoch,
        );
        notifyListeners();
      });
    }, showLoading: false);

    _isLoadingMoreFavorites = false;
    notifyListeners();
  }

  Future<void> loadMoreFavorites() async {
    if (_isLoadingMoreFavorites || !_favoritesLoaded || !_hasMoreFavorites) {
      return;
    }
    _isLoadingMoreFavorites = true;
    notifyListeners();

    await runSafe(() async {
      final result =
          await _repo.fetchFavoriteDriveItems(offset: _favoriteOffset);

      await handleResult(result, onSuccess: (value) async {
        final knownIds = _favoriteItems.map((item) => item.id).toSet();
        _favoriteItems = [
          ..._favoriteItems,
          ...value.where((item) => !knownIds.contains(item.id)),
        ]..sort(_compareDriveItems);
        _favoriteOffset += value.length;
        _hasMoreFavorites = value.length >= DriveRepository.drivePageSize;
        await _persistFavoritesCache();
        notifyListeners();
      });
    }, showLoading: false);

    _isLoadingMoreFavorites = false;
    notifyListeners();
  }

  Future<void> refreshFromRealtime() async {
    if (_isSyncing) return;
    _isSyncing = true;
    final epoch = CacheService.checkpointEpoch;

    await runSafe(() async {
      final probe = await _fetchProbe();
      final serverCount = probe?.itemCount;
      if (serverCount != null) _serverItemCount = serverCount;

      final result = await _repo.fetchDriveItems();

      await handleResult(result, onSuccess: (value) async {
        final previousItems = List<DriveItem>.from(_driveItems);
        _driveItems = List<DriveItem>.from(value)..sort(_compareDriveItems);
        _driveOffset = value.length;
        _updateHasMore(pageLength: value.length, serverCount: serverCount);
        _applyToFavorites(value);
        await _evictDeletedMedia(previousItems, value);
        await _persistDriveCache();
        await _persistFavoritesCache();
        _invalidateFavoriteProbe();
        _invalidateProbe();
        await _saveDriveCheckpointFromProbe(probe, value, epoch);
      });
    }, showLoading: false);

    _isSyncing = false;
    notifyListeners();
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

  // ---------------------------------------------------------------------------
  // Load single item into detail view
  // ---------------------------------------------------------------------------
  void loadSingleItem(int itemId) {
    final exists = _driveItems.any((item) => item.id == itemId) ||
        _favoriteItems.any((item) => item.id == itemId);
    if (!exists) return;

    _selectedItemId = itemId;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Upload: compress → R2 → Supabase metadata (NO direct backend upload)
  // ---------------------------------------------------------------------------
  Future<void> addFileItemR2({
    required String filePath,
    required String? mimeType,
  }) async {
    final type =
        mimeType == null ? null : MediaService.mediaTypeForMime(mimeType);
    if (type == null) {
      setMessage(LanguageHelper.appLoc.drive_unsupportedFile);
      return;
    }

    _isUploading = true;
    notifyListeners();

    await runSafe(() async {
      setMessage(LanguageHelper.appLoc.drive_uploadInProgress);

      final result = await _repo.uploadDriveItemToR2(
        filePath: filePath,
        type: type,
        mimeType: mimeType,
      );

      await handleResult(
        result,
        onSuccess: (value) async {
          _driveItems = [value, ..._driveItems]..sort(_compareDriveItems);
          _driveOffset++;
          await _persistDriveCache();
          _invalidateProbe();
          setMessage(LanguageHelper.appLoc.drive_uploadComplete);
        },
      );
    }, showLoading: false);

    _isUploading = false;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Delete: optimistic + server confirm
  // ---------------------------------------------------------------------------
  Future<bool> deleteItem(int id) async {
    final currentList = List<DriveItem>.from(_driveItems);
    final currentOffset = _driveOffset;
    final currentFavorites = List<DriveItem>.from(_favoriteItems);
    final currentFavoriteOffset = _favoriteOffset;
    final removedItem = _findItem(id);
    final index = _driveItems.indexWhere((item) => item.id == id);
    final wasInLoadedWindow = index != -1 && index < _driveOffset;

    _driveItems = _driveItems.where((item) => item.id != id).toList();
    if (wasInLoadedWindow && _driveOffset > 0) _driveOffset--;
    _removeFavorite(id);
    await _persistDriveCache();
    await _persistFavoritesCache();
    _invalidateFavoriteProbe();
    _invalidateProbe();
    notifyListeners();

    return runSafe(() async {
      final result = await _repo.deleteDriveItem(id);

      if (result is! Success) {
        _driveItems = currentList;
        _driveOffset = currentOffset;
        _favoriteItems = currentFavorites;
        _favoriteOffset = currentFavoriteOffset;
        await _persistDriveCache();
        await _persistFavoritesCache();
        _invalidateFavoriteProbe();
        _invalidateProbe();
        throw result;
      }

      setMessage(LanguageHelper.appLoc.drive_deleted);
      await _evictMedia(removedItem);
    }, showLoading: false);
  }

  // ---------------------------------------------------------------------------
  // Reactions
  // ---------------------------------------------------------------------------
  Future<void> addReaction(int itemId, String emoji) async {
    await runSafe(() async {
      final result = await _repo.addReaction(itemId, emoji);

      await result.handleAsync(
        onSuccess: (_) async {
          final previous = _myReactionEmoji[itemId];
          _myReactionEmoji[itemId] = emoji;

          DriveItem withReaction(DriveItem item) {
            if (item.id != itemId) return item;
            final reactions = List<String>.from(item.reactions);
            if (previous != null) reactions.remove(previous);
            reactions.add(emoji);
            return item.copyWith(reactions: reactions);
          }

          _driveItems = _driveItems.map(withReaction).toList();
          _favoriteItems = _favoriteItems.map(withReaction).toList();
          await _persistDriveCache();
          await _persistFavoritesCache();
          _invalidateProbe();
          setMessage(LanguageHelper.appLoc.drive_reactionAdded);
        },
      );
    }, showLoading: false);
  }

  // ---------------------------------------------------------------------------
  // Favorites
  // ---------------------------------------------------------------------------
  Future<void> toggleFavorite(int itemId) async {
    final idx = _driveItems.indexWhere((item) => item.id == itemId);
    final favoriteIdx = _favoriteItems.indexWhere((item) => item.id == itemId);
    // A favorite opened from the Favorites tab may live outside the loaded
    // drive pages, so resolve the item from either list.
    final item = idx != -1
        ? _driveItems[idx]
        : (favoriteIdx != -1 ? _favoriteItems[favoriteIdx] : null);
    if (item == null) return;

    final isCurrentlyFavorite = item.isFavorite == 1;
    final updatedItem = item.copyWith(isFavorite: isCurrentlyFavorite ? 0 : 1);
    final previousFavorites = List<DriveItem>.from(_favoriteItems);
    final previousFavoriteOffset = _favoriteOffset;

    if (idx != -1) _driveItems[idx] = updatedItem;
    if (updatedItem.isFavorite == 1) {
      _addFavorite(updatedItem);
    } else {
      _removeFavorite(itemId);
    }
    await _persistDriveCache();
    await _persistFavoritesCache();
    _invalidateFavoriteProbe();
    _invalidateProbe();
    notifyListeners();

    await runSafe(() async {
      final result = await _repo.toggleFavorite(itemId, !isCurrentlyFavorite);

      if (!result.isSuccess) {
        if (idx != -1) _driveItems[idx] = item;
        _favoriteItems = previousFavorites;
        _favoriteOffset = previousFavoriteOffset;
        await _persistDriveCache();
        await _persistFavoritesCache();
        _invalidateFavoriteProbe();
        _invalidateProbe();
        throw result;
      }

      if (isCurrentlyFavorite) {
        setMessage(LanguageHelper.appLoc.drive_favoriteRemoved);
      } else {
        setMessage(LanguageHelper.appLoc.drive_favoriteAdded);
      }
    }, showLoading: false);
  }

  void clear() {
    _driveItems = [];
    _driveOffset = 0;
    _hasMore = false;
    _isLoadingMore = false;
    _favoriteItems = [];
    _favoriteOffset = 0;
    _hasMoreFavorites = false;
    _isLoadingMoreFavorites = false;
    _favoritesLoaded = false;
    _pendingFullRefresh = false;
    _serverItemCount = null;
    _selectedItemId = null;
    _myReactionEmoji.clear();
    _invalidateFavoriteProbe();
    // The memoized probe is user-scoped: never let it survive a logout or a
    // partnership switch.
    _invalidateProbe();
    notifyListeners();
  }
}
