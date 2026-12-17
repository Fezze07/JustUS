import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/source_scan.dart';

/// Typography is owned by `AppTypography`: every size, font family and
/// `TextStyle` construction lives there, and the theme consumes it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('no typography outside AppTypography defines sizes, fonts or styles',
      () {
    final violations = <String>[];
    var scanned = 0;

    for (final file in handWrittenDartFilesUnder(resolveLibDir())) {
      final path = normalizePath(file.path);
      if (path == 'lib/core/theme/app_typography.dart') continue;
      scanned++;

      final source = stripComments(file.readAsStringSync());
      final patterns = <String, RegExp>{
        'hardcoded fontSize': RegExp(r'\bfontSize\b'),
        'direct GoogleFonts': RegExp(r'\bGoogleFonts\b|package:google_fonts'),
        'VpWidgets.googleFont': RegExp(r'\bgoogleFont\s*\('),
        'custom fontFamily': RegExp(r'\bfontFamily\b'),
        'inline TextStyle': RegExp(r'\bTextStyle\s*\('),
      };

      for (final entry in patterns.entries) {
        if (entry.value.hasMatch(source)) {
          violations.add('$path: ${entry.key}');
        }
      }
    }

    expect(scanned, greaterThan(50),
        reason: 'Only $scanned files scanned — wrong directory?');
    expect(
      violations,
      isEmpty,
      reason: 'Typography must go through AppTypography / textTheme '
          '(${violations.length} file(s)):\n${violations.join('\n')}',
    );
  });

  test('light and dark themes use AppTypography on every TextTheme slot', () {
    const expected = <String, double>{
      'displayLarge': 40,
      'displayMedium': 32,
      'displaySmall': 28,
      'headlineLarge': 28,
      'headlineMedium': 24,
      'headlineSmall': 20,
      'titleLarge': 20,
      'titleMedium': 16,
      'titleSmall': 14,
      'bodyLarge': 16,
      'bodyMedium': 14,
      'bodySmall': 12,
      'labelLarge': 14,
      'labelMedium': 12,
      'labelSmall': 11,
    };

    for (final theme in [AppTheme.light, AppTheme.dark]) {
      final slots = <String, TextStyle?>{
        'displayLarge': theme.textTheme.displayLarge,
        'displayMedium': theme.textTheme.displayMedium,
        'displaySmall': theme.textTheme.displaySmall,
        'headlineLarge': theme.textTheme.headlineLarge,
        'headlineMedium': theme.textTheme.headlineMedium,
        'headlineSmall': theme.textTheme.headlineSmall,
        'titleLarge': theme.textTheme.titleLarge,
        'titleMedium': theme.textTheme.titleMedium,
        'titleSmall': theme.textTheme.titleSmall,
        'bodyLarge': theme.textTheme.bodyLarge,
        'bodyMedium': theme.textTheme.bodyMedium,
        'bodySmall': theme.textTheme.bodySmall,
        'labelLarge': theme.textTheme.labelLarge,
        'labelMedium': theme.textTheme.labelMedium,
        'labelSmall': theme.textTheme.labelSmall,
      };

      for (final entry in expected.entries) {
        final style = slots[entry.key];
        expect(style, isNotNull, reason: '${theme.brightness} ${entry.key}');
        expect(style!.fontSize, entry.value,
            reason: '${theme.brightness} ${entry.key}');
        expect(style.fontFamily, contains('PlusJakartaSans'),
            reason: '${theme.brightness} ${entry.key}');
      }
    }
  });

  test('named typography tokens keep their expected sizes', () {
    expect(AppTypography.caption.copyWith().fontSize, 11);
    expect(AppTypography.label.copyWith().fontSize, 12);
    expect(AppTypography.body.copyWith().fontSize, 14);
    expect(AppTypography.bodyLarge.copyWith().fontSize, 16);
    expect(AppTypography.heading.copyWith().fontSize, 20);
    expect(AppTypography.headline.copyWith().fontSize, 28);
    expect(AppTypography.code.copyWith().fontSize, 32);
    expect(AppTypography.hero.copyWith().fontSize, 40);
    expect(AppTypography.emojiSmall.copyWith().fontSize, 20);
    expect(AppTypography.emojiMedium.copyWith().fontSize, 24);
    expect(AppTypography.emojiLarge.copyWith().fontSize, 28);
    expect(AppTypography.emojiDisplay.copyWith().fontSize, 52);
    expect(AppTypography.emojiFeature.copyWith().fontSize, 64);
    expect(AppTypography.emojiHero.copyWith().fontSize, 80);
    expect(AppTypography.monoCode.fontSize, 11);
  });
}
