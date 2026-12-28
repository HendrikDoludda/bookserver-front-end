import 'package:bookserver/data/reports_api.dart';
import 'package:bookserver/data/word_document.dart';
import 'package:flutter/foundation.dart';

/// A PowerPoint file as it was at [revision]. All lengths in it are in points.
class Presentation implements OfficeDocument {
  const Presentation({
    required this.summary,
    required this.revision,
    required this.readOnly,
    required this.width,
    required this.height,
    required this.slides,
  });

  @override
  final ReportSummary summary;
  final int revision;
  @override
  final DocumentReadOnly? readOnly;
  final double width;
  final double height;
  final List<Slide> slides;

  static Presentation fromJson(Object? json) => switch (json) {
    {
      'revision': final int revision,
      'width': final num width,
      'height': final num height,
      'backdrops': final List<Object?> backdrops,
      'slides': final List<Object?> slides,
    } =>
      () {
        final behind = [
          for (final shapes in backdrops)
            [
              for (final shape in shapes! as List<Object?>)
                SlideShape.fromJson(shape),
            ],
        ];
        return Presentation(
          summary: ReportSummary.fromJson(json),
          revision: revision,
          readOnly: DocumentReadOnly.fromJson(json['read_only']),
          width: width.toDouble(),
          height: height.toDouble(),
          slides: [for (final slide in slides) Slide.fromJson(slide, behind)],
        );
      }(),
    _ => throw const FormatException('Not a presentation.'),
  };
}

class Slide {
  const Slide({
    this.hidden = false,
    this.background = 0xFFFFFFFF,
    this.backgroundPicture,
    this.behind = const [],
    this.shapes = const [],
    this.notes,
  });

  /// Whether PowerPoint leaves it out when it shows the presentation.
  final bool hidden;

  /// A colour, as every colour here, as `0xAARRGGBB`.
  final int background;
  final int? backgroundPicture;

  /// What its layout puts behind its own [shapes], the lowest first as there.
  final List<SlideShape> behind;
  final List<SlideShape> shapes;

  /// Null for a slide without any.
  final SlideText? notes;

  static Slide fromJson(Object? json, List<List<SlideShape>> backdrops) =>
      switch (json) {
        {
          'hidden': final bool hidden,
          'background': final int background,
          'shapes': final List<Object?> shapes,
        } =>
          Slide(
            hidden: hidden,
            background: background,
            backgroundPicture: json['background_picture'] as int?,
            behind: switch (json['backdrop']) {
              final int backdrop => backdrops[backdrop],
              _ => const [],
            },
            shapes: [for (final shape in shapes) SlideShape.fromJson(shape)],
            notes: SlideText.fromJsonOrNull(json['notes']),
          ),
        _ => throw const FormatException('Not a slide.'),
      };
}

/// What a shape is drawn as; one this app doesn't know is a [rectangle].
enum SlideForm { rectangle, rounded, ellipse, falling, rising }

/// A place on a slide; [rotation] is around its middle, clockwise, in degrees.
typedef SlideFrame = ({
  double x,
  double y,
  double width,
  double height,
  double rotation,
});

class SlideShape {
  const SlideShape({
    required this.frame,
    this.form = SlideForm.rectangle,
    this.fill,
    this.line,
    this.picture,
    this.cropped = false,
    this.text,
    this.table,
    this.placeholder,
  });

  final SlideFrame frame;
  final SlideForm form;
  final int? fill;
  final ({int color, double width})? line;

  /// The number the server knows the picture by.
  final int? picture;
  final bool cropped;
  final SlideText? text;
  final SlideTable? table;

  /// The server's word for what it is, such as `chart`, when it can only be named.
  final String? placeholder;

  static SlideShape fromJson(Object? json) => switch (json) {
    {
      'frame': {
        'x': final num x,
        'y': final num y,
        'width': final num width,
        'height': final num height,
        'rotation': final num rotation,
      },
    } =>
      SlideShape(
        frame: (
          x: x.toDouble(),
          y: y.toDouble(),
          width: width.toDouble(),
          height: height.toDouble(),
          rotation: rotation.toDouble(),
        ),
        form: SlideForm.values.asNameMap()[json['form']] ?? SlideForm.rectangle,
        fill: json['fill'] as int?,
        line: switch (json['line']) {
          {'color': final int color, 'width': final num width} => (
            color: color,
            width: width.toDouble(),
          ),
          _ => null,
        },
        picture: json['picture'] as int?,
        cropped: json['cropped'] == true,
        text: SlideText.fromJsonOrNull(json['text']),
        table: switch (json['table']) {
          null => null,
          final table => SlideTable.fromJson(table),
        },
        placeholder: json['placeholder'] as String?,
      ),
    _ => throw const FormatException('Not a shape of a slide.'),
  };
}

class SlideTable {
  const SlideTable({
    required this.columns,
    required this.rows,
    required this.cells,
  });

  /// How wide each column is.
  final List<double> columns;

  /// How high each row is at least.
  final List<double> rows;
  final List<SlideCell> cells;

  static SlideTable fromJson(Object? json) => switch (json) {
    {
      'columns': final List<Object?> columns,
      'rows': final List<Object?> rows,
      'cells': final List<Object?> cells,
    } =>
      SlideTable(
        columns: [for (final width in columns) (width! as num).toDouble()],
        rows: [for (final height in rows) (height! as num).toDouble()],
        cells: [for (final cell in cells) SlideCell.fromJson(cell)],
      ),
    _ => throw const FormatException('Not a table of a slide.'),
  };
}

class SlideCell {
  const SlideCell({
    required this.row,
    required this.column,
    this.rows = 1,
    this.columns = 1,
    this.fill,
    required this.text,
  });

  /// Counted from 0.
  final int row;
  final int column;

  /// How many rows and columns it covers.
  final int rows;
  final int columns;
  final int? fill;
  final SlideText text;

  static SlideCell fromJson(Object? json) => switch (json) {
    {
      'row': final int row,
      'column': final int column,
      'rows': final int rows,
      'columns': final int columns,
      'text': final Object text,
    } =>
      SlideCell(
        row: row,
        column: column,
        rows: rows,
        columns: columns,
        fill: json['fill'] as int?,
        text: SlideText.fromJson(text),
      ),
    _ => throw const FormatException('Not a cell of a slide.'),
  };
}

enum SlideAnchor { top, middle, bottom }

enum SlideAlign { left, center, right, justify }

/// A text on a slide, or its notes.
class SlideText {
  const SlideText({
    this.number,
    this.anchor = SlideAnchor.top,
    this.insets = const [0, 0, 0, 0],
    this.wraps = true,
    required this.paragraphs,
  });

  /// What a change names it by; null for one that isn't edited.
  final int? number;
  final SlideAnchor anchor;

  /// Left, top, right and bottom.
  final List<double> insets;

  /// Whether its lines break at its sides.
  final bool wraps;
  final List<ShownParagraph> paragraphs;

  /// It as it is edited.
  List<SlideParagraph> get plain => [
    for (final paragraph in paragraphs) paragraph.plain,
  ];

  SlideText withParagraphs(List<ShownParagraph> paragraphs) => SlideText(
    number: number,
    anchor: anchor,
    insets: insets,
    wraps: wraps,
    paragraphs: paragraphs,
  );

  static SlideText? fromJsonOrNull(Object? json) =>
      json == null ? null : fromJson(json);

  static SlideText fromJson(Object? json) => switch (json) {
    {
      'insets': final List<Object?> insets,
      'paragraphs': final List<Object?> paragraphs,
    }
        when insets.length == 4 =>
      SlideText(
        number: json['number'] as int?,
        anchor:
            SlideAnchor.values.asNameMap()[json['anchor']] ?? SlideAnchor.top,
        insets: [for (final inset in insets) (inset! as num).toDouble()],
        wraps: json['wraps'] != false,
        paragraphs: [
          for (final paragraph in paragraphs)
            ShownParagraph.fromJson(paragraph),
        ],
      ),
    _ => throw const FormatException('Not a text of a slide.'),
  };
}

@immutable
class SlideLook {
  const SlideLook({
    this.size = 18,
    this.color = 0xFF000000,
    this.underline = false,
    this.font,
  });

  final double size;
  final int color;
  final bool underline;
  final String? font;

  static SlideLook fromJson(Object? json) => switch (json) {
    {'size': final num size, 'color': final int color} => SlideLook(
      size: size.toDouble(),
      color: color,
      underline: json['underline'] == true,
      font: json['font'] as String?,
    ),
    _ => throw const FormatException('Not a look of a text.'),
  };

  @override
  bool operator ==(Object other) =>
      other is SlideLook &&
      other.size == size &&
      other.color == color &&
      other.underline == underline &&
      other.font == font;

  @override
  int get hashCode => Object.hash(size, color, underline, font);
}

/// A piece of a paragraph with its look.
typedef ShownSpan = ({WordSpan span, SlideLook look});

/// A paragraph as it shows.
class ShownParagraph {
  const ShownParagraph({
    this.level = 0,
    this.align = SlideAlign.left,
    this.margin = 0,
    this.indent = 0,
    this.before = 0,
    this.line = 1,
    this.bullet,
    this.numbered = false,
    this.look = const SlideLook(),
    this.spans = const [],
  });

  final int level;
  final SlideAlign align;

  /// How far in its text stands, and its bullet from there.
  final double margin;
  final double indent;

  /// The room above it.
  final double before;

  /// How high its lines are, 1 being single.
  final double line;

  /// Its bullet or, when it is [numbered], its number.
  final String? bullet;
  final bool numbered;

  /// The look of a text typed into it.
  final SlideLook look;
  final List<ShownSpan> spans;

  SlideParagraph get plain =>
      SlideParagraph(level, [for (final piece in spans) piece.span]);

  static ShownParagraph fromJson(Object? json) => switch (json) {
    {
      'level': final int level,
      'margin': final num margin,
      'indent': final num indent,
      'before': final num before,
      'line': final num line,
      'look': final Object look,
      'spans': final List<Object?> spans,
    } =>
      ShownParagraph(
        level: level,
        align: SlideAlign.values.asNameMap()[json['align']] ?? SlideAlign.left,
        margin: margin.toDouble(),
        indent: indent.toDouble(),
        before: before.toDouble(),
        line: line.toDouble(),
        bullet: json['bullet'] as String?,
        numbered: json['numbered'] == true,
        look: SlideLook.fromJson(look),
        spans: [
          for (final span in spans)
            (span: WordSpan.fromJson(span), look: SlideLook.fromJson(span)),
        ],
      ),
    _ => throw const FormatException('Not a paragraph of a slide.'),
  };
}

/// A paragraph as it is edited: how deep it is in its list, 0 for the outermost, and its pieces.
@immutable
class SlideParagraph {
  /// Neighbouring pieces of one look are joined, so that two that look the same are equal.
  SlideParagraph(this.level, Iterable<WordSpan> spans) : spans = _tidied(spans);

  final int level;
  final List<WordSpan> spans;

  static const deepestLevel = 8;

  /// Bold and italic are a text's only looks here, on or off.
  static List<WordSpan> _tidied(Iterable<WordSpan> spans) {
    final joined = <WordSpan>[];
    for (final span in spans) {
      if (span is! WordText) {
        joined.add(span);
        continue;
      }
      if (span.text.isEmpty) {
        continue;
      }
      final bold = span.bold ?? false;
      final italic = span.italic ?? false;
      final last = joined.lastOrNull;
      if (last is WordText && last.bold == bold && last.italic == italic) {
        joined.last = WordText(
          last.text + span.text,
          bold: bold,
          italic: italic,
        );
      } else {
        joined.add(WordText(span.text, bold: bold, italic: italic));
      }
    }
    return joined;
  }

  Map<String, Object?> toJson() => {
    'level': level,
    'spans': [for (final span in spans) span.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      other is SlideParagraph &&
      other.level == level &&
      listEquals(other.spans, spans);

  @override
  int get hashCode => Object.hash(level, Object.hashAll(spans));
}

/// A text of a presentation: its [slide], counted from 0, and its number there.
typedef TextPlace = ({int slide, int text});

/// All paragraphs of the text at [place], in place of those it had.
class TextChange {
  const TextChange(this.place, this.paragraphs);

  final TextPlace place;
  final List<SlideParagraph> paragraphs;

  Map<String, Object?> toJson() => {
    'slide': place.slide,
    'text': place.text,
    'paragraphs': [for (final paragraph in paragraphs) paragraph.toJson()],
  };
}
