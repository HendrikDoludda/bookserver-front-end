import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/size_text.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  /// A context under [catalog], to write sizes with.
  Future<BuildContext> contextUnder(
    WidgetTester tester,
    Catalog catalog,
  ) async {
    late BuildContext context;
    await pumpScreen(
      tester,
      catalog: catalog,
      screen: Builder(
        builder: (built) {
          context = built;
          return const SizedBox.shrink();
        },
      ),
    );
    return context;
  }

  testWidgets(
    'a size takes the largest unit of a thousand it reaches, with one '
    'decimal below 10',
    (tester) async {
      final context = await contextUnder(tester, english);
      String size(String unit, String number) =>
          english.text('browse.size_$unit', {'size': number});

      expect(sizeText(context, 0), size('kb', '0'));
      expect(sizeText(context, 412000), size('kb', '412'));
      expect(sizeText(context, 1000000), size('mb', '1'));
      expect(sizeText(context, 4250000), size('mb', '4.3'));
      expect(sizeText(context, 45230000), size('mb', '45'));
      expect(sizeText(context, 1000000000), size('gb', '1'));
      expect(sizeText(context, 999000000000), size('gb', '999'));
      expect(sizeText(context, 1000000000000), size('tb', '1'));
      expect(sizeText(context, 2345000000000), size('tb', '2.3'));
      expect(sizeText(context, 12000000000000), size('tb', '12'));
    },
  );

  testWidgets(
    'a size whose number would round to 1000 goes into the next unit up',
    (tester) async {
      final context = await contextUnder(tester, english);
      String size(String unit, String number) =>
          english.text('browse.size_$unit', {'size': number});

      expect(sizeText(context, 999400), size('kb', '999'));
      expect(sizeText(context, 999600), size('mb', '1'));
      expect(sizeText(context, 999400000), size('mb', '999'));
      expect(sizeText(context, 999960000), size('gb', '1'));
      expect(sizeText(context, 999999999999), size('tb', '1'));
      expect(sizeText(context, 2000000000000000), size('tb', '2000'));
    },
  );

  testWidgets('a size writes its number in the catalog language', (
    tester,
  ) async {
    final german = Catalog.fromJson({
      'browse': {'size_tb': '{size} TB'},
    }, language: 'de');
    final context = await contextUnder(tester, german);

    expect(sizeText(context, 1500000000000), '1,5 TB');
  });
}
