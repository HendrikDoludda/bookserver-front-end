import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/book_server_music.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/music_items.dart';
import 'package:bookserver/data/music_source.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/card_menu.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/music/album_candidates_screen.dart';
import 'package:bookserver/ui/music/album_cover.dart';
import 'package:bookserver/ui/music/music_place.dart';
import 'package:bookserver/ui/music/playlist_dialogs.dart';
import 'package:material_ui/material_ui.dart';

/// A choice of a music menu after its own three, such as Download album: its text, and what it
/// does.
typedef MusicMenuItem = ({String label, VoidCallback onChosen});

sealed class _Choice {
  const _Choice();
}

final class _PlayNext extends _Choice {
  const _PlayNext();
}

final class _AddToQueue extends _Choice {
  const _AddToQueue();
}

final class _AddToPlaylist extends _Choice {
  const _AddToPlaylist();
}

final class _More extends _Choice {
  const _More(this.item);

  final MusicMenuItem item;
}

/// Offers what can be done with some tracks — an album's, a playlist's or one — in a menu over
/// [anchor], the card or the button that opened it: Play next, Add to queue and Add to playlist,
/// each with the tracks of
/// [source] that [load] answers; then [more]. Only the book server's go on a playlist, which it keeps.
/// Tracks that don't load say why.
Future<void> offerMusicMenu(
  BuildContext anchor, {
  required MusicSource source,
  required AudiobookPlayer player,
  required Future<List<Track>> Function() load,
  List<MusicMenuItem> more = const [],
}) async {
  final chosen = await showCardMenu<_Choice>(anchor, [
    PopupMenuItem(
      value: const _PlayNext(),
      child: Text(anchor.t('music.play_next')),
    ),
    PopupMenuItem(
      value: const _AddToQueue(),
      child: Text(anchor.t('music.add_to_queue')),
    ),
    if (source is BookServerMusic)
      PopupMenuItem(
        value: const _AddToPlaylist(),
        child: Text(anchor.t('music.playlist_add_to')),
      ),
    for (final item in more)
      PopupMenuItem(value: _More(item), child: Text(item.label)),
  ]);
  if (chosen == null || !anchor.mounted) {
    return;
  }
  if (chosen case _More(:final item)) {
    item.onChosen();
    return;
  }
  // Taken before the wait: the card may be gone by the time the tracks fail to load.
  final messenger = ScaffoldMessenger.of(anchor);
  final catalog = CatalogScope.of(anchor);
  final List<Track> tracks;
  try {
    tracks = await load();
  } on Exception catch (error) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
      );
    return;
  }
  switch (chosen) {
    case _PlayNext():
      await player.playNext(tracks, from: source);
    case _AddToQueue():
      await player.addToQueue(tracks, from: source);
    case _AddToPlaylist() when anchor.mounted && source is BookServerMusic:
      await addToPlaylist(
        anchor,
        source.session,
        tracks.whereType<MusicTrack>().toList(),
      );
    case _AddToPlaylist() || _More():
      return;
  }
}

/// What [offerMusicMenu] offers for a whole [album] of the book server's after its own choices: its
/// download's, then an admin's on MusicBrainz, [onChanged] as [albumDetailsItems] has it; none for
/// another server's.
List<MusicMenuItem> albumItems(
  BuildContext context, {
  required MusicPlace place,
  required Album album,
  required ValueChanged<MusicAlbum> onChanged,
}) => album is! MusicAlbum
    ? const []
    : [
        ...musicDownloadItems(
          context,
          downloads: place.downloads,
          key: (kind: MusicListKind.album, id: album.id),
          name: album.title,
          download: () => place.downloads.downloadAlbum(album),
        ),
        ...albumDetailsItems(
          context,
          session: place.session,
          account: place.account,
          downloads: place.downloads,
          album: album,
          onChanged: onChanged,
        ),
      ];

/// The download choices for the album or playlist [key] named [name]: Download — through
/// [download] — while it is neither stored nor on its way, or its download failed; Cancel download
/// while it is on its way; Delete download, after a question, once stored. None before the
/// account's downloads are known.
List<MusicMenuItem> musicDownloadItems(
  BuildContext context, {
  required DownloadsController downloads,
  required MusicListKey key,
  required String name,
  required VoidCallback download,
}) {
  if (!downloads.ready) {
    return const [];
  }
  final job = downloads.musicJobOf(key);
  if (downloads.storedMusic(key) != null) {
    return [
      (
        label: context.t('browse.download_delete'),
        onChosen: () =>
            unawaited(_deleteDownload(context, downloads, key, name)),
      ),
    ];
  }
  return [
    if (job == null || job.phase == DownloadPhase.failed)
      (
        label: context.t(switch (key.kind) {
          MusicListKind.album => 'music.download_album',
          MusicListKind.playlist => 'music.download_playlist',
        }),
        onChosen: download,
      )
    else
      (
        label: context.t('browse.download_cancel'),
        onChosen: () => downloads.cancelMusic(key),
      ),
  ];
}

Future<void> _deleteDownload(
  BuildContext context,
  DownloadsController downloads,
  MusicListKey key,
  String name,
) async {
  if (await confirmDelete(
    context,
    titleKey: 'music.download_delete_question',
    explanationKey: 'music.download_delete_explanation',
    values: {'name': name},
  )) {
    await downloads.deleteMusic(key);
  }
}

/// An admin's MusicBrainz choices for [album]: Find details on MusicBrainz, and Forget MusicBrainz
/// details once it is matched; none for a member. [onChanged] gets the album as the server answers
/// it after a match or a forget.
List<MusicMenuItem> albumDetailsItems(
  BuildContext context, {
  required SessionController session,
  required AccountController account,
  required DownloadsController downloads,
  required MusicAlbum album,
  required ValueChanged<MusicAlbum> onChanged,
}) => [
  if (account.isAdmin) ...[
    (
      label: context.t('music.find_details'),
      onChosen: () => unawaited(
        _findDetails(context, session, downloads, album, onChanged),
      ),
    ),
    if (album.matched != null)
      (
        label: context.t('music.forget_details'),
        onChosen: () => unawaited(
          _forgetDetails(context, session, downloads, album, onChanged),
        ),
      ),
  ],
];

Future<void> _findDetails(
  BuildContext context,
  SessionController session,
  DownloadsController downloads,
  MusicAlbum album,
  ValueChanged<MusicAlbum> onChanged,
) async {
  final matched = await Navigator.of(context).push<MusicAlbum>(
    MaterialPageRoute(
      builder: (_) => AlbumCandidatesScreen(session: session, album: album),
    ),
  );
  if (matched != null) {
    await AlbumCover.forget(BookServerMusic(session), album.key);
    unawaited(downloads.refreshAlbum(matched));
    onChanged(matched);
  }
}

Future<void> _forgetDetails(
  BuildContext context,
  SessionController session,
  DownloadsController downloads,
  MusicAlbum album,
  ValueChanged<MusicAlbum> onChanged,
) async {
  final confirmed = await confirmDelete(
    context,
    titleKey: 'music.forget_details_question',
    explanationKey: 'music.forget_details_explanation',
    confirmKey: 'music.forget_details_confirm',
    values: {'title': album.title},
  );
  if (!confirmed || !context.mounted) {
    return;
  }
  final messenger = ScaffoldMessenger.of(context);
  final catalog = CatalogScope.of(context);
  final MusicAlbum forgotten;
  try {
    forgotten = await session.authorized(
      (api, token) => MusicApi(api).forgetRelease(token, album.id),
    );
  } on Exception catch (error) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
      );
    return;
  }
  await AlbumCover.forget(BookServerMusic(session), album.key);
  unawaited(downloads.refreshAlbum(forgotten));
  onChanged(forgotten);
}
