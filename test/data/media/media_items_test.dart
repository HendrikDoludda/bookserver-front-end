import 'package:bookserver/data/media/media_items.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  MediaItem movie({Duration? position, bool played = false}) => MediaItem(
    id: 'arrival',
    kind: MediaItemKind.movie,
    title: 'Arrival',
    position: position,
    played: played,
  );

  MediaItem season(String id, int? number) => MediaItem(
    id: id,
    kind: MediaItemKind.season,
    title: 'Season $number',
    number: number,
  );

  test("Resume plays from the user's place while they have one and haven't watched it", () {
    const place = Duration(minutes: 12);

    expect(movie(position: place).resumeAt, place);
    expect(movie().resumeAt, isNull);
    expect(movie(position: Duration.zero).resumeAt, isNull);
    expect(movie(position: place, played: true).resumeAt, isNull);
  });

  test("a show's first regular season skips the specials, numbered 0, unless they are all it has", () {
    final specials = season('s0', 0);
    final first = season('s1', 1);
    final unnumbered = season('sx', null);

    expect(firstRegularSeason([specials, first]), first);
    expect(firstRegularSeason([unnumbered, first]), unnumbered);
    expect(firstRegularSeason([specials]), specials);
    expect(firstRegularSeason([]), isNull);
  });
}
