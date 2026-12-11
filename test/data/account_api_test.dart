import 'dart:convert';

import 'package:bookserver/data/account_api.dart';
import 'package:bookserver/data/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/fake_server.dart';

void main() {
  final origin = Uri.parse('https://books.example.ts.net');
  AccountApi apiFor(FakeServer server) =>
      AccountApi(ApiClient(server.client, origin));

  Map<String, Object?> account(String role) => {
    'id': 1,
    'username': 'alice',
    'email': 'alice@example.com',
    'email_verified': true,
    'role': role,
    'created_at': 1700000000,
    'last_login': null,
  };

  test('reads the account with its session, and an admin as one', () async {
    final server = FakeServer((_) async => jsonAnswer(account('admin')));

    final answer = await apiFor(server).account('session-1');

    expect(answer.id, 1);
    expect(answer.username, 'alice');
    expect(answer.email, 'alice@example.com');
    expect(answer.isAdmin, isTrue);
    final request = server.requests.single;
    expect(request.method, 'GET');
    expect(request.url.path, '/api/v1/account');
    expect(request.headers['authorization'], 'Bearer session-1');
  });

  test('any other role, an unknown one included, is no admin', () async {
    for (final role in ['member', 'owner']) {
      final server = FakeServer((_) async => jsonAnswer(account(role)));

      expect((await apiFor(server).account('session-1')).isAdmin, isFalse);
    }
  });

  test(
    'refuses an answer without an id, a username, an email or a role',
    () async {
      for (final answer in <Object?>[
        {'id': 1, 'username': 'alice', 'role': 'admin'},
        {'id': 1, 'username': 'alice', 'email': null, 'role': 'admin'},
        <String, Object?>{'username': 'alice'},
        <String, Object?>{'role': 'admin'},
        {'username': 'alice', 'role': 1},
        {'username': 'alice', 'role': 'admin'},
        {'id': '1', 'username': 'alice', 'role': 'admin'},
        ['admin'],
      ]) {
        final server = FakeServer((_) async => jsonAnswer(answer));
        await expectLater(
          apiFor(server).account('session-1'),
          throwsFormatException,
          reason: '$answer',
        );
      }
    },
  );

  /// The body of the one request [server] got, once its method, path and session are checked.
  Future<Object?> sentBody(
    FakeServer server,
    String method,
    String path,
  ) async {
    final request = server.requests.single;
    expect(request.method, method);
    expect(request.url.path, path);
    expect(request.headers['authorization'], 'Bearer session-1');
    return jsonDecode(request.body);
  }

  test(
    'a password change sends the current password and the new one twice',
    () async {
      final server = FakeServer((_) async => http.Response('', 204));

      await apiFor(server).changePassword(
        'session-1',
        currentPassword: 'correct horse battery',
        newPassword: 'battery staple horse',
        newPasswordRepeat: 'battery staple horse',
      );

      expect(await sentBody(server, 'PUT', '/api/v1/account/password'), {
        'current_password': 'correct horse battery',
        'new_password': 'battery staple horse',
        'new_password_repeat': 'battery staple horse',
      });
    },
  );

  test('a rename sends the new name', () async {
    final server = FakeServer((_) async => http.Response('', 204));

    await apiFor(server).changeUsername('session-1', 'alicia');

    expect(await sentBody(server, 'PUT', '/api/v1/account/username'), {
      'new_username': 'alicia',
    });
  });

  test(
    'an email change tells a code sent from a change made at once',
    () async {
      for (final (status, expected) in [
        (202, EmailChangeAnswer.codeSent),
        (204, EmailChangeAnswer.changed),
      ]) {
        final server = FakeServer((_) async => http.Response('', status));

        final answer = await apiFor(server).changeEmail(
          'session-1',
          newEmail: 'alice.new@example.com',
          password: 'correct horse battery',
        );

        expect(answer, expected, reason: '$status');
        expect(await sentBody(server, 'PUT', '/api/v1/account/email'), {
          'new_email': 'alice.new@example.com',
          'password': 'correct horse battery',
        });
      }
    },
  );

  test('any other success to an email change is a FormatException', () async {
    final server = FakeServer((_) async => jsonAnswer({'ok': true}));

    await expectLater(
      apiFor(server).changeEmail(
        'session-1',
        newEmail: 'alice.new@example.com',
        password: 'correct horse battery',
      ),
      throwsFormatException,
    );
  });

  test('a confirm sends the code', () async {
    final server = FakeServer((_) async => http.Response('', 204));

    await apiFor(server).confirmEmailChange('session-1', 'ABCD2345');

    expect(await sentBody(server, 'POST', '/api/v1/account/email/confirm'), {
      'code': 'ABCD2345',
    });
  });

  test('a refused change throws its key', () async {
    for (final (call, key) in <(Future<void> Function(AccountApi), String)>[
      (
        (api) => api.changePassword(
          'session-1',
          currentPassword: 'wrong',
          newPassword: 'battery staple horse',
          newPasswordRepeat: 'battery staple horse',
        ),
        'incorrect_password',
      ),
      ((api) => api.changeUsername('session-1', 'bob'), 'username_taken'),
      (
        (api) => api.changeEmail(
          'session-1',
          newEmail: 'bob@example.com',
          password: 'correct horse battery',
        ),
        'email_taken',
      ),
      (
        (api) => api.confirmEmailChange('session-1', 'WRONG234'),
        'invalid_or_expired_code',
      ),
    ]) {
      final server = FakeServer(
        (_) async =>
            jsonAnswer({'error': key}, key.endsWith('taken') ? 409 : 400),
      );
      await expectLater(
        call(apiFor(server)),
        throwsA(isA<ApiException>().having((e) => e.key, 'key', key)),
      );
    }
  });

  group('sessions', () {
    Map<String, Object?> sessionJson({int id = 7, bool current = false}) => {
      'id': id,
      'device_name': 'MacBook',
      'platform': 'macos',
      'created_at': 1700000000,
      'last_used_at': 1800000000,
      'current': current,
    };

    test('reads each device with the session, in the order sent', () async {
      final server = FakeServer(
        (_) async =>
            jsonAnswer([sessionJson(id: 9), sessionJson(current: true)]),
      );

      final sessions = await apiFor(server).sessions('session-1');

      final [other, mine] = sessions;
      expect(other.id, 9);
      expect(other.deviceName, 'MacBook');
      expect(other.platform, 'macos');
      expect(other.signedIn, DateTime.utc(2023, 11, 14, 22, 13, 20));
      expect(other.lastUsed, DateTime.utc(2027, 1, 15, 8));
      expect(other.current, isFalse);
      expect(mine.id, 7);
      expect(mine.current, isTrue);
      final request = server.requests.single;
      expect(request.method, 'GET');
      expect(request.url.path, '/api/v1/account/sessions');
      expect(request.headers['authorization'], 'Bearer session-1');
    });

    test('an answer that is not a list of sessions is refused', () async {
      for (final answer in <Object?>[
        {'sessions': []},
        [
          {...sessionJson()}..remove('current'),
        ],
        [
          {...sessionJson(), 'last_used_at': '2026-12-06'},
        ],
        [7],
      ]) {
        final server = FakeServer((_) async => jsonAnswer(answer));

        await expectLater(
          apiFor(server).sessions('session-1'),
          throwsFormatException,
          reason: jsonEncode(answer),
        );
      }
    });

    test(
      'endSession sends the session\'s DELETE and takes the empty answer',
      () async {
        final server = FakeServer((_) async => http.Response('', 204));

        await apiFor(server).endSession('session-1', 9);

        final request = server.requests.single;
        expect(request.method, 'DELETE');
        expect(request.url.path, '/api/v1/account/sessions/9');
        expect(request.headers['authorization'], 'Bearer session-1');
      },
    );

    test('a session that is gone is refused with not_found', () async {
      final server = FakeServer(
        (_) async => jsonAnswer({'error': 'not_found'}, 404),
      );

      await expectLater(
        apiFor(server).endSession('session-1', 9),
        throwsA(
          isA<ApiException>()
              .having((error) => error.status, 'status', 404)
              .having((error) => error.key, 'key', 'not_found'),
        ),
      );
    });
  });
}
