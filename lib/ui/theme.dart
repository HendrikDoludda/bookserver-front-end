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

  /// The widest a slide gets: as large as PowerPoint's own points on a common screen.
  static const double slide = 960;

  /// The widest a QR code gets: large enough for a phone camera across a desk.
  static const double qrCode = 240;

  /// The library sidebar beside the content: as wide as Material's drawer, so the list looks the
  /// same beside the content and over it.
  static const double sidebar = 304;

  /// The A–Z bar beside a library's series: a letter, and room for a fingertip to slide along it.
  static const double letterBar = 32;

  /// The widest a filter's name or choice gets in its chip: an author's whole name mostly fits.
  static const double filterLabel = 200;

  /// The player's sound slider: room to set a level by a few percent with a mouse.
  static const double volumeSlider = 120;

  /// A panel at the side of the video: within the widths Material gives a side sheet, with room
  /// for a track's details on one line.
  static const double sidePanel = 360;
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

  /// An album's cover, square as a record sleeve is.
  static const double albumAspectRatio = 1;

  /// The widest a cover's tile gets.
  static const double maxTileWidth = 180;

  // Sharp at the widest tile on a 3× phone screen; a full-size cover would decode to megabytes.
  static final int decodeWidth = (maxTileWidth * 3).ceil();

  // 48 high at the covers' shape: it fits a one-line list tile, which is 56 high.
  static const double thumbnailWidth = 32;

  /// The shape of a video's picture, such as an episode's.
  static const double videoAspectRatio = 16 / 9;

  // An episode's picture in its row: 90 high, about two lines of title and the length under them,
  // and it leaves the title most of a phone's width.
  static const double stillWidth = 160;

  /// The picture over the seek bar: big enough to tell a scene, small enough to leave the video
  /// around it in sight on a phone.
  static const double seekPreviewWidth = 160;

  /// A chapter's picture in the player's list of them: enough to tell a scene at a glance, with
  /// room for its name beside it in a side panel.
  static const double chapterWidth = 96;

  // A Continue watching card on Home: its picture big enough to tell a scene, and a phone shows
  // one and a half, which tells the row scrolls.
  static const double continueWidth = 240;

  // A poster in a row on Home: a phone shows two and a half, which tells the row scrolls.
  static const double rowPosterWidth = 140;

  // An episode's picture at the top of its page: as high as a cover tile is wide, about the
  // title and the lines beside it, and narrow enough to sit beside them from `coverBeside`.
  static const double headerStillWidth = 320;

  // Big enough to tell two editions' covers apart; 96 high, about a found entry's lines of text.
  static const double candidateWidth = 64;

  // Sharp on a 3× phone screen, as `decodeWidth` is.
  static final int candidateDecodeWidth = (candidateWidth * 3).ceil();

  // A shortcut's icon in place of a cover: Material's largest standard icon size, which reads as a
  // picture and stays clear of the edges on the narrowest card.
  static const double shortcutIcon = 48;

  // A finished cover's check: Material's small icon size, on a circle as wide as its standard one.
  static const double checkIcon = 18;
  static const double checkCircle = 24;

  // A running download's ring inside that circle: thin enough to leave room for the circle's edge.
  static const double badgeRing = 2;
}

/// A photo library's timeline.
abstract final class Photos {
  /// The widest a photo's square tile gets: three to a row on a phone.
  static const double maxTileWidth = 140;

  /// The gap between tiles.
  static const double gap = 2;

  // As high as Material's smallest touch target.
  static const double thumbHeight = 48;
}

/// Corner radii.
abstract final class Radii {
  /// A cover card's: Material's medium corner, the one its cards have.
  static const double card = 12;
}

/// The widths of borders.
abstract final class Borders {
  /// A cover card's line in the highlight.
  static const double card = 1;
}

// Black reads on both highlights: 11.6:1 on the cyan, 5.9:1 on the orange.
const _darkHighlight = Color(0xFF22D3EE);
const _lightHighlight = Color(0xFFEA580C);
const _onHighlight = Color(0xFF000000);

// Small text needs 4.5:1, which the orange misses even on white, at 3.6:1; this one keeps it on
// every gray surface, the darkest a field's, at 4.6:1.
const _lightText = Color(0xFFB13B0A);
const _onLightText = Color(0xFFFFFFFF);

// Monochrome: every surface, line and text a neutral gray, the error roles Material's red.
final ThemeData lightTheme = _theme(
  .fromSeed(
    seedColor: _lightHighlight,
    dynamicSchemeVariant: .monochrome,
    primary: _lightText,
    onPrimary: _onLightText,
    primaryContainer: _lightHighlight,
    onPrimaryContainer: _onHighlight,
  ),
);

final ThemeData darkTheme = _theme(
  .fromSeed(
    seedColor: _darkHighlight,
    brightness: .dark,
    dynamicSchemeVariant: .monochrome,
    primary: _darkHighlight,
    onPrimary: _onHighlight,
    primaryContainer: _darkHighlight,
    onPrimaryContainer: _onHighlight,
  ),
);

/// What the user marked in a PDF, the same in every theme: it lies on the PDF's own pages.
abstract final class PdfMarkColors {
  /// See-through, as the text under it has to stay readable, on a dark page as on a white one.
  static const highlight = Color(0x66FFEB3B);
  static const commentDot = Color(0xFFEF6C00);
}

ThemeData _theme(ColorScheme colors) => ThemeData(
  colorScheme: colors,
  checkboxTheme: CheckboxThemeData(
    fillColor: _whenOn(colors.highlight),
    checkColor: _whenOn(colors.onHighlight),
  ),
  switchTheme: SwitchThemeData(
    trackColor: _whenOn(colors.highlight),
    thumbColor: _whenOn(colors.onHighlight),
  ),
);

/// [color] for a ticked box or a switch that is on, while it can be changed and shows no error;
/// Material's own colour otherwise.
WidgetStateProperty<Color?> _whenOn(Color color) =>
    WidgetStateProperty.resolveWith(
      (states) =>
          states.contains(WidgetState.selected) &&
              !states.contains(WidgetState.disabled) &&
              !states.contains(WidgetState.error)
          ? color
          : null,
    );

/// The highlight, what the eye finds first: cards' borders, a finished book's check, the read bar,
/// ticked boxes, switches that are on, a shortcut's icon, the reader's Next button.
extension Highlight on ColorScheme {
  // Material's container roles, so a floating button, such as the reader's Next, takes it unasked.
  Color get highlight => primaryContainer;
  Color get onHighlight => onPrimaryContainer;
}
