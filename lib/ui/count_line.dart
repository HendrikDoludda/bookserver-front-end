import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// How many a list holds, [text], in a quiet line above it, aligned with its first card.
class CountLine extends StatelessWidget {
  const CountLine(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final padding = MediaQuery.paddingOf(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        padding.left + Spacing.medium,
        padding.top + Spacing.medium,
        padding.right + Spacing.medium,
        0,
      ),
      child: Text(
        text,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// [list] under its [CountLine], [text]; the line stays while the list scrolls.
Widget withCountLine(String text, Widget list) => Column(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    CountLine(text),
    Expanded(
      // The line already keeps the top's safe area: the list's own padding needn't repeat it.
      child: Builder(
        builder: (context) => MediaQuery.removePadding(
          context: context,
          removeTop: true,
          child: list,
        ),
      ),
    ),
  ],
);
