import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';
import 'test_helpers/settle_helpers.dart';

const String _checkpoint = '2026-03-31T00:00:00.000Z';
const Size _viewport = Size(800, 700);

class _ZoomFakeDriveRepository extends DriveRepository {
  _ZoomFakeDriveRepository(this.items);

  final List<DriveItem> items;
  final List<(int, int)> ranges = [];
  int pageCalls = 0;
  int _activeCalls = 0;
  int maxActiveCalls = 0;
  Completer<void>? pageGate;
  bool failNextPage = false;

  @override
  Future<ResultWrapper<DriveChangeProbe>> fetchChangeProbe() async {
    return Success(DriveChangeProbe(
      maxUpdatedAt: _checkpoint,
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
      final gate = pageGate;
      if (gate != null) {
        pageGate = null;
        await gate.future;
      }

      if (failNextPage) {
        failNextPage = false;
        return const GenericError<List<DriveItem>>(message: 'page failed');
      }

      return Success(items.skip(offset).take(limit).toList());
    } finally {
      _activeCalls--;
    }
  }

  @override
  Future<ResultWrapper<List<DriveItem>>> fetchDriveItemsIncremental({
    int limit = DriveRepository.drivePageSize,
    int offset = 0,
  }) async =>
      const Success<List<DriveItem>>([]);

  @override
  Future<ResultWrapper<List<DriveItemTombstone>>>
      fetchDeletedDriveItemsIncremental({
    int limit = DriveRepository.drivePageSize,
    int offset = 0,
  }) async =>
          const Success<List<DriveItemTombstone>>([]);
}

DriveItem _item(int id, DateTime createdAt) {
  return DriveItem(
    id: id,
    type: 'image',
    content: 'uploads/$id/original.jpg',
    createdAt: createdAt.toIso8601String(),
    updatedAt: _checkpoint,
    isFavorite: 0,
  );
}

List<DriveItem> _page(int startId, DateTime start, {int count = 30}) {
  return [
    for (var index = 0; index < count; index++)
      _item(startId + index, start.subtract(Duration(minutes: index))),
  ];
}

List<DriveItem> _fourMonthPages() {
  return [
    ..._page(1, DateTime(2026, 3, 10, 23)),
    ..._page(31, DateTime(2026, 3, 9, 23)),
    ..._page(61, DateTime(2026, 2, 28, 23)),
    ..._page(91, DateTime(2026, 1, 15, 23)),
  ];
}

Future<({DriveState state, _ZoomFakeDriveRepository repository})> _pumpDrive(
  WidgetTester tester,
  List<DriveItem> items,
) async {
  final repository = _ZoomFakeDriveRepository(items);
  final state = DriveState(repository: repository);
  addTearDown(state.clear);

  tester.view.physicalSize = _viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.runAsync(() async {
    await StorageService.saveDriveItems(
      items.take(DriveRepository.drivePageSize).toList(),
    );
    await CacheService.saveCheckpoint(CacheService.kDriveItems, _checkpoint);
    await CacheService.saveCheckpoint(
      CacheService.kDriveLastSuccessfulSync,
      DateTime.now().toUtc().toIso8601String(),
    );
    await state.initialLoad();
    await settleMicrotasks();
  });

  await tester.pumpWidget(
    ChangeNotifierProvider<DriveState>.value(
      value: state,
      child: MaterialApp(
        theme: AppTheme.dark,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('it'),
        home: DriveScreen(tabIndex: 4, tabNotifier: TabIndexNotifier()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (state: state, repository: repository);
}

Future<void> _pumpUntil(WidgetTester tester, bool Function() done) async {
  final stopwatch = Stopwatch()..start();
  while (!done() && stopwatch.elapsed < const Duration(seconds: 10)) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
    await tester.pump();
  }
  expect(done(), isTrue, reason: 'Condition not met');
}

Future<void> _settleProgressiveLoad(
  WidgetTester tester,
  DriveState state,
) async {
  final stopwatch = Stopwatch()..start();
  while (stopwatch.elapsed < const Duration(seconds: 10)) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
    await tester.pump();
    if (!state.isLoadingMore && !tester.binding.hasScheduledFrame) return;
  }
}

Future<void> _pumpFrames(WidgetTester tester, [int count = 8]) async {
  for (var index = 0; index < count; index++) {
    await tester.pump();
  }
}

DriveScreenState _screen(WidgetTester tester) =>
    tester.state<DriveScreenState>(find.byType(DriveScreen));

ScrollController _scroll(WidgetTester tester) =>
    _screen(tester).timelineScrollController;

DriveTimelineController _controller(WidgetTester tester) =>
    _screen(tester).timelineController;

Future<void> _scrollToBottom(WidgetTester tester) async {
  final controller = _scroll(tester);
  expect(controller.hasClients, isTrue);
  controller.jumpTo(controller.position.maxScrollExtent);
  await tester.pump();
}

double _viewportTop(WidgetTester tester) =>
    tester.getTopLeft(find.byType(CustomScrollView)).dy;

double _cellTop(WidgetTester tester, int itemId) =>
    tester
        .getTopLeft(find.byKey(DriveTimelineContextManager.cellKeyFor(itemId)))
        .dy -
    _viewportTop(tester);

List<int> _visibleCellIds(WidgetTester tester) {
  final ids = <int>[];
  for (final element in find
      .byWidgetPredicate((widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>)
              .value
              .startsWith(DriveTimelineContextManager.cellKeyPrefix))
      .evaluate()) {
    final key = element.widget.key! as ValueKey<String>;
    ids.add(int.parse(
      key.value.substring(DriveTimelineContextManager.cellKeyPrefix.length),
    ));
  }
  return ids;
}

({int id, double top}) _leadingCell(WidgetTester tester) {
  final ids = _visibleCellIds(tester);
  expect(ids, isNotEmpty, reason: 'no media cell is visible');

  var leading = (id: ids.first, top: _cellTop(tester, ids.first));
  for (final id in ids.skip(1)) {
    final top = _cellTop(tester, id);
    if (top < leading.top - 0.01) leading = (id: id, top: top);
  }
  return leading;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    installMockPathProvider();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
  });

  testWidgets(
      'Months to Days in flight reevaluates days and stops at the earlier day boundary',
      (tester) async {
    final items = [
      ..._page(1, DateTime(2026, 3, 10, 23)),
      ..._page(31, DateTime(2026, 3, 10, 12)),
      ..._page(61, DateTime(2026, 3, 9, 23)),
      ..._page(91, DateTime(2026, 2, 28, 23)),
    ];
    final app = await _pumpDrive(tester, items);
    final gate = Completer<void>();
    app.repository.pageGate = gate;

    expect(_controller(tester).zoomOut(), isTrue);
    await _pumpUntil(
      tester,
      () =>
          _controller(tester).level == DriveTimelineLevel.months &&
          app.repository.pageCalls == 1 &&
          app.state.isLoadingMore,
    );

    expect(_controller(tester).zoomIn(), isTrue);
    await _pumpFrames(tester);
    expect(_controller(tester).level, DriveTimelineLevel.days);
    expect(app.repository.pageCalls, 1);
    expect(app.repository.maxActiveCalls, 1);
    expect(app.state.isLoadingMore, isTrue);

    gate.complete();
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 2 &&
          app.state.driveItems.length == 90 &&
          !app.state.isLoadingMore,
    );
    await _settleProgressiveLoad(tester, app.state);

    expect(app.repository.ranges, [(30, 30), (60, 30)]);
    expect(app.repository.maxActiveCalls, 1);
    expect(app.state.driveItems, hasLength(90));
    expect(app.state.hasMore, isTrue);
    expect(_controller(tester).level, DriveTimelineLevel.days);
  });

  testWidgets(
      'Days to Photos in flight uses the latest selected-day anchor and stops when complete',
      (tester) async {
    final items = [
      ..._page(1, DateTime(2026, 3, 10, 23), count: 29),
      _item(30, DateTime(2026, 3, 9, 23)),
      ..._page(31, DateTime(2026, 3, 9, 22)),
      ..._page(61, DateTime(2026, 3, 8, 23)),
    ];
    final app = await _pumpDrive(tester, items);
    final gate = Completer<void>();
    app.repository.pageGate = gate;

    await _scrollToBottom(tester);
    await _pumpUntil(
      tester,
      () => app.repository.pageCalls == 1 && app.state.isLoadingMore,
    );

    _scroll(tester).jumpTo(0);
    await tester.pump();
    expect(_controller(tester).zoomIn(), isTrue);
    await _pumpFrames(tester);
    expect(_controller(tester).level, DriveTimelineLevel.photos);
    expect(_controller(tester).navigationRevision, 1);
    expect(app.repository.pageCalls, 1);
    expect(app.repository.maxActiveCalls, 1);

    gate.complete();
    await _pumpUntil(
      tester,
      () =>
          app.state.driveItems.length == 60 &&
          !app.state.isLoadingMore &&
          app.repository.pageCalls == 1,
    );
    await _settleProgressiveLoad(tester, app.state);

    expect(app.repository.ranges, [(30, 30)]);
    expect(app.repository.pageCalls, 1);
    expect(app.repository.maxActiveCalls, 1);
    expect(app.state.driveItems, hasLength(60));
    expect(app.state.hasMore, isTrue);
    expect(_controller(tester).level, DriveTimelineLevel.photos);
    expect(find.byType(DriveTimelinePhotosView), findsOneWidget);
    expect(find.byKey(const ValueKey('day-2026-03-10')), findsOneWidget);
  });

  testWidgets('Photos to Days in flight continues until the day boundary',
      (tester) async {
    final app = await _pumpDrive(tester, _fourMonthPages());
    final gate = Completer<void>();
    app.repository.pageGate = gate;

    expect(_controller(tester).zoomIn(), isTrue);
    await _pumpUntil(
      tester,
      () =>
          _controller(tester).level == DriveTimelineLevel.photos &&
          app.repository.pageCalls == 1 &&
          app.state.isLoadingMore,
    );
    expect(app.repository.maxActiveCalls, 1);
    expect(app.state.driveItems, hasLength(30));

    expect(_controller(tester).zoomOut(), isTrue);
    await _pumpFrames(tester);
    expect(_controller(tester).level, DriveTimelineLevel.days);
    expect(_controller(tester).navigationRevision, 2);
    expect(app.repository.pageCalls, 1);
    expect(app.repository.maxActiveCalls, 1);

    gate.complete();
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 2 &&
          app.state.driveItems.length == 90 &&
          !app.state.isLoadingMore,
    );
    await _settleProgressiveLoad(tester, app.state);

    expect(app.repository.ranges, [(30, 30), (60, 30)]);
    expect(app.repository.maxActiveCalls, 1);
    expect(app.state.driveItems, hasLength(90));
    expect(app.state.hasMore, isTrue);
    expect(_controller(tester).level, DriveTimelineLevel.days);
  });

  testWidgets('Days to Months in flight continues until an earlier month',
      (tester) async {
    final app = await _pumpDrive(tester, _fourMonthPages());
    final gate = Completer<void>();
    app.repository.pageGate = gate;

    await _scrollToBottom(tester);
    await _pumpUntil(
      tester,
      () => app.repository.pageCalls == 1 && app.state.isLoadingMore,
    );

    expect(_controller(tester).zoomOut(), isTrue);
    await _pumpFrames(tester);
    expect(_controller(tester).level, DriveTimelineLevel.months);
    expect(_controller(tester).navigationRevision, 1);
    expect(app.repository.pageCalls, 1);
    expect(app.repository.maxActiveCalls, 1);

    gate.complete();
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 2 &&
          app.state.driveItems.length == 90 &&
          !app.state.isLoadingMore,
    );
    await _settleProgressiveLoad(tester, app.state);

    expect(app.repository.ranges, [(30, 30), (60, 30)]);
    expect(app.repository.maxActiveCalls, 1);
    expect(app.state.driveItems, hasLength(90));
    expect(app.state.hasMore, isTrue);
    expect(_controller(tester).level, DriveTimelineLevel.months);
  });

  testWidgets(
      'multiple rapid zoom changes during one request use the latest level without overlap',
      (tester) async {
    final app = await _pumpDrive(tester, _fourMonthPages());
    final gate = Completer<void>();
    app.repository.pageGate = gate;

    await _scrollToBottom(tester);
    await _pumpUntil(
      tester,
      () => app.repository.pageCalls == 1 && app.state.isLoadingMore,
    );

    expect(_controller(tester).zoomOut(), isTrue);
    expect(_controller(tester).zoomIn(), isTrue);
    expect(_controller(tester).zoomOut(), isTrue);
    await _pumpFrames(tester);

    expect(_controller(tester).level, DriveTimelineLevel.months);
    expect(_controller(tester).navigationRevision, 3);
    expect(app.repository.pageCalls, 1);
    expect(app.repository.maxActiveCalls, 1);
    expect(app.state.isLoadingMore, isTrue);

    gate.complete();
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 2 &&
          app.state.driveItems.length == 90 &&
          !app.state.isLoadingMore,
    );
    await _settleProgressiveLoad(tester, app.state);

    expect(app.repository.ranges, [(30, 30), (60, 30)]);
    expect(app.repository.maxActiveCalls, 1);
    expect(app.state.driveItems, hasLength(90));
    expect(app.state.hasMore, isTrue);
    expect(_controller(tester).navigationRevision, 3);
  });

  testWidgets(
      'an in-flight page merges once and advances repository offsets sequentially',
      (tester) async {
    final app = await _pumpDrive(tester, _fourMonthPages());
    final gate = Completer<void>();
    app.repository.pageGate = gate;

    await _scrollToBottom(tester);
    await _pumpUntil(
      tester,
      () => app.repository.pageCalls == 1 && app.state.isLoadingMore,
    );
    expect(_controller(tester).zoomOut(), isTrue);
    await _pumpFrames(tester);

    gate.complete();
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 2 &&
          app.state.driveItems.length == 90 &&
          !app.state.isLoadingMore,
    );
    await _settleProgressiveLoad(tester, app.state);

    expect(app.repository.ranges, [(30, 30), (60, 30)]);
    expect(app.repository.maxActiveCalls, 1);
    final ids = app.state.driveItems.map((item) => item.id).toList();
    expect(ids, hasLength(90));
    expect(ids.toSet(), hasLength(90));
    expect(
      ids.toSet(),
      equals({for (var id = 1; id <= 90; id++) id}),
    );
  });

  testWidgets(
      'temporal anchor and viewport position stay stable across zoom and pages',
      (tester) async {
    final app = await _pumpDrive(tester, _fourMonthPages());
    final gate = Completer<void>();
    app.repository.pageGate = gate;
    final scroll = _scroll(tester);

    scroll.jumpTo(scroll.position.maxScrollExtent - 200);
    await tester.pump();
    await _pumpUntil(
      tester,
      () => app.repository.pageCalls == 1 && app.state.isLoadingMore,
    );
    final leadingBefore = _leadingCell(tester);

    expect(_controller(tester).zoomOut(), isTrue);
    await _pumpFrames(tester, 12);
    final leadingDuring = _leadingCell(tester);
    expect(leadingDuring.id, leadingBefore.id);
    expect(leadingDuring.top, closeTo(leadingBefore.top, 0.5));

    gate.complete();
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 2 &&
          app.state.driveItems.length == 90 &&
          !app.state.isLoadingMore,
    );
    await _settleProgressiveLoad(tester, app.state);

    final leadingAfter = _leadingCell(tester);
    expect(leadingAfter.id, leadingBefore.id);
    expect(leadingAfter.top, closeTo(leadingBefore.top, 0.5));
    expect(app.repository.maxActiveCalls, 1);
  });

  testWidgets('stops when the final page leaves no more pages during zoom',
      (tester) async {
    final items = [
      ..._page(1, DateTime(2026, 3, 10, 23)),
      ..._page(31, DateTime(2026, 3, 10, 12)),
      ..._page(61, DateTime(2026, 3, 10, 1), count: 15),
    ];
    final app = await _pumpDrive(tester, items);
    final gate = Completer<void>();
    app.repository.pageGate = gate;

    await _scrollToBottom(tester);
    await _pumpUntil(
      tester,
      () => app.repository.pageCalls == 1 && app.state.isLoadingMore,
    );
    expect(_controller(tester).zoomOut(), isTrue);
    await _pumpFrames(tester);

    gate.complete();
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 2 &&
          app.state.driveItems.length == 75 &&
          !app.state.hasMore &&
          !app.state.isLoadingMore,
    );
    await _settleProgressiveLoad(tester, app.state);

    expect(app.repository.ranges, [(30, 30), (60, 30)]);
    expect(app.repository.pageCalls, 2);
    expect(app.state.driveItems, hasLength(75));
    expect(app.state.hasMore, isFalse);

    await _scrollToBottom(tester);
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    expect(app.repository.pageCalls, 2);
  });

  testWidgets('a failed in-flight page after a zoom does not retry',
      (tester) async {
    final app = await _pumpDrive(tester, _fourMonthPages());
    final gate = Completer<void>();
    app.repository.pageGate = gate;
    app.repository.failNextPage = true;

    expect(_controller(tester).zoomIn(), isTrue);
    await _pumpUntil(
      tester,
      () =>
          _controller(tester).level == DriveTimelineLevel.photos &&
          app.repository.pageCalls == 1 &&
          app.state.isLoadingMore,
    );
    expect(_controller(tester).zoomOut(), isTrue);
    await _pumpFrames(tester);
    expect(_controller(tester).level, DriveTimelineLevel.days);
    expect(app.repository.pageCalls, 1);
    expect(app.repository.maxActiveCalls, 1);

    gate.complete();
    await _pumpUntil(tester, () => !app.state.isLoadingMore);
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();

    expect(app.repository.pageCalls, 1);
    expect(app.repository.maxActiveCalls, 1);
    expect(app.state.driveItems, hasLength(30));
    expect(app.state.hasMore, isTrue);
    expect(_controller(tester).level, DriveTimelineLevel.days);
  });
}
