import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Sets, replaces or removes the contact Open Library and Wikimedia are told whoever runs the
/// server is reached at. [contact] is the one in effect as the screen opens: the app's own starts
/// in the field; the start-up setting's is shown above it, and one saved here takes its place.
/// Saving or removing closes the screen with `true`.
class MetadataContactScreen extends StatefulWidget {
  const MetadataContactScreen({
    super.key,
    required this.session,
    required this.contact,
  });

  final SessionController session;
  final MetadataContact? contact;

  @override
  State<MetadataContactScreen> createState() => _MetadataContactScreenState();
}

class _MetadataContactScreenState extends State<MetadataContactScreen> {
  late final TextEditingController _field;
  var _busy = false;
  String? _errorKey;

  bool get _setInApp => widget.contact?.from == ContactSource.app;

  @override
  void initState() {
    super.initState();
    _field = TextEditingController(
      text: _setInApp ? widget.contact?.contact : null,
    );
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _save() => _run(() async {
    final contact = _field.text;
    await widget.session.authorized(
      (api, token) => ManageApi(api).setMetadataContact(token, contact),
    );
  });

  Future<void> _remove() async {
    final confirmed = await confirmDelete(
      context,
      titleKey: 'manage.remove_contact_question',
      explanationKey: 'manage.remove_contact_explanation',
      confirmKey: 'manage.remove',
    );
    if (!confirmed || !mounted) {
      return;
    }
    await _run(
      () => widget.session.authorized(
        (api, token) => ManageApi(api).removeMetadataContact(token),
      ),
    );
  }

  /// Runs [call] with the screen busy, and closes the screen once it went through; a failure is
  /// said above the field.
  Future<void> _run(Future<void> Function() call) async {
    setState(() {
      _busy = true;
      _errorKey = null;
    });
    try {
      await call();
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
    final theme = Theme.of(context);
    final contact = widget.contact;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.t('manage.contact')),
        actions: [
          ListenableBuilder(
            listenable: _field,
            builder: (context, _) => TextButton(
              onPressed: _busy || _field.text.trim().isEmpty ? null : _save,
              child: Text(context.t('manage.save')),
            ),
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: Widths.form),
              child: ListView(
                padding: const EdgeInsets.all(Spacing.medium),
                children: [
                  if (_errorKey case final errorKey?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Spacing.medium),
                      child: Text(
                        context.t(errorKey),
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  Text(
                    context.t(switch (contact?.from) {
                      null => 'manage.contact_none',
                      ContactSource.app => 'manage.contact_from_app',
                      ContactSource.server => 'manage.contact_from_server',
                    }),
                    style: theme.textTheme.titleSmall,
                  ),
                  if (contact case MetadataContact(
                    from: ContactSource.server,
                  )) ...[
                    const SizedBox(height: Spacing.small),
                    Text(contact.contact, style: theme.textTheme.bodyLarge),
                    const SizedBox(height: Spacing.small),
                    Text(
                      context.t('manage.contact_server_note'),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: Spacing.medium),
                  TextField(
                    controller: _field,
                    enabled: !_busy,
                    keyboardType: TextInputType.emailAddress,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: context.t('manage.contact_field'),
                      helperText: context.t('manage.contact_help'),
                      helperMaxLines: 4,
                    ),
                  ),
                  if (_setInApp) ...[
                    const SizedBox(height: Spacing.large),
                    OutlinedButton(
                      onPressed: _busy ? null : _remove,
                      child: Text(context.t('manage.remove_contact')),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (_busy)
            const Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    );
  }
}
