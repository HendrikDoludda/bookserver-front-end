import 'package:bookserver/data/annotations_api.dart';
import 'package:bookserver/ui/readers/pdf_marks.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../support/fake_pdf_document.dart';

Matcher near(Rect rect) => predicate<Rect>(
  (other) =>
      (other.topLeft - rect.topLeft).distance < 1e-9 &&
      (other.bottomRight - rect.bottomRight).distance < 1e-9,
  '$rect',
);

void main() {
  BookAnnotation annotation(int id, Rect rect, {int page = 0}) =>
      (id: id, page: page, rects: [rect], comment: null);

  test('a place goes to a share of its page and back, wherever the page lies and at any size', () {
    const page = Rect.fromLTWH(50, 200, 400, 800);
    const place = Rect.fromLTWH(150, 400, 200, 40);

    final share = shareOfPage(place, page)!;

    expect(share, near(const Rect.fromLTRB(0.25, 0.25, 0.75, 0.3)));
    expect(placeOnPage(share, page), near(place));
    expect(
      placeOnPage(share, const Rect.fromLTWH(0, 0, 40, 80)),
      near(const Rect.fromLTRB(10, 20, 30, 24)),
    );
  });

  test('what hangs over the edge is cut off, and nothing is left of what lies beside the page', () {
    const page = Rect.fromLTWH(0, 0, 100, 100);
    expect(
      shareOfPage(const Rect.fromLTRB(-20, 50, 50, 130), page),
      near(const Rect.fromLTRB(0, 0.5, 0.5, 1)),
    );
    for (final beside in const [
      Rect.fromLTRB(100, 0, 120, 10),
      Rect.fromLTRB(-20, -20, -10, -10),
      Rect.fromLTRB(10, 10, 10, 20),
    ]) {
      expect(shareOfPage(beside, page), isNull, reason: '$beside');
    }
  });

  group('the lines of a text', () {
    Future<PdfMark?> markOf(FakePdfPage page, int start, int end) async {
      FakePdfDocument([FakePdfPage(), page]);
      final text = await page.loadStructuredText();
      return markOfText(
        PdfPageTextRange(pageText: text, start: start, end: end),
        page,
      );
    }

    test('are marked each on its own', () async {
      final mark = (await markOf(
        FakePdfPage(lines: ['first', 'second']),
        2,
        9,
      ))!;

      expect(mark.page, 1);
      expect(mark.rects, hasLength(2));
      expect(mark.rects.first.left, moreOrLessEquals(120 / 600));
      expect(mark.rects.first.top, moreOrLessEquals(100 / 800));
      expect(mark.rects.first.bottom, moreOrLessEquals(120 / 800));
      expect(mark.rects.last.left, moreOrLessEquals(100 / 600));
      expect(mark.rects.last.right, moreOrLessEquals(130 / 600));
      expect(mark.rects.last.top, moreOrLessEquals(140 / 800));
    });

    test('lie where a turned page shows them', () async {
      // Unturned the page is 600 × 800, and the line at 100 from its left and top. Turned
      // clockwise, its top is on the right.
      final mark = (await markOf(
        FakePdfPage(
          width: 800,
          height: 600,
          rotation: PdfPageRotation.clockwise90,
          lines: ['turned'],
        ),
        0,
        6,
      ))!;

      expect(
        mark.rects.single,
        near(const Rect.fromLTRB(680 / 800, 100 / 600, 700 / 800, 160 / 600)),
      );
    });

    test('are joined from the parts of one line', () {
      expect(
        joinedLines(const [
          Rect.fromLTRB(0.1, 0.10, 0.3, 0.12),
          Rect.fromLTRB(0.32, 0.101, 0.6, 0.121),
          Rect.fromLTRB(0.1, 0.13, 0.4, 0.15),
          Rect.fromLTRB(0.6, 0.10, 0.9, 0.12),
        ]),
        const [
          Rect.fromLTRB(0.1, 0.10, 0.6, 0.121),
          Rect.fromLTRB(0.1, 0.13, 0.4, 0.15),
          Rect.fromLTRB(0.6, 0.10, 0.9, 0.12),
        ],
        reason: 'the last starts another column',
      );
    });
  });

  test('a dragged area marks the page that holds the most of it', () {
    const pages = [
      Rect.fromLTWH(0, 0, 100, 100),
      Rect.fromLTWH(0, 110, 100, 100),
    ];
    final mark = markOfArea(
      const Rect.fromLTRB(20, 90, 60, 160),
      pages,
      smallest: 5,
    )!;
    expect(mark.page, 1);
    expect(mark.rects.single, near(const Rect.fromLTRB(0.2, 0, 0.6, 0.5)));

    for (final area in const [
      Rect.fromLTRB(120, 10, 160, 50),
      Rect.fromLTRB(20, 20, 24, 60),
      Rect.fromLTRB(20, 20, 60, 24),
    ]) {
      expect(markOfArea(area, pages, smallest: 5), isNull, reason: '$area');
    }
  });

  test('a tap finds the last one added where several lie, one it hits before one it nearly hits', () {
    const pages = [
      Rect.fromLTWH(0, 0, 100, 100),
      Rect.fromLTWH(0, 110, 100, 100),
    ];
    final annotations = [
      annotation(1, const Rect.fromLTRB(0.1, 0.1, 0.5, 0.2)),
      annotation(2, const Rect.fromLTRB(0.3, 0.1, 0.9, 0.2)),
      annotation(3, const Rect.fromLTRB(0.1, 0.22, 0.5, 0.3)),
      annotation(4, const Rect.fromLTRB(0.1, 0.1, 0.5, 0.2), page: 1),
      annotation(5, const Rect.fromLTRB(0, 0, 1, 1), page: 7),
    ];
    int? at(double x, double y) =>
        annotationAt(Offset(x, y), annotations, pages, slop: 3)?.id;

    expect(at(20, 15), 1);
    expect(at(40, 15), 2);
    expect(at(20, 19.5), 1, reason: 'though 3 is within the slop');
    expect(at(20, 21), 3);
    expect(at(20, 125), 4);
    expect(at(20, 50), isNull);
    expect(at(95, 125), isNull);
  });

  test("draws the page's own, with a dot for a comment", () {
    const page = Rect.fromLTWH(100, 0, 100, 200);
    final annotations = <BookAnnotation>[
      annotation(1, const Rect.fromLTRB(0, 0, 0.5, 0.1)),
      annotation(2, const Rect.fromLTRB(0, 0.5, 1, 0.6), page: 1),
      (
        id: 3,
        page: 0,
        rects: const [
          Rect.fromLTRB(0, 0.2, 0.5, 0.3),
          Rect.fromLTRB(0, 0.3, 0.4, 0.4),
        ],
        comment: 'Why?',
      ),
    ];

    expect(
      (Canvas canvas) => paintAnnotations(canvas, page, 0, annotations),
      paints
        ..rect(rect: const Rect.fromLTRB(100, 0, 150, 20))
        ..rect(rect: const Rect.fromLTRB(100, 40, 150, 60))
        ..rect(rect: const Rect.fromLTRB(100, 60, 140, 80))
        ..circle(x: 150, y: 40),
    );
    expect(
      (Canvas canvas) => paintAnnotations(canvas, page, 2, annotations),
      paintsNothing,
    );
  });
}
