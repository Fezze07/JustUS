import 'package:supabase_flutter/supabase_flutter.dart' as sb;
import 'package:justus/all_imports.dart';

/// Routes `drive_items` / `drive_item_reactions` events into a
/// [DriveTombstoneBatch].
///
/// A soft-delete UPDATE (`deleted_at` non-null) or a permanent DELETE becomes a
/// tombstone; a `drive_items` INSERT with a parseable id is buffered as an
/// insert id so the uploader's own row can be recognized locally; an active
/// update or a reaction sets the burst's refresh flag. The batch keeps the
/// session generation it was collected under, so a flush that started before
/// `configure()` can never refresh for, or apply stale tombstones to, another
/// identity.
class DriveRealtimeHandler extends RealtimeHandler {
  DriveRealtimeHandler({
    required super.session,
    required this._driveState,
  });

  final DriveState _driveState;

  late final DriveTombstoneBatch _batch = DriveTombstoneBatch(
    sink: _applyBatch,
  );

  @override
  bool isRelevant(sb.PostgresChangePayload payload) =>
      session.isRelevantDrive(payload);

  @override
  void onNewEvent(sb.PostgresChangePayload payload) {
    _batch.useGeneration(session.configGeneration);

    if (payload.table == 'drive_item_reactions') {
      _batch.markRefresh();
      return;
    }

    final eventType = payload.eventType;
    if (eventType == sb.PostgresChangeEvent.insert) {
      final id = rowInt(payload.newRecord, 'id');
      if (id == null) {
        _batch.markRefresh();
      } else {
        _batch.addInsert(id);
      }
      return;
    }
    if (eventType == sb.PostgresChangeEvent.update &&
        payload.newRecord['deleted_at'] == null) {
      _batch.markRefresh();
      return;
    }

    final tombstone = _tombstone(payload);
    if (tombstone == null) {
      _batch.markRefresh();
      return;
    }
    _batch.addTombstone(tombstone);
  }

  Future<void> _applyBatch(
    List<DriveItemTombstone> tombstones,
    List<int> insertIds,
    bool refresh,
    int generation,
  ) async {
    if (generation != session.configGeneration) return;

    if (tombstones.isNotEmpty) {
      await _driveState.applyTombstones(tombstones);
      if (generation != session.configGeneration) return;
    }

    var syncNeeded = refresh;
    if (insertIds.isNotEmpty) {
      await _driveState.waitForInFlightUploads();
      if (generation != session.configGeneration) return;
      if (insertIds.any((id) => !_driveState.containsItem(id))) {
        syncNeeded = true;
      }
    }
    if (!syncNeeded) return;

    if (generation != session.configGeneration) return;
    await _driveState.refreshFromRealtime();
  }

  DriveItemTombstone? _tombstone(sb.PostgresChangePayload payload) {
    final row =
        payload.newRecord.isNotEmpty ? payload.newRecord : payload.oldRecord;
    final fallback = payload.oldRecord;
    final id = rowInt(row, 'id') ?? rowInt(fallback, 'id');
    if (id == null) return null;

    return DriveItemTombstone(
      id: id,
      content: _text(row['name']) ?? _text(fallback['name']),
      contentThumb: _thumbnail(row['metadata']) ??
          _thumbnail(fallback['metadata']),
      updatedAt: row['updated_at']?.toString() ??
          fallback['updated_at']?.toString() ??
          '',
      deletedAt:
          row['deleted_at']?.toString() ?? fallback['deleted_at']?.toString(),
    );
  }

  String? _text(Object? value) {
    final text = value?.toString().trim();
    return text == null || text.isEmpty ? null : text;
  }

  String? _thumbnail(Object? metadata) {
    if (metadata is! Map) return null;
    return _text(metadata['thumbnail']);
  }

  @override
  void clear() {
    _batch.clear();
  }

  @override
  void dispose() {
    _batch.clear();
  }
}
