import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/series_screen.dart';
import 'package:bookserver/ui/shortcuts.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The shortcuts, then the libraries by name, the one being browsed marked: [current], or
/// [currentShortcut] on a shortcut's screen. Choosing another shows it in place of the screens
/// opened from the library grid, so Back still leads to the grid.
class LibrarySidebar extends StatelessWidget {
  const LibrarySidebar({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.libraries,
    this.current,
    this.currentShortcut,
  }) : assert(
         (current == null) != (currentShortcut == null),
         'a library or a shortcut is being browsed',
       );

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final List<Library> libraries;
  final Library? current;
  final Shortcut? currentShortcut;

  @override
  Widget build(BuildContext context) {
    // Over the content, the list hides the top bar's button that opened it.
    final overContent = Scaffold.maybeOf(context)?.hasDrawer ?? false;
    return SafeArea(
      child: ListView(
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
          for (final shortcut in Shortcut.values)
            ListTile(
              leading: Icon(shortcut.icon),
              title: Text(shortcut.title(context)),
              selected: shortcut == currentShortcut,
              onTap: () => _open(context, shortcut),
            ),
          const Divider(),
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
          for (final library in libraries)
            ListTile(
              title: Text(library.name),
              selected: library.id == current?.id,
              onTap: () => _choose(context, library),
            ),
        ],
      ),
    );
  }

  void _open(BuildContext context, Shortcut shortcut) {
    if (shortcut == currentShortcut) {
      Scaffold.maybeOf(context)?.closeDrawer();
      return;
    }
    _show(
      context,
      shortcut.screen(
        session: session,
        catalogs: catalogs,
        account: account,
        downloads: downloads,
        libraries: libraries,
      ),
    );
  }

  void _choose(BuildContext context, Library library) {
    if (library.id == current?.id) {
      Scaffold.maybeOf(context)?.closeDrawer();
      return;
    }
    _show(
      context,
      SeriesScreen(
        session: session,
        catalogs: catalogs,
        account: account,
        downloads: downloads,
        library: library,
        libraries: libraries,
      ),
    );
  }

  /// Shows [screen] in place of every screen above the library grid.
  void _show(BuildContext context, Widget screen) => Navigator.of(context)
      .pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => screen),
        (route) => route.isFirst,
      );
}
