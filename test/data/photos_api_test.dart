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
      (read.photo.id, read.fileName, read.albumName, read.camera),
      (7, 'IMG_1.HEIC', 'Trip', 'Apple iPhone 15'),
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
