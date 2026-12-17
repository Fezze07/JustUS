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
const ValueKey<String> _paginationIndicatorKey =
    ValueKey<String>('drive-timeline-pagination-indicator');
const ValueKey<String> _paginationRetryKey =
    ValueKey<String>('drive-timeline-pagination-retry');
int _nextPointer = 1;

class _RetryFakeDriveRepository extends DriveRepository {
  _RetryFakeDriveRepository(this.items);

  final List<DriveItem> items;
  final List<(int, int)> ranges = [];
  int pageCalls = 0;
  int _activeCalls = 0;
  int maxActiveCalls = 0;
  bool failNextPage = false;
  bool throwNextPage = false;
  Completer<void>? pageGate;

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

      if (throwNextPage) {
        throwNextPage = false;
        throw StateError('page failed hard');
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

List<DriveItem> _dayPages() {
  return [
    ..._page(1, DateTime(2026, 3, 10, 23)),
    ..._page(31, DateTime(2026, 3, 10, 12)),
    ..._page(61, DateTime(2026, 3, 9, 23)),
    ..._page(91, DateTime(2026, 3, 8, 23)),
  ];
}

List<DriveItem> _crossingDayPages() {
  return [
    ..._page(1, DateTime(2026, 3, 10, 23)),
    ..._page(31, DateTime(2026, 3, 9, 23)),
    ..._page(61, DateTime(2026, 3, 8, 23)),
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

Future<({DriveState state, _RetryFakeDriveRepository repository})> _pumpDrive(
  WidgetTester tester,
  List<DriveItem> items,
) async {
  final repository = _RetryFakeDriveRepository(items);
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

Finder _retryFinder() => find.byKey(_paginationRetryKey, skipOffstage: false);

Future<void> _tapRetry(
  WidgetTester tester, {
  bool ensureVisible = true,
}) async {
  final retry = _retryFinder();
  expect(retry, findsOneWidget);
  if (ensureVisible) {
    await tester.ensureVisible(retry);
    await tester.pump();
  }
  await tester.tap(retry);
  await tester.pump();
}

Future<void> _pinch(WidgetTester tester, {required bool zoomIn}) async {
  final center = tester.getCenter(find.byType(CustomScrollView));
  final first = await tester.createGesture(pointer: _nextPointer++);
  final second = await tester.createGesture(pointer: _nextPointer++);
  await first.down(center - Offset(zoomIn ? 60 : 180, 0));
  await second.down(center + Offset(zoomIn ? 60 : 180, 0));
  await tester.pump();
  await first.moveTo(center - Offset(zoomIn ? 200 : 50, 0));
  await second.moveTo(center + Offset(zoomIn ? 200 : 50, 0));
  await tester.pump();
  await first.up();
  await second.up();
  await tester.pumpAndSettle();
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

Future<void> _failFirstPage(WidgetTester tester, DriveState state,
    _RetryFakeDriveRepository repository) async {
  repository.failNextPage = true;
  await _scrollToBottom(tester);
  await _pumpUntil(
    tester,
    () =>
        repository.pageCalls == 1 &&
        !state.isLoadingMore &&
        _retryFinder().evaluate().isNotEmpty,
  );
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    installMockPathProvider();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    _nextPointer = 1;
  });

  testWidgets(
      'automatic pagination failure shows a localized retry control and keeps items',
      (tester) async {
    final app = await _pumpDrive(tester, _dayPages());
    await _failFirstPage(tester, app.state, app.repository);

    expect(_retryFinder(), findsOneWidget);
    expect(find.text('Riprova'), findsOneWidget);
    expect(
      tester.widget<TextButton>(_retryFinder()).onPressed,
      isNotNull,
    );
    expect(find.byKey(_paginationIndicatorKey), findsNothing);
    expect(app.state.driveItems, hasLength(30));
    expect(app.state.hasMore, isTrue);
    expect(app.repository.ranges, [(30, 30)]);
    expect(app.repository.maxActiveCalls, 1);

    final calls = app.repository.pageCalls;
    for (var index = 0; index < 3; index++) {
      _scroll(tester).jumpTo(_scroll(tester).position.maxScrollExtent - index);
      await tester.pump();
    }
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();
    expect(app.repository.pageCalls, calls);
  });

  testWidgets(
      'explicit retry clears failure and resumes progressive group completion',
      (tester) async {
    final app = await _pumpDrive(tester, _dayPages());
    await _failFirstPage(tester, app.state, app.repository);
    expect(app.repository.pageCalls, 1);

    await _tapRetry(tester);
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 3 &&
          app.state.driveItems.length == 90 &&
          !app.state.isLoadingMore,
    );
    await _settleProgressiveLoad(tester, app.state);

    expect(app.repository.ranges, [(30, 30), (30, 30), (60, 30)]);
    expect(app.repository.maxActiveCalls, 1);
    expect(app.state.driveItems.map((item) => item.id).toSet(), hasLength(90));
    expect(app.state.hasMore, isTrue);
    expect(_retryFinder(), findsNothing);
    expect(find.byKey(_paginationIndicatorKey), findsNothing);
  });

  testWidgets('a successful retry stops when the temporal group is complete',
      (tester) async {
    final app = await _pumpDrive(tester, _crossingDayPages());
    await _failFirstPage(tester, app.state, app.repository);

    await _tapRetry(tester);
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 2 &&
          app.state.driveItems.length == 60 &&
          !app.state.isLoadingMore,
    );
    await _settleProgressiveLoad(tester, app.state);
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();

    expect(app.repository.ranges, [(30, 30), (30, 30)]);
    expect(app.repository.pageCalls, 2);
    expect(app.repository.maxActiveCalls, 1);
    expect(app.state.driveItems, hasLength(60));
    expect(app.state.hasMore, isTrue);
    expect(_retryFinder(), findsNothing);
  });

  testWidgets('repeated retry failures restore the retry control without loops',
      (tester) async {
    final app = await _pumpDrive(tester, _crossingDayPages());
    await _failFirstPage(tester, app.state, app.repository);

    app.repository.failNextPage = true;
    await _tapRetry(tester);
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 2 &&
          !app.state.isLoadingMore &&
          _retryFinder().evaluate().isNotEmpty,
    );
    await tester.pump();

    expect(_retryFinder(), findsOneWidget);
    expect(find.text('Riprova'), findsOneWidget);
    expect(find.byKey(_paginationIndicatorKey), findsNothing);
    expect(app.state.driveItems, hasLength(30));
    expect(app.repository.ranges, [(30, 30), (30, 30)]);

    app.repository.throwNextPage = true;
    await _tapRetry(tester);
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 3 &&
          !app.state.isLoadingMore &&
          _retryFinder().evaluate().isNotEmpty,
    );
    await tester.pump();

    expect(_retryFinder(), findsOneWidget);
    expect(app.state.driveItems, hasLength(30));
    expect(app.repository.ranges, [(30, 30), (30, 30), (30, 30)]);

    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();
    expect(app.repository.pageCalls, 3);

    await _tapRetry(tester);
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 4 &&
          app.state.driveItems.length == 60 &&
          !app.state.isLoadingMore,
    );
    await _settleProgressiveLoad(tester, app.state);

    expect(app.repository.ranges, [
      (30, 30),
      (30, 30),
      (30, 30),
      (30, 30),
    ]);
    expect(app.repository.maxActiveCalls, 1);
    expect(_retryFinder(), findsNothing);
    expect(app.state.driveItems, hasLength(60));
  });

  testWidgets(
      'level, pinch and filter changes preserve failure without triggering retries',
      (tester) async {
    final app = await _pumpDrive(tester, _dayPages());
    await _failFirstPage(tester, app.state, app.repository);
    expect(_retryFinder(), findsOneWidget);

    await _pinch(tester, zoomIn: true);
    expect(_controller(tester).level, DriveTimelineLevel.photos);
    expect(app.repository.pageCalls, 1);
    expect(app.repository.maxActiveCalls, 1);
    expect(_retryFinder(), findsOneWidget);

    await tester.tap(find.byKey(
        DriveTimelineLevelSlider.optionKeyFor(DriveTimelineLevel.months)));
    await tester.pumpAndSettle();
    expect(_controller(tester).level, DriveTimelineLevel.months);
    expect(app.repository.pageCalls, 1);
    expect(app.repository.maxActiveCalls, 1);
    expect(_retryFinder(), findsOneWidget);
    _scroll(tester).jumpTo(0);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(VPFilterChip, 'LIKE'));
    await tester.pumpAndSettle();
    expect(app.repository.pageCalls, 1);
    expect(app.repository.maxActiveCalls, 1);
    expect(_retryFinder(), findsOneWidget);

    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();
    expect(app.repository.pageCalls, 1);
  });

  testWidgets('retry uses the latest Months level to continue pagination',
      (tester) async {
    final app = await _pumpDrive(tester, _fourMonthPages());
    await _failFirstPage(tester, app.state, app.repository);

    await tester.tap(find.byKey(
        DriveTimelineLevelSlider.optionKeyFor(DriveTimelineLevel.months)));
    await tester.pumpAndSettle();
    expect(_controller(tester).level, DriveTimelineLevel.months);
    expect(app.repository.pageCalls, 1);
    expect(_retryFinder(), findsOneWidget);

    await _tapRetry(tester);
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 3 &&
          app.state.driveItems.length == 90 &&
          !app.state.isLoadingMore,
    );
    await _settleProgressiveLoad(tester, app.state);

    expect(app.repository.ranges, [(30, 30), (30, 30), (60, 30)]);
    expect(app.repository.maxActiveCalls, 1);
    expect(app.state.driveItems, hasLength(90));
    expect(app.state.hasMore, isTrue);
    expect(_controller(tester).level, DriveTimelineLevel.months);
    expect(_retryFinder(), findsNothing);
  });

  testWidgets(
      'retry in Photos uses the latest selected-day context before stopping',
      (tester) async {
    final items = [
      ..._page(1, DateTime(2026, 3, 10, 23), count: 15),
      ..._page(16, DateTime(2026, 3, 9, 23), count: 15),
      ..._page(31, DateTime(2026, 3, 9, 12)),
      ..._page(61, DateTime(2026, 3, 8, 23)),
    ];
    final app = await _pumpDrive(tester, items);
    await _failFirstPage(tester, app.state, app.repository);

    _scroll(tester).jumpTo(0);
    await tester.pump();
    expect(_controller(tester).zoomIn(), isTrue);
    await _pumpFrames(tester, 12);
    expect(_controller(tester).level, DriveTimelineLevel.photos);
    expect(find.byKey(const ValueKey('day-2026-03-10')), findsOneWidget);
    expect(app.repository.pageCalls, 1);
    expect(_retryFinder(), findsOneWidget);

    await _tapRetry(tester);
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 2 &&
          app.state.driveItems.length == 60 &&
          !app.state.isLoadingMore,
    );
    await _settleProgressiveLoad(tester, app.state);

    expect(app.repository.pageCalls, 2);
    expect(app.repository.ranges, [(30, 30), (30, 30)]);
    expect(app.repository.maxActiveCalls, 1);
    expect(app.state.driveItems, hasLength(60));
    expect(_controller(tester).level, DriveTimelineLevel.photos);
    expect(_retryFinder(), findsNothing);
  });

  testWidgets(
      'temporal anchor and viewport stay stable across failure and retry',
      (tester) async {
    final app = await _pumpDrive(tester, _crossingDayPages());
    final gate = Completer<void>();
    app.repository.pageGate = gate;
    app.repository.failNextPage = true;
    final scroll = _scroll(tester);

    scroll.jumpTo(scroll.position.maxScrollExtent - 50);
    await tester.pump();
    await _pumpUntil(
      tester,
      () => app.repository.pageCalls == 1 && app.state.isLoadingMore,
    );
    final offsetBefore = scroll.offset;
    final leadingBefore = _leadingCell(tester);

    gate.complete();
    await _pumpUntil(
      tester,
      () => !app.state.isLoadingMore && _retryFinder().evaluate().isNotEmpty,
    );
    await tester.pump();

    expect(scroll.offset, closeTo(offsetBefore, 0.5));
    final leadingFailed = _leadingCell(tester);
    expect(leadingFailed.id, leadingBefore.id);
    expect(leadingFailed.top, closeTo(leadingBefore.top, 0.5));

    await _tapRetry(tester, ensureVisible: false);
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 2 &&
          app.state.driveItems.length == 60 &&
          !app.state.isLoadingMore,
    );
    await _settleProgressiveLoad(tester, app.state);

    final leadingAfter = _leadingCell(tester);
    expect(leadingAfter.id, leadingBefore.id);
    expect(leadingAfter.top, closeTo(leadingBefore.top, 0.5));
    expect(scroll.offset, closeTo(offsetBefore, 0.5));
  });

  testWidgets('retry keeps one active request and replaces the retry control',
      (tester) async {
    final app = await _pumpDrive(tester, _crossingDayPages());
    await _failFirstPage(tester, app.state, app.repository);
    final gate = Completer<void>();
    app.repository.pageGate = gate;

    await _tapRetry(tester);
    await _pumpUntil(
      tester,
      () => app.repository.pageCalls == 2 && app.state.isLoadingMore,
    );
    await tester.pump();
    await tester.pump();
    expect(find.byKey(_paginationIndicatorKey), findsOneWidget);
    expect(_retryFinder(), findsNothing);
    expect(app.repository.maxActiveCalls, 1);

    final scroll = _scroll(tester);
    for (var index = 0; index < 4; index++) {
      scroll.jumpTo(scroll.position.maxScrollExtent - index * 20);
      await tester.pump();
    }
    expect(app.repository.pageCalls, 2);

    gate.complete();
    await _pumpUntil(
      tester,
      () =>
          app.state.driveItems.length == 60 &&
          !app.state.isLoadingMore &&
          app.repository.pageCalls == 2,
    );
    await _settleProgressiveLoad(tester, app.state);

    expect(app.repository.maxActiveCalls, 1);
    expect(find.byKey(_paginationIndicatorKey), findsNothing);
    expect(_retryFinder(), findsNothing);
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();
    expect(app.repository.pageCalls, 2);
  });

  testWidgets('retry control disappears when the retry exhausts all pages',
      (tester) async {
    final items = [
      ..._page(1, DateTime(2026, 3, 10, 23)),
      ..._page(31, DateTime(2026, 3, 10, 12), count: 15),
    ];
    final app = await _pumpDrive(tester, items);
    await _failFirstPage(tester, app.state, app.repository);
    expect(_retryFinder(), findsOneWidget);

    await _tapRetry(tester);
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 2 &&
          app.state.driveItems.length == 45 &&
          !app.state.isLoadingMore,
    );
    await _settleProgressiveLoad(tester, app.state);

    expect(app.repository.ranges, [(30, 30), (30, 30)]);
    expect(app.state.hasMore, isFalse);
    expect(_retryFinder(), findsNothing);
    expect(find.byKey(_paginationIndicatorKey), findsNothing);

    await _scrollToBottom(tester);
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();
    expect(app.repository.pageCalls, 2);
  });
}
