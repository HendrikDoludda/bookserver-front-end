import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/a_to_z_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  /// Shows the bar, 540 high, for series whose letters start at [firstIndex]; answers the indexes
  /// it jumps to, in order.
  Future<List<int>> showBar(
    WidgetTester tester,
    Map<String, int> firstIndex, {
    bool reversed = false,
  }) async {
    final jumps = <int>[];
    await pumpScreen(
      tester,
      catalog: english,
      screen: Scaffold(
        body: Align(
          alignment: Alignment.topRight,
          child: SizedBox(
            height: 540,
            child: AToZBar(
              firstIndex: firstIndex,
              onJump: jumps.add,
              reversed: reversed,
            ),
          ),
        ),
      ),
    );
    return jumps;
  }

  Color? colorOf(WidgetTester tester, String letter) =>
      tester.widget<Text>(find.text(letter)).style?.color;

  /// [jumps] without a jump that repeats the one before, as a drag along one letter makes them.
  List<int> distinct(List<int> jumps) => [
    for (final (index, jump) in jumps.indexed)
      if (index == 0 || jumps[index - 1] != jump) jump,
  ];

  testWidgets('lists # and A to Z, the letters without series greyed out', (
    tester,
  ) async {
    await showBar(tester, {'#': 0, 'A': 2, 'M': 12});
    final theme = Theme.of(tester.element(find.byType(AToZBar)));

    expect(AToZBar.letters, ['#', ...'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split('')]);
    for (final letter in AToZBar.letters) {
      expect(find.text(letter), findsOneWidget, reason: letter);
    }
    for (final letter in ['#', 'A', 'M']) {
      expect(
        colorOf(tester, letter),
        theme.colorScheme.primary,
        reason: letter,
      );
    }
    for (final letter in ['B', 'L', 'Z']) {
      expect(colorOf(tester, letter), theme.disabledColor, reason: letter);
    }
  });

  testWidgets(
    "a tap on a letter jumps to its first series, one on a letter without series doesn't",
    (tester) async {
      final jumps = await showBar(tester, {'#': 0, 'A': 2, 'M': 12});

      await tester.tap(find.text('M'));
      await tester.tap(find.text('B'));
      await tester.tap(find.text('#'));

      expect(jumps, [12, 0]);
    },
  );

  testWidgets(
    'a drag along the bar jumps to each letter with series it passes, from the one it starts on',
    (tester) async {
      final jumps = await showBar(tester, {'#': 0, 'A': 2, 'M': 12, 'Z': 20});

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('#')),
      );
      for (var step = 0; step < 60; step++) {
        await gesture.moveBy(const Offset(0, 10));
      }
      await gesture.up();

      expect(distinct(jumps), [0, 2, 12, 20]);
    },
  );

  testWidgets(
    'a drag past either end of the bar stays on the letter at that end',
    (tester) async {
      final jumps = await showBar(tester, {'#': 0, 'Z': 20});

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Z')),
      );
      await gesture.moveBy(const Offset(0, 100));
      await gesture.moveBy(const Offset(0, -900));
      await gesture.up();

      expect(distinct(jumps), [20, 0]);
    },
  );

  testWidgets('reversed, lists Z to A and # last, top to bottom', (
    tester,
  ) async {
    await showBar(tester, {'#': 9, 'A': 7, 'Z': 0}, reversed: true);

    final tops = [
      for (final letter in AToZBar.letters)
        (letter, tester.getTopLeft(find.text(letter)).dy),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    expect(
      [for (final (letter, _) in tops) letter],
      [...'ZYXWVUTSRQPONMLKJIHGFEDCBA'.split(''), '#'],
    );
  });

  testWidgets(
    'reversed, a drag from the top passes the letters from Z down to #',
    (tester) async {
      final jumps = await showBar(tester, {
        '#': 20,
        'A': 12,
        'M': 2,
        'Z': 0,
      }, reversed: true);

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Z')),
      );
      for (var step = 0; step < 60; step++) {
        await gesture.moveBy(const Offset(0, 10));
      }
      await gesture.up();
      await tester.tap(find.text('M'));

      expect(distinct(jumps), [0, 2, 12, 20, 2]);
    },
  );

  testWidgets(
    'screen readers hear each letter as the series starting with it',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final jumps = await showBar(tester, {'#': 0, 'A': 2});

      expect(
        tester.getSemantics(
          find.bySemanticsLabel(english.text('browse.jump_to_others')),
        ),
        isSemantics(isButton: true, isEnabled: true, hasTapAction: true),
      );
      final aLabel = english.text('browse.jump_to_letter', {'letter': 'A'});
      expect(
        tester.getSemantics(find.bySemanticsLabel(aLabel)),
        isSemantics(isButton: true, isEnabled: true, hasTapAction: true),
      );
      expect(
        tester.getSemantics(
          find.bySemanticsLabel(
            english.text('browse.jump_to_letter', {'letter': 'Z'}),
          ),
        ),
        isSemantics(isButton: true, isEnabled: false, hasTapAction: false),
      );

      tester.semantics.tap(find.semantics.byLabel(aLabel));
      expect(jumps, [2]);
      semantics.dispose();
    },
  );

  test('a name is filed under its first letter, an accented one under its plain letter, and '
      'anything else under #', () {
    expect(letterOf('Matrix'), 'M');
    expect(letterOf('night of living dead'), 'N');
    expect(letterOf('  Brick'), 'B');
    expect(letterOf('Élite'), 'E');
    expect(letterOf('Ødegaard'), 'O');
    expect(letterOf('Ärger'), 'A');
    expect(letterOf('ßtraße'), 'S');
    expect(letterOf('12 Monkeys'), '#');
    expect(letterOf("'Til Death"), '#');
    expect(letterOf('東京物語'), '#');
    expect(letterOf('Ω'), '#');
    expect(letterOf(''), '#');
  });

  test("each letter's first index, in the names' order", () {
    expect(
      firstIndexOf([
        '12 Angry Men',
        'Arrival',
        'Alien',
        'Brick',
        'Élite',
        '2001',
      ]),
      {'#': 0, 'A': 1, 'B': 3, 'E': 4},
    );
  });
}
