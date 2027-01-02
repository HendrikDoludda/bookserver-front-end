import 'dart:async';

import 'package:bookserver/data/heic_support.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/photos/photo_album_card.dart';
import 'package:bookserver/ui/photos/photo_album_screen.dart';
import 'package:bookserver/ui/photos/photo_library_screen.dart';
import 'package:bookserver/ui/photos/photo_tile.dart';
import 'package:bookserver/ui/photos/photo_viewer.dart';
import 'package:bookserver/ui/photos/viewed_photo.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../support/fake_server.dart';
import '../../support/photo_server.dart';
import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });
  setUp(() {
    PaintingBinding.instance.imageCache.clear();
    HeicSupport.forTests = true;
  });
  tearDown(() => HeicSupport.forTests = null);

  Finder tab(String name) => find.widgetWithText(Tab, name);

  Finder reload() => find.byTooltip(english.text('browse.reload'));

  Finder tileOf(int id) => find.byWidgetPredicate(
    (widget) => widget is PhotoTile && widget.photo?.key == '$id',
  );

  int asked(PhotoServer photos, String path) => photos.server.requests
      .where((one) => one.url.path == '/api/v1/photos/$path')
      .length;

  /// Opens the library "Trips" of [photos].
  Future<void> open(
    WidgetTester tester,
    PhotoServer photos, {
    Size size = const Size(390, 800),
    Catalog? catalog,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpApp(
      tester,
      catalog: catalog ?? english,
      store: signedInStore(),
      server: photos.server,
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(cardNamed('Trips'), 200);
    await tester.pumpAndSettle();
    await tester.tap(cardNamed('Trips'));
    await tester.pumpAndSettle();
  }

  /// Opens "Trips", its albums, then the album [names] lead to.
  Future<void> openAlbum(
    WidgetTester tester,
    PhotoServer photos,
    List<String> names, {
    Size size = const Size(390, 800),
    Catalog? catalog,
  }) async {
    await open(tester, photos, size: size, catalog: catalog);
    await tester.tap(tab((catalog ?? english).text('photos.albums')));
    await tester.pumpAndSettle();
    for (final name in names) {
      await tester.tap(cardNamed(name));
      await tester.pumpAndSettle();
    }
  }

  ScrollPosition position(WidgetTester tester, Type screen) => tester
      .widget<CustomScrollView>(
        find.descendant(
          of: find.byType(screen, skipOffstage: false),
          matching: find.byType(CustomScrollView, skipOffstage: false),
          skipOffstage: false,
        ),
      )
      .controller!
      .position;

  group('the library', () {
    testWidgets(
      'opens on the timeline and asks for albums at their tab, once',
      (tester) async {
        final photos = PhotoServer(
          {'2026-07': 2},
          albums: [
            ServedAlbum(1, 'Beach', photos: 1, firstId: 11),
            ServedAlbum(
              2,
              'Cities',
              albums: [ServedAlbum(3, 'Rome', photos: 12, firstId: 21)],
            ),
          ],
        );
        await open(tester, photos);
        expect(find.text('2 photos'), findsOneWidget);
        expect(asked(photos, 'libraries/4/albums'), 0);

        await tester.tap(tab('Albums'));
        await tester.pumpAndSettle();
        expect(find.text('2 albums'), findsOneWidget);
        expect(find.byType(PhotoTile), findsNothing);
        expect(tester.widget<CoverCard>(cardNamed('Beach')).detail, '1 photo');
        expect(
          tester.widget<CoverCard>(cardNamed('Cities')).detail,
          '12 photos',
        );
        expect(photos.thumbnails, containsAll([11, 21]));

        await tester.tap(tab('Timeline'));
        await tester.pumpAndSettle();
        await tester.tap(tab('Albums'));
        await tester.pumpAndSettle();
        expect(asked(photos, 'libraries/4/albums'), 1);
        expect(asked(photos, 'libraries/4/months'), 1);
      },
    );

    testWidgets('keeps the timeline where it was', (tester) async {
      final photos = PhotoServer(
        {'2026-07': 1000},
        albums: [ServedAlbum(1, 'Beach', photos: 1)],
      );
      await open(tester, photos);
      position(tester, PhotoLibraryScreen).jumpTo(5000);
      await tester.pumpAndSettle();
      await tester.tap(tab('Albums'));
      await tester.pumpAndSettle();
      await tester.tap(tab('Timeline'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<CustomScrollView>(find.byType(CustomScrollView))
            .controller!
            .position
            .pixels,
        5000,
      );
    });

    testWidgets('Reload loads the tab on screen alone', (tester) async {
      final photos = PhotoServer(
        {'2026-07': 1},
        albums: [ServedAlbum(1, 'Beach', photos: 1)],
      );
      await openAlbum(tester, photos, []);
      expect(find.text('1 album'), findsOneWidget);
      photos.albums = [...photos.albums, ServedAlbum(2, 'City', photos: 1)];
      await tester.tap(reload());
      await tester.pumpAndSettle();
      expect(find.text('2 albums'), findsOneWidget);
      expect(asked(photos, 'libraries/4/months'), 1);

      await tester.tap(tab('Timeline'));
      await tester.pumpAndSettle();
      await tester.tap(reload());
      await tester.pumpAndSettle();
      expect(asked(photos, 'libraries/4/months'), 2);
      expect(asked(photos, 'libraries/4/albums'), 2);
    });

    testWidgets('says when it has no albums', (tester) async {
      await openAlbum(tester, PhotoServer({}), []);
      expect(find.text(english.text('photos.empty')), findsOneWidget);
    });

    testWidgets('albums that fail leave the timeline and load on Reload', (
      tester,
    ) async {
      final photos = PhotoServer(
        {'2026-07': 2},
        albums: [ServedAlbum(1, 'Beach', photos: 1)],
      );
      photos.answer = (request) async => request.url.path.endsWith('/albums')
          ? jsonAnswer({'error': 'internal_error'}, 500)
          : null;
      await openAlbum(tester, photos, []);
      final again = find.widgetWithText(
        FilledButton,
        english.text('browse.reload'),
      );
      expect(again, findsOneWidget);
      await tester.tap(tab('Timeline'));
      await tester.pumpAndSettle();
      expect(again, findsNothing);
      expect(find.byType(PhotoTile), findsNWidgets(2));

      await tester.tap(tab('Albums'));
      await tester.pumpAndSettle();
      photos.answer = null;
      await tester.tap(again);
      await tester.pumpAndSettle();
      expect(cardNamed('Beach'), findsOneWidget);
    });

    testWidgets('leaving while albums load does no harm', (tester) async {
      final hold = Completer<http.Response?>();
      final photos = PhotoServer({'2026-07': 1});
      photos.answer = (request) async =>
          request.url.path.endsWith('/albums') ? hold.future : null;
      await open(tester, photos);
      await tester.tap(tab('Albums'));
      await tester.pump();
      await tester.tap(find.byType(BackButton));
      await tester.pump(const Duration(seconds: 1));
      hold.complete(null);
      await tester.pumpAndSettle();
      expect(cardNamed('Trips'), findsOneWidget);
    });

    testWidgets('an album without a picture has the placeholder', (
      tester,
    ) async {
      await openAlbum(
        tester,
        PhotoServer({}, albums: [ServedAlbum(1, 'Beach', heicCount: 2)]),
        [],
      );
      expect(
        find.descendant(
          of: find.byType(PhotoAlbumCard),
          matching: find.byType(CoverPlaceholder),
        ),
        findsOneWidget,
      );
    });
  });

  group('an album', () {
    testWidgets('shows its albums, then its photos, oldest first', (
      tester,
    ) async {
      final photos = PhotoServer(
        {},
        albums: [
          ServedAlbum(
            1,
            'Italy',
            photos: 4,
            firstId: 11,
            albums: [
              ServedAlbum(2, 'Naples', photos: 1, firstId: 31),
              ServedAlbum(3, 'Rome', photos: 2, firstId: 41),
            ],
          ),
        ],
      );
      await openAlbum(tester, photos, ['Italy']);
      expect(find.text('Italy'), findsOneWidget);
      expect(find.text('2 albums · 4 photos'), findsOneWidget);
      expect(find.byType(PhotoAlbumCard), findsNWidgets(2));
      expect(
        [
          for (final tile in tester.widgetList<PhotoTile>(
            find.byType(PhotoTile),
          ))
            tile.photo!.key,
        ],
        ['11', '12', '13', '14'],
      );
      expect(
        tester.getRect(tileOf(11)).top,
        greaterThan(tester.getRect(cardNamed('Rome')).bottom - 0.01),
      );
      expect(tester.getSize(tileOf(11)).width, closeTo(390 / 3, 3));
    });

    testWidgets('counts only what it holds', (tester) async {
      await openAlbum(
        tester,
        PhotoServer(
          {},
          albums: [
            ServedAlbum(
              1,
              'Italy',
              albums: [ServedAlbum(2, 'Rome', photos: 1)],
            ),
          ],
        ),
        ['Italy'],
      );
      expect(find.text('1 album'), findsOneWidget);
      expect(find.byType(PhotoTile), findsNothing);
      await tester.tap(cardNamed('Rome'));
      await tester.pumpAndSettle();
      expect(find.text('1 photo'), findsOneWidget);
      expect(find.byType(PhotoAlbumCard), findsNothing);
    });

    testWidgets('opens three levels deep, and Back leads up one at a time', (
      tester,
    ) async {
      final photos = PhotoServer(
        {},
        albums: [
          ServedAlbum(
            1,
            'Europe',
            albums: [
              ServedAlbum(
                2,
                'Italy',
                photos: 1,
                albums: [ServedAlbum(3, 'Rome', photos: 2, firstId: 5)],
              ),
            ],
          ),
        ],
      );
      await openAlbum(tester, photos, ['Europe', 'Italy', 'Rome']);
      expect(find.text('2 photos'), findsOneWidget);
      expect(tileOf(5), findsOneWidget);
      for (final line in ['1 album · 1 photo', '1 album', '1 album']) {
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.text(line), findsOneWidget);
      }
      expect(find.byType(PhotoLibraryScreen), findsOneWidget);
    });

    testWidgets('without HEIC on the device, says how many are shown', (
      tester,
    ) async {
      HeicSupport.forTests = false;
      final photos = PhotoServer(
        {},
        albums: [
          ServedAlbum(1, 'Beach', photos: 2, heicCount: 11),
          ServedAlbum(2, 'City', heicCount: 13),
        ],
      );
      await openAlbum(tester, photos, ['Beach']);
      expect(find.textContaining('2 of 13 photos shown'), findsOneWidget);
      expect(find.byType(PhotoTile), findsNWidgets(2));
      final lists = photos.server.requests.where(
        (one) => one.url.path.contains('/photos/albums/'),
      );
      expect(lists, hasLength(2));
      for (final request in lists) {
        expect(request.url.queryParameters['heic'], 'false');
      }

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(tester.widget<CoverCard>(cardNamed('City')).detail, '13 photos');
      await tester.tap(cardNamed('City'));
      await tester.pumpAndSettle();
      expect(find.textContaining('0 of 13 photos shown'), findsOneWidget);
      expect(find.byType(PhotoTile), findsNothing);
    });

    testWidgets('loads its next page only once scrolled near it', (
      tester,
    ) async {
      final photos = PhotoServer(
        {},
        albums: [ServedAlbum(1, 'Beach', photos: 1000)],
      );
      await openAlbum(tester, photos, ['Beach']);
      expect(photos.offsets, [0]);
      final scroll = position(tester, PhotoAlbumScreen);
      scroll.jumpTo(scroll.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(photos.offsets, [0, 800]);
      expect(tileOf(1000), findsOneWidget);
    });

    testWidgets('one that is gone says so, and Reload brings it back', (
      tester,
    ) async {
      final beach = ServedAlbum(1, 'Beach', photos: 1);
      final photos = PhotoServer({}, albums: [beach]);
      await openAlbum(tester, photos, []);
      photos.albums = [];
      await tester.tap(cardNamed('Beach'));
      await tester.pumpAndSettle();
      expect(find.text(english.text('errors.not_found')), findsOneWidget);
      photos.albums = [beach];
      await tester.tap(
        find.widgetWithText(FilledButton, english.text('browse.reload')),
      );
      await tester.pumpAndSettle();
      expect(tileOf(1), findsOneWidget);
    });

    testWidgets('Reload shows what a scan added', (tester) async {
      final beach = ServedAlbum(1, 'Beach', photos: 1);
      await openAlbum(tester, PhotoServer({}, albums: [beach]), ['Beach']);
      beach
        ..photos = 2
        ..albums = [ServedAlbum(2, 'Dunes', photos: 1, firstId: 9)];
      await tester.tap(reload());
      await tester.pumpAndSettle();
      expect(find.text('1 album · 2 photos'), findsOneWidget);
    });

    testWidgets('a wide window shows the sidebar beside it', (tester) async {
      await openAlbum(
        tester,
        PhotoServer({}, albums: [ServedAlbum(1, 'Beach', photos: 1)]),
        ['Beach'],
        size: const Size(1000, 800),
      );
      final entry = find.widgetWithText(ListTile, 'Trips');
      expect(entry, findsOneWidget);
      expect(tester.widget<ListTile>(entry).selected, isTrue);
    });
  });

  group('the viewer from an album', () {
    /// Pumps while real time passes, in which pictures decode.
    Future<void> settle(WidgetTester tester) async {
      for (var frame = 0; frame < 40; frame++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)),
        );
        await tester.pump(const Duration(milliseconds: 30));
      }
    }

    int shown(WidgetTester tester) => int.parse(
      tester
          .widgetList<ViewedPhoto>(find.byType(ViewedPhoto).hitTestable())
          .single
          .photo!
          .key,
    );

    testWidgets('stays within it, oldest first', (tester) async {
      await openAlbum(
        tester,
        PhotoServer(
          {'2026-07': 9},
          albums: [ServedAlbum(1, 'Beach', photos: 2, firstId: 50)],
        ),
        ['Beach'],
      );
      await tester.tap(tileOf(50));
      await settle(tester);
      expect(shown(tester), 50);
      expect(find.text('Jan 1, 2025 12:00 PM'), findsOneWidget);
      for (var turn = 0; turn < 2; turn++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await settle(tester);
        expect(shown(tester), 51, reason: 'the last at the second turn');
      }
    });

    testWidgets('Back shows the photo looked at last, below the cards', (
      tester,
    ) async {
      await openAlbum(
        tester,
        PhotoServer(
          {},
          albums: [
            ServedAlbum(
              1,
              'Italy',
              photos: 100,
              firstId: 101,
              albums: [
                ServedAlbum(2, 'Naples', photos: 1),
                ServedAlbum(3, 'Rome', photos: 1, firstId: 2),
              ],
            ),
          ],
        ),
        ['Italy'],
      );
      await tester.tap(tileOf(101));
      await settle(tester);
      for (var turn = 0; turn < 20; turn++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }
      await settle(tester);
      final last = shown(tester);
      expect(last, greaterThan(115));
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.byType(PhotoViewer), findsNothing);
      expect(tileOf(last).hitTestable(), findsOneWidget);
      expect(tester.getCenter(tileOf(last)).dy, inInclusiveRange(350, 550));
    });

    testWidgets('Back leaves an album that need not scroll as it was', (
      tester,
    ) async {
      await openAlbum(
        tester,
        PhotoServer({}, albums: [ServedAlbum(1, 'Beach', photos: 100)]),
        ['Beach'],
      );
      await tester.tap(tileOf(2));
      await settle(tester);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(position(tester, PhotoAlbumScreen).pixels, 0);
    });
  });

  testWidgets('a screen reader hears a card as one button', (tester) async {
    final semantics = tester.ensureSemantics();
    await openAlbum(
      tester,
      PhotoServer({}, albums: [ServedAlbum(1, 'Beach', photos: 13)]),
      [],
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel(RegExp('Beach'))),
      isSemantics(
        label: 'Beach\n13 photos',
        isButton: true,
        hasTapAction: true,
      ),
    );
    semantics.dispose();
  });

  testWidgets('counts in German', (tester) async {
    final german = Catalog.fromJson(
      {
        'photos': {
          'albums': 'Alben',
          'timeline': 'Zeitleiste',
          'album_count.one': '{count} Album',
          'album_count.other': '{count} Alben',
          'photo_count.one': '{count} Foto',
          'photo_count.other': '{count} Fotos',
        },
      },
      language: 'de',
      fallback: english,
    );
    await openAlbum(
      tester,
      PhotoServer(
        {},
        albums: [
          ServedAlbum(
            1,
            'Italien',
            photos: 2,
            albums: [ServedAlbum(2, 'Rom', photos: 1, firstId: 9)],
          ),
        ],
      ),
      [],
      catalog: german,
    );
    expect(tab('Zeitleiste'), findsOneWidget);
    expect(find.text('3 Fotos'), findsOneWidget);
    await tester.tap(cardNamed('Italien'));
    await tester.pumpAndSettle();
    expect(find.text('1 Album · 2 Fotos'), findsOneWidget);
  });
}
