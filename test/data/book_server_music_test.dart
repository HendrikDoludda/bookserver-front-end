import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/book_server_music.dart';
import 'package:bookserver/data/browse_api.dart' show SortDirection;
import 'package:bookserver/data/music_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/music_server.dart';
import '../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  List<String> asked(MusicServer music) => [
    for (final request in music.server.requests)
      if (request.url.path.startsWith('/api/v1/music')) '${request.url}',
  ].map((url) => url.substring(url.indexOf('/api'))).toList();

  test('asks the book server by its numbers, in the order given', () async {
    final music = MusicServer();
    final source = BookServerMusic(await signedInSession(music.server));

    final artists = await source.artists(
      '2',
      order: ArtistOrder.albums,
      direction: SortDirection.descending,
    );
    final albums = await source.albums(
      '2',
      order: AlbumOrder.year,
      direction: SortDirection.ascending,
    );
    await source.albumsOf(artists.first, libraryKey: '2');
    await source.albumsOf(artists.first);
    final tracks = await source.tracksOf(albums.first);

    expect(asked(music), [
      '/api/v1/music/libraries/2/artists?sort=albums',
      '/api/v1/music/libraries/2/albums?sort=year&direction=asc',
      '/api/v1/music/artists/${artists.first.id}/albums?library=2',
      '/api/v1/music/artists/${artists.first.id}/albums',
      '/api/v1/music/albums/9/tracks',
    ]);
    expect((tracks.first.key, tracks.first.albumKey), ('1', '9'));
  });

  test("a track's file streams with the range asked for", () async {
    final music = MusicServer();
    final source = BookServerMusic(await signedInSession(music.server));
    final track = (await source.tracksOf(
      MusicApi.albumFrom(music.albums.first),
    )).first;

    final answer = await source.fetch(track, 'GET', range: 'bytes=2-');

    expect(await answer.stream.bytesToString(), 'song 1');
    final request = music.server.requests.last;
    expect(request.url.path, '/api/v1/music/tracks/1/file');
    expect(request.headers['range'], 'bytes=2-');
  });

  test("without a download, a server that doesn't answer and a missing cover throw", () async {
    var down = false;
    final music = MusicServer(
      answer: (_) async => down ? http.Response('', 503) : null,
    );
    final source = BookServerMusic(await signedInSession(music.server));

    await expectLater(
      source.cover('9', width: 1),
      throwsA(isA<ApiException>()),
    );
    down = true;
    await expectLater(
      source.tracksOf(MusicApi.albumFrom(music.albums.first)),
      throwsA(isA<ConnectionException>()),
    );
  });

  test('two sources of one server are the same server', () async {
    final session = await signedInSession(MusicServer().server);

    expect(BookServerMusic(session).id, BookServerMusic(session).id);
  });
}
