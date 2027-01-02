import 'dart:convert';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/browse_api.dart' show SortDirection;
import 'package:bookserver/data/library_type.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/online_pass.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/fake_server.dart';

Map<String, Object?> albumJson({
  int id = 7,
  String title = 'Mezzanine',
  Object? artist = const {'id': 3, 'name': 'Massive Attack'},
  bool various = false,
  int? year = 1998,
  bool hasCover = true,
}) => {
  'id': id,
  'title': title,
  'initial': title.substring(0, 1),
  'artist': artist,
  'various_artists': various,
  'year': year,
  'track_count': 11,
  'duration_ms': 3_801_000,
  'has_cover': hasCover,
};

Map<String, Object?> trackJson({int id = 21, String title = 'Teardrop'}) => {
  'id': id,
  'title': title,
  'album_id': 7,
  'disc_number': null,
  'track_number': 3,
  'duration_ms': 330_000,
  'artists': [
    {'id': 3, 'name': 'Massive Attack'},
    {'id': 4, 'name': 'Elizabeth Fraser'},
  ],
};

void main() {
  final origin = Uri.parse('https://books.example.ts.net');
  MusicApi apiFor(FakeServer server) =>
      MusicApi(ApiClient(server.client, origin));

  FakeServer answering(Object? json, {int status = 200}) =>
      FakeServer((_) async => jsonAnswer(json, status));

  void expectRequest(
    http.Request request,
    String method,
    String path, {
    Map<String, String> query = const {},
  }) {
    expect(request.method, method);
    expect(request.url.path, path);
    expect(request.url.queryParameters, query);
    expect(request.headers['authorization'], 'Bearer session-1');
  }

  test('music, photo, reports and video libraries are of their own modules, every other of books', () {
    expect(LibraryType.fromServer('music'), LibraryType.music);
    expect(LibraryType.music.module, 'music');
    expect(LibraryType.fromServer('photos'), LibraryType.photos);
    expect(LibraryType.photos.module, 'photos');
    expect(LibraryType.fromServer('reports'), LibraryType.reports);
    expect(LibraryType.reports.module, 'reports');
    for (final type in [LibraryType.movies, LibraryType.shows]) {
      expect(LibraryType.fromServer(type.name), type);
      expect(type.module, 'video');
    }
    for (final type in LibraryType.values.where(
      (t) => !{
        LibraryType.music,
        LibraryType.photos,
        LibraryType.reports,
        LibraryType.movies,
        LibraryType.shows,
      }.contains(t),
    )) {
      expect(type.module, 'books', reason: '$type');
    }
  });

  test(
    "lists a library's artists in the order's own direction without sending it",
    () async {
      final server = answering([
        {'id': 3, 'name': 'Massive Attack', 'initial': 'M', 'album_count': 2},
      ]);

      final artists = await apiFor(server).artistsOf(5, 'session-1');

      expect(
        [for (final a in artists) (a.id, a.name, a.initial, a.albumCount)],
        [(3, 'Massive Attack', 'M', 2)],
      );
      expectRequest(
        server.requests.single,
        'GET',
        '/api/v1/music/libraries/5/artists',
      );
    },
  );

  test('sends an order and a direction only where they differ from where it starts', () async {
    final server = answering(<Object?>[]);
    final api = apiFor(server);

    await api.artistsOf(
      5,
      'session-1',
      order: ArtistOrder.albums,
      direction: SortDirection.descending,
    );
    await api.artistsOf(5, 'session-1', direction: SortDirection.descending);
    await api.albumsOf(
      5,
      'session-1',
      order: AlbumOrder.year,
      direction: SortDirection.ascending,
    );
    await api.albumsOf(5, 'session-1', direction: SortDirection.ascending);

    expect(
      [for (final r in server.requests) r.url.queryParameters],
      [
        {'sort': 'albums'},
        {'direction': 'desc'},
        {'sort': 'year', 'direction': 'asc'},
        <String, String>{},
      ],
    );
  });

  test('sends a genre with both lists and a decade with the albums', () async {
    final server = answering(<Object?>[]);
    final api = apiFor(server);

    await api.artistsOf(5, 'session-1', genre: 'R&B');
    await api.albumsOf(
      5,
      'session-1',
      order: AlbumOrder.year,
      genre: 'R&B',
      decade: 1990,
    );

    expect(
      [for (final r in server.requests) r.url.queryParameters],
      [
        {'genre': 'R&B'},
        {'sort': 'year', 'genre': 'R&B', 'decade': '1990'},
      ],
    );
  });

  test("reads a library's genres and decades", () async {
    final server = answering({
      'genres': ['Electronic', 'R&B'],
      'decades': [2000, 1990],
    });

    final filters = await apiFor(server).filtersOf(5, 'session-1');

    expect(filters.genres, ['Electronic', 'R&B']);
    expect(filters.decades, [2000, 1990]);
    expectRequest(
      server.requests.single,
      'GET',
      '/api/v1/music/libraries/5/filters',
    );
  });

  test(
    "lists a library's albums: one main artist, or various, or none",
    () async {
      final server = answering([
        albumJson(),
        albumJson(id: 8, title: 'Café del Mar', artist: null, various: true),
        albumJson(id: 9, title: 'Field recordings', artist: null, year: null),
      ]);

      final albums = await apiFor(server).albumsOf(5, 'session-1');

      expect(
        [
          for (final a in albums)
            (a.id, a.title, a.artist?.name, a.variousArtists, a.year),
        ],
        [
          (7, 'Mezzanine', 'Massive Attack', false, 1998),
          (8, 'Café del Mar', null, true, 1998),
          (9, 'Field recordings', null, false, null),
        ],
      );
      final first = albums.first;
      expect(
        (first.initial, first.trackCount, first.durationMs, first.hasCover),
        ('M', 11, 3_801_000, true),
      );
      expect(first.artist, const ArtistName(id: 3, name: 'Massive Attack'));
      expectRequest(
        server.requests.single,
        'GET',
        '/api/v1/music/libraries/5/albums',
      );
    },
  );

  test("lists an artist's albums, of one library when it is named", () async {
    final server = answering([albumJson()]);
    final api = apiFor(server);

    await api.albumsOfArtist(3, 'session-1');
    await api.albumsOfArtist(3, 'session-1', libraryId: 5);

    expectRequest(server.requests[0], 'GET', '/api/v1/music/artists/3/albums');
    expectRequest(
      server.requests[1],
      'GET',
      '/api/v1/music/artists/3/albums',
      query: {'library': '5'},
    );
  });

  test("lists an album's tracks with their artists in order", () async {
    final server = answering([trackJson()]);

    final track = (await apiFor(server).tracksOf(7, 'session-1')).single;

    expect(
      (
        track.id,
        track.title,
        track.albumId,
        track.discNumber,
        track.trackNumber,
        track.durationMs,
      ),
      (21, 'Teardrop', 7, null, 3, 330_000),
    );
    expect(
      [for (final a in track.artists) a.name],
      ['Massive Attack', 'Elizabeth Fraser'],
    );
    expectRequest(
      server.requests.single,
      'GET',
      '/api/v1/music/albums/7/tracks',
    );
  });

  test('names the paths of a cover and a track file', () {
    expect(MusicApi.albumCoverPath(7), '/api/v1/music/albums/7/cover');
    expect(MusicApi.trackFilePath(21), '/api/v1/music/tracks/21/file');
  });

  test('searches with the query encoded whole', () async {
    final server = answering({
      'artists': [
        {'id': 3, 'name': 'Massive Attack', 'initial': 'M', 'album_count': 2},
      ],
      'albums': [albumJson()],
      'tracks': [trackJson()],
    });

    final found = await apiFor(server).search('tear & drop', 'session-1');

    expect(found.isEmpty, isFalse);
    expect(
      (found.artists.single.id, found.albums.single.id, found.tracks.single.id),
      (3, 7, 21),
    );
    expectRequest(
      server.requests.single,
      'GET',
      '/api/v1/music/search',
      query: {'query': 'tear & drop'},
    );
    final none = await apiFor(
      answering({'artists': [], 'albums': [], 'tracks': []}),
    ).search('x', 'session-1');
    expect(none.isEmpty, isTrue);
  });

  group('playlists', () {
    final playlist = {
      'id': 4,
      'name': 'Road trip',
      'track_count': 2,
      'duration_ms': 600_000,
    };

    test('lists the user\'s own', () async {
      final server = answering([playlist]);

      final playlists = await apiFor(server).playlists('session-1');

      expect(
        [for (final p in playlists) (p.id, p.name, p.trackCount, p.durationMs)],
        [(4, 'Road trip', 2, 600_000)],
      );
      expectRequest(server.requests.single, 'GET', '/api/v1/music/playlists');
    });

    test(
      'creates one with a POST and renames one with a PATCH, each answering it',
      () async {
        final server = answering(playlist);
        final api = apiFor(server);

        final created = await api.createPlaylist('session-1', 'Road trip');
        final renamed = await api.renamePlaylist('session-1', 4, 'Road trip');

        expect((created.id, renamed.name), (4, 'Road trip'));
        expectRequest(server.requests[0], 'POST', '/api/v1/music/playlists');
        expectRequest(server.requests[1], 'PATCH', '/api/v1/music/playlists/4');
        for (final request in server.requests) {
          expect(jsonDecode(request.body), {'name': 'Road trip'});
        }
      },
    );

    test('deletes one', () async {
      final server = FakeServer((_) async => http.Response('', 204));

      await apiFor(server).deletePlaylist('session-1', 4);

      expectRequest(
        server.requests.single,
        'DELETE',
        '/api/v1/music/playlists/4',
      );
    });

    test('reads its tracks, and sends the whole order with a PUT, a track as often as it repeats', () async {
      final server = answering([
        trackJson(),
        trackJson(id: 22, title: 'Angel'),
        trackJson(),
      ]);
      final api = apiFor(server);

      final tracks = await api.playlistTracks('session-1', 4);
      final now = await api.setPlaylistTracks('session-1', 4, [21, 22, 21]);

      expect([for (final t in tracks) t.id], [21, 22, 21]);
      expect([for (final t in now) t.id], [21, 22, 21]);
      expectRequest(
        server.requests[0],
        'GET',
        '/api/v1/music/playlists/4/tracks',
      );
      expectRequest(
        server.requests[1],
        'PUT',
        '/api/v1/music/playlists/4/tracks',
      );
      expect(jsonDecode(server.requests[1].body), {
        'tracks': [21, 22, 21],
      });
    });

    test('a refused name throws its key', () async {
      final server = answering({'error': 'invalid_name'}, status: 400);

      await expectLater(
        apiFor(server).createPlaylist('session-1', ''),
        throwsA(
          isA<ApiException>()
              .having((e) => e.key, 'key', 'invalid_name')
              .having((e) => e.status, 'status', 400),
        ),
      );
    });
  });

  group('MusicBrainz', () {
    final release = {
      'release_id': 'c2b6e1a4-1b4f-4c1e-9d4b-7b2c1e0f3a5d',
      'title': 'Homogenic',
      'artist': 'Björk',
      'year': 1997,
      'country': 'GB',
      'format': '2×CD',
      'track_count': 10,
      'release_type': 'Album',
      'score': 100,
      'same_track_count': true,
      'cover_url': 'https://coverartarchive.org/release/c2b6e1a4-1b4f-4c1e-9d4b-7b2c1e0f3a5d/front-250',
    };
    final matched = {
      ...albumJson(),
      'genres': 'trip hop, electronic',
      'release_type': 'Album',
      'matched': 'auto',
      'score': 97,
    };

    test("reads an album's MusicBrainz details, and none from an album without them", () {
      final album = MusicApi.albumFrom(matched);
      final plain = MusicApi.albumFrom(albumJson());
      final byNewerServer = MusicApi.albumFrom({
        ...matched,
        'matched': 'curator',
      });

      expect(
        (album.genres, album.releaseType, album.matched, album.score),
        ('trip hop, electronic', 'Album', AlbumMatch.auto, 97),
      );
      expect(
        (plain.genres, plain.releaseType, plain.matched, plain.score),
        (null, null, null, null),
      );
      expect(
        byNewerServer.matched,
        isNull,
        reason: 'a matcher this app doesn\'t know',
      );
    });

    test('asks for the releases of an album by its own search, else by the words given', () async {
      final server = answering({
        'query': 'Homogenic Björk',
        'candidates': [release],
      });
      final api = apiFor(server);

      final own = await api.albumCandidates('session-1', 7);
      await api.albumCandidates('session-1', 7, query: 'bjork & debut');

      expect(own.query, 'Homogenic Björk');
      final found = own.candidates.single;
      expect(
        (
          found.releaseId,
          found.title,
          found.artist,
          found.year,
          found.country,
          found.format,
          found.trackCount,
          found.releaseType,
          found.sameTrackCount,
          found.coverUrl,
        ),
        (
          release['release_id'],
          'Homogenic',
          'Björk',
          1997,
          'GB',
          '2×CD',
          10,
          'Album',
          true,
          release['cover_url'],
        ),
      );
      expectRequest(
        server.requests[0],
        'GET',
        '/api/v1/music/albums/7/metadata/candidates',
      );
      expectRequest(
        server.requests[1],
        'GET',
        '/api/v1/music/albums/7/metadata/candidates',
        query: {'query': 'bjork & debut'},
      );
    });

    test('chooses a release with a PUT and forgets it with a DELETE, each answering the album', () async {
      final server = answering(matched);
      final api = apiFor(server);

      final chosen = await api.chooseRelease('session-1', 7, 'abc');
      final forgotten = await api.forgetRelease('session-1', 7);

      expect((chosen.id, chosen.matched), (7, AlbumMatch.auto));
      expect(forgotten.id, 7);
      expectRequest(
        server.requests[0],
        'PUT',
        '/api/v1/music/albums/7/metadata_source',
      );
      expect(jsonDecode(server.requests[0].body), {'release_id': 'abc'});
      expectRequest(
        server.requests[1],
        'DELETE',
        '/api/v1/music/albums/7/metadata_source',
      );
    });

    test("starts the bulk pass and reads its status: the one running, the last one's end", () async {
      final running = {
        'scope': 'all',
        'started_at': 1,
        'albums': 9,
        'matched': 2,
        'unmatched': 1,
        'failed': 1,
      };
      final server = FakeServer(
        (request) async => jsonAnswer(switch (request.method) {
          'POST' => {'current': running, 'last': null},
          _ => {
            'current': null,
            'last': {
              ...running,
              'finished_at': 2,
              'outcome': 'provider_unavailable',
            },
          },
        }, request.method == 'POST' ? 202 : 200),
      );
      final api = apiFor(server);

      final started = await api.startAlbumPass('session-1');
      final ended = await api.albumPassStatus('session-1');

      final progress = started.running!;
      expect(
        (
          progress.all,
          progress.matched,
          progress.unmatched,
          progress.failed,
          progress.done,
        ),
        (9, 2, 1, 1, 4),
      );
      expect(started.last, isNull);
      expect(ended.running, isNull);
      expect(ended.last?.done, 4);
      expect(ended.outcome, OnlinePassOutcome.providerUnavailable);
      expectRequest(server.requests[0], 'POST', '/api/v1/music/metadata/scan');
      expectRequest(
        server.requests[1],
        'GET',
        '/api/v1/music/metadata/scan/status',
      );
    });

    test('an end of a pass this app doesn\'t know reads as none', () async {
      final server = answering({
        'current': null,
        'last': {
          'albums': 1,
          'matched': 1,
          'unmatched': 0,
          'failed': 0,
          'outcome': 'paused',
        },
      });

      final status = await apiFor(server).albumPassStatus('session-1');

      expect((status.last?.matched, status.outcome), (1, null));
    });
  });

  test('refuses an answer of another shape', () async {
    final cases = <(Object?, Future<Object?> Function(MusicApi api))>[
      ({'id': 1}, (api) => api.artistsOf(5, 'session-1')),
      ({'genres': <Object?>[]}, (api) => api.filtersOf(5, 'session-1')),
      (
        {
          'genres': [3],
          'decades': <Object?>[],
        },
        (api) => api.filtersOf(5, 'session-1'),
      ),
      (
        {
          'genres': <Object?>[],
          'decades': ['1990'],
        },
        (api) => api.filtersOf(5, 'session-1'),
      ),
      (
        [
          {'id': 3, 'name': 'X', 'initial': 'X'},
        ],
        (api) => api.artistsOf(5, 'session-1'),
      ),
      (
        [
          {...albumJson(), 'artist': 'Massive Attack'},
        ],
        (api) => api.albumsOf(5, 'session-1'),
      ),
      (
        [
          {...albumJson()}..remove('has_cover'),
        ],
        (api) => api.albumsOf(5, 'session-1'),
      ),
      (
        [
          {...trackJson(), 'artists': null},
        ],
        (api) => api.tracksOf(7, 'session-1'),
      ),
      ({'artists': [], 'albums': []}, (api) => api.search('x', 'session-1')),
      (
        {'id': 4, 'name': 'Road trip'},
        (api) => api.createPlaylist('session-1', 'Road trip'),
      ),
      ({'tracks': []}, (api) => api.setPlaylistTracks('session-1', 4, [])),
      (
        [
          {...albumJson(), 'genres': 3},
        ],
        (api) => api.albumsOf(5, 'session-1'),
      ),
      ({'candidates': []}, (api) => api.albumCandidates('session-1', 7)),
      (
        {
          'query': 'x',
          'candidates': [
            {'release_id': 'x', 'title': 'X'},
          ],
        },
        (api) => api.albumCandidates('session-1', 7),
      ),
      ({'current': null}, (api) => api.albumPassStatus('session-1')),
      (
        {
          'current': {'albums': 1},
          'last': null,
        },
        (api) => api.startAlbumPass('session-1'),
      ),
    ];
    for (final (answer, call) in cases) {
      await expectLater(
        call(apiFor(answering(answer))),
        throwsFormatException,
        reason: '$answer',
      );
    }
  });

  test('an album, a track and a playlist written as JSON read back the same, as the server sent '
      'them', () {
    final album = {
      'id': 3,
      'title': 'Homogenic',
      'initial': 'H',
      'artist': {'id': 4, 'name': 'Björk'},
      'various_artists': false,
      'year': 1997,
      'track_count': 10,
      'duration_ms': 2600000,
      'has_cover': true,
    };
    final various = {
      ...album,
      'artist': null,
      'various_artists': true,
      'year': null,
    };
    final track = {
      'id': 7,
      'title': 'Jóga',
      'album_id': 3,
      'disc_number': null,
      'track_number': 2,
      'duration_ms': null,
      'artists': [
        {'id': 4, 'name': 'Björk'},
        {'id': 5, 'name': 'Mark Bell'},
      ],
    };
    final playlist = {
      'id': 2,
      'name': 'Morning',
      'track_count': 1,
      'duration_ms': 300000,
    };
    final matched = {
      ...album,
      'genres': 'electronic',
      'release_type': 'Album',
      'matched': 'admin',
      'score': 100,
    };

    expect(MusicApi.albumJson(MusicApi.albumFrom(album)), album);
    expect(MusicApi.albumJson(MusicApi.albumFrom(various)), various);
    expect(MusicApi.albumJson(MusicApi.albumFrom(matched)), matched);
    expect(MusicApi.trackJson(MusicApi.trackFrom(track)), track);
    expect(MusicApi.playlistJson(MusicApi.playlistFrom(playlist)), playlist);
  });
}
