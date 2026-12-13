import 'dart:async';

import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/media/media_names.dart';
import 'package:bookserver/ui/player/player_controller.dart';
import 'package:bookserver/ui/player/player_panel.dart';
import 'package:material_ui/material_ui.dart';

/// Opens the Audio & subtitles panel over the video.
Future<void> showTracksPanel(BuildContext context, PlayerController player) =>
    showPlayerPanel(context, (context) => TracksPanel(player: player));

/// The audio tracks and subtitles to choose from, each by its language with its details, and how
/// much earlier or later the sound and the subtitle play. It stays open after a choice.
class TracksPanel extends StatelessWidget {
  const TracksPanel({super.key, required this.player});

  final PlayerController player;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: player,
    builder: (context, _) {
      final subtitle = player.movableSubtitle;
      return ListView(
        shrinkWrap: true,
        children: [
          PanelHeading(context.t('player.audio')),
          for (final track in player.audio)
            _TrackTile(
              track: track,
              chosen: track.index == player.audioIndex,
              onTap: () => unawaited(player.chooseAudio(track)),
            ),
          _OffsetTile(
            label: context.t('player.audio_offset'),
            offset: player.audioDelay,
            onChanged: (delay) => unawaited(player.setAudioDelay(delay)),
          ),
          if (player.subtitles.isNotEmpty) ...[
            const Divider(),
            PanelHeading(context.t('player.subtitles')),
            ListTile(
              leading: _Tick(chosen: player.subtitleIndex == null),
              title: Text(context.t('player.subtitles_off')),
              selected: player.subtitleIndex == null,
              onTap: () => unawaited(player.chooseSubtitle(null)),
            ),
            for (final track in player.subtitles)
              _TrackTile(
                track: track,
                chosen: track.index == player.subtitleIndex,
                onTap: () => unawaited(player.chooseSubtitle(track)),
              ),
            if (subtitle != null)
              _OffsetTile(
                label: context.t('player.subtitle_offset'),
                offset: player.subtitleDelay,
                onChanged: (delay) => unawaited(player.setSubtitleDelay(delay)),
              ),
          ],
        ],
      );
    },
  );
}

/// A track's name in the panel: its language in that language, or the server's title for it
/// without one.
String trackName(PlaybackTrack track) => switch (track.language) {
  // `und` is the code for a language nobody set.
  final language? when language != 'und' => languageName(language),
  _ => track.title,
};

/// What the panel tells of a track under its name: its own name, its format, its channels and the
/// file's marks for it — Commentary · AC3 5.1 · Default; null when there is none of it.
String? trackDetails(BuildContext context, PlaybackTrack track) {
  final format = [
    if (track.codec case final codec?) codecName(codec),
    if (track.channels case final channels?) channelsName(channels),
  ].join(' ');
  final details = [
    ?track.name,
    if (format.isNotEmpty) format,
    if (track.isDefault) context.t('player.track_default'),
    if (track.forced) context.t('player.track_forced'),
    if (track.hearingImpaired) context.t('player.track_sdh'),
    if (track.isExternal) context.t('player.track_external'),
  ];
  return details.isEmpty ? null : details.join(' · ');
}

/// The tick before the chosen row; room for one before the rest, so their names line up.
class _Tick extends StatelessWidget {
  const _Tick({required this.chosen});

  final bool chosen;

  @override
  Widget build(BuildContext context) => Icon(chosen ? Icons.check : null);
}

class _TrackTile extends StatelessWidget {
  const _TrackTile({
    required this.track,
    required this.chosen,
    required this.onTap,
  });

  final PlaybackTrack track;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final details = trackDetails(context, track);
    return ListTile(
      leading: _Tick(chosen: chosen),
      title: Text(trackName(track)),
      subtitle: details == null ? null : Text(details),
      selected: chosen,
      onTap: onTap,
    );
  }
}

/// How much earlier or later a track plays, a step at a time either way, and back to none.
class _OffsetTile extends StatelessWidget {
  const _OffsetTile({
    required this.label,
    required this.offset,
    required this.onChanged,
  });

  final String label;
  final Duration offset;
  final ValueChanged<Duration> onChanged;

  @override
  Widget build(BuildContext context) {
    const step = PlayerController.delayStep;
    const max = PlayerController.maxDelay;
    final seconds = context.number(offset.inMilliseconds.abs() / 1000);
    return ListTile(
      leading: const _Tick(chosen: false),
      title: Text(label),
      subtitle: Text(switch (offset) {
        Duration.zero => context.t('player.offset_none'),
        _ when offset.isNegative => context.t('player.offset_earlier', {
          'seconds': seconds,
        }),
        _ => context.t('player.offset_later', {'seconds': seconds}),
      }),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(Icons.remove),
            tooltip: context.t('player.earlier'),
            onPressed: offset > -max ? () => onChanged(offset - step) : null,
          ),
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: context.t('player.later'),
            onPressed: offset < max ? () => onChanged(offset + step) : null,
          ),
          IconButton(
            icon: const Icon(Icons.restart_alt),
            tooltip: context.t('player.offset_reset'),
            onPressed: offset == Duration.zero
                ? null
                : () => onChanged(Duration.zero),
          ),
        ],
      ),
    );
  }
}
