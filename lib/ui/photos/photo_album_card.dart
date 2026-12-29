import 'package:bookserver/data/photo_items.dart';
import 'package:bookserver/data/photo_source.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/photos/photo_images.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// An album's card: its photo, its name, and how many photos lie in it and below it.
class PhotoAlbumCard extends StatelessWidget {
  const PhotoAlbumCard({
    super.key,
    required this.source,
    required this.album,
    required this.onTap,
  });

  final PhotoSource source;
  final SourceAlbum album;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const placeholder = CoverPlaceholder(icon: Icons.photo_album_outlined);
    return CoverCard(
      cover: AspectRatio(
        aspectRatio: Covers.albumAspectRatio,
        child: switch (album.coverPhotoKey) {
          final photo? => Image(
            image: thumbnailOf(source, photo),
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
