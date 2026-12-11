import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Shows [code], which the server answers only this once, under [title] and above [explanation],
/// what to do with it: to read out, or to copy.
Future<void> showCodeShownOnce(
  BuildContext context, {
  required String title,
  required String code,
  required String explanation,
}) => showDialog<void>(
  context: context,
  // Only Done closes it: a tap beside it would lose a code shown only once.
  barrierDismissible: false,
  builder: (_) =>
      _CodeShownOnceDialog(title: title, code: code, explanation: explanation),
);

class _CodeShownOnceDialog extends StatefulWidget {
  const _CodeShownOnceDialog({
    required this.title,
    required this.code,
    required this.explanation,
  });

  final String title;
  final String code;
  final String explanation;

  @override
  State<_CodeShownOnceDialog> createState() => _CodeShownOnceDialogState();
}

class _CodeShownOnceDialogState extends State<_CodeShownOnceDialog> {
  var _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (mounted) {
      setState(() => _copied = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.medium,
        children: [
          SelectableText(
            widget.code,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall?.merge(monospace),
          ),
          Text(widget.explanation),
          if (_copied)
            Text(context.t('two_factor.copied'), textAlign: TextAlign.center),
        ],
      ),
      actions: [
        TextButton(onPressed: _copy, child: Text(context.t('two_factor.copy'))),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.t('two_factor.done')),
        ),
      ],
    );
  }
}
