import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/manage/conversion_screen.dart';
import 'package:bookserver/ui/manage/email_settings_screen.dart';
import 'package:bookserver/ui/manage/manage_directories_screen.dart';
import 'package:bookserver/ui/manage/manage_languages_screen.dart';
import 'package:bookserver/ui/manage/manage_libraries_screen.dart';
import 'package:bookserver/ui/manage/manage_series_screen.dart';
import 'package:bookserver/ui/manage/manage_users_screen.dart';
import 'package:bookserver/ui/manage/modules_screen.dart';
import 'package:bookserver/ui/manage/online_sources_screen.dart';
import 'package:bookserver/ui/manage/scan_screen.dart';
import 'package:bookserver/ui/manage/upload_screen.dart';
import 'package:bookserver/ui/modules_scope.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// What an admin manages, one entry each: the folders the server scans, its scans of them,
/// uploading files into them (not in a browser), the libraries, the series, the online sources
/// their details are looked up through, how movies and shows are converted while that module is
/// on, the modules switched on, the languages the app is shown in, the users, and the mail server
/// the server sends its codes through.
class ManageScreen extends StatelessWidget {
  const ManageScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    this.actions = const [],
  });

  final SessionController session;

  /// The signed-in user's own account, which Users marks.
  final AccountController account;

  /// The catalog on screen, which the languages' changes reach.
  final CatalogController catalogs;

  /// The buttons at the end of its top bar.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.t('manage.title')), actions: actions),
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.folder),
            title: Text(context.t('manage.folders')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () =>
                _open(context, ManageDirectoriesScreen(session: session)),
          ),
          ListTile(
            leading: const Icon(Icons.sync),
            title: Text(context.t('manage.scans')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(context, ScanScreen(session: session)),
          ),
          // In a browser, package:http gathers a request's whole body in memory before sending
          // it, so a large book would fill the tab's memory.
          if (!kIsWeb)
            ListTile(
              leading: const Icon(Icons.upload_file),
              title: Text(context.t('manage.upload')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _open(context, UploadScreen(session: session)),
            ),
          ListTile(
            leading: const Icon(Icons.collections_bookmark),
            title: Text(context.t('manage.libraries')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () =>
                _open(context, ManageLibrariesScreen(session: session)),
          ),
          ListTile(
            leading: const Icon(Icons.auto_stories),
            title: Text(context.t('manage.series')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(context, ManageSeriesScreen(session: session)),
          ),
          ListTile(
            leading: const Icon(Icons.travel_explore),
            title: Text(context.t('manage.online_sources')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(context, OnlineSourcesScreen(session: session)),
          ),
          if (ModulesScope.of(context).isOn('video'))
            ListTile(
              leading: const Icon(Icons.movie_filter),
              title: Text(context.t('manage.conversion')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _open(context, ConversionScreen(session: session)),
            ),
          ListTile(
            leading: const Icon(Icons.extension),
            title: Text(context.t('manage.modules')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(context, ModulesScreen(session: session)),
          ),
          ListTile(
            leading: const Icon(Icons.translate),
            title: Text(context.t('manage.languages')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(
              context,
              ManageLanguagesScreen(session: session, catalogs: catalogs),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.people),
            title: Text(context.t('manage.users')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(
              context,
              ManageUsersScreen(session: session, account: account),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.mail_outline),
            title: Text(context.t('manage.email')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(context, EmailSettingsScreen(session: session)),
          ),
        ],
      ),
    );
  }

  void _open(BuildContext context, Widget screen) =>
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => screen));
}
