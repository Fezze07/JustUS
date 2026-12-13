import 'package:flutter_test/flutter_test.dart';

import 'package:justus/all_imports.dart';

DriveItem _item(int id, String createdAt) => DriveItem(
      id: id,
      type: 'image',
      content: 'uploads/1/$id.jpg',
      originalName: 'photo-$id.jpg',
      createdAt: createdAt,
      updatedAt: createdAt,
      isFavorite: 0,
    );

String _utc(int year, int month, int day, [int hour = 12]) =>
    DateTime.utc(year, month, day, hour).toIso8601String();

String _localAsUtc(DateTime local) => local.toUtc().toIso8601String();

List<int> _ids(Iterable<DriveItem> items) =>
    items.map((item) => item.id).toList();

void main() {
  test('groups monthly projections by local calendar month', () {
    final january = _item(1, _utc(2026, 1, 15));
    final february = _item(2, _utc(2026, 2, 10));
    final laterJanuary = _item(3, _utc(2026, 1, 20));

    final projection =
        DriveTimelineProjection.fromItems([january, february, laterJanuary]);

    expect(
      projection.monthlyGroups.map((group) => group.key),
      ['2026-02', '2026-01'],
    );
    expect(_ids(projection.monthlyGroups[0].items), [2]);
    expect(_ids(projection.monthlyGroups[1].items), [3, 1]);
    expect(projection.monthlyGroups[1].periodStart, DateTime(2026));
  });

  test('groups daily projections by local calendar day', () {
    final morning = _item(1, _utc(2026, 3, 5, 8));
    final otherDay = _item(2, _utc(2026, 3, 7, 9));
    final evening = _item(3, _utc(2026, 3, 5, 18));

    final projection =
        DriveTimelineProjection.fromItems([morning, otherDay, evening]);

    expect(
      projection.dailyGroups.map((group) => group.key),
      ['2026-03-07', '2026-03-05'],
    );
    expect(_ids(projection.dailyGroups[0].items), [2]);
    expect(_ids(projection.dailyGroups[1].items), [3, 1]);
    expect(projection.dailyGroups[1].periodStart, DateTime(2026, 3, 5));
  });

  test('uses zero-padded stable period keys', () {
    final january = _item(1, _utc(2026, 1, 5));
    final february = _item(2, _utc(2026, 2, 9));

    final projection = DriveTimelineProjection.fromItems([january, february]);

    expect(
      projection.monthlyGroups.map((group) => group.key),
      ['2026-02', '2026-01'],
    );
    expect(
      projection.dailyGroups.map((group) => group.key),
      ['2026-02-09', '2026-01-05'],
    );
  });

  test('uses the local month at the start of a calendar month', () {
    final local = DateTime(2026, 6, 1, 0, 30);

    final projection =
        DriveTimelineProjection.fromItems([_item(1, _localAsUtc(local))]);

    expect(projection.monthlyGroups.single.key, '2026-06');
    expect(projection.dailyGroups.single.key, '2026-06-01');
  });

  test('uses the local month at the end of a calendar month', () {
    final local = DateTime(2026, 6, 30, 23, 30);

    final projection =
        DriveTimelineProjection.fromItems([_item(1, _localAsUtc(local))]);

    expect(projection.monthlyGroups.single.key, '2026-06');
    expect(projection.dailyGroups.single.key, '2026-06-30');
  });

  test('orders groups and items newest first, preserving ties', () {
    final firstTie = _item(10, _utc(2026, 5, 1, 10));
    final secondTie = _item(11, _utc(2026, 5, 1, 10));
    final newest = _item(12, _utc(2026, 5, 1, 11));
    final previousMonth = _item(13, _utc(2026, 4, 1, 10));

    final projection = DriveTimelineProjection.fromItems(
      [firstTie, secondTie, newest, previousMonth],
    );

    expect(
      projection.monthlyGroups.map((group) => group.key),
      ['2026-05', '2026-04'],
    );
    expect(_ids(projection.monthlyGroups[0].items), [12, 10, 11]);
  });

  test('includes every input item exactly once in both projections', () {
    final items = [
      _item(1, _utc(2026, 1, 5, 8)),
      _item(2, _utc(2026, 1, 5, 9)),
      _item(3, _utc(2026, 2, 10, 10)),
      _item(4, _utc(2026, 2, 20, 11)),
      _item(5, _utc(2026, 3, 1, 11)),
    ];

    final projection = DriveTimelineProjection.fromItems(items);
    final expected = _ids(items)..sort();

    final monthlyIds = _ids(projection.monthlyGroups.expand((g) => g.items))
      ..sort();
    final dailyIds = _ids(projection.dailyGroups.expand((g) => g.items))
      ..sort();

    expect(monthlyIds, expected);
    expect(dailyIds, expected);
  });

  test('preserves the original DriveItem instances', () {
    final item = _item(1, _utc(2026, 1, 5));

    final projection = DriveTimelineProjection.fromItems([item]);

    expect(
        identical(projection.monthlyGroups.single.items.single, item), isTrue);
    expect(identical(projection.dailyGroups.single.items.single, item), isTrue);
    expect(projection.monthlyGroups.single.items.single.content, item.content);
    expect(projection.monthlyGroups.single.items.single.originalName,
        item.originalName);
  });

  test('produces no groups for empty input', () {
    final projection = DriveTimelineProjection.fromItems([]);

    expect(projection.monthlyGroups, isEmpty);
    expect(projection.dailyGroups, isEmpty);
  });
}
