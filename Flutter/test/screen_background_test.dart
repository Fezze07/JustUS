import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:justus/all_imports.dart';

import 'test_helpers/root_background.dart';
import 'test_helpers/source_scan.dart';

/// Screens that intentionally do not use the canvas: the full-screen media
/// viewer paints [AppPalette.backdrop].
const _allowedRootBackgrounds = <String>{
  'context.palette.canvas',
  'palette.canvas',
  'context.palette.backdrop',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final themes = <(String, ThemeData, AppPalette)>[
    ('dark', AppTheme.dark, AppPalette.dark),
    ('light', AppTheme.light, AppPalette.light),
  ];

  for (final (name, theme, palette) in themes) {
    testWidgets('VPScaffold paints the canvas in $name mode', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: const VPScaffold(showAppBar: false, body: SizedBox()),
      ));

      expect(rootScaffoldColor(tester), palette.canvas);
    });

    testWidgets('VPAuthLayout paints the canvas in $name mode', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: const VPAuthLayout(
          title: 'Title',
          subtitle: 'Subtitle',
          children: [],
        ),
      ));

      expect(rootScaffoldColor(tester), palette.canvas);
    });

    test('a raw Scaffold inherits the canvas in $name mode', () {
      expect(theme.scaffoldBackgroundColor, palette.canvas);
    });
  }

  test('no screen overrides the root scaffold background', () {
    final libDir = resolveLibDir();
    final files = [
      ...dartFilesUnder(Directory('${libDir.path}/features'))
          .where((file) => normalizePath(file.path).contains('/screens/')),
      File('${libDir.path}/shared/widgets/photo_crop_screen.dart'),
    ];

    // The background override, when present, is the first argument of the root
    // VPScaffold/Scaffold constructor.
    final rootBackground = RegExp(
      r'return (?:VPScaffold|Scaffold)\(\s*\n\s*backgroundColor:\s*([^,\n]+)',
    );

    final offenders = <String>[];
    var checked = 0;
    for (final file in files) {
      if (!file.existsSync()) continue;
      for (final match in rootBackground.allMatches(file.readAsStringSync())) {
        checked++;
        final value = match.group(1)!.trim();
        if (!_allowedRootBackgrounds.contains(value)) {
          offenders.add('${normalizePath(file.path)}: $value');
        }
      }
    }

    expect(checked, greaterThanOrEqualTo(1),
        reason: 'the scan did not find the root scaffolds it is meant to guard');
    expect(offenders, isEmpty,
        reason: 'screens must use the canvas background:\n'
            '${offenders.join('\n')}');
  });
}
