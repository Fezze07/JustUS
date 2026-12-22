import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';

/// Focused coverage for 34.7: the drive synchronization pipeline (change
/// probe, paging, cache and checkpoint) without the mutation/favorite layers.
class _FakeSyncRepository extends DriveRepository {
  int serverCount = 0;
  int probeCalls = 0;
  int probeFailuresRemaining = 0;
  int fullFetchCalls = 0;
  int incrementalFetchCalls = 0;
  int tombstoneFetchCalls = 0;
  int activeIdFetchCalls = 0;
  String maxUpdatedAt = '2026-01-31T00:00:00.000Z';
  List<DriveItem> fullSnapshot = [];
  List<DriveItem> incrementalResult = [];
  List<DriveItemTombstone> tombstones = [];
  ResultWrapper<List<DriveItemTombstone>>? tombstoneResult;
  List<int> activeIds = [];
  ResultWrapper<List<int>>? activeIdResult;
  List<int> activeIdOffsets = [];
  void Function(int callIndex)? onActiveIdFetch;
  Completer<void>? incrementalStarted;
  Completer<void>? incrementalGate;

  @override
  Future<ResultWrapper<DriveChangeProbe>> fetchChangeProbe() async {
    probeCalls += 1;
    if (probeFailuresRemaining > 0) {
      probeFailuresRemaining -= 1;
      return const GenericError<DriveChangeProbe>(
        message: 'probe unavailable',
        code: 500,
      );
    }
    return Success(DriveChangeProbe(
      maxUpdatedAt: maxUpdatedAt,
      itemCount: serverCount,
    ));
  }

  @override
  Future<ResultWrapper<List<int>>> fetchActiveDriveItemIds({
    int limit = DriveRepository.drivePageSize,
    int offset = 0,
  }) async {
    final callIndex = activeIdFetchCalls;
    activeIdFetchCalls += 1;
    activeIdOffsets.add(offset);
    onActiveIdFetch?.call(callIndex);
    final failure = activeIdResult;
    if (failure != null) return failure;

    return Success(activeIds.skip(offset).take(limit).toList());
  }

  @override
  Future<ResultWrapper<List<DriveItem>>> fetchDriveItems({
    int limit = DriveRepository.drivePageSize,
    int offset = 0,
  }) async {
    fullFetchCalls += 1;
    return Success(fullSnapshot.skip(offset).take(limit).toList());
  }

  @override
  Future<ResultWrapper<List<DriveItem>>> fetchDriveItemsIncremental({
    int limit = DriveRepository.drivePageSize,
    int offset = 0,
  }) async {
    incrementalFetchCalls += 1;
    incrementalStarted?.complete();
    final gate = incrementalGate;
    if (gate != null) await gate.future;

    return Success(incrementalResult.skip(offset).take(limit).toList());
  }

  @override
  Future<ResultWrapper<List<DriveItemTombstone>>>
      fetchDeletedDriveItemsIncremental({
    int limit = DriveRepository.drivePageSize,
    int offset = 0,
  }) async {
    tombstoneFetchCalls += 1;
    final failure = tombstoneResult;
    if (failure != null) return failure;

    return Success(tombstones.skip(offset).take(limit).toList());
  }
}

class _SyncHooks {
  final List<DriveItem> favoriteChanges = [];
  final List<List<int>> removedFavoriteIds = [];
  bool favoritesChanged = true;
  bool failFavoritePersist = false;
  int failFavoritePersistRemaining = 0;
  void Function()? onPersistFavorite;
  int persistFavoriteCalls = 0;
  int invalidateFavoriteProbeCalls = 0;
  final List<ResultWrapper<dynamic>> errors = [];
}

DriveItem _item(int id, String name, String updatedAt, {String? thumb}) {
  return DriveItem(
    id: id,
    type: 'image',
    content: name,
    metadata: thumb == null ? null : {'thumbnail': thumb},
    createdAt: '2026-01-01T00:00:00.000Z',
    updatedAt: updatedAt,
    isFavorite: 0,
  );
}

DriveSyncCoordinator _coordinator(
  DriveRepository repo,
  _SyncHooks hooks,
) {
  return DriveSyncCoordinator(
    repo: repo,
    cacheWriteQueue: CacheWriteQueue(),
    generation: DriveOperationGeneration(),
    onChanged: () {},
    onResultError: (result) async => hooks.errors.add(result),
    onApplyFavoriteChanges: hooks.favoriteChanges.addAll,
    onRemoveFavoriteItems: (ids) async {
      hooks.removedFavoriteIds.add(ids.toList());
      return hooks.favoritesChanged;
    },
    onPersistFavorites: () async {
      hooks.persistFavoriteCalls++;
      hooks.onPersistFavorite?.call();
      if (hooks.failFavoritePersist) throw StateError('persist failed');
      if (hooks.failFavoritePersistRemaining > 0) {
        hooks.failFavoritePersistRemaining -= 1;
        throw StateError('persist failed');
      }
    },
    onInvalidateFavoriteProbe: () => hooks.invalidateFavoriteProbeCalls++,
  );
}

Future<Object?> _captureError(Future<void> future) =>
    future.then<Object?>((_) => null, onError: (Object error) => error);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    installMockSecureStorage();
    installMockPathProvider();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    await CacheService.saveCheckpoint(
      CacheService.kDriveLastSuccessfulSync,
      DateTime.now().toUtc().toIso8601String(),
    );
    await MediaCacheService().clear();
  });

  final bytes = Uint8List.fromList(List<int>.generate(16, (i) => i));

  test(
      '34.7 sync: a partner soft delete is reconciled from the tombstone page '
      'after one shared probe', () async {
    final repo = _FakeSyncRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-02-01T00:00:00.000Z'
      ..incrementalResult = []
      ..tombstones = const [DriveItemTombstone(id: 2, content: 'deleted.png')];
    await StorageService.saveDriveItems([
      _item(1, 'kept.png', '2026-01-31T00:00:00.000Z'),
      _item(2, 'deleted.png', '2026-01-31T00:00:00.000Z'),
    ]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();

    expect(await coordinator.hasChanges(), isTrue);
    await coordinator.sync(epoch: CacheService.checkpointEpoch);

    expect(coordinator.items.map((item) => item.id), [1]);
    expect(repo.fullFetchCalls, 0);
    expect(repo.incrementalFetchCalls, 1);
    expect(repo.tombstoneFetchCalls, 1);
    expect(repo.probeCalls, 1);
    expect(hooks.removedFavoriteIds, [
      [2]
    ]);
    expect(hooks.persistFavoriteCalls, 1);
    expect(hooks.invalidateFavoriteProbeCalls, 1);

    final persisted = await StorageService.getDriveItems();
    expect(persisted.map((item) => item.id), [1]);
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-02-01T00:00:00.000Z');
  });

  test(
      '34.7 sync: an incremental page merges by id and advances the checkpoint '
      'from the observed rows', () async {
    final repo = _FakeSyncRepository()
      ..serverCount = 2
      ..maxUpdatedAt = '2026-02-02T00:00:00.000Z'
      ..incrementalResult = [
        _item(2, 'updated.png', '2026-02-02T00:00:00.000Z')
      ];
    await StorageService.saveDriveItems([
      _item(1, 'one.png', '2026-01-01T00:00:00.000Z'),
      _item(2, 'two.png', '2026-01-01T00:00:00.000Z'),
    ]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();

    expect(await coordinator.hasChanges(), isTrue);
    await coordinator.sync(epoch: CacheService.checkpointEpoch);

    expect(coordinator.items.map((item) => item.id).toSet(), {1, 2});
    expect(
      coordinator.items.firstWhere((item) => item.id == 2).content,
      'updated.png',
    );
    expect(repo.incrementalFetchCalls, 1);
    expect(repo.fullFetchCalls, 0);
    expect(hooks.favoriteChanges.map((item) => item.id), [2]);
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-02-02T00:00:00.000Z');
  });

  test('34.7 sync: loadMore appends one bounded page until the server is read',
      () async {
    final items = [
      for (var id = 45; id >= 1; id--)
        _item(id, 'file-$id.png', '2026-01-01T00:00:00.000Z'),
    ];
    final repo = _FakeSyncRepository()
      ..serverCount = items.length
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..fullSnapshot = items;

    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    await coordinator.sync();

    expect(coordinator.items, hasLength(DriveRepository.drivePageSize));
    expect(coordinator.hasMore, isTrue);

    await coordinator.loadMore();

    expect(coordinator.items, hasLength(45));
    expect(coordinator.hasMore, isFalse);
    expect(repo.fullFetchCalls, 2);
  });

  test(
      '34.7 sync: duplicate and unknown tombstone IDs remove once and rewind '
      'the offset once', () async {
    final repo = _FakeSyncRepository()
      ..serverCount = 3
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z';
    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    coordinator.replaceItems(
      [
        _item(1, 'one.png', '2026-01-01T00:00:00.000Z'),
        _item(2, 'two.png', '2026-01-01T00:00:00.000Z'),
        _item(3, 'three.png', '2026-01-01T00:00:00.000Z'),
      ],
      offset: 3,
    );

    await coordinator.applyTombstones(const [
      DriveItemTombstone(id: 2, content: 'two.png'),
      DriveItemTombstone(id: 2, content: 'two.png'),
      DriveItemTombstone(id: 99),
    ]);

    expect(coordinator.items.map((item) => item.id), [1, 3]);
    expect(coordinator.offset, 2);
    expect(
      hooks.removedFavoriteIds.single.toSet(),
      {2, 99},
      reason: 'duplicates are deduplicated before the favorites callback',
    );
  });

  test(
      '34.7 sync: an absent checkpoint reloads the first active page instead '
      'of querying the tombstone history', () async {
    final repo = _FakeSyncRepository()
      ..serverCount = 2
      ..maxUpdatedAt = '2026-02-01T00:00:00.000Z'
      ..fullSnapshot = [_item(1, 'kept.png', '2026-02-01T00:00:00.000Z')];
    await StorageService.saveDriveItems([
      _item(1, 'kept.png', '2026-01-31T00:00:00.000Z'),
      _item(2, 'stale.png', '2026-01-31T00:00:00.000Z'),
    ]);

    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();
    await coordinator.sync(epoch: CacheService.checkpointEpoch);

    expect(coordinator.items.map((item) => item.id), [1]);
    expect(repo.fullFetchCalls, 1);
    expect(repo.incrementalFetchCalls, 0);
    expect(repo.tombstoneFetchCalls, 0);
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-02-01T00:00:00.000Z');
  });

  test(
      '34.7 sync: tombstones received during an in-flight sync are drained '
      'after it and the checkpoint advances', () async {
    final repo = _FakeSyncRepository()
      ..serverCount = 2
      ..maxUpdatedAt = '2026-02-01T00:00:00.000Z'
      ..incrementalStarted = Completer<void>()
      ..incrementalGate = Completer<void>();
    await StorageService.saveDriveItems([
      _item(1, 'kept.png', '2026-01-31T00:00:00.000Z'),
      _item(2, 'deleted.png', '2026-01-31T00:00:00.000Z'),
    ]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();

    final running = coordinator.sync(epoch: CacheService.checkpointEpoch);
    await repo.incrementalStarted!.future;
    await coordinator.applyTombstones(const [
      DriveItemTombstone(id: 2, content: 'deleted.png'),
    ]);

    expect(coordinator.items.map((item) => item.id).toSet(), {1, 2},
        reason: 'a sync in flight must not lose the tombstone');
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-01-31T00:00:00.000Z');

    repo.incrementalGate!.complete();
    await running;

    expect(coordinator.items.map((item) => item.id), [1]);
    expect(repo.tombstoneFetchCalls, 1);
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-02-01T00:00:00.000Z');
  });

  test(
      '41.11: a missing last-successful-sync removes cached rows whose '
      'tombstones were purged, persists both caches and invalidates media',
      () async {
    await CacheService.clearCheckpoints(
        [CacheService.kDriveLastSuccessfulSync]);
    final kept = _item(1, 'uploads/1/kept.png', '2026-01-31T00:00:00.000Z');
    final gone = _item(2, 'uploads/1/gone.png', '2026-01-31T00:00:00.000Z',
        thumb: 'uploads/1/gone-thumb.png');
    final favoriteGone =
        _item(3, 'uploads/1/fav-gone.png', '2026-01-31T00:00:00.000Z');
    final repo = _FakeSyncRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..activeIds = [1]
      ..fullSnapshot = [kept]
      ..incrementalResult = [];
    await StorageService.saveDriveItems([kept, gone]);
    await StorageService.saveFavoriteItems([gone, favoriteGone], false);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final cache = MediaCacheService();
    for (final key in [
      'uploads/1/kept.png',
      'uploads/1/gone.png',
      'uploads/1/gone-thumb.png',
      'uploads/1/fav-gone.png',
    ]) {
      await cache.manager.putFile(key, bytes);
    }

    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();

    expect(await coordinator.hasChanges(), isTrue);
    await coordinator.sync(epoch: CacheService.checkpointEpoch);

    expect(coordinator.items.map((item) => item.id), [1]);
    expect((await StorageService.getDriveItems()).map((item) => item.id), [1]);
    expect(hooks.removedFavoriteIds.single.toSet(), {2, 3});
    expect(await cache.getCachedFile('uploads/1/kept.png'), isNotNull);
    expect(await cache.getCachedFile('uploads/1/gone.png'), isNull);
    expect(await cache.getCachedFile('uploads/1/gone-thumb.png'), isNull);
    expect(await cache.getCachedFile('uploads/1/fav-gone.png'), isNull);
    expect(repo.activeIdFetchCalls, 1);
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-01-31T00:00:00.000Z');

    final lastSync = await CacheService.getCheckpoint(
        CacheService.kDriveLastSuccessfulSync);
    expect(
      DateTime.now().toUtc().difference(DateTime.parse(lastSync!)).inMinutes,
      lessThan(5),
    );
  });

  test('41.11: an invalid last-successful-sync reconciles the caches', () async {
    await CacheService.saveCheckpoint(
        CacheService.kDriveLastSuccessfulSync, 'not-a-timestamp');
    final kept = _item(1, 'kept.png', '2026-01-31T00:00:00.000Z');
    final gone = _item(2, 'gone.png', '2026-01-31T00:00:00.000Z');
    final repo = _FakeSyncRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..activeIds = [1]
      ..fullSnapshot = [kept]
      ..incrementalResult = [];
    await StorageService.saveDriveItems([kept, gone]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();

    expect(await coordinator.hasChanges(), isTrue);
    await coordinator.sync(epoch: CacheService.checkpointEpoch);

    expect(coordinator.items.map((item) => item.id), [1]);
    expect((await StorageService.getDriveItems()).map((item) => item.id), [1]);
    expect(repo.activeIdFetchCalls, 1);
  });

  test('41.11: exactly 90 days without a successful sync triggers the ID scan',
      () async {
    await CacheService.saveCheckpoint(
      CacheService.kDriveLastSuccessfulSync,
      DateTime.now()
          .toUtc()
          .subtract(const Duration(days: 90))
          .toIso8601String(),
    );
    final kept = _item(1, 'kept.png', '2026-01-31T00:00:00.000Z');
    final gone = _item(2, 'gone.png', '2026-01-31T00:00:00.000Z');
    final repo = _FakeSyncRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..activeIds = [1]
      ..fullSnapshot = [kept]
      ..incrementalResult = [];
    await StorageService.saveDriveItems([kept, gone]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();

    expect(await coordinator.hasChanges(), isTrue);
    await coordinator.sync(epoch: CacheService.checkpointEpoch);

    expect(coordinator.items.map((item) => item.id), [1]);
    expect(repo.activeIdFetchCalls, 1);
  });

  test(
      '41.11: a last successful sync 89 days and 23 hours old keeps the normal '
      'incremental path and refreshes the timestamp', () async {
    final before =
        DateTime.now().toUtc().subtract(const Duration(days: 89, hours: 23));
    await CacheService.saveCheckpoint(
        CacheService.kDriveLastSuccessfulSync, before.toIso8601String());
    final repo = _FakeSyncRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..activeIds = [1]
      ..incrementalResult = [];
    await StorageService.saveDriveItems(
        [_item(1, 'kept.png', '2026-01-31T00:00:00.000Z')]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();

    expect(await coordinator.hasChanges(), isFalse);
    expect(repo.activeIdFetchCalls, 0);
    expect(repo.incrementalFetchCalls, 0);

    final advanced = DateTime.parse(
      (await CacheService.getCheckpoint(
        CacheService.kDriveLastSuccessfulSync,
      ))!,
    );
    expect(advanced.isAfter(before), isTrue);
  });

  test(
      '41.11: a valid timestamp keeps the incremental active/tombstone reads '
      'without scanning active IDs', () async {
    final repo = _FakeSyncRepository()
      ..serverCount = 2
      ..maxUpdatedAt = '2026-02-02T00:00:00.000Z'
      ..activeIds = [1, 2]
      ..incrementalResult = [
        _item(2, 'updated.png', '2026-02-02T00:00:00.000Z')
      ]
      ..tombstones = const [DriveItemTombstone(id: 3, content: 'gone.png')];
    await StorageService.saveDriveItems([
      _item(1, 'one.png', '2026-01-01T00:00:00.000Z'),
      _item(2, 'two.png', '2026-01-01T00:00:00.000Z'),
      _item(3, 'gone.png', '2026-01-01T00:00:00.000Z'),
    ]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();

    expect(await coordinator.hasChanges(), isTrue);
    await coordinator.sync(epoch: CacheService.checkpointEpoch);

    expect(repo.activeIdFetchCalls, 0);
    expect(repo.incrementalFetchCalls, 1);
    expect(repo.tombstoneFetchCalls, 1);
    expect(coordinator.items.map((item) => item.id).toSet(), {1, 2});
    expect(
      coordinator.items.firstWhere((item) => item.id == 2).content,
      'updated.png',
    );
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-02-02T00:00:00.000Z');
  });

  test('41.11: a fresh installation with empty caches skips the ID scan',
      () async {
    await CacheService.clearCheckpoints(
        [CacheService.kDriveLastSuccessfulSync]);
    final repo = _FakeSyncRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-02-01T00:00:00.000Z'
      ..activeIds = [1]
      ..fullSnapshot = [_item(1, 'one.png', '2026-02-01T00:00:00.000Z')]
      ..incrementalResult = [];
    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);

    expect(await coordinator.hasChanges(), isTrue);
    await coordinator.sync(epoch: CacheService.checkpointEpoch);

    expect(repo.activeIdFetchCalls, 0);
    expect(repo.fullFetchCalls, 1);
    expect(coordinator.items.map((item) => item.id), [1]);
    expect(await CacheService.getCheckpoint(CacheService.kDriveLastSuccessfulSync),
        isNotNull);
  });

  test('41.11: the active-ID scan pages 30 at a time and keeps active rows',
      () async {
    await CacheService.clearCheckpoints(
        [CacheService.kDriveLastSuccessfulSync]);
    final activeIds = [for (var id = 65; id >= 1; id--) id];
    final kept = _item(1, 'kept.png', '2026-01-31T00:00:00.000Z');
    final keptTwo = _item(35, 'kept-35.png', '2026-01-31T00:00:00.000Z');
    final gone = _item(99, 'gone.png', '2026-01-31T00:00:00.000Z');
    final repo = _FakeSyncRepository()
      ..serverCount = activeIds.length
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..activeIds = activeIds
      ..incrementalResult = [];
    await StorageService.saveDriveItems([kept, keptTwo, gone]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();

    expect(await coordinator.hasChanges(), isTrue);
    await coordinator.sync(epoch: CacheService.checkpointEpoch);

    expect(repo.activeIdOffsets, [0, 30, 60]);
    expect(repo.activeIdFetchCalls, 3);
    expect(coordinator.items.map((item) => item.id).toSet(), {1, 35});
    expect(
      (await StorageService.getDriveItems()).map((item) => item.id).toSet(),
      {1, 35},
    );
  });

  test(
      '41.11: a probe change during the ID scan aborts without applying '
      'removals or advancing either timestamp', () async {
    await CacheService.clearCheckpoints(
        [CacheService.kDriveLastSuccessfulSync]);
    final kept = _item(1, 'kept.png', '2026-01-31T00:00:00.000Z');
    final gone = _item(2, 'gone.png', '2026-01-31T00:00:00.000Z');
    final repo = _FakeSyncRepository();
    repo
      ..serverCount = 1
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..activeIds = [1]
      ..incrementalResult = []
      ..onActiveIdFetch = (_) {
        repo.maxUpdatedAt = '2026-02-01T00:00:00.000Z';
      };
    await StorageService.saveDriveItems([kept, gone]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();

    expect(await coordinator.hasChanges(), isTrue);
    await coordinator.sync(epoch: CacheService.checkpointEpoch);

    expect(coordinator.items.map((item) => item.id).toSet(), {1, 2});
    expect(
      (await StorageService.getDriveItems()).map((item) => item.id).toSet(),
      {1, 2},
    );
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-01-31T00:00:00.000Z');
    expect(await CacheService.getCheckpoint(CacheService.kDriveLastSuccessfulSync),
        isNull);
    expect(hooks.removedFavoriteIds, isEmpty);
  });

  test('41.11: a failed ID page leaves both timestamps and the caches unchanged',
      () async {
    await CacheService.clearCheckpoints(
        [CacheService.kDriveLastSuccessfulSync]);
    final kept = _item(1, 'kept.png', '2026-01-31T00:00:00.000Z');
    final gone = _item(2, 'gone.png', '2026-01-31T00:00:00.000Z');
    final repo = _FakeSyncRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..activeIdResult =
          const GenericError<List<int>>(message: 'boom', code: 500)
      ..incrementalResult = [];
    await StorageService.saveDriveItems([kept, gone]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();

    expect(await coordinator.hasChanges(), isTrue);
    await coordinator.sync(epoch: CacheService.checkpointEpoch);

    expect(hooks.errors, isNotEmpty);
    expect((await StorageService.getDriveItems()).map((item) => item.id), [1, 2]);
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-01-31T00:00:00.000Z');
    expect(await CacheService.getCheckpoint(CacheService.kDriveLastSuccessfulSync),
        isNull);
  });

  test(
      '41.11: a failed favorites persistence keeps both timestamps and a retry '
      'finishes the reconciliation', () async {
    await CacheService.clearCheckpoints(
        [CacheService.kDriveLastSuccessfulSync]);
    final kept = _item(1, 'kept.png', '2026-01-31T00:00:00.000Z');
    final gone = _item(2, 'gone.png', '2026-01-31T00:00:00.000Z');
    final repo = _FakeSyncRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..activeIds = [1]
      ..incrementalResult = [];
    await StorageService.saveDriveItems([kept, gone]);
    await StorageService.saveFavoriteItems([gone], false);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final hooks = _SyncHooks()..failFavoritePersist = true;
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();

    expect(await coordinator.hasChanges(), isTrue);
    await expectLater(
      coordinator.sync(epoch: CacheService.checkpointEpoch),
      throwsA(isA<StateError>()),
    );

    expect((await StorageService.getDriveItems()).map((item) => item.id), [1],
        reason: 'the drive write completed before the favorites failure');
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-01-31T00:00:00.000Z');
    expect(await CacheService.getCheckpoint(CacheService.kDriveLastSuccessfulSync),
        isNull);

    hooks.failFavoritePersist = false;
    hooks.favoritesChanged = false;

    await coordinator.sync(epoch: CacheService.checkpointEpoch);

    expect(hooks.persistFavoriteCalls, 3);
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-01-31T00:00:00.000Z');
    expect(await CacheService.getCheckpoint(CacheService.kDriveLastSuccessfulSync),
        isNotNull);
  });

  test(
      '47.2: syncIfChanged probes once and reads nothing when the server is '
      'unchanged', () async {
    final repo = _FakeSyncRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..incrementalResult = [];
    await StorageService.saveDriveItems(
        [_item(1, 'kept.png', '2026-01-31T00:00:00.000Z')]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();

    await coordinator.syncIfChanged();

    expect(repo.probeCalls, 1);
    expect(repo.fullFetchCalls, 0);
    expect(repo.incrementalFetchCalls, 0);
    expect(repo.tombstoneFetchCalls, 0);
    expect(coordinator.items.map((item) => item.id), [1]);
  });

  test(
      '47.2: syncIfChanged runs one incremental sync through the shared probe '
      'when the server changed', () async {
    final repo = _FakeSyncRepository()
      ..serverCount = 2
      ..maxUpdatedAt = '2026-02-02T00:00:00.000Z'
      ..incrementalResult = [_item(2, 'new.png', '2026-02-02T00:00:00.000Z')]
      ..tombstones = const [DriveItemTombstone(id: 3, content: 'gone.png')];
    await StorageService.saveDriveItems([
      _item(1, 'one.png', '2026-01-31T00:00:00.000Z'),
      _item(3, 'gone.png', '2026-01-31T00:00:00.000Z'),
    ]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();

    await coordinator.syncIfChanged();

    expect(repo.probeCalls, 1);
    expect(repo.fullFetchCalls, 0);
    expect(repo.incrementalFetchCalls, 1);
    expect(repo.tombstoneFetchCalls, 1);
    expect(coordinator.items.map((item) => item.id).toSet(), {1, 2});
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-02-02T00:00:00.000Z');
  });

  test(
      '47.9: a transient probe failure does not skip a realtime incremental '
      'sync', () async {
    final repo = _FakeSyncRepository()
      ..serverCount = 2
      ..maxUpdatedAt = '2026-02-02T00:00:00.000Z'
      ..incrementalResult = [_item(2, 'new.png', '2026-02-02T00:00:00.000Z')]
      ..tombstones = const [DriveItemTombstone(id: 3, content: 'gone.png')]
      ..probeFailuresRemaining = 1;
    await StorageService.saveDriveItems([
      _item(1, 'one.png', '2026-01-31T00:00:00.000Z'),
      _item(3, 'gone.png', '2026-01-31T00:00:00.000Z'),
    ]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();

    await coordinator.syncIfChanged();

    expect(repo.probeCalls, 2,
        reason: 'the failed gate probe is followed by one sync probe');
    expect(repo.incrementalFetchCalls, 1);
    expect(repo.tombstoneFetchCalls, 1);
    expect(coordinator.items.map((item) => item.id).toSet(), {1, 2});
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-02-02T00:00:00.000Z');
    expect(hooks.errors, isEmpty);
  });

  test(
      '47.9: a realtime request falls back to the incremental sync when the '
      'probe stays unavailable', () async {
    final repo = _FakeSyncRepository()
      ..serverCount = 2
      ..maxUpdatedAt = '2026-02-02T00:00:00.000Z'
      ..incrementalResult = [_item(2, 'new.png', '2026-02-02T00:00:00.000Z')]
      ..tombstones = const [DriveItemTombstone(id: 3, content: 'gone.png')]
      ..probeFailuresRemaining = 10;
    await StorageService.saveDriveItems([
      _item(1, 'one.png', '2026-01-31T00:00:00.000Z'),
      _item(3, 'gone.png', '2026-01-31T00:00:00.000Z'),
    ]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();

    await coordinator.syncIfChanged();

    expect(repo.probeCalls, 2,
        reason: 'gate plus one sync probe, with no retry loop');
    expect(repo.incrementalFetchCalls, 1);
    expect(repo.tombstoneFetchCalls, 1);
    expect(coordinator.items.map((item) => item.id).toSet(), {1, 2});
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-02-02T00:00:00.000Z');
  });

  test(
      '47.9: the cache-first change gate remains conservative when the probe '
      'fails', () async {
    final repo = _FakeSyncRepository()
      ..serverCount = 2
      ..maxUpdatedAt = '2026-02-02T00:00:00.000Z'
      ..incrementalResult = [_item(2, 'new.png', '2026-02-02T00:00:00.000Z')]
      ..probeFailuresRemaining = 5;
    await StorageService.saveDriveItems(
        [_item(1, 'one.png', '2026-01-31T00:00:00.000Z')]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();

    expect(await coordinator.hasChanges(), isFalse);
    expect(repo.probeCalls, 1);
    expect(repo.fullFetchCalls, 0);
    expect(repo.incrementalFetchCalls, 0);
    expect(repo.tombstoneFetchCalls, 0);
  });

  test(
      '47.9: an unavailable probe with no observed changes does not regress '
      'the checkpoint', () async {
    final repo = _FakeSyncRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-02-02T00:00:00.000Z'
      ..incrementalResult = []
      ..probeFailuresRemaining = 10;
    await StorageService.saveDriveItems(
        [_item(1, 'one.png', '2026-01-31T00:00:00.000Z')]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();

    await coordinator.syncIfChanged();

    expect(repo.probeCalls, 2);
    expect(repo.incrementalFetchCalls, 1);
    expect(repo.tombstoneFetchCalls, 1);
    expect(coordinator.items.map((item) => item.id), [1]);
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-01-31T00:00:00.000Z');
  });

  test(
      '47.2: requests arriving during an in-flight sync coalesce into one '
      'follow-up run and are not dropped', () async {
    final repo = _FakeSyncRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-02-01T00:00:00.000Z'
      ..incrementalStarted = Completer<void>()
      ..incrementalGate = Completer<void>()
      ..incrementalResult = [_item(2, 'first.png', '2026-02-01T00:00:00.000Z')];
    await StorageService.saveDriveItems(
        [_item(1, 'one.png', '2026-01-31T00:00:00.000Z')]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();

    final first = coordinator.syncIfChanged();
    await repo.incrementalStarted!.future;
    repo.incrementalStarted = null;

    repo
      ..maxUpdatedAt = '2026-02-02T00:00:00.000Z'
      ..incrementalResult = [
        _item(2, 'first.png', '2026-02-01T00:00:00.000Z'),
        _item(3, 'second.png', '2026-02-02T00:00:00.000Z'),
      ];
    final second = coordinator.syncIfChanged();
    final third = coordinator.syncIfChanged();
    final fourth = coordinator.sync();

    await pumpEventQueue();
    expect(repo.incrementalFetchCalls, 1,
        reason: 'no concurrent sync starts while the first one is in flight');
    expect(coordinator.items.map((item) => item.id), [1]);

    repo.incrementalGate!.complete();
    await Future.wait([first, second, third, fourth]);

    expect(repo.incrementalFetchCalls, 2,
        reason: 'one follow-up run handles all queued requests');
    expect(repo.probeCalls, 2);
    expect(coordinator.items.map((item) => item.id).toSet(), {1, 2, 3});
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-02-02T00:00:00.000Z');
  });

  test(
      '47.5: waitForSync awaits the in-flight single-flight sync and its '
      'queued follow-up run', () async {
    final repo = _FakeSyncRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-02-01T00:00:00.000Z'
      ..incrementalStarted = Completer<void>()
      ..incrementalGate = Completer<void>()
      ..incrementalResult = [_item(2, 'first.png', '2026-02-01T00:00:00.000Z')];
    await StorageService.saveDriveItems(
        [_item(1, 'one.png', '2026-01-31T00:00:00.000Z')]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final hooks = _SyncHooks();
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();

    final first = coordinator.syncIfChanged();
    await repo.incrementalStarted!.future;
    repo.incrementalStarted = null;
    repo
      ..maxUpdatedAt = '2026-02-02T00:00:00.000Z'
      ..incrementalResult = [
        _item(2, 'first.png', '2026-02-01T00:00:00.000Z'),
        _item(3, 'second.png', '2026-02-02T00:00:00.000Z'),
      ];
    final followUp = coordinator.syncIfChanged();

    var waited = false;
    final wait = coordinator.waitForSync().then((_) => waited = true);
    await pumpEventQueue();
    expect(waited, isFalse);
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-01-31T00:00:00.000Z');

    repo.incrementalGate!.complete();
    await Future.wait([first, followUp, wait]);

    expect(waited, isTrue);
    expect(repo.incrementalFetchCalls, 2);
    expect(coordinator.items.map((item) => item.id).toSet(), {1, 2, 3});
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-02-02T00:00:00.000Z');
  });

  test(
      '47.10: a queued request survives a failed in-flight sync and runs '
      'after it', () async {
    final repo = _FakeSyncRepository()
      ..serverCount = 2
      ..maxUpdatedAt = '2026-02-02T00:00:00.000Z'
      ..incrementalStarted = Completer<void>()
      ..incrementalGate = Completer<void>()
      ..incrementalResult = [_item(2, 'new.png', '2026-02-02T00:00:00.000Z')];
    await StorageService.saveDriveItems(
        [_item(1, 'one.png', '2026-01-31T00:00:00.000Z')]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final hooks = _SyncHooks()..failFavoritePersistRemaining = 1;
    final coordinator = _coordinator(repo, hooks);
    await coordinator.loadFromCache();

    final firstOutcome = _captureError(coordinator.syncIfChanged());
    await repo.incrementalStarted!.future;
    repo.incrementalStarted = null;
    final secondOutcome = _captureError(coordinator.syncIfChanged());

    await pumpEventQueue();
    expect(repo.incrementalFetchCalls, 1);

    repo.incrementalGate!.complete();
    final errors = await Future.wait([firstOutcome, secondOutcome]);

    expect(errors, [isA<StateError>(), isA<StateError>()]);
    expect(repo.incrementalFetchCalls, 2,
        reason: 'the queued request runs after the failed run');
    expect(hooks.persistFavoriteCalls, 2);
    expect(repo.probeCalls, 2);
    expect(coordinator.items.map((item) => item.id).toSet(), {1, 2});
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-02-02T00:00:00.000Z');
  });

  test(
      '47.10: repeated sync failures stop at the retry bound and a later '
      'request still succeeds', () async {
    final repo = _FakeSyncRepository()
      ..serverCount = 2
      ..maxUpdatedAt = '2026-02-02T00:00:00.000Z'
      ..incrementalResult = [_item(2, 'new.png', '2026-02-02T00:00:00.000Z')];
    await StorageService.saveDriveItems(
        [_item(1, 'one.png', '2026-01-31T00:00:00.000Z')]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final hooks = _SyncHooks()..failFavoritePersist = true;
    final coordinator = _coordinator(repo, hooks);
    hooks.onPersistFavorite = () {
      if (hooks.persistFavoriteCalls <=
          DriveSyncCoordinator.maxConsecutiveSyncFailures + 1) {
        unawaited(coordinator.syncIfChanged());
      }
    };
    await coordinator.loadFromCache();

    final outcome = _captureError(coordinator.syncIfChanged());
    expect(await outcome, isA<StateError>());
    expect(hooks.persistFavoriteCalls,
        DriveSyncCoordinator.maxConsecutiveSyncFailures);
    expect(repo.incrementalFetchCalls,
        DriveSyncCoordinator.maxConsecutiveSyncFailures);

    hooks
      ..failFavoritePersist = false
      ..onPersistFavorite = null;
    repo
      ..maxUpdatedAt = '2026-02-03T00:00:00.000Z'
      ..incrementalResult = [
        _item(2, 'new.png', '2026-02-02T00:00:00.000Z'),
        _item(3, 'later.png', '2026-02-03T00:00:00.000Z'),
      ];

    await coordinator.syncIfChanged();

    expect(coordinator.items.map((item) => item.id).toSet(), {1, 2, 3});
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-02-03T00:00:00.000Z');
    expect(hooks.persistFavoriteCalls,
        DriveSyncCoordinator.maxConsecutiveSyncFailures + 1);
    expect(repo.incrementalFetchCalls,
        DriveSyncCoordinator.maxConsecutiveSyncFailures + 1);
  });
}
