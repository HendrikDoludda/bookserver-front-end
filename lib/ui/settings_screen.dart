import 'package:bookserver/data/account_api.dart';
import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/locales_api.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/settings_api.dart';
import 'package:bookserver/data/two_factor_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/account/change_email_screen.dart';
import 'package:bookserver/ui/account/change_password_screen.dart';
import 'package:bookserver/ui/account/change_username_screen.dart';
import 'package:bookserver/ui/account/devices_screen.dart';
import 'package:bookserver/ui/code_and_password_screen.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/language_icon.dart';
import 'package:bookserver/ui/media/media_servers_section.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/platform.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/reports/reports_scope.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:bookserver/ui/time_log_scope.dart';
import 'package:bookserver/ui/two_factor_setup_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

// The device-language entry's value in the list: no language code is empty.
const _followDevice = '';

/// The signed-in user's settings: their account's username, email address and password; the
/// language the app shows, saved on the server so every device and every mail use it;
/// two-factor authentication; on a phone or tablet the hand that holds it, kept on the device;
/// and outside the web page, the server's addresses, the account's media servers and the licences
/// of the software the app is built with.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    this.downloads,
    this.mediaServers,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;

  /// The downloads on the device, which another public address leaves out of reach; null where
  /// the app keeps none.
  final DownloadsController? downloads;

  /// The account's media servers, which another public address signs out of; null where the app
  /// plays no video.
  final MediaServersController? mediaServers;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  var _loading = true;
  String? _loadErrorKey;
  List<OfferedLanguage>? _languages;

  /// The texts of the "Device language" entry, in the language choosing it shows, so someone who
  /// can't read the language on screen still finds the way back — as each language's own name
  /// lets them find theirs.
  Catalog? _deviceTexts;

  /// The language setting: a language's code, or [_followDevice].
  var _choice = _followDevice;
  var _saving = false;
  String? _saveErrorKey;
  TwoFactorStatus? _twoFactor;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _reload() {
    setState(() => _loading = true);
    _load();
  }

  Future<void> _load() async {
    try {
      final (languages, setting, twoFactor) = await widget.session.authorized(
        (api, token) async => (
          await LocalesApi(api).languages(),
          await SettingsApi(api).language(token),
          await TwoFactorApi(api).status(token),
        ),
      );
      final catalogs = widget.catalogs;
      final deviceLanguage = catalogs.deviceLanguage(languages);
      final deviceTexts = deviceLanguage == null
          ? catalogs.catalog
          : await catalogs.catalogIn(deviceLanguage);
      if (mounted) {
        setState(() {
          _languages = languages;
          _deviceTexts = deviceTexts;
          _choice = setting ?? _followDevice;
          _twoFactor = twoFactor;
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

  /// Saves [choice] and shows the app in it; a refusal puts the choice back and says why.
  Future<void> _choose(String? choice) async {
    if (choice == null || choice == _choice || _saving) {
      return;
    }
    final before = _choice;
    setState(() {
      _choice = choice;
      _saving = true;
      _saveErrorKey = null;
    });
    try {
      await widget.session.authorized(
        (api, token) =>
            SettingsApi(api)
                .setLanguage(token, choice == _followDevice ? null : choice),
      );
      await widget.catalogs.pickAgain();
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _choice = before;
          _saveErrorKey = errorTextKey(error, CatalogScope.of(context));
        });
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.t('settings.title'))),
      body: Stack(
        fit: StackFit.expand,
        children: [
          _content(context),
          if (_loading || _saving)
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
    if (_loadErrorKey case final errorKey?) {
      return Notice(
        text: context.t(errorKey),
        color: theme.colorScheme.error,
        action: FilledButton.tonal(
          onPressed: _loading ? null : _reload,
          child: Text(context.t('settings.reload')),
        ),
      );
    }
    final languages = _languages;
    if (languages == null) {
      return const SizedBox.shrink();
    }
    final saveErrorKey = _saveErrorKey;
    final deviceTexts = _deviceTexts ?? CatalogScope.of(context);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: Widths.form),
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: Spacing.medium),
          children: [
            ListenableBuilder(
              listenable: widget.account,
              builder: (context, _) => switch (widget.account.account) {
                final account? => _AccountSection(
                  account: account,
                  open: _openAccountChange,
                ),
                null => const SizedBox.shrink(),
              },
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.medium),
              child: Text(
                context.t('settings.language'),
                style: theme.textTheme.titleMedium,
              ),
            ),
            if (saveErrorKey != null)
              Padding(
                padding: const EdgeInsets.all(Spacing.medium),
                child: Text(
                  context.t(saveErrorKey),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            RadioGroup<String>(
              groupValue: _choice,
              onChanged: _choose,
              child: Column(
                children: [
                  RadioListTile<String>(
                    value: _followDevice,
                    enabled: !_saving,
                    controlAffinity: ListTileControlAffinity.trailing,
                    secondary: const Icon(Icons.devices),
                    title: Text(deviceTexts.text('settings.device_language')),
                    subtitle: Text(
                      deviceTexts.text('settings.device_language_explanation'),
                    ),
                  ),
                  for (final language in languages)
                    RadioListTile<String>(
                      value: language.code,
                      enabled: !_saving,
                      controlAffinity: ListTileControlAffinity.trailing,
                      secondary: LanguageIcon(language.icon),
                      title: Text(language.displayName),
                    ),
                ],
              ),
            ),
            if (_twoFactor case final twoFactor?) ...[
              const SizedBox(height: Spacing.large),
              _TwoFactorSection(status: twoFactor, open: _openTwoFactor),
            ],
            // Only the readers use it, and the web page has none.
            if (!kIsWeb && isPhoneOrTablet()) ...[
              const SizedBox(height: Spacing.large),
              const _HandednessSection(),
            ],
            // The web page talks to the server that served it.
            if (!kIsWeb)
              if (widget.session.stage case LoggedIn(:final server)) ...[
                const SizedBox(height: Spacing.large),
                _ServerSection(
                  session: widget.session,
                  server: server,
                  changePublic: () => _changePublic(server),
                  changeLocal: _changeLocal,
                ),
              ],
            if (widget.mediaServers case final mediaServers? when !kIsWeb) ...[
              const SizedBox(height: Spacing.large),
              MediaServersSection(
                session: widget.session,
                mediaServers: mediaServers,
              ),
            ],
            // Only the app's main() runs registerLicences(): the web page would list none of what
            // it adds.
            if (!kIsWeb) ...[
              const SizedBox(height: Spacing.large),
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: Text(context.t('settings.licences')),
                subtitle: Text(context.t('settings.licences_explanation')),
                onTap: () => showLicensePage(context: context),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Opens one of the account's changes. One that changed something pops with the text saying
  /// what, which shows here while the account is asked for again.
  Future<void> _openAccountChange(
    Widget Function(SessionController) screen,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final doneKey = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(builder: (_) => screen(widget.session)),
    );
    if (doneKey == null || !mounted) {
      return;
    }
    widget.account.reload();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(context.t(doneKey))));
  }

  /// Changes the local address, or adds or removes one.
  Future<void> _changeLocal() async {
    final local = widget.session.localAddress;
    await showDialog<bool>(
      context: context,
      builder: (_) => _AddressDialog(
        titleKey: 'settings.local_address',
        explanation: context.t('server.local_explanation'),
        hintKey: 'server.local_hint',
        current: local?.toString() ?? '',
        removable: local != null,
        save: widget.session.setLocalAddress,
      ),
    );
    if (mounted) {
      setState(() {});
    }
  }

  /// Changes the public address, which signs out — after saying so, and how many downloads and
  /// media servers that deletes, since the app keeps them under the address they came from.
  Future<void> _changePublic(Uri server) async {
    final session = widget.session;
    final downloads = widget.downloads;
    final mediaServers = widget.mediaServers;
    final timeLog = TimeLogScope.read(context);
    final reports = ReportsScope.read(context);
    final count = await downloads?.countOn(server) ?? 0;
    final added = mediaServers?.servers.length ?? 0;
    final unsent = reports?.waitingCount ?? 0;
    if (!mounted) {
      return;
    }
    String? typed;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _AddressDialog(
        titleKey: 'server.address_label',
        explanation: [
          count == 0
              ? context.t('settings.change_public_explanation')
              : context.plural('settings.change_public_downloads', count),
          if (added > 0) context.plural('settings.change_public_media', added),
          if (unsent > 0)
            context.plural('settings.change_public_reports', unsent),
        ].join(' '),
        hintKey: 'server.address_hint',
        current: server.toString(),
        saveKey: 'settings.change_public',
        save: (text) async {
          session.publicAddressFrom(text);
          typed = text;
        },
      ),
    );
    final changed = typed;
    if (confirmed != true ||
        changed == null ||
        session.publicAddressFrom(changed) == server) {
      return;
    }
    // Gone from the device at once; the media servers are told meanwhile.
    final mediaGone = mediaServers?.signOutAll();
    // Kept under the old address, what still waits would never be sent.
    await timeLog?.send();
    await reports?.sendWaiting();
    await reports?.deleteServer(server);
    if (downloads != null) {
      // Reading places still waiting go while the old address leads to the server.
      await downloads.sendWaiting();
      await downloads.deleteServer(server);
    }
    await session.changePublicAddress(changed);
    await mediaGone;
  }

  /// Opens one of the two-factor screens, and loads the settings again once it closes. Turning
  /// two-factor off signs out, which closes this screen as well.
  Future<void> _openTwoFactor(Widget Function(SessionController) screen) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen(widget.session)));
    if (mounted) {
      _reload();
    }
  }
}

/// The account's username and email address, each opening the screen that changes it, the
/// screen that changes the password, and the devices it is signed in on.
class _AccountSection extends StatelessWidget {
  const _AccountSection({required this.account, required this.open});

  final Account account;
  final Future<void> Function(Widget Function(SessionController)) open;

  @override
  Widget build(BuildContext context) {
    const next = Icon(Icons.chevron_right);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Spacing.medium),
          child: Text(
            context.t('account.title'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        ListTile(
          leading: const Icon(Icons.person_outline),
          title: Text(context.t('account.username')),
          subtitle: Text(account.username),
          trailing: next,
          onTap: () => open(
            (session) => ChangeUsernameScreen(
              session: session,
              current: account.username,
            ),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.mail_outline),
          title: Text(context.t('account.email')),
          subtitle: Text(account.email),
          trailing: next,
          onTap: () => open(
            (session) =>
                ChangeEmailScreen(session: session, current: account.email),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.lock_outline),
          title: Text(context.t('account.password')),
          subtitle: Text(context.t('account.change')),
          trailing: next,
          onTap: () =>
              open((session) => ChangePasswordScreen(session: session)),
        ),
        ListTile(
          leading: const Icon(Icons.devices),
          title: Text(context.t('account.devices')),
          trailing: next,
          onTap: () => open((session) => DevicesScreen(session: session)),
        ),
        const SizedBox(height: Spacing.large),
      ],
    );
  }
}

/// The server's public and local addresses, the one in use marked and locked.
class _ServerSection extends StatelessWidget {
  const _ServerSection({
    required this.session,
    required this.server,
    required this.changePublic,
    required this.changeLocal,
  });

  final SessionController session;
  final Uri server;
  final VoidCallback changePublic;
  final VoidCallback changeLocal;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: session.routeChanges,
      builder: (context, _) {
        final usesLocal = session.usesLocal;
        final local = session.localAddress;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.medium),
              child: Text(
                context.t('settings.server'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            _AddressTile(
              icon: Icons.public,
              title: context.t('server.address_label'),
              address: server.toString(),
              inUse: !usesLocal,
              change: changePublic,
            ),
            _AddressTile(
              icon: Icons.home_outlined,
              title: context.t('settings.local_address'),
              address:
                  local?.toString() ?? context.t('settings.no_local_address'),
              inUse: usesLocal,
              change: changeLocal,
            ),
          ],
        );
      },
    );
  }
}

/// One of the server's addresses: the one in use says so and can't be changed.
class _AddressTile extends StatelessWidget {
  const _AddressTile({
    required this.icon,
    required this.title,
    required this.address,
    required this.inUse,
    required this.change,
  });

  final IconData icon;
  final String title;
  final String address;
  final bool inUse;
  final VoidCallback change;

  @override
  Widget build(BuildContext context) {
    final colour = Theme.of(context).colorScheme.primary;
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(address),
      trailing: inUse
          ? Row(
              mainAxisSize: MainAxisSize.min,
              spacing: Spacing.small,
              children: [
                Icon(Icons.lock_outline, color: colour),
                Text(
                  context.t('settings.in_use'),
                  style: TextStyle(color: colour),
                ),
              ],
            )
          : const Icon(Icons.chevron_right),
      onTap: inUse ? null : change,
    );
  }
}

/// Asks for an address and gives it to [save]: closes once that takes it, and stays open with
/// the reason while it refuses it. [removable] offers to save none.
class _AddressDialog extends StatefulWidget {
  const _AddressDialog({
    required this.titleKey,
    required this.explanation,
    required this.hintKey,
    required this.current,
    required this.save,
    this.saveKey = 'manage.save',
    this.removable = false,
  });

  final String titleKey;
  final String explanation;
  final String hintKey;
  final String current;
  final String saveKey;
  final bool removable;
  final Future<void> Function(String typed) save;

  @override
  State<_AddressDialog> createState() => _AddressDialogState();
}

class _AddressDialogState extends State<_AddressDialog> {
  late final _address = TextEditingController(text: widget.current);
  var _busy = false;
  String? _errorKey;

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _save(String typed) async {
    setState(() {
      _busy = true;
      _errorKey = null;
    });
    try {
      await widget.save(typed);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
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

  @override
  Widget build(BuildContext context) {
    final errorKey = _errorKey;
    return AlertDialog(
      title: Text(context.t(widget.titleKey)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.medium,
        children: [
          Text(widget.explanation),
          TextField(
            controller: _address,
            enabled: !_busy,
            autofocus: true,
            keyboardType: TextInputType.url,
            autocorrect: false,
            enableSuggestions: false,
            onSubmitted: _busy ? null : _save,
            decoration: InputDecoration(
              hintText: context.t(widget.hintKey),
              errorText: errorKey == null ? null : context.t(errorKey),
              errorMaxLines: 3,
            ),
          ),
          if (_busy) const LinearProgressIndicator(),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(context.t('manage.cancel')),
        ),
        if (widget.removable)
          TextButton(
            onPressed: _busy ? null : () => _save(''),
            child: Text(context.t('manage.remove')),
          ),
        FilledButton(
          onPressed: _busy ? null : () => _save(_address.text),
          child: Text(context.t(widget.saveKey)),
        ),
      ],
    );
  }
}

/// Whether two-factor authentication is on, and the ways to change that.
class _TwoFactorSection extends StatelessWidget {
  const _TwoFactorSection({required this.status, required this.open});

  final TwoFactorStatus status;
  final Future<void> Function(Widget Function(SessionController)) open;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.medium),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.small,
        children: [
          Text(
            context.t('two_factor.title'),
            style: theme.textTheme.titleMedium,
          ),
          if (status.enabled) ...[
            Text(context.t('two_factor.on')),
            Text(
              context.plural('two_factor.codes_left', status.recoveryCodesLeft),
            ),
            Wrap(
              spacing: Spacing.small,
              runSpacing: Spacing.small,
              children: [
                OutlinedButton(
                  onPressed: () => open(
                    (session) => CodeAndPasswordScreen(
                      session: session,
                      action: TwoFactorAction.renewCodes,
                    ),
                  ),
                  child: Text(context.t('two_factor.renew')),
                ),
                OutlinedButton(
                  onPressed: () => open(
                    (session) => CodeAndPasswordScreen(
                      session: session,
                      action: TwoFactorAction.turnOff,
                    ),
                  ),
                  child: Text(context.t('two_factor.turn_off')),
                ),
              ],
            ),
          ] else ...[
            Text(context.t('two_factor.explanation_off')),
            FilledButton.tonal(
              onPressed: () =>
                  open((session) => TwoFactorSetupScreen(session: session)),
              child: Text(context.t('two_factor.turn_on')),
            ),
          ],
        ],
      ),
    );
  }
}

/// The hand that holds the device, kept on it: the reader's buttons gather on that side.
class _HandednessSection extends StatelessWidget {
  const _HandednessSection();

  @override
  Widget build(BuildContext context) {
    final preferences = PreferencesScope.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.medium),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.small,
        children: [
          Text(
            context.t('settings.handedness'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          SegmentedButton<Handedness>(
            segments: [
              ButtonSegment(
                value: Handedness.left,
                label: Text(context.t('settings.left_handed')),
              ),
              ButtonSegment(
                value: Handedness.right,
                label: Text(context.t('settings.right_handed')),
              ),
            ],
            selected: {preferences.preferences.handedness},
            onSelectionChanged: (choice) =>
                preferences.setHandedness(choice.single),
          ),
        ],
      ),
    );
  }
}
