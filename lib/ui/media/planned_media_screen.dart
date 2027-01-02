import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/video_api.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/media/media_item_grid.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/shortcuts.dart';
import 'package:material_ui/material_ui.dart';

/// The book server's movies and shows on the user's plan to watch, the last added first, each
/// opening, playing and marked as in its library; one leaves the plan through its menu, or once it
/// is watched. The library sidebar beside them marks Plan to watch.
class PlannedMediaScreen extends StatefulWidget {
  const PlannedMediaScreen({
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

  /// The libraries in the sidebar.
  final List<Library> libraries;

  @override
  State<PlannedMediaScreen> createState() => _PlannedMediaScreenState();
}

class _PlannedMediaScreenState extends State<PlannedMediaScreen> {
  /// Loads the plan again, keeping it on screen: a page or the player closed, or a menu changed
  /// an entry.
  final _reloads = ValueNotifier(0);

  // Kept from the start: signing out takes the book server away while the screen still shows.
  late final _place = MediaPlace(
    session: widget.session,
    catalogs: widget.catalogs,
    account: widget.account,
    downloads: widget.downloads,
    audiobooks: widget.audiobooks,
    mediaServers: widget.mediaServers,
    record: widget.mediaServers.bookServer!,
    libraries: widget.libraries,
  );

  @override
  void dispose() {
    _reloads.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) {
      _reloads.value++;
    }
  }

  @override
  Widget build(BuildContext context) => ListScreen<MediaItem>(
    title: Shortcut.planToWatch.title(context),
    emptyKey: 'home.plan_to_watch_empty',
    reloadKey: 'home.reload',
    reloadOn: _reloads,
    load: () =>
        widget.session.authorized((api, token) => VideoApi(api).planned(token)),
    actions: [_place.userMenu()],
    sidebar: LibrarySidebar(
      session: widget.session,
      catalogs: widget.catalogs,
      account: widget.account,
      downloads: widget.downloads,
      audiobooks: widget.audiobooks,
      mediaServers: widget.mediaServers,
      libraries: widget.libraries,
      currentShortcut: Shortcut.planToWatch,
    ),
    builder: (context, items) =>
        MediaItemGrid(place: _place, items: items, onChanged: _changed),
  );
}
