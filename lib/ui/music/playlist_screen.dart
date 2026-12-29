import 'dart:async';
import 'dart:math' as math;

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/book_server_music.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/music/album_cover.dart';
import 'package:bookserver/ui/music/music_menu.dart';
import 'package:bookserver/ui/music/playlist_dialogs.dart';
import 'package:bookserver/ui/music/track_row.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// A playlist's tracks in its order, the one playing marked, under Play and Shuffle. A track plays
/// the playlist from there; dragging its handle moves it, and its menu takes it out — each change
/// sends the whole order. The app bar's menu queues the playlist, downloads it, renames it or
/// deletes it.
class PlaylistScreen extends StatefulWidget {
  const PlaylistScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.audiobooks,
    required this.mediaServers,
    required this.playlist,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final AudiobookPlayer audiobooks;
  final MediaServersController mediaServers;
  final Playlist playlist;

  @override
  State<PlaylistScreen> createState() => _PlaylistScreenState();
}

class _PlaylistScreenState extends State<PlaylistScreen> {
  final _reloads = ValueNotifier(0);
  late var _playlist = widget.playlist;

  /// The order changed here, shown while the server takes it and once it has; null for the order
  /// last loaded.
  List<MusicTrack>? _edited;

  /// Counts the changes sent: an answer to any but the latest is dropped.
  var _changes = 0;

  @override
  void dispose() {
    _reloads.dispose();
    super.dispose();
  }

  BookServerMusic get _source =>
      BookServerMusic(widget.session, downloads: widget.downloads);

  MusicListKey get _key => (kind: MusicListKind.playlist, id: _playlist.id);

  /// The server's tracks, else — while it doesn't answer — those of the playlist's download.
  Future<List<MusicTrack>> _load() async {
    final tracks = await tracksOrStored(
      () => widget.session.authorized(
        (api, token) => MusicApi(api).playlistTracks(token, _playlist.id),
      ),
      widget.downloads.storedMusic(_key),
    );
    _edited = null;
    return tracks;
  }

  /// Shows [tracks] as the playlist's at once, and sends them to the server; a refusal says why
  /// and loads the playlist again.
  Future<void> _change(List<MusicTrack> tracks) async {
    final change = ++_changes;
    setState(() => _edited = tracks);
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    try {
      final saved = await widget.session.authorized(
        (api, token) => MusicApi(api).setPlaylistTracks(token, _playlist.id, [
          for (final track in tracks) track.id,
        ]),
      );
      if (mounted && change == _changes) {
        setState(() => _edited = saved);
      }
    } on Exception catch (error) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
        );
      if (mounted && change == _changes) {
        _reloads.value++;
      }
    }
  }

  /// Moves the track at [from] to [to], its index once moved.
  void _move(List<MusicTrack> tracks, int from, int to) {
    final moved = [...tracks];
    moved.insert(to, moved.removeAt(from));
    unawaited(_change(moved));
  }

  Future<void> _rename() async {
    final renamed = await askPlaylistName<Playlist>(
      context,
      title: context.t('music.playlist_rename'),
      name: _playlist.name,
      save: (name) => widget.session.authorized(
        (api, token) => MusicApi(api).renamePlaylist(token, _playlist.id, name),
      ),
    );
    if (renamed != null && mounted) {
      setState(() => _playlist = renamed);
    }
  }

  Future<void> _delete() async {
    final confirmed = await confirmDelete(
      context,
      titleKey: 'music.playlist_delete_question',
      explanationKey: 'music.playlist_delete_explanation',
      values: {'name': _playlist.name},
    );
    if (!confirmed || !mounted) {
      return;
    }
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    try {
      await widget.session.authorized(
        (api, token) => MusicApi(api).deletePlaylist(token, _playlist.id),
      );
      navigator.pop();
    } on Exception catch (error) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
        );
    }
  }

  Future<List<MusicTrack>> _loadForMenu() => tracksOrStored(
    () => widget.session.authorized(
      (api, token) => MusicApi(api).playlistTracks(token, _playlist.id),
    ),
    widget.downloads.storedMusic(_key),
  );

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    return ListScreen<MusicTrack>(
      title: _playlist.name,
      emptyKey: 'music.playlist_empty',
      reloadKey: 'browse.reload',
      reloadOn: _reloads,
      buildEmpty: true,
      load: _load,
      actions: [
        Builder(
          builder: (button) => IconButton(
            icon: const Icon(Icons.more_vert),
            tooltip: context.t('player.more'),
            onPressed: () => offerMusicMenu(
              button,
              source: _source,
              player: widget.audiobooks,
              load: _loadForMenu,
              more: [
                ...musicDownloadItems(
                  button,
                  downloads: widget.downloads,
                  key: _key,
                  name: _playlist.name,
                  download: () => widget.downloads.downloadPlaylist(_playlist),
                ),
                (
                  label: context.t('music.playlist_rename'),
                  onChosen: () => unawaited(_rename()),
                ),
                (
                  label: context.t('music.playlist_delete'),
                  onChosen: () => unawaited(_delete()),
                ),
              ],
            ),
          ),
        ),
        UserMenu(
          session: session,
          catalogs: widget.catalogs,
          account: widget.account,
          downloads: widget.downloads,
          mediaServers: widget.mediaServers,
        ),
      ],
      builder: (context, loaded) => ListenableBuilder(
        listenable: widget.audiobooks,
        builder: (context, _) => _tracks(context, _edited ?? loaded),
      ),
    );
  }

  Widget _tracks(BuildContext context, List<MusicTrack> tracks) {
    final player = widget.audiobooks;
    final buttons = Padding(
      padding: const EdgeInsets.only(bottom: Spacing.medium),
      child: Wrap(
        spacing: Spacing.small,
        runSpacing: Spacing.small,
        children: [
          FilledButton.icon(
            icon: const Icon(Icons.play_arrow),
            label: Text(context.t('player.play')),
            onPressed: tracks.isEmpty
                ? null
                : () => unawaited(player.playTracks(tracks, from: _source)),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.shuffle),
            label: Text(context.t('music.shuffle')),
            onPressed: tracks.isEmpty
                ? null
                : () => unawaited(
                    player.playTracks(tracks, from: _source, shuffle: true),
                  ),
          ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final padding = MediaQuery.paddingOf(context);
        final side = math.max(
          Spacing.medium,
          (constraints.maxWidth - Widths.reading) / 2,
        );
        final insets = EdgeInsets.fromLTRB(
          padding.left + side,
          padding.top + Spacing.medium,
          padding.right + side,
          padding.bottom + Spacing.medium,
        );
        if (tracks.isEmpty) {
          return ListView(
            padding: insets,
            children: [
              buttons,
              Text(
                context.t('music.playlist_empty'),
                textAlign: TextAlign.center,
              ),
            ],
          );
        }
        return ReorderableListView.builder(
          padding: insets,
          header: buttons,
          // The handle alone drags: a long press on a row opens its menu.
          buildDefaultDragHandles: false,
          itemCount: tracks.length,
          onReorderItem: (from, to) => _move(tracks, from, to),
          itemBuilder: (context, index) {
            final track = tracks[index];
            return TrackRow(
              // A track can be on a playlist more than once: each place is its own row.
              key: ObjectKey(track),
              track: track,
              leading: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: Spacing.small,
                children: [
                  ReorderableDragStartListener(
                    index: index,
                    child: const Icon(Icons.drag_handle),
                  ),
                  SizedBox(
                    width: 40,
                    child: AlbumCover(
                      source: _source,
                      albumKey: track.albumKey,
                    ),
                  ),
                ],
              ),
              playing: player.isPlaying(track, _source),
              onTap: () => unawaited(
                player.playTracks(tracks, from: _source, start: index),
              ),
              onMore: (anchor) => offerMusicMenu(
                anchor,
                source: _source,
                player: player,
                load: () async => [track],
                more: [
                  (
                    label: context.t('music.playlist_remove_from'),
                    onChosen: () =>
                        unawaited(_change([...tracks]..removeAt(index))),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
