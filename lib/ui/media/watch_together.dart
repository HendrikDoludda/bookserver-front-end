import 'dart:async';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/watch_room.dart';
import 'package:bookserver/data/watch_room_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/full_screen_route.dart';
import 'package:bookserver/ui/player/video_player_screen.dart';
import 'package:material_ui/material_ui.dart';

/// Asks for a watch room's code and joins the room. Once its media server is one the account is
/// signed in to, or the book server itself — matched by the server's own id — the room's item plays in the player, in the
/// room, at the room's place; otherwise a snack bar says why, and the user is out of the room
/// again.
Future<void> joinWatchRoom(
  BuildContext context, {
  required SessionController session,
  required MediaServersController mediaServers,
}) async {
  final room = await showDialog<WatchRoom>(
    context: context,
    builder: (_) => _JoinDialog(session: session),
  );
  if (room == null || !context.mounted) {
    return;
  }
  final messenger = ScaffoldMessenger.of(context);
  final catalog = CatalogScope.of(context);
  final connection = RoomConnection(authorized: session.authorized, room: room);
  Future<void> leave(String why) async {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(why)));
    await connection.leave();
    connection.dispose();
  }

  final records = [
    for (final record in [?mediaServers.bookServer, ...mediaServers.servers])
      if (record.serverId == room.serverId) record,
  ];
  final record = records.where((record) => record.signedIn).firstOrNull;
  if (record == null) {
    return leave(
      catalog.text(
        records.isEmpty
            ? 'media.room_server_missing'
            : 'media.room_server_signed_out',
        {'server': room.serverName},
      ),
    );
  }
  final MediaDetails details;
  try {
    details = await mediaServers.ask(
      record.id,
      (server) => server.details(room.state.item.asMediaItem),
    );
  } on Exception catch (error) {
    return leave(catalog.text(errorTextKey(error, catalog)));
  }
  if (!context.mounted) {
    unawaited(connection.leave().whenComplete(connection.dispose));
    return;
  }
  connection.open();
  await Navigator.of(context).push(
    FullScreenRoute<void>(
      builder: (_) => VideoPlayerScreen(
        mediaServers: mediaServers,
        record: record,
        details: details,
        start: connection.position,
        room: connection,
      ),
    ),
  );
}

/// The code field; Join answers the room joined, or says in the dialog why not.
class _JoinDialog extends StatefulWidget {
  const _JoinDialog({required this.session});

  final SessionController session;

  @override
  State<_JoinDialog> createState() => _JoinDialogState();
}

class _JoinDialogState extends State<_JoinDialog> {
  final _code = TextEditingController();
  String? _errorKey;
  var _joining = false;

  @override
  void initState() {
    super.initState();
    _code.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    final code = _code.text.trim();
    if (code.isEmpty || _joining) {
      return;
    }
    final catalog = CatalogScope.of(context);
    setState(() {
      _joining = true;
      _errorKey = null;
    });
    try {
      final room = await widget.session.authorized(
        (api, token) => WatchRoomApi(api).join(token, code),
      );
      if (mounted) {
        Navigator.of(context).pop(room);
      }
    } on ApiException catch (error) {
      _refused(
        error.status == 404
            ? 'media.room_code_unknown'
            : errorTextKey(error, catalog),
      );
    } on Exception catch (error) {
      _refused(errorTextKey(error, catalog));
    }
  }

  void _refused(String key) {
    if (mounted) {
      setState(() {
        _joining = false;
        _errorKey = key;
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.t('media.watch_together_join')),
    content: TextField(
      controller: _code,
      autofocus: true,
      autocorrect: false,
      enableSuggestions: false,
      textCapitalization: TextCapitalization.characters,
      decoration: InputDecoration(
        labelText: context.t('media.room_code'),
        errorText: switch (_errorKey) {
          final key? => context.t(key),
          null => null,
        },
        errorMaxLines: 3,
      ),
      onSubmitted: (_) => _join(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
      ),
      FilledButton(
        onPressed: _code.text.trim().isEmpty || _joining ? null : _join,
        child: Text(context.t('media.room_join')),
      ),
    ],
  );
}
