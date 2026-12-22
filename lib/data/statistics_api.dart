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

/// The signed-in user's statistics, and the time they are counted from.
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

  static List<int> _months(List<Object?> json) {
    final months = json.whereType<int>().toList();
    if (json.length != 12 || months.length != 12) {
      throw const FormatException('Not a number per month.');
    }
    return months;
  }
}
