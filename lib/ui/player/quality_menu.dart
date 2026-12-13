import 'package:bookserver/i18n/catalog.dart';
import 'package:material_ui/material_ui.dart';

/// The player's choice of quality: "Original", or a cap on the bits a second the server converts
/// the video down to.
class QualityMenu extends StatelessWidget {
  const QualityMenu({
    super.key,
    required this.chosen,
    required this.onChosen,
    this.onOpened,
    this.onCanceled,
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

  /// The cap playing; null is the original.
  final int? chosen;
  final ValueChanged<int?> onChosen;
  final VoidCallback? onOpened;
  final VoidCallback? onCanceled;

  @override
  Widget build(BuildContext context) {
    const original = 0;
    return PopupMenuButton<int>(
      tooltip: context.t('player.quality'),
      icon: const Icon(Icons.high_quality),
      onOpened: onOpened,
      onCanceled: onCanceled,
      onSelected: (value) => onChosen(value == original ? null : value),
      itemBuilder: (context) => [
        CheckedPopupMenuItem(
          value: original,
          checked: chosen == null,
          child: Text(context.t('player.quality_original')),
        ),
        for (final bitrate in bitrates)
          CheckedPopupMenuItem(
            value: bitrate,
            checked: chosen == bitrate,
            child: Text(
              context.t('player.quality_bitrate', {
                'mbps': '${bitrate ~/ 1000000}',
              }),
            ),
          ),
      ],
    );
  }
}
