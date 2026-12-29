import 'dart:math' as math;

import 'package:bookserver/data/annotations_api.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/painting.dart';
import 'package:pdfrx/pdfrx.dart';

/// A place to mark: [rects] on the page [page], counted from 0, as a [BookAnnotation] has them.
typedef PdfMark = ({int page, List<Rect> rects});

/// [rect], in the same units as [page], from 0 to 1 of the page and cut off at its edges; null when
/// nothing of it lies on the page.
Rect? shareOfPage(Rect rect, Rect page) {
  final cut = rect.intersect(page);
  if (!(cut.width > 0 && cut.height > 0)) {
    return null;
  }
  double share(double part, double whole) => (part / whole).clamp(0.0, 1.0);
  return Rect.fromLTRB(
    share(cut.left - page.left, page.width),
    share(cut.top - page.top, page.height),
    share(cut.right - page.left, page.width),
    share(cut.bottom - page.top, page.height),
  );
}

/// The place [share] of a page, from 0 to 1, on the page drawn at [page].
Rect placeOnPage(Rect share, Rect page) => Rect.fromLTRB(
  page.left + share.left * page.width,
  page.top + share.top * page.height,
  page.left + share.right * page.width,
  page.top + share.bottom * page.height,
);

/// The lines of the text [range] on [page]; null when it has none that shows.
PdfMark? markOfText(PdfPageTextRange range, PdfPage page) {
  final whole = Offset.zero & Size(page.width, page.height);
  final rects = joinedLines([
    for (final part in range.enumerateFragmentBoundingRects())
      ?shareOfPage(part.bounds.toRect(page: page), whole),
  ]);
  return rects.isEmpty ? null : (page: range.pageNumber - 1, rects: rects);
}

/// [parts] of a text in reading order, those that follow each other on one line joined into one:
/// a PDF often stores a line in many parts.
List<Rect> joinedLines(Iterable<Rect> parts) {
  final lines = <Rect>[];
  for (final part in parts) {
    final last = lines.lastOrNull;
    if (last != null && _onOneLine(last, part)) {
      lines.last = last.expandToInclude(part);
    } else {
      lines.add(part);
    }
  }
  return lines;
}

bool _onOneLine(Rect a, Rect b) {
  final shared = math.min(a.bottom, b.bottom) - math.max(a.top, b.top);
  return shared > math.min(a.height, b.height) / 2;
}

/// The part of the page a drag over [area] marks, the pages lying at [pages]: of the page that holds
/// the most of it. Null for a drag beside every page, or one too small to be meant.
PdfMark? markOfArea(Rect area, List<Rect> pages, {required double smallest}) {
  if (area.width < smallest || area.height < smallest) {
    return null;
  }
  PdfMark? mark;
  var most = 0.0;
  for (final (index, page) in pages.indexed) {
    final share = shareOfPage(area, page);
    if (share == null) {
      continue;
    }
    final cut = area.intersect(page);
    if (cut.width * cut.height > most) {
      most = cut.width * cut.height;
      mark = (page: index, rects: [share]);
    }
  }
  return mark;
}

/// The one of [annotations] at [point], the pages lying at [pages], the last added when several
/// are; [slop] beside one still counts, as a line of text is thinner than a fingertip.
BookAnnotation? annotationAt(
  Offset point,
  List<BookAnnotation> annotations,
  List<Rect> pages, {
  required double slop,
}) {
  BookAnnotation? near;
  for (final annotation in annotations.reversed) {
    if (annotation.page >= pages.length) {
      continue;
    }
    for (final share in annotation.rects) {
      final place = placeOnPage(share, pages[annotation.page]);
      if (place.contains(point)) {
        return annotation;
      }
      if (near == null && place.inflate(slop).contains(point)) {
        near = annotation;
      }
    }
  }
  return near;
}

/// Draws those of [annotations] on the page [page], counted from 0, over the page drawn at
/// [pageRect]: each place see-through, and a dot at the first one's corner for a comment.
void paintAnnotations(
  Canvas canvas,
  Rect pageRect,
  int page,
  List<BookAnnotation> annotations,
) {
  final highlight = Paint()..color = PdfMarkColors.highlight;
  final dot = Paint()..color = PdfMarkColors.commentDot;
  for (final annotation in annotations) {
    if (annotation.page != page) {
      continue;
    }
    for (final share in annotation.rects) {
      canvas.drawRect(placeOnPage(share, pageRect), highlight);
    }
    if (annotation.comment != null && annotation.rects.isNotEmpty) {
      canvas.drawCircle(
        placeOnPage(annotation.rects.first, pageRect).topRight,
        pageRect.width * 0.008,
        dot,
      );
    }
  }
}
