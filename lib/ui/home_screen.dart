import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/library_type.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/reports_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/downloads_screen.dart';
import 'package:bookserver/ui/library_menu.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/media/continue_watching.dart';
import 'package:bookserver/ui/media/media_library_screen.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/media/media_sections.dart';
import 'package:bookserver/ui/media/recently_added.dart';
import 'package:bookserver/ui/media/recommended.dart';
import 'package:bookserver/ui/music/music_library_screen.dart';
import 'package:bookserver/ui/music/music_place.dart';
import 'package:bookserver/ui/photos/photo_library_screen.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/modules_scope.dart';
import 'package:bookserver/ui/photos/photo_place.dart';
import 'package:bookserver/ui/reports/reports_scope.dart';
import 'package:bookserver/ui/reports/reports_screen.dart';
import 'package:bookserver/ui/search_screen.dart';
import 'package:bookserver/ui/series_screen.dart';
import 'package:bookserver/ui/shortcuts.dart';
import 'package:bookserver/ui/source_place.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:bookserver/ui/time_log_scope.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// The first screen once signed in: the shortcuts — such as the books the user is in the middle
/// of — then the server's libraries, each showing how much of it the user has read, and a search
/// across them. A long press on a library offers the user's reading mode for its series, and an
/// admin to edit it. When the libraries don't load, the books downloaded to the device and the
/// reports kept on it stay in reach, under why and Reload. With libraries of movies or shows, what
/// the user goes on watching of them comes first, then what was added to them last. The account's media servers follow, a section
/// each, whatever became of the book server's libraries.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.audiobooks,
    required this.mediaServers,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final AudiobookPlayer audiobooks;
  final MediaServersController mediaServers;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  /// Loads the libraries again, keeping them on screen: this screen is on top again.
  final _reloads = ValueNotifier(0);

  /// Whether a screen lies over this one.
  var _covered = false;

  /// Whether [_reloadSoon] waits for the frame to end.
  var _reloading = false;

  /// The libraries the book server last gave, for the sidebar of a media server's library.
  var _bookLibraries = const <Library>[];

  /// The book server's own libraries of movies and shows, anew with each load: Continue watching
  /// and Recently added load again with them.
  var _ownVideo = const MediaLibraries();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Whichever screen closed last: the sidebar's switch to another library replaces the screen
    // opened from here, so waiting for that one to close would reload too early.
    final onTop = ModalRoute.isCurrentOf(context) ?? true;
    if (onTop && _covered) {
      _reloadSoon();
    }
    _covered = !onTop;
  }

  /// Loads the libraries again after this frame, once however often it is asked for until then: a
  /// page opened from a row says it closed just as this screen is on top again.
  void _reloadSoon() {
    if (_reloading) {
      return;
    }
    _reloading = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _reloading = false;
        if (mounted) {
          _reloads.value++;
        }
      })
      ..ensureVisualUpdate();
  }

  @override
  void dispose() {
    _reloads.dispose();
    super.dispose();
  }

  /// Why the libraries didn't load and [reload], above the Downloads card while the account has
  /// books downloaded, Reports while the device keeps any, and the media servers' sections.
  Widget _offline(BuildContext context, String text, Widget reload) =>
      ListenableBuilder(
        listenable: Listenable.merge([widget.downloads, widget.mediaServers]),
        builder: (context, _) {
          final color = Theme.of(context).colorScheme.error;
          final reports = ReportsScope.read(context);
          final cards = [
            if (!widget.downloads.isEmpty) _downloadsCard(context),
            if (reports != null &&
                reports.keepsAny &&
                ModulesScope.of(context).isOn('reports'))
              _keptReportsCard(context, reports),
          ];
          final withMedia = widget.mediaServers.servers.isNotEmpty;
          if (cards.isEmpty && !withMedia) {
            return Notice(text: text, color: color, action: reload);
          }
          final failure = Column(
            spacing: Spacing.medium,
            children: [
              Text(
                text,
                textAlign: TextAlign.center,
                style: TextStyle(color: color),
              ),
              reload,
            ],
          );
          if (!withMedia) {
            return CoverGrid(
              header: failure,
              itemCount: cards.length,
              itemBuilder: (context, index) => cards[index],
            );
          }
          final padding = coverPagePadding(context);
          return _withMediaSections(context, [
            SliverPadding(
              padding: padding.copyWith(bottom: 0),
              sliver: SliverToBoxAdapter(child: failure),
            ),
            if (cards.isNotEmpty)
              SliverPadding(
                padding: padding.copyWith(top: Spacing.large, bottom: 0),
                sliver: SliverCoverGrid(
                  itemCount: cards.length,
                  itemBuilder: (context, index) => cards[index],
                ),
              ),
          ]);
        },
      );

  Widget _downloadsCard(BuildContext context) => CoverCard(
    cover: ShortcutCover(icon: Shortcut.downloads.icon),
    name: Shortcut.downloads.title(context),
    onTap: () => _open(
      DownloadsScreen(
        session: widget.session,
        catalogs: widget.catalogs,
        account: widget.account,
        downloads: widget.downloads,
        audiobooks: widget.audiobooks,
        mediaServers: widget.mediaServers,
      ),
    ),
  );

  /// Opens the reports kept on the device, whichever library they are from.
  Widget _keptReportsCard(BuildContext context, ReportsController reports) =>
      CoverCard(
        cover: const ShortcutCover(icon: Icons.description),
        name: context.t('reports.title'),
        onTap: () => _open(
          ReportsScreen(
            reports: reports,
            session: widget.session,
            catalogs: widget.catalogs,
            account: widget.account,
            downloads: widget.downloads,
            audiobooks: widget.audiobooks,
            mediaServers: widget.mediaServers,
          ),
        ),
      );

  /// The libraries as a page of their own, [libraries] the book server's: the shortcuts and its
  /// libraries' cards, or the text that it has none; the media servers' sections after them.
  Widget _libraries(
    BuildContext context,
    List<Library> all,
  ) => ListenableBuilder(
    listenable: widget.mediaServers,
    builder: (context, _) {
      final libraries = [
        for (final library in all)
          if (ReportsScope.opens(context, library)) library,
      ];
      final count = libraries.isEmpty
          ? 0
          : Shortcut.shownIn(context).length + libraries.length;
      Widget card(BuildContext context, int index) =>
          _card(context, libraries, index);
      final ownServer = (_ownVideo.libraries ?? const []).isEmpty
          ? null
          : widget.mediaServers.bookServer;
      if (ownServer == null && widget.mediaServers.servers.isEmpty) {
        return count == 0
            ? Notice(text: context.t('home.empty'))
            : CoverGrid(itemCount: count, withDetail: true, itemBuilder: card);
      }
      final padding = coverPagePadding(context);
      return _withMediaSections(context, ownVideo: ownServer != null, [
        if (ownServer != null)
          SliverPadding(
            // Each row brings its own room, and takes none while it is empty.
            padding: padding.copyWith(top: 0, bottom: 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ContinueWatching(
                    place: _placeOf(ownServer),
                    libraries: _ownVideo,
                  ),
                  RecentlyAdded(
                    place: _placeOf(ownServer),
                    libraries: _ownVideo,
                    onChanged: _reloadSoon,
                  ),
                  Recommended(
                    place: _placeOf(ownServer),
                    libraries: _ownVideo,
                    onChanged: _reloadSoon,
                  ),
                ],
              ),
            ),
          ),
        if (libraries.isEmpty)
          SliverPadding(
            padding: padding.copyWith(bottom: 0),
            sliver: SliverToBoxAdapter(
              child: Text(context.t('home.empty'), textAlign: TextAlign.center),
            ),
          ),
        if (count > 0)
          SliverPadding(
            padding: padding.copyWith(bottom: 0),
            sliver: SliverCoverGrid(
              itemCount: count,
              withDetail: true,
              itemBuilder: card,
            ),
          ),
      ]);
    },
  );

  /// The card at [index] of the book server's grid: a shortcut, then each of [libraries].
  Widget _card(BuildContext context, List<Library> libraries, int index) {
    final shortcuts = Shortcut.shownIn(context);
    if (index < shortcuts.length) {
      final shortcut = shortcuts[index];
      return CoverCard(
        cover: ShortcutCover(icon: shortcut.icon),
        name: shortcut.title(context),
        onTap: () => _open(
          shortcut.screen(
            context,
            session: widget.session,
            catalogs: widget.catalogs,
            account: widget.account,
            downloads: widget.downloads,
            audiobooks: widget.audiobooks,
            mediaServers: widget.mediaServers,
            libraries: libraries,
          ),
        ),
      );
    }
    final library = libraries[index - shortcuts.length];
    switch (library.type) {
      case LibraryType.music:
        return _iconCard(
          context,
          library,
          Icons.library_music,
          () => MusicLibraryScreen(
            place: MusicPlace.bookServer(
              session: widget.session,
              catalogs: widget.catalogs,
              account: widget.account,
              downloads: widget.downloads,
              audiobooks: widget.audiobooks,
              mediaServers: widget.mediaServers,
              library: library,
              libraries: libraries,
            ),
            library: SourcePlace.libraryOf(library),
          ),
        );
      case LibraryType.photos:
        return _iconCard(
          context,
          library,
          Icons.photo_library,
          () => PhotoLibraryScreen(
            place: PhotoPlace.bookServer(
              session: widget.session,
              catalogs: widget.catalogs,
              account: widget.account,
              downloads: widget.downloads,
              audiobooks: widget.audiobooks,
              mediaServers: widget.mediaServers,
              library: library,
              libraries: libraries,
            ),
            library: SourcePlace.libraryOf(library),
          ),
        );
      case LibraryType.reports:
        return _iconCard(
          context,
          library,
          Icons.description,
          () => ReportsScreen(
            reports: ReportsScope.read(context)!,
            session: widget.session,
            catalogs: widget.catalogs,
            account: widget.account,
            downloads: widget.downloads,
            audiobooks: widget.audiobooks,
            mediaServers: widget.mediaServers,
            library: library,
            libraries: libraries,
          ),
        );
      case LibraryType.movies || LibraryType.shows:
        final own = MediaPlace.libraryOf(library);
        return _iconCard(context, library, mediaLibraryIcon(own.kind), () {
          // Signed in, as Home is, the book server has its entry.
          final server = widget.mediaServers.bookServer!;
          return _mediaLibrary(server, own);
        });
      default:
    }
    final read = finishedShare(library.finishedCount, library.bookCount);
    // The grid builds every card in its own context: the menu needs the card's.
    return Builder(
      builder: (cardContext) => CoverCard(
        cover: Cover(
          session: widget.session,
          kind: CoverKind.library,
          id: library.id,
        ),
        name: library.name,
        detail: context.plural('browse.series_count', library.seriesCount),
        progress: read.progress,
        finished: read.finished,
        onTap: () => _open(
          SeriesScreen(
            session: widget.session,
            catalogs: widget.catalogs,
            account: widget.account,
            downloads: widget.downloads,
            audiobooks: widget.audiobooks,
            mediaServers: widget.mediaServers,
            library: library,
            libraries: libraries,
          ),
        ),
        // A saved edit loads the libraries again by itself, as this screen comes back on
        // top; a new mode does once the server has it.
        onLongPress: () => offerLibraryMenu(
          cardContext,
          widget.session,
          library,
          isAdmin: widget.account.isAdmin,
          onModeChanged: () => _reloads.value++,
        ),
      ),
    );
  }

  /// The card of a music, a photo, a reports or a video [library], opening [screen]: the server keeps no
  /// cover for one, and it has no series to count.
  Widget _iconCard(
    BuildContext context,
    Library library,
    IconData icon,
    Widget Function() screen,
  ) => Builder(
    builder: (cardContext) => CoverCard(
      cover: ShortcutCover(icon: icon),
      name: library.name,
      onTap: () => _open(screen()),
      // Its menu holds Edit alone, an admin's.
      onLongPress: widget.account.isAdmin
          ? () => offerLibraryMenu(
              cardContext,
              widget.session,
              library,
              isAdmin: true,
              onModeChanged: () => _reloads.value++,
            )
          : null,
    ),
  );

  /// [book], the book server's part of the page, then the media servers' sections.
  Widget _withMediaSections(
    BuildContext context,
    List<Widget> book, {
    bool ownVideo = false,
  }) => CustomScrollView(
    slivers: [
      ...book,
      MediaSections(
        session: widget.session,
        mediaServers: widget.mediaServers,
        ownVideo: ownVideo,
        onOpen: (record, library) => _open(_mediaLibrary(record, library)),
        placeOf: _placeOf,
      ),
      SliverToBoxAdapter(
        child: SizedBox(height: coverPagePadding(context).bottom),
      ),
    ],
  );

  MediaPlace _placeOf(MediaServerEntry server) => MediaPlace(
    session: widget.session,
    catalogs: widget.catalogs,
    account: widget.account,
    downloads: widget.downloads,
    audiobooks: widget.audiobooks,
    mediaServers: widget.mediaServers,
    record: server,
    libraries: _bookLibraries,
  );

  Widget _mediaLibrary(MediaServerEntry server, MediaLibrary library) =>
      MediaLibraryScreen(
        session: widget.session,
        catalogs: widget.catalogs,
        account: widget.account,
        downloads: widget.downloads,
        audiobooks: widget.audiobooks,
        mediaServers: widget.mediaServers,
        record: server,
        library: library,
        libraries: _bookLibraries,
      );

  void _open(Widget screen) =>
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => screen));

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    return ListScreen<Library>(
      title: context.t('home.title'),
      emptyKey: 'home.empty',
      reloadKey: 'home.reload',
      reloadOn: _reloads,
      load: () async {
        unawaited(widget.mediaServers.loadLibraries());
        final timeLog = TimeLogScope.read(context);
        final reports = ReportsScope.read(context);
        final modules = ModulesScope.read(context);
        final libraries = await session.authorized(
          (api, sessionToken) => BrowseApi(api).libraries(sessionToken),
        );
        _bookLibraries = libraries;
        _ownVideo = MediaLibraries(
          libraries: [
            for (final library in libraries)
              if (library.type.module == 'video') MediaPlace.libraryOf(library),
          ],
        );
        unawaited(widget.downloads.sendWaiting());
        unawaited(timeLog?.send());
        // Switched off, reports' libraries are missing for everyone, and come back.
        if (reports != null && modules.isOn('reports')) {
          unawaited(
            reports.keepOnly({
              for (final library in libraries)
                if (library.type == LibraryType.reports) library.id,
            }),
          );
        }
        return libraries;
      },
      buildEmpty: true,
      failureBuilder: _offline,
      actions: [
        IconButton(
          icon: const Icon(Icons.search),
          tooltip: context.t('browse.search'),
          onPressed: () => _open(
            SearchScreen(
              session: session,
              catalogs: widget.catalogs,
              account: widget.account,
              downloads: widget.downloads,
              audiobooks: widget.audiobooks,
              mediaServers: widget.mediaServers,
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
      builder: _libraries,
    );
  }
}
