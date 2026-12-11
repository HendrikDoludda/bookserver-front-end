import 'package:bookserver/data/auth_api.dart';

/// What the app keeps about its server: the origin, its local address if it has one, the device
/// id the server gave, and the session while one is open. One record, so a session can't outlive
/// or change its server.
class StoredConnection {
  const StoredConnection({
    required this.server,
    this.local,
    this.deviceId,
    this.tokens,
  });

  factory StoredConnection.fromJson(Object? json) {
    if (json case {
      'server': String server,
      'device_id': String? deviceId,
      'tokens': final Object? tokens,
    }) {
      final origin = Uri.tryParse(server);
      // Absent from what the app kept before it had local addresses.
      final local = switch (json['local']) {
        final String local => Uri.tryParse(local),
        _ => null,
      };
      if (origin != null && origin.host.isNotEmpty) {
        return StoredConnection(
          server: origin,
          local: local == null || local.host.isEmpty ? null : local,
          deviceId: deviceId,
          tokens: tokens == null ? null : SessionTokens.fromJson(tokens),
        );
      }
    }
    throw const FormatException('Not a stored connection.');
  }

  /// The server's public origin: every request's URL names it, whichever address it goes to.
  final Uri server;

  /// The server's address on the home network, which the app uses while it answers there.
  final Uri? local;

  final String? deviceId;
  final SessionTokens? tokens;

  StoredConnection withTokens(SessionTokens tokens) => StoredConnection(
    server: server,
    local: local,
    deviceId: tokens.deviceId,
    tokens: tokens,
  );

  StoredConnection withoutTokens() =>
      StoredConnection(server: server, local: local, deviceId: deviceId);

  StoredConnection withLocal(Uri? local) => StoredConnection(
    server: server,
    local: local,
    deviceId: deviceId,
    tokens: tokens,
  );

  Map<String, Object?> toJson() => {
    'server': server.toString(),
    'local': local?.toString(),
    'device_id': deviceId,
    'tokens': tokens?.toJson(),
  };
}
