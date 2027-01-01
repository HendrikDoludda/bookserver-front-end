import 'package:bookserver/i18n/catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/manage_server.dart';
import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  Map<String, Object?> running(
    String id, {
    String title = 'Heat',
    int? season,
    int? episode,
    bool picture = true,
    int seconds = 65,
  }) => {
    'id': id,
    'username': 'anna',
    'title': title,
    'season_number': season,
    'episode_number': episode,
    'picture': picture,
    'running_seconds': seconds,
  };

  Finder text(String key, [Map<String, Object> values = const {}]) =>
      find.text(english.text(key, values));

  /// Starts the app signed in as an admin, following the server's modules, and opens Manage.
  Future<void> openManage(WidgetTester tester, ManageServer server) async {
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server.fake,
      followAccount: true,
      followModules: true,
    );
    await tester.pumpAndSettle();
    await chooseInUserMenu(tester, english, 'menu.manage');
    await tester.pumpAndSettle();
  }

  Future<void> openConversion(WidgetTester tester, ManageServer server) async {
    await openManage(tester, server);
    await tester.tap(text('manage.conversion'));
    await tester.pumpAndSettle();
  }

  List<String> changes(ManageServer server) => [
    for (final request in server.fake.requests)
      if (request.method != 'GET' &&
          request.url.path.startsWith('/api/v1/video/'))
        '${request.method} ${request.url.path.split('/').skip(4).join('/')}'
                ' ${request.body}'
            .trim(),
  ];

  RadioGroup<Object?> choices(WidgetTester tester) =>
      tester.widget(find.byWidgetPredicate((widget) => widget is RadioGroup));

  testWidgets(
    'shows what converts, whose picture, how many at once, and that nothing runs',
    (tester) async {
      await openConversion(tester, ManageServer());

      expect(
        text('manage.conversion_chip', {'name': 'VideoToolbox'}),
        findsOneWidget,
      );
      expect('${choices(tester).groupValue}', endsWith('.hd'));
      expect(find.text('2'), findsOneWidget);
      expect(text('manage.conversion_idle'), findsOneWidget);
      expect(text('manage.conversion_no_hdr'), findsNothing);
    },
  );

  testWidgets('a choice goes to the server with what stays as it is', (
    tester,
  ) async {
    final server = ManageServer();
    await openConversion(tester, server);

    await tester.tap(text('manage.conversion_all'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3').last);
    await tester.pumpAndSettle();

    expect(changes(server), [
      'PUT conversion_settings {"pictures":"all","at_once":2}',
      'PUT conversion_settings {"pictures":"all","at_once":3}',
    ]);
    expect('${choices(tester).groupValue}', endsWith('.all'));
    expect(find.text('3'), findsOneWidget);
  });

  testWidgets('a choice the server refuses says why, and shows what holds', (
    tester,
  ) async {
    final server = ManageServer()
      ..conversionRefusal = 'invalid_conversion_limit';
    await openConversion(tester, server);

    await tester.tap(text('manage.conversion_off'));
    await tester.pumpAndSettle();

    expect(text('errors.invalid_conversion_limit'), findsOneWidget);
    expect('${choices(tester).groupValue}', endsWith('.hd'));
  });

  testWidgets('lists what runs and asks again every 5 seconds; Stop ends one', (
    tester,
  ) async {
    final server = ManageServer(
      conversions: [
        running('one'),
        running('two', title: 'Lost', season: 1, episode: 2, picture: false),
      ],
    );
    await openConversion(tester, server);
    await tester.scrollUntilVisible(
      find.textContaining('Lost'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    final code = english.text('media.episode_code', {'season': 1, 'number': 2});
    expect(find.text('Lost · $code'), findsOneWidget);
    String under(String what, String time) => [
      'anna · ${english.text(what)}',
      english.text('manage.scan_elapsed', {'time': time}),
    ].join('\n');
    expect(
      find.text(under('manage.conversion_picture', '1:05')),
      findsOneWidget,
    );
    expect(find.text(under('manage.conversion_sound', '1:05')), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.widgetWithText(ListTile, 'Heat'),
        matching: text('manage.conversion_stop'),
      ),
    );
    await tester.pumpAndSettle();
    expect(changes(server), ['DELETE conversions/one']);
    expect(find.text('Heat'), findsNothing);

    server.conversions.clear();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(text('manage.conversion_idle'), findsOneWidget);
  });

  testWidgets('without ffmpeg nothing can be chosen, and it says so', (
    tester,
  ) async {
    final server = ManageServer(
      conversionSettings: {
        'pictures': 'off',
        'encoder': null,
        'converts_hdr': false,
      },
    );
    await openConversion(tester, server);

    expect(text('manage.conversion_none'), findsOneWidget);
    expect(text('manage.conversion_no_hdr'), findsNothing);
    await tester.tap(text('manage.conversion_all'));
    await tester.pumpAndSettle();
    expect(changes(server), isEmpty);
  });

  testWidgets(
    'a processor that converts alone is warned about, and HDR it can not turn into normal colors',
    (tester) async {
      await openConversion(
        tester,
        ManageServer(
          conversionSettings: {'encoder': 'software', 'converts_hdr': false},
        ),
      );

      expect(text('manage.conversion_processor'), findsOneWidget);
      expect(text('manage.conversion_no_hdr'), findsOneWidget);
    },
  );

  testWidgets('is not there while movies and shows are switched off', (
    tester,
  ) async {
    await openManage(
      tester,
      ManageServer(modules: {'books': true, 'video': false}),
    );

    expect(text('manage.modules'), findsOneWidget);
    expect(text('manage.conversion'), findsNothing);
  });
}
