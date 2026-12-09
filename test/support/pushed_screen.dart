import 'package:bookserver/i18n/catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'screens.dart';

/// Shows [screen] pushed over another, as a screen opened from one is; what it pops with lands
/// in the list answered.
Future<List<String?>> pumpPushed(
  WidgetTester tester, {
  required Catalog catalog,
  required Widget screen,
}) async {
  final popped = <String?>[];
  // MaterialApp keeps its navigator across pumps, so a screen pushed earlier in the test would
  // still cover the Open button.
  await tester.pumpWidget(const SizedBox());
  await pumpScreen(
    tester,
    catalog: catalog,
    screen: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () async => popped.add(
              await Navigator.of(context)
                  .push<String>(MaterialPageRoute(builder: (_) => screen)),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return popped;
}
