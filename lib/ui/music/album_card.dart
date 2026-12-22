import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/download_badge.dart';
import 'package:bookserver/ui/music/album_cover.dart';
import 'package:bookserver/ui/music/album_screen.dart';
import 'package:bookserver/ui/music/music_menu.dart';
import 'package:bookserver/ui/music/music_names.dart';
import 'package:material_ui/material_ui.dart';

/// An album's card: its cover, title and artist, and where its download stands. A tap opens its
/// tracks; a long press or a right-click offers to queue it, put it on a playlist, or download it —
/// and an admin to find its details on MusicBrainz, or forget them.
class AlbumCard extends StatelessWidget {
  const AlbumCard({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.audiobooks,
    required this.mediaServers,
    required this.album,
    required this.onDetailsChanged,
    this.library,
    this.libraries,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final AudiobookPlayer audiobooks;
  final MediaServersController mediaServers;
  final MusicAlbum album;

  /// The album was matched to a MusicBrainz release, or its match forgotten, from the card's menu.
  final VoidCallback onDetailsChanged;

  /// The library it is browsed in, and every library, for the sidebar of its screen; none from a
  /// search.
  final Library? library;
  final List<Library>? libraries;

  MusicListKey get _key => (kind: MusicListKind.album, id: album.id);

  @override
  Widget build(BuildContext context) => Builder(
    // The menu needs the card's own context, to open over it.
    builder: (cardContext) => CoverCard(
      cover: AlbumCover(
        session: session,
        albumId: album.id,
        hasCover: album.hasCover,
        downloads: downloads,
      ),
      name: album.title,
      detail: albumArtistName(context, album),
      badge: DownloadBadge.music(downloads: downloads, music: _key),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AlbumScreen(
            session: session,
            catalogs: catalogs,
            account: account,
            downloads: downloads,
            audiobooks: audiobooks,
            mediaServers: mediaServers,
            album: album,
            library: library,
            libraries: libraries,
          ),
        ),
      ),
      onLongPress: () => offerMusicMenu(
        cardContext,
        session: session,
        player: audiobooks,
        load: albumTracks(session, album.id, downloads: downloads),
        more: [
          ...musicDownloadItems(
            cardContext,
            downloads: downloads,
            key: _key,
            name: album.title,
            download: () => downloads.downloadAlbum(album),
          ),
          ...albumDetailsItems(
            cardContext,
            session: session,
            account: account,
            downloads: downloads,
            album: album,
            onChanged: (_) => onDetailsChanged(),
          ),
        ],
      ),
    ),
  );
}
