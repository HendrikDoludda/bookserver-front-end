import 'dart:async';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:material_ui/material_ui.dart';

/// Asks under [title] for a name, [name] typed already, in a field labelled [labelKey]'s text, and
/// saves it through [save]; a refusal says why under the field and keeps what was typed. Answers
/// what [save] answered; null when cancelled.
Future<T?> askName<T extends Object>(
  BuildContext context, {
  required String title,
  required String labelKey,
  required Future<T> Function(String name) save,
  String name = '',
}) => showDialog<T>(
  context: context,
  builder: (context) =>
      _NameDialog<T>(title: title, labelKey: labelKey, name: name, save: save),
);

class _NameDialog<T extends Object> extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.labelKey,
    required this.name,
    required this.save,
  });

  final String title;
  final String labelKey;
  final String name;
  final Future<T> Function(String name) save;

  @override
  State<_NameDialog<T>> createState() => _NameDialogState<T>();
}

class _NameDialogState<T extends Object> extends State<_NameDialog<T>> {
  late final _name = TextEditingController(text: widget.name)
    ..addListener(() => setState(() => _refusal = null));
  String? _refusal;
  var _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _canSave => !_saving && _name.text.trim().isNotEmpty;

  Future<void> _submit() async {
    if (!_canSave) {
      return;
    }
    setState(() => _saving = true);
    final catalog = CatalogScope.of(context);
    try {
      final saved = await widget.save(_name.text.trim());
      if (mounted) {
        Navigator.of(context).pop(saved);
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _refusal = catalog.text(errorTextKey(error, catalog));
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _name,
      autofocus: true,
      textInputAction: TextInputAction.done,
      decoration: InputDecoration(
        labelText: context.t(widget.labelKey),
        errorText: _refusal,
      ),
      onSubmitted: (_) => unawaited(_submit()),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.t('manage.cancel')),
      ),
      FilledButton(
        onPressed: _canSave ? () => unawaited(_submit()) : null,
        child: Text(context.t('manage.save')),
      ),
    ],
  );
}
