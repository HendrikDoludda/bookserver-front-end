import 'dart:async';
import 'dart:convert';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:flutter/foundation.dart';

/// What a watch room plays: a movie or an episode on the room's media server, by that server's own
/// id.
@immutable
class RoomItem {
  const RoomItem({
    required this.id,
    required this.kind,
    required this.title,
    this.showTitle,
  });

  RoomItem.of(MediaItem item)
    : id = item.id,
      kind = item.kind,
      title = item.title,
      showTitle = item.showTitle;

  final String id;

  /// A movie or an episode.
  final MediaItemKind kind;
  final String title;
  final String? showTitle;

  /// The item as its server is asked for its details.
  MediaItem get asMediaItem =>
      MediaItem(id: id, kind: kind, title: title, showTitle: showTitle);

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'title': title,
    'show_title': showTitle,
  };

  static RoomItem fromJson(Object? json) => switch (json) {
    {
      'id': final String id,
      'kind': final String kind,
      'title': final String title,
      'show_title': final String? showTitle,
    }
        when kind == 'movie' || kind == 'episode' =>
      RoomItem(
        id: id,
        kind: MediaItemKind.values.byName(kind),
        title: title,
        showTitle: showTitle,
      ),
    _ => throw const FormatException('Not a room item.'),
  };

  @override
  bool operator ==(Object other) =>
      other is RoomItem &&
      other.id == id &&
      other.kind == kind &&
      other.title == title &&
      other.showTitle == showTitle;

  @override
  int get hashCode => Object.hash(id, kind, title, showTitle);
}

/// Where a room is. While [playing] and not [waiting], it is at [position] plus the time since
/// [at] on the server's clock; otherwise at [position]. [revision] rises with every change.
@immutable
class RoomState {
  const RoomState({
    required this.item,
    required this.playing,
    required this.waiting,
    required this.position,
    required this.at,
    required this.revision,
  });

  final RoomItem item;
  final bool playing;

  /// Holding its play until every connected member is ready, or the wait runs out.
  final bool waiting;
  final Duration position;

  /// The server's clock, in milliseconds since 1970, when the room was at [position].
  final int at;
  final int revision;

  /// Where the room is when the server's clock reads [serverTime].
  Duration positionAt(int serverTime) => playing && !waiting
      ? position + Duration(milliseconds: serverTime - at)
      : position;

  static RoomState fromJson(Object? json) => switch (json) {
    {
      'item': final Object item,
      'playing': final bool playing,
      'waiting': final bool waiting,
      'position_ms': final int position,
      'at_ms': final int at,
      'revision': final int revision,
    } =>
      RoomState(
        item: RoomItem.fromJson(item),
        playing: playing,
        waiting: waiting,
        position: Duration(milliseconds: position),
        at: at,
        revision: revision,
      ),
    _ => throw const FormatException('Not a room state.'),
  };

  @override
  bool operator ==(Object other) =>
      other is RoomState &&
      other.item == item &&
      other.playing == playing &&
      other.waiting == waiting &&
      other.position == position &&
      other.at == at &&
      other.revision == revision;

  @override
  int get hashCode =>
      Object.hash(item, playing, waiting, position, at, revision);
}

/// A member of a room: [ready] for the room's wait, [connected] while its event stream is open.
@immutable
class RoomMember {
  const RoomMember({
    required this.userId,
    required this.username,
    required this.ready,
    required this.connected,
  });

  final int userId;
  final String username;
  final bool ready;
  final bool connected;

  static List<RoomMember> listFromJson(Object? json) => switch (json) {
    final List<Object?> members => [
      for (final member in members)
        switch (member) {
          {
            'user_id': final int userId,
            'username': final String username,
            'ready': final bool ready,
            'connected': final bool connected,
          } =>
            RoomMember(
              userId: userId,
              username: username,
              ready: ready,
              connected: connected,
            ),
          _ => throw const FormatException('Not a room member.'),
        },
    ],
    _ => throw const FormatException("Not a room's members."),
  };

  @override
  bool operator ==(Object other) =>
      other is RoomMember &&
      other.userId == userId &&
      other.username == username &&
      other.ready == ready &&
      other.connected == connected;

  @override
  int get hashCode => Object.hash(userId, username, ready, connected);
}

/// A room as its members see it, with the server's clock as it answered.
@immutable
class WatchRoom {
  const WatchRoom({
    required this.id,
    required this.code,
    required this.serverId,
    required this.serverName,
    required this.state,
    required this.members,
    required this.serverTime,
  });

  final String id;

  /// What others join with: eight letters and digits.
  final String code;

  /// The media server's own id, which a member's record of it has as [MediaServerRecord.serverId].
  final String serverId;
  final String serverName;
  final RoomState state;
  final List<RoomMember> members;

  /// The server's clock as it answered, in milliseconds since 1970.
  final int serverTime;

  static WatchRoom fromJson(Object? json) => switch (json) {
    {
      'id': final String id,
      'code': final String code,
      'server_id': final String serverId,
      'server_name': final String serverName,
      'state': final Object state,
      'members': final Object members,
      'server_time_ms': final int serverTime,
    } =>
      WatchRoom(
        id: id,
        code: code,
        serverId: serverId,
        serverName: serverName,
        state: RoomState.fromJson(state),
        members: RoomMember.listFromJson(members),
        serverTime: serverTime,
      ),
    _ => throw const FormatException('Not a watch room.'),
  };
}

/// [code] as people read it out: two groups of four.
String roomCodeText(String code) =>
    code.length == 8 ? '${code.substring(0, 4)}-${code.substring(4)}' : code;

/// What a member tells the room.
sealed class RoomCommand {
  const RoomCommand();

  Map<String, Object?> toJson();
}

/// Plays from [position], once everyone is ready.
final class RoomPlay extends RoomCommand {
  const RoomPlay(this.position);

  final Duration position;

  @override
  Map<String, Object?> toJson() => {
    'action': 'play',
    'position_ms': position.inMilliseconds,
  };
}

final class RoomPause extends RoomCommand {
  const RoomPause(this.position);

  final Duration position;

  @override
  Map<String, Object?> toJson() => {
    'action': 'pause',
    'position_ms': position.inMilliseconds,
  };
}

final class RoomSeek extends RoomCommand {
  const RoomSeek(this.position);

  final Duration position;

  @override
  Map<String, Object?> toJson() => {
    'action': 'seek',
    'position_ms': position.inMilliseconds,
  };
}

/// Plays [item] in place of the room's, from [position].
final class RoomSwitch extends RoomCommand {
  const RoomSwitch(this.item, this.position);

  final RoomItem item;
  final Duration position;

  @override
  Map<String, Object?> toJson() => {
    'action': 'item',
    'item': item.toJson(),
    'position_ms': position.inMilliseconds,
  };
}

/// The member's player is ready for the room's wait of [revision].
final class RoomReady extends RoomCommand {
  const RoomReady(this.revision);

  final int revision;

  @override
  Map<String, Object?> toJson() => {'action': 'ready', 'revision': revision};
}

/// What a room's event stream tells.
sealed class RoomEvent {
  const RoomEvent();
}

final class RoomChanged extends RoomEvent {
  const RoomChanged(this.state);

  final RoomState state;
}

final class RoomMembersChanged extends RoomEvent {
  const RoomMembersChanged(this.members);

  final List<RoomMember> members;
}

final class RoomEnded extends RoomEvent {
  const RoomEnded();
}

/// Watching together: rooms on the book server that keep their members' players at one place.
class WatchRoomApi {
  WatchRoomApi(this._client);

  /// Four of the server's keep-alives, 10 s apart, may go missing before the stream counts as
  /// lost.
  static const eventsTimeout = Duration(seconds: 45);

  final ApiClient _client;

  /// Starts a room on [item] of the media server [serverId], paused at [position]; the user
  /// leaves any room they were in.
  Future<WatchRoom> start(
    String sessionToken, {
    required String serverId,
    required String serverName,
    required RoomItem item,
    required Duration position,
  }) async => WatchRoom.fromJson(
    await _client.postJson(
      '/api/v1/watch_rooms',
      body: {
        'server_id': serverId,
        'server_name': serverName,
        'item': item.toJson(),
        'position_ms': position.inMilliseconds,
      },
      bearer: sessionToken,
    ),
  );

  /// Joins the room with [code], typed as the user likes.
  Future<WatchRoom> join(String sessionToken, String code) async =>
      WatchRoom.fromJson(
        await _client.postJson(
          '/api/v1/watch_room_memberships',
          body: {'code': code},
          bearer: sessionToken,
        ),
      );

  /// The room [id], with the server's clock.
  Future<WatchRoom> room(String sessionToken, String id) async =>
      WatchRoom.fromJson(
        await _client.getJson(
          '/api/v1/watch_rooms/${Uri.encodeComponent(id)}',
          bearer: sessionToken,
        ),
      );

  /// Tells the room [id] [command]; answers the room after it.
  Future<WatchRoom> send(
    String sessionToken,
    String id,
    RoomCommand command,
  ) async => WatchRoom.fromJson(
    await _client.postJson(
      '/api/v1/watch_rooms/${Uri.encodeComponent(id)}/commands',
      body: command.toJson(),
      bearer: sessionToken,
    ),
  );

  Future<void> leave(String sessionToken, String id) async {
    await _client.deleteJson(
      '/api/v1/watch_rooms/${Uri.encodeComponent(id)}/my_membership',
      bearer: sessionToken,
    );
  }

  /// Opens the room's event stream, once its answer's head has come. It starts with the room's
  /// state and members, and ends with the room, the user leaving it or their session's token.
  Future<Stream<RoomEvent>> events(String sessionToken, String id) async {
    final response = await _client
        .withTimeout(eventsTimeout)
        .stream(
          '/api/v1/watch_rooms/${Uri.encodeComponent(id)}/events',
          bearer: sessionToken,
          // A compressing proxy would hold the events back to fill its buffer.
          headers: {
            'accept': 'text/event-stream',
            'accept-encoding': 'identity',
          },
        );
    return roomEvents(response.stream);
  }
}

/// The room events in [body], a `text/event-stream`; keep-alives and events it doesn't know are
/// passed over. Cancelling it cancels [body], which closes its connection.
// Not an `async*` generator: one waiting inside `await for` sees a cancel only at its next event.
Stream<RoomEvent> roomEvents(Stream<List<int>> body) {
  String? name;
  final data = <String>[];
  return body
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .transform(
        StreamTransformer<String, RoomEvent>.fromHandlers(
          handleData: (line, sink) {
            if (line.isEmpty) {
              final event = name;
              final text = data.join('\n');
              name = null;
              data.clear();
              if (event == null || text.isEmpty) {
                return;
              }
              try {
                if (_event(event, text) case final roomEvent?) {
                  sink.add(roomEvent);
                }
              } on FormatException catch (error, stack) {
                sink.addError(error, stack);
              }
              return;
            }
            if (line.startsWith(':')) {
              return;
            }
            final colon = line.indexOf(':');
            final field = colon < 0 ? line : line.substring(0, colon);
            var value = colon < 0 ? '' : line.substring(colon + 1);
            if (value.startsWith(' ')) {
              value = value.substring(1);
            }
            switch (field) {
              case 'event':
                name = value;
              case 'data':
                data.add(value);
            }
          },
        ),
      );
}

RoomEvent? _event(String name, String data) => switch (name) {
  'state' => RoomChanged(RoomState.fromJson(jsonDecode(data))),
  'members' => RoomMembersChanged(RoomMember.listFromJson(jsonDecode(data))),
  'ended' => const RoomEnded(),
  _ => null,
};
