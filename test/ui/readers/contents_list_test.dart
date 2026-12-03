import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/readers/contents_list.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  test('the rows list each entry, then the ones beneath it, one level deeper, each with its page', () {
    const tree = [
      _Node('Part One', 0, [
        _Node('Chapter 1', 2, [_Node('Scene 1', 3)]),
        _Node('Chapter 2', 10),
      ]),
      _Node('Index'),
    ];

    final rows = contentsRows(
      tree,
      titleOf: (node) => node.title,
      childrenOf: (node) => node.children,
      goOf: (node) => node.title == 'Index' ? null : () {},
      pageOf: (node) => node.page,
    );

    expect(
      [
        for (final row in rows)
          (row.title, row.depth, row.go != null, row.page, row.chapter),
      ],
      [
        ('Part One', 0, true, 0, null),
        ('Chapter 1', 1, true, 2, null),
        ('Scene 1', 2, true, 3, null),
        ('Chapter 2', 1, true, 10, null),
        ('Index', 0, false, null, null),
      ],
    );
  });

  /// The titles of [rows] with how deep each lies.
  List<(String, int)> titles(List<ContentsRow> rows) => [
    for (final row in rows) (row.title, row.depth),
  ];

  const book = [
    ContentsRow(title: 'Part One', page: 0),
    ContentsRow(title: 'Chapter 1', depth: 1, page: 2),
    ContentsRow(title: 'Chapter 2', depth: 1, page: 10),
    ContentsRow(title: 'Part Two', page: 20),
    ContentsRow(title: 'Chapter 3', depth: 1, page: 25),
    ContentsRow(title: 'Index'),
  ];

  test("chapters come between the book's own top-level entries, by page, never inside one; one on "
      "an entry's first page comes after it", () {
    final merged = withChapters(book, const [
      (id: 1, name: 'Prologue', page: 0),
      (id: 2, name: 'Interlude', page: 15),
      (id: 3, name: 'Map', page: 5),
    ], goToPage: (_) {});

    expect(titles(merged), [
      ('Part One', 0),
      ('Chapter 1', 1),
      ('Chapter 2', 1),
      ('Prologue', 0),
      ('Map', 0),
      ('Interlude', 0),
      ('Part Two', 0),
      ('Chapter 3', 1),
      ('Index', 0),
    ]);
  });

  test('an entry whose rows go to no page keeps its place, and chapters past every page come last', () {
    final merged = withChapters(
      const [
        ContentsRow(title: 'Cover'),
        ContentsRow(title: 'Chapter 1', page: 5),
        ContentsRow(title: 'Credits'),
      ],
      const [(id: 1, name: 'Intro', page: 1), (id: 2, name: 'Notes', page: 90)],
      goToPage: (_) {},
    );

    expect(titles(merged), [
      ('Cover', 0),
      ('Intro', 0),
      ('Chapter 1', 0),
      ('Credits', 0),
      ('Notes', 0),
    ]);
  });

  test("an entry's place is the lowest page any of its rows goes to", () {
    final merged = withChapters(
      const [
        ContentsRow(title: 'Part One'),
        ContentsRow(title: 'Later', depth: 1, page: 40),
        ContentsRow(title: 'Earlier', depth: 1, page: 8),
      ],
      const [(id: 1, name: 'Between', page: 20)],
      goToPage: (_) {},
    );

    expect(titles(merged).first, ('Part One', 0));
    expect(titles(merged).last, ('Between', 0));
  });

  test('a book without contents of its own lists its chapters by page, those of one page as they '
      'were added; each goes to its page', () {
    final went = <int>[];

    final rows = withChapters(const [], const [
      (id: 2, name: 'Second on 5', page: 5),
      (id: 3, name: 'First', page: 1),
      (id: 1, name: 'First on 5', page: 5),
    ], goToPage: went.add);

    expect(titles(rows), [('First', 0), ('First on 5', 0), ('Second on 5', 0)]);
    expect(rows.first.chapter, (id: 3, name: 'First', page: 1));
    expect(rows.first.page, 1);
    rows[2].go!();
    expect(went, [5]);
    expect(withChapters(book, const [], goToPage: (_) {}), book);
  });

  /// A screen with the contents button in its bar.
  Future<void> pumpButton(
    WidgetTester tester, {
    List<ContentsRow> rows = const [],
    ValueNotifier<List<Chapter>>? chapters,
    ValueChanged<int>? goToPage,
    AccountController? account,
  }) => pumpScreen(
    tester,
    catalog: english,
    screen: Scaffold(
      appBar: AppBar(
        actions: [
          ContentsButton(
            rows: rows,
            chapters: chapters,
            goToPage: goToPage ?? (_) {},
            account: account,
          ),
        ],
      ),
    ),
  );

  final button = find.byTooltip('Contents');

  testWidgets('the contents open in a sheet, indented by depth; a row goes there and closes the sheet, one '
      'going nowhere does nothing', (tester) async {
    final went = <String>[];
    await pumpButton(
      tester,
      rows: [
        ContentsRow(title: 'Part One', go: () => went.add('Part One')),
        ContentsRow(
          title: 'Chapter 1',
          depth: 1,
          go: () => went.add('Chapter 1'),
        ),
        const ContentsRow(title: 'A heading'),
      ],
    );

    await tester.tap(find.byTooltip(english.text('reader.contents')));
    await tester.pumpAndSettle();
    expect(find.text(english.text('reader.contents')), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Chapter 1')).dx -
          tester.getTopLeft(find.text('Part One')).dx,
      Spacing.large,
    );

    await tester.tap(find.text('A heading'));
    await tester.pumpAndSettle();
    expect(went, isEmpty);
    expect(find.text('A heading'), findsOneWidget, reason: 'the sheet stays');

    await tester.tap(find.text('Chapter 1'));
    await tester.pumpAndSettle();
    expect(went, ['Chapter 1']);
    expect(find.text('Chapter 1'), findsNothing, reason: 'the sheet closed');
  });

  testWidgets(
    'without contents or chapters there is no button, until chapters arrive',
    (tester) async {
      final chapters = ValueNotifier<List<Chapter>>(const []);
      addTearDown(chapters.dispose);
      await pumpButton(tester, chapters: chapters);
      expect(button, findsNothing);

      chapters.value = const [(id: 1, name: 'Prologue', page: 0)];
      await tester.pump();

      expect(button, findsOneWidget);
    },
  );

  testWidgets('an admin has the button in a book that takes chapters, also once admin status '
      'arrives late; not in one that takes none', (tester) async {
    final account = _Account();
    addTearDown(account.dispose);
    final chapters = ValueNotifier<List<Chapter>>(const []);
    addTearDown(chapters.dispose);

    await pumpButton(tester, chapters: chapters, account: account);
    expect(button, findsNothing);
    account.admin = true;
    await tester.pump();
    expect(button, findsOneWidget);

    await pumpButton(tester, account: account);
    expect(button, findsNothing, reason: 'a flowing book takes no chapters');
  });

  testWidgets(
    'the open sheet shows a chapter added meanwhile among the rows, and it goes to its page',
    (tester) async {
      final went = <int>[];
      final chapters = ValueNotifier<List<Chapter>>(const []);
      addTearDown(chapters.dispose);
      await pumpButton(
        tester,
        rows: [
          ContentsRow(title: 'Part One', page: 0, go: () {}),
          ContentsRow(title: 'Part Two', page: 20, go: () {}),
        ],
        chapters: chapters,
        goToPage: went.add,
      );
      await tester.tap(button);
      await tester.pumpAndSettle();

      chapters.value = const [(id: 1, name: 'Interlude', page: 12)];
      await tester.pump();

      expect(
        tester.getTopLeft(find.text('Interlude')).dy,
        allOf(
          greaterThan(tester.getTopLeft(find.text('Part One')).dy),
          lessThan(tester.getTopLeft(find.text('Part Two')).dy),
        ),
      );
      await tester.tap(find.text('Interlude'));
      await tester.pumpAndSettle();
      expect(went, [12]);
      expect(find.text('Interlude'), findsNothing, reason: 'the sheet closed');
    },
  );
}

class _Node {
  const _Node(this.title, [this.page, this.children = const []]);

  final String title;
  final int? page;
  final List<_Node> children;
}

/// Stands in for the signed-in user's account: an admin while [admin] says so.
class _Account extends ChangeNotifier implements AccountController {
  var _admin = false;

  set admin(bool admin) {
    _admin = admin;
    notifyListeners();
  }

  @override
  bool get isAdmin => _admin;

  @override
  void load() {}
}
