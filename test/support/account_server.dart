import 'dart:convert';

import 'package:http/http.dart' as http;

import 'fake_server.dart';
import 'screens.dart';

/// The server's account routes as they treat alice, the signed-in user: her password is
/// [password], `bob` and `bob@example.com` belong to another account, and the code mailed for an
/// email change is [code]. Changes stay, so the account answers them afterwards.
class AccountServer {
  static const code = 'ABCD2345';

  var username = 'alice';
  var email = 'alice@example.com';
  var password = 'correct horse battery';
  var role = 'member';

  /// Whether the server sends mail: without it an email change applies at once.
  var mailOn = true;

  /// The address an email change waits to confirm.
  String? pending;

  /// The devices alice is signed in on, as `GET /api/v1/account/sessions` lists them; signing
  /// one out removes it.
  final sessions = <Map<String, Object?>>[
    sessionJson(7, 'MacBook', 'macos', current: true),
  ];

  /// Answers a sign-out in place of the server, when set.
  http.Response? signOutAnswer;

  /// Answers the account's routes; null for any other request.
  http.Response? answer(http.Request request) {
    final body = request.body.isEmpty
        ? const <String, Object?>{}
        : jsonDecode(request.body) as Map<String, Object?>;
    return switch ((request.method, request.url.path)) {
      ('GET', '/api/v1/account') => jsonAnswer({
        'id': 1,
        'username': username,
        'email': email,
        'email_verified': true,
        'role': role,
        'created_at': 1700000000,
        'last_login': null,
      }),
      ('PUT', '/api/v1/account/password') => _changePassword(body),
      ('PUT', '/api/v1/account/username') => _rename(body),
      ('PUT', '/api/v1/account/email') => _changeEmail(body),
      ('POST', '/api/v1/account/email/confirm') => _confirm(body),
      ('GET', '/api/v1/account/sessions') => jsonAnswer(sessions),
      ('DELETE', final path)
          when path.startsWith('/api/v1/account/sessions/') =>
        signOutAnswer ?? _signOut(path.split('/').last),
      _ => null,
    };
  }

  http.Response _signOut(String id) {
    final before = sessions.length;
    sessions.removeWhere((session) => '${session['id']}' == id);
    return sessions.length < before
        ? http.Response('', 204)
        : _refused('not_found', 404);
  }

  /// A book server that answers only the account's routes.
  late final fake = bookServer(
    (request) async => answer(request) ?? notFound(),
  );

  http.Response _changePassword(Map<String, Object?> body) {
    if (body['current_password'] != password) {
      return _refused('incorrect_password');
    }
    if (body['new_password'] != body['new_password_repeat']) {
      return _refused('passwords_do_not_match');
    }
    password = body['new_password']! as String;
    return http.Response('', 204);
  }

  http.Response _rename(Map<String, Object?> body) {
    final name = body['new_username']! as String;
    if (name == 'bob') {
      return _refused('username_taken', 409);
    }
    username = name;
    return http.Response('', 204);
  }

  http.Response _changeEmail(Map<String, Object?> body) {
    if (body['password'] != password) {
      return _refused('incorrect_password');
    }
    final address = body['new_email']! as String;
    if (address == 'bob@example.com') {
      return _refused('email_taken', 409);
    }
    if (!mailOn) {
      email = address;
      return http.Response('', 204);
    }
    pending = address;
    return http.Response('', 202);
  }

  http.Response _confirm(Map<String, Object?> body) {
    final address = pending;
    if (address == null || body['code'] != code) {
      return _refused('invalid_or_expired_code');
    }
    email = address;
    pending = null;
    return http.Response('', 204);
  }

  http.Response _refused(String key, [int status = 400]) =>
      jsonAnswer({'error': key}, status);
}

/// A session as `GET /api/v1/account/sessions` lists it: made Dec 1, 2026 at noon, last used at
/// [lastUsed], else Dec 6, 2026 at 14:05.
Map<String, Object?> sessionJson(
  int id,
  String deviceName,
  String platform, {
  bool current = false,
  DateTime? lastUsed,
}) => {
  'id': id,
  'device_name': deviceName,
  'platform': platform,
  'created_at': DateTime(2026, 12, 1, 12).millisecondsSinceEpoch ~/ 1000,
  'last_used_at':
      (lastUsed ?? DateTime(2026, 12, 6, 14, 5)).millisecondsSinceEpoch ~/ 1000,
  'current': current,
};
