import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/server_image.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// An album's square cover — from the device while the album is downloaded in [downloads] — the
/// placeholder while it loads, and in its place when the album has none ([hasCover] false).
class AlbumCover extends StatelessWidget {
  const AlbumCover({
    super.key,
    required this.session,
    required this.albumId,
    this.hasCover = true,
    this.downloads,
  });

  final SessionController session;
  final int albumId;
  final bool hasCover;
  final DownloadsController? downloads;

  /// The image an [AlbumCover] shows, as the image cache knows it.
  static ImageProvider imageOf(SessionController session, int albumId) =>
      ResizeImage(
        ServerImage(session, MusicApi.albumCoverPath(albumId)),
        width: Covers.decodeWidth,
      );

  @override
  Widget build(BuildContext context) {
    final stored = downloads?.storedMusic((
      kind: MusicListKind.album,
      id: albumId,
    ));
    final file = stored?.cover;
    return AspectRatio(
      aspectRatio: Covers.albumAspectRatio,
      child: hasCover && (stored == null || file != null)
          ? Image(
              image: file != null
                  ? ResizeImage(FileImage(file), width: Covers.decodeWidth)
                  : imageOf(session, albumId),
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
