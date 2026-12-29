import 'dart:async';

import 'package:bookserver/data/photos_api.dart';
import 'package:bookserver/ui/photos/album_pages.dart';
import 'package:bookserver/ui/photos/photo_pages.dart';
import 'package:flutter_test/flutter_test.dart';

/// An album as the server holds it: [count] photos, and what its counts say where they are [stale].
class _Album {
  _Album(this.count);

  int count;
  int? stale;
  final offsets = <int>[];
  var loads = 0;
  Completer<void>? hold;

  late final pages = AlbumPages(
    loadContents: () async {
      loads++;
      final said = stale ?? count;
      return PhotoAlbumContents(
        photoCount: said + 3,
        listedCount: said,
        albums: const [],
      );
    },
    loadPhotos: (offset, limit) async {
      offsets.add(offset);
      final count = this.count;
      await hold?.future;
      return [
        for (var id = offset; id < count && id < offset + limit; id++)
          Photo(
            id: id,
            takenAt: DateTime.utc(2025, 1, 1 + id),
            width: 4,
            height: 3,
          ),
      ];
    },
  );
}

void main() {
  const moment = Duration(milliseconds: 1);

  testWidgets('counts the photos listed and loads only the pages wanted', (
    tester,
  ) async {
    final album = _Album(500);
    final pages = album.pages;
    expect(pages.count, 0);
    pages.want(0, 20);
    await pages.load();
    await tester.pump(moment);
    expect(pages.count, 500);
    expect(album.offsets, [0]);

    pages.want(450, 600);
    await tester.pump(moment);
    expect(album.offsets, [0, 400]);
    expect(pages.photoAt(499)!.key, '499');
    expect(pages.photoAt(300), isNull);
    expect(album.loads, 1);
    pages.dispose();
  });

  testWidgets('an album without photos asks for none', (tester) async {
    final album = _Album(0);
    await album.pages.load();
    album.pages.want(0, 20);
    await tester.pump(moment);
    expect(album.offsets, isEmpty);
    album.pages.dispose();
  });

  testWidgets('loads the counts again once a page holds more or fewer', (
    tester,
  ) async {
    for (final now in [30, 10]) {
      final album = _Album(20);
      final pages = album.pages;
      await pages.load();
      album.count = now;
      pages.want(0, 10);
      await tester.pump(moment);
      await tester.pump(moment);
      expect(album.loads, 2);
      expect(pages.count, now);
      expect(pages.photoAt(now - 1)!.key, '${now - 1}');
      pages.dispose();
    }
  });

  testWidgets('counts that never match are loaded again only once', (
    tester,
  ) async {
    final album = _Album(1000)..stale = 900;
    final pages = album.pages;
    await pages.load();
    for (var turn = 0; turn < 10; turn++) {
      pages.want(800, 899);
      await tester.pump(PhotoPages.reloadGap * 2);
    }
    expect(album.loads, 2);
    pages.dispose();
  });

  testWidgets('drops an answer from before a reload', (tester) async {
    final album = _Album(5)..hold = Completer();
    final pages = album.pages;
    await pages.load();
    pages.want(0, 4);
    final held = album.hold!;
    album
      ..hold = null
      ..count = 8;
    await pages.load();
    await tester.pump(moment);
    held.complete();
    await tester.pump(moment);
    expect(pages.photoAt(7)!.key, '7');
    expect(album.offsets, [0, 0]);
    expect(album.loads, 2);
    pages.dispose();
  });
}
