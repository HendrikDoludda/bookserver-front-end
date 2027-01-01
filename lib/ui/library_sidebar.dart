import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/library_type.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/media/media_library_screen.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/media/media_sections.dart';
import 'package:bookserver/ui/music/music_library_screen.dart';
import 'package:bookserver/ui/music/music_place.dart';
import 'package:bookserver/ui/photos/photo_library_screen.dart';
import 'package:bookserver/ui/photos/photo_place.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/reports/reports_scope.dart';
import 'package:bookserver/ui/reports/reports_screen.dart';
import 'package:bookserver/ui/series_screen.dart';
import 'package:bookserver/ui/shortcuts.dart';
import 'package:bookserver/ui/source_place.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A media server's library being browsed: [libraryId] of record [recordId].
typedef CurrentMediaLibrary = ({String recordId, String libraryId});

/// The padding of a row under a heading: one step further in than the heading, so it reads as
/// the heading's.
const _underHeading = EdgeInsetsDirectional.only(
  start: Spacing.medium * 2,
  end: Spacing.large,
);

/// The shortcuts, then the libraries by name, the one being browsed marked: [current], or
/// [currentShortcut] on a shortcut's screen, or [currentMedia]. Once media servers show, the
/// libraries come in a group per server, each under its name with a fold button: the book
/// server's first, under its address. Choosing another library shows it in place of the screens
/// opened from the library grid, so Back still leads to the grid.
class LibrarySidebar extends StatelessWidget {
  const LibrarySidebar({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.audiobooks,
    required this.mediaServers,
    required this.libraries,
    this.current,
    this.currentShortcut,
    this.currentMedia,
  }) : assert(
         (current == null ? 0 : 1) +
                 (currentShortcut == null ? 0 : 1) +
                 (currentMedia == null ? 0 : 1) ==
             1,
         "a library, a shortcut or a media server's library is being browsed",
       );

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final AudiobookPlayer audiobooks;
  final MediaServersController mediaServers;
  final List<Library> libraries;
  final Library? current;
  final Shortcut? currentShortcut;
  final CurrentMediaLibrary? currentMedia;

  @override
  Widget build(BuildContext context) {
    // Over the content, the list hides the top bar's button that opened it.
    final overContent = Scaffold.maybeOf(context)?.hasDrawer ?? false;
    return SafeArea(
      child: ListenableBuilder(
        listenable: mediaServers,
        builder: (context, _) => ListView(
          children: [
            if (overContent)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: Spacing.small),
                child: SizedBox(
                  height: kToolbarHeight,
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: CloseButton(
                      onPressed: () => Scaffold.of(context).closeDrawer(),
                    ),
                  ),
                ),
              ),
            for (final shortcut in Shortcut.shownIn(context))
              ListTile(
                leading: Icon(shortcut.icon),
                title: Text(shortcut.title(context)),
                selected: shortcut == currentShortcut,
                onTap: () => _open(context, shortcut),
              ),
            const Divider(),
            if (mediaServers.servers.isEmpty) ...[
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: Spacing.medium,
                  vertical: Spacing.small,
                ),
                child: Semantics(
                  header: true,
                  child: Text(
                    context.t('menu.libraries'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ),
              ..._bookLibraries(context),
            ] else ...[
              _heading(Preferences.bookServer, switch (session.stage) {
                LoggedIn(:final server) => server.authority,
                _ => context.t('menu.libraries'),
              }),
              if (!_folded(context, Preferences.bookServer))
                ..._bookLibraries(context),
              for (final record in mediaServers.servers) ...[
                _heading(record.id, record.name),
                if (!_folded(context, record.id))
                  ..._mediaLibraries(context, record),
              ],
            ],
          ],
        ),
      ),
    );
  }

  bool _folded(BuildContext context, String server) =>
      PreferencesScope.of(context).preferences.foldedServers.contains(server);

  Widget _heading(String server, String name) => Padding(
    padding: const EdgeInsetsDirectional.only(
      start: Spacing.medium,
      end: Spacing.small,
    ),
    child: ServerHeading(server: server, name: name),
  );

  List<Widget> _bookLibraries(BuildContext context) => [
    for (final library in libraries)
      if (ReportsScope.opens(context, library))
        ListTile(
          contentPadding: _underHeading,
          title: Text(library.name),
          selected: _isCurrent(library),
          onTap: () => _choose(context, library),
        ),
  ];

  /// Whether the book server's [library] is the one being browsed: one of movies or shows is
  /// browsed as a media server's.
  bool _isCurrent(Library library) => switch (currentMedia) {
    final media? =>
      media.recordId == mediaServers.bookServer?.id &&
          media.libraryId == '${library.id}',
    null => library.id == current?.id,
  };

  /// Record [record]'s libraries as the app last loaded them, or why there are none.
  List<Widget> _mediaLibraries(BuildContext context, MediaServerRecord record) {
    if (!record.signedIn) {
      return [
        ListTile(
          contentPadding: _underHeading,
          title: Text(context.t('media.signed_out')),
        ),
      ];
    }
    final state = mediaServers.librariesOf(record.id);
    final libraries = state.libraries;
    return [
      if (state.loading)
        const Padding(
          padding: EdgeInsetsDirectional.only(
            start: Spacing.medium * 2,
            end: Spacing.medium,
          ),
          child: LinearProgressIndicator(),
        ),
      if (state.error != null)
        ListTile(
          contentPadding: _underHeading,
          title: Text(context.t('menu.media_failed')),
          trailing: IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: context.t('home.reload'),
            onPressed: () => mediaServers.loadLibraries(id: record.id),
          ),
        )
      else if (libraries != null && libraries.isEmpty)
        ListTile(
          contentPadding: _underHeading,
          title: Text(context.t('home.media_empty')),
        )
      else
        for (final library in libraries ?? const <MediaLibrary>[])
          ListTile(
            contentPadding: _underHeading,
            title: Text(library.name),
            selected:
                currentMedia?.recordId == record.id &&
                currentMedia?.libraryId == library.id,
            onTap: () => _chooseMedia(context, record, library),
          ),
    ];
  }

  void _open(BuildContext context, Shortcut shortcut) {
    if (shortcut == currentShortcut) {
      Scaffold.maybeOf(context)?.closeDrawer();
      return;
    }
    _show(
      context,
      shortcut.screen(
        context,
        session: session,
        catalogs: catalogs,
        account: account,
        downloads: downloads,
        audiobooks: audiobooks,
        mediaServers: mediaServers,
        libraries: libraries,
      ),
    );
  }

  void _choose(BuildContext context, Library library) {
    if (_isCurrent(library)) {
      Scaffold.maybeOf(context)?.closeDrawer();
      return;
    }
    _show(context, switch (library.type) {
      LibraryType.music => MusicLibraryScreen(
        place: MusicPlace.bookServer(
          session: session,
          catalogs: catalogs,
          account: account,
          downloads: downloads,
          audiobooks: audiobooks,
          mediaServers: mediaServers,
          library: library,
          libraries: libraries,
        ),
        library: SourcePlace.libraryOf(library),
      ),
      LibraryType.photos => PhotoLibraryScreen(
        place: PhotoPlace.bookServer(
          session: session,
          catalogs: catalogs,
          account: account,
          downloads: downloads,
          audiobooks: audiobooks,
          mediaServers: mediaServers,
          library: library,
          libraries: libraries,
        ),
        library: SourcePlace.libraryOf(library),
      ),
      LibraryType.reports => ReportsScreen(
        reports: ReportsScope.read(context)!,
        session: session,
        catalogs: catalogs,
        account: account,
        downloads: downloads,
        audiobooks: audiobooks,
        mediaServers: mediaServers,
        library: library,
        libraries: libraries,
      ),
      LibraryType.movies || LibraryType.shows => _mediaLibrary(
        // Signed in, as the sidebar's screens are, the book server has its entry.
        mediaServers.bookServer!,
        MediaPlace.libraryOf(library),
      ),
      _ => SeriesScreen(
        session: session,
        catalogs: catalogs,
        account: account,
        downloads: downloads,
        audiobooks: audiobooks,
        mediaServers: mediaServers,
        library: library,
        libraries: libraries,
      ),
    });
  }

  void _chooseMedia(
    BuildContext context,
    MediaServerRecord record,
    MediaLibrary library,
  ) {
    if (currentMedia?.recordId == record.id &&
        currentMedia?.libraryId == library.id) {
      Scaffold.maybeOf(context)?.closeDrawer();
      return;
    }
    _show(context, _mediaLibrary(record, library));
  }

  Widget _mediaLibrary(MediaServerEntry server, MediaLibrary library) =>
      MediaLibraryScreen(
        session: session,
        catalogs: catalogs,
        account: account,
        downloads: downloads,
        audiobooks: audiobooks,
        mediaServers: mediaServers,
        record: server,
        library: library,
        libraries: libraries,
      );

  /// Shows [screen] in place of every screen above the library grid.
  void _show(BuildContext context, Widget screen) => Navigator.of(context)
      .pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => screen),
        (route) => route.isFirst,
      );
}
