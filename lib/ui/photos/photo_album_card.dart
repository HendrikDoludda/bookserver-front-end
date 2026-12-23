import 'package:bookserver/data/photos_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/server_image.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// An album's card: its photo, its name, and how many photos lie in it and below it.
class PhotoAlbumCard extends StatelessWidget {
  const PhotoAlbumCard({
    super.key,
    required this.session,
    required this.album,
    required this.onTap,
  });

  final SessionController session;
  final PhotoAlbum album;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const placeholder = CoverPlaceholder(icon: Icons.photo_album_outlined);
    return CoverCard(
      cover: AspectRatio(
        aspectRatio: Covers.albumAspectRatio,
        child: switch (album.coverPhotoId) {
          final photo? => Image(
            image: ServerImage(session, PhotosApi.thumbnailPath(photo)),
            fit: BoxFit.cover,
            // The name under the picture says what it shows.
            excludeFromSemantics: true,
            frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
                wasSynchronouslyLoaded || frame != null ? child : placeholder,
            errorBuilder: (context, error, stackTrace) => placeholder,
          ),
          null => placeholder,
        },
      ),
      name: album.name,
      detail: context.plural('photos.photo_count', album.totalPhotoCount),
      onTap: onTap,
    );
  }
}
