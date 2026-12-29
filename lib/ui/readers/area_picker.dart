import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// Lies over a reader's pages and hands [onPicked] the area the user drags over, in its own
/// coordinates; until then it says what to do, and the pages under it get no touch.
class AreaPicker extends StatefulWidget {
  const AreaPicker({super.key, required this.onPicked});

  final ValueChanged<Rect> onPicked;

  @override
  State<AreaPicker> createState() => _AreaPickerState();
}

class _AreaPickerState extends State<AreaPicker> {
  Offset? _from;
  Offset? _to;

  Rect? get _area => switch ((_from, _to)) {
    (final from?, final to?) => Rect.fromPoints(from, to),
    _ => null,
  };

  void _clear() => setState(() => _from = _to = null);

  void _ended() {
    final area = _area;
    _clear();
    if (area != null) {
      widget.onPicked(area);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.precise,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // The area starts where the finger came down, not where it was first known to drag.
        dragStartBehavior: DragStartBehavior.down,
        onPanStart: (details) => setState(() => _from = details.localPosition),
        onPanUpdate: (details) => setState(() => _to = details.localPosition),
        onPanEnd: (_) => _ended(),
        onPanCancel: _clear,
        child: Stack(
          children: [
            if (_area case final area?)
              Positioned.fromRect(
                rect: area,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.2),
                    border: Border.all(color: colors.primary, width: 2),
                  ),
                ),
              )
            else
              Center(
                child: Material(
                  color: colors.inverseSurface,
                  borderRadius: BorderRadius.circular(Spacing.small),
                  child: Padding(
                    padding: const EdgeInsets.all(Spacing.medium),
                    child: Text(
                      context.t('reader.annotation_area_hint'),
                      style: TextStyle(color: colors.onInverseSurface),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
