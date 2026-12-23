import 'dart:convert';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/statistics_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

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

  test('goals are read, set and removed with the session', () async {
    final server = FakeServer(
      (request) async => request.method == 'GET'
          ? jsonAnswer([
              {'period': 'day', 'kind': 'time', 'target': 30, 'done': 45},
              {'period': 'year', 'kind': 'books', 'target': 50, 'done': 0},
            ])
          : http.Response('', 204),
    );
    final api = StatisticsApi(ApiClient(server.client, origin));

    final goals = await api.goals('session-1', utcOffset: 120);
    await api.setGoal('session-1', GoalPeriod.week, GoalKind.time, 90);
    await api.removeGoal('session-1', GoalPeriod.month);

    expect(
      [for (final one in goals) (one.period, one.kind, one.target, one.done)],
      [
        (GoalPeriod.day, GoalKind.time, 30, 45),
        (GoalPeriod.year, GoalKind.books, 50, 0),
      ],
    );
    expect(
      [
        for (final request in server.requests)
          '${request.method} ${request.url}',
      ],
      [
        'GET $origin/api/v1/account/goals?utc_offset=120',
        'PUT $origin/api/v1/account/goals/week',
        'DELETE $origin/api/v1/account/goals/month',
      ],
    );
    expect(jsonDecode(server.requests[1].body), {'kind': 'time', 'target': 90});
    for (final request in server.requests) {
      expect(request.headers['authorization'], 'Bearer session-1');
    }
  });

  test('a goal the app does not know is refused', () async {
    const goal = {'period': 'day', 'kind': 'time', 'target': 30, 'done': 4};
    for (final broken in <Object?>[
      goal,
      [
        {...goal, 'period': 'decade'},
      ],
      [
        {...goal, 'kind': 'pages'},
      ],
      [
        {...goal, 'target': 0},
      ],
      [
        {...goal, 'done': null},
      ],
    ]) {
      final server = FakeServer((_) async => jsonAnswer(broken));
      await expectLater(
        StatisticsApi(ApiClient(server.client, origin))
            .goals('session-1', utcOffset: 0),
        throwsFormatException,
      );
    }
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
