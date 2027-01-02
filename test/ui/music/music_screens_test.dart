import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bookserver/app.dart';
import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/music_queue.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/a_to_z_bar.dart';
import 'package:bookserver/ui/audiobook/mini_player.dart';
import 'package:bookserver/ui/metadata_source.dart';
import 'package:bookserver/ui/music/album_candidates_screen.dart';
import 'package:bookserver/ui/music/album_cover.dart';
import 'package:bookserver/ui/music/album_screen.dart';
import 'package:bookserver/ui/music/artist_screen.dart';
import 'package:bookserver/ui/music/music_library_screen.dart';
import 'package:bookserver/ui/music/music_place.dart';
import 'package:bookserver/ui/music/now_playing_screen.dart';
import 'package:bookserver/ui/music/playlist_screen.dart';
import 'package:bookserver/ui/music/playlists_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../support/downloads_server.dart';
import '../../support/fake_audio_engine.dart';
import '../../support/fake_music_source.dart';
import '../../support/fake_server.dart';
import '../../support/filters.dart';
import '../../support/images.dart';
import '../../support/memory_preferences_store.dart';
import '../../support/music_server.dart';
import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });
  setUp(() => PaintingBinding.instance.imageCache.clear());

  late FakeAudioEngine engine;
  late PreferencesController preferences;

  /// Starts the app signed in to [music]'s server, on its home screen; with [downloadsRoot], its
  /// downloads kept there, known once this returns. The account — and with it the role — is read
  /// only with [downloadsRoot] or [followAccount].
  Future<void> start(
    WidgetTester tester,
    MusicServer music, {
    Directory? downloadsRoot,
    bool followAccount = false,
  }) async {
    engine = FakeAudioEngine();
    preferences = PreferencesController(store: MemoryPreferencesStore());
    await preferences.load();
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: music.server,
      preferences: preferences,
      audioEngine: engine,
      followAccount: followAccount || downloadsRoot != null,
      downloadsRoot: downloadsRoot,
    );
    await tester.pumpAndSettle();
    if (downloadsRoot != null) {
      final downloads = downloadsOf(tester);
      await runFilesUntil(tester, () => downloads.ready);
    }
  }

  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> openLibrary(WidgetTester tester) =>
      tapAndSettle(tester, cardNamed('Records'));

  Future<void> openAlbum(WidgetTester tester, String title) async {
    await openLibrary(tester);
    await tapAndSettle(tester, find.text(english.text('music.albums')));
    await tapAndSettle(tester, cardNamed(title));
    expect(find.byType(AlbumScreen), findsOneWidget);
  }

  Future<void> openPlaylists(WidgetTester tester) async {
    await tapAndSettle(tester, cardNamed(english.text('music.playlists')));
    expect(find.byType(PlaylistsScreen), findsOneWidget);
  }

  /// Chooses [key]'s text in the More menu of the track row titled [row] — of the app bar without
  /// one.
  Future<void> chooseInMenu(
    WidgetTester tester,
    String key, {
    String? row,
  }) async {
    await tapAndSettle(
      tester,
      find.descendant(
        of: row == null
            ? find.byType(AppBar)
            : find.widgetWithText(ListTile, row),
        matching: find.byTooltip(english.text('player.more')),
      ),
    );
    await tapAndSettle(tester, find.text(english.text(key)).last);
  }

  List<String> requested(MusicServer music) => [
    for (final request in music.server.requests)
      if (request.url.path.startsWith('/api/v1/music/'))
        '${request.url.path}${request.url.hasQuery ? '?${request.url.query}' : ''}',
  ];

  /// The list the player opens of [ids]: each track's place in it, then the track.
  String files(List<int> ids) =>
      [for (final (index, id) in ids.indexed) '/$index/$id'].join(',');

  /// The titles of the track rows on screen, top to bottom.
  List<String> rowTitles(WidgetTester tester) => [
    for (final tile in tester.widgetList<ListTile>(find.byType(ListTile)))
      if (tile.title case Text(:final data?)) data,
  ];

  group('a music library', () {
    testWidgets('opens on its artists, by name with the A–Z bar; Albums shows its albums, with '
        'how many albums and tracks', (tester) async {
      final music = MusicServer();
      await start(tester, music);

      await openLibrary(tester);

      expect(requested(music), [
        '/api/v1/music/libraries/2/filters',
        '/api/v1/music/libraries/2/artists',
      ]);
      expect(cardNamed('Björk'), findsOneWidget);
      expect(
        find.descendant(
          of: cardNamed('Björk'),
          matching: find.text(english.plural('music.album_count', 2)),
        ),
        findsOneWidget,
      );
      expect(
        find.text(english.plural('music.artist_count', 2)),
        findsOneWidget,
      );
      expect(find.byType(AToZBar), findsOneWidget);

      await tapAndSettle(tester, find.text(english.text('music.albums')));

      expect(requested(music).last, '/api/v1/music/libraries/2/albums');
      expect(cardNamed('Homogenic'), findsOneWidget);
      expect(cardNamed('Moon Safari'), findsOneWidget);
      expect(
        find.text(
          '${english.plural('music.album_count', 2)} · '
          '${english.plural('music.track_count', 5)}',
        ),
        findsOneWidget,
      );
    });

    testWidgets('an order chosen is asked for, kept on the device, and takes the A–Z bar away '
        'while not by name', (tester) async {
      final music = MusicServer();
      await start(tester, music);
      await openLibrary(tester);

      await chooseFilter(
        tester,
        english.text('browse.sort_by'),
        english.text('music.sort_albums'),
      );

      expect(
        requested(music).last,
        '/api/v1/music/libraries/2/artists?sort=albums',
      );
      expect(preferences.preferences.artistOrder, ArtistOrder.albums);
      expect(find.byType(AToZBar), findsNothing);
      expect(
        tester.getTopLeft(cardNamed('Air')).dx,
        lessThan(tester.getTopLeft(cardNamed('Björk')).dx),
        reason: "the server's order",
      );
    });

    testWidgets('a genre keeps both tabs to it, a decade the albums alone', (
      tester,
    ) async {
      final music = MusicServer()
        ..genresBy = {
          'Electronic': {'Björk', 'Air'},
          'Downtempo': {'Air'},
        };
      await start(tester, music);
      await openLibrary(tester);
      final (genre, decade) = (
        english.text('media.genre'),
        english.text('browse.decade'),
      );
      const list = '/api/v1/music/libraries/2';
      expect(filterChip(decade), findsNothing);

      await chooseFilter(tester, genre, 'Downtempo');
      expect(requested(music).last, '$list/artists?genre=Downtempo');
      expect(cardNamed('Air'), findsOneWidget);
      expect(cardNamed('Björk'), findsNothing);

      await tapAndSettle(tester, find.text(english.text('music.albums')));
      expect(requested(music).last, '$list/albums?genre=Downtempo');
      expect(filterLabel(tester, genre), 'Downtempo');
      expect(cardNamed('Moon Safari'), findsOneWidget);
      expect(cardNamed('Homogenic'), findsNothing);

      await chooseFilter(tester, decade, '1990s');
      expect(requested(music).last, '$list/albums?genre=Downtempo&decade=1990');

      await tapAndSettle(
        tester,
        find.widgetWithText(Tab, english.text('music.artists')),
      );
      expect(
        requested(music).last,
        '$list/artists?genre=Downtempo',
        reason: 'an artist is of no decade',
      );
      await tapAndSettle(
        tester,
        clearChip(english.text('browse.clear_filters')),
      );
      expect(requested(music).last, '$list/artists');
      expect(cardNamed('Björk'), findsOneWidget);
    });

    testWidgets('filters that leave no albums say so, with Clear filters', (
      tester,
    ) async {
      final music =
          MusicServer(
              albums: [
                musicAlbumJson(9, 'Homogenic'),
                musicAlbumJson(8, 'Talkie Walkie', artist: air, year: 2004),
              ],
            )
            ..genresBy = {
              'Downtempo': {'Air'},
            };
      await start(tester, music);
      await openLibrary(tester);
      await tapAndSettle(tester, find.text(english.text('music.albums')));
      await openFilter(tester, english.text('browse.decade'));
      expect(menuChoices(tester), ['All*', '2000s', '1990s']);
      await tapAndSettle(tester, menuChoice('1990s'));
      await chooseFilter(tester, english.text('media.genre'), 'Downtempo');

      expect(
        find.text(english.text('music.albums_none_match')),
        findsOneWidget,
      );
      await tapAndSettle(
        tester,
        find.widgetWithText(TextButton, english.text('browse.clear_filters')),
      );
      expect(cardNamed('Homogenic'), findsOneWidget);
      expect(cardNamed('Talkie Walkie'), findsOneWidget);
    });

    testWidgets('a genre that leaves no artists says so', (tester) async {
      final music = MusicServer()..genresBy = {'Polka': {}};
      await start(tester, music);
      await openLibrary(tester);

      await chooseFilter(tester, english.text('media.genre'), 'Polka');

      expect(
        find.text(english.text('music.artists_none_match')),
        findsOneWidget,
      );
    });

    testWidgets("an artist opens their albums in this library, an album its tracks, and the "
        "album's artist their albums again", (tester) async {
      final music = MusicServer();
      await start(tester, music);
      await openLibrary(tester);

      await tapAndSettle(tester, cardNamed('Björk'));

      expect(find.byType(ArtistScreen), findsOneWidget);
      expect(requested(music).last, '/api/v1/music/artists/1/albums?library=2');
      expect(cardNamed('Homogenic'), findsOneWidget);
      expect(cardNamed('Moon Safari'), findsNothing);

      await tapAndSettle(tester, cardNamed('Homogenic'));

      expect(requested(music).last, '/api/v1/music/albums/9/tracks');
      expect(rowTitles(tester), ['Hunter', 'Jóga', 'Bachelorette']);
      expect(
        find.text(
          '1997 · ${english.plural('music.track_count', 3)} · '
          '${english.text('media.length_minutes', {'minutes': 10})}',
        ),
        findsOneWidget,
      );

      await tapAndSettle(tester, find.widgetWithText(TextButton, 'Björk'));
      expect(find.byType(ArtistScreen), findsOneWidget);
    });
  });

  group('an album', () {
    testWidgets('with several discs shows a heading for each, and names the artists of a track '
        "only where they aren't the album's", (tester) async {
      final music = MusicServer(
        tracks: {
          9: [
            musicTrackJson(1, 'Hunter', disc: 1, number: 1),
            musicTrackJson(
              2,
              'Jóga',
              disc: 2,
              number: 1,
              artists: [bjork, air],
            ),
          ],
        },
      );
      await start(tester, music);
      await openAlbum(tester, 'Homogenic');

      expect(
        find.text(english.text('music.disc', {'number': 1})),
        findsOneWidget,
      );
      expect(
        find.text(english.text('music.disc', {'number': 2})),
        findsOneWidget,
      );
      expect(
        tester
            .getTopLeft(find.text(english.text('music.disc', {'number': 2})))
            .dy,
        lessThan(tester.getTopLeft(find.text('Jóga')).dy),
      );
      expect(find.text('Björk, Air'), findsOneWidget);
    });

    testWidgets(
      'one disc has no heading, and the same artist throughout is named once',
      (tester) async {
        await start(tester, MusicServer());
        await openAlbum(tester, 'Homogenic');

        expect(
          find.text(english.text('music.disc', {'number': 1})),
          findsNothing,
        );
        expect(
          find.text('Björk'),
          findsOneWidget,
          reason: "the header's artist",
        );
      },
    );

    testWidgets('Play plays it from its first track, a track from itself, and Shuffle shuffled; '
        'the track playing is marked', (tester) async {
      await start(tester, MusicServer());
      await openAlbum(tester, 'Homogenic');

      await tapAndSettle(
        tester,
        find.widgetWithText(FilledButton, english.text('player.play')),
      );
      expect(
        engine.calls,
        containsAllInOrder([
          'open ${files([1, 2, 3])} at 0/0',
          'play',
        ]),
      );
      expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, 'Hunter'))
            .selected,
        isTrue,
      );

      engine.calls.clear();
      await tapAndSettle(tester, find.text('Bachelorette'));
      expect(engine.calls.first, 'open ${files([1, 2, 3])} at 2/0');

      await tapAndSettle(
        tester,
        find.widgetWithText(OutlinedButton, english.text('music.shuffle')),
      );
      expect(audiobooksOf(tester).queue?.shuffled, isTrue);
    });

    testWidgets(
      "a track's menu plays it next or adds it to the queue; the album's adds them all",
      (tester) async {
        final music = MusicServer();
        await start(tester, music);
        await openAlbum(tester, 'Moon Safari');
        await tapAndSettle(
          tester,
          find.widgetWithText(FilledButton, english.text('player.play')),
        );

        await chooseInMenu(tester, 'music.add_to_queue', row: 'Sexy Boy');
        await chooseInMenu(tester, 'music.play_next', row: 'La Femme d’Argent');

        final player = audiobooksOf(tester);
        expect(
          [
            for (final entry in player.queue!.upNext)
              int.parse(entry.track.key),
          ],
          [4, 5, 5],
        );

        await chooseInMenu(tester, 'music.add_to_queue');
        expect(
          [
            for (final entry in player.queue!.upNext)
              int.parse(entry.track.key),
          ],
          [4, 5, 5, 4, 5],
        );
      },
    );

    testWidgets("Add to playlist puts the album's tracks at the end of the playlist chosen, or "
        'of a new one', (tester) async {
      final music = MusicServer(
        playlists: {
          4: (name: 'Morning', tracks: [5]),
        },
      );
      await start(tester, music);
      await openAlbum(tester, 'Homogenic');

      await chooseInMenu(tester, 'music.playlist_add_to');
      await tapAndSettle(tester, find.text('Morning'));

      expect(music.playlists[4]?.tracks, [5, 1, 2, 3]);
      expect(
        find.text(english.text('music.playlist_added', {'name': 'Morning'})),
        findsOneWidget,
      );

      await chooseInMenu(tester, 'music.playlist_add_to');
      await tapAndSettle(tester, find.text(english.text('music.playlist_new')));
      await tester.enterText(find.byType(TextField), 'Evening');
      await tapAndSettle(
        tester,
        find.widgetWithText(FilledButton, english.text('manage.save')),
      );

      expect(music.playlists[5]?.name, 'Evening');
      expect(music.playlists[5]?.tracks, [1, 2, 3]);
      expect(
        find.text(english.text('music.playlist_added', {'name': 'Evening'})),
        findsOneWidget,
      );
    });
  });

  group('MusicBrainz', () {
    /// Whether the app bar's More menu offers [key]'s text; the menu is closed again.
    Future<bool> menuOffers(WidgetTester tester, String key) async {
      await tapAndSettle(
        tester,
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byTooltip(english.text('player.more')),
        ),
      );
      final offered = find.text(english.text(key)).evaluate().isNotEmpty;
      await tester.tapAt(const Offset(1, 1));
      await tester.pumpAndSettle();
      return offered;
    }

    List<String> sourceChanges(MusicServer music) => [
      for (final change in music.changes)
        if (change.contains('metadata_source')) change,
    ];

    Future<void> search(WidgetTester tester, String words) async {
      await tester.enterText(find.byType(TextField), words);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
    }

    final matchedHomogenic = {
      ...musicAlbumJson(9, 'Homogenic'),
      'genres': 'electronic',
      'release_type': 'Album',
      'matched': 'auto',
      'score': 90,
    };

    testWidgets(
      "an admin's menu finds the album by its title and artist, then by the words "
      'typed; the release chosen after asking shows its type and genres, credited',
      (tester) async {
        final music = MusicServer(role: 'admin');
        await start(tester, music, followAccount: true);
        await openAlbum(tester, 'Homogenic');
        expect(await menuOffers(tester, 'music.forget_details'), isFalse);

        await chooseInMenu(tester, 'music.find_details');

        expect(find.byType(AlbumCandidatesScreen), findsOneWidget);
        expect(
          find.widgetWithText(TextField, 'Homogenic Björk'),
          findsOneWidget,
        );
        expect(find.text('Homogenic Remixes'), findsOneWidget);
        expect(
          find.text(english.text('music.same_track_count')),
          findsOneWidget,
          reason: 'the release of as many tracks alone',
        );
        expect(
          find.text(
            '1997 · GB · CD · ${english.plural('music.track_count', 10)}',
          ),
          findsOneWidget,
        );

        await search(tester, 'bjork debut');
        await search(tester, 'Homogenic Björk');
        expect(
          [
            for (final path in requested(music))
              if (path.contains('/metadata/candidates')) path,
          ],
          [
            '/api/v1/music/albums/9/metadata/candidates',
            '/api/v1/music/albums/9/metadata/candidates?query=bjork+debut',
            '/api/v1/music/albums/9/metadata/candidates',
          ],
          reason: "the album's own search typed back asks as it did",
        );

        await tapAndSettle(tester, find.text('Homogenic Remixes'));
        expect(
          find.text(
            english.text('manage.use_metadata_question', {
              'title': 'Homogenic Remixes',
            }),
          ),
          findsOneWidget,
        );
        await tapAndSettle(
          tester,
          find.widgetWithText(
            FilledButton,
            english.text('manage.use_metadata'),
          ),
        );

        expect(find.byType(AlbumCandidatesScreen), findsNothing);
        expect(sourceChanges(music), [
          'PUT /api/v1/music/albums/9/metadata_source {"release_id":"r-2"}',
        ]);
        expect(find.text('Album · electronic, trip hop'), findsOneWidget);
        expect(
          find.text(
            english.text('browse.details_from', {'provider': 'MusicBrainz'}),
          ),
          findsOneWidget,
        );
        expect(
          find.text(english.text('browse.musicbrainz_licence')),
          findsOneWidget,
        );
        expect(await menuOffers(tester, 'music.forget_details'), isTrue);
      },
    );

    testWidgets('Forget asks, then the album shows what its files state', (
      tester,
    ) async {
      final music = MusicServer(role: 'admin', albums: [matchedHomogenic]);
      await start(tester, music, followAccount: true);
      await openAlbum(tester, 'Homogenic');
      expect(find.text('Album · electronic'), findsOneWidget);

      await chooseInMenu(tester, 'music.forget_details');
      expect(
        find.text(
          english.text('music.forget_details_question', {'title': 'Homogenic'}),
        ),
        findsOneWidget,
      );
      await tapAndSettle(
        tester,
        find.widgetWithText(
          FilledButton,
          english.text('music.forget_details_confirm'),
        ),
      );

      expect(sourceChanges(music), [
        'DELETE /api/v1/music/albums/9/metadata_source',
      ]);
      expect(find.text('Album · electronic'), findsNothing);
      expect(
        find.text(english.text('browse.musicbrainz_licence')),
        findsNothing,
      );
      expect(await menuOffers(tester, 'music.forget_details'), isFalse);
      expect(await menuOffers(tester, 'music.find_details'), isTrue);
    });

    testWidgets(
      "a member sees MusicBrainz's details, credited, but isn't offered a lookup",
      (tester) async {
        await start(
          tester,
          MusicServer(albums: [matchedHomogenic]),
          followAccount: true,
        );
        await openAlbum(tester, 'Homogenic');

        expect(find.text('Album · electronic'), findsOneWidget);
        expect(
          find.text(english.text('browse.musicbrainz_licence')),
          findsOneWidget,
        );
        expect(await menuOffers(tester, 'music.find_details'), isFalse);
        expect(await menuOffers(tester, 'music.forget_details'), isFalse);
      },
    );

    testWidgets(
      'a lookup the server refuses says why, and a refused choice keeps the screen',
      (tester) async {
        var refusal = 'metadata_contact_missing';
        final music = MusicServer(
          role: 'admin',
          answer: (request) async =>
              request.url.path.endsWith('/candidates') && refusal.isNotEmpty ||
                  request.method == 'PUT'
              ? jsonAnswer({'error': refusal}, 409)
              : null,
        );
        await start(tester, music, followAccount: true);
        await openAlbum(tester, 'Homogenic');

        await chooseInMenu(tester, 'music.find_details');
        expect(
          find.text(english.text('errors.metadata_contact_missing')),
          findsOneWidget,
        );

        refusal = '';
        await search(tester, 'homogenic');
        refusal = 'sensitive_library';
        await tapAndSettle(tester, find.text('Homogenic Remixes'));
        await tapAndSettle(
          tester,
          find.widgetWithText(
            FilledButton,
            english.text('manage.use_metadata'),
          ),
        );

        expect(find.byType(AlbumCandidatesScreen), findsOneWidget);
        expect(
          find.text(english.text('errors.sensitive_library')),
          findsOneWidget,
        );
      },
    );

    /// Whether the menu of the album card titled [title] offers [key]'s text; closed again.
    Future<bool> cardOffers(
      WidgetTester tester,
      String title,
      String key,
    ) async {
      await tester.longPress(cardNamed(title));
      await tester.pumpAndSettle();
      final offered = find.text(english.text(key)).evaluate().isNotEmpty;
      await tester.tapAt(const Offset(1, 1));
      await tester.pumpAndSettle();
      return offered;
    }

    int albumLoads(MusicServer music, String path) =>
        requested(music).where((requested) => requested == path).length;

    testWidgets(
      "an album card's menu, by right-click or long press, finds an admin's album on "
      'MusicBrainz and forgets it, and the albums load again after each',
      (tester) async {
        final music = MusicServer(role: 'admin');
        await start(tester, music, followAccount: true);
        await openLibrary(tester);
        await tapAndSettle(tester, find.text(english.text('music.albums')));
        const albums = '/api/v1/music/libraries/2/albums';
        final loaded = albumLoads(music, albums);
        expect(
          await cardOffers(tester, 'Homogenic', 'music.forget_details'),
          isFalse,
        );

        await tester.tap(cardNamed('Homogenic'), buttons: kSecondaryButton);
        await tester.pumpAndSettle();
        await tapAndSettle(
          tester,
          find.text(english.text('music.find_details')),
        );
        expect(find.byType(AlbumCandidatesScreen), findsOneWidget);
        await tapAndSettle(tester, find.text('Homogenic Remixes'));
        await tapAndSettle(
          tester,
          find.widgetWithText(
            FilledButton,
            english.text('manage.use_metadata'),
          ),
        );

        expect(find.byType(AlbumCandidatesScreen), findsNothing);
        expect(sourceChanges(music), [
          'PUT /api/v1/music/albums/9/metadata_source {"release_id":"r-2"}',
        ]);
        expect(albumLoads(music, albums), loaded + 1);
        expect(
          await cardOffers(tester, 'Homogenic', 'music.forget_details'),
          isTrue,
          reason: 'the albums loaded again know the match',
        );

        await tester.longPress(cardNamed('Homogenic'));
        await tester.pumpAndSettle();
        await tapAndSettle(
          tester,
          find.text(english.text('music.forget_details')),
        );
        await tapAndSettle(
          tester,
          find.widgetWithText(
            FilledButton,
            english.text('music.forget_details_confirm'),
          ),
        );

        expect(
          sourceChanges(music).last,
          'DELETE /api/v1/music/albums/9/metadata_source',
        );
        expect(albumLoads(music, albums), loaded + 2);
        expect(
          await cardOffers(tester, 'Homogenic', 'music.forget_details'),
          isFalse,
        );
      },
    );

    testWidgets(
      "Forget from a card asks first, and Cancel sends nothing and loads nothing again",
      (tester) async {
        final music = MusicServer(role: 'admin', albums: [matchedHomogenic]);
        await start(tester, music, followAccount: true);
        await openLibrary(tester);
        await tapAndSettle(tester, find.text(english.text('music.albums')));
        final loaded = albumLoads(music, '/api/v1/music/libraries/2/albums');

        await tester.longPress(cardNamed('Homogenic'));
        await tester.pumpAndSettle();
        await tapAndSettle(
          tester,
          find.text(english.text('music.forget_details')),
        );
        await tapAndSettle(
          tester,
          find.widgetWithText(TextButton, english.text('manage.cancel')),
        );

        expect(sourceChanges(music), isEmpty);
        expect(albumLoads(music, '/api/v1/music/libraries/2/albums'), loaded);
      },
    );

    testWidgets(
      "an artist's album card forgets a match, and the artist's albums load again",
      (tester) async {
        final music = MusicServer(role: 'admin', albums: [matchedHomogenic]);
        await start(tester, music, followAccount: true);
        await openLibrary(tester);
        await tapAndSettle(tester, cardNamed('Björk'));
        expect(find.byType(ArtistScreen), findsOneWidget);
        final albums = [
          for (final path in requested(music))
            if (path.startsWith('/api/v1/music/artists/')) path,
        ];
        expect(albums, hasLength(1));

        await tester.longPress(cardNamed('Homogenic'));
        await tester.pumpAndSettle();
        await tapAndSettle(
          tester,
          find.text(english.text('music.forget_details')),
        );
        await tapAndSettle(
          tester,
          find.widgetWithText(
            FilledButton,
            english.text('music.forget_details_confirm'),
          ),
        );

        expect(sourceChanges(music), [
          'DELETE /api/v1/music/albums/9/metadata_source',
        ]);
        expect(albumLoads(music, albums.single), 2);
        expect(
          await cardOffers(tester, 'Homogenic', 'music.forget_details'),
          isFalse,
        );
      },
    );

    testWidgets("a member's album card offers no MusicBrainz choices", (
      tester,
    ) async {
      await start(
        tester,
        MusicServer(albums: [matchedHomogenic]),
        followAccount: true,
      );
      await openLibrary(tester);
      await tapAndSettle(tester, find.text(english.text('music.albums')));

      expect(
        await cardOffers(tester, 'Homogenic', 'music.play_next'),
        isTrue,
        reason: 'the menu opens',
      );
      expect(
        await cardOffers(tester, 'Homogenic', 'music.find_details'),
        isFalse,
      );
      expect(
        await cardOffers(tester, 'Homogenic', 'music.forget_details'),
        isFalse,
      );
    });

    testWidgets("the album's cover loads again after a match, and in the albums after a forget: its "
        'picture changed, its path not', (tester) async {
      final music = MusicServer(
        role: 'admin',
        albums: [musicAlbumJson(9, 'Homogenic', hasCover: true)],
        answer: (request) async =>
            request.url.path == MusicApi.albumCoverPath(9)
            ? http.Response.bytes(onePixelPng, 200)
            : null,
      );
      int coverLoads() => music.server.requests
          .where((request) => request.url.path == MusicApi.albumCoverPath(9))
          .length;
      await start(tester, music, followAccount: true);
      await openAlbum(tester, 'Homogenic');
      final shown = coverLoads();
      expect(shown, greaterThan(0));

      await chooseInMenu(tester, 'music.find_details');
      await tapAndSettle(tester, find.text('Homogenic Remixes'));
      await tapAndSettle(
        tester,
        find.widgetWithText(FilledButton, english.text('manage.use_metadata')),
      );
      expect(coverLoads(), shown + 1);

      await chooseInMenu(tester, 'music.forget_details');
      await tapAndSettle(
        tester,
        find.widgetWithText(
          FilledButton,
          english.text('music.forget_details_confirm'),
        ),
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(cardNamed('Homogenic'), findsOneWidget);
      expect(coverLoads(), shown + 2, reason: "the card's cover");
    });

    testWidgets('a forget the server refuses keeps the cover as it was', (
      tester,
    ) async {
      final music = MusicServer(
        role: 'admin',
        albums: [
          {...matchedHomogenic, 'has_cover': true},
        ],
        answer: (request) async => switch (request.method) {
          'DELETE' => jsonAnswer({'error': 'sensitive_library'}, 409),
          _ when request.url.path == MusicApi.albumCoverPath(9) =>
            http.Response.bytes(onePixelPng, 200),
          _ => null,
        },
      );
      int coverLoads() => music.server.requests
          .where((request) => request.url.path == MusicApi.albumCoverPath(9))
          .length;
      await start(tester, music, followAccount: true);
      await openAlbum(tester, 'Homogenic');
      final shown = coverLoads();

      await chooseInMenu(tester, 'music.forget_details');
      await tapAndSettle(
        tester,
        find.widgetWithText(
          FilledButton,
          english.text('music.forget_details_confirm'),
        ),
      );

      expect(
        find.text(english.text('errors.sensitive_library')),
        findsOneWidget,
      );
      expect(coverLoads(), shown);
      expect(find.text('Album · electronic'), findsOneWidget);
    });
  });

  group('the queue', () {
    testWidgets(
      'the mini player shows the track and goes to the next; it opens Now playing, '
      'with Previous, shuffle, repeat and Up next, where a track plays or leaves',
      (tester) async {
        await start(tester, MusicServer());
        await openAlbum(tester, 'Homogenic');
        await tapAndSettle(
          tester,
          find.widgetWithText(FilledButton, english.text('player.play')),
        );
        final player = audiobooksOf(tester);

        expect(
          find.text('Hunter'),
          findsNWidgets(2),
          reason: 'its row and the bar',
        );
        engine.calls.clear();
        await tapAndSettle(tester, find.byTooltip(english.text('music.next')));
        expect(engine.calls, ['seek 1/0']);
        expect(player.track?.title, 'Jóga');

        await tapAndSettle(
          tester,
          find.descendant(
            of: find.byType(MiniPlayer),
            matching: find.text('Jóga'),
          ),
        );
        expect(find.byType(NowPlayingScreen), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(NowPlayingScreen),
            matching: find.text('Jóga'),
          ),
          findsOneWidget,
        );

        engine.calls.clear();
        await tapAndSettle(
          tester,
          find.byTooltip(english.text('music.previous')),
        );
        expect(engine.calls, [
          'seek 0/0',
        ], reason: 'at its start, to the track before');

        for (final (shown, next) in [
          ('music.repeat_off', QueueRepeat.all),
          ('music.repeat_all', QueueRepeat.one),
          ('music.repeat_one', QueueRepeat.off),
        ]) {
          await tapAndSettle(tester, find.byTooltip(english.text(shown)));
          expect(player.queue?.repeat, next);
        }

        await tapAndSettle(
          tester,
          find.byTooltip(english.text('music.shuffle')).last,
        );
        expect(player.queue?.shuffled, isTrue);
        await tapAndSettle(
          tester,
          find.byTooltip(english.text('music.shuffle')).last,
        );
        expect(player.queue?.shuffled, isFalse);

        await tapAndSettle(
          tester,
          find.byTooltip(english.text('music.up_next')),
        );
        final upNext = find.byType(UpNext);
        expect(
          [
            for (final tile in tester.widgetList<ListTile>(
              find.descendant(of: upNext, matching: find.byType(ListTile)),
            ))
              (tile.title! as Text).data,
          ],
          ['Jóga', 'Bachelorette'],
        );

        await tapAndSettle(
          tester,
          find
              .descendant(
                of: find.widgetWithText(ListTile, 'Jóga'),
                matching: find.byTooltip(english.text('music.queue_remove')),
              )
              .last,
        );
        expect(
          [
            for (final entry in player.queue!.entries)
              int.parse(entry.track.key),
          ],
          [1, 3],
        );
        expect(
          engine.calls.lastWhere((call) => call.startsWith('open')),
          startsWith('open ${files([1, 3])} at 0/'),
        );

        engine.calls.clear();
        await tapAndSettle(
          tester,
          find.descendant(of: upNext, matching: find.text('Bachelorette')),
        );
        expect(engine.calls.first, 'seek 1/0');
        expect(player.track?.title, 'Bachelorette');
      },
    );
  });

  group('playlists', () {
    testWidgets("Playlists lists the user's by name; New playlist makes one, a refused name "
        'saying why', (tester) async {
      final music = MusicServer(
        playlists: {
          4: (name: 'Morning', tracks: [1, 2]),
          6: (name: 'Gym', tracks: []),
        },
      );
      await start(tester, music);
      await openPlaylists(tester);

      expect(rowTitles(tester), ['Gym', 'Morning']);
      expect(
        find.text(
          '${english.plural('music.track_count', 2)} · '
          '${english.text('media.length_minutes', {'minutes': 7})}',
        ),
        findsOneWidget,
      );
      expect(find.text(english.plural('music.track_count', 0)), findsOneWidget);

      await tapAndSettle(
        tester,
        find.byTooltip(english.text('music.playlist_new')),
      );
      FilledButton save() => tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, english.text('manage.save')),
      );
      expect(save().onPressed, isNull, reason: 'no name yet');
      await tester.enterText(find.byType(TextField), '   ');
      await tester.pump();
      expect(save().onPressed, isNull, reason: 'spaces are no name');

      await tester.enterText(find.byType(TextField), 'x' * 201);
      await tester.pump();
      await tapAndSettle(
        tester,
        find.widgetWithText(FilledButton, english.text('manage.save')),
      );
      expect(find.text(english.text('errors.invalid_name')), findsOneWidget);
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.enterText(find.byType(TextField), ' Evening ');
      await tapAndSettle(
        tester,
        find.widgetWithText(FilledButton, english.text('manage.save')),
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(rowTitles(tester), ['Evening', 'Gym', 'Morning']);
    });

    testWidgets('a playlist moves a track and takes one out, sending the whole order each time; a '
        'refusal says why and shows the order kept', (tester) async {
      var refuse = false;
      late final MusicServer music;
      music = MusicServer(
        playlists: {
          4: (name: 'Morning', tracks: [1, 2, 3]),
        },
        answer: (request) async => refuse && request.method == 'PUT'
            ? jsonAnswer({'error': 'internal_error'}, 500)
            : null,
      );
      await start(tester, music);
      await openPlaylists(tester);
      await tapAndSettle(tester, find.text('Morning'));
      expect(find.byType(PlaylistScreen), findsOneWidget);
      expect(rowTitles(tester), ['Hunter', 'Jóga', 'Bachelorette']);

      tester
          .widget<ReorderableListView>(find.byType(ReorderableListView))
          .onReorderItem!(0, 2);
      await tester.pumpAndSettle();

      expect(rowTitles(tester), ['Jóga', 'Bachelorette', 'Hunter']);
      expect(
        music.changes.last,
        'PUT /api/v1/music/playlists/4/tracks ${jsonEncode({
          'tracks': [2, 3, 1],
        })}',
      );

      await chooseInMenu(tester, 'music.playlist_remove_from', row: 'Hunter');
      expect(rowTitles(tester), ['Jóga', 'Bachelorette']);
      expect(music.playlists[4]?.tracks, [2, 3]);

      refuse = true;
      await chooseInMenu(
        tester,
        'music.playlist_remove_from',
        row: 'Bachelorette',
      );
      expect(find.text(english.text('errors.internal_error')), findsOneWidget);
      expect(rowTitles(tester), [
        'Jóga',
        'Bachelorette',
      ], reason: "the server's");
    });

    testWidgets("a playlist's menu renames it, and deletes it after asking; Playlists then "
        'shows the change', (tester) async {
      final music = MusicServer(
        playlists: {
          4: (name: 'Morning', tracks: [1]),
          6: (name: 'Gym', tracks: []),
        },
      );
      await start(tester, music);
      await openPlaylists(tester);
      await tapAndSettle(tester, find.text('Morning'));

      await chooseInMenu(tester, 'music.playlist_rename');
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        'Morning',
      );
      await tester.enterText(find.byType(TextField), 'Dawn');
      await tapAndSettle(
        tester,
        find.widgetWithText(FilledButton, english.text('manage.save')),
      );
      expect(
        find.descendant(of: find.byType(AppBar), matching: find.text('Dawn')),
        findsOneWidget,
      );

      await chooseInMenu(tester, 'music.playlist_delete');
      expect(
        find.text(
          english.text('music.playlist_delete_question', {'name': 'Dawn'}),
        ),
        findsOneWidget,
      );
      await tapAndSettle(
        tester,
        find.widgetWithText(FilledButton, english.text('manage.delete')),
      );

      expect(find.byType(PlaylistScreen), findsNothing);
      expect(music.changes, [
        'PATCH /api/v1/music/playlists/4 ${jsonEncode({'name': 'Dawn'})}',
        'DELETE /api/v1/music/playlists/4',
      ]);
      expect(rowTitles(tester), ['Gym']);
    });

    testWidgets('an empty playlist says so, and Play waits for a track', (
      tester,
    ) async {
      await start(
        tester,
        MusicServer(playlists: {6: (name: 'Gym', tracks: [])}),
      );
      await openPlaylists(tester);
      await tapAndSettle(tester, find.text('Gym'));

      expect(find.text(english.text('music.playlist_empty')), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, english.text('player.play')),
            )
            .onPressed,
        isNull,
      );
    });
  });

  group('downloads', () {
    const homogenic = (kind: MusicListKind.album, id: 9);
    const morning = (kind: MusicListKind.playlist, id: 4);

    Finder mark(String title) => find.descendant(
      of: cardNamed(title),
      matching: find.byIcon(Icons.download_done),
    );

    testWidgets("an album's menu downloads it and marks its card; Downloads shows it under Albums, "
        'and deletes it after asking', (tester) async {
      await start(tester, MusicServer(), downloadsRoot: downloadsFolder());
      final downloads = downloadsOf(tester);
      await openAlbum(tester, 'Homogenic');

      await chooseInMenu(tester, 'music.download_album');
      await runFilesUntil(
        tester,
        () => downloads.storedMusic(homogenic) != null,
      );
      expect(downloads.storedMusic(homogenic), isNotNull);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(mark('Homogenic'), findsOneWidget);
      expect(mark('Moon Safari'), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tapAndSettle(tester, cardNamed(english.text('home.downloads')));
      expect(find.text(english.text('music.albums')), findsOneWidget);
      expect(find.text(english.text('music.playlists')), findsNothing);
      expect(
        find.descendant(
          of: cardNamed('Homogenic'),
          matching: find.text('Björk'),
        ),
        findsOneWidget,
      );

      await tester.longPress(cardNamed('Homogenic'));
      await tester.pumpAndSettle();
      await tapAndSettle(
        tester,
        find.text(english.text('browse.download_delete')),
      );
      expect(
        find.text(
          english.text('music.download_delete_question', {'name': 'Homogenic'}),
        ),
        findsOneWidget,
      );
      await tapAndSettle(
        tester,
        find.widgetWithText(FilledButton, english.text('manage.delete')),
      );
      await runFilesUntil(
        tester,
        () => downloads.storedMusic(homogenic) == null,
      );

      expect(downloads.isEmpty, isTrue);
      expect(cardNamed('Homogenic'), findsNothing);
    });

    testWidgets("a playlist's menu downloads it; Downloads lists it under Playlists, and it opens "
        'and plays from there with the server gone', (tester) async {
      var offline = false;
      final music = MusicServer(
        playlists: {
          4: (name: 'Morning', tracks: [1, 2]),
        },
        answer: (request) async =>
            offline && request.url.path.startsWith('/api/v1/music/')
            ? jsonAnswer({'error': 'internal_error'}, 500)
            : null,
      );
      await start(tester, music, downloadsRoot: downloadsFolder());
      final downloads = downloadsOf(tester);
      await openPlaylists(tester);
      await tapAndSettle(tester, find.text('Morning'));

      await chooseInMenu(tester, 'music.download_playlist');
      await runFilesUntil(tester, () => downloads.storedMusic(morning) != null);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tapAndSettle(tester, cardNamed(english.text('home.downloads')));
      expect(find.text(english.text('music.playlists')), findsOneWidget);
      expect(find.text(english.text('music.albums')), findsNothing);

      offline = true;
      await tapAndSettle(tester, find.text('Morning'));
      expect(rowTitles(tester), ['Hunter', 'Jóga']);

      await tapAndSettle(tester, find.text('Jóga'));
      final stored = [
        for (final id in [1, 2]) downloads.storedTrack(id)!.path,
      ];
      expect(engine.calls, contains('open ${stored.join(',')} at 1/0'));
    });

    testWidgets(
      'a download on its way offers Cancel, which takes it off the queue',
      (tester) async {
        final hold = Completer<void>();
        addTearDown(() {
          if (!hold.isCompleted) {
            hold.complete();
          }
        });
        final music = MusicServer(
          answer: (request) async {
            if (request.url.path == '/api/v1/music/tracks/1/file') {
              await hold.future;
            }
            return null;
          },
        );
        await start(tester, music, downloadsRoot: downloadsFolder());
        final downloads = downloadsOf(tester);
        await openAlbum(tester, 'Homogenic');

        await chooseInMenu(tester, 'music.download_album');
        await runFilesUntil(
          tester,
          () => downloads.musicJobOf(homogenic) != null,
        );
        await chooseInMenu(tester, 'browse.download_cancel');

        expect(downloads.musicJobOf(homogenic), isNull);
        hold.complete();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(downloads.storedMusic(homogenic), isNull);
      },
    );

    testWidgets("a downloaded album's card shows the new cover kept on the device after a match "
        'from its menu', (tester) async {
      final music = MusicServer(
        role: 'admin',
        albums: [musicAlbumJson(9, 'Homogenic', hasCover: true)],
        answer: (request) async =>
            request.url.path == MusicApi.albumCoverPath(9)
            ? http.Response.bytes(onePixelPng, 200)
            : null,
      );
      await start(tester, music, downloadsRoot: downloadsFolder());
      final downloads = downloadsOf(tester);
      await openAlbum(tester, 'Homogenic');
      await chooseInMenu(tester, 'music.download_album');
      await runFilesUntil(
        tester,
        () => downloads.storedMusic(homogenic) != null,
      );
      final before = downloads.storedMusic(homogenic)!.cover!.path;
      await tester.pageBack();
      await tester.pumpAndSettle();

      /// The file the card's cover shows.
      String? shownFile() {
        final image = tester.widget<Image>(
          find.descendant(
            of: cardNamed('Homogenic'),
            matching: find.byType(Image),
          ),
        );
        return switch (image.image) {
          ResizeImage(imageProvider: FileImage(:final file)) => file.path,
          _ => null,
        };
      }

      expect(shownFile(), before);

      await tester.tap(cardNamed('Homogenic'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tapAndSettle(tester, find.text(english.text('music.find_details')));
      await tapAndSettle(tester, find.text('Homogenic Remixes'));
      await tapAndSettle(
        tester,
        find.widgetWithText(FilledButton, english.text('manage.use_metadata')),
      );
      // The card is redrawn only after the new cover is stored.
      await runFilesUntil(tester, () => shownFile() != before);
      await tester.pumpAndSettle();

      final after = downloads.storedMusic(homogenic)!;
      expect(after.album?.genres, 'electronic, trip hop');
      expect(shownFile(), after.cover!.path);
      expect(
        File(before).existsSync(),
        isFalse,
        reason: 'the old copy is gone',
      );
    });
  });

  testWidgets(
    "tracks that don't load for a menu say why, and nothing is queued",
    (tester) async {
      var fail = false;
      final music = MusicServer(
        answer: (request) async => fail ? http.Response('', 503) : null,
      );
      await start(tester, music);
      await openAlbum(tester, 'Homogenic');

      fail = true;
      await chooseInMenu(tester, 'music.add_to_queue');

      expect(audiobooksOf(tester).loaded, isFalse);
      expect(find.byType(SnackBar), findsOneWidget);
    },
  );

  group("another server's music", () {
    const miles = FakeArtist('m1', 'Miles');
    const album = FakeAlbum('x9', 'Kind of Blue', artist: miles);
    late FakeMusicSource plex;

    /// Opens [plex]'s library `7`, on a page as its media server's would be.
    Future<void> open(WidgetTester tester, {bool empty = false}) async {
      await start(tester, MusicServer(role: 'admin'), followAccount: true);
      plex = FakeMusicSource(
        'plex',
        artistList: empty ? const [] : const [miles],
        albumList: const [album],
        trackList: const [
          FakeTrack('1', 'So What'),
          FakeTrack('2', 'Blue in Green'),
        ],
      );
      final app = tester.widget<BookserverApp>(find.byType(BookserverApp));
      const library = (key: '7', name: 'Jazz');
      unawaited(
        tester
            .state<NavigatorState>(find.byType(Navigator).first)
            .push(
              MaterialPageRoute<void>(
                builder: (_) => MusicLibraryScreen(
                  place: MusicPlace(
                    session: app.session,
                    catalogs: app.catalogs,
                    account: app.account,
                    downloads: app.downloads,
                    audiobooks: app.audiobooks,
                    mediaServers: app.mediaServers,
                    source: plex,
                    library: library,
                  ),
                  library: library,
                ),
              ),
            ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('is browsed from its artists to a track, which plays from it', (
      tester,
    ) async {
      await open(tester);
      expect(find.byTooltip(english.text('browse.search')), findsNothing);
      await tapAndSettle(tester, cardNamed('Miles'));
      await tapAndSettle(tester, cardNamed('Kind of Blue'));
      expect(find.byType(SourceCredit), findsNothing);
      await tapAndSettle(tester, find.text('Blue in Green'));

      expect(plex.asked, [
        'artists 7',
        'albums of m1 in 7',
        'tracks x9',
        'cover x9',
      ]);
      final entry = audiobooksOf(tester).queue!.current;
      expect((entry.track.key, entry.source), ('2', plex));
      expect(find.byType(MiniPlayer), findsOneWidget);
    });

    testWidgets(
      "an album's menu queues it and offers nothing the book server keeps",
      (tester) async {
        await open(tester);
        await tapAndSettle(tester, find.text(english.text('music.albums')));
        await tester.longPress(cardNamed('Kind of Blue'));
        await tester.pumpAndSettle();

        for (final key in [
          'music.playlist_add_to',
          'music.download_album',
          'music.find_details',
        ]) {
          expect(find.text(english.text(key)), findsNothing, reason: key);
        }
        await tapAndSettle(
          tester,
          find.text(english.text('music.add_to_queue')),
        );
        expect(audiobooksOf(tester).queue!.entries, hasLength(2));
      },
    );

    testWidgets("that doesn't load says why", (tester) async {
      await open(tester);
      plex.failure = const MediaServerSignedOut();
      await tapAndSettle(tester, cardNamed('Miles'));
      expect(
        find.text(english.text('media.signed_out_by_server')),
        findsOneWidget,
      );
    });

    testWidgets('an empty library says so', (tester) async {
      await open(tester, empty: true);

      expect(find.text(english.text('music.artists_empty')), findsOneWidget);
    });

    testWidgets("a cover that doesn't load leaves the placeholder", (
      tester,
    ) async {
      await open(tester);
      plex.failure = const ConnectionException('gone');
      await tester.pumpWidget(
        MaterialApp(
          home: AlbumCover(source: plex, albumKey: 'x9'),
        ),
      );
      await tester.pumpAndSettle();

      expect(plex.asked, contains('cover x9'));
      expect(find.byIcon(Icons.album), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
