import 'package:justus/all_imports.dart';

class DriveTimelineGroup {
  final String key;
  final DateTime periodStart;
  final List<DriveItem> items;

  const DriveTimelineGroup({
    required this.key,
    required this.periodStart,
    required this.items,
  });
}

class DriveTimelineProjection {
  final List<DriveTimelineGroup> monthlyGroups;
  final List<DriveTimelineGroup> dailyGroups;

  const DriveTimelineProjection._({
    required this.monthlyGroups,
    required this.dailyGroups,
  });

  factory DriveTimelineProjection.fromItems(List<DriveItem> items) {
    final ordered = _orderedByLocalCreatedAt(items);
    return DriveTimelineProjection._(
      monthlyGroups: _group(ordered, _monthKey, _monthStart),
      dailyGroups: _group(ordered, _dayKey, _dayStart),
    );
  }

  static DateTime localCreatedAt(DriveItem item) =>
      DateTime.parse(item.createdAt).toLocal();

  static String monthKeyFor(DateTime date) => _monthKey(date);

  static String dayKeyFor(DateTime date) => _dayKey(date);
}

class _DatedItem {
  final DriveItem item;
  final DateTime localCreatedAt;
  final int index;

  const _DatedItem(this.item, this.localCreatedAt, this.index);
}

List<_DatedItem> _orderedByLocalCreatedAt(List<DriveItem> items) {
  final dated = <_DatedItem>[
    for (var i = 0; i < items.length; i++)
      _DatedItem(items[i], DriveTimelineProjection.localCreatedAt(items[i]), i),
  ];
  dated.sort((a, b) {
    final byCreated = b.localCreatedAt.compareTo(a.localCreatedAt);
    return byCreated != 0 ? byCreated : a.index.compareTo(b.index);
  });
  return dated;
}

List<DriveTimelineGroup> _group(
  List<_DatedItem> ordered,
  String Function(DateTime) keyOf,
  DateTime Function(DateTime) startOf,
) {
  final itemsByKey = <String, List<DriveItem>>{};
  final startsByKey = <String, DateTime>{};
  for (final dated in ordered) {
    final key = keyOf(dated.localCreatedAt);
    (itemsByKey[key] ??= <DriveItem>[]).add(dated.item);
    startsByKey.putIfAbsent(key, () => startOf(dated.localCreatedAt));
  }
  return <DriveTimelineGroup>[
    for (final entry in itemsByKey.entries)
      DriveTimelineGroup(
        key: entry.key,
        periodStart: startsByKey[entry.key]!,
        items: List<DriveItem>.unmodifiable(entry.value),
      ),
  ];
}

String _monthKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}';

String _dayKey(DateTime date) =>
    '${_monthKey(date)}-${date.day.toString().padLeft(2, '0')}';

DateTime _monthStart(DateTime date) => DateTime(date.year, date.month);

DateTime _dayStart(DateTime date) => DateTime(date.year, date.month, date.day);
