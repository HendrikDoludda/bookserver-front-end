import 'dart:convert';

import 'package:http/http.dart' as http;

import 'fake_server.dart';
import 'images.dart';
import 'media_fixtures.dart';

/// Stands in for the book server's own video with the answers recorded from it: the movies Heat, in
/// 4K and in 1080p, and Ronin, and the show Lost, whose second file holds its episodes 2 and 3. The
/// user stopped Heat at 1:10 and goes on with episode 2.
class VideoServer {
  /// Each answer by its path; a test may put another in its place, or null for a 404.
  late final answers = <String, Object?>{
    '/api/v1/libraries': [
      {'id': 1, 'name': 'Films', 'library_type': 'movies'},
      {'id': 2, 'name': 'Series', 'library_type': 'shows'},
    ],
    '$_video/continue_watching': _recorded('continue_watching'),
    '$_video/libraries/1/movies': _recorded('movies'),
    '$_video/libraries/2/shows': _recorded('shows'),
    '$_video/movies/1': {
      ...mediaFixtureMap('book_server', 'movie'),
      'position_ms': 70000,
    },
    '$_video/shows/1': _recorded('show'),
    '$_video/shows/1/seasons': _recorded('seasons'),
    '$_video/shows/1/episodes': _recorded('show_episodes'),
    '$_video/shows/1/next_episode': _recorded('next_episode'),
    '$_video/seasons/1/episodes': _recorded('season_episodes'),
    '$_video/episodes/1': _recorded('episode'),
    for (final number in [2, 3, 4])
      '$_video/episodes/$number': _episode(number),
    '$_video/search': _recorded('search'),
  };

  /// Every progress sent, as `<the item's path> <the body>`.
  final progress = <String>[];

  static const _video = '/api/v1/video';

  static Object? _recorded(String name) => mediaFixture('book_server', name);

  /// Episode [number] with its file: the first one's, under the id its list entry names.
  static Map<String, Object?> _episode(int number) {
    final entry = (_recorded('season_episodes')! as List<Object?>)
        .cast<Map<String, Object?>>()
        .firstWhere((episode) => episode['id'] == number);
    final file =
        (mediaFixtureMap('book_server', 'episode')['files']! as List<Object?>)
                .single!
            as Map<String, Object?>;
    return {
      ...entry,
      'files': [
        {...file, 'id': (entry['file_ids']! as List<Object?>).single},
      ],
    };
  }

  /// Its answer to [request], or null for one it has none for.
  http.Response? answer(http.Request request) {
    final path = request.url.path;
    if (request.method == 'PATCH' && path.startsWith('$_video/')) {
      final item = path
          .substring('$_video/'.length)
          .replaceFirst('/progress', '');
      progress.add('$item ${jsonEncode(jsonDecode(request.body))}');
      return jsonAnswer(_recorded('progress'));
    }
    if (path.startsWith('$_video/') &&
        (path.endsWith('/poster') || path.endsWith('/backdrop'))) {
      return http.Response.bytes(onePixelPng, 200);
    }
    return switch (answers[path]) {
      null => null,
      final answer => jsonAnswer(answer),
    };
  }
}
