import 'package:bookserver/data/photos_api.dart';
import 'package:bookserver/ui/photos/photo_pages.dart';

/// What an album holds, and the photos directly in it, oldest first.
class AlbumPages extends PhotoPages<PhotoAlbumContents> {
  AlbumPages({
    required Future<PhotoAlbumContents> Function() loadContents,
    required super.loadPhotos,
  }) : super(loadHead: loadContents);

  @override
  int countIn(PhotoAlbumContents head) => head.listedCount;
}
