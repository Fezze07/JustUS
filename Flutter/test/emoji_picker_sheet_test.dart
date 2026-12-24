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

  testWidgets('grid scrolls every emoji above the bottom system inset',
      (tester) async {
    const bottomInset = 48.0;
    const screenHeight = 640.0;
    tester.view.physicalSize = const Size(360, screenHeight);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: bottomInset);
    addTearDown(tester.view.reset);
    String? selected;

    await _openPicker(
      tester,
      sheet: EmojiPickerSheet(
        title: 'Scegli',
        onEmojiSelected: (emoji) {
          selected = emoji;

          return true;
        },
      ),
    );

    final lastEmoji = find.text('🤕');
    await tester.scrollUntilVisible(
      lastEmoji,
      120,
      scrollable: find.descendant(
        of: find.byType(GridView),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester.getBottomLeft(lastEmoji).dy,
      lessThanOrEqualTo(screenHeight - bottomInset),
      reason: 'the last grid row must scroll clear of the navigation bar',
    );
    await tester.tap(lastEmoji);
    await tester.pumpAndSettle();
    expect(selected, '🤕');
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
