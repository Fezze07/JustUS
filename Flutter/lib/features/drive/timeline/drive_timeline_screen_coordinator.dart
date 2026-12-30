import 'dart:async';

import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

class DriveTimelineScreenCoordinator {
  DriveTimelineScreenCoordinator({
    required this.driveState,
    required this.timelineController,
    required this.scrollController,
    required this.isMounted,
    required this.onStateChanged,
  });

  final DriveState driveState;
  final DriveTimelineController timelineController;
  final ScrollController scrollController;
  final bool Function() isMounted;
  final VoidCallback onStateChanged;

  final DriveTimelineContextManager _contextManager =
      DriveTimelineContextManager();
  final GlobalKey viewportKey = GlobalKey();
  late final DriveTimelinePaginationListener _paginationListener;
  late final DriveTimelineAnchorRecovery _anchorRecovery;

  String _driveCollectionSignature = '';
  bool _driveHasMore = false;
  int _handledRealtimeRefreshRevision = 0;
  int _viewportCaptureToken = 0;
  bool _scrollGestureActive = false;
  bool _restoringLevelTransition = false;

  DriveTimelineGroupCompletion? _pendingPaginationTarget;
  bool _completingTimelineGroup = false;
  bool _completeAfterTransition = false;

  DriveFilter _filter = DriveFilter.all;
  bool _timelineTransitioning = false;

  bool get timelineTransitionBlocked =>
      _timelineTransitioning || _contextManager.isRestoring;

  DriveFilter get filter => _filter;

  DriveTimelineContextManager get contextManager => _contextManager;

  DriveTimelinePaginationListener get paginationListener => _paginationListener;

  void init() {
    _driveCollectionSignature = driveCollectionSignature(driveState.driveItems);
    _driveHasMore = driveState.hasMore;
    _handledRealtimeRefreshRevision = driveState.realtimeRefreshRevision;
    driveState.addListener(_onDriveStateChanged);
    timelineController.addListener(_onTimelineLevelChanged);
    _contextManager.addListener(_onTimelineContextChanged);
    _paginationListener = DriveTimelinePaginationListener(
      scrollController: scrollController,
      state: driveState,
      isMounted: isMounted,
      isBlocked: () =>
          _completingTimelineGroup ||
          _anchorRecovery.needed ||
          _timelineTransitioning ||
          _restoringLevelTransition ||
          _contextManager.isJumping,
      onPageStarting: _capturePaginationTarget,
      onPageSettled: _continuePaginationTarget,
      shouldContinueAfterPage: () => shouldContinueAutomaticPagination(
        state: driveState,
        contextManager: _contextManager,
        level: timelineController.level,
        filter: _filter,
      ),
    );
    _anchorRecovery = DriveTimelineAnchorRecovery(
      driveState: driveState,
      contextManager: _contextManager,
      paginationListener: _paginationListener,
      viewportKey: viewportKey,
      isMounted: isMounted,
      onStateChanged: onStateChanged,
      onInvalidateViewportCapture: () => _viewportCaptureToken++,
      onScheduleViewportCapture: _scheduleViewportCapture,
      onScheduleContextRestore: _scheduleContextRestore,
      onSchedulePaginationReevaluation: _schedulePaginationReevaluation,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!isMounted()) return;
      _contextManager.recordViewport(viewportKey: viewportKey);
      _paginationListener.reevaluateAfterLayout();
    });
  }

  void dispose() {
    driveState.removeListener(_onDriveStateChanged);
    _viewportCaptureToken++;
    _anchorRecovery.reset();
    _paginationListener.dispose();
    timelineController.removeListener(_onTimelineLevelChanged);
    _contextManager.removeListener(_onTimelineContextChanged);
    timelineController.dispose();
    scrollController.dispose();
    _contextManager.dispose();
  }

  void _onTimelineContextChanged() {
    if (!isMounted()) return;
    if (!_contextManager.isRestoring) {
      _restoringLevelTransition = false;
    }
    onStateChanged();
  }

  void _onDriveStateChanged() {
    if (!isMounted()) return;
    final state = driveState;

    final signature = driveCollectionSignature(state.driveItems);
    if (signature == _driveCollectionSignature) {
      if (state.hasMore != _driveHasMore) {
        _driveHasMore = state.hasMore;
        _schedulePaginationReevaluation();
      }
      return;
    }
    _driveCollectionSignature = signature;
    _driveHasMore = state.hasMore;
    _viewportCaptureToken++;

    _contextManager.notifyCollectionChanged();

    final refreshRevision = state.realtimeRefreshRevision;
    final refreshedFromRealtime =
        refreshRevision != _handledRealtimeRefreshRevision;
    if (refreshedFromRealtime) {
      _handledRealtimeRefreshRevision = refreshRevision;
    }

    final anchorId = _contextManager.anchor?.itemId;
    final anchorLoaded =
        anchorId != null && state.driveItems.any((item) => item.id == anchorId);

    if (_anchorRecovery.needed) {
      if (anchorId == null || anchorLoaded) {
        _anchorRecovery.finish();
      } else if (!state.hasMore) {
        _anchorRecovery.exhaust(_anchorRecovery.generation);
      } else if (!state.isLoadingMore && !_paginationListener.hasFailed) {
        _anchorRecovery.resume();
      }
      return;
    }

    if (refreshedFromRealtime &&
        anchorId != null &&
        !anchorLoaded &&
        state.hasMore) {
      _anchorRecovery.start();
      return;
    }

    if (!_scrollGestureActive) {
      _scheduleContextRestore();
      if (_contextManager.anchor == null) _scheduleViewportCapture();
    }
    _schedulePaginationReevaluation();
  }

  bool handleScrollNotification(ScrollNotification notification) {
    if (!isMounted() || notification.depth != 0) return false;

    final userScrolled =
        (notification is UserScrollNotification &&
            notification.direction != ScrollDirection.idle) ||
        (notification is ScrollUpdateNotification &&
            !_contextManager.isJumping &&
            (notification.dragDetails != null || _scrollGestureActive) &&
            (notification.scrollDelta?.abs() ?? 0) > 0);

    if (userScrolled) {
      _scrollGestureActive = true;
      _anchorRecovery.cancel();
      _contextManager.recordViewport(
        viewportKey: viewportKey,
        userInitiated: true,
      );
      _scheduleViewportCapture();
    } else if (notification is ScrollUpdateNotification &&
        !_contextManager.isJumping &&
        (notification.scrollDelta?.abs() ?? 0) > 0) {
      _contextManager.notifyContextChanged();
      _scheduleViewportCapture();
    } else if (notification is ScrollEndNotification) {
      if (_scrollGestureActive) {
        _scrollGestureActive = false;
        _contextManager.recordViewport(
          viewportKey: viewportKey,
          userInitiated: true,
        );
        _scheduleViewportCapture();
      } else if (!_contextManager.isRestoring) {
        _scheduleViewportCapture();
      }
    }
    return false;
  }

  void _scheduleViewportCapture() {
    if (!isMounted()) return;
    final token = ++_viewportCaptureToken;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!isMounted() || token != _viewportCaptureToken) return;
      if (_contextManager.isRestoring || _anchorRecovery.needed) return;
      _contextManager.recordViewport(viewportKey: viewportKey);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _restoreContext() {
    _contextManager.restore(
      scrollController: scrollController,
      viewportKey: viewportKey,
      orderedItemIds: _orderedItemIds,
    );
  }

  void _scheduleContextRestore() {
    if (!isMounted() || _anchorRecovery.needed) return;
    _viewportCaptureToken++;
    _restoreContext();
  }

  void _schedulePaginationReevaluation() {
    if (!isMounted()) return;
    if (!shouldContinueAutomaticPagination(
      state: driveState,
      contextManager: _contextManager,
      level: timelineController.level,
      filter: _filter,
    )) {
      return;
    }
    unawaited(_reevaluatePaginationAfterRestoration());
  }

  Future<void> _reevaluatePaginationAfterRestoration() async {
    await _contextManager.waitForRestoration();
    if (!isMounted()) return;
    _paginationListener.reevaluateAfterLayout();
  }

  void _onTimelineLevelChanged() {
    if (!isMounted()) return;

    if (_contextManager.anchor == null ||
        (!_contextManager.isRestoring && !_anchorRecovery.needed)) {
      _contextManager.capture(viewportKey: viewportKey);
    } else {
      _contextManager.notifyContextChanged();
    }
    _anchorRecovery.cancel();
    _viewportCaptureToken++;
    if (timelineController.level == DriveTimelineLevel.photos) {
      final day = _contextManager.dayGroupFor(
        filteredDriveProjection(driveState, _filter).dailyGroups,
      );
      _contextManager.selectDay(day?.key);
    } else {
      _contextManager.selectDay(null);
    }
    onStateChanged();
    _restoringLevelTransition = true;
    _restoreContext();
    if (!_contextManager.isRestoring) {
      _restoringLevelTransition = false;
    }
    unawaited(_completeGroupAfterLevelChange());
  }

  Future<void> _completeGroupAfterLevelChange() async {
    await _contextManager.awaitLayoutAndRestoration();
    if (!isMounted()) return;
    if (_timelineTransitioning) {
      _completeAfterTransition = true;
      return;
    }

    _requestGroupCompletion(driveState);
  }

  void _capturePaginationTarget() {
    if (!isMounted()) return;
    _pendingPaginationTarget = latestGroupCompletion();
  }

  void _continuePaginationTarget() {
    final previous = _pendingPaginationTarget;
    _pendingPaginationTarget = null;
    if (!isMounted()) return;
    if (_anchorRecovery.needed) {
      _anchorRecovery.resume();
      return;
    }
    if (previous == null) return;

    _requestGroupCompletion(driveState, previous: previous);
  }

  void _requestGroupCompletion(
    DriveState state, {
    DriveTimelineGroupCompletion? previous,
  }) {
    if (!isMounted() ||
        _paginationListener.hasFailed ||
        _completingTimelineGroup ||
        _anchorRecovery.needed) {
      return;
    }
    if (_timelineTransitioning) {
      _completeAfterTransition = true;
      return;
    }
    if (_contextManager.isRestoring) {
      unawaited(_requestAfterRestoration(state, previous: previous));
      return;
    }

    final completion = latestGroupCompletion(previous);
    if (!completion.needsMore || state.isLoadingMore || !state.hasMore) return;
    unawaited(_completeGroup(state, completion));
  }

  Future<void> _requestAfterRestoration(
    DriveState state, {
    DriveTimelineGroupCompletion? previous,
  }) async {
    await _contextManager.waitForRestoration();
    if (!isMounted() || _completingTimelineGroup || _timelineTransitioning) {
      return;
    }
    _requestGroupCompletion(state, previous: previous);
  }

  Future<void> _completeGroup(
    DriveState state,
    DriveTimelineGroupCompletion initial,
  ) async {
    _completingTimelineGroup = true;
    if (_contextManager.anchor == null ||
        (!_contextManager.isRestoring && !_anchorRecovery.needed)) {
      _contextManager.capture(viewportKey: viewportKey);
    } else {
      _contextManager.notifyContextChanged();
    }
    var completion = initial;

    try {
      while (isMounted()) {
        if (_paginationListener.hasFailed) break;
        if (_anchorRecovery.needed) break;
        if (_timelineTransitioning) {
          _completeAfterTransition = true;
          break;
        }
        if (_contextManager.isRestoring) {
          await _contextManager.waitForRestoration();
          if (!isMounted()) break;
          continue;
        }

        completion = latestGroupCompletion(completion);
        if (!completion.matchesNavigation(
          timelineController.level,
          timelineController.navigationRevision,
        )) {
          continue;
        }
        if (!completion.needsMore || state.isLoadingMore) break;

        final previous = completion;
        final loadedCount = state.driveItems.length;
        final outcome = await state.loadMore();
        if (!isMounted()) break;
        if (outcome == DrivePaginationOutcome.failed) {
          _paginationListener.markFailed();
          break;
        }
        if (outcome != DrivePaginationOutcome.loaded) break;
        if (state.driveItems.length <= loadedCount) break;

        completion = latestGroupCompletion(previous);
        if (!_contextManager.isRestoring) {
          _restoreContext();
        }
        await _contextManager.awaitLayoutAndRestoration();
      }
    } finally {
      _completingTimelineGroup = false;
      if (isMounted() && _anchorRecovery.needed) {
        _anchorRecovery.resume();
      } else if (isMounted() &&
          _completeAfterTransition &&
          !_timelineTransitioning) {
        _completeAfterTransition = false;
        _requestGroupCompletion(driveState);
      } else if (isMounted()) {
        _schedulePaginationReevaluation();
      }
    }
  }

  void handlePinchZoomIn() {
    if (!isMounted() || timelineTransitionBlocked) return;
    timelineController.zoomIn();
  }

  void handlePinchZoomOut() {
    if (!isMounted() || timelineTransitionBlocked) return;
    timelineController.zoomOut();
  }

  void handleLevelSelected(DriveTimelineLevel level) {
    unawaited(_selectTimelineLevel(level));
  }

  Future<void> _selectTimelineLevel(DriveTimelineLevel target) async {
    if (!isMounted() || timelineTransitionBlocked) return;
    if (timelineController.level == target) return;

    _timelineTransitioning = true;
    onStateChanged();

    try {
      while (isMounted()) {
        final current = timelineController.level;
        if (current == target) break;

        final moved = current.index < target.index
            ? timelineController.zoomIn()
            : timelineController.zoomOut();
        if (!moved) break;

        await _contextManager.awaitLayoutAndRestoration();
      }
    } finally {
      if (isMounted()) {
        _timelineTransitioning = false;
        onStateChanged();
        if (_completeAfterTransition) {
          _completeAfterTransition = false;
          _requestGroupCompletion(driveState);
        }
      } else {
        _timelineTransitioning = false;
        _completeAfterTransition = false;
      }
    }
  }

  /// Item ids in the exact order the Timeline renders the filtered collection.
  ///
  /// Only used by the anchor restoration when the new level has not built the
  /// reference item yet; no state, repository or cache is involved.
  List<int> _orderedItemIds() {
    if (!isMounted()) return const <int>[];
    return orderedDriveItemIds(
      state: driveState,
      contextManager: _contextManager,
      level: timelineController.level,
      filter: _filter,
    );
  }

  void selectFilter(DriveFilter filter) {
    if (!isMounted() || _filter == filter) return;
    _filter = filter;
    onStateChanged();
    _anchorRecovery.cancel();
    _viewportCaptureToken++;
    _contextManager.notifyContextChanged();
    if (!_scrollGestureActive) {
      _scheduleContextRestore();
      if (_contextManager.anchor == null) _scheduleViewportCapture();
    }
    _schedulePaginationReevaluation();
  }
}
