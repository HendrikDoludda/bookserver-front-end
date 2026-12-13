import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/ui/player/chapters.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const chapters = [
    MediaChapter(start: Duration.zero, title: 'Opening'),
    MediaChapter(start: Duration(minutes: 10), title: 'The ship'),
    MediaChapter(start: Duration(minutes: 30)),
  ];

  test('a place is in the last chapter that starts at or before it', () {
    expect(chapterAt(chapters, Duration.zero), chapters[0]);
    expect(
      chapterAt(chapters, const Duration(minutes: 9, seconds: 59)),
      chapters[0],
    );
    expect(chapterAt(chapters, const Duration(minutes: 10)), chapters[1]);
    expect(chapterAt(chapters, const Duration(hours: 2)), chapters[2]);
  });

  test('a place before the first chapter, or without chapters, is in none', () {
    expect(chapterAt(chapters.sublist(1), const Duration(minutes: 5)), isNull);
    expect(chapterAt(const [], Duration.zero), isNull);
  });

  test("the bar marks where each chapter but one at the very start begins, as a share of the "
      "item's length", () {
    expect(chapterMarks(chapters, const Duration(minutes: 40)), [0.25, 0.75]);
  });

  test(
    'a chapter at or past the end, or a length not known yet, marks nothing',
    () {
      expect(chapterMarks(chapters, const Duration(minutes: 30)), [10 / 30]);
      expect(chapterMarks(chapters, null), isEmpty);
      expect(chapterMarks(chapters, Duration.zero), isEmpty);
    },
  );
}
