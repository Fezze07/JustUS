import 'package:justus/all_imports.dart';

enum DriveChangeOutcome { changed, unchanged, undetermined }

class DriveChangeProbeService {
  DriveChangeProbeService({
    required this.repo,
    required this.generation,
    required this.cache,
  });

  static const Duration probeTtl = Duration(seconds: 10);
  static const Duration staleSyncWindow = Duration(days: 90);

  final DriveRepository repo;
  final DriveOperationGeneration generation;
  final DriveSyncCache cache;

  DriveChangeProbe? _probe;
  DateTime? _probeAt;
  int? _probePartnershipId;

  void invalidate() {
    _probe = null;
    _probeAt = null;
    _probePartnershipId = null;
  }

  Future<DriveChangeProbe?> fetch(DriveOperationToken token) async {
    if (!generation.isCurrent(token)) return null;
    final probe = _probe;
    final at = _probeAt;
    if (probe != null &&
        at != null &&
        _probePartnershipId == token.partnershipId &&
        DateTime.now().difference(at) < probeTtl) {
      return probe;
    }

    final result = await repo.fetchChangeProbe();
    if (!generation.isCurrent(token)) return null;
    final fresh = result.valueOrNull;
    // On error keep serving the cache: an unreachable server must not look like
    // "everything changed" (that would refetch on every tab visit).
    if (fresh == null) return null;

    _probe = fresh;
    _probeAt = DateTime.now();
    _probePartnershipId = token.partnershipId;
    return fresh;
  }

  Future<DriveChangeOutcome> checkChanges({
    required DriveOperationToken token,
    required void Function(int serverCount) onServerCount,
  }) async {
    if (!generation.isCurrent(token)) return DriveChangeOutcome.unchanged;
    final epoch = CacheService.checkpointEpoch;
    final probe = await fetch(token);
    if (!generation.isCurrent(token)) return DriveChangeOutcome.unchanged;
    if (probe == null) return DriveChangeOutcome.undetermined;

    final serverCount = probe.itemCount;
    if (serverCount != null) onServerCount(serverCount);

    final lastSync = await CacheService.getCheckpoint(
      CacheService.kDriveLastSuccessfulSync,
    );
    if (!generation.isCurrent(token)) return DriveChangeOutcome.unchanged;
    final staleSync = isStaleSuccessfulSync(lastSync);
    if (staleSync) {
      final hasCaches = await hasPersistedCaches();
      if (!generation.isCurrent(token)) return DriveChangeOutcome.unchanged;
      if (hasCaches) return DriveChangeOutcome.changed;
    }

    final serverMax = probe.maxUpdatedAt;
    // An empty server has nothing to load, and its EMPTY checkpoint must not
    // force a refetch on every visit.
    if (serverMax == null) {
      if (!staleSync) await cache.recordSuccessfulSync(epoch, token);
      return DriveChangeOutcome.unchanged;
    }

    final checkpoint = await CacheService.getCheckpoint(
      CacheService.kDriveItems,
    );
    if (!generation.isCurrent(token)) return DriveChangeOutcome.unchanged;
    if (checkpoint == null || checkpoint == CacheService.kCheckpointEmpty) {
      return DriveChangeOutcome.changed;
    }

    final serverDate = DateTime.tryParse(serverMax);
    final checkpointDate = DateTime.tryParse(checkpoint);
    final changed =
        serverDate != null &&
        checkpointDate != null &&
        serverDate.isAfter(checkpointDate);
    if (!changed && !staleSync) await cache.recordSuccessfulSync(epoch, token);

    return generation.isCurrent(token) && changed
        ? DriveChangeOutcome.changed
        : DriveChangeOutcome.unchanged;
  }

  Future<bool> needsStaleReconciliation() async {
    final lastSync = await CacheService.getCheckpoint(
      CacheService.kDriveLastSuccessfulSync,
    );
    if (!isStaleSuccessfulSync(lastSync)) return false;

    return hasPersistedCaches();
  }

  bool isStaleSuccessfulSync(String? raw) {
    if (raw == null || raw == CacheService.kCheckpointEmpty) return true;
    final lastSync = DateTime.tryParse(raw);
    if (lastSync == null) return true;

    return DateTime.now().toUtc().difference(lastSync.toUtc()) >=
        staleSyncWindow;
  }

  Future<bool> hasPersistedCaches() async {
    final drive = await StorageService.getDriveItems();
    if (drive.isNotEmpty) return true;
    final (favorites, _, _) = await StorageService.getFavoriteItems();

    return favorites.isNotEmpty;
  }
}
