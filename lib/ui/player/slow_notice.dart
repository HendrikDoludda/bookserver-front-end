import 'dart:async';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/player/player_controller.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// On a device too slow for the video: the offer to play it converted by the server, or that the
/// server doesn't. It shows whether the other controls do or not, under the bar at the top, clear
/// of Skip and the next episode at the bottom.
class SlowNoticeCard extends StatelessWidget {
  const SlowNoticeCard({super.key, required this.player});

  final PlayerController player;

  /// Room for the bar over it.
  static const _belowBar = 56.0;

  @override
  Widget build(BuildContext context) {
    final notice = player.slowNotice;
    if (notice == null || player.problem != null) {
      return const SizedBox.shrink();
    }
    return SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            Spacing.medium,
            _belowBar,
            Spacing.medium,
            0,
          ),
          child: Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Spacing.medium,
                vertical: Spacing.small,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      context.t(switch (notice) {
                        SlowNotice.offered => 'player.slow',
                        SlowNotice.refused => 'player.slow_refused',
                      }),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: Spacing.small,
                    children: switch (notice) {
                      SlowNotice.offered => [
                        FilledButton(
                          onPressed: () => unawaited(player.playConverted()),
                          child: Text(context.t('player.slow_convert')),
                        ),
                        TextButton(
                          onPressed: player.keepAsItIs,
                          child: Text(context.t('player.slow_keep')),
                        ),
                      ],
                      SlowNotice.refused => [
                        TextButton(
                          onPressed: player.keepAsItIs,
                          child: Text(
                            MaterialLocalizations.of(context).okButtonLabel,
                          ),
                        ),
                      ],
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
