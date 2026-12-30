import 'package:justus/all_imports.dart';

class DriveSyncCache with CheckpointMixin {
  DriveSyncCache({
    required this.generation,
    required this.cacheWriteQueue,
    required this.driveItems,
  });

  final DriveOperationGeneration generation;
  final CacheWriteQueue cacheWriteQueue;
  final List<DriveItem> Function() driveItems;

  bool canPersist(DriveOperationToken token) => generation.isCurrent(token);

  Future<void> persistSnapshot(
    List<DriveItem> snapshot,
    DriveOperationToken token,
  ) {
    if (!canPersist(token)) return Future.value();

    return cacheWriteQueue.enqueue(() async {
      if (!canPersist(token)) return;
      await StorageService.saveDriveItems(snapshot);
    });
  }

  Future<void> persistDriveCache({DriveOperationToken? token}) {
    final operation = token ?? generation.capture();
    final snapshot = List<DriveItem>.from(driveItems());

    return persistSnapshot(snapshot, operation);
  }

  Future<void> evictMedia(DriveItem? item, {DriveOperationToken? token}) async {
    if (item == null) return;
    final operation = token ?? generation.capture();
    if (!canPersist(operation)) return;
    final cache = MediaCacheService();
    await cache.invalidate(item.content);
    if (!canPersist(operation)) return;
    await cache.invalidate(item.contentThumb);
  }

  Future<void> recordSuccessfulSync(int epoch, DriveOperationToken token) {
    if (!canPersist(token)) return Future.value();
    return CacheService.saveCheckpoint(
      CacheService.kDriveLastSuccessfulSync,
      DateTime.now().toUtc().toIso8601String(),
      epoch: epoch,
    );
  }

  Future<void> saveDriveCheckpointFromProbe(
    DriveChangeProbe? probe,
    List<DriveItem> fallbackItems,
    int epoch, {
    List<DriveItemTombstone> tombstones = const [],
    required DriveOperationToken token,
  }) async {
    if (!canPersist(token)) return;
    if (probe == null) {
      final existing = await CacheService.getCheckpoint(
        CacheService.kDriveItems,
      );
      if (!canPersist(token)) return;
      await saveMaxTimestampCheckpoint(
        checkpointKey: CacheService.kDriveItems,
        timestamps: <String?>[
          existing,
          ...fallbackItems.map((item) => item.updatedAt),
          ...tombstones.map((tombstone) => tombstone.updatedAt),
        ],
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
}
