import 'dart:async';

import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/full_screen_route.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/player/video_player_screen.dart';
import 'package:material_ui/material_ui.dart';

/// The play button on a movie's or a show's card, or on an episode's row ([playFromList]); none
/// for a season or a trailer.
CardAction? mediaPlayAction(
  BuildContext context,
  MediaPlace place,
  MediaItem item, {
  required VoidCallback onClosed,
}) => switch (item.kind) {
  MediaItemKind.season || MediaItemKind.trailer => null,
  MediaItemKind.movie ||
  MediaItemKind.show ||
  MediaItemKind.episode => CardAction(
    icon: Icons.play_arrow,
    label: context.t('media.play'),
    onPressed: () => playFromList(context, place, item, onClosed: onClosed),
  ),
};

/// Plays [item] as its play button in a list does — a movie or an episode at the server's place
/// ([MediaItem.resumeAt]), a show its next-up episode so, else its first regular season's first
/// episode — and calls [onClosed], if given, once the player closes; a failure, or a show without
/// episodes, says so. Done once the player opens.
Future<void> playFromList(
  BuildContext context,
  MediaPlace place,
  MediaItem item, {
  VoidCallback? onClosed,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final catalog = CatalogScope.of(context);
  void say(String key) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(catalog.text(key))));
  Future<T> ask<T>(Future<T> Function(MediaServer server) call) =>
      place.mediaServers.ask(place.record.id, call);
  final MediaDetails? details;
  try {
    final playing = item.kind == MediaItemKind.show
        ? await _showStart(ask, item)
        : item;
    details = playing == null
        ? null
        : await ask((server) => server.details(playing));
  } on Exception catch (error) {
    say(errorTextKey(error, catalog));
    return;
  }
  if (details == null) {
    say('media.play_none');
    return;
  }
  if (!context.mounted) {
    return;
  }
  final found = details;
  // Not awaited: the button's spinner shows the item being found, not the time spent watching.
  unawaited(
    Navigator.of(context)
        .push(
          FullScreenRoute<void>(
            builder: (_) => VideoPlayerScreen(
              mediaServers: place.mediaServers,
              record: place.record,
              details: found,
              start: found.item.resumeAt ?? Duration.zero,
            ),
          ),
        )
        .then((_) => onClosed?.call()),
  );
}

/// The episode [show]'s Play starts, as its page's does: next up, else the first regular season's
/// first; null for a show without episodes.
Future<MediaItem?> _showStart(
  Future<T> Function<T>(Future<T> Function(MediaServer server) call) ask,
  MediaItem show,
) async {
  final nextUp = await ask((server) => server.nextUp(show));
  if (nextUp != null) {
    return nextUp;
  }
  final season = firstRegularSeason(
    await ask((server) => server.seasons(show)),
  );
  if (season == null) {
    return null;
  }
  return (await ask((server) => server.episodes(season))).firstOrNull;
}
