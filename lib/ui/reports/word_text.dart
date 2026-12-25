import 'package:bookserver/data/word_document.dart';
import 'package:fleather/fleather.dart';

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
      case WordParagraph(:final heading, :final list, :final spans):
        insertSpans(delta, spans);
        delta.insert(
          '\n',
          _orNone({
            ParchmentAttribute.heading.key: ?heading,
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
      case WordText(:final text, :final bold, :final italic):
        delta.insert(
          text,
          _orNone({
            if (bold) ..._json(ParchmentAttribute.bold),
            if (italic) ..._json(ParchmentAttribute.italic),
          }),
        );
    }
  }
}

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

/// What the editor holds, as blocks.
List<WordBlock> fromEditor(ParchmentDocument document) => [
  for (final line in editorLines(document))
    line.between ?? _paragraph(line.attributes, line.spans),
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
        spans.add(
          WordText(
            text,
            bold: attributes[ParchmentAttribute.bold.key] == true,
            italic: attributes[ParchmentAttribute.italic.key] == true,
          ),
        );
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
) {
  final heading = attributes[ParchmentAttribute.heading.key] as int?;
  final block = attributes[ParchmentAttribute.block.key];
  final level = attributes[ParchmentAttribute.indent.key] as int? ?? 0;
  final numbered = block == ParchmentAttribute.ol.value;
  return WordParagraph(
    heading: heading,
    list: heading == null && (numbered || block == ParchmentAttribute.ul.value)
        ? (numbered: numbered, level: level.clamp(0, _deepestLevel))
        : null,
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
        WordParagraph(:final heading, :final list, :final spans) =>
          WordParagraph(
            heading: heading,
            list: list,
            spans: [
              for (final span in spans)
                ?switch (span) {
                  WordKept() => anew(span),
                  WordText() => span,
                },
            ],
          ),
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
/// underline, and indent any paragraph, which a save would silently drop.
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
  WordController(List<WordBlock> blocks) : super(document: toEditor(blocks));

  /// 1 to 6; null for text.
  void setHeading(int? level) => formatSelection(switch (level) {
    1 => ParchmentAttribute.h1,
    2 => ParchmentAttribute.h2,
    3 => ParchmentAttribute.h3,
    4 => ParchmentAttribute.h4,
    5 => ParchmentAttribute.h5,
    6 => ParchmentAttribute.h6,
    _ => ParchmentAttribute.heading.unset,
  });

  int? get heading =>
      getSelectionStyle().get(ParchmentAttribute.heading)?.value;

  bool get inList => isOn(ParchmentAttribute.ul) || isOn(ParchmentAttribute.ol);

  @override
  bool get canIndent => inList && level < _deepestLevel;

  @override
  bool get canOutdent => inList && level > 0;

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
      allowed = {
        ParchmentAttribute.bold.key,
        ParchmentAttribute.italic.key,
        ParchmentAttribute.heading.key,
      }.contains(attribute.key);
    }
    if (!allowed) {
      return;
    }
    // A paragraph is a heading or an item, never both, and only an item is indented.
    final makesHeading =
        attribute.key == ParchmentAttribute.heading.key && !attribute.isUnset;
    final changesList = attribute.key == ParchmentAttribute.block.key;
    for (final other in [
      if (makesHeading) ParchmentAttribute.block.unset,
      if (makesHeading || (changesList && attribute.isUnset))
        ParchmentAttribute.indent.unset,
      if (changesList && !attribute.isUnset) ParchmentAttribute.heading.unset,
    ]) {
      super.formatText(index, length, other, notify: false);
    }
    super.formatText(index, length, attribute, notify: notify);
  }
}
