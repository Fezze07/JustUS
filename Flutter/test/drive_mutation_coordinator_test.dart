import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';

/// Focused coverage for 34.7: uploads, optimistic delete, reactions and
/// favorite toggles isolated from the synchronization pipeline.
class _FakeMutationRepository extends DriveRepository {
  DriveItem uploadItem = _item(3);
  ResultWrapper<DriveItem>? uploadResult;
  ResultWrapper<void> deleteResult = const Success<void>(null);
  ResultWrapper<void> reactionResult = const Success<void>(null);
  ResultWrapper<void> favoriteResult = const Success<void>(null);

  int uploadCalls = 0;
  final List<int> deletedIds = [];
  final List<String> reactionCalls = [];
  int favoriteCalls = 0;

  @override
  Future<ResultWrapper<DriveItem>> uploadDriveItemToR2({
    required String filePath,
    required MediaType type,
    String? mimeType,
  }) async {
    uploadCalls += 1;
    return uploadResult ?? Success(uploadItem);
  }

  @override
  Future<ResultWrapper<void>> deleteDriveItem(int id) async {
    deletedIds.add(id);
    return deleteResult;
  }

  @override
  Future<ResultWrapper<void>> addReaction(int driveItemId, String emoji) async {
    reactionCalls.add(emoji);
    return reactionResult;
  }

  @override
  Future<ResultWrapper<void>> toggleFavorite(
      int driveItemId, bool isFavorite) async {
    favoriteCalls += 1;
    return favoriteResult;
  }
}

DriveItem _item(int id,
    {int isFavorite = 0, List<String> reactions = const []}) {
  return DriveItem(
    id: id,
    type: 'image',
    content: 'uploads/$id/original.jpg',
    createdAt: DateTime.utc(2026).add(Duration(minutes: id)).toIso8601String(),
    updatedAt: '2026-01-31T00:00:00.000Z',
    isFavorite: isFavorite,
    reactions: reactions,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeMutationRepository repo;
  late DriveSyncCoordinator sync;
  late DriveFavoritesCoordinator favorites;
  late DriveMutationCoordinator mutations;

  setUp(() {
    installMockSecureStorage();
    installMockPathProvider();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();

    repo = _FakeMutationRepository();
    final generation = DriveOperationGeneration();
    sync = DriveSyncCoordinator(
      repo: repo,
      cacheWriteQueue: CacheWriteQueue(),
      generation: generation,
      onChanged: () {},
      onResultError: (_) async {},
      onApplyFavoriteChanges: (_) {},
      onRemoveFavoriteItems: (_) async => false,
      onPersistFavorites: () async {},
      onInvalidateFavoriteProbe: () {},
    );
    favorites = DriveFavoritesCoordinator(
      repo: repo,
      cacheWriteQueue: CacheWriteQueue(),
      generation: generation,
      onChanged: () {},
      onResultError: (_) async {},
    );
    mutations = DriveMutationCoordinator(
      repo: repo,
      sync: sync,
      favorites: favorites,
      generation: generation,
      onChanged: () {},
      onResultError: (_) async {},
    );
  });

  test('34.7 upload: a confirmed R2 item is inserted at the top and cached',
      () async {
    repo.uploadItem = _item(3);

    final uploaded = await mutations.upload(
      filePath: 'local.png',
      type: MediaType.image,
      mimeType: 'image/png',
    );

    expect(uploaded?.id, 3);
    expect(sync.items.map((item) => item.id), [3]);
    expect(sync.offset, 1);
    expect(repo.uploadCalls, 1);

    final persisted = await StorageService.getDriveItems();
    expect(persisted.map((item) => item.id), [3]);
  });

  test('34.7 delete: confirmation removes the item and its favorites entry',
      () async {
    final kept = _item(2);
    final removed = _item(1, isFavorite: 1);
    sync.replaceItems([removed, kept], offset: 2);
    favorites.replaceItems([removed], offset: 1);

    final deleted = await mutations.delete(1);

    expect(deleted, isTrue);
    expect(repo.deletedIds, [1]);
    expect(sync.items.map((item) => item.id), [2]);
    expect(favorites.items, isEmpty);
    expect((await StorageService.getDriveItems()).map((item) => item.id), [2]);
  });

  test('34.7 delete: a failed server call restores both list snapshots',
      () async {
    final removed = _item(1, isFavorite: 1);
    sync.replaceItems([removed], offset: 1);
    favorites.replaceItems([removed], offset: 1);
    repo.deleteResult = const GenericError<void>(message: 'nope', code: 500);

    await expectLater(
      mutations.delete(1),
      throwsA(isA<GenericError<dynamic>>()),
    );

    expect(sync.items.map((item) => item.id), [1]);
    expect(sync.offset, 1);
    expect(favorites.items.map((item) => item.id), [1]);
    expect(favorites.offset, 1);
    expect((await StorageService.getDriveItems()).map((item) => item.id), [1]);
  });

  test(
      '34.7 reaction: a changed reaction replaces this session\'s previous '
      'emoji in both loaded lists', () async {
    final item = _item(1, reactions: ['💚']);
    sync.replaceItems([item], offset: 1);
    favorites.replaceItems([item], offset: 1);

    expect(await mutations.addReaction(1, '😀'), isTrue);
    expect(await mutations.addReaction(1, '😂'), isTrue);

    expect(sync.items.first.reactions, ['💚', '😂']);
    expect(favorites.items.first.reactions, ['💚', '😂']);
    expect(repo.reactionCalls, ['😀', '😂']);
  });

  test('34.7 favorite: toggling adds then removes the item from favorites',
      () async {
    final item = _item(1);
    sync.replaceItems([item], offset: 1);

    expect(await mutations.toggleFavorite(1), isTrue);
    expect(sync.items.first.isFavorite, 1);
    expect(favorites.items.map((favorite) => favorite.id), [1]);

    expect(await mutations.toggleFavorite(1), isFalse);
    expect(sync.items.first.isFavorite, 0);
    expect(favorites.items, isEmpty);
    expect(repo.favoriteCalls, 2);
  });

  test(
      '34.7 favorite: a failed toggle restores the item and favorites snapshot',
      () async {
    final item = _item(1);
    sync.replaceItems([item], offset: 1);
    repo.favoriteResult = const GenericError<void>(message: 'nope', code: 500);

    await expectLater(
      mutations.toggleFavorite(1),
      throwsA(isA<GenericError<dynamic>>()),
    );

    expect(sync.items.first.isFavorite, 0);
    expect(favorites.items, isEmpty);
    expect(favorites.offset, 0);
  });
}
