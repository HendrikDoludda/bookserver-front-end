import 'dart:async';

import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/media/media_kind_name.dart';
import 'package:bookserver/ui/media/media_sign_in.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Settings' media servers: each one the account added — its name, kind and address, and whether
/// the app is signed in to it — with a menu to sign in again, sign out or remove it, and the
/// button that adds one.
class MediaServersSection extends StatelessWidget {
  const MediaServersSection({
    super.key,
    required this.session,
    required this.mediaServers,
  });

  final SessionController session;
  final MediaServersController mediaServers;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: mediaServers,
      builder: (context, _) {
        final theme = Theme.of(context);
        final servers = mediaServers.servers;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.medium),
              child: Text(
                context.t('media.servers'),
                style: theme.textTheme.titleMedium,
              ),
            ),
            if (servers.isEmpty)
              Padding(
                padding: const EdgeInsets.all(Spacing.medium),
                child: Text(context.t('media.none')),
              ),
            for (final record in servers)
              _ServerTile(
                record: record,
                choose: (action) => _choose(context, record, action),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.medium),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton.tonalIcon(
                  // Records belong to an account: none can be added before it is known.
                  onPressed: mediaServers.ready ? () => _add(context) : null,
                  icon: const Icon(Icons.add),
                  label: Text(context.t('media.add')),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _add(BuildContext context) async {
    final kind = await showDialog<MediaServerKind>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(context.t('media.add')),
        children: [
          for (final kind in MediaServerKind.values)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(kind),
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(mediaKindName(context, kind)),
                subtitle: Text(
                  context.t(
                    kind == MediaServerKind.plex
                        ? 'media.add_with_code'
                        : 'media.add_with_password',
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    if (kind != null && context.mounted) {
      await _signIn(context, kind);
    }
  }

  Future<void> _signIn(
    BuildContext context,
    MediaServerKind kind, {
    MediaServerRecord? again,
  }) => openMediaSignIn(
    context,
    session: session,
    mediaServers: mediaServers,
    kind: kind,
    again: again,
  );

  Future<void> _choose(
    BuildContext context,
    MediaServerRecord record,
    _Action action,
  ) async {
    switch (action) {
      case _Action.signInAgain:
        await _signIn(context, record.kind, again: record);
      case _Action.signOut:
        await mediaServers.signOut(record.id);
      case _Action.remove:
        if (await confirmDelete(
          context,
          titleKey: 'media.remove_question',
          explanationKey: 'media.remove_explanation',
          confirmKey: 'manage.remove',
          values: {'name': record.name},
        )) {
          unawaited(mediaServers.remove(record.id));
        }
    }
  }
}

enum _Action {
  signInAgain('media.sign_in_again'),
  signOut('media.sign_out'),
  remove('manage.remove');

  const _Action(this.textKey);

  final String textKey;
}

/// A media server: its name, its kind and the address in use, and whether the app is signed out of
/// it, with its menu.
class _ServerTile extends StatelessWidget {
  const _ServerTile({required this.record, required this.choose});

  final MediaServerRecord record;
  final void Function(_Action action) choose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      leading: const Icon(Icons.video_library_outlined),
      title: Text(record.name),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${mediaKindName(context, record.kind)} · '
            '${record.addresses.first.authority}',
          ),
          if (!record.signedIn)
            Text(
              context.t('media.signed_out'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
        ],
      ),
      trailing: PopupMenuButton<_Action>(
        onSelected: choose,
        itemBuilder: (context) => [
          for (final action in [
            if (record.signedIn) _Action.signOut else _Action.signInAgain,
            _Action.remove,
          ])
            PopupMenuItem(
              value: action,
              child: Text(context.t(action.textKey)),
            ),
        ],
      ),
    );
  }
}
