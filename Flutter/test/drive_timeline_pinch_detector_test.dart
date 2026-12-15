import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:justus/all_imports.dart';

class _Calls {
  int zoomIn = 0;
  int zoomOut = 0;
}

int _nextPointer = 1;

Future<_Calls> _pumpDetector(
  WidgetTester tester, {
  double scaleThreshold = DriveTimelinePinchDetector.defaultScaleThreshold,
  VoidCallback? onZoomIn,
  VoidCallback? onZoomOut,
}) async {
  final calls = _Calls();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DriveTimelinePinchDetector(
          scaleThreshold: scaleThreshold,
          onZoomIn: () {
            calls.zoomIn++;
            onZoomIn?.call();
          },
          onZoomOut: () {
            calls.zoomOut++;
            onZoomOut?.call();
          },
          child: const SizedBox.expand(),
        ),
      ),
    ),
  );
  return calls;
}

Future<({TestGesture first, TestGesture second})> _downTwo(
  WidgetTester tester, {
  required double halfDistance,
}) async {
  final center = tester.getCenter(find.byType(DriveTimelinePinchDetector));
  final first = await tester.createGesture(pointer: _nextPointer++);
  final second = await tester.createGesture(pointer: _nextPointer++);
  await first.down(center - Offset(halfDistance, 0));
  await second.down(center + Offset(halfDistance, 0));
  return (first: first, second: second);
}

Future<void> _moveToDistance(
  WidgetTester tester,
  ({TestGesture first, TestGesture second}) pointers,
  double halfDistance,
) async {
  final center = tester.getCenter(find.byType(DriveTimelinePinchDetector));
  await pointers.first.moveTo(center - Offset(halfDistance, 0));
  await pointers.second.moveTo(center + Offset(halfDistance, 0));
  await tester.pump();
}

Future<void> _release(
  WidgetTester tester,
  ({TestGesture first, TestGesture second}) pointers,
) async {
  await pointers.first.up();
  await pointers.second.up();
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    _nextPointer = 1;
  });

  testWidgets('requests zoomIn and zoomOut once for each gesture direction',
      (tester) async {
    final calls = await _pumpDetector(tester);

    final zoomIn = await _downTwo(tester, halfDistance: 100);
    await _moveToDistance(tester, zoomIn, 170);
    expect(calls.zoomIn, 1);
    expect(calls.zoomOut, 0);
    await _release(tester, zoomIn);

    final zoomOut = await _downTwo(tester, halfDistance: 170);
    await _moveToDistance(tester, zoomOut, 70);
    expect(calls.zoomIn, 1);
    expect(calls.zoomOut, 1);
    await _release(tester, zoomOut);
  });

  testWidgets('ignores pinch changes below the scale threshold',
      (tester) async {
    final calls = await _pumpDetector(tester);

    final apart = await _downTwo(tester, halfDistance: 100);
    await _moveToDistance(tester, apart, 110);
    expect(calls.zoomIn, 0);
    expect(calls.zoomOut, 0);
    await _release(tester, apart);

    final together = await _downTwo(tester, halfDistance: 100);
    await _moveToDistance(tester, together, 90);
    expect(calls.zoomIn, 0);
    expect(calls.zoomOut, 0);
    await _release(tester, together);
  });

  testWidgets('honors a custom scale threshold', (tester) async {
    final calls = await _pumpDetector(tester, scaleThreshold: 0.5);

    final below = await _downTwo(tester, halfDistance: 100);
    await _moveToDistance(tester, below, 140);
    expect(calls.zoomIn, 0);
    await _release(tester, below);

    final above = await _downTwo(tester, halfDistance: 100);
    await _moveToDistance(tester, above, 160);
    expect(calls.zoomIn, 1);
    expect(calls.zoomOut, 0);
    await _release(tester, above);
  });

  testWidgets('continuous scale changes do not trigger duplicate callbacks',
      (tester) async {
    final calls = await _pumpDetector(tester);

    final pointers = await _downTwo(tester, halfDistance: 100);
    await _moveToDistance(tester, pointers, 160);
    expect(calls.zoomIn, 1);

    await _moveToDistance(tester, pointers, 220);
    await _moveToDistance(tester, pointers, 60);
    await _moveToDistance(tester, pointers, 240);
    expect(calls.zoomIn, 1);
    expect(calls.zoomOut, 0);
    await _release(tester, pointers);
  });

  testWidgets('resets recognition after all pointers are released',
      (tester) async {
    final calls = await _pumpDetector(tester);

    final first = await _downTwo(tester, halfDistance: 100);
    await _moveToDistance(tester, first, 160);
    expect(calls.zoomIn, 1);
    await _release(tester, first);

    final second = await _downTwo(tester, halfDistance: 100);
    await _moveToDistance(tester, second, 40);
    expect(calls.zoomIn, 1);
    expect(calls.zoomOut, 1);
    await _release(tester, second);
  });

  testWidgets('resets recognition after pointer cancellation', (tester) async {
    final calls = await _pumpDetector(tester);

    final cancelled = await _downTwo(tester, halfDistance: 100);
    await _moveToDistance(tester, cancelled, 160);
    expect(calls.zoomIn, 1);
    await cancelled.first.cancel();
    await cancelled.second.cancel();
    await tester.pump();

    final next = await _downTwo(tester, halfDistance: 100);
    await _moveToDistance(tester, next, 40);
    expect(calls.zoomIn, 1);
    expect(calls.zoomOut, 1);
    await _release(tester, next);
  });

  testWidgets('single-pointer gestures never request navigation',
      (tester) async {
    final calls = await _pumpDetector(tester);
    final center = tester.getCenter(find.byType(DriveTimelinePinchDetector));
    final gesture = await tester.createGesture(pointer: _nextPointer++);

    await gesture.down(center);
    await gesture.moveTo(center + const Offset(220, 0));
    await tester.pump();
    await gesture.moveTo(center - const Offset(220, 120));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(calls.zoomIn, 0);
    expect(calls.zoomOut, 0);
  });

  testWidgets('navigation boundaries keep the level while requesting once',
      (tester) async {
    final controller = DriveTimelineController();
    addTearDown(controller.dispose);
    final levels = <DriveTimelineLevel>[];
    controller.addListener(() => levels.add(controller.level));

    final calls = await _pumpDetector(
      tester,
      onZoomIn: controller.zoomIn,
      onZoomOut: controller.zoomOut,
    );

    Future<void> pinchIn() async {
      final pointers = await _downTwo(tester, halfDistance: 100);
      await _moveToDistance(tester, pointers, 170);
      await _release(tester, pointers);
    }

    Future<void> pinchOut() async {
      final pointers = await _downTwo(tester, halfDistance: 170);
      await _moveToDistance(tester, pointers, 70);
      await _release(tester, pointers);
    }

    await pinchIn();
    expect(controller.level, DriveTimelineLevel.photos);
    await pinchOut();
    expect(controller.level, DriveTimelineLevel.days);
    await pinchOut();
    expect(controller.level, DriveTimelineLevel.months);

    await pinchOut();
    expect(controller.level, DriveTimelineLevel.months);

    await pinchIn();
    expect(controller.level, DriveTimelineLevel.days);
    await pinchIn();
    expect(controller.level, DriveTimelineLevel.photos);
    await pinchIn();
    expect(controller.level, DriveTimelineLevel.photos);

    expect(levels, [
      DriveTimelineLevel.photos,
      DriveTimelineLevel.days,
      DriveTimelineLevel.months,
      DriveTimelineLevel.days,
      DriveTimelineLevel.photos,
    ]);
    expect(calls.zoomIn, 4);
    expect(calls.zoomOut, 3);
  });
}
