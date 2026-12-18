import 'dart:async';

import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/audiobook/audiobook_screen.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/full_screen_route.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The app's screens, [navigator], with the [MiniPlayer] under them while [player] has a book
/// loaded — unless the page on top fills the window ([watch]) or a keyboard is up. The pages lose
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
          player.book != null &&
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
                      builder: (_) => AudiobookScreen(player: player),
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

/// The bar of the audio book [player] has loaded: its cover, title and chapter, play and pause,
/// and Close, which unloads it; a tap elsewhere opens its screen through [onOpen].
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key, required this.player, required this.onOpen});

  final AudiobookPlayer player;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final book = player.book;
    if (book == null) {
      return const SizedBox.shrink();
    }
    final chapter = player.chapter;
    final text = Theme.of(context).textTheme;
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
                  SizedBox(
                    height: 48,
                    child: Cover(
                      session: player.session,
                      kind: CoverKind.book,
                      id: book.id,
                    ),
                  ),
                  const SizedBox(width: Spacing.medium),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          book.shownTitle,
                          style: text.titleSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (chapter != null)
                          Text(
                            chapterName(context, chapter),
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
