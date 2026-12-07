import 'dart:convert';
import 'dart:io';

import 'package:bookserver/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/contrast.dart';

void main() {
  /// The surfaces Material's components draw on, from the page to a field, the darkest in light.
  List<Color> surfaces(ColorScheme colors) => [
    colors.surface,
    colors.surfaceContainerLowest,
    colors.surfaceContainerLow,
    colors.surfaceContainer,
    colors.surfaceContainerHigh,
    colors.surfaceContainerHighest,
  ];

  for (final (name, theme, brightness) in [
    ('light', lightTheme, Brightness.light),
    ('dark', darkTheme, Brightness.dark),
  ]) {
    group('the $name theme', () {
      final colors = theme.colorScheme;

      test('is $name', () {
        expect(colors.brightness, brightness);
        expect(theme.brightness, brightness);
      });

      test(
        'text and buttons read on every surface, and their labels on them',
        () {
          for (final surface in surfaces(colors)) {
            expect(
              contrast(colors.primary, surface),
              greaterThanOrEqualTo(4.5),
              reason: 'on ${hex(surface)}',
            );
          }
          expect(
            contrast(colors.onPrimary, colors.primary),
            greaterThanOrEqualTo(4.5),
          );
        },
      );

      test('the highlight stands out from the page, a card and the gray under a shortcut or a bar, '
          'and its black reads on it', () {
        for (final ground in [
          colors.surface,
          colors.surfaceContainer,
          colors.surfaceContainerLowest,
        ]) {
          expect(
            contrast(colors.highlight, ground),
            greaterThanOrEqualTo(3),
            reason: 'on ${hex(ground)}',
          );
        }
        expect(
          contrast(colors.onHighlight, colors.highlight),
          greaterThanOrEqualTo(4.5),
        );
      });

      test('every surface, line and quiet text is a solid neutral gray', () {
        for (final (role, color) in [
          ('surface', colors.surface),
          ('surfaceDim', colors.surfaceDim),
          ('surfaceBright', colors.surfaceBright),
          ('surfaceContainerLowest', colors.surfaceContainerLowest),
          ('surfaceContainerLow', colors.surfaceContainerLow),
          ('surfaceContainer', colors.surfaceContainer),
          ('surfaceContainerHigh', colors.surfaceContainerHigh),
          ('surfaceContainerHighest', colors.surfaceContainerHighest),
          ('onSurface', colors.onSurface),
          ('onSurfaceVariant', colors.onSurfaceVariant),
          ('inverseSurface', colors.inverseSurface),
          ('onInverseSurface', colors.onInverseSurface),
          ('inversePrimary', colors.inversePrimary),
          ('surfaceTint', colors.surfaceTint),
          ('outline', colors.outline),
          ('outlineVariant', colors.outlineVariant),
          ('shadow', colors.shadow),
          ('scrim', colors.scrim),
          ('secondary', colors.secondary),
          ('onSecondary', colors.onSecondary),
          ('secondaryContainer', colors.secondaryContainer),
          ('onSecondaryContainer', colors.onSecondaryContainer),
          ('tertiary', colors.tertiary),
          ('onTertiary', colors.onTertiary),
          ('tertiaryContainer', colors.tertiaryContainer),
          ('onTertiaryContainer', colors.onTertiaryContainer),
          ('primaryFixed', colors.primaryFixed),
          ('primaryFixedDim', colors.primaryFixedDim),
          ('onPrimaryFixed', colors.onPrimaryFixed),
          ('onPrimaryFixedVariant', colors.onPrimaryFixedVariant),
          ('secondaryFixed', colors.secondaryFixed),
          ('secondaryFixedDim', colors.secondaryFixedDim),
          ('onSecondaryFixed', colors.onSecondaryFixed),
          ('onSecondaryFixedVariant', colors.onSecondaryFixedVariant),
          ('tertiaryFixed', colors.tertiaryFixed),
          ('tertiaryFixedDim', colors.tertiaryFixedDim),
          ('onTertiaryFixed', colors.onTertiaryFixed),
          ('onTertiaryFixedVariant', colors.onTertiaryFixedVariant),
        ]) {
          expect(color.a, 1, reason: '$role is solid');
          expect(color.r, color.g, reason: '$role is gray');
          expect(color.g, color.b, reason: '$role is gray');
        }
      });

      test("errors are Material's red, as a colourful scheme has them, and their text reads on "
          'them', () {
        final material = ColorScheme.fromSeed(
          seedColor: colors.highlight,
          brightness: brightness,
        );
        expect(colors.error, material.error);
        expect(colors.errorContainer, material.errorContainer);
        expect(
          contrast(colors.onError, colors.error),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrast(colors.onErrorContainer, colors.errorContainer),
          greaterThanOrEqualTo(4.5),
        );
      });

      test("a ticked box and a switch that is on take the highlight; untouched, disabled or in error, "
          "Material's own colours", () {
        const on = {WidgetState.selected};
        final checkbox = theme.checkboxTheme;
        expect(checkbox.fillColor?.resolve(on), colors.highlight);
        expect(checkbox.checkColor?.resolve(on), colors.onHighlight);
        final toggle = theme.switchTheme;
        expect(toggle.trackColor?.resolve(on), colors.highlight);
        expect(toggle.thumbColor?.resolve(on), colors.onHighlight);

        for (final states in [
          <WidgetState>{},
          {WidgetState.selected, WidgetState.disabled},
          {WidgetState.selected, WidgetState.error},
        ]) {
          for (final property in [
            checkbox.fillColor,
            checkbox.checkColor,
            toggle.trackColor,
            toggle.thumbColor,
          ]) {
            expect(property?.resolve(states), isNull, reason: '$states');
          }
        }
      });

      testWidgets(
        "a floating button, such as the reader's Next, is the highlight with black on it",
        (tester) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(
                floatingActionButton: FloatingActionButton.extended(
                  onPressed: () {},
                  label: const Text('Next'),
                ),
              ),
            ),
          );

          final button = find.byType(FloatingActionButton);
          final ground = tester.widget<Material>(
            find.descendant(of: button, matching: find.byType(Material)).first,
          );
          expect(ground.color, colors.highlight);
          final label = tester.widget<RichText>(
            find.descendant(
              of: find.text('Next'),
              matching: find.byType(RichText),
            ),
          );
          expect(label.text.style?.color, colors.onHighlight);
        },
      );
    });
  }

  test("the web page's manifest has the light theme's highlight and page", () {
    // A manifest holds one colour of each; light is Material's default brightness.
    final manifest = jsonDecode(
      File('web/manifest.json').readAsStringSync(),
    ) as Map<String, Object?>;
    final colors = lightTheme.colorScheme;
    expect(manifest['theme_color'], hex(colors.highlight));
    expect(manifest['background_color'], hex(colors.surface));
  });
}
