import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/media/media_item_card.dart';
import 'package:bookserver/ui/media/media_item_screen.dart';
import 'package:bookserver/ui/media/media_show_screen.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// A media server's library: its movies or shows as posters, by name, each with its year and how
/// far the user watched it, and the libraries to switch to beside them. A movie opens its details,
/// a show its seasons.
class MediaLibraryScreen extends StatefulWidget {
  const MediaLibraryScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.mediaServers,
    required this.record,
    required this.library,
    required this.libraries,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final MediaServersController mediaServers;

  /// The account's record of the server [library] is on.
  final MediaServerRecord record;
  final MediaLibrary library;

  /// The book server's libraries, as the library grid loaded them, for the sidebar.
  final List<Library> libraries;

  @override
  State<MediaLibraryScreen> createState() => _MediaLibraryScreenState();
}

class _MediaLibraryScreenState extends State<MediaLibraryScreen> {
  /// Loads the items again, keeping them on screen: a screen opened from here closed, and what the
  /// user watched there shows.
  final _reloads = ValueNotifier(0);

  @override
  void dispose() {
    _reloads.dispose();
    super.dispose();
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
    if (mounted) {
      _reloads.value++;
    }
  }

  void _openItem(MediaItem item) => _open(
    item.kind == MediaItemKind.show
        ? MediaShowScreen(
            session: widget.session,
            catalogs: widget.catalogs,
            account: widget.account,
            downloads: widget.downloads,
            mediaServers: widget.mediaServers,
            record: widget.record,
            library: widget.library,
            libraries: widget.libraries,
            show: item,
          )
        : MediaItemScreen(
            mediaServers: widget.mediaServers,
            record: widget.record,
            item: item,
          ),
  );

  @override
  Widget build(BuildContext context) {
    final mediaServers = widget.mediaServers;
    final record = widget.record;
    return ListScreen<MediaItem>(
      title: widget.library.name,
      emptyKey: 'media.library_empty',
      reloadKey: 'home.reload',
      reloadOn: _reloads,
      load: () =>
          mediaServers.ask(record.id, (server) => server.items(widget.library)),
      actions: [
        UserMenu(
          session: widget.session,
          catalogs: widget.catalogs,
          account: widget.account,
          downloads: widget.downloads,
          mediaServers: mediaServers,
        ),
      ],
      sidebar: LibrarySidebar(
        session: widget.session,
        catalogs: widget.catalogs,
        account: widget.account,
        downloads: widget.downloads,
        mediaServers: mediaServers,
        libraries: widget.libraries,
        currentMedia: (recordId: record.id, libraryId: widget.library.id),
      ),
      builder: (context, items) => CoverGrid(
        itemCount: items.length,
        withDetail: true,
        itemBuilder: (context, index) {
          final item = items[index];
          return MediaItemCard(
            mediaServers: mediaServers,
            recordId: record.id,
            item: item,
            // A year is a name, not an amount: no digit grouping.
            detail: item.year?.toString(),
            onTap: () => _openItem(item),
          );
        },
      ),
    );
  }
}
