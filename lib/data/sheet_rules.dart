import 'dart:convert';

import 'package:bookserver/data/workbook.dart';
import 'package:flutter/foundation.dart';

/// How a value compares with a rule's.
enum RuleOperator {
  less('less'),
  lessOrEqual('less_or_equal'),
  equal('equal'),
  notEqual('not_equal'),
  greaterOrEqual('greater_or_equal'),
  greater('greater'),
  between('between'),
  notBetween('not_between');

  const RuleOperator(this.name);

  /// As the API has it.
  final String name;

  bool get hasRange => this == between || this == notBetween;

  /// Whether a text can be compared so: which one comes first depends on the language.
  bool get takesText => this == equal || this == notEqual;
}

enum RuleTextPart {
  contains('contains'),
  notContains('not_contains'),
  begins('begins'),
  ends('ends');

  const RuleTextPart(this.name);

  final String name;
}

enum ScaleAt { lowest, highest, number, percent, percentile }

/// A colour of a scale, opaque ARGB, and the number it stands at; [value] is null for
/// [ScaleAt.lowest] and [ScaleAt.highest].
typedef ScalePoint = ({ScaleAt at, double? value, int color});

/// What a rule asks of a cell.
@immutable
sealed class RuleTest {
  const RuleTest();

  Map<String, Object?> toJson();

  /// Null for one this app doesn't know.
  static RuleTest? fromJson(Object? json) => switch (json) {
    {
      'type': 'compare',
      'operator': final String operator,
      'value': final Object value,
    } =>
      switch (_named(RuleOperator.values, (it) => it.name, operator)) {
        final operator? => CompareTest(
          operator,
          CellValue.fromJson(value),
          switch (json['to']) {
            final to? => CellValue.fromJson(to),
            null => null,
          },
        ),
        null => null,
      },
    {'type': 'text', 'part': final String part, 'text': final String text} =>
      switch (_named(RuleTextPart.values, (it) => it.name, part)) {
        final part? => TextTest(part, text),
        null => null,
      },
    {'type': 'duplicate'} => const RepeatTest(unique: false),
    {'type': 'unique'} => const RepeatTest(unique: true),
    {'type': 'top', 'count': final int count} => TopTest(
      count,
      percent: json['percent'] == true,
      lowest: json['lowest'] == true,
    ),
    {'type': 'scale', 'points': final List<Object?> points} => _scale(points),
    _ => null,
  };

  static T? _named<T>(List<T> all, String Function(T) nameOf, String name) =>
      all.where((it) => nameOf(it) == name).firstOrNull;

  static ScaleTest? _scale(List<Object?> json) {
    final points = <ScalePoint>[];
    for (final point in json) {
      if (point case {'at': final String name, 'color': final Object color}) {
        final at = ScaleAt.values.asNameMap()[name];
        final argb = colorFromJson(color);
        if (at != null && argb != null) {
          points.add((
            at: at,
            value: (point['value'] as num?)?.toDouble(),
            color: argb,
          ));
          continue;
        }
      }
      return null;
    }
    return points.length < 2 ? null : ScaleTest(points);
  }

  String get _written => jsonEncode(toJson());

  @override
  bool operator ==(Object other) =>
      other is RuleTest && other._written == _written;

  @override
  int get hashCode => _written.hashCode;

  @override
  String toString() => _written;
}

final class CompareTest extends RuleTest {
  const CompareTest(this.operator, this.value, [this.to]);

  final RuleOperator operator;
  final CellValue value;

  /// The upper end, where [RuleOperator.hasRange].
  final CellValue? to;

  @override
  Map<String, Object?> toJson() => {
    'type': 'compare',
    'operator': operator.name,
    'value': value.toJson(),
    'to': ?to?.toJson(),
  };
}

final class TextTest extends RuleTest {
  const TextTest(this.part, this.text);

  final RuleTextPart part;
  final String text;

  @override
  Map<String, Object?> toJson() => {
    'type': 'text',
    'part': part.name,
    'text': text,
  };
}

/// For values that stand more than once among the rule's cells, or [unique] ones.
final class RepeatTest extends RuleTest {
  const RepeatTest({required this.unique});

  final bool unique;

  @override
  Map<String, Object?> toJson() => {'type': unique ? 'unique' : 'duplicate'};
}

/// For the highest or [lowest] numbers, [count] of them or so many [percent].
final class TopTest extends RuleTest {
  const TopTest(this.count, {this.percent = false, this.lowest = false});

  final int count;
  final bool percent;
  final bool lowest;

  @override
  Map<String, Object?> toJson() => {
    'type': 'top',
    'count': count,
    'percent': percent,
    'lowest': lowest,
  };
}

/// Fills each number with a colour between those of its [points].
final class ScaleTest extends RuleTest {
  const ScaleTest(this.points);

  final List<ScalePoint> points;

  @override
  Map<String, Object?> toJson() => {
    'type': 'scale',
    'points': [
      for (final (:at, :value, :color) in points)
        {'at': at.name, 'value': ?value, 'color': colorToJson(color)},
    ],
  };
}

/// What a rule changes in a cell's look; null leaves it to the next rule, and at last to the cell.
@immutable
class RuleLook {
  const RuleLook({
    this.bold,
    this.italic,
    this.underline,
    this.strikethrough,
    this.color,
    this.fill,
    this.borders = noBorders,
  });

  final bool? bold;
  final bool? italic;
  final bool? underline;
  final bool? strikethrough;

  /// Opaque ARGB, as [fill].
  final int? color;
  final int? fill;

  /// Shown and kept, but not changed here.
  final CellBorders borders;

  static RuleLook fromJson(Object? json) => switch (json) {
    final Map<String, Object?> look => RuleLook(
      bold: look['bold'] as bool?,
      italic: look['italic'] as bool?,
      underline: look['underline'] as bool?,
      strikethrough: look['strikethrough'] as bool?,
      color: colorFromJson(look['color']),
      fill: colorFromJson(look['fill']),
      borders: bordersFromJson(look['borders']),
    ),
    _ => const RuleLook(),
  };

  Map<String, Object?> toJson() => {
    'bold': ?bold,
    'italic': ?italic,
    'underline': ?underline,
    'strikethrough': ?strikethrough,
    if (color case final color?) 'color': colorToJson(color),
    if (fill case final fill?) 'fill': colorToJson(fill),
  };

  Object get _parts =>
      (bold, italic, underline, strikethrough, color, fill, borders);

  @override
  bool operator ==(Object other) => other is RuleLook && other._parts == _parts;

  @override
  int get hashCode => _parts.hashCode;
}

/// What can be changed of a rule.
@immutable
class RuleContent {
  const RuleContent({
    required this.areas,
    required this.test,
    this.stop = false,
    this.look = const RuleLook(),
  });

  final List<Area> areas;
  final RuleTest test;

  /// Whether no rule after it counts where it is true.
  final bool stop;
  final RuleLook look;

  /// Whether it is true of the same cells as [other].
  bool asksAs(RuleContent other) =>
      other.test == test && listEquals(other.areas, areas);

  Map<String, Object?> toJson() => {
    'areas': [for (final area in areas) '$area'],
    'test': test.toJson(),
    'stop': stop,
    'look': look.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is RuleContent &&
      other.stop == stop &&
      other.look == look &&
      other.asksAs(this);

  @override
  int get hashCode => Object.hash(Object.hashAll(areas), test, stop, look);
}

/// Why no cell shows a rule.
enum RuleHidden {
  unknown,
  outdated,
  tooMany;

  static RuleHidden? fromJson(Object? json) => switch (json) {
    null => null,
    'outdated' => outdated,
    'too_many' => tooMany,
    _ => unknown,
  };
}

/// A rule of a sheet's conditional formatting.
@immutable
class SheetRule {
  const SheetRule({
    required this.id,
    required this.content,
    this.where = '',
    this.hidden,
    this.fitsEmpty = false,
  });

  /// Its number in the file as last read; null for one the file doesn't have.
  final int? id;

  /// Null for one that isn't offered here, which can only be moved in the order.
  final RuleContent? content;

  /// The cells of one without [content].
  final String where;
  final RuleHidden? hidden;

  /// Whether it is true of every empty cell in its areas.
  final bool fitsEmpty;

  /// Its cells, such as `A1:B7, D1`.
  String get cells => content?.areas.join(', ') ?? where;

  SheetRule withContent(RuleContent content) =>
      SheetRule(id: id, content: content, hidden: hidden, fitsEmpty: fitsEmpty);

  static SheetRule fromJson(Object? json) => switch (json) {
    {'id': final int id, 'areas': final List<Object?> areas} => () {
      final test = RuleTest.fromJson(json['test']);
      return SheetRule(
        id: id,
        content: test == null
            ? null
            : RuleContent(
                areas: [for (final area in areas) Area.parse(area! as String)],
                test: test,
                stop: json['stop'] == true,
                look: RuleLook.fromJson(json['look']),
              ),
        where: areas.join(', '),
        hidden: test == null
            ? RuleHidden.unknown
            : RuleHidden.fromJson(json['hidden']),
        fitsEmpty: json['fits_empty'] == true,
      );
    }(),
    _ => throw const FormatException("Not a sheet's rule."),
  };

  @override
  bool operator ==(Object other) =>
      other is SheetRule && other.id == id && other.content == content;

  @override
  int get hashCode => Object.hash(id, content);
}
