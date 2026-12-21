import 'package:bookserver/admin_app.dart';
import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/catalog_store.dart';
import 'package:bookserver/data/device_name.dart';
import 'package:bookserver/data/modules_controller.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/session_store.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

/// The admin web page, which the server serves under /admin: the app's sign-in and Manage screens.
Future<void> main() async {
  // Reading an asset or the session storage before runApp needs the binding runApp would set up.
  WidgetsFlutterBinding.ensureInitialized();
  final english = await Catalog.loadBuiltInEnglish();
  final client = http.Client();
  final session = SessionController(
    store: SecureSessionStore(),
    client: client,
    checksApiVersion: false,
    readDeviceName: readDeviceName,
  );
  await session.load();
  final catalogs = CatalogController(
    builtIn: english,
    store: const NoCatalogStore(),
    client: client,
    session: session,
  );
  await catalogs.load();
  final account = AccountController(session: session)..load();
  runApp(
    AdminApp(
      origin: Uri.base.origin,
      catalogs: catalogs,
      session: session,
      account: account,
      preferences: PreferencesController(store: const NoPreferencesStore()),
      modules: ModulesController(session: session),
    ),
  );
}
