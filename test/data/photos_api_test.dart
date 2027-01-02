import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/photos_api.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_server.dart';
import '../support/screens.dart';

void main() {
  PhotosApi apiFor(FakeServer server) =>
      PhotosApi(ApiClient(server.client, testOrigin));

  test("reads a library's months, newest first as sent", () async {
    final server = FakeServer(
      (_) async => jsonAnswer({
        'photo_count': 13,
        'listed_count': 12,
        'months': [
          {'month': '2026-08', 'count': 1},
          {'month': '2024-12', 'count': 11},
        ],
      }),
    );

    final months = await apiFor(server).monthsOf(4, 'session-1', heic: true);

    expect((months.photoCount, months.listedCount), (13, 12));
    expect(
      [for (final month in months.months) (month.month, month.count)],
      [(DateTime.utc(2026, 8), 1), (DateTime.utc(2024, 12), 11)],
    );
    final request = server.requests.single;
    expect(request.url.path, '/api/v1/photos/libraries/4/months');
    expect(request.url.queryParameters, isEmpty);
    expect(request.headers['authorization'], 'Bearer session-1');
  });

  test("reads a page of photos, each on the camera's own day", () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        {
          'id': 7,
          'taken_at': '2026-07-31T23:59:59',
          'width': 4032,
          'height': 3024,
          'format': 'heic',
        },
      ]),
    );

    final photos = await apiFor(server)
        .photosOf(4, 'session-1', heic: true, offset: 400, limit: 200);

    expect(photos.single.id, 7);
    expect((photos.single.width, photos.single.height), (4032, 3024));
    expect(photos.single.takenAt, DateTime.utc(2026, 7, 31, 23, 59, 59));
    final request = server.requests.single;
    expect(request.url.path, '/api/v1/photos/libraries/4/items');
    expect(request.url.queryParameters, {'limit': '200', 'offset': '400'});
  });

  test('asks for the lists without HEIC where the device lacks it', () async {
    final server = FakeServer(
      (request) async => request.url.path.endsWith('months')
          ? jsonAnswer({'photo_count': 2, 'listed_count': 0, 'months': []})
          : jsonAnswer([]),
    );

    await apiFor(server).monthsOf(4, 's', heic: false);
    await apiFor(server).photosOf(4, 's', heic: false, offset: 0, limit: 9);

    expect(
      [for (final one in server.requests) one.url.queryParameters['heic']],
      ['false', 'false'],
    );
  });

  test("reads a library's filters, and asks for the lists by them", () async {
    final server = FakeServer(
      (request) async => switch (request.url.pathSegments.last) {
        'filters' => jsonAnswer({
          'cameras': ['Apple iPhone 15', 'Sony A7 & co'],
          'years': [2026, 2024],
        }),
        'months' => jsonAnswer({
          'photo_count': 2,
          'listed_count': 2,
          'months': [],
        }),
        _ => jsonAnswer([]),
      },
    );
    final api = apiFor(server);

    final filters = await api.filtersOf(4, 'session-1');
    expect(filters.cameras, ['Apple iPhone 15', 'Sony A7 & co']);
    expect(filters.years, [2026, 2024]);
    expect(
      server.requests.single.url.path,
      '/api/v1/photos/libraries/4/filters',
    );
    expect(server.requests.single.headers['authorization'], 'Bearer session-1');

    const chosen = PhotoFilters(camera: 'Sony A7 & co', year: 2024);
    await api.monthsOf(4, 's', heic: true, filters: chosen);
    await api.photosOf(
      4,
      's',
      heic: false,
      offset: 0,
      limit: 9,
      filters: const PhotoFilters(year: 2024),
    );
    expect(
      [for (final one in server.requests.skip(1)) one.url.queryParameters],
      [
        {'camera': 'Sony A7 & co', 'year': '2024'},
        {'heic': 'false', 'year': '2024', 'limit': '9', 'offset': '0'},
      ],
    );
  });

  test('refuses filters of another shape', () async {
    for (final answer in <Object>[
      [],
      {'cameras': <Object>[]},
      {
        'cameras': [1],
        'years': <Object>[],
      },
      {
        'cameras': <Object>[],
        'years': ['2026'],
      },
    ]) {
      await expectLater(
        apiFor(FakeServer((_) async => jsonAnswer(answer))).filtersOf(4, 's'),
        throwsFormatException,
        reason: '$answer',
      );
    }
  });

  test('refuses answers of another shape', () async {
    for (final answer in <Object>[
      [],
      {'photo_count': 1, 'listed_count': 1},
      {
        'photo_count': 1,
        'listed_count': 1,
        'months': [
          {'month': 'July', 'count': 1},
        ],
      },
      {
        'photo_count': 1,
        'listed_count': 1,
        'months': [
          {'month': '2026-07'},
        ],
      },
    ]) {
      await expectLater(
        apiFor(FakeServer((_) async => jsonAnswer(answer)))
            .monthsOf(4, 's', heic: true),
        throwsFormatException,
        reason: '$answer',
      );
    }
    for (final answer in <Object>[
      {},
      [
        {'id': 1},
      ],
      [
        {'id': 1, 'taken_at': 'yesterday', 'width': 4, 'height': 3},
      ],
      [
        {'id': 1, 'taken_at': '2026-07-31T23:59:59'},
      ],
    ]) {
      await expectLater(
        apiFor(FakeServer((_) async => jsonAnswer(answer)))
            .photosOf(4, 's', heic: true, offset: 0, limit: 200),
        throwsFormatException,
        reason: '$answer',
      );
    }
  });

  const albumEntry = {
    'id': 3,
    'name': 'Osnabrück',
    'total_photo_count': 13,
    'cover_photo_id': 21,
  };
  const album = {
    'id': 2,
    'name': 'Trips',
    'parent_id': null,
    'photo_count': 5,
    'listed_count': 4,
    'albums': [albumEntry],
  };

  test("reads a library's albums, one without a picture too", () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        albumEntry,
        {...albumEntry, 'id': 4, 'cover_photo_id': null},
      ]),
    );

    final albums = await apiFor(server).albumsOf(4, 'session-1');

    expect(
      [
        for (final one in albums)
          (one.id, one.name, one.totalPhotoCount, one.coverPhotoId),
      ],
      [(3, 'Osnabrück', 13, 21), (4, 'Osnabrück', 13, null)],
    );
    final request = server.requests.single;
    expect(request.url.path, '/api/v1/photos/libraries/4/albums');
    expect(request.url.queryParameters, isEmpty);
    expect(request.headers['authorization'], 'Bearer session-1');
  });

  test('reads an album and a page of its photos', () async {
    final server = FakeServer(
      (request) async => request.url.path.endsWith('/items')
          ? jsonAnswer([
              {
                'id': 7,
                'taken_at': '2026-07-31T23:59:59',
                'width': 4,
                'height': 3,
                'format': 'jpeg',
              },
            ])
          : jsonAnswer(album),
    );

    final read = await apiFor(server).albumOf(2, 'session-1', heic: true);
    expect((read.photoCount, read.listedCount), (5, 4));
    expect(read.albums.single.name, 'Osnabrück');
    final photos = await apiFor(server)
        .photosOfAlbum(2, 'session-1', heic: true, offset: 200, limit: 100);
    expect(photos.single.id, 7);

    expect(
      [for (final one in server.requests) one.url.path],
      ['/api/v1/photos/albums/2', '/api/v1/photos/albums/2/items'],
    );
    expect(server.requests.first.url.queryParameters, isEmpty);
    expect(server.requests.last.url.queryParameters, {
      'limit': '100',
      'offset': '200',
    });
    for (final request in server.requests) {
      expect(request.headers['authorization'], 'Bearer session-1');
    }
  });

  test('asks for an album without HEIC where the device lacks it', () async {
    final server = FakeServer(
      (request) async => request.url.path.endsWith('/items')
          ? jsonAnswer([])
          : jsonAnswer(album),
    );
    await apiFor(server).albumOf(2, 's', heic: false);
    await apiFor(server)
        .photosOfAlbum(2, 's', heic: false, offset: 0, limit: 9);
    expect(
      [for (final one in server.requests) one.url.queryParameters['heic']],
      ['false', 'false'],
    );
  });

  test('refuses albums of another shape', () async {
    PhotosApi answering(Object answer) =>
        apiFor(FakeServer((_) async => jsonAnswer(answer)));
    for (final answer in <Object>[
      {},
      [3],
      [
        {...albumEntry}..remove('name'),
      ],
      [
        {...albumEntry, 'cover_photo_id': 'x'},
      ],
      [
        {...albumEntry, 'total_photo_count': null},
      ],
    ]) {
      await expectLater(
        answering(answer).albumsOf(4, 's'),
        throwsFormatException,
        reason: '$answer',
      );
    }
    for (final answer in <Object>[
      [],
      {...album}..remove('albums'),
      {...album, 'albums': 1},
      {...album, 'listed_count': '4'},
    ]) {
      await expectLater(
        answering(answer).albumOf(2, 's', heic: true),
        throwsFormatException,
        reason: '$answer',
      );
    }
  });

  const details = {
    'id': 7,
    'taken_at': '2026-07-31T23:59:59',
    'width': 4032,
    'height': 3024,
    'format': 'heic',
    'file_name': 'IMG_1.HEIC',
    'album_id': 2,
    'album_name': 'Trip',
    'camera': 'Apple iPhone 15',
    'has_location': true,
  };

  test("reads a photo's details, with and without a camera", () async {
    final server = FakeServer((_) async => jsonAnswer(details));
    final read = await apiFor(server).detailsOf(7, 'session-1');
    expect(
      (read.photo.key, read.fileName, read.albumName, read.camera),
      ('7', 'IMG_1.HEIC', 'Trip', 'Apple iPhone 15'),
    );
    expect(read.hasLocation, isTrue);
    expect(server.requests.single.url.path, '/api/v1/photos/items/7');
    expect(server.requests.single.headers['authorization'], 'Bearer session-1');

    final plain = FakeServer(
      (_) async =>
          jsonAnswer({...details, 'camera': null, 'has_location': false}),
    );
    final without = await apiFor(plain).detailsOf(7, 's');
    expect((without.camera, without.hasLocation), (null, false));
  });

  test('refuses details of another shape', () async {
    for (final answer in <Object>[
      [],
      {...details, 'file_name': 3},
      {...details}..remove('has_location'),
      {...details}..remove('width'),
    ]) {
      await expectLater(
        apiFor(FakeServer((_) async => jsonAnswer(answer))).detailsOf(7, 's'),
        throwsFormatException,
        reason: '$answer',
      );
    }
  });

  test('knows where a thumbnail and an original are', () {
    expect(PhotosApi.originalPath(7), '/api/v1/photos/items/7/file');
    expect(PhotosApi.thumbnailPath(7), '/api/v1/photos/items/7/thumbnail');
  });
}
