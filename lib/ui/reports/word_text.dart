import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/data/word_table_edits.dart';
import 'package:fleather/fleather.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show TextSelection;

/// The type of an embed that stands for a [WordKept].
const _kept = 'kept';

/// That of one that holds a [WordTable], under the same word.
const _table = 'table';

/// The deepest a Word list goes, the outermost level being 0.
const _deepestLevel = 8;

/// [blocks] as the editor holds them.
ParchmentDocument toEditor(List<WordBlock> blocks) {
  final delta = Delta();
  for (final block in blocks) {
    switch (block) {
      case WordKept():
        delta
          ..insert(BlockEmbed(_kept, data: _dataOf(block)).toJson())
          ..insert('\n');
      case WordTable():
        delta
          ..insert(_embedOf(block))
          ..insert('\n');
      case WordParagraph(:final list, :final style, :final align, :final spans):
        insertSpans(delta, spans);
        delta.insert(
          '\n',
          _orNone({
            ParchmentAttribute.paragraphStyle.key: ?style,
            ParchmentAttribute.alignment.key: ?align?.name,
            if (list != null) ...{
              ..._json(
                list.numbered ? ParchmentAttribute.ol : ParchmentAttribute.ul,
              ),
              if (list.level > 0) ParchmentAttribute.indent.key: list.level,
            },
          }),
        );
    }
  }
  return ParchmentDocument.fromDelta(
    delta.isEmpty ? (delta..insert('\n')) : delta,
  );
}

/// Puts a paragraph's [spans] at the end of [delta].
void insertSpans(Delta delta, List<WordSpan> spans) {
  for (final span in spans) {
    switch (span) {
      case WordKept():
        delta.insert(SpanEmbed(_kept, data: _dataOf(span)).toJson());
      case WordText():
        delta.insert(span.text, _orNone(_attributesOf(span)));
    }
  }
}

Map<String, Object?> _attributesOf(WordLook look) => {
  ParchmentAttribute.bold.key: ?look.bold,
  ParchmentAttribute.italic.key: ?look.italic,
  ParchmentAttribute.underline.key: ?look.underline,
  ParchmentAttribute.strikethrough.key: ?look.strikethrough,
  ParchmentAttribute.foregroundColor.key: ?look.color,
  ParchmentAttribute.backgroundColor.key: ?look.highlight,
  ParchmentAttribute.font.key: ?look.font,
  ParchmentAttribute.fontSize.key: ?look.halfPoints,
};

/// The look the editor's [attributes] stand for.
WordLook lookOf(Map<String, Object?>? attributes) {
  T? of<T>(ParchmentAttributeKey<T> attribute) =>
      attributes?[attribute.key] as T?;
  return WordLook(
    bold: of(ParchmentAttribute.bold),
    italic: of(ParchmentAttribute.italic),
    underline: of(ParchmentAttribute.underline),
    strikethrough: of(ParchmentAttribute.strikethrough),
    color: of(ParchmentAttribute.foregroundColor),
    highlight: of(ParchmentAttribute.backgroundColor),
    font: of(ParchmentAttribute.font),
    halfPoints: of(ParchmentAttribute.fontSize),
  );
}

/// The id of the style and the alignment a [line] has of its own.
String? styleOf(ParchmentStyle line) =>
    line.get(ParchmentAttribute.paragraphStyle)?.value;

WordAlign? alignOf(ParchmentStyle line) =>
    WordAlign.values.asNameMap()[line.get(ParchmentAttribute.alignment)?.value];

/// To Parchment, text with no attributes and text with an empty map of them are different, and it
/// refuses the next edit of the latter.
Map<String, Object?>? _orNone(Map<String, Object?> attributes) =>
    attributes.isEmpty ? null : attributes;

Map<String, Object?> _json(ParchmentAttribute<Object?> attribute) => {
  attribute.key: attribute.value,
};

Map<String, Object?> _dataOf(WordKept kept) => {
  'number': kept.number,
  'kind': kept.kind,
  'text': kept.text,
};

Map<String, Object?> _embedOf(WordTable table) =>
    BlockEmbed(_table, data: {_table: table}).toJson();

/// The table [embed] holds, if it does.
WordTable? tableIn(EmbeddableObject embed) =>
    embed.type == _table ? embed.data[_table] as WordTable? : null;

/// The thing kept that [embed] stands for, if it does.
WordKept? keptIn(EmbeddableObject embed) => switch (embed.data) {
  {
    'number': final int number,
    'kind': final String kind,
    'text': final String text,
  }
      when embed.type == _kept =>
    WordKept(number, kind: kind, text: text),
  _ => null,
};

/// What the editor holds, as blocks of a document with [styles].
List<WordBlock> fromEditor(ParchmentDocument document, WordStyles styles) => [
  for (final line in editorLines(document))
    line.between ?? _paragraph(line.attributes, line.spans, styles),
];

/// A line of the editor: its own attributes and its pieces, or what stands there instead of text.
typedef EditorLine = ({
  Map<String, Object?> attributes,
  List<WordSpan> spans,
  WordBlock? between,
});

List<EditorLine> editorLines(ParchmentDocument document) {
  final lines = <EditorLine>[];
  var spans = <WordSpan>[];
  WordBlock? between;
  for (final operation in document.toDelta().toList()) {
    final attributes = operation.attributes ?? const <String, Object?>{};
    final data = operation.data;
    if (data is! String) {
      final embed = data is EmbeddableObject
          ? data
          : EmbeddableObject.fromJson(data as Map<String, dynamic>);
      final kept = keptIn(embed);
      if (kept != null && embed.inline) {
        spans.add(kept);
      } else {
        between = kept ?? tableIn(embed);
      }
      continue;
    }
    for (final (index, line) in data.split('\n').indexed) {
      if (index > 0) {
        lines.add((attributes: attributes, spans: spans, between: between));
        spans = [];
        between = null;
      }
      final text = line.replaceAll(_unwritable, '');
      if (text.isNotEmpty) {
        spans.add(WordText.of(text, lookOf(attributes)));
      }
    }
  }
  return lines;
}

/// What no Office file can hold, and the character a copied embed becomes in plain text.
final _unwritable = RegExp('[\u0000-\u0008\u000a-\u001f\ufffc\ufffe\uffff]');

WordParagraph _paragraph(
  Map<String, Object?> attributes,
  List<WordSpan> spans,
  WordStyles styles,
) {
  final style = attributes[ParchmentAttribute.paragraphStyle.key] as String?;
  final heading = styles.of(style).heading;
  final block = attributes[ParchmentAttribute.block.key];
  final level = attributes[ParchmentAttribute.indent.key] as int? ?? 0;
  final numbered = block == ParchmentAttribute.ol.value;
  return WordParagraph(
    heading: heading,
    list: heading == null && (numbered || block == ParchmentAttribute.ul.value)
        ? (numbered: numbered, level: level.clamp(0, _deepestLevel))
        : null,
    style: style,
    align: WordAlign.values
        .asNameMap()[attributes[ParchmentAttribute.alignment.key]],
    spans: spans,
  );
}

/// The numbers that what a save sent has once it is what the document holds: the server counts all
/// that is kept, and a table's rows and cells, anew.
class Renumbering {
  Renumbering(List<WordBlock> saved) {
    for (final block in saved) {
      switch (block) {
        case WordKept(:final number):
          _count(_kept, number);
        case WordParagraph(:final spans):
          _countKept(_kept, spans);
        case WordTable(:final number, :final rows):
          _count(_kept, number);
          final table = _tables[number] = (rows: {}, cells: {}, kept: {});
          for (final row in rows) {
            _count(table.rows, row.number);
            for (final cell in row.cells) {
              _count(table.cells, cell.number);
              for (final block in cell.blocks) {
                switch (block) {
                  case WordKept(:final number):
                    _count(table.kept, number);
                  case WordParagraph(:final spans):
                    _countKept(table.kept, spans);
                  case WordTable():
                    throw StateError('A table in a cell is only kept.');
                }
              }
            }
          }
      }
    }
  }

  final _kept = <int, int>{};
  final _tables =
      <int, ({Map<int, int> rows, Map<int, int> cells, Map<int, int> kept})>{};

  static void _count(Map<int, int> numbers, int number) =>
      numbers[number] = numbers.length;

  static void _countKept(Map<int, int> numbers, List<WordSpan> spans) {
    for (final kept in spans.whereType<WordKept>()) {
      _count(numbers, kept.number);
    }
  }

  /// Whether anything has another number than among [before], what the document held, or is gone.
  bool changes(List<WordBlock> before) {
    final old = Renumbering(before);
    return !mapEquals(_kept, old._kept) ||
        !setEquals(_tables.keys.toSet(), old._tables.keys.toSet()) ||
        _tables.entries.any((entry) {
          final was = old._tables[entry.key]!;
          return !mapEquals(entry.value.rows, was.rows) ||
              !mapEquals(entry.value.cells, was.cells) ||
              !mapEquals(entry.value.kept, was.kept);
        });
  }

  /// The number of the table that had [number]; one the save didn't have is new to the document.
  int ofTable(int number) => _known(_kept, number);

  /// The number of the cell that had [number] in the [table], both as they were.
  int ofCell(int table, int number) =>
      _known(_tables[table]?.cells ?? const {}, number);

  static int _known(Map<int, int> numbers, int number) =>
      numbers[number] ?? (number < 0 ? number : newNumber());

  /// [blocks] under the new numbers. What is kept but wasn't saved, brought back since by an undo,
  /// is gone.
  List<WordBlock> of(List<WordBlock> blocks) => _anew(blocks, _kept);

  List<WordBlock> _anew(List<WordBlock> blocks, Map<int, int> numbers) {
    WordKept? kept(WordKept kept) => switch (numbers[kept.number]) {
      final number? => WordKept(number, kind: kept.kind, text: kept.text),
      null => null,
    };
    return [
      for (final block in blocks)
        ?switch (block) {
          WordKept() => kept(block),
          WordParagraph() => block.withSpans([
            for (final span in block.spans)
              ?switch (span) {
                WordKept() => kept(span),
                WordText() => span,
              },
          ]),
          WordTable() => _table(block),
        },
    ];
  }

  WordTable _table(WordTable table) {
    final known =
        _tables[table.number] ??
        (rows: const <int, int>{}, cells: const <int, int>{}, kept: const {});
    return WordTable(
      number: ofTable(table.number),
      columns: table.columns,
      rows: [
        for (final row in table.rows)
          WordRow(
            number: _known(known.rows, row.number),
            cells: [
              for (final cell in row.cells)
                cell.copyWith(
                  number: _known(known.cells, cell.number),
                  blocks: cellBlocks(_anew(cell.blocks, known.kept)),
                ),
            ],
          ),
      ],
    );
  }
}

/// Fleather's controller, for only what an Office file is saved with: its shortcuts would also
/// format in ways the file has none for, which a save would silently drop.
abstract class OfficeTextController extends FleatherController {
  OfficeTextController({required super.document})
    : super(autoFormats: AutoFormats(autoFormats: const []));

  // Fleather's own are an extension's, which no subclass could replace.
  bool get canUndo => HistoryHandler(this).canUndo;
  bool get canRedo => HistoryHandler(this).canRedo;
  void undo() => HistoryHandler(this).undo();
  void redo() => HistoryHandler(this).redo();

  bool isOn(ParchmentAttribute<Object?> attribute) =>
      getSelectionStyle().containsSame(attribute);

  void toggle(ParchmentAttribute<Object?> attribute) =>
      formatSelection(isOn(attribute) ? attribute.unset : attribute);

  int get level =>
      getSelectionStyle().get(ParchmentAttribute.indent)?.value ?? 0;

  bool get canIndent;
  bool get canOutdent;

  void indent(int by) {
    final level = this.level + by;
    formatSelection(
      level <= 0
          ? ParchmentAttribute.indent.unset
          : ParchmentAttribute.indent.withLevel(level),
    );
  }
}

class WordController extends OfficeTextController {
  WordController(List<WordBlock> blocks, this.styles)
    : super(document: toEditor(blocks));

  final WordStyles styles;

  /// The table [number] and where it stands; null once it is gone.
  (int, WordTable)? tableOf(int number) {
    for (final (at, table) in _tables) {
      if (table.number == number) {
        return (at, table);
      }
    }
    return null;
  }

  Iterable<(int, WordTable)> get _tables sync* {
    var at = 0;
    for (final operation in document.toDelta().toList()) {
      if (operation.data case final Object data when data is! String) {
        final table = tableIn(
          data is EmbeddableObject
              ? data
              : EmbeddableObject.fromJson(data as Map<String, dynamic>),
        );
        if (table != null) {
          yield (at, table);
        }
      }
      at += operation.length;
    }
  }

  /// Puts [table] in the place of the one of its number.
  void changeTable(WordTable table) {
    final (at, old) = tableOf(table.number)!;
    if (table != old) {
      // Past the editor's rules for typing, which would give the new one a line of its own.
      _change(
        Delta()
          ..retain(at)
          ..insert(_embedOf(table))
          ..delete(1),
      );
    }
  }

  void deleteTable(int number) {
    final (at, _) = tableOf(number)!;
    // The last line of a document can't go.
    final isAll = document.length == 2;
    _change(
      Delta()
        ..retain(at)
        ..delete(isAll ? 1 : 2),
    );
  }

  /// Puts [table] below the line with the cursor, or above that if it is empty, with a paragraph
  /// between it and any other table: Word shows two that touch as one.
  void insertTable(WordTable table) {
    final line = document.lookupLine(selection.extentOffset).node! as LineNode;
    final isEmpty = line.length == 1;
    final at = line.documentOffset + (isEmpty ? 0 : line.length);
    final others = {for (final (start, _) in _tables) start};
    final hasAbove = others.contains(at - 2);
    if (at == document.length) {
      // Nothing goes behind the last line's end, so that becomes the end of the paragraph below.
      final attributes = document.toDelta().last.attributes;
      return _change(
        Delta()
          ..retain(at - 1)
          ..insert(hasAbove ? '\n\n' : '\n', attributes)
          ..insert(_embedOf(table))
          ..insert('\n')
          ..retain(1, attributes?.map((key, _) => MapEntry(key, null))),
      );
    }
    _change(
      Delta()
        ..retain(at)
        ..insert(hasAbove ? '\n' : '')
        ..insert(_embedOf(table))
        ..insert(others.contains(at) ? '\n\n' : '\n'),
    );
  }

  void _change(Delta change) => compose(change, source: ChangeSource.local);

  /// The style of the selected paragraphs; the default one where they differ.
  WordStyle get style => styles.of(styleOf(getSelectionStyle()));

  /// How the selected text looks, its style's part included.
  WordLook get look => _own.over(style.look);

  WordLook get _own => lookOf(getSelectionStyle().toJson());

  WordAlign get align =>
      alignOf(getSelectionStyle()) ?? style.align ?? WordAlign.left;

  static bool? _switch(WordLook look, String key) => switch (key) {
    _ when key == ParchmentAttribute.bold.key => look.bold ?? false,
    _ when key == ParchmentAttribute.italic.key => look.italic ?? false,
    _ when key == ParchmentAttribute.underline.key => look.underline ?? false,
    _ when key == ParchmentAttribute.strikethrough.key =>
      look.strikethrough ?? false,
    _ => null,
  };

  @override
  bool isOn(ParchmentAttribute<Object?> attribute) =>
      _switch(look, attribute.key) ?? super.isOn(attribute);

  @override
  void toggle(ParchmentAttribute<Object?> attribute) {
    final byStyle = _switch(style.look, attribute.key);
    if (byStyle == null) {
      return super.toggle(attribute);
    }
    _set(attribute, !isOn(attribute), byStyle);
  }

  /// Gives the selection [value], or leaves it to the style where that says the same.
  void _set<T>(ParchmentAttribute<T> attribute, T value, T? byStyle) =>
      formatSelection(
        value == byStyle ? attribute.unset : attribute.withValue(value),
      );

  /// Opaque ARGB; null for none.
  void setColor(int? color) => _set(
    ParchmentAttribute.foregroundColor.unset,
    color ?? WordLook.plain,
    style.look.color ?? WordLook.plain,
  );

  void setHighlight(int? color) => _set(
    ParchmentAttribute.backgroundColor.unset,
    color ?? WordLook.plain,
    style.look.highlight ?? WordLook.plain,
  );

  void setFont(String font) =>
      _set(ParchmentAttribute.font.unset, font, style.look.font);

  void setHalfPoints(int size) =>
      _set(ParchmentAttribute.fontSize.unset, size, style.look.halfPoints);

  void setAlign(WordAlign align) => _set(
    ParchmentAttribute.alignment.unset,
    align.name,
    (style.align ?? WordAlign.left).name,
  );

  /// Gives the selected paragraphs [style], and the list that is part of it.
  void setStyle(WordStyle style) {
    final (start, end) = (selection.start, selection.end);
    final listed = this.style.list != null;
    void put(ParchmentAttribute<Object?> attribute) =>
        super.formatText(start, end - start, attribute, notify: false);
    if (style.list case final list?) {
      put(list.numbered ? ParchmentAttribute.ol : ParchmentAttribute.ul);
      put(ParchmentAttribute.indent.withLevel(list.level));
    } else if (style.heading != null || listed) {
      put(ParchmentAttribute.block.unset);
      put(ParchmentAttribute.indent.unset);
    }
    super.formatText(start, end - start, _named(style));
  }

  static ParchmentAttribute<String> _named(WordStyle style) =>
      ParchmentAttribute.paragraphStyle.withValue(
        style.isDefault ? null : style.id,
      );

  bool get inList => isOn(ParchmentAttribute.ul) || isOn(ParchmentAttribute.ol);

  @override
  bool get canIndent => inList && level < _deepestLevel;

  @override
  bool get canOutdent => inList && level > 0;

  static final _formats = {
    ParchmentAttribute.bold.key,
    ParchmentAttribute.italic.key,
    ParchmentAttribute.underline.key,
    ParchmentAttribute.strikethrough.key,
    ParchmentAttribute.foregroundColor.key,
    ParchmentAttribute.backgroundColor.key,
    ParchmentAttribute.font.key,
    ParchmentAttribute.fontSize.key,
    ParchmentAttribute.alignment.key,
    ParchmentAttribute.paragraphStyle.key,
  };

  @override
  void formatText(
    int index,
    int length,
    ParchmentAttribute<dynamic> attribute, {
    bool notify = true,
  }) {
    final bool allowed;
    if (attribute.key == ParchmentAttribute.indent.key) {
      final level = attribute.value as int? ?? 0;
      allowed = attribute.isUnset || (inList && level <= _deepestLevel);
    } else if (attribute.key == ParchmentAttribute.block.key) {
      allowed =
          attribute.isUnset ||
          attribute == ParchmentAttribute.ul ||
          attribute == ParchmentAttribute.ol;
    } else {
      allowed = _formats.contains(attribute.key);
    }
    if (!allowed) {
      return;
    }
    if (attribute.key == ParchmentAttribute.block.key) {
      if (attribute.isUnset) {
        super.formatText(
          index,
          length,
          ParchmentAttribute.indent.unset,
          notify: false,
        );
      } else {
        // A paragraph is a heading or an item, never both.
        for (final heading in _headingsIn(index, length)) {
          super.formatText(
            heading,
            0,
            ParchmentAttribute.paragraphStyle.unset,
            notify: false,
          );
        }
      }
    }
    super.formatText(index, length, attribute, notify: notify);
  }

  /// Where each heading among the lines from [index] on starts.
  List<int> _headingsIn(int index, int length) => [
    for (final node in document.root.children)
      for (final line in node is BlockNode ? node.children : [node])
        if (line is LineNode &&
            line.documentOffset <= index + length &&
            line.documentOffset + line.length > index &&
            styles.of(styleOf(line.style)).heading != null)
          line.documentOffset,
  ];

  @override
  void replaceText(
    int index,
    int length,
    Object data, {
    TextSelection? selection,
  }) {
    final before = document.length;
    super.replaceText(index, length, data, selection: selection);
    // Enter in an empty item ends its list and adds no line.
    if (data != '\n' || document.length != before - length + 1) {
      return;
    }
    final line = document.lookupLine(index + 1).node;
    if (line is! LineNode ||
        line.length != 1 ||
        line.documentOffset != index + 1) {
      return;
    }
    final above = styles.of(styleOf(document.collectStyle(index, 0)));
    // Not every file says what follows a heading, but it is never another one.
    if (above.next != null || above.heading != null) {
      formatText(index + 1, 0, _named(styles.of(above.next)));
    }
  }
}

/// The text of one cell of a table. Its changes go into the document, whose undo is the only one.
class WordCellController extends WordController {
  WordCellController(
    super.blocks,
    super.styles, {
    required this.number,
    required this.of,
  });

  /// The cell's.
  final int number;

  /// The document's controller as it is now: a save may put another in its place.
  final WordController Function() of;

  @override
  bool get canUndo => of().canUndo;

  @override
  bool get canRedo => of().canRedo;

  @override
  void undo() => of().undo();

  @override
  void redo() => of().redo();
}
