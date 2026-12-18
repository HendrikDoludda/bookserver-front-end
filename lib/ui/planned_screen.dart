import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/continue_series.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/download_badge.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/open_series.dart';
import 'package:bookserver/ui/series_menu.dart';
import 'package:bookserver/ui/shortcuts.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// The series on the user's plan to read, the last added first: a tap opens one in the first of
/// its libraries the app knows, a long press takes it off the plan and lets an admin edit it. The
/// library sidebar beside them marks Plan to read.
class PlannedScreen extends StatefulWidget {
  const PlannedScreen({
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
  State<PlannedScreen> createState() => _PlannedScreenState();
}

class _PlannedScreenState extends State<PlannedScreen> {
  /// Loads the series again, keeping them on screen: a series closed, or the menu changed one.
  final _reloads = ValueNotifier(0);

  /// The libraries a series opens in: the sidebar's, until opening one loads them again.
  late List<Library> _libraries = widget.libraries;

  @override
  void dispose() {
    _reloads.dispose();
    super.dispose();
  }

  void _reload() {
    if (mounted) {
      _reloads.value++;
    }
  }

  Future<void> _open(Series series) async {
    final libraries = await openSeries(
      context,
      session: widget.session,
      catalogs: widget.catalogs,
      account: widget.account,
      downloads: widget.downloads,
      audiobooks: widget.audiobooks,
      mediaServers: widget.mediaServers,
      series: series,
      libraries: _libraries,
    );
    if (libraries != null) {
      _libraries = libraries;
      _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    return ListScreen<Series>(
      title: context.t('home.plan_to_read'),
      emptyKey: 'home.plan_empty',
      reloadKey: 'home.reload',
      reloadOn: _reloads,
      load: () => session.authorized(
        (api, sessionToken) => BrowseApi(api).plannedSeries(sessionToken),
      ),
      actions: [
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
        currentShortcut: Shortcut.planToRead,
      ),
      builder: (context, series) => CoverGrid(
        itemCount: series.length,
        withDetail: true,
        itemBuilder: (context, index) {
          final one = series[index];
          final read = finishedShare(one.finishedCount, one.bookCount);
          // The grid builds every card in its own context: the menu needs the card's.
          return Builder(
            builder: (cardContext) => CoverCard(
              cover: Cover(
                session: session,
                kind: CoverKind.series,
                id: one.id,
              ),
              name: one.name,
              detail: context.plural('browse.book_count', one.bookCount),
              progress: read.progress,
              finished: read.finished,
              badge: DownloadBadge.series(
                downloads: widget.downloads,
                seriesId: one.id,
              ),
              onTap: () => _open(one),
              onLongPress: () => offerSeriesMenu(
                cardContext,
                session,
                one,
                isAdmin: widget.account.isAdmin,
                onChanged: _reload,
                downloads: widget.downloads,
              ),
              action: continueSeries(
                this.context,
                session: session,
                seriesId: one.id,
                account: widget.account,
                downloads: widget.downloads,
                audiobooks: widget.audiobooks,
                onClosed: _reload,
              ),
            ),
          );
        },
      ),
    );
  }
}
