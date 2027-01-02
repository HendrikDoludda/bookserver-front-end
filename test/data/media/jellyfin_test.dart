import 'dart:convert';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/capabilities.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/jellyfin.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../support/fake_media_servers.dart';
import '../../support/fake_server.dart';
import '../../support/images.dart';
import '../../support/media_fixtures.dart';

const _app = MediaClient(
  deviceName: 'Jo\'s "Mac", upstairs',
  platform: 'macos',
);
final _address = Uri.parse('https://media.example.net:8920');

/// The record's header that carries the sign-in, by dialect.
String _signInHeader(JellyfinDialect dialect) => switch (dialect) {
  JellyfinDialect.jellyfin => 'authorization',
  JellyfinDialect.emby => 'x-emby-token',
};

void main() {
  group('signing in', () {
    for (final dialect in JellyfinDialect.values) {
      final server = dialect.name;

      test(
        '$server: asks who answers, then signs in with the app named and no token, and keeps '
        'what the server answers',
        () async {
          final fake = FakeServer(
            (request) async => switch (request.url.path) {
              '/System/Info/Public' => jsonAnswer(
                mediaFixture(server, 'system_info_public'),
              ),
              _ => jsonAnswer(mediaFixture(server, 'authenticate')),
            },
          );

          final record = await JellyfinSignIn(
            fake.client,
            _app,
          ).signIn(address: _address, username: 'jo', password: 'secret');

          final [info, signIn] = fake.requests;
          expect(info.url, _address.replace(path: '/System/Info/Public'));
          expect(info.headers['accept'], 'application/json');
          expect(signIn.method, 'POST');
          expect(signIn.url.path, '${dialect.prefix}/Users/AuthenticateByName');
          expect(jsonDecode(signIn.body), {'Username': 'jo', 'Pw': 'secret'});
          final named = switch (dialect) {
            JellyfinDialect.jellyfin => signIn.headers['authorization']!,
            JellyfinDialect.emby => signIn.headers['x-emby-authorization']!,
          };
          expect(
            named,
            '${dialect == JellyfinDialect.jellyfin ? 'MediaBrowser' : 'Emby'} '
            'Client="Bookserver", Device="Jo\'s%20%22Mac%22%2C%20upstairs", '
            'DeviceId="${record.deviceId}", Version="1.0.0"',
          );
          expect(named, isNot(contains('Token')));
          expect(signIn.headers.containsKey('x-emby-token'), isFalse);
          expect(record.deviceId, matches(RegExp(r'^[0-9a-f]{32}$')));
          expect(record.id, matches(RegExp(r'^[0-9a-f]{32}$')));
          expect(record.id, isNot(record.deviceId));
          final auth = mediaFixtureMap(server, 'authenticate');
          expect(record.kind, dialect.kind);
          expect(record.name, 'Living room');
          expect(record.serverId, auth['ServerId']);
          expect(record.userId, (auth['User']! as Map)['Id']);
          expect(record.token, 'token-1');
          expect(record.addresses, [_address]);
          expect(record.accountToken, isNull);
        },
      );

      test(
        '$server: a wrong password is refused as such, not as a signed-out record',
        () async {
          final fake = FakeServer(
            (request) async => switch (request.url.path) {
              '/System/Info/Public' => jsonAnswer(
                mediaFixture(server, 'system_info_public'),
              ),
              _ => http.Response('Invalid username or password.', 401),
            },
          );

          await expectLater(
            JellyfinSignIn(
              fake.client,
              _app,
            ).signIn(address: _address, username: 'jo', password: 'wrong'),
            throwsA(isA<MediaServerCredentialsRefused>()),
          );
        },
      );

      test(
        '$server: signing in again keeps the record\'s ids, and the password goes to no other '
        'server',
        () async {
          final again = mediaRecord(
            'a',
            kind: dialect.kind,
            token: null,
            serverId:
                mediaFixtureMap(server, 'system_info_public')['Id']! as String,
          );
          final fake = FakeServer(
            (request) async => switch (request.url.path) {
              '/System/Info/Public' => jsonAnswer(
                mediaFixture(server, 'system_info_public'),
              ),
              _ => jsonAnswer(mediaFixture(server, 'authenticate')),
            },
          );
          final signIn = JellyfinSignIn(fake.client, _app);

          final record = await signIn.signIn(
            address: _address,
            username: 'jo',
            password: 'secret',
            again: again,
          );

          expect(record.id, again.id);
          expect(record.deviceId, again.deviceId);
          expect(record.token, 'token-1');

          fake.requests.clear();
          await expectLater(
            signIn.signIn(
              address: _address,
              username: 'jo',
              password: 'secret',
              again: mediaRecord(
                'a',
                kind: dialect.kind,
                serverId: 'another-server',
              ),
            ),
            throwsA(isA<NotThatMediaServer>()),
          );
          expect(fake.requests.map((request) => request.url.path), [
            '/System/Info/Public',
          ]);
        },
      );
    }

    test('a server older than Jellyfin 10.10 or Emby 4.8 is refused before the password is sent', () async {
      for (final (server, version, refused) in [
        ('jellyfin', '10.9.11', true),
        ('jellyfin', '10.10.0', false),
        ('jellyfin', '12.4.0', false),
        ('emby', '4.7.14.0', true),
        ('emby', '4.8.0.80', false),
      ]) {
        final info = mediaFixtureMap(server, 'system_info_public')
          ..['Version'] = version;
        final fake = FakeServer(
          (request) async => switch (request.url.path) {
            '/System/Info/Public' => jsonAnswer(info),
            _ => jsonAnswer(mediaFixture(server, 'authenticate')),
          },
        );

        final signingIn = JellyfinSignIn(
          fake.client,
          _app,
        ).signIn(address: _address, username: 'jo', password: 'secret');

        if (refused) {
          await expectLater(
            signingIn,
            throwsA(
              isA<MediaServerTooOld>().having(
                (error) => error.version,
                'version',
                version,
              ),
            ),
          );
          expect(fake.requests, hasLength(1), reason: version);
        } else {
          await signingIn;
        }
      }
    });

    test('anything but Jellyfin or Emby at the address is refused before the password is sent', () async {
      final jellyfin = mediaFixtureMap('jellyfin', 'system_info_public');
      for (final answer in [
        http.Response('Not found', 404),
        http.Response(
          '<html>Router login</html>',
          200,
          headers: {'content-type': 'text/html'},
        ),
        jsonAnswer({'ServerName': 'x', 'Version': '12.4.0'}),
        jsonAnswer({...jellyfin, 'ProductName': 'Something Else'}),
        jsonAnswer({...jellyfin, 'Id': ''}),
      ]) {
        final fake = FakeServer((_) async => answer);

        await expectLater(
          JellyfinSignIn(
            fake.client,
            _app,
          ).signIn(address: _address, username: 'jo', password: 'secret'),
          throwsA(isA<NotThatMediaServer>()),
          reason: answer.body,
        );
        expect(fake.requests, hasLength(1));
      }
    });

    test('a sign-in answer for another server is not kept', () async {
      final auth = mediaFixtureMap('jellyfin', 'authenticate')
        ..['ServerId'] = 'another-server';
      final fake = FakeServer(
        (request) async => switch (request.url.path) {
          '/System/Info/Public' => jsonAnswer(
            mediaFixture('jellyfin', 'system_info_public'),
          ),
          _ => jsonAnswer(auth),
        },
      );

      await expectLater(
        JellyfinSignIn(
          fake.client,
          _app,
        ).signIn(address: _address, username: 'jo', password: 'secret'),
        throwsFormatException,
      );
    });
  });

  for (final dialect in JellyfinDialect.values) {
    final server = dialect.name;
    final record = mediaRecord('a', kind: dialect.kind);
    final emby = dialect == JellyfinDialect.emby;

    /// The adapter over a fake server, which answers [answer] — and keeps every request.
    (JellyfinServer, FakeServer) adapter(
      Future<http.Response> Function(http.Request request) answer,
    ) {
      final fake = FakeServer(answer);
      return (JellyfinServer(record, fake.client, _app), fake);
    }

    group(server, () {
      test('every request names the app and carries the sign-in in a header, never in its '
          'address', () async {
        final (media, fake) = adapter(
          (_) async => jsonAnswer(mediaFixture(server, 'user_views')),
        );

        await media.libraries();

        final request = fake.requests.single;
        expect(request.headers['accept'], 'application/json');
        expect(request.followRedirects, isFalse);
        expect(request.url.toString(), isNot(contains('token-1')));
        if (emby) {
          expect(request.headers['x-emby-token'], 'token-1');
          expect(
            request.headers['x-emby-authorization'],
            'Emby UserId="user-a", Client="Bookserver", '
            'Device="Jo\'s%20%22Mac%22%2C%20upstairs", DeviceId="device-a", Version="1.0.0"',
          );
        } else {
          expect(
            request.headers['authorization'],
            'MediaBrowser Client="Bookserver", Device="Jo\'s%20%22Mac%22%2C%20upstairs", '
            'DeviceId="device-a", Version="1.0.0", Token="token-1"',
          );
        }
      });

      test('a sign-in the server no longer takes is told apart from other failures', () async {
        final (refused, _) = adapter((_) async => http.Response('', 401));
        await expectLater(
          refused.libraries(),
          throwsA(isA<MediaServerSignedOut>()),
        );

        final (failing, _) = adapter((_) async => http.Response('', 500));
        await expectLater(failing.libraries(), throwsFormatException);

        final (down, _) = adapter((_) async => http.Response('', 503));
        await expectLater(
          down.libraries(),
          throwsA(isA<ConnectionException>()),
        );

        final fake = FakeServer(
          (_) async => jsonAnswer(mediaFixture(server, 'user_views')),
        );
        final signedOut = JellyfinServer(
          mediaRecord('a', kind: dialect.kind, token: null),
          fake.client,
          _app,
        );
        await expectLater(
          signedOut.libraries(),
          throwsA(isA<MediaServerSignedOut>()),
        );
        expect(fake.requests, isEmpty);
      });

      test("the libraries are the user's movies and shows", () async {
        final (media, fake) = adapter(
          (_) async => jsonAnswer(mediaFixture(server, 'user_views')),
        );

        final libraries = await media.libraries();

        final url = fake.requests.single.url;
        if (emby) {
          expect(url.path, '/emby/Users/user-a/Views');
          expect(url.queryParameters, isEmpty);
        } else {
          expect(url.path, '/UserViews');
          expect(url.queryParameters, {'userId': 'user-a'});
        }
        expect(
          [for (final library in libraries) (library.name, library.kind)],
          [
            ('Movies', MediaLibraryKind.movies),
            ('Shows', MediaLibraryKind.shows),
          ],
        );
        expect(
          libraries.first.image,
          emby ? null : '/Items/f137a2dd21bbc1b99aa5c0f6bf02a805/Images/Primary?tag=771434274ca502de8734226c199376be',
        );
      });

      test("a library's items come by name, 200 at a time until the server's count", () async {
        final movies = mediaFixtureMap(server, 'items_movies');
        final first = (movies['Items']! as List).first;
        final (media, fake) = adapter((request) async {
          final start = int.parse(
            request.url.queryParameters[emby ? 'StartIndex' : 'startIndex']!,
          );
          return jsonAnswer({
            'Items': start < 450
                ? List.filled(start == 400 ? 50 : 200, first)
                : [],
            'TotalRecordCount': 450,
            'StartIndex': start,
          });
        });

        final items = await media.items(
          const MediaLibrary(
            id: 'lib-1',
            name: 'Movies',
            kind: MediaLibraryKind.movies,
          ),
        );

        expect(items, hasLength(450));
        final starts = [
          for (final request in fake.requests)
            request.url.queryParameters[emby ? 'StartIndex' : 'startIndex'],
        ];
        expect(starts, ['0', '200', '400']);
        final query = fake.requests.first.url.queryParameters;
        expect(
          fake.requests.first.url.path,
          emby ? '/emby/Users/user-a/Items' : '/Items',
        );
        expect(query, {
          if (!emby) 'userId': 'user-a',
          if (emby) ...{
            'ParentId': 'lib-1',
            'IncludeItemTypes': 'Movie',
            'Recursive': 'true',
            'SortBy': 'SortName',
            'SortOrder': 'Ascending',
            'StartIndex': '0',
            'Limit': '200',
            'Fields': 'ProductionYear,RunTimeTicks,RecursiveItemCount,SortName',
            'EnableImageTypes': 'Primary',
            'ImageTypeLimit': '1',
            'EnableUserData': 'true',
          } else ...{
            'parentId': 'lib-1',
            'includeItemTypes': 'Movie',
            'recursive': 'true',
            'sortBy': 'SortName',
            'sortOrder': 'Ascending',
            'startIndex': '0',
            'limit': '200',
            'fields': 'ProductionYear,RunTimeTicks,RecursiveItemCount,SortName',
            'enableImageTypes': 'Primary',
            'imageTypeLimit': '1',
            'enableUserData': 'true',
          },
        });
      });

      test(
        'a listing goes to the server as its sort — ties by the name — its direction, its '
        'played filter and its genre; each item keeps the name it sorts by',
        () async {
          final (media, fake) = adapter(
            (_) async =>
                jsonAnswer(mediaFixture(server, 'items_sorted_filtered')),
          );
          const classics = MediaLibrary(
            id: 'lib-3',
            name: 'Classics',
            kind: MediaLibraryKind.movies,
          );
          String? named(Map<String, String> query, String name) =>
              query[emby ? name[0].toUpperCase() + name.substring(1) : name];

          final [movie] = await media.items(
            classics,
            listing: const MediaListing(
              order: MediaOrder.year,
              descending: true,
              watched: WatchedFilter.unwatched,
              genre: MediaGenre(id: 'genre-9', name: 'Horror'),
            ),
          );

          final query = fake.requests.last.url.queryParameters;
          expect(named(query, 'sortBy'), 'ProductionYear,SortName');
          expect(named(query, 'sortOrder'), 'Descending');
          expect(named(query, 'filters'), 'IsUnplayed');
          expect(named(query, 'genreIds'), 'genre-9');
          expect(movie.title, 'Night of the Living Dead');
          expect(movie.year, 1968);
          expect(
            movie.sortTitle,
            emby ? 'Night of the Living Dead' : 'night of living dead',
          );

          for (final (listing, sortBy, order, filters) in [
            (const MediaListing(), 'SortName', 'Ascending', null),
            (
              const MediaListing(order: MediaOrder.added, descending: true),
              'DateCreated,SortName',
              'Descending',
              null,
            ),
            (
              const MediaListing(
                order: MediaOrder.rating,
                watched: WatchedFilter.watched,
              ),
              'CommunityRating,SortName',
              'Ascending',
              'IsPlayed',
            ),
          ]) {
            await media.items(classics, listing: listing);
            final query = fake.requests.last.url.queryParameters;
            expect(named(query, 'sortBy'), sortBy);
            expect(named(query, 'sortOrder'), order);
            expect(named(query, 'filters'), filters);
            expect(named(query, 'genreIds'), isNull);
          }

          await media.items(
            const MediaLibrary(
              id: 'lib-3',
              name: 'Classics',
              kind: MediaLibraryKind.shows,
            ),
            listing: const MediaListing(
              order: MediaOrder.latestEpisode,
              descending: true,
            ),
          );
          final shows = fake.requests.last.url.queryParameters;
          expect(named(shows, 'includeItemTypes'), 'Series');
          expect(named(shows, 'sortBy'), 'DateLastContentAdded,SortName');
          expect(named(shows, 'sortOrder'), 'Descending');
        },
      );

      test(
        "a library's genres come by name, with the ids a listing asks by",
        () async {
          final (media, fake) = adapter(
            (_) async => jsonAnswer(mediaFixture(server, 'genres')),
          );

          final values = await media.filterValues(
            const MediaLibrary(
              id: 'lib-3',
              name: 'Classics',
              kind: MediaLibraryKind.movies,
            ),
          );

          final request = fake.requests.single;
          expect(request.url.path, emby ? '/emby/Genres' : '/Genres');
          expect(
            request.url.queryParameters,
            emby
                ? {'ParentId': 'lib-3', 'UserId': 'user-a'}
                : {'parentId': 'lib-3', 'userId': 'user-a'},
          );
          expect(
            [for (final genre in values.genres) genre.name],
            ['Horror', 'Science Fiction'],
          );
          expect(values.genres.map((genre) => genre.id).toSet(), hasLength(2));
          expect(
            [
              ...values.decades,
              ...values.resolutions,
              ...values.audioLanguages,
              if (values.hdr) 'HDR',
            ],
            isEmpty,
            reason: 'it lists by none of these',
          );
        },
      );

      test('a library has no collections, and a collection no items, without a request', () async {
        final (media, fake) = adapter(
          (_) async => jsonAnswer(mediaFixture(server, 'genres')),
        );

        expect(
          await media.collections(
            const MediaLibrary(
              id: 'lib-3',
              name: 'Classics',
              kind: MediaLibraryKind.movies,
            ),
          ),
          isEmpty,
        );
        expect(
          await media.collectionItems(
            const MediaCollection(id: 'box-1', title: 'Box set'),
          ),
          isEmpty,
        );
        expect(fake.requests, isEmpty);
      });

      test('a movie shows its title, year, length, place and poster', () async {
        final (media, _) = adapter(
          (_) async => jsonAnswer(mediaFixture(server, 'items_movies')),
        );

        final [movie, other] = await media.items(
          const MediaLibrary(
            id: 'lib-1',
            name: 'Movies',
            kind: MediaLibraryKind.movies,
          ),
        );

        expect(movie.kind, MediaItemKind.movie);
        expect(movie.title, emby ? 'Morning Light' : 'Morning Light (2001)');
        expect(movie.year, 2001);
        expect(movie.length, const Duration(minutes: 6, microseconds: 23000));
        expect(movie.position, const Duration(seconds: 80));
        expect(movie.played, isFalse);
        expect(movie.progress, closeTo(80 / 360.023, 0.0001));
        expect(
          movie.image,
          emby ? isNull : startsWith('/Items/${movie.id}/Images/Primary?tag='),
        );
        expect(other.position, isNull, reason: 'no place, not a place at 0');
        expect(other.progress, isNull);
      });

      test("a show counts its episodes, and its seasons and episodes come from the show's routes", () async {
        final (media, fake) = adapter(
          (request) async => switch (request.url.path) {
            final path when path.endsWith('/Seasons') => jsonAnswer(
              mediaFixture(server, 'seasons'),
            ),
            final path when path.endsWith('/Episodes') => jsonAnswer(
              mediaFixture(server, 'episodes'),
            ),
            _ => jsonAnswer(mediaFixture(server, 'items_shows')),
          },
        );

        final [show] = await media.items(
          const MediaLibrary(
            id: 'lib-2',
            name: 'Shows',
            kind: MediaLibraryKind.shows,
          ),
        );
        final seasons = await media.seasons(show);
        final episodes = await media.episodes(seasons.first);

        expect(
          fake.requests.first.url.queryParameters[emby
              ? 'IncludeItemTypes'
              : 'includeItemTypes'],
          'Series',
        );
        expect(
          (show.kind, show.title, show.episodes, show.watched),
          (MediaItemKind.show, 'Harbour Lights', 3, 0),
        );
        expect(
          [
            for (final season in seasons)
              (season.title, season.number, season.showId, season.episodes),
          ],
          [('Season 1', 1, show.id, 2), ('Season 2', 2, show.id, 1)],
        );
        expect(
          fake.requests[1].url.path,
          '${dialect.prefix}/Shows/${show.id}/Seasons',
        );
        final episodesAsked = fake.requests[2].url;
        expect(
          episodesAsked.path,
          '${dialect.prefix}/Shows/${show.id}/Episodes',
        );
        expect(
          episodesAsked.queryParameters[emby ? 'SeasonId' : 'seasonId'],
          seasons.first.id,
        );
        expect(
          episodesAsked.queryParameters[emby ? 'UserId' : 'userId'],
          'user-a',
        );
        expect(
          [
            for (final episode in episodes)
              (
                episode.kind,
                episode.title,
                episode.season,
                episode.number,
                episode.showTitle,
              ),
          ],
          [
            (
              MediaItemKind.episode,
              'Harbour Lights S01E01',
              1,
              1,
              'Harbour Lights',
            ),
            (
              MediaItemKind.episode,
              'Harbour Lights S01E02',
              1,
              2,
              'Harbour Lights',
            ),
          ],
        );
        expect(
          episodes.first.length,
          const Duration(seconds: 45, microseconds: 23000),
        );
      });

      test('an item of a kind the app shows nothing of is left out', () async {
        final movies = mediaFixtureMap(server, 'items_movies');
        final items = [...(movies['Items']! as List)];
        items.add({...(items.first as Map<String, Object?>), 'Type': 'BoxSet'});
        final (media, _) = adapter(
          (_) async => jsonAnswer({...movies, 'Items': items}),
        );

        expect(
          await media.items(
            const MediaLibrary(
              id: 'l',
              name: 'M',
              kind: MediaLibraryKind.movies,
            ),
          ),
          hasLength(2),
        );
      });

      test(
        "an item's details have its place as the server holds it now",
        () async {
          final (media, fake) = adapter(
            (request) async => request.url.path.contains('/MediaSegments/')
                ? jsonAnswer(mediaFixture('jellyfin', 'media_segments'))
                : jsonAnswer(mediaFixture(server, 'item_movie')),
          );
          final movie = MediaItem(
            id: mediaFixtureMap(server, 'item_movie')['Id']! as String,
            kind: MediaItemKind.movie,
            title: 'Morning Light',
          );

          final details = await media.details(movie);

          expect(
            fake.requests.first.url.path,
            emby
                ? '/emby/Users/user-a/Items/${movie.id}'
                : '/Items/${movie.id}',
          );
          expect(details.item.position, const Duration(seconds: 80));
          expect(details.summary, isNull);
          expect(details.segments, isEmpty);
        },
      );

      test(
        "a show's details come with one request, without parts to skip",
        () async {
          final (media, fake) = adapter(
            (_) async => jsonAnswer(mediaFixture(server, 'item_show')),
          );
          final show = MediaItem(
            id: mediaFixtureMap(server, 'item_show')['Id']! as String,
            kind: MediaItemKind.show,
            title: 'The Beverly Hillbillies',
          );

          final details = await media.details(show);

          expect(fake.requests, hasLength(1));
          expect(
            fake.requests.single.url.path,
            emby ? '/emby/Users/user-a/Items/${show.id}' : '/Items/${show.id}',
          );
          expect(details.item.kind, MediaItemKind.show);
          expect(details.item.title, 'The Beverly Hillbillies');
          expect(details.item.year, 1962);
          expect(details.summary, 'Overview 2.');
          expect(details.segments, isEmpty);
          expect(details.premiered, DateTime.utc(1962, 9, 26));
          expect((details.status, details.endYear), (ShowStatus.ended, 1971));
          expect(details.contentRating, 'TV-G');
          expect(details.genres, ['Comedy', 'Family']);
          expect(details.studios.first, 'CBS');
          expect(details.chapters, isEmpty);
          expect(details.file, isNull);
          expect(
            [for (final person in details.people.take(2)) person.kind],
            [PersonKind.actor, PersonKind.actor],
          );
          if (!emby) {
            // Jellyfin lists a show's creator with an empty role.
            final creator = details.people.last;
            expect(
              (creator.name, creator.kind, creator.role),
              ('Person 17', PersonKind.other, null),
            );
          }
        },
      );

      /// [answer]'s details, as the adapter reads them for an item of [kind].
      Future<MediaDetails> detailsOf(
        Map<String, Object?> answer, {
        MediaItemKind kind = MediaItemKind.movie,
      }) {
        final (media, _) = adapter(
          (request) async => request.url.path.contains('/MediaSegments/')
              ? jsonAnswer({'Items': <Object?>[], 'TotalRecordCount': 0})
              : jsonAnswer(answer),
        );
        return media.details(
          MediaItem(id: answer['Id']! as String, kind: kind, title: 'T'),
        );
      }

      test(
        "a running show has no end year, whatever end date it holds",
        () async {
          final details = await detailsOf(
            mediaFixtureMap(server, 'item_show')..['Status'] = 'Continuing',
            kind: MediaItemKind.show,
          );

          expect((details.status, details.endYear), (ShowStatus.running, null));
        },
      );

      test("a movie's details carry its metadata, people with their portraits, chapters with "
          'their pictures, and its file', () async {
        final answer = mediaFixtureMap(server, 'item_movie_classic');
        final id = answer['Id']! as String;
        final prefix = emby ? '/emby' : '';

        final details = await detailsOf(answer);

        expect(details.tagline, 'Tagline 1.');
        expect(details.genres, ['Horror', 'Science Fiction']);
        expect(details.studios, ['Image Ten']);
        expect(details.contentRating, 'NR');
        expect(
          [
            for (final rating in details.ratings)
              (rating.kind, rating.score, rating.source),
          ],
          [
            (RatingKind.critic, 9.5, RatingSource.rottenTomatoes),
            (RatingKind.audience, emby ? 7.8 : 7.602, null),
          ],
        );
        expect(details.premiered, DateTime.utc(1968, 10, 4));
        expect((details.status, details.endYear), (null, null));

        final first = (answer['People']! as List).first as Map;
        expect(details.people, hasLength((answer['People']! as List).length));
        expect(
          [
            for (final person in details.people.take(2))
              (person.name, person.kind, person.role),
          ],
          [
            ('Person 1', PersonKind.actor, 'Role 1'),
            ('Person 2', PersonKind.actor, 'Role 2'),
          ],
        );
        expect(
          details.people.first.image,
          '$prefix/Items/${first['Id']}/Images/Primary'
          '?tag=${first['PrimaryImageTag']}',
        );
        expect(
          [
            for (final person in details.people.skip(6))
              (person.name, person.kind, person.role),
          ],
          emby
              ? [
                  ('Person 7', PersonKind.writer, 'Screenplay'),
                  ('Person 8', PersonKind.writer, 'Screenplay'),
                  ('Person 9', PersonKind.producer, 'Producer'),
                  ('Person 7', PersonKind.director, 'Director'),
                  ('Person 4', PersonKind.producer, 'Producer'),
                ]
              : [
                  ('Person 7', PersonKind.director, 'Director'),
                  ('Person 7', PersonKind.writer, 'Screenplay'),
                  ('Person 8', PersonKind.writer, 'Screenplay'),
                  ('Person 9', PersonKind.producer, 'Producer'),
                  ('Person 4', PersonKind.producer, 'Producer'),
                ],
        );
        // The server has no portrait of them.
        expect(
          details.people
              .firstWhere((person) => person.name == 'Person 8')
              .image,
          isNull,
        );

        expect(
          [
            for (final chapter in details.chapters)
              (chapter.title, chapter.start),
          ],
          [
            ('The Cemetery', Duration.zero),
            ('The Farmhouse', const Duration(seconds: 100)),
            ('Dawn', const Duration(seconds: 200)),
          ],
        );
        final lastChapter = (answer['Chapters']! as List).last as Map;
        expect(
          details.chapters.last.image,
          '$prefix/Items/$id/Images/Chapter/2?tag=${lastChapter['ImageTag']}',
        );

        final file = details.file!;
        expect(
          (file.container, file.videoCodec, file.width, file.height, file.hdr),
          ('mkv', 'h264', 1280, 720, null),
        );
        expect(
          (file.bitrate, file.audioCodec, file.channels),
          (794837, 'aac', 2),
        );
        expect(file.audioLanguages, ['eng', 'deu']);
      });

      test(
        'people of other kinds keep a kind, a nameless one is left out, an empty role is '
        "none, and a chapter without a name or picture has neither",
        () async {
          final answer = mediaFixtureMap(server, 'item_episode')
            ..['People'] = [
              {'Name': 'Guest', 'Type': 'GuestStar', 'Role': 'Visitor'},
              {'Name': 'Composer', 'Type': 'Composer', 'Role': ''},
              {'Name': '  ', 'Type': 'Actor', 'Role': 'Nobody'},
              {'Type': 'Actor'},
            ]
            ..['Chapters'] = [
              {'StartPositionTicks': 0},
              {'Name': ' ', 'StartPositionTicks': 600000000},
            ];

          final details = await detailsOf(answer, kind: MediaItemKind.episode);

          expect(
            [
              for (final person in details.people)
                (person.name, person.kind, person.role, person.image),
            ],
            [
              ('Guest', PersonKind.guestStar, 'Visitor', null),
              ('Composer', PersonKind.other, null, null),
            ],
          );
          expect(
            [
              for (final chapter in details.chapters)
                (chapter.title, chapter.start, chapter.image),
            ],
            [
              (null, Duration.zero, null),
              (null, const Duration(minutes: 1), null),
            ],
          );
          expect(details.file!.audioLanguages, ['eng']);
        },
      );

      test("a file's high dynamic range has the name the server gives it, plain HDR when it "
          'knows no more', () async {
        final cases = <(Map<String, Object?>, String?)>[
          ({'VideoRange': 'SDR', 'VideoRangeType': 'SDR'}, null),
          ({'VideoRange': 'HDR', 'VideoRangeType': 'HDR10'}, 'HDR10'),
          ({'VideoRange': 'HDR', 'VideoRangeType': 'HDR10Plus'}, 'HDR10+'),
          ({'VideoRange': 'HDR', 'VideoRangeType': 'HLG'}, 'HLG'),
          ({'VideoRange': 'HDR', 'VideoRangeType': 'DOVI'}, 'Dolby Vision'),
          (
            {'VideoRange': 'HDR', 'VideoRangeType': 'DOVIWithHDR10'},
            'Dolby Vision',
          ),
          ({'VideoRange': 'HDR', 'VideoRangeType': 'DOVIInvalid'}, 'HDR'),
          ({'VideoRange': 'SDR', 'ExtendedVideoType': 'None'}, null),
          ({'VideoRange': 'HDR 10', 'ExtendedVideoType': 'Hdr10'}, 'HDR10'),
          ({'VideoRange': 'HDR', 'ExtendedVideoType': 'Hdr10Plus'}, 'HDR10+'),
          ({'VideoRange': 'HLG', 'ExtendedVideoType': 'HyperLogGamma'}, 'HLG'),
          (
            {'VideoRange': 'HDR', 'ExtendedVideoType': 'DolbyVision'},
            'Dolby Vision',
          ),
          ({'VideoRange': 'HDR', 'ExtendedVideoType': 'None'}, 'HDR'),
          ({'VideoRange': 'HDR 10', 'ExtendedVideoType': 'None'}, 'HDR'),
          ({'VideoRange': 'Unknown', 'VideoRangeType': 'Unknown'}, null),
        ];
        for (final (range, name) in cases) {
          final answer = mediaFixtureMap(server, 'item_movie_classic');
          final source = (answer['MediaSources']! as List).first as Map;
          ((source['MediaStreams']! as List).first as Map)
            ..remove('VideoRange')
            ..remove('VideoRangeType')
            ..remove('ExtendedVideoType')
            ..addAll(range);

          expect((await detailsOf(answer)).file!.hdr, name, reason: '$range');
        }
      });

      test(
        "a file's audio is the server's default track, else the one marked default, else the "
        'first; its languages come once each, an undetermined one left out',
        () async {
          Future<MediaFile> fileWith(
            void Function(Map source, List streams) change,
          ) async {
            final answer = mediaFixtureMap(server, 'item_movie_classic');
            final source = (answer['MediaSources']! as List).first as Map;
            change(source, source['MediaStreams']! as List);
            return (await detailsOf(answer)).file!;
          }

          var file = await fileWith((source, _) {
            source['DefaultAudioStreamIndex'] = 2;
          });
          expect((file.audioCodec, file.channels), ('ac3', 6));

          file = await fileWith((source, streams) {
            source.remove('DefaultAudioStreamIndex');
            (streams[1] as Map)['IsDefault'] = false;
            (streams[2] as Map)['IsDefault'] = true;
          });
          expect((file.audioCodec, file.channels), ('ac3', 6));

          file = await fileWith((source, streams) {
            source.remove('DefaultAudioStreamIndex');
            (streams[1] as Map)['IsDefault'] = false;
            streams.addAll([
              {'Index': 6, 'Type': 'Audio', 'Codec': 'aac', 'Language': 'eng'},
              {'Index': 7, 'Type': 'Audio', 'Codec': 'aac', 'Language': 'und'},
            ]);
          });
          expect((file.audioCodec, file.channels), ('aac', 2));
          expect(file.audioLanguages, ['eng', 'deu']);
        },
      );

      String userKey() => emby ? 'UserId' : 'userId';
      final show = MediaItem(
        id: mediaFixtureMap(server, 'item_show')['Id']! as String,
        kind: MediaItemKind.show,
        title: 'The Beverly Hillbillies',
      );

      test("a show's episodes come all at once, season by season, from the show's own "
          'route', () async {
        final (media, fake) = adapter(
          (_) async => jsonAnswer(mediaFixture(server, 'all_episodes')),
        );

        final episodes = await media.allEpisodes(show);

        expect(
          [for (final e in episodes) (e.season, e.number, e.title, e.kind)],
          [
            (1, 1, 'The Clampetts Strike Oil', MediaItemKind.episode),
            (1, 2, 'Getting Settled', MediaItemKind.episode),
            (2, 1, 'Jed Gets the Misery', MediaItemKind.episode),
          ],
        );
        final request = fake.requests.single;
        expect(request.url.path, '${dialect.prefix}/Shows/${show.id}/Episodes');
        expect(request.url.queryParameters[userKey()], 'user-a');
        expect(
          request.url.queryParameters.keys.map((key) => key.toLowerCase()),
          isNot(contains('seasonid')),
        );
      });

      test("a show's next episode is the server's; a show the server names none for has "
          'none', () async {
        var answer = mediaFixture(server, 'next_up');
        final (media, fake) = adapter((_) async => jsonAnswer(answer));

        final next = await media.nextUp(show);

        expect(
          (next?.season, next?.number, next?.title),
          (1, 2, 'Getting Settled'),
        );
        final query = fake.requests.single.url.queryParameters;
        expect(fake.requests.single.url.path, '${dialect.prefix}/Shows/NextUp');
        expect(query[userKey()], 'user-a');
        expect(query[emby ? 'SeriesId' : 'seriesId'], show.id);
        expect(query[emby ? 'Limit' : 'limit'], '1');

        // Recorded before any episode was watched: Jellyfin names the first, Emby none.
        answer = mediaFixture(server, 'next_up_unstarted');
        final unstarted = await media.nextUp(show);
        expect(unstarted?.title, emby ? isNull : 'The Clampetts Strike Oil');
      });

      test('Continue watching is Resume, then Next up, at most 20 of each, an item in both once', () async {
        final (media, fake) = adapter(
          (request) async => jsonAnswer(
            mediaFixture(
              server,
              request.url.path.endsWith('/NextUp') ? 'next_up_all' : 'resume',
            ),
          ),
        );

        final items = await media.continueWatching();

        // Emby's Resume holds the episode next up, and its Next up without a show is empty.
        expect(
          [for (final item in items) (item.kind, item.title)],
          [
            (MediaItemKind.movie, 'Night of the Living Dead'),
            if (emby) (MediaItemKind.episode, 'Getting Settled'),
            (
              MediaItemKind.movie,
              emby ? 'Morning Light' : 'Morning Light (2001)',
            ),
            if (!emby) (MediaItemKind.episode, 'Getting Settled'),
          ],
        );
        expect(items.first.position, const Duration(minutes: 2));
        final [resume, nextUp] = fake.requests;
        expect(
          resume.url.path,
          emby ? '/emby/Users/user-a/Items/Resume' : '/UserItems/Resume',
        );
        expect(resume.url.queryParameters, {
          if (!emby) 'userId': 'user-a',
          emby ? 'EnableUserData' : 'enableUserData': 'true',
          emby ? 'Fields' : 'fields': 'RunTimeTicks',
          emby ? 'Limit' : 'limit': '20',
          emby ? 'MediaTypes' : 'mediaTypes': 'Video',
        });
        expect(nextUp.url.path, '${dialect.prefix}/Shows/NextUp');
        expect(nextUp.url.queryParameters[userKey()], 'user-a');
        expect(nextUp.url.queryParameters[emby ? 'Limit' : 'limit'], '20');

        final (twice, _) = adapter(
          (_) async => jsonAnswer(mediaFixture(server, 'resume')),
        );
        final once = await twice.continueWatching();
        expect(once.map((item) => item.id).toSet(), hasLength(once.length));
        expect(once, hasLength(emby ? 3 : 2));
      });

      test("an item's wide picture is its thumb, else its first backdrop, else none", () async {
        final answer = mediaFixtureMap(server, 'resume');
        final (media, _) = adapter((request) async {
          final nextUp = request.url.path.endsWith('/NextUp');
          return jsonAnswer(nextUp ? {'Items': <Object?>[]} : answer);
        });
        final first = (answer['Items']! as List).first as Map<String, Object?>;
        final id = first['Id']! as String;

        final thumb = (await media.continueWatching()).first.backdrop;
        expect(
          thumb,
          '${dialect.prefix}/Items/$id/Images/Thumb?tag='
          '${(first['ImageTags']! as Map)['Thumb']}',
        );

        (first['ImageTags']! as Map).remove('Thumb');
        final backdrop = (await media.continueWatching()).first.backdrop;
        expect(
          backdrop,
          '${dialect.prefix}/Items/$id/Images/Backdrop?tag='
          '${Uri.encodeQueryComponent((first['BackdropImageTags']! as List).first as String)}',
        );

        first['BackdropImageTags'] = <Object?>[];
        expect((await media.continueWatching()).first.backdrop, isNull);
      });

      test("marking watched adds to the user's played items, and unmarking takes it out", () async {
        final (media, fake) = adapter(
          (request) async => jsonAnswer(
            mediaFixture(
              server,
              request.method == 'POST' ? 'played' : 'unplayed',
            ),
          ),
        );
        const episode = MediaItem(
          id: 'e1',
          kind: MediaItemKind.episode,
          title: 'E',
        );

        await media.setPlayed(episode, played: true);
        await media.setPlayed(show, played: false);

        final [played, unplayed] = fake.requests;
        expect(played.method, 'POST');
        expect(unplayed.method, 'DELETE');
        if (emby) {
          expect(played.url.path, '/emby/Users/user-a/PlayedItems/e1');
          expect(jsonDecode(played.body), <String, Object?>{});
          expect(
            unplayed.url.path,
            '/emby/Users/user-a/PlayedItems/${show.id}',
          );
        } else {
          expect(played.url.path, '/UserPlayedItems/e1');
          expect(played.url.queryParameters, {'userId': 'user-a'});
          expect(played.body, isEmpty);
          expect(unplayed.url.path, '/UserPlayedItems/${show.id}');
        }
        expect(unplayed.body, isEmpty);
      });

      if (emby) {
        test("Emby's intro and credits markers become the parts to skip, the credits running to the end", () async {
          final item = mediaFixtureMap(server, 'item_movie')
            ..['Overview'] = '  A morning.  '
            ..['Chapters'] = [
              {
                'ChapterIndex': 0,
                'MarkerType': 'Chapter',
                'Name': 'Chapter 1',
                'StartPositionTicks': 0,
              },
              {
                'ChapterIndex': 1,
                'MarkerType': 'IntroStart',
                'Name': 'Intro',
                'StartPositionTicks': 100000000,
              },
              {
                'ChapterIndex': 2,
                'MarkerType': 'IntroEnd',
                'Name': 'Intro end',
                'StartPositionTicks': 400000000,
              },
              {
                'ChapterIndex': 3,
                'MarkerType': 'CreditsStart',
                'Name': 'Credits',
                'StartPositionTicks': 3300000000,
              },
              {
                'ChapterIndex': 4,
                'MarkerType': 'Chapter',
                'Name': 'Chapter 2',
                'StartPositionTicks': 3400000000,
                'ImageTag': 'tag-4',
              },
            ];
          final (media, _) = adapter((_) async => jsonAnswer(item));

          final details = await media.details(
            const MediaItem(
              id: '14',
              kind: MediaItemKind.movie,
              title: 'Morning Light',
            ),
          );

          expect(details.summary, 'A morning.');
          // The markers aren't chapters, but count in a chapter picture's number.
          expect(
            [
              for (final chapter in details.chapters)
                (chapter.title, chapter.start, chapter.image),
            ],
            [
              ('Chapter 1', Duration.zero, null),
              (
                'Chapter 2',
                const Duration(seconds: 340),
                '/emby/Items/${item['Id']}/Images/Chapter/4?tag=tag-4',
              ),
            ],
          );
          expect(
            [for (final s in details.segments) (s.kind, s.start, s.end)],
            [
              (
                SegmentKind.intro,
                const Duration(seconds: 10),
                const Duration(seconds: 40),
              ),
              (
                SegmentKind.credits,
                const Duration(seconds: 330),
                const Duration(minutes: 6, microseconds: 23000),
              ),
            ],
          );
        });
      } else {
        test("Jellyfin's intro and outro segments become the parts to skip; a server without the route has none", () async {
          final segments = {
            'Items': [
              {
                'Id': 's1',
                'ItemId': 'm',
                'Type': 'Intro',
                'StartTicks': 100000000,
                'EndTicks': 400000000,
              },
              {
                'Id': 's2',
                'ItemId': 'm',
                'Type': 'Recap',
                'StartTicks': 0,
                'EndTicks': 50000000,
              },
              {
                'Id': 's3',
                'ItemId': 'm',
                'Type': 'Outro',
                'StartTicks': 3300000000,
                'EndTicks': 3600000000,
              },
            ],
            'TotalRecordCount': 3,
            'StartIndex': 0,
          };
          var route = jsonAnswer(segments);
          final (media, fake) = adapter(
            (request) async => request.url.path.contains('/MediaSegments/')
                ? route
                : jsonAnswer(mediaFixture(server, 'item_movie')),
          );
          const movie = MediaItem(
            id: 'm',
            kind: MediaItemKind.movie,
            title: 'Morning Light',
          );

          final details = await media.details(movie);

          expect(
            fake.requests.last.url.toString(),
            endsWith(
              '/MediaSegments/m?includeSegmentTypes=Intro&includeSegmentTypes=Outro',
            ),
          );
          expect(
            [for (final s in details.segments) (s.kind, s.start, s.end)],
            [
              (
                SegmentKind.intro,
                const Duration(seconds: 10),
                const Duration(seconds: 40),
              ),
              (
                SegmentKind.credits,
                const Duration(seconds: 330),
                const Duration(seconds: 360),
              ),
            ],
          );
          route = http.Response('', 404);
          expect((await media.details(movie)).segments, isEmpty);
        });
      }

      test('playing asks with the device profile and no subtitle in the picture, and a file the '
          'player plays as it is comes without the key', () async {
        final (media, fake) = adapter(
          (_) async => jsonAnswer(mediaFixture(server, 'playback_direct')),
        );
        final movie = MediaItem(
          id: emby ? '14' : '7f9c5411e48c10b6449bcd1065f63586',
          kind: MediaItemKind.movie,
          title: 'Morning Light',
          length: const Duration(minutes: 6),
        );

        final playback = await media.playback(movie);

        final request = fake.requests.single;
        expect(request.method, 'POST');
        expect(
          request.url.path,
          '${dialect.prefix}/Items/${movie.id}/PlaybackInfo',
        );
        expect(request.url.queryParameters, {
          emby ? 'UserId' : 'userId': 'user-a',
        });
        final body = jsonDecode(request.body) as Map<String, Object?>;
        expect(body['MaxStreamingBitrate'], 0x7fffffff);
        expect(body['StartTimeTicks'], 0);
        expect(body['SubtitleStreamIndex'], -1);
        expect(body.containsKey('AudioStreamIndex'), isFalse);
        expect(body.containsKey('MediaSourceId'), isFalse);
        expect(
          (body['DeviceProfile']! as Map)['SubtitleProfiles'],
          contains(equals({'Format': 'subrip', 'Method': 'External'})),
        );

        expect(playback.transcoding, isFalse);
        expect(playback.origin, record.addresses.first);
        expect(playback.headers, {
          if (emby) ...{
            'x-emby-authorization': isNotEmpty,
            'x-emby-token': 'token-1',
          } else
            'authorization': contains('Token="token-1"'),
        });
        expect(
          playback.length,
          const Duration(minutes: 6, microseconds: 23000),
        );
        if (emby) {
          expect(
            playback.path,
            '/videos/14/original.mkv?DeviceId=bbbb50f736b34cf4420a1bf217a61bbc'
            '&MediaSourceId=mediasource_14&PlaySessionId=cec9680b721e4cb79ffff8cd679ba37f',
          );
          expect(playback.sessionId, 'cec9680b721e4cb79ffff8cd679ba37f');
          expect(playback.sourceId, 'mediasource_14');
        } else {
          expect(
            playback.path,
            '/Videos/${movie.id}/stream?static=true&mediaSourceId=${movie.id}&deviceId=device-a'
            '&playSessionId=b1781b7fd3b64599bcb5fb3ebf584d64&tag=a4e09386c7928ec75c689fcbe97b4380',
          );
          expect(playback.sessionId, 'b1781b7fd3b64599bcb5fb3ebf584d64');
          expect(playback.sourceId, movie.id);
        }
        expect('$playback', 'Playback(direct)');
      });

      test("a file played as it is has its tracks in the file's order, a subtitle file beside it", () async {
        final (media, _) = adapter(
          (_) async => jsonAnswer(mediaFixture(server, 'playback_direct')),
        );

        final playback = await media.playback(
          const MediaItem(
            id: 'm',
            kind: MediaItemKind.movie,
            title: 'Morning Light',
          ),
        );

        String places(List<PlaybackTrack> tracks) => [
          for (final track in tracks)
            '${track.index}:${track.language}:${switch (track.place) {
              InStream(:final number) => 'in stream $number',
              SubtitleFile(:final path) => 'file ${path.split('/').last}',
              InPicture() => 'in picture',
              NewSession() => 'new session',
            }}',
        ].join(', ');
        if (emby) {
          expect(
            places(playback.audio),
            '1:eng:in stream 1, 2:ger:in stream 2',
          );
          expect(
            places(playback.subtitles),
            '3:eng:in stream 1, 4:ger:in stream 2, 5:nl:file Stream.subrip',
          );
          expect((playback.audioIndex, playback.subtitleIndex), (1, null));
        } else {
          // Jellyfin numbers a subtitle file before the streams inside the video.
          expect(
            places(playback.audio),
            '2:eng:in stream 1, 3:deu:in stream 2',
          );
          expect(
            places(playback.subtitles),
            '0:nld:file Stream.subrip, 4:eng:in stream 1, 5:deu:in stream 2',
          );
          expect((playback.audioIndex, playback.subtitleIndex), (2, 0));
        }
        final file =
            playback.subtitles
                    .firstWhere((track) => track.place is SubtitleFile)
                    .place
                as SubtitleFile;
        expect(
          file.path,
          isNot(matches(RegExp('api_?key|token-1', caseSensitive: false))),
        );
        expect(
          playback.audio.first.title,
          emby
              ? 'English AAC mono (Default)'
              : 'English - AAC - Mono - Default',
        );
      });

      test(
        "each track carries its codec, channels and the file's marks for it",
        () async {
          final answer = mediaFixtureMap(server, 'playback_classic');
          final streams =
              ((answer['MediaSources']! as List).first as Map)['MediaStreams']!
                  as List;
          (streams.last as Map)['IsHearingImpaired'] = true;
          final german = streams.firstWhere(
            (stream) =>
                (stream as Map)['Type'] == 'Audio' &&
                stream['Language'] == 'deu',
          );
          (german as Map)['Title'] = 'Commentary';
          var (media, _) = adapter((_) async => jsonAnswer(answer));
          const movie = MediaItem(
            id: 'm',
            kind: MediaItemKind.movie,
            title: 'T',
          );

          var playback = await media.playback(movie);

          expect(
            [
              for (final track in playback.audio)
                (track.name, track.codec, track.channels, track.isDefault),
            ],
            [(null, 'aac', 2, true), ('Commentary', 'ac3', 6, false)],
          );
          expect(
            [
              for (final track in playback.subtitles)
                (
                  track.codec,
                  track.forced,
                  track.hearingImpaired,
                  track.isExternal,
                ),
            ],
            [
              ('subrip', false, false, false),
              ('subrip', true, false, false),
              ('subrip', false, true, false),
            ],
          );

          (media, _) = adapter(
            (_) async => jsonAnswer(mediaFixture(server, 'playback_direct')),
          );
          playback = await media.playback(movie);
          expect(
            [
              for (final track in playback.subtitles)
                if (track.isExternal) track.place is SubtitleFile,
            ],
            [true],
          );
        },
      );

      test('a converted stream comes without the key, holds only the audio it started with, and '
          'its subtitles come as files', () async {
        final (media, fake) = adapter(
          (_) async => jsonAnswer(mediaFixture(server, 'playback_transcode')),
        );

        final playback = await media.playback(
          const MediaItem(
            id: 'm',
            kind: MediaItemKind.movie,
            title: 'Morning Light',
          ),
          maxBitrate: 200000,
        );

        expect(
          (jsonDecode(fake.requests.single.body) as Map)['MaxStreamingBitrate'],
          200000,
        );
        expect(playback.transcoding, isTrue);
        expect(playback.path, contains('/master.m3u8?'));
        expect(
          playback.path,
          isNot(matches(RegExp('api_?key|token-1', caseSensitive: false))),
        );
        expect(
          Uri.parse(playback.path).queryParameters['PlaySessionId'],
          playback.sessionId,
        );
        expect(
          [for (final track in playback.audio) track.place],
          [const InStream(1), const NewSession()],
        );
        expect(
          playback.subtitles.map((track) => track.place),
          everyElement(isA<SubtitleFile>()),
        );
        expect(playback.audioIndex, emby ? 1 : 2);
        expect('$playback', 'Playback(transcode)');
        expect(playback.conversionReasons, {ConversionReason.quality});
      });

      test(
        "a conversion's reasons, listed or in its address, read as the app's; a reason the app "
        'has no name for is left out, and a file played as it is has none',
        () async {
          final answer = mediaFixtureMap(server, 'playback_transcode');
          final source = (answer['MediaSources']! as List).first as Map;
          source['TranscodingUrl'] = (source['TranscodingUrl']! as String)
              .replaceFirst(
                'TranscodeReasons=ContainerBitrateExceedsLimit',
                'TranscodeReasons=VideoCodecNotSupported,AudioChannelsNotSupported,DirectPlayError',
              );
          source['TranscodeReasons'] = [
            'ContainerNotSupported',
            'SubtitleCodecNotSupported',
            'RefFramesNotSupported',
          ];
          var (media, _) = adapter((_) async => jsonAnswer(answer));
          const movie = MediaItem(
            id: 'm',
            kind: MediaItemKind.movie,
            title: 'T',
          );

          expect((await media.playback(movie)).conversionReasons, {
            ConversionReason.container,
            ConversionReason.subtitle,
            ConversionReason.video,
            ConversionReason.audio,
          });

          (media, _) = adapter(
            (_) async => jsonAnswer(mediaFixture(server, 'playback_direct')),
          );
          expect((await media.playback(movie)).conversionReasons, isEmpty);
        },
      );

      test(
        'a conversion for a slow device takes neither the file nor its video as they are, and '
        'is capped in size and bitrate; a lower quality chosen stays',
        () async {
          final (media, fake) = adapter(
            (_) async => jsonAnswer(mediaFixture(server, 'playback_transcode')),
          );
          const movie = MediaItem(
            id: 'm',
            kind: MediaItemKind.movie,
            title: 'T',
          );

          final playback = await media.playback(movie, convert: true);
          await media.playback(movie, convert: true, maxBitrate: 4000000);
          await media.playback(movie, convert: true, maxBitrate: 80000000);
          await media.playback(movie);

          final bodies = [
            for (final request in fake.requests)
              jsonDecode(request.body) as Map<String, Object?>,
          ];
          final first = bodies.first;
          expect(first['EnableDirectPlay'], isFalse);
          expect(first['EnableDirectStream'], isFalse);
          expect(first['EnableTranscoding'], isTrue);
          expect(first['AllowVideoStreamCopy'], isFalse);
          final profile = first['DeviceProfile']! as Map;
          expect(profile['MaxStreamingBitrate'], 20000000);
          expect('${profile['CodecProfiles']}', contains('Value: 1920'));
          expect(playback.transcoding, isTrue);
          expect(playback.conversionReasons, {ConversionReason.device});
          expect(
            [for (final body in bodies) body['MaxStreamingBitrate']],
            [20000000, 4000000, 20000000, 0x7fffffff],
          );

          final usual = bodies.last;
          expect(usual['EnableDirectPlay'], isTrue);
          expect(usual['EnableDirectStream'], isTrue);
          expect(usual, isNot(contains('AllowVideoStreamCopy')));
          expect(usual['DeviceProfile'], isNot(contains('CodecProfiles')));
        },
      );

      test(
        'a server that answers a conversion with the file itself refuses it',
        () async {
          final (media, _) = adapter(
            (_) async => jsonAnswer(mediaFixture(server, 'playback_direct')),
          );

          await expectLater(
            media.playback(
              const MediaItem(id: 'm', kind: MediaItemKind.movie, title: 'T'),
              convert: true,
            ),
            throwsA(isA<MediaServerRefusedPlayback>()),
          );
        },
      );

      test('another track asks for a new session of the same version, which then carries it', () async {
        final (media, fake) = adapter(
          (_) async => jsonAnswer(mediaFixture(server, 'playback_other_audio')),
        );
        final audio = emby ? 2 : 3;
        final subtitle = emby ? 3 : 4;

        final playback = await media.playback(
          const MediaItem(
            id: 'm',
            kind: MediaItemKind.movie,
            title: 'Morning Light',
          ),
          maxBitrate: 200000,
          audioIndex: audio,
          subtitleIndex: subtitle,
          sourceId: 'source-1',
        );

        final body =
            jsonDecode(fake.requests.single.body) as Map<String, Object?>;
        expect(body['MediaSourceId'], 'source-1');
        expect(body['AudioStreamIndex'], audio);
        expect(body['SubtitleStreamIndex'], subtitle);
        expect(playback.audioIndex, audio);
        expect(
          playback.audio.firstWhere((track) => track.index == audio).place,
          const InStream(1),
        );
        expect(playback.subtitleIndex, subtitle);
      });

      test(
        'a subtitle the server burns into the picture is in the picture',
        () async {
          final answer = mediaFixtureMap(server, 'playback_other_audio');
          final source =
              ((answer['MediaSources']! as List).first as Map<String, Object?>);
          final subtitle = emby ? 3 : 4;
          for (final stream in source['MediaStreams']! as List) {
            if (stream case {'Index': final int index} when index == subtitle) {
              (stream as Map<String, Object?>)
                ..['DeliveryMethod'] = 'Encode'
                ..remove('DeliveryUrl');
            }
          }
          final (media, _) = adapter((_) async => jsonAnswer(answer));

          final playback = await media.playback(
            const MediaItem(
              id: 'm',
              kind: MediaItemKind.movie,
              title: 'Morning Light',
            ),
            subtitleIndex: subtitle,
            sourceId: 'source-1',
          );

          expect(
            playback.subtitles
                .firstWhere((track) => track.index == subtitle)
                .place,
            const InPicture(),
          );
          expect(playback.subtitleIndex, subtitle);
        },
      );

      test('the profile sent is what the device plays: on a Mac with VC-1, TrueHD and image '
          'subtitles, which then show from inside the file', () async {
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final answer = mediaFixtureMap(server, 'playback_direct');
        final streams =
            ((answer['MediaSources']! as List).first as Map)['MediaStreams']!
                as List;
        final image = streams.cast<Map<String, Object?>>().lastWhere(
          (stream) => stream['DeliveryMethod'] == 'Embed',
        );
        image['Codec'] = 'PGSSUB';
        for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
          debugDefaultTargetPlatformOverride = platform;
          final (media, fake) = adapter((_) async => jsonAnswer(answer));

          final playback = await media.playback(
            const MediaItem(
              id: 'm',
              kind: MediaItemKind.movie,
              title: 'Morning Light',
            ),
            subtitleIndex: image['Index']! as int,
          );

          final profile =
              (jsonDecode(fake.requests.single.body) as Map)['DeviceProfile'];
          expect(
            profile,
            jellyfinDeviceProfile(
              capabilitiesFor(platform),
              maxBitrate: 0x7fffffff,
            ),
          );
          expect(playback.transcoding, isFalse);
          expect(playback.subtitleIndex, image['Index']);
          expect(
            playback.subtitles
                .firstWhere((track) => track.index == image['Index'])
                .place,
            const InStream(2),
          );
        }
      });

      test("a refusal is the server's, with its reason", () async {
        final (refusing, _) = adapter(
          (_) async =>
              jsonAnswer({'MediaSources': [], 'ErrorCode': 'NotAllowed'}),
        );
        await expectLater(
          refusing.playback(
            const MediaItem(id: 'm', kind: MediaItemKind.movie, title: 'M'),
          ),
          throwsA(
            isA<MediaServerRefusedPlayback>().having(
              (error) => error.reason,
              'reason',
              'NotAllowed',
            ),
          ),
        );

        final answer = mediaFixtureMap(server, 'playback_transcode');
        ((answer['MediaSources']! as List).first as Map<String, Object?>)
            .remove('TranscodingUrl');
        final (noWay, _) = adapter((_) async => jsonAnswer(answer));
        await expectLater(
          noWay.playback(
            const MediaItem(id: 'm', kind: MediaItemKind.movie, title: 'M'),
          ),
          throwsA(isA<MediaServerRefusedPlayback>()),
        );
      });

      test('the reports tell the server where the player is, and stopping a conversion names the '
          'session', () async {
        final (media, fake) = adapter((_) async => http.Response('', 204));
        final playback = Playback(
          itemId: 'm',
          origin: record.addresses.first,
          path: '/x',
          headers: const {},
          transcoding: true,
          sessionId: 'session-1',
          sourceId: 'source-1',
        );

        for (final (event, at) in [
          (PlaybackEvent.started, Duration.zero),
          (PlaybackEvent.progress, const Duration(seconds: 70)),
          (PlaybackEvent.paused, const Duration(seconds: 75)),
          (PlaybackEvent.stopped, const Duration(seconds: 80)),
        ]) {
          await media.report(playback, event, at);
        }
        await media.stopTranscode(playback);

        final ids = {
          'ItemId': 'm',
          'MediaSourceId': 'source-1',
          'PlaySessionId': 'session-1',
        };
        expect(
          [
            for (final request in fake.requests.take(4))
              [request.method, request.url.path, jsonDecode(request.body)],
          ],
          [
            [
              'POST',
              '${dialect.prefix}/Sessions/Playing',
              {
                ...ids,
                'PositionTicks': 0,
                'IsPaused': false,
                'CanSeek': true,
                'PlayMethod': 'Transcode',
              },
            ],
            [
              'POST',
              '${dialect.prefix}/Sessions/Playing/Progress',
              {
                ...ids,
                'PositionTicks': 700000000,
                'IsPaused': false,
                'CanSeek': true,
                'PlayMethod': 'Transcode',
              },
            ],
            [
              'POST',
              '${dialect.prefix}/Sessions/Playing/Progress',
              {
                ...ids,
                'PositionTicks': 750000000,
                'IsPaused': true,
                'CanSeek': true,
                'PlayMethod': 'Transcode',
              },
            ],
            [
              'POST',
              '${dialect.prefix}/Sessions/Playing/Stopped',
              {...ids, 'PositionTicks': 800000000},
            ],
          ],
        );
        final stop = fake.requests.last;
        expect(stop.method, 'DELETE');
        expect(stop.url.path, '${dialect.prefix}/Videos/ActiveEncodings');
        expect(
          stop.url.queryParameters,
          emby
              ? {'DeviceId': 'device-a', 'PlaySessionId': 'session-1'}
              : {'deviceId': 'device-a', 'playSessionId': 'session-1'},
        );
      });

      test('a picture comes at the width asked, with the sign-in', () async {
        final (media, fake) = adapter(
          (_) async => http.Response.bytes(
            onePixelPng,
            200,
            headers: {'content-type': 'image/png'},
          ),
        );
        final path = '${dialect.prefix}/Items/m/Images/Primary?tag=t1';

        expect(await media.image(path, width: 300), onePixelPng);

        final request = fake.requests.single;
        expect(request.url.path, '${dialect.prefix}/Items/m/Images/Primary');
        expect(
          request.url.queryParameters,
          emby
              ? {'tag': 't1', 'MaxWidth': '300', 'Quality': '90'}
              : {'tag': 't1', 'maxWidth': '300', 'quality': '90'},
        );
        expect(request.headers['accept'], 'image/*');
        expect(request.headers[_signInHeader(dialect)], contains('token-1'));

        final (notAPicture, _) = adapter((_) async => jsonAnswer({}));
        await expectLater(
          notAPicture.image(path, width: 300),
          throwsFormatException,
        );
        await expectLater(
          media.image('https://elsewhere.example/x.png', width: 300),
          throwsFormatException,
        );
      });

      test('signing out ends the session on the server; one it already ended is no failure', () async {
        var status = 204;
        final (media, fake) = adapter((_) async => http.Response('', status));

        await media.signOut();
        status = 401;
        await media.signOut();
        status = 500;
        await expectLater(media.signOut(), throwsFormatException);

        expect(fake.requests.first.method, 'POST');
        expect(
          fake.requests.first.url.path,
          '${dialect.prefix}/Sessions/Logout',
        );
        expect(
          fake.requests.first.headers[_signInHeader(dialect)],
          contains('token-1'),
        );
      });
    });
  }
}
