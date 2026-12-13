import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/detail_header.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  const picture = ColoredBox(
    key: Key('picture'),
    color: Colors.black,
    child: SizedBox(height: 90),
  );

  Future<void> showHeader(WidgetTester tester, DetailHeader header) =>
      pumpScreen(
        tester,
        catalog: english,
        screen: Scaffold(body: ListView(children: [header])),
      );

  testWidgets(
    'the picture is as wide as asked, beside the title in a wide window',
    (tester) async {
      tester.view.physicalSize = const Size(Breakpoints.coverBeside + 100, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await showHeader(
        tester,
        const DetailHeader(
          picture: picture,
          pictureWidth: 240,
          title: 'Title',
          details: [Text('detail')],
        ),
      );

      final box = tester.getRect(find.byKey(const Key('picture')));
      expect(box.width, 240);
      expect(tester.getTopLeft(find.text('Title')).dx, greaterThan(box.right));
      expect(
        tester.getTopLeft(find.text('detail')).dy,
        greaterThan(tester.getTopLeft(find.text('Title')).dy),
      );
    },
  );

  testWidgets('in a narrow window the picture is above the title', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(Breakpoints.coverBeside - 100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await showHeader(
      tester,
      const DetailHeader(picture: picture, title: 'Title'),
    );

    final box = tester.getRect(find.byKey(const Key('picture')));
    expect(box.width, Covers.maxTileWidth);
    expect(tester.getTopLeft(find.text('Title')).dy, greaterThan(box.bottom));
  });

  testWidgets(
    'a heading sits over a divider, tabs take its place, and with neither the header ends',
    (tester) async {
      await showHeader(
        tester,
        const DetailHeader(
          picture: picture,
          title: 'Title',
          heading: 'Volumes',
        ),
      );
      expect(find.text('Volumes'), findsOneWidget);
      expect(find.byType(Divider), findsOneWidget);

      await showHeader(
        tester,
        const DetailHeader(
          picture: picture,
          title: 'Title',
          heading: 'Volumes',
          tabs: Text('tabs'),
        ),
      );
      expect(find.text('tabs'), findsOneWidget);
      expect(find.text('Volumes'), findsNothing);
      expect(find.byType(Divider), findsNothing);

      await showHeader(
        tester,
        const DetailHeader(picture: picture, title: 'Title'),
      );
      expect(find.byType(Divider), findsNothing);
      final header = tester.getRect(find.byType(DetailHeader));
      final title = tester.getRect(find.text('Title'));
      final shown = tester.getRect(find.byKey(const Key('picture')));
      expect(header.bottom, title.expandToInclude(shown).bottom);
    },
  );
}
