import 'dart:async';
import 'dart:convert';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/book_server_video.dart';
import 'package:bookserver/data/media/capabilities.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/online_pass.dart';
import 'package:bookserver/data/video_api.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../support/fake_server.dart';
import '../../support/media_fixtures.dart';
import '../../support/screens.dart';
import '../../support/video_server.dart';

// The answers are the book server's own, recorded from a library of made films.
void main() {
  const heat = MediaItem(id: 'movies/1', kind: MediaItemKind.movie, title: '');
  const lost = MediaItem(id: 'shows/1', kind: MediaItemKind.show, title: '');
  const pilot = MediaItem(
    id: 'episodes/1',
    kind: MediaItemKind.episode,
    title: '',
  );
  const films = MediaLibrary(
    id: '1',
    name: 'movies',
    kind: MediaLibraryKind.movies,
  );
  const series = MediaLibrary(
    id: '2',
    name: 'shows',
    kind: MediaLibraryKind.shows,
  );

  Object? recorded(String name) => mediaFixture('book_server', name);

  /// What a server without ffmpeg answers: the file as it is, and the sound [body] asks for in the
  /// way if the device doesn't decode it.
  http.Response asItIs(
    Map<String, Object?> answers,
    Map<String, Object?> body,
  ) {
    final sounds = (body['device']! as Map)['audio_codecs'] as List<Object?>;
    final tracks = [
      for (final item in answers.values)
        if (item case {'files': final List<Object?> files})
          for (final file in files)
            ...(file! as Map)['tracks'] as List<Object?>,
    ];
    final silent = tracks.any(
      (track) =>
          (track! as Map)['id'] == body['audio_track_id'] &&
          !sounds.contains((track as Map)['codec']),
    );
    return jsonAnswer(playbackAnswer(unmet: [if (silent) 'audio_codec']));
  }

  /// The adapter for a device of [platform], on a server that answers [answers] by path, and
  /// [started] to how a file is played.
  Future<(BookServerVideo, FakeServer)> videoOn(
    Map<String, Object?> answers, {
    TargetPlatform platform = TargetPlatform.android,
    http.Response Function(Map<String, Object?> body)? started,
  }) async {
    final server = bookServer((request) async {
      final path = request.url.path;
      if (path.endsWith('/playbacks')) {
        final body = jsonDecode(request.body) as Map<String, Object?>;
        return started?.call(body) ?? asItIs(answers, body);
      }
      return answers.containsKey(path) ? jsonAnswer(answers[path]) : notFound();
    });
    final session = await signedInSession(server);
    return (
      BookServerVideo(
        session,
        testOrigin,
        capabilities: capabilitiesFor(platform),
      ),
      server,
    );
  }

  /// A track as the server answers one, [more] over what a plain one has.
  Map<String, Object?> track(
    int id,
    String kind,
    String codec,
    int? streamIndex, [
    Map<String, Object?> more = const {},
  ]) => {
    'id': id,
    'kind': kind,
    'stream_index': streamIndex,
    'codec': codec,
    'profile': null,
    'language': null,
    'title': null,
    'width': null,
    'height': null,
    'frame_rate': null,
    'interlaced': false,
    'hdr': null,
    'dolby_vision_profile': null,
    'dolby_vision_compatibility': null,
    'channels': null,
    'is_default': false,
    'is_forced': false,
    'is_hearing_impaired': false,
    ...more,
  };

  /// The recorded movie with one file for each of [files]' tracks, numbered from 1.
  Map<String, Object?> movieWith(List<List<Map<String, Object?>>> files) => {
    ...mediaFixtureMap('book_server', 'movie'),
    'files': [
      for (final (index, tracks) in files.indexed)
        {
          'id': index + 1,
          'version': null,
          'container': 'matroska',
          'size': 1,
          'duration_ms': 130000,
          'bitrate': null,
          'tracks': tracks,
          'chapters': <Object?>[],
        },
    ],
  };

  Future<Playback> playing(
    Map<String, Object?> movie, {
    TargetPlatform platform = TargetPlatform.android,
    int? audioIndex,
    int? subtitleIndex,
    String? sourceId,
    int? maxBitrate,
    http.Response Function(Map<String, Object?> body)? started,
  }) async {
    final (video, _) = await videoOn(
      {'/api/v1/video/movies/1': movie},
      platform: platform,
      started: started,
    );
    return video.playback(
      heat,
      maxBitrate: maxBitrate,
      audioIndex: audioIndex,
      subtitleIndex: subtitleIndex,
      sourceId: sourceId,
    );
  }

  group('browsing', () {
    test('lists only the libraries of movies and of shows', () async {
      final (video, _) = await videoOn({
        '/api/v1/libraries': [
          ...recorded('libraries')! as List<Object?>,
          {'id': 9, 'name': 'Novels', 'library_type': 'books'},
        ],
      });

      final libraries = await video.libraries();

      expect(
        [for (final one in libraries) (one.id, one.name, one.kind)],
        [
          ('1', 'movies', MediaLibraryKind.movies),
          ('2', 'shows', MediaLibraryKind.shows),
        ],
      );
    });

    test('reads movies, with a poster only where there is one', () async {
      final (video, server) = await videoOn({
        '/api/v1/video/libraries/1/movies': recorded('movies'),
      });

      final [first, second] = await video.items(films);

      expect(first.id, 'movies/1');
      expect(first.kind, MediaItemKind.movie);
      expect((first.title, first.year), ('Heat', 1995));
      expect(first.length, const Duration(milliseconds: 130005));
      expect((first.position, first.played), (null, false));
      expect(
        first.image,
        '/api/v1/video/movies/1/poster?v=a379e995ad81da75',
        reason: 'another picture is another address, and asked for',
      );
      expect(first.backdrop, isNull);
      expect(second.image, isNull);
      expect(server.requests.last.url.queryParameters, {
        'sort': 'title',
        'direction': 'asc',
      });
      expect(server.requests.last.headers['authorization'], 'Bearer session-1');
    });

    test(
      'asks for every order and filter by the name the server has for it',
      () async {
        final (video, server) = await videoOn({
          '/api/v1/video/libraries/1/movies': <Object?>[],
          '/api/v1/video/libraries/2/shows': <Object?>[],
        });
        Future<Map<String, String>> asked(
          MediaLibrary library,
          MediaListing listing,
        ) async {
          await video.items(library, listing: listing);
          return server.requests.last.url.queryParameters;
        }

        for (final (library, order, sort) in [
          (films, MediaOrder.name, 'title'),
          (films, MediaOrder.year, 'year'),
          (films, MediaOrder.added, 'added'),
          (films, MediaOrder.latestEpisode, 'added'),
          (series, MediaOrder.latestEpisode, 'latest_episode'),
          (films, MediaOrder.rating, 'rating'),
          (series, MediaOrder.rating, 'rating'),
          (films, MediaOrder.myScore, 'my_score'),
          (series, MediaOrder.myScore, 'my_score'),
        ]) {
          expect(
            await asked(library, MediaListing(order: order, descending: true)),
            {'sort': sort, 'direction': 'desc'},
            reason: '${library.name} $order',
          );
        }
        expect(
          (await asked(
            films,
            const MediaListing(watched: WatchedFilter.watched),
          ))['watched'],
          'true',
        );
        expect(
          (await asked(
            films,
            const MediaListing(watched: WatchedFilter.unwatched),
          ))['watched'],
          'false',
        );
        expect(
          await asked(
            series,
            const MediaListing(
              genre: MediaGenre(id: '18', name: 'Drama'),
            ),
          ),
          {'sort': 'title', 'direction': 'asc', 'genre': '18'},
        );
        expect(
          await asked(
            films,
            const MediaListing(
              decade: 1990,
              resolution: MediaResolution.qhd,
              hdr: false,
              audioLanguage: 'de',
            ),
          ),
          {
            'sort': 'title',
            'direction': 'asc',
            'decade': '1990',
            'resolution': '1440p',
            'hdr': 'false',
            'audio_language': 'de',
          },
        );
      },
    );

    Map<String, Object?> filters() => {
      'genres': recorded('genres'),
      'decades': [2020, 1990],
      'resolutions': ['8k', '4k', 'sd'],
      'hdr': true,
      'audio_languages': ['de', 'en'],
    };

    test('reads what a library can be filtered by, without a resolution it '
        "doesn't know", () async {
      final (video, _) = await videoOn({
        '/api/v1/video/libraries/1/filters': filters(),
      });

      final values = await video.filterValues(films);

      expect(
        [for (final one in values.genres) (one.id, one.name)],
        [('18', 'Drama'), ('80', 'Krimi')],
      );
      expect(values.decades, [2020, 1990]);
      expect(values.resolutions, [MediaResolution.uhd, MediaResolution.lower]);
      expect(values.hdr, isTrue);
      expect(values.audioLanguages, ['de', 'en']);
    });

    test('filters of another shape are a FormatException', () async {
      for (final wrong in <Map<String, Object?>>[
        filters()..remove('hdr'),
        {
          ...filters(),
          'genres': ['Drama'],
        },
        {
          ...filters(),
          'decades': ['1990'],
        },
        {
          ...filters(),
          'audio_languages': [1],
        },
      ]) {
        final (video, _) = await videoOn({
          '/api/v1/video/libraries/1/filters': wrong,
        });
        await expectLater(
          video.filterValues(films),
          throwsFormatException,
          reason: '$wrong',
        );
      }
    });

    test('a season goes by its own name and poster once it has them', () async {
      final (video, _) = await videoOn({
        '/api/v1/video/shows/1/seasons': recorded('seasons_matched'),
      });

      final [_, first] = await video.seasons(lost);

      expect(first.title, 'Die Insel');
      expect(first.image, '/api/v1/video/seasons/1/poster?v=seasonseasonseas');
    });

    test('reads shows, seasons and episodes, each with its show', () async {
      final (video, _) = await videoOn({
        '/api/v1/video/libraries/2/shows': recorded('shows'),
        '/api/v1/video/shows/1/seasons': recorded('seasons'),
        '/api/v1/video/seasons/1/episodes': recorded('season_episodes'),
        '/api/v1/video/shows/1/episodes': recorded('show_episodes'),
        '/api/v1/video/shows/1/next_episode': recorded('next_episode'),
      });

      final show = (await video.items(series)).single;
      expect((show.id, show.title, show.year), ('shows/1', 'Lost', 2004));
      expect((show.watched, show.episodes, show.played), (3, 5, false));

      final [specials, first] = await video.seasons(show);
      expect((specials.id, specials.number), ('seasons/2', 0));
      expect((first.id, first.number, first.title), ('seasons/1', 1, ''));
      expect(first.showTitle, 'Lost');
      expect(
        first.image,
        '/api/v1/video/shows/1/poster?v=a379e995ad81da75',
        reason: 'the show’s, as it has none of its own',
      );

      final episodes = await video.episodes(first);
      expect(
        [for (final one in episodes) (one.id, one.season, one.number)],
        [
          ('episodes/1', 1, 1),
          ('episodes/2', 1, 2),
          ('episodes/3', 1, 3),
          ('episodes/4', 1, 4),
        ],
      );
      expect((episodes[0].title, episodes[1].title), ('Pilot', ''));
      expect((episodes[0].showId, episodes[0].showTitle), ('shows/1', 'Lost'));
      expect(episodes[1].fileIds, episodes[2].fileIds);
      expect(episodes[1].fileIds, ['5']);

      expect(await video.allEpisodes(show), hasLength(5));
      expect((await video.nextUp(show))?.id, 'episodes/2');
    });

    test('a show without a next episode has none', () async {
      final (video, _) = await videoOn({
        '/api/v1/video/shows/1/next_episode': null,
      });

      expect(await video.nextUp(lost), isNull);
    });

    test(
      'an episode named by its date goes by it, and shows its show’s backdrop',
      () {
        final json = mediaFixtureMap('book_server', 'next_episode');
        final episode = episodeFrom({
          ...json,
          'number': null,
          'aired_on': '2024-03-05',
          'show': {
            ...json['show']! as Map<String, Object?>,
            'has_backdrop': true,
            'backdrop_tag': 'a b&c',
          },
        });

        expect(episode.title, '2024-03-05');
        expect(episode.number, isNull);
        expect(episode.image, '/api/v1/video/shows/1/backdrop?v=a+b%26c');
      },
    );

    test('continues with movies and episodes, in the server’s order', () async {
      final (video, _) = await videoOn({
        '/api/v1/video/continue_watching': recorded('continue_watching'),
      });

      final [movie, episode] = await video.continueWatching();

      expect((movie.id, movie.kind), ('movies/1', MediaItemKind.movie));
      expect(movie.position, const Duration(seconds: 70));
      expect(movie.progress, closeTo(0.538, 0.001));
      expect((episode.id, episode.kind), ('episodes/2', MediaItemKind.episode));
    });

    test('one watched again is not finished: it has a place to go on from', () {
      final json = mediaFixtureMap('book_server', 'movie');

      final again = movieFrom({...json, 'watched': true, 'position_ms': 70000});
      final done = movieFrom({...json, 'watched': true});

      expect(
        (again.played, again.resumeAt),
        (false, const Duration(seconds: 70)),
      );
      expect((done.played, done.resumeAt), (true, null));
    });

    test('has ratings and scores', () async {
      final (video, server) = await videoOn({});

      expect(video.hasRatings, isTrue);
      expect(video.hasScores, isTrue);
      expect(server.requests, isEmpty);
    });

    test('an answer of another shape is a FormatException', () async {
      for (final answer in <Object?>[
        {'movies': <Object?>[]},
        [
          {'id': 'one', 'title': 'Heat'},
        ],
      ]) {
        final (video, _) = await videoOn({
          '/api/v1/video/libraries/1/movies': answer,
        });
        await expectLater(video.items(films), throwsFormatException);
      }
    });
  });

  group('details', () {
    test('of a movie: its first file and that one’s chapters', () async {
      final (video, _) = await videoOn({
        '/api/v1/video/movies/1': recorded('movie'),
      });

      final details = await video.details(heat);

      expect(details.item.title, 'Heat');
      final file = details.file!;
      expect((file.container, file.videoCodec), ('matroska', 'h264'));
      expect((file.width, file.height), (3840, 2160));
      expect((file.audioCodec, file.channels), ('truehd', 1));
      expect(file.audioLanguages, ['en'], reason: 'each once');
      expect(file.bitrate, 7666932);
      expect(
        [for (final one in details.chapters) (one.start, one.title)],
        [(Duration.zero, 'Start'), (const Duration(minutes: 1), 'Bank')],
      );
    });

    test(
      "of a movie and a show: the users' own scores; none of an episode",
      () async {
        const scores = {'my_score': 9, 'average_score': 8, 'score_count': 2};
        final (video, _) = await videoOn({
          '/api/v1/video/movies/1': {...recorded('movie')! as Map, ...scores},
          '/api/v1/video/shows/1': recorded('show'),
          '/api/v1/video/episodes/1': recorded('episode'),
        });

        final film = (await video.details(heat)).scores!;
        expect((film.mine, film.average, film.count), (9, 8.0, 2));
        final show = (await video.details(lost)).scores!;
        expect((show.mine, show.average, show.count), (null, null, 0));
        expect((await video.details(pilot)).scores, isNull);
      },
    );

    test(
      'of a movie and a show: whether each is planned; not of an episode',
      () async {
        final (video, _) = await videoOn({
          '/api/v1/video/movies/1': {
            ...recorded('movie')! as Map<String, Object?>,
            'planned': true,
          },
          '/api/v1/video/shows/1': recorded('show'),
          '/api/v1/video/episodes/1': recorded('episode'),
        });

        expect((await video.details(heat)).item.planned, isTrue);
        expect((await video.details(lost)).item.planned, isFalse);
        expect((await video.details(pilot)).item.planned, isNull);
      },
    );

    test("of a person: their titles with their parts, and who has their name; a cast's carry their "
        'number', () async {
      final answers = {
        '/api/v1/video/people/1158': recorded('person'),
        '/api/v1/video/movies/1': recorded('movie_matched'),
      };
      final session = await signedInSession(
        bookServer((request) async => jsonAnswer(answers[request.url.path])),
      );

      final found = await session.authorized(
        (api, token) => VideoApi(api).person(token, 1158),
      );

      expect((found.person.id, found.person.name), (1158, 'Al Pacino'));
      expect(
        found.person.image,
        '/api/v1/video/people/1158/portrait?v=portraitportrait',
      );
      expect(
        [for (final one in found.titles) (one.item.id, one.parts.single.role)],
        [('movies/2', null), ('movies/1', 'Vincent Hanna')],
      );
      expect([for (final one in found.sameName) one.id], [7]);
      expect(found.sameName.single.image, isNull);
      final details = await session.authorized(
        (api, token) => VideoApi(api).details(token, 'movies/1'),
      );
      expect(
        [for (final person in details.about!.people) person.id],
        [638, 638, 1158],
      );
    });

    test('of what is suggested, on Home and beside a title: movies and shows, in order', () async {
      Map<String, Object?> first(String name) =>
          (recorded(name)! as List<Object?>).first! as Map<String, Object?>;
      final session = await signedInSession(
        bookServer(
          (request) async => switch (request.url.path) {
            '/api/v1/video/recommended' => jsonAnswer([
              {'kind': 'show', ...first('shows')},
              {'kind': 'movie', ...first('movies')},
            ]),
            '/api/v1/video/movies/7/similar' => jsonAnswer([
              {'kind': 'movie', ...first('movies')},
            ]),
            '/api/v1/video/shows/7/similar' => jsonAnswer([
              {'kind': 'episode', ...first('shows')},
            ]),
            _ => notFound(),
          },
        ),
      );
      Future<List<String>> ids(
        Future<List<MediaItem>> Function(VideoApi api, String token) ask,
      ) async => [
        for (final item in await session.authorized(
          (api, token) => ask(VideoApi(api), token),
        ))
          item.id,
      ];

      expect(await ids((api, token) => api.recommended(token)), [
        'shows/1',
        'movies/1',
      ]);
      expect(await ids((api, token) => api.similar(token, 'movies/7')), [
        'movies/1',
      ]);
      await expectLater(
        ids((api, token) => api.similar(token, 'shows/7')),
        throwsA(isA<FormatException>()),
      );
    });

    test(
      'of what was added last: how many episodes of a show are new',
      () async {
        Map<String, Object?> first(String name) =>
            (recorded(name)! as List<Object?>).first! as Map<String, Object?>;
        Future<List<AddedTitle>> read(Object? answer) async {
          final session = await signedInSession(
            bookServer(
              (request) async =>
                  request.url.path == '/api/v1/video/recently_added'
                  ? jsonAnswer(answer)
                  : notFound(),
            ),
          );
          return session.authorized(
            (api, token) => VideoApi(api).recentlyAdded(token),
          );
        }

        final found = await read([
          {'kind': 'show', ...first('shows'), 'new_episodes': 3},
          {'kind': 'movie', ...first('movies'), 'new_episodes': null},
        ]);

        expect(
          [for (final one in found) (one.item.id, one.newEpisodes)],
          [('shows/1', 3), ('movies/1', null)],
        );
        for (final wrong in <Object?>[
          {'titles': <Object?>[]},
          [
            {'kind': 'movie', ...first('movies')},
          ],
          [
            {'kind': 'show', ...first('shows'), 'new_episodes': '3'},
          ],
          [
            {'kind': 'episode', ...first('shows'), 'new_episodes': 3},
          ],
        ]) {
          await expectLater(read(wrong), throwsA(isA<FormatException>()));
        }
      },
    );

    const collection = {
      'id': 3,
      'name': "Ocean's",
      'by_hand': false,
      'title_count': 2,
      'poster_tag': 'abc',
    };

    test(
      'of collections: a library\'s, a title\'s, and the titles of one',
      () async {
        final movies = (recorded('movies')! as List<Object?>)
            .cast<Map<String, Object?>>();
        final shows = (recorded('shows')! as List<Object?>)
            .cast<Map<String, Object?>>();
        final (video, _) = await videoOn({
          '/api/v1/video/libraries/1/collections': [
            collection,
            {...collection, 'id': 4, 'by_hand': true, 'poster_tag': null},
          ],
          '/api/v1/video/collections/3': {
            ...collection,
            'titles': [
              {'kind': 'movie', ...movies.first},
              {'kind': 'show', ...shows.first},
            ],
          },
          '/api/v1/video/movies/1': {
            ...mediaFixtureMap('book_server', 'movie'),
            'collections': [collection],
          },
        });

        final [oceans, mine] = await video.collections(films);
        expect(
          (oceans.id, oceans.title, oceans.count, oceans.byHand),
          ('3', "Ocean's", 2, false),
        );
        expect(oceans.image, '/api/v1/video/collections/3/poster?v=abc');
        expect((mine.byHand, mine.image), (true, null));
        expect(
          [for (final item in await video.collectionItems(oceans)) item.kind],
          [MediaItemKind.movie, MediaItemKind.show],
        );
        final details = await video.details(heat);
        expect(details.collections.single.title, "Ocean's");
      },
    );

    test('of collections in another shape is a FormatException', () async {
      for (final answer in <Object?>[
        {'collections': <Object?>[]},
        [
          {...collection, 'by_hand': null},
        ],
      ]) {
        final (video, _) = await videoOn({
          '/api/v1/video/libraries/1/collections': answer,
          '/api/v1/video/collections/3': answer,
        });
        await expectLater(
          video.collections(films),
          throwsA(isA<FormatException>()),
        );
        await expectLater(
          video.collectionItems(const MediaCollection(id: '3', title: '')),
          throwsA(isA<FormatException>()),
        );
      }
    });

    test('of a show: no file', () async {
      final (video, _) = await videoOn({
        '/api/v1/video/shows/1': recorded('show'),
      });

      final details = await video.details(lost);

      expect(details.item.title, 'Lost');
      expect(details.file, isNull);
    });

    test('of an episode: the day it aired', () async {
      final (video, _) = await videoOn({
        '/api/v1/video/episodes/1': {
          ...mediaFixtureMap('book_server', 'episode'),
          'aired_on': '2004-09-22',
        },
      });

      final details = await video.details(pilot);

      expect(details.premiered, DateTime.utc(2004, 9, 22));
      expect(details.item.title, 'Pilot');
    });

    test('without an entry online: no source to credit', () async {
      final (video, _) = await videoOn({
        '/api/v1/video/movies/1': recorded('movie'),
      });

      final details = await video.details(heat);

      expect(
        (details.source, details.imdbId, details.summary),
        (null, null, null),
      );
      expect(details.ratings, isEmpty);
      expect(details.people, isEmpty);
      expect(details.item.matched, isFalse);
    });

    test('of a matched movie: all TMDB says of it', () async {
      final (video, _) = await videoOn({
        '/api/v1/video/movies/1': recorded('movie_matched'),
      });

      final details = await video.details(heat);

      expect((details.source, details.imdbId), ('tmdb', 'tt0113277'));
      expect(details.summary, 'Ein Meisterdieb und ein Polizist.');
      expect(details.tagline, 'A Los Angeles crime saga.');
      expect(details.contentRating, '16');
      expect(details.genres, ['Krimi', 'Drama']);
      expect(details.studios, ['Warner Bros.']);
      expect(details.premiered, DateTime.utc(1995, 12, 15));
      expect((details.status, details.endYear), (null, null));
      final rating = details.ratings.single;
      expect(
        (rating.kind, rating.score, rating.source),
        (RatingKind.audience, 7.9, RatingSource.tmdb),
      );
      expect(
        [for (final one in details.people) (one.name, one.kind, one.role)],
        [
          ('Michael Mann', PersonKind.director, null),
          ('Michael Mann', PersonKind.writer, null),
          ('Al Pacino', PersonKind.actor, 'Vincent Hanna'),
        ],
      );
      expect(
        [for (final one in details.people) one.image],
        [null, null, '/api/v1/video/people/1158/portrait?v=portraitportrait'],
      );
      expect(
        details.item.backdrop,
        '/api/v1/video/movies/1/backdrop?v=backdropbackdrop',
      );
      expect(details.item.matched, isTrue);
      expect(details.file, isNotNull);
    });

    test(
      'of a show matched at TVmaze: its source and its number there',
      () async {
        final matched = recorded('show_matched')! as Map<String, Object?>;
        final (video, _) = await videoOn({
          '/api/v1/video/shows/1': {
            ...matched,
            'details': {
              ...matched['details']! as Map<String, Object?>,
              'source': 'tvmaze',
              'entry_id': 123,
              'tmdb_id': null,
            },
          },
        });

        final details = await video.details(lost);

        expect((details.source, details.entryId), ('tvmaze', 123));
        expect(details.ratings.single.source, RatingSource.tvmaze);
      },
    );

    test('of a matched show: its creator, its network and its end', () async {
      final (video, _) = await videoOn({
        '/api/v1/video/shows/1': recorded('show_matched'),
      });

      final details = await video.details(lost);

      expect((details.status, details.endYear), (ShowStatus.ended, 2010));
      expect(details.studios, ['ABC']);
      expect(details.people.single.kind, PersonKind.creator);
      expect(details.ratings.single.score, 7.95);
      expect(details.item.matched, isTrue);
    });

    test('of a matched episode: its own title, text and day', () async {
      final (video, _) = await videoOn({
        '/api/v1/video/episodes/1': recorded('episode_matched'),
      });

      final details = await video.details(pilot);

      expect(details.item.title, 'Gestrandet');
      expect(
        details.item.image,
        '/api/v1/video/episodes/1/still?v=stillstillstills',
      );
      expect(details.summary, 'Jack wacht im Dschungel auf.');
      expect(details.premiered, DateTime.utc(2004, 9, 22));
      expect(details.ratings.single.score, 8.1);
      expect(details.source, 'tmdb');
      expect(details.people, isEmpty);
    });

    test('a person of a kind this app does not know is still listed', () async {
      final movie = mediaFixtureMap('book_server', 'movie_matched');
      final about = movie['details']! as Map<String, Object?>;
      final (video, _) = await videoOn({
        '/api/v1/video/movies/1': {
          ...movie,
          'details': {
            ...about,
            'people': [
              {
                'id': 1,
                'name': 'Dante Spinotti',
                'kind': 'camera',
                'role': null,
                'portrait_tag': null,
              },
            ],
          },
        },
      });

      expect((await video.details(heat)).people.single.kind, PersonKind.other);
    });

    test('names the kind of HDR as players do', () async {
      for (final (more, name) in <(Map<String, Object?>, String?)>[
        ({}, null),
        ({'hdr': 'hdr10'}, 'HDR10'),
        ({'hdr': 'hlg'}, 'HLG'),
        ({'hdr': 'hdr10', 'dolby_vision_profile': 8}, 'Dolby Vision'),
        ({'dolby_vision_profile': 5}, 'Dolby Vision'),
      ]) {
        final (video, _) = await videoOn({
          '/api/v1/video/movies/1': movieWith([
            [track(1, 'video', 'hevc', 0, more)],
          ]),
        });
        expect((await video.details(heat)).file!.hdr, name, reason: '$more');
      }
    });

    test('an id that is no item’s path asks the server for nothing', () async {
      final (video, server) = await videoOn({});

      for (final id in [
        '../users/3',
        'movies/1/../../../account',
        'movies/',
        'movies/1?x=1',
        '1',
        '',
      ]) {
        final item = MediaItem(id: id, kind: MediaItemKind.movie, title: '');
        await expectLater(video.details(item), throwsFormatException);
        await expectLater(
          video.setPlayed(item, played: true),
          throwsFormatException,
        );
      }
      expect(server.requests, isEmpty);
    });
  });

  group('playing', () {
    test('sends the file as it is, without a sign-in in the session', () async {
      final playback = await playing(mediaFixtureMap('book_server', 'movie'));

      expect(playback.itemId, 'movies/1');
      expect(playback.path, '/api/v1/video/files/2/file');
      expect(playback.sourceId, '2');
      expect(playback.headers, isEmpty);
      expect(playback.transcoding, isFalse);
      expect(playback.length, const Duration(milliseconds: 130005));
      expect(playback.offset, Duration.zero);
    });

    test('offers every version, the best picture first, and plays the one asked for', () async {
      final movie = mediaFixtureMap('book_server', 'movie');

      final first = await playing(movie);
      expect(
        [for (final one in first.versions) (one.id, one.name, one.file.height)],
        [('2', '4K', 2160), ('1', '1080p', 1080)],
      );
      expect(first.versions.first.chapters, hasLength(2));

      final second = await playing(movie, sourceId: '1');
      expect(second.path, '/api/v1/video/files/1/file');
      expect(second.sourceId, '1');

      final gone = await playing(movie, sourceId: '99');
      expect(gone.sourceId, '2', reason: 'the file left the folder meanwhile');
    });

    test(
      'prefers a version this device plays over a better one it does not',
      () async {
        final better = [
          track(1, 'video', 'vc1', 0),
          track(2, 'audio', 'ac3', 1),
        ];
        final silent = [
          track(3, 'video', 'hevc', 0),
          track(4, 'audio', 'truehd', 1),
        ];
        final plain = [
          track(5, 'video', 'h264', 0),
          track(6, 'audio', 'aac', 1),
        ];

        expect(
          (await playing(movieWith([better, silent, plain]))).sourceId,
          '3',
        );
        expect((await playing(movieWith([better, silent]))).sourceId, '2');
        expect((await playing(movieWith([better]))).sourceId, '1');
        expect(
          (await playing(
            movieWith([better, silent, plain]),
            platform: TargetPlatform.macOS,
          )).sourceId,
          '1',
          reason: 'a Mac decodes VC-1',
        );
      },
    );

    test(
      'leaves out a sound the device can’t decode, and still counts it',
      () async {
        final movie = mediaFixtureMap('book_server', 'movie');

        final android = await playing(movie);
        expect(
          [for (final one in android.audio) (one.index, one.codec, one.place)],
          [(9, 'ac3', const InStream(2))],
        );
        expect(android.audioIndex, 9);

        final mac = await playing(movie, platform: TargetPlatform.macOS);
        expect(
          [for (final one in mac.audio) (one.index, one.place)],
          [(8, const InStream(1)), (9, const InStream(2))],
        );
        expect(mac.audioIndex, 8, reason: 'the default one');
        expect(mac.audio.first.name, 'Lossless');
        expect(mac.audio.first.isDefault, isTrue);
      },
    );

    test('shows every sound when the device decodes none', () async {
      final playback = await playing(
        movieWith([
          [track(1, 'video', 'h264', 0), track(2, 'audio', 'truehd', 1)],
        ]),
      );

      expect(playback.audio.single.index, 2);
      expect(playback.audioIndex, 2);
    });

    test(
      'counts the streams in the file’s order, whatever the order they come in',
      () async {
        final playback = await playing(
          movieWith([
            [
              track(5, 'audio', 'aac', 4),
              track(4, 'subtitle', 'subrip', 3),
              track(3, 'audio', 'ac3', 2),
              track(2, 'subtitle', 'ass', 1),
              track(1, 'video', 'h264', 0),
            ],
          ]),
        );

        expect(
          [for (final one in playback.audio) (one.index, one.place)],
          [(3, const InStream(1)), (5, const InStream(2))],
        );
        expect(
          [for (final one in playback.subtitles) (one.index, one.place)],
          [(2, const InStream(1)), (4, const InStream(2))],
        );
      },
    );

    test(
      'offers the subtitles the device shows, in the file and beside it',
      () async {
        final movie = movieWith([
          [
            track(1, 'video', 'h264', 0),
            track(2, 'subtitle', 'hdmv_pgs_subtitle', 1),
            track(3, 'subtitle', 'dvd_subtitle', 2),
            track(4, 'subtitle', 'mov_text', 3),
            track(5, 'subtitle', 'webvtt', null, {'language': 'de'}),
            // Pictures beside the video wait for a server that draws them in.
            track(6, 'subtitle', 'dvd_subtitle', null),
            track(7, 'subtitle', 'microdvd', null),
          ],
        ]);

        final android = await playing(movie);
        expect(
          [for (final one in android.subtitles) (one.index, one.place)],
          [
            (4, const InStream(3)),
            (5, const SubtitleFile('/api/v1/video/subtitles/5/file')),
          ],
        );
        expect(
          [for (final one in android.subtitles) one.isExternal],
          [false, true],
        );

        final mac = await playing(movie, platform: TargetPlatform.macOS);
        expect([for (final one in mac.subtitles) one.index], [2, 3, 4, 5]);
      },
    );

    test(
      'starts with a subtitle only when it is forced in the sound’s language',
      () async {
        Future<int?> shown(List<Map<String, Object?>> subtitles) async =>
            (await playing(
              movieWith([
                [
                  track(1, 'video', 'h264', 0),
                  track(2, 'audio', 'aac', 1, {'language': 'en'}),
                  ...subtitles,
                ],
              ]),
            )).subtitleIndex;
        Map<String, Object?> subtitle(
          int id,
          String? language, {
          bool forced = true,
        }) => track(id, 'subtitle', 'subrip', id, {
          'language': language,
          'is_forced': forced,
          'is_default': true,
        });

        expect(await shown([subtitle(3, 'de'), subtitle(4, 'en')]), 4);
        expect(await shown([subtitle(3, 'de'), subtitle(4, null)]), isNull);
        expect(await shown([subtitle(3, 'en', forced: false)]), isNull);
      },
    );

    test(
      'a session that goes on keeps the choices, no subtitle among them',
      () async {
        final movie = mediaFixtureMap('book_server', 'movie');

        final first = await playing(movie, sourceId: '1');
        expect((first.audioIndex, first.subtitleIndex), (2, 6));

        final off = await playing(movie, sourceId: '1', audioIndex: 3);
        expect((off.audioIndex, off.subtitleIndex), (3, null));

        final chosen = await playing(
          movie,
          sourceId: '1',
          audioIndex: 3,
          subtitleIndex: 5,
        );
        expect((chosen.audioIndex, chosen.subtitleIndex), (3, 5));

        final unknown = await playing(movie, sourceId: '1', audioIndex: 99);
        expect(unknown.audioIndex, 2);
      },
    );

    test('refuses a conversion the server does not make and an item without a file, but no bitrate', () async {
      final (video, _) = await videoOn(
        {
          '/api/v1/video/movies/1': movieWith([]),
          '/api/v1/video/episodes/1': recorded('episode'),
        },
        started: (body) => body['convert'] == true
            ? jsonAnswer({'error': 'video_not_converted'}, 409)
            : jsonAnswer(playbackAnswer(unmet: ['bitrate'])),
      );

      await expectLater(
        video.playback(pilot, convert: true),
        throwsA(isA<MediaServerRefusedPlayback>()),
      );
      await expectLater(
        video.playback(heat),
        throwsA(isA<MediaServerRefusedPlayback>()),
      );
      final capped = await video.playback(pilot, maxBitrate: 1);
      expect((capped.sourceId, capped.transcoding), ('4', false));
      expect(capped.converts, isFalse);
    });
  });

  group('converted', () {
    final movie = mediaFixtureMap('book_server', 'movie');

    test(
      'tells the server what the device plays, by the server’s names',
      () async {
        final (video, server) = await videoOn({
          '/api/v1/video/movies/1': movie,
        }, platform: TargetPlatform.macOS);

        await video.playback(
          heat,
          sourceId: '2',
          audioIndex: 9,
          subtitleIndex: 10,
          maxBitrate: 4000000,
          convert: true,
        );

        final request = server.requests.last;
        expect(request.method, 'POST');
        expect(request.url.path, '/api/v1/video/files/2/playbacks');
        final body = jsonDecode(request.body) as Map<String, Object?>;
        final device = body.remove('device')! as Map<String, Object?>;
        expect(body, {
          'audio_track_id': 9,
          'subtitle_track_id': 10,
          'max_bitrate': 4000000,
          'convert': true,
        });
        expect(device['containers'], ['matroska', 'mp4', 'mpegts', 'avi']);
        expect(device['video_codecs'], contains('vc1'));
        expect(device['audio_codecs'], contains('truehd'));
        expect(
          device['subtitle_codecs'],
          containsAll(['subrip', 'hdmv_pgs_subtitle', 'dvd_subtitle']),
        );
      },
    );

    test('plays the stream, with its one sound and its subtitles in their order there', () async {
      final playback = await playing(
        movieWith([
          [
            track(1, 'video', 'hevc', 0),
            track(2, 'audio', 'truehd', 1, {'is_default': true}),
            track(3, 'audio', 'ac3', 2, {'language': 'de'}),
            track(4, 'subtitle', 'hdmv_pgs_subtitle', 3),
            track(5, 'subtitle', 'ass', 4),
            track(6, 'subtitle', 'hdmv_pgs_subtitle', 5),
            track(7, 'subtitle', 'subrip', 6),
            track(8, 'subtitle', 'subrip', null),
          ],
        ]),
        audioIndex: 2,
        subtitleIndex: 6,
        started: (_) => jsonAnswer(
          playbackAnswer(
            stream: 'abc',
            reasons: ['audio_codec', 'bitrate', 'subtitle', 'a newer one'],
            picture: true,
            sound: true,
            subtitles: [5, 7],
            drawn: 6,
          ),
        ),
      );

      expect(playback.path, '/api/v1/video/playbacks/abc/playlist.m3u8');
      expect((playback.transcoding, playback.converts), (true, true));
      expect(playback.sessionId, 'abc');
      expect(playback.offset, Duration.zero);
      expect(playback.length, const Duration(seconds: 130));
      expect(playback.conversionReasons, {
        ConversionReason.audio,
        ConversionReason.quality,
        ConversionReason.subtitle,
      });
      expect(
        [for (final one in playback.audio) (one.index, one.place.runtimeType)],
        [(2, InStream), (3, NewSession)],
      );
      expect(playback.audio.first.place, const InStream(1));
      expect(
        [
          for (final one in playback.subtitles)
            (
              one.index,
              switch (one.place) {
                InStream(:final number) => 'number $number',
                final place => '${place.runtimeType}',
              },
            ),
        ],
        [
          (4, 'NewSession'),
          (5, 'number 1'),
          (6, 'InPicture'),
          (7, 'number 2'),
          (8, 'SubtitleFile'),
        ],
      );
      expect((playback.audioIndex, playback.subtitleIndex), (2, 6));
    });

    test(
      'offers the sounds and the picture subtitles only a conversion carries',
      () async {
        final film = movieWith([
          [
            track(1, 'video', 'h264', 0),
            track(2, 'audio', 'ac3', 1),
            track(3, 'audio', 'truehd', 2),
            track(4, 'subtitle', 'hdmv_pgs_subtitle', 3),
            track(5, 'subtitle', 'eia_608', 4),
          ],
        ]);
        Future<List<int>> offered({
          required bool picture,
          required bool sound,
        }) async {
          final playback = await playing(
            film,
            started: (_) =>
                jsonAnswer(playbackAnswer(picture: picture, sound: sound)),
          );
          final tracks = [...playback.audio, ...playback.subtitles];
          expect(
            tracks.skip(1).every((track) => track.place is NewSession),
            isTrue,
          );
          return [for (final track in tracks) track.index];
        }

        expect(await offered(picture: true, sound: true), [2, 3, 4]);
        expect(await offered(picture: false, sound: true), [2, 3]);
        expect(await offered(picture: false, sound: false), [2]);
      },
    );

    test('has a lossless sound converted only where no other in its language is heard', () async {
      Future<String> first(
        List<Map<String, Object?>> others, {
        bool converts = true,
      }) async {
        final asked = <Object?>[];
        final playback = await playing(
          movieWith([
            [
              track(1, 'video', 'h264', 0),
              track(2, 'audio', 'truehd', 1, {
                'language': 'en',
                'is_default': true,
              }),
              ...others,
            ],
          ]),
          started: (body) {
            asked.add(body['audio_track_id']);
            final silent = body['audio_track_id'] == 2;
            return jsonAnswer(
              playbackAnswer(
                stream: silent && converts ? 'abc' : null,
                unmet: [if (silent && !converts) 'audio_codec'],
                sound: converts,
              ),
            );
          },
        );
        return '${playback.audioIndex} of $asked';
      }

      final beside = track(3, 'audio', 'ac3', 2, {'language': 'en'});
      final german = track(4, 'audio', 'ac3', 3, {'language': 'de'});
      final commentary = track(5, 'audio', 'ac3', 4, {
        'language': 'en',
        'title': 'Director’s Commentary',
      });
      expect(await first([commentary, german, beside]), '3 of [3]');
      expect(await first([commentary, german]), '2 of [2]');
      expect(
        await first([german], converts: false),
        '4 of [2, 4]',
        reason: 'heard in another language rather than not at all',
      );
    });

    test(
      'takes a version that fits the quality before converting another',
      () async {
        Future<String?> chosen(int? maxBitrate) async =>
            (await playing(movie, maxBitrate: maxBitrate)).sourceId;

        expect(await chosen(null), '2');
        expect(await chosen(4000000), '1');
        expect(await chosen(1000000), '2', reason: 'none fits');
      },
    );

    test('ends at the server', () async {
      final (video, server) = await videoOn({
        '/api/v1/video/movies/1': movie,
        '/api/v1/video/playbacks/abc': null,
      }, started: (_) => jsonAnswer(playbackAnswer(stream: 'abc')));
      final playback = await video.playback(heat);

      await video.stopTranscode(playback);

      expect(
        (server.requests.last.method, server.requests.last.url.path),
        ('DELETE', '/api/v1/video/playbacks/abc'),
      );
    });

    test(
      'passes on why the server can not, and reads no other shape',
      () async {
        await expectLater(
          playing(
            movie,
            started: (_) => jsonAnswer({'error': 'too_many_conversions'}, 409),
          ),
          throwsA(
            isA<ApiException>().having(
              (error) => error.key,
              'key',
              'too_many_conversions',
            ),
          ),
        );
        await expectLater(
          playing(movie, started: (_) => jsonAnswer({'playback_id': 'abc'})),
          throwsFormatException,
        );
      },
    );
  });

  group('a trailer', () {
    /// The recorded movie with the trailers Final, file 7, and Teaser, file 8.
    Map<String, Object?> withTrailers() {
      final movie = movieWith([
        [track(1, 'video', 'h264', 0)],
        [track(2, 'video', 'hevc', 0)],
      ]);
      final [one, two] = movie['files']! as List;
      return {
        ...movie,
        'files': [one],
        'trailers': [
          {...one as Map<String, Object?>, 'id': 7, 'name': 'Final'},
          {...two as Map<String, Object?>, 'id': 8, 'name': 'Teaser'},
        ],
      };
    }

    test('is an item of its own with its name and its movie’s', () async {
      final (video, _) = await videoOn({
        '/api/v1/video/movies/1': withTrailers(),
        '/api/v1/video/shows/1': recorded('show'),
      });

      final [last, teaser] = (await video.details(heat)).trailers;

      expect(last.kind, MediaItemKind.trailer);
      expect((last.title, last.showTitle), ('Final', 'Heat'));
      expect(last.length, const Duration(seconds: 130));
      expect({last.id, teaser.id, heat.id}, hasLength(3));
      final older = await video.details(lost);
      expect(older.trailers, isEmpty, reason: 'a server that has no field');
    });

    test('plays its own file alone, and keeps no place', () async {
      final (video, server) = await videoOn({
        '/api/v1/video/movies/1': withTrailers(),
      });
      final teaser = (await video.details(heat)).trailers.last;

      final playback = await video.playback(teaser);

      expect(playback.path, '/api/v1/video/files/8/file');
      expect(playback.sourceId, '8');
      expect(playback.versions, hasLength(1));
      final before = server.requests.length;
      for (final event in PlaybackEvent.values) {
        await video.report(playback, event, const Duration(seconds: 70));
      }
      expect(server.requests, hasLength(before));
    });

    test('that is gone since is refused as a file that is none', () async {
      final answers = <String, Object?>{
        '/api/v1/video/movies/1': withTrailers(),
      };
      final (video, _) = await videoOn(answers);
      final teaser = (await video.details(heat)).trailers.last;
      answers['/api/v1/video/movies/1'] = recorded('movie');

      await expectLater(
        video.playback(teaser),
        throwsA(isA<MediaServerRefusedPlayback>()),
      );
    });

    test('of another shape is a FormatException', () async {
      for (final broken in <Object?>[
        {'id': 7},
        {'name': 'Final'},
        'Final',
      ]) {
        final (video, _) = await videoOn({
          '/api/v1/video/movies/1': {
            ...withTrailers(),
            'trailers': [broken],
          },
        });
        await expectLater(video.details(heat), throwsFormatException);
      }
    });
  });

  group('the user’s place', () {
    final session = Playback(
      itemId: 'episodes/1',
      origin: testOrigin,
      path: '/api/v1/video/files/4/file',
      headers: const {},
      transcoding: false,
      sessionId: 's',
      sourceId: '4',
    );

    test('is told with the file it is in, but not as it starts', () async {
      final (video, server) = await videoOn({
        '/api/v1/video/episodes/1/progress': recorded('progress'),
      });

      await video.report(
        session,
        PlaybackEvent.started,
        const Duration(minutes: 2),
      );
      await video.report(session, PlaybackEvent.stopped, Duration.zero);
      expect(server.requests, isEmpty);

      for (final event in [
        PlaybackEvent.progress,
        PlaybackEvent.paused,
        PlaybackEvent.stopped,
      ]) {
        await video.report(session, event, const Duration(seconds: 70));
        final request = server.requests.last;
        expect(request.method, 'PATCH');
        expect(jsonDecode(request.body), {'position_ms': 70000, 'file_id': 4});
      }
      expect(server.requests, hasLength(3));
    });

    test('marks a movie, a show, a season and an episode', () async {
      final server = bookServer((_) async => http.Response('', 204));
      final video = BookServerVideo(await signedInSession(server), testOrigin);

      for (final id in ['movies/1', 'shows/1', 'seasons/1', 'episodes/1']) {
        await video.setPlayed(
          MediaItem(id: id, kind: MediaItemKind.movie, title: ''),
          played: id != 'shows/1',
        );
        final request = server.requests.last;
        expect(request.method, 'PATCH');
        expect(request.url.path, '/api/v1/video/$id/progress');
        expect(jsonDecode(request.body), {'watched': id != 'shows/1'});
      }
    });
  });

  group('fetching', () {
    Future<Playback> heatOn(BookServerVideo video) => video.playback(heat);

    test('sends a range with the token of the moment, unpacked', () async {
      final (video, server) = await videoOn({
        '/api/v1/video/movies/1': recorded('movie'),
        '/api/v1/video/files/2/file': 'film',
      });
      final playback = await heatOn(video);

      final answer = await video.fetch(
        playback,
        'HEAD',
        playback.path,
        range: 'bytes=5-',
      );

      expect(answer.statusCode, 200);
      final request = server.requests.last;
      expect(request.method, 'HEAD');
      expect(request.headers['range'], 'bytes=5-');
      expect(request.headers['accept-encoding'], 'identity');
      expect(request.headers['authorization'], 'Bearer session-1');
    });

    test('a token that runs out during the film is renewed, and the part asked for again', () async {
      var accepted = 'session-1';
      final server = bookServer((request) async {
        if (request.url.path == '/api/v1/auth/refresh') {
          accepted = 'session-2';
          return jsonAnswer(
            tokensJson(session: 'session-2', refresh: 'refresh-2'),
          );
        }
        if (request.headers['authorization'] != 'Bearer $accepted') {
          return jsonAnswer({'error': 'unauthorized'}, 401);
        }
        if (request.url.path.endsWith('/playbacks')) {
          return jsonAnswer(playbackAnswer());
        }
        return request.url.path == '/api/v1/video/movies/1'
            ? jsonAnswer(recorded('movie'))
            : http.Response('film', 206);
      });
      final video = BookServerVideo(await signedInSession(server), testOrigin);
      final playback = await heatOn(video);
      accepted = 'none until renewed';

      final answer = await video.fetch(
        playback,
        'GET',
        playback.path,
        range: 'bytes=5-',
      );

      expect(answer.statusCode, 206);
      expect(await answer.stream.bytesToString(), 'film');
      expect(server.requests.last.headers['range'], 'bytes=5-');
      expect(server.requests.last.headers['authorization'], 'Bearer session-2');
    });

    test('hands the request the abort', () async {
      final server = StreamingFakeServer(
        (_) async => http.StreamedResponse(const Stream.empty(), 200),
      );
      final api = ApiClient(server.client, testOrigin);
      final abort = Completer<void>();

      await api.stream('/api/v1/video/files/2/file', abort: abort.future);

      final request = server.requests.single as http.AbortableRequest;
      expect(request.abortTrigger, same(abort.future));
    });

    test('sends the token nowhere but to the own video', () async {
      final (video, server) = await videoOn({
        '/api/v1/video/movies/1': recorded('movie'),
      });
      final playback = await heatOn(video);
      server.requests.clear();

      for (final path in [
        '//elsewhere.example/api/v1/video/files/2/file',
        'https://elsewhere.example/x',
        '/api/v1/account',
      ]) {
        await expectLater(
          video.fetch(playback, 'GET', path),
          throwsFormatException,
        );
        await expectLater(video.image(path, width: 10), throwsFormatException);
      }
      expect(server.requests, isEmpty);
    });
  });

  group('an admin’s calls', () {
    late FakeServer server;
    Future<T> ask<T>(
      Map<String, Object?> answers,
      Future<T> Function(VideoApi api, String token) call,
    ) async {
      server = bookServer((request) async {
        final key = '${request.method} ${request.url.path}';
        return answers.containsKey(key) ? jsonAnswer(answers[key]) : notFound();
      });
      return (await signedInSession(server))
          .authorized((api, token) => call(VideoApi(api), token));
    }

    const candidates = '/api/v1/video/movies/1/metadata/candidates';
    final found = {
      'query': 'Heat',
      'candidates': [
        {
          'source': 'tmdb',
          'entry_id': 949,
          'tmdb_id': 949,
          'title': 'Heat',
          'original_title': null,
          'year': 1995,
          'overview': 'Ein Meisterdieb.',
          'poster_url': 'https://image.tmdb.org/t/p/w185/h.jpg',
        },
      ],
    };

    test('a search for an entry, by itself and by words', () async {
      final own = await ask({
        'GET $candidates': found,
      }, (api, token) => api.candidates(token, heat.id, source: 'tmdb'));

      expect(own.query, 'Heat');
      final one = own.candidates.single;
      expect(
        (one.source, one.entryId, one.title, one.originalTitle, one.year),
        ('tmdb', 949, 'Heat', null, 1995),
      );
      expect(one.overview, 'Ein Meisterdieb.');
      expect(one.posterUrl, 'https://image.tmdb.org/t/p/w185/h.jpg');
      expect(server.requests.last.url.queryParameters, {'source': 'tmdb'});

      await ask(
        {'GET $candidates': found},
        (api, token) => api.candidates(
          token,
          heat.id,
          source: 'tvmaze',
          query: 'heat & co',
        ),
      );
      expect(server.requests.last.url.queryParameters, {
        'source': 'tvmaze',
        'query': 'heat & co',
      });
    });

    test('choosing and forgetting an entry', () async {
      await ask(
        {'PUT /api/v1/video/shows/1/metadata_source': recorded('show_matched')},
        (api, token) => api.chooseEntry(
          token,
          lost.id,
          const VideoCandidate(source: 'tvmaze', entryId: 123, title: 'Lost'),
        ),
      );
      expect(jsonDecode(server.requests.last.body), {
        'source': 'tvmaze',
        'entry_id': 123,
      });

      await ask({
        'DELETE /api/v1/video/shows/1/metadata_source': recorded('show'),
      }, (api, token) => api.forgetEntry(token, lost.id));
      expect(server.requests.last.method, 'DELETE');
    });

    test('the titles without an entry, as items to look for', () async {
      final titles = await ask({
        'GET /api/v1/video/metadata/unmatched': [
          ...recorded('unmatched')! as List<Object?>,
          {
            'kind': 'show',
            'id': 9,
            'title': 'Home videos',
            'year': null,
            'library_id': 2,
            'left_alone': true,
          },
        ],
      }, (api, token) => api.unmatched(token));

      expect(
        [for (final one in titles) (one.item.id, one.item.kind, one.leftAlone)],
        [
          ('movies/1', MediaItemKind.movie, false),
          ('movies/2', MediaItemKind.movie, false),
          ('shows/1', MediaItemKind.show, false),
          ('shows/9', MediaItemKind.show, true),
        ],
      );
      expect((titles[0].item.title, titles[0].item.year), ('Heat', 1995));
    });

    test('the pass: none yet, one running, one that stopped', () async {
      const status = 'GET /api/v1/video/metadata/scan/status';
      final none = await ask({
        status: recorded('metadata_scan_status'),
      }, (api, token) => api.passStatus(token));
      expect((none.running, none.last, none.outcome), (null, null, null));

      const counts = {'titles': 9, 'matched': 2, 'unmatched': 1, 'failed': 3};
      final started = await ask({
        'POST /api/v1/video/metadata/scan': {
          'current': {'started_at': 1, ...counts},
          'last': null,
        },
      }, (api, token) => api.startPass(token));
      expect((started.running!.all, started.running!.done), (9, 6));

      final stopped = await ask({
        status: {
          'current': null,
          'last': {
            'started_at': 1,
            'finished_at': 2,
            'outcome': 'provider_unavailable',
            ...counts,
          },
        },
      }, (api, token) => api.passStatus(token));
      expect(stopped.outcome, OnlinePassOutcome.providerUnavailable);
      expect(stopped.last!.failed, 3);
    });

    test('the language of the details, and whether TVmaze is asked', () async {
      final now = await ask({
        'GET /api/v1/video/metadata/settings': recorded('metadata_settings'),
      }, (api, token) => api.detailsSettings(token));
      expect((now.language, now.tvmaze), ('en', false));
      expect(now.showsFrom, ['tmdb']);

      final changed = await ask(
        {
          'PUT /api/v1/video/metadata/settings': {
            'language': 'de',
            'tvmaze': true,
            'shows_from': ['tmdb', 'tvmaze'],
          },
        },
        (api, token) =>
            api.setDetailsSettings(token, language: 'de', tvmaze: true),
      );
      expect((changed.language, changed.tvmaze), ('de', true));
      expect(changed.showsFrom, ['tmdb', 'tvmaze']);
      expect(jsonDecode(server.requests.last.body), {
        'language': 'de',
        'tvmaze': true,
      });
    });

    test('an answer of another shape is a FormatException', () async {
      await expectLater(
        ask({
          'GET /api/v1/video/metadata/scan/status': {
            'current': {'albums': 1, 'matched': 0, 'unmatched': 0, 'failed': 0},
            'last': null,
          },
        }, (api, token) => api.passStatus(token)),
        throwsFormatException,
      );
      await expectLater(
        ask({
          'GET /api/v1/video/metadata/unmatched': [
            {'kind': 'season', 'id': 1},
          ],
        }, (api, token) => api.unmatched(token)),
        throwsFormatException,
      );
    });
  });

  test('a search reads what it finds of each kind', () async {
    final server = bookServer(
      (_) async => jsonAnswer({
        ...mediaFixtureMap('book_server', 'search'),
        'episodes': [recorded('next_episode')],
      }),
    );
    final session = await signedInSession(server);

    final found = await session.authorized(
      (api, token) => VideoApi(api).search('heat & co', token),
    );

    expect(found.movies.single.title, 'Heat');
    expect(found.shows, isEmpty);
    expect(found.episodes.single.id, 'episodes/2');
    expect(found.isEmpty, isFalse);
    expect(const VideoSearchResults().isEmpty, isTrue);
    expect(server.requests.single.url.queryParameters, {'query': 'heat & co'});
  });
}
