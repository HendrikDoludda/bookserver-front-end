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

  testWidgets(
    "lists every library, one of another module's without a series count",
    (tester) async {
      final server = ManageServer(
        libraries: [
          libraryJson(1, 'Manga', type: 'manga'),
          libraryJson(2, 'Albums', type: 'music'),
        ],
      );
      await pumpApp(
        tester,
        catalog: english,
        store: signedInStore(),
        server: server.fake,
        followAccount: true,
      );
      await tester.pumpAndSettle();
      await chooseInUserMenu(tester, english, 'menu.manage');
      await tester.pumpAndSettle();
      await tester.tap(find.text(english.text('manage.libraries')));
      await tester.pumpAndSettle();

      final manga = tester.widget<ListTile>(
        find.widgetWithText(ListTile, 'Manga'),
      );
      final albums = tester.widget<ListTile>(
        find.widgetWithText(ListTile, 'Albums'),
      );
      expect(
        (manga.subtitle! as Text).data,
        english.plural('browse.series_count', 0),
      );
      expect(albums.subtitle, isNull);
    },
  );
}
