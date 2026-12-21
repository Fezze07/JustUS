import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';
import 'test_helpers/settle_helpers.dart';

const String _checkpoint = '2026-02-28T00:00:00.000Z';
const Size _viewport = Size(800, 1000);
const ValueKey<String> _retryKey =
    ValueKey<String>('drive-timeline-pagination-retry');

class _SyncFakeDriveRepository extends DriveRepository {
  _SyncFakeDriveRepository(this.items);

  List<DriveItem> items;
  List<DriveItem> incrementalChanges = const [];
  List<DriveItemTombstone> tombstones = const [];
  String maxUpdatedAt = _checkpoint;
  int? failOffset;
  final List<(int, int)> ranges = [];
  int pageCalls = 0;
  int _activeCalls = 0;
  int maxActiveCalls = 0;

  List<DriveItem> _sorted() =>
      List<DriveItem>.from(items)..sort(compareDriveItems);

  @override
  Future<ResultWrapper<DriveChangeProbe>> fetchChangeProbe() async {
    return Success(DriveChangeProbe(
      maxUpdatedAt: maxUpdatedAt,
      itemCount: items.length,
    ));
  }

  @override
  Future<ResultWrapper<List<DriveItem>>> fetchDriveItems({
    int limit = DriveRepository.drivePageSize,
    int offset = 0,
  }) async {
    pageCalls++;
    ranges.add((offset, limit));
    _activeCalls++;
    if (_activeCalls > maxActiveCalls) maxActiveCalls = _activeCalls;
    try {
      if (failOffset == offset) {
        return const GenericError<List<DriveItem>>(message: 'page failed');
      }
      return Success(_sorted().skip(offset).take(limit).toList());
    } finally {
      _activeCalls--;
    }
  }

  @override
  Future<ResultWrapper<List<DriveItem>>> fetchDriveItemsIncremental({
    int limit = DriveRepository.drivePageSize,
    int offset = 0,
  }) async {
    final list = incrementalChanges;
    final page = list.skip(offset).take(limit).toList();
    if (offset + page.length >= list.length) {
      incrementalChanges = const [];
    }
    return Success(page);
  }

  @override
  Future<ResultWrapper<List<DriveItemTombstone>>>
      fetchDeletedDriveItemsIncremental({
    int limit = DriveRepository.drivePageSize,
    int offset = 0,
  }) async {
    final list = tombstones;
    final page = list.skip(offset).take(limit).toList();
    if (offset + page.length >= list.length) {
      tombstones = const [];
    }
    return Success(page);
  }
}

List<DriveItem> _fixture() {
  final items = <DriveItem>[];
  var id = 1;
  for (var day = 12; day >= 7; day--) {
    for (var slot = 0; slot < 12; slot++) {
      final created =
          DateTime(2026, 2, day, 12).subtract(Duration(minutes: slot));
      final itemId = id++;
      items.add(DriveItem(
        id: itemId,
        type: slot == 11 ? 'audio' : 'image',
        content: slot == 11
            ? 'uploads/$itemId/original.mp3'
            : 'uploads/$itemId/original.jpg',
        createdAt: created.toIso8601String(),
        updatedAt: _checkpoint,
        isFavorite: 0,
      ));
    }
  }
  return items;
}

DriveItem _newItem(int id, DateTime createdAt) {
  return DriveItem(
    id: id,
    type: 'image',
    content: 'uploads/$id/original.jpg',
    createdAt: createdAt.toIso8601String(),
    updatedAt: _checkpoint,
    isFavorite: 0,
  );
}

DriveItemTombstone _tombstone(int id) => DriveItemTombstone(
      id: id,
      content: 'uploads/$id/original.jpg',
      updatedAt: _checkpoint,
    );

Future<({DriveState state, _SyncFakeDriveRepository repository})> _pumpDrive(
  WidgetTester tester,
  List<DriveItem> items, {
  int preloadPages = 0,
}) async {
  final repository = _SyncFakeDriveRepository(items);
  final state = DriveState(repository: repository);

  tester.view.physicalSize = _viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final cachedItems =
      items.take(DriveRepository.drivePageSize).toList(growable: false);
  await tester.runAsync(() async {
    await StorageService.saveDriveItems(cachedItems);
    await CacheService.saveCheckpoint(CacheService.kDriveItems, _checkpoint);
    await CacheService.saveCheckpoint(
      CacheService.kDriveLastSuccessfulSync,
      DateTime.now().toUtc().toIso8601String(),
    );
    await state.initialLoad();
    await settleMicrotasks();
    for (var page = 0; page < preloadPages; page++) {
      await state.loadMore();
      await settleMicrotasks();
    }
  });

  await tester.pumpWidget(
    ChangeNotifierProvider<DriveState>.value(
      value: state,
      child: MaterialApp(
        theme: AppTheme.dark,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('it'),
        home: DriveScreen(
          tabIndex: 4,
          tabNotifier: TabIndexNotifier(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (state: state, repository: repository);
}

DriveScreenState _screen(WidgetTester tester) =>
    tester.state<DriveScreenState>(find.byType(DriveScreen));

ScrollController _scroll(WidgetTester tester) =>
    _screen(tester).timelineScrollController;

DriveTimelineController _controller(WidgetTester tester) =>
    _screen(tester).timelineController;

double _viewportTop(WidgetTester tester) =>
    tester.getTopLeft(find.byType(CustomScrollView)).dy;

double _cellTop(WidgetTester tester, int itemId) =>
    tester
        .getTopLeft(find.byKey(DriveTimelineContextManager.cellKeyFor(itemId)))
        .dy -
    _viewportTop(tester);

({int id, double top}) _leadingCell(WidgetTester tester) {
  final cells = <({int id, double top})>[];
  for (final element in find
      .byWidgetPredicate((widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>)
              .value
              .startsWith(DriveTimelineContextManager.cellKeyPrefix))
      .evaluate()) {
    final key = element.widget.key! as ValueKey<String>;
    final id = int.parse(
      key.value.substring(DriveTimelineContextManager.cellKeyPrefix.length),
    );
    cells.add((id: id, top: _cellTop(tester, id)));
  }
  expect(cells, isNotEmpty, reason: 'no media cell is visible');
  var leading = cells.first;
  for (final cell in cells.skip(1)) {
    if (cell.top < leading.top - 0.01) leading = cell;
  }
  return leading;
}

Future<void> _alignCellToTop(WidgetTester tester, int itemId) async {
  final controller = _scroll(tester);
  final finder = find.byKey(DriveTimelineContextManager.cellKeyFor(itemId));
  for (var attempt = 0; attempt < 30 && finder.evaluate().isEmpty; attempt++) {
    controller.jumpTo((controller.offset + 300).clamp(
        controller.position.minScrollExtent,
        controller.position.maxScrollExtent));
    await tester.pump();
  }
  expect(finder, findsOneWidget, reason: 'cell $itemId was never built');
  controller.jumpTo((controller.offset + _cellTop(tester, itemId)).clamp(
      controller.position.minScrollExtent,
      controller.position.maxScrollExtent));
  await tester.pumpAndSettle();
}

Future<({int id, double top})> _anchorOnCell(
  WidgetTester tester,
  int itemId,
) async {
  await _alignCellToTop(tester, itemId);
  final controller = _scroll(tester);
  controller.jumpTo((controller.offset + 40).clamp(
      controller.position.minScrollExtent,
      controller.position.maxScrollExtent));
  await tester.pumpAndSettle();
  final leading = _leadingCell(tester);
  expect(leading.id, itemId);
  expect(leading.top, closeTo(-40, 1));
  return leading;
}

Future<void> _settleDrive(WidgetTester tester, DriveState state) async {
  final stopwatch = Stopwatch()..start();
  while (stopwatch.elapsed < const Duration(seconds: 10)) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
    await tester.pump();
    if (!state.isLoadingMore && !tester.binding.hasScheduledFrame) return;
  }
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done,
) async {
  final stopwatch = Stopwatch()..start();
  while (!done() && stopwatch.elapsed < const Duration(seconds: 10)) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
    await tester.pump();
  }
  expect(done(), isTrue, reason: 'Condition not met');
}

Finder _retryFinder() => find.byKey(_retryKey, skipOffstage: false);

bool _chipActive(WidgetTester tester, String label) => tester
    .widget<VPFilterChip>(find.widgetWithText(VPFilterChip, label))
    .isActive;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    installMockPathProvider();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
  });

  testWidgets('incremental sync keeps the anchor in place', (tester) async {
    final app = await _pumpDrive(tester, _fixture(), preloadPages: 2);
    final anchor = await _anchorOnCell(tester, 16);

    app.repository.incrementalChanges = [
      _newItem(101, DateTime(2026, 2, 13, 12)),
      _newItem(100, DateTime(2026, 2, 13, 11)),
    ];
    await tester.runAsync(() async {
      await app.state.syncDriveItems();
      await settleMicrotasks();
    });
    await tester.pumpAndSettle();

    expect(app.state.driveItems, hasLength(74));
    expect(
      app.state.driveItems.take(2).map((item) => item.id),
      containsAll(<int>[100, 101]),
    );
    expect(_leadingCell(tester).id, anchor.id);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));
  });

  testWidgets('incremental update and reordering keeps the anchor in place',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture(), preloadPages: 2);
    final anchor = await _anchorOnCell(tester, 16);

    final updatedItem = DriveItem(
      id: 20,
      type: 'image',
      content: 'uploads/20/original.jpg',
      createdAt: DateTime(2026, 2, 13, 10).toIso8601String(),
      updatedAt: _checkpoint,
      isFavorite: 1,
    );
    app.repository.incrementalChanges = [
      _newItem(101, DateTime(2026, 2, 13, 12)),
      updatedItem,
    ];
    await tester.runAsync(() async {
      await app.state.syncDriveItems();
      await settleMicrotasks();
    });
    await tester.pumpAndSettle();

    expect(app.state.driveItems, hasLength(73));
    expect(
      app.state.driveItems.take(2).map((item) => item.id),
      [101, 20],
    );
    expect(_leadingCell(tester).id, anchor.id);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));
  });

  testWidgets('cache hydration keeps the anchor in place', (tester) async {
    final app = await _pumpDrive(tester, _fixture());
    final anchor = await _anchorOnCell(tester, 4);

    final hydrated = [
      _newItem(101, DateTime(2026, 2, 13, 12)),
      _newItem(100, DateTime(2026, 2, 13, 11)),
      ...app.state.driveItems,
    ];
    await tester.runAsync(() async {
      await StorageService.saveDriveItems(hydrated);
      await app.state.initialLoad();
      await settleMicrotasks();
    });
    await tester.pumpAndSettle();

    expect(app.state.driveItems, hasLength(32));
    expect(_leadingCell(tester).id, anchor.id);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));
  });

  testWidgets('full refresh keeps the anchor in place', (tester) async {
    final app = await _pumpDrive(tester, _fixture(), preloadPages: 2);
    final anchor = await _anchorOnCell(tester, 16);

    app.repository.items = [
      ..._fixture(),
      _newItem(101, DateTime(2026, 2, 13, 12)),
      _newItem(100, DateTime(2026, 2, 13, 11)),
    ];
    await tester.runAsync(() async {
      await CacheService.saveCheckpoint(
        CacheService.kDriveItems,
        CacheService.kCheckpointEmpty,
      );
      await app.state.syncDriveItems();
      await settleMicrotasks();
    });
    await _settleDrive(tester, app.state);
    await tester.pumpAndSettle();

    expect(app.state.driveItems, hasLength(60));
    expect(_leadingCell(tester).id, anchor.id);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));
  });

  testWidgets('realtime replacement recovers an older anchor by paging',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture(), preloadPages: 2);
    final anchor = await _anchorOnCell(tester, 61);
    final rangesBefore = app.repository.ranges.length;

    await tester.runAsync(() async {
      await CacheService.saveCheckpoint(
        CacheService.kDriveItems,
        CacheService.kCheckpointEmpty,
      );
      await app.state.refreshFromRealtime();
      await settleMicrotasks();
    });
    expect(app.state.driveItems, hasLength(30));

    await _pumpUntil(
      tester,
      () =>
          app.state.driveItems.any((item) => item.id == anchor.id) &&
          !app.state.isLoadingMore,
    );
    await _settleDrive(tester, app.state);

    expect(app.state.driveItems, hasLength(72));
    expect(app.state.hasMore, isFalse);
    expect(
      app.repository.ranges.sublist(rangesBefore),
      [(0, 30), (30, 30), (60, 30)],
    );
    expect(app.repository.maxActiveCalls, 1);
    expect(_leadingCell(tester).id, anchor.id);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));
  });

  testWidgets('failed anchor recovery shows retry and resumes on retry',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture(), preloadPages: 2);
    final anchor = await _anchorOnCell(tester, 61);

    app.repository.failOffset = 30;
    await tester.runAsync(() async {
      await CacheService.saveCheckpoint(
        CacheService.kDriveItems,
        CacheService.kCheckpointEmpty,
      );
      await app.state.refreshFromRealtime();
      await settleMicrotasks();
    });
    await _pumpUntil(
      tester,
      () => !app.state.isLoadingMore && _retryFinder().evaluate().isNotEmpty,
    );
    expect(app.state.driveItems, hasLength(30));
    expect(find.text('Riprova', skipOffstage: false), findsOneWidget);

    app.repository.failOffset = null;
    final retry = _retryFinder();
    await tester.ensureVisible(retry);
    await tester.pump();
    await tester.tap(retry);
    await tester.pump();

    await _pumpUntil(
      tester,
      () =>
          app.state.driveItems.any((item) => item.id == anchor.id) &&
          !app.state.isLoadingMore,
    );
    await _settleDrive(tester, app.state);

    expect(_retryFinder(), findsNothing);
    expect(_leadingCell(tester).id, anchor.id);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));
  });

  testWidgets('exhausted recovery keeps the clamped position without reset',
      (tester) async {
    final items = _fixture();
    final app = await _pumpDrive(tester, items, preloadPages: 2);
    final anchor = await _anchorOnCell(tester, 61);

    app.repository.items = items.take(30).toList();
    await tester.runAsync(() async {
      await CacheService.saveCheckpoint(
        CacheService.kDriveItems,
        CacheService.kCheckpointEmpty,
      );
      await app.state.refreshFromRealtime();
      await settleMicrotasks();
    });
    await _settleDrive(tester, app.state);

    final scroll = _scroll(tester);
    expect(app.state.driveItems, hasLength(30));
    expect(app.state.hasMore, isFalse);
    expect(app.state.driveItems.any((item) => item.id == anchor.id), isFalse);
    expect(_retryFinder(), findsNothing);
    expect(tester.takeException(), isNull);
    expect(scroll.offset, greaterThan(0));
    expect(scroll.offset, closeTo(scroll.position.maxScrollExtent, 1));
    expect(_leadingCell(tester).id, isNot(1));
  });

  testWidgets('tombstones above the anchor preserve its viewport position',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture(), preloadPages: 2);
    final anchor = await _anchorOnCell(tester, 16);
    final offsetBefore = _scroll(tester).offset;

    await tester.runAsync(() async {
      await app.state.applyTombstones([
        _tombstone(10),
        _tombstone(11),
        _tombstone(12),
      ]);
      await settleMicrotasks();
    });
    await tester.pumpAndSettle();

    expect(app.state.driveItems, hasLength(69));
    expect(_leadingCell(tester).id, anchor.id);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));
    expect(_scroll(tester).offset, lessThan(offsetBefore));
  });

  testWidgets('a tombstoned anchor keeps the clamped position', (tester) async {
    final app = await _pumpDrive(tester, _fixture(), preloadPages: 2);
    final anchor = await _anchorOnCell(tester, 16);
    final offsetBefore = _scroll(tester).offset;

    await tester.runAsync(() async {
      await app.state.applyTombstones([_tombstone(anchor.id)]);
      await settleMicrotasks();
    });
    await tester.pumpAndSettle();

    expect(app.state.driveItems.any((item) => item.id == anchor.id), isFalse);
    expect(_scroll(tester).offset, closeTo(offsetBefore, 1));
    final leading = _leadingCell(tester);
    expect(leading.id, isNot(anchor.id));
    expect(leading.id, isNot(1));
  });

  testWidgets('Photos keeps its selected day and empties without fallback',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture(), preloadPages: 2);
    final anchor = await _anchorOnCell(tester, 16);
    final projection = DriveTimelineProjection.fromItems(app.state.driveItems);
    final selectedDay =
        projection.dailyGroups.firstWhere((group) => group.key == '2026-02-11');
    expect(selectedDay.items.any((item) => item.id == anchor.id), isTrue);

    _controller(tester).zoomIn();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DriveTimelinePhotosView>(find.byType(DriveTimelinePhotosView))
          .group
          .key,
      selectedDay.key,
    );

    await tester.runAsync(() async {
      await app.state.applyTombstones([_tombstone(anchor.id)]);
      await settleMicrotasks();
    });
    await tester.pumpAndSettle();

    final photos = tester.widget<DriveTimelinePhotosView>(
      find.byType(DriveTimelinePhotosView),
    );
    expect(photos.group.key, selectedDay.key);
    expect(photos.group.items.any((item) => item.id == anchor.id), isFalse);
    expect(find.byKey(ValueKey('day-${selectedDay.key}')), findsOneWidget);

    final remainingIds = [
      for (final item in selectedDay.items)
        if (item.id != anchor.id) item.id,
    ];
    await tester.runAsync(() async {
      await app.state.applyTombstones(
        remainingIds.map(_tombstone).toList(),
      );
      await settleMicrotasks();
    });
    await tester.pumpAndSettle();

    expect(app.state.driveItems, isNotEmpty);
    expect(find.byType(DriveTimelinePhotosView), findsNothing);
    expect(find.byKey(ValueKey('day-${selectedDay.key}')), findsNothing);
    final newestDay = projection.dailyGroups.first;
    expect(newestDay.key, isNot(selectedDay.key));
    expect(find.byKey(ValueKey('day-${newestDay.key}')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('combined realtime updates settle on the latest context',
      (tester) async {
    final original = _fixture();
    final app = await _pumpDrive(tester, original, preloadPages: 2);
    final anchor = await _anchorOnCell(tester, 40);

    final addedFirst = _newItem(100, DateTime(2026, 2, 13, 12));
    final firstServer = [
      for (final item in original)
        if (item.id != 5) item,
      addedFirst,
    ];
    app.repository.items = firstServer;
    app.repository.maxUpdatedAt = '2026-03-01T00:00:00.000Z';
    app.repository.incrementalChanges = [addedFirst];
    await tester.runAsync(() async {
      await app.state.applyTombstones([_tombstone(5)]);
      await settleMicrotasks();
      await app.state.refreshFromRealtime();
      await settleMicrotasks();
    });
    await _pumpUntil(
      tester,
      () =>
          app.state.driveItems.any((item) => item.id == anchor.id) &&
          app.state.driveItems.any((item) => item.id == 100) &&
          !app.state.isLoadingMore,
    );
    await _settleDrive(tester, app.state);

    expect(app.state.driveItems, hasLength(72));
    expect(app.state.driveItems.any((item) => item.id == 5), isFalse);
    expect(_leadingCell(tester).id, anchor.id);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));

    final addedSecond = _newItem(101, DateTime(2026, 2, 14, 12));
    final secondServer = [
      for (final item in firstServer)
        if (item.id != 2) item,
      addedSecond,
    ];
    app.repository.items = secondServer;
    app.repository.maxUpdatedAt = '2026-03-02T00:00:00.000Z';
    app.repository.incrementalChanges = [addedSecond];
    app.repository.tombstones = [_tombstone(2)];
    var secondRefreshDone = false;
    await tester.runAsync(() async {
      unawaited(
        app.state.refreshFromRealtime().whenComplete(() {
          secondRefreshDone = true;
        }),
      );
    });
    await _pumpUntil(
      tester,
      () =>
          secondRefreshDone &&
          app.state.driveItems.any((item) => item.id == anchor.id) &&
          app.state.driveItems.any((item) => item.id == 101) &&
          !app.state.isLoadingMore,
    );
    await _settleDrive(tester, app.state);

    expect(app.state.driveItems, hasLength(72));
    expect(app.state.driveItems.any((item) => item.id == 2), isFalse);
    expect(app.repository.maxActiveCalls, 1);
    expect(_leadingCell(tester).id, anchor.id);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));
  });

  testWidgets(
      'user scrolling during a pending restore keeps the newer position',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture(), preloadPages: 2);
    final anchor = await _anchorOnCell(tester, 16);

    app.repository.incrementalChanges = [
      _newItem(101, DateTime(2026, 2, 13, 12)),
      _newItem(100, DateTime(2026, 2, 13, 11)),
    ];
    await tester.runAsync(() async {
      await app.state.syncDriveItems();
      await settleMicrotasks();
    });
    await tester.pump();

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -220));
    await tester.pump();
    final draggedOffset = _scroll(tester).offset;
    await tester.pumpAndSettle();

    expect(draggedOffset, greaterThan(0));
    expect(_scroll(tester).offset, closeTo(draggedOffset, 1));
    expect(find.byType(CustomScrollView), findsOneWidget);
    expect(
      find.byKey(DriveTimelineContextManager.cellKeyFor(anchor.id)),
      findsOneWidget,
    );
    expect(_cellTop(tester, anchor.id), isNot(closeTo(anchor.top, 1)));
  });

  testWidgets('zoom during a pending restore applies the latest transition',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture(), preloadPages: 2);
    final anchor = await _anchorOnCell(tester, 16);

    app.repository.incrementalChanges = [
      _newItem(101, DateTime(2026, 2, 13, 12)),
      _newItem(100, DateTime(2026, 2, 13, 11)),
    ];
    await tester.runAsync(() async {
      await app.state.syncDriveItems();
      await settleMicrotasks();
    });
    await tester.pump();

    _controller(tester).zoomOut();
    await tester.pumpAndSettle();

    expect(_controller(tester).level, DriveTimelineLevel.months);
    expect(find.byType(DriveTimelineMonthsView), findsOneWidget);
    expect(
      find.byKey(DriveTimelineContextManager.cellKeyFor(anchor.id)),
      findsOneWidget,
    );
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));
    expect(_leadingCell(tester).top, closeTo(anchor.top, 1));
  });

  testWidgets(
      'filter change during a pending restore applies the latest projection',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture(), preloadPages: 2);
    _scroll(tester).jumpTo(0);
    await tester.pumpAndSettle();
    final anchor = _leadingCell(tester);

    app.repository.incrementalChanges = [
      _newItem(101, DateTime(2026, 2, 13, 12)),
      _newItem(100, DateTime(2026, 2, 13, 11)),
    ];
    await tester.runAsync(() async {
      await app.state.syncDriveItems();
      await settleMicrotasks();
    });
    await tester.pump();

    await tester.tap(find.text('FOTO'));
    await tester.pumpAndSettle();

    expect(_scroll(tester).offset, greaterThan(0));
    expect(
      find.byKey(DriveTimelineContextManager.cellKeyFor(anchor.id)),
      findsOneWidget,
    );
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));
    expect(find.byIcon(Icons.audiotrack), findsNothing);

    _scroll(tester).jumpTo(0);
    await tester.pumpAndSettle();
    expect(_chipActive(tester, 'FOTO'), isTrue);
  });

  testWidgets('disposed screen skips pending restoration safely',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture(), preloadPages: 2);
    await _anchorOnCell(tester, 16);

    app.repository.incrementalChanges = [
      _newItem(101, DateTime(2026, 2, 13, 12)),
      _newItem(100, DateTime(2026, 2, 13, 11)),
    ];
    await tester.runAsync(() async {
      await app.state.syncDriveItems();
      await settleMicrotasks();
    });
    await tester.pump();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await app.state.applyTombstones([_tombstone(70)]);
      await settleMicrotasks();
    });
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
