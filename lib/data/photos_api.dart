import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/photo_items.dart';

/// A photo as a library's timeline lists it.
class Photo implements SourcePhoto {
  const Photo({
    required this.id,
    required this.takenAt,
    required this.width,
    required this.height,
  });

  final int id;
  @override
  final DateTime takenAt;
  @override
  final int width;
  @override
  final int height;

  @override
  String get key => '$id';
}

/// What the server knows of one photo.
class PhotoDetails {
  const PhotoDetails({
    required this.photo,
    required this.fileName,
    required this.albumName,
    required this.camera,
    required this.hasLocation,
  });

  final SourcePhoto photo;
  final String fileName;
  final String albumName;
  final String? camera;

  /// Whether its file says where it was taken.
  final bool hasLocation;
}

/// What a library's timeline can keep to: its photos' cameras by name, and their years, the newest
/// first.
class PhotoFilterValues {
  const PhotoFilterValues({required this.cameras, required this.years});

  final List<String> cameras;
  final List<int> years;
}

/// Which of a library's photos its timeline keeps to: every one, or those of a [camera], of a
/// [year], or of both.
class PhotoFilters {
  const PhotoFilters({this.camera, this.year});

  static const none = PhotoFilters();

  final String? camera;
  final int? year;

  /// Whether a filter is on.
  bool get any => camera != null || year != null;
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

/// An album in a list: a folder of the disk.
class PhotoAlbum implements SourceAlbum {
  const PhotoAlbum({
    required this.id,
    required this.name,
    required this.totalPhotoCount,
    required this.coverPhotoId,
  });

  final int id;
  @override
  final String name;
  @override
  final int totalPhotoCount;

  /// Whose thumbnail stands for it; null without any photo.
  final int? coverPhotoId;

  @override
  String get key => '$id';

  @override
  String? get coverPhotoKey => switch (coverPhotoId) {
    final id? => '$id',
    null => null,
  };
}

/// An album: the albums in it, and the photos directly in it counted, all of them and those the
/// device is shown.
class PhotoAlbumContents {
  const PhotoAlbumContents({
    required this.photoCount,
    required this.listedCount,
    required this.albums,
  });

  final int photoCount;
  final int listedCount;
  final List<SourceAlbum> albums;
}

/// The photo routes; a failure throws as [ApiClient]'s calls do.
class PhotosApi {
  const PhotosApi(this._client);

  final ApiClient _client;

  /// Where photo [id]'s small JPEG is.
  static String thumbnailPath(int id) => '/api/v1/photos/items/$id/thumbnail';

  /// Where photo [id]'s original is.
  static String originalPath(int id) => '/api/v1/photos/items/$id/file';

  /// How long an original may take: several megabytes on a slow mobile connection.
  static const originalTimeout = Duration(seconds: 60);

  Future<PhotoDetails> detailsOf(int id, String sessionToken) async {
    final json = await _client.getJson(
      '/api/v1/photos/items/$id',
      bearer: sessionToken,
    );
    return switch (json) {
      {
        'file_name': final String fileName,
        'album_name': final String albumName,
        'camera': final String? camera,
        'has_location': final bool hasLocation,
      } =>
        PhotoDetails(
          photo: _photo(json),
          fileName: fileName,
          albumName: albumName,
          camera: camera,
          hasLocation: hasLocation,
        ),
      _ => throw const FormatException("Not a photo's details."),
    };
  }

  /// What library [libraryId]'s photos can be filtered by.
  Future<PhotoFilterValues> filtersOf(
    int libraryId,
    String sessionToken,
  ) async {
    final json = await _client.getJson(
      _path('libraries/$libraryId/filters', const {}),
      bearer: sessionToken,
    );
    if (json
        case {
          'cameras': final List<Object?> cameras,
          'years': final List<Object?> years,
        }
        when cameras.every((one) => one is String) &&
            years.every((one) => one is int)) {
      return PhotoFilterValues(cameras: cameras.cast(), years: years.cast());
    }
    throw const FormatException("Not a photo library's filters.");
  }

  /// Library [libraryId]'s photos that [filters] keep, counted by month; without [heic], its HEIC
  /// photos count only into [PhotoMonths.photoCount].
  Future<PhotoMonths> monthsOf(
    int libraryId,
    String sessionToken, {
    required bool heic,
    PhotoFilters filters = PhotoFilters.none,
  }) async {
    final json = await _client.getJson(
      _path('libraries/$libraryId/months', {
        if (!heic) 'heic': 'false',
        ..._named(filters),
      }),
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
  /// that [monthsOf] counts with the same [heic] and [filters].
  Future<List<Photo>> photosOf(
    int libraryId,
    String sessionToken, {
    required bool heic,
    required int offset,
    required int limit,
    PhotoFilters filters = PhotoFilters.none,
  }) => _photos(
    'libraries/$libraryId/items',
    sessionToken,
    heic: heic,
    offset: offset,
    limit: limit,
    filters: filters,
  );

  static Map<String, String> _named(PhotoFilters filters) => {
    'camera': ?filters.camera,
    'year': ?filters.year?.toString(),
  };

  /// Library [libraryId]'s top albums, by name.
  Future<List<PhotoAlbum>> albumsOf(int libraryId, String sessionToken) async =>
      _albums(
        await _client.getJson(
          _path('libraries/$libraryId/albums', const {}),
          bearer: sessionToken,
        ),
      );

  /// What album [albumId] holds; without [heic], its HEIC photos count only into
  /// [PhotoAlbumContents.photoCount].
  Future<PhotoAlbumContents> albumOf(
    int albumId,
    String sessionToken, {
    required bool heic,
  }) async {
    final json = await _client.getJson(
      _path('albums/$albumId', {if (!heic) 'heic': 'false'}),
      bearer: sessionToken,
    );
    return switch (json) {
      {
        'photo_count': final int photoCount,
        'listed_count': final int listedCount,
        'albums': final Object? albums,
      } =>
        PhotoAlbumContents(
          photoCount: photoCount,
          listedCount: listedCount,
          albums: _albums(albums),
        ),
      _ => throw const FormatException('Not an album.'),
    };
  }

  /// [limit] of the photos directly in album [albumId], oldest first, from the one at [offset].
  Future<List<Photo>> photosOfAlbum(
    int albumId,
    String sessionToken, {
    required bool heic,
    required int offset,
    required int limit,
  }) => _photos(
    'albums/$albumId/items',
    sessionToken,
    heic: heic,
    offset: offset,
    limit: limit,
  );

  Future<List<Photo>> _photos(
    String list,
    String sessionToken, {
    required bool heic,
    required int offset,
    required int limit,
    PhotoFilters filters = PhotoFilters.none,
  }) async {
    final json = await _client.getJson(
      _path(list, {
        if (!heic) 'heic': 'false',
        ..._named(filters),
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

  static List<PhotoAlbum> _albums(Object? json) => switch (json) {
    final List<Object?> albums => [for (final album in albums) _album(album)],
    _ => throw const FormatException('Not a list of albums.'),
  };

  static PhotoAlbum _album(Object? json) => switch (json) {
    {
      'id': final int id,
      'name': final String name,
      'total_photo_count': final int totalPhotoCount,
      'cover_photo_id': final int? coverPhotoId,
    } =>
      PhotoAlbum(
        id: id,
        name: name,
        totalPhotoCount: totalPhotoCount,
        coverPhotoId: coverPhotoId,
      ),
    _ => throw const FormatException('Not an album in a list.'),
  };

  static String _path(String list, Map<String, String> parameters) => Uri(
    path: '/api/v1/photos/$list',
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
    {
      'id': final int id,
      'taken_at': final String takenAt,
      'width': final int width,
      'height': final int height,
    } =>
      Photo(
        id: id,
        takenAt: DateTime.parse('${takenAt}Z'),
        width: width,
        height: height,
      ),
    _ => throw const FormatException('Not a photo.'),
  };
}
