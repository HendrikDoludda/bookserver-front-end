import 'package:bookserver/data/music_items.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/count_line.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/music/album_card.dart';
import 'package:bookserver/ui/music/music_place.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The albums [artist] leads, oldest first: in [place]'s library when browsed in one, with the
/// libraries to switch to beside them; in every library from a search.
class ArtistScreen extends StatefulWidget {
  const ArtistScreen({super.key, required this.place, required this.artist});

  final MusicPlace place;
  final ArtistCredit artist;

  @override
  State<ArtistScreen> createState() => _ArtistScreenState();
}

class _ArtistScreenState extends State<ArtistScreen> {
  /// Loads the albums again, keeping the ones on screen: an album's details changed.
  final _reloads = ValueNotifier(0);

  @override
  void dispose() {
    _reloads.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final MusicPlace(:source, :library) = widget.place;
    return ListScreen<Album>(
      title: widget.artist.name,
      emptyKey: 'music.artist_albums_empty',
      reloadKey: 'browse.reload',
      reloadOn: _reloads,
      load: () => source.albumsOf(widget.artist, libraryKey: library?.key),
      actions: [widget.place.userMenu()],
      sidebar: widget.place.sidebar,
      builder: (context, albums) => withCountLine(
        context.plural('music.album_count', albums.length),
        CoverGrid(
          itemCount: albums.length,
          withDetail: true,
          aspectRatio: Covers.albumAspectRatio,
          itemBuilder: (context, index) => AlbumCard(
            place: widget.place,
            album: albums[index],
            onDetailsChanged: () => _reloads.value++,
          ),
        ),
      ),
    );
  }
}
