import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/manage/manage_screen.dart';
import 'package:bookserver/ui/settings_screen.dart';
import 'package:material_ui/material_ui.dart';

/// The signed-in user's menu, at the top right of the browse screens and the web page's Manage:
/// Settings, Manage for an admin where it [offersManage], and Sign out — which, while the account
/// has books downloaded, asks first and deletes them.
class UserMenu extends StatelessWidget {
  const UserMenu({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    this.offersManage = true,
    this.downloads,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final bool offersManage;

  /// The account's downloads; null where the app keeps none, as on the web page.
  final DownloadsController? downloads;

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
                ),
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

  /// Signs out at once, or — while the account has books downloaded — after asking, sending the
  /// places waiting on the device and deleting the downloads.
  Future<void> _signOut(BuildContext context) async {
    final downloads = this.downloads;
    final count = downloads?.count ?? 0;
    if (downloads == null || count == 0) {
      await session.logOut();
      return;
    }
    if (await confirmDelete(
      context,
      titleKey: 'menu.sign_out_question',
      explanationKey: 'menu.sign_out_explanation',
      confirmKey: 'menu.sign_out',
      count: count,
    )) {
      await downloads.signOut();
    }
  }
}

enum _Entry { settings, manage, signOut }
