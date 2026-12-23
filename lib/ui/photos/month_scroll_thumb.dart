import 'dart:math' as math;

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/photos/timeline_layout.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A handle at the edge of a timeline that shows how far it is scrolled: dragged, it scrolls along
/// the whole timeline and names the month it is at. Nothing while everything fits on the screen.
class MonthScrollThumb extends StatefulWidget {
  const MonthScrollThumb({
    super.key,
    required this.controller,
    required this.layout,
    required this.onLeft,
    required this.onDragging,
  });

  final ScrollController controller;
  final TimelineLayout layout;

  /// Whether it lies at the left edge rather than the right.
  final bool onLeft;

  /// Told when a drag starts and when it ends.
  final ValueChanged<bool> onDragging;

  @override
  State<MonthScrollThumb> createState() => _MonthScrollThumbState();
}

class _MonthScrollThumbState extends State<MonthScrollThumb> {
  var _dragging = false;

  /// Where on the handle the drag took hold.
  var _grip = 0.0;

  void _setDragging(bool dragging) {
    setState(() => _dragging = dragging);
    widget.onDragging(dragging);
  }

  String _monthText(BuildContext context, int month) {
    final date = widget.layout.months[month].month;
    return MaterialLocalizations.of(context)
        .formatMonthYear(DateTime(date.year, date.month));
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        // The grid is laid out after this is built the first time; it then notifies.
        if (!controller.hasClients ||
            !controller.position.hasContentDimensions ||
            controller.position.maxScrollExtent <= 0) {
          return const SizedBox.shrink();
        }
        return _thumb(context, controller.position, constraints.maxHeight);
      },
    ),
  );

  Widget _thumb(BuildContext context, ScrollPosition position, double height) {
    final layout = widget.layout;
    final colors = Theme.of(context).colorScheme;
    final room = math.max(1.0, height - Photos.thumbHeight);
    final share = (position.pixels / position.maxScrollExtent).clamp(0.0, 1.0);
    // The month at the same share of the screen as of the timeline, so the last one is reached.
    final month = layout.monthAt(
      position.pixels + share * position.viewportDimension,
    );
    final text = _monthText(context, month);
    void jumpToMonth(int month) => position.jumpTo(
      math.min(layout.topOf(month), position.maxScrollExtent),
    );
    final top = layout.monthAt(position.pixels);
    final older =
        top + 1 < layout.months.length &&
        position.pixels < position.maxScrollExtent;
    final newer = position.pixels > 0;
    final handle = Semantics(
      slider: true,
      label: context.t('photos.scroll_months'),
      value: _monthText(context, top),
      increasedValue: older ? _monthText(context, top + 1) : null,
      decreasedValue: newer ? _monthText(context, math.max(0, top - 1)) : null,
      onIncrease: older ? () => jumpToMonth(top + 1) : null,
      onDecrease: newer ? () => jumpToMonth(math.max(0, top - 1)) : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragStart: (details) {
          _grip = details.localPosition.dy;
          _setDragging(true);
        },
        onVerticalDragUpdate: (details) {
          final track = context.findRenderObject()! as RenderBox;
          final at = track.globalToLocal(details.globalPosition).dy - _grip;
          position.jumpTo(
            (at / room).clamp(0.0, 1.0) * position.maxScrollExtent,
          );
        },
        onVerticalDragEnd: (_) => _setDragging(false),
        onVerticalDragCancel: () {
          if (_dragging) {
            _setDragging(false);
          }
        },
        child: SizedBox(
          width: Widths.letterBar,
          height: Photos.thumbHeight,
          child: Center(
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: colors.primary,
                shape: const StadiumBorder(),
              ),
              child: const SizedBox(
                width: Spacing.small,
                height: Photos.thumbHeight - Spacing.small,
              ),
            ),
          ),
        ),
      ),
    );
    final label = ExcludeSemantics(
      child: Material(
        color: colors.inverseSurface,
        shape: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Spacing.medium,
            vertical: Spacing.small,
          ),
          child: Text(text, style: TextStyle(color: colors.onInverseSurface)),
        ),
      ),
    );
    return Stack(
      children: [
        Positioned(
          top: share * room,
          left: widget.onLeft ? 0 : null,
          right: widget.onLeft ? null : 0,
          child: Row(
            textDirection: widget.onLeft
                ? TextDirection.rtl
                : TextDirection.ltr,
            mainAxisSize: MainAxisSize.min,
            children: [if (_dragging) label, handle],
          ),
        ),
      ],
    );
  }
}
