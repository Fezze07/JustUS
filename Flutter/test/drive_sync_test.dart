import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';
import 'test_helpers/settle_helpers.dart';

/// Regression tests for 4.4 / F-SC7: incremental drive sync must detect
/// server-side deletions via a row-count comparison, falling back to a full
/// refetch whose merge drops the stale local rows.
class _FakeDriveRepository extends DriveRepository {
  int serverCount = 0;
  int probeCalls = 0;
  int fullFetchCalls = 0;
  final List<int> fullFetchOffsets = [];
  int incrementalFetchCalls = 0;
  String maxUpdatedAt = '2026-01-31T00:00:00.000Z';
  List<DriveItem> fullSnapshot = [];
  List<DriveItem> incrementalResult = [];
  Completer<void>? fullFetchStarted;
  Completer<void>? fullFetchGate;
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
    fullFetchOffsets.add(offset);
    fullFetchStarted?.complete();
    final fullGate = fullFetchGate;
    if (fullGate != null) await fullGate.future;

    return Success(fullSnapshot.skip(offset).take(limit).toList());
  }

  @override
  Future<ResultWrapper<List<DriveItem>>> fetchDriveItemsIncremental({
    int limit = DriveRepository.drivePageSize,
    int offset = 0,
  }) async {
    incrementalFetchCalls += 1;
    incrementalStarted?.complete();
    final incrementalGate = this.incrementalGate;
    if (incrementalGate != null) await incrementalGate.future;

    return Success(incrementalResult.skip(offset).take(limit).toList());
  }

  List<DriveItemTombstone> tombstones = [];
  int tombstoneFetchCalls = 0;
  ResultWrapper<List<DriveItemTombstone>>? tombstoneResult;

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

  @override
  Future<ResultWrapper<void>> toggleFavorite(
      int driveItemId, bool isFavorite) async {
    favoriteCalls += 1;
    favoriteStarted?.complete();
    final gate = favoriteGate;
    if (gate != null) return await gate.future;
    return const Success<void>(null);
  }

  int favoriteCalls = 0;
  Completer<void>? favoriteStarted;
  Completer<ResultWrapper<void>>? favoriteGate;

  final List<String> reactionCalls = [];

  @override
  Future<ResultWrapper<void>> addReaction(int driveItemId, String emoji) async {
    reactionCalls.add(emoji);
    reactionStarted?.complete();
    final gate = reactionGate;
    if (gate != null) return await gate.future;

    return const Success<void>(null);
  }

  Completer<void>? reactionStarted;
  Completer<ResultWrapper<void>>? reactionGate;

  ResultWrapper<void> deleteResult = const Success<void>(null);
  final List<int> deletedIds = [];
  Completer<void>? deleteStarted;
  Completer<ResultWrapper<void>>? deleteGate;

  @override
  Future<ResultWrapper<void>> deleteDriveItem(int id) async {
    deletedIds.add(id);
    deleteStarted?.complete();
    final gate = deleteGate;
    if (gate != null) return await gate.future;
    return deleteResult;
  }

  Completer<ResultWrapper<DriveItem>>? uploadGate;
  ResultWrapper<DriveItem>? uploadResult;

  @override
  Future<ResultWrapper<DriveItem>> uploadDriveItemToR2({
    required String filePath,
    required MediaType type,
    String? mimeType,
  }) async {
    final gate = uploadGate;
    if (gate != null) return await gate.future;
    return uploadResult ??
        const GenericError<DriveItem>(message: 'no upload fixture', code: 500);
  }
}

DriveItem _item(int id, String name, String updatedAt,
    {int isFavorite = 0,
    List<String> reactions = const [],
    String? thumb}) {
  return DriveItem.fromJson({
    'id': id,
    'name': name,
    'type': 'image',
    'created_at': '2026-01-01T00:00:00.000Z',
    'updated_at': updatedAt,
    'is_favorite': isFavorite,
    'reactions': reactions,
    if (thumb != null) 'metadata': {'thumbnail': thumb},
  });
}

DriveItemTombstone _tombstone(int id, String name, {String? thumb}) {
  return DriveItemTombstone(
    id: id,
    content: name,
    contentThumb: thumb,
    updatedAt: '2026-02-01T00:00:00.000Z',
    deletedAt: '2026-02-01T00:00:00.000Z',
  );
}

final Uint8List _bytes = Uint8List.fromList(List<int>.generate(64, (i) => i));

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

  test(
      'F-SC7: a partner soft delete moves the probe cursor and the tombstone '
      'drops the stale local row and advances the checkpoint', () async {
    final repo = _FakeDriveRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-02-01T00:00:00.000Z'
      ..fullSnapshot = [_item(1, 'kept.png', '2026-01-31T00:00:00.000Z')]
      ..incrementalResult = []
      ..tombstones = [_tombstone(2, 'uploads/1/deleted-by-partner.png')];
    await StorageService.saveDriveItems([
      _item(1, 'kept.png', '2026-01-31T00:00:00.000Z'),
      _item(2, 'deleted-by-partner.png', '2026-01-31T00:00:00.000Z'),
    ]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final state = DriveState(repository: repo);
    await state.initialLoad();
    await state.waitForSync();

    expect(state.driveItems.map((i) => i.id), [1]);
    expect(repo.fullFetchCalls, 0);
    expect(repo.incrementalFetchCalls, 1);
    expect(repo.tombstoneFetchCalls, 1);
    final persisted = await StorageService.getDriveItems();
    expect(persisted.map((i) => i.id), [1]);
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-02-01T00:00:00.000Z');
    // The revalidation gate and the sync share one probe.
    expect(repo.probeCalls, 1);

    state.clear();
  });

  test(
      'F-SC7: active changes keep the incremental cursor path '
      '(no full refetch)', () async {
    final repo = _FakeDriveRepository()
      ..serverCount = 2
      ..maxUpdatedAt = '2026-02-02T00:00:00.000Z'
      ..incrementalResult = [
        _item(2, 'updated.png', '2026-02-02T00:00:00.000Z')
      ]
      ..fullSnapshot = [];
    await StorageService.saveDriveItems([
      _item(1, 'one.png', '2026-01-01T00:00:00.000Z'),
      _item(2, 'two.png', '2026-01-01T00:00:00.000Z'),
    ]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final state = DriveState(repository: repo);
    await state.initialLoad();
    await state.waitForSync();

    expect(state.driveItems.map((i) => i.id).toSet(), {1, 2});
    expect(
      state.driveItems.firstWhere((i) => i.id == 2).content,
      'updated.png',
    );
    expect(repo.incrementalFetchCalls, 1);
    expect(repo.fullFetchCalls, 0);
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-02-02T00:00:00.000Z');
    // initialLoad and the sync share the memoized probe: one round trip.
    expect(repo.probeCalls, 1);

    state.clear();
  });

  test(
      're-entering the drive tab within the probe TTL does not re-probe, and a '
      'local mutation invalidates the probe at once', () async {
    final repo = _FakeDriveRepository()
      ..serverCount = 2
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..incrementalResult = []
      ..fullSnapshot = [];
    await StorageService.saveDriveItems([
      _item(1, 'one.png', '2026-01-31T00:00:00.000Z'),
      _item(2, 'two.png', '2026-01-31T00:00:00.000Z'),
    ]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final state = DriveState(repository: repo);
    await state.initialLoad();
    await state.initialLoad();
    expect(repo.probeCalls, 1, reason: 'the second visit is throttled');

    // An optimistic local write makes the memoized probe stale immediately.
    await state.toggleFavorite(1);
    await state.initialLoad();
    expect(repo.probeCalls, 2);

    state.clear();
  });

  test('waitForInFlightUploads waits for the upload and its local insertion',
      () async {
    final repo = _FakeDriveRepository()
      ..serverCount = 0
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z';
    final gate = Completer<ResultWrapper<DriveItem>>();
    repo.uploadGate = gate;
    final uploaded = _item(5, 'uploads/5/a.png', '2026-02-01T00:00:00.000Z');
    final state = DriveState(repository: repo);

    final upload = state.addFileItemR2(
      filePath: 'local.png',
      mimeType: 'image/png',
    );
    await settleMicrotasks();
    expect(state.isUploading, isTrue);
    expect(state.containsItem(5), isFalse);

    var waited = false;
    final wait = state.waitForInFlightUploads().then((_) => waited = true);
    await settleMicrotasks();
    expect(waited, isFalse);

    gate.complete(Success(uploaded));
    await upload;
    await wait;

    expect(waited, isTrue);
    expect(state.isUploading, isFalse);
    expect(state.containsItem(5), isTrue);
    expect(state.driveItems.map((item) => item.id), contains(5));

    state.clear();
  });

  test(
      'waitForInFlightUploads resolves after a failed upload without a local '
      'item', () async {
    final repo = _FakeDriveRepository()
      ..serverCount = 0
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z';
    final gate = Completer<ResultWrapper<DriveItem>>();
    repo.uploadGate = gate;
    final state = DriveState(repository: repo);

    final upload = state.addFileItemR2(
      filePath: 'local.png',
      mimeType: 'image/png',
    );
    await settleMicrotasks();
    var waited = false;
    final wait = state.waitForInFlightUploads().then((_) => waited = true);
    await settleMicrotasks();
    expect(waited, isFalse);

    gate.complete(
      const GenericError<DriveItem>(message: 'upload failed', code: 500),
    );
    await upload;
    await wait;

    expect(waited, isTrue);
    expect(state.isUploading, isFalse);
    expect(state.containsItem(5), isFalse);
    expect(state.driveItems, isEmpty);

    state.clear();
  });

  test('a successful delete returns true and raises the confirmation message',
      () async {
    final repo = _FakeDriveRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..fullSnapshot = [_item(1, 'a.png', '2026-01-01T00:00:00.000Z')]
      ..incrementalResult = [];
    await StorageService.saveDriveItems([
      _item(1, 'a.png', '2026-01-01T00:00:00.000Z'),
    ]);

    final state = DriveState(repository: repo);
    await state.initialLoad();
    await state.waitForSync();

    final deleted = await state.deleteItem(1);

    expect(deleted, isTrue);
    expect(repo.deletedIds, [1]);
    expect(state.driveItems, isEmpty);
    expect(state.message, LanguageHelper.appLoc.drive_deleted);

    state.clear();
  });

  test('a failed delete rolls the item back and returns false', () async {
    final repo = _FakeDriveRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..fullSnapshot = [_item(1, 'a.png', '2026-01-01T00:00:00.000Z')]
      ..incrementalResult = []
      ..deleteResult = const GenericError<void>(message: 'nope', code: 500);
    await StorageService.saveDriveItems([
      _item(1, 'a.png', '2026-01-01T00:00:00.000Z'),
    ]);

    final state = DriveState(repository: repo);
    await state.initialLoad();
    await state.waitForSync();

    final deleted = await state.deleteItem(1);

    expect(deleted, isFalse);
    expect(state.driveItems.map((i) => i.id), [1],
        reason: 'the optimistic removal must be rolled back on failure');

    state.clear();
  });

  test('a successful delete evicts the cached original and thumbnail',
      () async {
    final repo = _FakeDriveRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..fullSnapshot = [
        _item(1, 'uploads/1/a.png', '2026-01-01T00:00:00.000Z',
            thumb: 'uploads/1/a-thumb.png')
      ]
      ..incrementalResult = [];
    await StorageService.saveDriveItems([
      _item(1, 'uploads/1/a.png', '2026-01-01T00:00:00.000Z',
          thumb: 'uploads/1/a-thumb.png'),
    ]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final cache = MediaCacheService();
    await cache.manager.putFile('uploads/1/a.png', _bytes);
    await cache.manager.putFile('uploads/1/a-thumb.png', _bytes);

    final state = DriveState(repository: repo);
    await state.initialLoad();
    await state.waitForSync();

    expect(await cache.getCachedFile('uploads/1/a.png'), isNotNull);

    expect(await state.deleteItem(1), isTrue);

    expect(await cache.getCachedFile('uploads/1/a.png'), isNull);
    expect(await cache.getCachedFile('uploads/1/a-thumb.png'), isNull);

    state.clear();
  });

  test('a partner delete evicts the removed item media from the cache',
      () async {
    final kept = _item(1, 'uploads/1/kept.png', '2026-01-01T00:00:00.000Z');
    final gone = _item(2, 'uploads/1/gone.png', '2026-01-01T00:00:00.000Z');
    final repo = _FakeDriveRepository()
      ..serverCount = 2
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..fullSnapshot = [kept, gone]
      ..incrementalResult = [];
    await StorageService.saveDriveItems([kept, gone]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final cache = MediaCacheService();
    await cache.manager.putFile('uploads/1/kept.png', _bytes);
    await cache.manager.putFile('uploads/1/gone.png', _bytes);

    final state = DriveState(repository: repo);
    await state.initialLoad();
    await state.waitForSync();

    repo
      ..serverCount = 1
      ..maxUpdatedAt = '2026-02-01T00:00:00.000Z'
      ..incrementalResult = []
      ..tombstones = [_tombstone(2, 'uploads/1/gone.png')];
    await state.refreshFromRealtime();

    expect(await cache.getCachedFile('uploads/1/gone.png'), isNull,
        reason: 'the partner deleted this item, so its media must be dropped');
    expect(await cache.getCachedFile('uploads/1/kept.png'), isNotNull,
        reason: 'still-present media must stay cached');

    state.clear();
  });

  test(
      'a force refresh reloads page one without scanning the rest of the '
      'drive or evicting media outside the visible page', () async {
    final cachedItems = List.generate(
        45,
        (i) =>
            _item(i + 1, 'uploads/1/${i + 1}.png', '2026-01-01T00:00:00.000Z'));
    final repo = _FakeDriveRepository()
      ..serverCount = cachedItems.length
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..fullSnapshot = cachedItems
      ..incrementalResult = [];
    await StorageService.saveDriveItems(cachedItems);
    // A pull-to-refresh clears the cursor while keeping the cached pages.
    await CacheService.clearCheckpoints([CacheService.kDriveItems]);

    final cache = MediaCacheService();
    await cache.manager.putFile('uploads/1/41.png', _bytes);

    final state = DriveState(repository: repo);
    await state.initialLoad();
    await state.waitForSync();

    expect(state.driveItems.length, DriveRepository.drivePageSize,
        reason: 'the gallery still resets to its first page');
    expect(repo.fullFetchCalls, 1,
        reason: 'no second page is read to infer deletions');
    expect(repo.tombstoneFetchCalls, 0,
        reason: 'an absent checkpoint does not query the tombstone history');
    expect(await cache.getCachedFile('uploads/1/41.png'), isNotNull,
        reason: 'page two is not a deletion');
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-01-31T00:00:00.000Z');

    state.clear();
  });

  test(
      'the open detail item follows the grid through sync and vanishes with it',
      () async {
    final repo = _FakeDriveRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..incrementalResult = [
        _item(1, 'a.png', '2026-02-02T00:00:00.000Z', reactions: ['❤️'])
      ];
    await StorageService.saveDriveItems([
      _item(1, 'a.png', '2026-01-31T00:00:00.000Z'),
    ]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final state = DriveState(repository: repo);
    await state.initialLoad();
    await state.waitForSync();
    state.loadSingleItem(1);
    expect(state.singleItem?.reactions, isEmpty);

    // A partner reaction arrives through the incremental merge.
    await state.syncDriveItems();

    expect(state.singleItem, same(state.driveItems.single),
        reason:
            'the detail item must be derived from the grid list, not a copy');
    expect(state.singleItem?.reactions, ['❤️']);

    // A partner delete arrives through the realtime incremental sync.
    repo
      ..serverCount = 0
      ..maxUpdatedAt = '2026-02-03T00:00:00.000Z'
      ..incrementalResult = []
      ..tombstones = [_tombstone(1, 'a.png')];
    await state.refreshFromRealtime();

    expect(state.driveItems, isEmpty);
    expect(state.singleItem, isNull,
        reason: 'a vanished row must clear the detail view');

    state.clear();
  });

  test('adding a reaction confirms it and shows on the item', () async {
    final repo = _FakeDriveRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..fullSnapshot = [_item(1, 'a.png', '2026-01-01T00:00:00.000Z')]
      ..incrementalResult = [];
    await StorageService.saveDriveItems([
      _item(1, 'a.png', '2026-01-01T00:00:00.000Z'),
    ]);

    final state = DriveState(repository: repo);
    await state.initialLoad();
    await state.waitForSync();

    await state.addReaction(1, '❤️');

    expect(state.message, LanguageHelper.appLoc.drive_reactionAdded);
    expect(state.driveItems.first.reactions, ['❤️']);

    state.clear();
  });

  test('changing a reaction replaces the previous emoji instead of appending',
      () async {
    final repo = _FakeDriveRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..fullSnapshot = [
        _item(1, 'a.png', '2026-01-01T00:00:00.000Z', reactions: ['💚'])
      ]
      ..incrementalResult = [];
    await StorageService.saveDriveItems([
      _item(1, 'a.png', '2026-01-01T00:00:00.000Z', reactions: ['💚']),
    ]);

    final state = DriveState(repository: repo);
    await state.initialLoad();
    await state.waitForSync();

    await state.addReaction(1, '😀');
    expect(state.driveItems.first.reactions, ['💚', '😀'],
        reason: "the partner's 💚 must survive the first reaction");

    await state.addReaction(1, '😂');
    expect(state.driveItems.first.reactions, ['💚', '😂'],
        reason: 'the caller has one row per item, so 😀 is replaced');
    expect(repo.reactionCalls, ['😀', '😂']);

    state.clear();
  });

  test('toggling favorite confirms added, then removed', () async {
    final repo = _FakeDriveRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..fullSnapshot = [_item(1, 'a.png', '2026-01-01T00:00:00.000Z')]
      ..incrementalResult = [];
    await StorageService.saveDriveItems([
      _item(1, 'a.png', '2026-01-01T00:00:00.000Z'),
    ]);

    final state = DriveState(repository: repo);
    await state.initialLoad();
    await state.waitForSync();

    await state.toggleFavorite(1);
    expect(state.message, LanguageHelper.appLoc.drive_favoriteAdded);
    expect(state.favoriteItems.map((i) => i.id), [1]);

    await state.toggleFavorite(1);
    expect(state.message, LanguageHelper.appLoc.drive_favoriteRemoved);
    expect(state.favoriteItems, isEmpty);

    state.clear();
  });

  test(
      'a server total above the loaded page is not a deletion and does not '
      'trigger a full refetch on every visit', () async {
    final cached = [
      for (var id = 30; id >= 1; id--)
        _item(id, 'cached-$id.png', '2026-01-31T00:00:00.000Z'),
    ];
    final repo = _FakeDriveRepository()
      ..serverCount = 45
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z';
    await StorageService.saveDriveItems(cached);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final state = DriveState(repository: repo);
    await state.initialLoad();
    await state.waitForSync();

    expect(state.driveItems, hasLength(30));
    expect(state.hasMore, isTrue);
    expect(repo.fullFetchCalls, 0);
    expect(repo.incrementalFetchCalls, 0);

    await state.initialLoad();
    await state.waitForSync();

    expect(repo.fullFetchCalls, 0);
    expect(repo.incrementalFetchCalls, 0);

    state.clear();
  });

  test(
      'incremental sync pages through a full first response before advancing '
      'the checkpoint', () async {
    final cached = [
      _item(1, 'one.png', '2026-01-31T00:00:00.000Z'),
      _item(2, 'two.png', '2026-01-31T00:00:00.000Z'),
    ];
    final changes = [
      for (var id = 10; id < 10 + DriveRepository.drivePageSize; id++)
        _item(id, 'changed-$id.png', '2026-02-01T00:00:00.000Z'),
    ];
    final repo = _FakeDriveRepository()
      ..serverCount = DriveRepository.drivePageSize + cached.length
      ..maxUpdatedAt = '2026-02-01T00:00:00.000Z'
      ..incrementalResult = changes;
    await StorageService.saveDriveItems(cached);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final state = DriveState(repository: repo);
    await state.initialLoad();
    await state.waitForSync();

    expect(repo.incrementalFetchCalls, 2);
    expect(repo.fullFetchCalls, 0);
    expect(state.driveItems,
        hasLength(DriveRepository.drivePageSize + cached.length));
    expect(state.driveItems.first.id, DriveRepository.drivePageSize + 9);
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-02-01T00:00:00.000Z');

    state.clear();
  });

  test('large change sets are read through every page before advancing',
      () async {
    final cached = [
      _item(1, 'one.png', '2026-01-31T00:00:00.000Z'),
    ];
    final changes = [
      for (var id = 10; id < 10 + DriveRepository.drivePageSize * 10; id++)
        _item(id, 'changed-$id.png', '2026-02-01T00:00:00.000Z'),
    ];
    final repo = _FakeDriveRepository()
      ..serverCount = cached.length + changes.length
      ..maxUpdatedAt = '2026-02-01T00:00:00.000Z'
      ..incrementalResult = changes;
    await StorageService.saveDriveItems(cached);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final state = DriveState(repository: repo);
    await state.initialLoad();
    await state.waitForSync();

    expect(repo.incrementalFetchCalls, 11,
        reason: 'ten full pages plus the short page that ends the read');
    expect(repo.fullFetchCalls, 0);
    expect(state.driveItems, hasLength(cached.length + changes.length));
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-02-01T00:00:00.000Z');

    state.clear();
  });

  test(
      'a tombstone batch removes duplicates and unknown IDs once, rewinds the '
      'drive offset, clears the selection and evicts media', () async {
    final repo = _FakeDriveRepository()
      ..serverCount = 10
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..fullSnapshot = [];
    final loaded = [
      _item(1, 'uploads/1/one.png', '2026-01-01T00:00:00.000Z'),
      _item(2, 'uploads/1/two.png', '2026-01-01T00:00:00.000Z',
          thumb: 'uploads/1/two-thumb.png'),
      _item(3, 'uploads/1/three.png', '2026-01-01T00:00:00.000Z'),
    ];
    final persistedFavorite = _item(
      4,
      'uploads/1/four.png',
      '2026-01-01T00:00:00.000Z',
      thumb: 'uploads/1/four-thumb.png',
    );
    await StorageService.saveDriveItems(loaded);
    await StorageService.saveFavoriteItems([
      loaded[1],
      loaded[2],
      persistedFavorite,
    ], false);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final cache = MediaCacheService();
    for (final key in [
      'uploads/1/two.png',
      'uploads/1/two-thumb.png',
      'uploads/1/three.png',
      'uploads/1/four.png',
      'uploads/1/four-thumb.png',
    ]) {
      await cache.manager.putFile(key, _bytes);
    }

    final state = DriveState(repository: repo);
    await state.initialLoad();
    await state.waitForSync();
    state.loadSingleItem(2);
    expect(state.singleItem?.id, 2);

    final applied = await state.applyTombstones([
      _tombstone(2, 'uploads/1/two.png', thumb: 'uploads/1/two-thumb.png'),
      _tombstone(2, 'uploads/1/two.png', thumb: 'uploads/1/two-thumb.png'),
      _tombstone(4, 'uploads/1/four.png', thumb: 'uploads/1/four-thumb.png'),
      const DriveItemTombstone(id: 99),
    ]);

    expect(applied, isTrue);
    expect(state.driveItems.map((i) => i.id).toSet(), {1, 3});
    expect(state.favoriteItems.map((i) => i.id), [3],
        reason: 'the persisted favorites cache is loaded and filtered');
    expect(state.singleItem, isNull,
        reason: 'the open detail item cannot resolve a tombstoned ID');
    expect((await StorageService.getDriveItems()).map((i) => i.id).toSet(),
        {1, 3});
    expect((await StorageService.getFavoriteItems()).$1.map((i) => i.id), [3]);
    expect(await cache.getCachedFile('uploads/1/two.png'), isNull);
    expect(await cache.getCachedFile('uploads/1/two-thumb.png'), isNull);
    expect(await cache.getCachedFile('uploads/1/four.png'), isNull,
        reason: 'an unloaded item falls back to the tombstone media keys');
    expect(await cache.getCachedFile('uploads/1/four-thumb.png'), isNull);
    expect(await cache.getCachedFile('uploads/1/three.png'), isNotNull);

    await state.loadMore();
    expect(repo.fullFetchOffsets, [2],
        reason: 'one removed row rewinds the next page once, not per duplicate');

    state.clear();
  });

  test(
      'a failed tombstone read preserves the checkpoint and does not apply the '
      'active changes', () async {
    final repo = _FakeDriveRepository()
      ..serverCount = 2
      ..maxUpdatedAt = '2026-02-02T00:00:00.000Z'
      ..incrementalResult = [
        _item(2, 'renamed.png', '2026-02-02T00:00:00.000Z')
      ]
      ..tombstoneResult =
          const GenericError<List<DriveItemTombstone>>(message: 'boom', code: 500);
    await StorageService.saveDriveItems([
      _item(1, 'one.png', '2026-01-01T00:00:00.000Z'),
      _item(2, 'two.png', '2026-01-01T00:00:00.000Z'),
    ]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

    final state = DriveState(repository: repo);
    await state.initialLoad();
    await state.waitForSync();

    expect(
      state.driveItems.firstWhere((i) => i.id == 2).content,
      'two.png',
      reason: 'active changes wait for a complete tombstone read',
    );
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-01-31T00:00:00.000Z');
    final persisted = await StorageService.getDriveItems();
    expect(persisted.firstWhere((i) => i.id == 2).content, 'two.png');

    state.clear();
  });

  test(
      '47.6: a sync cleared mid-flight cannot repopulate items, caches or '
      'checkpoints', () async {
    await CacheService.clearCheckpoints(
        [CacheService.kDriveLastSuccessfulSync]);
    final repo = _FakeDriveRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-02-01T00:00:00.000Z'
      ..fullFetchStarted = Completer<void>()
      ..fullFetchGate = Completer<void>()
      ..fullSnapshot = [
        _item(2, 'late.png', '2026-02-01T00:00:00.000Z', isFavorite: 1),
      ];
    final state = DriveState(repository: repo);
    await state.initialLoad();
    await repo.fullFetchStarted!.future;
    repo.fullFetchStarted = null;

    state.clear();
    final wait = state.waitForSync();
    repo.fullFetchGate!.complete();
    await wait;

    expect(state.driveItems, isEmpty);
    expect(state.favoriteItems, isEmpty);
    expect(await StorageService.getDriveItems(), isEmpty);
    final (favoriteItems, hasMore, favoritesCached) =
        await StorageService.getFavoriteItems();
    expect(favoriteItems, isEmpty);
    expect(hasMore, isFalse);
    expect(favoritesCached, isFalse,
        reason: 'a stale sync must not persist the favorites snapshot');
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems), isNull);
    expect(
        await CacheService.getCheckpoint(
            CacheService.kDriveLastSuccessfulSync),
        isNull);

    repo
      ..maxUpdatedAt = '2026-02-02T00:00:00.000Z'
      ..fullSnapshot = [
        _item(3, 'fresh.png', '2026-02-02T00:00:00.000Z'),
      ];
    await state.syncDriveItems(epoch: CacheService.checkpointEpoch);
    await state.waitForSync();

    expect(state.driveItems.map((item) => item.id), [3]);
    expect((await StorageService.getDriveItems()).map((item) => item.id), [3]);
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-02-02T00:00:00.000Z');
    expect(
        await CacheService.getCheckpoint(
            CacheService.kDriveLastSuccessfulSync),
        isNotNull);

    state.clear();
  });

  test(
      '47.6: a late sync from an old partnership cannot write the new cache '
      'namespace', () async {
    await StorageService.savePartnershipId(5);
    await CacheService.saveCheckpoint(
      CacheService.kDriveLastSuccessfulSync,
      DateTime.now().toUtc().toIso8601String(),
    );
    await StorageService.saveDriveItems(
        [_item(1, 'old.png', '2026-01-31T00:00:00.000Z')]);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');
    final repo = _FakeDriveRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-02-01T00:00:00.000Z'
      ..incrementalStarted = Completer<void>()
      ..incrementalGate = Completer<void>()
      ..incrementalResult = [
        _item(2, 'late-old-partner.png', '2026-02-01T00:00:00.000Z'),
      ];
    final state = DriveState(repository: repo);
    await state.initialLoad();
    await repo.incrementalStarted!.future;
    repo.incrementalStarted = null;

    await StorageService.savePartnershipId(9);
    final wait = state.waitForSync();
    repo.incrementalGate!.complete();
    await wait;

    expect(state.driveItems.map((item) => item.id), [1],
        reason: 'the late old-partnership rows are discarded');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('drive_cache:9'), isNull);
    expect(prefs.getString('drive_cache:5'), isNull);
    expect(prefs.getString('chk_drive_items:9'), isNull);
    expect(await StorageService.getDriveItems(), isEmpty);
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems), isNull);

    state.clear();
    repo
      ..serverCount = 1
      ..maxUpdatedAt = '2026-02-02T00:00:00.000Z'
      ..fullSnapshot = [
        _item(3, 'new-partner.png', '2026-02-02T00:00:00.000Z'),
      ];
    await state.syncDriveItems(epoch: CacheService.checkpointEpoch);
    await state.waitForSync();

    expect(state.driveItems.map((item) => item.id), [3]);
    expect((await StorageService.getDriveItems()).map((item) => item.id), [3]);
    expect(prefs.getString('drive_cache:9'), isNotNull);
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
        '2026-02-02T00:00:00.000Z');

    state.clear();
  });

  test(
      '47.7: an upload cleared mid-flight cannot insert, cache or show the '
      'completion message', () async {
    final gate = Completer<ResultWrapper<DriveItem>>();
    final repo = _FakeDriveRepository()
      ..serverCount = 0
      ..uploadGate = gate;
    final state = DriveState(repository: repo);
    final staleItem =
        _item(5, 'uploads/5/stale.png', '2026-02-01T00:00:00.000Z');

    final upload = state.addFileItemR2(
      filePath: 'local.png',
      mimeType: 'image/png',
    );
    await settleMicrotasks();
    expect(state.isUploading, isTrue);
    expect(state.message, LanguageHelper.appLoc.drive_uploadInProgress);

    state.clear();
    expect(state.isUploading, isFalse);
    expect(state.message, isNull);
    expect(state.driveItems, isEmpty);
    await state.waitForInFlightUploads();

    gate.complete(Success(staleItem));
    await upload;
    await settleMicrotasks();

    expect(state.driveItems, isEmpty);
    expect(state.containsItem(5), isFalse);
    expect(await StorageService.getDriveItems(), isEmpty);
    expect(state.message, isNull);
    expect(state.isUploading, isFalse);
    await state.waitForInFlightUploads();

    repo
      ..uploadGate = null
      ..uploadResult = Success(
          _item(7, 'uploads/7/fresh.png', '2026-02-02T00:00:00.000Z'));
    await state.addFileItemR2(
      filePath: 'fresh.png',
      mimeType: 'image/png',
    );
    expect(state.driveItems.map((item) => item.id), [7]);
    expect((await StorageService.getDriveItems()).map((item) => item.id), [7]);
    expect(state.message, LanguageHelper.appLoc.drive_uploadComplete);
    expect(state.isUploading, isFalse);

    state.clear();
  });

  test('47.7: a stale failed upload cannot remove or overwrite a newer item',
      () async {
    final gate = Completer<ResultWrapper<DriveItem>>();
    final repo = _FakeDriveRepository()
      ..serverCount = 0
      ..uploadGate = gate;
    final state = DriveState(repository: repo);

    final staleUpload = state.addFileItemR2(
      filePath: 'local.png',
      mimeType: 'image/png',
    );
    await settleMicrotasks();
    state.clear();

    repo
      ..uploadGate = null
      ..uploadResult = Success(
          _item(7, 'uploads/7/fresh.png', '2026-02-02T00:00:00.000Z'));
    await state.addFileItemR2(
      filePath: 'fresh.png',
      mimeType: 'image/png',
    );
    expect(state.driveItems.map((item) => item.id), [7]);
    expect(state.message, LanguageHelper.appLoc.drive_uploadComplete);

    gate.complete(
      const GenericError<DriveItem>(message: 'stale failure', code: 500),
    );
    await staleUpload;
    await settleMicrotasks();

    expect(state.driveItems.map((item) => item.id), [7]);
    expect((await StorageService.getDriveItems()).map((item) => item.id), [7]);
    expect(state.message, LanguageHelper.appLoc.drive_uploadComplete);
    expect(state.isUploading, isFalse);

    state.clear();
  });

  test(
      '47.7: a stale delete rollback cannot overwrite cleared state or a newer '
      'cache', () async {
    final repo = _FakeDriveRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..fullSnapshot = [_item(1, 'old.png', '2026-01-01T00:00:00.000Z')]
      ..incrementalResult = [];
    final state = DriveState(repository: repo);
    await state.initialLoad();
    await state.waitForSync();
    expect(state.driveItems.map((item) => item.id), [1]);

    final started = Completer<void>();
    final gate = Completer<ResultWrapper<void>>();
    repo
      ..deleteStarted = started
      ..deleteGate = gate;
    final pending = state.deleteItem(1);
    await started.future;
    expect(state.driveItems, isEmpty);

    state.clear();
    repo
      ..uploadGate = null
      ..uploadResult = Success(
          _item(7, 'uploads/7/fresh.png', '2026-02-02T00:00:00.000Z'));
    await state.addFileItemR2(
      filePath: 'fresh.png',
      mimeType: 'image/png',
    );
    expect(state.driveItems.map((item) => item.id), [7]);
    expect(state.message, LanguageHelper.appLoc.drive_uploadComplete);

    gate.complete(
      const GenericError<void>(message: 'delete failed', code: 500),
    );
    expect(await pending, isFalse);
    await settleMicrotasks();

    expect(state.driveItems.map((item) => item.id), [7]);
    expect(state.favoriteItems, isEmpty);
    expect((await StorageService.getDriveItems()).map((item) => item.id), [7]);
    expect(state.message, LanguageHelper.appLoc.drive_uploadComplete);

    state.clear();
  });

  test('47.7: a stale reaction completion cannot modify cleared state',
      () async {
    final repo = _FakeDriveRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..fullSnapshot = [_item(1, 'old.png', '2026-01-01T00:00:00.000Z')]
      ..incrementalResult = [];
    final state = DriveState(repository: repo);
    await state.initialLoad();
    await state.waitForSync();
    expect(state.driveItems.map((item) => item.id), [1]);

    final started = Completer<void>();
    final gate = Completer<ResultWrapper<void>>();
    repo
      ..reactionStarted = started
      ..reactionGate = gate;
    final pending = state.addReaction(1, '\u{1F600}');
    await started.future;

    state.clear();
    repo
      ..uploadGate = null
      ..uploadResult = Success(
          _item(7, 'uploads/7/fresh.png', '2026-02-02T00:00:00.000Z'));
    await state.addFileItemR2(
      filePath: 'fresh.png',
      mimeType: 'image/png',
    );
    expect(state.driveItems.map((item) => item.id), [7]);
    expect(state.message, LanguageHelper.appLoc.drive_uploadComplete);

    gate.complete(const Success<void>(null));
    await pending;
    await settleMicrotasks();

    expect(state.driveItems.map((item) => item.id), [7]);
    expect(state.driveItems.single.reactions, isEmpty);
    expect(state.favoriteItems, isEmpty);
    expect((await StorageService.getDriveItems()).map((item) => item.id), [7]);
    expect(state.message, LanguageHelper.appLoc.drive_uploadComplete);

    state.clear();
  });

  test(
      '47.7: a stale favorite rollback cannot overwrite cleared state or '
      'newer favorites', () async {
    final repo = _FakeDriveRepository()
      ..serverCount = 1
      ..maxUpdatedAt = '2026-01-31T00:00:00.000Z'
      ..fullSnapshot = [_item(1, 'old.png', '2026-01-01T00:00:00.000Z')]
      ..incrementalResult = [];
    final state = DriveState(repository: repo);
    await state.initialLoad();
    await state.waitForSync();
    expect(state.driveItems.map((item) => item.id), [1]);

    final started = Completer<void>();
    final gate = Completer<ResultWrapper<void>>();
    repo
      ..favoriteStarted = started
      ..favoriteGate = gate;
    final pending = state.toggleFavorite(1);
    await started.future;
    expect(state.favoriteItems.map((item) => item.id), [1]);

    state.clear();
    repo
      ..favoriteStarted = null
      ..favoriteGate = null
      ..uploadGate = null
      ..uploadResult = Success(
          _item(7, 'uploads/7/fresh.png', '2026-02-02T00:00:00.000Z'));
    await state.addFileItemR2(
      filePath: 'fresh.png',
      mimeType: 'image/png',
    );
    await state.toggleFavorite(7);
    expect(state.favoriteItems.map((item) => item.id), [7]);
    expect(state.message, LanguageHelper.appLoc.drive_favoriteAdded);

    gate.complete(
      const GenericError<void>(message: 'favorite failed', code: 500),
    );
    await pending;
    await settleMicrotasks();

    expect(state.driveItems.map((item) => item.id), [7]);
    expect(state.favoriteItems.map((item) => item.id), [7]);
    expect((await StorageService.getDriveItems()).map((item) => item.id), [7]);
    final (favorites, _, cached) = await StorageService.getFavoriteItems();
    expect(favorites.map((item) => item.id), [7]);
    expect(cached, isTrue);
    expect(state.message, LanguageHelper.appLoc.drive_favoriteAdded);

    state.clear();
  });
}
