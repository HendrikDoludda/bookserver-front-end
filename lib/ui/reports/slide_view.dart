import 'dart:math';

import 'package:bookserver/data/presentation.dart';
import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:material_ui/material_ui.dart';

const _grey = Color(0xFF808080);

/// A colour of the presentation itself, which no theme changes.
Color _inFile(int argb) => Color(argb);

/// Lines as high as PowerPoint sets single ones.
const _single = 1.2;

/// How pictures are decoded: in steps of so many pixels, so that a window being resized doesn't
/// load them again at every width.
const _pictureStep = 256;

/// A slide, drawn in its own points and scaled as a whole to the width there is. A text that is
/// edited can be tapped where [onTap] is given.
class SlideView extends StatelessWidget {
  const SlideView({
    super.key,
    required this.slide,
    required this.size,
    required this.pictureOf,
    this.shown,
    this.selected,
    this.onTap,
  });

  final Slide slide;

  /// The presentation's.
  final Size size;
  final ImageProvider Function(int number) pictureOf;

  /// What a text shows, with its changes.
  final SlideText Function(SlideText text)? shown;

  /// The number of the text being edited.
  final int? selected;
  final void Function(int number)? onTap;

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: size.aspectRatio,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final pixels =
            constraints.maxWidth /
            size.width *
            MediaQuery.devicePixelRatioOf(context);
        return ClipRect(
          child: FittedBox(
            child: SizedBox.fromSize(
              size: size,
              // The slide's text keeps its size among the slide's shapes; it is read larger in
              // the panel that edits it.
              child: MediaQuery.withNoTextScaling(
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: ColoredBox(color: _inFile(slide.background)),
                    ),
                    if (slide.backgroundPicture case final picture?)
                      Positioned.fill(
                        child: _picture(picture, size.width * pixels, true),
                      ),
                    for (final shape in slide.behind)
                      _placed(context, shape, pixels),
                    for (final shape in slide.shapes)
                      _placed(context, shape, pixels),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    ),
  );

  Widget _placed(BuildContext context, SlideShape shape, double pixels) {
    final frame = shape.frame;
    return Positioned(
      left: frame.x,
      top: frame.y,
      width: frame.width,
      height: frame.height,
      child: Transform.rotate(
        angle: frame.rotation * pi / 180,
        child: Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            // A shape without a text to edit lets a tap through to one below it.
            IgnorePointer(child: _drawn(context, shape, pixels)),
            if (shape.text case final text?)
              _text(context, text, frame.width, frame.height),
            if (shape.table case final table?) _table(context, table),
          ],
        ),
      ),
    );
  }

  Widget _drawn(BuildContext context, SlideShape shape, double pixels) {
    final line = shape.line;
    if (shape.form == SlideForm.falling || shape.form == SlideForm.rising) {
      return CustomPaint(
        painter: line == null
            ? null
            : _LinePainter(
                color: _inFile(line.color),
                width: line.width,
                rises: shape.form == SlideForm.rising,
              ),
      );
    }
    final border = line == null
        ? BorderSide.none
        : BorderSide(color: _inFile(line.color), width: line.width);
    final form = switch (shape.form) {
      SlideForm.ellipse => OvalBorder(side: border),
      SlideForm.rounded => RoundedRectangleBorder(
        side: border,
        // PowerPoint's corners, unless they were dragged.
        borderRadius: BorderRadius.circular(
          min(shape.frame.width, shape.frame.height) / 6,
        ),
      ),
      _ => RoundedRectangleBorder(side: border),
    };
    final placeholder = shape.placeholder;
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: form,
        color: shape.fill == null ? null : _inFile(shape.fill!),
      ),
      child: switch (shape.picture) {
        final picture? => ClipPath(
          clipper: ShapeBorderClipper(shape: form),
          child: _picture(picture, shape.frame.width * pixels, shape.cropped),
        ),
        null when placeholder != null => _named(context, placeholder),
        null => null,
      },
    );
  }

  Widget _picture(int number, double pixels, bool cropped) {
    final width = (pixels / _pictureStep).ceil() * _pictureStep;
    return Image(
      image: ResizeImage(pictureOf(number), width: max(width, _pictureStep)),
      fit: cropped ? BoxFit.cover : BoxFit.fill,
      gaplessPlayback: true,
      errorBuilder: (context, _, _) => _named(context, 'picture'),
    );
  }

  /// A box that names what can't be shown.
  Widget _named(BuildContext context, String placeholder) {
    final (icon, key) = switch (placeholder) {
      'chart' => (Icons.bar_chart, 'reports.slide_chart'),
      'diagram' => (Icons.account_tree, 'reports.slide_diagram'),
      'picture' => (Icons.image, 'reports.slide_picture'),
      _ => (Icons.lock, 'reports.slide_other'),
    };
    return DecoratedBox(
      decoration: BoxDecoration(border: Border.all(color: _grey)),
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            children: [
              Icon(icon, color: _grey, size: 32),
              Text(
                context.t(key),
                style: const TextStyle(color: _grey, fontSize: 16),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _text(
    BuildContext context,
    SlideText text,
    double width,
    double height,
  ) {
    final now = shown?.call(text) ?? text;
    final number = text.number;
    final content = _TextView(text: now);
    if (number == null || onTap == null) {
      return IgnorePointer(child: content);
    }
    final isEmpty = now.paragraphs.every((one) => one.spans.isEmpty);
    final isSelected = number == selected;
    return Semantics(
      button: true,
      selected: isSelected,
      container: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onTap!(number),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              border: isSelected
                  ? Border.all(
                      color: Theme.of(context).colorScheme.primary,
                      width: 3,
                      strokeAlign: BorderSide.strokeAlignOutside,
                    )
                  : isEmpty
                  ? Border.all(color: _grey, width: 0.5)
                  : null,
            ),
            child: isEmpty
                ? Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        context.t('reports.slide_empty_text'),
                        style: const TextStyle(color: _grey, fontSize: 16),
                      ),
                    ),
                  )
                : content,
          ),
        ),
      ),
    );
  }

  Widget _table(BuildContext context, SlideTable table) {
    SlideText now(SlideCell cell) => shown?.call(cell.text) ?? cell.text;
    double wide(SlideCell cell) =>
        table.columns.skip(cell.column).take(cell.columns).fold(0, _sum);
    final rows = [...table.rows];
    for (final cell in table.cells) {
      if (cell.rows == 1 && cell.row < rows.length) {
        final needed = _TextView.heightOf(now(cell), wide(cell));
        rows[cell.row] = max(rows[cell.row], needed);
      }
    }
    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (final cell in table.cells)
          if ((
                wide(cell),
                rows.skip(cell.row).take(cell.rows).fold<double>(0, _sum),
              )
              case (final width, final height))
            Positioned(
              left: table.columns.take(cell.column).fold<double>(0, _sum),
              top: rows.take(cell.row).fold<double>(0, _sum),
              width: width,
              height: height,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: cell.fill == null ? null : _inFile(cell.fill!),
                  border: Border.all(color: _grey, width: 0.5),
                ),
                child: _text(context, cell.text, width, height),
              ),
            ),
      ],
    );
  }

  static double _sum(double one, double other) => one + other;
}

/// A text in its box. What doesn't fit runs over the box's edge, as in PowerPoint.
class _TextView extends StatelessWidget {
  const _TextView({required this.text});

  final SlideText text;

  @override
  Widget build(BuildContext context) {
    final across = switch (text.paragraphs.firstOrNull?.align) {
      SlideAlign.center => 0.0,
      SlideAlign.right => 1.0,
      _ => -1.0,
    };
    final down = switch (text.anchor) {
      SlideAnchor.top => -1.0,
      SlideAnchor.middle => 0.0,
      SlideAnchor.bottom => 1.0,
    };
    final [left, top, right, bottom] = text.insets;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        max(left, 0),
        max(top, 0),
        max(right, 0),
        max(bottom, 0),
      ),
      child: OverflowBox(
        alignment: Alignment(across, down),
        minWidth: 0,
        maxWidth: text.wraps ? null : double.infinity,
        minHeight: 0,
        maxHeight: double.infinity,
        child: SizedBox(
          width: text.wraps ? double.infinity : null,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: text.wraps
                ? CrossAxisAlignment.stretch
                : switch (across) {
                    0.0 => CrossAxisAlignment.center,
                    1.0 => CrossAxisAlignment.end,
                    _ => CrossAxisAlignment.start,
                  },
            children: [
              for (final (index, paragraph) in text.paragraphs.indexed)
                _paragraph(paragraph, isFirst: index == 0),
            ],
          ),
        ),
      ),
    );
  }

  Widget _paragraph(ShownParagraph paragraph, {required bool isFirst}) {
    final hangs = _hangs(paragraph);
    final line = Padding(
      padding: _paddingOf(paragraph, isFirst: isFirst),
      child: Text.rich(_spanOf(paragraph), textAlign: _alignOf(paragraph)),
    );
    return !hangs
        ? line
        : Stack(
            children: [
              line,
              Positioned(
                left: max(paragraph.margin + paragraph.indent, 0),
                top: isFirst ? 0 : max(paragraph.before, 0),
                child: Text(
                  paragraph.bullet!,
                  style: _styleOf(
                    paragraph,
                    paragraph.spans.first.look,
                  ).copyWith(decoration: TextDecoration.none),
                ),
              ),
            ],
          );
  }

  /// Whether the bullet stands in the room before the text; else it begins its first line.
  static bool _hangs(ShownParagraph paragraph) =>
      paragraph.bullet != null &&
      paragraph.spans.isNotEmpty &&
      paragraph.indent < 0 &&
      paragraph.align == SlideAlign.left;

  static EdgeInsets _paddingOf(
    ShownParagraph paragraph, {
    required bool isFirst,
  }) => EdgeInsets.only(
    left: max(paragraph.margin, 0),
    top: isFirst ? 0 : max(paragraph.before, 0),
  );

  static TextAlign _alignOf(ShownParagraph paragraph) =>
      switch (paragraph.align) {
        SlideAlign.left => TextAlign.left,
        SlideAlign.center => TextAlign.center,
        SlideAlign.right => TextAlign.right,
        SlideAlign.justify => TextAlign.justify,
      };

  static TextStyle _styleOf(ShownParagraph paragraph, SlideLook look) =>
      TextStyle(
        fontSize: look.size,
        color: _inFile(look.color),
        fontFamily: look.font,
        height: paragraph.line * _single,
        letterSpacing: 0,
        fontWeight: FontWeight.normal,
        decoration: look.underline
            ? TextDecoration.underline
            : TextDecoration.none,
        decorationColor: _inFile(look.color),
      );

  static TextSpan _spanOf(ShownParagraph paragraph) {
    final base = _styleOf(paragraph, paragraph.look);
    if (paragraph.spans.isEmpty) {
      // Holds the empty line open.
      return TextSpan(text: '\u200b', style: base);
    }
    final bullet = paragraph.bullet;
    return TextSpan(
      style: base,
      children: [
        if (bullet != null && !_hangs(paragraph)) TextSpan(text: '$bullet '),
        for (final (:span, :look) in paragraph.spans)
          switch (span) {
            WordText(:final text, :final bold, :final italic) => TextSpan(
              text: text,
              style: _styleOf(paragraph, look).copyWith(
                fontWeight: bold ?? false ? FontWeight.bold : null,
                fontStyle: italic ?? false ? FontStyle.italic : null,
              ),
            ),
            WordKept(:final kind, :final text) => TextSpan(
              text: kind == 'line_break' ? '\n' : text,
              style: _styleOf(paragraph, look),
            ),
          },
      ],
    );
  }

  /// How high a box of [width] has to be to hold [text].
  static double heightOf(SlideText text, double width) {
    final [left, top, right, bottom] = text.insets;
    var height = max(top, 0.0) + max(bottom, 0.0);
    for (final (index, paragraph) in text.paragraphs.indexed) {
      final padding = _paddingOf(paragraph, isFirst: index == 0);
      final room = width - max(left, 0) - max(right, 0) - padding.horizontal;
      final painter = TextPainter(
        text: _spanOf(paragraph),
        textAlign: _alignOf(paragraph),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: max(room, 1));
      height += painter.height + padding.vertical;
      painter.dispose();
    }
    return height;
  }
}

class _LinePainter extends CustomPainter {
  const _LinePainter({
    required this.color,
    required this.width,
    required this.rises,
  });

  final Color color;
  final double width;
  final bool rises;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawLine(
    rises ? size.bottomLeft(Offset.zero) : Offset.zero,
    rises ? size.topRight(Offset.zero) : size.bottomRight(Offset.zero),
    Paint()
      ..color = color
      ..strokeWidth = width,
  );

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.color != color || old.width != width || old.rises != rises;
}
