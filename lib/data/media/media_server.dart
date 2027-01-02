import 'dart:math';

import 'package:bookserver/data/media/media_items.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// The kinds of media server the app plays from.
enum MediaServerKind { plex, jellyfin, emby }

/// A server the media screens show: one the account added ([MediaServerRecord]), or the book
/// server itself ([BookServerEntry]).
sealed class MediaServerEntry {
  /// The app's own id for it.
  String get id;

  /// The name it is shown by.
  String get name;

  /// What a watch room names it by, so that every member's app finds the same server.
  String get serverId;

  /// Whether the app holds a sign-in for it.
  bool get signedIn;
}

/// The book server as a media server: it has its own movies and shows, and the app's session is
/// its sign-in. It is never stored, and no one adds or removes it.
@immutable
class BookServerEntry implements MediaServerEntry {
  const BookServerEntry(this.server);

  /// The book server's origin.
  final Uri server;

  @override
  String get id => 'bookserver:${server.origin}';

  @override
  String get name => server.authority;

  // Fixed: a room lives on the book server itself, so its members all mean the same one, by
  // whatever address each of them reaches it.
  @override
  String get serverId => 'bookserver';

  @override
  bool get signedIn => true;

  @override
  bool operator ==(Object other) =>
      other is BookServerEntry && other.server == server;

  @override
  int get hashCode => server.hashCode;
}

/// A media server the signed-in account added on this device: where it answers, who it is, and the
/// sign-in the app keeps for it. A record without a [token] is signed out; it stays until it is
/// signed in again or removed.
@immutable
class MediaServerRecord implements MediaServerEntry {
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
  @override
  final String id;

  final MediaServerKind kind;

  /// The name the server gives itself.
  @override
  final String name;

  /// The server's own id — Jellyfin's and Emby's `Id`, Plex's `machineIdentifier` — which an
  /// address has to answer with before a token goes there.
  @override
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

  /// Whether the record holds a sign-in.
  @override
  bool get signedIn => token != null;

  /// The record under the id [id].
  MediaServerRecord withId(String id) => MediaServerRecord(
    id: id,
    kind: kind,
    name: name,
    serverId: serverId,
    addresses: addresses,
    deviceId: deviceId,
    userId: userId,
    token: token,
    accountToken: accountToken,
  );

  /// The record kept without its sign-in.
  MediaServerRecord signedOut() => MediaServerRecord(
    id: id,
    kind: kind,
    name: name,
    serverId: serverId,
    addresses: addresses,
    deviceId: deviceId,
    userId: userId,
  );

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

// A Home row's worth: an item further back than this is one nobody picks up again from Home.
const continueWatchingLimit = 20;

/// A media server, as the adapter for its kind talks to it with its record's sign-in.
///
/// Every call throws `ConnectionException` when the server doesn't answer, [MediaServerSignedOut]
/// when it no longer takes the sign-in, and `FormatException` for an answer it can't read.
abstract interface class MediaServer {
  /// Whether it can convert an item's file for the player: to a lower quality, or for a device
  /// that doesn't play it. [Playback.converts] says it for the one item, where the server does.
  bool get converts;

  /// Whether it can list a library by its items' ratings.
  bool get hasRatings;

  /// Whether its users give movies and shows scores of their own, and it can list a library by the
  /// signed-in user's.
  bool get hasScores;

  /// The libraries of movies and of shows, in the server's order.
  Future<List<MediaLibrary>> libraries();

  /// A library's movies or shows as [listing] orders and keeps them; by name at first.
  Future<List<MediaItem>> items(
    MediaLibrary library, {
    MediaListing listing = const MediaListing(),
  });

  /// What [items] can filter a library's movies or shows by, the genres by name.
  Future<MediaFilterValues> filterValues(MediaLibrary library);

  /// The collections of a library's movies or of its shows, in the server's order; none from
  /// Jellyfin and Emby, whose collections the app doesn't list.
  Future<List<MediaCollection>> collections(MediaLibrary library);

  /// A collection's movies and shows, in the collection's own order.
  Future<List<MediaItem>> collectionItems(MediaCollection collection);

  /// A show's seasons, in order.
  Future<List<MediaItem>> seasons(MediaItem show);

  /// A season's episodes, in order.
  Future<List<MediaItem>> episodes(MediaItem season);

  /// All of a show's episodes, season by season, in the server's order.
  Future<List<MediaItem>> allEpisodes(MediaItem show);

  /// The episode of [show] the user watches next — the one they stopped in, else the one after the
  /// last they watched — with their place in it; null when the server names none, as Emby does
  /// for a show not started.
  Future<MediaItem?> nextUp(MediaItem show);

  /// What the user stopped in and what they watch next, for Home's Continue watching, each with
  /// their place: Jellyfin's and Emby's Resume then Next up, an item in both once; Plex's On
  /// deck. At most [continueWatchingLimit] of each.
  Future<List<MediaItem>> continueWatching();

  /// Marks [item] watched to the end, or not watched at all; a show or a season, every episode of
  /// it.
  Future<void> setPlayed(MediaItem item, {required bool played});

  /// A movie's, a show's or an episode's details, with the user's place as the server holds it
  /// now; only a movie or an episode has parts to skip.
  Future<MediaDetails> details(MediaItem item);

  /// A new session playing [item]: its file as it is when the player plays it and it fits under
  /// [maxBitrate] bits a second — any bitrate when null — else a stream the server converts.
  /// [audioIndex] and [subtitleIndex] ask for a track by the server's number, which a stream then
  /// carries — of the version [sourceId], the one an earlier session played, since the numbers are
  /// its own; without them it has the server's choice and no subtitle in the picture. [start] is
  /// where the player opens it. [convert] asks for a picture that is easy to decode, whatever the
  /// player plays: converted, within [convertedWidth] and [convertedBitrate]. Throws
  /// [MediaServerRefusedPlayback] when the server won't play it for the app, or not convert it.
  Future<Playback> playback(
    MediaItem item, {
    int? maxBitrate,
    int? audioIndex,
    int? subtitleIndex,
    String? sourceId,
    Duration start = Duration.zero,
    bool convert = false,
  });

  /// Tells the server that [playback] reached [position], with [event].
  Future<void> report(
    Playback playback,
    PlaybackEvent event,
    Duration position,
  );

  /// Ends the server's conversion for [playback].
  Future<void> stopTranscode(Playback playback);

  /// Opens [path] of [playback] — its stream, or a file beside it such as a subtitle — as the
  /// player asks for it: a GET or a HEAD, for the [range] of bytes it wants. The answer comes back
  /// as soon as it starts, its body still on its way, whatever its status but a redirect;
  /// completing [abort] drops it.
  Future<http.StreamedResponse> fetch(
    Playback playback,
    String method,
    String path, {
    String? range,
    Future<void>? abort,
  });

  /// The picture at [path] — as a library or an item names it — at least [width] pixels wide
  /// where the server has it that large.
  Future<Uint8List> image(String path, {required int width});

  /// Ends the record's session on the server.
  Future<void> signOut();
}

/// How the app names itself to media servers, which show it among their sessions and devices.
@immutable
class MediaClient {
  const MediaClient({required this.deviceName, required this.platform});

  static const name = 'Bookserver';
  static const version = '1.0.0';

  /// The device's own name, as its user gave it.
  final String deviceName;

  /// The operating system, as `Platform.operatingSystem` names it.
  final String platform;
}

/// The media server refused the username or the password.
class MediaServerCredentialsRefused implements Exception {
  const MediaServerCredentialsRefused();

  @override
  String toString() => 'MediaServerCredentialsRefused()';
}

/// The media server no longer takes the record's sign-in.
class MediaServerSignedOut implements Exception {
  const MediaServerSignedOut();

  @override
  String toString() => 'MediaServerSignedOut()';
}

/// What answers at the address isn't the media server asked for: another kind, another server,
/// or none at all.
class NotThatMediaServer implements Exception {
  const NotThatMediaServer();

  @override
  String toString() => 'NotThatMediaServer()';
}

/// The media server is older than the oldest version the app plays from.
class MediaServerTooOld implements Exception {
  const MediaServerTooOld(this.version);

  final String version;

  @override
  String toString() => 'MediaServerTooOld($version)';
}

/// The media server won't play the item for the app.
class MediaServerRefusedPlayback implements Exception {
  const MediaServerRefusedPlayback(this.reason);

  /// The server's own word for why, such as `NotAllowed`, when it gave one.
  final String? reason;

  @override
  String toString() => 'MediaServerRefusedPlayback($reason)';
}

final _random = Random.secure();

/// A new random id: 16 bytes as hex, as the app's own record ids and the device ids it signs in
/// to a media server with are.
String newMediaId() => [
  for (var i = 0; i < 16; i++)
    _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
].join();

bool _isOrigin(Uri? address) =>
    address != null &&
    (address.scheme == 'https' || address.scheme == 'http') &&
    address.host.isNotEmpty &&
    !address.hasQuery &&
    !address.hasFragment &&
    address.userInfo.isEmpty &&
    (address.path.isEmpty || address.path == '/');
