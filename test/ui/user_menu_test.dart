import 'dart:convert';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_server_store.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/downloads_server.dart';
import '../support/fake_media_servers.dart';
import '../support/fake_server.dart';
import '../support/memory_media_server_store.dart';
import '../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });
  setUp(() => PaintingBinding.instance.imageCache.clear());

  /// A server with one library, whose signed-in user has the role [role] gives at each ask.
  FakeServer serverAsking(String Function() role) => bookServer(
    (request) async => switch (request.url.path) {
      '/api/v1/libraries' => jsonAnswer([
        {'id': 3, 'name': 'Manga', 'series_count': 1},
      ]),
      '/api/v1/account' => jsonAnswer({
        'id': 1,
        'username': 'alice',
        'email': 'alice@example.com',
        'email_verified': true,
        'role': role(),
        'created_at': 1700000000,
        'last_login': null,
      }),
      _ => notFound(),
    },
  );

  /// A server with one library, whose signed-in user has [role].
  FakeServer serverFor(String role) => serverAsking(() => role);

  Future<void> start(WidgetTester tester, FakeServer server) async {
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server,
      followAccount: true,
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a member sees Settings and Sign out, but no Manage', (
    tester,
  ) async {
    await start(tester, serverFor('member'));

    await tester.tap(find.byTooltip(english.text('menu.user')));
    await tester.pumpAndSettle();

    expect(find.text(english.text('menu.settings')), findsOneWidget);
    expect(find.text(english.text('menu.sign_out')), findsOneWidget);
    expect(find.text(english.text('menu.manage')), findsNothing);
  });

  testWidgets('an admin opens Manage, which lists libraries and series', (
    tester,
  ) async {
    await start(tester, serverFor('admin'));

    await chooseInUserMenu(tester, english, 'menu.manage');
    await tester.pumpAndSettle();

    expect(
      find.widgetWithText(AppBar, english.text('manage.title')),
      findsOneWidget,
    );
    expect(find.text(english.text('manage.libraries')), findsOneWidget);
    expect(find.text(english.text('manage.series')), findsOneWidget);
  });

  testWidgets(
    'an admin the server refuses by role loses Manage from the menu',
    (tester) async {
      var role = 'admin';
      final session = await pumpApp(
        tester,
        catalog: english,
        store: signedInStore(),
        server: serverAsking(() => role),
        followAccount: true,
      );
      await tester.pumpAndSettle();
      role = 'member';

      await expectLater(
        session.authorized<void>(
          (api, token) async => throw const ApiException(403, 'forbidden'),
        ),
        throwsA(isA<ApiException>()),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(english.text('menu.user')));
      await tester.pumpAndSettle();

      expect(find.text(english.text('menu.settings')), findsOneWidget);
      expect(find.text(english.text('menu.manage')), findsNothing);
    },
  );

  group('signing out', () {
    Finder inQuestion(String text) => find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text(text),
    );

    testWidgets(
      'while books are downloaded it asks with how many go: Cancel keeps the session and '
      'the downloads; Sign out sends the place that waits, then signs out and deletes them',
      (tester) async {
        final root = downloadsFolder();
        final server = downloadsServer();
        final downloads = await pumpAppWithDownloads(
          tester,
          catalog: english,
          server: server,
          root: root,
        );
        await downloadNow(tester, downloads, berserkBooks);

        await chooseInUserMenu(tester, english, 'menu.sign_out');
        await tester.pumpAndSettle();
        expect(inQuestion(english.text('menu.sign_out_title')), findsOneWidget);
        expect(
          inQuestion(english.plural('menu.sign_out_downloads', 2)),
          findsOneWidget,
        );
        expect(
          inQuestion(english.text('menu.sign_out_explanation')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(Text),
          ),
          findsNWidgets(5),
          reason:
              'the title, two lines and two buttons: no line for media servers',
        );
        await tester.tap(inQuestion(english.text('manage.cancel')));
        await tester.pumpAndSettle();
        expect(find.text(english.text('home.title')), findsOneWidget);
        expect(downloads.count, 2);
        expect(downloadedBooks(root), hasLength(2));

        final reached = DateTime.utc(2026, 12, 1, 9);
        downloads.reached(7, (position: 3, total: 10), at: reached);
        await chooseInUserMenu(tester, english, 'menu.sign_out');
        await tester.pumpAndSettle();
        await tester.tap(inQuestion(english.text('menu.sign_out')));
        await runFilesUntil(tester, () => downloadedBooks(root).isEmpty);
        await tester.pumpAndSettle();

        expect(
          find.text(english.text('login.username_or_email')),
          findsOneWidget,
        );
        expect(downloadedBooks(root), isEmpty);
        final paths = requestedPaths(server);
        expect(
          paths.indexOf('/api/v1/books/7/progress'),
          allOf(isNonNegative, lessThan(paths.indexOf('/api/v1/auth/logout'))),
        );
        final sent = server.requests.singleWhere(
          (request) => request.url.path == '/api/v1/books/7/progress',
        );
        expect(jsonDecode(sent.body), {
          'position': 3,
          'total': 10,
          'read_at': reached.millisecondsSinceEpoch ~/ 1000,
        });
      },
    );

    /// The account's media servers, kept for jo — account 3 of the downloads' server.
    MemoryMediaServerStore mediaFor(List<MediaServerRecord> records) =>
        MemoryMediaServerStore(
          StoredMediaServers(
            server: testOrigin,
            userId: 3,
            confirmed: true,
            records: records,
          ),
        );

    testWidgets(
      'while media servers are added it asks with how many go, beside the downloads: Cancel '
      'keeps them; Sign out signs out of them and deletes them, with the downloads',
      (tester) async {
        final root = downloadsFolder();
        final media = mediaFor([
          mediaRecord('a'),
          mediaRecord('b', token: 'token-2'),
        ]);
        final adapters = FakeMediaServers();
        final downloads = await pumpAppWithDownloads(
          tester,
          catalog: english,
          server: downloadsServer(),
          root: root,
          mediaStore: media,
          mediaAdapters: adapters,
        );
        await downloadNow(tester, downloads, [berserkBooks.first]);

        await chooseInUserMenu(tester, english, 'menu.sign_out');
        await tester.pumpAndSettle();
        expect(inQuestion(english.text('menu.sign_out_title')), findsOneWidget);
        expect(
          inQuestion(english.plural('menu.sign_out_downloads', 1)),
          findsOneWidget,
        );
        expect(
          inQuestion(english.plural('menu.sign_out_media', 2)),
          findsOneWidget,
        );
        expect(
          inQuestion(english.text('menu.sign_out_explanation')),
          findsOneWidget,
        );
        await tester.tap(inQuestion(english.text('manage.cancel')));
        await tester.pumpAndSettle();
        expect(media.stored?.records, hasLength(2));
        expect(adapters.signedOut, isEmpty);

        await chooseInUserMenu(tester, english, 'menu.sign_out');
        await tester.pumpAndSettle();
        await tester.tap(inQuestion(english.text('menu.sign_out')));
        await runFilesUntil(tester, () => downloadedBooks(root).isEmpty);
        await tester.pumpAndSettle();

        expect(
          find.text(english.text('login.username_or_email')),
          findsOneWidget,
        );
        expect(media.stored, isNull);
        expect(adapters.signedOut, unorderedEquals(['token-1', 'token-2']));
        expect(downloadedBooks(root), isEmpty);
      },
    );

    testWidgets(
      'with only media servers added it asks with their count alone',
      (tester) async {
        final media = mediaFor([mediaRecord('a')]);
        final adapters = FakeMediaServers();
        await pumpAppWithDownloads(
          tester,
          catalog: english,
          server: downloadsServer(),
          root: downloadsFolder(),
          mediaStore: media,
          mediaAdapters: adapters,
        );

        await chooseInUserMenu(tester, english, 'menu.sign_out');
        await tester.pumpAndSettle();
        expect(
          inQuestion(english.plural('menu.sign_out_media', 1)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(Text),
          ),
          findsNWidgets(5),
          reason: 'the title, two lines and two buttons: no line for downloads',
        );
        await tester.tap(inQuestion(english.text('menu.sign_out')));
        await tester.pumpAndSettle();

        expect(
          find.text(english.text('login.username_or_email')),
          findsOneWidget,
        );
        expect(media.stored, isNull);
        expect(adapters.signedOut, ['token-1']);
      },
    );

    testWidgets(
      'with only an album downloaded it asks too, and Sign out deletes it',
      (tester) async {
        final root = downloadsFolder();
        final downloads = await pumpAppWithDownloads(
          tester,
          catalog: english,
          server: downloadsServer(),
          root: root,
        );
        await downloadMusicNow(tester, downloads);
        expect(downloadedTracks(root), isNotEmpty);

        await chooseInUserMenu(tester, english, 'menu.sign_out');
        await tester.pumpAndSettle();
        expect(
          inQuestion(english.plural('menu.sign_out_downloads', 1)),
          findsOneWidget,
        );
        await tester.tap(inQuestion(english.text('menu.sign_out')));
        await runFilesUntil(
          tester,
          () =>
              downloadedMusicLists(root).isEmpty &&
              downloadedTracks(root).isEmpty,
        );
        await tester.pumpAndSettle();

        expect(
          find.text(english.text('login.username_or_email')),
          findsOneWidget,
        );
        expect(downloadedMusicLists(root), isEmpty);
        expect(
          downloadedTracks(root),
          isEmpty,
          reason: 'its tracks go with it',
        );
      },
    );

    testWidgets('with nothing downloaded it signs out at once', (tester) async {
      await pumpAppWithDownloads(
        tester,
        catalog: english,
        server: downloadsServer(),
        root: downloadsFolder(),
      );

      await chooseInUserMenu(tester, english, 'menu.sign_out');
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.text(english.text('login.username_or_email')),
        findsOneWidget,
      );
    });
  });
}
