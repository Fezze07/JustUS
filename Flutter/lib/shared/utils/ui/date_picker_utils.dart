import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

Future<DateTime?> showThemedDatePicker(
  BuildContext context, {
  required DateTime initialDate,
  required DateTime firstDate,
  required DateTime lastDate,
}) {
  return showDatePicker(
    context: context,
    initialDate: initialDate,
    firstDate: firstDate,
    lastDate: lastDate,
    builder: (context, child) {
      return Theme(
        data: Theme.of(context).copyWith(
          colorScheme: Theme.of(context).colorScheme.copyWith(
            primary: context.palette.accentPurple,
            onPrimary: context.palette.onPrimary,
            surface: context.palette.surface,
          ),
        ),
        child: child!,
      );
    },
  );
}
