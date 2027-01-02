import 'dart:convert';

import 'package:http/http.dart' as http;

import 'fake_server.dart';
import 'screens.dart';

const bjork = {'id': 1, 'name': 'Björk'};
const air = {'id': 2, 'name': 'Air'};

Map<String, Object?> artistJson(Map<String, Object> artist, {int albums = 1}) =>
    {
      ...artist,
      'initial': (artist['name']! as String)[0],
      'album_count': albums,
    };

/// Album [id], [title], by [artist]; no cover unless [hasCover].
Map<String, Object?> musicAlbumJson(
  int id,
  String title, {
  Map<String, Object>? artist = bjork,
  bool various = false,
  int? year = 1997,
  int tracks = 3,
  int durationMs = 600000,
  bool hasCover = false,
}) => {
  'id': id,
  'title': title,
  'initial': title[0],
  'artist': artist,
  'various_artists': various,
  'year': year,
  'track_count': tracks,
  'duration_ms': durationMs,
  'has_cover': hasCover,
};

/// Track [id], [title], on album [albumId], by [artists].
Map<String, Object?> musicTrackJson(
  int id,
  String title, {
  int albumId = 9,
  int? disc,
  int? number,
  int durationMs = 200000,
  List<Map<String, Object>> artists = const [bjork],
}) => {
  'id': id,
  'title': title,
  'album_id': albumId,
  'disc_number': disc,
  'track_number': number ?? id,
  'duration_ms': durationMs,
  'artists': artists,
};

/// A MusicBrainz release [id] as `GET /api/v1/music/albums/{id}/metadata/candidates` sends it.
Map<String, Object?> releaseJson(
  String id,
  String title, {
  int tracks = 3,
  bool sameTrackCount = false,
}) => {
  'release_id': id,
  'title': title,
  'artist': 'Björk',
  'year': 1997,
  'country': 'GB',
  'format': 'CD',
  'track_count': tracks,
  'release_type': 'Album',
  'score': 100,
  'same_track_count': sameTrackCount,
  'cover_url': 'https://coverartarchive.org/release/$id/front-250',
};

/// A server whose only library is the music library "Records" (id 2): its [artists], its
/// [albums], each album's tracks in [tracks] by album id, and the user's [playlists] by id, each a
/// name and its tracks' ids, which the routes change as the server does. A track's file is
/// `song <id>`; no album has a cover. The user is a member unless [role] says otherwise.
/// MusicBrainz finds [releases] for any album, by its title and artist unless asked for words;
/// choosing one gives the album its type and genres, forgetting takes them away. [answer] answers
/// first, where it answers.
class MusicServer {
  MusicServer({
    List<Map<String, Object?>>? artists,
    List<Map<String, Object?>>? albums,
    Map<int, List<Map<String, Object?>>>? tracks,
    Map<int, ({String name, List<int> tracks})>? playlists,
    this.role = 'member',
    List<Map<String, Object?>>? releases,
    this.answer,
  }) : releases =
           releases ??
           [
             releaseJson('r-1', 'Homogenic', sameTrackCount: true),
             releaseJson('r-2', 'Homogenic Remixes', tracks: 10),
           ],
       artists = artists ?? [artistJson(bjork, albums: 2), artistJson(air)],
       // Copies: a match or a forget changes an album as the server would.
       albums = [
         for (final album
             in albums ??
                 [
                   musicAlbumJson(9, 'Homogenic'),
                   musicAlbumJson(8, 'Moon Safari', artist: air, tracks: 2),
                 ])
           {...album},
       ],
       tracks =
           tracks ??
           {
             9: [
               musicTrackJson(1, 'Hunter'),
               musicTrackJson(2, 'Jóga'),
               musicTrackJson(3, 'Bachelorette'),
             ],
             8: [
               musicTrackJson(
                 4,
                 'La Femme d’Argent',
                 albumId: 8,
                 artists: [air],
               ),
               musicTrackJson(5, 'Sexy Boy', albumId: 8, artists: [air]),
             ],
           },
       playlists = playlists ?? {};

  final List<Map<String, Object?>> artists;
  final List<Map<String, Object?>> albums;
  final Map<int, List<Map<String, Object?>>> tracks;
  final Map<int, ({String name, List<int> tracks})> playlists;
  final String role;
  final List<Map<String, Object?>> releases;
  final Future<http.Response?> Function(http.Request request)? answer;

  /// The library's genres, each with the artists whose albums are of it; none until a test sets
  /// some.
  Map<String, Set<String>> genresBy = {};

  late final server = bookServer(_answer);

  /// Those of [list] whose artist, read by [nameOf], is of the genre [request] asks for.
  List<Map<String, Object?>> _ofGenre(
    List<Map<String, Object?>> list,
    http.Request request,
    String Function(Map<String, Object?> entry) nameOf,
  ) {
    final genre = request.url.queryParameters['genre'];
    return genre == null
        ? list
        : [
            for (final entry in list)
              if (genresBy[genre]?.contains(nameOf(entry)) ?? false) entry,
          ];
  }

  Map<String, Object?> _track(int id) =>
      [for (final album in tracks.values) ...album]
          .firstWhere((track) => track['id'] == id);

  Map<String, Object?> _playlist(int id) {
    final (:name, tracks: ids) = playlists[id]!;
    return {
      'id': id,
      'name': name,
      'track_count': ids.length,
      'duration_ms': ids.fold<int>(
        0,
        (sum, track) => sum + (_track(track)['duration_ms']! as int),
      ),
    };
  }

  /// The requests that change something, as `METHOD path body`.
  List<String> get changes => [
    for (final request in server.requests)
      if (request.method != 'GET')
        '${request.method} ${request.url.path}'
            '${request.body.isEmpty ? '' : ' ${request.body}'}',
  ];

  Future<http.Response> _answer(http.Request request) async {
    if (await answer?.call(request) case final early?) {
      return early;
    }
    final path = request.url.path;
    final playlist = RegExp(r'^/api/v1/music/playlists/(\d+)(/tracks)?$')
        .firstMatch(path);
    final file = RegExp(r'^/api/v1/music/tracks/(\d+)/file$').firstMatch(path);
    final albumTracks = RegExp(r'^/api/v1/music/albums/(\d+)/tracks$')
        .firstMatch(path);
    final artistAlbums = RegExp(r'^/api/v1/music/artists/(\d+)/albums$')
        .firstMatch(path);
    final candidates = RegExp(
      r'^/api/v1/music/albums/(\d+)/metadata/candidates$',
    ).firstMatch(path);
    final source = RegExp(r'^/api/v1/music/albums/(\d+)/metadata_source$')
        .firstMatch(path);
    return switch ((request.method, path)) {
      ('GET', '/api/v1/account') => jsonAnswer({
        'id': 3,
        'username': 'jo',
        'email': 'jo@example.com',
        'role': role,
      }),
      ('GET', '/api/v1/libraries') => jsonAnswer([
        {'id': 2, 'name': 'Records', 'library_type': 'music'},
      ]),
      ('GET', '/api/v1/music/libraries/2/artists') => jsonAnswer(
        _ofGenre(
          request.url.queryParameters['sort'] == 'albums'
              ? artists.reversed.toList()
              : artists,
          request,
          (artist) => artist['name']! as String,
        ),
      ),
      ('GET', '/api/v1/music/libraries/2/albums') => jsonAnswer([
        for (final album in _ofGenre(
          albums,
          request,
          (album) => (album['artist'] as Map?)?['name'] as String? ?? '',
        ))
          if (switch (request.url.queryParameters['decade']) {
            final decade? =>
              album['year'] != null &&
                  (album['year']! as int) ~/ 10 * 10 == int.parse(decade),
            null => true,
          })
            album,
      ]),
      ('GET', '/api/v1/music/libraries/2/filters') => jsonAnswer({
        'genres': [...genresBy.keys],
        'decades': {
          for (final album in albums)
            if (album['year'] case final int year) year ~/ 10 * 10,
        }.toList()..sort((a, b) => b.compareTo(a)),
      }),
      ('GET', _) when artistAlbums != null => jsonAnswer([
        for (final album in albums)
          if ((album['artist'] as Map?)?['id'] == int.parse(artistAlbums[1]!))
            album,
      ]),
      ('GET', _) when albumTracks != null => switch (tracks[int.parse(
        albumTracks[1]!,
      )]) {
        final found? => jsonAnswer(found),
        null => notFound(),
      },
      ('GET', _) when file != null => http.Response.bytes(
        utf8.encode('song ${file[1]}'),
        200,
      ),
      ('GET', _) when candidates != null => _album(
        int.parse(candidates[1]!),
        (album) => jsonAnswer({
          'query':
              request.url.queryParameters['query'] ??
              '${album['title']} ${(album['artist'] as Map?)?['name']}',
          'candidates': releases,
        }),
      ),
      ('PUT', _) when source != null => _album(int.parse(source[1]!), (album) {
        album
          ..['genres'] = 'electronic, trip hop'
          ..['release_type'] = 'Album'
          ..['matched'] = 'admin'
          ..['score'] = 100;
        return jsonAnswer(album);
      }),
      ('DELETE', _) when source != null => _album(int.parse(source[1]!), (
        album,
      ) {
        for (final key in ['genres', 'release_type', 'matched', 'score']) {
          album.remove(key);
        }
        return jsonAnswer(album);
      }),
      ('GET', '/api/v1/music/playlists') => jsonAnswer(
        [for (final id in playlists.keys) _playlist(id)]..sort(
          (a, b) => (a['name']! as String).compareTo(b['name']! as String),
        ),
      ),
      ('POST', '/api/v1/music/playlists') => _named(request, (name) {
        final id =
            playlists.keys.fold(0, (last, id) => id > last ? id : last) + 1;
        playlists[id] = (name: name, tracks: []);
        return jsonAnswer(_playlist(id), 201);
      }),
      _ when playlist != null => _playlistAnswer(
        request,
        int.parse(playlist[1]!),
        tracks: playlist[2] != null,
      ),
      _ => notFound(),
    };
  }

  http.Response _album(
    int id,
    http.Response Function(Map<String, Object?> album) answer,
  ) {
    for (final album in albums) {
      if (album['id'] == id) {
        return answer(album);
      }
    }
    return notFound();
  }

  http.Response _named(
    http.Request request,
    http.Response Function(String name) save,
  ) {
    final name = (jsonDecode(request.body) as Map)['name'] as String;
    if (name.trim().isEmpty || name.trim().length > 200) {
      return jsonAnswer({'error': 'invalid_name'}, 400);
    }
    return save(name.trim());
  }

  http.Response _playlistAnswer(
    http.Request request,
    int id, {
    required bool tracks,
  }) {
    final kept = playlists[id];
    if (kept == null) {
      return notFound();
    }
    return switch ((request.method, tracks)) {
      ('GET', true) => jsonAnswer([
        for (final track in kept.tracks) _track(track),
      ]),
      ('PUT', true) => () {
        final ids = [
          for (final id in (jsonDecode(request.body) as Map)['tracks'] as List)
            id as int,
        ];
        playlists[id] = (name: kept.name, tracks: ids);
        return jsonAnswer([for (final track in ids) _track(track)]);
      }(),
      ('PATCH', false) => _named(request, (name) {
        playlists[id] = (name: name, tracks: kept.tracks);
        return jsonAnswer(_playlist(id));
      }),
      ('DELETE', false) => () {
        playlists.remove(id);
        return http.Response('', 204);
      }(),
      _ => notFound(),
    };
  }
}
