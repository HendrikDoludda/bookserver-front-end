import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/downloads_screen.dart';
import 'package:bookserver/ui/planned_screen.dart';
import 'package:bookserver/ui/started_screen.dart';
import 'package:material_ui/material_ui.dart';

/// A list the app fills by itself. The shortcuts sit beside the libraries, in this order: first
/// on the home grid and first in the library sidebar.
enum Shortcut {
  continueReading,
  planToRead,
  downloads;

  /// What its card and its entry in the sidebar show.
  IconData get icon => switch (this) {
    Shortcut.continueReading => Icons.auto_stories,
    Shortcut.planToRead => Icons.bookmark,
    Shortcut.downloads => Icons.download_for_offline,
  };

  /// Its name, which its screen has as its title too.
  String title(BuildContext context) => switch (this) {
    Shortcut.continueReading => context.t('home.continue_reading'),
    Shortcut.planToRead => context.t('home.plan_to_read'),
    Shortcut.downloads => context.t('home.downloads'),
  };

  /// Its screen, with [libraries] in its sidebar.
  Widget screen({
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
  };
}
