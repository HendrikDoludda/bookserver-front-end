import 'dart:async';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/auth_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/forgot_password_screen.dart';
import 'package:bookserver/ui/form_page.dart';
import 'package:bookserver/ui/login_code_screen.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/reports/reports_scope.dart';
import 'package:bookserver/ui/sign_up_screen.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:bookserver/ui/verify_email_screen.dart';
import 'package:material_ui/material_ui.dart';

/// Signs in to [server] with a username or email address and a password.
class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.server,
    this.endedKey,
    this.noticeKey,
    this.canChangeServer = true,
    this.downloads,
    this.mediaServers,
  });

  final SessionController session;
  final CatalogController catalogs;
  final Uri server;

  /// Whether it offers another server, and a new account on this one.
  final bool canChangeServer;

  /// Why the last session ended, when the server ended it.
  final String? endedKey;

  /// Why the user's own change signed them out.
  final String? noticeKey;

  /// The downloads on the device, which another server leaves out of reach; null where the app
  /// keeps none.
  final DownloadsController? downloads;

  /// The media servers on the device, which belong to an account on the server; null where the
  /// app plays no video.
  final MediaServersController? mediaServers;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _name = TextEditingController();
  final _password = TextEditingController();
  late final _typed = Listenable.merge([_name, _password]);
  var _busy = false;
  late String? _messageKey = widget.endedKey;
  late String? _noticeKey = widget.noticeKey;

  /// Forgets the server — after asking, while books downloaded from it, media servers added with
  /// an account on it or changes to reports it lacks are on the device, and then deleting them.
  Future<void> _changeServer() async {
    final server = widget.server;
    final downloads = widget.downloads;
    final mediaServers = widget.mediaServers;
    final reports = ReportsScope.read(context);
    final unsent = reports?.waitingOn(server) ?? 0;
    final downloaded = await downloads?.countOn(server) ?? 0;
    final added = await mediaServers?.countOn(server) ?? 0;
    if (downloaded > 0 || added > 0 || unsent > 0) {
      if (!mounted ||
          !await confirmDeleteCounts(
            context,
            titleKey: 'login.change_server_title',
            counts: [
              ('login.change_server_downloads', downloaded),
              ('login.change_server_media', added),
              ('login.change_server_reports', unsent),
            ],
            explanationKey: 'login.change_server_explanation',
            confirmKey: 'login.change_server',
          )) {
        return;
      }
    }
    // Gone from the device at once; the media servers are told meanwhile.
    final mediaGone = added > 0 ? mediaServers?.deleteServer(server) : null;
    if (downloads != null && downloaded > 0) {
      await downloads.deleteServer(server);
    }
    await reports?.deleteServer(server);
    await widget.session.forgetServer();
    await mediaGone;
  }

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  // An empty attempt would still count against the server's limit of failed logins.
  bool get _canSignIn =>
      !_busy && _name.text.trim().isNotEmpty && _password.text.isNotEmpty;

  Future<void> _signIn() async {
    if (!_canSignIn) {
      return;
    }
    setState(() {
      _busy = true;
      _messageKey = null;
      _noticeKey = null;
    });
    try {
      final result = await widget.session.logIn(
        _name.text.trim(),
        _password.text,
      );
      if (result is LoginTotpRequired && mounted) {
        _open(LoginCodeScreen(session: widget.session, challenge: result));
      }
    } on Exception catch (error) {
      if (!mounted) {
        return;
      }
      if (error case ApiException(key: 'email_not_verified')) {
        _open(
          VerifyEmailScreen(
            session: widget.session,
            usernameOrEmail: _name.text.trim(),
            password: _password.text,
          ),
        );
      } else {
        setState(
          () => _messageKey = errorTextKey(error, CatalogScope.of(context)),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  void _open(Widget screen) {
    unawaited(
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => screen)),
    );
  }

  /// Opens the password reset; once it has changed the password, fills in its email address and
  /// says so.
  Future<void> _resetPassword() async {
    final email = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => ForgotPasswordScreen(session: widget.session),
      ),
    );
    if (email != null && mounted) {
      _name.text = email;
      _password.clear();
      setState(() {
        _messageKey = null;
        _noticeKey = 'password_reset.done';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final messageKey = _messageKey;
    final noticeKey = _noticeKey;
    return FormPage(
      children: [
        Text(context.t('login.title'), style: theme.textTheme.headlineSmall),
        Text(
          widget.server.authority,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.medium,
            children: [
              TextField(
                controller: _name,
                enabled: !_busy,
                autofocus: true,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.next,
                autofillHints: const [
                  AutofillHints.username,
                  AutofillHints.email,
                ],
                decoration: InputDecoration(
                  labelText: context.t('login.username_or_email'),
                ),
              ),
              TextField(
                controller: _password,
                enabled: !_busy,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.password],
                onSubmitted: (_) => _signIn(),
                decoration: InputDecoration(
                  labelText: context.t('login.password'),
                ),
              ),
            ],
          ),
        ),
        if (noticeKey != null) Text(context.t(noticeKey)),
        if (messageKey != null)
          Text(
            context.t(messageKey),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ListenableBuilder(
          listenable: _typed,
          builder: (context, _) => FilledButton(
            onPressed: _canSignIn ? _signIn : null,
            child: Text(context.t('login.sign_in')),
          ),
        ),
        if (_busy) const LinearProgressIndicator(),
        TextButton(
          onPressed: _busy ? null : _resetPassword,
          child: Text(context.t('login.forgot_password')),
        ),
        if (widget.canChangeServer) ...[
          TextButton(
            onPressed: _busy
                ? null
                : () => _open(
                    SignUpScreen(
                      session: widget.session,
                      catalogs: widget.catalogs,
                    ),
                  ),
            child: Text(context.t('login.create_account')),
          ),
          TextButton(
            onPressed: _busy ? null : _changeServer,
            child: Text(context.t('login.change_server')),
          ),
        ],
      ],
    );
  }
}
