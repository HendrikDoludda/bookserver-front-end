import 'dart:async';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The server's limit for a comment, in Unicode code points.
const _longestComment = 5000;

/// Shows a highlight's [comment] to read and change, and saves it through [save], null for none;
/// with [remove], a button that removes the highlight, asked about first when it has a comment.
/// Without, it is a new highlight's, and the field is ready to type in. A refusal says why and
/// keeps what was typed.
Future<void> showAnnotationDialog(
  BuildContext context, {
  String? comment,
  required Future<void> Function(String? comment) save,
  Future<void> Function()? remove,
}) => showDialog<void>(
  context: context,
  builder: (context) =>
      _AnnotationDialog(comment: comment, save: save, remove: remove),
);

class _AnnotationDialog extends StatefulWidget {
  const _AnnotationDialog({
    required this.comment,
    required this.save,
    required this.remove,
  });

  final String? comment;
  final Future<void> Function(String? comment) save;
  final Future<void> Function()? remove;

  @override
  State<_AnnotationDialog> createState() => _AnnotationDialogState();
}

class _AnnotationDialogState extends State<_AnnotationDialog> {
  late final _comment = TextEditingController(text: widget.comment ?? '');
  String? _commentError;
  String? _refusal;
  var _busy = false;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final comment = _comment.text.trim();
    final fits = comment.runes.length <= _longestComment;
    setState(() {
      _commentError = fits ? null : context.t('errors.annotation_too_long');
    });
    if (fits) {
      await _run(() => widget.save(comment.isEmpty ? null : comment));
    }
  }

  Future<void> _remove(Future<void> Function() remove) async {
    if (widget.comment == null || await _confirmRemoval(context)) {
      await _run(remove);
    }
  }

  /// Closes the dialog once [change] is through.
  Future<void> _run(Future<void> Function() change) async {
    if (!mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _refusal = null;
    });
    try {
      await change();
      if (mounted) {
        Navigator.of(context).pop();
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _refusal = context.t(errorTextKey(error, CatalogScope.of(context)));
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.t('reader.annotation_title')),
      content: SizedBox(
        width: Widths.form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.medium,
            children: [
              TextField(
                controller: _comment,
                autofocus: widget.remove == null,
                minLines: 3,
                maxLines: 10,
                decoration: InputDecoration(
                  labelText: context.t('reader.annotation_comment'),
                  errorText: _commentError,
                ),
              ),
              if (_refusal case final refusal?)
                Text(
                  refusal,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        if (widget.remove case final remove?)
          TextButton(
            onPressed: _busy ? null : () => unawaited(_remove(remove)),
            child: Text(context.t('manage.remove')),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.t('manage.cancel')),
        ),
        FilledButton(
          onPressed: _busy ? null : () => unawaited(_save()),
          child: Text(context.t('manage.save')),
        ),
      ],
    );
  }
}

Future<bool> _confirmRemoval(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.t('reader.annotation_remove_question')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.t('manage.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.t('manage.remove')),
          ),
        ],
      ),
    ) ??
    false;
