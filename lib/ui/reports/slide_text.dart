import 'package:bookserver/data/presentation.dart';
import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/ui/reports/word_text.dart';
import 'package:fleather/fleather.dart';

/// [paragraphs] as the editor holds them. A bullet is left out: what has one is decided by the
/// level and the slide's design, and the editor would let it be deleted.
ParchmentDocument _toEditor(List<SlideParagraph> paragraphs) {
  final delta = Delta();
  for (final SlideParagraph(:level, :spans) in paragraphs) {
    insertSpans(delta, [
      for (final span in spans)
        switch (span) {
          WordText(:final text, :final bold, :final italic) => WordText(
            text,
            bold: bold ?? false ? true : null,
            italic: italic ?? false ? true : null,
          ),
          WordKept() => span,
        },
    ]);
    delta.insert(
      '\n',
      level > 0 ? {ParchmentAttribute.indent.key: level} : null,
    );
  }
  return ParchmentDocument.fromDelta(
    delta.isEmpty ? (delta..insert('\n')) : delta,
  );
}

/// What the editor holds, as paragraphs of a slide.
List<SlideParagraph> slideParagraphs(ParchmentDocument document) => [
  for (final line in editorLines(document))
    SlideParagraph(
      (line.attributes[ParchmentAttribute.indent.key] as int? ?? 0).clamp(
        0,
        SlideParagraph.deepestLevel,
      ),
      line.spans,
    ),
];

/// The editor of one text of a slide.
class SlideTextController extends OfficeTextController {
  SlideTextController(List<SlideParagraph> paragraphs)
    : super(document: _toEditor(paragraphs));

  @override
  bool get canIndent => level < SlideParagraph.deepestLevel;

  @override
  bool get canOutdent => level > 0;

  @override
  void formatText(
    int index,
    int length,
    ParchmentAttribute<dynamic> attribute, {
    bool notify = true,
  }) {
    final allowed = {
      ParchmentAttribute.bold.key,
      ParchmentAttribute.italic.key,
      ParchmentAttribute.indent.key,
    }.contains(attribute.key);
    if (allowed) {
      super.formatText(index, length, attribute, notify: notify);
    }
  }
}
