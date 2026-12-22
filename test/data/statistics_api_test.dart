import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/statistics_api.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_server.dart';

void main() {
  final origin = Uri.parse('https://books.example.ts.net');
  final months = [for (var month = 1; month <= 12; month++) month];
  final books = {
    'year': 2026,
    'first_year': 2025,
    'books_finished': months,
    'series_completed': 2,
    'reading_seconds': months.reversed.toList(),
    'listening_seconds': months,
    'current_streak': 3,
    'longest_streak': 9,
  };

  test('both years are read, asked for with the session', () async {
    final server = FakeServer(
      (request) async => jsonAnswer(
        request.url.path == '/api/v1/music/statistics'
            ? {'year': 2026, 'first_year': null, 'listening_seconds': months}
            : books,
      ),
    );
    final api = StatisticsApi(ApiClient(server.client, origin));

    final read = await api.books('session-1', 2026, utcOffset: -300);
    final heard = await api.music('session-1', 2026);

    expect(read.firstYear, 2025);
    expect(read.booksFinished, months);
    expect(read.seriesCompleted, 2);
    expect(read.readingSeconds.first, 12);
    expect(read.listeningSeconds, months);
    expect((read.currentStreak, read.longestStreak), (3, 9));
    expect(heard.firstYear, isNull);
    expect(heard.listeningSeconds, months);
    expect(
      [for (final request in server.requests) '${request.url}'],
      [
        '$origin/api/v1/account/statistics?year=2026&utc_offset=-300',
        '$origin/api/v1/music/statistics?year=2026',
      ],
    );
    expect(server.requests.first.headers['authorization'], 'Bearer session-1');
  });

  test('an answer without a number for each month is refused', () async {
    for (final broken in <Object?>[
      <Object?>[],
      {...books, 'books_finished': months.sublist(1)},
      {
        ...books,
        'reading_seconds': [...months.sublist(1), 'x'],
      },
      {...books}..remove('longest_streak'),
    ]) {
      final server = FakeServer((_) async => jsonAnswer(broken));
      await expectLater(
        StatisticsApi(ApiClient(server.client, origin))
            .books('session-1', 2026, utcOffset: 0),
        throwsFormatException,
      );
    }
  });
}
