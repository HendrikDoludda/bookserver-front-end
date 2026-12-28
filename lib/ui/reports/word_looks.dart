import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/ui/reports/office_colors.dart';
import 'package:bookserver/ui/reports/word_text.dart';
import 'package:fleather/fleather.dart';
import 'package:material_ui/material_ui.dart';

/// A point is 1/72 of an inch, a pixel of the screen 1/96.
const _pixelsPerHalfPoint = 96 / 72 / 2;

/// Word's size where a file names none.
const _usualHalfPoints = 20;

/// Draws the text of the editor in [child] as the document's [styles] and its own looks say.
class WordLooks extends StatelessWidget {
  const WordLooks({super.key, required this.styles, required this.child});

  final WordStyles styles;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FleatherLooks(
      lineStyle: (line) => styleFor(theme, styles.of(styleOf(line)).look),
      pieceStyle: (piece, line) {
        final own = lookOf(piece.toJson());
        return styleFor(
          theme,
          own.over(styles.of(styleOf(line)).look),
          // The editor paints a highlight of the text's own, below the selection.
          paintsHighlight: own.highlight == null,
        );
      },
      alignment: (line) =>
          switch (alignOf(line) ?? styles.of(styleOf(line)).align) {
            WordAlign.center => TextAlign.center,
            WordAlign.right => TextAlign.right,
            WordAlign.justify => TextAlign.justify,
            WordAlign.left || null => TextAlign.left,
          },
      child: child,
    );
  }

  /// How text of [look] is drawn. A font the device lacks gives way to the app's own.
  static TextStyle styleFor(
    ThemeData theme,
    WordLook look, {
    bool paintsHighlight = true,
  }) {
    int? painted(int? color) => color == WordLook.plain ? null : color;
    final base = theme.textTheme.bodyLarge ?? const TextStyle();
    final colors = theme.colorScheme;
    final behind = colorInFile(painted(look.highlight));
    final color = readableOn(
      behind ?? colors.surface,
      wanted: colorInFile(painted(look.color)),
      usual: behind == null ? colors.onSurface : null,
    );
    return base.copyWith(
      color: color,
      backgroundColor: paintsHighlight ? behind : null,
      fontFamily: look.font,
      fontFamilyFallback: [?base.fontFamily, ...?base.fontFamilyFallback],
      fontSize: (look.halfPoints ?? _usualHalfPoints) * _pixelsPerHalfPoint,
      height: 1.3,
      letterSpacing: 0,
      fontWeight: look.bold ?? false ? FontWeight.bold : FontWeight.normal,
      fontStyle: look.italic ?? false ? FontStyle.italic : FontStyle.normal,
      decoration: TextDecoration.combine([
        if (look.underline ?? false) TextDecoration.underline,
        if (look.strikethrough ?? false) TextDecoration.lineThrough,
      ]),
      decorationColor: color,
    );
  }
}
