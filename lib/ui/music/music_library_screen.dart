import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/a_to_z_bar.dart';
import 'package:bookserver/ui/count_line.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/music/album_card.dart';
import 'package:bookserver/ui/music/artist_screen.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/search_screen.dart';
import 'package:bookserver/ui/sort_and_filter.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// A music library: its artists and its albums on two tabs, each in the order the device keeps
/// for it, with the [libraries] to switch to beside them, and the A–Z bar while they come by name.
/// An artist opens their albums, an album its tracks; a long press on an album offers to queue it.
class MusicLibraryScreen extends StatefulWidget {
  const MusicLibraryScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.audiobooks,
    required this.mediaServers,
    required this.library,
    required this.libraries,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final AudiobookPlayer audiobooks;
  final MediaServersController mediaServers;
  final Library library;

  /// Every library, as the library grid loaded them.
  final List<Library> libraries;

  @override
  State<MusicLibraryScreen> createState() => _MusicLibraryScreenState();
}

class _MusicLibraryScreenState extends State<MusicLibraryScreen>
    with SingleTickerProviderStateMixin {
  /// Loads the list again, keeping the one on screen: another tab or order was chosen, or an album's
  /// details changed.
  final _reloads = ValueNotifier(0);

  /// The artists' tab, then the albums'.
  late final _tabs = TabController(length: 2, vsync: this)
    ..addListener(_tabChanged);

  /// The tab whose list was last asked for.
  var _loadedTab = 0;

  late PreferencesController _preferences;

  /// Jumps to an entry from the A–Z bar.
  final _grid = CoverGridController();

  /// The list the A–Z bar's letters were last found in, and each letter's first entry in it.
  List<Object>? _lettered;
  var _firstIndex = const <String, int>{};

  bool get _onAlbums => _tabs.index == 1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _preferences = PreferencesScope.of(context);
  }

  @override
  void dispose() {
    _reloads.dispose();
    _tabs.dispose();
    _grid.dispose();
    super.dispose();
  }

  void _tabChanged() {
    if (_tabs.index != _loadedTab) {
      setState(() => _loadedTab = _tabs.index);
      _reloads.value++;
    }
  }

  /// Each letter's first entry in [items], found once for each list loaded.
  Map<String, int> _firstIndexIn(List<Object> items) {
    if (!identical(items, _lettered)) {
      final firstIndex = <String, int>{};
      for (final (index, item) in items.indexed) {
        final initial = switch (item) {
          MusicArtist(:final initial) || MusicAlbum(:final initial) => initial,
          _ => null,
        };
        if (initial != null) {
          firstIndex.putIfAbsent(initial, () => index);
        }
      }
      _lettered = items;
      _firstIndex = firstIndex;
    }
    return _firstIndex;
  }

  /// [grid] of [items], with the A–Z bar beside it while they come by name, either way.
  Widget _withLetters(Widget grid, List<Object> items, bool albums) {
    final preferences = _preferences.preferences;
    final (byName, direction) = albums
        ? (
            preferences.albumOrder == AlbumOrder.title,
            preferences.albumDirection,
          )
        : (
            preferences.artistOrder == ArtistOrder.name,
            preferences.artistDirection,
          );
    if (!byName) {
      return grid;
    }
    return BesideLetters(
      grid: grid,
      handedness: preferences.handedness,
      bar: AToZBar(
        firstIndex: _firstIndexIn(items),
        onJump: _grid.jumpToIndex,
        reversed: direction == SortDirection.descending,
      ),
    );
  }

  void _showOrders() {
    final preferences = _preferences.preferences;
    void reload() => _reloads.value++;
    if (_onAlbums) {
      unawaited(
        showOrderOptions<AlbumOrder>(
          context,
          values: AlbumOrder.values,
          labelOf: (order) => context.t(albumOrderKey(order)),
          startOf: (order) => order.start,
          order: preferences.albumOrder,
          direction: preferences.albumDirection,
          onOrder: (order) {
            unawaited(_preferences.setAlbumOrder(order));
            reload();
          },
          onDirection: (direction) {
            unawaited(_preferences.setAlbumDirection(direction));
            reload();
          },
        ),
      );
      return;
    }
    unawaited(
      showOrderOptions<ArtistOrder>(
        context,
        values: ArtistOrder.values,
        labelOf: (order) => context.t(switch (order) {
          ArtistOrder.name => 'browse.sort_name',
          ArtistOrder.albums => 'music.sort_albums',
        }),
        startOf: (order) => order.start,
        order: preferences.artistOrder,
        direction: preferences.artistDirection,
        onOrder: (order) {
          unawaited(_preferences.setArtistOrder(order));
          reload();
        },
        onDirection: (direction) {
          unawaited(_preferences.setArtistDirection(direction));
          reload();
        },
      ),
    );
  }

  /// Reads the tab and the order when it runs: a change reloads before this screen builds again.
  Future<List<Object>> _load() {
    final preferences = _preferences.preferences;
    final libraryId = widget.library.id;
    if (_onAlbums) {
      return widget.session.authorized<List<Object>>(
        (api, token) => MusicApi(api).albumsOf(
          libraryId,
          token,
          order: preferences.albumOrder,
          direction: preferences.albumDirection,
        ),
      );
    }
    return widget.session.authorized<List<Object>>(
      (api, token) => MusicApi(api).artistsOf(
        libraryId,
        token,
        order: preferences.artistOrder,
        direction: preferences.artistDirection,
      ),
    );
  }

  void _openArtist(MusicArtist artist) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ArtistScreen(
        session: widget.session,
        catalogs: widget.catalogs,
        account: widget.account,
        downloads: widget.downloads,
        audiobooks: widget.audiobooks,
        mediaServers: widget.mediaServers,
        artist: ArtistName(id: artist.id, name: artist.name),
        library: widget.library,
        libraries: widget.libraries,
      ),
    ),
  );

  Widget _artists(BuildContext context, List<MusicArtist> artists) =>
      withCountLine(
        context.plural('music.artist_count', artists.length),
        CoverGrid(
          controller: _grid,
          itemCount: artists.length,
          withDetail: true,
          aspectRatio: Covers.albumAspectRatio,
          itemBuilder: (context, index) {
            final artist = artists[index];
            return CoverCard(
              cover: const ArtistPicture(),
              name: artist.name,
              detail: context.plural('music.album_count', artist.albumCount),
              onTap: () => _openArtist(artist),
            );
          },
        ),
      );

  Widget _albums(BuildContext context, List<MusicAlbum> albums) =>
      withCountLine(
        [
          context.plural('music.album_count', albums.length),
          context.plural(
            'music.track_count',
            albums.fold(0, (tracks, album) => tracks + album.trackCount),
          ),
        ].join(' · '),
        CoverGrid(
          controller: _grid,
          itemCount: albums.length,
          withDetail: true,
          aspectRatio: Covers.albumAspectRatio,
          itemBuilder: (context, index) => AlbumCard(
            session: widget.session,
            catalogs: widget.catalogs,
            account: widget.account,
            downloads: widget.downloads,
            audiobooks: widget.audiobooks,
            mediaServers: widget.mediaServers,
            album: albums[index],
            onDetailsChanged: () => _reloads.value++,
            library: widget.library,
            libraries: widget.libraries,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    return ListScreen<Object>(
      title: widget.library.name,
      emptyKey: _onAlbums ? 'music.albums_empty' : 'music.artists_empty',
      reloadKey: 'browse.reload',
      reloadOn: _reloads,
      load: _load,
      bottom: TabBar(
        controller: _tabs,
        tabs: [
          Tab(text: context.t('music.artists')),
          Tab(text: context.t('music.albums')),
        ],
      ),
      actions: [
        IconButton(
          icon: const Icon(Icons.search),
          tooltip: context.t('browse.search'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => SearchScreen(
                session: session,
                catalogs: widget.catalogs,
                account: widget.account,
                downloads: widget.downloads,
                audiobooks: widget.audiobooks,
                mediaServers: widget.mediaServers,
                libraries: widget.libraries,
              ),
            ),
          ),
        ),
        IconButton(
          icon: const Icon(Icons.sort),
          tooltip: context.t('browse.sort_by'),
          onPressed: _showOrders,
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
        current: widget.library,
      ),
      // The list on screen until the new one is in may be the other tab's: each shows as itself.
      builder: (context, items) => switch (items) {
        final List<MusicAlbum> albums => _withLetters(
          _albums(context, albums),
          items,
          true,
        ),
        _ => _withLetters(
          _artists(context, items.cast<MusicArtist>()),
          items,
          false,
        ),
      },
    );
  }
}

/// The text key naming album [order].
String albumOrderKey(AlbumOrder order) => switch (order) {
  AlbumOrder.title => 'browse.sort_title',
  AlbumOrder.artist => 'music.sort_artist',
  AlbumOrder.year => 'browse.sort_year',
  AlbumOrder.added => 'browse.sort_added',
};

/// In an artist's cover place: the server keeps no pictures of artists.
class ArtistPicture extends StatelessWidget {
  const ArtistPicture({super.key});

  @override
  Widget build(BuildContext context) => const AspectRatio(
    aspectRatio: Covers.albumAspectRatio,
    child: CoverPlaceholder(icon: Icons.person),
  );
}
