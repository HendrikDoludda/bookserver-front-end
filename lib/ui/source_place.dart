import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// A library on a source: its key there, and its name.
typedef SourceLibrary = ({String key, String name});

/// What the screens of one kind of media share, whichever server they read from: the app's
/// controllers, and the library they were opened from with the sidebar that marks it — none from a
/// search or a download.
@immutable
abstract class SourcePlace {
  const SourcePlace({
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.audiobooks,
    required this.mediaServers,
    this.library,
    this.libraries,
    this.sidebar,
  });

  /// On the book server: in [library] when opened from one, with the [libraries] to switch to.
  SourcePlace.bookServer({
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.audiobooks,
    required this.mediaServers,
    Library? library,
    this.libraries,
  }) : library = library == null ? null : libraryOf(library),
       sidebar = library == null || libraries == null
           ? null
           : LibrarySidebar(
               session: session,
               catalogs: catalogs,
               account: account,
               downloads: downloads,
               audiobooks: audiobooks,
               mediaServers: mediaServers,
               libraries: libraries,
               current: library,
             );

  static SourceLibrary libraryOf(Library library) =>
      (key: '${library.id}', name: library.name);

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final AudiobookPlayer audiobooks;
  final MediaServersController mediaServers;
  final SourceLibrary? library;

  /// The book server's libraries, as the library grid loaded them.
  final List<Library>? libraries;
  final LibrarySidebar? sidebar;

  UserMenu userMenu() => UserMenu(
    session: session,
    catalogs: catalogs,
    account: account,
    downloads: downloads,
    mediaServers: mediaServers,
  );
}
