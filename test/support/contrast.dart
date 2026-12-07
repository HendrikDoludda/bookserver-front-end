import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// How far apart [a] and [b] read, by the WCAG ratio: 1 for the same colour, 21 for black on
/// white. Small text needs 4.5, a part of the screen such as an icon or a border 3.
double contrast(Color a, Color b) {
  final first = a.computeLuminance();
  final second = b.computeLuminance();
  return (math.max(first, second) + 0.05) / (math.min(first, second) + 0.05);
}

/// [color] as CSS and the web manifest write it, in capitals.
String hex(Color color) =>
    '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
