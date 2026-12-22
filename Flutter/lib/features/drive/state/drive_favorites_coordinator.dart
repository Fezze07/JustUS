import 'dart:async';

import 'package:justus/all_imports.dart';

/// Owns the favorites list: its independent pagination, cache, probe
/// revalidation and the favorite-specific mutations used by [DriveState].
///
/// The drive list stays in [DriveSyncCoordinator]; this class never touches
/// drive items, UI messages or listeners directly.
class DriveFavoritesCoordinator {
  DriveFavoritesCoordinator({
    required this._repo,
    required this._cacheWriteQueue,
    required this._generation,
    required this._onChanged,
    required this._onResultError,
  });

  final DriveRepository _repo;
  final CacheWriteQueue _cacheWriteQueue;
  final DriveOperationGeneration _generation;
  final void Function() _onChanged;
  final Future<void> Function(ResultWrapper<dynamic> result) _onResultError;

  List<DriveItem> _favoriteItems = [];
  int _favoriteOffset = 0;
  bool _hasMoreFavorites = false;
  bool _isLoadingMoreFavorites = false;
  bool _favoritesLoaded = false;

  DriveChangeProbe? _favoriteProbe;
  DateTime? _favoriteProbeAt;
  int? _favoriteProbePartnershipId;

  List<DriveItem> get items => _favoriteItems;
  int get offset => _favoriteOffset;
  bool get hasMore => _hasMoreFavorites;
  bool get isLoadingMore => _isLoadingMoreFavorites;
  bool get isLoaded => _favoritesLoaded;

  bool contains(int id) => _favoriteItems.any((item) => item.id == id);

  DriveItem? find(int id) {
    for (final item in _favoriteItems) {
      if (item.id == id) return item;
    }
    return null;
  }

  List<DriveItem> snapshot() => List<DriveItem>.from(_favoriteItems);

  /// Replaces the list without reordering it (reactions, rollback).
  void replaceItems(List<DriveItem> items, {int? offset}) {
    _favoriteItems = List<DriveItem>.from(items);
    if (offset != null) _favoriteOffset = offset;
  }

  void restore(List<DriveItem> items, int offset) {
    _favoriteItems = List<DriveItem>.from(items);
    _favoriteOffset = offset;
  }

  /// Applies a drive sync/refresh to the loaded favorites: replaces known rows,
  /// drops items that stopped being favorites and keeps the paging offset
  /// aligned with the shrunken server window.
  void applyChangedItems(Iterable<DriveItem> changed) {
    if (_favoriteItems.isEmpty) return;

    final before = _favoriteItems.length;
    final byId = {for (final item in changed) item.id: item};
    _favoriteItems = _favoriteItems
        .map((item) => byId[item.id] ?? item)
        .where((item) => item.isFavorite == 1)
        .toList()
      ..sort(compareDriveItems);

    // Removed rows shrink the server-side page window: keep the next offset
    // aligned so a later page does not skip a favorite.
    final removed = before - _favoriteItems.length;
    if (removed > 0) {
      _favoriteOffset -= removed;
      if (_favoriteOffset < 0) _favoriteOffset = 0;
    }
  }

  void addFavorite(DriveItem item) {
    if (_favoriteItems.any((favorite) => favorite.id == item.id)) {
      applyChangedItems([item]);
      return;
    }

    final withinLoadedWindow = !_favoritesLoaded ||
        !_hasMoreFavorites ||
        _favoriteItems.isEmpty ||
        compareDriveItems(item, _favoriteItems.last) <= 0;
    if (!withinLoadedWindow) return;

    _favoriteItems = [..._favoriteItems, item]..sort(compareDriveItems);
    if (_favoritesLoaded) _favoriteOffset = _favoriteItems.length;
  }

  void removeFavorite(int itemId) {
    final before = _favoriteItems.length;
    _favoriteItems = _favoriteItems.where((item) => item.id != itemId).toList();
    if (_favoriteItems.length < before && _favoriteOffset > 0) {
      _favoriteOffset--;
    }
  }

  /// Removes tombstoned IDs, loading the persisted favorites cache first even
  /// when the favorites screen was never opened. Only the local active list is
  /// touched; the `favorites` database rows stay intact for the recovery
  /// period. Returns whether the loaded list changed.
  Future<bool> removeTombstonedItems(Iterable<int> ids) async {
    final token = _generation.capture();
    final tombstoned = ids.toSet();
    if (tombstoned.isEmpty) return false;

    await _loadFromCache(token);
    if (!_generation.isCurrent(token)) return false;
    final before = _favoriteItems.length;
    _favoriteItems =
        _favoriteItems.where((item) => !tombstoned.contains(item.id)).toList();
    final removed = before - _favoriteItems.length;
    if (removed > 0) {
      _favoriteOffset -= removed;
      if (_favoriteOffset < 0) _favoriteOffset = 0;
    }

    return removed > 0;
  }

  Future<void> load({bool force = false}) async {
    final token = _generation.capture();
    if (_isLoadingMoreFavorites) return;
    final epoch = CacheService.checkpointEpoch;
    await _loadFromCache(token);
    if (!_generation.isCurrent(token)) return;
    if (force) _invalidateProbe();
    if (!force) {
      final hasChanges = await _hasChanges(token);
      if (!_generation.isCurrent(token)) return;
      if (_favoritesLoaded && !hasChanges) {
        _onChanged();
        return;
      }
    }
    _isLoadingMoreFavorites = true;
    _onChanged();

    try {
      final result = await _repo.fetchFavoriteDriveItems();
      if (!_generation.isCurrent(token)) return;
      final value = result.valueOrNull;
      if (value == null) {
        await _onResultError(result);
        return;
      }

      // Refetch the first page on every favorites visit: a partner's toggle
      // can land outside the loaded window, and the reset keeps the list
      // fresh the same way the drive grid resets on realtime events.
      _favoriteItems = List<DriveItem>.from(value)..sort(compareDriveItems);
      _favoriteOffset = value.length;
      _hasMoreFavorites = value.length >= DriveRepository.drivePageSize;
      _favoritesLoaded = true;
      await persist(token: token);
      if (!_generation.isCurrent(token)) return;
      final probe = await _fetchProbe(token);
      if (!_generation.isCurrent(token)) return;
      if (!_canPersist(token)) return;
      await CacheService.saveCheckpoint(
        CacheService.kFavoritesItems,
        '${probe?.maxUpdatedAt ?? ''}|${probe?.itemCount ?? ''}',
        epoch: epoch,
      );
      if (!_generation.isCurrent(token)) return;
      _onChanged();
    } finally {
      if (_generation.isGenerationCurrent(token)) {
        _isLoadingMoreFavorites = false;
        _onChanged();
      }
    }
  }

  Future<void> loadMore() async {
    final token = _generation.capture();
    if (_isLoadingMoreFavorites || !_favoritesLoaded || !_hasMoreFavorites) {
      return;
    }
    _isLoadingMoreFavorites = true;
    _onChanged();

    try {
      final result =
          await _repo.fetchFavoriteDriveItems(offset: _favoriteOffset);
      if (!_generation.isCurrent(token)) return;
      final value = result.valueOrNull;
      if (value == null) {
        await _onResultError(result);
        return;
      }

      final knownIds = _favoriteItems.map((item) => item.id).toSet();
      _favoriteItems = [
        ..._favoriteItems,
        ...value.where((item) => !knownIds.contains(item.id)),
      ]..sort(compareDriveItems);
      _favoriteOffset += value.length;
      _hasMoreFavorites = value.length >= DriveRepository.drivePageSize;
      await persist(token: token);
      if (!_generation.isCurrent(token)) return;
      _onChanged();
    } finally {
      if (_generation.isGenerationCurrent(token)) {
        _isLoadingMoreFavorites = false;
        _onChanged();
      }
    }
  }

  bool _canPersist(DriveOperationToken token) =>
      _generation.isCurrent(token);

  Future<void> persist({DriveOperationToken? token}) {
    final operation = token ?? _generation.capture();
    if (!_canPersist(operation)) return Future.value();
    final snapshot = List<DriveItem>.from(_favoriteItems);
    final hasMore = _hasMoreFavorites;

    return _cacheWriteQueue.enqueue(() async {
      if (!_canPersist(operation)) return;
      await StorageService.saveFavoriteItems(snapshot, hasMore);
    });
  }

  void invalidateProbe() => _invalidateProbe();

  void clear() {
    _favoriteItems = [];
    _favoriteOffset = 0;
    _hasMoreFavorites = false;
    _isLoadingMoreFavorites = false;
    _favoritesLoaded = false;
    _invalidateProbe();
  }

  Future<void> _loadFromCache(DriveOperationToken token) async {
    if (_favoritesLoaded) return;
    final (items, hasMore, cached) = await StorageService.getFavoriteItems();
    if (!_generation.isCurrent(token)) return;
    if (!cached) return;
    _favoriteItems = List<DriveItem>.from(items)..sort(compareDriveItems);
    _favoriteOffset = items.length;
    _hasMoreFavorites = hasMore;
    _favoritesLoaded = true;
  }

  Future<bool> _hasChanges(DriveOperationToken token) async {
    final probe = await _fetchProbe(token);
    if (!_generation.isCurrent(token)) return false;
    if (probe == null) return false;

    final checkpoint =
        await CacheService.getCheckpoint(CacheService.kFavoritesItems);
    final serverMax = probe.maxUpdatedAt;
    final serverCount = probe.itemCount;

    if (checkpoint == null || checkpoint == CacheService.kCheckpointEmpty) {
      return true;
    }
    // A probe with no active favorites has a null timestamp; compare the same
    // `max|count` shape that load() saves so a drop to zero still refreshes.
    return checkpoint != '${serverMax ?? ''}|${serverCount ?? ''}';
  }

  Future<DriveChangeProbe?> _fetchProbe(DriveOperationToken token) async {
    if (!_generation.isCurrent(token)) return null;
    final probe = _favoriteProbe;
    final at = _favoriteProbeAt;
    if (probe != null &&
        at != null &&
        _favoriteProbePartnershipId == token.partnershipId &&
        DateTime.now().difference(at) < DriveSyncCoordinator.probeTtl) {
      return probe;
    }

    final result = await _repo.fetchFavoriteChangeProbe();
    if (!_generation.isCurrent(token)) return null;
    final fresh = result.valueOrNull;
    if (fresh == null) return null;
    _favoriteProbe = fresh;
    _favoriteProbeAt = DateTime.now();
    _favoriteProbePartnershipId = token.partnershipId;
    return fresh;
  }

  void _invalidateProbe() {
    _favoriteProbe = null;
    _favoriteProbeAt = null;
    _favoriteProbePartnershipId = null;
  }
}
