import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/manage/edit_menu.dart';
import 'package:bookserver/ui/search_screen.dart';
import 'package:bookserver/ui/series_screen.dart';
import 'package:bookserver/ui/shortcuts.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// The first screen once signed in: the shortcuts — such as the books the user is in the middle
/// of — then the server's libraries, each showing how much of it the user has read, and a search
/// across them. An admin's long press on a library offers to edit it.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;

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
      load: () => session.authorized(
        (api, sessionToken) => BrowseApi(api).libraries(sessionToken),
      ),
      actions: [
        IconButton(
          icon: const Icon(Icons.search),
          tooltip: context.t('browse.search'),
          onPressed: () => _open(
            SearchScreen(
              session: session,
              catalogs: widget.catalogs,
              account: widget.account,
            ),
          ),
        ),
        UserMenu(
          session: session,
          catalogs: widget.catalogs,
          account: widget.account,
        ),
      ],
      // An admin's menu shows once the account says so.
      builder: (context, libraries) => ListenableBuilder(
        listenable: widget.account,
        builder: (context, _) => CoverGrid(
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
                    libraries: libraries,
                  ),
                ),
              );
            }
            final library = libraries[index - Shortcut.values.length];
            final read = finishedShare(
              library.finishedCount,
              library.bookCount,
            );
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
                    library: library,
                    libraries: libraries,
                  ),
                ),
                // The libraries load again by themselves once this screen is on top again.
                onLongPress: widget.account.isAdmin
                    ? () => offerLibraryEdit(cardContext, session, library)
                    : null,
              ),
            );
          },
        ),
      ),
    );
  }
}
