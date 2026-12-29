import 'package:bookserver/data/book_server_photos.dart';
import 'package:bookserver/data/photo_source.dart';
import 'package:bookserver/ui/source_place.dart';

/// Where the photo screens are, and the [source] they read from.
class PhotoPlace extends SourcePlace {
  const PhotoPlace({
    required super.session,
    required super.catalogs,
    required super.account,
    required super.downloads,
    required super.audiobooks,
    required super.mediaServers,
    required this.source,
    super.library,
    super.libraries,
    super.sidebar,
  });

  PhotoPlace.bookServer({
    required super.session,
    required super.catalogs,
    required super.account,
    required super.downloads,
    required super.audiobooks,
    required super.mediaServers,
    super.library,
    super.libraries,
  }) : source = BookServerPhotos(session),
       super.bookServer();

  final PhotoSource source;
}
