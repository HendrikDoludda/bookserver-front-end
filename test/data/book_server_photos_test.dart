import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/book_server_photos.dart';
import 'package:bookserver/data/heic_support.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/images.dart';
import '../support/photo_server.dart';
import '../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => HeicSupport.forTests = false);
  tearDown(() => HeicSupport.forTests = null);

  PhotoServer trips({Future<http.Response?> Function(http.Request)? answer}) =>
      PhotoServer(
        {'2026-07': 3},
        albums: [ServedAlbum(5, 'Beach', photos: 2, firstId: 11)],
        answer: answer,
      );

  test('asks the book server by its numbers, HEICs left out where the device '
      "can't show them", () async {
    final photos = trips();
    final source = BookServerPhotos(await signedInSession(photos.server));

    final months = await source.monthsOf('4');
    final newest = await source.photosOf('4', offset: 1, limit: 2);
    final album = (await source.albums('4')).single;
    final contents = await source.contentsOf(album);
    final inAlbum = await source.photosIn(album, offset: 0, limit: 10);
    final details = await source.detailsOf('11');

    expect(months.photoCount, 3);
    expect([for (final photo in newest) photo.key], ['2', '3']);
    expect((album.key, album.coverPhotoKey), ('5', '11'));
    expect(contents.photoCount, 2);
    expect([for (final photo in inAlbum) photo.key], ['11', '12']);
    expect(details.fileName, 'IMG_11.HEIC');
    final asked = [
      for (final request in photos.server.requests)
        if (request.url.path.startsWith('/api/v1/photos/')) request.url,
    ];
    expect(
      [for (final url in asked) url.path.substring('/api/v1/photos/'.length)],
      [
        'libraries/4/months',
        'libraries/4/items',
        'libraries/4/albums',
        'albums/5',
        'albums/5/items',
        'items/11',
      ],
    );
    for (final index in [0, 1, 3, 4]) {
      expect(asked[index].queryParameters['heic'], 'false', reason: '$index');
    }
  });

  test('fetches a thumbnail and an original, signed in', () async {
    final photos = trips();
    final source = BookServerPhotos(await signedInSession(photos.server));

    expect(await source.thumbnail('7'), onePixelPng);
    expect(await source.original('8'), onePixelPng);

    expect(photos.thumbnails, {7});
    expect(photos.originals, [8]);
    expect(
      photos.server.requests.last.headers['authorization'],
      startsWith('Bearer '),
    );
  });

  test("a server that doesn't answer and a missing photo throw", () async {
    var down = true;
    final photos = trips(
      answer: (_) async => down ? http.Response('', 503) : notFound(),
    );
    final source = BookServerPhotos(await signedInSession(photos.server));

    await expectLater(source.albums('4'), throwsA(isA<ConnectionException>()));
    down = false;
    await expectLater(source.thumbnail('7'), throwsA(isA<ApiException>()));
  });

  test('two sources of one server are the same server', () async {
    final session = await signedInSession(trips().server);

    expect(BookServerPhotos(session).id, BookServerPhotos(session).id);
  });
}
