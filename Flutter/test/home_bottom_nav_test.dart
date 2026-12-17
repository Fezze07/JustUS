import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:justus/all_imports.dart';

Future<void> _pumpNav(
  WidgetTester tester, {
  required ThemeData theme,
  int currentIndex = 0,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: Scaffold(
        body: HomeBottomNav(
          currentIndex: currentIndex,
          onIndexChanged: (_) {},
        ),
      ),
    ),
  );
  await tester.pump();
}

Container _navSurface(WidgetTester tester) => tester.widget<Container>(
      find
          .descendant(
            of: find.byType(HomeBottomNav),
            matching: find.byType(Container),
          )
          .first,
    );

Container _homeButton(WidgetTester tester) => tester.widget<Container>(
      find
          .ancestor(
            of: find.byIcon(Icons.home_filled),
            matching: find.byType(Container),
          )
          .first,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (name, theme) in [
    ('dark', AppTheme.dark),
    ('light', AppTheme.light),
  ]) {
    testWidgets('$name nav uses one opaque surface with no decoration',
        (tester) async {
      await _pumpNav(tester, theme: theme);
      final palette = theme.extension<AppPalette>()!;

      final decoration = _navSurface(tester).decoration! as BoxDecoration;
      expect(decoration.color, palette.surface);
      expect(decoration.color!.a, 1);
      expect(decoration.boxShadow, isNull);
      expect(decoration.border, Border.all(color: palette.border));
      expect(
        find.descendant(
          of: find.byType(HomeBottomNav),
          matching: find.byType(ClipRRect),
        ),
        findsNothing,
      );

      for (final container in tester.widgetList<Container>(
        find.descendant(
          of: find.byType(HomeBottomNav),
          matching: find.byType(Container),
        ),
      )) {
        final box = container.decoration as BoxDecoration?;
        expect(box?.gradient, isNull);
        expect(box?.boxShadow, isNull);
      }

      expect(
        (_homeButton(tester).decoration! as BoxDecoration).color,
        palette.primary,
      );
    });

    testWidgets('$name inactive home button has no decorative background',
        (tester) async {
      await _pumpNav(tester, theme: theme, currentIndex: 2);
      final palette = theme.extension<AppPalette>()!;

      expect(_homeButton(tester).decoration, isNull);
      expect(
        tester.widget<Icon>(find.byIcon(Icons.home_filled)).color,
        palette.contentSecondary,
      );
      expect(find.byType(Container), findsWidgets);
    });
  }

  testWidgets('active indicators and navigation remain intact', (tester) async {
    var selected = -1;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: HomeBottomNav(
            currentIndex: 4,
            onIndexChanged: (index) => selected = index,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      tester.widget<Icon>(find.byIcon(Icons.photo)).color,
      AppPalette.dark.accentPurple,
    );
    expect(
      tester.widget<Icon>(find.byIcon(Icons.person)).color,
      AppPalette.dark.contentTertiary,
    );

    await tester.tap(find.byIcon(Icons.person));
    expect(selected, 6);
    await tester.tap(find.byIcon(Icons.home_filled));
    expect(selected, 0);
  });
}
