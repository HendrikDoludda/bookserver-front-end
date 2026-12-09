import 'package:bookserver/data/account_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/account/busy_form.dart';
import 'package:bookserver/ui/form_page.dart';
import 'package:material_ui/material_ui.dart';

/// Renames the account from [current], and pops with the text that says so.
class ChangeUsernameScreen extends StatefulWidget {
  const ChangeUsernameScreen({
    super.key,
    required this.session,
    required this.current,
  });

  final SessionController session;
  final String current;

  @override
  State<ChangeUsernameScreen> createState() => _ChangeUsernameScreenState();
}

class _ChangeUsernameScreenState extends State<ChangeUsernameScreen>
    with BusyForm {
  late final _name = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String get _typed => _name.text.trim();

  bool get _canSave => !busy && _typed.isNotEmpty && _typed != widget.current;

  Future<void> _save() async {
    if (!_canSave) {
      return;
    }
    final name = _typed;
    await run(() async {
      await widget.session.authorized(
        (api, token) => AccountApi(api).changeUsername(token, name),
      );
      if (mounted) {
        Navigator.of(context).pop('account.username_changed');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return FormPage(
      children: [
        Text(
          context.t('account.username_title'),
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        TextField(
          controller: _name,
          enabled: !busy,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          autofillHints: const [AutofillHints.newUsername],
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _save(),
          decoration: InputDecoration(
            labelText: context.t('account.new_username'),
            helperText: context.t('sign_up.username_rule'),
          ),
        ),
        ?errorText(context),
        ListenableBuilder(
          listenable: _name,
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
