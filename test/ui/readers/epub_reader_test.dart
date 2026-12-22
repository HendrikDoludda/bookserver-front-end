import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/epub_image.dart';
import 'package:bookserver/ui/home_screen.dart';
import 'package:bookserver/ui/readers/anchored_list.dart';
import 'package:bookserver/ui/readers/double_pages_button.dart';
import 'package:bookserver/ui/readers/epub_reader.dart';
import 'package:bookserver/ui/readers/open_book.dart';
import 'package:bookserver/ui/readers/page_turner.dart';
import 'package:bookserver/ui/readers/reader_frame.dart';
import 'package:bookserver/ui/readers/zoom.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import '../../support/epubs.dart';
import '../../support/fake_path_provider.dart';
import '../../support/fake_server.dart';
import '../../support/images.dart';
import '../../support/memory_preferences_store.dart';
import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  late Directory temp;
  setUp(() {
    temp = Directory.systemTemp.createTempSync('bookserver-epub-');
    PathProviderPlatform.instance = FakePathProvider(temp.path);
    PaintingBinding.instance.imageCache.clear();
  });
  tearDown(() => temp.deleteSync(recursive: true));

  const book = Book(id: 7, title: 'The Great Gatsby', format: BookFormat.epub);

  /// A flowing EPUB of two chapters: a titled section with a link, then a picture from the book
  /// and one from the internet.
  final gatsby = epubBytes({
    'META-INF/container.xml': containerXml(),
    'OEBPS/content.opf': packageXml(
      {'one': 'text/one.xhtml', 'two': 'text/two.xhtml'},
      ['one', 'two'],
    ),
    'OEBPS/text/one.xhtml': chapterXhtml(
      '<section title="Chapter 1"><h1>Chapter one</h1>'
      '<p>In my younger and more vulnerable years.</p>'
      '<p><a href="two.xhtml">On to chapter two</a></p></section>',
    ),
    'OEBPS/text/two.xhtml': chapterXhtml(
      '<h1>Chapter two</h1>'
      '<p><img src="../images/dish.png" alt="A dish"/></p>'
      '<p><img src="https://tracker.example/pixel.png" alt="A tracker"/></p>',
    ),
    'OEBPS/images/dish.png': onePixelPng,
  });

  /// A flowing EPUB of three chapters of 60 numbered paragraphs, each chapter wrapped the way
  /// Gatsby's are and longer than `HtmlWidget` builds in the frame it appears.
  final longBook = epubBytes({
    'META-INF/container.xml': containerXml(),
    'OEBPS/content.opf': packageXml(
      {
        for (var chapter = 1; chapter <= 3; chapter++)
          'c$chapter': 'c$chapter.xhtml',
      },
      ['c1', 'c2', 'c3'],
    ),
    for (var chapter = 1; chapter <= 3; chapter++)
      'OEBPS/c$chapter.xhtml': chapterXhtml(
        '<section class="chapter" title="Chapter $chapter">'
        '<div class="titlepage"><div><h1>Chapter $chapter</h1></div></div>'
        '${[for (var paragraph = 1; paragraph <= 60; paragraph++) '<p>Chapter $chapter, paragraph $paragraph: ${'words ' * 30}</p>'].join()}'
        '</section>',
      ),
  });

  /// A flowing EPUB whose first 30 blocks are a short line each and whose next 30 are long.
  final unevenBook = epubBytes({
    'META-INF/container.xml': containerXml(),
    'OEBPS/content.opf': packageXml({'one': 'one.xhtml'}, ['one']),
    'OEBPS/one.xhtml': chapterXhtml(
      [
        for (var block = 1; block <= 30; block++) '<p>Short $block</p>',
        for (var block = 1; block <= 30; block++)
          '<p>Long $block: ${'words ' * 100}</p>',
      ].join(),
    ),
  });

  /// A fixed-layout EPUB of two pages.
  final fixedBook = epubBytes({
    'META-INF/container.xml': containerXml(),
    'OEBPS/content.opf': packageXml(
      {'p1': 'p1.xhtml', 'p2': 'p2.xhtml'},
      ['p1', 'p2'],
      fixedLayout: true,
    ),
    'OEBPS/p1.xhtml': fixedPageXhtml(
      '<div style="left:100px;top:100px">The first page</div>',
    ),
    'OEBPS/p2.xhtml': fixedPageXhtml(
      '<div style="left:100px;top:100px">The second page</div>',
    ),
  });

  /// A flowing EPUB with contents: two chapters of 40 paragraphs, the first ending in a link to
  /// the second's note, the second in a link out of the book; and an entry for a file outside the
  /// reading order. Its blocks: chapter one's heading 0, its link 41; chapter two's heading 42, the
  /// note 83, the link out 84.
  final contentsBook = epubBytes({
    'META-INF/container.xml': containerXml(),
    'OEBPS/content.opf': packageXml(
      {
        'nav': 'nav.xhtml',
        'c1': 'c1.xhtml',
        'c2': 'c2.xhtml',
        'extra': 'extra.xhtml',
      },
      ['c1', 'c2', 'extra'],
      properties: {'nav': 'nav'},
    ).replaceFirst('idref="extra"', 'idref="extra" linear="no"'),
    'OEBPS/nav.xhtml': navXhtml(
      '<ol><li><a href="c1.xhtml">Chapter One</a></li>'
      '<li><a href="c2.xhtml">Chapter Two</a>'
      '<ol><li><a href="c2.xhtml#note">The note</a></li></ol></li>'
      '<li><a href="extra.xhtml">Extra</a></li></ol>',
    ),
    'OEBPS/c1.xhtml': chapterXhtml(
      '<h1>Chapter One</h1>'
      '${[for (var paragraph = 1; paragraph <= 40; paragraph++) '<p>One, paragraph $paragraph: ${'words ' * 20}</p>'].join()}'
      '<p><a href="c2.xhtml#note">See the note</a></p>',
    ),
    'OEBPS/c2.xhtml': chapterXhtml(
      '<h1>Chapter Two</h1>'
      '${[for (var paragraph = 1; paragraph <= 40; paragraph++) '<p>Two, paragraph $paragraph: ${'words ' * 20}</p>'].join()}'
      '<p id="note">The note itself</p>'
      '<p><a href="https://example.com/away">Out of the book</a></p>',
    ),
    'OEBPS/extra.xhtml': chapterXhtml('<p>Extra</p>'),
  });

  /// A fixed-layout EPUB of two pages with contents.
  final fixedContentsBook = epubBytes({
    'META-INF/container.xml': containerXml(),
    'OEBPS/content.opf': packageXml(
      {'nav': 'nav.xhtml', 'p1': 'p1.xhtml', 'p2': 'p2.xhtml'},
      ['p1', 'p2'],
      fixedLayout: true,
      properties: {'nav': 'nav'},
    ),
    'OEBPS/nav.xhtml': navXhtml(
      '<ol><li><a href="p1.xhtml">First</a></li>'
      '<li><a href="p2.xhtml">Second</a></li></ol>',
    ),
    'OEBPS/p1.xhtml': fixedPageXhtml(
      '<div style="left:100px;top:100px">The first page</div>',
    ),
    'OEBPS/p2.xhtml': fixedPageXhtml(
      '<div style="left:100px;top:100px">The second page</div>',
    ),
  });

  http.Response file(List<int> bytes) => http.Response.bytes(
    bytes,
    200,
    headers: {'content-type': 'application/epub+zip'},
  );

  /// A server without libraries whose book 7 is the file [answer] gives, with the chapters an
  /// admin added listed by [chapters]; without it, 404, as from a server older than chapters.
  FakeServer fileServer(
    Future<http.Response> Function() answer, {
    http.Response? chapters,
  }) => bookServer(
    (request) => switch (request.url.path) {
      '/api/v1/libraries' => Future.value(jsonAnswer([])),
      '/api/v1/books/7/file' => answer(),
      '/api/v1/books/7/chapters' when chapters != null => Future.value(
        chapters,
      ),
      _ => Future.value(notFound()),
    },
  );

  final firstChapter = find.textContaining('In my younger', findRichText: true);

  /// Runs [first], then lets the reader's file work — writing the download, reading the archive,
  /// decoding pictures — go on in real time until [shown] is on screen or a few seconds have
  /// passed. That work never finishes on the test's fake clock.
  Future<void> runUntil(
    WidgetTester tester,
    Finder shown, {
    Future<void> Function()? first,
  }) async {
    await tester.runAsync(() async {
      await first?.call();
      for (var tries = 0; tries < 100 && shown.evaluate().isEmpty; tries++) {
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
    });
    await tester.pump(const Duration(seconds: 1));
  }

  /// Starts the app signed in, with the device's [preferences], and opens the book the way a tap on
  /// its card does, until [shown].
  Future<void> openReader(
    WidgetTester tester,
    FakeServer server,
    Finder shown, {
    PreferencesController? preferences,
    StartAt? startAt,
    bool followAccount = false,
  }) async {
    final session = await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server,
      preferences: preferences,
      followAccount: followAccount,
    );
    await tester.pumpAndSettle();
    final home = find.byType(HomeScreen);
    await runUntil(
      tester,
      shown,
      // Done once the reader closes, which no test here waits for.
      first: () async => unawaited(
        openBook(
          tester.element(home),
          session,
          book,
          account: tester.widget<HomeScreen>(home).account,
          startAt: startAt,
        ),
      ),
    );
  }

  testWidgets(
    'downloads the book through the session and shows its chapters in order',
    (tester) async {
      final server = fileServer(() async => file(gatsby));
      await openReader(tester, server, firstChapter);

      expect(find.widgetWithText(AppBar, 'The Great Gatsby'), findsOneWidget);
      final request = server.requests.singleWhere(
        (request) => request.url.path == '/api/v1/books/7/file',
      );
      expect(request.headers['authorization'], 'Bearer session-1');
      final one = tester.getTopLeft(
        find.textContaining('Chapter one', findRichText: true),
      );
      final two = tester.getTopLeft(
        find.textContaining('Chapter two', findRichText: true),
      );
      expect(two.dy, greaterThan(one.dy));
      expect(
        tester.takeException(),
        isNull,
        reason: 'a titled section and a link show without errors',
      );
    },
  );

  testWidgets(
    'a tap on the text shows and hides the bar; a link keeps its tap',
    (tester) async {
      await openReader(
        tester,
        fileServer(() async => file(gatsby)),
        firstChapter,
      );
      final frame = tester.state<ReaderFrameState>(find.byType(ReaderFrame));
      expect(frame.barShown, isTrue);

      await tester.tap(firstChapter);
      await tester.pump();
      expect(frame.barShown, isFalse);

      // On the link's first letters: a tap beside the text of a line hits no link.
      final link = find.textContaining('On to chapter two', findRichText: true);
      await tester.tapAt(tester.getTopLeft(link) + const Offset(8, 8));
      await tester.pump();
      expect(frame.barShown, isFalse, reason: 'the link took the tap');
      expect(
        tester.state<AnchoredListState>(find.byType(AnchoredList)).topItem,
        3,
        reason: "chapter two's heading, where the link goes",
      );

      await tester.tap(find.text('Chapter two', findRichText: true));
      await tester.pump();
      expect(frame.barShown, isTrue);
    },
  );

  testWidgets('scrolling the text hides the bar', (tester) async {
    await openReader(
      tester,
      fileServer(() async => file(longBook)),
      find.textContaining('Chapter 1, paragraph 1:', findRichText: true),
    );
    final frame = tester.state<ReaderFrameState>(find.byType(ReaderFrame));

    await tester.drag(find.byType(Scrollable).last, const Offset(0, -200));
    await tester.pump();

    expect(frame.barShown, isFalse);
  });

  testWidgets(
    'scrolling back up moves the text exactly as far as the list scrolls',
    (tester) async {
      await openReader(
        tester,
        fileServer(() async => file(longBook)),
        find.textContaining('Chapter 1, paragraph 1:', findRichText: true),
      );
      final list = find.byType(Scrollable).last;
      final position = tester.state<ScrollableState>(list).position;
      Finder paragraph(String label) =>
          find.textContaining('$label:', findRichText: true);

      /// The label of a paragraph whose top is in the upper half of the list.
      String labelOnScreen() {
        final screen = tester.getRect(list);
        for (final element
            in find
                .textContaining(', paragraph ', findRichText: true)
                .evaluate()) {
          final top = (element.renderObject! as RenderBox)
              .localToGlobal(Offset.zero)
              .dy;
          if (top > screen.top && top < screen.center.dy) {
            return (element.widget as RichText).text
                .toPlainText()
                .split(':')
                .first;
          }
        }
        throw StateError('No paragraph in the upper half of the list.');
      }

      /// Whether the paragraph [label] starts on screen; a whole chapter built as one widget holds
      /// all its paragraphs, on screen or not.
      bool onScreen(String label) {
        if (paragraph(label).evaluate().isEmpty) {
          return false;
        }
        final top = tester.getTopLeft(paragraph(label)).dy;
        final screen = tester.getRect(list);
        return top >= screen.top && top < screen.bottom;
      }

      /// Lets work that only finishes in real time — `HtmlWidget` parses a long text in another
      /// isolate — catch up.
      Future<void> settle() => tester.runAsync(() async {
        for (var frame = 0; frame < 5; frame++) {
          await tester.pump();
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });

      for (
        var step = 0;
        step < 200 && !onScreen('Chapter 3, paragraph 40');
        step++
      ) {
        position.jumpTo(position.pixels + 600);
        await settle();
      }
      expect(onScreen('Chapter 3, paragraph 40'), isTrue);

      // Back up until chapter 2, long gone from the list, is built again and on screen.
      for (
        var step = 0;
        step < 200 && !onScreen('Chapter 2, paragraph 59');
        step++
      ) {
        final label = labelOnScreen();
        final before = tester.getTopLeft(paragraph(label)).dy;
        position.jumpTo(position.pixels - 150);
        await settle();
        expect(
          paragraph(label),
          findsOneWidget,
          reason: '$label, scrolling up 150 from step $step',
        );
        expect(
          tester.getTopLeft(paragraph(label)).dy,
          moreOrLessEquals(before + 150, epsilon: 0.5),
          reason: '$label, scrolling up 150 from step $step',
        );
      }
      expect(onScreen('Chapter 2, paragraph 59'), isTrue);
    },
  );

  testWidgets('each paragraph is an item of its own', (tester) async {
    final first = find.textContaining(
      'Chapter 1, paragraph 1:',
      findRichText: true,
    );
    await openReader(tester, fileServer(() async => file(longBook)), first);

    final item = tester.widget<HtmlWidget>(
      find.ancestor(of: first, matching: find.byType(HtmlWidget)),
    );
    expect(item.html, contains('Chapter 1, paragraph 1:'));
    expect(item.html, isNot(contains('paragraph 2:')));
    expect(item.buildAsync, isFalse);
  });

  testWidgets('paragraphs are 1 em apart, a new chapter further', (
    tester,
  ) async {
    await openReader(
      tester,
      fileServer(() async => file(longBook)),
      find.textContaining('Chapter 1, paragraph 1:', findRichText: true),
    );
    final em = Theme.of(tester.element(find.byType(Scrollable).last))
        .textTheme
        .bodyLarge!
        .fontSize!;
    Rect rectOf(Finder finder) => tester.getRect(finder);
    Finder paragraph(String label) =>
        find.textContaining('$label:', findRichText: true);

    expect(
      rectOf(paragraph('Chapter 1, paragraph 2')).top -
          rectOf(paragraph('Chapter 1, paragraph 1')).bottom,
      em,
    );

    final heading = find.text('Chapter 2', findRichText: true);
    await tester.scrollUntilVisible(
      heading,
      500,
      scrollable: find.byType(Scrollable).last,
    );
    expect(
      rectOf(heading).top - rectOf(paragraph('Chapter 1, paragraph 60')).bottom,
      Spacing.large * 2,
    );
  });

  testWidgets("the book's length stays put while scrolling through it", (
    tester,
  ) async {
    await openReader(
      tester,
      fileServer(() async => file(unevenBook)),
      find.textContaining('Short 1', findRichText: true),
    );
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).last)
        .position;

    final lengths = <double>[];
    for (var step = 0; step < 500; step++) {
      lengths.add(position.maxScrollExtent);
      if (position.pixels >= position.maxScrollExtent) {
        break;
      }
      position.jumpTo(
        math.min(position.pixels + 300, position.maxScrollExtent),
      );
      await tester.pump();
    }

    final length = lengths.last;
    for (final (step, guess) in lengths.indexed) {
      expect(
        guess,
        moreOrLessEquals(length, epsilon: length * 0.05),
        reason: 'the length guessed at step $step of ${lengths.length}',
      );
    }
  });

  testWidgets('a fixed-layout book opens page by page in the page turner', (
    tester,
  ) async {
    await openReader(
      tester,
      fileServer(() async => file(fixedBook)),
      find.text('The first page', findRichText: true),
    );

    expect(find.byType(PageTurner), findsOneWidget);
    expect(
      find.text(english.text('reader.page_of', {'page': 1, 'count': 2})),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('The second page', findRichText: true), findsOneWidget);
    expect(
      find.text(english.text('reader.page_of', {'page': 2, 'count': 2})),
      findsOneWidget,
    );
  });

  testWidgets(
    'a fixed-layout book whose spine runs right to left turns its pages that way',
    (tester) async {
      final rightToLeftBook = epubBytes({
        'META-INF/container.xml': containerXml(),
        'OEBPS/content.opf': packageXml(
          {'p1': 'p1.xhtml', 'p2': 'p2.xhtml'},
          ['p1', 'p2'],
          fixedLayout: true,
          pageProgression: 'rtl',
        ),
        'OEBPS/p1.xhtml': fixedPageXhtml(
          '<div style="left:100px;top:100px">The first page</div>',
        ),
        'OEBPS/p2.xhtml': fixedPageXhtml(
          '<div style="left:100px;top:100px">The second page</div>',
        ),
      });
      await openReader(
        tester,
        fileServer(() async => file(rightToLeftBook)),
        find.text('The first page', findRichText: true),
      );

      expect(
        tester.widget<PageTurner>(find.byType(PageTurner)).rightToLeft,
        isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text('The second page', findRichText: true), findsOneWidget);
    },
  );

  testWidgets("a fixed-layout book's pages zoom by the steps in the bar", (
    tester,
  ) async {
    await openReader(
      tester,
      fileServer(() async => file(fixedBook)),
      find.text('The first page', findRichText: true),
    );

    await tester.tap(find.byTooltip(english.text('reader.zoom')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.ancestor(
        of: find.text(english.text('reader.zoom_fit_width')),
        matching: find.byWidgetPredicate(
          (widget) => widget is CheckedPopupMenuItem<ZoomStep>,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Its pages are 1000 × 1500, as their viewport says.
    expect(
      tester
          .widget<InteractiveViewer>(find.byType(InteractiveViewer))
          .transformationController!
          .value,
      zoomOf(ZoomStep.fitWidth, 2 / 3, tester.getSize(find.byType(PageTurner))),
    );
  });

  testWidgets('a flowing book has no zoom', (tester) async {
    await openReader(
      tester,
      fileServer(() async => file(gatsby)),
      firstChapter,
    );

    expect(find.byTooltip(english.text('reader.zoom')), findsNothing);
  });

  /// The size the flowing text is set in.
  double textSize(WidgetTester tester) => tester
      .widget<HtmlWidget>(find.byType(HtmlWidget).first)
      .textStyle!
      .fontSize!;

  /// The normal size of the reader's text: its size at 100 %.
  double normalSize(WidgetTester tester) =>
      Theme.of(tester.element(find.byType(HtmlWidget).first))
          .textTheme
          .bodyLarge!
          .fontSize!;

  IconButton fontButton(WidgetTester tester, IconData icon) =>
      tester.widget<IconButton>(find.widgetWithIcon(IconButton, icon));

  Future<void> tapFont(WidgetTester tester, String key) async {
    await tester.tap(find.byTooltip(english.text(key)));
    await tester.pump();
  }

  String percent(int value) =>
      english.text('reader.percent', {'percent': value});

  testWidgets("a flowing book's text grows and shrinks by 10 % a tap, from 80 to 200 %, the buttons off at "
      'either end', (tester) async {
    await openReader(
      tester,
      fileServer(() async => file(gatsby)),
      firstChapter,
    );
    final normal = normalSize(tester);
    expect(find.text(percent(100)), findsOneWidget);
    expect(textSize(tester), normal);

    await tapFont(tester, 'reader.font_larger');
    expect(find.text(percent(110)), findsOneWidget);
    expect(textSize(tester), moreOrLessEquals(normal * 1.1));

    for (var tap = 0; tap < 9; tap++) {
      await tapFont(tester, 'reader.font_larger');
    }
    expect(find.text(percent(200)), findsOneWidget);
    expect(textSize(tester), moreOrLessEquals(normal * 2));
    expect(fontButton(tester, Icons.text_increase).onPressed, isNull);

    for (var tap = 0; tap < 12; tap++) {
      await tapFont(tester, 'reader.font_smaller');
    }
    expect(find.text(percent(80)), findsOneWidget);
    expect(textSize(tester), moreOrLessEquals(normal * 0.8));
    expect(fontButton(tester, Icons.text_decrease).onPressed, isNull);
    expect(fontButton(tester, Icons.text_increase).onPressed, isNotNull);
  });

  testWidgets('the block at the top stays there as the text changes size', (
    tester,
  ) async {
    await openReader(
      tester,
      fileServer(() async => file(longBook)),
      find.textContaining('Chapter 1, paragraph 1:', findRichText: true),
    );
    tester
        .state<ScrollableState>(find.byType(Scrollable).last)
        .position
        .jumpTo(3000);
    await tester.pump();
    AnchoredListState list() =>
        tester.state<AnchoredListState>(find.byType(AnchoredList));
    final top = list().topItem;
    expect(top, greaterThan(10), reason: 'well into the book');
    // The scroll hid the bar.
    tester.state<ReaderFrameState>(find.byType(ReaderFrame)).toggleBar();
    await tester.pumpAndSettle();

    for (final key in [
      'reader.font_larger',
      'reader.font_larger',
      'reader.font_smaller',
    ]) {
      await tapFont(tester, key);
      expect(list().topItem, top, reason: key);
    }
  });

  testWidgets(
    'the text size is kept on the device: the next start of the app opens a book at it',
    (tester) async {
      final kept = MemoryPreferencesStore();
      await openReader(
        tester,
        fileServer(() async => file(gatsby)),
        firstChapter,
        preferences: PreferencesController(store: kept),
      );
      await tapFont(tester, 'reader.font_larger');
      expect(kept.preferences?.fontPercent, 110);

      // A new start of the app, from nothing on screen.
      await tester.pumpWidget(const SizedBox());
      final nextStart = PreferencesController(store: kept);
      await nextStart.load();
      await openReader(
        tester,
        fileServer(() async => file(gatsby)),
        firstChapter,
        preferences: nextStart,
      );

      expect(find.text(percent(110)), findsOneWidget);
      expect(textSize(tester), moreOrLessEquals(normalSize(tester) * 1.1));
    },
  );

  /// Opens the contents in the bar and chooses the entry called [title].
  Future<void> chooseInContents(WidgetTester tester, String title) async {
    await tester.tap(find.byTooltip(english.text('reader.contents')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, title));
    await tester.pumpAndSettle();
  }

  AnchoredListState blockList(WidgetTester tester) =>
      tester.state<AnchoredListState>(find.byType(AnchoredList));

  testWidgets(
    "a flowing book's contents go to a chapter's start, or to the place an entry's anchor names, "
    'at the top; an entry outside the reading order goes nowhere',
    (tester) async {
      await openReader(
        tester,
        fileServer(() async => file(contentsBook)),
        find.text('Chapter One', findRichText: true),
      );

      await chooseInContents(tester, 'The note');
      expect(blockList(tester).topItem, 83);
      expect(find.text('The note itself', findRichText: true), findsOneWidget);

      await chooseInContents(tester, 'Chapter Two');
      expect(blockList(tester).topItem, 42);

      await chooseInContents(tester, 'Extra');
      expect(
        find.widgetWithText(ListTile, 'Extra'),
        findsOneWidget,
        reason: 'the contents stay open',
      );
      expect(blockList(tester).topItem, 42);
    },
  );

  testWidgets(
    'a flowing book never asks for chapters: it keeps only its own contents',
    (tester) async {
      final server = fileServer(() async => file(gatsby));
      await openReader(tester, server, firstChapter);

      expect(
        requestedPaths(server),
        isNot(contains('/api/v1/books/7/chapters')),
      );
    },
  );

  testWidgets('a book without contents has no contents button', (tester) async {
    await openReader(
      tester,
      fileServer(() async => file(gatsby)),
      firstChapter,
    );

    expect(find.byTooltip(english.text('reader.contents')), findsNothing);
  });

  testWidgets(
    "a link in a flowing book's text goes to its place; one out of the book does nothing",
    (tester) async {
      await openReader(
        tester,
        fileServer(() async => file(contentsBook)),
        find.text('Chapter One', findRichText: true),
      );
      blockList(tester).showItem(41);
      await tester.pump();
      final frame = tester.state<ReaderFrameState>(find.byType(ReaderFrame));
      final barShown = frame.barShown;

      // On the link's first letters: a tap beside the text of a line hits no link.
      final toNote = find.textContaining('See the note', findRichText: true);
      await tester.tapAt(tester.getTopLeft(toNote) + const Offset(8, 8));
      await tester.pump();
      expect(blockList(tester).topItem, 83);
      expect(frame.barShown, barShown, reason: 'the link took the tap');

      final away = find.textContaining('Out of the book', findRichText: true);
      await tester.tapAt(tester.getTopLeft(away) + const Offset(8, 8));
      await tester.pump();
      expect(blockList(tester).topItem, 83);
      expect(frame.barShown, barShown, reason: 'the link took the tap');
    },
  );

  testWidgets(
    "a fixed-layout book's contents turn to the page an entry's file makes",
    (tester) async {
      await openReader(
        tester,
        fileServer(() async => file(fixedContentsBook)),
        find.text('The first page', findRichText: true),
      );

      await chooseInContents(tester, 'Second');

      expect(find.text('The second page', findRichText: true), findsOneWidget);
      expect(
        find.text(english.text('reader.page_of', {'page': 2, 'count': 2})),
        findsOneWidget,
      );
    },
  );

  testWidgets('a fixed-layout book has no text size: its pages keep theirs', (
    tester,
  ) async {
    await openReader(
      tester,
      fileServer(() async => file(fixedBook)),
      find.text('The first page', findRichText: true),
    );

    expect(find.byTooltip(english.text('reader.font_larger')), findsNothing);
  });

  testWidgets('shows a picture from the book, and none from anywhere else', (
    tester,
  ) async {
    await openReader(
      tester,
      fileServer(() async => file(gatsby)),
      find.byWidgetPredicate(
        (widget) => widget is RawImage && widget.image != null,
      ),
    );

    final pictures = [
      for (final image in tester.widgetList<Image>(find.byType(Image)))
        image.image,
    ];
    expect(pictures, hasLength(1));
    expect(
      (pictures.single as ResizeImage).imageProvider,
      isA<EpubImage>().having(
        (image) => image.path,
        'path',
        'OEBPS/images/dish.png',
      ),
    );
  });

  testWidgets(
    "shows no picture from the device's files or the app's assets, in the text or behind it",
    (tester) async {
      final onDevice = File('${temp.path}/on-device.png')
        ..writeAsBytesSync(onePixelPng);
      final book = epubBytes({
        'META-INF/container.xml': containerXml(),
        'OEBPS/content.opf': packageXml({'one': 'one.xhtml'}, ['one']),
        'OEBPS/one.xhtml': chapterXhtml(
          '<div style="background-image: url(${onDevice.uri}); height: 20px">'
          'Behind</div>'
          '<p><img src="asset:assets/picture.png" alt="An asset"/></p>'
          '<p><img src="${onDevice.uri}" alt="A file"/></p>'
          '<p>After them</p>',
        ),
      });
      await openReader(
        tester,
        fileServer(() async => file(book)),
        find.textContaining('After them', findRichText: true),
      );

      expect(
        find.textContaining('After them', findRichText: true),
        findsOneWidget,
        reason: 'every block of the chapter was built',
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).image != null,
        ),
        findsNothing,
      );
      expect(find.byType(Image), findsNothing);
      expect(find.textContaining('A file', findRichText: true), findsOneWidget);
      expect(
        find.textContaining('An asset', findRichText: true),
        findsOneWidget,
      );
    },
  );

  testWidgets("a file that is no EPUB says so; Try again downloads it again", (
    tester,
  ) async {
    var downloads = 0;
    final server = fileServer(
      () async => ++downloads == 1
          ? file(utf8.encode('plain text, no zip'))
          : file(gatsby),
    );
    final openFailed = find.text(english.text('reader.open_failed'));
    await openReader(tester, server, openFailed);
    expect(openFailed, findsOneWidget);

    await runUntil(
      tester,
      firstChapter,
      first: () => tester.tap(
        find.widgetWithText(FilledButton, english.text('reader.retry')),
      ),
    );

    expect(firstChapter, findsOneWidget);
    expect(downloads, 2);
  });

  testWidgets('a refused download says why, with Try again under it', (
    tester,
  ) async {
    final refused = find.text(english.text('errors.internal_error'));
    await openReader(
      tester,
      fileServer(() async => jsonAnswer({'error': 'internal_error'}, 500)),
      refused,
    );

    expect(refused, findsOneWidget);
    expect(
      find.widgetWithText(FilledButton, english.text('reader.retry')),
      findsOneWidget,
    );
  });

  testWidgets('the downloaded file is gone once the reader closes', (
    tester,
  ) async {
    await openReader(
      tester,
      fileServer(() async => file(gatsby)),
      firstChapter,
    );
    List<File> books() => [
      for (final entry in temp.listSync())
        if (entry is File && entry.path.endsWith('.epub')) entry,
    ];
    expect(books(), hasLength(1));

    await runUntil(
      tester,
      find.byType(HomeScreen),
      first: () async {
        await tester.pageBack();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      },
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );

    expect(books(), isEmpty);
  });

  /// A server whose book 7 is [bytes], with the user's [progress] in it, and that takes every
  /// progress save. With [inSeries], book 7 is volume 1 of series 3, and book 8, volume 2, comes
  /// after it; without, nothing does. The account is an [admin]'s; the series has no checkpoints,
  /// and a new one in book 7 is taken.
  FakeServer progressServer(
    List<int> bytes, {
    Map<String, Object?> progress = const {
      'position': null,
      'total': null,
      'finished': false,
    },
    bool inSeries = false,
    bool admin = false,
  }) => bookServer(
    (request) async => switch (request.url.path) {
      '/api/v1/libraries' => jsonAnswer([]),
      '/api/v1/account' => jsonAnswer({
        'id': 1,
        'username': 'alice',
        'email': 'alice@example.com',
        'email_verified': true,
        'role': admin ? 'admin' : 'member',
        'created_at': 1700000000,
        'last_login': null,
      }),
      '/api/v1/series/3/checkpoints' => jsonAnswer([]),
      '/api/v1/books/7/checkpoints' when request.method == 'POST' => jsonAnswer(
        {
          'id': 60,
          'book_id': 7,
          'description': null,
          'parent_id': null,
          ...jsonDecode(request.body) as Map<String, Object?>,
        },
        201,
      ),
      '/api/v1/books/7/file' => file(bytes),
      '/api/v1/books/7' => jsonAnswer({
        'id': 7,
        'title': 'The Great Gatsby',
        'format': 'epub',
        'series': inSeries ? 3 : null,
        'reading_mode': 'ltr',
        'progress': progress,
      }),
      '/api/v1/books/7/progress' => jsonAnswer(jsonDecode(request.body)),
      '/api/v1/books/7/next' => jsonAnswer(
        inSeries
            ? {
                'id': 8,
                'title': 'The Great Gatsby',
                'format': 'epub',
                'volume_number': 2,
                'chapter_number': null,
              }
            : null,
      ),
      _ => notFound(),
    },
  );

  Finder nextVolume() =>
      find.text(english.text('reader.next_book', {'name': 'Volume 2'}));

  /// The bodies of the progress saves [server] got, in order.
  List<Object?> progressSaves(FakeServer server) => [
    for (final request in server.requests)
      if (request.url.path == '/api/v1/books/7/progress')
        jsonDecode(request.body),
  ];

  // The long book's blocks: per chapter, its heading and 60 paragraphs.
  const longBookBlocks = 183;

  testWidgets('a flowing book opens at the block it was left at', (
    tester,
  ) async {
    final server = progressServer(
      longBook,
      progress: {'position': 42, 'total': longBookBlocks, 'finished': false},
    );

    await openReader(
      tester,
      server,
      find.textContaining('Chapter 1, paragraph', findRichText: true),
    );

    expect(
      tester.widget<AnchoredList>(find.byType(AnchoredList)).count,
      longBookBlocks,
    );
    expect(blockList(tester).topItem, 42);
    await tester.pump(const Duration(seconds: 3));
    expect(progressSaves(server), isEmpty, reason: 'opening is no move');
  });

  testWidgets(
    "a flowing book opened at a checkpoint opens at its block, moved in proportion when counted "
    "out of another total, and leaves the user's place until a move",
    (tester) async {
      final server = progressServer(
        longBook,
        progress: {'position': 150, 'total': longBookBlocks, 'finished': false},
      );

      await openReader(
        tester,
        server,
        find.textContaining('Chapter 1, paragraph', findRichText: true),
        startAt: (position: 21, total: 92),
      );

      expect(blockList(tester).topItem, 21 * longBookBlocks ~/ 92);
      await tester.pump(const Duration(seconds: 3));
      expect(progressSaves(server), isEmpty, reason: 'opening is no move');
    },
  );

  testWidgets("an admin adds a checkpoint to a flowing book at the block at the top, with the book's block "
      'count', (tester) async {
    final server = progressServer(
      longBook,
      progress: {'position': 42, 'total': longBookBlocks, 'finished': false},
      inSeries: true,
      admin: true,
    );
    await openReader(
      tester,
      server,
      find.textContaining('Chapter 1, paragraph', findRichText: true),
      followAccount: true,
    );
    blockList(tester).showItem(60);
    await tester.pumpAndSettle();
    final top = blockList(tester).topItem;

    await tester.tap(find.byTooltip(english.text('browse.checkpoint_add')));
    await tester.pumpAndSettle();
    expect(
      find.text(english.text('browse.checkpoint_at_text')),
      findsOneWidget,
    );
    await tester.enterText(
      find.widgetWithText(TextField, english.text('browse.checkpoint_name')),
      'The Party',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    final added = server.requests.singleWhere(
      (request) =>
          request.method == 'POST' &&
          request.url.path == '/api/v1/books/7/checkpoints',
    );
    expect(top, 60, reason: 'moved from where it opened');
    expect(jsonDecode(added.body), {
      'name': 'The Party',
      'position': 60,
      'total': longBookBlocks,
    });
  });

  testWidgets(
    'a flowing book saves the block at the top once it rests, and its end as finished',
    (tester) async {
      final server = progressServer(longBook);
      await openReader(
        tester,
        server,
        find.textContaining('Chapter 1, paragraph 1:', findRichText: true),
      );
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).last)
          .position;

      position.jumpTo(3000);
      await tester.pump();
      final top = blockList(tester).topItem!;
      await tester.pump(const Duration(seconds: 2));
      expect(progressSaves(server), [
        {'position': top, 'total': longBookBlocks},
      ]);

      // The guessed length firms up as the last blocks are built.
      for (var step = 0; step < 50; step++) {
        position.jumpTo(position.maxScrollExtent);
        await tester.pump();
        if (position.extentAfter < 1) {
          break;
        }
      }
      await tester.pump();

      final saves = progressSaves(server);
      expect(saves, hasLength(2), reason: 'the end drops the move waiting');
      // The block at the top at the end, among the last chapter's last paragraphs.
      expect(
        saves.last,
        allOf(
          containsPair('total', longBookBlocks),
          containsPair('finished', true),
          containsPair('position', greaterThan(longBookBlocks - 10)),
        ),
      );
    },
  );

  testWidgets("a flowing book offers its series' next book once a scroll ends at its bottom, and takes it "
      'away when a scroll leaves it', (tester) async {
    final server = progressServer(longBook, inSeries: true);
    await openReader(
      tester,
      server,
      find.textContaining('Chapter 1, paragraph 1:', findRichText: true),
    );
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).last)
        .position;
    expect(nextVolume(), findsNothing);

    // The guessed length firms up as the last blocks are built.
    for (var step = 0; step < 50; step++) {
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      if (position.extentAfter < 1) {
        break;
      }
    }
    await tester.pump();
    await tester.pump();
    expect(nextVolume(), findsOneWidget);

    position.jumpTo(position.pixels - 2000);
    await tester.pump();
    await tester.pump();
    expect(nextVolume(), findsNothing);
  });

  testWidgets(
    "a fixed-layout book opened on its last page offers its series' next book",
    (tester) async {
      await openReader(
        tester,
        progressServer(
          fixedBook,
          progress: {'position': 1, 'total': 2, 'finished': false},
          inSeries: true,
        ),
        find.text('The second page', findRichText: true),
      );
      await tester.pump();

      expect(nextVolume(), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('The first page', findRichText: true), findsOneWidget);
      expect(nextVolume(), findsNothing);
    },
  );

  testWidgets('a fixed-layout book opens at the page it was left on', (
    tester,
  ) async {
    final server = progressServer(
      fixedBook,
      progress: {'position': 1, 'total': 2, 'finished': false},
    );

    await openReader(
      tester,
      server,
      find.text('The second page', findRichText: true),
    );

    expect(
      find.text(english.text('reader.page_of', {'page': 2, 'count': 2})),
      findsOneWidget,
    );
    expect(progressSaves(server), [
      {'position': 1, 'total': 2, 'finished': true, 'utc_offset': utcOffsetNow},
    ], reason: 'its last page shows as it opens: the end');
  });

  /// A fixed-layout EPUB of five pages, each saying "Page n", its spine entries carrying [sides],
  /// with [spread] as its `rendition:spread`; with [contents], an entry for page 3, "Third".
  List<int> fivePages({
    Map<String, String> sides = const {},
    String? spread,
    bool contents = false,
  }) => epubBytes({
    'META-INF/container.xml': containerXml(),
    'OEBPS/content.opf': packageXml(
      {
        if (contents) 'nav': 'nav.xhtml',
        for (var number = 1; number <= 5; number++)
          'p$number': 'p$number.xhtml',
      },
      [for (var number = 1; number <= 5; number++) 'p$number'],
      fixedLayout: true,
      spread: spread,
      spineProperties: sides,
      properties: {if (contents) 'nav': 'nav'},
    ),
    if (contents)
      'OEBPS/nav.xhtml': navXhtml(
        '<ol><li><a href="p3.xhtml">Third</a></li></ol>',
      ),
    for (var number = 1; number <= 5; number++)
      'OEBPS/p$number.xhtml': fixedPageXhtml(
        '<div style="left:100px;top:100px">Page $number</div>',
      ),
  });

  /// The device's preferences, with two pages side by side.
  Future<PreferencesController> twoPages() async {
    final preferences = PreferencesController(
      store: MemoryPreferencesStore()
        ..preferences = const Preferences(doublePages: true),
    );
    await preferences.load();
    return preferences;
  }

  Finder status(String key, Map<String, Object> values) =>
      find.text(english.text(key, values));

  Finder pageSaying(int number) =>
      find.text('Page $number', findRichText: true);

  testWidgets(
    'with two pages on, a fixed-layout book shows its cover alone, then its pages in pairs',
    (tester) async {
      await openReader(
        tester,
        fileServer(() async => file(fivePages())),
        pageSaying(1),
        preferences: await twoPages(),
      );
      expect(status('reader.page_of', {'page': 1, 'count': 5}), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();

      expect(pageSaying(2), findsOneWidget);
      expect(pageSaying(3), findsOneWidget);
      expect(
        status('reader.pages_of', {'first': 2, 'last': 3, 'count': 5}),
        findsOneWidget,
      );
    },
  );

  testWidgets('pages pair as the book declares them, its cover too', (
    tester,
  ) async {
    await openReader(
      tester,
      fileServer(
        () async => file(
          fivePages(
            sides: {'p1': 'page-spread-left', 'p2': 'page-spread-right'},
          ),
        ),
      ),
      pageSaying(1),
      preferences: await twoPages(),
    );

    expect(pageSaying(2), findsOneWidget);
    expect(
      status('reader.pages_of', {'first': 1, 'last': 2, 'count': 5}),
      findsOneWidget,
    );
  });

  testWidgets(
    'a book that asks for one page at a time shows them so, without the switch',
    (tester) async {
      await openReader(
        tester,
        fileServer(() async => file(fivePages(spread: 'none'))),
        pageSaying(1),
        preferences: await twoPages(),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();

      expect(status('reader.page_of', {'page': 2, 'count': 5}), findsOneWidget);
      expect(find.byType(DoublePagesButton), findsNothing);
    },
  );

  testWidgets("a fixed-layout book's contents hold the chapters an admin added among its own "
      'entries, by page; a chapter goes to its page', (tester) async {
    final server = fileServer(
      () async => file(fivePages(contents: true)),
      chapters: jsonAnswer([
        {'id': 1, 'book_id': 7, 'name': 'Opening', 'page': 0},
        {'id': 2, 'book_id': 7, 'name': 'Late', 'page': 4},
      ]),
    );
    await openReader(tester, server, pageSaying(1));
    await tester.tap(find.byTooltip(english.text('reader.contents')));
    await tester.pumpAndSettle();

    double top(String title) =>
        tester.getTopLeft(find.widgetWithText(ListTile, title)).dy;
    expect(top('Opening'), lessThan(top('Third')));
    expect(top('Third'), lessThan(top('Late')));

    await tester.tap(find.widgetWithText(ListTile, 'Late'));
    await tester.pumpAndSettle();
    expect(pageSaying(5), findsOneWidget);
    expect(status('reader.page_of', {'page': 5, 'count': 5}), findsOneWidget);
  });

  testWidgets('a contents entry goes to the pair that holds its page', (
    tester,
  ) async {
    await openReader(
      tester,
      fileServer(() async => file(fivePages(contents: true))),
      pageSaying(1),
      preferences: await twoPages(),
    );

    await chooseInContents(tester, 'Third');

    expect(pageSaying(3), findsOneWidget);
    expect(
      status('reader.pages_of', {'first': 2, 'last': 3, 'count': 5}),
      findsOneWidget,
    );
  });

  testWidgets(
    'a fixed-layout book opened on its last pair is finished at once',
    (tester) async {
      final server = progressServer(
        fivePages(),
        progress: {'position': 3, 'total': 5, 'finished': false},
      );

      await openReader(
        tester,
        server,
        pageSaying(4),
        preferences: await twoPages(),
      );

      expect(
        status('reader.pages_of', {'first': 4, 'last': 5, 'count': 5}),
        findsOneWidget,
      );
      expect(progressSaves(server), [
        {
          'position': 4,
          'total': 5,
          'finished': true,
          'utc_offset': utcOffsetNow,
        },
      ]);
    },
  );

  group("the book's own style", () {
    /// A flowing EPUB of one chapter whose body holds [body], its stylesheet [css]; [files] are
    /// more of its files, such as fonts, and [package] its package file, contents and all.
    List<int> styledBook(
      String body,
      String css, {
      Map<String, Object> files = const {},
    }) => epubBytes({
      'META-INF/container.xml': containerXml(),
      'OEBPS/content.opf': packageXml({'one': 'one.xhtml'}, ['one']),
      'OEBPS/one.xhtml': chapterXhtml(body),
      'OEBPS/style.css': css,
      ...files,
    });

    Finder text(String text) => find.text(text, findRichText: true);

    double emOf(WidgetTester tester) =>
        Theme.of(tester.element(find.byType(Scrollable).last))
            .textTheme
            .bodyLarge!
            .fontSize! *
        MediaQuery.textScalerOf(tester.element(find.byType(Scrollable).last))
            .scale(1);

    /// The room between the text [above] and the text [below] it.
    double gap(WidgetTester tester, String above, String below) =>
        tester.getRect(text(below)).top - tester.getRect(text(above)).bottom;

    /// The style the text [shown] is drawn in, its spans' styles merged.
    TextStyle styleOfText(WidgetTester tester, String shown) {
      final rich = tester.widget<RichText>(text(shown));
      TextStyle? found;
      void visit(InlineSpan span, TextStyle inherited) {
        final style = inherited.merge(span.style);
        if (span is TextSpan) {
          if (span.text?.contains(shown) ?? false) {
            found ??= style;
          }
          for (final child in span.children ?? const <InlineSpan>[]) {
            visit(child, style);
          }
        }
      }

      visit(rich.text, const TextStyle());
      return found!;
    }

    /// Whether anything on screen is filled with [color].
    bool filledWith(Color color) => find
        .byWidgetPredicate(
          (widget) => switch (widget) {
            DecoratedBox(:final BoxDecoration decoration) =>
              decoration.color == color,
            Container(:final BoxDecoration decoration) =>
              decoration.color == color,
            ColoredBox(color: final filled) => filled == color,
            _ => false,
          },
        )
        .evaluate()
        .isNotEmpty;

    testWidgets("the gap above a block is the larger of the margins the book gives it and the block "
        'before it; in the plain style, 1 em', (tester) async {
      await openReader(
        tester,
        fileServer(
          () async => file(
            styledBook(
              '<p>One</p><p>Two</p><p class="far">Three</p>',
              'p { margin: 0 } .far { margin-top: 2em }',
            ),
          ),
        ),
        text('One'),
      );
      final em = emOf(tester);

      expect(gap(tester, 'One', 'Two'), moreOrLessEquals(0));
      expect(gap(tester, 'Two', 'Three'), moreOrLessEquals(2 * em));

      await tester.tap(find.byTooltip(english.text('reader.plain_style')));
      await tester.pumpAndSettle();

      expect(gap(tester, 'One', 'Two'), moreOrLessEquals(em));
      expect(gap(tester, 'Two', 'Three'), moreOrLessEquals(em));
    });

    testWidgets("the gaps grow with the system's text size, as the text does", (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openReader(
        tester,
        fileServer(
          () async => file(
            styledBook(
              '<p>One</p><p class="far">Two</p>',
              'p { margin: 0 } .far { margin-top: 2em }',
            ),
          ),
        ),
        text('One'),
      );
      final size = Theme.of(tester.element(find.byType(Scrollable).last))
          .textTheme
          .bodyLarge!
          .fontSize!;

      expect(gap(tester, 'One', 'Two'), moreOrLessEquals(2 * size * 1.5));

      await tester.tap(find.byTooltip(english.text('reader.plain_style')));
      await tester.pumpAndSettle();

      expect(gap(tester, 'One', 'Two'), moreOrLessEquals(size * 1.5));
    });

    testWidgets(
      'a block the book hides takes no room; the plain style shows it',
      (tester) async {
        await openReader(
          tester,
          fileServer(
            () async => file(
              styledBook(
                '<p>One</p><p class="hide">Hidden</p><p>Two</p>',
                'p { margin: 1em 0 } .hide { display: none }',
              ),
            ),
          ),
          text('One'),
        );
        final em = emOf(tester);

        expect(text('Hidden'), findsNothing);
        expect(gap(tester, 'One', 'Two'), moreOrLessEquals(em));

        await tester.tap(find.byTooltip(english.text('reader.plain_style')));
        await tester.pumpAndSettle();

        expect(text('Hidden'), findsOneWidget);
      },
    );

    testWidgets("a book's fonts load before its first block shows, and its text shows in them, at the "
        'size the book gives it', (tester) async {
      final loading = Completer<void>();
      final loads = <(String, int)>[];
      EpubReader.loadFontForTests = (family, files) {
        loads.add((family, files.length));
        return loading.future;
      };
      addTearDown(() => EpubReader.loadFontForTests = null);
      final server = fileServer(
        () async => file(
          styledBook(
            '<h1 class="title">Title</h1><p>Text</p>',
            '''
@font-face { font-family: "Gotham"; src: url(fonts/gotham.ttf) }
.title { font-family: "Gotham", sans-serif; font-size: 140% }''',
            files: {
              'OEBPS/fonts/gotham.ttf': [1, 2, 3],
            },
          ),
        ),
      );

      await openReader(tester, server, find.text('never shown'));

      expect(loads, [('book7-Gotham', 1)]);
      expect(text('Title'), findsNothing, reason: 'waiting for its font');
      loading.complete();
      await runUntil(tester, text('Title'));
      final title = styleOfText(tester, 'Title');
      expect(title.fontFamily, 'book7-Gotham');
      expect(title.fontSize, moreOrLessEquals(emOf(tester) * 1.4));
    });

    testWidgets("on a light page the book's colours show; on a dark one the app's, without the book's "
        "backgrounds; a link takes the app's colour on both", (tester) async {
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      const red = Color(0xFFFF0000);
      const green = Color(0xFF00FF00);
      const blue = Color(0xFF3333FF);
      final server = fileServer(
        () async => file(
          styledBook(
            '<p class="red">Red text</p><p><a href="one.xhtml">A link</a></p>',
            '.red { color: #ff0000; background-color: #00ff00 } a { color: #3333ff }',
          ),
        ),
      );

      await openReader(tester, server, text('Red text'));
      expect(styleOfText(tester, 'Red text').color, red);
      expect(filledWith(green), isTrue);
      expect(styleOfText(tester, 'A link').color, isNot(blue));
      expect(
        styleOfText(tester, 'A link').color,
        lightTheme.colorScheme.primary,
      );

      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pumpAndSettle();

      expect(styleOfText(tester, 'Red text').color, isNot(red));
      expect(filledWith(green), isFalse);
      expect(styleOfText(tester, 'A link').color, isNot(blue));
      expect(
        styleOfText(tester, 'A link').color,
        darkTheme.colorScheme.primary,
      );
    });

    testWidgets(
      "a link takes the app's colour with the book's own style off too",
      (tester) async {
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        final server = fileServer(
          () async => file(
            styledBook(
              '<p><a href="one.xhtml">A link</a></p>',
              'a { color: #3333ff }',
            ),
          ),
        );
        await openReader(tester, server, text('A link'));

        await tester.tap(find.byTooltip(english.text('reader.plain_style')));
        await tester.pumpAndSettle();
        expect(
          styleOfText(tester, 'A link').color,
          lightTheme.colorScheme.primary,
        );

        tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
        await tester.pumpAndSettle();
        expect(
          styleOfText(tester, 'A link').color,
          darkTheme.colorScheme.primary,
        );
      },
    );

    testWidgets("a picture's title shows in the app's tooltip, as the reader's own buttons' do, on a "
        'light page and a dark one', (tester) async {
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final server = fileServer(
        () async => file(
          styledBook(
            '<p><img src="dish.png" alt="A dish" title="Fried rice"/></p>',
            'p { margin: 0 }',
            files: {'OEBPS/dish.png': onePixelPng},
          ),
        ),
      );
      Finder tooltip(String message) => find.byWidgetPredicate(
        (widget) => widget is Tooltip && widget.message == message,
      );

      /// The text colour, font, text size and box colour [message]'s tooltip shows in.
      Future<(Color?, String?, double?, Color?)> lookOf(String message) async {
        tester.state<TooltipState>(tooltip(message)).ensureTooltipVisible();
        await tester.pump(const Duration(seconds: 1));
        final shown = find.text(message);
        final style = tester
            .widget<RichText>(
              find.descendant(of: shown, matching: find.byType(RichText)),
            )
            .text
            .style!;
        final box = tester
            .widget<Container>(
              find.ancestor(of: shown, matching: find.byType(Container)).first,
            )
            .decoration;
        Tooltip.dismissAllToolTips();
        await tester.pumpAndSettle();
        return (
          style.color,
          style.fontFamily,
          style.fontSize,
          (box! as BoxDecoration).color,
        );
      }

      await openReader(tester, server, tooltip('Fried rice'));

      for (final brightness in Brightness.values) {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        await tester.pumpAndSettle();
        expect(
          await lookOf('Fried rice'),
          await lookOf(english.text('reader.plain_style')),
          reason: brightness.name,
        );
      }
    });

    testWidgets("a first line that starts with text is indented as the book gives it, at the reader's "
        'text size', (tester) async {
      await openReader(
        tester,
        fileServer(
          () async => file(
            styledBook(
              '<p>Indented</p><p class="flush">Flush</p>',
              'p { text-indent: 2em } .flush { text-indent: 0 }',
            ),
          ),
        ),
        find.textContaining('Indented', findRichText: true),
      );
      final em = emOf(tester);
      Finder indents(String shown) => find.descendant(
        of: find.ancestor(
          of: find.textContaining(shown, findRichText: true),
          matching: find.byType(HtmlWidget),
        ),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is SizedBox &&
              widget.width != null &&
              (widget.width! - 2 * em).abs() < 0.01,
        ),
      );

      expect(indents('Indented'), findsOneWidget);
      expect(indents('Flush'), findsNothing);
    });

    testWidgets('the switch shows the plain style with the block at the top still there, and keeps the '
        'choice on the device', (tester) async {
      final store = MemoryPreferencesStore();
      final preferences = PreferencesController(store: store);
      await preferences.load();
      await openReader(
        tester,
        fileServer(
          () async => file(
            styledBook(
              '<h1 class="big">Title</h1>'
                  '${[for (var paragraph = 1; paragraph <= 60; paragraph++) '<p>Paragraph $paragraph: ${'words ' * 30}</p>'].join()}',
              '.big { font-size: 3em } p { margin: 0 }',
            ),
          ),
        ),
        text('Title'),
        preferences: preferences,
      );
      expect(
        styleOfText(tester, 'Title').fontSize,
        moreOrLessEquals(emOf(tester) * 3),
      );
      blockList(tester).showItem(30);
      await tester.pumpAndSettle();
      final top = blockList(tester).topItem;

      await tester.tap(find.byTooltip(english.text('reader.plain_style')));
      await tester.pumpAndSettle();

      expect(blockList(tester).topItem, top);
      expect(store.preferences?.bookStyle, isFalse);
      expect(find.byTooltip(english.text('reader.book_style')), findsOneWidget);

      blockList(tester).showItem(0);
      await tester.pumpAndSettle();
      expect(
        styleOfText(tester, 'Title').fontSize,
        isNot(moreOrLessEquals(emOf(tester) * 3)),
        reason: "the app's own heading size",
      );
    });

    testWidgets(
      "the book's length stays put while scrolling through blocks of its own sizes and gaps",
      (tester) async {
        await openReader(
          tester,
          fileServer(
            () async => file(
              styledBook(
                [
                  for (var block = 1; block <= 30; block++)
                    '<p class="short">Short $block</p>',
                  for (var block = 1; block <= 30; block++)
                    '<p class="long">Long $block: ${'words ' * 100}</p>',
                ].join(),
                '.short { font-size: 2em; margin: 0.5em 0 } .long { font-size: 0.8em; margin: 0 }',
              ),
            ),
          ),
          text('Short 1'),
        );
        final position = tester
            .state<ScrollableState>(find.byType(Scrollable).last)
            .position;

        final lengths = <double>[];
        for (var step = 0; step < 500; step++) {
          lengths.add(position.maxScrollExtent);
          if (position.pixels >= position.maxScrollExtent) {
            break;
          }
          position.jumpTo(
            math.min(position.pixels + 300, position.maxScrollExtent),
          );
          await tester.pump();
        }

        final length = lengths.last;
        for (final (step, guess) in lengths.indexed) {
          expect(
            guess,
            moreOrLessEquals(length, epsilon: length * 0.05),
            reason: 'the length guessed at step $step of ${lengths.length}',
          );
        }
      },
    );
  });

  group('printed pages', () {
    /// A flowing EPUB of one chapter in three printed pages — xii, 1 and 2 — of 20 paragraphs
    /// each, with contents going to the second.
    final pagedBook = epubBytes({
      'META-INF/container.xml': containerXml(),
      'OEBPS/content.opf': packageXml(
        {'nav': 'nav.xhtml', 'one': 'one.xhtml'},
        ['one'],
        properties: {'nav': 'nav'},
      ),
      'OEBPS/nav.xhtml': navXhtml(
        '<ol><li><a href="one.xhtml#two">Page two</a></li></ol>',
      ),
      'OEBPS/one.xhtml': chapterXhtml(
        '<section xmlns:epub="http://www.idpf.org/2007/ops">'
        '${[
          for (final (index, page) in ['xii', '1', '2'].indexed) ...[
            '<h2 id="${['front', 'one', 'two'][index]}">'
                '<span epub:type="pagebreak" title="$page"/>Printed page $page</h2>',
            for (var paragraph = 1; paragraph <= 20; paragraph++) '<p>Page $page, paragraph $paragraph: ${'words ' * 30}</p>',
          ],
        ].join()}'
        '</section>',
      ),
    });

    /// What the reader shows under its pages; null for nothing.
    Widget? status(WidgetTester tester) =>
        tester.widget<ReaderFrame>(find.byType(ReaderFrame)).status;

    testWidgets('a flowing book shows no status line, even one that marks its printed pages: as it '
        'opens, after a scroll and after a jump', (tester) async {
      await openReader(
        tester,
        fileServer(() async => file(pagedBook)),
        find.text('Printed page xii', findRichText: true),
      );
      expect(status(tester), isNull);

      await tester.scrollUntilVisible(
        find.textContaining(
          'Page 1, paragraph 10:',
          findRichText: true,
          skipOffstage: false,
        ),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      expect(status(tester), isNull);

      // The scroll hid the bar.
      tester.state<ReaderFrameState>(find.byType(ReaderFrame)).toggleBar();
      await tester.pumpAndSettle();
      await chooseInContents(tester, 'Page two');
      expect(
        find.text('Printed page 2', findRichText: true),
        findsOneWidget,
        reason: 'the jump went to the second page',
      );
      expect(status(tester), isNull);
    });
  });
}
