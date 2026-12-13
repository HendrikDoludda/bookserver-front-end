import 'dart:async';

import 'package:bookserver/data/watch_room.dart';
import 'package:bookserver/data/watch_room_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/player/player_panel.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Shows the code of the room just started, for the user to hand to the others, with Copy.
Future<void> showRoomCodeDialog(BuildContext context, String code) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.t('player.room')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Code(code: code),
            const SizedBox(height: Spacing.small),
            Text(context.t('player.room_code_note')),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => _copy(context, code),
            child: Text(context.t('player.room_copy')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(context.t('player.room_done')),
          ),
        ],
      ),
    );

/// The room [room]'s panel: its code with Copy, its members — ready, loading or away while it
/// waits — and Leave, which calls [onLeave].
Future<void> showRoomPanel(
  BuildContext context,
  RoomConnection room, {
  required VoidCallback onLeave,
}) => showPlayerPanel(
  context,
  (context) => ListenableBuilder(
    listenable: room,
    builder: (context, _) => ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.symmetric(vertical: Spacing.small),
      children: [
        ListTile(
          title: Text(context.t('player.room')),
          subtitle: Text(context.t('player.room_code_note')),
        ),
        ListTile(
          title: _Code(code: room.code),
          trailing: IconButton(
            icon: const Icon(Icons.copy),
            tooltip: context.t('player.room_copy'),
            onPressed: () => _copy(context, room.code),
          ),
        ),
        for (final member in room.members)
          ListTile(
            leading: const Icon(Icons.person_outline),
            title: Text(member.username),
            subtitle: Text(context.t(_memberStatus(room.state, member))),
          ),
        Padding(
          padding: const EdgeInsets.all(Spacing.medium),
          child: FilledButton.tonalIcon(
            icon: const Icon(Icons.logout),
            label: Text(context.t('player.room_leave')),
            onPressed: () {
              Navigator.of(context).pop();
              onLeave();
            },
          ),
        ),
      ],
    ),
  ),
);

String _memberStatus(RoomState state, RoomMember member) => switch (member) {
  RoomMember(connected: false) => 'player.room_member_away',
  RoomMember(ready: false) when state.waiting => 'player.room_member_loading',
  _ when state.waiting => 'player.room_member_ready',
  _ => 'player.room_member_watching',
};

Future<void> _copy(BuildContext context, String code) async {
  final messenger = ScaffoldMessenger.of(context);
  final copied = context.t('player.room_copied');
  await Clipboard.setData(ClipboardData(text: roomCodeText(code)));
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(copied)));
}

class _Code extends StatelessWidget {
  const _Code({required this.code});

  final String code;

  @override
  Widget build(BuildContext context) => SelectableText(
    roomCodeText(code),
    style: Theme.of(context).textTheme.headlineSmall
        ?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
  );
}

/// The room chip over the video: the room's code; a tap opens [showRoomPanel].
class RoomChip extends StatelessWidget {
  const RoomChip({super.key, required this.room, required this.onPressed});

  final RoomConnection room;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => ActionChip(
    avatar: const Icon(Icons.groups),
    label: Text(roomCodeText(room.code)),
    tooltip: context.t('player.room'),
    onPressed: onPressed,
  );
}
