import 'dart:async';
import 'dart:ui';

import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/a_to_z_bar.dart';
import 'package:bookserver/ui/platform.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A list's order and filters in one line above it, [children], each an [OrderChoice] or a
/// [FilterChoice]; it scrolls sideways where it doesn't fit. While a filter is on, [onClear] takes
/// them all off; null while none is. It keeps the screen's [margin] unless what it lies in does.
class FilterBar extends StatelessWidget {
  const FilterBar({
    super.key,
    required this.children,
    required this.onClear,
    this.margin = true,
  });

  final List<Widget> children;
  final VoidCallback? onClear;
  final bool margin;

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.paddingOf(context);
    return ScrollConfiguration(
      // A mouse drags it too: its wheel turns the list, and a narrow window hides the last chips.
      behavior: ScrollConfiguration.of(context)
          .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: margin
            ? EdgeInsets.fromLTRB(
                safe.left + Spacing.medium,
                Spacing.small,
                safe.right + Spacing.medium,
                0,
              )
            : EdgeInsets.zero,
        child: Row(
          spacing: Spacing.small,
          children: [
            ...children,
            if (onClear case final onClear?)
              ActionChip(
                avatar: const Icon(Icons.close),
                label: Text(context.t('browse.clear_filters')),
                onPressed: onClear,
              ),
          ],
        ),
      ),
    );
  }
}

/// The chip that names a list's [order] and the [direction] it runs; its menu changes either. Each
/// choice goes to [onOrder] or [onDirection].
class OrderChoice<T extends Object> extends StatelessWidget {
  const OrderChoice({
    super.key,
    required this.values,
    required this.labelOf,
    required this.order,
    required this.direction,
    required this.onOrder,
    required this.onDirection,
  });

  final List<T> values;
  final String Function(T order) labelOf;
  final T order;
  final SortDirection direction;
  final ValueChanged<T> onOrder;
  final ValueChanged<SortDirection> onDirection;

  Future<void> _choose(BuildContext context) async {
    final chosen = await _showMenuUnder<Object>(context, [
      for (final value in values)
        CheckedPopupMenuItem(
          value: value,
          checked: value == order,
          child: Text(labelOf(value)),
        ),
      const PopupMenuDivider(),
      for (final value in SortDirection.values)
        CheckedPopupMenuItem(
          value: value,
          checked: value == direction,
          child: Text(
            context.t(switch (value) {
              SortDirection.ascending => 'browse.sort_ascending',
              SortDirection.descending => 'browse.sort_descending',
            }),
          ),
        ),
    ]);
    if (chosen is T && chosen != order) {
      onOrder(chosen);
    } else if (chosen is SortDirection && chosen != direction) {
      onDirection(chosen);
    }
  }

  @override
  Widget build(BuildContext context) => _DropdownChip(
    name: context.t('browse.sort_by'),
    icon: switch (direction) {
      SortDirection.ascending => Icons.arrow_upward,
      SortDirection.descending => Icons.arrow_downward,
    },
    label: labelOf(order),
    selected: false,
    onPressed: () => unawaited(_choose(context)),
  );
}

/// The chip of one filter: its [name], or the value [chosen] of [values]. Its menu lists them under
/// All, which chooses null — no filter; more than [mostInMenu] open in a dialog to search. Without
/// values to choose from it isn't there.
class FilterChoice<T extends Object> extends StatelessWidget {
  const FilterChoice({
    super.key,
    required this.name,
    required this.values,
    required this.labelOf,
    required this.chosen,
    required this.onChosen,
  });

  // As many fit a phone's screen without scrolling.
  static const mostInMenu = 12;

  final String name;
  final List<T> values;
  final String Function(T value) labelOf;
  final T? chosen;
  final ValueChanged<T?> onChosen;

  Future<void> _choose(BuildContext context) async {
    // In a record, as a null alone is a menu closed without a choice.
    final choice = values.length > mostInMenu
        ? await showDialog<(T?,)>(
            context: context,
            builder: (_) => _SearchedChoices<T>(
              name: name,
              values: values,
              labelOf: labelOf,
              chosen: chosen,
            ),
          )
        : await _showMenuUnder<(T?,)>(context, [
            for (final value in [null, ...values])
              CheckedPopupMenuItem(
                value: (value,),
                checked: value == chosen,
                child: Text(
                  value == null ? context.t('browse.show_all') : labelOf(value),
                ),
              ),
          ]);
    if (choice case (final value,) when value != chosen) {
      onChosen(value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chosen = this.chosen;
    if (values.isEmpty && chosen == null) {
      return const SizedBox.shrink();
    }
    return _DropdownChip(
      name: name,
      label: chosen == null ? name : labelOf(chosen),
      selected: chosen != null,
      onPressed: () => unawaited(_choose(context)),
    );
  }
}

/// The choice between all of a list, only what the user hasn't finished, and only what they have.
class ReadChoice extends StatelessWidget {
  const ReadChoice({super.key, required this.chosen, required this.onChosen});

  final ReadFilter chosen;
  final ValueChanged<ReadFilter> onChosen;

  @override
  Widget build(BuildContext context) => FilterChoice<ReadFilter>(
    name: context.t('browse.progress'),
    values: const [ReadFilter.unfinished, ReadFilter.finished],
    labelOf: (read) => context.t(switch (read) {
      ReadFilter.all => 'browse.show_all',
      ReadFilter.unfinished => 'browse.show_unfinished',
      ReadFilter.finished => 'browse.show_finished',
    }),
    chosen: chosen == ReadFilter.all ? null : chosen,
    onChosen: (read) => onChosen(read ?? ReadFilter.all),
  );
}

class _DropdownChip extends StatelessWidget {
  const _DropdownChip({
    required this.name,
    required this.label,
    required this.selected,
    required this.onPressed,
    this.icon,
  });

  /// What it chooses, also while [label] shows the choice.
  final String name;
  final String label;
  final bool selected;
  final VoidCallback onPressed;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => FilterChip(
    avatar: switch (icon) {
      final icon? => Icon(icon),
      null => null,
    },
    label: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: Widths.filterLabel),
          child: Text(label, overflow: TextOverflow.ellipsis),
        ),
        const Icon(Icons.arrow_drop_down),
      ],
    ),
    tooltip: name,
    selected: selected,
    showCheckmark: false,
    onSelected: (_) => onPressed(),
  );
}

/// Shows a menu of [items] under the widget of [context], and answers the value chosen; null when
/// it closes without a choice.
Future<T?> _showMenuUnder<T>(
  BuildContext context,
  List<PopupMenuEntry<T>> items,
) {
  final chip = context.findRenderObject()! as RenderBox;
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final below = chip.localToGlobal(
    chip.size.bottomLeft(Offset.zero),
    ancestor: overlay,
  );
  return showMenu<T>(
    context: context,
    position: RelativeRect.fromRect(
      below & Size(chip.size.width, 0),
      Offset.zero & overlay.size,
    ),
    items: items,
  );
}

/// A long list of [values] under a field that keeps those whose names hold what is typed, accents
/// and case aside. Pops the value tapped, in a record; All, above them, pops null in one.
class _SearchedChoices<T extends Object> extends StatefulWidget {
  const _SearchedChoices({
    required this.name,
    required this.values,
    required this.labelOf,
    required this.chosen,
  });

  final String name;
  final List<T> values;
  final String Function(T value) labelOf;
  final T? chosen;

  @override
  State<_SearchedChoices<T>> createState() => _SearchedChoicesState<T>();
}

class _SearchedChoicesState<T extends Object>
    extends State<_SearchedChoices<T>> {
  /// Each value under its name as it is searched.
  late final _searched = [
    for (final value in widget.values)
      (plainCapitals(widget.labelOf(value)), value),
  ];
  var _typed = '';

  @override
  Widget build(BuildContext context) {
    final wanted = plainCapitals(_typed.trim());
    final found = <T?>[
      if (wanted.isEmpty) null,
      for (final (name, value) in _searched)
        if (name.contains(wanted)) value,
    ];
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: Widths.form),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(Spacing.medium),
              child: TextField(
                // A phone's keyboard would cover half the list before anyone wants to type.
                autofocus: !isPhoneOrTablet(),
                decoration: InputDecoration(
                  labelText: widget.name,
                  prefixIcon: const Icon(Icons.search),
                ),
                onChanged: (typed) => setState(() => _typed = typed),
              ),
            ),
            Expanded(
              child: found.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(Spacing.medium),
                      child: Text(context.t('browse.choices_none_match')),
                    )
                  : ListView.builder(
                      itemCount: found.length,
                      itemBuilder: (context, index) {
                        final value = found[index];
                        final chosen = value == widget.chosen;
                        return ListTile(
                          title: Text(
                            value == null
                                ? context.t('browse.show_all')
                                : widget.labelOf(value),
                          ),
                          selected: chosen,
                          trailing: chosen ? const Icon(Icons.check) : null,
                          onTap: () => Navigator.of(context).pop((value,)),
                        );
                      },
                    ),
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Padding(
                padding: const EdgeInsets.all(Spacing.small),
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(
                    MaterialLocalizations.of(context).closeButtonLabel,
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

/// What a list can be filtered by, loaded beside it: null until the first load is in. When one
/// fails, what the one before found stays.
class FilterValues<T extends Object> extends ChangeNotifier {
  FilterValues(this._load);

  final Future<T> Function() _load;
  T? _values;
  Object? _asked;
  var _disposed = false;

  /// Counts the loads: an answer to any but the last one is out of date.
  var _loads = 0;

  T? get values => _values;

  /// Runs as the list loads, [asked] being its order and filters. The same again is a reload, which
  /// may find new values; another order or filter finds the ones already here.
  void listLoads(Object asked) {
    final reload = asked == _asked;
    _asked = asked;
    if (reload || _values == null) {
      unawaited(_refresh());
    }
  }

  Future<void> _refresh() async {
    final load = ++_loads;
    try {
      final values = await _load();
      if (!_disposed && load == _loads) {
        _values = values;
        notifyListeners();
      }
    } on Exception {
      // The list shows without them; only the chips stay away.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// The text of a decade by its first year, such as 1990s.
String decadeName(BuildContext context, int decade) =>
    // A year is a name, not an amount: no digit grouping.
    context.t('browse.decade_years', {'decade': '$decade'});
