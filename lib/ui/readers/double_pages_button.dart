import 'dart:async';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/readers/spreads.dart';
import 'package:material_ui/material_ui.dart';

/// Whether two pages fit side by side: in a window wider than tall.
bool pairsFit(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return size.width > size.height;
}

/// Whether a reader whose pages turn shows two side by side: while the device's preferences ask
/// for it and [pairsFit].
bool pairsShown(BuildContext context) =>
    PreferencesScope.of(context).preferences.doublePages && pairsFit(context);

/// The spreads a reader whose pages turn shows them in: [pairs] while [pairsShown]; none
/// otherwise, for one page a turn.
PageSpreads? spreadsShown(BuildContext context, PageSpreads? pairs) =>
    pairsShown(context) ? pairs : null;

/// "Page X of Y" for [page] of [count], or "Pages X–Y of Z" while [spreads] show it beside
/// another.
String pagesShown(
  BuildContext context, {
  required PageSpreads? spreads,
  required int page,
  required int count,
}) {
  final spread = switch (spreads?.turnOf(page)) {
    final turn? => spreads!.spreads[turn],
    null => Spread(page),
  };
  return pagesOf(context, first: spread.first, last: spread.last, count: count);
}

/// "Page X of Y" for page [first] of [count], or "Pages X–Y of Z" while the later page [last]
/// shows beside it; pages counted from 0.
String pagesOf(
  BuildContext context, {
  required int first,
  required int last,
  required int count,
}) => first == last
    ? context.t('reader.page_of', {'page': first + 1, 'count': count})
    : context.t('reader.pages_of', {
        'first': first + 1,
        'last': last + 1,
        'count': count,
      });

/// The reader bar's switch between one page at a time and two side by side, kept in the device's
/// preferences. A reader shows it while its pages turn, in a window where [pairsFit].
class DoublePagesButton extends StatelessWidget {
  const DoublePagesButton({super.key});

  @override
  Widget build(BuildContext context) {
    final preferences = PreferencesScope.of(context);
    final on = preferences.preferences.doublePages;
    return IconButton(
      isSelected: on,
      icon: const Icon(Icons.auto_stories_outlined),
      selectedIcon: const Icon(Icons.auto_stories),
      tooltip: context.t(on ? 'reader.single_page' : 'reader.double_pages'),
      onPressed: () => unawaited(preferences.setDoublePages(!on)),
    );
  }
}
