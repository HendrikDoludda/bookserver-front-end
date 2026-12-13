import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'fake_server.dart';
import 'media_fixtures.dart';

/// Where the Jellyfin server [MediaSignInServer] stands in for answers.
final jellyfinAddress = Uri.parse('https://jellyfin.example.net:8920');

/// Where its Emby server answers.
final embyAddress = Uri.parse('https://emby.example.net:8920');

/// Stands in for what the media servers' sign-ins ask, from the recorded answers: a Jellyfin server
/// at [jellyfinAddress] and an Emby server at [embyAddress], each taking [password] for any
/// username, and plex.tv, whose code someone enters after [checksBeforeEntered] checks. Keeps
/// every request it got.
class MediaSignInServer {
  MediaSignInServer();

  /// The password both servers take.
  var password = 'secret';

  /// How many checks of a plex.tv code answer that nobody entered it yet.
  var checksBeforeEntered = 0;

  /// Whether plex.tv answers a check of its code as gone.
  var codeExpired = false;

  /// The servers plex.tv lists for the account.
  List<Object?> plexServers = mediaFixture('plex_tv', 'resources')! as List;

  /// Holds plex.tv's answer to a new code until completed, when set.
  Completer<void>? holdCode;

  late final _fake = FakeServer(_answer);

  http.Client get client => _fake.client;

  List<http.Request> get requests => _fake.requests;

  /// The plex.tv sign-ins the app ended, as the tokens it sent.
  List<String?> get plexSignOuts => [
    for (final request in requests)
      if (request.method == 'DELETE' &&
          request.url.path == '/api/v2/users/signout')
        request.headers['x-plex-token'],
  ];

  var _checks = 0;

  Future<http.Response> _answer(http.Request request) async {
    final path = request.url.path;
    switch ((request.url.host, request.method, path)) {
      case ('plex.tv', 'POST', '/api/v2/pins'):
        _checks = 0;
        await holdCode?.future;
        return jsonAnswer(mediaFixture('plex_tv', 'pin'), 201);
      case ('plex.tv', 'GET', _) when path.startsWith('/api/v2/pins/'):
        if (codeExpired) {
          return jsonAnswer({'errors': []}, 404);
        }
        return jsonAnswer(
          mediaFixture(
            'plex_tv',
            _checks++ < checksBeforeEntered ? 'pin' : 'pin_claimed',
          ),
        );
      case ('plex.tv', 'DELETE', '/api/v2/users/signout'):
        return http.Response('', 204);
      case ('clients.plex.tv', 'GET', '/api/v2/resources'):
        return jsonAnswer(plexServers);
      case (final host, _, _) when host == jellyfinAddress.host:
        return _mediaBrowser('jellyfin', '', request);
      case (final host, _, _) when host == embyAddress.host:
        return _mediaBrowser('emby', '/emby', request);
    }
    return http.Response('', 404);
  }

  http.Response _mediaBrowser(
    String server,
    String prefix,
    http.Request request,
  ) {
    final path = request.url.path;
    if (request.method == 'GET' && path == '/System/Info/Public') {
      return jsonAnswer(mediaFixture(server, 'system_info_public'));
    }
    if (request.method == 'POST' &&
        path == '$prefix/Users/AuthenticateByName') {
      final body = jsonDecode(request.body) as Map<String, Object?>;
      return body['Pw'] == password
          ? jsonAnswer(mediaFixture(server, 'authenticate'))
          : http.Response('', 401);
    }
    return http.Response('', 404);
  }
}
