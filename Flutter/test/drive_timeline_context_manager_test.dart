import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

/// Every media cell is a sliver box carrying the manager's cell identity;
/// headers are plain boxes without it.
Widget _sections({
  required GlobalKey viewportKey,
  required ScrollController controller,
  required List<int> ids,
  double itemHeight = 100,
  double headerHeight = 0,
}) {
  return MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          key: viewportKey,
          width: 400,
          height: 400,
          child: CustomScrollView(
            controller: controller,
            slivers: [
              for (final id in ids) ...[
                if (headerHeight > 0)
                  SliverToBoxAdapter(
                    child: SizedBox(
                      key: ValueKey('header-$id'),
                      height: headerHeight,
                    ),
                  ),
                SliverToBoxAdapter(
                  child: KeyedSubtree(
                    key: DriveTimelineContextManager.cellKeyFor(id),
                    child: SizedBox(
                      key: ValueKey('cell-$id'),
                      height: itemHeight,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

/// Lazily built level with exact extents, used to exercise deep scrolls where
/// the anchor is not part of the first laid-out window.
Widget _fixedList({
  required GlobalKey viewportKey,
  required ScrollController controller,
  required List<int> ids,
  double itemExtent = 100,
  double leadingHeader = 0,
}) {
  return MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          key: viewportKey,
          width: 400,
          height: 400,
          child: CustomScrollView(
            controller: controller,
            slivers: [
              if (leadingHeader > 0)
                SliverToBoxAdapter(
                  child: SizedBox(
                      key: const ValueKey('lead'), height: leadingHeader),
                ),
              SliverFixedExtentList(
                itemExtent: itemExtent,
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final id = ids[index];
                    return KeyedSubtree(
                      key: DriveTimelineContextManager.cellKeyFor(id),
                      child: SizedBox(
                        key: ValueKey('cell-$id'),
                        height: itemExtent,
                      ),
                    );
                  },
                  childCount: ids.length,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

double _viewportTop(WidgetTester tester, GlobalKey viewportKey) =>
    tester.getTopLeft(find.byKey(viewportKey)).dy;

double _relativeTop(
  WidgetTester tester,
  GlobalKey viewportKey,
  int id,
) =>
    tester.getTopLeft(find.byKey(ValueKey('cell-$id'))).dy -
    _viewportTop(tester, viewportKey);

List<int> _ids(int count) => List<int>.generate(count, (index) => index);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('captures the first media item intersecting the viewport',
      (tester) async {
    final manager = DriveTimelineContextManager();
    final viewportKey = GlobalKey();
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_fixedList(
      viewportKey: viewportKey,
      controller: controller,
      ids: _ids(12),
    ));
    await tester.pumpAndSettle();

    controller.jumpTo(250);
    await tester.pump();

    final anchor = manager.capture(viewportKey: viewportKey);

    // Item 2 spans 200..300, item 1 is fully above the viewport.
    expect(anchor, isNotNull);
    expect(anchor!.itemId, 2);
    expect(anchor.viewportOffset, closeTo(-50, 0.01));
    expect(manager.anchor?.itemId, 2);
  });

  testWidgets('ignores temporal headers when picking the anchor',
      (tester) async {
    final manager = DriveTimelineContextManager();
    final viewportKey = GlobalKey();
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_sections(
      viewportKey: viewportKey,
      controller: controller,
      ids: _ids(6),
      headerHeight: 40,
    ));
    await tester.pumpAndSettle();

    // A header sits at the very top of the viewport; the first media cell
    // below it must become the anchor.
    controller.jumpTo(150);
    await tester.pump();

    final anchor = manager.capture(viewportKey: viewportKey);

    expect(anchor, isNotNull);
    expect(anchor!.itemId, 1);
    expect(anchor.viewportOffset, closeTo(30, 0.01));
  });

  testWidgets('restores the anchor after the layout dimensions change',
      (tester) async {
    final manager = DriveTimelineContextManager();
    final viewportKey = GlobalKey();
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_sections(
      viewportKey: viewportKey,
      controller: controller,
      ids: _ids(12),
    ));
    await tester.pumpAndSettle();

    controller.jumpTo(250);
    await tester.pump();
    final anchor = manager.capture(viewportKey: viewportKey);
    expect(anchor!.viewportOffset, closeTo(-50, 0.01));

    // Taller cells: the same item now sits 40px lower than the raw offset.
    await tester.pumpWidget(_sections(
      viewportKey: viewportKey,
      controller: controller,
      ids: _ids(12),
      itemHeight: 140,
    ));
    await tester.pump();

    manager.restore(
      scrollController: controller,
      viewportKey: viewportKey,
      orderedItemIds: () => _ids(12),
    );
    await tester.pumpAndSettle();

    expect(_relativeTop(tester, viewportKey, 2), closeTo(-50, 1));
    expect(controller.offset, closeTo(330, 1));
  });

  testWidgets('handles empty projections and missing anchors safely',
      (tester) async {
    final manager = DriveTimelineContextManager();
    final viewportKey = GlobalKey();
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_sections(
      viewportKey: viewportKey,
      controller: controller,
      ids: const <int>[],
    ));
    await tester.pumpAndSettle();

    expect(manager.capture(viewportKey: viewportKey), isNull);
    expect(manager.anchor, isNull);
    expect(manager.dayGroupFor(const <DriveTimelineGroup>[]), isNull);

    manager.restore(
      scrollController: controller,
      viewportKey: viewportKey,
      orderedItemIds: () => const <int>[],
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps the clamped position when the anchor item disappears',
      (tester) async {
    final manager = DriveTimelineContextManager();
    final viewportKey = GlobalKey();
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_sections(
      viewportKey: viewportKey,
      controller: controller,
      ids: _ids(12),
    ));
    await tester.pumpAndSettle();

    controller.jumpTo(250);
    await tester.pump();
    expect(manager.capture(viewportKey: viewportKey)!.itemId, 2);

    // Synchronization removed item 2: the projection no longer contains it.
    final remaining = [
      for (final id in _ids(12))
        if (id != 2) id
    ];
    await tester.pumpWidget(_sections(
      viewportKey: viewportKey,
      controller: controller,
      ids: remaining,
    ));
    await tester.pump();

    manager.restore(
      scrollController: controller,
      viewportKey: viewportKey,
      orderedItemIds: () => remaining,
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(controller.offset, 250);
    expect(manager.dayGroupFor(const <DriveTimelineGroup>[]), isNull);
  });

  testWidgets('resolves the day group that owns the anchor item',
      (tester) async {
    final manager = DriveTimelineContextManager();
    final viewportKey = GlobalKey();
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_fixedList(
      viewportKey: viewportKey,
      controller: controller,
      ids: _ids(12),
    ));
    await tester.pumpAndSettle();

    controller.jumpTo(250);
    await tester.pump();
    expect(manager.capture(viewportKey: viewportKey)!.itemId, 2);

    DriveItem item(int id, String content) => DriveItem(
          id: id,
          type: 'image',
          content: content,
          createdAt: '2026-01-02T10:00:00.000Z',
          updatedAt: '2026-01-02T10:00:00.000Z',
          isFavorite: 0,
        );

    final anchorDay = DriveTimelineGroup(
      key: '2026-01-02',
      periodStart: DateTime.utc(2026, 1, 2),
      items: [item(2, 'a.jpg')],
    );
    final otherDay = DriveTimelineGroup(
      key: '2026-01-15',
      periodStart: DateTime.utc(2026, 1, 15),
      items: [item(9, 'b.jpg')],
    );

    expect(manager.dayGroupFor([otherDay, anchorDay]), same(anchorDay));
    expect(manager.dayGroupFor([otherDay]), isNull);
  });

  testWidgets('an outdated restoration never overrides a newer transition',
      (tester) async {
    final manager = DriveTimelineContextManager();
    final viewportKey = GlobalKey();
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_fixedList(
      viewportKey: viewportKey,
      controller: controller,
      ids: _ids(40),
    ));
    await tester.pumpAndSettle();

    controller.jumpTo(300);
    await tester.pump();
    expect(manager.capture(viewportKey: viewportKey)!.itemId, 3);
    manager.restore(
      scrollController: controller,
      viewportKey: viewportKey,
      orderedItemIds: () => _ids(40),
    );

    // A second transition happens before the first restoration ran.
    controller.jumpTo(800);
    await tester.pump();
    expect(manager.capture(viewportKey: viewportKey)!.itemId, 8);
    manager.restore(
      scrollController: controller,
      viewportKey: viewportKey,
      orderedItemIds: () => _ids(40),
    );

    await tester.pumpAndSettle();

    expect(controller.offset, 800);
    expect(_relativeTop(tester, viewportKey, 8), closeTo(0, 0.01));
  });

  testWidgets('finds the anchor when the new level has not built it yet',
      (tester) async {
    final manager = DriveTimelineContextManager();
    final viewportKey = GlobalKey();
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_fixedList(
      viewportKey: viewportKey,
      controller: controller,
      ids: _ids(60),
    ));
    await tester.pumpAndSettle();

    controller.jumpTo(4000);
    await tester.pump();
    final anchor = manager.capture(viewportKey: viewportKey);
    expect(anchor!.itemId, 40);
    expect(anchor.viewportOffset, closeTo(0, 0.01));

    // The new level starts 5000px lower, so the anchor is far outside the
    // first laid-out window.
    await tester.pumpWidget(_fixedList(
      viewportKey: viewportKey,
      controller: controller,
      ids: _ids(60),
      leadingHeader: 5000,
    ));
    await tester.pump();

    manager.restore(
      scrollController: controller,
      viewportKey: viewportKey,
      orderedItemIds: () => _ids(60),
    );
    await tester.pumpAndSettle();

    expect(_relativeTop(tester, viewportKey, 40), closeTo(0, 1));
    expect(controller.offset, closeTo(9000, 1));
  });

  testWidgets('exposes one stable cell identity per item', (tester) async {
    final manager = DriveTimelineContextManager();

    expect(
      DriveTimelineContextManager.cellKeyFor(7),
      const ValueKey<String>('timeline-cell-7'),
    );
    expect(
      DriveTimelineContextManager.cellKeyFor(7),
      isNot(DriveTimelineContextManager.cellKeyFor(8)),
    );

    manager.dispose();
    expect(manager.anchor, isNull);
  });

  testWidgets('records the viewport continuously and tracks revisions',
      (tester) async {
    final manager = DriveTimelineContextManager();
    final viewportKey = GlobalKey();
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_fixedList(
      viewportKey: viewportKey,
      controller: controller,
      ids: _ids(20),
    ));
    await tester.pumpAndSettle();

    expect(manager.recordViewport(viewportKey: viewportKey)!.itemId, 0);
    expect(manager.collectionRevision, 0);
    expect(manager.contextRevision, 1);
    expect(manager.userScrollRevision, 0);

    controller.jumpTo(250);
    await tester.pump();
    final anchor =
        manager.recordViewport(viewportKey: viewportKey, userInitiated: true);
    expect(anchor!.itemId, 2);
    expect(anchor.viewportOffset, closeTo(-50, 0.01));
    expect(manager.userScrollRevision, 1);
    expect(manager.contextRevision, 2);

    controller.jumpTo(350);
    await tester.pump();
    final moved = manager.recordViewport(viewportKey: viewportKey);
    expect(moved!.itemId, 3);
    expect(moved.viewportOffset, closeTo(-50, 0.01));
    expect(manager.userScrollRevision, 1);
    expect(manager.contextRevision, 3);
  });

  testWidgets('restores the anchor after insertion and reordering',
      (tester) async {
    final manager = DriveTimelineContextManager();
    final viewportKey = GlobalKey();
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_sections(
      viewportKey: viewportKey,
      controller: controller,
      ids: _ids(12),
    ));
    await tester.pumpAndSettle();

    controller.jumpTo(250);
    await tester.pump();
    final anchor = manager.capture(viewportKey: viewportKey);
    expect(anchor!.itemId, 2);
    expect(anchor.viewportOffset, closeTo(-50, 0.01));

    // Two newer items were inserted and another item was reordered above the
    // anchor: its position changes, its identity does not.
    final reordered = [90, 91, 0, 1, 5, 4, 3, 2, 6, 7, 8, 9, 10, 11];
    await tester.pumpWidget(_sections(
      viewportKey: viewportKey,
      controller: controller,
      ids: reordered,
    ));
    await tester.pump();

    manager.restore(
      scrollController: controller,
      viewportKey: viewportKey,
      orderedItemIds: () => reordered,
    );
    await tester.pumpAndSettle();

    expect(_relativeTop(tester, viewportKey, 2), closeTo(-50, 1));
    expect(controller.offset, closeTo(750, 1));
  });

  testWidgets('missing anchors keep the clamped position and adopt the view',
      (tester) async {
    final manager = DriveTimelineContextManager();
    final viewportKey = GlobalKey();
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_sections(
      viewportKey: viewportKey,
      controller: controller,
      ids: _ids(12),
    ));
    await tester.pumpAndSettle();

    controller.jumpTo(250);
    await tester.pump();
    expect(manager.capture(viewportKey: viewportKey)!.itemId, 2);

    final remaining = [
      for (final id in _ids(12))
        if (id != 2) id
    ];
    await tester.pumpWidget(_sections(
      viewportKey: viewportKey,
      controller: controller,
      ids: remaining,
    ));
    await tester.pump();

    manager.restore(
      scrollController: controller,
      viewportKey: viewportKey,
      orderedItemIds: () => remaining,
    );
    await tester.pumpAndSettle();

    expect(controller.offset, 250);
    expect(manager.anchor, isNotNull);
    expect(manager.anchor!.itemId, isNot(2));
    expect(remaining, contains(manager.anchor!.itemId));
  });

  testWidgets('collection changes invalidate a pending restoration',
      (tester) async {
    final manager = DriveTimelineContextManager();
    final viewportKey = GlobalKey();
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_fixedList(
      viewportKey: viewportKey,
      controller: controller,
      ids: _ids(40),
    ));
    await tester.pumpAndSettle();

    controller.jumpTo(300);
    await tester.pump();
    expect(manager.capture(viewportKey: viewportKey)!.itemId, 3);

    await tester.pumpWidget(_fixedList(
      viewportKey: viewportKey,
      controller: controller,
      ids: _ids(40),
      leadingHeader: 500,
    ));
    await tester.pump();

    manager.restore(
      scrollController: controller,
      viewportKey: viewportKey,
      orderedItemIds: () => _ids(40),
    );
    final revision = manager.collectionRevision;
    manager.notifyCollectionChanged();
    await tester.pumpAndSettle();

    expect(manager.collectionRevision, revision + 1);
    expect(manager.isRestoring, isFalse);
    expect(controller.offset, 300);
  });

  testWidgets('user scrolling invalidates a pending restoration',
      (tester) async {
    final manager = DriveTimelineContextManager();
    final viewportKey = GlobalKey();
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_fixedList(
      viewportKey: viewportKey,
      controller: controller,
      ids: _ids(40),
    ));
    await tester.pumpAndSettle();

    controller.jumpTo(300);
    await tester.pump();
    expect(manager.capture(viewportKey: viewportKey)!.itemId, 3);

    await tester.pumpWidget(_fixedList(
      viewportKey: viewportKey,
      controller: controller,
      ids: _ids(40),
      leadingHeader: 500,
    ));
    await tester.pump();

    manager.restore(
      scrollController: controller,
      viewportKey: viewportKey,
      orderedItemIds: () => _ids(40),
    );
    controller.jumpTo(450);
    manager.recordViewport(viewportKey: viewportKey, userInitiated: true);
    await tester.pumpAndSettle();

    expect(manager.userScrollRevision, 1);
    expect(manager.isRestoring, isFalse);
    expect(controller.offset, 450);

    final recorded = manager.recordViewport(viewportKey: viewportKey);
    expect(recorded!.itemId, 0);
    expect(recorded.viewportOffset, closeTo(50, 0.01));
  });

  testWidgets('keeps the selected Photos day independent from the anchor',
      (tester) async {
    final manager = DriveTimelineContextManager();
    final viewportKey = GlobalKey();
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_fixedList(
      viewportKey: viewportKey,
      controller: controller,
      ids: _ids(4),
    ));
    await tester.pumpAndSettle();
    expect(manager.capture(viewportKey: viewportKey)!.itemId, 0);

    DriveItem item(int id) => DriveItem(
          id: id,
          type: 'image',
          content: 'uploads/$id/original.jpg',
          createdAt: '2026-01-02T10:00:00.000Z',
          updatedAt: '2026-01-02T10:00:00.000Z',
          isFavorite: 0,
        );
    final anchorDay = DriveTimelineGroup(
      key: '2026-01-15',
      periodStart: DateTime.utc(2026, 1, 15),
      items: [item(0)],
    );
    final selectedDay = DriveTimelineGroup(
      key: '2026-01-02',
      periodStart: DateTime.utc(2026, 1, 2),
      items: [item(7), item(8)],
    );

    manager.selectDay('2026-01-02');
    expect(manager.selectedDayKey, '2026-01-02');
    expect(manager.daySelectionRevision, 1);
    expect(manager.dayGroupFor([anchorDay, selectedDay]), same(selectedDay));

    // Even when the selected day has no remaining media, no unrelated day is
    // chosen and no fallback to the anchor item's day occurs.
    expect(manager.dayGroupFor([anchorDay]), isNull);
  });

  testWidgets('disposed manager ignores later context updates', (tester) async {
    final manager = DriveTimelineContextManager();
    final viewportKey = GlobalKey();
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_fixedList(
      viewportKey: viewportKey,
      controller: controller,
      ids: _ids(4),
    ));
    await tester.pumpAndSettle();

    manager.capture(viewportKey: viewportKey);
    final contextRevision = manager.contextRevision;
    manager.dispose();

    expect(manager.isDisposed, isTrue);
    expect(manager.anchor, isNull);
    expect(manager.selectedDayKey, isNull);
    expect(manager.recordViewport(viewportKey: viewportKey), isNull);
    manager.notifyCollectionChanged();
    manager.notifyContextChanged();
    expect(manager.contextRevision, contextRevision + 1);
  });
}
