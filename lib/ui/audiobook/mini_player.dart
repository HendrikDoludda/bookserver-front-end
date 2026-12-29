import 'dart:async';

import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/music_queue.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/audiobook/audiobook_screen.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/full_screen_route.dart';
import 'package:bookserver/ui/music/album_cover.dart';
import 'package:bookserver/ui/music/music_names.dart';
import 'package:bookserver/ui/music/now_playing_screen.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The app's screens, [navigator], with the [MiniPlayer] under them while [player] has a book or
/// a queue loaded — unless the page on top fills the window ([watch]) or a keyboard is up. The pages lose
/// the bottom inset the bar takes.
class MiniPlayerFrame extends StatelessWidget {
  const MiniPlayerFrame({
    super.key,
    required this.player,
    required this.watch,
    required this.navigatorKey,
    required this.navigator,
  });

  final AudiobookPlayer player;
  final FullScreenWatch watch;
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget navigator;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([player, watch.full]),
    builder: (context, _) {
      final shown =
          player.loaded &&
          !watch.full.value &&
          MediaQuery.viewInsetsOf(context).bottom == 0;
      // Outside the navigator, the bar's tooltips need an overlay of their own.
      return Overlay.wrap(
        child: Column(
          children: [
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeBottom: shown,
                child: navigator,
              ),
            ),
            if (shown)
              MiniPlayer(
                player: player,
                onOpen: () => unawaited(
                  navigatorKey.currentState?.push(
                    FullScreenRoute<void>(
                      builder: (_) => player.queue != null
                          ? NowPlayingScreen(player: player)
                          : AudiobookScreen(player: player),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

/// The bar of the audio book [player] has loaded — its cover, title and chapter — or of the queue's
/// track — its album's cover, its title and artists, and Next; play and pause, and Close, which
/// unloads it. A tap elsewhere opens its screen through [onOpen].
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key, required this.player, required this.onOpen});

  final AudiobookPlayer player;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final book = player.book;
    final entry = player.queue?.current;
    final chapter = player.chapter;
    final text = Theme.of(context).textTheme;
    final (cover, title, detail) = switch ((book, entry)) {
      (final book?, _) => (
        Cover(session: player.session, kind: CoverKind.book, id: book.id),
        book.shownTitle,
        chapter == null ? null : chapterName(context, chapter),
      ),
      (_, QueueEntry(:final track, :final source)) => (
        AlbumCover(source: source, albumKey: track.albumKey),
        track.title,
        trackArtistNames(context, track),
      ),
      _ => (null, null, null),
    };
    if (cover == null || title == null) {
      return const SizedBox.shrink();
    }
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Semantics(
          label: context.t('player.now_playing'),
          button: true,
          child: InkWell(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Spacing.medium,
                vertical: Spacing.small,
              ),
              child: Row(
                children: [
                  SizedBox(height: 48, child: cover),
                  const SizedBox(width: Spacing.medium),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: text.titleSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (detail != null)
                          Text(
                            detail,
                            style: text.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(player.playing ? Icons.pause : Icons.play_arrow),
                    tooltip: context.t(
                      player.playing ? 'player.pause' : 'player.play',
                    ),
                    onPressed: () => unawaited(
                      player.playing ? player.pause() : player.play(),
                    ),
                  ),
                  if (entry != null)
                    IconButton(
                      icon: const Icon(Icons.skip_next),
                      tooltip: context.t('music.next'),
                      onPressed: player.queue?.nextIndex == null
                          ? null
                          : () => unawaited(player.next()),
                    ),
                  CloseButton(onPressed: () => unawaited(player.close())),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
