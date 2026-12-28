import 'dart:math';

import 'package:bookserver/data/formula_text.dart';
import 'package:bookserver/data/sheet_functions.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Which functions are suggested for the formula typed into [line], and which arguments it is at.
class FormulaAssistant extends ChangeNotifier {
  FormulaAssistant({
    required this.line,
    required this.focus,
    required this.isTyped,
  }) {
    line.addListener(_lookAgain);
    focus.addListener(_lookAgain);
  }

  final TextEditingController line;
  final FocusNode focus;

  /// Whether the line holds something else than its cell.
  final bool Function() isTyped;
  var german = false;

  var _text = '';
  FormulaHelp? _help;
  var _suggestions = const <SheetFunction>[];
  var _chosen = 0;

  /// Whether the arrows chose among [suggestions], so that Enter takes one.
  var _isChosen = false;

  List<SheetFunction> get suggestions => _suggestions;

  /// Which of [suggestions] Tab takes.
  int get chosen => _chosen;

  /// The function whose arguments are typed, and which; null when the catalog describes none.
  ({SheetFunction function, int argument})? get call => switch (_help?.call) {
    final call? when call.function.isCommon && call.function.hasArguments =>
      call,
    _ => null,
  };

  void _lookAgain() {
    final isChanged = line.text != _text;
    _text = line.text;
    final cursor = line.selection;
    _help = focus.hasFocus && cursor.isValid && cursor.isCollapsed
        ? FormulaText(german: german).helpAt(_text, cursor.end)
        : null;
    // Moving the cursor through a formula suggests nothing: Tab would change it.
    if (isChanged || _help == null || _help!.suggestions.isEmpty) {
      _suggestions = isTyped() ? _help?.suggestions ?? const [] : const [];
      _chosen = 0;
      _isChosen = false;
    }
    notifyListeners();
  }

  void _close() {
    _suggestions = const [];
    notifyListeners();
  }

  /// Puts [function] in place of the word before the cursor.
  void take(SheetFunction function) {
    final (start, end) = (_help!.start, line.selection.end);
    final name = function.nameIn(german: german);
    final text = '$name(${function.hasArguments ? '' : ')'}';
    line.value = TextEditingValue(
      text: line.text.replaceRange(start, end, text),
      selection: TextSelection.collapsed(offset: start + text.length),
    );
    focus.requestFocus();
  }

  /// Whether [key] was for the suggestions.
  bool takesKey(LogicalKeyboardKey key) {
    if (_suggestions.isEmpty) {
      return false;
    }
    void move(int by) {
      _chosen = (_chosen + by) % _suggestions.length;
      _isChosen = true;
      notifyListeners();
    }

    switch (key) {
      case LogicalKeyboardKey.arrowDown:
        move(1);
      case LogicalKeyboardKey.arrowUp:
        move(-1);
      case LogicalKeyboardKey.tab
          when !HardwareKeyboard.instance.isShiftPressed:
        take(_suggestions[_chosen]);
      case LogicalKeyboardKey.escape:
        _close();
      default:
        return false;
    }
    return true;
  }

  /// Whether Enter took a suggestion.
  bool takesEnter() {
    if (_suggestions.isEmpty || !_isChosen) {
      return false;
    }
    take(_suggestions[_chosen]);
    return true;
  }

  @override
  void dispose() {
    line.removeListener(_lookAgain);
    focus.removeListener(_lookAgain);
    super.dispose();
  }
}

/// Shows what [assistant] knows below the line, [child], over the grid.
class FormulaAssist extends StatefulWidget {
  const FormulaAssist({
    super.key,
    required this.assistant,
    required this.child,
  });

  final FormulaAssistant assistant;
  final Widget child;

  @override
  State<FormulaAssist> createState() => _FormulaAssistState();
}

class _FormulaAssistState extends State<FormulaAssist> {
  final _link = LayerLink();
  final _overlay = OverlayPortalController();

  @override
  void initState() {
    super.initState();
    _overlay.show();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) => OverlayPortal(
      controller: _overlay,
      overlayChildBuilder: (context) => Align(
        alignment: Alignment.topLeft,
        child: CompositedTransformFollower(
          link: _link,
          showWhenUnlinked: false,
          targetAnchor: Alignment.bottomLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: min(room.maxWidth, 480)),
            child: ListenableBuilder(
              listenable: widget.assistant,
              builder: (context, _) => _help(context),
            ),
          ),
        ),
      ),
      child: CompositedTransformTarget(link: _link, child: widget.child),
    ),
  );

  Widget _help(BuildContext context) {
    final assistant = widget.assistant;
    final suggestions = assistant.suggestions;
    if (suggestions.isNotEmpty) {
      // Counts as a part of the line, which would otherwise lose its cursor to a click here.
      return TextFieldTapRegion(
        child: Material(
          elevation: 3,
          borderRadius: BorderRadius.circular(8),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (at, function) in suggestions.indexed)
                    _Suggestion(
                      function: function,
                      german: assistant.german,
                      isChosen: at == assistant.chosen,
                      onTap: () => assistant.take(function),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return switch (assistant.call) {
      null => const SizedBox.shrink(),
      (:final function, :final argument) => IgnorePointer(
        child: Material(
          elevation: 3,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.all(Spacing.small),
            child: _arguments(context, function, argument),
          ),
        ),
      ),
    };
  }

  Widget _arguments(BuildContext context, SheetFunction function, int at) {
    final names = [
      for (final name in context.t(function.arguments).split(';')) name.trim(),
    ];
    final last = names.where((name) => name != '…').length;
    final now = at < last || function.repeats == 0
        ? at
        : last - function.repeats + (at - last) % function.repeats;
    final assistant = widget.assistant;
    final separator = FormulaText(german: assistant.german).separator;
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: '${function.nameIn(german: assistant.german)}('),
          for (final (index, name) in names.indexed) ...[
            if (index > 0) TextSpan(text: '$separator '),
            TextSpan(
              text: name,
              style: index == now
                  ? const TextStyle(fontWeight: FontWeight.bold)
                  : null,
            ),
          ],
          const TextSpan(text: ')'),
        ],
      ),
      style: Theme.of(context).textTheme.bodySmall,
    );
  }
}

class _Suggestion extends StatefulWidget {
  const _Suggestion({
    required this.function,
    required this.german,
    required this.isChosen,
    required this.onTap,
  });

  final SheetFunction function;
  final bool german;
  final bool isChosen;
  final VoidCallback onTap;

  @override
  State<_Suggestion> createState() => _SuggestionState();
}

class _SuggestionState extends State<_Suggestion> {
  @override
  void didUpdateWidget(_Suggestion old) {
    super.didUpdateWidget(old);
    if (widget.isChosen && !old.isChosen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          Scrollable.ensureVisible(
            context,
            alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
            alignment: 0.5,
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (:function, :isChosen) = (
      function: widget.function,
      isChosen: widget.isChosen,
    );
    return Semantics(
      selected: isChosen,
      child: InkWell(
        // The line keeps the cursor.
        canRequestFocus: false,
        onTap: widget.onTap,
        child: Container(
          color: isChosen ? theme.colorScheme.secondaryContainer : null,
          padding: const EdgeInsets.symmetric(
            horizontal: Spacing.medium,
            vertical: Spacing.small,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                function.nameIn(german: widget.german),
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (function.isCommon)
                Text(
                  context.t(function.description),
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
