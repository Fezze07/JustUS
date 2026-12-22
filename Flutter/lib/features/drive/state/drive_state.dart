// =============================================================================
// DriveState - Drive/Gallery screen state management
// UI-facing facade over the sync, favorites and mutation coordinators
// =============================================================================

import 'package:justus/all_imports.dart';

class DriveOperationToken {
  const DriveOperationToken({
    required this.generation,
    required this.partnershipId,
    required this.cacheEpoch,
  });

  final int generation;
  final int? partnershipId;
  final int cacheEpoch;
}

class DriveOperationGeneration {
  int _current = 0;

  DriveOperationToken capture() => DriveOperationToken(
        generation: _current,
        partnershipId: StorageService.activePartnershipId,
        cacheEpoch: CacheService.checkpointEpoch,
      );

  void bump() => _current++;

  bool isCurrent(DriveOperationToken token) =>
      token.generation == _current &&
      token.partnershipId == StorageService.activePartnershipId &&
      token.cacheEpoch == CacheService.checkpointEpoch;

  bool isGenerationCurrent(DriveOperationToken token) =>
      token.generation == _current;
}

/// Shared drive/gallery state.
///
/// The UI-facing fields and feedback stay here. The work behind them lives in
/// three collaborators: [DriveSyncCoordinator] owns paging, cache writes,
/// change probes and media eviction; [DriveFavoritesCoordinator] owns the
/// independent favorites list; [DriveMutationCoordinator] owns upload, delete,
/// reaction and favorite toggles.
class DriveState extends BaseState {
  DriveState({DriveRepository? repository}) {
    final repo = repository ?? DriveRepository();
    final cacheWriteQueue = CacheWriteQueue();

    _favorites = DriveFavoritesCoordinator(
      repo: repo,
      cacheWriteQueue: cacheWriteQueue,
      generation: _generation,
      onChanged: notifyListeners,
      onResultError: _reportResultError,
    );
    _sync = DriveSyncCoordinator(
      repo: repo,
      cacheWriteQueue: cacheWriteQueue,
      generation: _generation,
      onChanged: notifyListeners,
      onResultError: _reportResultError,
      onApplyFavoriteChanges: _favorites.applyChangedItems,
      onRemoveFavoriteItems: _favorites.removeTombstonedItems,
      onPersistFavorites: _favorites.persist,
      onInvalidateFavoriteProbe: _favorites.invalidateProbe,
    );
    _mutations = DriveMutationCoordinator(
      repo: repo,
      sync: _sync,
      favorites: _favorites,
      generation: _generation,
      onChanged: notifyListeners,
      onResultError: _reportResultError,
    );
  }

  final DriveOperationGeneration _generation = DriveOperationGeneration();
  late final DriveSyncCoordinator _sync;
  late final DriveFavoritesCoordinator _favorites;
  late final DriveMutationCoordinator _mutations;

  int? _selectedItemId;
  bool _isUploading = false;
  final Set<Future<void>> _inFlightUploads = <Future<void>>{};
  bool _initialLoading = false;
  int _realtimeRefreshRevision = 0;

  List<DriveItem> get driveItems => _sync.items;
  bool get hasMore => _sync.hasMore;
  int get realtimeRefreshRevision => _realtimeRefreshRevision;
  bool get isLoadingMore => _sync.isLoadingMore;
  bool get isUploading => _isUploading;
  List<DriveItem> get favoriteItems => _favorites.items;
  bool get hasMoreFavorites => _favorites.hasMore;
  bool get isLoadingMoreFavorites => _favorites.isLoadingMore;

  DriveItem? get singleItem {
    final id = _selectedItemId;
    if (id == null) return null;
    return _sync.find(id) ?? _favorites.find(id);
  }

  /// Shows the cache instantly, then runs the incremental sync when the probe
  /// reports a change.
  Future<void> initialLoad() async {
    if (_initialLoading) return;
    _initialLoading = true;
    final token = _generation.capture();
    final epoch = token.cacheEpoch;
    try {
      await loadWithChangeDetection(
        loadFromCache: () => _sync.loadFromCache(token: token),
        hasChanges: () => _sync.hasChanges(token: token),
        fetchFromNetwork: () {
          if (!_generation.isCurrent(token)) return Future.value();
          return syncDriveItems(epoch: epoch);
        },
      );
    } finally {
      _initialLoading = false;
    }
  }

  Future<void> syncDriveItems({int? epoch}) async {
    await runSafe(() => _sync.sync(epoch: epoch), showLoading: false);
  }

  Future<void> waitForSync() => _sync.waitForSync();

  Future<DrivePaginationOutcome> loadMore() async {
    if (_sync.isLoadingMore || !_sync.hasMore) {
      return DrivePaginationOutcome.skipped;
    }

    var outcome = DrivePaginationOutcome.failed;
    final succeeded = await runSafe(() async {
      outcome = await _sync.loadMore();
    }, showLoading: false);
    return succeeded ? outcome : DrivePaginationOutcome.failed;
  }

  Future<void> loadFavorites({bool force = false}) async {
    if (_favorites.isLoadingMore) return;
    await runSafe(() => _favorites.load(force: force), showLoading: false);
  }

  Future<void> loadMoreFavorites() async {
    if (_favorites.isLoadingMore ||
        !_favorites.isLoaded ||
        !_favorites.hasMore) {
      return;
    }
    await runSafe(_favorites.loadMore, showLoading: false);
  }

  Future<void> refreshFromRealtime() async {
    final before = _sync.items;
    final succeeded =
        await runSafe(_sync.syncIfChanged, showLoading: false);
    if (succeeded && !identical(before, _sync.items)) {
      _realtimeRefreshRevision++;
    }
  }

  bool containsItem(int id) => _mutations.contains(id);

  /// Resolves once every local upload in flight has inserted its item or
  /// failed.
  Future<void> waitForInFlightUploads() async {
    while (_inFlightUploads.isNotEmpty) {
      await Future.wait(_inFlightUploads.toList());
    }
  }

  /// Shared tombstone path for realtime batches: removes the IDs from the
  /// drive and favorites lists, their persisted caches and the media cache.
  /// IDs received while a sync runs are buffered and drained by that sync.
  Future<bool> applyTombstones(Iterable<DriveItemTombstone> tombstones) {
    return runSafe(() => _sync.applyTombstones(tombstones), showLoading: false);
  }

  /// Loads an item into the detail view only when it is in one of the loaded
  /// lists; the detail item is derived from those lists, not copied.
  void loadSingleItem(int itemId) {
    final exists = _sync.contains(itemId) || _favorites.contains(itemId);
    if (!exists) return;

    _selectedItemId = itemId;
    notifyListeners();
  }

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

    final token = _generation.capture();
    _isUploading = true;
    notifyListeners();

    final upload = _runUpload(
      filePath: filePath,
      type: type,
      mimeType: mimeType,
      token: token,
    );
    _inFlightUploads.add(upload);
    try {
      await upload;
    } finally {
      if (_generation.isGenerationCurrent(token)) {
        _inFlightUploads.remove(upload);
        _isUploading = _inFlightUploads.isNotEmpty;
        notifyListeners();
      }
    }
  }

  Future<void> _runUpload({
    required String filePath,
    required MediaType type,
    String? mimeType,
    required DriveOperationToken token,
  }) async {
    await runSafe(() async {
      setMessage(LanguageHelper.appLoc.drive_uploadInProgress);
      try {
        final item = await _mutations.upload(
          filePath: filePath,
          type: type,
          mimeType: mimeType,
        );
        if (item != null && _generation.isCurrent(token)) {
          setMessage(LanguageHelper.appLoc.drive_uploadComplete);
        }
      } catch (_) {
        if (!_generation.isCurrent(token)) return;
        rethrow;
      }
    }, showLoading: false);
  }

  /// Optimistically removes the item, then confirms with the server. Returns
  /// `true` only when the server confirmed the delete.
  Future<bool> deleteItem(int id) async {
    var deleted = false;
    await runSafe(() async {
      deleted = await _mutations.delete(id);
      if (deleted) setMessage(LanguageHelper.appLoc.drive_deleted);
    }, showLoading: false);
    return deleted;
  }

  Future<void> addReaction(int itemId, String emoji) async {
    await runSafe(() async {
      final added = await _mutations.addReaction(itemId, emoji);
      if (added) setMessage(LanguageHelper.appLoc.drive_reactionAdded);
    }, showLoading: false);
  }

  Future<void> toggleFavorite(int itemId) async {
    if (!_mutations.contains(itemId)) return;

    await runSafe(() async {
      final added = await _mutations.toggleFavorite(itemId);
      if (added == null) return;
      if (added) {
        setMessage(LanguageHelper.appLoc.drive_favoriteAdded);
      } else {
        setMessage(LanguageHelper.appLoc.drive_favoriteRemoved);
      }
    }, showLoading: false);
  }

  void clear() {
    _generation.bump();
    _selectedItemId = null;
    _isUploading = false;
    _inFlightUploads.clear();
    clearMessage();
    _sync.clear();
    _favorites.clear();
    _mutations.clear();
    notifyListeners();
  }

  Future<void> _reportResultError(ResultWrapper<dynamic> result) =>
      handleResult(result);
}
