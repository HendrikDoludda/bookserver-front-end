import 'package:bookserver/data/word_document.dart';
import 'package:fleather/fleather.dart';
import 'package:flutter/widgets.dart' show TextSelection;

/// The type of an embed that stands for a [WordKept].
const _kept = 'kept';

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

/// What [embed] stands for; null for any the app didn't put there.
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
  WordKept? between,
});

List<EditorLine> editorLines(ParchmentDocument document) {
  final lines = <EditorLine>[];
  var spans = <WordSpan>[];
  WordKept? between;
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
        between = kept;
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

/// [blocks] with what is kept in them under the numbers it has once [saved] is what the document
/// holds: the server counts what is there anew. What [saved] lacks, brought back since by an undo,
/// is gone.
List<WordBlock> renumbered(List<WordBlock> blocks, List<WordBlock> saved) {
  final numbers = <int, int>{};
  for (final kept in _keptOf(saved)) {
    numbers[kept.number] = numbers.length;
  }
  WordKept? anew(WordKept kept) => switch (numbers[kept.number]) {
    final number? => WordKept(number, kind: kept.kind, text: kept.text),
    null => null,
  };
  return [
    for (final block in blocks)
      ?switch (block) {
        WordKept() => anew(block),
        WordParagraph() => block.withSpans([
          for (final span in block.spans)
            ?switch (span) {
              WordKept() => anew(span),
              WordText() => span,
            },
        ]),
      },
  ];
}

Iterable<WordKept> _keptOf(List<WordBlock> blocks) sync* {
  for (final block in blocks) {
    switch (block) {
      case WordKept():
        yield block;
      case WordParagraph(:final spans):
        yield* spans.whereType<WordKept>();
    }
  }
}

/// Whether [blocks] keep everything [before] did.
bool keepsAll(List<WordBlock> blocks, List<WordBlock> before) =>
    _keptOf(blocks).length == _keptOf(before).length;

/// Fleather's controller, for only what an Office file is saved with: its shortcuts would also
/// format in ways the file has none for, which a save would silently drop.
abstract class OfficeTextController extends FleatherController {
  OfficeTextController({required super.document})
    : super(autoFormats: AutoFormats(autoFormats: const []));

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
