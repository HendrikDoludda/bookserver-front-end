import 'dart:math';

import 'package:bookserver/data/presentation.dart';
import 'package:bookserver/data/word_document.dart';

/// How far in a level stands from the one above it, where the text shows none to go by: as
/// PowerPoint's own designs have it.
const _step = 27.0;

/// [text] once it says [now], as far as that can be told before the server has written it: what
/// stayed keeps its look, and what is new looks like what it stands beside.
SlideText preview(SlideText text, List<SlideParagraph> now) {
  final before = text.paragraphs;
  if (before.isEmpty) {
    return text;
  }
  final was = text.plain;
  final (:start, :end) = _unchanged(was, now);
  final shown = [...before.take(start)];
  for (var index = start; index < now.length - end; index++) {
    // The changed ones line up from the first on; more than there were go on like the last.
    final last = max(was.length - end - 1, start - 1).clamp(0, was.length - 1);
    shown.add(_changed(before[min(index, last)], now[index], before));
  }
  shown.addAll(before.skip(before.length - end));
  return text.withParagraphs(_counted(shown));
}

ShownParagraph _changed(
  ShownParagraph like,
  SlideParagraph now,
  List<ShownParagraph> all,
) {
  final sameLevel = all.where((other) => other.level == now.level);
  final moved = now.level != like.level;
  final model = moved ? sameLevel.firstOrNull : like;
  // An empty paragraph shows no bullet, so whether it will have one is told by others.
  final signed = model != null && model.spans.isNotEmpty
      ? model
      : [...sameLevel, like].where((one) => one.bullet != null).firstOrNull;
  return ShownParagraph(
    level: now.level,
    align: like.align,
    margin: model?.margin ?? like.margin + (now.level - like.level) * _step,
    indent: model?.indent ?? like.indent,
    before: like.before,
    line: like.line,
    bullet: now.spans.isEmpty ? null : signed?.bullet,
    numbered: signed?.numbered ?? false,
    look: like.look,
    spans: _spans(like, now.spans),
  );
}

/// [now] with the looks [like] has: letters at its start and its end keep theirs, those between
/// take that of the letter before.
List<ShownSpan> _spans(ShownParagraph like, List<WordSpan> now) {
  final old = _letters([for (final piece in like.spans) piece.span]);
  final looks = [
    for (final piece in like.spans)
      for (final _ in _lettersOf(piece.span)) piece.look,
  ];
  final letters = _letters(now);
  final (:start, :end) = _unchanged(old, letters);
  final shown = <ShownSpan>[];
  var at = 0;
  SlideLook lookAt(int index) {
    if (index < start) {
      return looks[index];
    }
    if (index >= letters.length - end) {
      return looks[index - letters.length + looks.length];
    }
    return start > 0 ? looks[start - 1] : looks.firstOrNull ?? like.look;
  }

  for (final span in now) {
    switch (span) {
      case WordKept():
        shown.add((span: span, look: lookAt(at)));
        at++;
      case WordText(:final text, :final bold, :final italic):
        final units = text.length;
        for (var from = 0; from < units;) {
          final look = lookAt(at + from);
          var to = from + 1;
          while (to < units && lookAt(at + to) == look) {
            to++;
          }
          final part = WordText(
            text.substring(from, to),
            bold: bold,
            italic: italic,
          );
          shown.add((span: part, look: look));
          from = to;
        }
        at += units;
    }
  }
  return shown;
}

List<Object> _letters(List<WordSpan> spans) => [
  for (final span in spans) ..._lettersOf(span),
];

/// What is compared of [span]: each letter, whatever its look, or what is kept as a whole.
List<Object> _lettersOf(WordSpan span) => switch (span) {
  WordKept() => [span],
  WordText(:final text) => text.codeUnits,
};

/// How many are the same at the start and at the end of [old] and [now].
({int start, int end}) _unchanged(List<Object> old, List<Object> now) {
  final most = min(old.length, now.length);
  var start = 0;
  while (start < most && old[start] == now[start]) {
    start++;
  }
  var end = 0;
  while (end < most - start &&
      old[old.length - 1 - end] == now[now.length - 1 - end]) {
    end++;
  }
  return (start: start, end: end);
}

final _number = RegExp(r'^(\D*)(\d+)(\D*)$');

/// [paragraphs] with their numbers counted on; letters and Roman numbers stay until the server
/// counts them.
List<ShownParagraph> _counted(List<ShownParagraph> paragraphs) {
  final counts = <int, int>{};
  return [
    for (final one in paragraphs)
      () {
        if (one.spans.isEmpty) {
          return one;
        }
        counts.removeWhere((level, _) => level > one.level);
        final number = one.numbered
            ? _number.firstMatch(one.bullet ?? '')
            : null;
        if (number == null) {
          counts.remove(one.level);
          return one;
        }
        final count = switch (counts[one.level]) {
          final last? => last + 1,
          null => int.parse(number[2]!),
        };
        counts[one.level] = count;
        return ShownParagraph(
          level: one.level,
          align: one.align,
          margin: one.margin,
          indent: one.indent,
          before: one.before,
          line: one.line,
          bullet: '${number[1]}$count${number[3]}',
          numbered: true,
          look: one.look,
          spans: one.spans,
        );
      }(),
  ];
}
