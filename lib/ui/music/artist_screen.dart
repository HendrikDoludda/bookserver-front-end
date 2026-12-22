import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/count_line.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/music/album_card.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// The albums [artist] leads, oldest first: in [library] when browsed in one, with the
/// [libraries] to switch to beside them; in every library from a search.
class ArtistScreen extends StatefulWidget {
  const ArtistScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.audiobooks,
    required this.mediaServers,
    required this.artist,
    this.library,
    this.libraries,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final AudiobookPlayer audiobooks;
  final MediaServersController mediaServers;
  final ArtistName artist;
  final Library? library;
  final List<Library>? libraries;

  @override
  State<ArtistScreen> createState() => _ArtistScreenState();
}

class _ArtistScreenState extends State<ArtistScreen> {
  /// Loads the albums again, keeping the ones on screen: an album's details changed.
  final _reloads = ValueNotifier(0);

  SessionController get session => widget.session;
  CatalogController get catalogs => widget.catalogs;
  AccountController get account => widget.account;
  DownloadsController get downloads => widget.downloads;
  AudiobookPlayer get audiobooks => widget.audiobooks;
  MediaServersController get mediaServers => widget.mediaServers;
  ArtistName get artist => widget.artist;

  @override
  void dispose() {
    _reloads.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final library = widget.library;
    final libraries = widget.libraries;
    return ListScreen<MusicAlbum>(
      title: artist.name,
      emptyKey: 'music.artist_albums_empty',
      reloadKey: 'browse.reload',
      reloadOn: _reloads,
      load: () => session.authorized(
        (api, token) =>
            MusicApi(api)
                .albumsOfArtist(artist.id, token, libraryId: library?.id),
      ),
      actions: [
        UserMenu(
          session: session,
          catalogs: catalogs,
          account: account,
          downloads: downloads,
          mediaServers: mediaServers,
        ),
      ],
      sidebar: library != null && libraries != null
          ? LibrarySidebar(
              session: session,
              catalogs: catalogs,
              account: account,
              downloads: downloads,
              audiobooks: audiobooks,
              mediaServers: mediaServers,
              libraries: libraries,
              current: library,
            )
          : null,
      builder: (context, albums) => withCountLine(
        context.plural('music.album_count', albums.length),
        CoverGrid(
          itemCount: albums.length,
          withDetail: true,
          aspectRatio: Covers.albumAspectRatio,
          itemBuilder: (context, index) => AlbumCard(
            session: session,
            catalogs: catalogs,
            account: account,
            downloads: downloads,
            audiobooks: audiobooks,
            mediaServers: mediaServers,
            album: albums[index],
            onDetailsChanged: () => _reloads.value++,
            library: library,
            libraries: libraries,
          ),
        ),
      ),
    );
  }
}
