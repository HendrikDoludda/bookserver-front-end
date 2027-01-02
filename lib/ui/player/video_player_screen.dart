import 'dart:async';

import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/watch_room.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/media/media_show_screen.dart';
import 'package:bookserver/ui/player/controls.dart';
import 'package:bookserver/ui/player/media_kit_engine.dart';
import 'package:bookserver/ui/player/player_controller.dart';
import 'package:bookserver/ui/player/room_panel.dart';
import 'package:bookserver/ui/player/room_sync.dart';
import 'package:bookserver/ui/player/video_engine.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A movie or an episode playing from [start]: the video under the player's own controls, or why
/// it doesn't play with Try again. Next episode plays on in it; closing it answers the last item
/// played. In a watch [room], it plays as the room does, and closing it leaves the room.
class VideoPlayerScreen extends StatefulWidget {
  const VideoPlayerScreen({
    super.key,
    required this.mediaServers,
    required this.record,
    required this.details,
    required this.start,
    this.room,
    this.showRoomCode = false,
  });

  final MediaServersController mediaServers;

  /// The server the item is on.
  final MediaServerEntry record;
  final MediaDetails details;
  final Duration start;

  /// The watch room the player plays in, open; the screen leaves and closes it as it closes.
  final RoomConnection? room;

  /// Whether the room's code shows as the player opens, for the one who started the room.
  final bool showRoomCode;

  /// Makes the engine in place of media_kit's, which tests can't load.
  @visibleForTesting
  static VideoEngine Function()? engineForTests;

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  late final PlayerController _player = PlayerController(
    mediaServers: widget.mediaServers,
    recordId: widget.record.id,
    details: widget.details,
    engine: (VideoPlayerScreen.engineForTests ?? MediaKitEngine.new)(),
    volume: PreferencesScope.read(context).preferences.videoVolume,
  );

  RoomSync? _sync;

  /// The room the player follows; null once it ended or the user left it.
  RoomConnection? _room;

  @override
  void initState() {
    super.initState();
    unawaited(_player.start(widget.start));
    if (widget.room case final room?) {
      _room = room;
      _sync = RoomSync(room: room, player: _player, onEnded: _roomEnded)
        ..start();
      if (widget.showRoomCode) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            unawaited(showRoomCodeDialog(context, room.code));
          }
        });
      }
    }
  }

  void _roomEnded() {
    setState(() => _room = null);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(context.t('player.room_ended'))));
  }

  void _leaveRoom() {
    _sync?.stop();
    setState(() => _room = null);
    unawaited(widget.room?.leave());
  }

  @override
  void dispose() {
    _sync?.stop();
    if (widget.room case final room?) {
      unawaited(room.leave().whenComplete(room.dispose));
    }
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Any route type: a caller that doesn't need the item pushes a void route.
    return PopScope<Object?>(
      // Closing answers the item playing, which Next episode may have changed.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop(_player.item);
        }
      },
      child: Theme(
        data: darkTheme,
        child: Scaffold(
          backgroundColor: Colors.black,
          // A problem lies over the video: an HDR surface taken off the screen doesn't come back.
          body: _player.engine.view(
            (view) => ListenableBuilder(
              listenable: _player,
              builder: (context, _) {
                final item = _player.item;
                final title = item.showTitle ?? item.title;
                return switch (_player.problem) {
                  final problem? => _Problem(
                    title: title,
                    problem: problem,
                    onRetry: _player.retry,
                  ),
                  null => PlayerControls(
                    player: _player,
                    view: view,
                    title: title,
                    subheading: switch (item.kind) {
                      MediaItemKind.episode => episodeTitle(context, item),
                      MediaItemKind.trailer => item.title,
                      _ => null,
                    },
                    room: _room,
                    onLeaveRoom: _leaveRoom,
                  ),
                };
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Why the item doesn't play, with Try again unless the server ended the sign-in.
class _Problem extends StatelessWidget {
  const _Problem({
    required this.title,
    required this.problem,
    required this.onRetry,
  });

  final String title;
  final Exception problem;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final text = switch (problem) {
      PlayerFailed() => context.t('player.failed'),
      _ => context.t(errorTextKey(problem, CatalogScope.of(context))),
    };
    return ColoredBox(
      color: Colors.black,
      child: SafeArea(
        child: Column(
          children: [
            Row(
              children: [
                const BackButton(),
                const SizedBox(width: Spacing.small),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(Spacing.large),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(text, textAlign: TextAlign.center),
                      if (problem is! MediaServerSignedOut) ...[
                        const SizedBox(height: Spacing.medium),
                        FilledButton(
                          onPressed: onRetry,
                          child: Text(context.t('player.retry')),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
