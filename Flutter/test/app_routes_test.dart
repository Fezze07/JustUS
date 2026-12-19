import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';
import 'package:justus/main.dart' show generateAppRoute;
import 'test_helpers/root_background.dart';

void main() {
  testWidgets('a known route name builds its real screen', (tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<LanguageProvider>.value(
        value: LanguageProvider(),
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Builder(
            builder: (context) {
              final route = generateAppRoute(
                const RouteSettings(name: AppRoutes.localization),
              ) as MaterialPageRoute<dynamic>;
              return route.builder(context);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(LocalizationScreen), findsOneWidget);
  });

  testWidgets('the localization background is the canvas in both themes',
      (tester) async {
    for (final (theme, palette) in [
      (AppTheme.dark, AppPalette.dark),
      (AppTheme.light, AppPalette.light),
    ]) {
      await tester.pumpWidget(
        ChangeNotifierProvider<LanguageProvider>.value(
          value: LanguageProvider(),
          child: MaterialApp(
            theme: theme,
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: const LocalizationScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(rootScaffoldColor(tester), palette.canvas);
    }
  });

  test('unknown route names return null instead of a second splash', () {
    expect(generateAppRoute(const RouteSettings(name: '/callback')), isNull);
  });

  testWidgets('onboarding routes build their real screens', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: SizedBox.shrink(key: ValueKey('route-probe')),
      ),
    );
    final context = tester.element(find.byKey(const ValueKey('route-probe')));
    final routes = <String, Type>{
      AppRoutes.onboardingProfile: PersonalOnboardingScreen,
      AppRoutes.onboardingCouple: CoupleOnboardingScreen,
      AppRoutes.onboardingComplete: OnboardingCompleteScreen,
    };

    for (final entry in routes.entries) {
      final route = generateAppRoute(RouteSettings(name: entry.key));
      expect(route, isA<MaterialPageRoute<dynamic>>());
      final screen = (route! as MaterialPageRoute<dynamic>).builder(context);
      expect(screen.runtimeType, entry.value);
    }
  });

  test('the drive item route requires an integer argument', () {
    expect(
      generateAppRoute(
        const RouteSettings(name: AppRoutes.driveItem, arguments: 42),
      ),
      isA<MaterialPageRoute<dynamic>>(),
    );
    expect(
      generateAppRoute(const RouteSettings(name: AppRoutes.driveItem)),
      isNull,
    );
  });
}
