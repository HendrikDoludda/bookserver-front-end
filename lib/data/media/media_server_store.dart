import 'dart:convert';

import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/session_store.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The account's media servers as the device keeps them: whose they are — the book server's origin
/// and the account's id there — whether the book server named that account for the session that's
/// open, and one record per media server.
@immutable
class StoredMediaServers {
  const StoredMediaServers({
    required this.server,
    required this.userId,
    required this.confirmed,
    required this.records,
  });

  factory StoredMediaServers.fromJson(Object? json) {
    if (json case {
      'server': String server,
      'user_id': int userId,
      'confirmed': bool confirmed,
      'records': List<Object?> records,
    }) {
      final origin = Uri.tryParse(server);
      if (origin != null && origin.host.isNotEmpty) {
        return StoredMediaServers(
          server: origin,
          userId: userId,
          confirmed: confirmed,
          records: List.unmodifiable(records.map(MediaServerRecord.fromJson)),
        );
      }
    }
    throw const FormatException('Not stored media servers.');
  }

  final Uri server;
  final int userId;

  /// Whether the book server named [userId] for the session that's open: a start the server
  /// doesn't answer shows the records only then.
  final bool confirmed;

  final List<MediaServerRecord> records;

  StoredMediaServers copyWith({
    bool? confirmed,
    List<MediaServerRecord>? records,
  }) => StoredMediaServers(
    server: server,
    userId: userId,
    confirmed: confirmed ?? this.confirmed,
    records: records == null ? this.records : List.unmodifiable(records),
  );

  Map<String, Object?> toJson() => {
    'server': server.toString(),
    'user_id': userId,
    'confirmed': confirmed,
    'records': [for (final record in records) record.toJson()],
  };
}

/// Where the app keeps the account's [StoredMediaServers] between launches.
abstract interface class MediaServerStore {
  Future<StoredMediaServers?> read();

  Future<void> write(StoredMediaServers servers);

  Future<void> delete();
}

/// Keeps the media servers in the platform's secure storage, as one item: on macOS each item asks
/// for the keychain once after every new build of the app.
class SecureMediaServerStore implements MediaServerStore {
  SecureMediaServerStore([FlutterSecureStorage? storage])
    : _storage = storage ?? SecureSessionStore.platformStorage;

  static const _key = 'media_servers';

  final FlutterSecureStorage _storage;

  /// The stored media servers; an unreadable item is deleted and counts as none.
  @override
  Future<StoredMediaServers?> read() async {
    try {
      final text = await _storage.read(key: _key);
      return text == null
          ? null
          : StoredMediaServers.fromJson(jsonDecode(text));
    } on FormatException {
      await delete();
    } on PlatformException {
      await delete();
    }
    return null;
  }

  @override
  Future<void> write(StoredMediaServers servers) async {
    try {
      await _storage.write(key: _key, value: jsonEncode(servers.toJson()));
    } on PlatformException catch (error) {
      // The running app keeps them in memory; only the next launch goes without them.
      debugPrint('Secure storage refused the media servers: ${error.code}');
    }
  }

  @override
  Future<void> delete() async {
    try {
      await _storage.delete(key: _key);
    } on PlatformException {
      // Whatever is left gets overwritten by the next write.
    }
  }
}
