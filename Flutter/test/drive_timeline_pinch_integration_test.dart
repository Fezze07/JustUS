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

Future<DriveState> _pumpDrive(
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
  return state;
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

  testWidgets(
      'pinch transitions move one level at a time preserving the anchor',
      (tester) async {
    final state = await _pumpDrive(tester, _fixture());
    final anchor = await _anchorOnSecondDay(tester, state);
    final controller = _controller(tester);
    final levels = <DriveTimelineLevel>[];
    controller.addListener(() => levels.add(controller.level));
    final projection = DriveTimelineProjection.fromItems(state.driveItems);
    final referenceDay = projection.dailyGroups[1];
    final newestDay = projection.dailyGroups.first;

    expect(controller.level, DriveTimelineLevel.days);
    expect(referenceDay.items.any((item) => item.id == anchor.id), isTrue);
    expect(newestDay.key, isNot(referenceDay.key));

    await _pinch(tester, zoomIn: false);
    expect(controller.level, DriveTimelineLevel.months);
    expect(find.byType(DriveTimelineMonthsView), findsOneWidget);
    expect(_leadingCell(tester).id, anchor.id);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));

    await _pinch(tester, zoomIn: true);
    expect(controller.level, DriveTimelineLevel.days);
    expect(find.byType(DriveTimelineDaysView), findsOneWidget);
    expect(_leadingCell(tester).id, anchor.id);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));

    await _pinch(tester, zoomIn: true);
    expect(controller.level, DriveTimelineLevel.photos);
    expect(find.byType(DriveTimelinePhotosView), findsOneWidget);
    expect(find.byKey(ValueKey('day-${referenceDay.key}')), findsOneWidget);
    expect(find.byKey(ValueKey('day-${newestDay.key}')), findsNothing);
    expect(_leadingCell(tester).id, anchor.id);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));

    await _pinch(tester, zoomIn: false);
    expect(controller.level, DriveTimelineLevel.days);
    expect(find.byType(DriveTimelineDaysView), findsOneWidget);
    expect(_leadingCell(tester).id, anchor.id);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));

    await _pinch(tester, zoomIn: false);
    expect(controller.level, DriveTimelineLevel.months);
    expect(find.byType(DriveTimelineMonthsView), findsOneWidget);
    expect(_leadingCell(tester).id, anchor.id);
    expect(_cellTop(tester, anchor.id), closeTo(anchor.top, 1));

    expect(levels, [
      DriveTimelineLevel.months,
      DriveTimelineLevel.days,
      DriveTimelineLevel.photos,
      DriveTimelineLevel.days,
      DriveTimelineLevel.months,
    ]);
    expect(find.byType(CustomScrollView), findsOneWidget);
  });

  testWidgets('one-finger scrolling keeps working and does not change levels',
      (tester) async {
    final state = await _pumpDrive(tester, _fixture());
    await _anchorOnSecondDay(tester, state);
    final controller = _controller(tester);
    final offsetBefore = _scroll(tester).offset;

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
    await tester.pumpAndSettle();

    expect(_scroll(tester).offset, greaterThan(offsetBefore));
    expect(controller.level, DriveTimelineLevel.days);
  });

  testWidgets('rapid pointer movement triggers one transition per gesture',
      (tester) async {
    await _pumpDrive(tester, _fixture());
    final controller = _controller(tester);
    var notifications = 0;
    controller.addListener(() => notifications++);

    final pointers = await _downPinch(tester, halfDistance: 60);
    await tester.pump();
    await _movePinch(tester, pointers, 200);
    await tester.pumpAndSettle();
    expect(controller.level, DriveTimelineLevel.photos);
    expect(notifications, 1);

    await _movePinch(tester, pointers, 40);
    await tester.pumpAndSettle();
    expect(controller.level, DriveTimelineLevel.photos);
    expect(notifications, 1);

    await _movePinch(tester, pointers, 220);
    await tester.pumpAndSettle();
    expect(controller.level, DriveTimelineLevel.photos);
    expect(notifications, 1);

    await pointers.first.up();
    await pointers.second.up();
    await tester.pumpAndSettle();

    await _pinch(tester, zoomIn: false);
    expect(controller.level, DriveTimelineLevel.days);
    expect(notifications, 2);
  });

  testWidgets('overlapping gestures are ignored while restoration is pending',
      (tester) async {
    await _pumpDrive(tester, _fixture());
    final controller = _controller(tester);
    var notifications = 0;
    controller.addListener(() => notifications++);

    final first = await _downPinch(tester, halfDistance: 60);
    await tester.pump();
    await _movePinch(tester, first, 200);
    expect(controller.level, DriveTimelineLevel.photos);
    expect(notifications, 1);
    await first.first.up();
    await first.second.up();

    final second = await _downPinch(tester, halfDistance: 180);
    await _movePinch(tester, second, 50);
    expect(notifications, 1);
    await second.first.up();
    await second.second.up();

    await tester.pumpAndSettle();

    expect(controller.level, DriveTimelineLevel.photos);
    expect(notifications, 1);
    expect(find.byType(DriveTimelinePhotosView), findsOneWidget);
  });

  testWidgets('navigation boundaries stop pinch transitions at either end',
      (tester) async {
    await _pumpDrive(tester, _fixture());
    final controller = _controller(tester);
    final levels = <DriveTimelineLevel>[];
    controller.addListener(() => levels.add(controller.level));

    await _pinch(tester, zoomIn: true);
    expect(controller.level, DriveTimelineLevel.photos);
    await _pinch(tester, zoomIn: true);
    expect(controller.level, DriveTimelineLevel.photos);

    await _pinch(tester, zoomIn: false);
    expect(controller.level, DriveTimelineLevel.days);
    await _pinch(tester, zoomIn: false);
    expect(controller.level, DriveTimelineLevel.months);
    await _pinch(tester, zoomIn: false);
    expect(controller.level, DriveTimelineLevel.months);

    expect(levels, [
      DriveTimelineLevel.photos,
      DriveTimelineLevel.days,
      DriveTimelineLevel.months,
    ]);
  });

  testWidgets('pinch transitions keep the active filter and upload controls',
      (tester) async {
    final state = await _pumpDrive(tester, _fixture());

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
    await _pinch(tester, zoomIn: false);
    expect(controller.level, DriveTimelineLevel.months);
    expect(find.byIcon(Icons.audiotrack), findsNothing);
    expect(_cellTop(tester, before.id), closeTo(before.top, 1));

    before = _leadingCell(tester);
    await _pinch(tester, zoomIn: true);
    expect(controller.level, DriveTimelineLevel.days);
    expect(find.byIcon(Icons.audiotrack), findsNothing);
    expect(_cellTop(tester, before.id), closeTo(before.top, 1));

    before = _leadingCell(tester);
    await _pinch(tester, zoomIn: true);
    expect(controller.level, DriveTimelineLevel.photos);
    expect(find.byKey(ValueKey('day-${referenceDay.key}')), findsOneWidget);
    expect(_cellTop(tester, before.id), closeTo(before.top, 1));

    expect(find.byIcon(Icons.add_photo_alternate), findsOneWidget);
    expect(find.byType(DriveUploadProgressBanner), findsOneWidget);

    _scroll(tester).jumpTo(0);
    await tester.pumpAndSettle();
    expect(_chipActive(tester, 'FOTO'), isTrue);
  });
}
