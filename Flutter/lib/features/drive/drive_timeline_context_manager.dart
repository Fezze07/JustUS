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

/// Captures and restores the visible temporal anchor across Timeline levels.
///
/// The manager owns only geometry: the last captured [DriveTimelineAnchor] and a
/// generation counter used to discard outdated restorations. It never stores
/// items, dates or scroll offsets as state and never queries the data layer.
class DriveTimelineContextManager extends ChangeNotifier {
  /// Prefix of the key every rendered media cell carries.
  static const String cellKeyPrefix = 'timeline-cell-';

  /// A restoration may need a few frames to reach an anchor the new level does
  /// not build immediately (deep scrolls with fewer section headers). The
  /// search is a bounded bisection over the scroll extent.
  static const int maxRestoreAttempts = 10;

  DriveTimelineAnchor? _anchor;
  int _generation = 0;
  bool _restoring = false;

  DriveTimelineAnchor? get anchor => _anchor;

  bool get isRestoring => _restoring;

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

  /// Stable, discoverable identity of one media cell, shared by every level.
  static ValueKey<String> cellKeyFor(int itemId) =>
      ValueKey<String>('$cellKeyPrefix$itemId');

  /// Records the first media item intersecting the visible viewport.
  ///
  /// Section headers carry no cell key, so they can never become the temporal
  /// reference. Returns `null` when no media item is visible.
  DriveTimelineAnchor? capture({required GlobalKey viewportKey}) {
    _generation++;
    _updateRestoring(false);

    final viewport = _renderBox(viewportKey);
    final context = viewportKey.currentContext;
    if (viewport == null || context == null) {
      _anchor = null;
      return null;
    }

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
    _anchor = best == null
        ? null
        : DriveTimelineAnchor(itemId: best.$1, viewportOffset: best.$2);
    return _anchor;
  }

  /// Resolves the daily group that contains the captured anchor item.
  ///
  /// Returns `null` when no anchor was captured or when the item is no longer
  /// part of the filtered projection; callers must not fall back to another
  /// day.
  DriveTimelineGroup? dayGroupFor(Iterable<DriveTimelineGroup> dailyGroups) {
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

    void schedule() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (generation != _generation) return;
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

          scrollController.jumpTo(target);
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
        // let the level render normally.
        if (index < 0) {
          _updateRestoring(false);
          return;
        }

        final builtIndex = _nearestBuiltIndex(ids!, cells, index);
        if (builtIndex == null) {
          _updateRestoring(false);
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

        scrollController.jumpTo(target);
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
    _generation++;
    _anchor = null;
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
