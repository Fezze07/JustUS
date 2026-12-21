import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';
import 'test_helpers/recording_realtime_sync_service.dart';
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
const Size _viewport = Size(800, 1200);

int _nextPointer = 1;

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

Future<({DriveState state, _FakeDriveRepository repository})> _pumpDrive(
  WidgetTester tester,
  List<DriveItem> items, {
  double bottomInset = 0,
}) async {
  final repository = _FakeDriveRepository(items);
  final state = DriveState(repository: repository);

  tester.view.physicalSize = _viewport;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = FakeViewPadding(bottom: bottomInset);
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

  final realtime = RecordingRealtimeSyncService();
  await tester.pumpWidget(
    Provider<RealtimeSyncService>.value(
      value: realtime,
      child: ChangeNotifierProvider<DriveState>.value(
        value: state,
        child: MaterialApp(
          theme: AppTheme.dark,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('it'),
          home: DriveScreen(tabIndex: 4, tabNotifier: TabIndexNotifier()),
        ),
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

DriveScreenState _screen(WidgetTester tester) =>
    tester.state<DriveScreenState>(find.byType(DriveScreen));

ScrollController _scroll(WidgetTester tester) =>
    _screen(tester).timelineScrollController;

DriveTimelineController _controller(WidgetTester tester) =>
    _screen(tester).timelineController;

DriveTimelineLevelSlider _slider(WidgetTester tester) =>
    tester.widget<DriveTimelineLevelSlider>(
      find.byType(DriveTimelineLevelSlider),
    );

Finder _sliderOption(DriveTimelineLevel level) =>
    find.byKey(DriveTimelineLevelSlider.optionKeyFor(level));

DriveTimelineLevel _sliderSelection(WidgetTester tester) {
  for (final level in DriveTimelineLevel.values) {
    final semantics = tester.widget<Semantics>(_sliderOption(level));
    if (semantics.properties.selected ?? false) return level;
  }
  fail('slider has no selected level');
}

String _dayKeyFor(DriveTimelineProjection projection, int itemId) {
  for (final group in projection.dailyGroups) {
    if (group.items.any((item) => item.id == itemId)) return group.key;
  }
  fail('item $itemId is not part of the timeline projection');
}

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

Future<({int id, double top})> _anchorOnSecondDay(
  WidgetTester tester,
  DriveState state, {
  bool imagesOnly = false,
}) async {
  final visible = imagesOnly
      ? state.driveItems.where((item) => item.type == 'image').toList()
      : state.driveItems;
  final group = DriveTimelineProjection.fromItems(visible).dailyGroups[1];

  await _alignCellToTop(tester, group.items[6].id);

  final leading = _leadingCell(tester);
  expect(leading.top, closeTo(0, 0.5));
  expect(group.items.any((item) => item.id == leading.id), isTrue);
  expect(group.items.first.id, isNot(leading.id));
  return leading;
}

Future<({TestGesture first, TestGesture second})> _downPinch(
  WidgetTester tester, {
  required double halfDistance,
}) async {
  final center = tester.getCenter(find.byType(CustomScrollView));
  final first = await tester.createGesture(pointer: _nextPointer++);
  final second = await tester.createGesture(pointer: _nextPointer++);
  await first.down(center - Offset(halfDistance, 0));
  await second.down(center + Offset(halfDistance, 0));
  return (first: first, second: second);
}

Future<void> _movePinch(
  WidgetTester tester,
  ({TestGesture first, TestGesture second}) pointers,
  double halfDistance,
) async {
  final center = tester.getCenter(find.byType(CustomScrollView));
  await pointers.first.moveTo(center - Offset(halfDistance, 0));
  await pointers.second.moveTo(center + Offset(halfDistance, 0));
}

Future<void> _pinch(WidgetTester tester, {required bool zoomIn}) async {
  final pointers = await _downPinch(
    tester,
    halfDistance: zoomIn ? 60 : 180,
  );
  await tester.pump();
  await _movePinch(tester, pointers, zoomIn ? 200 : 50);
  await tester.pump();
  await pointers.first.up();
  await pointers.second.up();
  await tester.pumpAndSettle();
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
    _nextPointer = 1;
  });

  testWidgets('slider selects adjacent levels preserving temporal context',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture());
    final anchor = await _anchorOnSecondDay(tester, app.state);
    final controller = _controller(tester);
    final projection = DriveTimelineProjection.fromItems(app.state.driveItems);
    final referenceDay = projection.dailyGroups[1];

    expect(controller.level, DriveTimelineLevel.days);
    expect(_sliderSelection(tester), DriveTimelineLevel.days);
    expect(identical(_slider(tester).controller, controller), isTrue);
    expect(_slider(tester).enabled, isTrue);

    await tester.tap(_sliderOption(DriveTimelineLevel.months));
    await tester.pumpAndSettle();
    expect(controller.level, DriveTimelineLevel.months);
    expect(_sliderSelection(tester), DriveTimelineLevel.months);
    expect(find.byType(DriveTimelineMonthsView), findsOneWidget);
    expect(_leadingCell(tester).id, anchor.id);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));

    await tester.tap(_sliderOption(DriveTimelineLevel.days));
    await tester.pumpAndSettle();
    expect(controller.level, DriveTimelineLevel.days);
    expect(_sliderSelection(tester), DriveTimelineLevel.days);
    expect(find.byType(DriveTimelineDaysView), findsOneWidget);
    expect(_leadingCell(tester).id, anchor.id);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));

    await tester.tap(_sliderOption(DriveTimelineLevel.photos));
    await tester.pumpAndSettle();
    expect(controller.level, DriveTimelineLevel.photos);
    expect(_sliderSelection(tester), DriveTimelineLevel.photos);
    expect(find.byType(DriveTimelinePhotosView), findsOneWidget);
    expect(find.byKey(ValueKey('day-${referenceDay.key}')), findsOneWidget);
    expect(_leadingCell(tester).id, anchor.id);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));

    await tester.tap(_sliderOption(DriveTimelineLevel.days));
    await tester.pumpAndSettle();
    expect(controller.level, DriveTimelineLevel.days);
    expect(_sliderSelection(tester), DriveTimelineLevel.days);
    expect(find.byType(DriveTimelineDaysView), findsOneWidget);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));

    await tester.tap(_sliderOption(DriveTimelineLevel.months));
    await tester.pumpAndSettle();
    expect(controller.level, DriveTimelineLevel.months);
    expect(_sliderSelection(tester), DriveTimelineLevel.months);
    expect(find.byType(DriveTimelineMonthsView), findsOneWidget);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));
  });

  testWidgets('non-adjacent selection passes through days in both directions',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture());
    await _anchorOnSecondDay(tester, app.state);
    final controller = _controller(tester);
    final levels = <DriveTimelineLevel>[];
    controller.addListener(() => levels.add(controller.level));
    final projection = DriveTimelineProjection.fromItems(app.state.driveItems);
    final referenceDay = projection.dailyGroups[1];
    final newestDay = projection.dailyGroups.first;

    await tester.tap(_sliderOption(DriveTimelineLevel.months));
    await tester.pumpAndSettle();
    expect(controller.level, DriveTimelineLevel.months);
    expect(_sliderSelection(tester), DriveTimelineLevel.months);
    levels.clear();

    final fromMonths = _leadingCell(tester);
    final fromMonthsDay = _dayKeyFor(projection, fromMonths.id);
    await tester.tap(_sliderOption(DriveTimelineLevel.photos));
    for (var i = 0;
        i < 20 && controller.level != DriveTimelineLevel.photos;
        i++) {
      await tester.pump();
    }
    expect(controller.level, DriveTimelineLevel.photos);
    expect(find.byType(DriveTimelineDaysView), findsOneWidget);
    final intermediateDown = _leadingCell(tester);
    expect(_dayKeyFor(projection, intermediateDown.id), fromMonthsDay);
    expect(intermediateDown.top, closeTo(fromMonths.top, 1));

    await tester.pumpAndSettle();
    expect(_sliderSelection(tester), DriveTimelineLevel.photos);
    expect(find.byType(DriveTimelinePhotosView), findsOneWidget);
    expect(find.byKey(ValueKey('day-${referenceDay.key}')), findsOneWidget);
    expect(find.byKey(ValueKey('day-${newestDay.key}')), findsNothing);
    final photosLeading = _leadingCell(tester);
    expect(_dayKeyFor(projection, photosLeading.id), fromMonthsDay);
    expect(photosLeading.top, closeTo(fromMonths.top, 1));
    expect(levels, [DriveTimelineLevel.days, DriveTimelineLevel.photos]);

    levels.clear();
    final fromPhotos = _leadingCell(tester);
    final fromPhotosDay = _dayKeyFor(projection, fromPhotos.id);
    await tester.tap(_sliderOption(DriveTimelineLevel.months));
    for (var i = 0;
        i < 20 && controller.level != DriveTimelineLevel.months;
        i++) {
      await tester.pump();
    }
    expect(controller.level, DriveTimelineLevel.months);
    expect(find.byType(DriveTimelineDaysView), findsOneWidget);
    expect(
      _dayKeyFor(projection, _leadingCell(tester).id),
      fromPhotosDay,
    );
    expect(_leadingCell(tester).top, closeTo(fromPhotos.top, 1));

    await tester.pumpAndSettle();
    expect(_sliderSelection(tester), DriveTimelineLevel.months);
    expect(find.byType(DriveTimelineMonthsView), findsOneWidget);
    final monthsLeading = _leadingCell(tester);
    expect(_dayKeyFor(projection, monthsLeading.id), fromPhotosDay);
    expect(monthsLeading.top, closeTo(fromPhotos.top, 1));
    expect(levels, [DriveTimelineLevel.days, DriveTimelineLevel.months]);
  });

  testWidgets('slider follows pinch and controller-driven navigation',
      (tester) async {
    await _pumpDrive(tester, _fixture());
    final controller = _controller(tester);
    expect(_sliderSelection(tester), DriveTimelineLevel.days);

    await _pinch(tester, zoomIn: true);
    expect(controller.level, DriveTimelineLevel.photos);
    expect(_sliderSelection(tester), DriveTimelineLevel.photos);

    await _pinch(tester, zoomIn: false);
    expect(controller.level, DriveTimelineLevel.days);
    expect(_sliderSelection(tester), DriveTimelineLevel.days);

    controller.zoomOut();
    await tester.pumpAndSettle();
    expect(controller.level, DriveTimelineLevel.months);
    expect(_sliderSelection(tester), DriveTimelineLevel.months);

    await tester.tap(_sliderOption(DriveTimelineLevel.photos));
    await tester.pumpAndSettle();
    expect(controller.level, DriveTimelineLevel.photos);
    expect(_sliderSelection(tester), DriveTimelineLevel.photos);
  });

  testWidgets('conflicting selections are ignored while a transition runs',
      (tester) async {
    await _pumpDrive(tester, _fixture());
    final controller = _controller(tester);

    await tester.tap(_sliderOption(DriveTimelineLevel.months));
    await tester.pumpAndSettle();
    expect(controller.level, DriveTimelineLevel.months);
    final levels = <DriveTimelineLevel>[];
    controller.addListener(() => levels.add(controller.level));

    await tester.tap(_sliderOption(DriveTimelineLevel.photos));
    await tester.tap(_sliderOption(DriveTimelineLevel.months));
    await tester.pump();
    expect(find.byType(DriveTimelineDaysView), findsOneWidget);
    expect(_slider(tester).enabled, isFalse);

    await tester.tap(_sliderOption(DriveTimelineLevel.months));
    await tester.pumpAndSettle();

    expect(controller.level, DriveTimelineLevel.photos);
    expect(_sliderSelection(tester), DriveTimelineLevel.photos);
    expect(levels, [DriveTimelineLevel.days, DriveTimelineLevel.photos]);
    expect(find.byType(DriveTimelinePhotosView), findsOneWidget);
    expect(_slider(tester).enabled, isTrue);

    await tester.tap(_sliderOption(DriveTimelineLevel.days));
    await tester.pumpAndSettle();
    expect(controller.level, DriveTimelineLevel.days);
    expect(levels, [
      DriveTimelineLevel.days,
      DriveTimelineLevel.photos,
      DriveTimelineLevel.days,
    ]);
  });

  testWidgets(
      'slider stays in the safe-area overlay and leaves the last row clear',
      (tester) async {
    await _pumpDrive(tester, _fixture(), bottomInset: 32);
    final sliderFinder = find.byType(DriveTimelineLevelSlider);

    expect(sliderFinder, findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(CustomScrollView),
        matching: sliderFinder,
      ),
      findsNothing,
    );

    final sliderRect = tester.getRect(sliderFinder);
    expect(sliderRect.bottom, lessThanOrEqualTo(_viewport.height - 32));
    expect(sliderRect.top, greaterThan(0));

    final fabRect = tester.getRect(find.byIcon(Icons.add_photo_alternate));
    expect(fabRect.overlaps(sliderRect), isFalse);
    expect(fabRect.bottom, lessThanOrEqualTo(sliderRect.top));

    await tester.tap(_sliderOption(DriveTimelineLevel.months));
    await tester.pumpAndSettle();
    expect(tester.getRect(sliderFinder), sliderRect);

    await tester.tap(_sliderOption(DriveTimelineLevel.days));
    await tester.pumpAndSettle();
    final scroll = _scroll(tester);
    for (var i = 0; i < 3; i++) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
    }

    expect(sliderFinder, findsOneWidget);
    final overlayRect = tester.getRect(sliderFinder);
    expect(overlayRect, sliderRect);

    final viewportRect = tester.getRect(find.byType(CustomScrollView));
    final cells = find
        .byWidgetPredicate((widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>)
                .value
                .startsWith(DriveTimelineContextManager.cellKeyPrefix))
        .evaluate();
    expect(cells, isNotEmpty);

    Rect? bottomMost;
    for (final element in cells) {
      final box = element.renderObject! as RenderBox;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (bottomMost == null || rect.bottom > bottomMost.bottom) {
        bottomMost = rect;
      }
    }

    expect(bottomMost, isNotNull);
    expect(bottomMost!.top, greaterThanOrEqualTo(viewportRect.top));
    expect(bottomMost.bottom, lessThanOrEqualTo(viewportRect.bottom));
    expect(bottomMost.bottom, lessThanOrEqualTo(overlayRect.top));
  });

  testWidgets('slider keeps filters, refresh and upload controls working',
      (tester) async {
    final app = await _pumpDrive(tester, _fixture());
    final state = app.state;

    await tester.tap(find.text('FOTO'));
    await tester.pumpAndSettle();
    expect(_chipActive(tester, 'FOTO'), isTrue);

    await _anchorOnSecondDay(tester, state, imagesOnly: true);
    expect(find.byIcon(Icons.audiotrack), findsNothing);

    final controller = _controller(tester);
    final projection = DriveTimelineProjection.fromItems(
      state.driveItems.where((item) => item.type == 'image').toList(),
    );
    final referenceDay = projection.dailyGroups[1];

    var before = _leadingCell(tester);
    await tester.tap(_sliderOption(DriveTimelineLevel.months));
    await tester.pumpAndSettle();
    expect(controller.level, DriveTimelineLevel.months);
    expect(_sliderSelection(tester), DriveTimelineLevel.months);
    expect(find.byIcon(Icons.audiotrack), findsNothing);
    expect(_cellTop(tester, before.id), closeTo(before.top, 1));

    before = _leadingCell(tester);
    final beforeDay = _dayKeyFor(projection, before.id);
    await tester.tap(_sliderOption(DriveTimelineLevel.photos));
    await tester.pumpAndSettle();
    expect(controller.level, DriveTimelineLevel.photos);
    expect(_sliderSelection(tester), DriveTimelineLevel.photos);
    expect(find.byType(DriveTimelinePhotosView), findsOneWidget);
    expect(find.byKey(ValueKey('day-${referenceDay.key}')), findsOneWidget);
    expect(find.byIcon(Icons.audiotrack), findsNothing);
    final photosLeading = _leadingCell(tester);
    expect(_dayKeyFor(projection, photosLeading.id), beforeDay);
    expect(photosLeading.top, closeTo(before.top, 1));

    expect(find.byIcon(Icons.add_photo_alternate), findsOneWidget);
    expect(find.byType(DriveUploadProgressBanner), findsOneWidget);

    _scroll(tester).jumpTo(0);
    await tester.pumpAndSettle();
    expect(_chipActive(tester, 'FOTO'), isTrue);

    final pagesBefore = app.repository.pageCalls;
    final refresh =
        tester.widget<RefreshIndicator>(find.byType(RefreshIndicator));
    await tester.runAsync(refresh.onRefresh);
    await tester.pumpAndSettle();
    await _pumpUntil(tester, () => app.repository.pageCalls > pagesBefore);
    expect(app.repository.pageCalls, greaterThan(pagesBefore));
    expect(_chipActive(tester, 'FOTO'), isTrue);

    await tester.tap(find.byIcon(Icons.add_photo_alternate));
    await tester.pumpAndSettle();
    expect(find.text('Dalla galleria'), findsOneWidget);
    expect(find.text('Scatta foto'), findsOneWidget);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.text('Dalla galleria'), findsNothing);
  });
}
