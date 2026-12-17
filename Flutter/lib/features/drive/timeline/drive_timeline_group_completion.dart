import 'package:justus/all_imports.dart';

class DriveTimelineGroupCompletion {
  const DriveTimelineGroupCompletion._({
    required this.level,
    required this.navigationRevision,
    required this.targetKey,
    required this.oldestLoadedKey,
    required this.hasMore,
  });

  final DriveTimelineLevel level;
  final int navigationRevision;
  final String? targetKey;
  final String? oldestLoadedKey;
  final bool hasMore;

  bool get hasTarget => targetKey != null;

  bool get isComplete {
    final target = targetKey;
    if (target == null) return true;
    if (!hasMore) return true;

    final oldest = oldestLoadedKey;
    return oldest != null && oldest.compareTo(target) < 0;
  }

  bool get needsMore => !isComplete;

  bool matchesNavigation(DriveTimelineLevel level, int navigationRevision) =>
      this.level == level && this.navigationRevision == navigationRevision;

  static DriveTimelineGroupCompletion evaluate({
    required DriveTimelineLevel level,
    required DriveTimelineProjection filteredProjection,
    required List<DriveItem> allItems,
    required String? selectedDayKey,
    required bool hasMore,
    int navigationRevision = 0,
  }) {
    final targetKey = switch (level) {
      DriveTimelineLevel.months => filteredProjection.monthlyGroups.isEmpty
          ? null
          : filteredProjection.monthlyGroups.last.key,
      DriveTimelineLevel.days => filteredProjection.dailyGroups.isEmpty
          ? null
          : filteredProjection.dailyGroups.last.key,
      DriveTimelineLevel.photos => selectedDayKey,
    };

    return DriveTimelineGroupCompletion._(
      level: level,
      navigationRevision: navigationRevision,
      targetKey: targetKey,
      oldestLoadedKey: _oldestLoadedKey(level, allItems),
      hasMore: hasMore,
    );
  }

  DriveTimelineGroupCompletion reevaluate({
    required List<DriveItem> allItems,
    required bool hasMore,
  }) {
    return DriveTimelineGroupCompletion._(
      level: level,
      navigationRevision: navigationRevision,
      targetKey: targetKey,
      oldestLoadedKey: _oldestLoadedKey(level, allItems),
      hasMore: hasMore,
    );
  }

  DriveTimelineGroupCompletion reevaluateLatest({
    required DriveTimelineLevel level,
    required int navigationRevision,
    required DriveTimelineProjection filteredProjection,
    required List<DriveItem> allItems,
    required String? selectedDayKey,
    required bool hasMore,
  }) {
    if (matchesNavigation(level, navigationRevision)) {
      return reevaluate(allItems: allItems, hasMore: hasMore);
    }

    return evaluate(
      level: level,
      navigationRevision: navigationRevision,
      filteredProjection: filteredProjection,
      allItems: allItems,
      selectedDayKey: selectedDayKey,
      hasMore: hasMore,
    );
  }

  static String? _oldestLoadedKey(
    DriveTimelineLevel level,
    List<DriveItem> items,
  ) {
    DateTime? oldest;
    for (final item in items) {
      final createdAt = DriveTimelineProjection.localCreatedAt(item);
      if (oldest == null || createdAt.isBefore(oldest)) {
        oldest = createdAt;
      }
    }
    if (oldest == null) return null;

    return switch (level) {
      DriveTimelineLevel.months => DriveTimelineProjection.monthKeyFor(oldest),
      DriveTimelineLevel.days ||
      DriveTimelineLevel.photos =>
        DriveTimelineProjection.dayKeyFor(oldest),
    };
  }
}
