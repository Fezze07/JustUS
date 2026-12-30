import 'package:justus/all_imports.dart';

enum DrivePaginationOutcome { loaded, failed, skipped }

class DriveSyncPager {
  DriveSyncPager({
    required this.repo,
    required this.generation,
    required this.onResultError,
  });

  final DriveRepository repo;
  final DriveOperationGeneration generation;
  final Future<void> Function(ResultWrapper<dynamic> result) onResultError;

  /// Every active change since the checkpoint, read until a short page. A
  /// failed page is reported and aborts the sync without advancing the cursor.
  Future<List<DriveItem>?> fetchAllActiveChanges(
    DriveOperationToken token,
  ) async {
    final changes = <DriveItem>[];
    var offset = 0;
    while (true) {
      final result = await repo.fetchDriveItemsIncremental(offset: offset);
      if (!generation.isCurrent(token)) return null;
      final value = result.valueOrNull;
      if (value == null) {
        await onResultError(result);
        return null;
      }
      changes.addAll(value);
      if (value.length < DriveRepository.drivePageSize) return changes;
      offset += value.length;
    }
  }

  /// Every tombstone since the shared checkpoint, read until a short page. The
  /// repository returns an empty page when no checkpoint exists, so the
  /// retained deletion history is never downloaded on a fresh client.
  Future<List<DriveItemTombstone>?> fetchAllTombstones(
    DriveOperationToken token,
  ) async {
    final tombstones = <DriveItemTombstone>[];
    var offset = 0;
    while (true) {
      final result = await repo.fetchDeletedDriveItemsIncremental(
        offset: offset,
      );
      if (!generation.isCurrent(token)) return null;
      final value = result.valueOrNull;
      if (value == null) {
        await onResultError(result);
        return null;
      }
      tombstones.addAll(value);
      if (value.length < DriveRepository.drivePageSize) return tombstones;
      offset += value.length;
    }
  }

  Future<Set<int>?> fetchAllActiveIds(DriveOperationToken token) async {
    final activeIds = <int>{};
    var offset = 0;
    while (true) {
      final result = await repo.fetchActiveDriveItemIds(offset: offset);
      if (!generation.isCurrent(token)) return null;
      final page = result.valueOrNull;
      if (page == null) {
        await onResultError(result);
        return null;
      }
      activeIds.addAll(page);
      if (page.length < DriveRepository.drivePageSize) return activeIds;
      offset += page.length;
    }
  }
}
