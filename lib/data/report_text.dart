import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show immutable;

/// A line of a report, by the id it keeps while its text changes.
@immutable
class ReportLine {
  const ReportLine(this.id, this.text);

  final String id;
  final String text;

  Map<String, Object?> toJson() => {'id': id, 'text': text};

  static List<ReportLine> listFromJson(Object? json) => switch (json) {
    final List<Object?> lines => [
      for (final line in lines)
        switch (line) {
          {'id': final String id, 'text': final String text} => ReportLine(
            id,
            text,
          ),
          _ => throw const FormatException("Not a report's line."),
        },
    ],
    _ => throw const FormatException("Not a report's lines."),
  };

  @override
  bool operator ==(Object other) =>
      other is ReportLine && other.id == id && other.text == text;

  @override
  int get hashCode => Object.hash(id, text);

  @override
  String toString() => '$id: $text';
}

/// One small change of a report.
@immutable
sealed class ReportEdit {
  const ReportEdit(this.line);

  /// The id of the line it changes.
  final String line;

  Map<String, Object?> toJson();

  static ReportEdit fromJson(Object? json) => switch (json) {
    {
      'type': 'insert',
      'line': final String line,
      'after': final String? after,
      'text': final String text,
    } =>
      InsertLine(line, after: after, text: text),
    {'type': 'edit', 'line': final String line, 'text': final String text} =>
      EditLine(line, text),
    {'type': 'delete', 'line': final String line} => DeleteLine(line),
    _ => throw const FormatException('Not an edit of a report.'),
  };
}

final class InsertLine extends ReportEdit {
  const InsertLine(super.line, {required this.after, required this.text});

  /// The line it goes below; null for the top.
  final String? after;
  final String text;

  @override
  Map<String, Object?> toJson() => {
    'type': 'insert',
    'line': line,
    'after': after,
    'text': text,
  };

  @override
  bool operator ==(Object other) =>
      other is InsertLine &&
      other.line == line &&
      other.after == after &&
      other.text == text;

  @override
  int get hashCode => Object.hash(line, after, text);

  @override
  String toString() => 'insert $line after $after: $text';
}

final class EditLine extends ReportEdit {
  const EditLine(super.line, this.text);

  final String text;

  @override
  Map<String, Object?> toJson() => {'type': 'edit', 'line': line, 'text': text};

  @override
  bool operator ==(Object other) =>
      other is EditLine && other.line == line && other.text == text;

  @override
  int get hashCode => Object.hash(line, text);

  @override
  String toString() => 'edit $line: $text';
}

final class DeleteLine extends ReportEdit {
  const DeleteLine(super.line);

  @override
  Map<String, Object?> toJson() => {'type': 'delete', 'line': line};

  @override
  bool operator ==(Object other) => other is DeleteLine && other.line == line;

  @override
  int get hashCode => line.hashCode;

  @override
  String toString() => 'delete $line';
}

/// An edit that names a line these lines don't have, or adds one they do.
class EditDoesNotFit implements Exception {
  const EditDoesNotFit();
}

final _random = math.Random.secure();

/// A new id for a line or an edit, one no other device makes.
String newReportId() => [
  for (var i = 0; i < 16; i++)
    _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
].join();

/// The text [lines] make. No lines and one empty line make the same one.
String textOf(List<ReportLine> lines) =>
    [for (final line in lines) line.text].join('\n');

/// [text] with every line break as `\n`, the only one a report's lines are split at.
String withPlainBreaks(String text) => text.contains('\r')
    ? text.replaceAll('\r\n', '\n').replaceAll('\r', '\n')
    : text;

/// The most cells the table comparing two texts gets, two bytes each: beyond, as when a whole long
/// text is replaced, its lines are paired by their place alone.
const _mostCells = 4000000;

/// [text] as lines, each the one of [known] it is or was made of, so that it keeps that line's id;
/// the others get one from [newId].
List<ReportLine> linesOf(
  String text,
  List<ReportLine> known, {
  String Function() newId = newReportId,
}) {
  if (text.isEmpty && known.isEmpty) {
    return const [];
  }
  final texts = text.split('\n');
  final ids = List<String?>.filled(texts.length, null);
  var top = 0;
  while (top < texts.length &&
      top < known.length &&
      texts[top] == known[top].text) {
    ids[top] = known[top].id;
    top++;
  }
  var knownEnd = known.length;
  var end = texts.length;
  while (end > top &&
      knownEnd > top &&
      texts[end - 1] == known[knownEnd - 1].text) {
    end--;
    knownEnd--;
    ids[end] = known[knownEnd].id;
  }

  /// Between two unchanged lines, the first changed line was made of the first one there.
  void pair(int knownFrom, int knownTo, int from, int to) {
    for (var k = knownFrom, i = from; k < knownTo && i < to; k++, i++) {
      ids[i] = known[k].id;
    }
  }

  var knownFrom = top;
  var from = top;
  for (final (k, i) in _unchanged(known, top, knownEnd, texts, top, end)) {
    pair(knownFrom, k, from, i);
    ids[i] = known[k].id;
    knownFrom = k + 1;
    from = i + 1;
  }
  pair(knownFrom, knownEnd, from, end);
  return [
    for (final (i, line) in texts.indexed) ReportLine(ids[i] ?? newId(), line),
  ];
}

/// The longest run of lines with the same text in both ranges, in order: a longest common
/// subsequence. Empty past [_mostCells].
List<(int, int)> _unchanged(
  List<ReportLine> known,
  int knownFrom,
  int knownTo,
  List<String> texts,
  int from,
  int to,
) {
  final rows = knownTo - knownFrom;
  final columns = to - from;
  if (rows == 0 || columns == 0 || (rows + 1) * (columns + 1) > _mostCells) {
    return const [];
  }
  final width = columns + 1;
  // Each cell: how many lines are common from its row and column on.
  final common = Uint16List((rows + 1) * width);
  for (var row = rows - 1; row >= 0; row--) {
    for (var column = columns - 1; column >= 0; column--) {
      common[row * width +
          column] = known[knownFrom + row].text == texts[from + column]
          ? common[(row + 1) * width + column + 1] + 1
          : math.max(
              common[(row + 1) * width + column],
              common[row * width + column + 1],
            );
    }
  }
  final pairs = <(int, int)>[];
  var row = 0;
  var column = 0;
  while (row < rows && column < columns) {
    if (known[knownFrom + row].text == texts[from + column]) {
      pairs.add((knownFrom + row, from + column));
      row++;
      column++;
    } else if (common[(row + 1) * width + column] >=
        common[row * width + column + 1]) {
      row++;
    } else {
      column++;
    }
  }
  return pairs;
}

/// The edits that make [to] of [from]; the lines both have are in the same order in both.
List<ReportEdit> editsBetween(List<ReportLine> from, List<ReportLine> to) {
  final before = {for (final line in from) line.id: line.text};
  final kept = {for (final line in to) line.id};
  String? above;
  final edits = <ReportEdit>[
    // First, so that a full report has room for what replaces them.
    for (final line in from)
      if (!kept.contains(line.id)) DeleteLine(line.id),
  ];
  for (final line in to) {
    final text = before[line.id];
    if (text == null) {
      edits.add(InsertLine(line.id, after: above, text: line.text));
    } else if (text != line.text) {
      edits.add(EditLine(line.id, line.text));
    }
    above = line.id;
  }
  return edits;
}

/// [lines] after [edits]; an [EditDoesNotFit] when one of them can't be meant for these lines.
List<ReportLine> withEdits(List<ReportLine> lines, Iterable<ReportEdit> edits) {
  // By id, each line naming the one below it, so that no edit renumbers or searches the others.
  const top = '';
  final texts = {for (final line in lines) line.id: line.text};
  final below = <String, String?>{};
  final above = <String, String>{};
  var last = top;
  for (final line in lines) {
    below[last] = line.id;
    above[line.id] = last;
    last = line.id;
  }
  for (final edit in edits) {
    final id = edit.line;
    switch (edit) {
      case InsertLine(:final after, :final text):
        if (texts.containsKey(id) ||
            (after != null && !texts.containsKey(after))) {
          throw const EditDoesNotFit();
        }
        final place = after ?? top;
        final next = below[place];
        below[place] = id;
        above[id] = place;
        below[id] = next;
        if (next != null) {
          above[next] = id;
        }
        texts[id] = text;
      case EditLine(:final text):
        if (!texts.containsKey(id)) {
          throw const EditDoesNotFit();
        }
        texts[id] = text;
      case DeleteLine():
        if (!texts.containsKey(id)) {
          throw const EditDoesNotFit();
        }
        final place = above.remove(id)!;
        final next = below.remove(id);
        below[place] = next;
        if (next != null) {
          above[next] = place;
        }
        texts.remove(id);
    }
  }
  return [
    for (var id = below[top]; id != null; id = below[id])
      ReportLine(id, texts[id]!),
  ];
}

/// A text carried over to lines that changed under it: the new [text], and where a place in the
/// old one is in it.
class CarriedText {
  CarriedText._(this.text, this._old, this._starts, this._places);

  final String text;

  /// The old text's lines.
  final List<String> _old;

  /// Where each of the new text's lines starts.
  final List<int> _starts;

  /// For each old line, the new one it became; for one that is gone, the one above it, -1 at the
  /// top. The flag says which.
  final List<(int, bool)> _places;

  late final _new = text.split('\n');

  /// The place in [text] of [offset] in the old text.
  int placeOf(int offset) {
    var line = 0;
    var column = math.max(0, offset);
    while (line < _old.length - 1 && column > _old[line].length) {
      column -= _old[line].length + 1;
      line++;
    }
    if (line >= _places.length) {
      return math.min(column, text.length);
    }
    final (place, still) = _places[line];
    if (place < 0) {
      return 0;
    }
    if (!still) {
      return _starts[place] + _new[place].length;
    }
    return _starts[place] + _columnIn(_old[line], _new[place], column);
  }

  /// [column] of [before] in [after]: the same distance from the end where only what is ahead of
  /// it changed.
  static int _columnIn(String before, String after, int column) {
    if (before == after) {
      return math.min(column, after.length);
    }
    final shorter = math.min(before.length, after.length);
    var same = 0;
    while (same < shorter && before[same] == after[same]) {
      same++;
    }
    if (column <= same) {
      return column;
    }
    var sameAtEnd = 0;
    while (sameAtEnd < shorter - same &&
        before[before.length - 1 - sameAtEnd] ==
            after[after.length - 1 - sameAtEnd]) {
      sameAtEnd++;
    }
    final toEnd = before.length - column;
    return toEnd <= sameAtEnd ? after.length - toEnd : after.length - sameAtEnd;
  }
}

/// Makes on [to] the changes that made [text] of [from]. No text is lost: a line changed on both
/// sides stays as [to] has it, the change here below it as a line of its own; one changed here but
/// gone from [to] comes back; one deleted here but changed in [to] stays.
CarriedText carriedOver(
  String text, {
  required List<ReportLine> from,
  required List<ReportLine> to,
}) {
  final here = linesOf(text, from);
  final before = {for (final line in from) line.id: line.text};
  final there = {for (final line in to) line.id: line.text};
  final hereById = {for (final (i, line) in here.indexed) line.id: i};

  /// What is only here, by the line of [to] it goes below, '' for the top.
  final added = <String, List<int>>{};
  final gone = <int>{};
  var above = '';
  for (final (i, line) in here.indexed) {
    if (there.containsKey(line.id)) {
      above = line.id;
    } else if (before[line.id] == line.text) {
      gone.add(i);
    } else {
      (added[above] ??= []).add(i);
    }
  }

  final lines = <String>[];
  final places = List<int?>.filled(here.length, null);
  void addBelow(String id) {
    for (final i in added[id] ?? const <int>[]) {
      places[i] = lines.length;
      lines.add(here[i].text);
    }
  }

  addBelow('');
  for (final line in to) {
    final i = hereById[line.id];
    final known = before[line.id];
    if (i == null) {
      if (known != line.text) {
        lines.add(line.text);
      }
      continue;
    }
    final mine = here[i].text;
    places[i] = lines.length;
    if (mine == known || mine == line.text) {
      lines.add(line.text);
    } else if (line.text == known) {
      lines.add(mine);
    } else {
      lines.add(line.text);
      places[i] = lines.length;
      lines.add(mine);
    }
    addBelow(line.id);
  }

  final starts = <int>[];
  var start = 0;
  for (final line in lines) {
    starts.add(start);
    start += line.length + 1;
  }
  var last = -1;
  return CarriedText._(lines.join('\n'), text.split('\n'), starts, [
    for (final (i, place) in places.indexed)
      if (gone.contains(i) || place == null)
        (last, false)
      else
        (last = place, true),
  ]);
}
