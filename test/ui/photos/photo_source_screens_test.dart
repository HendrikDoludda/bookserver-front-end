import 'dart:async';

import 'package:bookserver/app.dart';
import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/photos/photo_album_screen.dart';
import 'package:bookserver/ui/photos/photo_images.dart';
import 'package:bookserver/ui/photos/photo_library_screen.dart';
import 'package:bookserver/ui/photos/photo_place.dart';
import 'package:bookserver/ui/photos/photo_tile.dart';
import 'package:bookserver/ui/photos/photo_viewer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_photo_source.dart';
import '../../support/photo_server.dart';
import '../../support/screens.dart';

/// The photo screens on a server other than the book server.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });
  setUp(() => PaintingBinding.instance.imageCache.clear());

  const beach = FakeSourceAlbum(
    'a-1',
    'Beach',
    photos: [FakeSourcePhoto('p-1'), FakeSourcePhoto('p-2')],
  );

  late PhotoServer bookServer;

  /// Opens [source]'s library `lib-7`, on a page as its media server's would be.
  Future<void> open(WidgetTester tester, FakePhotoSource source) async {
    bookServer = PhotoServer({'2026-07': 1});
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: bookServer.server,
    );
    await tester.pumpAndSettle();
    final app = tester.widget<BookserverApp>(find.byType(BookserverApp));
    const library = (key: 'lib-7', name: 'Holidays');
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .push(
            MaterialPageRoute<void>(
              builder: (_) => PhotoLibraryScreen(
                place: PhotoPlace(
                  session: app.session,
                  catalogs: app.catalogs,
                  account: app.account,
                  downloads: app.downloads,
                  audiobooks: app.audiobooks,
                  mediaServers: app.mediaServers,
                  source: source,
                  library: library,
                ),
                library: library,
              ),
            ),
          ),
    );
    await tester.pumpAndSettle();
  }

  /// Pumps while real time passes, in which pictures decode.
  Future<void> settle(WidgetTester tester) async {
    for (var frame = 0; frame < 40; frame++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  testWidgets(
    'without a timeline or details, only albums and photos are offered, all from that server',
    (tester) async {
      final source = FakePhotoSource('plex', albumList: const [beach]);
      await open(tester, source);
      expect(find.widgetWithText(AppBar, 'Holidays'), findsOneWidget);
      expect(find.byType(TabBar), findsNothing);

      await tester.tap(cardNamed('Beach'));
      await tester.pumpAndSettle();
      expect(find.byType(PhotoAlbumScreen), findsOneWidget);
      expect(find.byType(PhotoTile), findsNWidgets(2));

      await tester.tap(find.byType(PhotoTile).last);
      await settle(tester);
      expect(find.byType(PhotoViewer), findsOneWidget);
      expect(
        find.byTooltip(english.text('photos.slideshow_play')),
        findsOneWidget,
      );
      expect(find.byTooltip(english.text('photos.details')), findsNothing);
      expect(
        source.asked,
        containsAllInOrder([
          'albums lib-7',
          'contents a-1',
          'photos a-1 from 0',
          'original p-2',
          'original p-1',
        ]),
      );
      expect(source.asked, containsAll(['thumbnail p-1', 'thumbnail p-2']));
      expect(
        bookServer.server.requests.where(
          (request) => request.url.path.startsWith('/api/v1/photos/'),
        ),
        isEmpty,
      );
    },
  );

  testWidgets("a library that doesn't load says why, and Reload tries again", (
    tester,
  ) async {
    final source = FakePhotoSource('plex', albumList: const [beach])
      ..failure = const ConnectionException('gone');
    await open(tester, source);
    expect(cardNamed('Beach'), findsNothing);
    expect(tester.takeException(), isNull);

    source.failure = null;
    await tester.tap(find.byTooltip(english.text('browse.reload')).first);
    await tester.pumpAndSettle();
    expect(cardNamed('Beach'), findsOneWidget);
  });

  testWidgets('an album whose server has signed the user out says so', (
    tester,
  ) async {
    final source = FakePhotoSource('plex', albumList: const [beach]);
    await open(tester, source);
    source.failure = const MediaServerSignedOut();
    await tester.tap(cardNamed('Beach'));
    await tester.pumpAndSettle();
    expect(
      find.text(english.text('media.signed_out_by_server')),
      findsOneWidget,
    );
  });

  testWidgets('an empty library says so', (tester) async {
    await open(tester, FakePhotoSource('plex'));
    expect(find.text(english.text('photos.empty')), findsOneWidget);
  });

  testWidgets("photos whose thumbnails don't load keep their tiles", (
    tester,
  ) async {
    final source = FakePhotoSource('plex', albumList: const [beach])
      ..hasThumbnails = false;
    await open(tester, source);
    await tester.tap(cardNamed('Beach'));
    await settle(tester);
    expect(source.asked, contains('thumbnail p-2'));
    expect(find.byType(PhotoTile), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  test("two servers' photos with one key are two pictures", () {
    final plex = FakePhotoSource('plex');
    expect(thumbnailOf(plex, '1'), thumbnailOf(FakePhotoSource('plex'), '1'));
    expect(
      thumbnailOf(plex, '1'),
      isNot(thumbnailOf(FakePhotoSource('emby'), '1')),
    );
    expect(thumbnailOf(plex, '1'), isNot(originalOf(plex, '1')));
  });
}
