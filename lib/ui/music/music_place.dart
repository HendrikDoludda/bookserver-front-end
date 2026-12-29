import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/book_server_music.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/music_source.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// What the music screens share: the app's controllers, the [source] they read from, and the
/// library they were opened from with the sidebar that marks it — none from a search or a
/// download.
@immutable
class MusicPlace {
  const MusicPlace({
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.audiobooks,
    required this.mediaServers,
    required this.source,
    this.library,
    this.libraries,
    this.sidebar,
  });

  /// On the book server; in [library] when opened from one, with the [libraries] to switch to.
  factory MusicPlace.bookServer({
    required SessionController session,
    required CatalogController catalogs,
    required AccountController account,
    required DownloadsController downloads,
    required AudiobookPlayer audiobooks,
    required MediaServersController mediaServers,
    Library? library,
    List<Library>? libraries,
  }) => MusicPlace(
    session: session,
    catalogs: catalogs,
    account: account,
    downloads: downloads,
    audiobooks: audiobooks,
    mediaServers: mediaServers,
    source: BookServerMusic(session, downloads: downloads),
    library: library == null
        ? null
        : (key: '${library.id}', name: library.name),
    libraries: libraries,
    sidebar: library == null || libraries == null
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
          ),
  );

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final AudiobookPlayer audiobooks;
  final MediaServersController mediaServers;
  final MusicSource source;

  /// The library's key on [source], and its name.
  final ({String key, String name})? library;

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
