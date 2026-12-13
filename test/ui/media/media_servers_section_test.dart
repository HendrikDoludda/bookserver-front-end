import 'dart:async';

import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_server_store.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/media/media_server_form_screen.dart';
import 'package:bookserver/ui/media/plex_sign_in_screen.dart';
import 'package:bookserver/ui/settings_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../support/account_server.dart';
import '../../support/fake_media_servers.dart';
import '../../support/fake_server.dart';
import '../../support/media_fixtures.dart';
import '../../support/media_sign_in_server.dart';
import '../../support/memory_media_server_store.dart';
import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  late MediaSignInServer signIns;
  late FakeMediaServers adapters;
  late MemoryMediaServerStore store;
  late List<Completer<void>> waits;
  setUp(() {
    signIns = MediaSignInServer();
    adapters = FakeMediaServers();
    store = MemoryMediaServerStore();
    waits = [];
  });

  /// The id the recorded Jellyfin server answers with.
  String jellyfinId() =>
      mediaFixtureMap('jellyfin', 'system_info_public')['Id']! as String;

  /// A book server answering what the libraries and the settings ask, for alice, account 1.
  FakeServer settingsServer() {
    final account = AccountServer();
    return bookServer(
      (request) async =>
          account.answer(request) ??
          switch ((request.method, request.url.path)) {
            ('GET', '/api/v1/libraries') => jsonAnswer([]),
            ('GET', '/api/v1/locales') => jsonAnswer([
              {
                'code': 'en',
                'display_name': 'English',
                'icon': null,
                'is_default': true,
              },
            ]),
            ('GET', '/api/v1/account/settings') => jsonAnswer({'locale': null}),
            ('GET', '/api/v1/account/totp') => jsonAnswer({
              'enabled': false,
              'recovery_codes_left': 0,
            }),
            ('POST', '/api/v1/auth/logout') => http.Response('', 204),
            _ => notFound(),
          },
    );
  }

  Finder text(String key, [Map<String, Object> values = const {}]) =>
      find.text(english.text(key, values));

  Finder tileOf(String name) => find.widgetWithText(ListTile, name);

  Finder inDialog(Finder finder) =>
      find.descendant(of: find.byType(AlertDialog), matching: finder);

  /// Lets requests and screens move on: a waiting screen's progress bar never settles.
  Future<void> moveOn(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    await tester.pump(const Duration(seconds: 1));
  }

  /// Starts signed in as alice with [records] kept for her, and opens the settings at the media
  /// servers. Each check of a plex.tv code waits for one of [waits] to complete.
  Future<void> atMediaServers(
    WidgetTester tester, {
    List<MediaServerRecord> records = const [],
    bool allowHttp = true,
  }) async {
    if (records.isNotEmpty) {
      store.stored = StoredMediaServers(
        server: testOrigin,
        userId: 1,
        confirmed: true,
        records: records,
      );
    }
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: settingsServer(),
      allowHttp: allowHttp,
      followAccount: true,
      mediaStore: store,
      mediaAdapters: adapters,
      mediaSignIn: signIns,
      plexWait: () {
        final wait = Completer<void>();
        waits.add(wait);
        return wait.future;
      },
    );
    await tester.pumpAndSettle();
    await chooseInUserMenu(tester, english, 'menu.settings');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      text('media.add'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(SettingsScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
  }

  /// Opens Add and chooses [kind].
  Future<void> add(WidgetTester tester, MediaServerKind kind) async {
    await tester.tap(text('media.add'));
    await tester.pumpAndSettle();
    await tester.tap(text('media.kind_${kind.name}'));
    await moveOn(tester);
  }

  /// Chooses [key] in the menu of the server named [name].
  Future<void> choose(WidgetTester tester, String name, String key) async {
    await tester.tap(
      find.descendant(
        of: tileOf(name),
        matching: find.byWidgetPredicate((widget) => widget is PopupMenuButton),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(text(key).last);
    await moveOn(tester);
  }

  Finder formField(int index) => find
      .descendant(
        of: find.byType(MediaServerFormScreen),
        matching: find.byType(TextField),
      )
      .at(index);

  String typedIn(WidgetTester tester, int index) =>
      tester.widget<TextField>(formField(index)).controller!.text;

  /// Fills the form — the address only when given — and signs in.
  Future<void> signIn(
    WidgetTester tester, {
    String? address,
    String username = 'jo',
    String password = 'secret',
  }) async {
    if (address != null) {
      await tester.enterText(formField(0), address);
    }
    await tester.enterText(formField(1), username);
    await tester.enterText(formField(2), password);
    await tester.tap(text('media.sign_in'));
    await moveOn(tester);
  }

  /// Lets the next check of the plex.tv code go.
  Future<void> check(WidgetTester tester) async {
    waits.last.complete();
    await moveOn(tester);
  }

  List<String> askedFor() => [
    for (final request in signIns.requests)
      '${request.method} ${request.url.host}${request.url.path}',
  ];

  List<(String, String, String?)> kept() => [
    for (final record in store.stored?.records ?? <MediaServerRecord>[])
      (record.id, record.name, record.token),
  ];

  testWidgets('with none added, it says what they are for, and Add offers Plex, Jellyfin and '
      'Emby, each with how it signs in', (tester) async {
    await atMediaServers(tester);

    expect(text('media.servers'), findsOneWidget);
    expect(text('media.none'), findsOneWidget);
    await tester.tap(text('media.add'));
    await tester.pumpAndSettle();

    expect(find.byType(SimpleDialog), findsOneWidget);
    for (final kind in MediaServerKind.values) {
      expect(text('media.kind_${kind.name}'), findsOneWidget);
    }
    expect(text('media.add_with_code'), findsOneWidget);
    expect(text('media.add_with_password'), findsNWidgets(2));
  });

  testWidgets('each server shows its name, kind and address; a signed-out one says so, and its '
      'menu offers Sign in again in place of Sign out', (tester) async {
    await atMediaServers(
      tester,
      records: [
        mediaRecord('a'),
        mediaRecord('b', kind: MediaServerKind.plex, name: 'Den', token: null),
      ],
    );

    expect(text('media.none'), findsNothing);
    expect(
      find.descendant(
        of: tileOf('Living room'),
        matching: find.text('Jellyfin · media-a.example.net'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: tileOf('Den'),
        matching: find.text('Plex · media-b.example.net'),
      ),
      findsOneWidget,
    );
    expect(text('media.signed_out'), findsOneWidget);
    expect(
      find.descendant(of: tileOf('Den'), matching: text('media.signed_out')),
      findsOneWidget,
    );

    Future<List<String>> menuOf(String name) async {
      await tester.tap(
        find.descendant(
          of: tileOf(name),
          matching: find.byWidgetPredicate(
            (widget) => widget is PopupMenuButton,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final entries = [
        for (final item in tester.widgetList<Text>(
          find.descendant(
            of: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
            matching: find.byType(Text),
          ),
        ))
          item.data!,
      ];
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();
      return entries;
    }

    expect(await menuOf('Living room'), [
      english.text('media.sign_out'),
      english.text('manage.remove'),
    ]);
    expect(await menuOf('Den'), [
      english.text('media.sign_in_again'),
      english.text('manage.remove'),
    ]);
  });

  group('Jellyfin and Emby', () {
    testWidgets('a Jellyfin server is added with its address, a username and a password, as '
        'the server names itself', (tester) async {
      await atMediaServers(tester);
      await add(tester, MediaServerKind.jellyfin);

      expect(find.byType(MediaServerFormScreen), findsOneWidget);
      expect(
        text('media.sign_in_to', {'name': english.text('media.kind_jellyfin')}),
        findsOneWidget,
      );
      expect(text('media.address_explanation'), findsOneWidget);
      await signIn(tester, address: 'jellyfin.example.net:8920');

      expect(find.byType(MediaServerFormScreen), findsNothing);
      expect(
        find.descendant(
          of: tileOf('Living room'),
          matching: find.text('Jellyfin · jellyfin.example.net:8920'),
        ),
        findsOneWidget,
      );
      expect(askedFor(), [
        'GET jellyfin.example.net/System/Info/Public',
        'POST jellyfin.example.net/Users/AuthenticateByName',
      ]);
      final [record] = store.stored!.records;
      expect(record.kind, MediaServerKind.jellyfin);
      expect(record.serverId, jellyfinId());
      expect(record.addresses, [jellyfinAddress]);
      expect(record.token, 'token-1');
    });

    testWidgets('an Emby server chosen is added as Emby', (tester) async {
      await atMediaServers(tester);
      await add(tester, MediaServerKind.emby);

      expect(
        text('media.sign_in_to', {'name': english.text('media.kind_emby')}),
        findsOneWidget,
      );
      await signIn(tester, address: 'https://emby.example.net:8920');

      expect(
        find.descendant(
          of: tileOf('Living room'),
          matching: find.text('Emby · emby.example.net:8920'),
        ),
        findsOneWidget,
      );
      expect(store.stored!.records.single.kind, MediaServerKind.emby);
    });

    testWidgets('a refused password says so and keeps what was typed', (
      tester,
    ) async {
      await atMediaServers(tester);
      await add(tester, MediaServerKind.jellyfin);

      await signIn(
        tester,
        address: 'jellyfin.example.net:8920',
        password: 'wrong',
      );

      expect(find.byType(MediaServerFormScreen), findsOneWidget);
      expect(text('media.credentials_refused'), findsOneWidget);
      expect(typedIn(tester, 0), 'jellyfin.example.net:8920');
      expect(typedIn(tester, 1), 'jo');
      expect(typedIn(tester, 2), 'wrong');
      expect(store.stored, isNull);

      await signIn(tester, password: 'secret');
      expect(find.byType(MediaServerFormScreen), findsNothing);
      expect(store.stored!.records, hasLength(1));
    });

    testWidgets("an address with a path, without https, that isn't one, the book server's own, "
        'or where no Jellyfin or Emby answers is refused under the address, before any password '
        'goes out', (tester) async {
      await atMediaServers(tester, allowHttp: false);
      await add(tester, MediaServerKind.jellyfin);

      Future<void> refused(String address, Finder why) async {
        await signIn(tester, address: address);
        expect(why, findsOneWidget, reason: address);
        expect(find.byType(MediaServerFormScreen), findsOneWidget);
      }

      await refused(
        'https://jellyfin.example.net:8920/web/index.html',
        text('media.address_path'),
      );
      await refused(
        'http://jellyfin.example.net:8096',
        text('server.insecure_address'),
      );
      await refused('jelly fin', text('server.invalid_address'));
      await refused(testAddress, text('media.book_server_address'));
      expect(signIns.requests, isEmpty);

      await refused(
        'https://elsewhere.example.net',
        text('media.not_a_media_server'),
      );
      expect(askedFor(), ['GET elsewhere.example.net/System/Info/Public']);
      expect(store.stored, isNull);
    });

    testWidgets(
      'a server added again takes the place of its record, signed in anew',
      (tester) async {
        final old = MediaServerRecord(
          id: 'kept',
          kind: MediaServerKind.jellyfin,
          name: 'Old name',
          serverId: jellyfinId(),
          addresses: [jellyfinAddress],
          deviceId: 'device-old',
          userId: 'user-old',
          token: 'token-old',
        );
        await atMediaServers(tester, records: [old]);
        await add(tester, MediaServerKind.jellyfin);

        await signIn(tester, address: 'jellyfin.example.net:8920');

        expect(kept(), [('kept', 'Living room', 'token-1')]);
        expect(adapters.signedOut, ['token-old']);
      },
    );
  });

  group('Plex', () {
    testWidgets(
      'shows the code to enter at plex.tv/link until it is entered, then the '
      "account's servers to tick: those ticked are added",
      (tester) async {
        signIns.checksBeforeEntered = 1;
        await atMediaServers(tester);
        await add(tester, MediaServerKind.plex);

        expect(find.byType(PlexSignInScreen), findsOneWidget);
        expect(
          text('media.sign_in_to', {'name': english.text('media.kind_plex')}),
          findsOneWidget,
        );
        expect(text('media.plex_code_explanation'), findsOneWidget);
        expect(find.text('K7QZ'), findsOneWidget);
        expect(text('media.plex_open_link'), findsOneWidget);
        expect(text('media.plex_waiting'), findsOneWidget);
        await check(tester);
        expect(find.text('K7QZ'), findsOneWidget, reason: 'not entered yet');
        await check(tester);

        expect(text('media.plex_choose'), findsOneWidget);
        expect(find.text('K7QZ'), findsNothing);
        CheckboxListTile box(String name) => tester.widget<CheckboxListTile>(
          find.widgetWithText(CheckboxListTile, name),
        );
        expect(box('Living room').value, isTrue);
        expect(box("Sam's server").value, isTrue);
        expect(
          box('Old server').value,
          isTrue,
          reason: 'a debug build takes http',
        );
        expect(
          find.descendant(
            of: find.widgetWithText(CheckboxListTile, "Sam's server"),
            matching: text('media.plex_shared'),
          ),
          findsOneWidget,
        );
        expect(find.text('Phone'), findsNothing);

        await tester.tap(find.text("Sam's server"));
        await tester.tap(find.text('Old server'));
        await tester.pump();
        await tester.tap(text('manage.add'));
        await moveOn(tester);

        expect(find.byType(PlexSignInScreen), findsNothing);
        expect(
          find.descendant(
            of: tileOf('Living room'),
            matching: find.text('Plex · lan.example.net:32400'),
          ),
          findsOneWidget,
        );
        final [record] = store.stored!.records;
        expect(record.kind, MediaServerKind.plex);
        expect(record.serverId, 'plex-server-1');
        expect(record.token, 'token-1');
        expect(record.accountToken, 'token-1');
        final [ask, ...] = signIns.requests;
        expect(record.deviceId, ask.headers['x-plex-client-identifier']);
        expect(signIns.plexSignOuts, isEmpty, reason: 'the record keeps it');
      },
    );

    testWidgets("a server added already, or without an https address, can't be ticked; with "
        'none ticked, nothing can be added', (tester) async {
      await atMediaServers(
        tester,
        allowHttp: false,
        records: [
          mediaRecord(
            'a',
            kind: MediaServerKind.plex,
            serverId: 'plex-server-1',
            accountToken: 'token-9',
          ),
        ],
      );
      await add(tester, MediaServerKind.plex);
      await check(tester);

      CheckboxListTile box(String name) => tester.widget<CheckboxListTile>(
        find.widgetWithText(CheckboxListTile, name),
      );
      expect(box('Living room').value, isTrue);
      expect(box('Living room').onChanged, isNull);
      expect(text('media.plex_added_already'), findsOneWidget);
      expect(box('Old server').value, isFalse);
      expect(box('Old server').onChanged, isNull);
      expect(text('media.plex_no_address'), findsOneWidget);

      await tester.tap(find.text("Sam's server"));
      await tester.pump();
      FilledButton addButton() => tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, english.text('manage.add')),
      );
      expect(addButton().onPressed, isNull);
      await tester.tap(find.text("Sam's server"));
      await tester.pump();
      await tester.tap(text('manage.add'));
      await moveOn(tester);

      expect(
        [for (final record in store.stored!.records) record.serverId],
        ['plex-server-1', 'plex-server-2'],
      );
    });

    testWidgets(
      'an account without servers says so; leaving ends its sign-in at plex.tv',
      (tester) async {
        signIns.plexServers = [];
        await atMediaServers(tester);
        await add(tester, MediaServerKind.plex);
        await check(tester);

        expect(text('media.plex_none'), findsOneWidget);
        await tester.pageBack();
        await moveOn(tester);

        expect(signIns.plexSignOuts, ['token-1']);
        expect(store.stored, isNull);
      },
    );

    testWidgets('a code that runs out says so, with a new one; leaving while one shows asks '
        'plex.tv no more', (tester) async {
      signIns.codeExpired = true;
      await atMediaServers(tester);
      await add(tester, MediaServerKind.plex);
      await check(tester);

      expect(text('media.plex_code_expired'), findsOneWidget);
      expect(find.text('K7QZ'), findsNothing);
      signIns.codeExpired = false;
      signIns.checksBeforeEntered = 10;
      await tester.tap(text('media.plex_new_code'));
      await moveOn(tester);
      expect(find.text('K7QZ'), findsOneWidget);
      expect(
        askedFor().where((asked) => asked == 'POST plex.tv/api/v2/pins'),
        hasLength(2),
      );

      await tester.pageBack();
      await moveOn(tester);
      final before = signIns.requests.length;
      await check(tester);

      expect(signIns.requests, hasLength(before));
      expect(signIns.plexSignOuts, isEmpty, reason: 'no sign-in was got');
    });
  });

  group("a server's menu", () {
    testWidgets(
      'Sign out signs out of that server alone, which stays, signed out',
      (tester) async {
        await atMediaServers(
          tester,
          records: [
            mediaRecord('a'),
            mediaRecord('b', name: 'Den', token: 'token-2'),
          ],
        );

        await choose(tester, 'Living room', 'media.sign_out');

        expect(
          find.descendant(
            of: tileOf('Living room'),
            matching: text('media.signed_out'),
          ),
          findsOneWidget,
        );
        expect(text('media.signed_out'), findsOneWidget);
        expect(adapters.signedOut, ['token-1']);
        expect(kept(), [('a', 'Living room', null), ('b', 'Den', 'token-2')]);
      },
    );

    testWidgets("Sign in again opens Jellyfin's form at the server's address, and signs the same "
        'record in again with its device id', (tester) async {
      await atMediaServers(
        tester,
        records: [
          MediaServerRecord(
            id: 'a',
            kind: MediaServerKind.jellyfin,
            name: 'Den',
            serverId: jellyfinId(),
            addresses: [jellyfinAddress],
            deviceId: 'device-a',
            userId: 'user-a',
          ),
        ],
      );

      await choose(tester, 'Den', 'media.sign_in_again');
      expect(text('media.sign_in_to', {'name': 'Den'}), findsOneWidget);
      expect(typedIn(tester, 0), '$jellyfinAddress');
      await signIn(tester);

      expect(find.byType(MediaServerFormScreen), findsNothing);
      expect(kept(), [('a', 'Living room', 'token-1')]);
      expect(store.stored!.records.single.deviceId, 'device-a');
      expect(
        signIns.requests.last.headers['authorization'],
        contains('DeviceId="device-a"'),
      );
      expect(text('media.signed_out'), findsNothing);
    });

    testWidgets(
      'Sign in again where another server answers says so, and sends no password',
      (tester) async {
        await atMediaServers(
          tester,
          records: [
            MediaServerRecord(
              id: 'a',
              kind: MediaServerKind.jellyfin,
              name: 'Den',
              serverId: 'another-server',
              addresses: [jellyfinAddress],
              deviceId: 'device-a',
            ),
          ],
        );

        await choose(tester, 'Den', 'media.sign_in_again');
        await signIn(tester);

        expect(text('media.not_that_server', {'name': 'Den'}), findsOneWidget);
        expect(askedFor(), ['GET jellyfin.example.net/System/Info/Public']);
        expect(kept(), [('a', 'Den', null)]);
      },
    );

    testWidgets("Sign in again to Plex takes the record's server from the account, as the same "
        'app', (tester) async {
      await atMediaServers(
        tester,
        records: [
          mediaRecord(
            'p',
            kind: MediaServerKind.plex,
            name: "Sam's",
            serverId: 'plex-server-2',
            token: null,
          ),
        ],
      );

      await choose(tester, "Sam's", 'media.sign_in_again');
      expect(text('media.sign_in_to', {'name': "Sam's"}), findsOneWidget);
      await check(tester);

      expect(find.byType(PlexSignInScreen), findsNothing);
      final [record] = store.stored!.records;
      expect((record.id, record.name), ('p', "Sam's server"));
      expect((record.token, record.accountToken), ('token-2', 'token-1'));
      expect(record.deviceId, 'device-p');
      expect(
        signIns.requests.first.headers['x-plex-client-identifier'],
        'device-p',
      );
    });

    testWidgets("Sign in again to Plex with an account that hasn't the server says so; leaving "
        'ends that sign-in', (tester) async {
      await atMediaServers(
        tester,
        records: [
          mediaRecord(
            'p',
            kind: MediaServerKind.plex,
            name: 'Gone',
            serverId: 'plex-server-9',
            token: null,
          ),
        ],
      );

      await choose(tester, 'Gone', 'media.sign_in_again');
      await check(tester);

      expect(text('media.plex_missing', {'name': 'Gone'}), findsOneWidget);
      await tester.pageBack();
      await moveOn(tester);
      expect(signIns.plexSignOuts, ['token-1']);
      expect(kept(), [('p', 'Gone', null)]);
    });

    testWidgets(
      'Remove asks first; then the server goes and the app signs out of it',
      (tester) async {
        await atMediaServers(
          tester,
          records: [
            mediaRecord('a'),
            mediaRecord('b', name: 'Den', token: 'token-2'),
          ],
        );

        await choose(tester, 'Living room', 'manage.remove');
        expect(
          inDialog(text('media.remove_question', {'name': 'Living room'})),
          findsOneWidget,
        );
        expect(inDialog(text('media.remove_explanation')), findsOneWidget);
        await tester.tap(inDialog(text('manage.cancel')));
        await tester.pumpAndSettle();
        expect(tileOf('Living room'), findsOneWidget);
        expect(adapters.signedOut, isEmpty);

        await choose(tester, 'Living room', 'manage.remove');
        await tester.tap(inDialog(text('manage.remove')));
        await moveOn(tester);

        expect(tileOf('Living room'), findsNothing);
        expect(adapters.signedOut, ['token-1']);
        expect(kept(), [('b', 'Den', 'token-2')]);
      },
    );
  });
}
