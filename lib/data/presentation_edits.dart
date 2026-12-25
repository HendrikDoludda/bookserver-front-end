import 'package:bookserver/data/presentation.dart';
import 'package:bookserver/data/slide_preview.dart';
import 'package:bookserver/data/word_document.dart';
import 'package:flutter/foundation.dart';

/// The changes to a presentation that aren't in its file yet, over all its slides.
class PresentationEdits extends ChangeNotifier {
  PresentationEdits(Presentation presentation) {
    _read(presentation);
  }

  /// Every text that is edited, as the file has it.
  final _inFile = <TextPlace, SlideText>{};

  /// Only the texts that differ from the file.
  final _now = <TextPlace, List<SlideParagraph>>{};

  bool get isNotEmpty => _now.isNotEmpty;

  void _read(Presentation presentation) {
    _inFile.clear();
    for (final (slide, shown) in presentation.slides.indexed) {
      for (final text in [
        for (final shape in shown.shapes) ...[
          ?shape.text,
          ...?shape.table?.cells.map((cell) => cell.text),
        ],
        ?shown.notes,
      ]) {
        if (text.number case final number?) {
          _inFile[(slide: slide, text: number)] = text;
        }
      }
    }
  }

  /// What the text at [place] says, changes included; null when there is none.
  List<SlideParagraph>? textAt(TextPlace place) =>
      _now[place] ?? _inFile[place]?.plain;

  /// [text] of the slide [slide] as it looks with its changes.
  SlideText shown(int slide, SlideText text) {
    final number = text.number;
    final now = number == null ? null : _now[(slide: slide, text: number)];
    return now == null ? text : preview(text, now);
  }

  void change(TextPlace place, List<SlideParagraph> paragraphs) {
    if (listEquals(paragraphs, _inFile[place]!.plain)) {
      _now.remove(place);
    } else {
      _now[place] = paragraphs;
    }
    notifyListeners();
  }

  /// The changes to save; [saved] says when they are in the file.
  List<TextChange> send() => [
    for (final MapEntry(key: place, value: paragraphs) in _now.entries)
      TextChange(place, paragraphs),
  ];

  /// The changes [sent] are in the file, which is now [presentation]. What was typed since stays
  /// unsaved. Answers the texts in which what is kept has other numbers now.
  Set<TextPlace> saved(List<TextChange> sent, Presentation presentation) {
    final before = Map.of(_inFile);
    _read(presentation);
    final recounted = <TextPlace>{};
    for (final TextChange(:place, :paragraphs) in sent) {
      final old = before[place]!.plain;
      var now = _now.remove(place) ?? old;
      if (_keptIn(paragraphs).length != _keptIn(old).length) {
        recounted.add(place);
        now = _renumbered(now, paragraphs);
      }
      if (_inFile[place] case final file? when !listEquals(now, file.plain)) {
        _now[place] = now;
      }
    }
    // Another program can't have changed the file meanwhile, but its slides are not ours to trust.
    _now.removeWhere((place, _) => !_inFile.containsKey(place));
    notifyListeners();
    return recounted;
  }
}

Iterable<WordKept> _keptIn(List<SlideParagraph> paragraphs) =>
    paragraphs.expand((paragraph) => paragraph.spans).whereType<WordKept>();

/// [paragraphs] with what is kept in them under the numbers it has once [saved] is what the text
/// says; what [saved] lacks, brought back since by an undo, is gone.
List<SlideParagraph> _renumbered(
  List<SlideParagraph> paragraphs,
  List<SlideParagraph> saved,
) {
  final numbers = <int, int>{};
  for (final kept in _keptIn(saved)) {
    numbers[kept.number] = numbers.length;
  }
  return [
    for (final paragraph in paragraphs)
      SlideParagraph(paragraph.level, [
        for (final span in paragraph.spans)
          ?switch (span) {
            WordKept(:final number, :final kind, :final text) =>
              switch (numbers[number]) {
                final number? => WordKept(number, kind: kind, text: text),
                null => null,
              },
            WordText() => span,
          },
      ]),
  ];
}
