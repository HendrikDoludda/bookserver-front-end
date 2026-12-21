import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/modules_controller.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/server_address.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/app_frame.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/form_page.dart';
import 'package:bookserver/ui/login_screen.dart';
import 'package:bookserver/ui/manage/manage_screen.dart';
import 'package:bookserver/ui/modules_scope.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/update_needed_screen.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// The web page's root: its own address as its server, the login without another server or a new
/// account, and once signed in Manage for an admin, for anyone else why not. When what it shows
/// changes, the screens pushed for what it showed before close.
class AdminApp extends StatefulWidget {
  const AdminApp({
    super.key,
    required this.origin,
    required this.catalogs,
    required this.session,
    required this.account,
    required this.preferences,
    required this.modules,
  });

  /// The page's own address — scheme, host and port — where its server answers.
  final String origin;
  final CatalogController catalogs;
  final SessionController session;
  final AccountController account;
  final PreferencesController preferences;

  /// Told when an admin switches a module; the page asks the server for none of its own.
  final ModulesController modules;

  @override
  State<AdminApp> createState() => _AdminAppState();
}

class _AdminAppState extends State<AdminApp> {
  final _navigator = GlobalKey<NavigatorState>();
  late final _changes = Listenable.merge([widget.session, widget.account]);
  late Object _shown;

  @override
  void initState() {
    super.initState();
    _shown = _showing();
    _changes.addListener(_closeScreensOnChange);
  }

  @override
  void dispose() {
    _changes.removeListener(_closeScreensOnChange);
    super.dispose();
  }

  /// What the root shows: the session's stage, and once signed in what the account allows.
  Object _showing() => switch (widget.session.stage) {
    LoggedIn() => widget.account.status,
    final stage => stage.runtimeType,
  };

  void _closeScreensOnChange() {
    final showing = _showing();
    if (showing != _shown) {
      _shown = showing;
      _navigator.currentState?.popUntil((route) => route.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ModulesScope(
      controller: widget.modules,
      child: PreferencesScope(
        controller: widget.preferences,
        child: AppFrame(
          catalogs: widget.catalogs,
          navigatorKey: _navigator,
          onGenerateTitle: (context) =>
              context.t('admin_page.title', {'name': context.t('app.name')}),
          home: ListenableBuilder(
            listenable: _changes,
            builder: (context, _) => switch (widget.session.stage) {
              NeedsServer() => _ServerCheck(
                session: widget.session,
                origin: widget.origin,
              ),
              LoggedOut(:final server, :final endedKey, :final noticeKey) =>
                LoginScreen(
                  session: widget.session,
                  catalogs: widget.catalogs,
                  server: server,
                  endedKey: endedKey,
                  noticeKey: noticeKey,
                  canChangeServer: false,
                ),
              LoggedIn() => _signedIn(),
              UpdateNeeded(:final problem) => UpdateNeededScreen(
                session: widget.session,
                problem: problem,
              ),
            },
          ),
        ),
      ),
    );
  }

  Widget _signedIn() => switch (widget.account.status) {
    AccountStatus.asking => const _Waiting(),
    AccountStatus.admin => ManageScreen(
      session: widget.session,
      catalogs: widget.catalogs,
      account: widget.account,
      actions: [
        UserMenu(
          session: widget.session,
          catalogs: widget.catalogs,
          account: widget.account,
          // The web page plays no video.
          mediaServers: null,
          offersManage: false,
        ),
      ],
    ),
    AccountStatus.member => _Refused(
      session: widget.session,
      username: widget.account.account?.username ?? '',
    ),
    AccountStatus.failed => _AccountFailed(
      session: widget.session,
      account: widget.account,
    ),
  };
}

/// Takes the page's own address as the server, as the app's server screen takes a typed one, and
/// says why it can't, with a button to try again.
class _ServerCheck extends StatefulWidget {
  const _ServerCheck({required this.session, required this.origin});

  final SessionController session;
  final String origin;

  @override
  State<_ServerCheck> createState() => _ServerCheckState();
}

class _ServerCheckState extends State<_ServerCheck> {
  Exception? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  /// Once the address is taken, the session's stage moves on to the login, which replaces this.
  Future<void> _check() async {
    try {
      await widget.session.useServer(widget.origin);
    } on Exception catch (problem) {
      if (mounted) {
        setState(() => _problem = problem);
      }
    }
  }

  void _retry() {
    setState(() => _problem = null);
    unawaited(_check());
  }

  @override
  Widget build(BuildContext context) {
    final problem = _problem;
    if (problem == null) {
      return const _Waiting();
    }
    final key = switch (problem) {
      AddressException(problem: AddressProblem.insecure) =>
        'admin_page.insecure_address',
      _ => errorTextKey(problem, CatalogScope.of(context)),
    };
    return FormPage(
      back: false,
      children: [
        Text(
          context.t(key),
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
        FilledButton(
          onPressed: _retry,
          child: Text(context.t('admin_page.retry')),
        ),
      ],
    );
  }
}

/// Says the signed-in account isn't an admin's, with Sign out to sign in as one.
class _Refused extends StatelessWidget {
  const _Refused({required this.session, required this.username});

  final SessionController session;
  final String username;

  @override
  Widget build(BuildContext context) {
    return FormPage(
      back: false,
      children: [
        Text(
          context.t('admin_page.admins_only'),
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        Text(
          context.t('admin_page.admins_only_explanation', {
            'username': username,
          }),
        ),
        FilledButton(
          onPressed: session.logOut,
          child: Text(context.t('menu.sign_out')),
        ),
      ],
    );
  }
}

/// Says why the account couldn't be asked for, with a button to ask again and Sign out.
class _AccountFailed extends StatelessWidget {
  const _AccountFailed({required this.session, required this.account});

  final SessionController session;
  final AccountController account;

  @override
  Widget build(BuildContext context) {
    final failure = account.failure;
    final key = failure == null
        ? 'connection.unexpected_answer'
        : errorTextKey(failure, CatalogScope.of(context));
    return FormPage(
      back: false,
      children: [
        Text(
          context.t(key),
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
        FilledButton(
          onPressed: account.reload,
          child: Text(context.t('admin_page.retry')),
        ),
        TextButton(
          onPressed: session.logOut,
          child: Text(context.t('menu.sign_out')),
        ),
      ],
    );
  }
}

class _Waiting extends StatelessWidget {
  const _Waiting();

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: CircularProgressIndicator()));
}
