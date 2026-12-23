import 'package:bookserver/data/api_client.dart';

/// A photo as a library's timeline lists it.
class Photo {
  const Photo({required this.id, required this.takenAt});

  final int id;

  /// When it was taken on the camera's own clock, whose time zone nobody knows: kept as UTC, so no
  /// device moves it to another day.
  final DateTime takenAt;
}

/// A month, its first day at midnight UTC, and how many of a library's photos it holds.
class PhotoMonth {
  const PhotoMonth({required this.month, required this.count});

  final DateTime month;
  final int count;
}

/// A library's photos counted: all of them, those the device is shown, and those by month, newest
/// first.
class PhotoMonths {
  const PhotoMonths({
    required this.photoCount,
    required this.listedCount,
    required this.months,
  });

  final int photoCount;
  final int listedCount;
  final List<PhotoMonth> months;
}

/// The photo routes; a failure throws as [ApiClient]'s calls do.
class PhotosApi {
  const PhotosApi(this._client);

  final ApiClient _client;

  /// Where photo [id]'s small JPEG is.
  static String thumbnailPath(int id) => '/api/v1/photos/items/$id/thumbnail';

  /// Library [libraryId]'s photos counted, by month; without [heic], its HEIC photos count only
  /// into [PhotoMonths.photoCount].
  Future<PhotoMonths> monthsOf(
    int libraryId,
    String sessionToken, {
    required bool heic,
  }) async {
    final json = await _client.getJson(
      _path(libraryId, 'months', {if (!heic) 'heic': 'false'}),
      bearer: sessionToken,
    );
    return switch (json) {
      {
        'photo_count': final int photoCount,
        'listed_count': final int listedCount,
        'months': final List<Object?> months,
      } =>
        PhotoMonths(
          photoCount: photoCount,
          listedCount: listedCount,
          months: [for (final month in months) _month(month)],
        ),
      _ => throw const FormatException("Not a library's months."),
    };
  }

  /// [limit] of library [libraryId]'s photos, newest first, from the one at [offset] in the list
  /// that [monthsOf] counts with the same [heic].
  Future<List<Photo>> photosOf(
    int libraryId,
    String sessionToken, {
    required bool heic,
    required int offset,
    required int limit,
  }) async {
    final json = await _client.getJson(
      _path(libraryId, 'items', {
        if (!heic) 'heic': 'false',
        'limit': '$limit',
        'offset': '$offset',
      }),
      bearer: sessionToken,
    );
    if (json is! List<Object?>) {
      throw const FormatException('Not a list of photos.');
    }
    return [for (final entry in json) _photo(entry)];
  }

  static String _path(
    int libraryId,
    String list,
    Map<String, String> parameters,
  ) => Uri(
    path: '/api/v1/photos/libraries/$libraryId/$list',
    queryParameters: parameters.isEmpty ? null : parameters,
  ).toString();

  static PhotoMonth _month(Object? json) => switch (json) {
    {'month': final String month, 'count': final int count} => PhotoMonth(
      month: DateTime.parse('$month-01T00:00:00Z'),
      count: count,
    ),
    _ => throw const FormatException('Not a month.'),
  };

  static Photo _photo(Object? json) => switch (json) {
    {'id': final int id, 'taken_at': final String takenAt} => Photo(
      id: id,
      takenAt: DateTime.parse('${takenAt}Z'),
    ),
    _ => throw const FormatException('Not a photo.'),
  };
}
