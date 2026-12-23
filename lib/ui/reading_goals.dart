import 'dart:async';
import 'dart:math' as math;

import 'package:bookserver/data/statistics_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart' show ProgressBar;
import 'package:bookserver/ui/duration_text.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const _mostBooks = 9999;

/// The most hours the server takes as a goal: a month as 31 days, a year as 366.
int _mostHours(GoalPeriod period) =>
    Duration.hoursPerDay *
    switch (period) {
      GoalPeriod.day => 1,
      GoalPeriod.week => 7,
      GoalPeriod.month => 31,
      GoalPeriod.year => 366,
    };

/// The user's goal for today, this week, this month and this year, each with a bar of how far it
/// is and a button that sets, changes or removes it through [set] and [remove].
class ReadingGoals extends StatelessWidget {
  const ReadingGoals({
    super.key,
    required this.goals,
    required this.set,
    required this.remove,
  });

  final List<Goal> goals;
  final Future<void> Function(GoalPeriod period, GoalKind kind, int target) set;
  final Future<void> Function(GoalPeriod period) remove;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: Spacing.small,
    children: [
      Text(
        context.t('statistics.goals'),
        style: Theme.of(context).textTheme.titleMedium,
      ),
      for (final period in GoalPeriod.values)
        _row(
          context,
          period,
          goals.where((goal) => goal.period == period).firstOrNull,
        ),
    ],
  );

  Widget _row(BuildContext context, GoalPeriod period, Goal? goal) {
    final now = context.t(switch (period) {
      GoalPeriod.day => 'statistics.goal_today',
      GoalPeriod.week => 'statistics.goal_this_week',
      GoalPeriod.month => 'statistics.goal_this_month',
      GoalPeriod.year => 'statistics.goal_this_year',
    });
    final texts = Theme.of(context).textTheme;
    return Row(
      spacing: Spacing.small,
      children: [
        Expanded(
          child: MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.small,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: Spacing.small,
                  children: [
                    Text(now, style: texts.titleSmall),
                    Text(
                      goal == null
                          ? context.t('statistics.goal_none')
                          : _progress(context, goal),
                    ),
                  ],
                ),
                if (goal != null)
                  // The bar's track alone hardly shows on the page's background.
                  DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outline,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(1),
                      child: ProgressBar(
                        progress: math.min(goal.done / goal.target, 1),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        IconButton(
          icon: Icon(goal == null ? Icons.add : Icons.edit),
          tooltip: context.t(
            goal == null ? 'statistics.goal_set' : 'statistics.goal_change',
            {'period': now},
          ),
          onPressed: () => unawaited(
            showDialog<void>(
              context: context,
              builder: (context) => _GoalDialog(
                period: period,
                goal: goal,
                set: set,
                remove: remove,
              ),
            ),
          ),
        ),
      ],
    );
  }

  String _progress(BuildContext context, Goal goal) {
    String time(int minutes) => lengthText(context, Duration(minutes: minutes));
    return switch (goal.kind) {
      GoalKind.books => context.plural(
        'statistics.goal_books_done',
        goal.target,
        {'done': goal.done},
      ),
      GoalKind.time => context.t('statistics.goal_time_done', {
        'done': time(goal.done),
        'target': time(goal.target),
      }),
    };
  }
}

/// Asks for a period's goal, in books or in hours and minutes, starting from [goal] when there is
/// one, which it can also remove. A target out of range or a refusal says so and keeps what was
/// typed.
class _GoalDialog extends StatefulWidget {
  const _GoalDialog({
    required this.period,
    required this.goal,
    required this.set,
    required this.remove,
  });

  final GoalPeriod period;
  final Goal? goal;
  final Future<void> Function(GoalPeriod period, GoalKind kind, int target) set;
  final Future<void> Function(GoalPeriod period) remove;

  @override
  State<_GoalDialog> createState() => _GoalDialogState();
}

class _GoalDialogState extends State<_GoalDialog> {
  late var _kind = widget.goal?.kind ?? GoalKind.books;
  late final _books = _field(GoalKind.books, (target) => target);
  late final _hours = _field(
    GoalKind.time,
    (target) => target ~/ Duration.minutesPerHour,
  );
  late final _minutes = _field(
    GoalKind.time,
    (target) => target % Duration.minutesPerHour,
  );
  String? _problem;
  var _saving = false;

  /// A field that starts with [part] of the goal's target, if the goal is of this [kind].
  TextEditingController _field(GoalKind kind, int Function(int target) part) =>
      TextEditingController(
        text: switch (widget.goal) {
          final goal? when goal.kind == kind => '${part(goal.target)}',
          _ => '',
        },
      );

  @override
  void dispose() {
    _books.dispose();
    _hours.dispose();
    _minutes.dispose();
    super.dispose();
  }

  void _submit() {
    int typed(TextEditingController field) => int.tryParse(field.text) ?? 0;
    final mostHours = _mostHours(widget.period);
    final (target, most, problem) = switch (_kind) {
      GoalKind.books => (
        typed(_books),
        _mostBooks,
        context.t('statistics.goal_books_range', {'most': _mostBooks}),
      ),
      GoalKind.time => (
        typed(_hours) * Duration.minutesPerHour + typed(_minutes),
        mostHours * Duration.minutesPerHour,
        context.t('statistics.goal_time_range', {'hours': mostHours}),
      ),
    };
    if (target < 1 || target > most) {
      setState(() => _problem = problem);
      return;
    }
    unawaited(_send(() => widget.set(widget.period, _kind, target)));
  }

  Future<void> _send(Future<void> Function() change) async {
    if (_saving) {
      return;
    }
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      await change();
      if (mounted) {
        Navigator.of(context).pop();
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _problem = context.t(errorTextKey(error, CatalogScope.of(context)));
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      context.t(switch (widget.period) {
        GoalPeriod.day => 'statistics.goal_day',
        GoalPeriod.week => 'statistics.goal_week',
        GoalPeriod.month => 'statistics.goal_month',
        GoalPeriod.year => 'statistics.goal_year',
      }),
    ),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.medium,
        children: [
          SegmentedButton<GoalKind>(
            segments: [
              ButtonSegment(
                value: GoalKind.books,
                label: Text(context.t('statistics.goal_books')),
              ),
              ButtonSegment(
                value: GoalKind.time,
                label: Text(context.t('statistics.goal_time')),
              ),
            ],
            selected: {_kind},
            onSelectionChanged: (choice) => setState(() {
              _kind = choice.single;
              _problem = null;
            }),
          ),
          if (_kind == GoalKind.books)
            _number(context, _books, 'statistics.goal_count')
          else ...[
            Row(
              spacing: Spacing.medium,
              children: [
                Expanded(
                  child: _number(context, _hours, 'statistics.goal_hours'),
                ),
                Expanded(
                  child: _number(context, _minutes, 'statistics.goal_minutes'),
                ),
              ],
            ),
            Text(context.t('statistics.goal_time_counts')),
          ],
          if (_problem case final problem?)
            Text(
              problem,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      if (widget.goal != null)
        TextButton(
          onPressed: _saving
              ? null
              : () => unawaited(_send(() => widget.remove(widget.period))),
          child: Text(context.t('statistics.goal_remove')),
        ),
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.t('manage.cancel')),
      ),
      FilledButton(
        onPressed: _saving ? null : _submit,
        child: Text(context.t('manage.save')),
      ),
    ],
  );

  Widget _number(
    BuildContext context,
    TextEditingController field,
    String labelKey,
  ) => TextField(
    controller: field,
    keyboardType: TextInputType.number,
    inputFormatters: [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(4),
    ],
    decoration: InputDecoration(labelText: context.t(labelKey)),
    onSubmitted: (_) => _submit(),
  );
}
