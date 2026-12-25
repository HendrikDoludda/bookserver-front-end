import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/modules_controller.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/reports_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/time_log.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/app_frame.dart';
import 'package:bookserver/ui/audiobook/mini_player.dart';
import 'package:bookserver/ui/full_screen_route.dart';
import 'package:bookserver/ui/home_screen.dart';
import 'package:bookserver/ui/login_screen.dart';
import 'package:bookserver/ui/modules_scope.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/reports/reports_scope.dart';
import 'package:bookserver/ui/server_screen.dart';
import 'package:bookserver/ui/time_log_scope.dart';
import 'package:bookserver/ui/update_needed_screen.dart';
import 'package:material_ui/material_ui.dart';

/// The root: the device's [preferences], the catalog [catalogs] holds and the theme above every
/// screen, and the screen for the session's stage, with nothing pushed on top of it once the
/// session has ended.
class BookserverApp extends StatefulWidget {
  const BookserverApp({
    super.key,
    required this.catalogs,
    required this.session,
    required this.account,
    required this.downloads,
    required this.audiobooks,
    required this.mediaServers,
    required this.preferences,
    required this.modules,
    this.timeLog,
    this.reports,
  });

  final CatalogController catalogs;
  final SessionController session;
  final AccountController account;
  final DownloadsController downloads;
  final AudiobookPlayer audiobooks;
  final MediaServersController mediaServers;
  final PreferencesController preferences;
  final ModulesController modules;

  /// Null measures no time spent reading.
  final TimeLog? timeLog;

  /// Null offers no reports.
  final ReportsController? reports;

  @override
  State<BookserverApp> createState() => _BookserverAppState();
}

class _BookserverAppState extends State<BookserverApp> {
  final _navigator = GlobalKey<NavigatorState>();
  final _watch = FullScreenWatch();

  late Type _stageKind;

  /// Back on screen, the device may be on another network: the local address is tried again, and
  /// what waits for the server is sent.
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _stageKind = widget.session.stage.runtimeType;
    widget.session.addListener(_closeScreensOnNewStage);
    _lifecycle = AppLifecycleListener(
      onResume: () {
        widget.session.tryLocalAgain();
        unawaited(widget.timeLog?.send());
        unawaited(widget.reports?.sendWaiting());
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _watch.dispose();
    widget.session.removeListener(_closeScreensOnNewStage);
    super.dispose();
  }

  /// Leaves only the first screen, the new stage's, when the stage changes kind: a screen pushed
  /// for the stage before, such as the code step over the login screen, belongs to it — and so
  /// does the audio book loaded, which closes.
  void _closeScreensOnNewStage() {
    final kind = widget.session.stage.runtimeType;
    if (kind != _stageKind) {
      _stageKind = kind;
      _navigator.currentState?.popUntil((route) => route.isFirst);
      unawaited(widget.audiobooks.close());
    }
  }

  @override
  Widget build(BuildContext context) {
    return TimeLogScope(
      log: widget.timeLog,
      child: ReportsScope(
        reports: widget.reports,
        child: ModulesScope(
          controller: widget.modules,
          child: PreferencesScope(
            controller: widget.preferences,
            child: AppFrame(
              catalogs: widget.catalogs,
              navigatorKey: _navigator,
              onGenerateTitle: (context) => context.t('app.name'),
              navigatorObservers: [_watch],
              builder: (context, navigator) => MiniPlayerFrame(
                player: widget.audiobooks,
                watch: _watch,
                navigatorKey: _navigator,
                navigator: navigator!,
              ),
              home: ListenableBuilder(
                listenable: widget.session,
                builder: (context, _) => switch (widget.session.stage) {
                  NeedsServer() => ServerScreen(session: widget.session),
                  LoggedOut(:final server, :final endedKey, :final noticeKey) =>
                    LoginScreen(
                      session: widget.session,
                      catalogs: widget.catalogs,
                      server: server,
                      endedKey: endedKey,
                      noticeKey: noticeKey,
                      downloads: widget.downloads,
                      mediaServers: widget.mediaServers,
                    ),
                  LoggedIn() => HomeScreen(
                    session: widget.session,
                    catalogs: widget.catalogs,
                    account: widget.account,
                    downloads: widget.downloads,
                    audiobooks: widget.audiobooks,
                    mediaServers: widget.mediaServers,
                  ),
                  UpdateNeeded(:final server, :final problem) =>
                    UpdateNeededScreen(
                      session: widget.session,
                      problem: problem,
                      server: server,
                      downloads: widget.downloads,
                      mediaServers: widget.mediaServers,
                    ),
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
