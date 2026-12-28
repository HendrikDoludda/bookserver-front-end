import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/ui/reports/office_colors.dart';
import 'package:bookserver/ui/reports/word_looks.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/contrast.dart';

void main() {
  for (final theme in [lightTheme, darkTheme]) {
    final page = theme.colorScheme.surface;

    test('every offered colour can be read, ${theme.brightness.name}', () {
      for (final (key, color) in officeColors) {
        final text = WordLooks.styleFor(theme, WordLook(color: color));
        expect(
          contrast(text.color!, page),
          greaterThanOrEqualTo(3),
          reason: key,
        );
        for (final (_, own) in officeColors) {
          final marked = WordLooks.styleFor(
            theme,
            WordLook(color: own, highlight: color),
          );
          expect(marked.backgroundColor, Color(color));
          expect(
            contrast(marked.color!, Color(color)),
            greaterThanOrEqualTo(3),
            reason: key,
          );
        }
      }
    });

    test('text on a filled cell can be read, ${theme.brightness.name}', () {
      for (final (key, fill) in officeColors) {
        for (final own in [
          null,
          for (final (_, color) in officeColors) color,
        ]) {
          final text = WordLooks.styleFor(
            theme,
            WordLook(color: own),
            behind: Color(fill),
          );
          expect(
            contrast(text.color!, Color(fill)),
            greaterThanOrEqualTo(3),
            reason: key,
          );
        }
      }
    });

    test('a highlight can be left to the editor, ${theme.brightness.name}', () {
      final style = WordLooks.styleFor(
        theme,
        const WordLook(highlight: 0xFFFFFF00),
        paintsHighlight: false,
      );
      expect(style.backgroundColor, isNull);
      expect(contrast(style.color!, const Color(0xFFFFFF00)), greaterThan(3));
    });

    test('no colour is the plain one, ${theme.brightness.name}', () {
      final style = WordLooks.styleFor(
        theme,
        const WordLook(color: WordLook.plain, highlight: WordLook.plain),
      );
      expect(style.color, theme.colorScheme.onSurface);
      expect(style.backgroundColor, isNull);
    });
  }
}
