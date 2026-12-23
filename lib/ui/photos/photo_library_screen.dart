import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/heic_support.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/photos_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/count_line.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/photos/loaded_body.dart';
import 'package:bookserver/ui/photos/photo_album_card.dart';
import 'package:bookserver/ui/photos/photo_album_screen.dart';
import 'package:bookserver/ui/photos/photo_timeline.dart';
import 'package:bookserver/ui/photos/timeline_pages.dart';
import 'package:bookserver/ui/sidebar_scaffold.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// A photo library: its timeline — its photos under month headings, newest first — and its albums on
/// two tabs, with the [libraries] to switch to beside them. A device that can't display HEIC is told
/// how many photos it is shown.
class PhotoLibraryScreen extends StatefulWidget {
  const PhotoLibraryScreen({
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
  State<PhotoLibraryScreen> createState() => _PhotoLibraryScreenState();
}

class _PhotoLibraryScreenState extends State<PhotoLibraryScreen>
    with SingleTickerProviderStateMixin {
  /// The timeline's tab, then the albums'.
  late final _tabs = TabController(length: 2, vsync: this)
    ..addListener(_tabChanged);

  late final _pages = TimelinePages(
    loadMonths: () async {
      final heic = await HeicSupport.check();
      return widget.session.authorized(
        (api, token) =>
            PhotosApi(api).monthsOf(widget.library.id, token, heic: heic),
      );
    },
    loadPhotos: (offset, limit) async {
      final heic = await HeicSupport.check();
      return widget.session.authorized(
        (api, token) => PhotosApi(api).photosOf(
          widget.library.id,
          token,
          heic: heic,
          offset: offset,
          limit: limit,
        ),
      );
    },
  );

  List<PhotoAlbum>? _albums;
  Exception? _albumsError;
  var _albumsLoading = false;

  /// The tab on screen.
  var _tab = 0;

  bool get _onAlbums => _tab == 1;

  @override
  void initState() {
    super.initState();
    unawaited(_pages.load());
  }

  @override
  void dispose() {
    _tabs.dispose();
    _pages.dispose();
    super.dispose();
  }

  void _tabChanged() {
    if (_tabs.index == _tab) {
      return;
    }
    setState(() => _tab = _tabs.index);
    if (_onAlbums && _albums == null && !_albumsLoading) {
      unawaited(_loadAlbums());
    }
  }

  Future<void> _loadAlbums() async {
    setState(() => _albumsLoading = true);
    try {
      final albums = await widget.session.authorized(
        (api, token) => PhotosApi(api).albumsOf(widget.library.id, token),
      );
      if (mounted) {
        setState(() {
          _albums = albums;
          _albumsError = null;
        });
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _albumsError = error);
      }
    } finally {
      if (mounted) {
        setState(() => _albumsLoading = false);
      }
    }
  }

  void _openAlbum(PhotoAlbum album) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PhotoAlbumScreen(
        session: widget.session,
        catalogs: widget.catalogs,
        account: widget.account,
        downloads: widget.downloads,
        audiobooks: widget.audiobooks,
        mediaServers: widget.mediaServers,
        library: widget.library,
        libraries: widget.libraries,
        album: album,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _pages,
    builder: (context, _) {
      final loading = _onAlbums ? _albumsLoading : _pages.loading;
      return SidebarScaffold(
        title: widget.library.name,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: context.t('browse.reload'),
            onPressed: loading
                ? null
                : _onAlbums
                ? _loadAlbums
                : _pages.load,
          ),
          UserMenu(
            session: widget.session,
            catalogs: widget.catalogs,
            account: widget.account,
            downloads: widget.downloads,
            mediaServers: widget.mediaServers,
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          tabs: [
            Tab(text: context.t('photos.timeline')),
            Tab(text: context.t('photos.albums')),
          ],
        ),
        sidebar: LibrarySidebar(
          session: widget.session,
          catalogs: widget.catalogs,
          account: widget.account,
          downloads: widget.downloads,
          audiobooks: widget.audiobooks,
          mediaServers: widget.mediaServers,
          libraries: widget.libraries,
          current: widget.library,
        ),
        // Both stay built, so the timeline is where it was when its tab comes back.
        body: IndexedStack(
          index: _tab,
          sizing: StackFit.expand,
          children: [
            LoadedBody(
              loading: _pages.loading,
              error: _pages.error,
              onReload: _pages.load,
              child: _timeline(context),
            ),
            LoadedBody(
              loading: _albumsLoading,
              error: _albumsError,
              onReload: _loadAlbums,
              child: _albumGrid(context),
            ),
          ],
        ),
      );
    },
  );

  Widget? _timeline(BuildContext context) {
    final months = _pages.months;
    if (months == null) {
      return null;
    }
    if (months.photoCount == 0) {
      return Notice(text: context.t('photos.empty'));
    }
    return withCountLine(
      photoCountText(context, months.photoCount, months.listedCount),
      // Flutter's grid asks a layout of its own for a first child even when there is none.
      months.listedCount == 0
          ? const SizedBox.expand()
          : PhotoTimeline(session: widget.session, pages: _pages),
    );
  }

  Widget? _albumGrid(BuildContext context) {
    final albums = _albums;
    if (albums == null) {
      return null;
    }
    if (albums.isEmpty) {
      return Notice(text: context.t('photos.empty'));
    }
    return withCountLine(
      context.plural('photos.album_count', albums.length),
      CoverGrid(
        itemCount: albums.length,
        withDetail: true,
        aspectRatio: Covers.albumAspectRatio,
        itemBuilder: (context, index) => PhotoAlbumCard(
          session: widget.session,
          album: albums[index],
          onTap: () => _openAlbum(albums[index]),
        ),
      ),
    );
  }
}
