// =============================================================================
// DriveScreen - "Our Memories" Gallery with Violet-Punk Design
// =============================================================================

import 'dart:async';
import 'dart:io';

import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

enum _DriveFilter { all, photos, videos, audio, pdf, likes }

class DriveScreen extends TabScreen {
  const DriveScreen(
      {super.key, required super.tabIndex, required super.tabNotifier});

  @override
  State<DriveScreen> createState() => DriveScreenState();
}

class DriveScreenState extends State<DriveScreen>
    with TabScreenMixin, StateMessageListener<DriveState, DriveScreen> {
  final DriveTimelineController timelineController = DriveTimelineController();
  final DriveTimelineContextManager _contextManager =
      DriveTimelineContextManager();
  final GlobalKey _timelineViewportKey = GlobalKey();
  final ScrollController timelineScrollController = ScrollController();

  late final DriveTimelinePaginationListener _paginationListener;
  DriveState? _driveState;
  String _driveCollectionSignature = '';
  bool _driveHasMore = false;
  int _handledRealtimeRefreshRevision = 0;
  int _viewportCaptureToken = 0;
  int _anchorRecoveryGeneration = 0;
  bool _anchorRecoveryNeeded = false;
  bool _scrollGestureActive = false;
  bool _restoringLevelTransition = false;

  DriveTimelineGroupCompletion? _pendingPaginationTarget;
  bool _completingTimelineGroup = false;
  bool _completeAfterTransition = false;

  _DriveFilter _filter = _DriveFilter.all;
  bool _timelineTransitioning = false;

  bool get _timelineTransitionBlocked =>
      _timelineTransitioning || _contextManager.isRestoring;

  @override
  void initState() {
    super.initState();
    final state = context.read<DriveState>();
    _driveState = state;
    _driveCollectionSignature = _collectionSignature(state.driveItems);
    _driveHasMore = state.hasMore;
    _handledRealtimeRefreshRevision = state.realtimeRefreshRevision;
    state.addListener(_onDriveStateChanged);
    timelineController.addListener(_onTimelineLevelChanged);
    _contextManager.addListener(_onTimelineContextChanged);
    _paginationListener = DriveTimelinePaginationListener(
      scrollController: timelineScrollController,
      state: state,
      isMounted: () => mounted,
      isBlocked: () =>
          _completingTimelineGroup ||
          _anchorRecoveryNeeded ||
          _timelineTransitioning ||
          _restoringLevelTransition ||
          _contextManager.isJumping,
      onPageStarting: _capturePaginationTarget,
      onPageSettled: _continuePaginationTarget,
      shouldContinueAfterPage: _shouldContinueAutomaticPagination,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _contextManager.recordViewport(viewportKey: _timelineViewportKey);
      _paginationListener.reevaluateAfterLayout();
    });
  }

  @override
  void dispose() {
    _driveState?.removeListener(_onDriveStateChanged);
    _driveState = null;
    _viewportCaptureToken++;
    _anchorRecoveryGeneration++;
    _anchorRecoveryNeeded = false;
    _paginationListener.dispose();
    timelineController.removeListener(_onTimelineLevelChanged);
    _contextManager.removeListener(_onTimelineContextChanged);
    timelineController.dispose();
    timelineScrollController.dispose();
    _contextManager.dispose();
    super.dispose();
  }

  void _onTimelineContextChanged() {
    if (!mounted) return;
    if (!_contextManager.isRestoring) {
      _restoringLevelTransition = false;
    }
    setState(() {});
  }

  String _collectionSignature(List<DriveItem> items) {
    final buffer = StringBuffer();
    for (final item in items) {
      buffer
        ..write(item.id)
        ..write('|')
        ..write(item.type)
        ..write('|')
        ..write(item.content)
        ..write('|')
        ..write(item.createdAt)
        ..write('|')
        ..write(item.updatedAt)
        ..write('|')
        ..write(item.isFavorite)
        ..write(';');
    }
    return buffer.toString();
  }

  DriveTimelineProjection _filteredProjection(DriveState state) {
    final items =
        state.driveItems.where(_matchesFilter).toList(growable: false);
    return DriveTimelineProjection.fromItems(items);
  }

  void _onDriveStateChanged() {
    final state = _driveState;
    if (!mounted || state == null) return;

    final signature = _collectionSignature(state.driveItems);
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

    if (_anchorRecoveryNeeded) {
      if (anchorId == null || anchorLoaded) {
        _finishAnchorRecovery();
      } else if (!state.hasMore) {
        _exhaustAnchorRecovery(_anchorRecoveryGeneration);
      } else if (!state.isLoadingMore && !_paginationListener.hasFailed) {
        _resumeAnchorRecovery();
      }
      return;
    }

    if (refreshedFromRealtime &&
        anchorId != null &&
        !anchorLoaded &&
        state.hasMore) {
      _startAnchorRecovery();
      return;
    }

    if (!_scrollGestureActive) {
      _scheduleContextRestore();
      if (_contextManager.anchor == null) _scheduleViewportCapture();
    }
    _schedulePaginationReevaluation();
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (!mounted || notification.depth != 0) return false;

    final userScrolled = (notification is UserScrollNotification &&
            notification.direction != ScrollDirection.idle) ||
        (notification is ScrollUpdateNotification &&
            !_contextManager.isJumping &&
            (notification.dragDetails != null || _scrollGestureActive) &&
            (notification.scrollDelta?.abs() ?? 0) > 0);

    if (userScrolled) {
      _scrollGestureActive = true;
      _cancelAnchorRecovery();
      _contextManager.recordViewport(
        viewportKey: _timelineViewportKey,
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
          viewportKey: _timelineViewportKey,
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
    if (!mounted) return;
    final token = ++_viewportCaptureToken;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || token != _viewportCaptureToken) return;
      if (_contextManager.isRestoring || _anchorRecoveryNeeded) return;
      _contextManager.recordViewport(viewportKey: _timelineViewportKey);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _scheduleContextRestore() {
    if (!mounted || _anchorRecoveryNeeded) return;
    _viewportCaptureToken++;
    _contextManager.restore(
      scrollController: timelineScrollController,
      viewportKey: _timelineViewportKey,
      orderedItemIds: _orderedItemIds,
    );
  }

  void _schedulePaginationReevaluation() {
    if (!mounted || !_shouldContinueAutomaticPagination()) return;
    unawaited(_reevaluatePaginationAfterRestoration());
  }

  bool _shouldContinueAutomaticPagination() {
    if (timelineController.level != DriveTimelineLevel.photos) return true;
    final state = _driveState;
    if (state == null) return true;
    final projection = _filteredProjection(state);
    final day = _contextManager.dayGroupFor(projection.dailyGroups);
    if (day == null) return true;
    final completion = DriveTimelineGroupCompletion.evaluate(
      level: DriveTimelineLevel.photos,
      filteredProjection: projection,
      allItems: state.driveItems,
      selectedDayKey: day.key,
      hasMore: state.hasMore,
    );
    return !completion.isComplete;
  }

  Future<void> _reevaluatePaginationAfterRestoration() async {
    await _contextManager.waitForRestoration();
    if (!mounted) return;
    _paginationListener.reevaluateAfterLayout();
  }

  void _startAnchorRecovery() {
    if (!mounted) return;
    _anchorRecoveryNeeded = true;
    _viewportCaptureToken++;
    final generation = ++_anchorRecoveryGeneration;
    unawaited(_recoverAnchor(generation));
  }

  void _resumeAnchorRecovery() {
    if (!mounted || !_anchorRecoveryNeeded || _paginationListener.hasFailed) {
      return;
    }
    final state = _driveState;
    if (state == null || state.isLoadingMore) return;
    final generation = ++_anchorRecoveryGeneration;
    unawaited(_recoverAnchor(generation));
  }

  void _cancelAnchorRecovery() {
    if (!_anchorRecoveryNeeded) return;
    _anchorRecoveryNeeded = false;
    _anchorRecoveryGeneration++;
  }

  Future<void> _recoverAnchor(int generation) async {
    final state = _driveState;
    if (!mounted || state == null) return;

    while (mounted &&
        generation == _anchorRecoveryGeneration &&
        _anchorRecoveryNeeded) {
      final anchorId = _contextManager.anchor?.itemId;
      if (anchorId == null) {
        _finishAnchorRecovery();
        return;
      }
      if (state.driveItems.any((item) => item.id == anchorId)) {
        _finishAnchorRecovery();
        return;
      }
      if (!state.hasMore) {
        _exhaustAnchorRecovery(generation);
        return;
      }
      if (_paginationListener.hasFailed) return;
      if (state.isLoadingMore) return;

      final outcome = await state.loadMore();
      if (!mounted || generation != _anchorRecoveryGeneration) return;
      if (outcome == DrivePaginationOutcome.failed) {
        _paginationListener.markFailed();
        return;
      }
      if (outcome == DrivePaginationOutcome.skipped) {
        if (!state.hasMore) _exhaustAnchorRecovery(generation);
        return;
      }
    }
  }

  void _exhaustAnchorRecovery(int generation) {
    if (!mounted) return;
    _anchorRecoveryNeeded = false;
    setState(() {});
    _recordViewportAfterLayout(generation);
  }

  void _finishAnchorRecovery() {
    if (!mounted) return;
    _anchorRecoveryNeeded = false;
    _anchorRecoveryGeneration++;
    setState(() {});
    _viewportCaptureToken++;
    if (_contextManager.anchor == null) {
      _scheduleViewportCapture();
      _schedulePaginationReevaluation();
      return;
    }
    _scheduleContextRestore();
    _schedulePaginationReevaluation();
  }

  void _recordViewportAfterLayout(int generation) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _anchorRecoveryGeneration) return;
      _contextManager.recordViewport(viewportKey: _timelineViewportKey);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _onTimelineLevelChanged() {
    if (!mounted) return;

    if (_contextManager.anchor == null ||
        (!_contextManager.isRestoring && !_anchorRecoveryNeeded)) {
      _contextManager.capture(viewportKey: _timelineViewportKey);
    } else {
      _contextManager.notifyContextChanged();
    }
    _cancelAnchorRecovery();
    _viewportCaptureToken++;
    if (timelineController.level == DriveTimelineLevel.photos) {
      final state = _driveState;
      final day = state == null
          ? null
          : _contextManager.dayGroupFor(_filteredProjection(state).dailyGroups);
      _contextManager.selectDay(day?.key);
    } else {
      _contextManager.selectDay(null);
    }
    setState(() {});
    _restoringLevelTransition = true;
    _contextManager.restore(
      scrollController: timelineScrollController,
      viewportKey: _timelineViewportKey,
      orderedItemIds: _orderedItemIds,
    );
    if (!_contextManager.isRestoring) {
      _restoringLevelTransition = false;
    }
    unawaited(_completeGroupAfterLevelChange());
  }

  Future<void> _completeGroupAfterLevelChange() async {
    await _awaitLayoutAndRestoration();
    if (!mounted) return;
    if (_timelineTransitioning) {
      _completeAfterTransition = true;
      return;
    }

    _requestGroupCompletion(context.read<DriveState>());
  }

  void _capturePaginationTarget() {
    if (!mounted) return;
    _pendingPaginationTarget =
        _latestGroupCompletion(context.read<DriveState>());
  }

  void _continuePaginationTarget() {
    final previous = _pendingPaginationTarget;
    _pendingPaginationTarget = null;
    if (!mounted) return;
    if (_anchorRecoveryNeeded) {
      _resumeAnchorRecovery();
      return;
    }
    if (previous == null) return;

    _requestGroupCompletion(context.read<DriveState>(), previous: previous);
  }

  DriveTimelineGroupCompletion _latestGroupCompletion(
    DriveState state, [
    DriveTimelineGroupCompletion? previous,
  ]) {
    final filteredItems =
        state.driveItems.where(_matchesFilter).toList(growable: false);
    final projection = DriveTimelineProjection.fromItems(filteredItems);
    final level = timelineController.level;
    final selectedDayKey = level == DriveTimelineLevel.photos
        ? _contextManager.dayGroupFor(projection.dailyGroups)?.key
        : null;

    if (previous != null) {
      return previous.reevaluateLatest(
        level: level,
        navigationRevision: timelineController.navigationRevision,
        filteredProjection: projection,
        allItems: state.driveItems,
        selectedDayKey: selectedDayKey,
        hasMore: state.hasMore,
      );
    }

    return DriveTimelineGroupCompletion.evaluate(
      level: level,
      navigationRevision: timelineController.navigationRevision,
      filteredProjection: projection,
      allItems: state.driveItems,
      selectedDayKey: selectedDayKey,
      hasMore: state.hasMore,
    );
  }

  void _requestGroupCompletion(
    DriveState state, {
    DriveTimelineGroupCompletion? previous,
  }) {
    if (!mounted ||
        _paginationListener.hasFailed ||
        _completingTimelineGroup ||
        _anchorRecoveryNeeded) {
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

    final completion = _latestGroupCompletion(state, previous);
    if (!completion.needsMore || state.isLoadingMore || !state.hasMore) return;
    unawaited(_completeGroup(state, completion));
  }

  Future<void> _requestAfterRestoration(
    DriveState state, {
    DriveTimelineGroupCompletion? previous,
  }) async {
    await _contextManager.waitForRestoration();
    if (!mounted || _completingTimelineGroup || _timelineTransitioning) return;
    _requestGroupCompletion(state, previous: previous);
  }

  Future<void> _completeGroup(
    DriveState state,
    DriveTimelineGroupCompletion initial,
  ) async {
    _completingTimelineGroup = true;
    if (_contextManager.anchor == null ||
        (!_contextManager.isRestoring && !_anchorRecoveryNeeded)) {
      _contextManager.capture(viewportKey: _timelineViewportKey);
    } else {
      _contextManager.notifyContextChanged();
    }
    var completion = initial;

    try {
      while (mounted) {
        if (_paginationListener.hasFailed) break;
        if (_anchorRecoveryNeeded) break;
        if (_timelineTransitioning) {
          _completeAfterTransition = true;
          break;
        }
        if (_contextManager.isRestoring) {
          await _contextManager.waitForRestoration();
          if (!mounted) break;
          continue;
        }

        completion = _latestGroupCompletion(state, completion);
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
        if (!mounted) break;
        if (outcome == DrivePaginationOutcome.failed) {
          _paginationListener.markFailed();
          break;
        }
        if (outcome != DrivePaginationOutcome.loaded) break;
        if (state.driveItems.length <= loadedCount) break;

        completion = _latestGroupCompletion(state, previous);
        if (!_contextManager.isRestoring) {
          _contextManager.restore(
            scrollController: timelineScrollController,
            viewportKey: _timelineViewportKey,
            orderedItemIds: _orderedItemIds,
          );
        }
        await _awaitLayoutAndRestoration();
      }
    } finally {
      _completingTimelineGroup = false;
      if (mounted && _anchorRecoveryNeeded) {
        _resumeAnchorRecovery();
      } else if (mounted &&
          _completeAfterTransition &&
          !_timelineTransitioning) {
        _completeAfterTransition = false;
        _requestGroupCompletion(context.read<DriveState>());
      } else if (mounted) {
        _schedulePaginationReevaluation();
      }
    }
  }

  void _handlePinchZoomIn() {
    if (!mounted || _timelineTransitionBlocked) return;
    timelineController.zoomIn();
  }

  void _handlePinchZoomOut() {
    if (!mounted || _timelineTransitionBlocked) return;
    timelineController.zoomOut();
  }

  void _handleLevelSelected(DriveTimelineLevel level) {
    unawaited(_selectTimelineLevel(level));
  }

  Future<void> _selectTimelineLevel(DriveTimelineLevel target) async {
    if (!mounted || _timelineTransitionBlocked) return;
    if (timelineController.level == target) return;

    _timelineTransitioning = true;
    setState(() {});

    try {
      while (mounted) {
        final current = timelineController.level;
        if (current == target) break;

        final moved = current.index < target.index
            ? timelineController.zoomIn()
            : timelineController.zoomOut();
        if (!moved) break;

        await _awaitLayoutAndRestoration();
      }
    } finally {
      if (mounted) {
        setState(() => _timelineTransitioning = false);
        if (_completeAfterTransition) {
          _completeAfterTransition = false;
          _requestGroupCompletion(context.read<DriveState>());
        }
      } else {
        _timelineTransitioning = false;
        _completeAfterTransition = false;
      }
    }
  }

  Future<void> _awaitLayoutAndRestoration() async {
    final frame = Completer<void>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!frame.isCompleted) frame.complete();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
    await frame.future;
    await _contextManager.waitForRestoration();
  }

  /// Item ids in the exact order the Timeline renders the filtered collection.
  ///
  /// Only used by the anchor restoration when the new level has not built the
  /// reference item yet; no state, repository or cache is involved.
  List<int> _orderedItemIds() {
    if (!mounted) return const <int>[];

    final items = context
        .read<DriveState>()
        .driveItems
        .where(_matchesFilter)
        .toList(growable: false);
    final projection = DriveTimelineProjection.fromItems(items);

    if (timelineController.level == DriveTimelineLevel.photos) {
      final day = _contextManager.dayGroupFor(projection.dailyGroups);
      if (day == null) return const <int>[];
      return <int>[for (final item in day.items) item.id];
    }

    return <int>[
      for (final group in projection.dailyGroups)
        for (final item in group.items) item.id,
    ];
  }

  @override
  DriveState get messageSource => context.read<DriveState>();

  void _selectFilter(_DriveFilter filter) {
    if (!mounted || _filter == filter) return;
    setState(() => _filter = filter);
    _cancelAnchorRecovery();
    _viewportCaptureToken++;
    _contextManager.notifyContextChanged();
    if (!_scrollGestureActive) {
      _scheduleContextRestore();
      if (_contextManager.anchor == null) _scheduleViewportCapture();
    }
    _schedulePaginationReevaluation();
  }

  bool _matchesFilter(DriveItem item) {
    final type = item.type.toLowerCase();
    return switch (_filter) {
      _DriveFilter.all => true,
      _DriveFilter.photos => type == 'image',
      _DriveFilter.videos =>
        type == 'video' || item.content.toLowerCase().endsWith('.mp4'),
      _DriveFilter.audio => type == 'audio',
      _DriveFilter.pdf => type == 'file',
      _DriveFilter.likes => item.isFavorite == 1,
    };
  }

  @override
  Future<void> loadData({bool force = false}) async {
    if (force) {
      await CacheService.clearCheckpoints([CacheService.kDriveItems]);
    }

    if (!mounted) return;

    await context.read<DriveState>().initialLoad();
  }

  Future<void> _pickFile() async {
    final realtime = context.read<RealtimeSyncService>();
    XFile? file;
    realtime.beginExternalActivity();
    try {
      file = await MediaPickerService.showPickerSheet(context);
    } finally {
      realtime.endExternalActivity();
    }
    if (file == null || !mounted) return;

    final mimeType = file.mimeType ?? MediaService.inferMimeFromPath(file.path);
    if (mimeType == null || !mimeType.startsWith('image/')) {
      await _uploadFile(file);
      return;
    }

    // Let the user frame the photo before it is uploaded to the drive.
    final croppedPath = await PhotoCropScreen.show(
      context,
      file.path,
      avatarGuide: false,
      outputSize: 2048,
    );
    if (croppedPath == null || !mounted) return;

    try {
      await _uploadFile(XFile(croppedPath));
    } finally {
      await CompressionService.deleteGenerated(
          File(croppedPath), File(file.path));
    }
  }

  Future<void> _uploadFile(XFile file) async {
    if (!mounted) return;
    final mimeType = file.mimeType ?? MediaService.inferMimeFromPath(file.path);
    // Use new R2-based upload: compress → signed URL → R2 → Supabase metadata.
    // DriveState rejects unsupported MIME types and owns the message.
    await context.read<DriveState>().addFileItemR2(
          filePath: file.path,
          mimeType: mimeType,
        );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          SafeArea(
            child: RefreshIndicator(
              onRefresh: () => loadData(force: true),
              color: context.palette.primary,
              backgroundColor: context.palette.canvas,
              child: DriveTimelinePinchDetector(
                onZoomIn: _handlePinchZoomIn,
                onZoomOut: _handlePinchZoomOut,
                child: NotificationListener<ScrollNotification>(
                  onNotification: _handleScrollNotification,
                  child: CustomScrollView(
                    key: _timelineViewportKey,
                    controller: timelineScrollController,
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      // Custom App Bar
                      SliverToBoxAdapter(
                        child: VPHeader(
                          title: context.loc.drive_title,
                          onBack: () => MainShell.of(context)?.switchToTab(0),
                        ),
                      ),

                      // Filter Chips
                      SliverToBoxAdapter(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 8),
                          child: Row(
                            children: [
                              VPFilterChip(
                                  label: context.loc.drive_filterAll,
                                  isActive: _filter == _DriveFilter.all,
                                  onTap: () => _selectFilter(_DriveFilter.all)),
                              const SizedBox(width: 12),
                              VPFilterChip(
                                  label: context.loc.drive_filterPhotos,
                                  isActive: _filter == _DriveFilter.photos,
                                  onTap: () =>
                                      _selectFilter(_DriveFilter.photos)),
                              const SizedBox(width: 12),
                              VPFilterChip(
                                  label: context.loc.drive_filterVideos,
                                  isActive: _filter == _DriveFilter.videos,
                                  onTap: () =>
                                      _selectFilter(_DriveFilter.videos)),
                              const SizedBox(width: 12),
                              VPFilterChip(
                                  label: context.loc.drive_filterAudio,
                                  isActive: _filter == _DriveFilter.audio,
                                  onTap: () =>
                                      _selectFilter(_DriveFilter.audio)),
                              const SizedBox(width: 12),
                              VPFilterChip(
                                  label: context.loc.drive_filterPdf,
                                  isActive: _filter == _DriveFilter.pdf,
                                  onTap: () => _selectFilter(_DriveFilter.pdf)),
                              const SizedBox(width: 12),
                              VPFilterChip(
                                  label: context.loc.drive_filterLikes,
                                  icon: Icons.favorite,
                                  iconColor: context.palette.danger,
                                  isActive: _filter == _DriveFilter.likes,
                                  onTap: () =>
                                      _selectFilter(_DriveFilter.likes)),
                            ],
                          ),
                        ),
                      ),

                      Selector<DriveState, (bool, List<DriveItem>, bool)>(
                        selector: (_, s) =>
                            (s.isLoading, s.driveItems, s.hasMore),
                        builder: (context, driveData, _) {
                          final isLoading = driveData.$1;
                          final allItems = driveData.$2;
                          final hasMore = driveData.$3;
                          final items = allItems.where(_matchesFilter).toList();

                          if (isLoading && allItems.isEmpty) {
                            return SliverFillRemaining(
                              child: Center(
                                  child: CircularProgressIndicator(
                                      color: context.palette.accentPurple)),
                            );
                          }

                          if (items.isEmpty && hasMore) {
                            return const SliverToBoxAdapter(
                                child: SizedBox.shrink());
                          }

                          if (items.isEmpty) {
                            return SliverFillRemaining(
                              child: Center(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(Icons.photo_library_outlined,
                                        size: 64,
                                        color: context.palette.contentTertiary),
                                    const SizedBox(height: 16),
                                    Text(
                                      allItems.isEmpty
                                          ? context.loc.drive_emptyTitle
                                          : context.loc.drive_noFilteredResults,
                                      style: AppTypography.body.copyWith(
                                        color: context.palette.contentSecondary,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }

                          final projection =
                              DriveTimelineProjection.fromItems(items);
                          return switch (timelineController.level) {
                            DriveTimelineLevel.months =>
                              DriveTimelineMonthsView(
                                groups: projection.monthlyGroups,
                                onOpenItem: _openItem,
                              ),
                            DriveTimelineLevel.days => DriveTimelineDaysView(
                                groups: projection.dailyGroups,
                                onOpenItem: _openItem,
                              ),
                            DriveTimelineLevel.photos =>
                              _buildPhotosLevel(projection),
                          };
                        },
                      ),

                      Selector<DriveState, (bool, bool)>(
                        selector: (_, s) => (s.isLoadingMore, s.hasMore),
                        builder: (context, paginationData, _) {
                          final isLoadingMore = paginationData.$1;
                          final hasMore = paginationData.$2;
                          return ListenableBuilder(
                            listenable: _paginationListener,
                            builder: (context, _) {
                              if (isLoadingMore) {
                                return SliverToBoxAdapter(
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 12),
                                    child: Center(
                                      child: SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          key: const ValueKey(
                                              'drive-timeline-pagination-indicator'),
                                          strokeWidth: 2,
                                          color: context.palette.primary,
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }

                              if (!_paginationListener.hasFailed || !hasMore) {
                                return const SliverToBoxAdapter(
                                    child: SizedBox.shrink());
                              }

                              final canRetry =
                                  _paginationListener.canRetry && hasMore;
                              return SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Center(
                                    child: TextButton.icon(
                                      key: const ValueKey(
                                          'drive-timeline-pagination-retry'),
                                      onPressed: canRetry
                                          ? () => unawaited(
                                              _paginationListener.retry())
                                          : null,
                                      icon: const Icon(Icons.refresh, size: 16),
                                      label: Text(context.loc.common_retry),
                                      style: TextButton.styleFrom(
                                        foregroundColor:
                                            context.palette.contentSecondary,
                                        visualDensity: VisualDensity.compact,
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 6),
                                        minimumSize: const Size(0, 32),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          );
                        },
                      ),

                      // Bottom padding
                      const SliverToBoxAdapter(child: SizedBox(height: 160)),
                    ],
                  ),
                ),
              ),
            ),
          ),

          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Center(
                  child: DriveTimelineLevelSlider(
                    controller: timelineController,
                    enabled: !_timelineTransitionBlocked,
                    onLevelSelected: _handleLevelSelected,
                  ),
                ),
              ),
            ),
          ),

          // Upload FAB
          Positioned(
            // Keep clear of the floating nav, which is lifted by the inset.
            bottom: 24 +
                MediaQuery.paddingOf(context).bottom +
                DriveTimelineLevelSlider.height +
                16,
            right: 24,
            child: _buildFloatingActionButton(),
          ),

          const DriveUploadProgressBanner(),
        ],
      ),
    );
  }

  void _openItem(DriveItem item) {
    context.read<DriveState>().loadSingleItem(item.id);
    unawaited(Navigator.pushNamed(
      context,
      AppRoutes.driveItem,
      arguments: item.id,
    ));
  }

  Widget _buildPhotosLevel(DriveTimelineProjection projection) {
    final day = _contextManager.dayGroupFor(projection.dailyGroups);
    if (day == null) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    return DriveTimelinePhotosView(
      group: day,
      onOpenItem: _openItem,
    );
  }

  Widget _buildFloatingActionButton() {
    return Container(
      width: 64,
      height: 64,
      decoration: BoxDecoration(
        color: context.palette.primary,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: _pickFile,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: Center(
            child: Icon(
              Icons.add_photo_alternate,
              color: context.palette.onPrimary,
              size: 32,
            ),
          ),
        ),
      ),
    );
  }
}
