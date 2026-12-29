import 'package:bookserver/data/photo_items.dart';
import 'package:bookserver/data/photos_api.dart';
import 'package:bookserver/ui/photos/photo_pages.dart';

/// A photo library's months, and its photos, newest first, each held against its month.
class TimelinePages extends PhotoPages<PhotoMonths> {
  TimelinePages({
    required Future<PhotoMonths> Function() loadMonths,
    required super.loadPhotos,
  }) : super(loadHead: loadMonths);

  PhotoMonths? get months => head;

  @override
  int countIn(PhotoMonths head) => head.listedCount;

  @override
  List<Object> countsOf(PhotoMonths head) => [
    for (final month in head.months) (month.month, month.count),
  ];

  @override
  bool matches(PhotoMonths head, int offset, List<SourcePhoto> photos) {
    if (!super.matches(head, offset, photos)) {
      return false;
    }
    var month = 0;
    var monthEnd = head.months.firstOrNull?.count ?? 0;
    for (final (at, photo) in photos.indexed) {
      while (month + 1 < head.months.length && offset + at >= monthEnd) {
        monthEnd += head.months[++month].count;
      }
      final expected = head.months[month].month;
      if (photo.takenAt.year != expected.year ||
          photo.takenAt.month != expected.month) {
        return false;
      }
    }
    return true;
  }
}
