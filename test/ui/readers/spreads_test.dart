import 'package:bookserver/ui/readers/spreads.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const portrait = 2 / 3;
  const wide = 3 / 2;

  /// [count] pages, taller than wide but those [wideAt] lists, paired.
  PageSpreads paired(
    int count, {
    Set<int> wideAt = const {},
    Map<int, SpreadSide> sides = const {},
    bool rightToLeft = false,
  }) => PageSpreads.pair(
    count,
    shapeOf: (page) => wideAt.contains(page) ? wide : portrait,
    sides: sides,
    rightToLeft: rightToLeft,
  );

  test('one page a turn shows every page alone', () {
    expect(PageSpreads.single(3).spreads, const [
      Spread(0),
      Spread(1),
      Spread(2),
    ]);
    expect(PageSpreads.single(0).spreads, isEmpty);
  });

  test('the cover stands alone, the pages after it in pairs, and a last page without a partner alone', () {
    expect(paired(1).spreads, const [Spread(0)]);
    expect(paired(2).spreads, const [Spread(0), Spread(1)]);
    expect(paired(3).spreads, const [Spread(0), Spread(1, second: 2)]);
    expect(paired(4).spreads, const [
      Spread(0),
      Spread(1, second: 2),
      Spread(3),
    ]);
    expect(paired(5).spreads, const [
      Spread(0),
      Spread(1, second: 2),
      Spread(3, second: 4),
    ]);
  });

  test('a page wider than tall stands alone, and so does the page waiting before it', () {
    expect(paired(6, wideAt: {2}).spreads, const [
      Spread(0),
      Spread(1),
      Spread(2),
      Spread(3, second: 4),
      Spread(5),
    ]);
  });

  test('a wide cover, and two wide pages in a row, each stand alone', () {
    expect(paired(4, wideAt: {0}).spreads, const [
      Spread(0),
      Spread(1, second: 2),
      Spread(3),
    ]);
    expect(paired(6, wideAt: {3, 4}).spreads, const [
      Spread(0),
      Spread(1, second: 2),
      Spread(3),
      Spread(4),
      Spread(5),
    ]);
  });

  test('a page of unknown shape pairs as one taller than wide, and so does a '
      'square one', () {
    expect(PageSpreads.pair(4, shapeOf: (_) => null).spreads, const [
      Spread(0),
      Spread(1, second: 2),
      Spread(3),
    ]);
    expect(PageSpreads.pair(3, shapeOf: (_) => 1).spreads, const [
      Spread(0),
      Spread(1, second: 2),
    ]);
  });

  /// Sides that pair differently left to right and right to left.
  const sides = {
    0: SpreadSide.right,
    1: SpreadSide.left,
    2: SpreadSide.right,
    3: SpreadSide.left,
    4: SpreadSide.left,
    5: SpreadSide.center,
  };

  test('left to right, a page declared left waits for its partner, one declared right ends a pair '
      'or keeps its side alone, and a centred one stands alone', () {
    expect(paired(6, sides: sides).spreads, const [
      Spread(0, side: SpreadSide.right),
      Spread(1, second: 2),
      Spread(3, side: SpreadSide.left),
      Spread(4, side: SpreadSide.left),
      Spread(5),
    ]);
  });

  test('right to left, the page declared right is read first', () {
    expect(paired(6, sides: sides, rightToLeft: true).spreads, const [
      Spread(0, second: 1),
      Spread(2, second: 3),
      Spread(4, side: SpreadSide.left),
      Spread(5),
    ]);
  });

  test('a side declared beats the rules: a declared cover and a declared wide '
      'page pair', () {
    expect(
      paired(
        4,
        wideAt: {2},
        sides: {0: SpreadSide.left, 2: SpreadSide.left, 3: SpreadSide.right},
      ).spreads,
      const [Spread(0, second: 1), Spread(2, second: 3)],
    );
  });

  test('pages without a side around declared ones follow the rules', () {
    expect(paired(6, sides: {2: SpreadSide.left}).spreads, const [
      Spread(0),
      Spread(1),
      Spread(2, second: 3),
      Spread(4, second: 5),
    ]);
  });

  test('each page is found in its turn; a page outside the book in none', () {
    final spreads = paired(5);

    expect(spreads.length, 3);
    expect(
      [for (var page = 0; page < 5; page++) spreads.turnOf(page)],
      [0, 1, 1, 2, 2],
    );
    expect(spreads.turnOf(-1), isNull);
    expect(spreads.turnOf(5), isNull);
  });

  test("the later page on screen beside a page is its partner's when that comes after it", () {
    final spreads = paired(5);

    expect(
      [for (var page = 0; page < 5; page++) spreads.lastWith(page)],
      [0, 2, 2, 4, 4],
    );
    expect(spreads.lastWith(7), 7, reason: 'outside the book');
  });

  test("a pair's later page is its last; a page alone is its own", () {
    expect(const Spread(1, second: 2).last, 2);
    expect(const Spread(3).last, 3);
  });

  test('spreads alike are equal', () {
    expect(paired(4), paired(4));
    expect(paired(4).hashCode, paired(4).hashCode);
    expect(paired(4), isNot(PageSpreads.single(4)));
  });
}
