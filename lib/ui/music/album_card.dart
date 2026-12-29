import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/music_items.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/download_badge.dart';
import 'package:bookserver/ui/music/album_cover.dart';
import 'package:bookserver/ui/music/album_screen.dart';
import 'package:bookserver/ui/music/music_menu.dart';
import 'package:bookserver/ui/music/music_names.dart';
import 'package:bookserver/ui/music/music_place.dart';
import 'package:material_ui/material_ui.dart';

/// An album's card: its cover, title and artist, and where its download stands. A tap opens its
/// tracks; a long press or a right-click offers to queue it, and what [albumItems] does.
class AlbumCard extends StatelessWidget {
  const AlbumCard({
    super.key,
    required this.place,
    required this.album,
    required this.onDetailsChanged,
  });

  final MusicPlace place;
  final Album album;

  /// The album was matched to a MusicBrainz release, or its match forgotten, from the card's menu.
  final VoidCallback onDetailsChanged;

  @override
  Widget build(BuildContext context) => Builder(
    // The menu needs the card's own context, to open over it.
    builder: (cardContext) => CoverCard(
      cover: AlbumCover(
        source: place.source,
        albumKey: album.key,
        hasCover: album.hasCover,
      ),
      name: album.title,
      detail: albumArtistName(context, album),
      badge: switch (album) {
        MusicAlbum(:final id) => DownloadBadge.music(
          downloads: place.downloads,
          music: (kind: MusicListKind.album, id: id),
        ),
        _ => null,
      },
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AlbumScreen(place: place, album: album),
        ),
      ),
      onLongPress: () => offerMusicMenu(
        cardContext,
        source: place.source,
        player: place.audiobooks,
        load: () => place.source.tracksOf(album),
        more: albumItems(
          cardContext,
          place: place,
          album: album,
          onChanged: (_) => onDetailsChanged(),
        ),
      ),
    ),
  );
}
