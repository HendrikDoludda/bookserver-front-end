import 'dart:io';

import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/json_file.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// The hand that holds the device: the reader's buttons gather on its side.
enum Handedness { left, right }

/// What this device keeps for whoever uses it — the hand that holds it, the size of a flowing
/// book's text, the order its lists come in and which way — a media library's and a music
/// library's too — the player's
/// sound level, an audio book's speed, how long a slideshow shows a photo, whether pages show two side by side, whose libraries are
/// hidden — outside the session record, so it outlasts signing out and changing servers.
@immutable
class Preferences {
  const Preferences({
    this.handedness = Handedness.right,
    this.fontPercent = 100,
    this.seriesOrder = SeriesOrder.name,
    this._seriesDirection,
    this.bookOrder = BookOrder.readingOrder,
    this._bookDirection,
    this.mediaOrder = MediaOrder.name,
    this._mediaDescending,
    this.artistOrder = ArtistOrder.name,
    this._artistDirection,
    this.albumOrder = AlbumOrder.title,
    this._albumDirection,
    this.videoVolume = 1,
    this.audiobookSpeed = 100,
    this.slideshowSeconds = 5,
    this.doublePages = false,
    this.bookStyle = true,
    this.foldedServers = const {},
  }) : assert(
         fontPercent >= smallestFont &&
             fontPercent <= largestFont &&
             fontPercent % fontStep == 0,
       ),
       assert(
         audiobookSpeed >= slowestSpeed &&
             audiobookSpeed <= fastestSpeed &&
             audiobookSpeed % speedStep == 0,
       );

  /// Reads what [toJson] wrote; a value it doesn't know is the default, and a direction it doesn't
  /// know the way its order starts.
  factory Preferences.fromJson(Object? json) {
    if (json is! Map<String, Object?>) {
      throw const FormatException('Not preferences.');
    }
    final directions = SortDirection.values.asNameMap();
    final seriesOrder =
        SeriesOrder.values.asNameMap()[json['seriesOrder']] ?? SeriesOrder.name;
    final bookOrder =
        BookOrder.values.asNameMap()[json['bookOrder']] ??
        BookOrder.readingOrder;
    final mediaOrder =
        MediaOrder.values.asNameMap()[json['mediaOrder']] ?? MediaOrder.name;
    final artistOrder =
        ArtistOrder.values.asNameMap()[json['artistOrder']] ?? ArtistOrder.name;
    final albumOrder =
        AlbumOrder.values.asNameMap()[json['albumOrder']] ?? AlbumOrder.title;
    return Preferences(
      handedness: switch (json['handedness']) {
        'left' => Handedness.left,
        _ => Handedness.right,
      },
      fontPercent: switch (json['fontPercent']) {
        final int percent
            when percent >= smallestFont &&
                percent <= largestFont &&
                percent % fontStep == 0 =>
          percent,
        _ => 100,
      },
      seriesOrder: seriesOrder,
      seriesDirection: directions[json['seriesDirection']] ?? seriesOrder.start,
      bookOrder: bookOrder,
      bookDirection: directions[json['bookDirection']] ?? bookOrder.start,
      mediaOrder: mediaOrder,
      mediaDescending: switch (json['mediaDescending']) {
        final bool descending => descending,
        _ => mediaOrder.startsDescending,
      },
      artistOrder: artistOrder,
      artistDirection: directions[json['artistDirection']] ?? artistOrder.start,
      albumOrder: albumOrder,
      albumDirection: directions[json['albumDirection']] ?? albumOrder.start,
      videoVolume: switch (json['videoVolume']) {
        final num volume when volume >= 0 && volume <= 1 => volume.toDouble(),
        _ => 1,
      },
      audiobookSpeed: switch (json['audiobookSpeed']) {
        final int percent
            when percent >= slowestSpeed &&
                percent <= fastestSpeed &&
                percent % speedStep == 0 =>
          percent,
        _ => 100,
      },
      slideshowSeconds: switch (json['slideshowSeconds']) {
        final int seconds when slideshowTimes.contains(seconds) => seconds,
        _ => 5,
      },
      doublePages: json['doublePages'] == true,
      bookStyle: json['bookStyle'] != false,
      foldedServers: switch (json['foldedServers']) {
        final List<Object?> servers => Set.unmodifiable(
          servers.whereType<String>(),
        ),
        _ => const {},
      },
    );
  }

  /// What [foldedServers] holds for the book server, beside the media servers' record ids.
  static const bookServer = 'book';

  /// The sizes a flowing book's text comes in, in percent of the normal size: from [smallestFont]
  /// to [largestFont], [fontStep] apart.
  static const smallestFont = 80;
  static const largestFont = 200;
  static const fontStep = 10;

  /// The speeds an audio book plays at, in percent of the normal speed: from [slowestSpeed] to
  /// [fastestSpeed], [speedStep] apart.
  static const slowestSpeed = 50;
  static const fastestSpeed = 300;
  static const speedStep = 10;

  /// How long a slideshow can show each photo, in seconds.
  static const slideshowTimes = [3, 5, 10, 30, 60];

  final Handedness handedness;

  /// The size of a flowing book's text, in percent of the normal size.
  final int fontPercent;

  /// The order every library's series come in.
  final SeriesOrder seriesOrder;

  final SortDirection? _seriesDirection;

  /// Which way [seriesOrder] runs: the way it starts, unless set.
  SortDirection get seriesDirection => _seriesDirection ?? seriesOrder.start;

  /// The order every series' books come in.
  final BookOrder bookOrder;

  final SortDirection? _bookDirection;

  /// Which way [bookOrder] runs: the way it starts, unless set.
  SortDirection get bookDirection => _bookDirection ?? bookOrder.start;

  /// The order every media library's movies and shows come in.
  final MediaOrder mediaOrder;

  final bool? _mediaDescending;

  /// Whether [mediaOrder] runs from the end: the way it starts, unless set.
  bool get mediaDescending => _mediaDescending ?? mediaOrder.startsDescending;

  /// The order every music library's artists come in.
  final ArtistOrder artistOrder;

  final SortDirection? _artistDirection;

  /// Which way [artistOrder] runs: the way it starts, unless set.
  SortDirection get artistDirection => _artistDirection ?? artistOrder.start;

  /// The order every music library's albums come in.
  final AlbumOrder albumOrder;

  final SortDirection? _albumDirection;

  /// Which way [albumOrder] runs: the way it starts, unless set.
  SortDirection get albumDirection => _albumDirection ?? albumOrder.start;

  /// The player's sound level, from 0 to 1.
  final double videoVolume;

  /// How fast an audio book plays, in percent of the normal speed.
  final int audiobookSpeed;

  /// How long a slideshow shows each photo, in seconds: one of [slideshowTimes].
  final int slideshowSeconds;

  /// Whether pages that turn show two side by side, in a window wider than tall.
  final bool doublePages;

  /// Whether a flowing book shows in the styles its own stylesheets give it, or the app's plain
  /// one.
  final bool bookStyle;

  /// The servers whose libraries Home and the sidebar hide under their name: [bookServer] and
  /// media servers' record ids.
  final Set<String> foldedServers;

  Preferences copyWith({
    Handedness? handedness,
    int? fontPercent,
    SeriesOrder? seriesOrder,
    SortDirection? seriesDirection,
    BookOrder? bookOrder,
    SortDirection? bookDirection,
    MediaOrder? mediaOrder,
    bool? mediaDescending,
    ArtistOrder? artistOrder,
    SortDirection? artistDirection,
    AlbumOrder? albumOrder,
    SortDirection? albumDirection,
    double? videoVolume,
    int? audiobookSpeed,
    int? slideshowSeconds,
    bool? doublePages,
    bool? bookStyle,
    Set<String>? foldedServers,
  }) => Preferences(
    handedness: handedness ?? this.handedness,
    fontPercent: fontPercent ?? this.fontPercent,
    seriesOrder: seriesOrder ?? this.seriesOrder,
    seriesDirection: seriesDirection ?? _seriesDirection,
    bookOrder: bookOrder ?? this.bookOrder,
    bookDirection: bookDirection ?? _bookDirection,
    mediaOrder: mediaOrder ?? this.mediaOrder,
    mediaDescending: mediaDescending ?? _mediaDescending,
    artistOrder: artistOrder ?? this.artistOrder,
    artistDirection: artistDirection ?? _artistDirection,
    albumOrder: albumOrder ?? this.albumOrder,
    albumDirection: albumDirection ?? _albumDirection,
    videoVolume: videoVolume ?? this.videoVolume,
    audiobookSpeed: audiobookSpeed ?? this.audiobookSpeed,
    slideshowSeconds: slideshowSeconds ?? this.slideshowSeconds,
    doublePages: doublePages ?? this.doublePages,
    bookStyle: bookStyle ?? this.bookStyle,
    foldedServers: foldedServers ?? this.foldedServers,
  );

  Map<String, Object?> toJson() => {
    'handedness': handedness.name,
    'fontPercent': fontPercent,
    'seriesOrder': seriesOrder.name,
    'seriesDirection': seriesDirection.name,
    'bookOrder': bookOrder.name,
    'bookDirection': bookDirection.name,
    'mediaOrder': mediaOrder.name,
    'mediaDescending': mediaDescending,
    'artistOrder': artistOrder.name,
    'artistDirection': artistDirection.name,
    'albumOrder': albumOrder.name,
    'albumDirection': albumDirection.name,
    'videoVolume': videoVolume,
    'audiobookSpeed': audiobookSpeed,
    'slideshowSeconds': slideshowSeconds,
    'doublePages': doublePages,
    'bookStyle': bookStyle,
    'foldedServers': [...foldedServers],
  };

  @override
  bool operator ==(Object other) =>
      other is Preferences &&
      other.handedness == handedness &&
      other.fontPercent == fontPercent &&
      other.seriesOrder == seriesOrder &&
      other.seriesDirection == seriesDirection &&
      other.bookOrder == bookOrder &&
      other.bookDirection == bookDirection &&
      other.mediaOrder == mediaOrder &&
      other.mediaDescending == mediaDescending &&
      other.artistOrder == artistOrder &&
      other.artistDirection == artistDirection &&
      other.albumOrder == albumOrder &&
      other.albumDirection == albumDirection &&
      other.videoVolume == videoVolume &&
      other.audiobookSpeed == audiobookSpeed &&
      other.slideshowSeconds == slideshowSeconds &&
      other.doublePages == doublePages &&
      other.bookStyle == bookStyle &&
      setEquals(other.foldedServers, foldedServers);

  @override
  int get hashCode => Object.hash(
    handedness,
    fontPercent,
    seriesOrder,
    seriesDirection,
    bookOrder,
    bookDirection,
    mediaOrder,
    mediaDescending,
    artistOrder,
    artistDirection,
    albumOrder,
    albumDirection,
    videoVolume,
    audiobookSpeed,
    slideshowSeconds,
    doublePages,
    bookStyle,
    Object.hashAllUnordered(foldedServers),
  );
}

/// Where the app keeps its [Preferences] between launches.
abstract interface class PreferencesStore {
  Future<Preferences?> read();

  Future<void> write(Preferences preferences);
}

/// Keeps the preferences as `preferences.json` in the app's support folder.
class FilePreferencesStore implements PreferencesStore {
  FilePreferencesStore({
    Future<Directory> Function() folder = getApplicationSupportDirectory,
  }) : _file = JsonFile('preferences.json', folder: folder);

  final JsonFile _file;

  /// The kept preferences; an unreadable file is deleted and counts as none.
  @override
  Future<Preferences?> read() => _file.read(Preferences.fromJson);

  @override
  Future<void> write(Preferences preferences) =>
      _file.write(preferences.toJson());
}

/// Keeps no preferences, so each start has the defaults: a browser page has no support folder.
class NoPreferencesStore implements PreferencesStore {
  const NoPreferencesStore();

  @override
  Future<Preferences?> read() async => null;

  @override
  Future<void> write(Preferences preferences) async {}
}

/// The device's [Preferences], changed at once and kept by its [PreferencesStore].
class PreferencesController extends ChangeNotifier {
  PreferencesController({required this._store});

  final PreferencesStore _store;
  var _preferences = const Preferences();

  Preferences get preferences => _preferences;

  /// Reads the kept preferences; without any, the defaults stay.
  Future<void> load() async {
    final kept = await _store.read();
    if (kept != null && kept != _preferences) {
      _preferences = kept;
      notifyListeners();
    }
  }

  Future<void> setHandedness(Handedness handedness) =>
      _change(_preferences.copyWith(handedness: handedness));

  /// Sets the size of a flowing book's text, one of the sizes [Preferences] names.
  Future<void> setFontPercent(int percent) =>
      _change(_preferences.copyWith(fontPercent: percent));

  /// Sets the series' order, running the way it starts.
  Future<void> setSeriesOrder(SeriesOrder order) => _change(
    _preferences.copyWith(seriesOrder: order, seriesDirection: order.start),
  );

  Future<void> setSeriesDirection(SortDirection direction) =>
      _change(_preferences.copyWith(seriesDirection: direction));

  /// Sets the books' order, running the way it starts.
  Future<void> setBookOrder(BookOrder order) => _change(
    _preferences.copyWith(bookOrder: order, bookDirection: order.start),
  );

  Future<void> setBookDirection(SortDirection direction) =>
      _change(_preferences.copyWith(bookDirection: direction));

  /// Sets the media libraries' order, running the way it starts.
  Future<void> setMediaOrder(MediaOrder order) => _change(
    _preferences.copyWith(
      mediaOrder: order,
      mediaDescending: order.startsDescending,
    ),
  );

  Future<void> setMediaDescending(bool descending) =>
      _change(_preferences.copyWith(mediaDescending: descending));

  /// Sets the music libraries' artists' order, running the way it starts.
  Future<void> setArtistOrder(ArtistOrder order) => _change(
    _preferences.copyWith(artistOrder: order, artistDirection: order.start),
  );

  Future<void> setArtistDirection(SortDirection direction) =>
      _change(_preferences.copyWith(artistDirection: direction));

  /// Sets the music libraries' albums' order, running the way it starts.
  Future<void> setAlbumOrder(AlbumOrder order) => _change(
    _preferences.copyWith(albumOrder: order, albumDirection: order.start),
  );

  Future<void> setAlbumDirection(SortDirection direction) =>
      _change(_preferences.copyWith(albumDirection: direction));

  /// Sets the player's sound level, from 0 to 1.
  Future<void> setVideoVolume(double volume) =>
      _change(_preferences.copyWith(videoVolume: volume.clamp(0, 1)));

  /// Sets an audio book's speed, one of the speeds [Preferences] names.
  Future<void> setAudiobookSpeed(int percent) =>
      _change(_preferences.copyWith(audiobookSpeed: percent));

  /// Sets how long a slideshow shows each photo, one of [Preferences.slideshowTimes].
  Future<void> setSlideshowSeconds(int seconds) =>
      _change(_preferences.copyWith(slideshowSeconds: seconds));

  Future<void> setDoublePages(bool on) =>
      _change(_preferences.copyWith(doublePages: on));

  Future<void> setBookStyle(bool on) =>
      _change(_preferences.copyWith(bookStyle: on));

  /// Hides the libraries of [server] — [Preferences.bookServer] or a media server's record id —
  /// under its name, or shows them again.
  Future<void> setFolded(String server, {required bool folded}) => _change(
    _preferences.copyWith(
      foldedServers: Set.unmodifiable(
        folded
            ? {..._preferences.foldedServers, server}
            : _preferences.foldedServers.difference({server}),
      ),
    ),
  );

  Future<void> _change(Preferences preferences) async {
    if (preferences == _preferences) {
      return;
    }
    _preferences = preferences;
    notifyListeners();
    try {
      await _store.write(preferences);
    } on FileSystemException {
      // The change holds while the app runs; the next launch starts from what was kept before.
    }
  }
}
