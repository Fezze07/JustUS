import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:justus/all_imports.dart';

class BucketState extends BaseState
    with CheckpointMixin, WidgetsBindingObserver, TrailingEdgeDebounce {
  final BucketRepository _repository;

  BucketState({BucketRepository? repository})
      : _repository = repository ?? BucketRepository() {
    // Flush the pending debounced cache write when the app goes to background,
    // so the last few seconds of realtime changes are not lost (F-SC13).
    WidgetsBinding.instance.addObserver(this);
  }

  List<BucketItem> _items = [];
  final Set<int> _knownIds = {};
  int _offset = 0;
  bool _hasMore = false;
  bool _isLoadingMore = false;
  bool _isInitLoading = false;
  final CacheWriteQueue _cacheWriteQueue = CacheWriteQueue();
  int _pendingCacheEpoch = 0;

  /// Trailing-edge window before the coalesced cache write is persisted.
  @override
  Duration get debounce => const Duration(seconds: 2);

  /// Monotonic counter bumped by every incremental realtime mutation. A full
  /// snapshot fetch that captured an older value will NOT clobber the list —
  /// the already-applied events are the fresher source of truth (F-RT4).
  int _itemsVersion = 0;
  final RequestGuard _bucketRequests = RequestGuard();

  List<BucketItem> get items => _items;
  int get offset => _offset;
  bool get hasMore => _hasMore;
  bool get isLoadingMore => _isLoadingMore;

  @override
  void dispose() {
    cancelPending();
    WidgetsBinding.instance.removeObserver(this);
    final epoch = CacheService.checkpointEpoch;
    unawaited(_flushCache(epoch: epoch));
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        cancelPending();
        final epoch = CacheService.checkpointEpoch;
        unawaited(_flushCache(epoch: epoch));
        break;
      case AppLifecycleState.resumed:
      case AppLifecycleState.inactive:
        break;
    }
  }

  // --- Init & Fetch ---

  Future<void> init() async {
    if (_isInitLoading) return;
    _isInitLoading = true;
    final epoch = CacheService.checkpointEpoch;
    try {
      await loadWithChangeDetection(
        loadFromCache: _loadFromCache,
        hasChanges: () => _hasBucketChanges(epoch: epoch),
        fetchFromNetwork: () => fetchBucket(epoch: epoch),
        requestKey: 'init',
      );
    } finally {
      _isInitLoading = false;
    }
  }

  Future<void> _loadFromCache() async {
    _items = await StorageService.getBucketList();
    _knownIds.addAll(_items.map((i) => i.id));
    _offset = _items.length;
    _hasMore = _items.length >= BucketRepository.bucketPageSize;
    notifyListeners();
  }

  Future<bool> _hasBucketChanges({required int epoch}) async {
    final partnershipData = await _repository.getActivePartnership();
    final partnershipId = partnershipData?['partnership_id'] as int?;
    if (partnershipId == null) return false;

    final changed = await _repository.hasNewBucketItems(partnershipId);
    if (changed) {
      await CacheService.saveCheckpoint(CacheService.kBucketItems,
          CacheService.kCheckpointEmpty,
          epoch: epoch);
    }
    return changed;
  }

  Future<void> _updateBucketCheckpoint({required int epoch}) async {
    await saveMaxTimestampCheckpointFromItems(
      checkpointKey: CacheService.kBucketItems,
      items: _items,
      timestampField: (item) => (item as BucketItem).updatedAt,
      epoch: epoch,
    );
  }

  Future<void> fetchBucket({required int epoch}) async {
    final requestToken = _bucketRequests.begin();
    await runSafe(() async {
      final versionAtFetchStart = _itemsVersion;
      final result = await _repository.fetchBucketList();
      if (!_bucketRequests.isCurrent(requestToken)) return;
      await handleResult(result, onSuccess: (value) async {
        if (!_bucketRequests.isCurrent(requestToken) ||
            versionAtFetchStart != _itemsVersion) {
          return;
        }
        _items = value;
        _knownIds
          ..clear()
          ..addAll(_items.map((i) => i.id));
        _offset = _items.length;
        _hasMore = value.length >= BucketRepository.bucketPageSize;
        await _flushCache(epoch: epoch);
      });
    });
  }

  Future<void> refreshFromRealtime() async {
    final epoch = CacheService.checkpointEpoch;
    final requestToken = _bucketRequests.begin();
    await runSafe(() async {
      final versionAtFetchStart = _itemsVersion;
      final result = await _repository.fetchBucketList();
      if (!_bucketRequests.isCurrent(requestToken)) return;
      await handleResult(result, onSuccess: (value) async {
        if (!_bucketRequests.isCurrent(requestToken) ||
            versionAtFetchStart != _itemsVersion) {
          return;
        }
        _items = value;
        _knownIds
          ..clear()
          ..addAll(_items.map((i) => i.id));
        _offset = _items.length;
        _hasMore = value.length >= BucketRepository.bucketPageSize;
        await _flushCache(epoch: epoch);
      });
    }, showLoading: false);
  }

  Future<void> loadMore() async {
    if (_isLoadingMore || !_hasMore) return;
    _isLoadingMore = true;
    notifyListeners();

    final epoch = CacheService.checkpointEpoch;
    final offset = _items.length;

    await runSafe(() async {
      final result = await _repository.fetchBucketList(
        offset: offset,
      );
      await handleResult(result, onSuccess: (value) async {
        final newItems =
            value.where((item) => !_knownIds.contains(item.id)).toList();
        _knownIds.addAll(newItems.map((i) => i.id));
        _items = [..._items, ...newItems];
        _offset = _items.length;
        _hasMore = value.length >= BucketRepository.bucketPageSize;
        await _flushCache(epoch: epoch);
      });
    }, showLoading: false);

    _isLoadingMore = false;
    notifyListeners();
  }

  // --- Mutations (fire-and-forget, Realtime is source of truth) ---

  /// Returns `true` when the item was accepted. The add dialog stays open on
  /// `false` (empty text, or a failed write) so the user sees the feedback.
  Future<bool> addItem(String text, String category) async {
    if (text.trim().isEmpty) {
      setMessage(LanguageHelper.appLoc.bucket_enterText);

      return false;
    }

    return runSafe(() async {
      final result = await _repository.addBucketItem(text, category);
      if (result.isError) {
        throw result;
      }
      setMessage(LanguageHelper.appLoc.bucket_added);
    });
  }

  Future<void> toggleDone(int id) async {
    final index = _items.indexWhere((item) => item.id == id);
    if (index == -1) return;

    final original = _items[index];
    final optimistic = original.copyWith(done: !original.done);
    _items = _items.toList();
    _items[index] = optimistic;
    _itemsVersion++;
    notifyListeners();

    await runSafe(() async {
      final result = await _repository.toggleBucketItem(id, optimistic.done);
      if (result.isError) {
        final currentIndex = _items.indexWhere((item) => item.id == id);
        // Roll back only while no realtime event has replaced the item since.
        if (currentIndex != -1 && identical(_items[currentIndex], optimistic)) {
          _items = _items.toList();
          _items[currentIndex] = original;
          _itemsVersion++;
          notifyListeners();
        }

        throw result;
      }
      if (optimistic.done) {
        setMessage(LanguageHelper.appLoc.bucket_markedDone);
      } else {
        setMessage(LanguageHelper.appLoc.bucket_markedUndone);
      }
    });
  }

  /// Returns `false` when the server rejects the delete. The row is never
  /// removed from [items] (Realtime is the source of truth), so the screen can
  /// drop its pending marker and bring the row back without a refresh.
  Future<bool> deleteItem(int id) async {
    return runSafe(() async {
      final result = await _repository.deleteBucketItem(id);
      if (result.isError) {
        throw result;
      }
      setMessage(LanguageHelper.appLoc.bucket_deleted);
    });
  }

  // --- Realtime (single source of truth) ---

  Future<void> applyRealtimeEvent({
    required String eventType,
    required Map<String, dynamic> newRecord,
    required Map<String, dynamic> oldRecord,
  }) async {
    final epoch = CacheService.checkpointEpoch;
    bool changed = false;

    switch (eventType) {
      case 'insert':
        final item = BucketItem.fromJson(newRecord);
        if (!_knownIds.add(item.id)) return;
        _items = [item, ..._items];
        _offset = _items.length;
        changed = true;
      case 'update':
        final item = BucketItem.fromJson(newRecord);
        if (!_knownIds.contains(item.id)) return;
        final index = _items.indexWhere((i) => i.id == item.id);
        if (index == -1) return;
        _items = _items.toList();
        _items[index] = item;
        changed = true;
      case 'delete':
        final id = (oldRecord['id'] as num?)?.toInt();
        if (id == null || !_knownIds.remove(id)) return;
        _items = _items.where((i) => i.id != id).toList();
        _offset = _items.length;
        changed = true;
    }

    if (changed) {
      _itemsVersion++;
      _scheduleCacheSave(epoch);
      notifyListeners();
    }
  }

  // --- Debounced cache ---

  void _scheduleCacheSave(int epoch) {
    _pendingCacheEpoch = epoch;
    schedule();
  }

  @override
  Future<void> flush() => _flushCache(epoch: _pendingCacheEpoch);

  Future<void> _flushCache({required int epoch}) {
    final snapshot = List<BucketItem>.from(_items);

    return _cacheWriteQueue.enqueue(() async {
      await StorageService.saveBucketList(snapshot);
      await _updateBucketCheckpoint(epoch: epoch);
    });
  }

  void clear() {
    cancelPending();
    _bucketRequests.invalidate();
    _itemsVersion++;
    _items = [];
    _knownIds.clear();
    _offset = 0;
    _hasMore = false;
    _isLoadingMore = false;
    notifyListeners();
  }
}
