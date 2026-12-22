import 'dart:async';
import 'dart:math' as math;

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/detail_header.dart';
import 'package:bookserver/ui/duration_text.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/metadata_source.dart';
import 'package:bookserver/ui/music/album_candidates_screen.dart';
import 'package:bookserver/ui/music/album_cover.dart';
import 'package:bookserver/ui/music/artist_screen.dart';
import 'package:bookserver/ui/music/music_menu.dart';
import 'package:bookserver/ui/music/music_names.dart';
import 'package:bookserver/ui/music/track_row.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// An album: its cover, title, artist — who opens their albums — year, number of tracks and
/// length, and MusicBrainz's type and genres; Play and Shuffle; then its tracks, under a heading for
/// each disc when it has several, the one playing marked. A track plays the album from there; its
/// menu queues it or puts it on a playlist, as the app bar's does the whole album — and for an
/// admin finds its details on MusicBrainz, or forgets them.
class AlbumScreen extends StatefulWidget {
  const AlbumScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.audiobooks,
    required this.mediaServers,
    required this.album,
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

  /// The library it is browsed in, and every library, for the sidebar; none from a search.
  final Library? library;
  final List<Library>? libraries;

  @override
  State<AlbumScreen> createState() => _AlbumScreenState();
}

class _AlbumScreenState extends State<AlbumScreen> {
  /// The album as the server last answered it: a match or a forget changes it.
  late var album = widget.album;

  SessionController get session => widget.session;
  CatalogController get catalogs => widget.catalogs;
  AccountController get account => widget.account;
  DownloadsController get downloads => widget.downloads;
  AudiobookPlayer get audiobooks => widget.audiobooks;
  MediaServersController get mediaServers => widget.mediaServers;

  Future<void> _findDetails() async {
    final matched = await Navigator.of(context).push<MusicAlbum>(
      MaterialPageRoute(
        builder: (_) => AlbumCandidatesScreen(session: session, album: album),
      ),
    );
    if (matched != null && mounted) {
      setState(() => album = matched);
    }
  }

  Future<void> _forgetDetails() async {
    final confirmed = await confirmDelete(
      context,
      titleKey: 'music.forget_details_question',
      explanationKey: 'music.forget_details_explanation',
      confirmKey: 'music.forget_details_confirm',
      values: {'title': album.title},
    );
    if (!confirmed || !mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    try {
      final forgotten = await session.authorized(
        (api, token) => MusicApi(api).forgetRelease(token, album.id),
      );
      if (mounted) {
        setState(() => album = forgotten);
      }
    } on Exception catch (error) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
        );
    }
  }

  /// The admin's choices for the album: looking it up, and forgetting a match it has.
  List<MusicMenuItem> _adminItems(BuildContext context) => [
    if (account.isAdmin) ...[
      (
        label: context.t('music.find_details'),
        onChosen: () => unawaited(_findDetails()),
      ),
      if (album.matched != null)
        (
          label: context.t('music.forget_details'),
          onChosen: () => unawaited(_forgetDetails()),
        ),
    ],
  ];

  @override
  Widget build(BuildContext context) {
    final library = widget.library;
    final libraries = widget.libraries;
    return ListScreen<MusicTrack>(
      title: album.title,
      // An album holds at least one track: the server drops one whose last track went.
      emptyKey: 'music.albums_empty',
      buildEmpty: true,
      reloadKey: 'browse.reload',
      load: albumTracks(session, album.id, downloads: downloads),
      actions: [
        Builder(
          builder: (button) => IconButton(
            icon: const Icon(Icons.more_vert),
            tooltip: context.t('player.more'),
            onPressed: () => offerMusicMenu(
              button,
              session: session,
              player: audiobooks,
              load: albumTracks(session, album.id, downloads: downloads),
              more: [
                ...musicDownloadItems(
                  button,
                  downloads: downloads,
                  key: (kind: MusicListKind.album, id: album.id),
                  name: album.title,
                  download: () => downloads.downloadAlbum(album),
                ),
                ..._adminItems(button),
              ],
            ),
          ),
        ),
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
      builder: (context, tracks) => ListenableBuilder(
        listenable: audiobooks,
        builder: (context, _) => _tracks(context, tracks),
      ),
    );
  }

  void _openArtist(BuildContext context, ArtistName artist) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ArtistScreen(
            session: session,
            catalogs: catalogs,
            account: account,
            downloads: downloads,
            audiobooks: audiobooks,
            mediaServers: mediaServers,
            artist: artist,
            library: widget.library,
            libraries: widget.libraries,
          ),
        ),
      );

  Widget _header(BuildContext context, List<MusicTrack> tracks) {
    final artist = album.artist;
    final theme = Theme.of(context);
    return DetailHeader(
      picture: AlbumCover(
        session: session,
        albumId: album.id,
        hasCover: album.hasCover,
        downloads: downloads,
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
        // Only MusicBrainz gives an album genres, which its licence asks to credit.
        if (album.genres != null) const SourceCredit(provider: 'musicbrainz'),
        Wrap(
          spacing: Spacing.small,
          runSpacing: Spacing.small,
          children: [
            FilledButton.icon(
              icon: const Icon(Icons.play_arrow),
              label: Text(context.t('player.play')),
              onPressed: tracks.isEmpty
                  ? null
                  : () => unawaited(audiobooks.playTracks(tracks)),
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.shuffle),
              label: Text(context.t('music.shuffle')),
              onPressed: tracks.isEmpty
                  ? null
                  : () =>
                        unawaited(audiobooks.playTracks(tracks, shuffle: true)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _tracks(BuildContext context, List<MusicTrack> tracks) {
    final discs = {for (final track in tracks) ?track.discNumber};
    final artist = album.artist;
    // Each track names its artists only where they aren't simply the album's.
    final sameArtists = tracks.every(
      (track) =>
          artist != null &&
          track.artists.length == 1 &&
          track.artists.single == artist,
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
          playing: audiobooks.track?.id == track.id,
          onTap: () => unawaited(audiobooks.playTracks(tracks, start: index)),
          onMore: (anchor) => offerMusicMenu(
            anchor,
            session: session,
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
