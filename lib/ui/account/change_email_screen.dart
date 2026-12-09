import 'package:bookserver/data/account_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/account/busy_form.dart';
import 'package:bookserver/ui/form_page.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Moves the account from [current] to a new address: once the password is given, a code goes to
/// the new address, and typing it makes the address the account's. While mail is off on the
/// server the address changes at once. Pops with the text that says it changed.
class ChangeEmailScreen extends StatefulWidget {
  const ChangeEmailScreen({
    super.key,
    required this.session,
    required this.current,
  });

  final SessionController session;
  final String current;

  @override
  State<ChangeEmailScreen> createState() => _ChangeEmailScreenState();
}

class _ChangeEmailScreenState extends State<ChangeEmailScreen> with BusyForm {
  final _address = TextEditingController();
  // Kept while the screen is open: sending the code again asks for it once more.
  final _password = TextEditingController();
  final _code = TextEditingController();
  late final _typed = Listenable.merge([_address, _password, _code]);

  /// The address the code went to; null until one went.
  String? _sentTo;
  String? _noticeKey;

  @override
  void dispose() {
    _address.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  bool get _canSend =>
      !busy && _address.text.trim().isNotEmpty && _password.text.isNotEmpty;

  bool get _canConfirm => !busy && _code.text.trim().isNotEmpty;

  /// Asks for a code at [address]: shows the code's field, or pops when the address changed at
  /// once. [again] says the code is sent once more.
  Future<void> _request(String address, {bool again = false}) async {
    setState(() => _noticeKey = null);
    await run(() async {
      final answer = await widget.session.authorized(
        (api, token) => AccountApi(api)
            .changeEmail(token, newEmail: address, password: _password.text),
      );
      if (!mounted) {
        return;
      }
      switch (answer) {
        case EmailChangeAnswer.changed:
          Navigator.of(context).pop('account.email_changed');
        case EmailChangeAnswer.codeSent:
          setState(() {
            _sentTo = address;
            _noticeKey = again ? 'account.code_resent' : null;
          });
      }
    });
  }

  Future<void> _send() async {
    if (_canSend) {
      await _request(_address.text.trim());
    }
  }

  Future<void> _sendAgain() async {
    if (_sentTo case final address? when !busy) {
      await _request(address, again: true);
    }
  }

  Future<void> _confirm() async {
    if (!_canConfirm) {
      return;
    }
    setState(() => _noticeKey = null);
    final code = _code.text.trim();
    await run(() async {
      await widget.session.authorized(
        (api, token) => AccountApi(api).confirmEmailChange(token, code),
      );
      if (mounted) {
        Navigator.of(context).pop('account.email_changed');
      }
    });
  }

  void _otherAddress() => setState(() {
    _sentTo = null;
    _noticeKey = null;
    errorKey = null;
    _code.clear();
  });

  @override
  Widget build(BuildContext context) {
    return FormPage(
      children: [
        Text(
          context.t('account.email_title'),
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        ...switch (_sentTo) {
          null => _addressStep(context),
          final sentTo => _codeStep(context, sentTo),
        },
        if (busy) const LinearProgressIndicator(),
      ],
    );
  }

  List<Widget> _addressStep(BuildContext context) => [
    Text(context.t('account.current_email', {'email': widget.current})),
    AutofillGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.medium,
        children: [
          TextField(
            controller: _address,
            enabled: !busy,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: context.t('account.new_email'),
            ),
          ),
          TextField(
            controller: _password,
            enabled: !busy,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            autofillHints: const [AutofillHints.password],
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _send(),
            decoration: InputDecoration(
              labelText: context.t('account.your_password'),
            ),
          ),
        ],
      ),
    ),
    ?errorText(context),
    ListenableBuilder(
      listenable: _typed,
      builder: (context, _) => FilledButton(
        onPressed: _canSend ? _send : null,
        child: Text(context.t('account.send_code')),
      ),
    ),
  ];

  List<Widget> _codeStep(BuildContext context, String sentTo) => [
    Text(context.t('account.code_sent', {'email': sentTo})),
    TextField(
      controller: _code,
      enabled: !busy,
      autofocus: true,
      autocorrect: false,
      enableSuggestions: false,
      textCapitalization: TextCapitalization.characters,
      autofillHints: const [AutofillHints.oneTimeCode],
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _confirm(),
      decoration: InputDecoration(labelText: context.t('account.code')),
    ),
    if (_noticeKey case final noticeKey?) Text(context.t(noticeKey)),
    ?errorText(context),
    ListenableBuilder(
      listenable: _typed,
      builder: (context, _) => FilledButton(
        onPressed: _canConfirm ? _confirm : null,
        child: Text(context.t('account.confirm')),
      ),
    ),
    Wrap(
      spacing: Spacing.small,
      runSpacing: Spacing.small,
      children: [
        TextButton(
          onPressed: busy ? null : _sendAgain,
          child: Text(context.t('account.send_again')),
        ),
        TextButton(
          onPressed: busy ? null : _otherAddress,
          child: Text(context.t('account.other_address')),
        ),
      ],
    ),
  ];
}
