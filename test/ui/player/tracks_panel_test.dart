import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/ui/player/tracks_panel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  PlaybackTrack track(String? language) => PlaybackTrack(
    index: 1,
    title: 'Track 1 (AAC)',
    language: language,
    place: const InStream(1),
  );

  test(
    "a track is named by its language in that language, a region left out",
    () {
      expect(trackName(track('ger')), 'Deutsch');
      expect(trackName(track('de-AT')), 'Deutsch');
      expect(trackName(track('eng')), 'English');
    },
  );

  test("a track without a language, or with the code for one nobody set, keeps the server's "
      'title', () {
    expect(trackName(track(null)), 'Track 1 (AAC)');
    expect(trackName(track('und')), 'Track 1 (AAC)');
  });
}
