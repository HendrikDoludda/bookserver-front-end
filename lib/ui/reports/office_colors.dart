import 'dart:math';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The colours offered in Office files, those of Word's highlighter: each text's key and its opaque
/// ARGB value.
const officeColors = [
  ('reports.color_yellow', 0xFFFFFF00),
  ('reports.color_bright_green', 0xFF00FF00),
  ('reports.color_turquoise', 0xFF00FFFF),
  ('reports.color_pink', 0xFFFF00FF),
  ('reports.color_blue', 0xFF0000FF),
  ('reports.color_red', 0xFFFF0000),
  ('reports.color_dark_blue', 0xFF000080),
  ('reports.color_teal', 0xFF008080),
  ('reports.color_green', 0xFF008000),
  ('reports.color_violet', 0xFF800080),
  ('reports.color_dark_red', 0xFF800000),
  ('reports.color_dark_yellow', 0xFF808000),
  ('reports.color_dark_grey', 0xFF808080),
  ('reports.color_light_grey', 0xFFC0C0C0),
  ('reports.color_black', 0xFF000000),
];

/// A button that opens the [officeColors], with [now] marked.
class OfficeColorButton extends StatefulWidget {
  const OfficeColorButton({
    super.key,
    required this.icon,
    required this.tooltipKey,
    required this.now,
    required this.onChosen,
  });

  final IconData icon;
  final String tooltipKey;

  /// Null for none, which can be chosen too.
  final int? now;

  /// Null while nothing can be coloured.
  final ValueChanged<int?>? onChosen;

  @override
  State<OfficeColorButton> createState() => _OfficeColorButtonState();
}

class _OfficeColorButtonState extends State<OfficeColorButton> {
  final _menu = MenuController();

  void _choose(int? color) {
    _menu.close();
    widget.onChosen?.call(color);
  }

  @override
  Widget build(BuildContext context) => MenuAnchor(
    controller: _menu,
    menuChildren: [
      Padding(
        padding: const EdgeInsets.all(Spacing.small),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var from = 0; from < officeColors.length; from += 5)
              Row(
                children: [
                  for (final (key, color) in officeColors.skip(from).take(5))
                    IconButton(
                      tooltip: context.t(key),
                      isSelected: widget.now == color,
                      onPressed: () => _choose(color),
                      icon: _Swatch(color, isChosen: widget.now == color),
                    ),
                ],
              ),
            TextButton(
              onPressed: () => _choose(null),
              child: Text(context.t('reports.color_none')),
            ),
          ],
        ),
      ),
    ],
    child: IconButton(
      icon: Icon(widget.icon),
      tooltip: context.t(widget.tooltipKey),
      onPressed: widget.onChosen == null
          ? null
          : () => _menu.isOpen ? _menu.close() : _menu.open(),
    ),
  );
}

class _Swatch extends StatelessWidget {
  const _Swatch(this.argb, {required this.isChosen});

  final int argb;
  final bool isChosen;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        color: Color(argb),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: isChosen ? colors.primary : colors.outline,
          width: isChosen ? 3 : 1,
        ),
      ),
    );
  }
}

const _black = Color(0xFF000000);
const _white = Color(0xFFFFFFFF);

/// The colour a file has as [argb].
Color? colorInFile(int? argb) => argb == null ? null : Color(argb);

/// The colour for a text on [background]: the one [wanted] if it can be read there, else the
/// [usual], else black or white. A file's colours were chosen for white paper, not for dark mode.
Color readableOn(Color background, {Color? wanted, Color? usual}) {
  final behind = background.computeLuminance();
  double contrast(Color color) {
    final own = color.computeLuminance();
    return (max(own, behind) + 0.05) / (min(own, behind) + 0.05);
  }

  if (wanted != null && contrast(wanted) >= 3) {
    return wanted;
  }
  return usual ?? (contrast(_black) >= contrast(_white) ? _black : _white);
}
