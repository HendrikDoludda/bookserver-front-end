import 'package:bookserver/data/scores.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The users' own scores for a title: the signed-in user's as a button that changes it — or gives
/// one — and beside it every user's averaged with how many scored, once anyone has. The online
/// source's score shows apart, among the details.
///
/// A choice goes through [save], which takes null for a score taken off and answers the scores the
/// server then has; [onSaved] gets them, also when the line is gone by then. A change that fails
/// says so and leaves the score as it was.
class ScoresLine extends StatefulWidget {
  const ScoresLine({
    super.key,
    required this.scores,
    required this.save,
    required this.onSaved,
  });

  final Scores scores;
  final Future<Scores> Function(int? score) save;
  final ValueChanged<Scores> onSaved;

  @override
  State<ScoresLine> createState() => _ScoresLineState();
}

class _ScoresLineState extends State<ScoresLine> {
  var _saving = false;

  Future<void> _change() async {
    final ScoresLine(:scores, :save, :onSaved) = widget;
    final choice = await _chooseScore(context, current: scores.mine);
    if (choice == null || choice.score == scores.mine || !mounted) {
      return;
    }
    // Taken before the wait: the screen may be gone by the time the change fails.
    final messenger = ScaffoldMessenger.of(context);
    final notSaved = context.t('browse.my_score_not_saved');
    setState(() => _saving = true);
    try {
      onSaved(await save(choice.score));
    } on Exception {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(notSaved)));
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scores = widget.scores;
    final mine = scores.mine;
    return Wrap(
      spacing: Spacing.medium,
      runSpacing: Spacing.small,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OutlinedButton.icon(
          onPressed: _saving ? null : _change,
          icon: Icon(mine == null ? Icons.star_border : Icons.star),
          label: Text(
            mine == null
                ? context.t('browse.my_score_add')
                : context.t('browse.my_score', {'score': context.number(mine)}),
          ),
        ),
        if (scores.average case final average?)
          Text(
            '${context.t('browse.average_score', {'average': context.number(average)})} · ${context.plural('browse.score_count', scores.count)}',
          ),
      ],
    );
  }
}

/// Offers the scores 1 to 10, [current] chosen, and Remove when there is one: a record holds the
/// score picked, or null for Remove; the answer is null when the user picked nothing.
Future<({int? score})?> _chooseScore(
  BuildContext context, {
  required int? current,
}) => showDialog<({int? score})>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(context.t('browse.my_score_choose')),
    content: Wrap(
      spacing: Spacing.small,
      runSpacing: Spacing.small,
      children: [
        for (var score = 1; score <= 10; score++)
          ChoiceChip(
            label: Text(context.number(score)),
            selected: score == current,
            onSelected: (_) => Navigator.pop(context, (score: score)),
          ),
      ],
    ),
    actions: [
      if (current != null)
        TextButton(
          onPressed: () => Navigator.pop(context, (score: null)),
          child: Text(context.t('browse.my_score_remove')),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.t('manage.cancel')),
      ),
    ],
  ),
);
