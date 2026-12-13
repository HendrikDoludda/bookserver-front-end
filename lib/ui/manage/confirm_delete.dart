import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Asks before deleting: the question [titleKey] — in its form for [count], when given — what
/// follows from it [explanationKey], and [confirmKey] — Delete unless given — or [cancelKey] —
/// Cancel unless given. Answers true only for [confirmKey]. [values] fill the placeholders of the
/// question and the explanation.
Future<bool> confirmDelete(
  BuildContext context, {
  required String titleKey,
  required String explanationKey,
  String confirmKey = 'manage.delete',
  String cancelKey = 'manage.cancel',
  Map<String, Object> values = const {},
  int? count,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(
        count == null
            ? context.t(titleKey, values)
            : context.plural(titleKey, count, values),
      ),
      content: Text(context.t(explanationKey, values)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(context.t(cancelKey)),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(context.t(confirmKey)),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// Asks before [confirmKey] deletes several kinds of things: the question [titleKey], a line for
/// each kind — the text of its key for its count, as [counts] pairs them, a count of none left
/// out — and why, [explanationKey]. Answers true only for [confirmKey].
Future<bool> confirmDeleteCounts(
  BuildContext context, {
  required String titleKey,
  required List<(String, int)> counts,
  required String explanationKey,
  required String confirmKey,
  String cancelKey = 'manage.cancel',
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.t(titleKey)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.small,
        children: [
          for (final (key, count) in counts)
            if (count > 0) Text(context.plural(key, count)),
          Text(context.t(explanationKey)),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(context.t(cancelKey)),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(context.t(confirmKey)),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}
