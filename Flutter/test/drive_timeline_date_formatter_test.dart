import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:justus/all_imports.dart';

void main() {
  setUpAll(() => initializeDateFormatting());

  test('formats monthly headings in Italian and English', () {
    final date = DateTime(2026, 3);

    expect(
      DriveTimelineDateFormatter.formatMonth(date, 'en'),
      'March 2026',
    );
    expect(
      DriveTimelineDateFormatter.formatMonth(date, 'it'),
      'marzo 2026',
    );
  });

  test('formats daily headings with the localized weekday', () {
    final date = DateTime(2026, 3, 5);

    expect(
      DriveTimelineDateFormatter.formatDay(date, 'en'),
      'Thursday, March 5, 2026',
    );
    expect(
      DriveTimelineDateFormatter.formatDay(date, 'it'),
      'giovedì 5 marzo 2026',
    );
  });

  test('includes the year in both monthly and daily labels', () {
    final date = DateTime(2026, 3, 5);

    expect(
      DriveTimelineDateFormatter.formatMonth(date, 'en'),
      contains('2026'),
    );
    expect(
      DriveTimelineDateFormatter.formatDay(date, 'en'),
      contains('2026'),
    );
    expect(
      DriveTimelineDateFormatter.formatMonth(date, 'it'),
      contains('2026'),
    );
    expect(
      DriveTimelineDateFormatter.formatDay(date, 'it'),
      contains('2026'),
    );
  });

  test('locale changes produce the localized output', () {
    final date = DateTime(2026, 3, 5);

    expect(
      DriveTimelineDateFormatter.formatMonth(date, 'en'),
      isNot(DriveTimelineDateFormatter.formatMonth(date, 'it')),
    );
    expect(
      DriveTimelineDateFormatter.formatDay(date, 'en'),
      isNot(DriveTimelineDateFormatter.formatDay(date, 'it')),
    );
  });

  test('formats the supplied local date without changing it', () {
    final date = DateTime(2026, 3, 5, 23, 45);

    expect(
      DriveTimelineDateFormatter.formatMonth(date, 'en'),
      'March 2026',
    );
    expect(
      DriveTimelineDateFormatter.formatDay(date, 'en'),
      'Thursday, March 5, 2026',
    );
    expect(date, DateTime(2026, 3, 5, 23, 45));
  });
}
