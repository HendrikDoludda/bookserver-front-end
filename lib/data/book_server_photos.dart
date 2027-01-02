import 'dart:typed_data';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/heic_support.dart';
import 'package:bookserver/data/photo_items.dart';
import 'package:bookserver/data/photo_source.dart';
import 'package:bookserver/data/photos_api.dart';
import 'package:bookserver/data/session_controller.dart';

/// The book server's photos, asked for with [session]. It is told whether this device displays
/// HEIC photos, and lists none where it doesn't.
class BookServerPhotos implements PhotoTimelineSource, PhotoDetailsSource {
  const BookServerPhotos(this.session);

  final SessionController session;

  @override
  Object get id => switch (session.stage) {
    LoggedIn(:final server) => server,
    _ => BookServerPhotos,
  };

  @override
  Future<PhotoFilterValues> filtersOf(String libraryKey) => session.authorized(
    (api, token) => PhotosApi(api).filtersOf(int.parse(libraryKey), token),
  );

  @override
  Future<PhotoMonths> monthsOf(
    String libraryKey, {
    PhotoFilters filters = PhotoFilters.none,
  }) async {
    final heic = await HeicSupport.check();
    return session.authorized(
      (api, token) => PhotosApi(api)
          .monthsOf(int.parse(libraryKey), token, heic: heic, filters: filters),
    );
  }

  @override
  Future<List<Photo>> photosOf(
    String libraryKey, {
    required int offset,
    required int limit,
    PhotoFilters filters = PhotoFilters.none,
  }) async {
    final heic = await HeicSupport.check();
    return session.authorized(
      (api, token) => PhotosApi(api).photosOf(
        int.parse(libraryKey),
        token,
        heic: heic,
        offset: offset,
        limit: limit,
        filters: filters,
      ),
    );
  }

  @override
  Future<List<PhotoAlbum>> albums(String libraryKey) => session.authorized(
    (api, token) => PhotosApi(api).albumsOf(int.parse(libraryKey), token),
  );

  @override
  Future<PhotoAlbumContents> contentsOf(SourceAlbum album) async {
    final heic = await HeicSupport.check();
    return session.authorized(
      (api, token) =>
          PhotosApi(api).albumOf(int.parse(album.key), token, heic: heic),
    );
  }

  @override
  Future<List<Photo>> photosIn(
    SourceAlbum album, {
    required int offset,
    required int limit,
  }) async {
    final heic = await HeicSupport.check();
    return session.authorized(
      (api, token) => PhotosApi(api).photosOfAlbum(
        int.parse(album.key),
        token,
        heic: heic,
        offset: offset,
        limit: limit,
      ),
    );
  }

  @override
  Future<PhotoDetails> detailsOf(String photoKey) => session.authorized(
    (api, token) => PhotosApi(api).detailsOf(int.parse(photoKey), token),
  );

  @override
  Future<Uint8List> thumbnail(String photoKey) =>
      _bytes(PhotosApi.thumbnailPath(int.parse(photoKey)));

  @override
  Future<Uint8List> original(String photoKey) => _bytes(
    PhotosApi.originalPath(int.parse(photoKey)),
    timeout: PhotosApi.originalTimeout,
  );

  Future<Uint8List> _bytes(
    String path, {
    Duration timeout = ApiClient.defaultTimeout,
  }) => session.authorized(
    (api, token) => api.withTimeout(timeout).getBytes(path, bearer: token),
  );
}
