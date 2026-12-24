import 'dart:async';
import 'dart:io';

import 'package:bookserver/admin_app.dart';
import 'package:bookserver/app.dart';
import 'package:bookserver/data/address_routes.dart';
import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/auth_api.dart';
import 'package:bookserver/data/catalog_store.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/jellyfin.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/media/plex.dart';
import 'package:bookserver/data/modules_controller.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/reports_controller.dart';
import 'package:bookserver/data/session.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/time_log.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'fake_audio_engine.dart';
import 'fake_media_servers.dart';
import 'fake_server.dart';
import 'media_sign_in_server.dart';
import 'memory_catalog_store.dart';
import 'memory_media_server_store.dart';
import 'memory_preferences_store.dart';
import 'memory_session_store.dart';

const testAddress = 'https://books.example.ts.net';
final testOrigin = Uri.parse(testAddress);

/// A login or refresh answer whose session token runs another [sessionLasts].
Map<String, Object?> tokensJson({
  String session = 'session-1',
  String refresh = 'refresh-1',
  Duration sessionLasts = const Duration(minutes: 15),
}) {
  final now = DateTime.now();
  return {
    'session_token': session,
    'session_expires_at': _seconds(now.add(sessionLasts)),
    'refresh_token': refresh,
    'refresh_expires_at': _seconds(now.add(const Duration(days: 30))),
    'device_id': 'device-1',
  };
}

/// How far this device's clock is from UTC now, in minutes.
int get utcOffsetNow => DateTime.now().timeZoneOffset.inMinutes;

/// The server's answer for something that doesn't exist, such as a missing cover.
http.Response notFound() => jsonAnswer({'error': 'not_found'}, 404);

/// A book server serving the app's API version: every request but `GET /api/v1/server` gets
/// [answer]'s response.
FakeServer bookServer([
  Future<http.Response> Function(http.Request request)? answer,
]) => FakeServer((request) async {
  if (request.url.path == '/api/v1/server') {
    return serverInfoAnswer();
  }
  if (answer == null) {
    return notFound();
  }
  return answer(request);
});

/// What [server] was asked for besides covers, which every card on a browse screen asks for.
List<String> requestedPaths(FakeServer server) => [
  for (final request in server.requests)
    if (!_isCover(request)) request.url.path,
];

/// The covers [server] was asked for.
List<String> requestedCovers(FakeServer server) => [
  for (final request in server.requests)
    if (_isCover(request)) request.url.path,
];

bool _isCover(http.BaseRequest request) =>
    request.url.path.startsWith('/api/v1/covers/');

/// A stored record signed in to [testOrigin], its session token good for another [sessionLasts].
MemorySessionStore signedInStore({
  Duration sessionLasts = const Duration(minutes: 15),
}) => MemorySessionStore()
  ..connection = StoredConnection(
    server: testOrigin,
    deviceId: 'device-1',
  ).withTokens(SessionTokens.fromJson(tokensJson(sessionLasts: sessionLasts)));

/// A session signed in to [server], its session token good for another [sessionLasts].
Future<SessionController> signedInSession(
  FakeServer server, {
  Duration sessionLasts = const Duration(minutes: 15),
}) async {
  final session = SessionController(
    store: signedInStore(sessionLasts: sessionLasts),
    client: server.client,
    platform: 'macos',
  );
  await session.load();
  return session;
}

/// The card named [name], to tap: the card's ink layer lies over its name, so the name's text
/// itself never gets the tap.
Finder cardNamed(String name) => find.widgetWithText(CoverCard, name);

/// Lets a pushed screen's transition finish while a list it loads is still on its way, which
/// `pumpAndSettle` can't wait out: the loading bar never stops moving.
Future<void> finishTransition(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

/// Opens the user menu at the top right and taps its entry [key]. Pumps by time, as
/// [finishTransition] does: a screen whose list is still loading never settles.
Future<void> chooseInUserMenu(
  WidgetTester tester,
  Catalog catalog,
  String key,
) async {
  await tester.tap(find.byTooltip(catalog.text('menu.user')));
  await finishTransition(tester);
  await tester.tap(find.text(catalog.text(key)));
}

/// How the app names itself to media servers in tests.
const testMediaClient = MediaClient(deviceName: 'Test Mac', platform: 'macos');

/// Starts the whole app as `main()` does, on [store]'s record and [server]. The app shows [catalog]
/// throughout, unless [followCatalog]: then [catalog] is the built-in English and the app follows
/// the session to [server]'s catalog, whose requests the test answers. The signed-in user counts
/// as no admin, unless [followAccount]: then the app asks [server] for the account, as `main()`
/// does; and every module counts as on, unless [followModules]: then the app asks [server] for its
/// modules. Without [preferences], the device's are the defaults, kept in memory. Books download into
/// [downloadsRoot] once the account is known; without it, downloads stay off. The account's media
/// servers are kept in [mediaStore] and reached through [mediaAdapters]; without them, in a store
/// of their own that starts empty. Signing in to a media server asks [mediaSignIn], and a plex.tv
/// code is checked each time [plexWait] completes — at once, without it. The app asks [server] for
/// its API versions, as `main()` does,
/// only when [checkServer]. [routes] stand in for where requests go; without them, all go to the
/// public address. Audio books play on [audioEngine] with [audioFocus]; without them, on fakes of
/// their own. The time spent reading and listening goes to [timeLog]; without it, none is measured. Reports are
/// kept in [reportsRoot]; without it, the app offers none.
Future<SessionController> pumpApp(
  WidgetTester tester, {
  required Catalog catalog,
  required MemorySessionStore store,
  required FakeServer server,
  AddressRoutes? routes,
  bool allowHttp = true,
  bool followCatalog = false,
  bool followAccount = false,
  bool followModules = false,
  bool checkServer = false,
  PreferencesController? preferences,
  Directory? downloadsRoot,
  MemoryMediaServerStore? mediaStore,
  FakeMediaServers? mediaAdapters,
  MediaSignInServer? mediaSignIn,
  Future<void> Function()? plexWait,
  FakeAudioEngine? audioEngine,
  FakeAudioFocus? audioFocus,
  TimeLog? timeLog,
  Directory? reportsRoot,
}) async {
  final session = SessionController(
    store: store,
    client: server.client,
    routes: routes,
    allowHttp: allowHttp,
    platform: 'macos',
  );
  await session.load();
  if (checkServer) {
    unawaited(session.checkServer());
  }
  final catalogs = CatalogController(
    builtIn: catalog,
    store: MemoryCatalogStore(),
    client: server.client,
    session: session,
  );
  if (followCatalog) {
    await catalogs.load();
  }
  final account = AccountController(session: session);
  if (followAccount) {
    account.load();
  }
  final modules = ModulesController(session: session);
  if (followModules) {
    modules.load();
  }
  final downloads = DownloadsController(
    session: session,
    account: account,
    root: downloadsRoot == null ? null : () async => downloadsRoot,
  )..load();
  final signIns = mediaSignIn ?? MediaSignInServer();
  final mediaServers = MediaServersController(
    session: session,
    account: account,
    store: mediaStore ?? MemoryMediaServerStore(),
    connect: (mediaAdapters ?? FakeMediaServers()).connect,
    jellyfinSignIn: JellyfinSignIn(signIns.client, testMediaClient),
    plexSignIn: PlexSignIn(
      signIns.client,
      testMediaClient,
      allowHttp: allowHttp,
      wait: plexWait ?? () async {},
    ),
    // A timer still running when a test ends fails it; the fakes answer at once.
    signOutLimit: () => Completer<void>().future,
  )..load();
  final shownPreferences =
      preferences ?? PreferencesController(store: MemoryPreferencesStore());
  final audiobooks = AudiobookPlayer(
    session: session,
    engine: audioEngine ?? FakeAudioEngine(),
    focus: audioFocus ?? FakeAudioFocus(),
    preferences: shownPreferences,
    downloads: downloads,
    timeLog: timeLog,
  );
  final reports = reportsRoot == null
      ? null
      : ReportsController(
          session: session,
          account: account,
          root: () async => reportsRoot,
        );
  // Files answer in real time only.
  await tester.runAsync(() async => reports?.load());
  await tester.pumpWidget(
    BookserverApp(
      catalogs: catalogs,
      session: session,
      account: account,
      downloads: downloads,
      audiobooks: audiobooks,
      mediaServers: mediaServers,
      preferences: shownPreferences,
      modules: modules,
      timeLog: timeLog,
      reports: reports,
    ),
  );
  return session;
}

/// The downloads of the app [pumpApp] started.
DownloadsController downloadsOf(WidgetTester tester) =>
    tester.widget<BookserverApp>(find.byType(BookserverApp)).downloads;

/// The audio book player of the app [pumpApp] started.
AudiobookPlayer audiobooksOf(WidgetTester tester) =>
    tester.widget<BookserverApp>(find.byType(BookserverApp)).audiobooks;

/// The session of the app [pumpApp] started.
SessionController sessionOf(WidgetTester tester) =>
    tester.widget<BookserverApp>(find.byType(BookserverApp)).session;

/// The media servers of the app [pumpApp] started.
MediaServersController mediaServersOf(WidgetTester tester) =>
    tester.widget<BookserverApp>(find.byType(BookserverApp)).mediaServers;

/// Lets work on the device's files go on in real time until [done], or until a few seconds have
/// passed: it never finishes on the test's fake clock.
Future<void> runFilesUntil(WidgetTester tester, bool Function() done) =>
    tester.runAsync(() async {
      // Each step of the files' work waits for a pump, so pumps come often: a download takes
      // dozens of them.
      for (var tries = 0; tries < 1000 && !done(); tries++) {
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });

/// Starts the web page as `admin_main.dart` does, at [origin], on [store]'s record — the tab's —
/// and [server], which it asks for the account. A release build: http:// only to this device. It
/// takes its server whatever API versions that serves, as the page does.
/// The page shows [catalog] throughout.
Future<SessionController> pumpAdminApp(
  WidgetTester tester, {
  required Catalog catalog,
  required MemorySessionStore store,
  required FakeServer server,
  String origin = testAddress,
}) async {
  final session = SessionController(
    store: store,
    client: server.client,
    allowHttp: false,
    checksApiVersion: false,
    platform: 'web',
  );
  await session.load();
  final account = AccountController(session: session)..load();
  await tester.pumpWidget(
    AdminApp(
      origin: origin,
      catalogs: CatalogController(
        builtIn: catalog,
        store: const NoCatalogStore(),
        client: server.client,
        session: session,
      ),
      session: session,
      account: account,
      preferences: PreferencesController(store: const NoPreferencesStore()),
      modules: ModulesController(session: session),
    ),
  );
  return session;
}

/// Shows one screen under the catalog and the device's [preferences] — the defaults without
/// them — outside the app's stage switch, in [theme] if given and Material's own otherwise.
Future<void> pumpScreen(
  WidgetTester tester, {
  required Catalog catalog,
  required Widget screen,
  PreferencesController? preferences,
  ThemeData? theme,
}) => tester.pumpWidget(
  PreferencesScope(
    controller:
        preferences ?? PreferencesController(store: MemoryPreferencesStore()),
    child: CatalogScope(
      catalog: catalog,
      child: MaterialApp(theme: theme, home: screen),
    ),
  ),
);

int _seconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;
