import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plan_blind_box/theme/app_theme.dart';
import 'package:plan_blind_box/theme/theme_controller.dart';

void main() {
  group('AppThemeColors', () {
    test('keeps the built-in palette when no Theme MOD is active', () {
      final theme = buildTheme();
      final colors = theme.extension<AppThemeColors>();

      expect(colors, isNotNull);
      expect(colors!.canvas, const Color(0xFFF7F8F3));
      expect(colors.surface, const Color(0xFFFFFFFF));
      expect(colors.inputSurface, const Color(0xFFF7F8F5));
      expect(colors.forest, const Color(0xFF25493E));
      expect(colors.deepForest, const Color(0xFF193B32));
      expect(colors.leaf, const Color(0xFF6B9A79));
      expect(colors.paleGreen, const Color(0xFFE5F0E5));
      expect(colors.ink, const Color(0xFF23392E));
      expect(colors.muted, const Color(0xFF78877B));
      expect(colors.amber, const Color(0xFFEFAE5F));
      expect(colors.paleAmber, const Color(0xFFFFF2DB));
      expect(colors.rose, const Color(0xFFC6514A));
      expect(colors.paleRose, const Color(0xFFFFECE9));
      expect(colors.border, const Color(0xFFEBEEE6));
      expect(theme.scaffoldBackgroundColor, colors.canvas);
    });

    test('maps all validated Theme Profile V1 tokens', () {
      final theme = buildTheme(themeTokens: _themeTokens());
      final colors = theme.extension<AppThemeColors>()!;

      expect(colors.canvas, const Color(0xFF101112));
      expect(colors.surface, const Color(0xFF202122));
      expect(colors.inputSurface, const Color(0xFF303132));
      expect(colors.forest, const Color(0xFF123456));
      expect(colors.deepForest, const Color(0xFF234567));
      expect(colors.leaf, const Color(0xFF345678));
      expect(colors.paleGreen, const Color(0xFF456789));
      expect(colors.ink, const Color(0xFF56789A));
      expect(colors.muted, const Color(0xFF6789AB));
      expect(colors.amber, const Color(0xFF789ABC));
      expect(colors.paleAmber, const Color(0xFF89ABCD));
      expect(colors.rose, const Color(0xFF9ABCDE));
      expect(colors.paleRose, const Color(0xFFABCDEF));
      expect(colors.border, const Color(0xFFBCDEFA));
      expect(theme.scaffoldBackgroundColor, colors.canvas);
      expect(theme.colorScheme.primary, colors.forest);
      expect(theme.colorScheme.surface, colors.surface);
    });

    test(
      'interpolates ThemeExtension colors during Material theme changes',
      () {
        final start = AppThemeColors.defaults;
        final end = AppThemeColors.fromTokens(_themeTokens());
        final middle = start.lerp(end, 0.5);

        expect(middle.canvas, Color.lerp(start.canvas, end.canvas, 0.5));
        expect(middle.forest, Color.lerp(start.forest, end.forest, 0.5));
        expect(middle.border, Color.lerp(start.border, end.border, 0.5));
      },
    );
  });

  testWidgets(
    'ThemeController changes rebuild MaterialApp with account theme',
    (tester) async {
      final controller = ThemeController()..setActiveOwner(41);
      addTearDown(controller.dispose);

      await tester.pumpWidget(_ThemeHarness(controller: controller));
      expect(
        tester
            .widget<ColoredBox>(find.byKey(const ValueKey('theme-canvas')))
            .color,
        AppThemeColors.defaults.canvas,
      );

      controller.activate(
        ownerId: 41,
        installationId: 'theme-41',
        modId: 'com.example.theme',
        version: '1.0.0',
        tokens: _themeTokens(),
      );
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<ColoredBox>(find.byKey(const ValueKey('theme-canvas')))
            .color,
        const Color(0xFF101112),
      );

      controller.setActiveOwner(42);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ColoredBox>(find.byKey(const ValueKey('theme-canvas')))
            .color,
        AppThemeColors.defaults.canvas,
      );

      controller.setActiveOwner(41);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ColoredBox>(find.byKey(const ValueKey('theme-canvas')))
            .color,
        const Color(0xFF101112),
      );
    },
  );
}

class _ThemeHarness extends StatelessWidget {
  const _ThemeHarness({required this.controller});

  final ThemeController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => MaterialApp(
      theme: buildTheme(themeTokens: controller.activeTheme?.tokens),
      home: Builder(
        builder: (context) => ColoredBox(
          key: const ValueKey('theme-canvas'),
          color: context.appThemeColors.canvas,
          child: const SizedBox.expand(),
        ),
      ),
    ),
  );
}

Map<String, String> _themeTokens() => const <String, String>{
  'canvas': '#101112',
  'surface': '#202122',
  'inputSurface': '#303132',
  'forest': '#123456',
  'deepForest': '#234567',
  'leaf': '#345678',
  'paleGreen': '#456789',
  'ink': '#56789A',
  'muted': '#6789AB',
  'amber': '#789ABC',
  'paleAmber': '#89ABCD',
  'rose': '#9ABCDE',
  'paleRose': '#ABCDEF',
  'border': '#BCDEFA',
};
