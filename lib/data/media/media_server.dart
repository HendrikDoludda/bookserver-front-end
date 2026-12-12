import 'package:flutter/foundation.dart';

/// The kinds of media server the app plays from.
enum MediaServerKind { plex, jellyfin, emby }

/// A media server the signed-in account added on this device: where it answers, who it is, and the
/// sign-in the app keeps for it. A record without a [token] is signed out; it stays until it is
/// signed in again or removed.
@immutable
class MediaServerRecord {
  const MediaServerRecord({
    required this.id,
    required this.kind,
    required this.name,
    required this.serverId,
    required this.addresses,
    required this.deviceId,
    this.userId,
    this.token,
    this.accountToken,
  });

  factory MediaServerRecord.fromJson(Object? json) {
    if (json case {
      'id': String id,
      'kind': String kind,
      'name': String name,
      'server_id': String serverId,
      'addresses': List<Object?> addresses,
      'device_id': String deviceId,
      'user_id': String? userId,
      'token': String? token,
      'account_token': String? accountToken,
    }) {
      final origins = [
        for (final address in addresses)
          if (address is String) Uri.tryParse(address),
      ];
      final known = MediaServerKind.values.asNameMap()[kind];
      if (id.isNotEmpty &&
          known != null &&
          origins.isNotEmpty &&
          origins.length == addresses.length &&
          origins.every(_isOrigin)) {
        return MediaServerRecord(
          id: id,
          kind: known,
          name: name,
          serverId: serverId,
          addresses: List.unmodifiable(origins.cast<Uri>()),
          deviceId: deviceId,
          userId: userId,
          token: token,
          accountToken: accountToken,
        );
      }
    }
    throw const FormatException('Not a stored media server.');
  }

  /// The app's own id for the record.
  final String id;

  final MediaServerKind kind;

  /// The name the server gives itself.
  final String name;

  /// The server's own id — Jellyfin's and Emby's `Id`, Plex's `machineIdentifier` — which an
  /// address has to answer with before a token goes there.
  final String serverId;

  /// The origins the server answers at, the one in use first.
  final List<Uri> addresses;

  /// The id this device signs in with: a server keeps one session per device id.
  final String deviceId;

  /// The user's id on the server; Plex's records have none.
  final String? userId;

  /// What the server takes as the sign-in; null once signed out.
  final String? token;

  /// A Plex account's own token, which only plex.tv gets; null for the other kinds.
  final String? accountToken;

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'name': name,
    'server_id': serverId,
    'addresses': [for (final address in addresses) address.toString()],
    'device_id': deviceId,
    'user_id': userId,
    'token': token,
    'account_token': accountToken,
  };
}

/// A media server, as the adapter for its kind talks to it.
abstract interface class MediaServer {
  /// Ends the record's session on the server. Throws `ConnectionException` when the server doesn't
  /// answer.
  Future<void> signOut();
}

bool _isOrigin(Uri? address) =>
    address != null &&
    (address.scheme == 'https' || address.scheme == 'http') &&
    address.host.isNotEmpty &&
    !address.hasQuery &&
    !address.hasFragment &&
    address.userInfo.isEmpty &&
    (address.path.isEmpty || address.path == '/');
