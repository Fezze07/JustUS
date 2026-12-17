import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

/// A named Plus Jakarta Sans size token.
///
/// Call [copyWith] for non-size adjustments only; the font size stays owned by
/// [AppTypography]. Google Fonts resolves the final weight/style variant when
/// [copyWith] builds the [TextStyle].
@immutable
class AppTextStyle {
  const AppTextStyle(this._fontSize);

  final double _fontSize;

  TextStyle copyWith({
    FontWeight? fontWeight,
    Color? color,
    double? letterSpacing,
    FontStyle? fontStyle,
    double? height,
    TextDecoration? decoration,
    Color? decorationColor,
  }) {
    return GoogleFonts.plusJakartaSans(
      fontSize: _fontSize,
      fontWeight: fontWeight,
      color: color,
      letterSpacing: letterSpacing,
      fontStyle: fontStyle,
      height: height,
      decoration: decoration,
      decorationColor: decorationColor,
    );
  }
}

/// Central typography source of truth for JustUS (Plus Jakarta Sans).
///
/// [textTheme] feeds `ThemeData.textTheme` in both light and dark themes.
/// Widgets use `Theme.of(context).textTheme` roles or the named [AppTextStyle]
/// tokens below; no other file defines font sizes or imports `google_fonts`.
class AppTypography {
  AppTypography._();

  // Sizes shared by the Material TextTheme and the named app tokens.
  static const double _microSize = 9;
  static const double _overlineSize = 10;
  static const double _captionSize = 11;
  static const double _labelSize = 12;
  static const double _labelCompactSize = 13;
  static const double _bodySize = 14;
  static const double _bodyLargeSize = 16;
  static const double _subtitleSize = 18;
  static const double _headingSize = 20;
  static const double _titleLargeSize = 22;
  static const double _headlineSmallSize = 24;
  static const double _headlineSize = 28;
  static const double _codeSize = 32;
  static const double _displaySmallSize = 36;
  static const double _heroSize = 40;
  static const double _displayMediumSize = 45;
  static const double _emojiDisplaySize = 52;
  static const double _displayLargeSize = 57;
  static const double _monoCodeSize = 11;
  static const double _emojiSmallSize = 20;
  static const double _emojiMediumSize = 24;
  static const double _emojiLargeSize = 28;
  static const double _emojiFeatureSize = 64;
  static const double _emojiHeroSize = 80;

  // App-scale extras used across screens and shared components.
  static const AppTextStyle micro = AppTextStyle(_microSize);
  static const AppTextStyle overline = AppTextStyle(_overlineSize);
  static const AppTextStyle caption = AppTextStyle(_captionSize);
  static const AppTextStyle label = AppTextStyle(_labelSize);
  static const AppTextStyle labelCompact = AppTextStyle(_labelCompactSize);
  static const AppTextStyle body = AppTextStyle(_bodySize);
  static const AppTextStyle bodyLarge = AppTextStyle(_bodyLargeSize);
  static const AppTextStyle subtitle = AppTextStyle(_subtitleSize);
  static const AppTextStyle heading = AppTextStyle(_headingSize);
  static const AppTextStyle headline = AppTextStyle(_headlineSize);
  static const AppTextStyle code = AppTextStyle(_codeSize);
  static const AppTextStyle hero = AppTextStyle(_heroSize);

  // Decorative glyph/emoji sizes; kept as named styles instead of inline sizes.
  static const AppTextStyle emojiSmall = AppTextStyle(_emojiSmallSize);
  static const AppTextStyle emojiMedium = AppTextStyle(_emojiMediumSize);
  static const AppTextStyle emojiLarge = AppTextStyle(_emojiLargeSize);
  static const AppTextStyle emojiDisplay = AppTextStyle(_emojiDisplaySize);
  static const AppTextStyle emojiFeature = AppTextStyle(_emojiFeatureSize);
  static const AppTextStyle emojiHero = AppTextStyle(_emojiHeroSize);

  /// Debug-only error code badge font; the single non-Plus-Jakarta exception.
  static const TextStyle monoCode = TextStyle(
    fontSize: _monoCodeSize,
    fontFamily: 'monospace',
  );

  /// Plus Jakarta Sans on every Material [TextTheme] slot.
  ///
  /// The slot sizes stay on the Material 3 baseline so built-in widgets
  /// (inputs, list tiles, date picker) keep their established metrics.
  static TextTheme textTheme(TextTheme base) {
    TextStyle? slot(TextStyle? style, double size) =>
        GoogleFonts.plusJakartaSans(textStyle: style, fontSize: size);

    return TextTheme(
      displayLarge: slot(base.displayLarge, _displayLargeSize),
      displayMedium: slot(base.displayMedium, _displayMediumSize),
      displaySmall: slot(base.displaySmall, _displaySmallSize),
      headlineLarge: slot(base.headlineLarge, _codeSize),
      headlineMedium: slot(base.headlineMedium, _headlineSize),
      headlineSmall: slot(base.headlineSmall, _headlineSmallSize),
      titleLarge: slot(base.titleLarge, _titleLargeSize),
      titleMedium: slot(base.titleMedium, _bodyLargeSize),
      titleSmall: slot(base.titleSmall, _bodySize),
      bodyLarge: slot(base.bodyLarge, _bodyLargeSize),
      bodyMedium: slot(base.bodyMedium, _bodySize),
      bodySmall: slot(base.bodySmall, _labelSize),
      labelLarge: slot(base.labelLarge, _bodySize),
      labelMedium: slot(base.labelMedium, _labelSize),
      labelSmall: slot(base.labelSmall, _captionSize),
    );
  }
}
