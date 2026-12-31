import 'package:bookserver/ui/player/slow_playback.dart';
import 'package:bookserver/ui/player/video_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// What each second answers whose frames dropped so far are [counts], at [rate] a second.
  List<bool> asked(SlowPlayback slow, List<int> counts, {double? rate = 24}) =>
      [
        for (final dropped in counts)
          slow.add(FrameCount(dropped: dropped, perSecond: rate)),
      ];

  test('five seconds in a row that each lose a tenth of the frames are too slow, four are '
      'not', () {
    // The first count only says where it starts; 3 is the first whole number past 2.4.
    expect(asked(SlowPlayback(), [7, 10, 13, 16, 19, 22]), [
      ...List.filled(5, false),
      true,
    ]);
  });

  test('a second that loses fewer starts over', () {
    expect(asked(SlowPlayback(), [0, 3, 6, 9, 12, 14, 17, 20, 23, 26, 29]), [
      ...List.filled(10, false),
      true,
    ]);
  });

  test('a tenth counts at any frame rate', () {
    expect(
      asked(SlowPlayback(), [0, 5, 10, 15, 20, 25, 30, 35], rate: 60),
      everyElement(isFalse),
    );
    expect(
      asked(SlowPlayback(), [0, 6, 12, 18, 24, 30], rate: 60).last,
      isTrue,
    );
  });

  test('the frames lost as playback starts are not too slow', () {
    expect(
      asked(SlowPlayback(), [3, 6, 6, 6, 6, 6, 6, 7, 7], rate: 60),
      everyElement(isFalse),
    );
  });

  test('a new stream, whose count starts at 0 again, starts over', () {
    expect(asked(SlowPlayback(), [0, 9, 18, 27, 36, 4, 13, 22, 31, 40, 49]), [
      ...List.filled(10, false),
      true,
    ]);
  });

  test('without a frame rate nothing is too slow', () {
    for (final rate in [null, 0.0]) {
      expect(
        asked(SlowPlayback(), [0, 20, 40, 60, 80, 100, 120], rate: rate),
        everyElement(isFalse),
      );
    }
  });

  test('a reset starts over', () {
    final slow = SlowPlayback();
    asked(slow, [0, 9, 18, 27, 36]);

    slow.reset();

    expect(asked(slow, [45, 54, 63, 72, 81, 90]), [
      ...List.filled(5, false),
      true,
    ]);
  });
}
