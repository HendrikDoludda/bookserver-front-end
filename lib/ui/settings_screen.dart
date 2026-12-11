import 'package:bookserver/data/account_api.dart';
import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/locales_api.dart';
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
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/platform.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:bookserver/ui/two_factor_setup_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

// The device-language entry's value in the list: no language code is empty.
const _followDevice = '';

/// The signed-in user's settings: their account's username, email address and password; the
/// language the app shows, saved on the server so every device and every mail use it;
/// two-factor authentication; and on a phone or tablet the hand that holds it, kept on the
/// device.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;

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
