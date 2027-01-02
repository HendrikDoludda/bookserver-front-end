import 'dart:async';
import 'dart:ui';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/filter_bar.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/filters.dart';
import '../support/screens.dart';

/// A bar over nothing, with an order and two filters: [tags], and a read state.
class _Bar extends StatefulWidget {
  const _Bar({required this.tags});

  final List<String> tags;

  @override
  State<_Bar> createState() => _BarState();
}

class _BarState extends State<_Bar> {
  var order = BookOrder.title;
  var direction = SortDirection.ascending;
  var read = ReadFilter.all;
  String? tag;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Align(
      alignment: Alignment.topLeft,
      child: FilterBar(
        onClear: tag == null && read == ReadFilter.all
            ? null
            : () => setState(() {
                tag = null;
                read = ReadFilter.all;
              }),
        children: [
          OrderChoice<BookOrder>(
            values: BookOrder.values,
            labelOf: (order) => order.name,
            order: order,
            direction: direction,
            onOrder: (chosen) => setState(() => order = chosen),
            onDirection: (chosen) => setState(() => direction = chosen),
          ),
          ReadChoice(
            chosen: read,
            onChosen: (chosen) => setState(() => read = chosen),
          ),
          FilterChoice<String>(
            name: 'Tag',
            values: widget.tags,
            labelOf: (tag) => tag,
            chosen: tag,
            onChosen: (chosen) => setState(() => tag = chosen),
          ),
        ],
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  Future<_BarState> show(
    WidgetTester tester, {
    List<String> tags = const ['Action', 'Horror'],
    Size size = const Size(800, 600),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpScreen(
      tester,
      catalog: english,
      screen: _Bar(tags: tags),
    );
    return tester.state<_BarState>(find.byType(_Bar));
  }

  String clear() => english.text('browse.clear_filters');
  String all() => english.text('browse.show_all');

  /// More tags than a menu holds.
  final manyTags = [
    for (var number = 1; number < 40; number++) 'Tag $number',
    'Café society',
    'Zombies',
  ];

  testWidgets('a chip names its filter, then the choice made; All takes that one off, Clear filters '
      'every one', (tester) async {
    final bar = await show(tester);
    expect(filterLabel(tester, 'Tag'), 'Tag');
    expect(clearChip(clear()), findsNothing);

    await openFilter(tester, 'Tag');
    expect(menuChoices(tester), ['${all()}*', 'Action', 'Horror']);
    await tester.tap(menuChoice('Horror'));
    await tester.pumpAndSettle();
    expect((bar.tag, filterLabel(tester, 'Tag')), ('Horror', 'Horror'));
    expect(filterIsOn(tester, 'Tag'), isTrue);

    await openFilter(tester, 'Tag');
    expect(menuChoices(tester), [all(), 'Action', 'Horror*']);
    await tester.tap(menuChoice(all()));
    await tester.pumpAndSettle();
    expect(bar.tag, isNull);
    expect(filterIsOn(tester, 'Tag'), isFalse);

    await chooseFilter(tester, 'Tag', 'Action');
    await chooseFilter(
      tester,
      english.text('browse.progress'),
      english.text('browse.show_finished'),
    );
    expect((bar.tag, bar.read), ('Action', ReadFilter.finished));
    await tester.tap(clearChip(clear()));
    await tester.pumpAndSettle();
    expect((bar.tag, bar.read), (null, ReadFilter.all));
    expect(clearChip(clear()), findsNothing);
  });

  testWidgets('a menu closed without a choice changes nothing', (tester) async {
    final bar = await show(tester);
    await chooseFilter(tester, 'Tag', 'Action');

    await openFilter(tester, 'Tag');
    await tester.tapAt(const Offset(700, 500));
    await tester.pumpAndSettle();

    expect(menuChoice('Horror'), findsNothing);
    expect(bar.tag, 'Action');
  });

  testWidgets('a menu opens under its chip', (tester) async {
    await show(tester);
    final sortBy = english.text('browse.sort_by');
    await openFilter(tester, sortBy);

    final chip = tester.getRect(filterChip(sortBy));
    final first = tester.getRect(menuChoice(BookOrder.values.first.name));
    expect(first.top, greaterThanOrEqualTo(chip.bottom));
    expect((first.left - chip.left).abs(), lessThan(24));
  });

  testWidgets('the order and its direction are chosen in one menu', (
    tester,
  ) async {
    final bar = await show(tester);
    final sortBy = english.text('browse.sort_by');
    final descending = english.text('browse.sort_descending');
    expect(filterLabel(tester, sortBy), 'title');

    await chooseFilter(tester, sortBy, 'added');
    await chooseFilter(tester, sortBy, descending);

    expect(
      (bar.order, bar.direction),
      (BookOrder.added, SortDirection.descending),
    );
    expect(filterLabel(tester, sortBy), 'added');
    expect(filterIsOn(tester, sortBy), isFalse, reason: 'it filters nothing');
    await openFilter(tester, sortBy);
    expect(menuChoices(tester), contains('$descending*'));
  });

  testWidgets('a filter without anything to choose from is not there', (
    tester,
  ) async {
    await show(tester, tags: const []);
    expect(filterChip('Tag'), findsNothing);
    expect(filterChip(english.text('browse.progress')), findsOneWidget);
  });

  testWidgets('the keyboard reaches a chip, opens it and chooses', (
    tester,
  ) async {
    final bar = await show(tester);
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    for (var chip = 0; chip < 3; chip++) {
      await press(LogicalKeyboardKey.tab);
    }
    await press(LogicalKeyboardKey.enter);
    expect(menuChoice('Action'), findsOneWidget);
    await press(LogicalKeyboardKey.escape);
    expect(menuChoice('Action'), findsNothing);

    await press(LogicalKeyboardKey.enter);
    // To All, then to the first tag.
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.enter);
    expect(bar.tag, 'Action');
  });

  for (final (name, kind) in [
    ('a finger', PointerDeviceKind.touch),
    ('a mouse', PointerDeviceKind.mouse),
  ]) {
    testWidgets('on a narrow screen $name drags it to its last chip', (
      tester,
    ) async {
      final bar = await show(tester, size: const Size(320, 600));
      await chooseFilter(tester, 'Tag', 'Horror');
      await tester.drag(
        find.byType(FilterBar),
        const Offset(600, 0),
        kind: kind,
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(clearChip(clear())).right, greaterThan(320));

      await tester.drag(
        find.byType(FilterBar),
        const Offset(-600, 0),
        kind: kind,
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(clearChip(clear())).right, lessThanOrEqualTo(320));
      await tester.tap(clearChip(clear()));
      await tester.pumpAndSettle();
      expect(bar.tag, isNull);
    });
  }

  testWidgets('a long name is cut off in its chip', (tester) async {
    final name = 'A very long name for a tag ' * 5;
    await show(tester, tags: [name]);
    await openFilter(tester, 'Tag');
    await tester.tap(menuChoice(name));
    await tester.pumpAndSettle();

    expect(tester.getSize(filterChip('Tag')).width, lessThan(300));
  });

  testWidgets('exactly as many choices as a menu holds open in one', (
    tester,
  ) async {
    await show(tester, tags: manyTags.take(FilterChoice.mostInMenu).toList());
    await openFilter(tester, 'Tag');
    expect(find.byType(TextField), findsNothing);
    expect(menuChoice('Tag 12'), findsOneWidget);
  });

  group('more choices than a menu holds', () {
    Finder choice(String label) => find.widgetWithText(ListTile, label);

    testWidgets('open in a dialog that searches them, accents and case aside', (
      tester,
    ) async {
      final bar = await show(tester, tags: manyTags);
      await openFilter(tester, 'Tag');
      expect(find.byType(Dialog), findsOneWidget);
      expect(choice(all()), findsOneWidget);
      expect(choice('Tag 1'), findsOneWidget);
      expect(
        choice('Zombies'),
        findsNothing,
        reason: 'only the rows in view are built',
      );

      await tester.enterText(find.byType(TextField), ' CAFE ');
      await tester.pumpAndSettle();
      expect(choice('Café society'), findsOneWidget);
      expect(find.byType(ListTile), findsOneWidget);

      await tester.tap(choice('Café society'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(bar.tag, 'Café society');
      expect(filterLabel(tester, 'Tag'), 'Café society');
    });

    testWidgets('say when nothing matches, and close without a change', (
      tester,
    ) async {
      final bar = await show(tester, tags: manyTags);
      await openFilter(tester, 'Tag');
      await tester.enterText(find.byType(TextField), 'nowhere');
      await tester.pumpAndSettle();
      expect(
        find.text(english.text('browse.choices_none_match')),
        findsOneWidget,
      );

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(bar.tag, isNull);
    });

    testWidgets('mark the one chosen, and All takes it off', (tester) async {
      final bar = await show(tester, tags: manyTags);
      await openFilter(tester, 'Tag');
      await tester.tap(choice('Tag 2'));
      await tester.pumpAndSettle();

      await openFilter(tester, 'Tag');
      expect(tester.widget<ListTile>(choice('Tag 2')).selected, isTrue);
      expect(tester.widget<ListTile>(choice(all())).selected, isFalse);
      await tester.tap(choice(all()));
      await tester.pumpAndSettle();
      expect(bar.tag, isNull);
    });
  });

  group('the values to filter by', () {
    test('load with the first list and again when the same list reloads, not for another '
        'order or filter', () async {
      var loads = 0;
      final values = FilterValues<int>(() async => ++loads);
      addTearDown(values.dispose);
      expect(values.values, isNull);

      values.listLoads('by name');
      await pumpEventQueue();
      expect(values.values, 1);
      values.listLoads('by year');
      await pumpEventQueue();
      expect(loads, 1);
      values.listLoads('by year');
      await pumpEventQueue();
      expect(values.values, 2);
    });

    test(
      'a failure keeps those before it; without any, the next list tries again',
      () async {
        var failing = true;
        var loads = 0;
        final values = FilterValues<int>(() async {
          loads++;
          return failing ? throw const ConnectionException('refused') : loads;
        });
        addTearDown(values.dispose);
        values.listLoads('by name');
        await pumpEventQueue();
        expect(values.values, isNull);

        failing = false;
        values.listLoads('by year');
        await pumpEventQueue();
        expect(values.values, 2);

        failing = true;
        values.listLoads('by year');
        await pumpEventQueue();
        expect((loads, values.values), (3, 2));
      },
    );

    test('of two loads the later one counts, and none once disposed', () async {
      final answers = [for (var i = 0; i < 3; i++) Completer<int>()];
      var loads = 0;
      final values = FilterValues<int>(() => answers[loads++].future);
      var told = 0;
      values
        ..addListener(() => told++)
        ..listLoads('same')
        ..listLoads('same');
      answers[1].complete(1);
      await pumpEventQueue();
      answers[0].complete(0);
      await pumpEventQueue();
      expect((values.values, told), (1, 1));

      values
        ..listLoads('same')
        ..dispose();
      answers[2].complete(2);
      await pumpEventQueue();
      expect(told, 1);
    });
  });
}
