import 'dart:typed_data';

import 'package:bookserver/data/photo_items.dart';
import 'package:bookserver/data/photos_api.dart'
    show
        PhotoAlbumContents,
        PhotoDetails,
        PhotoFilterValues,
        PhotoFilters,
        PhotoMonths;

/// A server the photo screens read from. What it answers — an album, a photo — is only good for
/// asking the same source again. One that has more to show implements [PhotoTimelineSource] or
/// [PhotoDetailsSource] too, and the screens offer that only then.
abstract interface class PhotoSource {
  /// Tells its server apart from every other, by equality: two servers may use the same keys.
  Object get id;

  /// Library [libraryKey]'s top albums, by name.
  Future<List<SourceAlbum>> albums(String libraryKey);

  /// The albums in [album], and its own photos counted.
  Future<PhotoAlbumContents> contentsOf(SourceAlbum album);

  /// [limit] of the photos directly in [album], oldest first, from the one at [offset].
  Future<List<SourcePhoto>> photosIn(
    SourceAlbum album, {
    required int offset,
    required int limit,
  });

  /// A small picture of the photo [photoKey].
  Future<Uint8List> thumbnail(String photoKey);

  /// The photo [photoKey] in full.
  Future<Uint8List> original(String photoKey);
}

/// A source that lists a whole library by the time its photos were taken.
abstract interface class PhotoTimelineSource implements PhotoSource {
  /// What library [libraryKey]'s photos can be filtered by.
  Future<PhotoFilterValues> filtersOf(String libraryKey);

  /// Library [libraryKey]'s photos that [filters] keep, counted by month.
  Future<PhotoMonths> monthsOf(
    String libraryKey, {
    PhotoFilters filters = PhotoFilters.none,
  });

  /// [limit] of library [libraryKey]'s photos, newest first, from the one at [offset] in the list
  /// that [monthsOf] counts with the same [filters].
  Future<List<SourcePhoto>> photosOf(
    String libraryKey, {
    required int offset,
    required int limit,
    PhotoFilters filters = PhotoFilters.none,
  });
}

/// A source that knows more of a photo than its lists tell.
abstract interface class PhotoDetailsSource implements PhotoSource {
  Future<PhotoDetails> detailsOf(String photoKey);
}
