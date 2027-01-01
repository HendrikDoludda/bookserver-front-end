import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/metadata_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  final licence = Uri.parse('https://creativecommons.org/licenses/by-sa/4.0/');

  /// The credit to [provider] on its own, its links opened into [opened].
  Future<void> credit(
    WidgetTester tester,
    String provider,
    List<Uri> opened, {
    int? entryId,
    String? imdbId,
  }) => pumpScreen(
    tester,
    catalog: english,
    screen: Scaffold(
      body: SourceCredit(
        provider: provider,
        entryId: entryId,
        imdbId: imdbId,
        openLink: (link) async {
          opened.add(link);
          return true;
        },
      ),
    ),
  );

  String detailsFrom(String name) =>
      english.text('browse.details_from', {'provider': name});

  testWidgets('a credit names the source and opens its website', (
    tester,
  ) async {
    final opened = <Uri>[];
    await credit(tester, 'anilist', opened);

    await tester.tap(find.text(detailsFrom('AniList')));

    expect(opened, [Uri.parse('https://anilist.co')]);
    expect(find.byType(TextButton), findsOneWidget, reason: 'no licence');
  });

  testWidgets(
    'Wikidata\'s credit adds Wikipedia\'s licence, and Metron\'s its own, each opening it',
    (tester) async {
      for (final (provider, name, licenceKey) in [
        ('wikidata', 'Wikidata', 'browse.wikipedia_licence'),
        ('metron', 'Metron', 'browse.metron_licence'),
      ]) {
        final opened = <Uri>[];
        await credit(tester, provider, opened);

        expect(find.text(detailsFrom(name)), findsOneWidget, reason: provider);
        await tester.tap(find.text(english.text(licenceKey)));

        expect(opened, [licence], reason: provider);
      }
    },
  );

  testWidgets(
    "TMDB's credit has its logo, its notice and the title's page on IMDb",
    (tester) async {
      final opened = <Uri>[];
      await credit(tester, 'tmdb', opened, imdbId: 'tt0113277');

      expect(find.text(english.text('browse.tmdb_notice')), findsOneWidget);
      expect(
        english.text('browse.tmdb_notice'),
        'This application uses TMDB and the TMDB APIs but is not endorsed, '
        'certified, or otherwise approved by TMDB.',
        reason: 'its terms prescribe the words',
      );
      expect(
        find.image(const AssetImage('assets/logos/tmdb.png')),
        findsOneWidget,
      );
      await tester.tap(find.text(detailsFrom('TMDB')));
      await tester.tap(find.text(english.text('media.imdb_page')));

      expect(opened, [
        Uri.parse('https://www.themoviedb.org'),
        Uri.parse('https://www.imdb.com/title/tt0113277/'),
      ]);
    },
  );

  testWidgets(
    "TVmaze's credit opens the show's page there, or its website without one, "
    "and its licence, and has nothing of TMDB's",
    (tester) async {
      final opened = <Uri>[];
      await credit(tester, 'tvmaze', opened, entryId: 123);
      await tester.tap(find.text(detailsFrom('TVmaze')));
      await tester.tap(find.text(english.text('browse.tvmaze_licence')));
      expect(opened, [Uri.parse('https://www.tvmaze.com/shows/123'), licence]);
      expect(find.text(english.text('browse.tmdb_notice')), findsNothing);
      expect(find.byType(Image), findsNothing);

      opened.clear();
      await credit(tester, 'tvmaze', opened);
      await tester.tap(find.text(detailsFrom('TVmaze')));
      expect(opened, [Uri.parse('https://www.tvmaze.com')]);
    },
  );

  testWidgets(
    'a source this app does not know is named as the server names it, and links nowhere',
    (tester) async {
      final opened = <Uri>[];
      await credit(tester, 'goodreads', opened);

      await tester.tap(find.text(detailsFrom('goodreads')));

      expect(opened, isEmpty);
      expect(find.byType(TextButton), findsNothing);
    },
  );

  testWidgets('every source the server has today has a name and a website', (
    tester,
  ) async {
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

    for (final provider in [
      'anilist',
      'comicvine',
      'mangadex',
      'mangaupdates',
      'metron',
      'openlibrary',
      'tmdb',
      'tvmaze',
      'wikidata',
    ]) {
      expect(
        sourceName(context, provider),
        isNot(anyOf(provider, startsWith('browse.'))),
        reason: provider,
      );
      expect(sourceSite(provider)?.scheme, 'https', reason: provider);
    }
  });
}
