import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/readers/double_pages_button.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/memory_preferences_store.dart';
import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  testWidgets(
    'switches between one page and two, keeping the choice on the device',
    (tester) async {
      final store = MemoryPreferencesStore();
      await pumpScreen(
        tester,
        catalog: english,
        preferences: PreferencesController(store: store),
        screen: const Scaffold(body: Center(child: DoublePagesButton())),
      );
      IconButton button() => tester.widget<IconButton>(find.byType(IconButton));

      expect(button().isSelected, isFalse);
      expect(
        find.byTooltip(english.text('reader.double_pages')),
        findsOneWidget,
      );

      await tester.tap(find.byType(IconButton));
      await tester.pump();
      expect(button().isSelected, isTrue);
      expect(
        find.byTooltip(english.text('reader.single_page')),
        findsOneWidget,
      );
      expect(store.preferences?.doublePages, isTrue);

      await tester.tap(find.byType(IconButton));
      await tester.pump();
      expect(button().isSelected, isFalse);
      expect(store.preferences?.doublePages, isFalse);
    },
  );

  testWidgets('two pages show side by side only while the device asks for them and the window is wider '
      'than tall', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    for (final (doublePages, size, shown) in [
      (true, const Size(800, 600), true),
      (true, const Size(600, 800), false),
      (false, const Size(800, 600), false),
    ]) {
      tester.view.physicalSize = size;
      final preferences = PreferencesController(
        store: MemoryPreferencesStore()
          ..preferences = Preferences(doublePages: doublePages),
      );
      await preferences.load();
      late bool pairs;
      await pumpScreen(
        tester,
        catalog: english,
        preferences: preferences,
        screen: Builder(
          builder: (context) {
            pairs = pairsShown(context);
            return const SizedBox.shrink();
          },
        ),
      );
      expect(pairs, shown, reason: '$doublePages in $size');
    }
  });

  testWidgets('the status names one page, or the two side by side', (
    tester,
  ) async {
    late BuildContext context;
    await pumpScreen(
      tester,
      catalog: english,
      screen: Builder(
        builder: (built) {
          context = built;
          return const SizedBox.shrink();
        },
      ),
    );

    expect(
      pagesOf(context, first: 2, last: 2, count: 10),
      english.text('reader.page_of', {'page': 3, 'count': 10}),
    );
    expect(
      pagesOf(context, first: 3, last: 4, count: 10),
      english.text('reader.pages_of', {'first': 4, 'last': 5, 'count': 10}),
    );
  });

  testWidgets('pairs fit only in a window wider than tall', (tester) async {
    addTearDown(tester.view.reset);
    for (final (size, fits) in [
      (const Size(800, 600), true),
      (const Size(600, 800), false),
      (const Size(600, 600), false),
    ]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      late bool fit;
      await tester.pumpWidget(
        Builder(
          builder: (context) {
            fit = pairsFit(context);
            return const SizedBox.shrink();
          },
        ),
      );
      expect(fit, fits, reason: '$size');
    }
  });
}
