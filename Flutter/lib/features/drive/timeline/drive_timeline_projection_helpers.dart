import 'package:justus/all_imports.dart';

String driveCollectionSignature(List<DriveItem> items) {
  final buffer = StringBuffer();
  for (final item in items) {
    buffer
      ..write(item.id)
      ..write('|')
      ..write(item.type)
      ..write('|')
      ..write(item.content)
      ..write('|')
      ..write(item.createdAt)
      ..write('|')
      ..write(item.updatedAt)
      ..write('|')
      ..write(item.isFavorite)
      ..write(';');
  }
  return buffer.toString();
}

DriveTimelineProjection filteredDriveProjection(
  DriveState state,
  DriveFilter filter,
) {
  final items = state.driveItems.where(filter.matches).toList(growable: false);
  return DriveTimelineProjection.fromItems(items);
}

DriveTimelineGroupCompletion latestDriveGroupCompletion({
  required DriveState state,
  required DriveTimelineContextManager contextManager,
  required DriveTimelineLevel level,
  required int navigationRevision,
  required DriveFilter filter,
  DriveTimelineGroupCompletion? previous,
}) {
  final filteredItems = state.driveItems
      .where(filter.matches)
      .toList(growable: false);
  final projection = DriveTimelineProjection.fromItems(filteredItems);
  final selectedDayKey = level == DriveTimelineLevel.photos
      ? contextManager.dayGroupFor(projection.dailyGroups)?.key
      : null;

  if (previous != null) {
    return previous.reevaluateLatest(
      level: level,
      navigationRevision: navigationRevision,
      filteredProjection: projection,
      allItems: state.driveItems,
      selectedDayKey: selectedDayKey,
      hasMore: state.hasMore,
    );
  }

  return DriveTimelineGroupCompletion.evaluate(
    level: level,
    navigationRevision: navigationRevision,
    filteredProjection: projection,
    allItems: state.driveItems,
    selectedDayKey: selectedDayKey,
    hasMore: state.hasMore,
  );
}

bool shouldContinueAutomaticPagination({
  required DriveState state,
  required DriveTimelineContextManager contextManager,
  required DriveTimelineLevel level,
  required DriveFilter filter,
}) {
  if (level != DriveTimelineLevel.photos) return true;
  final projection = filteredDriveProjection(state, filter);
  final day = contextManager.dayGroupFor(projection.dailyGroups);
  if (day == null) return true;
  final completion = DriveTimelineGroupCompletion.evaluate(
    level: DriveTimelineLevel.photos,
    filteredProjection: projection,
    allItems: state.driveItems,
    selectedDayKey: day.key,
    hasMore: state.hasMore,
  );
  return !completion.isComplete;
}

extension DriveTimelineScreenCoordinatorCompletion
    on DriveTimelineScreenCoordinator {
  DriveTimelineGroupCompletion latestGroupCompletion([
    DriveTimelineGroupCompletion? previous,
  ]) {
    return latestDriveGroupCompletion(
      state: driveState,
      contextManager: contextManager,
      level: timelineController.level,
      navigationRevision: timelineController.navigationRevision,
      filter: filter,
      previous: previous,
    );
  }
}

List<int> orderedDriveItemIds({
  required DriveState state,
  required DriveTimelineContextManager contextManager,
  required DriveTimelineLevel level,
  required DriveFilter filter,
}) {
  final items = state.driveItems.where(filter.matches).toList(growable: false);
  final projection = DriveTimelineProjection.fromItems(items);

  if (level == DriveTimelineLevel.photos) {
    final day = contextManager.dayGroupFor(projection.dailyGroups);
    if (day == null) return const <int>[];
    return <int>[for (final item in day.items) item.id];
  }

  return <int>[
    for (final group in projection.dailyGroups)
      for (final item in group.items) item.id,
  ];
}
