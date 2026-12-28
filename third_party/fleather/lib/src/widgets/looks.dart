import 'package:flutter/widgets.dart';
import 'package:parchment/parchment.dart';

/// Lets the app decide how the editor below it draws its lines and their pieces, in place of
/// [FleatherTheme].
class FleatherLooks extends InheritedWidget {
  const FleatherLooks({
    super.key,
    required this.lineStyle,
    required this.pieceStyle,
    required this.alignment,
    required super.child,
  });

  /// The style of a line; it needs a font size.
  final TextStyle Function(ParchmentStyle line) lineStyle;

  /// The style of a piece of text in a line, merged into the line's.
  final TextStyle Function(ParchmentStyle piece, ParchmentStyle line)
      pieceStyle;

  final TextAlign Function(ParchmentStyle line) alignment;

  static FleatherLooks? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FleatherLooks>();

  @override
  bool updateShouldNotify(FleatherLooks oldWidget) =>
      lineStyle != oldWidget.lineStyle ||
      pieceStyle != oldWidget.pieceStyle ||
      alignment != oldWidget.alignment;
}
