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

  test('Latest episode starts from the newest and is a show library\'s alone: a movie library lists by '
      'Recently added in its place and offers every other order', () {
    expect(MediaOrder.latestEpisode.startsDescending, isTrue);
    for (final order in MediaOrder.values) {
      expect(order.forKind(MediaLibraryKind.shows), order, reason: '$order');
      expect(
        order.forKind(MediaLibraryKind.movies),
        order == MediaOrder.latestEpisode ? MediaOrder.added : order,
        reason: '$order',
      );
    }

    expect(MediaOrder.offeredFor(MediaLibraryKind.shows), MediaOrder.values);
    expect(MediaOrder.offeredFor(MediaLibraryKind.movies), [
      MediaOrder.name,
      MediaOrder.year,
      MediaOrder.added,
      MediaOrder.rating,
      MediaOrder.myScore,
    ]);
  });

  test("a server without ratings isn't listed by them: Recently added takes their place", () {
    for (final kind in MediaLibraryKind.values) {
      expect(
        MediaOrder.rating.forKind(kind, hasRatings: false),
        MediaOrder.added,
        reason: '$kind',
      );
      expect(
        MediaOrder.offeredFor(kind, hasRatings: false),
        MediaOrder.offeredFor(kind)
            .where((order) => order != MediaOrder.rating),
        reason: '$kind',
      );
    }
  });

  test("a server without its users' own scores isn't listed by them: Recently added takes their "
      'place', () {
    expect(MediaOrder.myScore.startsDescending, isTrue);
    for (final kind in MediaLibraryKind.values) {
      expect(
        MediaOrder.myScore.forKind(kind, hasScores: false),
        MediaOrder.added,
        reason: '$kind',
      );
      expect(
        MediaOrder.offeredFor(kind, hasScores: false),
        MediaOrder.offeredFor(kind)
            .where((order) => order != MediaOrder.myScore),
        reason: '$kind',
      );
    }
  });
}
