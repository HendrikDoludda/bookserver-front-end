import 'dart:async';

import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/music_queue.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/audiobook/audiobook_screen.dart';
import 'package:bookserver/ui/duration_text.dart';
import 'package:bookserver/ui/music/album_cover.dart';
import 'package:bookserver/ui/music/music_names.dart';
import 'package:bookserver/ui/music/track_row.dart';
import 'package:bookserver/ui/player/player_panel.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The queue [player] has loaded: the track playing — its album's cover, title and artists — a
/// seek bar over it, Previous, play and pause, Next, shuffle and repeat, the sleep timer, and Up
/// next, the tracks coming, to jump to or take out.
class NowPlayingScreen extends StatelessWidget {
  const NowPlayingScreen({super.key, required this.player});

  final AudiobookPlayer player;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: player,
    builder: (context, _) {
      final track = player.track;
      return Scaffold(
        appBar: AppBar(
          title: Text(context.t('player.now_playing')),
          actions: [
            if (player.queue != null)
              IconButton(
                icon: const Icon(Icons.queue_music),
                tooltip: context.t('music.up_next'),
                onPressed: () =>
                    showPlayerPanel(context, (_) => UpNext(player: player)),
              ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: Widths.form),
              child: Padding(
                padding: const EdgeInsets.all(Spacing.medium),
                child: Column(
                  children: [
                    if (track != null)
                      Expanded(
                        child: Center(
                          child: AlbumCover(
                            session: player.session,
                            albumId: track.albumId,
                            downloads: player.downloads,
                          ),
                        ),
                      ),
                    const SizedBox(height: Spacing.medium),
                    ..._state(context),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  List<Widget> _state(BuildContext context) {
    final queue = player.queue;
    final track = player.track;
    if (player.failed) {
      return [Text(context.t('player.audio_failed'))];
    }
    if (player.loading || queue == null || track == null) {
      return [const LinearProgressIndicator()];
    }
    final text = Theme.of(context).textTheme;
    return [
      Text(
        track.title,
        style: text.titleMedium,
        textAlign: TextAlign.center,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      Text(
        trackArtistNames(context, track),
        style: text.bodyMedium,
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      const SizedBox(height: Spacing.small),
      AudiobookSeekBar(player: player),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            isSelected: queue.shuffled,
            icon: const Icon(Icons.shuffle),
            tooltip: context.t('music.shuffle'),
            onPressed: () => unawaited(player.setShuffle(on: !queue.shuffled)),
          ),
          IconButton(
            icon: const Icon(Icons.skip_previous),
            tooltip: context.t('music.previous'),
            onPressed: () => unawaited(player.previous()),
          ),
          IconButton.filled(
            iconSize: 48,
            icon: Icon(player.playing ? Icons.pause : Icons.play_arrow),
            tooltip: context.t(player.playing ? 'player.pause' : 'player.play'),
            onPressed: () =>
                unawaited(player.playing ? player.pause() : player.play()),
          ),
          IconButton(
            icon: const Icon(Icons.skip_next),
            tooltip: context.t('music.next'),
            onPressed: queue.nextIndex == null
                ? null
                : () => unawaited(player.next()),
          ),
          IconButton(
            isSelected: queue.repeat != QueueRepeat.off,
            icon: Icon(
              queue.repeat == QueueRepeat.one ? Icons.repeat_one : Icons.repeat,
            ),
            tooltip: context.t(switch (queue.repeat) {
              QueueRepeat.off => 'music.repeat_off',
              QueueRepeat.all => 'music.repeat_all',
              QueueRepeat.one => 'music.repeat_one',
            }),
            onPressed: () => player.setRepeat(switch (queue.repeat) {
              QueueRepeat.off => QueueRepeat.all,
              QueueRepeat.all => QueueRepeat.one,
              QueueRepeat.one => QueueRepeat.off,
            }),
          ),
        ],
      ),
      Tooltip(
        message: context.t('player.sleep_timer'),
        child: TextButton.icon(
          icon: Icon(
            player.sleepLeft != null || player.sleepsAtChapterEnd
                ? Icons.bedtime
                : Icons.bedtime_outlined,
          ),
          label: Text(switch (player.sleepLeft) {
            final left? => durationText(left),
            null when player.sleepsAtChapterEnd => context.t(
              sleepAtEndKey(player),
            ),
            null => context.t('player.sleep_timer'),
          }),
          onPressed: () =>
              showPlayerPanel(context, (_) => AudiobookSleep(player: player)),
        ),
      ),
    ];
  }
}

/// The queue's tracks after the one playing, in the order they play; choosing one plays it, and
/// its button takes it out.
class UpNext extends StatelessWidget {
  const UpNext({super.key, required this.player});

  final AudiobookPlayer player;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: player,
    builder: (context, _) {
      final queue = player.queue;
      final coming = queue?.upNext ?? const <QueueEntry>[];
      final first = (queue?.index ?? 0) + 1;
      return ListView(
        shrinkWrap: true,
        children: [
          PanelHeading(context.t('music.up_next')),
          for (final (offset, entry) in coming.indexed)
            TrackRow(
              key: ObjectKey(entry),
              track: entry.track,
              leading: SizedBox(
                width: 40,
                child: AlbumCover(
                  session: player.session,
                  albumId: entry.track.albumId,
                  downloads: player.downloads,
                ),
              ),
              onTap: () => unawaited(player.playEntry(first + offset)),
              action: IconButton(
                icon: const Icon(Icons.remove_circle_outline),
                tooltip: context.t('music.queue_remove'),
                onPressed: () => unawaited(player.removeFromQueue(entry)),
              ),
            ),
        ],
      );
    },
  );
}
