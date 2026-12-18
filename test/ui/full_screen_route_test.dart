import 'dart:async';

import 'package:bookserver/ui/full_screen_route.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final navigator = GlobalKey<NavigatorState>();

  Route<void> page() => MaterialPageRoute(builder: (_) => const Text('page'));
  Route<void> fullPage() =>
      FullScreenRoute(builder: (_) => const Text('full page'));

  /// An app whose navigator [watch] watches, showing what it says above the navigator, whose
  /// first page is [first].
  Widget app(FullScreenWatch watch, Route<void> Function() first) =>
      MaterialApp(
        navigatorKey: navigator,
        navigatorObservers: [watch],
        onGenerateInitialRoutes: (_) => [first()],
        onGenerateRoute: (_) => page(),
        builder: (context, child) => Column(
          children: [
            ValueListenableBuilder(
              valueListenable: watch.full,
              builder: (context, full, _) => Text(full ? 'full' : 'not full'),
            ),
            Expanded(child: child!),
          ],
        ),
      );

  testWidgets(
    'holds while the page on top fills the window, whatever is pushed, popped, '
    'replaced or removed',
    (tester) async {
      final watch = FullScreenWatch();
      addTearDown(watch.dispose);
      await tester.pumpWidget(app(watch, page));
      final state = navigator.currentState!;
      expect(watch.full.value, isFalse);

      unawaited(state.push(fullPage()));
      await tester.pumpAndSettle();
      expect(watch.full.value, isTrue);

      final cover = page();
      unawaited(state.push(cover));
      await tester.pumpAndSettle();
      expect(watch.full.value, isFalse);

      state.removeRoute(cover);
      await tester.pumpAndSettle();
      expect(watch.full.value, isTrue);

      state.pop();
      await tester.pumpAndSettle();
      expect(watch.full.value, isFalse);

      unawaited(state.pushReplacement(fullPage()));
      await tester.pumpAndSettle();
      expect(watch.full.value, isTrue);
      expect(find.text('full'), findsOneWidget);
    },
  );

  testWidgets('a dialog over a page leaves it as the page has it', (
    tester,
  ) async {
    final watch = FullScreenWatch();
    addTearDown(watch.dispose);
    await tester.pumpWidget(app(watch, fullPage));
    await tester.pumpAndSettle();

    unawaited(
      showDialog<void>(
        context: navigator.currentContext!,
        builder: (_) => const Text('dialog'),
      ),
    );
    await tester.pumpAndSettle();
    expect(watch.full.value, isTrue);

    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(watch.full.value, isTrue);
  });

  testWidgets('a first page that fills the window, which the navigator tells of while it builds, '
      'shows once that frame is done', (tester) async {
    final watch = FullScreenWatch();
    addTearDown(watch.dispose);

    await tester.pumpWidget(app(watch, fullPage));
    expect(tester.takeException(), isNull);
    await tester.pump();

    expect(find.text('full'), findsOneWidget);
  });
}
