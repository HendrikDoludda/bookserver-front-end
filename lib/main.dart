import 'dart:async';
import 'dart:io';

import 'package:bookserver/app.dart';
import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/catalog_store.dart';
import 'package:bookserver/data/device_name.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/session_store.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/licences.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

Future<void> main() async {
  // Reading an asset or secure storage before runApp needs the binding runApp would set up.
  WidgetsFlutterBinding.ensureInitialized();
  registerLicences();
  final english = await Catalog.loadBuiltInEnglish();
  final client = http.Client();
  final session = SessionController(
    store: SecureSessionStore(),
    client: client,
    readDeviceName: readDeviceName,
  );
  await session.load();
  unawaited(session.checkServer());
  final catalogs = CatalogController(
    builtIn: english,
    store: FileCatalogStore(),
    client: client,
    session: session,
  );
  await catalogs.load();
  final account = AccountController(session: session)..load();
  final downloads = DownloadsController(
    session: session,
    account: account,
    root: downloadsRootFor(Platform.operatingSystem),
  )..load();
  final preferences = PreferencesController(store: FilePreferencesStore());
  await preferences.load();
  runApp(
    BookserverApp(
      catalogs: catalogs,
      session: session,
      account: account,
      downloads: downloads,
      preferences: preferences,
    ),
  );
}
