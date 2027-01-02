import 'package:http/http.dart' as http;

import 'fake_server.dart';
import 'images.dart';
import 'screens.dart';

/// An album of a [PhotoServer]: [photos] of its own, the oldest [firstId], each later one's id one
/// higher and taken a day later from January 1, 2025 on; and [heicCount] more, listed nowhere.
class ServedAlbum {
  ServedAlbum(
    this.id,
    this.name, {
    this.photos = 0,
    this.heicCount = 0,
    this.firstId = 1,
    this.albums = const [],
  });

  final int id;
  final String name;
  int photos;
  final int heicCount;
  final int firstId;
  List<ServedAlbum> albums;

  int get total =>
      albums.fold(photos + heicCount, (sum, album) => sum + album.total);

  int? get cover => photos > 0
      ? firstId
      : albums.map((album) => album.cover).nonNulls.firstOrNull;

  Map<String, Object?> get entry => {
    'id': id,
    'name': name,
    'total_photo_count': total,
    'cover_photo_id': cover,
  };

  /// This album or the one below it with [id].
  ServedAlbum? find(int id) => this.id == id
      ? this
      : albums.map((album) => album.find(id)).nonNulls.firstOrNull;
}

/// A server whose only libraries are the photo library "Trips" (id 4) and the book library "Manga"
/// (id 1). [months] maps each of its months, as "2026-07" and newest first, to how many photos it
/// holds; every photo was taken on its month's 5th and has a thumbnail. [heicCount] more are HEICs,
/// listed nowhere: the server counts them alone. Each month is of one camera where [cameras] names
/// it. [albums] are its top albums. [answer] answers first, where it answers.
class PhotoServer {
  PhotoServer(
    this.months, {
    this.heicCount = 0,
    this.camera = 'Apple iPhone 15',
    this.firstId = 1,
    this.albums = const [],
    this.cameras = const {},
    this.answer,
  });

  Map<String, int> months;
  final int heicCount;

  /// Every photo's camera; without one, a photo holds no location either.
  final String? camera;

  /// The newest photo's id, each older one's one higher: lower, photos were added at the front.
  int firstId;
  List<ServedAlbum> albums;

  /// The camera of each month's photos.
  Map<String, String> cameras;
  Future<http.Response?> Function(http.Request request)? answer;

  late final server = bookServer(_answer);

  /// The offsets of the pages asked for, in order.
  List<int> get offsets => [
    for (final request in server.requests)
      if (request.url.path.endsWith('/items'))
        int.parse(request.url.queryParameters['offset']!),
  ];

  /// The ids of the photos whose thumbnails were asked for.
  Set<int> get thumbnails => {
    for (final request in server.requests)
      if (request.url.path.endsWith('/thumbnail'))
        int.parse(request.url.pathSegments[4]),
  };

  /// The ids of the photos whose originals were asked for, in order.
  List<int> get originals => [
    for (final request in server.requests)
      if (request.url.path.endsWith('/file'))
        int.parse(request.url.pathSegments[4]),
  ];

  Future<http.Response> _answer(http.Request request) async {
    if (await answer?.call(request) case final early?) {
      return early;
    }
    final query = request.url.queryParameters;
    final months = {
      for (final MapEntry(:key, :value) in this.months.entries)
        if ((query['year'] == null || key.startsWith('${query['year']}-')) &&
            (query['camera'] == null || cameras[key] == query['camera']))
          key: value,
    };
    final listed = months.values.fold(0, (sum, count) => sum + count);
    final path = request.url.path;
    if (path.endsWith('/thumbnail') || path.endsWith('/file')) {
      return http.Response.bytes(onePixelPng, 200);
    }
    final item = RegExp(r'^/api/v1/photos/items/(\d+)$').firstMatch(path);
    if (item != null) {
      return jsonAnswer({
        'id': int.parse(item[1]!),
        'taken_at': '2026-07-05T12:00:00',
        'width': 5712,
        'height': 4284,
        'format': 'heic',
        'file_name': 'IMG_${item[1]}.HEIC',
        'album_id': 1,
        'album_name': 'Beach',
        'camera': camera,
        'has_location': camera != null,
      });
    }
    final inAlbum = RegExp(r'^/api/v1/photos/albums/(\d+)(/items)?$')
        .firstMatch(path);
    if (inAlbum != null) {
      final id = int.parse(inAlbum[1]!);
      final album = albums.map((one) => one.find(id)).nonNulls.firstOrNull;
      if (album == null) {
        return notFound();
      }
      if (inAlbum[2] == null) {
        return jsonAnswer({
          'id': album.id,
          'name': album.name,
          'parent_id': null,
          'photo_count': album.photos + album.heicCount,
          'listed_count': album.photos,
          'albums': [for (final one in album.albums) one.entry],
        });
      }
      return jsonAnswer(
        [
              for (var photo = 0; photo < album.photos; photo++)
                {
                  'id': album.firstId + photo,
                  'taken_at': DateTime.utc(
                    2025,
                    1,
                    1 + photo,
                    12,
                  ).toIso8601String().substring(0, 19),
                  'width': 4,
                  'height': 3,
                  'format': 'jpeg',
                },
            ]
            .skip(int.parse(request.url.queryParameters['offset']!))
            .take(int.parse(request.url.queryParameters['limit']!))
            .toList(),
      );
    }
    return switch (path) {
      '/api/v1/photos/libraries/4/albums' => jsonAnswer([
        for (final album in albums) album.entry,
      ]),
      '/api/v1/libraries' => jsonAnswer([
        {'id': 1, 'name': 'Manga', 'series_count': 3},
        {'id': 4, 'name': 'Trips', 'library_type': 'photos'},
      ]),
      '/api/v1/photos/libraries/4/filters' => jsonAnswer({
        'cameras': {...cameras.values}.toList()..sort(),
        'years': [
          ...{
            for (final month in this.months.keys)
              int.parse(month.split('-').first),
          },
        ],
      }),
      '/api/v1/photos/libraries/4/months' => jsonAnswer({
        'photo_count': listed + heicCount,
        'listed_count': listed,
        'months': [
          for (final MapEntry(:key, :value) in months.entries)
            {'month': key, 'count': value},
        ],
      }),
      '/api/v1/photos/libraries/4/items' => jsonAnswer(
        [
              for (final MapEntry(:key, :value) in months.entries)
                for (var photo = 0; photo < value; photo++) key,
            ].indexed
            .map(
              (photo) => {
                'id': photo.$1 + firstId,
                'taken_at': '${photo.$2}-05T12:00:00',
                'width': 4,
                'height': 3,
                'format': 'jpeg',
              },
            )
            .skip(int.parse(request.url.queryParameters['offset']!))
            .take(int.parse(request.url.queryParameters['limit']!))
            .toList(),
      ),
      _ => notFound(),
    };
  }
}
