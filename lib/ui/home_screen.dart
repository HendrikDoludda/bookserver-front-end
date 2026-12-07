import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/downloads_screen.dart';
import 'package:bookserver/ui/library_menu.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/search_screen.dart';
import 'package:bookserver/ui/series_screen.dart';
import 'package:bookserver/ui/shortcuts.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// The first screen once signed in: the shortcuts — such as the books the user is in the middle
/// of — then the server's libraries, each showing how much of it the user has read, and a search
/// across them. A long press on a library offers the user's reading mode for its series, and an
/// admin to edit it. When the libraries don't load, the books downloaded to the device stay in
/// reach, under why and Reload.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  /// Loads the libraries again, keeping them on screen: this screen is on top again.
  final _reloads = ValueNotifier(0);

  /// Whether a screen lies over this one.
  var _covered = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Whichever screen closed last: the sidebar's switch to another library replaces the screen
    // opened from here, so waiting for that one to close would reload too early.
    final onTop = ModalRoute.isCurrentOf(context) ?? true;
    if (onTop && _covered) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _reloads.value++;
        }
      });
    }
    _covered = !onTop;
  }

  @override
  void dispose() {
    _reloads.dispose();
    super.dispose();
  }

  /// Why the libraries didn't load and [reload], above the Downloads card while the account has
  /// books downloaded.
  Widget _offline(BuildContext context, String text, Widget reload) =>
      ListenableBuilder(
        listenable: widget.downloads,
        builder: (context, _) {
          final color = Theme.of(context).colorScheme.error;
          if (widget.downloads.count == 0) {
            return Notice(text: text, color: color, action: reload);
          }
          return CoverGrid(
            header: Column(
              spacing: Spacing.medium,
              children: [
                Text(
                  text,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: color),
                ),
                reload,
              ],
            ),
            itemCount: 1,
            itemBuilder: (context, _) => CoverCard(
              cover: ShortcutCover(icon: Shortcut.downloads.icon),
              name: Shortcut.downloads.title(context),
              onTap: () => _open(
                DownloadsScreen(
                  session: widget.session,
                  catalogs: widget.catalogs,
                  account: widget.account,
                  downloads: widget.downloads,
                ),
              ),
            ),
          );
        },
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
        final libraries = await session.authorized(
          (api, sessionToken) => BrowseApi(api).libraries(sessionToken),
        );
        unawaited(widget.downloads.sendWaiting());
        return libraries;
      },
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
            ),
          ),
        ),
        UserMenu(
          session: session,
          catalogs: widget.catalogs,
          account: widget.account,
          downloads: widget.downloads,
        ),
      ],
      builder: (context, libraries) => CoverGrid(
        itemCount: Shortcut.values.length + libraries.length,
        withDetail: true,
        itemBuilder: (context, index) {
          if (index < Shortcut.values.length) {
            final shortcut = Shortcut.values[index];
            return CoverCard(
              cover: ShortcutCover(icon: shortcut.icon),
              name: shortcut.title(context),
              onTap: () => _open(
                shortcut.screen(
                  session: session,
                  catalogs: widget.catalogs,
                  account: widget.account,
                  downloads: widget.downloads,
                  libraries: libraries,
                ),
              ),
            );
          }
          final library = libraries[index - Shortcut.values.length];
          final read = finishedShare(library.finishedCount, library.bookCount);
          // The grid builds every card in its own context: the menu needs the card's.
          return Builder(
            builder: (cardContext) => CoverCard(
              cover: Cover(
                session: session,
                kind: CoverKind.library,
                id: library.id,
              ),
              name: library.name,
              detail: context.plural(
                'browse.series_count',
                library.seriesCount,
              ),
              progress: read.progress,
              finished: read.finished,
              onTap: () => _open(
                SeriesScreen(
                  session: session,
                  catalogs: widget.catalogs,
                  account: widget.account,
                  downloads: widget.downloads,
                  library: library,
                  libraries: libraries,
                ),
              ),
              // A saved edit loads the libraries again by itself, as this screen comes back on
              // top; a new mode does once the server has it.
              onLongPress: () => offerLibraryMenu(
                cardContext,
                session,
                library,
                isAdmin: widget.account.isAdmin,
                onModeChanged: () => _reloads.value++,
              ),
            ),
          );
        },
      ),
    );
  }
}
