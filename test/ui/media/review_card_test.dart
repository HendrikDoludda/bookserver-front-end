import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/media/media_cast_reviews.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  Future<List<Uri>> showReview(WidgetTester tester, MediaReview review) async {
    final opened = <Uri>[];
    await pumpScreen(
      tester,
      catalog: english,
      screen: Scaffold(
        body: ReviewCard(
          review: review,
          openLink: (link) async {
            opened.add(link);
            return true;
          },
        ),
      ),
    );
    return opened;
  }

  testWidgets('Read the review opens its https link outside the app', (
    tester,
  ) async {
    final link = Uri.parse('https://example.com/reviews/arrival');
    final opened = await showReview(
      tester,
      MediaReview(critic: 'A. Critic', text: 'Smart.', link: link),
    );

    await tester.tap(find.text(english.text('media.review_read')));
    await tester.pump();

    expect(opened, [link]);
  });

  testWidgets('a link that is not https gets no button', (tester) async {
    await showReview(
      tester,
      MediaReview(
        critic: 'A. Critic',
        text: 'Smart.',
        link: Uri.parse('http://example.com/reviews/arrival'),
      ),
    );

    expect(find.text(english.text('media.review_read')), findsNothing);
  });

  testWidgets(
    "a review the server doesn't count fresh or rotten says neither",
    (tester) async {
      await showReview(
        tester,
        const MediaReview(critic: 'A. Critic', text: 'Smart.'),
      );

      expect(find.text(english.text('media.review_fresh')), findsNothing);
      expect(find.text(english.text('media.review_rotten')), findsNothing);
      expect(find.byIcon(Icons.thumb_up_outlined), findsNothing);
      expect(find.byIcon(Icons.thumb_down_outlined), findsNothing);
    },
  );
}
