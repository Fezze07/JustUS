import 'package:flutter/foundation.dart';

enum DriveTimelineLevel { months, days, photos }

class DriveTimelineController extends ChangeNotifier {
  DriveTimelineLevel _level = DriveTimelineLevel.days;

  DriveTimelineLevel get level => _level;

  bool zoomIn() {
    final next = switch (_level) {
      DriveTimelineLevel.months => DriveTimelineLevel.days,
      DriveTimelineLevel.days => DriveTimelineLevel.photos,
      DriveTimelineLevel.photos => null,
    };
    if (next == null) return false;
    _level = next;
    notifyListeners();
    return true;
  }

  bool zoomOut() {
    final next = switch (_level) {
      DriveTimelineLevel.months => null,
      DriveTimelineLevel.days => DriveTimelineLevel.months,
      DriveTimelineLevel.photos => DriveTimelineLevel.days,
    };
    if (next == null) return false;
    _level = next;
    notifyListeners();
    return true;
  }
}
