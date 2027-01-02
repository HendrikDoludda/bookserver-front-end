import 'package:flutter/foundation.dart' show immutable;

/// The users' own scores for a series, a movie or a show: the signed-in user's, and every user's
/// averaged.
@immutable
class Scores {
  const Scores({this.mine, this.average, this.count = 0});

  /// 1 to 10; null until the signed-in user gives one.
  final int? mine;

  /// To one decimal; null while nobody gave a score.
  final double? average;

  /// How many users gave a score.
  final int count;
}

/// The scores as a title's own answer and a change to the signed-in user's score carry them; a
/// [FormatException] for anything else.
Scores scoresFrom(Object? json) => switch (json) {
  {'score_count': int count} => Scores(
    mine: switch (json) {
      {'my_score': int mine} => mine,
      _ => null,
    },
    // JSON doesn't tell 8.0 from 8.
    average: switch (json) {
      {'average_score': num average} => average.toDouble(),
      _ => null,
    },
    count: count,
  ),
  _ => throw const FormatException('Not the scores of a title.'),
};
