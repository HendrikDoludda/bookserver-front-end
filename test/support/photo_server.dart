import 'package:http/http.dart' as http;

import 'fake_server.dart';
import 'images.dart';
import 'screens.dart';

/// A server whose only libraries are the photo library "Trips" (id 4) and the book library "Manga"
/// (id 1). [months] maps each of its months, as "2026-07" and newest first, to how many photos it
/// holds; every photo was taken on its month's 5th and has a thumbnail. [heicCount] more are HEICs,
/// listed nowhere: the server counts them alone. [answer] answers first, where it answers.
class PhotoServer {
  PhotoServer(this.months, {this.heicCount = 0, this.answer});

  Map<String, int> months;
  final int heicCount;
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

  Future<http.Response> _answer(http.Request request) async {
    if (await answer?.call(request) case final early?) {
      return early;
    }
    final listed = months.values.fold(0, (sum, count) => sum + count);
    final path = request.url.path;
    if (path.endsWith('/thumbnail')) {
      return http.Response.bytes(onePixelPng, 200);
    }
    return switch (path) {
      '/api/v1/libraries' => jsonAnswer([
        {'id': 1, 'name': 'Manga', 'series_count': 3},
        {'id': 4, 'name': 'Trips', 'library_type': 'photos'},
      ]),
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
                'id': photo.$1 + 1,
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
