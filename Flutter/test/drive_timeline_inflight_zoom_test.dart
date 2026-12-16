import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';
import 'test_helpers/settle_helpers.dart';

const String _checkpoint = '2026-03-31T00:00:00.000Z';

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

class _GatedDriveRepository extends DriveRepository {
  _GatedDriveRepository(this.items, this.gate);

  final List<DriveItem> items;
  final Completer<void> gate;
  int pageCalls = 0;
  int _activeCalls = 0;
  int maxActiveCalls = 0;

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
    _activeCalls++;
    if (_activeCalls > maxActiveCalls) maxActiveCalls = _activeCalls;

    try {
      if (offset > 0) await gate.future;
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    installMockPathProvider();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
  });

  test('navigation revision increments only when the active level changes', () {
    final controller = DriveTimelineController();

    expect(controller.navigationRevision, 0);

    expect(controller.zoomOut(), isTrue);
    expect(controller.level, DriveTimelineLevel.months);
    expect(controller.navigationRevision, 1);

    expect(controller.zoomOut(), isFalse);
    expect(controller.navigationRevision, 1);

    expect(controller.zoomIn(), isTrue);
    expect(controller.level, DriveTimelineLevel.days);
    expect(controller.navigationRevision, 2);

    expect(controller.zoomIn(), isTrue);
    expect(controller.level, DriveTimelineLevel.photos);
    expect(controller.navigationRevision, 3);

    expect(controller.zoomIn(), isFalse);
    expect(controller.navigationRevision, 3);

    expect(controller.zoomOut(), isTrue);
    expect(controller.level, DriveTimelineLevel.days);
    expect(controller.navigationRevision, 4);
  });

  test('request started in Months is reevaluated in Days after a level change',
      () {
    final controller = DriveTimelineController();
    expect(controller.zoomOut(), isTrue);

    final items = [
      _item(1, DateTime(2026, 3, 10, 23)),
      _item(2, DateTime(2026, 3, 9, 23)),
    ];
    final projection = DriveTimelineProjection.fromItems(items);
    final started = DriveTimelineGroupCompletion.evaluate(
      level: controller.level,
      navigationRevision: controller.navigationRevision,
      filteredProjection: projection,
      allItems: items,
      selectedDayKey: null,
      hasMore: true,
    );

    expect(started.level, DriveTimelineLevel.months);
    expect(started.navigationRevision, 1);
    expect(started.targetKey, '2026-03');
    expect(started.needsMore, isTrue);

    expect(controller.zoomIn(), isTrue);
    final reevaluated = started.reevaluateLatest(
      level: controller.level,
      navigationRevision: controller.navigationRevision,
      filteredProjection: projection,
      allItems: items,
      selectedDayKey: null,
      hasMore: true,
    );

    expect(reevaluated.level, DriveTimelineLevel.days);
    expect(reevaluated.navigationRevision, 2);
    expect(reevaluated.targetKey, '2026-03-09');
    expect(reevaluated.oldestLoadedKey, '2026-03-09');
    expect(reevaluated.matchesNavigation(DriveTimelineLevel.days, 2), isTrue);
    expect(reevaluated.needsMore, isTrue);
  });

  test('request started in Days is reevaluated in Photos after a level change',
      () {
    final controller = DriveTimelineController();
    final items = [
      _item(1, DateTime(2026, 3, 10, 23)),
      _item(2, DateTime(2026, 3, 9, 23)),
    ];
    final projection = DriveTimelineProjection.fromItems(items);
    final started = DriveTimelineGroupCompletion.evaluate(
      level: controller.level,
      navigationRevision: controller.navigationRevision,
      filteredProjection: projection,
      allItems: items,
      selectedDayKey: null,
      hasMore: true,
    );

    expect(started.level, DriveTimelineLevel.days);
    expect(started.targetKey, '2026-03-09');
    expect(started.needsMore, isTrue);

    expect(controller.zoomIn(), isTrue);
    final reevaluated = started.reevaluateLatest(
      level: controller.level,
      navigationRevision: controller.navigationRevision,
      filteredProjection: projection,
      allItems: items,
      selectedDayKey: '2026-03-10',
      hasMore: true,
    );

    expect(reevaluated.level, DriveTimelineLevel.photos);
    expect(reevaluated.navigationRevision, 1);
    expect(reevaluated.targetKey, '2026-03-10');
    expect(reevaluated.oldestLoadedKey, '2026-03-09');
    expect(reevaluated.matchesNavigation(DriveTimelineLevel.photos, 1), isTrue);
    expect(reevaluated.isComplete, isTrue);
    expect(reevaluated.needsMore, isFalse);
  });

  test(
      'request started in Photos is reevaluated in Months after a level change',
      () {
    final controller = DriveTimelineController();
    expect(controller.zoomIn(), isTrue);

    final items = [
      _item(1, DateTime(2026, 3, 10, 23)),
      _item(2, DateTime(2026, 3, 9, 23)),
    ];
    final projection = DriveTimelineProjection.fromItems(items);
    final started = DriveTimelineGroupCompletion.evaluate(
      level: controller.level,
      navigationRevision: controller.navigationRevision,
      filteredProjection: projection,
      allItems: items,
      selectedDayKey: '2026-03-10',
      hasMore: true,
    );

    expect(started.level, DriveTimelineLevel.photos);
    expect(started.targetKey, '2026-03-10');
    expect(started.isComplete, isTrue);

    expect(controller.zoomOut(), isTrue);
    expect(controller.zoomOut(), isTrue);
    final reevaluated = started.reevaluateLatest(
      level: controller.level,
      navigationRevision: controller.navigationRevision,
      filteredProjection: projection,
      allItems: items,
      selectedDayKey: null,
      hasMore: true,
    );

    expect(reevaluated.level, DriveTimelineLevel.months);
    expect(reevaluated.navigationRevision, 3);
    expect(reevaluated.targetKey, '2026-03');
    expect(reevaluated.oldestLoadedKey, '2026-03');
    expect(reevaluated.matchesNavigation(DriveTimelineLevel.months, 3), isTrue);
    expect(reevaluated.isComplete, isFalse);
    expect(reevaluated.needsMore, isTrue);
  });

  test('multiple level changes use only the latest navigation state', () {
    final controller = DriveTimelineController();
    final items = [
      _item(1, DateTime(2026, 3, 10, 23)),
      _item(2, DateTime(2026, 3, 9, 23)),
    ];
    final projection = DriveTimelineProjection.fromItems(items);
    final started = DriveTimelineGroupCompletion.evaluate(
      level: controller.level,
      navigationRevision: controller.navigationRevision,
      filteredProjection: projection,
      allItems: items,
      selectedDayKey: null,
      hasMore: true,
    );

    expect(controller.zoomIn(), isTrue);
    expect(controller.zoomOut(), isTrue);
    expect(controller.zoomOut(), isTrue);
    expect(controller.level, DriveTimelineLevel.months);
    expect(controller.navigationRevision, 3);

    final reevaluated = started.reevaluateLatest(
      level: controller.level,
      navigationRevision: controller.navigationRevision,
      filteredProjection: projection,
      allItems: items,
      selectedDayKey: null,
      hasMore: true,
    );

    expect(reevaluated.level, DriveTimelineLevel.months);
    expect(reevaluated.navigationRevision, 3);
    expect(reevaluated.targetKey, '2026-03');
    expect(reevaluated.matchesNavigation(DriveTimelineLevel.months, 3), isTrue);
    expect(reevaluated.needsMore, isTrue);
    expect(started.level, DriveTimelineLevel.days);
    expect(started.navigationRevision, 0);
  });

  test('a navigation revision change discards the previous completion decision',
      () {
    final controller = DriveTimelineController();
    final filtered = [_item(1, DateTime(2026, 3, 10, 23))];
    final allItems = [...filtered, _item(2, DateTime(2026, 3, 9, 23))];
    final filteredProjection = DriveTimelineProjection.fromItems(filtered);
    final started = DriveTimelineGroupCompletion.evaluate(
      level: controller.level,
      navigationRevision: controller.navigationRevision,
      filteredProjection: filteredProjection,
      allItems: allItems,
      selectedDayKey: null,
      hasMore: true,
    );

    expect(started.level, DriveTimelineLevel.days);
    expect(started.targetKey, '2026-03-10');
    expect(started.oldestLoadedKey, '2026-03-09');
    expect(started.isComplete, isTrue);
    expect(started.needsMore, isFalse);

    final sameRevision = started.reevaluate(allItems: allItems, hasMore: true);
    expect(sameRevision.targetKey, '2026-03-10');
    expect(sameRevision.needsMore, isFalse);

    expect(controller.zoomOut(), isTrue);
    final reevaluated = started.reevaluateLatest(
      level: controller.level,
      navigationRevision: controller.navigationRevision,
      filteredProjection: filteredProjection,
      allItems: allItems,
      selectedDayKey: null,
      hasMore: true,
    );

    expect(reevaluated.level, DriveTimelineLevel.months);
    expect(reevaluated.navigationRevision, 1);
    expect(reevaluated.targetKey, '2026-03');
    expect(reevaluated.isComplete, isFalse);
    expect(reevaluated.needsMore, isTrue);
    expect(started.needsMore, isFalse);
  });

  test('an in-flight page request is not cancelled or duplicated', () async {
    final items = [
      for (var id = 1; id <= 90; id++)
        _item(id, DateTime(2026, 3, 10, 23).subtract(Duration(minutes: id))),
    ];
    final gate = Completer<void>();
    final repository = _GatedDriveRepository(items, gate);
    final state = DriveState(repository: repository);

    await StorageService.saveDriveItems(items.take(30).toList());
    await CacheService.saveCheckpoint(CacheService.kDriveItems, _checkpoint);
    await CacheService.saveCheckpoint(
      CacheService.kDriveLastSuccessfulSync,
      DateTime.now().toUtc().toIso8601String(),
    );
    await state.initialLoad();
    await settleMicrotasks();

    expect(state.driveItems, hasLength(30));
    expect(state.hasMore, isTrue);

    final controller = DriveTimelineController();
    final load = state.loadMore();
    await Future<void>.delayed(const Duration(milliseconds: 1));
    expect(repository.pageCalls, 1);
    expect(state.isLoadingMore, isTrue);

    expect(controller.zoomIn(), isTrue);
    expect(controller.zoomOut(), isTrue);
    expect(repository.pageCalls, 1);
    expect(repository.maxActiveCalls, 1);

    gate.complete();
    await load;

    expect(repository.pageCalls, 1);
    expect(repository.maxActiveCalls, 1);
    expect(state.isLoadingMore, isFalse);
    expect(state.driveItems, hasLength(60));
    expect(state.driveItems.map((item) => item.id).toSet(), hasLength(60));
    expect(state.hasMore, isTrue);
    controller.dispose();
  });
}
