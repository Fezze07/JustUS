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

class _PagedFakeDriveRepository extends DriveRepository {
  _PagedFakeDriveRepository(this.items);

  final List<DriveItem> items;
  final List<(int, int)> ranges = [];
  int pageCalls = 0;
  int _activeCalls = 0;
  int maxActiveCalls = 0;
  int? failOnPageCall;
  int? stallOnPageCall;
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

      if (failOnPageCall == pageCalls) {
        return const GenericError<List<DriveItem>>(message: 'page failed');
      }
      if (stallOnPageCall == pageCalls) {
        return const Success<List<DriveItem>>([]);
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

DriveItem _item(int id, DateTime createdAt, {int isFavorite = 0}) {
  return DriveItem(
    id: id,
    type: 'image',
    content: 'uploads/$id/original.jpg',
    createdAt: createdAt.toIso8601String(),
    updatedAt: _checkpoint,
    isFavorite: isFavorite,
  );
}

List<DriveItem> _page(
  int startId,
  DateTime start, {
  int count = DriveRepository.drivePageSize,
  int isFavorite = 0,
}) {
  return [
    for (var index = 0; index < count; index++)
      _item(
        startId + index,
        start.subtract(Duration(minutes: index)),
        isFavorite: isFavorite,
      ),
  ];
}

Future<({DriveState state, _PagedFakeDriveRepository repository})> _pumpDrive(
  WidgetTester tester,
  List<DriveItem> items,
) async {
  final repository = _PagedFakeDriveRepository(items);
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

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester
      .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pump();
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

  testWidgets('loads consecutive pages until the daily boundary is crossed',
      (tester) async {
    final items = [
      ..._page(1, DateTime(2026, 3, 10, 23)),
      ..._page(31, DateTime(2026, 3, 10, 12)),
      ..._page(61, DateTime(2026, 3, 10, 1)),
      ..._page(91, DateTime(2026, 3, 9, 23)),
      ..._page(121, DateTime(2026, 3, 8, 23)),
    ];
    final app = await _pumpDrive(tester, items);

    await _scrollToBottom(tester);
    await _pumpUntil(
      tester,
      () =>
          app.state.driveItems.length == 120 &&
          app.repository.pageCalls == 3 &&
          !app.state.isLoadingMore,
    );
    await _settle(tester);

    expect(app.repository.ranges, [(30, 30), (60, 30), (90, 30)]);
    expect(app.repository.ranges.every((range) => range.$2 == 30), isTrue);
    expect(app.repository.maxActiveCalls, 1);
    expect(app.state.driveItems, hasLength(120));
    expect(app.state.hasMore, isTrue);
  });

  testWidgets('stops after the page that crosses the boundary', (tester) async {
    final items = [
      ..._page(1, DateTime(2026, 3, 10, 23)),
      ..._page(31, DateTime(2026, 3, 9, 23)),
      ..._page(61, DateTime(2026, 3, 8, 23)),
    ];
    final app = await _pumpDrive(tester, items);

    await _scrollToBottom(tester);
    await _pumpUntil(
      tester,
      () =>
          app.state.driveItems.length == 60 &&
          app.repository.pageCalls == 1 &&
          !app.state.isLoadingMore,
    );
    await _settle(tester);

    expect(app.repository.ranges, [(30, 30)]);
    expect(app.repository.pageCalls, 1);
    expect(app.state.driveItems, hasLength(60));
    expect(app.state.hasMore, isTrue);
  });

  testWidgets('stops when the final page completes the remaining group',
      (tester) async {
    final items = [
      ..._page(1, DateTime(2026, 3, 10, 23)),
      ..._page(31, DateTime(2026, 3, 10, 12)),
      ..._page(61, DateTime(2026, 3, 10, 1)),
    ];
    final app = await _pumpDrive(tester, items);

    await _scrollToBottom(tester);
    await _pumpUntil(
      tester,
      () =>
          !app.state.hasMore &&
          app.repository.pageCalls == 2 &&
          !app.state.isLoadingMore,
    );
    await _settle(tester);

    expect(app.repository.ranges, [(30, 30), (60, 30)]);
    expect(app.state.driveItems, hasLength(90));
    expect(app.state.hasMore, isFalse);
  });

  testWidgets('months level completes its oldest month', (tester) async {
    final items = [
      ..._page(1, DateTime(2026, 3, 10, 23)),
      ..._page(31, DateTime(2026, 3, 5, 23)),
      ..._page(61, DateTime(2026, 2, 28, 23)),
      ..._page(91, DateTime(2026, 1, 15, 23)),
    ];
    final app = await _pumpDrive(tester, items);

    _controller(tester).zoomOut();
    await _pumpUntil(
      tester,
      () =>
          _controller(tester).level == DriveTimelineLevel.months &&
          app.state.driveItems.length == 90 &&
          app.repository.pageCalls == 2 &&
          !app.state.isLoadingMore,
    );
    await _settle(tester);

    expect(app.repository.ranges, [(30, 30), (60, 30)]);
    expect(find.byType(DriveTimelineMonthsView), findsOneWidget);
    expect(app.state.hasMore, isTrue);
  });

  testWidgets('photos level completes the selected day', (tester) async {
    final items = [
      ..._page(1, DateTime(2026, 3, 10, 23)),
      ..._page(31, DateTime(2026, 3, 10, 12)),
      ..._page(61, DateTime(2026, 3, 9, 23)),
      ..._page(91, DateTime(2026, 3, 8, 23)),
    ];
    final app = await _pumpDrive(tester, items);

    _controller(tester).zoomIn();
    await _pumpUntil(
      tester,
      () =>
          _controller(tester).level == DriveTimelineLevel.photos &&
          app.state.driveItems.length == 90 &&
          app.repository.pageCalls == 2 &&
          !app.state.isLoadingMore,
    );
    await _settle(tester);

    expect(app.repository.ranges, [(30, 30), (60, 30)]);
    expect(find.byType(DriveTimelinePhotosView), findsOneWidget);
    expect(find.byKey(const ValueKey('day-2026-03-10')), findsOneWidget);
    expect(app.state.hasMore, isTrue);
  });

  testWidgets('active filters use the unfiltered boundary', (tester) async {
    final items = [
      ..._page(1, DateTime(2026, 3, 10, 23), isFavorite: 1),
      ..._page(31, DateTime(2026, 3, 9, 23)),
      ..._page(61, DateTime(2026, 3, 8, 23), isFavorite: 1),
      ..._page(91, DateTime(2026, 3, 7, 23)),
    ];
    final app = await _pumpDrive(tester, items);

    await tester.tap(find.text('LIKE'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<VPFilterChip>(find.widgetWithText(VPFilterChip, 'LIKE'))
          .isActive,
      isTrue,
    );

    await _scrollToBottom(tester);
    await _pumpUntil(
      tester,
      () =>
          app.state.driveItems.length == 60 &&
          app.repository.pageCalls == 1 &&
          !app.state.isLoadingMore,
    );
    await _settle(tester);

    expect(app.repository.ranges, [(30, 30)]);
    expect(app.state.driveItems, hasLength(60));
    expect(app.state.hasMore, isTrue);
    final visibleIds = _visibleCellIds(tester);
    expect(visibleIds, isNotEmpty);
    expect(visibleIds.every((id) => id >= 1 && id <= 30), isTrue);
  });

  testWidgets('a failed page stops progressive loading without a retry',
      (tester) async {
    final items = [
      ..._page(1, DateTime(2026, 3, 10, 23)),
      ..._page(31, DateTime(2026, 3, 10, 12)),
      ..._page(61, DateTime(2026, 3, 10, 1)),
      ..._page(91, DateTime(2026, 3, 9, 23)),
    ];
    final app = await _pumpDrive(tester, items);
    app.repository.failOnPageCall = 2;

    await _scrollToBottom(tester);
    await _pumpUntil(
      tester,
      () =>
          app.state.driveItems.length == 60 &&
          app.repository.pageCalls == 2 &&
          !app.state.isLoadingMore,
    );
    await _settle(tester);

    expect(app.repository.pageCalls, 2);
    expect(app.state.driveItems, hasLength(60));
    expect(app.state.hasMore, isTrue);
  });

  testWidgets('a stalled page stops progressive loading without a retry',
      (tester) async {
    final items = [
      ..._page(1, DateTime(2026, 3, 10, 23)),
      ..._page(31, DateTime(2026, 3, 10, 12)),
      ..._page(61, DateTime(2026, 3, 10, 1)),
      ..._page(91, DateTime(2026, 3, 9, 23)),
    ];
    final app = await _pumpDrive(tester, items);
    app.repository.stallOnPageCall = 2;

    await _scrollToBottom(tester);
    await _pumpUntil(
      tester,
      () =>
          app.state.driveItems.length == 60 &&
          app.repository.pageCalls == 2 &&
          !app.state.isLoadingMore,
    );
    await _settle(tester);

    expect(app.repository.pageCalls, 2);
    expect(app.state.driveItems, hasLength(60));
    expect(app.state.hasMore, isFalse);
  });

  testWidgets('keeps the temporal anchor and viewport during progressive pages',
      (tester) async {
    final items = [
      ..._page(1, DateTime(2026, 3, 10, 23)),
      ..._page(31, DateTime(2026, 3, 10, 12)),
      ..._page(61, DateTime(2026, 3, 10, 1)),
      ..._page(91, DateTime(2026, 3, 9, 23)),
    ];
    final app = await _pumpDrive(tester, items);
    final gate = Completer<void>();
    app.repository.pageGate = gate;
    final controller = _scroll(tester);

    controller.jumpTo(controller.position.maxScrollExtent - 200);
    await tester.pump();
    await _pumpUntil(
      tester,
      () => app.repository.pageCalls == 1 && app.state.isLoadingMore,
    );

    final offsetBefore = controller.offset;
    final leadingBefore = _leadingCell(tester);

    gate.complete();
    await _pumpUntil(
      tester,
      () =>
          app.state.driveItems.length == 120 &&
          app.repository.pageCalls == 3 &&
          !app.state.isLoadingMore,
    );
    await tester.pump();

    final leadingAfter = _leadingCell(tester);
    expect(controller.offset, closeTo(offsetBefore, 0.5));
    expect(leadingAfter.id, leadingBefore.id);
    expect(leadingAfter.top, closeTo(leadingBefore.top, 0.5));
  });
}
