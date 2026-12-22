import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_secure_storage.dart';

/// Focused coverage for 34.7: favorites paging, cache revalidation and the
/// drive-refresh merge that keeps the page offset aligned.
class _FakeFavoritesRepository extends DriveRepository {
  List<DriveItem> favoriteItems = [];
  int probeCalls = 0;
  int favoriteFetchCalls = 0;
  String? maxUpdatedAt = '2026-01-31T00:00:00.000Z';
  int itemCount = 0;

  @override
  Future<ResultWrapper<DriveChangeProbe>> fetchFavoriteChangeProbe() async {
    probeCalls += 1;
    return Success(DriveChangeProbe(
      maxUpdatedAt: maxUpdatedAt,
      itemCount: itemCount,
    ));
  }

  @override
  Future<ResultWrapper<List<DriveItem>>> fetchFavoriteDriveItems({
    int limit = DriveRepository.drivePageSize,
    int offset = 0,
  }) async {
    favoriteFetchCalls += 1;
    return Success(favoriteItems.skip(offset).take(limit).toList());
  }
}

DriveItem _item(int id, {int isFavorite = 1, String? content}) {
  return DriveItem(
    id: id,
    type: 'image',
    content: content ?? 'uploads/$id/original.jpg',
    createdAt: DateTime.utc(2026).add(Duration(minutes: id)).toIso8601String(),
    updatedAt: '2026-01-31T00:00:00.000Z',
    isFavorite: isFavorite,
  );
}

DriveFavoritesCoordinator _coordinator(DriveRepository repo) {
  return DriveFavoritesCoordinator(
    repo: repo,
    cacheWriteQueue: CacheWriteQueue(),
    generation: DriveOperationGeneration(),
    onChanged: () {},
    onResultError: (_) async {},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
  });

  test('34.7 favorites: pages independently and stops on a short page',
      () async {
    final favorites = [
      for (var id = 35; id >= 1; id--) _item(id),
    ];
    final repo = _FakeFavoritesRepository()
      ..favoriteItems = favorites
      ..itemCount = favorites.length;

    final coordinator = _coordinator(repo);
    await coordinator.load();

    expect(coordinator.items, hasLength(DriveRepository.drivePageSize));
    expect(coordinator.hasMore, isTrue);
    expect(await CacheService.getCheckpoint(CacheService.kFavoritesItems),
        '2026-01-31T00:00:00.000Z|35');

    await coordinator.loadMore();

    expect(coordinator.items, hasLength(35));
    expect(coordinator.hasMore, isFalse);
    expect(repo.favoriteFetchCalls, 2);
  });

  test(
      '34.7 favorites: cache restore skips the fetch and force bypasses the '
      'revalidation probe', () async {
    final favorites = [
      for (var id = 35; id >= 1; id--) _item(id),
    ];
    final repo = _FakeFavoritesRepository()
      ..favoriteItems = favorites
      ..itemCount = favorites.length;

    final first = _coordinator(repo);
    await first.load();
    expect(repo.favoriteFetchCalls, 1);
    expect(repo.probeCalls, 1);

    final restored = _coordinator(repo);
    await restored.load();
    expect(restored.items, hasLength(DriveRepository.drivePageSize));
    expect(repo.favoriteFetchCalls, 1,
        reason: 'the saved probe checkpoint is unchanged');

    await restored.load(force: true);
    expect(repo.favoriteFetchCalls, 2);
    expect(repo.probeCalls, 3,
        reason: 'the forced path invalidates the probe before fetching');
  });

  test(
      '34.7 favorites: a drive refresh that un-favorites a loaded row removes '
      'it and rewinds the next offset', () async {
    final favorites = [
      for (var id = 35; id >= 1; id--) _item(id),
    ];
    final repo = _FakeFavoritesRepository()
      ..favoriteItems = favorites
      ..itemCount = favorites.length;

    final coordinator = _coordinator(repo);
    await coordinator.load();

    expect(coordinator.offset, DriveRepository.drivePageSize);
    coordinator.applyChangedItems([
      _item(35, isFavorite: 0),
      _item(34, content: 'uploads/34/renamed.jpg'),
    ]);

    expect(coordinator.items.map((item) => item.id), isNot(contains(35)));
    expect(
      coordinator.items.firstWhere((item) => item.id == 34).content,
      'uploads/34/renamed.jpg',
    );
    expect(coordinator.items, hasLength(DriveRepository.drivePageSize - 1));
    expect(coordinator.offset, DriveRepository.drivePageSize - 1);
  });

  test(
      'tombstone removal loads the persisted cache, deduplicates IDs and rewinds '
      'the offset by the rows actually removed', () async {
    final stored = [_item(1), _item(2), _item(3)];
    await StorageService.saveFavoriteItems(stored, true);

    final repo = _FakeFavoritesRepository();
    final coordinator = _coordinator(repo);

    expect(await coordinator.removeTombstonedItems([2, 2, 99]), isTrue);
    expect(coordinator.isLoaded, isTrue,
        reason: 'the persisted cache is loaded even without the screen');
    expect(coordinator.items.map((item) => item.id).toSet(), {1, 3});
    expect(coordinator.offset, 2);
    expect(await coordinator.removeTombstonedItems([99]), isFalse,
        reason: 'an unknown ID changes nothing');
    expect(coordinator.offset, 2);
    expect(repo.favoriteFetchCalls, 0);
  });

  test(
      'a probe with no active favorites (null timestamp) still refetches when '
      'the checkpoint differs', () async {
    final repo = _FakeFavoritesRepository()
      ..favoriteItems = [_item(1)]
      ..itemCount = 1;

    final first = _coordinator(repo);
    await first.load();
    expect(await CacheService.getCheckpoint(CacheService.kFavoritesItems),
        '2026-01-31T00:00:00.000Z|1');

    // The only favorited item is now a tombstone: the probe reports no active
    // favorites (null timestamp, zero count).
    repo.favoriteItems = [];
    repo.maxUpdatedAt = null;
    repo.itemCount = 0;

    final restored = _coordinator(repo);
    await restored.load();

    expect(repo.favoriteFetchCalls, 2);
    expect(restored.items, isEmpty);
  });
}
