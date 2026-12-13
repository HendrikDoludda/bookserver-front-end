import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/duration_text.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  test('a place reads as a clock does, the hours only from an hour, in whole seconds', () {
    expect(durationText(Duration.zero), '0:00');
    expect(
      durationText(const Duration(seconds: 59, milliseconds: 999)),
      '0:59',
    );
    expect(durationText(const Duration(minutes: 7, seconds: 5)), '7:05');
    expect(durationText(const Duration(minutes: 59, seconds: 59)), '59:59');
    expect(durationText(const Duration(hours: 1)), '1:00:00');
    expect(
      durationText(const Duration(hours: 1, minutes: 23, seconds: 45)),
      '1:23:45',
    );
    expect(durationText(const Duration(hours: 12, minutes: 3)), '12:03:00');
  });

  test('a place before the start reads as the start', () {
    expect(durationText(const Duration(seconds: -5)), '0:00');
  });

  testWidgets('a length reads in minutes under an hour, in hours and minutes from one, to the nearest '
      'minute', (tester) async {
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
    String minutes(int count) =>
        english.text('media.length_minutes', {'minutes': count});
    String hours(int hours, int minutes) => english.text('media.length_hours', {
      'hours': hours,
      'minutes': minutes,
    });

    expect(lengthText(context, const Duration(seconds: 29)), minutes(0));
    expect(lengthText(context, const Duration(seconds: 90)), minutes(2));
    expect(lengthText(context, const Duration(minutes: 42)), minutes(42));
    expect(
      lengthText(context, const Duration(minutes: 59, seconds: 29)),
      minutes(59),
    );
    expect(
      lengthText(context, const Duration(minutes: 59, seconds: 30)),
      hours(1, 0),
    );
    expect(
      lengthText(context, const Duration(hours: 1, minutes: 52, seconds: 10)),
      hours(1, 52),
    );
    expect(hours(1, 52), '1 h 52 min');
  });
}
