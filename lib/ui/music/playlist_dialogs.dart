import 'dart:async';

import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Asks under [title] for a playlist's name, [name] typed already, and saves it through [save]; a
/// refusal says why under the field and keeps what was typed. Answers what [save] answered; null
/// when cancelled.
Future<T?> askPlaylistName<T extends Object>(
  BuildContext context, {
  required String title,
  required Future<T> Function(String name) save,
  String name = '',
}) => showDialog<T>(
  context: context,
  builder: (context) => _NameDialog<T>(title: title, name: name, save: save),
);

class _NameDialog<T extends Object> extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.name,
    required this.save,
  });

  final String title;
  final String name;
  final Future<T> Function(String name) save;

  @override
  State<_NameDialog<T>> createState() => _NameDialogState<T>();
}

class _NameDialogState<T extends Object> extends State<_NameDialog<T>> {
  late final _name = TextEditingController(text: widget.name)
    ..addListener(() => setState(() => _refusal = null));
  String? _refusal;
  var _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _canSave => !_saving && _name.text.trim().isNotEmpty;

  Future<void> _submit() async {
    if (!_canSave) {
      return;
    }
    setState(() => _saving = true);
    final catalog = CatalogScope.of(context);
    try {
      final saved = await widget.save(_name.text.trim());
      if (mounted) {
        Navigator.of(context).pop(saved);
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _refusal = catalog.text(errorTextKey(error, catalog));
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _name,
      autofocus: true,
      textInputAction: TextInputAction.done,
      decoration: InputDecoration(
        labelText: context.t('music.playlist_name'),
        errorText: _refusal,
      ),
      onSubmitted: (_) => unawaited(_submit()),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.t('manage.cancel')),
      ),
      FilledButton(
        onPressed: _canSave ? () => unawaited(_submit()) : null,
        child: Text(context.t('manage.save')),
      ),
    ],
  );
}

/// Asks which of the user's playlists [tracks] go to — or a new one, named here — and puts them at
/// its end; says where they went, or why they didn't.
Future<void> addToPlaylist(
  BuildContext context,
  SessionController session,
  List<MusicTrack> tracks,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final catalog = CatalogScope.of(context);
  final chosen = await showDialog<_PlaylistChoice>(
    context: context,
    builder: (_) => _PlaylistPicker(session: session),
  );
  if (chosen == null || !context.mounted) {
    return;
  }
  final playlist = switch (chosen) {
    _Existing(:final playlist) => playlist,
    _New() => await askPlaylistName<Playlist>(
      context,
      title: catalog.text('music.playlist_new'),
      save: (name) => session.authorized(
        (api, token) => MusicApi(api).createPlaylist(token, name),
      ),
    ),
  };
  if (playlist == null) {
    return;
  }
  void say(String text) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
  try {
    await session.authorized((api, token) async {
      final music = MusicApi(api);
      final before = await music.playlistTracks(token, playlist.id);
      await music.setPlaylistTracks(token, playlist.id, [
        for (final track in before) track.id,
        for (final track in tracks) track.id,
      ]);
    });
    say(catalog.text('music.playlist_added', {'name': playlist.name}));
  } on Exception catch (error) {
    say(catalog.text(errorTextKey(error, catalog)));
  }
}

sealed class _PlaylistChoice {
  const _PlaylistChoice();
}

final class _Existing extends _PlaylistChoice {
  const _Existing(this.playlist);

  final Playlist playlist;
}

final class _New extends _PlaylistChoice {
  const _New();
}

/// The user's playlists to choose one of, under New playlist; progress while they load, and why
/// they didn't.
class _PlaylistPicker extends StatefulWidget {
  const _PlaylistPicker({required this.session});

  final SessionController session;

  @override
  State<_PlaylistPicker> createState() => _PlaylistPickerState();
}

class _PlaylistPickerState extends State<_PlaylistPicker> {
  late final _playlists = widget.session.authorized(
    (api, token) => MusicApi(api).playlists(token),
  );

  @override
  Widget build(BuildContext context) => SimpleDialog(
    title: Text(context.t('music.playlist_add_to')),
    children: [
      SimpleDialogOption(
        onPressed: () => Navigator.of(context).pop(const _New()),
        child: ListTile(
          leading: const Icon(Icons.add),
          title: Text(context.t('music.playlist_new')),
        ),
      ),
      FutureBuilder(
        future: _playlists,
        builder: (context, snapshot) => switch (snapshot) {
          AsyncSnapshot(hasError: true, :final error) => Padding(
            padding: const EdgeInsets.all(Spacing.medium),
            child: Text(
              context.t(switch (error) {
                final Exception error => errorTextKey(
                  error,
                  CatalogScope.of(context),
                ),
                _ => 'connection.unreachable',
              }),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
          AsyncSnapshot(hasData: true, :final data?) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final playlist in data)
                SimpleDialogOption(
                  onPressed: () =>
                      Navigator.of(context).pop(_Existing(playlist)),
                  child: ListTile(
                    leading: const Icon(Icons.queue_music),
                    title: Text(playlist.name),
                    subtitle: Text(
                      context.plural('music.track_count', playlist.trackCount),
                    ),
                  ),
                ),
            ],
          ),
          _ => const Padding(
            padding: EdgeInsets.all(Spacing.medium),
            child: LinearProgressIndicator(),
          ),
        },
      ),
    ],
  );
}
