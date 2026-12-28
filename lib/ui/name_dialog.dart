import 'dart:async';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Asks under [title] for a name, [name] typed already, in a field labelled [labelKey]'s text, and
/// saves it through [save]; a refusal says why under the field and keeps what was typed. [check]
/// answers why what is typed so far can't be the name, as a text's key; [explanationKey]'s text
/// stands over the field. Answers what [save] answered; null when cancelled.
Future<T?> askName<T extends Object>(
  BuildContext context, {
  required String title,
  required String labelKey,
  required Future<T> Function(String name) save,
  String name = '',
  String? Function(String name)? check,
  String? explanationKey,
}) => showDialog<T>(
  context: context,
  builder: (context) => _NameDialog<T>(
    title: title,
    labelKey: labelKey,
    name: name,
    check: check,
    explanationKey: explanationKey,
    save: save,
  ),
);

class _NameDialog<T extends Object> extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.labelKey,
    required this.name,
    required this.check,
    required this.explanationKey,
    required this.save,
  });

  final String title;
  final String labelKey;
  final String name;
  final String? Function(String name)? check;
  final String? explanationKey;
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

  /// Why what is typed can't be the name, as a text's key; nothing for an empty field.
  String? get _problem {
    final name = _name.text.trim();
    return name.isEmpty ? null : widget.check?.call(name);
  }

  bool get _canSave =>
      !_saving && _name.text.trim().isNotEmpty && _problem == null;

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
  Widget build(BuildContext context) {
    final problem = _problem;
    final field = TextField(
      controller: _name,
      autofocus: true,
      textInputAction: TextInputAction.done,
      decoration: InputDecoration(
        labelText: context.t(widget.labelKey),
        errorText: problem == null ? _refusal : context.t(problem),
        errorMaxLines: 5,
      ),
      onSubmitted: (_) => unawaited(_submit()),
    );
    return AlertDialog(
      title: Text(widget.title),
      content: switch (widget.explanationKey) {
        null => field,
        final key => SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.medium,
            children: [Text(context.t(key)), field],
          ),
        ),
      },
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
}
