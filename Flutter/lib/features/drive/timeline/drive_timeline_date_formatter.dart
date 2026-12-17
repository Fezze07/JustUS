import 'package:intl/intl.dart';

class DriveTimelineDateFormatter {
  const DriveTimelineDateFormatter._();

  static String formatMonth(DateTime date, String locale) =>
      DateFormat.yMMMM(locale).format(date);

  static String formatDay(DateTime date, String locale) =>
      DateFormat.yMMMMEEEEd(locale).format(date);
}
