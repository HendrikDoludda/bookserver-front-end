import 'dart:async';

import 'package:bookserver/data/photos_api.dart';
import 'package:bookserver/ui/photos/photo_pages.dart';
import 'package:bookserver/ui/photos/timeline_pages.dart';
import 'package:flutter_test/flutter_test.dart';

/// A library as the server holds it: how many photos each month has, newest first.
class _Library {
  _Library(this.counts);

  Map<DateTime, int> counts;

  /// The counts the months route answers in their place.
  Map<DateTime, int>? stale;
  final offsets = <int>[];
  var monthLoads = 0;
  var failing = false;
  Completer<void>? hold;

  late final pages = TimelinePages(
    loadMonths: () async {
      monthLoads++;
      if (failing) {
        throw const FormatException('down');
      }
      final counts = stale ?? this.counts;
      final total = counts.values.fold(0, (sum, count) => sum + count);
      return PhotoMonths(
        photoCount: total,
        listedCount: total,
        months: [
          for (final MapEntry(:key, :value) in counts.entries)
            PhotoMonth(month: key, count: value),
        ],
      );
    },
    loadPhotos: (offset, limit) async {
      offsets.add(offset);
      final all = [
        for (final MapEntry(:key, :value) in counts.entries)
          for (var photo = 0; photo < value; photo++) key,
      ];
      await hold?.future;
      if (failing) {
        throw const FormatException('down');
      }
      return [
        for (final (index, taken) in all.indexed.skip(offset).take(limit))
          Photo(id: index, takenAt: taken, width: 4, height: 3),
      ];
    },
  );
}

void main() {
  final july = DateTime.utc(2026, 7);
  final june = DateTime.utc(2026, 6);
  const moment = Duration(milliseconds: 1);

  testWidgets('loads the pages wanted and no page twice', (tester) async {
    final library = _Library({july: 500, june: 500});
    final pages = library.pages;
    pages.want(0, 20);
    expect(library.offsets, isEmpty, reason: 'the months come first');
    await pages.load();
    await tester.pump(moment);

    expect(library.offsets, [0]);
    expect(pages.photoAt(199)!.key, '199');
    expect(pages.photoAt(200), isNull);

    pages.want(390, 410);
    pages.want(395, 415);
    await tester.pump(moment);
    expect(library.offsets, [0, 200, 400]);
    pages.want(990, 5000);
    await tester.pump(moment);
    expect(library.offsets, [0, 200, 400, 800]);
    expect(pages.photoAt(999)!.key, '999');
    expect(library.monthLoads, 1, reason: 'every page matched its months');
    pages.dispose();
  });

  testWidgets('tries a failed page again after a while', (tester) async {
    final library = _Library({july: 500});
    final pages = library.pages;
    await pages.load();
    library.failing = true;
    pages.want(0, 250);
    await tester.pump(moment);
    pages.want(0, 250);
    await tester.pump(moment);
    expect(library.offsets, [0, 200], reason: 'not at every scroll');

    library.failing = false;
    await tester.pump(PhotoPages.retryAfter);
    await tester.pump(moment);
    expect(library.offsets, [0, 200, 0, 200]);
    expect(pages.photoAt(250), isNotNull);
    pages.dispose();
  });

  testWidgets('drops an answer from before a reload and asks again', (
    tester,
  ) async {
    final library = _Library({july: 100})..hold = Completer();
    final pages = library.pages;
    await pages.load();
    pages.want(0, 10);
    final held = library.hold!;
    library
      ..hold = null
      ..counts = {july: 1, june: 100};
    await pages.load();
    held.complete();
    await tester.pump(moment);

    expect(library.offsets, [0, 0]);
    expect(pages.photoAt(1)!.takenAt, june);
    expect(library.monthLoads, 2);
    pages.dispose();
  });

  testWidgets('asks again for the pages a failed reload dropped', (
    tester,
  ) async {
    final library = _Library({july: 100})..hold = Completer();
    final pages = library.pages;
    await pages.load();
    pages.want(0, 10);
    library.failing = true;
    await pages.load();
    expect(pages.error, isFormatException);
    library
      ..failing = false
      ..hold = null;
    await pages.load();
    await tester.pump(moment);
    expect(pages.error, isNull);
    expect(pages.photoAt(5), isNotNull);
    pages.dispose();
  });

  testWidgets('loads everything again once photos no longer match, keeping the old ones on '
      'screen meanwhile', (tester) async {
    final library = _Library({july: 300, june: 300});
    final pages = library.pages;
    await pages.load();
    pages.want(0, 10);
    await tester.pump(moment);

    library.counts = {july: 350, june: 300};
    pages.want(300, 310);
    await tester.pump(moment);
    await tester.pump(moment);
    expect(library.monthLoads, 2);
    expect(pages.months!.listedCount, 650);
    expect(pages.photoAt(5), isNotNull, reason: 'page 0 from before');
    expect(pages.photoAt(305)!.takenAt, july);
    pages.dispose();
  });

  testWidgets('months that never match are loaded again only once', (
    tester,
  ) async {
    final library = _Library({july: 300, june: 700})..stale = {june: 1000};
    final pages = library.pages;
    await pages.load();
    for (var at = 0; at < 1000; at += 100) {
      pages.want(at, at + 10);
      await tester.pump(const Duration(seconds: 30));
    }
    expect(library.monthLoads, 2);
    pages.dispose();
  });

  testWidgets(
    'waits between two reloads, and a failed one leaves the timeline',
    (tester) async {
      final library = _Library({july: 300, june: 300});
      final pages = library.pages;
      await pages.load();
      library.counts = {july: 301, june: 300};
      pages.want(200, 210);
      await tester.pump(moment);
      await tester.pump(moment);
      expect(library.monthLoads, 2);

      library.counts = {july: 500, june: 300};
      pages.want(400, 410);
      await tester.pump(moment);
      await tester.pump(moment);
      expect(library.monthLoads, 2, reason: 'the last was a moment ago');
      library.failing = true;
      await tester.pump(PhotoPages.reloadGap);
      await tester.pump(moment);
      expect(library.monthLoads, 3);
      expect(pages.error, isNull);
      expect(pages.months!.listedCount, 601);
      pages.dispose();
    },
  );

  testWidgets('finds a photo again where the list has moved it', (
    tester,
  ) async {
    final library = _Library({july: 1000});
    final pages = library.pages;
    expect(pages.find('5', near: 5), isNull);
    await pages.load();
    pages.want(150, 160);
    await tester.pump(moment);
    expect(pages.find('155', near: 150), 155);
    expect(pages.find('205', near: 190), isNull, reason: 'its page is not in');
    await tester.pump(moment);
    expect(library.offsets, [0, 200]);
    expect(pages.find('205', near: 190), 205);
    expect(pages.find('5000', near: 190), -1);
    pages.dispose();
  });

  testWidgets('another list in its place keeps none of its photos, nor an answer still on its '
      'way', (tester) async {
    final library = _Library({july: 300, june: 300});
    final pages = library.pages;
    await pages.load();
    pages.want(0, 20);
    await tester.pump(moment);
    library.hold = Completer<void>();
    pages.want(400, 420);
    await tester.pump(moment);
    expect(library.offsets, [0, 400]);
    final late = library.hold!;

    library
      ..counts = {june: 5}
      ..hold = null;
    final loaded = pages.startOver();
    expect((pages.head, pages.count, pages.photoAt(0)), (null, 0, null));
    await loaded;
    expect(library.offsets, [0, 400], reason: 'nothing of it is wanted yet');
    pages.want(0, 20);
    late.complete();
    await tester.pump(moment);

    expect(pages.count, 5);
    expect(pages.photoAt(4)!.takenAt, june);
    expect(pages.photoAt(5), isNull);
    expect(pages.photoAt(400), isNull);
  });

  testWidgets(
    "another list that doesn't load says why, and loads on the next try",
    (tester) async {
      final library = _Library({july: 3});
      final pages = library.pages;
      await pages.load();
      library.failing = true;
      await pages.startOver();
      expect(pages.error, isFormatException);
      expect(pages.head, isNull);

      library.failing = false;
      await pages.load();
      expect((pages.error, pages.count), (null, 3));
    },
  );

  testWidgets('says nothing once disposed', (tester) async {
    final library = _Library({july: 10})..hold = Completer();
    final pages = library.pages;
    await pages.load();
    pages.want(0, 5);
    pages.dispose();
    library.hold!.complete();
    await tester.pump(moment);
  });
}
