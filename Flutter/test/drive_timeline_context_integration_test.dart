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

  List<DriveItem> items;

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

const String _checkpoint = '2026-01-31T00:00:00.000Z';

DriveItem _item(int id, String type, DateTime createdAt, {int isFavorite = 0}) {
  return DriveItem(
    id: id,
    type: type,
    content: 'uploads/$id/original.bin',
    createdAt: createdAt.toIso8601String(),
    updatedAt: createdAt.toIso8601String(),
    isFavorite: isFavorite,
  );
}

/// Four local days with twelve cells each, so the second day is tall enough
/// for the Photos level to scroll the reference item back into place.
List<DriveItem> _fixture() {
  final items = <DriveItem>[];
  var id = 1;

  for (var day = 10; day >= 7; day--) {
    final createdAt = DateTime(2026, 2, day, 12);
    for (var slot = 0; slot < 12; slot++) {
      items.add(_item(
        id++,
        slot == 11 ? 'audio' : 'image',
        createdAt,
        isFavorite: slot == 10 ? 1 : 0,
      ));
    }
  }

  return items;
}

const Size _viewport = Size(800, 1200);

Future<({DriveState state, _FakeDriveRepository repository})> _pumpDrive(
  WidgetTester tester,
  List<DriveItem> items,
) async {
  final repository = _FakeDriveRepository(items);
  final state = DriveState(repository: repository);

  tester.view.physicalSize = _viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.runAsync(() async {
    await StorageService.saveDriveItems(items);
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

DriveScreenState _screen(WidgetTester tester) =>
    tester.state<DriveScreenState>(find.byType(DriveScreen));

ScrollController _scroll(WidgetTester tester) =>
    _screen(tester).timelineScrollController;

DriveTimelineController _controller(WidgetTester tester) =>
    _screen(tester).timelineController;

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

double _viewportTop(WidgetTester tester) =>
    tester.getTopLeft(find.byType(CustomScrollView)).dy;

double _cellTop(WidgetTester tester, int itemId) =>
    tester
        .getTopLeft(find.byKey(DriveTimelineContextManager.cellKeyFor(itemId)))
        .dy -
    _viewportTop(tester);

/// The media cell at the leading edge of the visible viewport. Ties inside one
/// grid row go to the first cell in sliver order, matching the manager.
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

/// Scrolls until [itemId] is at the leading edge of the viewport.
Future<void> _alignCellToTop(WidgetTester tester, int itemId) async {
  final controller = _scroll(tester);
  final finder = find.byKey(DriveTimelineContextManager.cellKeyFor(itemId));

  for (var attempt = 0; attempt < 20 && finder.evaluate().isEmpty; attempt++) {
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

/// Anchors the second day of the fixture on its second grid row: the reference
/// item is never the first item of its daily group.
Future<({int id, double top})> _anchorOnSecondDay(
  WidgetTester tester,
  DriveState state, {
  bool imagesOnly = false,
}) async {
  final visible = imagesOnly
      ? state.driveItems.where((item) => item.type == 'image').toList()
      : state.driveItems;
  final group = DriveTimelineProjection.fromItems(visible).dailyGroups[1];

  await _alignCellToTop(tester, group.items[3].id);

  final leading = _leadingCell(tester);
  expect(leading.top, closeTo(0, 0.5));
  expect(group.items.any((item) => item.id == leading.id), isTrue);
  expect(group.items.first.id, isNot(leading.id));
  return leading;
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

  testWidgets('months and days keep the same visible item', (tester) async {
    final app = await _pumpDrive(tester, _fixture());
    final anchor = await _anchorOnSecondDay(tester, app.state);
    final controller = _controller(tester);
    final position = _scroll(tester).position;

    expect(controller.level, DriveTimelineLevel.days);
    expect(find.byType(DriveTimelineDaysView), findsOneWidget);

    controller.zoomOut();
    await tester.pumpAndSettle();

    expect(controller.level, DriveTimelineLevel.months);
    expect(find.byType(DriveTimelineMonthsView), findsOneWidget);
    expect(find.byType(DriveTimelineDaysView), findsNothing);
    expect(_leadingCell(tester).id, anchor.id);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));

    controller.zoomIn();
    await tester.pumpAndSettle();

    expect(controller.level, DriveTimelineLevel.days);
    expect(find.byType(DriveTimelineDaysView), findsOneWidget);
    expect(_leadingCell(tester).id, anchor.id);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));

    // One continuous Timeline scrollable drives every level.
    expect(find.byType(CustomScrollView), findsOneWidget);
    expect(identical(_scroll(tester).position, position), isTrue);
  });

  testWidgets('photos shows the reference day and days comes back to it',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture());
    final anchor = await _anchorOnSecondDay(tester, app.state);
    final controller = _controller(tester);
    final projection = DriveTimelineProjection.fromItems(app.state.driveItems);
    final referenceDay = projection.dailyGroups[1];
    final newestDay = projection.dailyGroups.first;

    expect(referenceDay.items.any((item) => item.id == anchor.id), isTrue);
    expect(newestDay.key, isNot(referenceDay.key));

    controller.zoomIn();
    await tester.pumpAndSettle();

    expect(controller.level, DriveTimelineLevel.photos);
    expect(find.byType(DriveTimelinePhotosView), findsOneWidget);
    expect(find.byKey(ValueKey('day-${referenceDay.key}')), findsOneWidget);
    expect(find.byKey(ValueKey('day-${newestDay.key}')), findsNothing);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));
    expect(
      find.byKey(DriveTimelineContextManager.cellKeyFor(anchor.id)),
      findsOneWidget,
    );

    // The photo grid has two columns, so the reference cell shares its leading
    // row with another cell of the same day; whichever cell leads is preserved.
    final photoAnchor = _leadingCell(tester);
    expect(photoAnchor.top, closeTo(anchor.top, 1));
    expect(referenceDay.items.any((item) => item.id == photoAnchor.id), isTrue);

    controller.zoomOut();
    await tester.pumpAndSettle();

    expect(controller.level, DriveTimelineLevel.days);
    expect(find.byType(DriveTimelineDaysView), findsOneWidget);
    expect(find.byKey(ValueKey('day-${referenceDay.key}')), findsOneWidget);
    expect(_cellTop(tester, photoAnchor.id), closeTo(photoAnchor.top, 1));
    expect(find.byType(CustomScrollView), findsOneWidget);
  });

  testWidgets('keeps the active filter across level transitions',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture());

    await tester.tap(find.text('FOTO'));
    await tester.pumpAndSettle();
    expect(_chipActive(tester, 'FOTO'), isTrue);

    final anchor =
        await _anchorOnSecondDay(tester, app.state, imagesOnly: true);
    expect(find.byIcon(Icons.audiotrack), findsNothing);

    final controller = _controller(tester);

    controller.zoomOut();
    await tester.pumpAndSettle();
    expect(controller.level, DriveTimelineLevel.months);
    expect(find.byIcon(Icons.audiotrack), findsNothing);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));

    final monthAnchor = _leadingCell(tester);
    controller.zoomIn();
    await tester.pumpAndSettle();
    expect(controller.level, DriveTimelineLevel.days);
    expect(find.byIcon(Icons.audiotrack), findsNothing);
    expect(_cellTop(tester, monthAnchor.id), closeTo(monthAnchor.top, 1));

    // The filter controls live at the top of the Timeline: scroll back to
    // confirm the selected chip is still active.
    _scroll(tester).jumpTo(0);
    await tester.pumpAndSettle();
    expect(_chipActive(tester, 'FOTO'), isTrue);
  });

  testWidgets('rapid consecutive transitions apply only the latest restoration',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture());
    final anchor = await _anchorOnSecondDay(tester, app.state);
    final controller = _controller(tester);

    controller.zoomOut();
    controller.zoomIn();
    controller.zoomOut();

    await tester.pumpAndSettle();

    expect(controller.level, DriveTimelineLevel.months);
    expect(find.byType(DriveTimelineMonthsView), findsOneWidget);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));
  });

  testWidgets('a reference item removed during sync does not break the switch',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture());
    final anchor = await _anchorOnSecondDay(tester, app.state);
    final controller = _controller(tester);
    final state = app.state;
    final remaining = [
      for (final item in state.driveItems)
        if (item.id != anchor.id) item,
    ];

    controller.zoomOut();
    // Synchronization removes the reference before the new level lays out.
    app.repository.items = remaining;
    await tester.runAsync(() async {
      await StorageService.saveDriveItems(remaining);
      await CacheService.saveCheckpoint(CacheService.kDriveItems, _checkpoint);
      await state.initialLoad();
      await settleMicrotasks();
    });
    await _settleProgressiveLoad(tester, state);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(controller.level, DriveTimelineLevel.months);
    expect(find.byType(DriveTimelineMonthsView), findsOneWidget);
    expect(
      find.byKey(DriveTimelineContextManager.cellKeyFor(anchor.id)),
      findsNothing,
    );
    final leading = _leadingCell(tester);
    expect(remaining.any((item) => item.id == leading.id), isTrue);
    expect(leading.id, isNot(anchor.id));
    expect(find.byType(CustomScrollView), findsOneWidget);
  });
}
