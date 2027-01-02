import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/library_type.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// What a media server's pages share: the app's controllers, the record of the server — or the
/// book server's entry — and the library they were opened from, which the sidebar marks among the
/// book server's [libraries].
@immutable
class MediaPlace {
  const MediaPlace({
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.audiobooks,
    required this.mediaServers,
    required this.record,
    this.library,
    this.libraries = const [],
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final AudiobookPlayer audiobooks;
  final MediaServersController mediaServers;

  /// The server the pages show.
  final MediaServerEntry record;

  /// The library the pages were opened from; null when they weren't, and then they have no
  /// sidebar.
  final MediaLibrary? library;

  /// The book server's libraries, as the library grid loaded them, for the sidebar.
  final List<Library> libraries;

  /// The book server's own [library] of movies or of shows, as its pages take one.
  static MediaLibrary libraryOf(Library library) => MediaLibrary(
    id: '${library.id}',
    name: library.name,
    kind: library.type == LibraryType.shows
        ? MediaLibraryKind.shows
        : MediaLibraryKind.movies,
  );

  /// Whether the user decides what belongs to [item], such as its online details: an admin, for a
  /// movie or a show of the book server's own.
  bool manages(MediaItem item) =>
      account.isAdmin &&
      record is BookServerEntry &&
      (item.kind == MediaItemKind.movie || item.kind == MediaItemKind.show);

  UserMenu userMenu() => UserMenu(
    session: session,
    catalogs: catalogs,
    account: account,
    downloads: downloads,
    mediaServers: mediaServers,
  );

  /// The libraries to switch to, [library] marked; null without one.
  LibrarySidebar? sidebar() => switch (library) {
    final library? => LibrarySidebar(
      session: session,
      catalogs: catalogs,
      account: account,
      downloads: downloads,
      audiobooks: audiobooks,
      mediaServers: mediaServers,
      libraries: libraries,
      currentMedia: (recordId: record.id, libraryId: library.id),
    ),
    null => null,
  };
}
