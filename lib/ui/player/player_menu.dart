import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/player/player_controller.dart';
import 'package:material_ui/material_ui.dart';

/// The player's ⋮ menu: the quality to play at, the speed, and Info about what plays.
class PlayerMenu extends StatelessWidget {
  const PlayerMenu({
    super.key,
    required this.player,
    required this.onQuality,
    required this.onRate,
    required this.onInfo,
    this.onOpen,
    this.onClose,
  });

  /// The caps offered, in bits a second: whole megabits, from a fast connection's to a slow
  /// phone network's.
  static const bitrates = [
    20000000,
    10000000,
    8000000,
    4000000,
    2000000,
    1000000,
  ];

  /// The speeds offered: a quarter step either way, from half to twice the normal.
  static const rates = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];

  final PlayerController player;

  /// Takes the cap chosen in bits a second; null is the original.
  final ValueChanged<int?> onQuality;

  /// Takes the speed chosen; null leaves Speed out.
  final ValueChanged<double>? onRate;
  final VoidCallback onInfo;
  final VoidCallback? onOpen;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    // A radio button's group can't tell a null choice from none, so the original is 0.
    const original = 0;
    // A video converted for a slow device is none of the qualities, so that Original can be picked.
    final quality = player.converting
        ? null
        : player.mediaServers.maxBitrate ?? original;
    return MenuAnchor(
      onOpen: onOpen,
      onClose: onClose,
      menuChildren: [
        SubmenuButton(
          leadingIcon: const Icon(Icons.high_quality),
          menuChildren: [
            for (final bitrate in [original, ...bitrates])
              RadioMenuButton<int>(
                value: bitrate,
                groupValue: quality,
                onChanged: (chosen) =>
                    onQuality(chosen == original ? null : chosen),
                child: Text(
                  bitrate == original
                      ? context.t('player.quality_original')
                      : context.t('player.quality_bitrate', {
                          'mbps': '${bitrate ~/ 1000000}',
                        }),
                ),
              ),
          ],
          child: Text(context.t('player.quality')),
        ),
        if (onRate case final onRate?)
          SubmenuButton(
            leadingIcon: const Icon(Icons.speed),
            menuChildren: [
              for (final rate in rates)
                RadioMenuButton<double>(
                  value: rate,
                  groupValue: player.rate,
                  onChanged: (chosen) => onRate(chosen ?? 1),
                  child: Text(rateText(context, rate)),
                ),
            ],
            child: Text(context.t('player.speed')),
          ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.info_outline),
          onPressed: onInfo,
          child: Text(context.t('player.info')),
        ),
      ],
      builder: (context, menu, _) => IconButton(
        icon: const Icon(Icons.more_vert),
        tooltip: context.t('player.more'),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }
}

/// A speed as the player names it: Normal, or 1.5×.
String rateText(BuildContext context, double rate) => rate == 1
    ? context.t('player.speed_normal')
    : context.t('player.speed_rate', {'rate': context.number(rate)});
