import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/duration_text.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/music/playlist_dialogs.dart';
import 'package:bookserver/ui/music/playlist_screen.dart';
import 'package:bookserver/ui/shortcuts.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// The user's playlists by name, with the [libraries] beside them, and New playlist; one opens its
/// tracks. The list loads again as a playlist's screen closes.
class PlaylistsScreen extends StatefulWidget {
  const PlaylistsScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.audiobooks,
    required this.mediaServers,
    required this.libraries,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final AudiobookPlayer audiobooks;
  final MediaServersController mediaServers;
  final List<Library> libraries;

  @override
  State<PlaylistsScreen> createState() => _PlaylistsScreenState();
}

class _PlaylistsScreenState extends State<PlaylistsScreen> {
  final _reloads = ValueNotifier(0);

  @override
  void dispose() {
    _reloads.dispose();
    super.dispose();
  }

  Future<void> _open(Playlist playlist) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlaylistScreen(
          session: widget.session,
          catalogs: widget.catalogs,
          account: widget.account,
          downloads: widget.downloads,
          audiobooks: widget.audiobooks,
          mediaServers: widget.mediaServers,
          playlist: playlist,
        ),
      ),
    );
    if (mounted) {
      _reloads.value++;
    }
  }

  Future<void> _create() async {
    final created = await askPlaylistName<Playlist>(
      context,
      title: context.t('music.playlist_new'),
      save: (name) => widget.session.authorized(
        (api, token) => MusicApi(api).createPlaylist(token, name),
      ),
    );
    if (created != null && mounted) {
      _reloads.value++;
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    return ListScreen<Playlist>(
      title: Shortcut.playlists.title(context),
      emptyKey: 'music.playlists_empty',
      emptyAction: TextButton(
        onPressed: () => unawaited(_create()),
        child: Text(context.t('music.playlist_new')),
      ),
      reloadKey: 'browse.reload',
      reloadOn: _reloads,
      load: () =>
          session.authorized((api, token) => MusicApi(api).playlists(token)),
      actions: [
        IconButton(
          icon: const Icon(Icons.playlist_add),
          tooltip: context.t('music.playlist_new'),
          onPressed: () => unawaited(_create()),
        ),
        UserMenu(
          session: session,
          catalogs: widget.catalogs,
          account: widget.account,
          downloads: widget.downloads,
          mediaServers: widget.mediaServers,
        ),
      ],
      sidebar: LibrarySidebar(
        session: session,
        catalogs: widget.catalogs,
        account: widget.account,
        downloads: widget.downloads,
        audiobooks: widget.audiobooks,
        mediaServers: widget.mediaServers,
        libraries: widget.libraries,
        currentShortcut: Shortcut.playlists,
      ),
      builder: (context, playlists) => ListView.builder(
        padding: MediaQuery.paddingOf(context),
        itemCount: playlists.length,
        itemBuilder: (context, index) {
          final playlist = playlists[index];
          return ListTile(
            leading: const Icon(Icons.queue_music),
            title: Text(playlist.name),
            subtitle: Text(playlistDetail(context, playlist)),
            onTap: () => unawaited(_open(playlist)),
          );
        },
      ),
    );
  }
}

/// How many tracks [playlist] holds and how long they play.
String playlistDetail(BuildContext context, Playlist playlist) => [
  context.plural('music.track_count', playlist.trackCount),
  if (playlist.trackCount > 0)
    lengthText(context, Duration(milliseconds: playlist.durationMs)),
].join(' · ');
