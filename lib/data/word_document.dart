import 'package:bookserver/data/reports_api.dart';
import 'package:flutter/foundation.dart';

/// Why a Word document can only be read.
enum WordReadOnly {
  signed,
  protected,
  strict;

  /// Null for a document that can be saved; a reason this app doesn't know counts as
  /// [WordReadOnly.protected].
  static WordReadOnly? fromJson(Object? json) => switch (json) {
    null => null,
    'signed' => signed,
    'strict' => strict,
    _ => protected,
  };
}

/// A Word document as its file was at [revision].
class WordDocument {
  const WordDocument({
    required this.summary,
    required this.revision,
    required this.readOnly,
    required this.blocks,
  });

  final ReportSummary summary;
  final int revision;
  final WordReadOnly? readOnly;
  final List<WordBlock> blocks;

  static WordDocument fromJson(Object? json) => switch (json) {
    {'revision': final int revision, 'blocks': final List<Object?> blocks} =>
      WordDocument(
        summary: ReportSummary.fromJson(json),
        revision: revision,
        readOnly: WordReadOnly.fromJson(json['read_only']),
        blocks: [for (final block in blocks) WordBlock.fromJson(block)],
      ),
    _ => throw const FormatException('Not a Word document.'),
  };
}

/// A paragraph, or a [WordKept] that stands between paragraphs, such as a table.
@immutable
sealed class WordBlock {
  const WordBlock();

  Map<String, Object?> toJson();

  static WordBlock fromJson(Object? json) => switch (json) {
    {'type': 'kept'} => WordKept.fromJson(json),
    {'type': 'paragraph', 'spans': final List<Object?> spans} => WordParagraph(
      heading: json['heading'] as int?,
      list: switch (json['list']) {
        {'kind': final String kind, 'level': final int level} => (
          numbered: kind == 'number',
          level: level,
        ),
        _ => null,
      },
      spans: [for (final span in spans) WordSpan.fromJson(span)],
    ),
    _ => throw const FormatException('Not a block of a Word document.'),
  };
}

/// The list a paragraph is an item of, and how deep in it: 0 for the outermost.
typedef WordList = ({bool numbered, int level});

final class WordParagraph extends WordBlock {
  const WordParagraph({this.heading, this.list, this.spans = const []});

  /// 1 to 6.
  final int? heading;
  final WordList? list;
  final List<WordSpan> spans;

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
    'spans': [for (final span in spans) span.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      other is WordParagraph &&
      other.heading == heading &&
      other.list == list &&
      listEquals(other.spans, spans);

  @override
  int get hashCode => Object.hash(heading, list, Object.hashAll(spans));
}

/// A piece of a paragraph.
@immutable
sealed class WordSpan {
  Map<String, Object?> toJson();

  static WordSpan fromJson(Object? json) => switch (json) {
    {'type': 'kept'} => WordKept.fromJson(json),
    {'type': 'text', 'text': final String text} => WordText(
      text,
      bold: json['bold'] == true,
      italic: json['italic'] == true,
    ),
    _ => throw const FormatException('Not a piece of a paragraph.'),
  };
}

final class WordText implements WordSpan {
  const WordText(this.text, {this.bold = false, this.italic = false});

  final String text;
  final bool bold;
  final bool italic;

  @override
  Map<String, Object?> toJson() => {
    'type': 'text',
    'text': text,
    'bold': bold,
    'italic': italic,
  };

  @override
  bool operator ==(Object other) =>
      other is WordText &&
      other.text == text &&
      other.bold == bold &&
      other.italic == italic;

  @override
  int get hashCode => Object.hash(text, bold, italic);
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
