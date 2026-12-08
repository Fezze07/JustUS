import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:justus/all_imports.dart';

Widget _host({required bool imagesOnly}) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    home: Builder(
      builder: (context) => Scaffold(
        body: ElevatedButton(
          onPressed: () async {
            await MediaPickerService.showPickerSheet(
              context,
              imagesOnly: imagesOnly,
            );
          },
          child: const Text('open'),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('the default picker sheet keeps all five sources',
      (tester) async {
    await tester.pumpWidget(_host(imagesOnly: false));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Take Photo'), findsOneWidget);
    expect(find.text('From Gallery'), findsOneWidget);
    expect(find.text('Video'), findsOneWidget);
    expect(find.text('Audio'), findsOneWidget);
    expect(find.text('Document (PDF)'), findsOneWidget);
  });

  testWidgets('imagesOnly hides the video, audio and document tiles',
      (tester) async {
    await tester.pumpWidget(_host(imagesOnly: true));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Take Photo'), findsOneWidget);
    expect(find.text('From Gallery'), findsOneWidget);
    expect(find.text('Video'), findsNothing);
    expect(find.text('Audio'), findsNothing);
    expect(find.text('Document (PDF)'), findsNothing);
  });
}
