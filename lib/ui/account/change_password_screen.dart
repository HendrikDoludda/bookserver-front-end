import 'package:bookserver/data/account_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/account/busy_form.dart';
import 'package:bookserver/ui/form_page.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Sets a new password once the current one is given, and pops with the text that says so. The
/// server signs the account's other devices out; this one stays signed in.
class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({super.key, required this.session});

  final SessionController session;

  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen>
    with BusyForm {
  final _current = TextEditingController();
  final _password = TextEditingController();
  final _repeat = TextEditingController();
  late final _typed = Listenable.merge([_current, _password, _repeat]);

  @override
  void dispose() {
    _current.dispose();
    _password.dispose();
    _repeat.dispose();
    super.dispose();
  }

  bool get _canSave =>
      !busy &&
      _current.text.isNotEmpty &&
      _password.text.isNotEmpty &&
      _repeat.text.isNotEmpty;

  Future<void> _save() async {
    if (!_canSave) {
      return;
    }
    await run(() async {
      await widget.session.authorized(
        (api, token) => AccountApi(api).changePassword(
          token,
          currentPassword: _current.text,
          newPassword: _password.text,
          newPasswordRepeat: _repeat.text,
        ),
      );
      if (mounted) {
        Navigator.of(context).pop('account.password_changed');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return FormPage(
      children: [
        Text(
          context.t('account.password_title'),
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.medium,
            children: [
              TextField(
                controller: _current,
                enabled: !busy,
                autofocus: true,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                autofillHints: const [AutofillHints.password],
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: context.t('account.current_password'),
                ),
              ),
              TextField(
                controller: _password,
                enabled: !busy,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                autofillHints: const [AutofillHints.newPassword],
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: context.t('password_reset.new_password'),
                  helperText: context.t('password_reset.password_rule'),
                ),
              ),
              TextField(
                controller: _repeat,
                enabled: !busy,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                autofillHints: const [AutofillHints.newPassword],
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _save(),
                decoration: InputDecoration(
                  labelText: context.t('password_reset.new_password_repeat'),
                ),
              ),
            ],
          ),
        ),
        ?errorText(context),
        ListenableBuilder(
          listenable: _typed,
          builder: (context, _) => FilledButton(
            onPressed: _canSave ? _save : null,
            child: Text(context.t('account.save')),
          ),
        ),
        if (busy) const LinearProgressIndicator(),
      ],
    );
  }
}
