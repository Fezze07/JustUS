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
          child: DriveTimelineLevelSlider(
            controller: resolved,
            enabled: enabled,
            onLevelSelected: onLevelSelected ?? (_) {},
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

Color _dotColor(WidgetTester tester, DriveTimelineLevel level) {
  final dot = tester.widget<AnimatedContainer>(
    find.descendant(
      of: find.byKey(DriveTimelineLevelSlider.optionKeyFor(level)),
      matching: find.byType(AnimatedContainer),
    ),
  );
  return (dot.decoration! as BoxDecoration).color!;
}

IconButton _zoomButton(WidgetTester tester, ValueKey<String> key) =>
    tester.widget<IconButton>(find.byKey(key));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('renders a compact rail with minus, three dots and plus',
      (tester) async {
    await _pumpSlider(tester);

    expect(DriveTimelineLevelSlider.levels, [
      DriveTimelineLevel.months,
      DriveTimelineLevel.days,
      DriveTimelineLevel.photos,
    ]);
    expect(find.byType(DriveTimelineLevelSlider), findsOneWidget);
    expect(find.byType(Slider), findsNothing);
    expect(
      find.descendant(
        of: find.byType(DriveTimelineLevelSlider),
        matching: find.byType(Text),
      ),
      findsNothing,
    );

    final size = tester.getSize(find.byType(DriveTimelineLevelSlider));
    expect(size.height, DriveTimelineLevelSlider.height);
    expect(size.width, lessThanOrEqualTo(240));

    final rail = tester.getRect(find.byType(DriveTimelineLevelSlider));
    expect(
      tester.getCenter(find.byKey(DriveTimelineLevelSlider.zoomOutKey)).dx,
      lessThan(tester
          .getCenter(find.byKey(
            DriveTimelineLevelSlider.optionKeyFor(DriveTimelineLevel.months),
          ))
          .dx),
    );
    expect(
      tester.getCenter(find.byKey(DriveTimelineLevelSlider.zoomInKey)).dx,
      greaterThan(tester
          .getCenter(find.byKey(
            DriveTimelineLevelSlider.optionKeyFor(DriveTimelineLevel.photos),
          ))
          .dx),
    );

    final positions = <double>[];
    for (final level in DriveTimelineLevel.values) {
      final finder = find.byKey(DriveTimelineLevelSlider.optionKeyFor(level));
      expect(finder, findsOneWidget);
      positions.add(tester.getCenter(finder).dx);
      expect(
          tester.getCenter(finder).dx,
          inInclusiveRange(
            rail.left,
            rail.right,
          ));
    }
    expect(positions[0], lessThan(positions[1]));
    expect(positions[1], lessThan(positions[2]));
  });

  testWidgets('follows controller notifications and highlights the dot',
      (tester) async {
    final controller = await _pumpSlider(tester);
    const palette = AppPalette.dark;

    void expectSelected(DriveTimelineLevel expected) {
      for (final level in DriveTimelineLevel.values) {
        expect(_option(tester, level).properties.selected, level == expected);
        expect(_option(tester, level).properties.button, isTrue);
        expect(_option(tester, level).properties.enabled, isTrue);
        expect(
          _dotColor(tester, level),
          level == expected
              ? palette.primary
              : palette.primary.withValues(alpha: 0.28),
        );
      }
    }

    expectSelected(DriveTimelineLevel.days);

    controller.zoomIn();
    await tester.pumpAndSettle();
    expectSelected(DriveTimelineLevel.photos);

    controller.zoomOut();
    await tester.pumpAndSettle();
    expectSelected(DriveTimelineLevel.days);

    controller.zoomOut();
    await tester.pumpAndSettle();
    expectSelected(DriveTimelineLevel.months);
  });

  testWidgets('plus and minus request the adjacent level and stop at the edges',
      (tester) async {
    final requested = <DriveTimelineLevel>[];
    final controller =
        await _pumpSlider(tester, onLevelSelected: requested.add);

    await tester.tap(find.byKey(DriveTimelineLevelSlider.zoomInKey));
    await tester.pump();
    expect(requested, [DriveTimelineLevel.photos]);

    await tester.tap(find.byKey(DriveTimelineLevelSlider.zoomOutKey));
    await tester.pump();
    expect(requested, [
      DriveTimelineLevel.photos,
      DriveTimelineLevel.months,
    ]);

    controller.zoomOut();
    await tester.pumpAndSettle();
    expect(_zoomButton(tester, DriveTimelineLevelSlider.zoomOutKey).onPressed,
        isNull);
    expect(_zoomButton(tester, DriveTimelineLevelSlider.zoomInKey).onPressed,
        isNotNull);

    controller.zoomIn();
    controller.zoomIn();
    await tester.pumpAndSettle();
    expect(_zoomButton(tester, DriveTimelineLevelSlider.zoomInKey).onPressed,
        isNull);
    expect(_zoomButton(tester, DriveTimelineLevelSlider.zoomOutKey).onPressed,
        isNotNull);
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
    for (final key in [
      DriveTimelineLevelSlider.zoomOutKey,
      DriveTimelineLevelSlider.zoomInKey,
    ]) {
      expect(_zoomButton(tester, key).onPressed, isNull);
      await tester.tap(find.byKey(key));
      await tester.pump();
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

  for (final (locale, labels, zoomOut, zoomIn) in [
    (
      const Locale('it'),
      const ['Mesi', 'Giorni', 'Foto'],
      'Riduci',
      'Ingrandisci',
    ),
    (
      const Locale('en'),
      const ['Months', 'Days', 'Photos'],
      'Zoom out',
      'Zoom in',
    ),
  ]) {
    testWidgets('exposes localized accessible labels in ${locale.languageCode}',
        (tester) async {
      final handle = tester.ensureSemantics();

      await _pumpSlider(tester, locale: locale);

      expect(find.byTooltip(zoomOut), findsOneWidget);
      expect(find.byTooltip(zoomIn), findsOneWidget);

      for (var index = 0; index < DriveTimelineLevel.values.length; index++) {
        final level = DriveTimelineLevel.values[index];
        final label = labels[index];
        expect(find.text(label), findsNothing);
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
        expect(size.width, greaterThanOrEqualTo(40));
      }

      handle.dispose();
    });
  }
}
