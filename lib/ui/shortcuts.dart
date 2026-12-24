import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/downloads_screen.dart';
import 'package:bookserver/ui/modules_scope.dart';
import 'package:bookserver/ui/music/playlists_screen.dart';
import 'package:bookserver/ui/planned_screen.dart';
import 'package:bookserver/ui/reports/reports_scope.dart';
import 'package:bookserver/ui/reports/reports_screen.dart';
import 'package:bookserver/ui/started_screen.dart';
import 'package:material_ui/material_ui.dart';

/// A list the app fills by itself. The shortcuts sit beside the libraries, in this order: first
/// on the home grid and first in the library sidebar.
enum Shortcut {
  continueReading,
  planToRead,
  downloads,
  playlists,
  reports;

  /// The shortcuts shown, in their order: Continue reading and Plan to read only while books is
  /// switched on, Playlists only while music is, Reports only while reports are and the app keeps
  /// them.
  static List<Shortcut> shownIn(BuildContext context) {
    final modules = ModulesScope.of(context);
    final keepsReports = ReportsScope.read(context) != null;
    return [
      for (final shortcut in values)
        if (switch (shortcut.module) {
              final module? => modules.isOn(module),
              null => true,
            } &&
            (shortcut != Shortcut.reports || keepsReports))
          shortcut,
    ];
  }

  /// The module whose routes its screen asks; none for Downloads, which holds every module's.
  String? get module => switch (this) {
    Shortcut.continueReading || Shortcut.planToRead => 'books',
    Shortcut.downloads => null,
    Shortcut.playlists => 'music',
    Shortcut.reports => 'reports',
  };

  /// What its card and its entry in the sidebar show.
  IconData get icon => switch (this) {
    Shortcut.continueReading => Icons.auto_stories,
    Shortcut.planToRead => Icons.bookmark,
    Shortcut.downloads => Icons.download_for_offline,
    Shortcut.playlists => Icons.queue_music,
    Shortcut.reports => Icons.description,
  };

  /// Its name, which its screen has as its title too.
  String title(BuildContext context) => switch (this) {
    Shortcut.continueReading => context.t('home.continue_reading'),
    Shortcut.planToRead => context.t('home.plan_to_read'),
    Shortcut.downloads => context.t('home.downloads'),
    Shortcut.playlists => context.t('music.playlists'),
    Shortcut.reports => context.t('reports.title'),
  };

  /// Its screen, with [libraries] in its sidebar.
  Widget screen(
    BuildContext context, {
    required SessionController session,
    required CatalogController catalogs,
    required AccountController account,
    required DownloadsController downloads,
    required AudiobookPlayer audiobooks,
    required MediaServersController mediaServers,
    required List<Library> libraries,
  }) => switch (this) {
    Shortcut.continueReading => StartedScreen(
      session: session,
      catalogs: catalogs,
      account: account,
      downloads: downloads,
      audiobooks: audiobooks,
      mediaServers: mediaServers,
      libraries: libraries,
    ),
    Shortcut.planToRead => PlannedScreen(
      session: session,
      catalogs: catalogs,
      account: account,
      downloads: downloads,
      audiobooks: audiobooks,
      mediaServers: mediaServers,
      libraries: libraries,
    ),
    Shortcut.downloads => DownloadsScreen(
      session: session,
      catalogs: catalogs,
      account: account,
      downloads: downloads,
      audiobooks: audiobooks,
      mediaServers: mediaServers,
      libraries: libraries,
    ),
    Shortcut.playlists => PlaylistsScreen(
      session: session,
      catalogs: catalogs,
      account: account,
      downloads: downloads,
      audiobooks: audiobooks,
      mediaServers: mediaServers,
      libraries: libraries,
    ),
    Shortcut.reports => ReportsScreen(
      reports: ReportsScope.read(context)!,
      session: session,
      catalogs: catalogs,
      account: account,
      downloads: downloads,
      audiobooks: audiobooks,
      mediaServers: mediaServers,
      libraries: libraries,
    ),
  };
}
