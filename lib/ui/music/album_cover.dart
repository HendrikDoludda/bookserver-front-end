import 'package:bookserver/data/book_server_music.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/music_source.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/source_image.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The square cover of the album [albumKey] on [source] — from the device while the album is
/// downloaded, drawn again as its download changes — the placeholder while it loads, and in its
/// place when the album has none ([hasCover] false).
class AlbumCover extends StatelessWidget {
  const AlbumCover({
    super.key,
    required this.source,
    required this.albumKey,
    this.hasCover = true,
  });

  final MusicSource source;
  final String albumKey;
  final bool hasCover;

  /// The image an [AlbumCover] shows, as the image cache knows it.
  static ImageProvider imageOf(MusicSource source, String albumKey) =>
      ResizeImage(
        SourceImage(
          of: (source.id, 'album cover', albumKey),
          load: () => source.cover(albumKey, width: Covers.decodeWidth),
        ),
        width: Covers.decodeWidth,
      );

  /// Drops the album [albumKey]'s cover from the image cache, so it loads again where it shows
  /// next: a match or a forget changes the picture but not its key.
  static Future<void> forget(MusicSource source, String albumKey) =>
      imageOf(source, albumKey).evict();

  @override
  Widget build(BuildContext context) => switch (source) {
    final BookServerMusic music when music.downloads != null =>
      ListenableBuilder(
        listenable: music.downloads!,
        builder: (context, _) => _cover(music.storedAlbum(albumKey)),
      ),
    _ => _cover(null),
  };

  Widget _cover(StoredMusicList? stored) {
    final file = stored?.cover;
    return AspectRatio(
      aspectRatio: Covers.albumAspectRatio,
      child: hasCover && (stored == null || file != null)
          ? Image(
              image: file != null
                  ? ResizeImage(FileImage(file), width: Covers.decodeWidth)
                  : imageOf(source, albumKey),
              fit: BoxFit.cover,
              // The title next to the cover says what it shows.
              excludeFromSemantics: true,
              frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
                  wasSynchronouslyLoaded || frame != null
                  ? child
                  : const CoverPlaceholder(icon: Icons.album),
              errorBuilder: (context, error, stackTrace) =>
                  const CoverPlaceholder(icon: Icons.album),
            )
          : const CoverPlaceholder(icon: Icons.album),
    );
  }
}
