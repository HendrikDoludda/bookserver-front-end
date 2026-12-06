import 'dart:convert';

import 'package:bookserver/data/account_api.dart';
import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/chapter_list.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/readers/contents_list.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../support/fake_server.dart';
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

  /// A server that keeps book 7's chapters as an admin's app changes them: an added one gets the
  /// id 100. A write is refused with [refusal]'s key while it names one.
  String? refusal;
  late FakeServer server;
  setUp(() {
    refusal = null;
    server = FakeServer((request) async {
      if (refusal case final key?) {
        return jsonAnswer({'error': key}, 400);
      }
      final body = request.body.isEmpty
          ? const <String, Object?>{}
          : jsonDecode(request.body) as Map<String, Object?>;
      return switch ((
        request.method,
        request.url.pathSegments.skip(2).toList(),
      )) {
        ('POST', ['books', '7', 'chapters']) => jsonAnswer({
          'id': 100,
          'book_id': 7,
          ...body,
        }, 201),
        ('PATCH', ['chapters', final id]) => jsonAnswer({
          'id': int.parse(id),
          'book_id': 7,
          ...body,
        }),
        ('DELETE', ['chapters', _]) => http.Response('', 204),
        _ => notFound(),
      };
    });
  });

  /// What the app sent the server — method, path and body — in order.
  List<List<Object?>> sent() => [
    for (final request in server.requests)
      [
        request.method,
        request.url.path,
        request.body.isEmpty ? null : jsonDecode(request.body),
      ],
  ];

  /// Book 7's chapters, holding [shown] as if loaded.
  Future<ChapterList> chapterList([List<Chapter> shown = const []]) async {
    final session = SessionController(
      store: signedInStore(),
      client: server.client,
      platform: 'macos',
    );
    await session.load();
    final list = ChapterList(session: session, bookId: 7)..value = shown;
    addTearDown(list.dispose);
    return list;
  }

  /// A screen with the contents button in its bar, for a book whose [chapters] go to their page
  /// through [goTo], on page [pageOnScreen] of [pageCount], both counted as the readers count.
  Future<void> pumpButton(
    WidgetTester tester, {
    List<ContentsRow> rows = const [],
    ChapterList? chapters,
    ValueChanged<int>? goTo,
    int pageOnScreen = 0,
    int pageCount = 10,
    AccountController? account,
  }) => pumpScreen(
    tester,
    catalog: english,
    screen: Scaffold(
      appBar: AppBar(
        actions: [
          ContentsButton(
            rows: rows,
            chapters: chapters == null
                ? null
                : ReaderChapters(
                    list: chapters,
                    goTo: goTo ?? (_) {},
                    pageOnScreen: () => pageOnScreen,
                    pageCount: pageCount,
                  ),
            account: account,
          ),
        ],
      ),
    ),
  );

  final button = find.byTooltip('Contents');
  final add = find.text('Add chapter');
  final edit = find.byTooltip('Edit chapter');
  final remove = find.byTooltip('Remove');

  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  /// An admin's account, already known to be one.
  _Account admin() {
    final account = _Account()..admin = true;
    addTearDown(account.dispose);
    return account;
  }

  Finder field(String label) => find.widgetWithText(TextField, label);

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
  }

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
      final chapters = await chapterList();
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

    await pumpButton(tester, chapters: await chapterList(), account: account);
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
      final chapters = await chapterList();
      await pumpButton(
        tester,
        rows: [
          ContentsRow(title: 'Part One', page: 0, go: () {}),
          ContentsRow(title: 'Part Two', page: 20, go: () {}),
        ],
        chapters: chapters,
        goTo: went.add,
      );
      await openSheet(tester);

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

  testWidgets(
    'only an admin can add, edit and remove chapters, also once admin status arrives '
    'while the sheet is open; the book\'s own entries are never edited',
    (tester) async {
      final account = _Account();
      addTearDown(account.dispose);
      await pumpButton(
        tester,
        rows: [ContentsRow(title: 'Part One', page: 0, go: () {})],
        chapters: await chapterList(const [(id: 1, name: 'Prologue', page: 2)]),
        account: account,
      );
      await openSheet(tester);
      expect(add, findsNothing);
      expect(edit, findsNothing);
      expect(remove, findsNothing);

      account.admin = true;
      await tester.pump();

      expect(add, findsOneWidget);
      expect(edit, findsOneWidget, reason: "on the chapter's row alone");
      expect(remove, findsOneWidget);
    },
  );

  testWidgets(
    "an admin adds a chapter starting at the page on screen; what can't be saved says so "
    'and nothing is sent; the chapter shows in the open sheet',
    (tester) async {
      await pumpButton(
        tester,
        chapters: await chapterList(),
        pageOnScreen: 4,
        pageCount: 10,
        account: admin(),
      );
      await openSheet(tester);
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(
        find.text('Add chapter'),
        findsNWidgets(2),
        reason: "the dialog's title",
      );
      expect(
        tester.widget<TextField>(field('Page')).controller!.text,
        '5',
        reason: 'the page on screen, as "Page X of Y" counts it',
      );

      final nameNeeded = english.text('errors.invalid_name');
      final pageNeeded = english.text('reader.chapter_page_range', {
        'count': 10,
      });
      for (final (name, page, nameRefused, pageRefused) in [
        ('  ', '5', true, false),
        ('a' * 201, '5', true, false),
        ('The Fall', '0', false, true),
        ('The Fall', '11', false, true),
        ('The Fall', 'x', false, true),
        ('', '', true, true),
      ]) {
        await tester.enterText(field('Name'), name);
        await tester.enterText(field('Page'), page);
        await save(tester);
        expect(
          (
            find.text(nameNeeded).evaluate().isNotEmpty,
            find.text(pageNeeded).evaluate().isNotEmpty,
          ),
          (nameRefused, pageRefused),
          reason: '"$name" on "$page"',
        );
      }
      expect(sent(), isEmpty);

      await tester.enterText(field('Name'), '  The Fall ');
      await tester.enterText(field('Page'), '10');
      await save(tester);

      expect(sent(), [
        [
          'POST',
          '/api/v1/books/7/chapters',
          {'name': 'The Fall', 'page': 9},
        ],
      ]);
      expect(
        find.byType(AlertDialog),
        findsNothing,
        reason: 'the dialog closed',
      );
      expect(
        find.text('The Fall'),
        findsOneWidget,
        reason: 'in the open sheet',
      );
    },
  );

  testWidgets(
    "an admin edits a chapter's name and page, the dialog starting at both",
    (tester) async {
      await pumpButton(
        tester,
        chapters: await chapterList(const [(id: 3, name: 'Prologue', page: 2)]),
        account: admin(),
      );
      await openSheet(tester);
      await tester.tap(edit);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(field('Name')).controller!.text,
        'Prologue',
      );
      expect(tester.widget<TextField>(field('Page')).controller!.text, '3');

      await tester.enterText(field('Name'), 'Foreword');
      await tester.enterText(field('Page'), '1');
      await save(tester);

      expect(sent(), [
        [
          'PATCH',
          '/api/v1/chapters/3',
          {'name': 'Foreword', 'page': 0},
        ],
      ]);
      expect(find.text('Foreword'), findsOneWidget);
      expect(find.text('Prologue'), findsNothing);
    },
  );

  testWidgets(
    'an admin removes a chapter at once, and it leaves the open sheet',
    (tester) async {
      await pumpButton(
        tester,
        chapters: await chapterList(const [(id: 3, name: 'Prologue', page: 2)]),
        account: admin(),
      );
      await openSheet(tester);

      await tester.tap(remove);
      await tester.pumpAndSettle();

      expect(sent(), [
        ['DELETE', '/api/v1/chapters/3', null],
      ]);
      expect(find.text('Prologue'), findsNothing);
      expect(find.text('Contents'), findsOneWidget, reason: 'the sheet stays');
    },
  );

  testWidgets('a refused save says why and keeps what was typed; a refused removal says why in the '
      'sheet, which stays open', (tester) async {
    await pumpButton(
      tester,
      chapters: await chapterList(const [(id: 3, name: 'Prologue', page: 2)]),
      account: admin(),
    );
    await openSheet(tester);
    refusal = 'invalid_chapter_page';
    final why = english.text('errors.invalid_chapter_page');

    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.enterText(field('Name'), 'The Fall');
    await save(tester);
    expect(find.text(why), findsOneWidget);
    expect(
      find.byType(AlertDialog),
      findsOneWidget,
      reason: 'the dialog stays',
    );
    expect(
      tester.widget<TextField>(field('Name')).controller!.text,
      'The Fall',
    );

    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(find.text(why), findsNothing);

    refusal = 'forbidden';
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(find.text(english.text('errors.forbidden')), findsOneWidget);
    expect(find.text('Prologue'), findsOneWidget, reason: 'still there');
  });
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
  AccountStatus get status =>
      _admin ? AccountStatus.admin : AccountStatus.member;

  @override
  Account? get account => null;

  @override
  Exception? get failure => null;

  @override
  void load() {}

  @override
  void reload() {}
}
