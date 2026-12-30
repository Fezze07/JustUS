import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

class DriveTimelineAnchorRecovery {
  DriveTimelineAnchorRecovery({
    required this.driveState,
    required this.contextManager,
    required this.paginationListener,
    required this.viewportKey,
    required this.isMounted,
    required this.onStateChanged,
    required this.onInvalidateViewportCapture,
    required this.onScheduleViewportCapture,
    required this.onScheduleContextRestore,
    required this.onSchedulePaginationReevaluation,
  });

  final DriveState driveState;
  final DriveTimelineContextManager contextManager;
  final DriveTimelinePaginationListener paginationListener;
  final GlobalKey viewportKey;
  final bool Function() isMounted;
  final VoidCallback onStateChanged;
  final VoidCallback onInvalidateViewportCapture;
  final VoidCallback onScheduleViewportCapture;
  final VoidCallback onScheduleContextRestore;
  final VoidCallback onSchedulePaginationReevaluation;

  int _generation = 0;
  bool _needed = false;

  bool get needed => _needed;

  int get generation => _generation;

  void start() {
    if (!isMounted()) return;
    _needed = true;
    onInvalidateViewportCapture();
    final generation = ++_generation;
    unawaited(_recover(generation));
  }

  void resume() {
    if (!isMounted() || !_needed || paginationListener.hasFailed) return;
    if (driveState.isLoadingMore) return;
    final generation = ++_generation;
    unawaited(_recover(generation));
  }

  void cancel() {
    if (!_needed) return;
    _needed = false;
    _generation++;
  }

  Future<void> _recover(int generation) async {
    if (!isMounted()) return;

    while (isMounted() && generation == _generation && _needed) {
      final anchorId = contextManager.anchor?.itemId;
      if (anchorId == null) {
        finish();
        return;
      }
      if (driveState.driveItems.any((item) => item.id == anchorId)) {
        finish();
        return;
      }
      if (!driveState.hasMore) {
        exhaust(generation);
        return;
      }
      if (paginationListener.hasFailed) return;
      if (driveState.isLoadingMore) return;

      final outcome = await driveState.loadMore();
      if (!isMounted() || generation != _generation) return;
      if (outcome == DrivePaginationOutcome.failed) {
        paginationListener.markFailed();
        return;
      }
      if (outcome == DrivePaginationOutcome.skipped) {
        if (!driveState.hasMore) exhaust(generation);
        return;
      }
    }
  }

  void exhaust(int generation) {
    if (!isMounted()) return;
    _needed = false;
    onStateChanged();
    _recordViewportAfterLayout(generation);
  }

  void finish() {
    if (!isMounted()) return;
    _needed = false;
    _generation++;
    onStateChanged();
    onInvalidateViewportCapture();
    if (contextManager.anchor == null) {
      onScheduleViewportCapture();
      onSchedulePaginationReevaluation();
      return;
    }
    onScheduleContextRestore();
    onSchedulePaginationReevaluation();
  }

  void _recordViewportAfterLayout(int generation) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!isMounted() || generation != _generation) return;
      contextManager.recordViewport(viewportKey: viewportKey);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void reset() {
    _needed = false;
    _generation++;
  }
}
