import 'dart:async';

import 'package:justus/all_imports.dart';

/// Applies one coalesced Drive realtime burst: the deduplicated tombstones,
/// the deduplicated INSERT item ids and whether an active item or reaction
/// change still needs a refresh.
typedef DriveRealtimeSink = Future<void> Function(
  List<DriveItemTombstone> tombstones,
  List<int> insertIds,
  bool refresh,
  int generation,
);

/// Trailing-edge batch for `drive_items` / `drive_item_reactions` events.
///
/// Soft deletes (an UPDATE with `deleted_at`) and permanent DELETEs are
/// buffered as tombstones and deduplicated by item id. INSERT item ids are
/// buffered separately and deduplicated, so the sink can skip the uploader's
/// own row once it is loaded. Active item updates and reactions only set a
/// refresh flag. At the trailing edge the buffered work is delivered in one
/// call.
class DriveTombstoneBatch with TrailingEdgeDebounce {
  DriveTombstoneBatch({
    required this.sink,
    this.debounce = const Duration(milliseconds: 150),
  });

  final DriveRealtimeSink sink;

  @override
  final Duration debounce;

  final Map<int, DriveItemTombstone> _tombstones = <int, DriveItemTombstone>{};
  final Set<int> _insertIds = <int>{};
  bool _refresh = false;
  int _generation = -1;
  int _epoch = 0;

  int get pendingTombstoneCount => _tombstones.length;
  bool get refreshPending => _refresh;

  /// Discards a batch belonging to a previous identity and starts one for
  /// [value] when it differs from the current generation.
  void useGeneration(int value) {
    if (_generation == value) return;
    discard();
    _generation = value;
  }

  void addTombstone(DriveItemTombstone tombstone) {
    final existing = _tombstones[tombstone.id];
    _tombstones[tombstone.id] =
        existing == null ? tombstone : _merge(existing, tombstone);
    schedule();
  }

  void addInsert(int id) {
    _insertIds.add(id);
    schedule();
  }

  void markRefresh() {
    _refresh = true;
    schedule();
  }

  @override
  Future<void> flush() async {
    if (_tombstones.isEmpty && _insertIds.isEmpty && !_refresh) return;

    final tombstones = List<DriveItemTombstone>.from(_tombstones.values);
    final insertIds = List<int>.from(_insertIds);
    final refresh = _refresh;
    final generation = _generation;
    final epoch = ++_epoch;
    _tombstones.clear();
    _insertIds.clear();
    _refresh = false;

    try {
      await sink(tombstones, insertIds, refresh, generation);
    } catch (error, stack) {
      // Re-buffer only when the burst still belongs to the active identity and
      // nothing cleared the batch while the flush was in flight.
      if (_epoch == epoch && _generation == generation) {
        for (final tombstone in tombstones) {
          final pending = _tombstones[tombstone.id];
          _tombstones[tombstone.id] =
              pending == null ? tombstone : _merge(tombstone, pending);
        }
        _insertIds.addAll(insertIds);
        _refresh = _refresh || refresh;
      }
      ErrorHandler.handle(error, stackTrace: stack, showUI: false);
    }
  }

  static DriveItemTombstone _merge(
    DriveItemTombstone existing,
    DriveItemTombstone incoming,
  ) {
    return DriveItemTombstone(
      id: incoming.id,
      content: incoming.content ?? existing.content,
      contentThumb: incoming.contentThumb ?? existing.contentThumb,
      updatedAt: incoming.updatedAt.isNotEmpty
          ? incoming.updatedAt
          : existing.updatedAt,
      deletedAt: incoming.deletedAt ?? existing.deletedAt,
    );
  }

  @override
  void discard() {
    _epoch++;
    _tombstones.clear();
    _insertIds.clear();
    _refresh = false;
  }

  void clear() => cancelPending();
}
