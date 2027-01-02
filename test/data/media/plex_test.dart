import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/capabilities.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/plex.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../support/fake_server.dart';
import '../../support/images.dart';
import '../../support/media_fixtures.dart';

const _app = MediaClient(deviceName: 'Jo’s Mac, “Büro”', platform: 'macos');
final _address = Uri.parse('https://media.example.net:32400');

/// A record the way a sign-in makes one for a server shared with the account: the server takes
/// its own token, and plex.tv the account's.
MediaServerRecord _record({
  List<Uri>? addresses,
  String? token = 'token-2',
  String? accountToken = 'token-1',
}) => MediaServerRecord(
  id: 'record-1',
  kind: MediaServerKind.plex,
  name: 'Living room',
  serverId: 'plex-server-1',
  addresses: addresses ?? [_address],
  deviceId: 'device-a',
  token: token,
  accountToken: accountToken,
);

http.Response _fixture(String name) => jsonAnswer(mediaFixture('plex', name));

http.Response _plexTv(String name) => jsonAnswer(mediaFixture('plex_tv', name));

/// The recorded test server's answers, by request.
Future<http.Response> _plex(http.Request request) async {
  final query = request.url.queryParameters;
  return switch ((request.method, request.url.path)) {
    ('GET', '/identity') => _fixture('identity'),
    ('GET', '/library/sections') => _fixture('sections'),
    ('GET', '/library/sections/1/all') => _fixture('all_movies'),
    ('GET', '/library/sections/2/all') => _fixture('all_shows'),
    ('GET', '/library/metadata/3/children') => _fixture('seasons'),
    ('GET', '/library/metadata/6/children') => _fixture('episodes'),
    ('GET', '/library/metadata/1') => _fixture('item_movie'),
    ('GET', '/video/:/transcode/universal/decision') => _fixture(
      query['directPlay'] == '1'
          ? 'decision_direct'
          : query['subtitles'] == 'burn'
          ? 'decision_burn'
          : 'decision_transcode',
    ),
    ('PUT', '/library/parts/1') => http.Response('', 200),
    ('POST', '/:/timeline') => _fixture('timeline'),
    ('GET', '/video/:/transcode/universal/stop') => http.Response('', 200),
    ('GET', '/photo/:/transcode') => http.Response.bytes(
      onePixelPng,
      200,
      headers: {'content-type': 'image/png'},
    ),
    _ => http.Response('Not Found', 404),
  };
}

/// [_plex], except where [answer] answers.
FakeServer _fake([
  Future<http.Response>? Function(http.Request request)? answer,
]) => FakeServer((request) => answer?.call(request) ?? _plex(request));

/// The item the recorded movie is in a list.
const _movie = MediaItem(
  id: '1',
  kind: MediaItemKind.movie,
  title: 'Morning Light (2001)',
);

/// The first item of a recorded Plex answer.
Map<String, Object?> _metadataOf(Map<String, Object?> answer) =>
    ((answer['MediaContainer']! as Map)['Metadata']! as List).first
        as Map<String, Object?>;

/// The streams of an item's first version and file.
List<Object?> _streamsOf(Map<String, Object?> item) =>
    ((((item['Media']! as List).first as Map)['Part']! as List).first
            as Map)['Stream']!
        as List;

/// The headers that name the app, as every request to Plex carries them.
void _expectNamed(http.Request request) {
  expect(request.headers['x-plex-product'], 'Bookserver');
  expect(request.headers['x-plex-version'], '1.0.0');
  expect(request.headers['x-plex-client-identifier'], 'device-a');
  expect(request.headers['x-plex-platform'], 'macOS');
  expect(request.headers.containsKey('x-plex-device-name'), isFalse);
}

/// A request to the server with its sign-in: in the header, never in the address.
void _expectSignedIn(http.Request request) {
  _expectNamed(request);
  expect(request.headers['x-plex-token'], 'token-2');
  expect(request.url.origin, _address.origin);
  expect(request.url.query.toLowerCase(), isNot(contains('token')));
}

String _where(TrackPlace place) => switch (place) {
  InStream(:final number) => 'in stream $number',
  SubtitleFile(:final path) => 'file $path',
  InPicture() => 'in picture',
  NewSession() => 'new session',
};

List<String> _places(List<PlaybackTrack> tracks) => [
  for (final track in tracks) '${track.index}: ${_where(track.place)}',
];

void main() {
  group('signing in', () {
    test('a code comes from plex.tv for the app as named, with the device name in the query and '
        'nothing of the answer kept but the code', () async {
      final fake = FakeServer((request) async => _plexTv('pin'));

      final pin = await PlexSignIn(
        fake.client,
        _app,
        allowHttp: false,
      ).start(clientId: 'device-a');

      final [request] = fake.requests;
      expect(request.method, 'POST');
      expect(request.url.origin, 'https://plex.tv');
      expect(request.url.path, '/api/v2/pins');
      expect(request.url.queryParameters, {
        'X-Plex-Device-Name': 'Jo’s Mac, “Büro”',
      });
      expect(request.headers['accept'], 'application/json');
      _expectNamed(request);
      expect(request.headers.containsKey('x-plex-token'), isFalse);
      expect(pin.id, 564964751);
      expect(pin.code, 'K7QZ');
      expect(pin.expiresIn, const Duration(minutes: 15));
    });

    test('the code is checked once a wait, as the app that asked for it, until it is typed in', () async {
      var checks = 0;
      var waits = 0;
      final fake = FakeServer(
        (request) async => _plexTv(++checks < 3 ? 'pin' : 'pin_claimed'),
      );
      final signIn = PlexSignIn(
        fake.client,
        _app,
        allowHttp: false,
        wait: () async => waits++,
      );

      final token = await signIn.token(
        const PlexPin(
          id: 564964751,
          code: 'K7QZ',
          expiresIn: Duration(minutes: 15),
        ),
        clientId: 'device-a',
        stopped: () => false,
      );

      expect(token, 'token-1');
      expect(waits, 3);
      expect(fake.requests, hasLength(3));
      for (final request in fake.requests) {
        expect(request.method, 'GET');
        expect(request.url.origin, 'https://plex.tv');
        expect(request.url.path, '/api/v2/pins/564964751');
        expect(
          request.url.queryParameters['X-Plex-Device-Name'],
          'Jo’s Mac, “Büro”',
        );
        _expectNamed(request);
      }
    });

    test('a check that can\'t connect leaves the code to the next', () async {
      var checks = 0;
      final fake = FakeServer((request) async {
        if (++checks == 1) {
          throw http.ClientException('No route to host');
        }
        return _plexTv('pin_claimed');
      });

      final token =
          await PlexSignIn(
            fake.client,
            _app,
            allowHttp: false,
            wait: () async {},
          ).token(
            const PlexPin(
              id: 1,
              code: 'K7QZ',
              expiresIn: Duration(minutes: 15),
            ),
            clientId: 'device-a',
            stopped: () => false,
          );

      expect(token, 'token-1');
      expect(checks, 2);
    });

    test('a code plex.tv no longer knows has run out', () async {
      final fake = FakeServer(
        (request) async => jsonAnswer({
          'errors': [
            {'code': 1020, 'message': 'Code not found or expired'},
          ],
        }, 404),
      );

      await expectLater(
        PlexSignIn(
          fake.client,
          _app,
          allowHttp: false,
          wait: () async {},
        ).token(
          const PlexPin(id: 1, code: 'K7QZ', expiresIn: Duration(minutes: 15)),
          clientId: 'device-a',
          stopped: () => false,
        ),
        throwsA(isA<PlexCodeExpired>()),
      );
      expect(fake.requests, hasLength(1));
    });

    test('a code nobody types in runs out after its time, even while plex.tv still answers', () async {
      final fake = FakeServer((request) async => _plexTv('pin'));

      await expectLater(
        PlexSignIn(
          fake.client,
          _app,
          allowHttp: false,
          wait: () async {},
        ).token(
          const PlexPin(id: 1, code: 'K7QZ', expiresIn: Duration(seconds: 3)),
          clientId: 'device-a',
          stopped: () => false,
        ),
        throwsA(isA<PlexCodeExpired>()),
      );
      expect(fake.requests, hasLength(4));
    });

    test('a sign-in stopped while it waits asks plex.tv no more', () async {
      var stopped = false;
      final fake = FakeServer((request) async {
        stopped = true;
        return _plexTv('pin');
      });

      final token =
          await PlexSignIn(
            fake.client,
            _app,
            allowHttp: false,
            wait: () async {},
          ).token(
            const PlexPin(
              id: 1,
              code: 'K7QZ',
              expiresIn: Duration(minutes: 15),
            ),
            clientId: 'device-a',
            stopped: () => stopped,
          );

      expect(token, isNull);
      expect(fake.requests, hasLength(1));
    });

    test('the account\'s servers come with the token each takes and the addresses the app may use: '
        'local, then remote, then relayed, https only', () async {
      final fake = FakeServer((request) async => _plexTv('resources'));

      final servers = await PlexSignIn(
        fake.client,
        _app,
        allowHttp: false,
      ).servers(accountToken: 'token-1', clientId: 'device-a');

      final [request] = fake.requests;
      expect(request.url.origin, 'https://clients.plex.tv');
      expect(request.url.path, '/api/v2/resources');
      expect(request.url.queryParameters, {
        'includeHttps': '1',
        'includeRelay': '1',
        'includeIPv6': '1',
      });
      expect(request.headers['x-plex-token'], 'token-1');
      _expectNamed(request);

      expect(
        [for (final server in servers) server.name],
        ['Living room', 'Sam\'s server', 'Old server'],
      );
      final [own, shared, old] = servers;
      expect(own.serverId, 'plex-server-1');
      expect(own.owned, isTrue);
      expect(own.token, 'token-1');
      expect(own.addresses, [
        Uri.parse('https://lan.example.net:32400'),
        Uri.parse('https://lan6.example.net:32400'),
        Uri.parse('https://home.example.net:32400'),
        Uri.parse('https://relay.example.net:8443'),
      ]);
      expect(shared.owned, isFalse);
      expect(shared.token, 'token-2');
      expect(shared.addresses, [Uri.parse('https://sam.example.net:32400')]);
      expect(old.addresses, isEmpty);
    });

    test('a debug build also takes http addresses, after the https one beside them', () async {
      final fake = FakeServer((request) async => _plexTv('resources'));

      final [own, _, old] = await PlexSignIn(
        fake.client,
        _app,
        allowHttp: true,
      ).servers(accountToken: 'token-1', clientId: 'device-a');

      expect(own.addresses, [
        Uri.parse('https://lan.example.net:32400'),
        Uri.parse('https://lan6.example.net:32400'),
        Uri.parse('http://lan.example.net:32400'),
        Uri.parse('https://home.example.net:32400'),
        Uri.parse('https://relay.example.net:8443'),
      ]);
      expect(old.addresses, [Uri.parse('http://old.example.net:32400')]);
    });

    test('an account token plex.tv refuses is a signed-out record', () async {
      final fake = FakeServer((request) async => http.Response('', 401));

      await expectLater(
        PlexSignIn(
          fake.client,
          _app,
          allowHttp: false,
        ).servers(accountToken: 'token-1', clientId: 'device-a'),
        throwsA(isA<MediaServerSignedOut>()),
      );
    });

    test(
      'a server ticked becomes a record with its own token, the account\'s for plex.tv and the '
      'app\'s id; signing in again keeps the record, for that server only',
      () async {
        final fake = FakeServer((request) async => _plexTv('resources'));
        final signIn = PlexSignIn(fake.client, _app, allowHttp: false);
        final [own, shared, old] = await signIn.servers(
          accountToken: 'token-1',
          clientId: 'device-a',
        );

        final record = signIn.record(
          shared,
          accountToken: 'token-1',
          clientId: 'device-a',
        );
        expect(record.kind, MediaServerKind.plex);
        expect(record.name, 'Sam\'s server');
        expect(record.serverId, 'plex-server-2');
        expect(record.addresses, shared.addresses);
        expect(record.deviceId, 'device-a');
        expect(record.userId, isNull);
        expect(record.token, 'token-2');
        expect(record.accountToken, 'token-1');
        expect(record.id, matches(RegExp(r'^[0-9a-f]{32}$')));
        expect(MediaServerRecord.fromJson(record.toJson()).token, 'token-2');

        final again = signIn.record(
          shared,
          accountToken: 'token-1',
          clientId: 'device-a',
          again: record,
        );
        expect(again.id, record.id);
        expect(
          () => signIn.record(
            own,
            accountToken: 'token-1',
            clientId: 'device-a',
            again: record,
          ),
          throwsA(isA<NotThatMediaServer>()),
        );
        expect(
          () =>
              signIn.record(old, accountToken: 'token-1', clientId: 'device-a'),
          throwsArgumentError,
        );
      },
    );

    test('a sign-in no record kept ends at plex.tv, for the app that got it; one plex.tv no longer '
        'takes has ended', () async {
      final fake = FakeServer((request) async => http.Response('', 204));
      final signIn = PlexSignIn(fake.client, _app, allowHttp: false);

      await signIn.signOut(accountToken: 'token-1', clientId: 'device-a');

      final [request] = fake.requests;
      expect(request.method, 'DELETE');
      expect(request.url.origin, 'https://plex.tv');
      expect(request.url.path, '/api/v2/users/signout');
      expect(request.headers['x-plex-token'], 'token-1');
      _expectNamed(request);

      final refused = FakeServer((request) async => http.Response('', 401));
      await PlexSignIn(
        refused.client,
        _app,
        allowHttp: false,
      ).signOut(accountToken: 'token-1', clientId: 'device-a');
    });
  });

  group('the address in use', () {
    test('all addresses are asked who answers, without the token, and the first in order where the '
        'server itself answers gets it', () async {
      final elsewhere = Uri.parse('https://elsewhere.example.net:32400');
      final down = Uri.parse('https://down.example.net:32400');
      final later = Uri.parse('https://later.example.net:32400');
      final fake = _fake(
        (request) => switch (request.url.origin) {
          final origin when origin == elsewhere.origin => Future.value(
            jsonAnswer({
              'MediaContainer': {'machineIdentifier': 'another-server'},
            }),
          ),
          final origin when origin == down.origin => Future.error(
            http.ClientException('Connection refused'),
          ),
          _ => null,
        },
      );
      final server = PlexServer(
        _record(addresses: [elsewhere, down, _address, later]),
        fake.client,
        _app,
      );

      await server.libraries();
      await server.libraries();

      final identities = fake.requests.where(
        (request) => request.url.path == '/identity',
      );
      expect(
        [for (final request in identities) request.url.origin],
        unorderedEquals([
          elsewhere.origin,
          down.origin,
          _address.origin,
          later.origin,
        ]),
      );
      for (final request in identities) {
        expect(request.headers.containsKey('x-plex-token'), isFalse);
      }
      final signedIn = fake.requests.where(
        (request) => request.headers.containsKey('x-plex-token'),
      );
      expect(signedIn, hasLength(2));
      signedIn.forEach(_expectSignedIn);
    });

    test(
      'where no address answers as the server, nothing is sent with the token',
      () async {
        final fake = _fake(
          (request) => Future.value(
            jsonAnswer({
              'MediaContainer': {'machineIdentifier': 'another-server'},
            }),
          ),
        );

        await expectLater(
          PlexServer(_record(), fake.client, _app).libraries(),
          throwsA(isA<ConnectionException>()),
        );
        expect(
          fake.requests.where(
            (request) => request.headers.containsKey('x-plex-token'),
          ),
          isEmpty,
        );
      },
    );

    test('after a request that can\'t connect, the next asks again', () async {
      var failing = true;
      final fake = _fake(
        (request) => request.url.path == '/library/sections' && failing
            ? Future.error(http.ClientException('Connection reset'))
            : null,
      );
      final server = PlexServer(_record(), fake.client, _app);

      await expectLater(
        server.libraries(),
        throwsA(isA<ConnectionException>()),
      );
      failing = false;
      await server.libraries();

      expect(
        [for (final request in fake.requests) request.url.path],
        ['/identity', '/library/sections', '/identity', '/library/sections'],
      );
    });

    test('a record without a token sends nothing', () async {
      final fake = _fake();

      await expectLater(
        PlexServer(_record(token: null), fake.client, _app).libraries(),
        throwsA(isA<MediaServerSignedOut>()),
      );
      expect(
        fake.requests.where(
          (request) => request.headers.containsKey('x-plex-token'),
        ),
        isEmpty,
      );
    });

    test(
      'a token the server refuses is a signed-out record; a failure is not',
      () async {
        for (final (status, matcher) in [
          (401, isA<MediaServerSignedOut>()),
          (500, isA<FormatException>()),
          (503, isA<ConnectionException>()),
        ]) {
          final fake = _fake(
            (request) => request.url.path == '/library/sections'
                ? Future.value(http.Response('', status))
                : null,
          );

          await expectLater(
            PlexServer(_record(), fake.client, _app).libraries(),
            throwsA(matcher),
            reason: 'HTTP $status',
          );
        }
      },
    );
  });

  group('browsing', () {
    test('the libraries are the movie and show sections, signed in', () async {
      final fake = _fake();

      final libraries = await PlexServer(
        _record(),
        fake.client,
        _app,
      ).libraries();

      expect(
        [
          for (final library in libraries)
            (library.id, library.name, library.kind, library.image),
        ],
        [
          ('2', 'Series', MediaLibraryKind.shows, null),
          ('1', 'Films', MediaLibraryKind.movies, null),
        ],
      );
      final request = fake.requests.last;
      _expectSignedIn(request);
      expect(request.headers['accept'], 'application/json');
    });

    test('a library is read 200 at a time, until its size', () async {
      final asked = <(String?, String?)>[];
      final fake = _fake((request) {
        if (request.url.path != '/library/sections/1/all') {
          return null;
        }
        final start = int.parse(request.headers['x-plex-container-start']!);
        asked.add((
          request.headers['x-plex-container-start'],
          request.headers['x-plex-container-size'],
        ));
        return Future.value(
          jsonAnswer({
            'MediaContainer': {
              'size': start == 400 ? 50 : 200,
              'offset': start,
              'totalSize': 450,
              'Metadata': [
                for (var i = start; i < (start == 400 ? 450 : start + 200); i++)
                  {'ratingKey': '$i', 'title': 'Film $i', 'type': 'movie'},
              ],
            },
          }),
        );
      });

      final items = await PlexServer(_record(), fake.client, _app).items(
        const MediaLibrary(
          id: '1',
          name: 'Films',
          kind: MediaLibraryKind.movies,
        ),
      );

      expect(items, hasLength(450));
      expect(items.last.title, 'Film 449');
      expect(asked, [('0', '200'), ('200', '200'), ('400', '200')]);
      final request = fake.requests.last;
      expect(request.url.queryParameters, {'type': '1', 'sort': 'titleSort'});
    });

    test('a listing goes to Plex as its sort — ties by the sort title — its unwatched and its genre', () async {
      final fake = _fake(
        (request) => request.url.path == '/library/sections/3/all'
            ? Future.value(_fixture('all_sorted_filtered'))
            : null,
      );
      final server = PlexServer(_record(), fake.client, _app);
      const classics = MediaLibrary(
        id: '3',
        name: 'Classics',
        kind: MediaLibraryKind.movies,
      );

      final [movie] = await server.items(
        classics,
        listing: const MediaListing(
          order: MediaOrder.year,
          descending: true,
          watched: WatchedFilter.unwatched,
          genre: MediaGenre(id: '9', name: 'Horror'),
        ),
      );

      expect(fake.requests.last.url.queryParameters, {
        'type': '1',
        'sort': 'year:desc,titleSort',
        'unwatched': '1',
        'genre': '9',
      });
      expect(movie.title, 'Night of the Living Dead');
      expect(movie.year, 1968);
      expect(
        movie.sortTitle,
        isNull,
        reason: 'Plex sends a sort title only where it differs',
      );

      for (final (listing, sort, unwatched) in [
        (const MediaListing(), 'titleSort', null),
        (const MediaListing(descending: true), 'titleSort:desc', null),
        (
          const MediaListing(order: MediaOrder.added),
          'addedAt,titleSort',
          null,
        ),
        (
          const MediaListing(
            order: MediaOrder.rating,
            descending: true,
            watched: WatchedFilter.watched,
          ),
          'audienceRating:desc,titleSort',
          '0',
        ),
      ]) {
        await server.items(classics, listing: listing);
        final query = fake.requests.last.url.queryParameters;
        expect(query['sort'], sort);
        expect(query['unwatched'], unwatched);
        expect(query.containsKey('genre'), isFalse);
      }

      for (final (descending, sort) in [
        (true, 'episode.addedAt:desc,titleSort'),
        (false, 'episode.addedAt,titleSort'),
      ]) {
        await server.items(
          const MediaLibrary(
            id: '3',
            name: 'Classics',
            kind: MediaLibraryKind.shows,
          ),
          listing: MediaListing(
            order: MediaOrder.latestEpisode,
            descending: descending,
          ),
        );
        expect(fake.requests.last.url.queryParameters, {
          'type': '2',
          'sort': sort,
        });
      }
    });

    test("a title Plex sorts apart keeps its sort title", () async {
      final fake = _fake((request) {
        if (request.url.path != '/library/sections/1/all') {
          return null;
        }
        final answer = mediaFixtureMap('plex', 'all_movies');
        _metadataOf(answer)['titleSort'] = 'Morning Light';
        return Future.value(jsonAnswer(answer));
      });

      final [first, second] = await PlexServer(_record(), fake.client, _app)
          .items(
            const MediaLibrary(
              id: '1',
              name: 'Films',
              kind: MediaLibraryKind.movies,
            ),
          );

      expect(first.sortTitle, 'Morning Light');
      expect(second.sortTitle, isNull);
    });

    test(
      "a library's genres come by name, with the keys a listing asks by",
      () async {
        final fake = _fake(
          (request) => request.url.path == '/library/sections/3/genre'
              ? Future.value(_fixture('genres'))
              : null,
        );

        final values = await PlexServer(_record(), fake.client, _app)
            .filterValues(
              const MediaLibrary(
                id: '3',
                name: 'Classics',
                kind: MediaLibraryKind.movies,
              ),
            );

        _expectSignedIn(fake.requests.last);
        expect(fake.requests.last.url.path, '/library/sections/3/genre');
        expect(
          [for (final genre in values.genres) (genre.id, genre.name)],
          [('9', 'Horror'), ('11', 'Science Fiction'), ('10', 'Thriller')],
        );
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

    group('collections', () {
      const films = MediaLibrary(
        id: '1',
        name: 'Films',
        kind: MediaLibraryKind.movies,
      );
      const series = MediaLibrary(
        id: '2',
        name: 'Series',
        kind: MediaLibraryKind.shows,
      );
      const palace = MediaCollection(id: '41', title: 'Palace and morning');

      /// [_plex], with the recorded collections and a collection's children.
      FakeServer collectionsFake() => _fake(
        (request) => switch (request.url.path) {
          '/library/sections/1/collections' => Future.value(
            _fixture('collections'),
          ),
          '/library/sections/2/collections' => Future.value(
            _fixture('collections_shows'),
          ),
          '/library/collections/41/children' => Future.value(
            _fixture('collection_children'),
          ),
          _ => null,
        },
      );

      test("a library's collections come in Plex's order — a smart one too — with their counts "
          'and posters, signed in', () async {
        final fake = collectionsFake();

        final collections = await PlexServer(
          _record(),
          fake.client,
          _app,
        ).collections(films);

        final request = fake.requests.last;
        _expectSignedIn(request);
        expect(request.url.path, '/library/sections/1/collections');
        expect(request.url.queryParameters, isEmpty);
        expect(request.headers['x-plex-container-start'], '0');
        expect(request.headers['x-plex-container-size'], '200');
        expect(
          [
            for (final collection in collections)
              (
                collection.id,
                collection.title,
                collection.count,
                collection.image,
              ),
          ],
          [
            (
              '42',
              'Every movie',
              2,
              '/library/collections/42/composite/1797195034?width=400&height=600',
            ),
            (
              '41',
              'Palace and morning',
              2,
              '/library/collections/41/composite/1797195034?width=400&height=600',
            ),
          ],
        );
      });

      test(
        'a collection of episodes is left out; one of shows is kept',
        () async {
          final collections = await PlexServer(
            _record(),
            collectionsFake().client,
            _app,
          ).collections(series);

          expect(
            [for (final collection in collections) collection.title],
            ['Sixties and nineties'],
          );
        },
      );

      test('an entry that is no collection, or lacks its key or title, is left out', () async {
        final fake = _fake((request) {
          if (request.url.path != '/library/sections/1/collections') {
            return null;
          }
          final answer = mediaFixtureMap('plex', 'collections');
          final [
            smart,
            palace,
          ] = ((answer['MediaContainer']! as Map)['Metadata']! as List)
              .cast<Map<String, Object?>>();
          smart.remove('ratingKey');
          palace.remove('childCount');
          palace.remove('thumb');
          ((answer['MediaContainer']! as Map)['Metadata']! as List).addAll([
            {'ratingKey': '50', 'type': 'collection', 'subtype': 'movie'},
            {
              'ratingKey': '51',
              'title': 'A movie',
              'type': 'movie',
              'subtype': 'movie',
            },
          ]);
          return Future.value(jsonAnswer(answer));
        });

        final [collection] = await PlexServer(
          _record(),
          fake.client,
          _app,
        ).collections(films);

        expect(collection.id, '41');
        expect(collection.count, isNull);
        expect(collection.image, isNull);
      });

      test("a collection's movies come in its own order, signed in", () async {
        final fake = collectionsFake();

        final items = await PlexServer(
          _record(),
          fake.client,
          _app,
        ).collectionItems(palace);

        final request = fake.requests.last;
        _expectSignedIn(request);
        expect(request.url.path, '/library/collections/41/children');
        expect(request.url.queryParameters, isEmpty);
        expect(request.headers['x-plex-container-start'], '0');
        expect(
          [for (final item in items) (item.id, item.kind, item.year)],
          [('3', MediaItemKind.movie, 2003), ('1', MediaItemKind.movie, 2001)],
          reason:
              'the collection is ordered by hand: not by title, not by year',
        );
        expect(items.last.title, 'Morning Light');
      });

      test('a collection keeps only its movies and shows', () async {
        final fake = _fake(
          (request) => request.url.path == '/library/collections/41/children'
              ? Future.value(
                  jsonAnswer({
                    'MediaContainer': {
                      'size': 5,
                      'totalSize': 5,
                      'Metadata': [
                        for (final type in [
                          'episode',
                          'show',
                          'season',
                          'movie',
                          'clip',
                        ])
                          {'ratingKey': type, 'title': type, 'type': type},
                      ],
                    },
                  }),
                )
              : null,
        );

        final items = await PlexServer(
          _record(),
          fake.client,
          _app,
        ).collectionItems(palace);

        expect([for (final item in items) item.id], ['show', 'movie']);
      });

      test("a library's collections and a collection's items are read 200 at a time, until "
          'their size', () async {
        final asked = <String>[];
        final fake = _fake((request) {
          final path = request.url.path;
          if (path != '/library/sections/1/collections' &&
              path != '/library/collections/41/children') {
            return null;
          }
          final start = int.parse(request.headers['x-plex-container-start']!);
          asked.add('$path $start ${request.headers['x-plex-container-size']}');
          final collections = path.endsWith('/collections');
          return Future.value(
            jsonAnswer({
              'MediaContainer': {
                'size': start == 200 ? 30 : 200,
                'offset': start,
                'totalSize': 230,
                'Metadata': [
                  for (var i = start; i < (start == 200 ? 230 : 200); i++)
                    collections
                        ? {
                            'ratingKey': '$i',
                            'title': 'Collection $i',
                            'type': 'collection',
                            'subtype': 'movie',
                          }
                        : {
                            'ratingKey': '$i',
                            'title': 'Film $i',
                            'type': 'movie',
                          },
                ],
              },
            }),
          );
        });
        final server = PlexServer(_record(), fake.client, _app);

        final collections = await server.collections(films);
        final items = await server.collectionItems(palace);

        expect(collections, hasLength(230));
        expect(collections.last.title, 'Collection 229');
        expect(items, hasLength(230));
        expect(items.last.title, 'Film 229');
        expect(asked, [
          '/library/sections/1/collections 0 200',
          '/library/sections/1/collections 200 200',
          '/library/collections/41/children 0 200',
          '/library/collections/41/children 200 200',
        ]);
      });

      test('an empty library has no collections', () async {
        final fake = _fake(
          (request) => request.url.path == '/library/sections/1/collections'
              ? Future.value(
                  jsonAnswer({
                    'MediaContainer': {'size': 0},
                  }),
                )
              : null,
        );

        expect(
          await PlexServer(_record(), fake.client, _app).collections(films),
          isEmpty,
        );
        expect(fake.requests.last.url.path, '/library/sections/1/collections');
      });

      test('a refused token is a signed-out record; an answer that is not Plex\'s is a format '
          'error', () async {
        for (final (answer, matcher) in [
          (http.Response('', 401), isA<MediaServerSignedOut>()),
          (jsonAnswer(['not', 'a', 'container']), isA<FormatException>()),
        ]) {
          final server = PlexServer(
            _record(),
            _fake(
              (request) =>
                  request.url.path == '/identity' ? null : Future.value(answer),
            ).client,
            _app,
          );

          await expectLater(
            server.collections(films),
            throwsA(matcher),
            reason: '${answer.statusCode}',
          );
          await expectLater(
            server.collectionItems(palace),
            throwsA(matcher),
            reason: '${answer.statusCode}',
          );
        }
      });

      test("a collection's poster loads through Plex's picture conversion, its query kept", () async {
        final fake = collectionsFake();
        final server = PlexServer(_record(), fake.client, _app);
        final [_, collection] = await server.collections(films);

        await server.image(collection.image!, width: 300);

        final request = fake.requests.last;
        _expectSignedIn(request);
        expect(request.url.path, '/photo/:/transcode');
        expect(
          request.url.queryParameters['url'],
          '/library/collections/41/composite/1797195034?width=400&height=600',
        );
        expect(request.url.queryParameters['width'], '300');
      });
    });

    test('a movie has its length, year, place and poster; one seen has been played', () async {
      final fake = _fake((request) {
        if (request.url.path != '/library/sections/1/all') {
          return null;
        }
        final answer = mediaFixtureMap('plex', 'all_movies');
        final second =
            ((answer['MediaContainer']! as Map)['Metadata']! as List)[1] as Map;
        second['viewCount'] = 2;
        return Future.value(jsonAnswer(answer));
      });

      final [first, second] = await PlexServer(_record(), fake.client, _app)
          .items(
            const MediaLibrary(
              id: '1',
              name: 'Films',
              kind: MediaLibraryKind.movies,
            ),
          );

      expect(first.id, '1');
      expect(first.kind, MediaItemKind.movie);
      expect(first.title, 'Morning Light (2001)');
      expect(first.year, isNull);
      expect(first.length, const Duration(milliseconds: 360023));
      expect(first.position, const Duration(minutes: 2));
      expect(first.played, isFalse);
      expect(first.progress, closeTo(120000 / 360023, 1e-9));
      expect(first.image, '/library/metadata/1/thumb/1797109791');
      expect(second.year, 2026);
      expect(second.position, isNull);
      expect(second.played, isTrue);
      expect(second.number, isNull);
    });

    test('a show has its episodes counted, its seasons come without the one holding them all, and a '
        'season\'s episodes have their numbers and show', () async {
      final fake = _fake();
      final server = PlexServer(_record(), fake.client, _app);

      final [show] = await server.items(
        const MediaLibrary(
          id: '2',
          name: 'Series',
          kind: MediaLibraryKind.shows,
        ),
      );
      expect(fake.requests.last.url.queryParameters['type'], '2');
      expect(show.kind, MediaItemKind.show);
      expect(show.title, 'Harbour Lights');
      expect(show.episodes, 3);
      expect(show.watched, 0);
      expect(show.played, isFalse);
      expect(show.number, isNull);
      expect(show.length, isNull);

      final seasons = await server.seasons(show);
      expect(fake.requests.last.url.queryParameters, {'excludeAllLeaves': '1'});
      expect(
        [
          for (final season in seasons)
            (
              season.id,
              season.number,
              season.showId,
              season.showTitle,
              season.episodes,
            ),
        ],
        [
          ('6', 1, '3', 'Harbour Lights', 2),
          ('4', 2, '3', 'Harbour Lights', 1),
        ],
      );

      final episodes = await server.episodes(seasons.first);
      expect(
        [
          for (final episode in episodes)
            (
              episode.id,
              episode.season,
              episode.number,
              episode.showId,
              episode.length,
            ),
        ],
        [
          ('7', 1, 1, '3', const Duration(milliseconds: 45023)),
          ('8', 1, 2, '3', const Duration(milliseconds: 45023)),
        ],
      );
      expect(episodes.first.image, '/library/metadata/7/thumb/1797109823');
      expect(episodes.first.showTitle, 'Harbour Lights');
    });

    test('a season every episode of which was seen has been played; kinds the app doesn\'t '
        'show are left out', () async {
      final fake = _fake(
        (request) => request.url.path == '/library/metadata/3/children'
            ? Future.value(
                jsonAnswer({
                  'MediaContainer': {
                    'Metadata': [
                      {
                        'ratingKey': '6',
                        'title': 'Season 1',
                        'type': 'season',
                        'index': 1,
                        'leafCount': 2,
                        'viewedLeafCount': 2,
                      },
                      {'ratingKey': '9', 'title': 'A clip', 'type': 'clip'},
                    ],
                  },
                }),
              )
            : null,
      );

      final [season] = await PlexServer(_record(), fake.client, _app).seasons(
        const MediaItem(
          id: '3',
          kind: MediaItemKind.show,
          title: 'Harbour Lights',
        ),
      );

      expect(season.played, isTrue);
      expect(season.watched, 2);
      expect(season.progress, isNull);
    });

    test('an item\'s details have its place, no empty summary, and its intro and credits', () async {
      final fake = _fake((request) {
        if (request.url.path != '/library/metadata/1') {
          return null;
        }
        final answer = mediaFixtureMap('plex', 'item_movie');
        final item =
            ((answer['MediaContainer']! as Map)['Metadata']! as List).first
                as Map;
        item['summary'] = '  A quiet morning.  ';
        item['Marker'] = [
          {
            'id': 11,
            'type': 'intro',
            'startTimeOffset': 5000,
            'endTimeOffset': 35000,
          },
          {
            'id': 12,
            'type': 'credits',
            'startTimeOffset': 330000,
            'endTimeOffset': 360023,
            'final': true,
          },
          {
            'id': 13,
            'type': 'commercial',
            'startTimeOffset': 100000,
            'endTimeOffset': 130000,
          },
          {
            'id': 14,
            'type': 'intro',
            'startTimeOffset': 9000,
            'endTimeOffset': 9000,
          },
        ];
        return Future.value(jsonAnswer(answer));
      });

      final details = await PlexServer(
        _record(),
        fake.client,
        _app,
      ).details(_movie);

      expect(fake.requests.last.url.queryParameters, {
        'includeMarkers': '1',
        'includeChapters': '1',
        'includeReviews': '1',
      });
      expect(details.item.position, const Duration(minutes: 2));
      expect(details.summary, 'A quiet morning.');
      expect(
        [
          for (final segment in details.segments)
            (segment.kind, segment.start, segment.end),
        ],
        [
          (
            SegmentKind.intro,
            const Duration(seconds: 5),
            const Duration(seconds: 35),
          ),
          (
            SegmentKind.credits,
            const Duration(seconds: 330),
            const Duration(milliseconds: 360023),
          ),
        ],
      );
    });

    test('an item recorded without a summary or markers has neither', () async {
      final details = await PlexServer(
        _record(),
        _fake().client,
        _app,
      ).details(_movie);

      expect(details.summary, isNull);
      expect(details.segments, isEmpty);
    });

    test(
      "a show's details are read as a show's, without parts to skip",
      () async {
        final fake = _fake(
          (request) => request.url.path == '/library/metadata/25'
              ? Future.value(jsonAnswer(mediaFixture('plex', 'item_show')))
              : null,
        );

        final details = await PlexServer(_record(), fake.client, _app).details(
          const MediaItem(
            id: '25',
            kind: MediaItemKind.show,
            title: 'The Beverly Hillbillies',
          ),
        );

        expect(details.item.kind, MediaItemKind.show);
        expect(details.item.year, 1962);
        expect((details.item.watched, details.item.episodes), (1, 3));
        expect(details.summary, 'Overview 4.');
        expect(details.segments, isEmpty);
        expect(details.tagline, 'Tagline 1.');
        expect(details.studios, ['McCadden Productions']);
        expect(details.premiered, DateTime.utc(1962, 9, 26));
        // Plex keeps no end or status of a show.
        expect((details.status, details.endYear), (null, null));
        expect(
          [
            for (final rating in details.ratings)
              (rating.kind, rating.score, rating.source),
          ],
          [
            (RatingKind.audience, 7.3, RatingSource.imdb),
            (RatingKind.audience, 6.9, RatingSource.tmdb),
          ],
        );
        expect(details.people, hasLength(6));
        expect(details.file, isNull);
      },
    );

    const show = MediaItem(
      id: '25',
      kind: MediaItemKind.show,
      title: 'The Beverly Hillbillies',
    );

    test(
      "a show's episodes come all at once from its leaves, season by season",
      () async {
        final fake = _fake(
          (request) => request.url.path == '/library/metadata/25/allLeaves'
              ? Future.value(jsonAnswer(mediaFixture('plex', 'all_leaves')))
              : null,
        );

        final episodes = await PlexServer(
          _record(),
          fake.client,
          _app,
        ).allEpisodes(show);

        expect(
          [for (final e in episodes) (e.season, e.number, e.title, e.showId)],
          [
            (1, 1, 'The Clampetts Strike Oil', '25'),
            (1, 2, 'Getting Settled', '25'),
            (2, 1, 'Jed Gets the Misery', '25'),
          ],
        );
        _expectSignedIn(fake.requests.last);
      },
    );

    test("a show's next episode is the one on its deck; a show without one has none", () async {
      var answer = mediaFixtureMap('plex', 'item_show');
      final fake = _fake(
        (request) => request.url.path == '/library/metadata/25'
            ? Future.value(jsonAnswer(answer))
            : null,
      );
      final plex = PlexServer(_record(), fake.client, _app);

      final next = await plex.nextUp(show);

      expect(
        (next?.season, next?.number, next?.title),
        (1, 2, 'Getting Settled'),
      );
      expect(fake.requests.last.url.queryParameters, {'includeOnDeck': '1'});

      answer = mediaFixtureMap('plex', 'show_on_deck_unstarted');
      expect((await plex.nextUp(show))?.title, 'The Clampetts Strike Oil');

      answer = mediaFixtureMap('plex', 'item_show');
      _metadataOf(answer).remove('OnDeck');
      expect(await plex.nextUp(show), isNull);
    });

    test("Continue watching is the server's On deck, at most 20, with the user's places", () async {
      final fake = _fake(
        (request) => request.url.path == '/library/onDeck'
            ? Future.value(
                jsonAnswer(mediaFixtureMap('plex', 'library_on_deck')),
              )
            : null,
      );
      final plex = PlexServer(_record(), fake.client, _app);

      final items = await plex.continueWatching();

      expect(
        [for (final item in items) (item.kind, item.title, item.showTitle)],
        [
          (MediaItemKind.movie, 'Night of the Living Dead', null),
          (MediaItemKind.episode, 'Getting Settled', 'The Beverly Hillbillies'),
        ],
      );
      expect(items.first.position, const Duration(minutes: 2));
      expect(items.first.backdrop, '/library/metadata/24/art/1797157166');
      final request = fake.requests.last;
      _expectSignedIn(request);
      expect(request.headers['x-plex-container-start'], '0');
      expect(request.headers['x-plex-container-size'], '20');
    });

    test(
      'marking watched scrobbles the item, and unmarking unscrobbles it',
      () async {
        final fake = _fake(
          (request) => request.url.path.contains('scrobble')
              ? Future.value(http.Response('', 200))
              : null,
        );
        final plex = PlexServer(_record(), fake.client, _app);

        await plex.setPlayed(show, played: true);
        await plex.setPlayed(_movie, played: false);

        final [played, unplayed] = fake.requests.sublist(
          fake.requests.length - 2,
        );
        _expectSignedIn(played);
        expect((played.method, played.url.path), ('GET', '/:/scrobble'));
        expect(played.url.queryParameters, {
          'key': '25',
          'identifier': 'com.plexapp.plugins.library',
        });
        expect(unplayed.url.path, '/:/unscrobble');
        expect(unplayed.url.queryParameters['key'], '1');
      },
    );

    /// [answer]'s details, as Plex answers them for item 24.
    Future<MediaDetails> detailsOf(Map<String, Object?> answer) {
      final fake = _fake(
        (request) => request.url.path == '/library/metadata/24'
            ? Future.value(jsonAnswer(answer))
            : null,
      );
      return PlexServer(_record(), fake.client, _app).details(
        const MediaItem(id: '24', kind: MediaItemKind.movie, title: 'T'),
      );
    }

    test("a movie's details carry its metadata, cast and crew with their pictures, reviews, "
        'chapters with their pictures, and its file', () async {
      final details = await detailsOf(
        mediaFixtureMap('plex', 'item_movie_classic'),
      );

      expect(details.tagline, 'Tagline 2.');
      expect(details.genres, ['Horror', 'Thriller', 'Science Fiction']);
      expect(details.studios, ['Image Ten']);
      expect(details.contentRating, 'Not Rated');
      expect(details.premiered, DateTime.utc(1968, 10, 4));
      expect(
        [
          for (final rating in details.ratings)
            (rating.kind, rating.score, rating.source),
        ],
        [
          (RatingKind.audience, 7.8, RatingSource.imdb),
          (RatingKind.critic, 9.5, RatingSource.rottenTomatoes),
          (RatingKind.audience, 8.7, RatingSource.rottenTomatoes),
          (RatingKind.audience, 7.6, RatingSource.tmdb),
        ],
      );

      expect(
        [
          for (final person in details.people)
            (person.name, person.kind, person.role),
        ],
        [
          ('Person 12', PersonKind.actor, 'Role 7'),
          ('Person 13', PersonKind.actor, 'Role 8'),
          ('Person 14', PersonKind.actor, 'Role 9'),
          ('Person 17', PersonKind.actor, 'Role 10'),
          ('Person 18', PersonKind.actor, 'Role 11'),
          ('Person 19', PersonKind.actor, 'Role 12'),
          ('Person 11', PersonKind.director, null),
          ('Person 15', PersonKind.writer, null),
          ('Person 11', PersonKind.writer, null),
          ('Person 16', PersonKind.producer, null),
          ('Person 17', PersonKind.producer, null),
        ],
      );
      // A picture on another host, which the server fetches; an empty one is none.
      expect(
        details.people.first.image,
        'https://images.example.net/people/12.jpg',
      );
      expect(details.people[7].image, isNull);

      expect(
        [
          for (final review in details.reviews)
            (
              review.critic,
              review.publication,
              review.fresh,
              review.text,
              review.link,
            ),
        ],
        [
          (
            'Critic 1',
            'Publication 1',
            false,
            'Review text 1.',
            Uri.parse('https://reviews.example.net/1'),
          ),
          (
            'Critic 2',
            'Publication 2',
            true,
            'Review text 2.',
            Uri.parse('https://reviews.example.net/2'),
          ),
          (
            'Critic 3',
            'Publication 3',
            true,
            'Review text 3.',
            Uri.parse('https://reviews.example.net/3'),
          ),
        ],
      );

      expect(
        [
          for (final chapter in details.chapters)
            (chapter.title, chapter.start, chapter.image),
        ],
        [
          ('The Cemetery', Duration.zero, '/library/media/24/chapterImages/1'),
          (
            'The Farmhouse',
            const Duration(seconds: 100),
            '/library/media/24/chapterImages/2',
          ),
          (
            'Dawn',
            const Duration(seconds: 200),
            '/library/media/24/chapterImages/3',
          ),
        ],
      );

      final file = details.file!;
      expect(
        (file.container, file.videoCodec, file.width, file.height, file.hdr),
        ('mkv', 'h264', 1280, 720, null),
      );
      // Plex counts kilobits; its version's audio fields name the best track, not the one played.
      expect(
        (file.bitrate, file.audioCodec, file.channels),
        (795000, 'aac', 2),
      );
      expect(file.audioLanguages, ['en', 'de']);
    });

    test(
      'a review without a critic or text is left out and an http or other link is none; '
      'a nameless person and a chapter without a start are left out',
      () async {
        final answer = mediaFixtureMap('plex', 'item_movie_classic');
        final item = _metadataOf(answer)
          ..['Review'] = [
            {
              'tag': 'Critic',
              'text': 'Good.',
              'link': 'http://reviews.example.net/1',
            },
            {
              'tag': 'Critic',
              'text': 'Fine.',
              'link': 'javascript:alert(1)',
              'image': 'x',
            },
            {'tag': 'Critic', 'text': '  '},
            {'text': 'No critic.'},
          ]
          ..['Role'] = [
            {'tag': ' ', 'role': 'Nobody'},
            {'tag': 'Someone', 'role': ''},
          ]
          ..['Chapter'] = [
            {'tag': 'No start'},
            {'startTimeOffset': 60000},
          ];
        item.remove('Director');

        final details = await detailsOf(answer);

        expect(
          [
            for (final review in details.reviews)
              (review.text, review.link, review.fresh, review.publication),
          ],
          [('Good.', null, null, null), ('Fine.', null, null, null)],
        );
        expect(
          [
            for (final person in details.people.take(2))
              (person.name, person.kind, person.role),
          ],
          [
            ('Someone', PersonKind.actor, null),
            ('Person 15', PersonKind.writer, null),
          ],
        );
        expect(
          [
            for (final chapter in details.chapters)
              (chapter.title, chapter.start, chapter.image),
          ],
          [(null, const Duration(minutes: 1), null)],
        );
      },
    );

    test("an answer without a ratings list has its critics' and audience's ratings", () async {
      final answer = mediaFixtureMap('plex', 'item_movie_classic');
      _metadataOf(answer).remove('Rating');

      final details = await detailsOf(answer);

      expect(
        [
          for (final rating in details.ratings)
            (rating.kind, rating.score, rating.source),
        ],
        [
          (RatingKind.critic, 9.5, RatingSource.rottenTomatoes),
          (RatingKind.audience, 8.7, RatingSource.rottenTomatoes),
        ],
      );
    });

    test(
      "a file's high dynamic range has the name Plex's own apps give it",
      () async {
        final cases = <(Map<String, Object?>, String?)>[
          ({'colorTrc': 'bt709'}, null),
          ({'colorTrc': 'smpte2084'}, 'HDR10'),
          ({'colorTrc': 'arib-std-b67'}, 'HLG'),
          ({'colorTrc': 'smpte2084', 'DOVIPresent': true}, 'Dolby Vision'),
        ];
        for (final (stream, name) in cases) {
          final answer = mediaFixtureMap('plex', 'item_movie_classic');
          (_streamsOf(_metadataOf(answer)).first as Map).addAll(stream);

          expect((await detailsOf(answer)).file!.hdr, name, reason: '$stream');
        }
      },
    );

    test("a file's audio is the selected track, else the default one, else the first; its "
        'languages come once each, an undetermined one left out', () async {
      Future<MediaFile> fileWith(
        void Function(List<Object?> streams) change,
      ) async {
        final answer = mediaFixtureMap('plex', 'item_movie_classic');
        change(_streamsOf(_metadataOf(answer)));
        return (await detailsOf(answer)).file!;
      }

      var file = await fileWith((streams) {
        (streams[1] as Map).remove('selected');
        (streams[1] as Map).remove('default');
        (streams[2] as Map)['default'] = true;
      });
      expect((file.audioCodec, file.channels), ('ac3', 6));

      file = await fileWith((streams) {
        (streams[1] as Map).remove('selected');
        (streams[1] as Map).remove('default');
        streams.addAll([
          {'id': 70, 'streamType': 2, 'codec': 'aac', 'languageTag': 'en'},
          {'id': 71, 'streamType': 2, 'codec': 'aac', 'languageCode': 'und'},
        ]);
      });
      expect((file.audioCodec, file.channels), ('aac', 2));
      expect(file.audioLanguages, ['en', 'de']);
    });
  });

  group('playing', () {
    test(
      "each track carries its codec, channels and the file's marks for it",
      () async {
        final fake = _fake((request) {
          if (request.url.path != '/library/metadata/1') {
            return null;
          }
          final answer = mediaFixtureMap('plex', 'item_movie');
          final streams = _streamsOf(_metadataOf(answer));
          (streams[4] as Map)['forced'] = true;
          (streams[5] as Map)['hearingImpaired'] = true;
          (streams[2] as Map)['title'] = 'Commentary';
          return Future.value(jsonAnswer(answer));
        });

        final playback = await PlexServer(
          _record(),
          fake.client,
          _app,
        ).playback(_movie);

        expect(
          [
            for (final track in playback.audio)
              (track.name, track.codec, track.channels, track.isDefault),
          ],
          [(null, 'aac', 1, true), ('Commentary', 'ac3', 1, false)],
        );
        expect(
          [
            for (final track in playback.subtitles)
              (
                track.language,
                track.isDefault,
                track.forced,
                track.hearingImpaired,
                track.isExternal,
              ),
          ],
          [
            ('en', true, false, false, false),
            ('de', false, true, false, false),
            ('nl', false, false, true, true),
          ],
        );
      },
    );

    test('a file the player plays is played as it is: Plex is asked with direct play on and its '
        'own profile left out, and the player finds every track in it or beside it', () async {
      final fake = _fake();

      final playback = await PlexServer(
        _record(),
        fake.client,
        _app,
      ).playback(_movie);

      final decision = fake.requests.firstWhere(
        (request) => request.url.path.endsWith('/decision'),
      );
      _expectSignedIn(decision);
      final query = decision.url.queryParameters;
      expect(query, {
        'path': '/library/metadata/1',
        'mediaIndex': '0',
        'partIndex': '0',
        'protocol': 'hls',
        'directPlay': '1',
        'directStream': '1',
        'directStreamAudio': '1',
        'subtitles': 'none',
        'session': playback.sessionId,
        'hasMDE': '1',
        'X-Plex-Client-Profile-Name': 'Generic',
        'X-Plex-Client-Profile-Extra': plexProfileExtra(),
        'X-Plex-Device-Name': 'Jo’s Mac, “Büro”',
      });
      expect(decision.headers['x-plex-session-identifier'], playback.sessionId);
      expect(playback.sessionId, matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(
        fake.requests.where((request) => request.method == 'PUT'),
        isEmpty,
      );

      expect(playback.transcoding, isFalse);
      expect(playback.origin, _address);
      expect(playback.path, '/library/parts/1/1797108512/file.mkv');
      expect(playback.itemId, '1');
      expect(playback.sourceId, '1');
      expect(playback.length, const Duration(milliseconds: 360023));
      expect(playback.headers, {
        'x-plex-product': 'Bookserver',
        'x-plex-version': '1.0.0',
        'x-plex-client-identifier': 'device-a',
        'x-plex-platform': 'macOS',
        'x-plex-token': 'token-2',
        'x-plex-session-identifier': playback.sessionId,
      });
      expect(playback.toString(), isNot(contains('token')));
      expect(_places(playback.audio), ['2: in stream 1', '3: in stream 2']);
      expect(_places(playback.subtitles), [
        '4: in stream 1',
        '5: in stream 2',
        '6: file /library/streams/6',
      ]);
      expect(
        [for (final track in playback.subtitles) (track.title, track.language)],
        [
          ('English (SRT)', 'en'),
          ('Deutsch (SRT)', 'de'),
          ('Nederlands (SRT External)', 'nl'),
        ],
      );
      expect(playback.audioIndex, 2);
      expect(playback.subtitleIndex, isNull);
    });

    test(
      'a file over the bitrate asked for is converted, capped, and starts as Plex\'s HLS stream '
      'of the same session; only the audio converted plays from it',
      () async {
        final fake = _fake();

        final playback = await PlexServer(
          _record(),
          fake.client,
          _app,
        ).playback(_movie, maxBitrate: 200000);

        final decision = fake.requests.firstWhere(
          (request) => request.url.path.endsWith('/decision'),
        );
        final query = decision.url.queryParameters;
        expect(query['directPlay'], '0');
        expect(query['directStream'], '1');
        expect(
          query['X-Plex-Client-Profile-Extra'],
          plexProfileExtra(maxBitrate: 200000),
        );
        expect(playback.transcoding, isTrue);
        expect(playback.conversionReasons, {ConversionReason.quality});
        final start = Uri.parse(playback.path);
        expect(start.path, '/video/:/transcode/universal/start.m3u8');
        expect(start.queryParameters, query);
        expect(_places(playback.audio), ['2: in stream 1', '3: new session']);
        expect(_places(playback.subtitles), [
          '4: new session',
          '5: new session',
          '6: file /library/streams/6',
        ]);
        expect(playback.audioIndex, 2);
      },
    );

    test('a conversion for a slow device takes neither the file nor its video as they are, and is '
        'capped in size and bitrate; a lower quality chosen stays', () async {
      for (final (asked, capped) in [
        (null, 20000000),
        (4000000, 4000000),
        (80000000, 20000000),
      ]) {
        final fake = _fake((request) {
          if (!request.url.path.endsWith('/decision')) {
            return null;
          }
          return Future.value(
            jsonAnswer(mediaFixture('plex', 'decision_transcode')),
          );
        });

        final playback = await PlexServer(
          _record(),
          fake.client,
          _app,
        ).playback(_movie, maxBitrate: asked, convert: true);

        final query = fake.requests
            .firstWhere((request) => request.url.path.endsWith('/decision'))
            .url
            .queryParameters;
        expect(query['directPlay'], '0');
        expect(query['directStream'], '0');
        expect(
          query['X-Plex-Client-Profile-Extra'],
          plexProfileExtra(maxBitrate: capped, maxWidth: 1920),
        );
        expect(playback.transcoding, isTrue);
        expect(playback.conversionReasons, {ConversionReason.device});
        expect(Uri.parse(playback.path).queryParameters, query);
      }
    });

    test(
      'a Plex that answers a conversion with the file itself refuses it',
      () async {
        final fake = _fake((request) {
          if (!request.url.path.endsWith('/decision')) {
            return null;
          }
          return Future.value(
            jsonAnswer(mediaFixture('plex', 'decision_direct')),
          );
        });

        await expectLater(
          PlexServer(
            _record(),
            fake.client,
            _app,
          ).playback(_movie, convert: true),
          throwsA(isA<MediaServerRefusedPlayback>()),
        );
      },
    );

    test(
      'a file that fits under the bitrate asked for plays as it is',
      () async {
        final fake = _fake();

        final playback = await PlexServer(
          _record(),
          fake.client,
          _app,
        ).playback(_movie, maxBitrate: 459000);

        expect(playback.transcoding, isFalse);
        expect(playback.conversionReasons, isEmpty);
        final decision = fake.requests.firstWhere(
          (request) => request.url.path.endsWith('/decision'),
        );
        expect(
          decision.url.queryParameters['X-Plex-Client-Profile-Extra'],
          plexProfileExtra(),
        );
      },
    );

    for (final (field, value, reason) in [
      ('videoCodec', 'vc1', ConversionReason.video),
      ('container', 'wtv', ConversionReason.container),
    ]) {
      test(
        'a file whose $field the player can\'t play is converted, uncapped',
        () async {
          final fake = _fake((request) {
            if (request.url.path != '/library/metadata/1') {
              return null;
            }
            final answer = mediaFixtureMap('plex', 'item_movie');
            final media =
                ((((answer['MediaContainer']! as Map)['Metadata']! as List)
                                    .first
                                as Map)['Media']!
                            as List)
                        .first
                    as Map;
            media[field] = value;
            return Future.value(jsonAnswer(answer));
          });

          final playback = await PlexServer(
            _record(),
            fake.client,
            _app,
          ).playback(_movie);

          final query = fake.requests
              .firstWhere((request) => request.url.path.endsWith('/decision'))
              .url
              .queryParameters;
          expect(query['directPlay'], '0');
          expect(query['X-Plex-Client-Profile-Extra'], plexProfileExtra());
          expect(playback.transcoding, isTrue);
          expect(playback.conversionReasons, {reason});
        },
      );
    }

    test('another audio track in a conversion is first kept as the file\'s choice on Plex, which '
        'the conversion takes it from', () async {
      final fake = _fake(
        (request) => request.url.path.endsWith('/decision')
            ? Future.value(_fixture('decision_other_audio'))
            : null,
      );

      final playback = await PlexServer(
        _record(),
        fake.client,
        _app,
      ).playback(_movie, maxBitrate: 200000, audioIndex: 3, sourceId: '1');

      final [put] = fake.requests
          .where((request) => request.method == 'PUT')
          .toList();
      _expectSignedIn(put);
      expect(put.url.path, '/library/parts/1');
      expect(put.url.queryParameters, {'audioStreamID': '3', 'allParts': '1'});
      expect(
        fake.requests.indexOf(put),
        lessThan(
          fake.requests.indexWhere(
            (request) => request.url.path.endsWith('/decision'),
          ),
        ),
      );
      expect(_places(playback.audio), ['2: new session', '3: in stream 1']);
      expect(playback.audioIndex, 3);
    });

    test('another audio track in a file played as it is is the player\'s to pick: Plex\'s choice '
        'stays', () async {
      final fake = _fake();

      final playback = await PlexServer(
        _record(),
        fake.client,
        _app,
      ).playback(_movie, audioIndex: 3);

      expect(
        fake.requests.where((request) => request.method == 'PUT'),
        isEmpty,
      );
      expect(playback.transcoding, isFalse);
      expect(playback.audioIndex, 3);
    });

    test(
      'a conversion for an image subtitle and for TrueHD audio says so',
      () async {
        final fake = _fake((request) {
          if (request.url.path != '/library/metadata/1') {
            return null;
          }
          final answer = mediaFixtureMap('plex', 'item_movie');
          final streams = _streamsOf(_metadataOf(answer));
          (streams[2] as Map)['codec'] = 'truehd';
          (streams[4] as Map)['codec'] = 'pgs';
          return Future.value(jsonAnswer(answer));
        });

        final playback = await PlexServer(
          _record(),
          fake.client,
          _app,
        ).playback(_movie, audioIndex: 3, subtitleIndex: 5);

        expect(playback.transcoding, isTrue);
        expect(playback.conversionReasons, {
          ConversionReason.audio,
          ConversionReason.subtitle,
        });
      },
    );

    /// Playback of the movie, its video VC-1, its sound TrueHD, and its last subtitle inside, 5,
    /// and the one beside it, 6, in [codec].
    Future<Playback> withRareFormats(
      String codec, {
      required TargetPlatform platform,
      int? subtitleIndex,
    }) {
      final fake = _fake((request) {
        if (request.url.path != '/library/metadata/1') {
          return null;
        }
        final answer = mediaFixtureMap('plex', 'item_movie');
        final item = _metadataOf(answer);
        ((item['Media']! as List).first as Map)['videoCodec'] = 'vc1';
        for (final stream in _streamsOf(item).cast<Map<String, Object?>>()) {
          if (stream['streamType'] == 2) {
            stream['codec'] = 'truehd';
          }
          if (stream['id'] case 5 || 6) {
            stream['codec'] = codec;
          }
        }
        return Future.value(jsonAnswer(answer));
      });
      return PlexServer(
        _record(),
        fake.client,
        _app,
        capabilities: capabilitiesFor(platform),
      ).playback(_movie, subtitleIndex: subtitleIndex);
    }

    for (final codec in [
      'pgs',
      'hdmv_pgs_subtitle',
      'vobsub',
      'dvd_subtitle',
      'dvb_subtitle',
    ]) {
      test(
        'VC-1, TrueHD and a $codec subtitle inside the file play as they are on a Mac; one in a '
        'file of its own is burned in',
        () async {
          final inside = await withRareFormats(
            codec,
            platform: TargetPlatform.macOS,
            subtitleIndex: 5,
          );
          expect(inside.transcoding, isFalse);
          expect(inside.conversionReasons, isEmpty);
          expect(inside.subtitleIndex, 5);
          expect(_places(inside.subtitles), [
            '4: in stream 1',
            '5: in stream 2',
            '6: new session',
          ]);

          final beside = await withRareFormats(
            codec,
            platform: TargetPlatform.macOS,
            subtitleIndex: 6,
          );
          expect(beside.conversionReasons, {ConversionReason.subtitle});
        },
      );
    }

    test(
      'VC-1, TrueHD and an image subtitle are converted on Android',
      () async {
        final playback = await withRareFormats(
          'pgs',
          platform: TargetPlatform.android,
          subtitleIndex: 5,
        );

        expect(playback.transcoding, isTrue);
        expect(playback.conversionReasons, {
          ConversionReason.video,
          ConversionReason.audio,
          ConversionReason.subtitle,
        });
      },
    );

    test('it is asked for what the device plays', () {
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      for (final platform in [TargetPlatform.iOS, TargetPlatform.windows]) {
        debugDefaultTargetPlatformOverride = platform;
        expect(
          PlexServer(_record(), _fake().client, _app).capabilities,
          same(capabilitiesFor(platform)),
        );
      }
    });

    test('a subtitle the player can\'t show where the stream has it is burned into the picture, '
        'kept as the file\'s choice first', () async {
      final fake = _fake();

      final playback = await PlexServer(_record(), fake.client, _app).playback(
        _movie,
        maxBitrate: 200000,
        audioIndex: 3,
        subtitleIndex: 5,
        sourceId: '1',
      );

      final [put] = fake.requests
          .where((request) => request.method == 'PUT')
          .toList();
      expect(put.url.queryParameters, {
        'audioStreamID': '3',
        'subtitleStreamID': '5',
        'allParts': '1',
      });
      final query = fake.requests
          .firstWhere((request) => request.url.path.endsWith('/decision'))
          .url
          .queryParameters;
      expect(query['subtitles'], 'burn');
      expect(query['directPlay'], '0');
      expect(_places(playback.subtitles), [
        '4: new session',
        '5: in picture',
        '6: file /library/streams/6',
      ]);
      expect(playback.subtitleIndex, 5);
      expect(playback.audioIndex, 3);
    });

    test('a subtitle the player shows from the file, or loads beside it, takes no conversion', () async {
      for (final subtitle in [4, 6]) {
        final fake = _fake();

        final playback = await PlexServer(
          _record(),
          fake.client,
          _app,
        ).playback(_movie, subtitleIndex: subtitle);

        expect(playback.transcoding, isFalse, reason: 'subtitle $subtitle');
        expect(playback.subtitleIndex, subtitle);
        expect(
          fake.requests.where((request) => request.method == 'PUT'),
          isEmpty,
        );
      }
    });

    test('a picture subtitle asked for is burned in, also where the file plays as it is', () async {
      final fake = _fake((request) {
        if (request.url.path != '/library/metadata/1') {
          return null;
        }
        final answer = mediaFixtureMap('plex', 'item_movie');
        final streams =
            ((((((answer['MediaContainer']! as Map)['Metadata']! as List).first
                                        as Map)['Media']!
                                    as List)
                                .first
                            as Map)['Part']!
                        as List)
                    .first['Stream']
                as List;
        (streams[4] as Map)['codec'] = 'pgs';
        return Future.value(jsonAnswer(answer));
      });

      final playback = await PlexServer(
        _record(),
        fake.client,
        _app,
      ).playback(_movie, subtitleIndex: 5);

      final query = fake.requests
          .firstWhere((request) => request.url.path.endsWith('/decision'))
          .url
          .queryParameters;
      expect(query['directPlay'], '0');
      expect(query['subtitles'], 'burn');
      expect(playback.subtitleIndex, 5);
    });

    test(
      'a picture subtitle in a file played as it is needs a session of its own',
      () async {
        final fake = _fake((request) {
          if (request.url.path != '/library/metadata/1') {
            return null;
          }
          final answer = mediaFixtureMap('plex', 'item_movie');
          final streams =
              ((((((answer['MediaContainer']! as Map)['Metadata']! as List)
                                              .first
                                          as Map)['Media']!
                                      as List)
                                  .first
                              as Map)['Part']!
                          as List)
                      .first['Stream']
                  as List;
          (streams[3] as Map)
            ..['codec'] = 'pgs'
            ..['selected'] = true;
          return Future.value(jsonAnswer(answer));
        });

        final playback = await PlexServer(
          _record(),
          fake.client,
          _app,
        ).playback(_movie);

        expect(_places(playback.subtitles), [
          '4: new session',
          '5: in stream 2',
          '6: file /library/streams/6',
        ]);
        expect(
          playback.subtitleIndex,
          isNull,
          reason: 'Plex\'s choice can\'t show',
        );
      },
    );

    test(
      'Plex\'s own subtitle choice shows where the player can show it',
      () async {
        final fake = _fake((request) {
          if (request.url.path != '/library/metadata/1') {
            return null;
          }
          final answer = mediaFixtureMap('plex', 'item_movie');
          final streams =
              ((((((answer['MediaContainer']! as Map)['Metadata']! as List)
                                              .first
                                          as Map)['Media']!
                                      as List)
                                  .first
                              as Map)['Part']!
                          as List)
                      .first['Stream']
                  as List;
          (streams[5] as Map)['selected'] = true;
          return Future.value(jsonAnswer(answer));
        });

        final playback = await PlexServer(
          _record(),
          fake.client,
          _app,
        ).playback(_movie);

        expect(playback.subtitleIndex, 6);
      },
    );

    test(
      'a version is picked by its id; one the item lacks is no playback',
      () async {
        final fake = _fake();
        final server = PlexServer(_record(), fake.client, _app);

        await server.playback(_movie, sourceId: '1');
        await expectLater(
          server.playback(_movie, sourceId: '7'),
          throwsA(isA<FormatException>()),
        );
      },
    );

    test('a decision Plex fails is a refusal with its words', () async {
      final fake = _fake(
        (request) => request.url.path.endsWith('/decision')
            ? Future.value(
                jsonAnswer({
                  'MediaContainer': {
                    'size': 0,
                    'generalDecisionCode': 2000,
                    'generalDecisionText': 'Cannot play this item.',
                    'transcodeDecisionCode': 2005,
                    'transcodeDecisionText': 'No transcoder.',
                  },
                }),
              )
            : null,
      );

      await expectLater(
        PlexServer(_record(), fake.client, _app).playback(_movie),
        throwsA(
          isA<MediaServerRefusedPlayback>().having(
            (refusal) => refusal.reason,
            'reason',
            'Cannot play this item.',
          ),
        ),
      );
    });

    test('Plex\'s conversion profile: H.264 in MPEG-TS, the video capped in kilobits', () {
      const target =
          'add-transcode-target(type=videoProfile&context=streaming&protocol=hls'
          '&container=mpegts&videoCodec=h264&audioCodec=aac,ac3,eac3,mp3)';
      expect(plexProfileExtra(), target);
      expect(
        plexProfileExtra(maxBitrate: 4000000),
        'add-limitation(scope=videoCodec&scopeName=*&type=upperBound'
        '&name=video.bitrate&value=4000&replace=true)+$target',
      );
      expect(plexProfileExtra(maxBitrate: 500), contains('&value=1&'));
      expect(
        plexProfileExtra(maxWidth: 1920),
        'add-limitation(scope=videoCodec&scopeName=*&type=upperBound'
        '&name=video.width&value=1920&replace=true)+$target',
      );
    });
  });

  group('reports, conversions, pictures and signing out', () {
    Future<Playback> played(FakeServer fake, {int? maxBitrate}) => PlexServer(
      _record(),
      fake.client,
      _app,
    ).playback(_movie, maxBitrate: maxBitrate);

    test('a report tells the timeline the item, the state, the place and the length, in the session', () async {
      final fake = _fake();
      final playback = await played(fake);
      final server = PlexServer(_record(), fake.client, _app);

      for (final (event, seconds) in [
        (PlaybackEvent.started, 0),
        (PlaybackEvent.progress, 70),
        (PlaybackEvent.paused, 75),
        (PlaybackEvent.stopped, 80),
      ]) {
        await server.report(playback, event, Duration(seconds: seconds));
      }

      final reports = fake.requests
          .where((request) => request.url.path == '/:/timeline')
          .toList();
      expect(
        [for (final report in reports) report.url.queryParameters['state']],
        ['playing', 'playing', 'paused', 'stopped'],
      );
      final last = reports.last;
      expect(last.method, 'POST');
      _expectSignedIn(last);
      expect(last.headers['x-plex-session-identifier'], playback.sessionId);
      expect(last.url.queryParameters, {
        'ratingKey': '1',
        'key': '/library/metadata/1',
        'state': 'stopped',
        'time': '80000',
        'duration': '360023',
        'X-Plex-Device-Name': 'Jo’s Mac, “Büro”',
      });
    });

    test('a session the server ends is a refusal with its words', () async {
      final fake = _fake(
        (request) => request.url.path == '/:/timeline'
            ? Future.value(_fixture('timeline_terminated'))
            : null,
      );
      final playback = await played(fake);

      await expectLater(
        PlexServer(
          _record(),
          fake.client,
          _app,
        ).report(playback, PlaybackEvent.progress, const Duration(seconds: 10)),
        throwsA(
          isA<MediaServerRefusedPlayback>().having(
            (refusal) => refusal.reason,
            'reason',
            'Admin terminated playback with reason: Go Away',
          ),
        ),
      );
    });

    test('a conversion is stopped by its session, one already gone included; a file played as it '
        'is has none', () async {
      final fake = _fake();
      final server = PlexServer(_record(), fake.client, _app);
      final converted = await played(fake, maxBitrate: 200000);
      final direct = await played(fake);

      await server.stopTranscode(converted);
      final [stop] = fake.requests
          .where((request) => request.url.path.endsWith('/stop'))
          .toList();
      _expectSignedIn(stop);
      expect(stop.url.queryParameters, {'session': converted.sessionId});

      final gone = _fake(
        (request) => request.url.path.endsWith('/stop')
            ? Future.value(http.Response('Not Found', 404))
            : null,
      );
      await PlexServer(_record(), gone.client, _app).stopTranscode(converted);

      fake.requests.clear();
      await server.stopTranscode(direct);
      expect(fake.requests, isEmpty);
    });

    test('a picture is Plex\'s, scaled to the width asked for', () async {
      final fake = _fake();

      final bytes = await PlexServer(
        _record(),
        fake.client,
        _app,
      ).image('/library/metadata/1/thumb/1797109791', width: 300);

      expect(bytes, onePixelPng);
      final request = fake.requests.last;
      _expectSignedIn(request);
      expect(request.url.path, '/photo/:/transcode');
      expect(request.url.queryParameters, {
        'url': '/library/metadata/1/thumb/1797109791',
        'width': '300',
        'height': '1200',
        'upscale': '0',
      });
      expect(request.headers['accept'], 'image/*');

      // A cast picture on another host goes to the server too, which fetches it: the app never
      // asks that host.
      await PlexServer(
        _record(),
        fake.client,
        _app,
      ).image('https://images.example.net/people/12.jpg', width: 200);
      final outside = fake.requests.last;
      _expectSignedIn(outside);
      expect(outside.url.path, '/photo/:/transcode');
      expect(
        outside.url.queryParameters['url'],
        'https://images.example.net/people/12.jpg',
      );
      expect(fake.requests.map((request) => request.url.host).toSet(), {
        _address.host,
      });

      final notAPicture = _fake(
        (request) => request.url.path == '/photo/:/transcode'
            ? Future.value(jsonAnswer({'MediaContainer': {}}))
            : null,
      );
      await expectLater(
        PlexServer(_record(), notAPicture.client, _app).image('/x', width: 300),
        throwsA(isA<FormatException>()),
      );
    });

    test('signing out ends the account\'s sign-in at plex.tv with the account token, which no '
        'server gets', () async {
      final fake = FakeServer((request) async => jsonAnswer({'success': true}));

      await PlexServer(_record(), fake.client, _app).signOut();

      final [request] = fake.requests;
      expect(request.method, 'DELETE');
      expect(request.url.origin, 'https://plex.tv');
      expect(request.url.path, '/api/v2/users/signout');
      expect(request.headers['x-plex-token'], 'token-1');
      _expectNamed(request);
    });

    test(
      'a sign-in plex.tv no longer takes has ended; none to end sends nothing',
      () async {
        final refused = FakeServer((request) async => http.Response('', 401));
        await PlexServer(_record(), refused.client, _app).signOut();

        final none = FakeServer((request) async => http.Response('', 200));
        await PlexServer(
          _record(accountToken: null),
          none.client,
          _app,
        ).signOut();
        expect(none.requests, isEmpty);

        final failing = FakeServer((request) async => http.Response('', 500));
        await expectLater(
          PlexServer(_record(), failing.client, _app).signOut(),
          throwsA(isA<FormatException>()),
        );
      },
    );
  });
}
