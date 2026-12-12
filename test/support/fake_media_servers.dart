import 'package:bookserver/data/media/media_server.dart';

/// Stands in for the media servers' adapters: keeps the token of each sign-out asked for, in the
/// order asked, and answers it as [answerSignOut] does — at once without it.
class FakeMediaServers {
  FakeMediaServers({this.answerSignOut});

  final Future<void> Function(MediaServerRecord record)? answerSignOut;

  /// The tokens whose sessions the app asked to end, in the order asked.
  final signedOut = <String?>[];

  MediaServer connect(MediaServerRecord record) =>
      _FakeMediaServer(this, record);
}

class _FakeMediaServer implements MediaServer {
  _FakeMediaServer(this._servers, this._record);

  final FakeMediaServers _servers;
  final MediaServerRecord _record;

  @override
  Future<void> signOut() async {
    _servers.signedOut.add(_record.token);
    await _servers.answerSignOut?.call(_record);
  }
}

/// A record of [kind] named [name], signed in with [token] — signed out without one.
MediaServerRecord mediaRecord(
  String id, {
  MediaServerKind kind = MediaServerKind.jellyfin,
  String name = 'Living room',
  String? token = 'token-1',
}) => MediaServerRecord(
  id: id,
  kind: kind,
  name: name,
  serverId: 'server-$id',
  addresses: [Uri.parse('https://media-$id.example.net')],
  deviceId: 'device-$id',
  userId: kind == MediaServerKind.plex ? null : 'user-$id',
  token: token,
);
