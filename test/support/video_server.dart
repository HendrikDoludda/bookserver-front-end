import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import 'fake_server.dart';
import 'images.dart';
import 'media_fixtures.dart';

/// The book server's answer to how a file is played: as it is, by one that converts nothing, until
/// told otherwise. [stream] is the id of a converted stream.
Map<String, Object?> playbackAnswer({
  String? stream,
  List<String> reasons = const [],
  List<String> unmet = const [],
  bool picture = false,
  bool sound = false,
  List<int> subtitles = const [],
  int? drawn,
}) => {
  'playback_id': stream,
  'reasons': reasons,
  'unmet': unmet,
  'converts_picture': picture,
  'converts_sound': sound,
  'subtitle_track_ids': subtitles,
  'drawn_subtitle_track_id': drawn,
};

/// A collection of [VideoServer]'s: one made by hand in [library], or a film series of TMDB's.
class StubCollection {
  StubCollection(
    this.name, {
    this.byHand = true,
    this.library = 1,
    List<String> items = const [],
  }) : items = [...items];

  String name;
  final bool byHand;
  final int library;

  /// Its movies and shows, such as `movies/1`, in its order.
  final List<String> items;

  Map<String, Object?> entry(int id) => {
    'id': id,
    'name': name,
    'by_hand': byHand,
    'title_count': items.length,
    'poster_tag': items.isEmpty ? null : 'c$id',
  };
}

/// Stands in for the book server's own video with the answers recorded from it: the movies Heat, in
/// 4K and in 1080p, and Ronin, and the show Lost, whose second file holds its episodes 2 and 3. The
/// user stopped Heat at 1:10 and goes on with episode 2. None has details from a source until [match]
/// — or an admin's choice of one of [candidates] — gives Heat and Lost theirs.
class VideoServer {
  /// Its collections by id, without any until a test puts one here or an admin makes one.
  final collections = <int, StubCollection>{};

  /// Whether a change to a collection is refused.
  var refusesCollections = false;

  /// Each answer by its path; a test may put another in its place, or null for a 404.
  late final answers = <String, Object?>{
    '/api/v1/libraries': [
      {'id': 1, 'name': 'Films', 'library_type': 'movies'},
      {'id': 2, 'name': 'Series', 'library_type': 'shows'},
    ],
    '$_video/continue_watching': _recorded('continue_watching'),
    '$_video/libraries/1/filters': {
      'genres': _recorded('genres'),
      'decades': [1990],
      'resolutions': ['4k', '1080p'],
      'hdr': true,
      'audio_languages': ['en', 'de'],
    },
    '$_video/libraries/2/filters': {
      'genres': <Object?>[],
      'decades': <Object?>[],
      'resolutions': ['1080p'],
      'hdr': false,
      'audio_languages': ['en'],
    },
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
    '$_video/people/1158': _recorded('person'),
    '$_video/people/7': {
      'id': 7,
      'name': 'Al Pacino',
      'portrait_tag': null,
      'titles': [
        {
          'kind': 'show',
          ..._recorded('show')! as Map<String, Object?>,
          'credits': [
            {'kind': 'creator', 'role': null},
            {'kind': 'writer', 'role': null},
            {'kind': 'actor', 'role': null},
          ],
        },
      ],
      'same_name': [
        {'id': 1158, 'name': 'Al Pacino', 'portrait_tag': 'portraitportrait'},
      ],
    },
  };

  /// Gives [item], such as `movies/1`, trailers of [names]: the files 21 on.
  void addTrailers(String item, List<String> names) {
    final files = mediaFixtureMap('book_server', 'movie')['files']! as List;
    answers['$_video/$item'] = {
      ...answers['$_video/$item']! as Map<String, Object?>,
      'trailers': [
        for (final (index, name) in names.indexed)
          {
            ...files.last as Map<String, Object?>,
            'id': 21 + index,
            'version': null,
            'name': name,
          },
      ],
    };
  }

  /// Whether no show has an episode to go on with.
  var nothingNext = false;

  /// What another user scored every movie and show; null while nobody did.
  int? othersScore;

  /// Whether a change to a score is refused.
  var refusesScores = false;

  /// The movies and shows added last, such as `shows/1`, each with how many episodes of a show are
  /// new: none until a test puts some here, and null for a failure.
  List<(String, int?)>? added = [];

  /// What is suggested on Home, and beside each movie or show, such as `movies/2`: nothing until a
  /// test puts some here, and null for a failure.
  List<String>? recommended = [];
  final similar = <String, List<String>?>{};

  /// The movies and shows on the plan to watch, such as `movies/1`, the last added first.
  final planned = <String>[];

  /// Whether a change to the plan is refused.
  var refusesPlans = false;

  /// Every progress sent, as `<the item's path> <the body>`.
  final progress = <String>[];

  /// Every entry chosen or forgotten, as `<method> <the item's path> <the body>`.
  final changes = <String>[];

  /// How its files are played, whatever a request asks.
  var playback = playbackAnswer();

  /// Every request to play a file, as the file's id and the body.
  final played = <(int, Map<String, Object?>)>[];

  /// The converted streams ended.
  final stopped = <String>[];

  /// What the sources find for a movie or a show, whatever it is searched for.
  var candidates = <Object?>[];

  /// The sources that can be asked for a show.
  var showsFrom = ['tmdb'];

  static const _video = '/api/v1/video';

  /// Gives [item], `movies/1` or `shows/1`, its details as TMDB has them, and its list entry the
  /// mark an admin sees.
  void match(String item) {
    final (name, list) = item == 'movies/1'
        ? ('movie', '$_video/libraries/1/movies')
        : ('show', '$_video/libraries/2/shows');
    answers['$_video/$item'] = _recorded('${name}_matched');
    answers[list] = [
      for (final entry in answers[list]! as List<Object?>)
        {
          ...entry! as Map<String, Object?>,
          if ((entry as Map<String, Object?>)['id'] == 1) 'matched': 'auto',
        },
    ];
    if (name == 'show') {
      answers['$_video/shows/1/seasons'] = _recorded('seasons_matched');
    }
  }

  /// Puts [item] on the plan or takes it off, in its own answer and its list's entry too.
  void _plan(String item, {required bool planned}) {
    this.planned.remove(item);
    if (planned) {
      this.planned.insert(0, item);
    }
    final [kind, id] = item.split('/');
    final list = '$_video/libraries/${kind == 'movies' ? 1 : 2}/$kind';
    if (answers['$_video/$item'] case final Map<String, Object?> own) {
      answers['$_video/$item'] = {...own, 'planned': planned};
    }
    answers[list] = [
      for (final entry
          in (answers[list]! as List<Object?>).cast<Map<String, Object?>>())
        {...entry, if ('${entry['id']}' == id) 'planned': planned},
    ];
  }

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

  static final _ofLibrary = RegExp(r'^libraries/(\d+)/collections$');
  static final _ofItem = RegExp(r'^((?:movies|shows)/\d+)/collections$');
  static final _itemIn = RegExp(r'^((?:movies|shows)/\d+)/collections/(\d+)$');
  static final _collection = RegExp(r'^collections/(\d+)$');

  /// The answer to a request about collections; null for any other.
  http.Response? _collectionAnswer(http.Request request, String path) {
    if (_ofLibrary.firstMatch(path)?.group(1) case final library?) {
      return jsonAnswer([
        for (final MapEntry(key: id, value: one) in collections.entries)
          if ('${one.library}' == library) one.entry(id),
      ]);
    }
    if (request.method != 'GET') {
      if (path.contains('collections')) {
        changes.add('${request.method} $path ${request.body}'.trim());
      }
      if (refusesCollections && path.contains('collections')) {
        return jsonAnswer({'error': 'internal_error'}, 500);
      }
    }
    String nameSent() =>
        (jsonDecode(request.body) as Map<String, Object?>)['name']! as String;
    if (_ofItem.firstMatch(path)?.group(1) case final item?) {
      Map<String, Object?> choice(int id, StubCollection one) => {
        'id': id,
        'name': one.name,
        'contains': one.items.contains(item),
      };
      final library = item.startsWith('movies') ? 1 : 2;
      if (request.method == 'POST') {
        final id = collections.keys.fold(0, math.max) + 1;
        final made = StubCollection(
          nameSent(),
          library: library,
          items: [item],
        );
        collections[id] = made;
        return jsonAnswer(choice(id, made), 201);
      }
      return jsonAnswer([
        for (final MapEntry(key: id, value: one) in collections.entries)
          if (one.byHand && one.library == library) choice(id, one),
      ]);
    }
    if (_itemIn.firstMatch(path) case final match?) {
      final items = collections[int.parse(match.group(2)!)]!.items
        ..remove(match.group(1));
      if (request.method == 'PUT') {
        items.add(match.group(1)!);
      }
      return http.Response('', 204);
    }
    if (_collection.firstMatch(path)?.group(1) case final found?) {
      final id = int.parse(found);
      final one = collections[id];
      if (one == null) {
        return jsonAnswer({'error': 'not_found'}, 404);
      }
      switch (request.method) {
        case 'PATCH':
          one.name = nameSent();
          return http.Response('', 204);
        case 'DELETE':
          collections.remove(id);
          return http.Response('', 204);
      }
      return jsonAnswer({
        ...one.entry(id),
        'titles': [
          for (final item in one.items)
            {
              'kind': item.startsWith('movies') ? 'movie' : 'show',
              ..._entry(item),
            },
        ],
      });
    }
    return null;
  }

  /// The entry of [item] in its library's list.
  /// The entry of [item] in a list that holds movies and shows.
  Map<String, Object?> _titled(String item) => {
    'kind': item.startsWith('movies') ? 'movie' : 'show',
    ..._entry(item),
  };

  Map<String, Object?> _entry(String item) {
    final [kind, id] = item.split('/');
    final list = answers['$_video/libraries/${kind == 'movies' ? 1 : 2}/$kind'];
    return (list! as List<Object?>).cast<Map<String, Object?>>().firstWhere(
      (entry) => '${entry['id']}' == id,
    );
  }

  /// Its answer to [request], or null for one it has none for.
  http.Response? answer(http.Request request) {
    final path = request.url.path;
    if (path.startsWith('$_video/')) {
      final found = _collectionAnswer(
        request,
        path.substring('$_video/'.length),
      );
      if (found != null) {
        return found;
      }
    }
    if (request.method == 'PATCH' && path.startsWith('$_video/')) {
      final item = path
          .substring('$_video/'.length)
          .replaceFirst('/progress', '');
      progress.add('$item ${jsonEncode(jsonDecode(request.body))}');
      if (jsonDecode(request.body) case {'watched': true}) {
        _plan(item, planned: false);
      }
      return jsonAnswer(_recorded('progress'));
    }
    if (nothingNext && path.endsWith('/next_episode')) {
      return jsonAnswer(null);
    }
    if (path.endsWith('/playbacks')) {
      final file = int.parse(path.split('/')[5]);
      played.add((file, jsonDecode(request.body) as Map<String, Object?>));
      return jsonAnswer(playback);
    }
    if (request.method == 'DELETE' && path.startsWith('$_video/playbacks/')) {
      stopped.add(path.split('/').last);
      return http.Response('', 204);
    }
    if (path.startsWith('$_video/') &&
        (path.endsWith('/poster') ||
            path.endsWith('/backdrop') ||
            path.endsWith('/portrait'))) {
      return http.Response.bytes(onePixelPng, 200);
    }
    if (path.endsWith('/metadata/candidates')) {
      return jsonAnswer({
        'query': request.url.queryParameters['query'] ?? 'Heat',
        'candidates': [
          for (final one in candidates)
            if ((one! as Map<String, Object?>)['source'] ==
                request.url.queryParameters['source'])
              one,
        ],
      });
    }
    if (path == '$_video/metadata/settings') {
      return jsonAnswer({
        'language': 'de',
        'tvmaze': showsFrom.contains('tvmaze'),
        'shows_from': showsFrom,
      });
    }
    if (path == '$_video/recently_added') {
      return switch (added) {
        null => jsonAnswer({'error': 'internal_error'}, 500),
        final added => jsonAnswer([
          for (final (item, episodes) in added)
            {..._titled(item), 'new_episodes': episodes},
        ]),
      };
    }
    final suggested = switch (path.substring(_video.length)) {
      '/recommended' => (recommended,),
      final own when own.endsWith('/similar') => (
        similar.putIfAbsent(
          own.substring(1, own.length - '/similar'.length),
          () => [],
        ),
      ),
      _ => null,
    };
    if (suggested case (final items,)) {
      return items == null
          ? jsonAnswer({'error': 'internal_error'}, 500)
          : jsonAnswer([for (final item in items) _titled(item)]);
    }
    if (path == '$_video/planned') {
      return jsonAnswer([
        for (final item in planned)
          {
            'kind': item.startsWith('movies') ? 'movie' : 'show',
            ...answers['$_video/$item']! as Map<String, Object?>,
          },
      ]);
    }
    if (path.endsWith('/planned')) {
      final item = path
          .substring('$_video/'.length)
          .replaceFirst('/planned', '');
      changes.add('${request.method} $item/planned');
      if (refusesPlans) {
        return jsonAnswer({'error': 'database_error'}, 500);
      }
      _plan(item, planned: request.method == 'PUT');
      return http.Response('', 204);
    }
    if (path.endsWith('/my_score')) {
      final item = path
          .substring('$_video/'.length)
          .replaceFirst('/my_score', '');
      changes.add('${request.method} $item/my_score ${request.body}'.trim());
      if (refusesScores) {
        return jsonAnswer({'error': 'database_error'}, 500);
      }
      final mine = request.method == 'PUT'
          ? (jsonDecode(request.body) as Map<String, Object?>)['score']! as int
          : null;
      final given = [?mine, ?othersScore];
      final scores = {
        'my_score': mine,
        'average_score': given.isEmpty
            ? null
            : given.reduce((sum, score) => sum + score) / given.length,
        'score_count': given.length,
      };
      answers['$_video/$item'] = {
        ...answers['$_video/$item']! as Map<String, Object?>,
        ...scores,
      };
      return jsonAnswer(scores);
    }
    if (path.endsWith('/metadata_source')) {
      final item = path
          .substring('$_video/'.length)
          .replaceFirst('/metadata_source', '');
      changes.add('${request.method} $item ${request.body}'.trim());
      if (request.method == 'PUT') {
        match(item);
      } else {
        answers['$_video/$item'] = _recorded(
          item.startsWith('movies') ? 'movie' : 'show',
        );
      }
      return jsonAnswer(answers['$_video/$item']);
    }
    return switch (answers[path]) {
      null => null,
      {'collections': _} && final Map<String, Object?> own => jsonAnswer({
        ...own,
        'collections': [
          for (final MapEntry(key: id, value: one) in collections.entries)
            if (one.items.contains(path.substring('$_video/'.length)))
              one.entry(id),
        ],
      }),
      final answer => jsonAnswer(answer),
    };
  }
}
