import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';
import 'test_helpers/settle_helpers.dart';

const String _checkpoint = '2026-01-31T00:00:00.000Z';
const Size _viewport = Size(800, 700);
const ValueKey<String> _paginationIndicatorKey =
    ValueKey<String>('drive-timeline-pagination-indicator');
const ValueKey<String> _paginationRetryKey =
    ValueKey<String>('drive-timeline-pagination-retry');

class _PagedFakeDriveRepository extends DriveRepository {
  _PagedFakeDriveRepository(this.items);

  final List<DriveItem> items;
  List<DriveItem> incrementalItems = const [];
  int probeCalls = 0;
  int pageCalls = 0;
  int _activeCalls = 0;
  int maxActiveCalls = 0;
  bool failNextPage = false;
  Completer<void>? pageGate;
  final List<(int, int)> ranges = [];

  @override
  Future<ResultWrapper<DriveChangeProbe>> fetchChangeProbe() async {
    probeCalls++;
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
  }) async {
    if (offset > 0) return const Success<List<DriveItem>>([]);
    return Success(incrementalItems.take(limit).toList());
  }

  @override
  Future<ResultWrapper<List<DriveItemTombstone>>>
      fetchDeletedDriveItemsIncremental({
    int limit = DriveRepository.drivePageSize,
    int offset = 0,
  }) async =>
          const Success<List<DriveItemTombstone>>([]);
}

DriveItem _item(
  int id,
  String type,
  DateTime createdAt, {
  int isFavorite = 0,
}) {
  return DriveItem(
    id: id,
    type: type,
    content: 'uploads/$id/original.bin',
    createdAt: createdAt.toIso8601String(),
    updatedAt: _checkpoint,
    isFavorite: isFavorite,
  );
}

List<DriveItem> _fixture({int count = 100}) {
  final base = DateTime(2026, 3, 15, 23);
  const types = ['image', 'video', 'audio', 'file'];

  return [
    for (var index = 0; index < count; index++)
      _item(
        index + 1,
        types[index % types.length],
        base.subtract(Duration(hours: index * 8)),
        isFavorite: index % 5 == 0 ? 1 : 0,
      ),
  ];
}

List<DriveItem> _sparseLikesFixture() {
  final base = DateTime(2026, 3, 15, 23);
  const likedIndices = {0, 1, 2, 3, 4, 5, 30, 60, 89};

  return [
    for (var index = 0; index < 90; index++)
      _item(
        index + 1,
        'image',
        base.subtract(Duration(hours: index * 8)),
        isFavorite: likedIndices.contains(index) ? 1 : 0,
      ),
  ];
}

List<DriveItem> _singleDayFixture({int count = 90}) {
  final base = DateTime(2026, 3, 15, 23);
  return [
    for (var index = 0; index < count; index++)
      _item(
        index + 1,
        'image',
        base.subtract(Duration(minutes: index)),
      ),
  ];
}

List<DriveItem> _likedOnPageThreeFixture() {
  final base = DateTime(2026, 3, 15, 23);
  const likedIndices = {84, 85, 86, 87, 88, 89};

  return [
    for (var index = 0; index < 90; index++)
      _item(
        index + 1,
        'image',
        base.subtract(Duration(minutes: index)),
        isFavorite: likedIndices.contains(index) ? 1 : 0,
      ),
  ];
}

List<DriveItem> _daySpacedFixture({int count = 60}) {
  final base = DateTime(2026, 3, 15, 23);
  return [
    for (var index = 0; index < count; index++)
      _item(
        index + 1,
        'image',
        base.subtract(Duration(days: index)),
      ),
  ];
}

List<DriveItem> _typedPageFixture() {
  final base = DateTime(2026, 3, 15, 23);
  const types = ['image', 'video', 'audio'];
  return [
    for (var index = 0; index < 90; index++)
      _item(
        index + 1,
        types[index ~/ 30],
        base.subtract(Duration(hours: index * 8)),
      ),
  ];
}

Future<({DriveState state, _PagedFakeDriveRepository repository})> _pumpDrive(
  WidgetTester tester,
  List<DriveItem> items, {
  int cachedCount = DriveRepository.drivePageSize,
  Size viewport = _viewport,
  bool loadBeforePump = true,
  bool saveCache = true,
  bool settle = true,
}) async {
  final repository = _PagedFakeDriveRepository(items);
  final state = DriveState(repository: repository);

  tester.view.physicalSize = viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.runAsync(() async {
    if (saveCache) {
      await StorageService.saveDriveItems(items.take(cachedCount).toList());
      await CacheService.saveCheckpoint(CacheService.kDriveItems, _checkpoint);
      await CacheService.saveCheckpoint(
        CacheService.kDriveLastSuccessfulSync,
        DateTime.now().toUtc().toIso8601String(),
      );
    }
    if (loadBeforePump) {
      await state.initialLoad();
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
        home: DriveScreen(tabIndex: 4, tabNotifier: TabIndexNotifier()),
      ),
    ),
  );
  if (settle) await tester.pumpAndSettle();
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

/// Pumps through a progressive page load that started outside `runAsync`.
///
/// The loading indicator animates while `isLoadingMore` is true, so
/// `pumpAndSettle` cannot settle until the real storage work behind the page has
/// completed.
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

bool _matchesFilter(String label, DriveItem item) {
  final type = item.type.toLowerCase();
  return switch (label) {
    'TUTTI' => true,
    'FOTO' => type == 'image',
    'VIDEO' => type == 'video',
    'AUDIO' => type == 'audio',
    'PDF' => type == 'file',
    'LIKE' => item.isFavorite == 1,
    _ => false,
  };
}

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

  testWidgets('the first additional page loads automatically near the bottom',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture());

    expect(app.state.driveItems, hasLength(DriveRepository.drivePageSize));
    expect(app.state.hasMore, isTrue);
    expect(app.repository.pageCalls, 0);
    expect(find.text('Mostra altri'), findsNothing);
    expect(find.byIcon(Icons.expand_more), findsNothing);

    await _scrollToBottom(tester);
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 1 &&
          !app.state.isLoadingMore &&
          app.state.driveItems.length == 60,
    );
    await tester.pumpAndSettle();

    expect(app.repository.ranges, [(30, 30)]);
    expect(app.state.driveItems, hasLength(60));
    expect(app.state.hasMore, isTrue);
    expect(find.text('Mostra altri'), findsNothing);
  });

  testWidgets('initially underfilled Timeline loads pages without user scroll',
      (tester) async {
    final app = await _pumpDrive(
      tester,
      _singleDayFixture(count: 60),
      viewport: const Size(800, 3000),
      settle: false,
    );
    expect(app.repository.pageCalls, 0);

    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 1 &&
          app.state.driveItems.length == 60 &&
          !app.state.isLoadingMore,
    );
    await tester.pumpAndSettle();

    expect(app.repository.ranges, [(30, 30)]);
    expect(app.repository.maxActiveCalls, 1);
    expect(app.state.hasMore, isFalse);
    expect(_scroll(tester).offset, 0);
  });

  testWidgets('cache hydration after mount reevaluates pagination',
      (tester) async {
    final app = await _pumpDrive(
      tester,
      _singleDayFixture(count: 60),
      viewport: const Size(800, 3000),
      loadBeforePump: false,
      settle: false,
    );
    expect(app.state.driveItems, isEmpty);
    expect(app.repository.pageCalls, 0);

    await tester.runAsync(() async {
      await app.state.initialLoad();
    });
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 1 &&
          app.state.driveItems.length == 60 &&
          !app.state.isLoadingMore,
    );
    await tester.pumpAndSettle();

    expect(app.repository.ranges, [(30, 30)]);
    expect(app.state.hasMore, isFalse);
  });

  testWidgets(
      'initial network collection populated after mount reevaluates pagination',
      (tester) async {
    final app = await _pumpDrive(
      tester,
      _singleDayFixture(count: 60),
      viewport: const Size(800, 3000),
      loadBeforePump: false,
      saveCache: false,
      settle: false,
    );
    expect(app.state.driveItems, isEmpty);

    await tester.runAsync(() async {
      await app.state.initialLoad();
    });
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 2 &&
          app.state.driveItems.length == 60 &&
          !app.state.isLoadingMore,
    );
    await tester.pumpAndSettle();

    expect(app.repository.ranges, [(0, 30), (30, 30)]);
    expect(app.state.hasMore, isFalse);
  });

  testWidgets(
      'replaced collection after realtime refresh reevaluates pagination',
      (tester) async {
    final app = await _pumpDrive(
      tester,
      _daySpacedFixture(),
      viewport: const Size(800, 3000),
    );
    expect(app.repository.pageCalls, 0);
    expect(app.state.driveItems, hasLength(30));
    expect(app.state.hasMore, isTrue);

    app.repository.items
      ..clear()
      ..addAll(_singleDayFixture(count: 60));
    await tester.runAsync(() async {
      await CacheService.saveCheckpoint(
        CacheService.kDriveItems,
        CacheService.kCheckpointEmpty,
      );
    });
    var refreshDone = false;
    unawaited(
      app.state.refreshFromRealtime().whenComplete(() => refreshDone = true),
    );
    await _pumpUntil(tester, () => refreshDone);
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 2 &&
          app.state.driveItems.length == 60 &&
          !app.state.isLoadingMore,
    );
    await tester.pumpAndSettle();

    expect(app.repository.ranges, [(0, 30), (30, 30)]);
    expect(app.state.hasMore, isFalse);
  });

  testWidgets('subsequent pages load in new cycles and stop at the final page',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture(count: 75));

    await _scrollToBottom(tester);
    await _pumpUntil(
      tester,
      () => app.state.driveItems.length == 60 && !app.state.isLoadingMore,
    );

    await _scrollToBottom(tester);
    await _pumpUntil(
      tester,
      () => app.state.driveItems.length == 75 && !app.state.isLoadingMore,
    );
    await tester.pumpAndSettle();

    expect(app.state.hasMore, isFalse);
    expect(app.repository.ranges, [(30, 30), (60, 30)]);

    final callsAtEnd = app.repository.pageCalls;
    await _scrollToBottom(tester);
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();

    expect(app.repository.pageCalls, callsAtEnd);
  });

  testWidgets('filter change automatically loads until the threshold is met',
      (tester) async {
    final app = await _pumpDrive(tester, _sparseLikesFixture());

    await tester.tap(find.text('LIKE'));
    await tester.pump();
    expect(_chipActive(tester, 'LIKE'), isTrue);
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 2 &&
          !app.state.isLoadingMore &&
          app.state.driveItems.length == 90,
    );
    await tester.pumpAndSettle();

    expect(app.state.hasMore, isFalse);
    expect(app.repository.ranges, [(30, 30), (60, 30)]);
    expect(app.repository.maxActiveCalls, 1);
  });

  testWidgets('each filter change reevaluates and loads matching later pages',
      (tester) async {
    final app = await _pumpDrive(tester, _typedPageFixture());
    expect(app.state.driveItems, hasLength(30));
    expect(app.repository.pageCalls, 0);

    await tester.tap(find.text('VIDEO'));
    await tester.pump();
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 1 &&
          !app.state.isLoadingMore &&
          app.state.driveItems.length == 60,
    );
    await _settleProgressiveLoad(tester, app.state);
    await tester.pump();
    expect(app.state.hasMore, isTrue);
    expect(app.repository.ranges, [(30, 30)]);

    await tester.tap(find.text('AUDIO'));
    await tester.pump();
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 2 &&
          !app.state.isLoadingMore &&
          app.state.driveItems.length == 90,
    );
    await tester.pumpAndSettle();

    expect(app.state.hasMore, isFalse);
    expect(app.repository.ranges, [(30, 30), (60, 30)]);
  });

  testWidgets(
      'pages without filter matches load until a matching page arrives',
      (tester) async {
    final app = await _pumpDrive(tester, _likedOnPageThreeFixture());
    expect(app.state.driveItems, hasLength(30));
    expect(app.repository.pageCalls, 0);

    await tester.tap(find.text('LIKE'));
    await tester.pump();
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 2 &&
          app.state.driveItems.length == 90 &&
          !app.state.isLoadingMore,
    );
    await tester.pumpAndSettle();

    expect(app.state.hasMore, isFalse);
    expect(app.repository.ranges, [(30, 30), (60, 30)]);
    expect(app.repository.maxActiveCalls, 1);
    expect(find.text('Nessun elemento corrisponde a questo filtro'), findsNothing);

    await _scrollToBottom(tester);
    await tester.pumpAndSettle();
    final visible = _visibleCellIds(tester);
    expect(visible, isNotEmpty);
    expect(visible.every((id) => id >= 85 && id <= 90), isTrue);
  });

  testWidgets('empty filter result appears only after all pages are exhausted',
      (tester) async {
    final app = await _pumpDrive(tester, _singleDayFixture());
    final gate = Completer<void>();
    app.repository.pageGate = gate;

    await tester.tap(find.text('LIKE'));
    await tester.pump();
    await _pumpUntil(
      tester,
      () => app.repository.pageCalls == 1 && app.state.isLoadingMore,
    );
    await tester.pump();
    expect(
      find.text('Nessun elemento corrisponde a questo filtro'),
      findsNothing,
    );

    gate.complete();
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 2 &&
          app.state.driveItems.length == 90 &&
          !app.state.isLoadingMore,
    );
    await tester.pumpAndSettle();

    expect(app.state.hasMore, isFalse);
    expect(app.repository.ranges, [(30, 30), (60, 30)]);
    expect(app.repository.maxActiveCalls, 1);
    expect(
      find.text('Nessun elemento corrisponde a questo filtro'),
      findsOneWidget,
    );
  });

  testWidgets(
      'filter-triggered failure stops continuation and explicit retry resumes',
      (tester) async {
    final app = await _pumpDrive(tester, _likedOnPageThreeFixture());
    app.repository.failNextPage = true;

    await tester.tap(find.text('LIKE'));
    await tester.pump();
    await _pumpUntil(
      tester,
      () => app.repository.pageCalls == 1 && !app.state.isLoadingMore,
    );
    await tester.pump();
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();

    expect(app.repository.pageCalls, 1);
    expect(app.repository.maxActiveCalls, 1);
    expect(app.state.driveItems, hasLength(30));
    expect(app.state.hasMore, isTrue);
    expect(find.byKey(_paginationRetryKey), findsOneWidget);
    expect(
      find.text('Nessun elemento corrisponde a questo filtro'),
      findsNothing,
    );

    await tester.ensureVisible(find.byKey(_paginationRetryKey));
    await tester.pump();
    await tester.tap(find.byKey(_paginationRetryKey));
    await tester.pump();
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls == 3 &&
          app.state.driveItems.length == 90 &&
          !app.state.isLoadingMore,
    );
    await tester.pumpAndSettle();

    expect(app.repository.ranges, [(30, 30), (30, 30), (60, 30)]);
    expect(app.repository.maxActiveCalls, 1);
    expect(app.state.hasMore, isFalse);
    expect(find.byKey(_paginationRetryKey), findsNothing);
    expect(
      find.text('Nessun elemento corrisponde a questo filtro'),
      findsNothing,
    );
    await _scrollToBottom(tester);
    await tester.pumpAndSettle();
    expect(
      find.byKey(DriveTimelineContextManager.cellKeyFor(90)),
      findsOneWidget,
    );
  });

  testWidgets('a disposed screen stops automatic pagination continuation',
      (tester) async {
    final app = await _pumpDrive(tester, _likedOnPageThreeFixture());
    final gate = Completer<void>();
    app.repository.pageGate = gate;

    await tester.tap(find.text('LIKE'));
    await tester.pump();
    await _pumpUntil(
      tester,
      () => app.repository.pageCalls == 1 && app.state.isLoadingMore,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    gate.complete();
    await _pumpUntil(
      tester,
      () => app.state.driveItems.length == 60 && !app.state.isLoadingMore,
    );
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();

    expect(app.repository.pageCalls, 1);
    expect(app.state.hasMore, isTrue);
  });

  testWidgets('shows a non-interactive bottom indicator while loading',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture());
    final gate = Completer<void>();
    app.repository.pageGate = gate;

    await _scrollToBottom(tester);
    await _pumpUntil(
      tester,
      () => app.repository.pageCalls == 1 && app.state.isLoadingMore,
    );
    await tester.pump();

    final indicator = find.byKey(_paginationIndicatorKey);
    expect(indicator, findsOneWidget);
    expect(
      find.descendant(of: indicator, matching: find.byType(InkWell)),
      findsNothing,
    );
    expect(
      find.descendant(of: indicator, matching: find.byType(GestureDetector)),
      findsNothing,
    );
    expect(find.byType(Scrollable), findsOneWidget);
    expect(find.byType(CustomScrollView), findsOneWidget);

    gate.complete();
    await _pumpUntil(
      tester,
      () => !app.state.isLoadingMore && app.state.driveItems.length == 60,
    );
    await tester.pumpAndSettle();

    expect(find.byKey(_paginationIndicatorKey), findsNothing);
  });

  testWidgets('preserves the temporal anchor and viewport during pagination',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture());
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
      () => !app.state.isLoadingMore && app.state.driveItems.length == 60,
    );
    await tester.pump();

    final leadingAfter = _leadingCell(tester);
    expect(controller.offset, closeTo(offsetBefore, 0.5));
    expect(leadingAfter.id, leadingBefore.id);
    expect(leadingAfter.top, closeTo(leadingBefore.top, 0.5));
  });

  testWidgets('newly loaded items appear in the correct temporal groups',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture(count: 60));

    await _scrollToBottom(tester);
    await _pumpUntil(
      tester,
      () => app.state.driveItems.length == 60 && !app.state.isLoadingMore,
    );
    await tester.pumpAndSettle();
    expect(app.state.hasMore, isFalse);

    final projection = DriveTimelineProjection.fromItems(app.state.driveItems);
    final newestLoadedDay = projection.dailyGroups.last.key;

    await _scrollToBottom(tester);
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('item-$newestLoadedDay-60')),
      findsOneWidget,
    );
    expect(
      find.byKey(DriveTimelineContextManager.cellKeyFor(60)),
      findsOneWidget,
    );

    _scroll(tester).jumpTo(0);
    await tester.pumpAndSettle();
    _controller(tester).zoomOut();
    await tester.pumpAndSettle();
    expect(find.byType(DriveTimelineMonthsView), findsOneWidget);

    await _scrollToBottom(tester);
    await tester.pumpAndSettle();
    final oldestMonth = projection.monthlyGroups.last.key;
    expect(
      find.byKey(ValueKey('item-$oldestMonth-60')),
      findsOneWidget,
    );
  });

  for (final level in DriveTimelineLevel.values) {
    testWidgets('pagination works in the ${level.name} level', (tester) async {
      final app = await _pumpDrive(tester, _fixture(count: 60));

      if (level == DriveTimelineLevel.months) {
        _controller(tester).zoomOut();
      } else if (level == DriveTimelineLevel.photos) {
        _controller(tester).zoomIn();
      }
      await _settleProgressiveLoad(tester, app.state);
      await tester.pumpAndSettle();
      expect(_controller(tester).level, level);

      await _scrollToBottom(tester);
      await _pumpUntil(
        tester,
        () => app.state.driveItems.length == 60 && !app.state.isLoadingMore,
      );
      await tester.pumpAndSettle();

      expect(app.repository.ranges, [(30, 30)]);
      expect(app.state.hasMore, isFalse);
    });
  }

  for (final label in const [
    'TUTTI',
    'FOTO',
    'VIDEO',
    'AUDIO',
    'PDF',
    'LIKE'
  ]) {
    testWidgets('pagination works with the $label filter', (tester) async {
      final items = _fixture(count: 60);
      final byId = {for (final item in items) item.id: item};
      final expected = items.lastWhere((item) => _matchesFilter(label, item));
      expect(expected.id, greaterThan(DriveRepository.drivePageSize));

      final app = await _pumpDrive(tester, items);

      if (label != 'TUTTI') {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      expect(_chipActive(tester, label), isTrue);
      expect(app.state.driveItems, hasLength(30));

      await _scrollToBottom(tester);
      await _pumpUntil(
        tester,
        () => app.state.driveItems.length == 60 && !app.state.isLoadingMore,
      );
      await tester.pumpAndSettle();

      expect(app.repository.ranges, [(30, 30)]);
      expect(app.state.hasMore, isFalse);

      await _scrollToBottom(tester);
      await tester.pumpAndSettle();

      expect(
        find.byKey(DriveTimelineContextManager.cellKeyFor(expected.id)),
        findsOneWidget,
      );
      final visible = _visibleCellIds(tester);
      expect(visible, isNotEmpty);
      expect(
        visible.every((id) => _matchesFilter(label, byId[id]!)),
        isTrue,
      );
    });
  }

  testWidgets('pull-to-refresh and incremental sync remain functional',
      (tester) async {
    final items = _fixture(count: 60);
    final app = await _pumpDrive(tester, items);

    await _scrollToBottom(tester);
    await _pumpUntil(
      tester,
      () => app.state.driveItems.length == 60 && !app.state.isLoadingMore,
    );
    await tester.pumpAndSettle();
    expect(app.state.hasMore, isFalse);

    app.repository.incrementalItems = [
      _item(1, 'image', DateTime(2026, 3, 15, 23), isFavorite: 1),
    ];
    var syncDone = false;
    unawaited(
      app.state.syncDriveItems().whenComplete(() => syncDone = true),
    );
    await _pumpUntil(tester, () => syncDone);
    await tester.pumpAndSettle();
    expect(
      app.state.driveItems.firstWhere((item) => item.id == 1).isFavorite,
      1,
    );

    final pagesBefore = app.repository.pageCalls;
    final refresh = tester.widget<RefreshIndicator>(
      find.byType(RefreshIndicator),
    );
    var refreshDone = false;
    unawaited(refresh.onRefresh().whenComplete(() => refreshDone = true));
    await _pumpUntil(tester, () => refreshDone);
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () =>
          app.repository.pageCalls > pagesBefore &&
          app.state.driveItems.length == DriveRepository.drivePageSize &&
          app.state.hasMore,
    );
    await tester.pumpAndSettle();

    expect(app.state.driveItems, hasLength(DriveRepository.drivePageSize));
    expect(app.state.hasMore, isTrue);
  });

  testWidgets('a failed page does not create an automatic retry loop',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture(count: 90));
    app.repository.failNextPage = true;

    await _scrollToBottom(tester);
    await _pumpUntil(
      tester,
      () => app.repository.pageCalls == 1 && !app.state.isLoadingMore,
    );
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();

    expect(app.repository.pageCalls, 1);
    expect(app.state.driveItems, hasLength(30));
    expect(app.state.hasMore, isTrue);
  });
}
