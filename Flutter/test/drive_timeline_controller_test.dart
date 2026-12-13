import 'package:flutter_test/flutter_test.dart';

import 'package:justus/all_imports.dart';

void main() {
  test('starts on the days level', () {
    final controller = DriveTimelineController();

    expect(controller.level, DriveTimelineLevel.days);
  });

  test('zooms in one level at a time', () {
    final controller = DriveTimelineController();

    expect(controller.zoomOut(), isTrue);
    expect(controller.level, DriveTimelineLevel.months);

    expect(controller.zoomIn(), isTrue);
    expect(controller.level, DriveTimelineLevel.days);

    expect(controller.zoomIn(), isTrue);
    expect(controller.level, DriveTimelineLevel.photos);
  });

  test('zooms out one level at a time', () {
    final controller = DriveTimelineController();

    expect(controller.zoomIn(), isTrue);
    expect(controller.level, DriveTimelineLevel.photos);

    expect(controller.zoomOut(), isTrue);
    expect(controller.level, DriveTimelineLevel.days);

    expect(controller.zoomOut(), isTrue);
    expect(controller.level, DriveTimelineLevel.months);
  });

  test('blocked transitions stay at the boundary and return false', () {
    final controller = DriveTimelineController();

    expect(controller.zoomOut(), isTrue);
    expect(controller.zoomOut(), isFalse);
    expect(controller.level, DriveTimelineLevel.months);

    expect(controller.zoomIn(), isTrue);
    expect(controller.zoomIn(), isTrue);
    expect(controller.zoomIn(), isFalse);
    expect(controller.level, DriveTimelineLevel.photos);
  });

  test('notifies listeners once per successful transition only', () {
    final controller = DriveTimelineController();
    var notifications = 0;
    controller.addListener(() => notifications++);

    controller.zoomOut();
    expect(notifications, 1);

    controller.zoomIn();
    expect(notifications, 2);

    controller.zoomIn();
    expect(notifications, 3);

    expect(controller.zoomIn(), isFalse);
    expect(notifications, 3);
  });

  test('instances keep independent navigation state', () {
    final first = DriveTimelineController();
    final second = DriveTimelineController();

    first.zoomIn();

    expect(first.level, DriveTimelineLevel.photos);
    expect(second.level, DriveTimelineLevel.days);
  });
}
