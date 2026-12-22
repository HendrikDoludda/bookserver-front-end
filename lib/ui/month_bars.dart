import 'dart:math' as math;

import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A year as twelve bars under [title] and the year's sum: the highest month's value stands over
/// its bar, every month's in its tooltip. [text] writes a value.
class MonthBars extends StatelessWidget {
  const MonthBars({
    super.key,
    required this.title,
    required this.year,
    required this.values,
    required this.text,
  });

  static const _height = 96.0;

  /// A month with anything at all still shows.
  static const _lowest = 2.0;

  final String title;
  final int year;

  /// One value per month, January first.
  final List<int> values;
  final String Function(int value) text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final small = theme.textTheme.labelSmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final highest = values.reduce(math.max);
    final highestMonth = values.indexOf(highest);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleSmall),
        Text(
          text(values.reduce((sum, value) => sum + value)),
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: Spacing.small),
        Align(
          // Over the highest bar, and at the edges still inside the chart.
          alignment: Alignment(highestMonth / 11 * 2 - 1, 0),
          child: ExcludeSemantics(
            child: Text(highest > 0 ? text(highest) : '', style: small),
          ),
        ),
        Row(
          children: [
            for (final (month, value) in values.indexed)
              Expanded(child: _month(context, month, value, highest, small)),
          ],
        ),
      ],
    );
  }

  Widget _month(
    BuildContext context,
    int month,
    int value,
    int highest,
    TextStyle? small,
  ) {
    final colors = Theme.of(context).colorScheme;
    final name = MaterialLocalizations.of(context)
        .formatMonthYear(DateTime(year, month + 1));
    return Tooltip(
      message: '$name: ${text(value)}',
      triggerMode: TooltipTriggerMode.tap,
      child: Column(
        children: [
          Container(
            height: _height,
            alignment: Alignment.bottomCenter,
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: colors.outlineVariant)),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: value == 0
                ? null
                : Container(
                    constraints: const BoxConstraints(maxWidth: 24),
                    height: math.max(_lowest, (_height - 1) * value / highest),
                    decoration: BoxDecoration(
                      color: colors.highlight,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(4),
                      ),
                    ),
                  ),
          ),
          ExcludeSemantics(child: Text('${month + 1}', style: small)),
        ],
      ),
    );
  }
}
