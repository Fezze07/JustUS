import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';
import 'test_helpers/settle_helpers.dart';

class _FakeDriveRepository extends DriveRepository {
  _FakeDriveRepository(this.items);

  final List<DriveItem> items;
  int probeCalls = 0;
  int pageCalls = 0;

  @override
  Future<ResultWrapper<DriveChangeProbe>> fetchChangeProbe() async {
    probeCalls++;
    return Success(DriveChangeProbe(
      maxUpdatedAt: '2026-01-31T00:00:00.000Z',
      itemCount: items.length,
    ));
  }

  @override
  Future<ResultWrapper<List<DriveItem>>> fetchDriveItems({
    int limit = DriveRepository.drivePageSize,
    int offset = 0,
  }) async {
    pageCalls++;
    return Success(items.skip(offset).take(limit).toList());
  }

  @override
  Future<ResultWrapper<List<DriveItem>>> fetchDriveItemsIncremental({
    int limit = DriveRepository.drivePageSize,
    int offset = 0,
  }) async {
    return const Success([]);
  }
}

class _RecordingDriveState extends DriveState {
  _RecordingDriveState({required this.fakeRepo}) : super(repository: fakeRepo);

  final _FakeDriveRepository fakeRepo;
  final List<int> openedItems = [];
  int loadMoreCalls = 0;

  @override
  void loadSingleItem(int itemId) => openedItems.add(itemId);

  @override
  Future<DrivePaginationOutcome> loadMore() async {
    loadMoreCalls++;
    return DrivePaginationOutcome.loaded;
  }
}

DriveItem _item(int id, String type, String createdAt, {int isFavorite = 0}) {
  return DriveItem(
    id: id,
    type: type,
    content: 'uploads/$id/original.bin',
    createdAt: createdAt,
    updatedAt: createdAt,
    isFavorite: isFavorite,
  );
}

String _utc(int year, int month, int day) =>
    DateTime.utc(year, month, day, 12).toIso8601String();

List<DriveItem> _fixture() => [
      _item(1, 'image', _utc(2026, 2, 10)),
      _item(2, 'video', _utc(2026, 2, 10)),
      _item(3, 'image', _utc(2026, 1, 20), isFavorite: 1),
      _item(4, 'audio', _utc(2026, 1, 20)),
      _item(5, 'file', _utc(2025, 12, 1)),
      _item(6, 'image', _utc(2025, 12, 1)),
    ];

Future<_RecordingDriveState> _pumpDrive(
  WidgetTester tester,
  List<DriveItem> items, {
  List<DriveItem>? cachedItems,
  Size size = const Size(800, 2400),
}) async {
  final repository = _FakeDriveRepository(items);
  final state = _RecordingDriveState(fakeRepo: repository);

  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.runAsync(() async {
    await StorageService.saveDriveItems(cachedItems ?? items);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');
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
        onGenerateRoute: (settings) {
          return MaterialPageRoute<void>(
            settings: settings,
            builder: (_) => const Scaffold(body: Text('detail stub')),
          );
        },
        home: DriveScreen(tabIndex: 4, tabNotifier: TabIndexNotifier()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return state;
}

DriveTimelineController _controller(WidgetTester tester) =>
    tester.state<DriveScreenState>(find.byType(DriveScreen)).timelineController;

int _cells(WidgetTester tester) =>
    tester.widgetList(find.byType(DriveTimelineThumbnail)).length;

/// Yields to the real event loop until [done] holds or the budget is spent.
Future<void> _pumpUntil(WidgetTester tester, bool Function() done) async {
  final stopwatch = Stopwatch()..start();
  while (!done() && stopwatch.elapsed < const Duration(seconds: 10)) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
    await tester.pump();
  }
  expect(done(), isTrue, reason: 'Condition not met');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    installMockPathProvider();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
  });

  testWidgets('starts on the day timeline and follows controller levels',
      (tester) async {
    await _pumpDrive(tester, _fixture());

    final controller = _controller(tester);
    expect(controller.level, DriveTimelineLevel.days);
    expect(find.byType(DriveTimelineDaysView), findsOneWidget);
    expect(find.byType(DriveTimelineMonthsView), findsNothing);
    expect(find.byKey(const ValueKey('day-2026-02-10')), findsOneWidget);
    expect(find.byKey(const ValueKey('day-2026-01-20')), findsOneWidget);
    expect(find.byKey(const ValueKey('day-2025-12-01')), findsOneWidget);

    controller.zoomOut();
    await tester.pumpAndSettle();
    expect(controller.level, DriveTimelineLevel.months);
    expect(find.byType(DriveTimelineMonthsView), findsOneWidget);
    expect(find.byType(DriveTimelineDaysView), findsNothing);
    expect(find.text('febbraio 2026'), findsOneWidget);
    expect(find.text('gennaio 2026'), findsOneWidget);
    expect(find.text('dicembre 2025'), findsOneWidget);

    controller.zoomIn();
    await tester.pumpAndSettle();
    expect(find.byType(DriveTimelineDaysView), findsOneWidget);

    controller.zoomIn();
    await tester.pumpAndSettle();
    expect(controller.level, DriveTimelineLevel.photos);
    expect(find.byType(DriveTimelinePhotosView), findsOneWidget);
    // Photos resolves the day of the captured visible item (newest day here).
    expect(find.byKey(const ValueKey('day-2026-02-10')), findsOneWidget);
    expect(find.byKey(const ValueKey('day-2026-01-20')), findsNothing);
    expect(find.byType(SliverGrid), findsOneWidget);

    controller.zoomOut();
    await tester.pumpAndSettle();
    expect(find.byType(DriveTimelineDaysView), findsOneWidget);
  });

  testWidgets('all six filters keep their semantics before grouping',
      (tester) async {
    await _pumpDrive(tester, _fixture());

    expect(_cells(tester), 6);
    expect(find.byType(SliverGrid), findsNWidgets(3));

    await tester.tap(find.text('FOTO'));
    await tester.pumpAndSettle();
    expect(_cells(tester), 3);
    expect(find.byKey(const ValueKey('day-2026-02-10')), findsOneWidget);
    expect(find.byKey(const ValueKey('day-2026-01-20')), findsOneWidget);
    expect(find.byKey(const ValueKey('day-2025-12-01')), findsOneWidget);
    expect(find.byIcon(Icons.audiotrack), findsNothing);
    expect(find.byIcon(Icons.picture_as_pdf), findsNothing);

    await tester.tap(find.text('VIDEO'));
    await tester.pumpAndSettle();
    expect(_cells(tester), 1);
    expect(find.byIcon(Icons.play_circle_outline), findsOneWidget);
    expect(find.byKey(const ValueKey('day-2026-01-20')), findsNothing);

    await tester.tap(find.text('AUDIO'));
    await tester.pumpAndSettle();
    expect(_cells(tester), 1);
    expect(find.byIcon(Icons.audiotrack), findsOneWidget);

    await tester.tap(find.text('PDF'));
    await tester.pumpAndSettle();
    expect(_cells(tester), 1);
    expect(find.byIcon(Icons.picture_as_pdf), findsOneWidget);

    await tester.tap(find.text('LIKE'));
    await tester.pumpAndSettle();
    expect(_cells(tester), 1);
    expect(find.byKey(const ValueKey('item-2026-01-20-3')), findsOneWidget);
    expect(find.byIcon(Icons.image_not_supported), findsOneWidget);

    await tester.tap(find.text('TUTTI'));
    await tester.pumpAndSettle();
    expect(_cells(tester), 6);
  });

  testWidgets('a filter change keeps the selected timeline level',
      (tester) async {
    await _pumpDrive(tester, _fixture());

    _controller(tester).zoomOut();
    await tester.pumpAndSettle();
    expect(find.byType(DriveTimelineMonthsView), findsOneWidget);

    await tester.tap(find.text('FOTO'));
    await tester.pumpAndSettle();

    expect(_controller(tester).level, DriveTimelineLevel.months);
    expect(find.byType(DriveTimelineMonthsView), findsOneWidget);
    expect(find.byType(DriveTimelineDaysView), findsNothing);
    expect(find.byKey(const ValueKey('item-2026-02-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('item-2025-12-6')), findsOneWidget);
    expect(find.byKey(const ValueKey('item-2026-01-4')), findsNothing);
  });

  testWidgets('shows the initial loading spinner and the empty drive copy',
      (tester) async {
    final state = await _pumpDrive(tester, const []);

    expect(find.text('Ancora nessun ricordo'), findsOneWidget);
    expect(find.byType(DriveTimelineDaysView), findsNothing);

    state.setLoading(true);
    await tester.pump();
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('shows the filtered empty copy when the filter matches nothing',
      (tester) async {
    await _pumpDrive(tester, [_item(1, 'image', _utc(2026, 2, 10))]);

    await tester.tap(find.text('AUDIO'));
    await tester.pumpAndSettle();

    expect(find.text('Nessun elemento corrisponde a questo filtro'),
        findsOneWidget);
    expect(find.byType(DriveTimelineDaysView), findsNothing);
  });

  testWidgets('a tapped media cell loads the item and opens the detail route',
      (tester) async {
    final state = await _pumpDrive(tester, _fixture());

    await tester.tap(find.byKey(const ValueKey('item-2026-02-10-1')));
    await tester.pumpAndSettle();

    expect(state.openedItems, [1]);
    expect(find.text('detail stub'), findsOneWidget);
  });

  testWidgets('pull to refresh runs a forced load', (tester) async {
    final state = await _pumpDrive(tester, _fixture());
    final pagesBefore = state.fakeRepo.pageCalls;
    final refresh = tester.widget<RefreshIndicator>(
      find.byType(RefreshIndicator),
    );

    await tester.runAsync(refresh.onRefresh);
    await tester.pumpAndSettle();
    await _pumpUntil(tester, () => state.fakeRepo.pageCalls > pagesBefore);

    expect(state.fakeRepo.pageCalls, greaterThan(pagesBefore));
  });

  testWidgets('keeps the upload FAB and the progress banner', (tester) async {
    await _pumpDrive(tester, _fixture());

    expect(find.byIcon(Icons.add_photo_alternate), findsOneWidget);
    expect(find.byType(DriveUploadProgressBanner), findsOneWidget);
  });

  testWidgets('automatic scroll pagination loads the next page near the end',
      (tester) async {
    final items = [
      for (var id = 1; id <= 31; id++) _item(id, 'image', _utc(2026, 2, 10)),
    ];
    final state = await _pumpDrive(
      tester,
      items,
      cachedItems: items.take(30).toList(),
      size: const Size(800, 1200),
    );

    expect(state.driveItems, hasLength(30));
    expect(find.text('Mostra altri'), findsNothing);
    expect(find.byIcon(Icons.expand_more), findsNothing);

    final scroll = tester
        .state<DriveScreenState>(find.byType(DriveScreen))
        .timelineScrollController;
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();

    expect(state.loadMoreCalls, 1);
  });

  testWidgets('disposes its timeline controller with the screen',
      (tester) async {
    await _pumpDrive(tester, _fixture());
    final controller = _controller(tester);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();

    expect(() => controller.zoomIn(), throwsFlutterError);
  });

  testWidgets('renders in one scrollable without extra data requests',
      (tester) async {
    final state = await _pumpDrive(tester, _fixture());
    final probesBefore = state.fakeRepo.probeCalls;
    final pagesBefore = state.fakeRepo.pageCalls;

    expect(find.byType(CustomScrollView), findsOneWidget);
    expect(find.byType(Scrollable), findsNWidgets(2));

    _controller(tester).zoomOut();
    await tester.pumpAndSettle();
    _controller(tester).zoomIn();
    await tester.pumpAndSettle();
    await tester.tap(find.text('FOTO'));
    await tester.pumpAndSettle();

    expect(find.byType(CustomScrollView), findsOneWidget);
    expect(find.byType(Scrollable), findsNWidgets(2));
    expect(state.fakeRepo.probeCalls, probesBefore);
    expect(state.fakeRepo.pageCalls, pagesBefore);
  });
}
