import 'package:bookserver/data/reports_api.dart';
import 'package:flutter/foundation.dart';

/// A Word document as its file was at [revision].
class WordDocument implements OfficeDocument {
  const WordDocument({
    required this.summary,
    required this.revision,
    required this.readOnly,
    required this.blocks,
    required this.styles,
    required this.textWidth,
  });

  @override
  final ReportSummary summary;
  final int revision;
  @override
  final DocumentReadOnly? readOnly;
  final List<WordBlock> blocks;
  final WordStyles styles;

  /// How wide its text is, in the unit of a table's columns.
  final int textWidth;

  /// A4's between margins of 2.5 cm, for a server that doesn't say it.
  static const _usualWidth = 9072;

  static WordDocument fromJson(Object? json) => switch (json) {
    {'revision': final int revision, 'blocks': final List<Object?> blocks} =>
      WordDocument(
        summary: ReportSummary.fromJson(json),
        revision: revision,
        readOnly: DocumentReadOnly.fromJson(json['read_only']),
        blocks: [for (final block in blocks) WordBlock.fromJson(block)],
        styles: WordStyles([
          for (final style in json['styles'] as List<Object?>? ?? const [])
            WordStyle.fromJson(style),
        ]),
        textWidth: json['text_width'] as int? ?? _usualWidth,
      ),
    _ => throw const FormatException('Not a Word document.'),
  };
}

/// How text looks; null where that is left to its style.
@immutable
class WordLook {
  const WordLook({
    this.bold,
    this.italic,
    this.underline,
    this.strikethrough,
    this.color,
    this.highlight,
    this.font,
    this.halfPoints,
  });

  final bool? bold;
  final bool? italic;
  final bool? underline;
  final bool? strikethrough;

  /// Opaque ARGB, or [plain].
  final int? color;
  final int? highlight;
  final String? font;

  /// The size as Word counts it: 22 for 11 points.
  final int? halfPoints;

  /// The colour of text that has none, whatever its style says.
  static const plain = 0;

  WordLook.fromJson(Map<Object?, Object?> json)
    : this(
        bold: json['bold'] as bool?,
        italic: json['italic'] as bool?,
        underline: json['underline'] as bool?,
        strikethrough: json['strikethrough'] as bool?,
        color: _colorOf(json['color']),
        highlight: _colorOf(json['highlight']),
        font: json['font'] as String?,
        halfPoints: json['half_points'] as int?,
      );

  static int? _colorOf(Object? json) => switch (json) {
    'none' => plain,
    final String hex => 0xFF000000 | int.parse(hex.substring(1), radix: 16),
    _ => null,
  };

  static String _written(int color) => color == plain
      ? 'none'
      : '#${(color & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  Map<String, Object?> get _json => {
    'bold': bold,
    'italic': italic,
    'underline': ?underline,
    'strikethrough': ?strikethrough,
    if (color case final color?) 'color': _written(color),
    if (highlight case final highlight?) 'highlight': _written(highlight),
    'font': ?font,
    'half_points': ?halfPoints,
  };

  /// It with what it leaves open as [under] has it.
  WordLook over(WordLook under) => WordLook(
    bold: bold ?? under.bold,
    italic: italic ?? under.italic,
    underline: underline ?? under.underline,
    strikethrough: strikethrough ?? under.strikethrough,
    color: color ?? under.color,
    highlight: highlight ?? under.highlight,
    font: font ?? under.font,
    halfPoints: halfPoints ?? under.halfPoints,
  );

  List<Object?> get _all => [
    bold,
    italic,
    underline,
    strikethrough,
    color,
    highlight,
    font,
    halfPoints,
  ];

  @override
  bool operator ==(Object other) =>
      other is WordLook &&
      other.runtimeType == runtimeType &&
      listEquals(other._all, _all);

  @override
  int get hashCode => Object.hashAll(_all);
}

enum WordAlign { left, center, right, justify }

/// A style paragraphs can have, with all it makes of them.
class WordStyle {
  const WordStyle({
    required this.id,
    required this.name,
    this.isDefault = false,
    this.heading,
    this.list,
    this.next,
    this.align,
    this.look = const WordLook(),
  });

  final String id;

  /// As the file has it: `heading 1` in every language.
  final String name;

  /// Whether paragraphs that name no style have this one.
  final bool isDefault;

  /// 1 to 6.
  final int? heading;
  final WordList? list;

  /// The style of the paragraph Enter begins after one of this; null for the same again.
  final String? next;
  final WordAlign? align;
  final WordLook look;

  static WordStyle fromJson(Object? json) => switch (json) {
    {'id': final String id, 'name': final String name} => WordStyle(
      id: id,
      name: name,
      isDefault: json['is_default'] == true,
      heading: json['heading'] as int?,
      list: _listOf(json['list']),
      next: json['next'] as String?,
      align: _alignOf(json['alignment']),
      look: WordLook.fromJson(json),
    ),
    _ => throw const FormatException('Not a style of a Word document.'),
  };
}

/// The styles of a document, in the order they are offered.
class WordStyles {
  const WordStyles(this.all);

  final List<WordStyle> all;

  static const _none = WordStyle(id: '', name: 'Normal', isDefault: true);

  /// The style [id]; the default one for null, or if there is no such style.
  WordStyle of(String? id) =>
      all.where((style) => style.id == id).firstOrNull ??
      all.where((style) => style.isDefault).firstOrNull ??
      _none;
}

WordList? _listOf(Object? json) => switch (json) {
  {'kind': final String kind, 'level': final int level} => (
    numbered: kind == 'number',
    level: level,
  ),
  _ => null,
};

WordAlign? _alignOf(Object? json) => WordAlign.values.asNameMap()[json];

/// A paragraph, a table, or a [WordKept] that stands between paragraphs.
@immutable
sealed class WordBlock {
  const WordBlock();

  Map<String, Object?> toJson();

  static WordBlock fromJson(Object? json) => switch (json) {
    {'type': 'kept', 'table': final Map<String, Object?> _} =>
      WordTable.fromJson(json),
    {'type': 'kept'} => WordKept.fromJson(json),
    {'type': 'paragraph', 'spans': final List<Object?> spans} => WordParagraph(
      heading: json['heading'] as int?,
      list: _listOf(json['list']),
      style: json['style'] as String?,
      align: _alignOf(json['alignment']),
      spans: [for (final span in spans) WordSpan.fromJson(span)],
    ),
    _ => throw const FormatException('Not a block of a Word document.'),
  };
}

/// The list a paragraph is an item of, and how deep in it: 0 for the outermost.
typedef WordList = ({bool numbered, int level});

final class WordParagraph extends WordBlock {
  const WordParagraph({
    this.heading,
    this.list,
    this.style,
    this.align,
    this.spans = const [],
  });

  /// 1 to 6, as its style says.
  final int? heading;
  final WordList? list;

  /// Its style's id; null for the default one.
  final String? style;

  /// Null where that is left to its style.
  final WordAlign? align;
  final List<WordSpan> spans;

  WordParagraph withSpans(List<WordSpan> spans) => WordParagraph(
    heading: heading,
    list: list,
    style: style,
    align: align,
    spans: spans,
  );

  @override
  Map<String, Object?> toJson() => {
    'type': 'paragraph',
    'heading': heading,
    'list': switch (list) {
      final list? => {
        'kind': list.numbered ? 'number' : 'bullet',
        'level': list.level,
      },
      null => null,
    },
    'style': style,
    'alignment': align?.name,
    'spans': [for (final span in spans) span.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      other is WordParagraph &&
      other.heading == heading &&
      other.list == list &&
      other.style == style &&
      other.align == align &&
      listEquals(other.spans, spans);

  @override
  int get hashCode =>
      Object.hash(heading, list, style, align, Object.hashAll(spans));
}

/// A piece of a paragraph.
@immutable
sealed class WordSpan {
  Map<String, Object?> toJson();

  static WordSpan fromJson(Object? json) => switch (json) {
    {'type': 'kept'} => WordKept.fromJson(json),
    {'type': 'text', 'text': final String text} => WordText.of(
      text,
      WordLook.fromJson(json),
    ),
    _ => throw const FormatException('Not a piece of a paragraph.'),
  };
}

final class WordText extends WordLook implements WordSpan {
  const WordText(
    this.text, {
    super.bold,
    super.italic,
    super.underline,
    super.strikethrough,
    super.color,
    super.highlight,
    super.font,
    super.halfPoints,
  });

  WordText.of(String text, WordLook look)
    : this(
        text,
        bold: look.bold,
        italic: look.italic,
        underline: look.underline,
        strikethrough: look.strikethrough,
        color: look.color,
        highlight: look.highlight,
        font: look.font,
        halfPoints: look.halfPoints,
      );

  final String text;

  @override
  Map<String, Object?> toJson() => {'type': 'text', 'text': text, ..._json};

  @override
  bool operator ==(Object other) =>
      other is WordText && other.text == text && super == other;

  @override
  int get hashCode => Object.hash(text, super.hashCode);
}

/// Something of the document that is shown but not edited: the server keeps it, and knows it by
/// its [number].
final class WordKept extends WordBlock implements WordSpan {
  const WordKept(this.number, {this.kind = 'other', this.text = ''});

  final int number;

  /// The server's word for what it is, such as `table`.
  final String kind;

  /// What it says, as far as it is text.
  final String text;

  static WordKept fromJson(Object? json) => switch (json) {
    {'kept': final int number} => WordKept(
      number,
      kind: json['kind'] as String? ?? 'other',
      text: json['text'] as String? ?? '',
    ),
    _ => throw const FormatException('Not a kept part of a Word document.'),
  };

  @override
  Map<String, Object?> toJson() => {'type': 'kept', 'kept': number};

  @override
  bool operator ==(Object other) => other is WordKept && other.number == number;

  @override
  int get hashCode => number.hashCode;
}

/// A number for a table, a row or a cell the document doesn't have yet: below 0, and never the
/// same twice.
int newNumber() => --_lastNew;
var _lastNew = 0;

int? _numberSent(int number) => number < 0 ? null : number;

/// A table whose cells can be edited. They fill it without a gap.
final class WordTable extends WordBlock {
  const WordTable({
    required this.number,
    required this.columns,
    required this.rows,
  });

  /// Its number among all that is kept in the document, or a [newNumber].
  final int number;

  /// The width of each, in twentieths of a point.
  final List<int> columns;
  final List<WordRow> rows;

  Iterable<WordCell> get cells => rows.expand((row) => row.cells);

  static WordTable fromJson(Object? json) => switch (json) {
    {
      'kept': final int number,
      'table': {
        'columns': final List<Object?> columns,
        'rows': final List<Object?> rows,
      },
    } =>
      WordTable(
        number: number,
        columns: [for (final width in columns) width! as int],
        rows: [for (final row in rows) WordRow.fromJson(row)],
      ),
    _ => throw const FormatException('Not a table of a Word document.'),
  };

  @override
  Map<String, Object?> toJson() => {
    'type': 'table',
    'kept': _numberSent(number),
    'table': {
      'columns': columns,
      'rows': [for (final row in rows) row._toJson()],
    },
  };

  @override
  bool operator ==(Object other) =>
      identical(other, this) ||
      other is WordTable &&
          other.number == number &&
          listEquals(other.columns, columns) &&
          listEquals(other.rows, rows);

  @override
  int get hashCode =>
      Object.hash(number, Object.hashAll(columns), Object.hashAll(rows));
}

@immutable
class WordRow {
  const WordRow({required this.number, required this.cells});

  /// Its place in the document, from 0, or a [newNumber].
  final int number;

  /// Those that begin in it: one a merged cell from above covers is left out.
  final List<WordCell> cells;

  static WordRow fromJson(Object? json) => switch (json) {
    {'row': final int number, 'cells': final List<Object?> cells} => WordRow(
      number: number,
      cells: [for (final cell in cells) WordCell.fromJson(cell)],
    ),
    _ => throw const FormatException('Not a row of a table.'),
  };

  Map<String, Object?> _toJson() => {
    'row': _numberSent(number),
    'cells': [for (final cell in cells) cell._toJson()],
  };

  @override
  bool operator ==(Object other) =>
      identical(other, this) ||
      other is WordRow &&
          other.number == number &&
          listEquals(other.cells, cells);

  @override
  int get hashCode => Object.hash(number, Object.hashAll(cells));
}

@immutable
class WordCell {
  const WordCell({
    required this.number,
    this.columns = 1,
    this.rows = 1,
    this.fill,
    required this.blocks,
  });

  /// Its number among the table's cells, or a [newNumber].
  final int number;

  /// How many columns it covers, and how many rows.
  final int columns;
  final int rows;

  /// Opaque ARGB or [WordLook.plain]; null where that is left to the table's style.
  final int? fill;

  /// What is kept in them is numbered from 0 in each table. Never holds a [WordTable].
  final List<WordBlock> blocks;

  static WordCell fromJson(Object? json) => switch (json) {
    {'cell': final int number, 'blocks': final List<Object?> blocks} =>
      WordCell(
        number: number,
        columns: json['columns'] as int? ?? 1,
        rows: json['rows'] as int? ?? 1,
        fill: WordLook._colorOf(json['fill']),
        blocks: [for (final block in blocks) WordBlock.fromJson(block)],
      ),
    _ => throw const FormatException('Not a cell of a table.'),
  };

  Map<String, Object?> _toJson() => {
    'cell': _numberSent(number),
    'columns': columns,
    'rows': rows,
    'fill': switch (fill) {
      final fill? => WordLook._written(fill),
      null => null,
    },
    'blocks': [for (final block in blocks) block.toJson()],
  };

  WordCell copyWith({
    int? number,
    int? columns,
    int? rows,
    List<WordBlock>? blocks,
  }) => WordCell(
    number: number ?? this.number,
    columns: columns ?? this.columns,
    rows: rows ?? this.rows,
    fill: fill,
    blocks: blocks ?? this.blocks,
  );

  WordCell withFill(int? fill) => WordCell(
    number: number,
    columns: columns,
    rows: rows,
    fill: fill,
    blocks: blocks,
  );

  @override
  bool operator ==(Object other) =>
      identical(other, this) ||
      other is WordCell &&
          other.number == number &&
          other.columns == columns &&
          other.rows == rows &&
          other.fill == fill &&
          listEquals(other.blocks, blocks);

  @override
  int get hashCode =>
      Object.hash(number, columns, rows, fill, Object.hashAll(blocks));
}
