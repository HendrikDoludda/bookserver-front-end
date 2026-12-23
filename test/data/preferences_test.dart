import 'dart:io';

import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/memory_preferences_store.dart';

void main() {
  group('Preferences', () {
    test('are right-handed until told otherwise', () {
      expect(const Preferences().handedness, Handedness.right);
    });

    test('read back what they wrote', () {
      for (final handedness in Handedness.values) {
        final preferences = Preferences(handedness: handedness);
        expect(Preferences.fromJson(preferences.toJson()), preferences);
      }
    });

    test('read a value they do not know, or none, as the default', () {
      for (final json in [
        {'handedness': 'both'},
        {'handedness': 1},
        <String, Object?>{},
      ]) {
        expect(
          Preferences.fromJson(json).handedness,
          Handedness.right,
          reason: '$json',
        );
      }
    });

    test("set a flowing book's text at 100 % until told otherwise", () {
      expect(const Preferences().fontPercent, 100);
    });

    test('read back every text size they wrote', () {
      for (var percent = 80; percent <= 200; percent += 10) {
        final preferences = Preferences(fontPercent: percent);
        expect(Preferences.fromJson(preferences.toJson()), preferences);
      }
    });

    test('read a text size off the steps, out of range, or not a whole number as 100 %', () {
      for (final value in <Object?>[70, 210, 105, 1.2, '120', null]) {
        expect(
          Preferences.fromJson({'fontPercent': value}).fontPercent,
          100,
          reason: '$value',
        );
      }
    });

    test(
      'sort series by name and books in reading order until told otherwise',
      () {
        expect(const Preferences().seriesOrder, SeriesOrder.name);
        expect(const Preferences().bookOrder, BookOrder.readingOrder);
      },
    );

    test('read back every order they wrote', () {
      for (final seriesOrder in SeriesOrder.values) {
        for (final bookOrder in BookOrder.values) {
          final preferences = Preferences(
            seriesOrder: seriesOrder,
            bookOrder: bookOrder,
          );
          expect(Preferences.fromJson(preferences.toJson()), preferences);
        }
      }
    });

    test('run an order the way it starts until told otherwise', () {
      expect(const Preferences().seriesDirection, SortDirection.ascending);
      expect(const Preferences().bookDirection, SortDirection.ascending);
      expect(
        const Preferences(seriesOrder: SeriesOrder.score).seriesDirection,
        SortDirection.descending,
      );
      expect(
        const Preferences(bookOrder: BookOrder.added).bookDirection,
        SortDirection.descending,
      );
      expect(
        const Preferences(seriesOrder: SeriesOrder.year),
        const Preferences(
          seriesOrder: SeriesOrder.year,
          seriesDirection: SortDirection.descending,
        ),
      );
    });

    test('read back every direction they wrote', () {
      for (final direction in SortDirection.values) {
        final preferences = Preferences(
          seriesOrder: SeriesOrder.books,
          seriesDirection: direction,
          bookOrder: BookOrder.title,
          bookDirection: direction,
        );
        final read = Preferences.fromJson(preferences.toJson());
        expect(read, preferences);
        expect(read.seriesDirection, direction);
        expect(read.bookDirection, direction);
      }
    });

    test(
      'read a direction they do not know, or none, as the way its order starts',
      () {
        for (final value in <Object?>['up', 'asc', 0, null]) {
          final preferences = Preferences.fromJson({
            'seriesOrder': 'added',
            'seriesDirection': value,
            'bookOrder': 'title',
            'bookDirection': value,
          });
          expect(
            preferences.seriesDirection,
            SortDirection.descending,
            reason: '$value',
          );
          expect(
            preferences.bookDirection,
            SortDirection.ascending,
            reason: '$value',
          );
        }
      },
    );

    test('read an order they do not know, or none, as the default', () {
      for (final value in <Object?>['newest', 'reading_order', 1, null]) {
        final preferences = Preferences.fromJson({
          'seriesOrder': value,
          'bookOrder': value,
        });
        expect(preferences.seriesOrder, SeriesOrder.name, reason: '$value');
        expect(preferences.bookOrder, BookOrder.readingOrder, reason: '$value');
      }
    });

    test('sort media libraries by name from A, and each other order from the end, until told '
        'otherwise; read back every order and direction they wrote', () {
      expect(const Preferences().mediaOrder, MediaOrder.name);
      expect(const Preferences().mediaDescending, isFalse);
      for (final order in [
        MediaOrder.year,
        MediaOrder.added,
        MediaOrder.rating,
      ]) {
        expect(Preferences(mediaOrder: order).mediaDescending, isTrue);
      }
      for (final order in MediaOrder.values) {
        for (final descending in [false, true]) {
          final preferences = Preferences(
            mediaOrder: order,
            mediaDescending: descending,
          );
          final read = Preferences.fromJson(preferences.toJson());
          expect(read, preferences);
          expect(read.mediaDescending, descending);
        }
      }
    });

    test("read a media order they don't know as by name, and a direction they don't know as the "
        'way its order starts', () {
      for (final value in <Object?>['newest', 'descending', 1, null]) {
        final preferences = Preferences.fromJson({
          'mediaOrder': value,
          'mediaDescending': value,
        });
        expect(preferences.mediaOrder, MediaOrder.name, reason: '$value');
        expect(preferences.mediaDescending, isFalse, reason: '$value');
        expect(
          Preferences.fromJson({
            'mediaOrder': 'added',
            'mediaDescending': value,
          }).mediaDescending,
          isTrue,
          reason: '$value',
        );
      }
    });

    test("play at full sound until told otherwise; read back each level they wrote, and a level "
        "they don't know as full", () {
      expect(const Preferences().videoVolume, 1);
      for (final volume in [0.0, 0.35, 1.0]) {
        final preferences = Preferences(videoVolume: volume);
        expect(Preferences.fromJson(preferences.toJson()), preferences);
      }
      expect(Preferences.fromJson({'videoVolume': 0}).videoVolume, 0);
      for (final value in <Object?>[-0.1, 1.5, '0.5', true, null]) {
        expect(
          Preferences.fromJson({'videoVolume': value}).videoVolume,
          1,
          reason: '$value',
        );
      }
    });

    test('play an audio book at the normal speed until told otherwise, read back every speed they '
        'wrote, and tell speeds apart', () {
      expect(const Preferences().audiobookSpeed, 100);
      for (var percent = 50; percent <= 300; percent += 10) {
        final preferences = Preferences(audiobookSpeed: percent);
        expect(Preferences.fromJson(preferences.toJson()), preferences);
      }
      expect(
        const Preferences(audiobookSpeed: 150),
        isNot(const Preferences()),
      );
    });

    test('read a speed off the steps, out of range, or not a whole number as the normal one', () {
      for (final value in <Object?>[40, 310, 125, 1.5, '150', null]) {
        expect(
          Preferences.fromJson({'audiobookSpeed': value}).audiobookSpeed,
          100,
          reason: '$value',
        );
      }
    });

    test('show a slideshow photo for 5 seconds until told otherwise, read back every time they '
        'wrote, and tell times apart', () {
      expect(const Preferences().slideshowSeconds, 5);
      for (final seconds in Preferences.slideshowTimes) {
        final preferences = Preferences(slideshowSeconds: seconds);
        expect(Preferences.fromJson(preferences.toJson()), preferences);
      }
      expect(
        const Preferences(slideshowSeconds: 10),
        isNot(const Preferences()),
      );
    });

    test('read a slideshow time that is none of the choices as 5 seconds', () {
      for (final value in <Object?>[0, -3, 4, 3.5, '10', null]) {
        expect(
          Preferences.fromJson({'slideshowSeconds': value}).slideshowSeconds,
          5,
          reason: '$value',
        );
      }
    });

    test('show one page at a time until told otherwise', () {
      expect(const Preferences().doublePages, isFalse);
    });

    test('read back whether pages show two side by side', () {
      for (final on in [true, false]) {
        final preferences = Preferences(doublePages: on);
        expect(Preferences.fromJson(preferences.toJson()), preferences);
      }
    });

    test('read two pages side by side only from true', () {
      for (final value in <Object?>['true', 1, null]) {
        expect(
          Preferences.fromJson({'doublePages': value}).doublePages,
          isFalse,
          reason: '$value',
        );
      }
    });

    test("show a flowing book in its own style until told otherwise, and read only false as the "
        'plain one', () {
      expect(const Preferences().bookStyle, isTrue);
      for (final on in [true, false]) {
        final preferences = Preferences(bookStyle: on);
        expect(Preferences.fromJson(preferences.toJson()), preferences);
      }
      for (final value in <Object?>['false', 0, null]) {
        expect(
          Preferences.fromJson({'bookStyle': value}).bookStyle,
          isTrue,
          reason: '$value',
        );
      }
    });

    test(
      'fold no server until told otherwise, and read back the ones they wrote',
      () {
        expect(const Preferences().foldedServers, isEmpty);
        final preferences = Preferences(
          foldedServers: {Preferences.bookServer, 'record-a'},
        );
        expect(Preferences.fromJson(preferences.toJson()), preferences);
      },
    );

    test('read folded servers that are no list as none, and skip what is no name in one', () {
      for (final value in <Object?>[
        'book',
        1,
        null,
        {'book': true},
      ]) {
        expect(
          Preferences.fromJson({'foldedServers': value}).foldedServers,
          isEmpty,
          reason: '$value',
        );
      }
      expect(
        Preferences.fromJson({
          'foldedServers': ['book', 1, null, 'record-a'],
        }).foldedServers,
        {'book', 'record-a'},
      );
    });

    test('are equal with the same folded servers in any order', () {
      final one = Preferences(foldedServers: {'book', 'record-a'});
      final other = Preferences(foldedServers: {'record-a', 'book'});
      expect(one, other);
      expect(one.hashCode, other.hashCode);
      expect(one, isNot(Preferences(foldedServers: {'book'})));
    });

    test('refuse JSON that is no object', () {
      for (final json in [<Object?>[], 'left', null]) {
        expect(
          () => Preferences.fromJson(json),
          throwsFormatException,
          reason: '$json',
        );
      }
    });
  });

  group('FilePreferencesStore', () {
    late Directory folder;
    setUp(() async {
      folder = await Directory.systemTemp.createTemp('preferences_test');
    });
    tearDown(() => folder.delete(recursive: true));

    FilePreferencesStore store() =>
        FilePreferencesStore(folder: () async => folder);

    test(
      'keeps the preferences in preferences.json and reads them back',
      () async {
        await store().write(const Preferences(handedness: Handedness.left));

        expect(
          await store().read(),
          const Preferences(handedness: Handedness.left),
        );
        expect(File('${folder.path}/preferences.json').existsSync(), isTrue);
      },
    );

    test('nothing kept reads as none', () async {
      expect(await store().read(), isNull);
    });

    test('a broken file reads as none and is deleted', () async {
      final kept = File('${folder.path}/preferences.json');
      await kept.writeAsString('[]');

      expect(await store().read(), isNull);
      expect(kept.existsSync(), isFalse);
    });
  });

  test(
    'NoPreferencesStore keeps nothing: each start has the defaults',
    () async {
      const keeper = NoPreferencesStore();
      final controller = PreferencesController(store: keeper);
      await controller.setHandedness(Handedness.left);

      expect(await keeper.read(), isNull);
      final next = PreferencesController(store: keeper);
      await next.load();
      expect(next.preferences, const Preferences());
    },
  );

  group('PreferencesController', () {
    test('starts right-handed when nothing is kept', () async {
      final controller = PreferencesController(store: MemoryPreferencesStore());
      var notified = 0;
      controller.addListener(() => notified++);

      await controller.load();

      expect(controller.preferences.handedness, Handedness.right);
      expect(notified, 0);
    });

    test('starts with what a launch before kept', () async {
      final store = MemoryPreferencesStore();
      await PreferencesController(store: store).setHandedness(Handedness.left);

      final nextLaunch = PreferencesController(store: store);
      await nextLaunch.load();

      expect(nextLaunch.preferences.handedness, Handedness.left);
    });

    test('a change shows at once and is kept', () async {
      final store = MemoryPreferencesStore();
      final controller = PreferencesController(store: store);
      var notified = 0;
      controller.addListener(() => notified++);

      await controller.setHandedness(Handedness.left);

      expect(controller.preferences.handedness, Handedness.left);
      expect(notified, 1);
      expect(store.preferences?.handedness, Handedness.left);
    });

    test(
      'a text size shows at once, is kept, and a launch after starts with it',
      () async {
        final store = MemoryPreferencesStore();
        final controller = PreferencesController(store: store);
        var notified = 0;
        controller.addListener(() => notified++);

        await controller.setFontPercent(150);

        expect(controller.preferences.fontPercent, 150);
        expect(notified, 1);
        final nextLaunch = PreferencesController(store: store);
        await nextLaunch.load();
        expect(nextLaunch.preferences.fontPercent, 150);
        expect(
          nextLaunch.preferences.handedness,
          Handedness.right,
          reason: 'the other preferences as they were',
        );
      },
    );

    test(
      'an order shows at once, is kept, and a launch after starts with it',
      () async {
        final store = MemoryPreferencesStore();
        final controller = PreferencesController(store: store);
        var notified = 0;
        controller.addListener(() => notified++);

        await controller.setSeriesOrder(SeriesOrder.added);
        await controller.setBookOrder(BookOrder.title);

        expect(controller.preferences.seriesOrder, SeriesOrder.added);
        expect(controller.preferences.bookOrder, BookOrder.title);
        expect(notified, 2);
        final nextLaunch = PreferencesController(store: store);
        await nextLaunch.load();
        expect(nextLaunch.preferences.seriesOrder, SeriesOrder.added);
        expect(nextLaunch.preferences.bookOrder, BookOrder.title);
      },
    );

    test('a direction shows at once and is kept; a new order starts the way it starts', () async {
      final store = MemoryPreferencesStore();
      final controller = PreferencesController(store: store);
      var notified = 0;
      controller.addListener(() => notified++);

      await controller.setSeriesDirection(SortDirection.descending);
      await controller.setBookDirection(SortDirection.descending);

      expect(controller.preferences.seriesDirection, SortDirection.descending);
      expect(controller.preferences.bookDirection, SortDirection.descending);
      expect(notified, 2);
      final nextLaunch = PreferencesController(store: store);
      await nextLaunch.load();
      expect(nextLaunch.preferences.seriesDirection, SortDirection.descending);
      expect(nextLaunch.preferences.bookDirection, SortDirection.descending);

      await controller.setSeriesOrder(SeriesOrder.year);
      await controller.setSeriesDirection(SortDirection.ascending);
      await controller.setSeriesOrder(SeriesOrder.name);
      await controller.setBookOrder(BookOrder.added);

      expect(controller.preferences.seriesDirection, SortDirection.ascending);
      expect(controller.preferences.bookDirection, SortDirection.descending);
      await controller.setSeriesOrder(SeriesOrder.score);
      expect(controller.preferences.seriesDirection, SortDirection.descending);
    });

    test("a media library's order and direction show at once and are kept; a new order starts "
        'the way it starts', () async {
      final store = MemoryPreferencesStore();
      final controller = PreferencesController(store: store);
      var notified = 0;
      controller.addListener(() => notified++);

      await controller.setMediaOrder(MediaOrder.added);
      expect(controller.preferences.mediaDescending, isTrue);
      await controller.setMediaDescending(false);
      expect(notified, 2);
      final nextLaunch = PreferencesController(store: store);
      await nextLaunch.load();
      expect(nextLaunch.preferences.mediaOrder, MediaOrder.added);
      expect(nextLaunch.preferences.mediaDescending, isFalse);

      await controller.setMediaOrder(MediaOrder.name);
      expect(controller.preferences.mediaDescending, isFalse);
      await controller.setMediaOrder(MediaOrder.rating);
      expect(controller.preferences.mediaDescending, isTrue);
    });

    test("the player's sound level shows at once, is kept within 0 to 1, and a launch after "
        'starts with it', () async {
      final store = MemoryPreferencesStore();
      final controller = PreferencesController(store: store);
      var notified = 0;
      controller.addListener(() => notified++);

      await controller.setVideoVolume(0.4);
      expect(controller.preferences.videoVolume, 0.4);
      expect(notified, 1);
      final nextLaunch = PreferencesController(store: store);
      await nextLaunch.load();
      expect(nextLaunch.preferences.videoVolume, 0.4);

      await controller.setVideoVolume(1.7);
      expect(controller.preferences.videoVolume, 1);
      await controller.setVideoVolume(-2);
      expect(controller.preferences.videoVolume, 0);
    });

    test("an audio book's speed holds at once, is kept, and a launch after starts with it", () async {
      final store = MemoryPreferencesStore();
      final controller = PreferencesController(store: store);
      var notified = 0;
      controller.addListener(() => notified++);

      await controller.setAudiobookSpeed(130);

      expect(controller.preferences.audiobookSpeed, 130);
      expect(notified, 1);
      final nextLaunch = PreferencesController(store: store);
      await nextLaunch.load();
      expect(nextLaunch.preferences.audiobookSpeed, 130);
    });

    test('two pages side by side show at once, are kept, and a launch after starts with them', () async {
      final store = MemoryPreferencesStore();
      final controller = PreferencesController(store: store);
      var notified = 0;
      controller.addListener(() => notified++);

      await controller.setDoublePages(true);

      expect(controller.preferences.doublePages, isTrue);
      expect(notified, 1);
      final nextLaunch = PreferencesController(store: store);
      await nextLaunch.load();
      expect(nextLaunch.preferences.doublePages, isTrue);
    });

    test('the plain style shows at once, is kept, and a launch after starts with it', () async {
      final store = MemoryPreferencesStore();
      final controller = PreferencesController(store: store);
      var notified = 0;
      controller.addListener(() => notified++);

      await controller.setBookStyle(false);

      expect(controller.preferences.bookStyle, isFalse);
      expect(notified, 1);
      final nextLaunch = PreferencesController(store: store);
      await nextLaunch.load();
      expect(nextLaunch.preferences.bookStyle, isFalse);
    });

    test('a fold shows at once, is kept, and a launch after starts with it; unfolding keeps the others', () async {
      final store = MemoryPreferencesStore();
      final controller = PreferencesController(store: store);
      var notified = 0;
      controller.addListener(() => notified++);

      await controller.setFolded(Preferences.bookServer, folded: true);
      await controller.setFolded('record-a', folded: true);

      expect(controller.preferences.foldedServers, {'book', 'record-a'});
      expect(notified, 2);
      final nextLaunch = PreferencesController(store: store);
      await nextLaunch.load();
      expect(nextLaunch.preferences.foldedServers, {'book', 'record-a'});

      await controller.setFolded(Preferences.bookServer, folded: false);
      await controller.setFolded('record-b', folded: false);

      expect(controller.preferences.foldedServers, {'record-a'});
      expect(notified, 3, reason: 'unfolding what shows changes nothing');
      expect(store.preferences?.foldedServers, {'record-a'});
    });

    test('choosing what is already chosen changes and keeps nothing', () async {
      final store = MemoryPreferencesStore();
      final controller = PreferencesController(store: store);
      var notified = 0;
      controller.addListener(() => notified++);

      await controller.setHandedness(Handedness.right);

      expect(notified, 0);
      expect(store.preferences, isNull);
    });

    test(
      'a change that cannot be kept still holds while the app runs',
      () async {
        final controller = PreferencesController(store: _FullDisk());

        await controller.setHandedness(Handedness.left);

        expect(controller.preferences.handedness, Handedness.left);
      },
    );
  });
}

/// A store whose every write fails, as on a full disk.
class _FullDisk implements PreferencesStore {
  @override
  Future<Preferences?> read() async => null;

  @override
  Future<void> write(Preferences preferences) async =>
      throw const FileSystemException('No space left on device');
}
