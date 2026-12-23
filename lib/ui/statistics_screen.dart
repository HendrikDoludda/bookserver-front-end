import 'dart:math' as math;

import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/statistics_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/duration_text.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/modules_scope.dart';
import 'package:bookserver/ui/month_bars.dart';
import 'package:bookserver/ui/reading_goals.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A year as the server answered it: a part is null while its module is off.
typedef _Year = ({
  int year,
  List<Goal>? goals,
  BookStatistics? books,
  MusicStatistics? music,
});

/// The signed-in user's reading goals, and their own statistics, a year at a time: books finished, series completed,
/// streaks, and the time spent reading, with audio books and with music.
class StatisticsScreen extends StatefulWidget {
  const StatisticsScreen({
    super.key,
    required this.session,
    this.now = DateTime.now,
  });

  final SessionController session;
  final DateTime Function() now;

  @override
  State<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends State<StatisticsScreen> {
  late final _thisYear = widget.now().year;

  /// The year asked for; the one on screen stays until its answer is in.
  late final _year = ValueNotifier(_thisYear);

  /// Counts the goals set and removed: each asks the server again.
  final _goalChanges = ValueNotifier(0);
  late final _reloadOn = Listenable.merge([_year, _goalChanges]);

  @override
  void dispose() {
    _year.dispose();
    _goalChanges.dispose();
    super.dispose();
  }

  Future<List<_Year>> _load() async {
    final modules = ModulesScope.read(context);
    final year = _year.value;
    final offset = widget.now().timeZoneOffset.inMinutes;
    final booksOn = modules.isOn('books');
    return widget.session.authorized((api, token) async {
      final statistics = StatisticsApi(api);
      return [
        (
          year: year,
          goals: booksOn
              ? await statistics.goals(token, utcOffset: offset)
              : null,
          books: booksOn
              ? await statistics.books(token, year, utcOffset: offset)
              : null,
          music: modules.isOn('music')
              ? await statistics.music(token, year)
              : null,
        ),
      ];
    });
  }

  Future<void> _changeGoal(
    Future<void> Function(StatisticsApi statistics, String token) change,
  ) async {
    await widget.session.authorized(
      (api, token) => change(StatisticsApi(api), token),
    );
    if (mounted) {
      _goalChanges.value++;
    }
  }

  @override
  Widget build(BuildContext context) => ListScreen<_Year>(
    title: context.t('statistics.title'),
    emptyKey: 'statistics.empty',
    reloadKey: 'statistics.reload',
    reloadOn: _reloadOn,
    load: _load,
    builder: (context, years) => _content(context, years.single),
  );

  Widget _content(BuildContext context, _Year shown) {
    final (:year, :goals, :books, :music) = shown;
    final firstYear = [
      _thisYear,
      ?books?.firstYear,
      ?music?.firstYear,
    ].reduce(math.min);
    String time(int seconds) => lengthText(context, Duration(seconds: seconds));
    String days(int count) => context.plural('statistics.days', count);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(Spacing.medium),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: Widths.reading),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.large,
            children: [
              if (goals != null)
                ReadingGoals(
                  goals: goals,
                  set: (period, kind, target) => _changeGoal(
                    (statistics, token) =>
                        statistics.setGoal(token, period, kind, target),
                  ),
                  remove: (period) => _changeGoal(
                    (statistics, token) => statistics.removeGoal(token, period),
                  ),
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left),
                    tooltip: context.t('statistics.year_before'),
                    onPressed: year > firstYear
                        ? () => _year.value = year - 1
                        : null,
                  ),
                  Text(
                    '$year',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right),
                    tooltip: context.t('statistics.year_after'),
                    onPressed: year < _thisYear
                        ? () => _year.value = year + 1
                        : null,
                  ),
                ],
              ),
              if (books == null && music == null)
                Text(context.t('statistics.empty')),
              if (books != null) ...[
                MonthBars(
                  title: context.t('statistics.books_finished'),
                  year: year,
                  values: books.booksFinished,
                  text: (count) => '$count',
                ),
                Wrap(
                  spacing: Spacing.large,
                  runSpacing: Spacing.medium,
                  children: [
                    _Figure(
                      context.t('statistics.series_completed'),
                      '${books.seriesCompleted}',
                    ),
                    _Figure(
                      context.t('statistics.current_streak'),
                      days(books.currentStreak),
                    ),
                    _Figure(
                      context.t('statistics.longest_streak'),
                      days(books.longestStreak),
                    ),
                  ],
                ),
                MonthBars(
                  title: context.t('statistics.reading_time'),
                  year: year,
                  values: books.readingSeconds,
                  text: time,
                ),
                MonthBars(
                  title: context.t('statistics.audiobook_time'),
                  year: year,
                  values: books.listeningSeconds,
                  text: time,
                ),
              ],
              if (music != null)
                MonthBars(
                  title: context.t('statistics.music_time'),
                  year: year,
                  values: music.listeningSeconds,
                  text: time,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A number under what it counts.
class _Figure extends StatelessWidget {
  const _Figure(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final texts = Theme.of(context).textTheme;
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: texts.titleSmall),
          Text(value, style: texts.headlineSmall),
        ],
      ),
    );
  }
}
