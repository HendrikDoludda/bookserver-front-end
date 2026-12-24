import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:bookserver/app.dart';
import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_engine.dart';
import 'package:bookserver/data/audiobook_handler.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/catalog_store.dart';
import 'package:bookserver/data/device_name.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/local_routes.dart';
import 'package:bookserver/data/media/adapters.dart';
import 'package:bookserver/data/media/jellyfin.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_server_store.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/media/plex.dart';
import 'package:bookserver/data/modules_controller.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/reports_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/session_store.dart';
import 'package:bookserver/data/time_log.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/licences.dart';
import 'package:flutter/widgets.dart';

Future<void> main() async {
  // Reading an asset or secure storage before runApp needs the binding runApp would set up.
  WidgetsFlutterBinding.ensureInitialized();
  registerLicences();
  final english = await Catalog.loadBuiltInEnglish();
  final routes = LocalRoutes();
  final client = routes.client;
  final session = SessionController(
    store: SecureSessionStore(),
    client: client,
    routes: routes,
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
  final modules = ModulesController(session: session)..load();
  final downloads = DownloadsController(
    session: session,
    account: account,
    root: downloadsRootFor(Platform.operatingSystem),
  )..load();
  final mediaClient = MediaClient(
    deviceName: await readDeviceName() ?? MediaClient.name,
    platform: Platform.operatingSystem,
  );
  final mediaServers = MediaServersController(
    session: session,
    account: account,
    store: SecureMediaServerStore(),
    connect: (record) => connectMediaServer(record, client, mediaClient),
    jellyfinSignIn: JellyfinSignIn(client, mediaClient),
    plexSignIn: PlexSignIn(client, mediaClient, allowHttp: session.allowHttp),
  )..load();
  final preferences = PreferencesController(store: FilePreferencesStore());
  await preferences.load();
  final timeLog = TimeLog(session: session, account: account);
  await timeLog.load();
  final reports = ReportsController(session: session, account: account);
  await reports.load();
  final audiobooks = AudiobookPlayer(
    session: session,
    engine: MediaKitAudioEngine(),
    focus: SessionAudioFocus(),
    preferences: preferences,
    downloads: downloads,
    timeLog: timeLog,
  );
  unawaited(_startSystemControls(audiobooks, catalogs.catalog));
  runApp(
    BookserverApp(
      catalogs: catalogs,
      session: session,
      account: account,
      downloads: downloads,
      audiobooks: audiobooks,
      mediaServers: mediaServers,
      preferences: preferences,
      modules: modules,
      timeLog: timeLog,
      reports: reports,
    ),
  );
}

/// Starts the system's controls for [player]'s books — lock screen, notification, media keys.
/// audio_service has no Windows backend, so there a book plays on without them.
Future<void> _startSystemControls(
  AudiobookPlayer player,
  Catalog catalog,
) async {
  if (Platform.isWindows) {
    return;
  }
  try {
    await AudioService.init(
      builder: () => AudiobookHandler(player: player),
      config: AudioServiceConfig(
        androidNotificationChannelId: 'com.hendrikdoludda.bookserver.audiobook',
        androidNotificationChannelName: catalog.text('player.now_playing'),
        androidNotificationIcon: 'drawable/ic_stat_audiobook',
        rewindInterval: backStep,
        fastForwardInterval: forwardStep,
      ),
    );
  } on Exception {
    // A desktop without a media service to reach still plays books, without the controls.
  }
}
