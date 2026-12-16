import 'package:flutter_test/flutter_test.dart';

import 'package:justus/all_imports.dart';

DriveItem _item(
  int id,
  DateTime createdAt, {
  int isFavorite = 0,
}) {
  return DriveItem(
    id: id,
    type: 'image',
    content: 'uploads/$id/original.jpg',
    createdAt: createdAt.toIso8601String(),
    updatedAt: '2026-03-01T00:00:00.000Z',
    isFavorite: isFavorite,
  );
}

DriveTimelineGroupCompletion _completion({
  required DriveTimelineLevel level,
  required List<DriveItem> allItems,
  List<DriveItem>? filteredItems,
  String? selectedDayKey,
  bool hasMore = true,
}) {
  return DriveTimelineGroupCompletion.evaluate(
    level: level,
    filteredProjection:
        DriveTimelineProjection.fromItems(filteredItems ?? allItems),
    allItems: allItems,
    selectedDayKey: selectedDayKey,
    hasMore: hasMore,
  );
}

void main() {
  test('monthly groups stay incomplete while the boundary shares the month',
      () {
    final items = [
      _item(1, DateTime(2026, 3, 20, 12)),
      _item(2, DateTime(2026, 3, 2, 8)),
    ];

    final completion =
        _completion(level: DriveTimelineLevel.months, allItems: items);

    expect(completion.targetKey, '2026-03');
    expect(completion.oldestLoadedKey, '2026-03');
    expect(completion.isComplete, isFalse);
    expect(completion.needsMore, isTrue);
  });

  test(
      'monthly groups complete across an earlier month from an unfiltered item',
      () {
    final filtered = [
      _item(1, DateTime(2026, 3, 20, 12), isFavorite: 1),
      _item(2, DateTime(2026, 3, 2, 8), isFavorite: 1),
    ];
    final all = [
      ...filtered,
      _item(3, DateTime(2026, 2, 28, 23)),
    ];

    final completion = _completion(
      level: DriveTimelineLevel.months,
      allItems: all,
      filteredItems: filtered,
    );

    expect(completion.targetKey, '2026-03');
    expect(completion.oldestLoadedKey, '2026-02');
    expect(completion.isComplete, isTrue);
    expect(completion.needsMore, isFalse);
  });

  test('daily groups stay incomplete while the boundary shares the day', () {
    final items = [
      _item(1, DateTime(2026, 3, 10, 23)),
      _item(2, DateTime(2026, 3, 10, 1)),
    ];

    final completion =
        _completion(level: DriveTimelineLevel.days, allItems: items);

    expect(completion.targetKey, '2026-03-10');
    expect(completion.oldestLoadedKey, '2026-03-10');
    expect(completion.isComplete, isFalse);
  });

  test('daily groups complete when a filtered-out item crosses the day', () {
    final filtered = [
      _item(1, DateTime(2026, 3, 10, 23), isFavorite: 1),
    ];
    final all = [
      ...filtered,
      _item(2, DateTime(2026, 3, 9, 22)),
    ];

    final completion = _completion(
      level: DriveTimelineLevel.days,
      allItems: all,
      filteredItems: filtered,
    );

    expect(completion.targetKey, '2026-03-10');
    expect(completion.oldestLoadedKey, '2026-03-09');
    expect(completion.isComplete, isTrue);
  });

  test('photos groups use the selected day period', () {
    final items = [
      _item(1, DateTime(2026, 3, 10, 23)),
      _item(2, DateTime(2026, 3, 10, 8)),
    ];

    final incomplete = _completion(
      level: DriveTimelineLevel.photos,
      allItems: items,
      selectedDayKey: '2026-03-10',
    );
    final complete = _completion(
      level: DriveTimelineLevel.photos,
      allItems: [
        ...items,
        _item(3, DateTime(2026, 3, 9, 23)),
      ],
      selectedDayKey: '2026-03-10',
    );

    expect(incomplete.targetKey, '2026-03-10');
    expect(incomplete.needsMore, isTrue);
    expect(complete.oldestLoadedKey, '2026-03-09');
    expect(complete.isComplete, isTrue);
  });

  test('photos without a selected day never request more pages', () {
    final items = [_item(1, DateTime(2026, 3, 10, 23))];

    final completion = _completion(
      level: DriveTimelineLevel.photos,
      allItems: items,
    );

    expect(completion.hasTarget, isFalse);
    expect(completion.isComplete, isTrue);
  });

  test('the final available page completes a group without a boundary', () {
    final items = [_item(1, DateTime(2026, 3, 10, 23))];

    final completion = _completion(
      level: DriveTimelineLevel.days,
      allItems: items,
      hasMore: false,
    );

    expect(completion.oldestLoadedKey, '2026-03-10');
    expect(completion.isComplete, isTrue);
  });

  test('multiple temporal boundaries in one page complete the target', () {
    final filtered = [_item(1, DateTime(2026, 3, 10, 23), isFavorite: 1)];
    final all = [
      ...filtered,
      _item(2, DateTime(2026, 3, 9, 23)),
      _item(3, DateTime(2026, 3, 8, 23)),
    ];

    final completion = _completion(
      level: DriveTimelineLevel.days,
      allItems: all,
      filteredItems: filtered,
    );

    expect(completion.targetKey, '2026-03-10');
    expect(completion.oldestLoadedKey, '2026-03-08');
    expect(completion.isComplete, isTrue);
  });

  test('empty filtered projections never request more pages', () {
    final all = [
      _item(1, DateTime(2026, 3, 10, 23)),
      _item(2, DateTime(2026, 3, 9, 23)),
    ];

    final months = _completion(
      level: DriveTimelineLevel.months,
      allItems: all,
      filteredItems: const [],
    );
    final days = _completion(
      level: DriveTimelineLevel.days,
      allItems: all,
      filteredItems: const [],
    );

    expect(months.hasTarget, isFalse);
    expect(months.needsMore, isFalse);
    expect(days.hasTarget, isFalse);
    expect(days.needsMore, isFalse);
  });

  test('reevaluate keeps the captured target while only the boundary moves',
      () {
    final filtered = [_item(1, DateTime(2026, 3, 10, 23))];
    final pageOne = [
      ...filtered,
      _item(2, DateTime(2026, 3, 10, 8)),
    ];
    final pageTwo = [
      ...pageOne,
      _item(3, DateTime(2026, 3, 9, 22)),
    ];

    final captured = _completion(
      level: DriveTimelineLevel.days,
      allItems: pageOne,
      filteredItems: filtered,
    );
    final afterPage = captured.reevaluate(allItems: pageTwo, hasMore: true);

    expect(captured.targetKey, '2026-03-10');
    expect(captured.needsMore, isTrue);
    expect(afterPage.targetKey, '2026-03-10');
    expect(afterPage.oldestLoadedKey, '2026-03-09');
    expect(afterPage.isComplete, isTrue);
  });
}
