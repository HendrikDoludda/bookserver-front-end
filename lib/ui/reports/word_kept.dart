import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Something in a Word document that isn't edited here, in its place: a small piece [inline] in a
/// line, else a box with what it says.
class WordKeptView extends StatelessWidget {
  const WordKeptView({super.key, required this.kept, required this.inline});

  final WordKept kept;
  final bool inline;

  (IconData, String) get _look => switch (kept.kind) {
    'table' => (Icons.table_chart, 'reports.kept_table'),
    'picture' => (Icons.image, 'reports.kept_picture'),
    'link' => (Icons.link, 'reports.kept_link'),
    'field' => (Icons.data_object, 'reports.kept_field'),
    'note' => (Icons.notes, 'reports.kept_note'),
    'line_break' => (Icons.keyboard_return, 'reports.kept_line_break'),
    'page_break' => (Icons.insert_page_break, 'reports.kept_page_break'),
    'change' => (Icons.track_changes, 'reports.kept_change'),
    _ => (Icons.lock, 'reports.kept_other'),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (icon, key) = _look;
    final name = context.t(key);
    if (inline) {
      return Tooltip(
        message: name,
        child: kept.text.trim().isEmpty
            ? Icon(
                icon,
                size: DefaultTextStyle.of(context).style.fontSize,
                color: theme.colorScheme.onSurfaceVariant,
              )
            : Text(
                kept.text,
                style: TextStyle(color: theme.colorScheme.primary),
              ),
      );
    }
    return Container(
      margin: const EdgeInsets.symmetric(vertical: Spacing.small),
      padding: const EdgeInsets.all(Spacing.small),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.small,
        children: [
          Row(
            spacing: Spacing.small,
            children: [
              Icon(icon, color: theme.colorScheme.onSurfaceVariant),
              Expanded(child: Text(name, style: theme.textTheme.labelMedium)),
            ],
          ),
          if (kept.text.trim().isNotEmpty)
            Text(kept.text, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }
}
