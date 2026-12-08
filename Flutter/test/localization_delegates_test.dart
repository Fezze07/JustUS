import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

void main() {
  testWidgets(
      'LanguageHelper.localizationsDelegates provides Material, Cupertino, and AppLocalizations for it and en without warnings',
      (tester) async {
    final errors = <FlutterErrorDetails>[];
    final previousOnError = FlutterError.onError;
    FlutterError.onError = errors.add;
    addTearDown(() => FlutterError.onError = previousOnError);

    for (final locale in const [Locale('it'), Locale('en')]) {
      late BuildContext capturedContext;

      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: LanguageHelper.localizationsDelegates,
          localeResolutionCallback: LanguageHelper.localeResolutionCallback,
          home: Scaffold(
            body: RefreshIndicator(
              onRefresh: () async {},
              child: Builder(
                builder: (context) {
                  capturedContext = context;
                  return ListView(
                    children: [
                      Text(context.loc.appTitle),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(
        Localizations.of<MaterialLocalizations>(
          capturedContext,
          MaterialLocalizations,
        ),
        isNotNull,
        reason: 'MaterialLocalizations missing for ${locale.languageCode}',
      );
      for (final delegate in LanguageHelper.localizationsDelegates) {
        expect(
          delegate.isSupported(locale),
          isTrue,
          reason: '${delegate.type} does not support ${locale.languageCode}',
        );
        expect(await delegate.load(locale), isNotNull);
      }
      expect(
        AppLocalizations.of(capturedContext).localeName,
        locale.languageCode,
      );
    }

    expect(errors, isEmpty);
  });

  test('localeResolutionCallback falls back to Italian for unsupported locales',
      () {
    final resolved = LanguageHelper.localeResolutionCallback(
      const Locale('fr'),
      AppLocalizations.supportedLocales,
    );
    expect(resolved, const Locale('it'));
  });
}
