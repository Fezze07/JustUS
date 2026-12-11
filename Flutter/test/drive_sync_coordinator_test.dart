import 'dart:async';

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
  int fullFetchCalls = 0;
  int incrementalFetchCalls = 0;
  int tombstoneFetchCalls = 0;
  String maxUpdatedAt = '2026-01-31T00:00:00.000Z';
  List<DriveItem> fullSnapshot = [];
  List<DriveItem> incrementalResult = [];
  List<DriveItemTombstone> tombstones = [];
  ResultWrapper<List<DriveItemTombstone>>? tombstoneResult;
  Completer<void>? incrementalStarted;
  Completer<void>? incrementalGate;

  @override
  Future<ResultWrapper<DriveChangeProbe>> fetchChangeProbe() async {
    probeCalls += 1;
    return Success(DriveChangeProbe(
      maxUpdatedAt: maxUpdatedAt,
      itemCount: serverCount,
    ));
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
  int persistFavoriteCalls = 0;
  int invalidateFavoriteProbeCalls = 0;
  final List<ResultWrapper<dynamic>> errors = [];
}

DriveItem _item(int id, String name, String updatedAt) {
  return DriveItem(
    id: id,
    type: 'image',
    content: name,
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
    onChanged: () {},
    onResultError: (result) async => hooks.errors.add(result),
    onApplyFavoriteChanges: hooks.favoriteChanges.addAll,
    onRemoveFavoriteItems: (ids) async {
      hooks.removedFavoriteIds.add(ids.toList());
      return hooks.favoritesChanged;
    },
    onPersistFavorites: () async => hooks.persistFavoriteCalls++,
    onInvalidateFavoriteProbe: () => hooks.invalidateFavoriteProbeCalls++,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    installMockPathProvider();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
  });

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
}
