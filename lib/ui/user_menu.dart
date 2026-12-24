import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/manage/manage_screen.dart';
import 'package:bookserver/ui/reports/reports_scope.dart';
import 'package:bookserver/ui/settings_screen.dart';
import 'package:bookserver/ui/statistics_screen.dart';
import 'package:material_ui/material_ui.dart';

/// The signed-in user's menu, at the top right of the browse screens and the web page's Manage:
/// Settings, Statistics, Manage for an admin where it [offersManage], and Sign out — which, while the account
/// has books downloaded, media servers added or changes to reports waiting, asks first and deletes
/// them.
class UserMenu extends StatelessWidget {
  const UserMenu({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.mediaServers,
    this.offersManage = true,
    this.downloads,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final bool offersManage;

  /// The account's downloads; null where the app keeps none, as on the web page.
  final DownloadsController? downloads;

  /// The account's media servers; null where the app plays no video, as on the web page.
  final MediaServersController? mediaServers;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<_Entry>(
      icon: const Icon(Icons.account_circle),
      tooltip: context.t('menu.user'),
      onSelected: (entry) {
        switch (entry) {
          case _Entry.settings:
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SettingsScreen(
                  session: session,
                  catalogs: catalogs,
                  account: account,
                  downloads: downloads,
                  mediaServers: mediaServers,
                ),
              ),
            );
          case _Entry.statistics:
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => StatisticsScreen(session: session),
              ),
            );
          case _Entry.manage:
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ManageScreen(
                  session: session,
                  catalogs: catalogs,
                  account: account,
                ),
              ),
            );
          case _Entry.signOut:
            _signOut(context);
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          value: _Entry.settings,
          child: Text(context.t('menu.settings')),
        ),
        PopupMenuItem(
          value: _Entry.statistics,
          child: Text(context.t('menu.statistics')),
        ),
        if (offersManage && account.isAdmin)
          PopupMenuItem(
            value: _Entry.manage,
            child: Text(context.t('menu.manage')),
          ),
        PopupMenuItem(
          value: _Entry.signOut,
          child: Text(context.t('menu.sign_out')),
        ),
      ],
    );
  }

  /// Signs out at once, or — while the account has books downloaded, media servers added or
  /// changes to reports waiting — after asking: signs out of the media servers and deletes them,
  /// sends the places and changes waiting on the device and deletes the downloads and reports.
  Future<void> _signOut(BuildContext context) async {
    final downloads = this.downloads;
    final mediaServers = this.mediaServers;
    final reports = ReportsScope.read(context);
    final downloaded = downloads?.count ?? 0;
    final added = mediaServers?.servers.length ?? 0;
    final unsent = reports?.waitingCount ?? 0;
    if ((downloaded > 0 || added > 0 || unsent > 0) &&
        !await confirmDeleteCounts(
          context,
          titleKey: 'menu.sign_out_title',
          counts: [
            ('menu.sign_out_downloads', downloaded),
            ('menu.sign_out_media', added),
            ('menu.sign_out_reports', unsent),
          ],
          explanationKey: 'menu.sign_out_explanation',
          confirmKey: 'menu.sign_out',
        )) {
      return;
    }
    // Gone from the device at once; the media servers are told while the book server is.
    final mediaGone = mediaServers?.signOutAll();
    final signOut = downloads != null && downloaded > 0
        ? downloads.signOut
        : session.logOut;
    await (reports?.signOutWith(signOut) ?? signOut());
    await mediaGone;
  }
}

enum _Entry { settings, statistics, manage, signOut }
