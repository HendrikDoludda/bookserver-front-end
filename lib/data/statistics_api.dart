import 'package:bookserver/data/api_client.dart';

/// A stretch of time spent with a book or a track, as the server takes it: [itemId] is the
/// book's or the track's, [id] the app's own name for the stretch.
class TimeSpent {
  const TimeSpent({
    required this.id,
    required this.itemId,
    required this.startedAt,
    required this.seconds,
    required this.utcOffset,
  });

  final String id;
  final int itemId;

  /// In Unix seconds.
  final int startedAt;
  final int seconds;

  /// How far the device's clock was from UTC, in minutes.
  final int utcOffset;
}

/// The signed-in user's year in books. Each list holds a number per month, January first.
class BookStatistics {
  const BookStatistics({
    required this.firstYear,
    required this.booksFinished,
    required this.seriesCompleted,
    required this.readingSeconds,
    required this.listeningSeconds,
    required this.currentStreak,
    required this.longestStreak,
  });

  /// The first year anything is kept of; null while nothing is.
  final int? firstYear;
  final List<int> booksFinished;
  final int seriesCompleted;
  final List<int> readingSeconds;

  /// Time with audio books.
  final List<int> listeningSeconds;

  /// Days in a row with a book, up to today or yesterday.
  final int currentStreak;
  final int longestStreak;
}

/// The signed-in user's year in music, as [BookStatistics] holds one in books.
class MusicStatistics {
  const MusicStatistics({
    required this.firstYear,
    required this.listeningSeconds,
  });

  final int? firstYear;
  final List<int> listeningSeconds;
}

/// What a goal starts over with; a week starts on Monday. The names are the server's.
enum GoalPeriod { day, week, month, year }

/// What a goal counts: books finished, or minutes spent reading and with audio books. The names
/// are the server's.
enum GoalKind { books, time }

/// The signed-in user's goal for each [period], and how much of [target] the current one has
/// [done]: both in books, or both in minutes.
class Goal {
  const Goal({
    required this.period,
    required this.kind,
    required this.target,
    required this.done,
  });

  final GoalPeriod period;
  final GoalKind kind;
  final int target;
  final int done;
}

/// The signed-in user's statistics and goals, and the time they are counted from.
class StatisticsApi {
  StatisticsApi(this._client);

  /// The most stretches the server takes at once.
  static const mostSessions = 500;

  final ApiClient _client;

  /// Keeps time spent with books; one sent before counts once.
  Future<void> addReading(String sessionToken, List<TimeSpent> sessions) =>
      _add('/api/v1/reading_sessions', 'book_id', sessionToken, sessions);

  /// Keeps time spent with music, as [addReading] does with books.
  Future<void> addListening(String sessionToken, List<TimeSpent> sessions) =>
      _add(
        '/api/v1/music/listening_sessions',
        'track_id',
        sessionToken,
        sessions,
      );

  Future<void> _add(
    String path,
    String itemField,
    String sessionToken,
    List<TimeSpent> sessions,
  ) => _client.postJson(
    path,
    body: {
      'sessions': [
        for (final one in sessions)
          {
            'id': one.id,
            itemField: one.itemId,
            'started_at': one.startedAt,
            'seconds': one.seconds,
            'utc_offset': one.utcOffset,
          },
      ],
    },
    bearer: sessionToken,
  );

  /// The year [year] in books, today being the day it is [utcOffset] minutes from UTC.
  Future<BookStatistics> books(
    String sessionToken,
    int year, {
    required int utcOffset,
  }) async => switch (await _client.getJson(
    '/api/v1/account/statistics?year=$year&utc_offset=$utcOffset',
    bearer: sessionToken,
  )) {
    {
      'first_year': final int? firstYear,
      'books_finished': final List<Object?> booksFinished,
      'series_completed': final int seriesCompleted,
      'reading_seconds': final List<Object?> readingSeconds,
      'listening_seconds': final List<Object?> listeningSeconds,
      'current_streak': final int currentStreak,
      'longest_streak': final int longestStreak,
    } =>
      BookStatistics(
        firstYear: firstYear,
        booksFinished: _months(booksFinished),
        seriesCompleted: seriesCompleted,
        readingSeconds: _months(readingSeconds),
        listeningSeconds: _months(listeningSeconds),
        currentStreak: currentStreak,
        longestStreak: longestStreak,
      ),
    _ => throw const FormatException('Not statistics.'),
  };

  /// The year [year] in music.
  Future<MusicStatistics> music(String sessionToken, int year) async =>
      switch (await _client.getJson(
        '/api/v1/music/statistics?year=$year',
        bearer: sessionToken,
      )) {
        {
          'first_year': final int? firstYear,
          'listening_seconds': final List<Object?> listeningSeconds,
        } =>
          MusicStatistics(
            firstYear: firstYear,
            listeningSeconds: _months(listeningSeconds),
          ),
        _ => throw const FormatException('Not statistics.'),
      };

  /// The user's goals, today being the day it is [utcOffset] minutes from UTC.
  Future<List<Goal>> goals(
    String sessionToken, {
    required int utcOffset,
  }) async => switch (await _client.getJson(
    '/api/v1/account/goals?utc_offset=$utcOffset',
    bearer: sessionToken,
  )) {
    final List<Object?> goals => [for (final goal in goals) _goal(goal)],
    _ => throw const FormatException('Not a list of goals.'),
  };

  /// Sets the goal for [period], replacing the one it had.
  Future<void> setGoal(
    String sessionToken,
    GoalPeriod period,
    GoalKind kind,
    int target,
  ) => _client.putJson(
    '/api/v1/account/goals/${period.name}',
    body: {'kind': kind.name, 'target': target},
    bearer: sessionToken,
  );

  Future<void> removeGoal(String sessionToken, GoalPeriod period) => _client
      .deleteJson('/api/v1/account/goals/${period.name}', bearer: sessionToken);

  static Goal _goal(Object? json) {
    if (json
        case {
          'period': final String period,
          'kind': final String kind,
          'target': final int target,
          'done': final int done,
        }
        when target > 0) {
      final known = GoalPeriod.values.asNameMap()[period];
      final counted = GoalKind.values.asNameMap()[kind];
      if (known != null && counted != null) {
        return Goal(period: known, kind: counted, target: target, done: done);
      }
    }
    throw const FormatException('Not a goal.');
  }

  static List<int> _months(List<Object?> json) {
    final months = json.whereType<int>().toList();
    if (json.length != 12 || months.length != 12) {
      throw const FormatException('Not a number per month.');
    }
    return months;
  }
}
