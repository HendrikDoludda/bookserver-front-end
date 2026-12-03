import 'package:bookserver/data/epub_book.dart' show SpreadSide;
import 'package:flutter/foundation.dart';

export 'package:bookserver/data/epub_book.dart' show SpreadSide;

/// What one turn shows: page [first] — counted from 0, as the readers count them — and the
/// later page [second] beside it, or none.
@immutable
class Spread {
  const Spread(this.first, {this.second, this.side});

  final int first;
  final int? second;

  /// The side a page alone keeps, as its book declares it; null for one in the middle, and for a
  /// pair.
  final SpreadSide? side;

  /// The later page on screen.
  int get last => second ?? first;

  @override
  bool operator ==(Object other) =>
      other is Spread &&
      other.first == first &&
      other.second == second &&
      other.side == side;

  @override
  int get hashCode => Object.hash(first, second, side);

  @override
  String toString() => switch ((second, side)) {
    (final second?, _) => 'Spread($first, $second)',
    (null, final side?) => 'Spread($first, ${side.name})',
    (null, null) => 'Spread($first)',
  };
}

/// The pages each turn of a book shows, in reading order, and which turn shows each page.
@immutable
class PageSpreads {
  PageSpreads._(this.spreads)
    : _turns = [
        for (final (turn, spread) in spreads.indexed)
          for (final _ in [spread.first, ?spread.second]) turn,
      ];

  /// One page each turn.
  factory PageSpreads.single(int count) =>
      PageSpreads._([for (var page = 0; page < count; page++) Spread(page)]);

  /// [count] pages two by two, as a book lies open: the first page — the cover — alone, a page
  /// wider than tall alone, by [shapeOf] (width over height; an unknown shape counts as a page
  /// taller than wide), the rest in pairs. A page whose side [sides] declares lies there instead:
  /// one on the side read first waits for its partner, one on the other side ends a pair or keeps
  /// that side alone, and [SpreadSide.center] stands alone; [rightToLeft] reads the right side
  /// first.
  factory PageSpreads.pair(
    int count, {
    required double? Function(int page) shapeOf,
    Map<int, SpreadSide> sides = const {},
    bool rightToLeft = false,
  }) {
    final readFirst = rightToLeft ? SpreadSide.right : SpreadSide.left;
    final spreads = <Spread>[];
    // A page on the side read first, its partner not yet found.
    int? waiting;
    void alone(int page) => spreads.add(
      Spread(
        page,
        side: switch (sides[page]) {
          SpreadSide.center || null => null,
          final side => side,
        },
      ),
    );
    void endWaiting() {
      if (waiting case final page?) {
        alone(page);
        waiting = null;
      }
    }

    void pairWith(int page) {
      spreads.add(Spread(waiting!, second: page));
      waiting = null;
    }

    for (var page = 0; page < count; page++) {
      final side = sides[page];
      final shape = shapeOf(page);
      if (side == null && (page == 0 || (shape != null && shape > 1))) {
        endWaiting();
        alone(page);
      } else if (side == SpreadSide.center) {
        endWaiting();
        alone(page);
      } else if (side == readFirst) {
        endWaiting();
        waiting = page;
      } else if (waiting != null) {
        pairWith(page);
      } else if (side == null) {
        waiting = page;
      } else {
        alone(page);
      }
    }
    endWaiting();
    return PageSpreads._(spreads);
  }

  final List<Spread> spreads;

  /// The turn of each page, by page.
  final List<int> _turns;

  int get length => spreads.length;

  /// The turn that shows [page]; null for a page outside the book.
  int? turnOf(int page) =>
      page >= 0 && page < _turns.length ? _turns[page] : null;

  /// The later page on screen while [page] is: its partner when that comes after it, else [page].
  int lastWith(int page) => switch (turnOf(page)) {
    final turn? => spreads[turn].last,
    null => page,
  };

  @override
  bool operator ==(Object other) =>
      other is PageSpreads && listEquals(other.spreads, spreads);

  @override
  int get hashCode => Object.hashAll(spreads);

  @override
  String toString() => 'PageSpreads($spreads)';
}
