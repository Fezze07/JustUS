import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:justus/all_imports.dart';

Future<void> _openPicker(
  WidgetTester tester, {
  required EmojiPickerSheet sheet,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('it'),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                backgroundColor: Colors.transparent,
                isScrollControlled: true,
                builder: (_) => sheet,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('returns the tapped emoji through its callback', (tester) async {
    String? selected;

    await _openPicker(
      tester,
      sheet: EmojiPickerSheet(
        title: 'Scegli',
        recentEmojis: const ['🎉'],
        initialEmoji: '🎉',
        onEmojiSelected: (emoji) {
          selected = emoji;

          return true;
        },
      ),
    );

    expect(find.text('Scegli'), findsOneWidget);
    await tester.tap(find.text('🎉').first);
    await tester.pumpAndSettle();

    expect(selected, '🎉');
    expect(find.text('Scegli'), findsNothing,
        reason: 'an accepted pick closes the sheet');
  });

  testWidgets('a rejected pick keeps the sheet open', (tester) async {
    var calls = 0;

    await _openPicker(
      tester,
      sheet: EmojiPickerSheet(
        title: 'Scegli',
        onEmojiSelected: (_) {
          calls++;

          return false;
        },
      ),
    );

    await tester.tap(find.text('😀').first);
    await tester.pumpAndSettle();

    expect(calls, 1);
    expect(find.text('Scegli'), findsOneWidget,
        reason: 'a rejected pick must not close the sheet');
  });
}
