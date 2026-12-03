import 'package:material_ui/material_ui.dart';

/// The spacing scale: the gaps between and around widgets.
abstract final class Spacing {
  static const double small = 8;
  static const double medium = 16;
  static const double large = 24;
}

/// The widest a block of content gets, so it stays readable on a wide window.
abstract final class Widths {
  static const double form = 400;

  /// The widest a column of running text gets, so its lines stay easy to follow.
  static const double reading = 720;

  /// The widest a QR code gets: large enough for a phone camera across a desk.
  static const double qrCode = 240;

  /// The library sidebar beside the content: as wide as Material's drawer, so the list looks the
  /// same beside the content and over it.
  static const double sidebar = 304;

  /// The A–Z bar beside a library's series: a letter, and room for a fingertip to slide along it.
  static const double letterBar = 32;
}

/// Window widths at which a layout changes.
abstract final class Breakpoints {
  /// From here the library sidebar sits beside the content rather than over it: where
  /// Material's "expanded" window class starts.
  static const double sidebarBeside = 840;

  /// From here a series' cover sits beside its name and details rather than above them: where
  /// Material's "medium" window class starts.
  static const double coverBeside = 600;
}

/// Text whose characters line up in columns, such as recovery codes.
// The platforms name their fixed-width fonts differently: `monospace` is Android's, Menlo
// macOS's and iOS's, Consolas Windows'.
const monospace = TextStyle(
  fontFamily: 'monospace',
  fontFamilyFallback: ['Menlo', 'Consolas', 'Courier New'],
);

/// The book, series and library covers of the browse grids.
abstract final class Covers {
  /// Width over height, the shape of most book covers.
  static const double aspectRatio = 2 / 3;

  /// The widest a cover's tile gets.
  static const double maxTileWidth = 180;

  // Sharp at the widest tile on a 3× phone screen; a full-size cover would decode to megabytes.
  static final int decodeWidth = (maxTileWidth * 3).ceil();

  // 48 high at the covers' shape: it fits a one-line list tile, which is 56 high.
  static const double thumbnailWidth = 32;

  // Big enough to tell two editions' covers apart; 96 high, about a found entry's lines of text.
  static const double candidateWidth = 64;

  // Sharp on a 3× phone screen, as `decodeWidth` is.
  static final int candidateDecodeWidth = (candidateWidth * 3).ceil();

  // A shortcut's icon in place of a cover: Material's largest standard icon size, which reads as a
  // picture and stays clear of the edges on the narrowest card.
  static const double shortcutIcon = 48;
}

// Kept from the Flutter template until branding (08) sets the app's colours.
const Color _seed = Colors.deepPurple;

final ThemeData lightTheme = ThemeData(
  colorScheme: .fromSeed(seedColor: _seed),
);

final ThemeData darkTheme = ThemeData(
  colorScheme: .fromSeed(seedColor: _seed, brightness: .dark),
);
