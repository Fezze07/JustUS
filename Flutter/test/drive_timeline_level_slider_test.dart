import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:justus/all_imports.dart';

Future<DriveTimelineController> _pumpSlider(
  WidgetTester tester, {
  DriveTimelineController? controller,
  ValueChanged<DriveTimelineLevel>? onLevelSelected,
  bool enabled = true,
  Locale locale = const Locale('it'),
}) async {
  final resolved = controller ?? DriveTimelineController();
  if (controller == null) addTearDown(resolved.dispose);

  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: locale,
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 320,
            child: DriveTimelineLevelSlider(
              controller: resolved,
              enabled: enabled,
              onLevelSelected: onLevelSelected ?? (_) {},
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return resolved;
}

Semantics _option(
  WidgetTester tester,
  DriveTimelineLevel level,
) =>
    tester.widget<Semantics>(
      find.byKey(DriveTimelineLevelSlider.optionKeyFor(level)),
    );

BoxDecoration _optionDecoration(
  WidgetTester tester,
  DriveTimelineLevel level,
) {
  final container = tester.widget<Container>(
    find.descendant(
      of: find.byKey(DriveTimelineLevelSlider.optionKeyFor(level)),
      matching: find.byType(Container),
    ),
  );
  return container.decoration! as BoxDecoration;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('renders exactly three discrete positions in level order',
      (tester) async {
    await _pumpSlider(tester);

    expect(DriveTimelineLevelSlider.levels, [
      DriveTimelineLevel.months,
      DriveTimelineLevel.days,
      DriveTimelineLevel.photos,
    ]);
    expect(find.byType(DriveTimelineLevelSlider), findsOneWidget);
    expect(find.byType(Slider), findsNothing);

    for (final level in DriveTimelineLevel.values) {
      expect(
        find.byKey(DriveTimelineLevelSlider.optionKeyFor(level)),
        findsOneWidget,
      );
    }

    final monthsX = tester.getCenter(find.text('Mesi')).dx;
    final daysX = tester.getCenter(find.text('Giorni')).dx;
    final photosX = tester.getCenter(find.text('Foto')).dx;
    expect(monthsX, lessThan(daysX));
    expect(daysX, lessThan(photosX));
  });

  testWidgets('follows controller notifications and highlights the selection',
      (tester) async {
    final controller = await _pumpSlider(tester);
    const palette = AppPalette.dark;

    void expectSelected(DriveTimelineLevel expected) {
      for (final level in DriveTimelineLevel.values) {
        expect(_option(tester, level).properties.selected, level == expected);
        expect(_option(tester, level).properties.button, isTrue);
        expect(_option(tester, level).properties.enabled, isTrue);
      }

      final selected = _optionDecoration(tester, expected).color;
      expect(selected, palette.primary);
      for (final level in DriveTimelineLevel.values) {
        if (level == expected) continue;
        expect(_optionDecoration(tester, level).color, Colors.transparent);
      }
    }

    expectSelected(DriveTimelineLevel.days);

    controller.zoomIn();
    await tester.pump();
    expectSelected(DriveTimelineLevel.photos);

    controller.zoomOut();
    await tester.pump();
    expectSelected(DriveTimelineLevel.days);

    controller.zoomOut();
    await tester.pump();
    expectSelected(DriveTimelineLevel.months);
  });

  testWidgets('requests only different levels and ignores the unchanged one',
      (tester) async {
    final requested = <DriveTimelineLevel>[];
    await _pumpSlider(tester, onLevelSelected: requested.add);

    await tester.tap(
      find.byKey(
          DriveTimelineLevelSlider.optionKeyFor(DriveTimelineLevel.days)),
    );
    await tester.pump();
    expect(requested, isEmpty);
    expect(_option(tester, DriveTimelineLevel.days).properties.onTap, isNull);

    await tester.tap(
      find.byKey(
        DriveTimelineLevelSlider.optionKeyFor(DriveTimelineLevel.months),
      ),
    );
    await tester.pump();
    expect(requested, [DriveTimelineLevel.months]);

    await tester.tap(
      find.byKey(
        DriveTimelineLevelSlider.optionKeyFor(DriveTimelineLevel.photos),
      ),
    );
    await tester.pump();
    expect(requested, [
      DriveTimelineLevel.months,
      DriveTimelineLevel.photos,
    ]);
  });

  testWidgets('disables selection while a transition is in progress',
      (tester) async {
    final controller = DriveTimelineController();
    addTearDown(controller.dispose);
    final requested = <DriveTimelineLevel>[];

    await _pumpSlider(
      tester,
      controller: controller,
      enabled: false,
      onLevelSelected: requested.add,
    );

    for (final level in DriveTimelineLevel.values) {
      expect(_option(tester, level).properties.enabled, isFalse);
      expect(_option(tester, level).properties.onTap, isNull);
    }
    await tester.tap(
      find.byKey(
        DriveTimelineLevelSlider.optionKeyFor(DriveTimelineLevel.months),
      ),
    );
    await tester.pump();
    expect(requested, isEmpty);

    controller.zoomIn();
    await tester.pump();
    expect(
      _option(tester, DriveTimelineLevel.photos).properties.selected,
      isTrue,
    );

    await _pumpSlider(
      tester,
      controller: controller,
      onLevelSelected: requested.add,
    );
    await tester.tap(
      find.byKey(
        DriveTimelineLevelSlider.optionKeyFor(DriveTimelineLevel.months),
      ),
    );
    await tester.pump();
    expect(requested, [DriveTimelineLevel.months]);
  });

  for (final (locale, labels) in [
    (
      const Locale('it'),
      const ['Mesi', 'Giorni', 'Foto'],
    ),
    (
      const Locale('en'),
      const ['Months', 'Days', 'Photos'],
    ),
  ]) {
    testWidgets('exposes localized accessible labels in ${locale.languageCode}',
        (tester) async {
      final handle = tester.ensureSemantics();

      await _pumpSlider(tester, locale: locale);

      for (var index = 0; index < DriveTimelineLevel.values.length; index++) {
        final level = DriveTimelineLevel.values[index];
        final label = labels[index];
        expect(find.text(label), findsOneWidget);
        expect(find.bySemanticsLabel(label), findsOneWidget);

        final semantics = _option(tester, level).properties;
        expect(semantics.label, label);
        expect(semantics.button, isTrue);
        expect(semantics.enabled, isTrue);
        expect(semantics.selected, level == DriveTimelineLevel.days);
        expect(semantics.onTap != null, level != DriveTimelineLevel.days);

        final size = tester.getSize(
          find.byKey(DriveTimelineLevelSlider.optionKeyFor(level)),
        );
        expect(size.height, greaterThanOrEqualTo(48));
        expect(size.width, greaterThanOrEqualTo(48));
      }

      handle.dispose();
    });
  }
}
