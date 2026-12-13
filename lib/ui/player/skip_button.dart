import 'dart:async';

import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/platform.dart';
import 'package:bookserver/ui/player/next_episode.dart';
import 'package:bookserver/ui/player/player_controller.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// "Skip intro" or "Skip credits" while one runs, where the server knows their times: jumps to
/// its end; Next episode beside Skip credits; and at an episode's end the next one counting down,
/// unless [countdown] is off. It shows whether the other controls do or not — on the side of the
/// hand that holds a phone or a tablet, else bottom right.
class SkipButton extends StatelessWidget {
  const SkipButton({
    super.key,
    required this.player,
    this.countdown = true,
    this.onCancelCountdown,
  });

  final PlayerController player;
  final bool countdown;
  final VoidCallback? onCancelCountdown;

  /// Room for the bar under it.
  static const _aboveBar = 88.0;

  @override
  Widget build(BuildContext context) {
    final segment = player.details.segments
        .where((segment) => segment.contains(player.position))
        .firstOrNull;
    final next = player.nextEpisode;
    final Widget child;
    if (player.problem != null || player.opening) {
      return const SizedBox.shrink();
    } else if (next != null &&
        countdown &&
        player.engine.status.value.completed) {
      child = NextEpisodeCountdown(
        key: ValueKey(next.id),
        episode: next,
        onPlay: () => unawaited(player.playNext()),
        onCancel: onCancelCountdown ?? () {},
      );
    } else if (segment != null) {
      child = Wrap(
        spacing: Spacing.small,
        runSpacing: Spacing.small,
        children: [
          FilledButton.tonalIcon(
            onPressed: () => player.seek(segment.end),
            icon: const Icon(Icons.fast_forward),
            label: Text(
              context.t(switch (segment.kind) {
                SegmentKind.intro => 'player.skip_intro',
                SegmentKind.credits => 'player.skip_credits',
              }),
            ),
          ),
          if (segment.kind == SegmentKind.credits && next != null)
            FilledButton.icon(
              onPressed: () => unawaited(player.playNext()),
              icon: const Icon(Icons.skip_next),
              label: Text(context.t('player.next_episode')),
            ),
        ],
      );
    } else {
      return const SizedBox.shrink();
    }
    final left =
        isPhoneOrTablet() &&
        PreferencesScope.of(context).preferences.handedness == Handedness.left;
    return SafeArea(
      child: Align(
        alignment: left ? Alignment.bottomLeft : Alignment.bottomRight,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            Spacing.large,
            0,
            Spacing.large,
            _aboveBar,
          ),
          child: child,
        ),
      ),
    );
  }
}
