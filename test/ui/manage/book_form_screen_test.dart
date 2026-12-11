import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/manage/book_form_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_server.dart';
import '../../support/manage_server.dart';
import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });
  setUp(() => PaintingBinding.instance.imageCache.clear());

  /// Book 7, volume 1 of Berserk, as the server lists it, with [overrides].
  Map<String, Object?> berserkVolume([
    Map<String, Object?> overrides = const {},
  ]) => {
    ...bookJson(7, volume: 1),
    'display_title': 'The Black Swordsman',
    'author': 'Kentaro Miura',
    'description': 'Guts arrives.',
    'tags': ['Seinen', 'Dark Fantasy'],
    'chapter_number': 3.5,
    ...overrides,
  };

  /// A server whose library "Manga" (id 3) holds the series "Berserk" (id 4), whose one book is
  /// [book].
  ManageServer serverWith(Map<String, Object?> book) => ManageServer(
    libraries: [libraryJson(3, 'Manga')],
    series: [
      seriesJson(4, 'Berserk', libraryIds: [3]),
    ],
    books: {
      4: [book],
    },
  );

  /// The card of book 7, named by its volume and chapter.
  String cardOf({num chapter = 3.5}) =>
      english.text('browse.volume_chapter', {'volume': 1, 'chapter': chapter});

  /// Starts the app signed in as an admin, opens Berserk's books, and chooses Edit in the menu of
  /// the card named [card].
  Future<void> openForm(
    WidgetTester tester,
    ManageServer server, {
    String? card,
  }) async {
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server.fake,
      followAccount: true,
    );
    await tester.pumpAndSettle();
    await tester.tap(cardNamed('Manga'));
    await tester.pumpAndSettle();
    await tester.tap(cardNamed('Berserk'));
    await tester.pumpAndSettle();
    // An admin's tabs push the cards down, past the test window's bottom.
    await tester.ensureVisible(cardNamed(card ?? cardOf()));
    await tester.pumpAndSettle();
    await tester.longPress(cardNamed(card ?? cardOf()));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.text('manage.edit_book')));
    await tester.pumpAndSettle();
  }

  Finder field(String labelKey) =>
      find.widgetWithText(TextField, english.text(labelKey));

  String textIn(WidgetTester tester, String labelKey) =>
      tester.widget<TextField>(field(labelKey)).controller!.text;

  Future<void> save(WidgetTester tester) async {
    await tester.tap(
      find.widgetWithText(TextButton, english.text('manage.save')),
    );
    await tester.pumpAndSettle();
  }

  int bookLoads(ManageServer server) => server.fake.requests
      .where((request) => request.url.path == '/api/v1/series/4/books')
      .length;

  testWidgets(
    "an admin's Edit shows the book as the server holds it, an unknown author as none",
    (tester) async {
      final server = serverWith(berserkVolume({'author': 'Unknown Author'}));
      await openForm(tester, server);

      expect(find.byType(BookFormScreen), findsOneWidget);
      expect(find.text(english.text('manage.edit_book')), findsOneWidget);
      expect(
        {
          for (final key in [
            'manage.display_title',
            'manage.authors',
            'manage.description',
            'manage.tags',
            'manage.volume',
            'manage.chapter',
          ])
            key: textIn(tester, key),
        },
        {
          'manage.display_title': 'The Black Swordsman',
          'manage.authors': '',
          'manage.description': 'Guts arrives.',
          'manage.tags': 'Seinen, Dark Fantasy',
          'manage.volume': '1',
          'manage.chapter': '3.5',
        },
      );
    },
  );

  testWidgets(
    'saving sends only the fields that changed, an emptied one as null, and the books load again',
    (tester) async {
      final server = serverWith(berserkVolume());
      await openForm(tester, server);

      await tester.enterText(field('manage.display_title'), ' Black Arc ');
      await tester.enterText(field('manage.description'), '  ');
      await tester.enterText(field('manage.chapter'), '4');
      await save(tester);

      expect(server.changes, [
        'PATCH /api/v1/books/7 '
            '{"display_title":"Black Arc","description":null,"chapter_number":4}',
      ]);
      expect(find.byType(BookFormScreen), findsNothing);
      expect(bookLoads(server), 2);
      expect(
        find.descendant(
          of: cardNamed(cardOf(chapter: 4)),
          matching: find.text('Black Arc'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'authors and tags are split at commas, and emptied ones are sent as null',
    (tester) async {
      final server = serverWith(berserkVolume());
      await openForm(tester, server);

      await tester.enterText(
        field('manage.authors'),
        'Kentaro Miura, , Kouji Mori ',
      );
      await tester.enterText(field('manage.tags'), ' , ');
      await save(tester);

      expect(server.changes, [
        'PATCH /api/v1/books/7 '
            '{"authors":["Kentaro Miura","Kouji Mori"],"tags":null}',
      ]);
    },
  );

  testWidgets(
    'a volume takes digits only, and a chapter written with a comma is a decimal',
    (tester) async {
      final server = serverWith(berserkVolume({'chapter_number': null}));
      await openForm(
        tester,
        server,
        card: english.text('browse.volume', {'number': 1}),
      );

      await tester.enterText(field('manage.volume'), 'v12');
      await tester.enterText(field('manage.chapter'), '12,5');
      await tester.enterText(field('manage.chapter'), '12,5,1');
      expect(textIn(tester, 'manage.volume'), '12');
      expect(
        textIn(tester, 'manage.chapter'),
        '12,5',
        reason: 'a second separator is refused',
      );
      await save(tester);

      expect(server.changes, [
        'PATCH /api/v1/books/7 {"volume_number":12,"chapter_number":12.5}',
      ]);
    },
  );

  testWidgets('saving without a change sends nothing and closes the form', (
    tester,
  ) async {
    final server = serverWith(berserkVolume());
    await openForm(tester, server);

    await save(tester);

    expect(server.changes, isEmpty);
    expect(find.byType(BookFormScreen), findsNothing);
    expect(bookLoads(server), 1, reason: 'nothing changed to load again');
  });

  testWidgets('a field set by hand says so under it, and only that field', (
    tester,
  ) async {
    final server = serverWith(
      berserkVolume({
        'hand_edited': ['authors', 'volume_number'],
      }),
    );
    await openForm(tester, server);

    final note = find.text(english.text('manage.set_by_hand'));
    expect(note, findsNWidgets(2));
    for (final key in ['manage.authors', 'manage.volume']) {
      expect(
        find.descendant(of: field(key), matching: note),
        findsOneWidget,
        reason: key,
      );
    }
  });

  testWidgets('a change the server refuses says why and keeps the form open', (
    tester,
  ) async {
    final server = serverWith(berserkVolume())
      ..refuse = (request) => request.method == 'PATCH'
          ? jsonAnswer({'error': 'invalid_book_details'}, 400)
          : null;
    await openForm(tester, server);

    await tester.enterText(field('manage.volume'), '2');
    await save(tester);

    expect(
      find.text(english.text('errors.invalid_book_details')),
      findsOneWidget,
    );
    expect(find.byType(BookFormScreen), findsOneWidget);
  });

  testWidgets('a book that no longer loads says so, and no form opens', (
    tester,
  ) async {
    final server = serverWith(berserkVolume())
      ..refuse = (request) =>
          request.method == 'GET' && request.url.path == '/api/v1/books/7'
          ? notFound()
          : null;
    await openForm(tester, server);

    expect(find.byType(BookFormScreen), findsNothing);
    expect(find.text(english.text('errors.not_found')), findsOneWidget);
  });

  test('names are split at commas, each trimmed, the empty ones left out', () {
    expect(commaSeparated(' Kentaro  Miura , ,Kouji Mori,'), [
      'Kentaro  Miura',
      'Kouji Mori',
    ]);
    expect(commaSeparated(''), isEmpty);
    expect(commaSeparated(' , '), isEmpty);
  });

  test('a chapter is read with a point or a comma, and nothing is none', () {
    final read = <String, num?>{
      '12': 12,
      '12.5': 12.5,
      '12,5': 12.5,
      '12.': 12,
      '.5': 0.5,
      ',5': 0.5,
      '0': 0,
      '': null,
      '.': null,
      ',': null,
    };
    for (final MapEntry(key: text, value: number) in read.entries) {
      expect(chapterNumber(text), number, reason: '"$text"');
    }
  });
}
