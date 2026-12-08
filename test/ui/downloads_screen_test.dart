import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/downloads_screen.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/downloads_server.dart';
import '../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });
  setUp(() => PaintingBinding.instance.imageCache.clear());

  String volume(int number) =>
      english.text('browse.volume', {'number': number});

  /// The names of the cards on screen, in their order.
  List<String> cardNames(WidgetTester tester) => [
    for (final card in tester.widgetList<CoverCard>(find.byType(CoverCard)))
      card.name,
  ];

  Future<void> openDownloads(WidgetTester tester) async {
    await tester.tap(cardNamed(english.text('home.downloads')));
    await tester.pumpAndSettle();
    expect(find.byType(DownloadsScreen), findsOneWidget);
  }

  Future<void> chooseInMenu(
    WidgetTester tester,
    String name,
    String key,
  ) async {
    await tester.longPress(cardNamed(name));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.text(key)));
    await tester.pumpAndSettle();
  }

  Finder inQuestion(String text) =>
      find.descendant(of: find.byType(AlertDialog), matching: find.text(text));

  testWidgets(
    'the series with a downloaded book come by their letter, then their name, then the '
    'books in no series; each card its cover from the device',
    (tester) async {
      final root = downloadsFolder();
      const akira = ServedBook(
        9,
        'Akira 1',
        series: 5,
        volume: 1,
        format: 'cbz',
      );
      const boys = ServedBook(11, '20th Century Boys 1', series: 6, volume: 1);
      const alone = ServedBook(10, 'Lone Wolf');
      final server = downloadsServer(
        series: {
          2: 'Berserk',
          4: 'Monster',
          5: 'akira',
          6: '20th Century Boys',
        },
        books: [
          ...berserkBooks,
          akira,
          boys,
          alone,
          const ServedBook(12, 'Monster 1', series: 4, volume: 1),
        ],
      );
      final downloads = await pumpAppWithDownloads(
        tester,
        catalog: english,
        server: server,
        root: root,
      );
      await downloadNow(tester, downloads, [
        ...berserkBooks,
        akira,
        boys,
        alone,
      ]);
      // The home grid's library cover may still be on its way.
      List<String> bookAndSeriesCovers() => [
        for (final path in requestedCovers(server))
          if (!path.contains('/library/')) path,
      ];
      final coversBefore = bookAndSeriesCovers().length;

      await openDownloads(tester);

      expect(cardNames(tester), [
        '20th Century Boys',
        'akira',
        'Berserk',
        'Lone Wolf',
      ]);
      expect(find.text(english.text('home.downloads_series')), findsOneWidget);
      expect(find.text(english.text('home.downloads_books')), findsOneWidget);
      expect(
        tester.widget<CoverCard>(cardNamed('Berserk')).detail,
        english.plural('browse.book_count', 2),
      );
      final cover = tester.widget<StoredCover>(
        find.descendant(
          of: cardNamed('Berserk'),
          matching: find.byType(StoredCover),
        ),
      );
      expect(cover.file?.path, startsWith(root.path));
      expect(cover.file?.path, endsWith('/cover'));
      expect(
        bookAndSeriesCovers(),
        hasLength(coversBefore),
        reason: 'covers come from the device',
      );
    },
  );

  testWidgets(
    "a series comes by the letter and the folded name its server's answer files it by, as a "
    'library lists it; one stored without them by its own name',
    (tester) async {
      const books = [
        ServedBook(21, 'Élan 1', series: 21, volume: 1),
        ServedBook(22, 'Elf 1', series: 22, volume: 1),
        ServedBook(23, 'Doraemon 1', series: 23, volume: 1),
        ServedBook(24, 'Ōkami 1', series: 24, volume: 1),
      ];
      final server = downloadsServer(
        series: {21: 'Élan', 22: 'Elf', 23: 'Doraemon', 24: 'Ōkami'},
        filed: {
          21: (initial: 'E', folded: 'elan'),
          22: (initial: 'E', folded: 'elf'),
          23: (initial: 'D', folded: 'doraemon'),
        },
        books: books,
      );
      final downloads = await pumpAppWithDownloads(
        tester,
        catalog: english,
        server: server,
        root: downloadsFolder(),
      );
      await downloadNow(tester, downloads, books);

      await openDownloads(tester);

      expect(cardNames(tester), ['Ōkami', 'Doraemon', 'Élan', 'Elf']);
    },
  );

  testWidgets('a series opens its downloaded books in reading order; deleting one takes it off, '
      'and the series with its last book', (tester) async {
    final root = downloadsFolder();
    const extra = ServedBook(13, 'Berserk Extra', series: 2);
    final server = downloadsServer(books: [...berserkBooks, extra]);
    final downloads = await pumpAppWithDownloads(
      tester,
      catalog: english,
      server: server,
      root: root,
    );
    await downloadNow(tester, downloads, [extra, ...berserkBooks.reversed]);
    await openDownloads(tester);

    await tester.tap(cardNamed('Berserk'));
    await tester.pumpAndSettle();
    expect(cardNames(tester), [volume(1), volume(2), 'Berserk Extra']);

    await chooseInMenu(tester, volume(1), 'browse.download_delete');
    expect(
      find.byType(AlertDialog),
      findsNothing,
      reason: 'one book asks nothing',
    );
    expect(cardNames(tester), [volume(2), 'Berserk Extra']);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(
      tester.widget<CoverCard>(cardNamed('Berserk')).detail,
      english.plural('browse.book_count', 2),
    );

    await tester.tap(cardNamed('Berserk'));
    await tester.pumpAndSettle();
    await chooseInMenu(tester, volume(2), 'browse.download_delete');
    await chooseInMenu(tester, 'Berserk Extra', 'browse.download_delete');
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.text(english.text('home.downloads_empty')), findsOneWidget);
    await runFilesUntil(tester, () => downloadedBooks(root).isEmpty);
    expect(downloadedBooks(root), isEmpty);
  });

  testWidgets(
    "a series' Delete download asks with how many books go; Cancel keeps them",
    (tester) async {
      final root = downloadsFolder();
      final downloads = await pumpAppWithDownloads(
        tester,
        catalog: english,
        server: downloadsServer(),
        root: root,
      );
      await downloadNow(tester, downloads, berserkBooks);
      await openDownloads(tester);

      await chooseInMenu(tester, 'Berserk', 'browse.download_delete');
      expect(
        inQuestion(english.plural('browse.download_delete_question', 2)),
        findsOneWidget,
      );
      expect(
        inQuestion(english.text('browse.download_delete_explanation')),
        findsOneWidget,
      );
      await tester.tap(inQuestion(english.text('manage.cancel')));
      await tester.pumpAndSettle();
      expect(cardNamed('Berserk'), findsOneWidget);
      expect(downloads.count, 2);

      await chooseInMenu(tester, 'Berserk', 'browse.download_delete');
      await tester.tap(inQuestion(english.text('manage.delete')));
      await tester.pumpAndSettle();

      expect(find.text(english.text('home.downloads_empty')), findsOneWidget);
      expect(downloads.count, 0);
    },
  );

  testWidgets(
    'with nothing downloaded it says how to download, and has no Reload at the top',
    (tester) async {
      await pumpAppWithDownloads(
        tester,
        catalog: english,
        server: downloadsServer(),
        root: downloadsFolder(),
      );
      await openDownloads(tester);

      expect(find.text(english.text('home.downloads_empty')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byIcon(Icons.refresh),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'in a wide window the libraries sit beside the downloads, Downloads marked',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpAppWithDownloads(
        tester,
        catalog: english,
        server: downloadsServer(),
        root: downloadsFolder(),
      );
      await openDownloads(tester);

      final downloads = find.widgetWithText(
        ListTile,
        english.text('home.downloads'),
      );
      expect(
        find.descendant(of: find.byType(LibrarySidebar), matching: downloads),
        findsOneWidget,
      );
      expect(tester.widget<ListTile>(downloads).selected, isTrue);
      expect(find.widgetWithText(ListTile, 'Manga'), findsOneWidget);
    },
  );
}
