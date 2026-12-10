import 'dart:async';

import 'package:bookserver/data/account_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:flutter/foundation.dart';

/// What the server last said about the signed-in user's account.
enum AccountStatus {
  /// No answer yet for this session, or no one is signed in.
  asking,
  admin,
  member,

  /// The server didn't answer, or not with an account.
  failed,
}

/// The signed-in user's account, asked from the server whenever a session starts, and again when
/// the server refuses a call because of the user's role. Until the first answer arrives, and while
/// no one is signed in, the user counts as no admin.
class AccountController extends ChangeNotifier {
  AccountController({required this._session});

  final SessionController _session;

  /// The server signed in to when the account was last asked for; null while no one is.
  Uri? _followed;
  var _asks = 0;
  var _status = AccountStatus.asking;
  Account? _account;
  Exception? _failure;

  AccountStatus get status => _status;

  /// The account in the server's last answer; null until the first one, and after a failure.
  Account? get account => _account;

  /// Why the last ask failed, while [status] says it did.
  Exception? get failure => _failure;

  bool get isAdmin => _status == AccountStatus.admin;

  /// Asks for the account if someone is signed in, and again whenever the sign-in changes or the
  /// server refuses a call because of the user's role.
  void load() {
    _session.addListener(_follow);
    _session.refusals.addListener(reload);
    _follow();
  }

  @override
  void dispose() {
    _session.removeListener(_follow);
    _session.refusals.removeListener(reload);
    // Overtakes an ask still waiting for the server, which would notify after the disposal.
    _asks++;
    super.dispose();
  }

  /// Asks the server again while someone is signed in, keeping the last answer until the new one
  /// arrives.
  void reload() {
    if (_followed case final server?) {
      unawaited(_ask(server));
    }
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
    _show(AccountStatus.asking, null);
    if (server != null) {
      unawaited(_ask(server));
    }
  }

  /// Asks the server for the account. An ask a newer one overtook drops its answer.
  Future<void> _ask(Uri server) async {
    final ask = ++_asks;
    try {
      final account = await _session.authorized(
        (api, token) => AccountApi(api).account(token),
      );
      if (ask == _asks) {
        _show(
          account.isAdmin ? AccountStatus.admin : AccountStatus.member,
          account,
        );
      }
    } on Exception catch (error) {
      if (ask == _asks) {
        // The admin screens stay hidden; the server would refuse a non-admin anyway.
        _show(AccountStatus.failed, null, error);
      }
    }
  }

  void _show(AccountStatus status, Account? account, [Exception? failure]) {
    if (status == _status &&
        identical(account, _account) &&
        identical(failure, _failure)) {
      return;
    }
    _status = status;
    _account = account;
    _failure = failure;
    notifyListeners();
  }
}
