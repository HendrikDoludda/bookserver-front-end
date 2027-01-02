import 'package:bookserver/ui/filter_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The chip in the bar above a list that chooses what [name] names, such as Genre or Sort by.
Finder filterChip(String name) => find.descendant(
  of: find.byType(FilterBar),
  matching: find.byWidgetPredicate(
    (widget) => widget is FilterChip && widget.tooltip == name,
  ),
);

/// What the chip [name] says: the choice made, or its name while there is none.
String filterLabel(WidgetTester tester, String name) => tester
    .widget<Text>(
      find.descendant(of: filterChip(name), matching: find.byType(Text)),
    )
    .data!;

/// Whether the chip [name] shows that it leaves something out.
bool filterIsOn(WidgetTester tester, String name) =>
    tester.widget<FilterChip>(filterChip(name)).selected;

/// Opens the choices of the chip [name], scrolled into view first.
Future<void> openFilter(WidgetTester tester, String name) async {
  await tester.ensureVisible(filterChip(name));
  await tester.pumpAndSettle();
  await tester.tap(filterChip(name));
  await tester.pumpAndSettle();
}

/// The choice [label] in the menu of a chip.
Finder menuChoice(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
);

/// The choices in the open menu, top to bottom, the ones in force marked with a `*`.
List<String> menuChoices(WidgetTester tester) => [
  for (final item in tester.widgetList<CheckedPopupMenuItem<Object?>>(
    find.byWidgetPredicate((widget) => widget is CheckedPopupMenuItem),
  ))
    '${(item.child! as Text).data}${item.checked ? '*' : ''}',
];

/// Chooses [label] in the menu of the chip [name].
Future<void> chooseFilter(
  WidgetTester tester,
  String name,
  String label,
) async {
  await openFilter(tester, name);
  await tester.tap(menuChoice(label));
  await tester.pumpAndSettle();
}

/// The bar's chip that takes every filter off; [label] is its text.
Finder clearChip(String label) => find.descendant(
  of: find.byType(FilterBar),
  matching: find.widgetWithText(ActionChip, label),
);
