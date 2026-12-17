import 'dart:async';

import 'package:material_ui/material_ui.dart';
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

class _OutcomeRepository extends DriveRepository {
  _OutcomeRepository(this.items);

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
        throw StateError('page exploded');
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

class _StubDriveRepository extends DriveRepository {}

class _StubDriveState extends DriveState {
  _StubDriveState() : super(repository: _StubDriveRepository());

  bool hasMoreValue = true;
  bool loadingMoreValue = false;
  DrivePaginationOutcome outcome = DrivePaginationOutcome.loaded;
  bool appendItemOnLoad = true;
  int? disableHasMoreAfterCall;
  Completer<void>? loadGate;
  int loadMoreCalls = 0;
  final List<DriveItem> items = [];

  @override
  bool get hasMore => hasMoreValue;

  @override
  bool get isLoadingMore => loadingMoreValue;

  @override
  List<DriveItem> get driveItems => List<DriveItem>.unmodifiable(items);

  @override
  Future<DrivePaginationOutcome> loadMore() async {
    loadMoreCalls++;
    loadingMoreValue = true;
    final gate = loadGate;
    if (gate != null) {
      await gate.future;
    }
    loadingMoreValue = false;
    final result = outcome;
    if (result == DrivePaginationOutcome.loaded && appendItemOnLoad) {
      items.add(_item(1000 + loadMoreCalls, DateTime(2026, 3, 10, 23)));
    }
    if (disableHasMoreAfterCall == loadMoreCalls) {
      hasMoreValue = false;
    }
    return result;
  }
}

class _Harness {
  _Harness({
    required this.controller,
    required this.state,
    required this.listener,
    required this.trackers,
  });

  final ScrollController controller;
  final _StubDriveState state;
  final DriveTimelinePaginationListener listener;
  final _CallTrackers trackers;
}

class _CallTrackers {
  int startingCalls = 0;
  int settlingCalls = 0;
}

Future<({DriveState state, _OutcomeRepository repository})> _loadedState(
  List<DriveItem> items, {
  int cachedCount = DriveRepository.drivePageSize,
}) async {
  final repository = _OutcomeRepository(items);
  final state = DriveState(repository: repository);
  await StorageService.saveDriveItems(items.take(cachedCount).toList());
  await CacheService.saveCheckpoint(CacheService.kDriveItems, _checkpoint);
  await CacheService.saveCheckpoint(
    CacheService.kDriveLastSuccessfulSync,
    DateTime.now().toUtc().toIso8601String(),
  );
  await state.initialLoad();
  await settleMicrotasks();
  addTearDown(state.clear);
  return (state: state, repository: repository);
}

Future<_Harness> _pumpHarness(WidgetTester tester) async {
  final controller = ScrollController();
  final state = _StubDriveState();
  final trackers = _CallTrackers();
  var mounted = true;
  final listener = DriveTimelinePaginationListener(
    scrollController: controller,
    state: state,
    isMounted: () => mounted,
    onPageStarting: () => trackers.startingCalls++,
    onPageSettled: () => trackers.settlingCalls++,
  );

  addTearDown(() async {
    mounted = false;
    listener.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListView.builder(
          controller: controller,
          itemExtent: 40,
          itemCount: 80,
          itemBuilder: (_, index) => Text('item $index'),
        ),
      ),
    ),
  );

  return _Harness(
    controller: controller,
    state: state,
    listener: listener,
    trackers: trackers,
  );
}

Future<void> _flush(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    installMockSecureStorage();
    installMockPathProvider();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    await CacheService.saveCheckpoint(
      CacheService.kDriveLastSuccessfulSync,
      DateTime.now().toUtc().toIso8601String(),
    );
  });

  test(
      'successful pages return loaded and advance repository offsets to the end',
      () async {
    final items = [
      for (var id = 1; id <= 90; id++)
        _item(id, DateTime(2026, 3, 10, 23).subtract(Duration(minutes: id))),
    ];
    final app = await _loadedState(items);

    expect(app.state.driveItems, hasLength(30));
    expect(app.state.hasMore, isTrue);

    expect(await app.state.loadMore(), DrivePaginationOutcome.loaded);
    expect(app.state.driveItems, hasLength(60));
    expect(app.repository.ranges, [(30, 30)]);

    expect(await app.state.loadMore(), DrivePaginationOutcome.loaded);
    expect(app.state.driveItems, hasLength(90));
    expect(app.state.hasMore, isFalse);
    expect(app.repository.ranges, [(30, 30), (60, 30)]);
    expect(app.repository.maxActiveCalls, 1);

    expect(await app.state.loadMore(), DrivePaginationOutcome.skipped);
    expect(app.repository.pageCalls, 2);
  });

  test('a repository failure returns failed without merging or advancing',
      () async {
    final items = [
      for (var id = 1; id <= 90; id++)
        _item(id, DateTime(2026, 3, 10, 23).subtract(Duration(minutes: id))),
    ];
    final app = await _loadedState(items);
    app.repository.failNextPage = true;

    expect(await app.state.loadMore(), DrivePaginationOutcome.failed);
    expect(app.state.driveItems, hasLength(30));
    expect(app.state.hasMore, isTrue);
    expect(app.state.isLoadingMore, isFalse);
    expect(app.repository.ranges, [(30, 30)]);

    expect(await app.state.loadMore(), DrivePaginationOutcome.loaded);
    expect(app.repository.ranges, [(30, 30), (30, 30)]);
    expect(app.state.driveItems, hasLength(60));
  });

  test('an exception caught by runSafe returns failed without advancing',
      () async {
    final items = [
      for (var id = 1; id <= 90; id++)
        _item(id, DateTime(2026, 3, 10, 23).subtract(Duration(minutes: id))),
    ];
    final app = await _loadedState(items);
    app.repository.throwNextPage = true;

    expect(await app.state.loadMore(), DrivePaginationOutcome.failed);
    expect(app.state.driveItems, hasLength(30));
    expect(app.state.isLoadingMore, isFalse);
    expect(app.repository.ranges, [(30, 30)]);

    expect(await app.state.loadMore(), DrivePaginationOutcome.loaded);
    expect(app.repository.ranges, [(30, 30), (30, 30)]);
    expect(app.state.driveItems, hasLength(60));
  });

  test('a concurrent request and an exhausted list return skipped', () async {
    final items = [
      for (var id = 1; id <= 90; id++)
        _item(id, DateTime(2026, 3, 10, 23).subtract(Duration(minutes: id))),
    ];
    final app = await _loadedState(items);
    final gate = Completer<void>();
    app.repository.pageGate = gate;

    final first = app.state.loadMore();
    await Future<void>.delayed(Duration.zero);
    expect(app.state.isLoadingMore, isTrue);
    expect(await app.state.loadMore(), DrivePaginationOutcome.skipped);
    expect(app.repository.pageCalls, 1);

    gate.complete();
    expect(await first, DrivePaginationOutcome.loaded);
    expect(app.state.driveItems, hasLength(60));
    expect(app.repository.maxActiveCalls, 1);

    final shortItems = [
      for (var id = 1; id <= 15; id++)
        _item(id, DateTime(2026, 3, 10, 23).subtract(Duration(minutes: id))),
    ];
    final shortApp = await _loadedState(shortItems, cachedCount: 15);
    expect(shortApp.state.hasMore, isFalse);
    expect(await shortApp.state.loadMore(), DrivePaginationOutcome.skipped);
    expect(shortApp.repository.pageCalls, 0);
  });

  testWidgets('a failed outcome marks the listener failed and blocks requests',
      (tester) async {
    final harness = await _pumpHarness(tester);
    harness.state.outcome = DrivePaginationOutcome.failed;
    final maxExtent = harness.controller.position.maxScrollExtent;

    harness.controller.jumpTo(maxExtent - 100);
    await _flush(tester);

    expect(harness.state.loadMoreCalls, 1);
    expect(harness.listener.hasFailed, isTrue);
    expect(harness.listener.canRetry, isTrue);
    expect(harness.trackers.startingCalls, 1);
    expect(harness.trackers.settlingCalls, 0);

    harness.controller.jumpTo(maxExtent - 300);
    harness.controller.jumpTo(maxExtent - 50);
    harness.controller.jumpTo(maxExtent - 10);
    await _flush(tester);

    expect(harness.state.loadMoreCalls, 1);
    expect(harness.listener.hasFailed, isTrue);
  });

  testWidgets('a skipped outcome is not treated as a failure', (tester) async {
    final harness = await _pumpHarness(tester);
    harness.state.outcome = DrivePaginationOutcome.skipped;
    final maxExtent = harness.controller.position.maxScrollExtent;

    harness.controller.jumpTo(maxExtent - 100);
    await _flush(tester);

    expect(harness.state.loadMoreCalls, 1);
    expect(harness.listener.hasFailed, isFalse);
    expect(harness.listener.canRetry, isFalse);
    expect(harness.trackers.startingCalls, 1);
    expect(harness.trackers.settlingCalls, 0);
  });

  testWidgets('explicit retry clears failure and issues exactly one request',
      (tester) async {
    final harness = await _pumpHarness(tester);
    harness.state.outcome = DrivePaginationOutcome.failed;
    final maxExtent = harness.controller.position.maxScrollExtent;

    harness.controller.jumpTo(maxExtent - 100);
    await _flush(tester);
    expect(harness.state.loadMoreCalls, 1);
    expect(harness.listener.hasFailed, isTrue);

    final gate = Completer<void>();
    harness.state.loadGate = gate;
    harness.state.outcome = DrivePaginationOutcome.loaded;
    harness.state.disableHasMoreAfterCall = 2;

    final retryFuture = harness.listener.retry();
    await tester.pump();

    expect(harness.listener.hasFailed, isFalse);
    expect(harness.listener.canRetry, isFalse);
    expect(harness.state.loadMoreCalls, 2);
    expect(harness.state.isLoadingMore, isTrue);

    await harness.listener.retry();
    harness.controller.jumpTo(maxExtent - 50);
    await tester.pump();
    expect(harness.state.loadMoreCalls, 2);

    gate.complete();
    await retryFuture;
    await _flush(tester);

    expect(harness.state.loadMoreCalls, 2);
    expect(harness.listener.hasFailed, isFalse);
    expect(harness.state.isLoadingMore, isFalse);
    expect(harness.state.driveItems, hasLength(1));
    expect(harness.trackers.startingCalls, 2);
    expect(harness.trackers.settlingCalls, 1);
  });

  testWidgets('a failed retry restores failure without automatic retries',
      (tester) async {
    final harness = await _pumpHarness(tester);
    harness.state.outcome = DrivePaginationOutcome.failed;
    final maxExtent = harness.controller.position.maxScrollExtent;

    harness.controller.jumpTo(maxExtent - 100);
    await _flush(tester);
    expect(harness.state.loadMoreCalls, 1);
    expect(harness.listener.hasFailed, isTrue);

    await harness.listener.retry();
    await _flush(tester);
    expect(harness.state.loadMoreCalls, 2);
    expect(harness.listener.hasFailed, isTrue);
    expect(harness.listener.canRetry, isTrue);

    harness.controller.jumpTo(maxExtent - 200);
    await _flush(tester);
    expect(harness.state.loadMoreCalls, 2);

    harness.state.outcome = DrivePaginationOutcome.loaded;
    harness.state.disableHasMoreAfterCall = 3;
    await harness.listener.retry();
    await _flush(tester);
    expect(harness.state.loadMoreCalls, 3);
    expect(harness.listener.hasFailed, isFalse);
    expect(harness.state.driveItems, hasLength(1));
  });

  testWidgets('retry is unavailable while loading or when no pages remain',
      (tester) async {
    final harness = await _pumpHarness(tester);
    harness.state.outcome = DrivePaginationOutcome.failed;
    final maxExtent = harness.controller.position.maxScrollExtent;

    harness.controller.jumpTo(maxExtent - 100);
    await _flush(tester);
    expect(harness.listener.hasFailed, isTrue);

    harness.state.loadingMoreValue = true;
    expect(harness.listener.canRetry, isFalse);
    await harness.listener.retry();
    expect(harness.state.loadMoreCalls, 1);
    expect(harness.listener.hasFailed, isTrue);

    harness.state.loadingMoreValue = false;
    harness.state.hasMoreValue = false;
    expect(harness.listener.hasFailed, isFalse);
    expect(harness.listener.canRetry, isFalse);
    await harness.listener.retry();
    expect(harness.state.loadMoreCalls, 1);
  });
}
