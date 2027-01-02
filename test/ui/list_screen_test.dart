import 'dart:async';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  /// Shows a list whose every load waits for the next of [answers], and that loads again whenever
  /// [reloads] notifies.
  Future<void> showList(
    WidgetTester tester,
    List<Completer<List<String>>> answers,
    Listenable reloads,
  ) {
    var loads = 0;
    return pumpScreen(
      tester,
      catalog: english,
      screen: ListScreen<String>(
        title: 'Things',
        emptyKey: 'browse.books_empty',
        reloadKey: 'browse.reload',
        reloadOn: reloads,
        load: () => answers[loads++].future,
        builder: (context, items) =>
            ListView(children: [for (final item in items) Text(item)]),
      ),
    );
  }

  testWidgets('a reload keeps the list on screen until the new one is in', (
    tester,
  ) async {
    final answers = List.generate(2, (_) => Completer<List<String>>());
    final reloads = ValueNotifier(0);
    await showList(tester, answers, reloads);
    answers[0].complete(['first']);
    await tester.pump();

    reloads.value++;
    await tester.pump();
    expect(find.text('first'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    answers[1].complete(['second']);
    await tester.pump();
    expect(find.text('second'), findsOneWidget);
    expect(find.text('first'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    reloads.dispose();
  });

  testWidgets('of two reloads, the later one shows, whichever answers last', (
    tester,
  ) async {
    final answers = List.generate(3, (_) => Completer<List<String>>());
    final reloads = ValueNotifier(0);
    await showList(tester, answers, reloads);
    answers[0].complete(['first']);
    await tester.pump();

    reloads.value++;
    reloads.value++;
    await tester.pump();
    answers[2].complete(['newest']);
    await tester.pump();
    answers[1].complete(['out of date']);
    await tester.pump();

    expect(find.text('newest'), findsOneWidget);
    expect(find.text('out of date'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    reloads.dispose();
  });

  testWidgets("a failure builder gets the reason and a Reload that loads the list again, in the notice's "
      'place', (tester) async {
    final answers = List.generate(2, (_) => Completer<List<String>>());
    var loads = 0;
    await pumpScreen(
      tester,
      catalog: english,
      screen: ListScreen<String>(
        title: 'Things',
        emptyKey: 'browse.books_empty',
        reloadKey: 'browse.reload',
        load: () => answers[loads++].future,
        failureBuilder: (context, text, reload) =>
            Column(children: [const Text('Built'), Text(text), reload]),
        builder: (context, items) =>
            ListView(children: [for (final item in items) Text(item)]),
      ),
    );
    answers[0].completeError(const ConnectionException('refused'));
    await tester.pump();

    expect(find.text('Built'), findsOneWidget);
    expect(find.text(english.text('connection.unreachable')), findsOneWidget);
    expect(find.byType(Notice), findsNothing);

    final reload = find.widgetWithText(
      FilledButton,
      english.text('browse.reload'),
    );
    await tester.tap(reload);
    await tester.pump();
    expect(loads, 2);
    expect(
      tester.widget<FilledButton>(reload).onPressed,
      isNull,
      reason: 'one load at a time',
    );

    answers[1].complete(['back']);
    await tester.pump();
    expect(find.text('back'), findsOneWidget);
    expect(find.text('Built'), findsNothing);
  });

  testWidgets('an empty list shows its action under the notice', (
    tester,
  ) async {
    var pressed = 0;
    await pumpScreen(
      tester,
      catalog: english,
      screen: ListScreen<String>(
        title: 'Things',
        emptyKey: 'browse.series_none_match',
        emptyAction: TextButton(
          onPressed: () => pressed++,
          child: Text(english.text('browse.clear_filters')),
        ),
        reloadKey: 'browse.reload',
        load: () async => [],
        builder: (context, items) => const SizedBox.shrink(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(english.text('browse.series_none_match')), findsOneWidget);
    await tester.tap(
      find.widgetWithText(TextButton, english.text('browse.clear_filters')),
    );
    expect(pressed, 1);
  });

  /// Shows a list of [items] with the header "About these" for when it is empty.
  Future<void> showHeaded(WidgetTester tester, List<String> items) async {
    await pumpScreen(
      tester,
      catalog: english,
      screen: ListScreen<String>(
        title: 'Things',
        emptyKey: 'browse.books_empty',
        emptyHeader: const Text('About these'),
        reloadKey: 'browse.reload',
        load: () async => items,
        builder: (context, items) =>
            ListView(children: [for (final item in items) Text(item)]),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('an empty list shows its header above the notice', (
    tester,
  ) async {
    await showHeaded(tester, []);

    final header = find.text('About these');
    final notice = find.text(english.text('browse.books_empty'));
    expect(header, findsOneWidget);
    expect(notice, findsOneWidget);
    expect(
      tester.getBottomLeft(header).dy,
      lessThan(tester.getTopLeft(notice).dy),
    );
  });

  testWidgets('what is above a list stays while it loads, fails and is empty', (
    tester,
  ) async {
    final reloads = ValueNotifier(0);
    addTearDown(reloads.dispose);
    final answers = [for (var i = 0; i < 3; i++) Completer<List<String>>()];
    var loads = 0;
    await pumpScreen(
      tester,
      catalog: english,
      screen: ListScreen<String>(
        title: 'Things',
        emptyKey: 'browse.books_empty',
        reloadKey: 'browse.reload',
        reloadOn: reloads,
        above: const Text('Filters'),
        load: () => answers[loads++].future,
        builder: (context, items) =>
            ListView(children: [for (final item in items) Text(item)]),
      ),
    );
    Finder above() => find.text('Filters');
    expect(above(), findsOneWidget, reason: 'while it loads');

    answers[0].completeError(const ConnectionException('refused'));
    await tester.pumpAndSettle();
    expect(above(), findsOneWidget, reason: 'after a failure');

    reloads.value++;
    answers[1].complete([]);
    await tester.pumpAndSettle();
    expect(find.text(english.text('browse.books_empty')), findsOneWidget);
    expect(above(), findsOneWidget, reason: 'over an empty list');

    reloads.value++;
    answers[2].complete(['first']);
    await tester.pumpAndSettle();
    expect(
      tester.getBottomLeft(above()).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.text('first')).dy),
    );
  });

  testWidgets('a list with entries leaves its header to the builder', (
    tester,
  ) async {
    await showHeaded(tester, ['first']);

    expect(find.text('first'), findsOneWidget);
    expect(find.text('About these'), findsNothing);
  });
}
