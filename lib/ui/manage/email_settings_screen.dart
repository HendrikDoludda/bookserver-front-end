import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The mail server the server sends its codes through: where the settings in effect come from,
/// each of their fields, and a test mail through them. The fields start as the settings in
/// effect; Save and Remove keep the screen open and load the settings again, so a test mail can
/// follow at once. The password typed lives only in its field and goes from there straight into
/// the request.
class EmailSettingsScreen extends StatefulWidget {
  const EmailSettingsScreen({super.key, required this.session});

  final SessionController session;

  @override
  State<EmailSettingsScreen> createState() => _EmailSettingsScreenState();
}

class _EmailSettingsScreenState extends State<EmailSettingsScreen> {
  final _senderAddress = TextEditingController();
  final _senderName = TextEditingController();
  final _host = TextEditingController();
  final _port = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  late final _fields = Listenable.merge([
    _senderAddress,
    _senderName,
    _host,
    _port,
    _username,
    _password,
  ]);
  var _encryption = SmtpEncryption.starttls;

  /// Whether the username is set to the sender address as it is typed: until the username is
  /// edited, when there were no settings or their username was their address.
  var _usernameFollows = true;

  /// The settings in effect as last loaded; null until they are.
  EmailSettings? _settings;

  /// The server is from before the settings could be set in the app.
  var _unsupported = false;

  var _loading = true;
  String? _loadErrorKey;
  var _busy = false;
  String? _errorKey;

  /// What the last test mail said: its text's key, and whether it went out.
  (String, bool)? _tested;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _senderAddress.dispose();
    _senderName.dispose();
    _host.dispose();
    _port.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  void _reload() {
    setState(() => _loading = true);
    _load();
  }

  /// Loads the settings in effect and starts every field as they are.
  Future<void> _load() async {
    try {
      final settings = await _fetch();
      if (mounted) {
        setState(() {
          _settings = settings;
          _unsupported = settings == null;
          if (settings != null) {
            _fill(settings);
          }
          _loadErrorKey = null;
        });
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _loadErrorKey = errorTextKey(error, CatalogScope.of(context)),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  /// The settings in effect; null from a server from before they could be set in the app, which
  /// doesn't know the call.
  Future<EmailSettings?> _fetch() async {
    try {
      return await widget.session.authorized(
        (api, token) => ManageApi(api).emailSettings(token),
      );
    } on ApiException catch (error) {
      if (error.status == 404) {
        return null;
      }
      rethrow;
    }
  }

  void _fill(EmailSettings settings) {
    _senderAddress.text = settings.senderAddress ?? '';
    _senderName.text = settings.senderName ?? '';
    _host.text = settings.host ?? '';
    _port.text = '${settings.port ?? ''}';
    _username.text = settings.username ?? '';
    _password.clear();
    _encryption = settings.encryption ?? SmtpEncryption.starttls;
    _usernameFollows =
        settings.source == null ||
        (settings.username != null &&
            settings.username == settings.senderAddress);
  }

  void _addressChanged(String address) {
    if (_usernameFollows) {
      _username.text = address;
    }
  }

  bool get _login => _encryption != SmtpEncryption.none;

  bool get _ready =>
      !_loading && !_busy && _loadErrorKey == null && !_unsupported;

  /// Every field Save needs is filled in; the login is optional.
  bool get _complete => [
    _senderAddress,
    _senderName,
    _host,
    _port,
  ].every((field) => field.text.trim().isNotEmpty);

  /// A field differs from the settings in effect, or a password is typed.
  bool get _unsaved {
    final settings = _settings;
    if (settings == null) {
      return true;
    }
    return _senderAddress.text != (settings.senderAddress ?? '') ||
        _senderName.text != (settings.senderName ?? '') ||
        _host.text != (settings.host ?? '') ||
        _port.text != '${settings.port ?? ''}' ||
        _encryption != (settings.encryption ?? SmtpEncryption.starttls) ||
        (_login &&
            (_username.text != (settings.username ?? '') ||
                _password.text.isNotEmpty));
  }

  Future<void> _save() {
    final host = _host.text;
    final port = int.parse(_port.text);
    final encryption = _encryption;
    // A login can't go unencrypted, so without encryption none is sent.
    final username = _login ? _username.text : null;
    final password = _login && _password.text.isNotEmpty
        ? _password.text
        : null;
    final senderAddress = _senderAddress.text;
    final senderName = _senderName.text;
    return _change(
      (api, token) => ManageApi(api).setEmailSettings(
        token,
        host: host,
        port: port,
        encryption: encryption,
        username: username,
        password: password,
        senderAddress: senderAddress,
        senderName: senderName,
      ),
      doneKey: 'manage.email_saved',
    );
  }

  Future<void> _remove() async {
    final confirmed = await confirmDelete(
      context,
      titleKey: 'manage.remove_email_question',
      explanationKey: 'manage.remove_email_explanation',
      confirmKey: 'manage.remove',
    );
    if (!confirmed || !mounted) {
      return;
    }
    await _change((api, token) => ManageApi(api).removeEmailSettings(token));
  }

  /// Runs [call] with the screen busy, then says [doneKey], if given, and loads the settings
  /// again. A failure is said above the fields, which keep what was typed.
  Future<void> _change(
    Future<void> Function(ApiClient api, String token) call, {
    String? doneKey,
  }) async {
    setState(() {
      _busy = true;
      _errorKey = null;
      _tested = null;
    });
    try {
      await widget.session.authorized(call);
      if (!mounted) {
        return;
      }
      if (doneKey != null) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(context.t(doneKey))));
      }
      await _load();
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _errorKey = errorTextKey(error, CatalogScope.of(context)),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _sendTest() async {
    setState(() {
      _busy = true;
      _errorKey = null;
      _tested = null;
    });
    try {
      await widget.session.authorized(
        (api, token) => ManageApi(api).sendTestMail(token),
      );
      if (mounted) {
        setState(() => _tested = ('manage.email_test_sent', true));
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () =>
              _tested = (errorTextKey(error, CatalogScope.of(context)), false),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.t('manage.email')),
        actions: [
          ListenableBuilder(
            listenable: _fields,
            builder: (context, _) => TextButton(
              onPressed: _ready && _complete ? _save : null,
              child: Text(context.t('manage.save')),
            ),
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          _content(context),
          if (_loading || _busy)
            const Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    );
  }

  Widget _content(BuildContext context) {
    final theme = Theme.of(context);
    final error = TextStyle(color: theme.colorScheme.error);
    if (_loadErrorKey case final errorKey?) {
      return Notice(
        text: context.t(errorKey),
        color: theme.colorScheme.error,
        action: FilledButton.tonal(
          onPressed: _loading ? null : _reload,
          child: Text(context.t('manage.reload')),
        ),
      );
    }
    if (_unsupported) {
      return Notice(text: context.t('manage.email_unsupported'));
    }
    final settings = _settings;
    if (settings == null) {
      return const SizedBox.shrink();
    }
    const gap = SizedBox(height: Spacing.medium);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: Widths.form),
        child: ListView(
          padding: const EdgeInsets.all(Spacing.medium),
          children: [
            if (_errorKey case final errorKey?)
              Padding(
                padding: const EdgeInsets.only(bottom: Spacing.medium),
                child: Text(context.t(errorKey), style: error),
              ),
            if (settings.appUnreadable)
              Padding(
                padding: const EdgeInsets.only(bottom: Spacing.small),
                child: Text(context.t('manage.email_unreadable'), style: error),
              ),
            Text(
              context.t(switch (settings.source) {
                null => 'manage.email_none',
                EmailSource.app => 'manage.email_from_app',
                EmailSource.server => 'manage.email_from_server',
              }),
              style: theme.textTheme.titleSmall,
            ),
            if (settings.source == EmailSource.server) ...[
              const SizedBox(height: Spacing.small),
              Text(
                context.t('manage.email_server_note'),
                style: theme.textTheme.bodySmall,
              ),
            ],
            gap,
            TextField(
              controller: _senderAddress,
              enabled: !_busy,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              onChanged: _addressChanged,
              decoration: InputDecoration(
                labelText: context.t('manage.email_sender_address'),
              ),
            ),
            gap,
            TextField(
              controller: _senderName,
              enabled: !_busy,
              decoration: InputDecoration(
                labelText: context.t('manage.email_sender_name'),
                helperText: context.t('manage.email_sender_name_help'),
                helperMaxLines: 3,
              ),
            ),
            gap,
            TextField(
              controller: _host,
              enabled: !_busy,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: context.t('manage.email_host'),
                helperText: context.t('manage.email_host_help'),
                helperMaxLines: 3,
              ),
            ),
            gap,
            TextField(
              controller: _port,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(5),
              ],
              decoration: InputDecoration(
                labelText: context.t('manage.email_port'),
                helperText: context.t('manage.email_port_help'),
                helperMaxLines: 3,
              ),
            ),
            gap,
            DropdownButtonFormField<SmtpEncryption>(
              initialValue: _encryption,
              decoration: InputDecoration(
                labelText: context.t('manage.email_encryption'),
              ),
              items: [
                for (final (encryption, key) in const [
                  (SmtpEncryption.starttls, 'manage.email_starttls'),
                  (SmtpEncryption.implicit, 'manage.email_implicit'),
                  (SmtpEncryption.none, 'manage.email_no_encryption'),
                ])
                  DropdownMenuItem(
                    value: encryption,
                    child: Text(context.t(key)),
                  ),
              ],
              onChanged: _busy
                  ? null
                  : (encryption) =>
                        setState(() => _encryption = encryption ?? _encryption),
            ),
            if (_login) ...[
              gap,
              TextField(
                controller: _username,
                enabled: !_busy,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
                onChanged: (_) => _usernameFollows = false,
                decoration: InputDecoration(
                  labelText: context.t('manage.email_username'),
                  helperText: context.t('manage.email_username_help'),
                  helperMaxLines: 3,
                ),
              ),
              gap,
              TextField(
                controller: _password,
                enabled: !_busy,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: context.t('manage.email_password'),
                  helperText: context.t(
                    settings.source == EmailSource.app && settings.passwordSet
                        ? 'manage.email_password_kept_help'
                        : 'manage.email_password_help',
                  ),
                  helperMaxLines: 4,
                ),
              ),
            ],
            const SizedBox(height: Spacing.large),
            ListenableBuilder(
              listenable: _fields,
              builder: (context, _) {
                final unsaved = settings.source != null && _unsaved;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton.tonal(
                      onPressed: _ready && settings.source != null && !unsaved
                          ? _sendTest
                          : null,
                      child: Text(context.t('manage.email_send_test')),
                    ),
                    if (unsaved) ...[
                      const SizedBox(height: Spacing.small),
                      Text(
                        context.t('manage.email_unsaved'),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ],
                );
              },
            ),
            if (_tested case (final key, final sent)) ...[
              const SizedBox(height: Spacing.small),
              Text(context.t(key), style: sent ? null : error),
            ],
            if (settings.source == EmailSource.app ||
                settings.appUnreadable) ...[
              const SizedBox(height: Spacing.large),
              OutlinedButton(
                onPressed: _busy ? null : _remove,
                child: Text(context.t('manage.remove_email')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
