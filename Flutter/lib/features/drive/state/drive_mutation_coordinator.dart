import 'package:justus/all_imports.dart';

/// Owns the drive write paths: R2 upload, optimistic delete, reaction upsert
/// and favorite toggling.
///
/// It mutates only the [DriveSyncCoordinator] / [DriveFavoritesCoordinator]
/// data, letting [DriveState] keep the UI messages, upload flag and listener
/// notifications.
class DriveMutationCoordinator {
  DriveMutationCoordinator({
    required this._repo,
    required this._sync,
    required this._favorites,
    required this.generation,
    required this._onChanged,
    required this._onResultError,
  });

  final DriveRepository _repo;
  final DriveSyncCoordinator _sync;
  final DriveFavoritesCoordinator _favorites;
  final DriveOperationGeneration generation;
  final void Function() _onChanged;
  final Future<void> Function(ResultWrapper<dynamic> result) _onResultError;

  final Map<int, String> _myReactionEmoji = {};

  bool contains(int id) => _sync.contains(id) || _favorites.contains(id);

  /// Uploads through R2 and inserts the new item at the top of the gallery.
  /// Returns `null` when the result failed and was already reported.
  Future<DriveItem?> upload({
    required String filePath,
    required MediaType type,
    String? mimeType,
  }) async {
    final token = generation.capture();
    final result = await _repo.uploadDriveItemToR2(
      filePath: filePath,
      type: type,
      mimeType: mimeType,
    );
    if (!generation.isCurrent(token)) return null;
    final value = result.valueOrNull;
    if (value == null) {
      await _onResultError(result);
      return null;
    }

    _sync.insertItem(value);
    await _sync.persistDriveCache(token: token);
    if (!generation.isCurrent(token)) return null;
    _sync.invalidateProbe();
    return value;
  }

  /// Optimistically removes [id] from both lists, then confirms with the
  /// server. On failure the snapshots are restored and the [ResultWrapper] is
  /// rethrown so the facade's `runSafe` reports it and returns `false`.
  Future<bool> delete(int id) async {
    final token = generation.capture();
    final currentList = _sync.snapshot();
    final currentOffset = _sync.offset;
    final currentFavorites = _favorites.snapshot();
    final currentFavoriteOffset = _favorites.offset;
    final removedItem = _findItem(id);
    final index = _sync.items.indexWhere((item) => item.id == id);
    final wasInLoadedWindow = index != -1 && index < _sync.offset;

    _sync.removeItem(id);
    if (wasInLoadedWindow) _sync.decrementOffset();
    _favorites.removeFavorite(id);
    await _sync.persistDriveCache(token: token);
    if (!generation.isCurrent(token)) return false;
    await _favorites.persist(token: token);
    if (!generation.isCurrent(token)) return false;
    _favorites.invalidateProbe();
    _sync.invalidateProbe();
    _onChanged();

    final result = await _repo.deleteDriveItem(id);
    if (!generation.isCurrent(token)) return false;
    if (result is! Success) {
      _sync.restore(currentList, currentOffset);
      _favorites.restore(currentFavorites, currentFavoriteOffset);
      await _sync.persistDriveCache(token: token);
      if (!generation.isCurrent(token)) return false;
      await _favorites.persist(token: token);
      if (!generation.isCurrent(token)) return false;
      _favorites.invalidateProbe();
      _sync.invalidateProbe();
      throw result;
    }

    await _sync.evictMedia(removedItem, token: token);
    return generation.isCurrent(token);
  }

  /// Applies the reaction locally after the server confirms it, replacing the
  /// emoji this caller previously sent for the same item.
  Future<bool> addReaction(int itemId, String emoji) async {
    final token = generation.capture();
    final result = await _repo.addReaction(itemId, emoji);
    if (!generation.isCurrent(token)) return false;
    if (result is! Success) {
      ErrorHandler.handle(result);
      return false;
    }

    final previous = _myReactionEmoji[itemId];
    _myReactionEmoji[itemId] = emoji;

    DriveItem withReaction(DriveItem item) {
      if (item.id != itemId) return item;
      final reactions = List<String>.from(item.reactions);
      if (previous != null) reactions.remove(previous);
      reactions.add(emoji);
      return item.copyWith(reactions: reactions);
    }

    _sync.replaceItems(_sync.items.map(withReaction).toList());
    _favorites.replaceItems(_favorites.items.map(withReaction).toList());
    await _sync.persistDriveCache(token: token);
    if (!generation.isCurrent(token)) return false;
    await _favorites.persist(token: token);
    if (!generation.isCurrent(token)) return false;
    _sync.invalidateProbe();
    return true;
  }

  /// Optimistically toggles [itemId] in both lists. Returns `true` when it
  /// became a favorite, `false` when it stopped being one, or `null` when the
  /// item is not loaded. Failures restore both snapshots and rethrow.
  Future<bool?> toggleFavorite(int itemId) async {
    final token = generation.capture();
    final idx = _sync.items.indexWhere((item) => item.id == itemId);
    final favoriteIdx =
        _favorites.items.indexWhere((item) => item.id == itemId);
    // A favorite opened from the Favorites tab may live outside the loaded
    // drive pages, so resolve the item from either list.
    final item = idx != -1
        ? _sync.items[idx]
        : (favoriteIdx != -1 ? _favorites.items[favoriteIdx] : null);
    if (item == null) return null;

    final isCurrentlyFavorite = item.isFavorite == 1;
    final updatedItem = item.copyWith(isFavorite: isCurrentlyFavorite ? 0 : 1);
    final previousFavorites = _favorites.snapshot();
    final previousFavoriteOffset = _favorites.offset;

    if (idx != -1) _sync.updateItemAt(idx, updatedItem);
    if (updatedItem.isFavorite == 1) {
      _favorites.addFavorite(updatedItem);
    } else {
      _favorites.removeFavorite(itemId);
    }
    await _sync.persistDriveCache(token: token);
    if (!generation.isCurrent(token)) return null;
    await _favorites.persist(token: token);
    if (!generation.isCurrent(token)) return null;
    _favorites.invalidateProbe();
    _sync.invalidateProbe();
    _onChanged();

    final result = await _repo.toggleFavorite(itemId, !isCurrentlyFavorite);
    if (!generation.isCurrent(token)) return null;
    if (!result.isSuccess) {
      if (idx != -1) _sync.updateItemAt(idx, item);
      _favorites.restore(previousFavorites, previousFavoriteOffset);
      await _sync.persistDriveCache(token: token);
      if (!generation.isCurrent(token)) return null;
      await _favorites.persist(token: token);
      if (!generation.isCurrent(token)) return null;
      _favorites.invalidateProbe();
      _sync.invalidateProbe();
      throw result;
    }

    return !isCurrentlyFavorite;
  }

  void clear() {
    generation.bump();
    _myReactionEmoji.clear();
  }

  DriveItem? _findItem(int id) => _sync.find(id) ?? _favorites.find(id);
}
