import 'package:bookserver/ui/date_text.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  /// A context under Material's texts for [locale], as the app's frame sets them up, on a device
  /// set to a 24-hour clock or not.
  Future<BuildContext> contextFor(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    bool clock24 = false,
  }) async {
    late BuildContext captured;
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        supportedLocales: [locale],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(alwaysUse24HourFormat: clock24),
            child: Builder(
              builder: (context) {
                captured = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return captured;
  }

  // Made on the device's clock, so the expected texts hold in any time zone.
  final afternoon = DateTime(2026, 12, 6, 14, 3);

  testWidgets('a day in English', (tester) async {
    final context = await contextFor(tester);

    expect(dateText(context, afternoon), 'Dec 6, 2026');
    expect(dateTimeText(context, afternoon), 'Dec 6, 2026 2:03 PM');
  });

  testWidgets('a device set to a 24-hour clock gets one', (tester) async {
    final context = await contextFor(tester, clock24: true);

    expect(dateTimeText(context, afternoon), 'Dec 6, 2026 14:03');
  });

  testWidgets('German writes the day and the time its own way', (tester) async {
    final context = await contextFor(tester, locale: const Locale('de'));

    expect(dateText(context, afternoon), '6. Dez. 2026');
    expect(dateTimeText(context, afternoon), '6. Dez. 2026 14:03');
  });

  testWidgets('a time sent in UTC shows on the device\'s clock', (
    tester,
  ) async {
    final context = await contextFor(tester);

    expect(dateTimeText(context, afternoon.toUtc()), 'Dec 6, 2026 2:03 PM');
  });

  testWidgets(
    'a release day kept at midnight UTC is that day on any clock, west of Greenwich too',
    (tester) async {
      final context = await contextFor(tester);
      expect(dayText(context, DateTime.utc(2016, 11, 11)), 'Nov 11, 2016');
      expect(dayText(context, DateTime(2016, 11, 11)), 'Nov 11, 2016');
    },
  );
}
