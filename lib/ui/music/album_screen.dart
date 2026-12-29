import 'dart:async';
import 'dart:math' as math;

import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/music_items.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/detail_header.dart';
import 'package:bookserver/ui/duration_text.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/metadata_source.dart';
import 'package:bookserver/ui/music/album_cover.dart';
import 'package:bookserver/ui/music/artist_screen.dart';
import 'package:bookserver/ui/music/music_menu.dart';
import 'package:bookserver/ui/music/music_names.dart';
import 'package:bookserver/ui/music/music_place.dart';
import 'package:bookserver/ui/music/track_row.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// An album: its cover, title, artist — who opens their albums — year, number of tracks and
/// length, and MusicBrainz's type and genres; Play and Shuffle; then its tracks, under a heading for
/// each disc when it has several, the one playing marked. A track plays the album from there; its
/// menu queues it or puts it on a playlist, as the app bar's does the whole album — and for an
/// admin finds its details on MusicBrainz, or forgets them.
class AlbumScreen extends StatefulWidget {
  const AlbumScreen({super.key, required this.place, required this.album});

  final MusicPlace place;
  final Album album;

  @override
  State<AlbumScreen> createState() => _AlbumScreenState();
}

class _AlbumScreenState extends State<AlbumScreen> {
  /// The album as the server last answered it: a match or a forget changes it.
  late Album album = widget.album;

  MusicPlace get place => widget.place;
  AudiobookPlayer get audiobooks => place.audiobooks;

  @override
  Widget build(BuildContext context) {
    return ListScreen<Track>(
      title: album.title,
      // An album holds at least one track: the server drops one whose last track went.
      emptyKey: 'music.albums_empty',
      buildEmpty: true,
      reloadKey: 'browse.reload',
      load: () => place.source.tracksOf(album),
      actions: [
        Builder(
          builder: (button) => IconButton(
            icon: const Icon(Icons.more_vert),
            tooltip: context.t('player.more'),
            onPressed: () => offerMusicMenu(
              button,
              source: place.source,
              player: audiobooks,
              load: () => place.source.tracksOf(album),
              more: albumItems(
                button,
                place: place,
                album: album,
                onChanged: (changed) {
                  if (mounted) {
                    setState(() => album = changed);
                  }
                },
              ),
            ),
          ),
        ),
        place.userMenu(),
      ],
      sidebar: place.sidebar,
      builder: (context, tracks) => ListenableBuilder(
        listenable: audiobooks,
        builder: (context, _) => _tracks(context, tracks),
      ),
    );
  }

  void _openArtist(BuildContext context, ArtistCredit artist) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ArtistScreen(place: place, artist: artist),
        ),
      );

  Widget _header(BuildContext context, List<Track> tracks) {
    final artist = album.artist;
    final theme = Theme.of(context);
    return DetailHeader(
      picture: AlbumCover(
        source: place.source,
        albumKey: album.key,
        hasCover: album.hasCover,
      ),
      title: album.title,
      details: [
        if (artist != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                textStyle: theme.textTheme.titleMedium,
              ),
              onPressed: () => _openArtist(context, artist),
              child: Text(artist.name),
            ),
          )
        else
          Text(
            albumArtistName(context, album),
            style: theme.textTheme.titleMedium,
          ),
        Text(
          [
            if (album.year case final year?) '$year',
            context.plural('music.track_count', album.trackCount),
            lengthText(context, Duration(milliseconds: album.durationMs)),
          ].join(' · '),
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (album.releaseType != null || album.genres != null)
          Text(
            [?album.releaseType, ?album.genres].join(' · '),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        // Only MusicBrainz gives the book server's albums genres, which its licence asks to credit.
        if (album is MusicAlbum && album.genres != null)
          const SourceCredit(provider: 'musicbrainz'),
        Wrap(
          spacing: Spacing.small,
          runSpacing: Spacing.small,
          children: [
            FilledButton.icon(
              icon: const Icon(Icons.play_arrow),
              label: Text(context.t('player.play')),
              onPressed: tracks.isEmpty
                  ? null
                  : () => unawaited(
                      audiobooks.playTracks(tracks, from: place.source),
                    ),
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.shuffle),
              label: Text(context.t('music.shuffle')),
              onPressed: tracks.isEmpty
                  ? null
                  : () => unawaited(
                      audiobooks.playTracks(
                        tracks,
                        from: place.source,
                        shuffle: true,
                      ),
                    ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _tracks(BuildContext context, List<Track> tracks) {
    final discs = {for (final track in tracks) ?track.discNumber};
    final artist = album.artist;
    // Each track names its artists only where they aren't simply the album's.
    final sameArtists = tracks.every(
      (track) =>
          artist != null &&
          track.artists.length == 1 &&
          track.artists.single.key == artist.key,
    );
    final rows = <Widget>[];
    int? disc;
    for (final (index, track) in tracks.indexed) {
      if (discs.length > 1 && track.discNumber != disc) {
        disc = track.discNumber;
        if (disc != null) {
          rows.add(_DiscHeading(disc: disc));
        }
      }
      rows.add(
        TrackRow(
          track: track,
          leading: SizedBox(
            width: Spacing.large * 2,
            child: Text(switch (track.trackNumber) {
              final number? => '$number',
              null => '',
            }, textAlign: TextAlign.end),
          ),
          withArtists: !sameArtists,
          playing: audiobooks.isPlaying(track, place.source),
          onTap: () => unawaited(
            audiobooks.playTracks(tracks, from: place.source, start: index),
          ),
          onMore: (anchor) => offerMusicMenu(
            anchor,
            source: place.source,
            player: audiobooks,
            load: () async => [track],
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final padding = MediaQuery.paddingOf(context);
        // Rows across a whole wide window are hard to follow: they keep to a reading width.
        final side = math.max(
          Spacing.medium,
          (constraints.maxWidth - Widths.reading) / 2,
        );
        return ListView.builder(
          padding: EdgeInsets.fromLTRB(
            padding.left + side,
            padding.top + Spacing.medium,
            padding.right + side,
            padding.bottom + Spacing.medium,
          ),
          itemCount: rows.length + 1,
          itemBuilder: (context, index) => index == 0
              ? Padding(
                  padding: const EdgeInsets.only(bottom: Spacing.medium),
                  child: _header(context, tracks),
                )
              : rows[index - 1],
        );
      },
    );
  }
}

class _DiscHeading extends StatelessWidget {
  const _DiscHeading({required this.disc});

  final int disc;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: Spacing.medium, bottom: Spacing.small),
    child: Semantics(
      header: true,
      child: Text(
        context.t('music.disc', {'number': context.number(disc)}),
        style: Theme.of(context).textTheme.titleSmall,
      ),
    ),
  );
}
