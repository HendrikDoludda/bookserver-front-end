import 'dart:async';

import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/media/media_about.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// [episode] as Next episode names it: its season and number, and its title.
String nextEpisodeName(BuildContext context, MediaItem episode) =>
    episode.season != null && episode.number != null
    ? '${episodeCode(context, episode)} · ${episode.title}'
    : episode.title;

/// At an episode's end: the next one, which plays when the count reaches 0, with Play now and
/// Cancel.
class NextEpisodeCountdown extends StatefulWidget {
  const NextEpisodeCountdown({
    super.key,
    required this.episode,
    required this.onPlay,
    required this.onCancel,
  });

  final MediaItem episode;
  final VoidCallback onPlay;
  final VoidCallback onCancel;

  /// How long it counts down: time to reach Cancel, short enough not to wait for nothing.
  static const seconds = 10;

  @override
  State<NextEpisodeCountdown> createState() => _NextEpisodeCountdownState();
}

class _NextEpisodeCountdownState extends State<NextEpisodeCountdown> {
  var _left = NextEpisodeCountdown.seconds;
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_left <= 1) {
        _tick.cancel();
        widget.onPlay();
      } else {
        setState(() => _left--);
      }
    });
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(Spacing.medium),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: Widths.sidePanel),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.t('player.next_episode'), style: text.titleSmall),
              const SizedBox(height: Spacing.small),
              Text(
                nextEpisodeName(context, widget.episode),
                style: text.titleMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              Semantics(
                liveRegion: true,
                child: Text(
                  context.t('player.next_in', {
                    'seconds': context.number(_left),
                  }),
                  style: text.bodySmall,
                ),
              ),
              const SizedBox(height: Spacing.medium),
              Wrap(
                spacing: Spacing.small,
                runSpacing: Spacing.small,
                children: [
                  FilledButton.icon(
                    onPressed: () {
                      _tick.cancel();
                      widget.onPlay();
                    },
                    icon: const Icon(Icons.skip_next),
                    label: Text(context.t('player.play_now')),
                  ),
                  TextButton(
                    onPressed: () {
                      _tick.cancel();
                      widget.onCancel();
                    },
                    child: Text(
                      MaterialLocalizations.of(context).cancelButtonLabel,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
