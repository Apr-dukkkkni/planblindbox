import 'package:flutter/material.dart';

/// Legacy default palette retained for non-widget code and compatibility.
/// Widget code should read [AppThemeColors] from the active ThemeData instead.
class AppColors {
  static const canvas = Color(0xFFF7F8F3);
  static const surface = Color(0xFFFFFFFF);
  static const inputSurface = Color(0xFFF7F8F5);
  static const forest = Color(0xFF25493E);
  static const deepForest = Color(0xFF193B32);
  static const leaf = Color(0xFF6B9A79);
  static const paleGreen = Color(0xFFE5F0E5);
  static const ink = Color(0xFF23392E);
  static const muted = Color(0xFF78877B);
  static const amber = Color(0xFFEFAE5F);
  static const paleAmber = Color(0xFFFFF2DB);
  static const rose = Color(0xFFC6514A);
  static const paleRose = Color(0xFFFFECE9);
  static const border = Color(0xFFEBEEE6);
}

/// Runtime palette for the host application.
///
/// Values are populated only from a validated Theme Profile payload. Keeping
/// this as a ThemeExtension makes the palette scoped to the Flutter widget
/// tree rather than process-global mutable state.
@immutable
class AppThemeColors extends ThemeExtension<AppThemeColors> {
  const AppThemeColors({
    required this.canvas,
    required this.surface,
    required this.inputSurface,
    required this.forest,
    required this.deepForest,
    required this.leaf,
    required this.paleGreen,
    required this.ink,
    required this.muted,
    required this.amber,
    required this.paleAmber,
    required this.rose,
    required this.paleRose,
    required this.border,
  });

  static const defaults = AppThemeColors(
    canvas: AppColors.canvas,
    surface: AppColors.surface,
    inputSurface: AppColors.inputSurface,
    forest: AppColors.forest,
    deepForest: AppColors.deepForest,
    leaf: AppColors.leaf,
    paleGreen: AppColors.paleGreen,
    ink: AppColors.ink,
    muted: AppColors.muted,
    amber: AppColors.amber,
    paleAmber: AppColors.paleAmber,
    rose: AppColors.rose,
    paleRose: AppColors.paleRose,
    border: AppColors.border,
  );

  final Color canvas;
  final Color surface;
  final Color inputSurface;
  final Color forest;
  final Color deepForest;
  final Color leaf;
  final Color paleGreen;
  final Color ink;
  final Color muted;
  final Color amber;
  final Color paleAmber;
  final Color rose;
  final Color paleRose;
  final Color border;

  /// Converts validated #RRGGBB Theme Profile tokens into Flutter colors.
  /// Missing or malformed values fall back to the built-in palette so a bad
  /// in-memory caller cannot crash application theme construction.
  factory AppThemeColors.fromTokens(Map<String, String>? tokens) {
    if (tokens == null) return defaults;

    Color read(String key, Color fallback) {
      final value = tokens[key];
      if (value == null || value.length != 7 || !value.startsWith('#')) {
        return fallback;
      }
      final rgb = int.tryParse(value.substring(1), radix: 16);
      if (rgb == null) return fallback;
      return Color(0xFF000000 | rgb);
    }

    return AppThemeColors(
      canvas: read('canvas', defaults.canvas),
      surface: read('surface', defaults.surface),
      inputSurface: read('inputSurface', defaults.inputSurface),
      forest: read('forest', defaults.forest),
      deepForest: read('deepForest', defaults.deepForest),
      leaf: read('leaf', defaults.leaf),
      paleGreen: read('paleGreen', defaults.paleGreen),
      ink: read('ink', defaults.ink),
      muted: read('muted', defaults.muted),
      amber: read('amber', defaults.amber),
      paleAmber: read('paleAmber', defaults.paleAmber),
      rose: read('rose', defaults.rose),
      paleRose: read('paleRose', defaults.paleRose),
      border: read('border', defaults.border),
    );
  }

  @override
  AppThemeColors copyWith({
    Color? canvas,
    Color? surface,
    Color? inputSurface,
    Color? forest,
    Color? deepForest,
    Color? leaf,
    Color? paleGreen,
    Color? ink,
    Color? muted,
    Color? amber,
    Color? paleAmber,
    Color? rose,
    Color? paleRose,
    Color? border,
  }) {
    return AppThemeColors(
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      inputSurface: inputSurface ?? this.inputSurface,
      forest: forest ?? this.forest,
      deepForest: deepForest ?? this.deepForest,
      leaf: leaf ?? this.leaf,
      paleGreen: paleGreen ?? this.paleGreen,
      ink: ink ?? this.ink,
      muted: muted ?? this.muted,
      amber: amber ?? this.amber,
      paleAmber: paleAmber ?? this.paleAmber,
      rose: rose ?? this.rose,
      paleRose: paleRose ?? this.paleRose,
      border: border ?? this.border,
    );
  }

  @override
  AppThemeColors lerp(
    covariant ThemeExtension<AppThemeColors>? other,
    double t,
  ) {
    if (other is! AppThemeColors) return this;
    return AppThemeColors(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      inputSurface: Color.lerp(inputSurface, other.inputSurface, t)!,
      forest: Color.lerp(forest, other.forest, t)!,
      deepForest: Color.lerp(deepForest, other.deepForest, t)!,
      leaf: Color.lerp(leaf, other.leaf, t)!,
      paleGreen: Color.lerp(paleGreen, other.paleGreen, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      amber: Color.lerp(amber, other.amber, t)!,
      paleAmber: Color.lerp(paleAmber, other.paleAmber, t)!,
      rose: Color.lerp(rose, other.rose, t)!,
      paleRose: Color.lerp(paleRose, other.paleRose, t)!,
      border: Color.lerp(border, other.border, t)!,
    );
  }
}

extension AppThemeColorsContext on BuildContext {
  AppThemeColors get appThemeColors =>
      Theme.of(this).extension<AppThemeColors>() ?? AppThemeColors.defaults;
}

Color _contrastForeground(Color background) =>
    background.computeLuminance() > 0.179 ? Colors.black : Colors.white;

ThemeData buildTheme({Map<String, String>? themeTokens}) {
  final colors = AppThemeColors.fromTokens(themeTokens);
  final generatedScheme = ColorScheme.fromSeed(
    seedColor: colors.forest,
    brightness: Brightness.light,
    surface: colors.surface,
  );
  // Keep the built-in Material color scheme unchanged when no MOD theme is
  // active. A custom profile explicitly maps its semantic tokens to Material.
  final scheme = themeTokens == null
      ? generatedScheme
      : generatedScheme.copyWith(
          primary: colors.forest,
          onPrimary: _contrastForeground(colors.forest),
          secondary: colors.leaf,
          onSecondary: _contrastForeground(colors.leaf),
          error: colors.rose,
          onError: _contrastForeground(colors.rose),
          surface: colors.surface,
          onSurface: colors.ink,
          outline: colors.border,
        );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    extensions: <ThemeExtension<dynamic>>[colors],
    scaffoldBackgroundColor: colors.canvas,
    fontFamilyFallback: const [
      'Microsoft YaHei',
      'PingFang SC',
      'Noto Sans CJK SC',
    ],
    appBarTheme: AppBarTheme(backgroundColor: colors.canvas, elevation: 0),
    dividerTheme: DividerThemeData(color: colors.border),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.inputSurface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: colors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: colors.border),
      ),
    ),
    snackBarTheme: themeTokens == null
        ? null
        : SnackBarThemeData(
            backgroundColor: colors.deepForest,
            contentTextStyle: TextStyle(color: colors.surface),
          ),
  );
}
