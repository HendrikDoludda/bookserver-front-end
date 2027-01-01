import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/media/media_names.dart';
import 'package:bookserver/ui/player/player_controller.dart';
import 'package:material_ui/material_ui.dart';

/// The player's ⋮ menu: the item's versions while it has several, the quality to play at where the
/// server converts, the speed, and Info about what plays.
class PlayerMenu extends StatelessWidget {
  const PlayerMenu({
    super.key,
    required this.player,
    required this.onVersion,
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

  /// Takes the id of the version chosen.
  final ValueChanged<String> onVersion;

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
    final offered = bitrates.where(player.isLower).toList();
    final cap = player.mediaServers.maxBitrate;
    // A video converted for a slow device is none of the qualities, so that Original can be picked.
    final quality = player.converting
        ? null
        : cap == null || player.isLower(cap)
        ? cap ?? original
        : original;
    return MenuAnchor(
      onOpen: onOpen,
      onClose: onClose,
      menuChildren: [
        if (player.versions.length > 1)
          SubmenuButton(
            leadingIcon: const Icon(Icons.video_file),
            menuChildren: [
              for (final version in player.versions)
                RadioMenuButton<String>(
                  value: version.id,
                  groupValue: player.playback?.sourceId,
                  onChanged: (_) => onVersion(version.id),
                  child: Text(versionText(context, version)),
                ),
            ],
            child: Text(context.t('player.version')),
          ),
        if (player.converts && (offered.isNotEmpty || player.converting))
          SubmenuButton(
            leadingIcon: const Icon(Icons.high_quality),
            menuChildren: [
              for (final bitrate in [original, ...offered])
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

/// [version] in one line: what its file's name sets it apart by, its picture and its bitrate, each
/// once — Director's Cut · 4K · HEVC · HDR10 · 45.2 Mbit/s.
String versionText(BuildContext context, PlaybackVersion version) {
  final file = version.file;
  return {
    ?version.name,
    ?resolutionName(file.width, file.height),
    if (file.videoCodec case final codec?) codecName(codec),
    ?file.hdr,
    if (file.bitrate case final bitrate?) bitrateText(context, bitrate),
  }.join(' · ');
}

/// [bitrate], in bits a second, in megabits with one decimal.
String bitrateText(BuildContext context, int bitrate) => context.t(
  'player.bitrate_mbps',
  {'mbps': context.number((bitrate / 100000).round() / 10)},
);

/// A speed as the player names it: Normal, or 1.5×.
String rateText(BuildContext context, double rate) => rate == 1
    ? context.t('player.speed_normal')
    : context.t('player.speed_rate', {'rate': context.number(rate)});
