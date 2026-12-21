import 'dart:async';

import 'package:bookserver/data/modules_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:flutter/foundation.dart';

/// The server's modules, asked from it whenever a session starts. Until the answer arrives, while
/// no one is signed in, and when the server doesn't answer, every module counts as on: the server
/// answers 404 for a module that is off anyway.
class ModulesController extends ChangeNotifier {
  ModulesController({required this._session});

  final SessionController _session;

  /// The server signed in to when the modules were last asked for; null while no one is.
  Uri? _followed;
  var _asks = 0;
  List<ServerModule>? _modules;

  /// The modules in the server's last answer; null until the first one, and after a failure.
  List<ServerModule>? get modules => _modules;

  /// Whether the module [name] is compiled into the server and switched on, as far as the app
  /// knows.
  bool isOn(String name) =>
      _modules?.any((module) => module.name == name && module.enabled) ?? true;

  /// Asks for the modules if someone is signed in, and again whenever the sign-in changes.
  void load() {
    _session.addListener(_follow);
    _follow();
  }

  @override
  void dispose() {
    _session.removeListener(_follow);
    // Overtakes an ask still waiting for the server, which would notify after the disposal.
    _asks++;
    super.dispose();
  }

  /// Takes [module] as the server now has it, after an admin switched it.
  void changed(ServerModule module) {
    final modules = _modules;
    if (modules == null) {
      return;
    }
    _show([
      for (final known in modules) known.name == module.name ? module : known,
    ]);
  }

  void _follow() {
    final server = switch (_session.stage) {
      LoggedIn(:final server) => server,
      NeedsServer() || LoggedOut() || UpdateNeeded() => null,
    };
    if (server == _followed) {
      return;
    }
    _followed = server;
    // Overtakes an ask for the session before, whose answer no longer counts.
    _asks++;
    _show(null);
    if (server != null) {
      unawaited(_ask());
    }
  }

  /// Asks the server for its modules. An ask a newer one overtook drops its answer.
  Future<void> _ask() async {
    final ask = ++_asks;
    try {
      final modules = await _session.authorized(
        (api, token) => ModulesApi(api).modules(token),
      );
      if (ask == _asks) {
        _show(modules);
      }
    } on Exception {
      if (ask == _asks) {
        _show(null);
      }
    }
  }

  void _show(List<ServerModule>? modules) {
    if (identical(modules, _modules)) {
      return;
    }
    _modules = modules;
    notifyListeners();
  }
}
