import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

/// Immutable reference to the media item the user was looking at.
///
/// [viewportOffset] is the vertical distance between the item's leading edge
/// and the leading edge of the visible scroll viewport, so it is independent
/// from the raw scroll offset of the current Timeline level.
class DriveTimelineAnchor {
  final int itemId;
  final double viewportOffset;

  const DriveTimelineAnchor({
    required this.itemId,
    required this.viewportOffset,
  });
}

/// Captures and restores the visible temporal anchor across Timeline levels and
/// collection updates.
///
/// The manager owns only geometry: the latest captured [DriveTimelineAnchor],
/// a Photos selected day key and revision counters used to discard outdated
/// restorations. It never stores items, dates or scroll offsets as state and
/// never queries the data layer.
class DriveTimelineContextManager extends ChangeNotifier {
  /// Prefix of the key every rendered media cell carries.
  static const String cellKeyPrefix = 'timeline-cell-';

  /// A restoration may need a few frames to reach an anchor the new level does
  /// not build immediately (deep scrolls with fewer section headers). The
  /// search is a bounded bisection over the scroll extent.
  static const int maxRestoreAttempts = 10;

  DriveTimelineAnchor? _anchor;
  String? _selectedDayKey;
  int _generation = 0;
  int _collectionRevision = 0;
  int _contextRevision = 0;
  int _userScrollRevision = 0;
  int _daySelectionRevision = 0;
  bool _restoring = false;
  bool _jumping = false;
  bool _disposed = false;

  DriveTimelineAnchor? get anchor => _anchor;

  String? get selectedDayKey => _selectedDayKey;

  bool get isRestoring => _restoring;

  bool get isJumping => _jumping;

  bool get isDisposed => _disposed;

  int get collectionRevision => _collectionRevision;

  int get contextRevision => _contextRevision;

  int get userScrollRevision => _userScrollRevision;

  int get daySelectionRevision => _daySelectionRevision;

  void _updateRestoring(bool value) {
    if (_restoring == value) return;
    _restoring = value;
    notifyListeners();
  }

  /// Completes once the pending restoration finishes or is invalidated.
  Future<void> waitForRestoration() {
    if (!_restoring) return Future<void>.value();

    final completer = Completer<void>();
    void listener() {
      if (!_restoring && !completer.isCompleted) {
        removeListener(listener);
        completer.complete();
      }
    }

    addListener(listener);
    return completer.future;
  }

  /// Completes after the next frame and any restoration it starts.
  Future<void> awaitLayoutAndRestoration() async {
    final frame = Completer<void>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!frame.isCompleted) frame.complete();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
    await frame.future;
    await waitForRestoration();
  }

  /// Stable, discoverable identity of one media cell, shared by every level.
  static ValueKey<String> cellKeyFor(int itemId) =>
      ValueKey<String>('$cellKeyPrefix$itemId');

  /// Records the first media item intersecting the visible viewport.
  ///
  /// Section headers carry no cell key, so they can never become the temporal
  /// reference. Returns `null` when no media item is visible.
  DriveTimelineAnchor? capture({required GlobalKey viewportKey}) {
    if (_disposed) return null;
    _generation++;
    _contextRevision++;
    _updateRestoring(false);

    _anchor = _captureAnchor(viewportKey);
    return _anchor;
  }

  /// Continuously records the current viewport context.
  ///
  /// User-initiated scrolls also advance [userScrollRevision] and cancel any
  /// pending restoration so stale geometry cannot overwrite the newer
  /// position.
  DriveTimelineAnchor? recordViewport({
    required GlobalKey viewportKey,
    bool userInitiated = false,
  }) {
    if (_disposed) return null;
    if (userInitiated) _userScrollRevision++;
    _contextRevision++;
    _generation++;
    _updateRestoring(false);

    _anchor = _captureAnchor(viewportKey);
    return _anchor;
  }

  /// Marks a collection update observed from the data layer.
  void notifyCollectionChanged() {
    if (_disposed) return;
    _collectionRevision++;
    _contextRevision++;
    _generation++;
    _updateRestoring(false);
  }

  /// Marks a projection or context change that invalidates pending restores.
  void notifyContextChanged() {
    if (_disposed) return;
    _contextRevision++;
    _generation++;
    _updateRestoring(false);
  }

  /// Retains the selected Photos day independently from the anchor item.
  void selectDay(String? key) {
    if (_disposed || _selectedDayKey == key) return;
    _selectedDayKey = key;
    _daySelectionRevision++;
    _contextRevision++;
    _generation++;
    _updateRestoring(false);
    notifyListeners();
  }

  DriveTimelineAnchor? _captureAnchor(GlobalKey viewportKey) {
    final viewport = _renderBox(viewportKey);
    final context = viewportKey.currentContext;
    if (viewport == null || context == null) return null;

    final viewportTop = viewport.localToGlobal(Offset.zero).dy;
    (int, double)? leading;

    _visitCells(context, (id, box) {
      final top = box.localToGlobal(Offset.zero).dy - viewportTop;
      // Fully above the visible viewport: it cannot be the reference.
      if (top + box.size.height <= 0) return;
      if (leading != null && top >= leading!.$2) return;

      leading = (id, top);
    });

    final best = leading;
    return best == null
        ? null
        : DriveTimelineAnchor(itemId: best.$1, viewportOffset: best.$2);
  }

  /// Resolves the daily group that contains the selected Photos day or anchor.
  ///
  /// Returns `null` when no anchor was captured or when the selected day or
  /// anchor item is no longer part of the filtered projection; callers must
  /// not fall back to another day.
  DriveTimelineGroup? dayGroupFor(Iterable<DriveTimelineGroup> dailyGroups) {
    final selectedDay = _selectedDayKey;
    if (selectedDay != null) {
      for (final group in dailyGroups) {
        if (group.key == selectedDay) return group;
      }
      return null;
    }

    final id = _anchor?.itemId;
    if (id == null) return null;

    for (final group in dailyGroups) {
      if (group.items.any((item) => item.id == id)) return group;
    }
    return null;
  }

  /// Puts the anchor item back at its previous viewport offset.
  ///
  /// Runs after the new level has laid out. When the new layout does not build
  /// the anchor yet, the search converges towards it in a bounded number of
  /// frames using [orderedItemIds] (the rendering order of the filtered
  /// collection). A newer [capture] invalidates any pending restoration.
  void restore({
    required ScrollController scrollController,
    required GlobalKey viewportKey,
    required List<int> Function() orderedItemIds,
  }) {
    if (_disposed) return;
    final anchor = _anchor;
    if (anchor == null) {
      _updateRestoring(false);
      return;
    }

    _updateRestoring(true);
    final generation = _generation;
    var attempts = 0;
    var low = double.negativeInfinity;
    var high = double.infinity;
    List<int>? ids;

    void finishAtCurrentViewport() {
      _anchor = _captureAnchor(viewportKey);
      _contextRevision++;
      _updateRestoring(false);
    }

    void jumpToTarget(double target) {
      _jumping = true;
      try {
        scrollController.jumpTo(target);
      } finally {
        _jumping = false;
      }
    }

    void schedule() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_disposed || generation != _generation) return;
        if (!scrollController.hasClients) {
          _updateRestoring(false);
          return;
        }

        final position = scrollController.position;
        final viewport = _renderBox(viewportKey);
        if (viewport == null) {
          _updateRestoring(false);
          return;
        }

        final viewportTop = viewport.localToGlobal(Offset.zero).dy;
        final cells = _builtCells(viewportKey);
        final box = cells[anchor.itemId];

        if (box != null) {
          final top = box.localToGlobal(Offset.zero).dy - viewportTop;
          final delta = top - anchor.viewportOffset;
          if (delta.abs() <= 0.5) {
            _updateRestoring(false);
            return;
          }

          final target = (position.pixels + delta)
              .clamp(position.minScrollExtent, position.maxScrollExtent)
              .toDouble();
          if ((target - position.pixels).abs() <= 0.5 ||
              ++attempts > maxRestoreAttempts) {
            _updateRestoring(false);
            return;
          }

          jumpToTarget(target);
          WidgetsBinding.instance.ensureVisualUpdate();
          schedule();
          return;
        }

        if (++attempts > maxRestoreAttempts) {
          _updateRestoring(false);
          return;
        }

        ids ??= orderedItemIds();
        final index = ids!.indexOf(anchor.itemId);
        // The item was removed or filtered out: keep the clamped position and
        // let the level render normally, adopting what is now visible.
        if (index < 0) {
          finishAtCurrentViewport();
          return;
        }

        final builtIndex = _nearestBuiltIndex(ids!, cells, index);
        if (builtIndex == null) {
          finishAtCurrentViewport();
          return;
        }

        low = low.isFinite ? low : position.minScrollExtent;
        high = high.isFinite ? high : position.maxScrollExtent;

        final double next;
        if (builtIndex < index) {
          // The anchor is older than everything built: scroll further down.
          low = position.pixels;
          next = (position.pixels + high) / 2;
        } else {
          high = position.pixels;
          next = (position.pixels + low) / 2;
        }

        final target = next
            .clamp(position.minScrollExtent, position.maxScrollExtent)
            .toDouble();
        if ((target - position.pixels).abs() <= 0.5) {
          _updateRestoring(false);
          return;
        }

        jumpToTarget(target);
        WidgetsBinding.instance.ensureVisualUpdate();
        schedule();
      });
    }

    schedule();
    // The restoration must run even when the caller did not schedule a frame.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Invalidates pending restorations and forgets the captured anchor.
  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _contextRevision++;
    _anchor = null;
    _selectedDayKey = null;
    _updateRestoring(false);
    super.dispose();
  }

  Map<int, RenderBox> _builtCells(GlobalKey viewportKey) {
    final cells = <int, RenderBox>{};
    final context = viewportKey.currentContext;
    if (context == null) return cells;

    _visitCells(context, (id, box) => cells[id] = box);
    return cells;
  }

  int? _nearestBuiltIndex(
    List<int> ids,
    Map<int, RenderBox> cells,
    int anchorIndex,
  ) {
    int? nearest;
    var distance = 1 << 62;

    for (final id in cells.keys) {
      final index = ids.indexOf(id);
      if (index < 0) continue;

      final delta = (index - anchorIndex).abs();
      if (delta >= distance) continue;

      distance = delta;
      nearest = index;
    }

    return nearest;
  }

  /// Walks the mounted viewport subtree and reports every media cell.
  ///
  /// The walk is limited to built cells, so it stays proportional to what the
  /// viewport currently renders instead of the whole collection.
  void _visitCells(
    BuildContext context,
    void Function(int itemId, RenderBox box) visit,
  ) {
    context.visitChildElements((element) {
      final key = element.widget.key;
      if (key is ValueKey<String> && key.value.startsWith(cellKeyPrefix)) {
        final id = int.tryParse(key.value.substring(cellKeyPrefix.length));
        final renderObject = element.findRenderObject();
        if (id != null && renderObject is RenderBox && renderObject.attached) {
          visit(id, renderObject);
          return;
        }
      }

      _visitCells(element, visit);
    });
  }

  RenderBox? _renderBox(GlobalKey? key) {
    final object = key?.currentContext?.findRenderObject();
    return object is RenderBox && object.attached ? object : null;
  }
}
