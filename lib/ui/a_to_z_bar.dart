import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The letters a library's series are listed under, one under the other in the list's order — `#`
/// first, or Z to A and `#` last when [reversed]: a tap on one, or a drag along the bar onto one,
/// jumps to its first series. A letter without series is greyed out and does nothing.
class AToZBar extends StatelessWidget {
  const AToZBar({
    super.key,
    required this.firstIndex,
    required this.onJump,
    this.reversed = false,
  });

  /// `#`, then A to Z.
  static final letters = [
    '#',
    for (var code = 0x41; code <= 0x5A; code++) String.fromCharCode(code),
  ];

  /// The index of each letter's first series; a letter without series is absent.
  final Map<String, int> firstIndex;

  /// Jumps to the series at an index.
  final ValueChanged<int> onJump;

  /// Whether the series' names run Z to A.
  final bool reversed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shown = reversed ? letters.reversed.toList() : letters;
    return LayoutBuilder(
      builder: (context, constraints) {
        // One detector for the whole bar, finding the letter from the position: a drag stays with
        // the detector it started on, so one per letter would never slide on to the next.
        void jumpAt(Offset position) {
          final slot = (position.dy / constraints.maxHeight * shown.length)
              .floor()
              .clamp(0, shown.length - 1);
          if (firstIndex[shown[slot]] case final index?) {
            onJump(index);
          }
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          // At the touch itself, not once it turns out a tap or a drag: a drag starts only past the
          // touch slop, a letter further down.
          onVerticalDragDown: (details) => jumpAt(details.localPosition),
          onVerticalDragUpdate: (details) => jumpAt(details.localPosition),
          child: SizedBox(
            width: Widths.letterBar,
            child: Column(
              children: [
                for (final letter in shown)
                  Expanded(
                    child: _Letter(
                      letter: letter,
                      index: firstIndex[letter],
                      onJump: onJump,
                      color: firstIndex.containsKey(letter)
                          ? theme.colorScheme.primary
                          : theme.disabledColor,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// One letter of the bar, as screen readers offer it: a button that jumps to its first series.
class _Letter extends StatelessWidget {
  const _Letter({
    required this.letter,
    required this.index,
    required this.onJump,
    required this.color,
  });

  final String letter;

  /// Its first series' index; null for a letter without series.
  final int? index;
  final ValueChanged<int> onJump;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final index = this.index;
    return Semantics(
      button: true,
      enabled: index != null,
      label: letter == '#'
          ? context.t('browse.jump_to_others')
          : context.t('browse.jump_to_letter', {'letter': letter}),
      onTap: index == null ? null : () => onJump(index),
      excludeSemantics: true,
      child: Center(
        // A short window gives each letter less than a line: it shrinks rather than overflow.
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            letter,
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: color),
          ),
        ),
      ),
    );
  }
}
