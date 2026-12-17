import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:justus/all_imports.dart';

class _StubDriveRepository extends DriveRepository {}

class _TestDriveState extends DriveState {
  _TestDriveState() : super(repository: _StubDriveRepository());

  bool hasMoreValue = true;
  bool loadingMoreValue = false;
  bool appendItemOnLoad = true;
  DrivePaginationOutcome outcomeToReturn = DrivePaginationOutcome.loaded;
  Completer<void>? loadGate;
  int? disableHasMoreAfterCall;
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
    if (appendItemOnLoad) {
      items.add(_item(1000 + loadMoreCalls));
    }
    if (disableHasMoreAfterCall == loadMoreCalls) {
      hasMoreValue = false;
    }
    loadingMoreValue = false;
    return outcomeToReturn;
  }
}

DriveItem _item(int id) {
  return DriveItem(
    id: id,
    type: 'image',
    content: 'uploads/$id/original.jpg',
    createdAt:
        DateTime.utc(2026, 3, 15).add(Duration(minutes: id)).toIso8601String(),
    updatedAt: '2026-01-01T00:00:00.000Z',
    isFavorite: 0,
  );
}

class _Harness {
  _Harness({
    required this.controller,
    required this.state,
    required this.listener,
    required this.setMounted,
  });

  final ScrollController controller;
  final _TestDriveState state;
  final DriveTimelinePaginationListener listener;
  final void Function(bool value) setMounted;
}

Future<_Harness> _pumpHarness(
  WidgetTester tester, {
  bool hasMore = true,
  bool isLoadingMore = false,
  double threshold = DriveTimelinePaginationListener.defaultThreshold,
  int itemCount = 80,
  bool Function()? shouldContinueAfterPage,
}) async {
  final controller = ScrollController();
  final state = _TestDriveState()
    ..hasMoreValue = hasMore
    ..loadingMoreValue = isLoadingMore;
  var mounted = true;
  final listener = DriveTimelinePaginationListener(
    scrollController: controller,
    state: state,
    isMounted: () => mounted,
    threshold: threshold,
    shouldContinueAfterPage: shouldContinueAfterPage,
  );

  addTearDown(() async {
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
          itemCount: itemCount,
          itemBuilder: (_, index) => Text('item $index'),
        ),
      ),
    ),
  );

  return _Harness(
    controller: controller,
    state: state,
    listener: listener,
    setMounted: (value) => mounted = value,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the default remaining-extent threshold is 600 pixels', () {
    expect(DriveTimelinePaginationListener.defaultThreshold, 600);
  });

  testWidgets('pagination triggers inside the remaining-extent threshold',
      (tester) async {
    final harness = await _pumpHarness(tester);
    final maxExtent = harness.controller.position.maxScrollExtent;

    harness.controller.jumpTo(maxExtent - 599);
    await tester.pump();

    expect(harness.state.loadMoreCalls, 1);
  });

  testWidgets('pagination does not trigger outside the threshold',
      (tester) async {
    final harness = await _pumpHarness(tester);
    final maxExtent = harness.controller.position.maxScrollExtent;

    harness.controller.jumpTo(maxExtent - 600);
    await tester.pump();

    expect(harness.state.loadMoreCalls, 0);
  });

  testWidgets('no request occurs when hasMore is false', (tester) async {
    final harness = await _pumpHarness(tester, hasMore: false);
    final maxExtent = harness.controller.position.maxScrollExtent;

    harness.controller.jumpTo(maxExtent - 100);
    await tester.pump();

    expect(harness.state.loadMoreCalls, 0);
  });

  testWidgets('no duplicate request occurs while isLoadingMore is true',
      (tester) async {
    final harness = await _pumpHarness(tester, isLoadingMore: true);
    final maxExtent = harness.controller.position.maxScrollExtent;

    harness.controller.jumpTo(maxExtent - 100);
    await tester.pump();

    expect(harness.state.loadMoreCalls, 0);
  });

  testWidgets(
      'multiple scroll notifications during one request produce one request',
      (tester) async {
    final harness = await _pumpHarness(tester);
    final gate = Completer<void>();
    harness.state.loadGate = gate;
    final maxExtent = harness.controller.position.maxScrollExtent;

    harness.controller.jumpTo(maxExtent - 500);
    await tester.pump();
    expect(harness.state.loadMoreCalls, 1);
    expect(harness.state.isLoadingMore, isTrue);

    harness.controller.jumpTo(maxExtent - 400);
    harness.controller.jumpTo(maxExtent - 300);
    harness.controller.jumpTo(maxExtent - 100);
    await tester.pump();

    expect(harness.state.loadMoreCalls, 1);

    gate.complete();
    await tester.pump();

    expect(harness.state.loadMoreCalls, 1);
  });

  testWidgets('the listener can request another page after completion',
      (tester) async {
    final harness = await _pumpHarness(tester);
    harness.state.appendItemOnLoad = false;
    final gate = Completer<void>();
    harness.state.loadGate = gate;
    final maxExtent = harness.controller.position.maxScrollExtent;

    harness.controller.jumpTo(maxExtent - 300);
    await tester.pump();
    expect(harness.state.loadMoreCalls, 1);

    gate.complete();
    await tester.pump();
    expect(harness.state.isLoadingMore, isFalse);

    harness.state.loadGate = null;
    harness.controller.jumpTo(maxExtent - 200);
    await tester.pump();

    expect(harness.state.loadMoreCalls, 2);
  });

  testWidgets('reevaluateAfterLayout loads underfilled content without scroll',
      (tester) async {
    final harness = await _pumpHarness(tester, itemCount: 5);
    harness.state.disableHasMoreAfterCall = 1;

    expect(harness.state.loadMoreCalls, 0);
    harness.listener.reevaluateAfterLayout();
    await tester.pump();
    await tester.pump();

    expect(harness.state.loadMoreCalls, 1);
  });

  testWidgets(
      'successful pages keep reevaluating without layout growth until hasMore is false',
      (tester) async {
    final harness = await _pumpHarness(tester);
    harness.state.disableHasMoreAfterCall = 3;
    final maxExtent = harness.controller.position.maxScrollExtent;

    harness.controller.jumpTo(maxExtent - 100);
    for (var index = 0; index < 12; index++) {
      await tester.pump();
    }

    expect(harness.controller.position.maxScrollExtent, maxExtent);
    expect(harness.state.loadMoreCalls, 3);
    expect(harness.state.hasMore, isFalse);
  });

  testWidgets('reevaluateAfterLayout respects the remaining-extent threshold',
      (tester) async {
    final harness = await _pumpHarness(tester);

    harness.listener.reevaluateAfterLayout();
    await tester.pump();
    await tester.pump();

    expect(harness.state.loadMoreCalls, 0);
  });

  testWidgets('shouldContinueAfterPage false stops automatic post-page loading',
      (tester) async {
    var continueAfterPage = false;
    final harness = await _pumpHarness(
      tester,
      itemCount: 5,
      shouldContinueAfterPage: () => continueAfterPage,
    );
    harness.state.disableHasMoreAfterCall = 2;

    harness.listener.reevaluateAfterLayout();
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(harness.state.loadMoreCalls, 1);
    expect(harness.state.hasMore, isTrue);

    continueAfterPage = true;
    harness.listener.reevaluateAfterLayout();
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(harness.state.loadMoreCalls, 2);
    expect(harness.state.hasMore, isFalse);
  });

  testWidgets(
      'multiple reevaluateAfterLayout calls during one request produce one request',
      (tester) async {
    final harness = await _pumpHarness(tester, itemCount: 5);
    harness.state.disableHasMoreAfterCall = 1;
    final gate = Completer<void>();
    harness.state.loadGate = gate;

    harness.listener.reevaluateAfterLayout();
    harness.listener.reevaluateAfterLayout();
    harness.listener.reevaluateAfterLayout();
    await tester.pump();
    await tester.pump();

    expect(harness.state.loadMoreCalls, 1);

    gate.complete();
    await tester.pump();
    await tester.pump();

    expect(harness.state.loadMoreCalls, 1);
  });

  testWidgets('a disposed listener cancels a pending reevaluation',
      (tester) async {
    final harness = await _pumpHarness(tester, itemCount: 5);

    harness.listener.reevaluateAfterLayout();
    harness.listener.dispose();
    await tester.pump();
    await tester.pump();

    expect(harness.state.loadMoreCalls, 0);
  });

  testWidgets('reevaluateAfterLayout does not automatically retry a failure',
      (tester) async {
    final harness = await _pumpHarness(tester, itemCount: 5);
    harness.state.appendItemOnLoad = false;
    harness.state.outcomeToReturn = DrivePaginationOutcome.failed;

    harness.listener.reevaluateAfterLayout();
    await tester.pump();
    await tester.pump();

    expect(harness.state.loadMoreCalls, 1);
    expect(harness.listener.hasFailed, isTrue);

    harness.listener.reevaluateAfterLayout();
    await tester.pump();
    await tester.pump();

    expect(harness.state.loadMoreCalls, 1);
  });

  testWidgets('the listener detaches safely when disposed', (tester) async {
    final harness = await _pumpHarness(tester);
    final maxExtent = harness.controller.position.maxScrollExtent;

    harness.listener.dispose();
    harness.controller.jumpTo(maxExtent - 100);
    await tester.pump();

    expect(harness.state.loadMoreCalls, 0);

    harness.listener.dispose();
    harness.controller.jumpTo(maxExtent - 50);
    await tester.pump();

    expect(harness.state.loadMoreCalls, 0);
  });

  testWidgets('an unmounted widget cannot initiate pagination', (tester) async {
    final harness = await _pumpHarness(tester);
    final maxExtent = harness.controller.position.maxScrollExtent;

    harness.setMounted(false);
    harness.controller.jumpTo(maxExtent - 100);
    await tester.pump();

    expect(harness.state.loadMoreCalls, 0);
  });

  testWidgets('a failed page does not schedule an automatic retry loop',
      (tester) async {
    final harness = await _pumpHarness(tester);
    harness.state.appendItemOnLoad = false;
    final maxExtent = harness.controller.position.maxScrollExtent;

    harness.controller.jumpTo(maxExtent - 100);
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(harness.state.loadMoreCalls, 1);
  });
}
