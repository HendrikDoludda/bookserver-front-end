import 'package:bookserver/data/photos_api.dart';
import 'package:bookserver/ui/photos/timeline_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// Months of [counts], one after the other backwards from December 2026.
  List<PhotoMonth> monthsOf(List<int> counts) => [
    for (final (index, count) in counts.indexed)
      PhotoMonth(month: DateTime.utc(2026, 12 - index), count: count),
  ];

  // Three tiles of 100 with gaps of 2.
  TimelineLayout layoutOf(
    List<int> counts, {
    double width = 304,
    bool rightToLeft = false,
  }) => TimelineLayout(
    months: monthsOf(counts),
    width: width,
    maxTileWidth: 100,
    gap: 2,
    headingHeight: 40,
    rightToLeft: rightToLeft,
  );

  test('lays a month out under its heading, row by row', () {
    final layout = layoutOf([4, 1]);

    expect((layout.columns, layout.tile), (3, 100));
    expect((layout.photoCount, layout.childCount), (5, 7));
    expect(
      [
        for (var child = 0; child < layout.childCount; child++)
          () {
            final at = layout.getGeometryForChildIndex(child);
            return (at.scrollOffset, at.crossAxisOffset, at.crossAxisExtent);
          }(),
      ],
      [
        (0, 0, 304),
        (40, 0, 100),
        (40, 102, 100),
        (40, 204, 100),
        (142, 0, 100),
        (244, 0, 304),
        (284, 0, 100),
      ],
    );
    expect(layout.height, 386);
    expect(layout.computeMaxScrollOffset(layout.childCount), 386);
  });

  test('starts a row at the right in a right-to-left language', () {
    final layout = layoutOf([2], rightToLeft: true);
    expect(layout.getGeometryForChildIndex(1).crossAxisOffset, 204);
    expect(layout.getGeometryForChildIndex(2).crossAxisOffset, 102);
  });

  test('fits as many columns as keep a tile no wider than allowed', () {
    expect(layoutOf([1], width: 100).columns, 1);
    expect(layoutOf([1], width: 305).columns, 4);
    expect(layoutOf([1], width: 1000).tile, lessThanOrEqualTo(100));
    expect(layoutOf([1], width: 0).tile, 0);
  });

  test('finds every child again from where it lies, over 240 months', () {
    final layout = layoutOf([
      for (var month = 0; month < 240; month++) month % 8 + 1,
    ]);
    var photo = 0;
    for (var child = 0; child < layout.childCount; child++) {
      final at = layout.getGeometryForChildIndex(child);
      final inside = at.scrollOffset + at.mainAxisExtent / 2;
      expect(
        layout.getMinChildIndexForScrollOffset(inside),
        lessThanOrEqualTo(child),
      );
      expect(
        layout.getMaxChildIndexForScrollOffset(inside),
        greaterThanOrEqualTo(child),
      );
      final shown = layout.childAt(child);
      expect(layout.monthAt(inside), shown.month);
      if (shown.photo != null) {
        expect(shown.photo, photo);
        expect(layout.monthOfPhoto(photo), shown.month);
        photo++;
      }
    }
    expect(photo, layout.photoCount);
    expect(layout.monthAt(layout.height), 239);
  });

  test(
    'names the photos between two places, a screen of headings none too few',
    () {
      final layout = layoutOf([4, 1, 200]);
      expect(layout.photosBetween(-500, 50), (first: 0, last: 2));
      expect(layout.photosBetween(150, 250), (first: 3, last: 3));
      expect(layout.photosBetween(250, 300), (first: 4, last: 4));
      expect(layout.photosBetween(0, 1e6)!.last, 204);
      expect(layoutOf([]).photosBetween(0, 100), isNull);
    },
  );

  test('an empty timeline has no height', () {
    final layout = layoutOf([]);
    expect((layout.childCount, layout.height), (0, 0));
  });

  group('keeps the place', () {
    test('of the photo at the top when the width changes', () {
      final old = layoutOf([30, 30]);
      // Row 4 of November: its photos 12 to 14.
      final offset = old.topOf(1) + 40 + 4 * 102;
      final wide = layoutOf([30, 30], width: 610);
      expect(wide.columns, 6);
      expect(wide.offsetFrom(old, offset), wide.topOf(1) + 40 + 2 * 102);
      expect(wide.offsetFrom(old, 0), 0);
    });

    test('of the month when a newer one gains photos', () {
      final old = layoutOf([3, 30]);
      final grown = layoutOf([9, 30]);
      expect(
        grown.offsetFrom(old, old.topOf(1) + 250),
        closeTo(grown.topOf(1) + 250, 0.001),
      );
      expect(
        grown.offsetFrom(old, old.topOf(1) + 10),
        closeTo(grown.topOf(1) + 10, 0.001),
      );
    });

    test('at the next older month when its own is gone', () {
      final old = layoutOf([3, 30, 3]);
      final months = monthsOf([3, 30, 3])..removeAt(1);
      final without = TimelineLayout(
        months: months,
        width: 304,
        maxTileWidth: 100,
        gap: 2,
        headingHeight: 40,
      );
      expect(without.offsetFrom(old, old.topOf(1) + 250), without.topOf(1));
    });
  });

  test('100,000 photos take no time to lay out and look up', () {
    final watch = Stopwatch()..start();
    final layout = layoutOf([for (var month = 0; month < 240; month++) 417]);
    for (var offset = 0.0; offset < layout.height; offset += 1000) {
      layout
        ..getMinChildIndexForScrollOffset(offset)
        ..getGeometryForChildIndex(
          layout.getMaxChildIndexForScrollOffset(offset),
        );
    }
    expect(layout.photoCount, greaterThan(100000));
    expect(watch.elapsedMilliseconds, lessThan(500));
  });
}
