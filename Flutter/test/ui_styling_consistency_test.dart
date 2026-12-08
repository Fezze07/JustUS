import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

void main() {
  for (final entry in {
    'light': () => AppTheme.light,
    'dark': () => AppTheme.dark,
  }.entries) {
    final themeName = entry.key;

    testWidgets(
        '[$themeName] Save button has balanced horizontal padding and matches date picker OK style',
        (tester) async {
      final theme = entry.value();
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          locale: const Locale('it'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: LanguageHelper.localizationsDelegates,
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  FilledButton(
                    onPressed: () {},
                    child: Text(context.loc.common_save),
                  ),
                  TextButton(
                    onPressed: () {
                      showDatePicker(
                        context: context,
                        initialDate: DateTime(2024, 6, 15),
                        firstDate: DateTime(1900),
                        lastDate: DateTime(2030),
                      );
                    },
                    child: const Text('Open Picker'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final saveSize = tester.getSize(find.byType(FilledButton));
      expect(
        saveSize.width,
        greaterThan(saveSize.height),
        reason: 'Save button should be wider than tall ($saveSize)',
      );

      final filledStyle = theme.filledButtonTheme.style!;
      final confirmStyle = theme.datePickerTheme.confirmButtonStyle!;
      expect(
        confirmStyle.backgroundColor?.resolve({}),
        filledStyle.backgroundColor?.resolve({}),
      );
      expect(
        confirmStyle.foregroundColor?.resolve({}),
        filledStyle.foregroundColor?.resolve({}),
      );
      expect(confirmStyle.shape?.resolve({}), filledStyle.shape?.resolve({}));
      expect(
        confirmStyle.padding?.resolve({}),
        const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.sm,
        ),
      );
      expect(
        confirmStyle.minimumSize?.resolve({}),
        const Size(0, 40),
      );

      await tester.tap(find.text('Open Picker'));
      await tester.pumpAndSettle();

      expect(find.byType(DatePickerDialog), findsOneWidget);
      final okFinder = find.text('OK');
      expect(okFinder, findsOneWidget);
      final okRect = tester.getRect(
        find.ancestor(of: okFinder, matching: find.byType(Material)).first,
      );
      final dialogRect = tester.getRect(find.byType(DatePickerDialog));
      expect(okRect.height, 40);
      expect(okRect.width, greaterThan(okRect.height));
      expect(
        dialogRect.bottom - okRect.bottom,
        greaterThanOrEqualTo(6),
        reason: 'OK button needs bottom clearance inside rounded dialog',
      );
    });
  }

  test('homeOnSurfaceVariant has higher contrast than homeOutlineVariant', () {
    expect(
      AppPalette.light.homeOnSurfaceVariant.computeLuminance(),
      lessThan(AppPalette.light.homeOutlineVariant.computeLuminance()),
    );
    expect(
      AppPalette.dark.homeOnSurfaceVariant.computeLuminance(),
      greaterThan(AppPalette.dark.homeOutlineVariant.computeLuminance()),
    );
  });
}
