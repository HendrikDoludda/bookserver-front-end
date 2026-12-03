import 'dart:convert';
import 'dart:math' as math;
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as html;
import 'package:xml/xml.dart';

/// An entry of a book's table of contents: its title, where it goes — a file of the book and an
/// `id` in it — and the entries under it.
@immutable
class TocEntry {
  const TocEntry({
    required this.title,
    this.file,
    this.anchor,
    this.children = const [],
  });

  final String title;

  /// The archive path of the file it goes to; null for a heading that goes nowhere.
  final String? file;

  /// The `id` in [file] it goes to; null for the file's start.
  final String? anchor;

  final List<TocEntry> children;

  @override
  bool operator ==(Object other) =>
      other is TocEntry &&
      other.title == title &&
      other.file == file &&
      other.anchor == anchor &&
      listEquals(other.children, children);

  @override
  int get hashCode =>
      Object.hash(title, file, anchor, Object.hashAll(children));

  @override
  String toString() =>
      'TocEntry($title, $file${anchor == null ? '' : '#$anchor'}'
      '${children.isEmpty ? '' : ', $children'})';
}

/// A chapter as the flowing reader shows it: its blocks of HTML, the block each anchor in it lands
/// on, how each block sits among the others, and the highest printed page it marks.
typedef ChapterBlocks = ({
  List<String> blocks,
  Map<String, int> anchors,
  List<BlockLayout> layouts,
  int? lastPage,
});

/// How a block sits among the others: the room its book leaves above and below it, in parts of
/// the book's base text size; whether the book hides it; its text's size, as a part of the base
/// size; and the printed page it starts on, as the book labels its pages.
@immutable
class BlockLayout {
  const BlockLayout({
    this.marginTop = 0,
    this.marginBottom = 0,
    this.hidden = false,
    this.sizeFactor = 1,
    this.page,
  });

  final double marginTop;
  final double marginBottom;
  final bool hidden;
  final double sizeFactor;

  /// Null before the chapter's first page mark, and in a book without any.
  final String? page;

  @override
  bool operator ==(Object other) =>
      other is BlockLayout &&
      other.marginTop == marginTop &&
      other.marginBottom == marginBottom &&
      other.hidden == hidden &&
      other.sizeFactor == sizeFactor &&
      other.page == page;

  @override
  int get hashCode =>
      Object.hash(marginTop, marginBottom, hidden, sizeFactor, page);

  @override
  String toString() =>
      'BlockLayout($marginTop, $marginBottom'
      '${hidden ? ', hidden' : ''}, ×$sizeFactor${page == null ? '' : ', page $page'})';
}

/// [value] as CSS writes a number: at most four decimals, and none it doesn't need — 0.625, 1.5,
/// 2.
String cssNumber(double value) {
  final fixed = value.toStringAsFixed(4);
  final trimmed = fixed.contains('.')
      ? fixed.replaceFirst(RegExp(r'\.?0+$'), '')
      : fixed;
  return trimmed == '-0' ? '0' : trimmed;
}

/// What a book's stylesheets give one element of a flowing chapter, in the CSS an HTML widget
/// reads.
@immutable
class ElementStyle {
  const ElementStyle({
    this.declarations = const {},
    this.fontSize = 16,
    this.textIndent,
  });

  /// Its own declarations by property: a shorthand written out as its longhands, each the last
  /// value it was given that can be read, and lengths that follow the text's size in em.
  final Map<String, String> declarations;

  /// Its font size in CSS pixels; a book's root text is 16 unless the book sets another.
  final double fontSize;

  /// The positive `text-indent` it has, set on it or on an element around it, in em of its own
  /// font size; null for none.
  final double? textIndent;

  @override
  bool operator ==(Object other) =>
      other is ElementStyle &&
      mapEquals(other.declarations, declarations) &&
      other.fontSize == fontSize &&
      other.textIndent == textIndent;

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(declarations.entries.map((e) => (e.key, e.value))),
    fontSize,
    textIndent,
  );

  @override
  String toString() =>
      'ElementStyle($declarations, ${fontSize}px'
      '${textIndent == null ? '' : ', indent ${textIndent}em'})';
}

/// Gives the elements of a book's flowing chapters what the book's stylesheets give them. The
/// layout side, which reads CSS, makes it; a chapter is split here without knowing any.
abstract interface class ChapterStyler {
  /// What the stylesheets that [element]'s chapter — the file at [path] — links and holds in its
  /// `<head>` give [element].
  ElementStyle styleOf(XmlElement element, String path);
}

/// Where a fixed-layout book declares a page lies while two show side by side.
enum SpreadSide {
  left,
  right,

  /// Alone, in the middle.
  center,
}

/// An EPUB file opened for reading: its chapters in reading order, and any file in it, read from
/// the archive only when asked for.
class EpubBook {
  EpubBook._(
    this._input,
    this._archive,
    this.chapters, {
    required this.isFixedLayout,
    required this.isRightToLeft,
    required this.pageSides,
    required this.singlePagesOnly,
    required this._tocFiles,
  });

  /// Opens the EPUB at [file]. A file that isn't a readable EPUB throws a [FormatException].
  static EpubBook open(File file) {
    final input = InputFileStream(file.path);
    try {
      final archive = ZipDecoder().decodeStream(input);
      final packagePath = _packagePath(
        _xmlAt(archive, 'META-INF/container.xml'),
      );
      final package = _xmlAt(archive, packagePath);
      final (:chapters, :sides) = _readingOrder(packagePath, package);
      for (final chapter in chapters) {
        if (archive.find(chapter) == null) {
          throw FormatException('The book has no chapter $chapter.');
        }
      }
      return EpubBook._(
        input,
        archive,
        chapters,
        isFixedLayout: _isFixedLayout(package),
        isRightToLeft: _isRightToLeft(package),
        pageSides: sides,
        singlePagesOnly: _singlePagesOnly(package),
        tocFiles: _tocFilesIn(packagePath, package),
      );
    } on Exception catch (error) {
      input.closeSync();
      throw error is FormatException
          ? error
          : FormatException('Not a readable EPUB: $error');
    }
  }

  final InputFileStream _input;
  final Archive _archive;

  /// The archive paths of the chapters, in reading order.
  final List<String> chapters;

  /// Whether the book is laid out as fixed pages, like print, rather than as text that flows.
  final bool isFixedLayout;

  /// Whether the book's pages run right to left, as a manga's do.
  final bool isRightToLeft;

  /// The side of a spread each page that declares one lies on, by its index in [chapters].
  final Map<int, SpreadSide> pageSides;

  /// Whether the book asks for its pages one at a time, never two side by side.
  final bool singlePagesOnly;

  /// Where the book's table of contents is: its EPUB 3 navigation file and its EPUB 2 NCX.
  final ({String? nav, String? ncx}) _tocFiles;

  /// The book's own table of contents: its navigation file's, else its NCX's. None for a book with
  /// neither, or whose one can't be read: a book without contents still opens.
  late final List<TocEntry> toc = _readToc();

  /// The file at [path] in the archive, or null when the book has none there.
  Uint8List? read(String path) => _bytesAt(_archive, path);

  /// What chapter [index]'s `<body>` holds, as blocks of HTML in reading order — paragraphs,
  /// headings, lists, boxes — each inside the tags of the elements that wrap it, so their styles
  /// still apply.
  List<String> chapterBlocks(int index) => chapter(index).blocks;

  /// Chapter [index] as [chapterBlocks] makes it, with the block each anchor in it lands on — an
  /// element's `id`, an `<a>`'s `name`: the block that holds it, or for one that holds no text,
  /// such as a page marker or a wrapper's start, the first block after it — and how each block
  /// sits among the others. With a [styler], each element carries what the book's stylesheets
  /// give it in a `data-book-style` attribute, each block is wrapped in what `<body>` passes on,
  /// and a box its stylesheets frame stays one block.
  ChapterBlocks chapter(int index, {ChapterStyler? styler}) {
    final text = utf8.decode(read(chapters[index])!, allowMalformed: true);
    final XmlDocument document;
    try {
      // XHTML read as XML: an HTML parser ignores `/>` on a tag like `<a id="page12"/>`, which
      // then swallows the text after it.
      document = XmlDocument.parse(
        text,
        entityMapping: const XmlDefaultEntityMapping.html5(),
      );
    } on FormatException {
      // A chapter that isn't well-formed XML still shows, as one block an HTML parser makes out.
      final body = html.parse(text).body;
      final inner = body?.innerHtml.trim() ?? '';
      if (body == null || inner.isEmpty) {
        return _noBlocks;
      }
      return (
        blocks: [inner],
        anchors: {
          for (final element in body.querySelectorAll('[id]')) element.id: 0,
        },
        layouts: const [BlockLayout()],
        lastPage: null,
      );
    }
    final body = document.rootElement.childElements
        .where((element) => element.localName == 'body')
        .firstOrNull;
    if (body == null) {
      return _noBlocks;
    }
    // Written for an HTML parser to read again, which ignores `/>` on an element that can hold
    // content.
    for (final element in body.descendantElements) {
      element.isSelfClosing = _voidElements.contains(element.localName);
    }
    final path = chapters[index];
    final made = _Chapter(switch (styler) {
      final styler? => (element) => styler.styleOf(element, path),
      null => null,
    });
    _addBlocks(body, const [], made);
    made.endWithWaiting();
    return made.finish(body);
  }

  List<TocEntry> _readToc() {
    for (final (path, entries) in [
      (_tocFiles.nav, _navEntries),
      (_tocFiles.ncx, _ncxEntries),
    ]) {
      final bytes = path == null ? null : read(path);
      if (path == null || bytes == null) {
        continue;
      }
      try {
        final found = entries(
          XmlDocument.parse(
            utf8.decode(bytes, allowMalformed: true),
            entityMapping: const XmlDefaultEntityMapping.html5(),
          ),
          Uri(path: path),
        );
        if (found.isNotEmpty) {
          return found;
        }
      } on FormatException {
        // A broken one is no contents; the other kind may still be there.
      }
    }
    return const [];
  }

  /// Lets go of the file; nothing can be read after.
  void close() => _input.closeSync();
}

const ChapterBlocks _noBlocks = (
  blocks: [],
  anchors: {},
  layouts: [],
  lastPage: null,
);

/// A block as it is found: the wrappers around it, outermost first, and what it holds — a block
/// element, or the loose text and inline elements between blocks — with the page marks met before
/// it outside any block.
typedef _Found = ({
  List<XmlElement> around,
  List<XmlNode> nodes,
  bool loose,
  List<String> marksBefore,
});

/// A chapter's blocks as they are found, and the block each anchor lands on; once every block is
/// found, their HTML and how they sit among the others.
class _Chapter {
  _Chapter(this._styleOf);

  /// What the book's stylesheets give an element; null while the chapter is split without them.
  final ElementStyle Function(XmlElement element)? _styleOf;

  final _found = <_Found>[];
  final anchors = <String, int>{};

  /// Anchors and page marks met before any block to hold them: they land on the next one.
  final _waiting = <String>[];
  final _waitingMarks = <String>[];

  /// Whether [element], an element that only groups blocks, stays one block: an `aside`, or a box
  /// its stylesheets frame with a border or a background — unless it holds more text than a block
  /// should.
  bool keepsWhole(XmlElement element) {
    final styleOf = _styleOf;
    return (element.localName == 'aside' ||
            (styleOf != null && _framed(styleOf(element)))) &&
        _textOf(element).length <= _wholeBoxText;
  }

  /// Adds a block of [nodes] inside the wrappers [around], holding the anchors [inside], which the
  /// waiting ones land on too.
  void add(
    List<XmlElement> around,
    List<XmlNode> nodes,
    Iterable<String> inside, {
    required bool loose,
  }) {
    final index = _found.length;
    _found.add((
      around: around,
      nodes: nodes,
      loose: loose,
      marksBefore: [..._waitingMarks],
    ));
    for (final anchor in [..._waiting, ...inside]) {
      // The first of two equal ids is the one a link finds.
      anchors.putIfAbsent(anchor, () => index);
    }
    _waiting.clear();
    _waitingMarks.clear();
  }

  /// Keeps the anchors [inside] what makes no block, and the page marks in the [skipped] nodes, for
  /// the next block.
  void wait(Iterable<String> inside, [Iterable<XmlNode> skipped = const []]) {
    _waiting.addAll(inside);
    _waitingMarks.addAll(skipped.expand(_marksIn));
  }

  /// Lands the anchors after the last block on it.
  void endWithWaiting() {
    if (_found.isNotEmpty) {
      for (final anchor in _waiting) {
        anchors.putIfAbsent(anchor, () => _found.length - 1);
      }
    }
    _waiting.clear();
  }

  /// The blocks' HTML in order, and how each sits among the others, the chapter's body being
  /// [body].
  ChapterBlocks finish(XmlElement body) {
    final styleOf = _styleOf;
    // The block each wrapper starts with and ends with.
    final firstIn = Map<XmlElement, int>.identity();
    final lastIn = Map<XmlElement, int>.identity();
    for (final (index, found) in _found.indexed) {
      for (final wrapper in found.around) {
        firstIn.putIfAbsent(wrapper, () => index);
        lastIn[wrapper] = index;
      }
    }
    final blocks = <String>[];
    final layouts = <BlockLayout>[];
    String? page;
    int? lastPage;
    for (final (index, found) in _found.indexed) {
      // The page a block starts on: the last mark before its first text, in it or before it; a
      // mark after that counts for the blocks after it.
      for (final mark in found.marksBefore) {
        page = mark;
      }
      String? startsOn;
      var seenText = false;
      for (final node in found.nodes) {
        for (final (mark, isText) in _marksAndText(node)) {
          if (mark != null) {
            page = mark;
          } else if (isText && !seenText) {
            seenText = true;
            startsOn = page;
          }
        }
      }
      if (!seenText) {
        startsOn = page;
      }
      for (final mark in [
        ...found.marksBefore,
        for (final node in found.nodes) ..._marksIn(node),
      ]) {
        if (int.tryParse(mark) case final number?) {
          lastPage = lastPage == null ? number : math.max(lastPage, number);
        }
      }
      if (styleOf == null) {
        blocks.add(_plainHtml(found));
        layouts.add(BlockLayout(page: startsOn));
      } else {
        blocks.add(_styledHtml(found, body, styleOf));
        layouts.add(
          _layoutOf(found, index, body, firstIn, lastIn, styleOf, startsOn),
        );
      }
    }
    return (
      blocks: blocks,
      anchors: anchors,
      layouts: layouts,
      lastPage: lastPage,
    );
  }
}

/// [found] as it is written without the book's stylesheets: inside its wrappers' tags as the book
/// writes them.
String _plainHtml(_Found found) {
  final opening = [for (final wrapper in found.around) _openTag(wrapper, null)];
  final closing = [
    for (final wrapper in found.around.reversed) '</${wrapper.name.qualified}>',
  ];
  return '${opening.join()}${found.nodes.map((node) => node.toXmlString()).join()}'
      '${closing.join()}';
}

/// [found] with what the book's stylesheets give each element in its `data-book-style`: whole for
/// an element of the block; for a wrapper repeated around each of its blocks, only what it passes
/// on and what lies beside the text — its vertical room is the gap around its first and last
/// block, and a frame stays only on a box kept whole. The block is wrapped in what `<body>` passes
/// on.
String _styledHtml(
  _Found found,
  XmlElement body,
  ElementStyle Function(XmlElement element) styleOf,
) {
  for (final node in found.nodes) {
    if (node is XmlElement) {
      for (final element in [node, ...node.descendantElements]) {
        _writeStyle(element, _ownStyle(element, styleOf));
      }
    }
  }
  // Loose text takes the indent of the element it lies in.
  final startsWithText = found.loose && _nodesStartWithText(found.nodes);
  final opening = [
    for (final (index, wrapper) in found.around.indexed)
      _openTag(wrapper, {
        for (final MapEntry(:key, :value) in styleOf(
          wrapper,
        ).declarations.entries)
          if (_passedOn.contains(key) || _besideText.contains(key)) key: value,
        if (startsWithText && index == found.around.length - 1)
          ..._indentOf(wrapper, styleOf),
      }),
  ];
  final closing = [
    for (final wrapper in found.around.reversed) '</${wrapper.name.qualified}>',
  ];
  final passedOn = {
    ..._bodyPassesOn(body, styleOf),
    if (startsWithText && found.around.isEmpty) ..._indentOf(body, styleOf),
  };
  final content =
      '${opening.join()}${found.nodes.map((node) => node.toXmlString()).join()}'
      '${closing.join()}';
  return passedOn.isEmpty
      ? content
      : '<div ${XmlAttribute(XmlName.parts(_styleAttribute), _written(passedOn))}>'
            '$content</div>';
}

/// What `<body>` — and `<html>` around it — pass on to every block: the declarations children
/// inherit, its font size against the book's base one.
Map<String, String> _bodyPassesOn(
  XmlElement body,
  ElementStyle Function(XmlElement element) styleOf,
) {
  final style = styleOf(body);
  return {
    for (final element in [?body.parentElement, body])
      for (final MapEntry(:key, :value) in styleOf(
        element,
      ).declarations.entries)
        if (_passedOn.contains(key) && key != 'font-size') key: value,
    if (style.fontSize != 16)
      'font-size': '${cssNumber(style.fontSize / 16)}em',
  };
}

/// [element]'s own declarations, with the indent of its first line where it starts with text.
Map<String, String> _ownStyle(
  XmlElement element,
  ElementStyle Function(XmlElement element) styleOf,
) => {
  ...styleOf(element).declarations,
  if (_blockLevel.contains(element.localName) && _startsWithText(element))
    ..._indentOf(element, styleOf),
};

/// [element]'s `text-indent` in parts of the book's base size, `rem`: the reader draws it itself,
/// at its own text size. None for no positive one.
Map<String, String> _indentOf(
  XmlElement element,
  ElementStyle Function(XmlElement element) styleOf,
) {
  final style = styleOf(element);
  return switch (style.textIndent) {
    final indent? when indent > 0 => {
      'text-indent': '${cssNumber(indent * style.fontSize / 16)}rem',
    },
    _ => const {},
  };
}

/// Sets [declarations] as [element]'s `data-book-style`, or takes it away for none.
void _writeStyle(XmlElement element, Map<String, String> declarations) {
  element.removeAttribute(_styleAttribute);
  if (declarations.isNotEmpty) {
    element.setAttribute(_styleAttribute, _written(declarations));
  }
}

/// The tag that opens [wrapper] around a block, its own `data-book-style` replaced by
/// [declarations]; with none, the book's attributes alone.
String _openTag(XmlElement wrapper, Map<String, String>? declarations) {
  final attributes = [
    for (final attribute in wrapper.attributes)
      if (attribute.name.qualified != _styleAttribute) ' $attribute',
    if (declarations != null && declarations.isNotEmpty)
      ' ${XmlAttribute(XmlName.parts(_styleAttribute), _written(declarations))}',
  ];
  return '<${wrapper.name.qualified}${attributes.join()}>';
}

/// [declarations] as a `style` attribute writes them.
String _written(Map<String, String> declarations) =>
    [for (final MapEntry(:key, :value) in declarations.entries) '$key: $value']
        .join('; ');

/// How [found] — block [index] of the chapter whose body is [body] — sits among the others: the
/// room above it, the largest top margin along the elements that start where it does, from the
/// outermost wrapper it is the first block of to the first element inside its own that no border
/// or padding closes off, and likewise the room below it; hidden when it or a wrapper around it
/// doesn't display; its text's size; and the [page] it starts on.
BlockLayout _layoutOf(
  _Found found,
  int index,
  XmlElement body,
  Map<XmlElement, int> firstIn,
  Map<XmlElement, int> lastIn,
  ElementStyle Function(XmlElement element) styleOf,
  String? page,
) {
  final element = found.loose ? null : found.nodes.single as XmlElement;
  double room(String side, Map<XmlElement, int> edgeIn, {required bool first}) {
    final chain = [
      ...found.around.skipWhile((wrapper) => edgeIn[wrapper] != index),
      if (element != null) ..._edgeChain(element, first: first),
    ];
    var widest = 0.0;
    for (final link in chain) {
      final style = styleOf(link);
      final margin = switch (style.declarations['margin-$side']) {
        final declared? => _pixels(declared, style.fontSize),
        null => _defaultMargin(link.localName, top: first) * style.fontSize,
      };
      widest = math.max(widest, margin);
      if (_closes(style, side)) {
        break;
      }
    }
    return widest / 16;
  }

  return BlockLayout(
    marginTop: room('top', firstIn, first: true),
    marginBottom: room('bottom', lastIn, first: false),
    hidden: [
      ...found.around,
      ?element,
    ].any((link) => styleOf(link).declarations['display'] == 'none'),
    sizeFactor:
        styleOf(element ?? found.around.lastOrNull ?? body).fontSize / 16,
    page: page,
  );
}

/// [element], then the element inside it that starts it — or ends it, unless [first] — then the
/// one inside that, as long as each is a block with no text before it, or after it.
Iterable<XmlElement> _edgeChain(
  XmlElement element, {
  required bool first,
}) sync* {
  XmlElement? link = element;
  while (link != null) {
    yield link;
    XmlElement? inner;
    for (final node in first ? link.children : link.children.reversed) {
      if (node is XmlText || node is XmlCDATA) {
        if ((node.value ?? '').trim().isNotEmpty) {
          break;
        }
      } else if (node is XmlElement) {
        if (_blockLevel.contains(node.localName)) {
          inner = node;
          break;
        }
        if (!_isEmpty(node)) {
          break;
        }
      }
    }
    link = inner;
  }
}

/// The margin an HTML widget gives [tag] of its own until a book sets one, at its top or else its
/// bottom, in em of the element's font size.
double _defaultMargin(String tag, {required bool top}) => switch (tag) {
  'p' || 'h3' || 'figure' || 'blockquote' || 'ul' || 'ol' => 1,
  'h1' => 0.67,
  'h2' => 0.83,
  'h4' => 1.33,
  'h5' => 1.67,
  'h6' => 2.33,
  'hr' => 0.5,
  'dd' => top ? 0 : 1,
  _ => 0,
};

/// A margin, as the stylesheets give it, in CSS pixels at [fontSize]; none for anything but em and
/// 0, and for a negative one.
double _pixels(String? margin, double fontSize) {
  if (margin == null || !margin.endsWith('em')) {
    return 0;
  }
  final value = double.tryParse(margin.substring(0, margin.length - 2));
  return value == null || value < 0 ? 0 : value * fontSize;
}

/// Whether a border or padding on [side] of an element styled [style] keeps the margins inside it
/// apart from those outside.
bool _closes(ElementStyle style, String side) =>
    _visibleBorder(style.declarations['border-$side']) ||
    _pixels(style.declarations['padding-$side'], style.fontSize) > 0;

/// Whether [style] frames its element: a border that shows, or a background with a colour.
bool _framed(ElementStyle style) =>
    [
      for (final side in const ['top', 'right', 'bottom', 'left'])
        style.declarations['border-$side'],
    ].any(_visibleBorder) ||
    switch (style.declarations['background-color']) {
      null || 'transparent' => false,
      // An `rgba()` whose alpha is 0 lets everything through.
      final color => !RegExp(r',\s*0\)$').hasMatch(color),
    };

/// Whether [border], a border's declaration, draws a line.
bool _visibleBorder(String? border) {
  if (border == null) {
    return false;
  }
  final words = border.split(_whiteSpace).toSet();
  return !words.contains('none') &&
      !words.contains('hidden') &&
      !(words.length == 1 && words.single == '0');
}

/// Whether [element]'s first line begins with its text: the first thing in it that shows is text,
/// not a picture or a block of its own.
bool _startsWithText(XmlElement element) =>
    _nodesStartWithText(element.children);

bool _nodesStartWithText(Iterable<XmlNode> nodes) {
  for (final node in nodes) {
    switch (node) {
      case XmlText() || XmlCDATA():
        if ((node.value ?? '').trim().isNotEmpty) {
          return true;
        }
      case XmlElement():
        if (_blockLevel.contains(node.localName) ||
            _pictures.contains(node.localName)) {
          return false;
        }
        if (!_isEmpty(node)) {
          return _startsWithText(node);
        }
    }
  }
  return false;
}

/// Whether [element] puts nothing on the page: no text, and no picture or rule.
bool _isEmpty(XmlElement element) =>
    !_pictures.contains(element.localName) &&
    !element.descendants.any(
      (node) => switch (node) {
        XmlText() || XmlCDATA() => (node.value ?? '').trim().isNotEmpty,
        XmlElement() => _pictures.contains(node.localName),
        _ => false,
      },
    );

/// The pages [node] marks, in order.
Iterable<String> _marksIn(XmlNode node) =>
    _marksAndText(node).map((step) => step.$1).nonNulls;

/// What [node] holds in reading order, as far as a page goes: each page mark's label, and each
/// stretch of text or picture that shows; a mark's own text is its label, not text on the page.
Iterable<(String?, bool)> _marksAndText(XmlNode node) sync* {
  switch (node) {
    case XmlText() || XmlCDATA():
      if ((node.value ?? '').trim().isNotEmpty) {
        yield (null, true);
      }
    case XmlElement():
      if (_pageMark(node) case final label?) {
        yield (label, false);
        return;
      }
      if (_pictures.contains(node.localName)) {
        yield (null, true);
      }
      for (final child in node.children) {
        yield* _marksAndText(child);
      }
  }
}

/// The page [element] marks — `epub:type="pagebreak"` or `role="doc-pagebreak"` — by its `title`,
/// else its text, else its `aria-label`; null for an element that marks none.
String? _pageMark(XmlElement element) {
  final types =
      (element.getAttribute('type', namespaceUri: _opsNamespace) ?? '').split(
        _whiteSpace,
      );
  if (!types.contains('pagebreak') &&
      element.getAttribute('role') != 'doc-pagebreak') {
    return null;
  }
  for (final label in [
    element.getAttribute('title'),
    element.innerText,
    element.getAttribute('aria-label'),
  ]) {
    final trimmed = label?.trim();
    if (trimmed != null && trimmed.isNotEmpty) {
      return trimmed;
    }
  }
  return null;
}

/// [element]'s text, its white space one space.
String _textOf(XmlElement element) => _collapsed(element.innerText);

/// Adds what [parent] holds to [chapter], each block inside the wrappers [around] it, outermost
/// first. A wrapper such as `<section>` is opened up into the blocks inside it, unless it stays one
/// block ([_Chapter.keepsWhole]); loose text and inline elements between blocks become a block of
/// their own; a block element that puts nothing on the page makes none.
void _addBlocks(XmlElement parent, List<XmlElement> around, _Chapter chapter) {
  final loose = <XmlNode>[];
  void addLoose() {
    final inside = [for (final node in loose) ..._anchorsIn(node)];
    if (loose.any(_shows)) {
      chapter.add(around, [...loose], inside, loose: true);
    } else {
      chapter.wait(inside, loose);
    }
    loose.clear();
  }

  for (final node in parent.children) {
    if (node is XmlElement &&
        _wrappers.contains(node.localName) &&
        !chapter.keepsWhole(node)) {
      addLoose();
      // The wrapper's own anchor lands on its first block.
      chapter.wait(_anchorsOf(node));
      _addBlocks(node, [...around, node], chapter);
    } else if (node is XmlElement &&
        (_blockElements.contains(node.localName) ||
            _wrappers.contains(node.localName))) {
      addLoose();
      if (_isEmpty(node)) {
        chapter.wait(_anchorsIn(node), [node]);
      } else {
        chapter.add(around, [node], _anchorsIn(node), loose: false);
      }
    } else {
      loose.add(node);
    }
  }
  addLoose();
}

/// The anchors [element] itself names: its `id`, and an `<a>`'s `name`.
Iterable<String> _anchorsOf(XmlElement element) => [
  ?element.getAttribute('id'),
  if (element.localName == 'a') ?element.getAttribute('name'),
];

/// The anchors in [node] and every element inside it.
Iterable<String> _anchorsIn(XmlNode node) => node is XmlElement
    ? [
        ..._anchorsOf(node),
        for (final element in node.descendantElements) ..._anchorsOf(element),
      ]
    : const [];

/// Where the book's table of contents is: the EPUB 3 navigation file, the manifest item whose
/// `properties` include `nav`, and the EPUB 2 NCX, the item the spine's `toc` names.
({String? nav, String? ncx}) _tocFilesIn(
  String packagePath,
  XmlDocument package,
) {
  final base = Uri(path: packagePath);
  final items = package.findAllElements('item', namespaceUri: '*').toList();
  String? pathOf(XmlElement? item) => switch (item?.getAttribute('href')) {
    final href? => Uri.decodeComponent(base.resolve(href).path),
    null => null,
  };
  final nav = items
      .where(
        (item) => (item.getAttribute('properties') ?? '')
            .split(_whiteSpace)
            .contains('nav'),
      )
      .firstOrNull;
  final tocId = package
      .findAllElements('spine', namespaceUri: '*')
      .firstOrNull
      ?.getAttribute('toc');
  final ncx = items
      .where((item) => tocId != null && item.getAttribute('id') == tocId)
      .firstOrNull;
  return (nav: pathOf(nav), ncx: pathOf(ncx));
}

/// The entries of an EPUB 3 navigation file's `<nav epub:type="toc">`: each `<li>` an `<a>` that
/// goes somewhere or a `<span>` heading that doesn't, with its own `<ol>` beneath.
List<TocEntry> _navEntries(XmlDocument nav, Uri base) {
  final toc = nav
      .findAllElements('nav', namespaceUri: '*')
      .where(
        (element) =>
            (element.getAttribute('type', namespaceUri: _opsNamespace) ?? '')
                .split(_whiteSpace)
                .contains('toc'),
      )
      .firstOrNull;
  final list = toc == null ? null : _child(toc, 'ol');
  return list == null ? const [] : _navList(list, base);
}

List<TocEntry> _navList(XmlElement list, Uri base) => [
  for (final item in list.childElements.where((e) => e.localName == 'li'))
    ?_navItem(item, base),
];

TocEntry? _navItem(XmlElement item, Uri base) {
  final label = _child(item, 'a') ?? _child(item, 'span');
  final title = _collapsed(label?.innerText ?? '');
  final below = _child(item, 'ol');
  final children = below == null ? const <TocEntry>[] : _navList(below, base);
  if (title.isEmpty && children.isEmpty) {
    return null;
  }
  final (file, anchor) = _target(
    label?.localName == 'a' ? label?.getAttribute('href') : null,
    base,
  );
  return TocEntry(title: title, file: file, anchor: anchor, children: children);
}

/// The entries of an EPUB 2 NCX: its `navMap`'s `navPoint`s, each with its label, the place its
/// `content` goes to and the `navPoint`s within it.
List<TocEntry> _ncxEntries(XmlDocument ncx, Uri base) {
  final map = ncx.findAllElements('navMap', namespaceUri: '*').firstOrNull;
  return map == null ? const [] : _ncxPoints(map, base);
}

List<TocEntry> _ncxPoints(XmlElement parent, Uri base) => [
  for (final point in parent.childElements.where(
    (e) => e.localName == 'navPoint',
  ))
    ?_ncxPoint(point, base),
];

TocEntry? _ncxPoint(XmlElement point, Uri base) {
  final label = _child(point, 'navLabel');
  final title = _collapsed(
    (label == null ? null : _child(label, 'text'))?.innerText ?? '',
  );
  final children = _ncxPoints(point, base);
  if (title.isEmpty && children.isEmpty) {
    return null;
  }
  final (file, anchor) = _target(
    _child(point, 'content')?.getAttribute('src'),
    base,
  );
  return TocEntry(title: title, file: file, anchor: anchor, children: children);
}

/// The first child element of [parent] called [name], in any namespace.
XmlElement? _child(XmlElement parent, String name) =>
    parent.childElements.where((e) => e.localName == name).firstOrNull;

/// Where [link], written in the file at [base], goes in the book: an archive path and an anchor
/// in it. Nowhere for no link, or a link out of the book.
(String?, String?) _target(String? link, Uri base) {
  if (link == null || link.trim().isEmpty) {
    return (null, null);
  }
  final Uri target;
  try {
    target = base.resolve(link.trim());
  } on FormatException {
    return (null, null);
  }
  if (target.hasScheme || target.hasAuthority) {
    return (null, null);
  }
  final anchor = target.fragment.isEmpty
      ? null
      : Uri.decodeComponent(target.fragment);
  return (Uri.decodeComponent(target.path), anchor);
}

/// [text] with its white space one space, and none at either end.
String _collapsed(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// The namespace of EPUB's own attributes, such as `epub:type`.
const _opsNamespace = 'http://www.idpf.org/2007/ops';

/// Whether [node] puts anything on the page: not HTML's white space, a comment, or an empty
/// element such as the page marker `<a id="page12"/>`.
bool _shows(XmlNode node) => switch (node) {
  XmlText() => node.value.replaceAll(_whiteSpace, '').isNotEmpty,
  XmlElement() => node.children.isNotEmpty || node.localName == 'img',
  XmlCDATA() => true,
  _ => false,
};

/// HTML's white space; a no-break space is text.
final _whiteSpace = RegExp(r'[ \t\n\r\f]');

/// Elements that only group blocks, opened up into the blocks inside them.
const _wrappers = {
  'article',
  'aside',
  'div',
  'footer',
  'header',
  'main',
  'nav',
  'section',
};

/// Elements that are one block each.
const _blockElements = {
  'address',
  'blockquote',
  'center',
  'details',
  'dl',
  'figure',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'hgroup',
  'hr',
  'ol',
  'p',
  'pre',
  'table',
  'ul',
};

/// What a box may hold and still stay one block: about a screen of text on a phone, so no block
/// gets longer than a reader takes in at once.
const _wholeBoxText = 3000;

/// The attribute a split chapter's elements carry their book's styles in.
const _styleAttribute = 'data-book-style';

/// The properties an element passes on to the elements inside it.
const _passedOn = {
  'color',
  'direction',
  'font-family',
  'font-size',
  'font-style',
  'font-weight',
  'line-height',
  'text-align',
  'white-space',
};

/// The properties that lie beside the text, which a wrapper keeps around each of its blocks.
const _besideText = {
  'margin-left',
  'margin-right',
  'padding-left',
  'padding-right',
  'width',
  'max-width',
  'min-width',
};

/// The elements that show something without text.
const _pictures = {'img', 'svg', 'image', 'hr', 'video', 'math', 'object'};

/// The elements that lay their content out as a block of its own.
final _blockLevel = {
  ..._wrappers,
  ..._blockElements,
  'li',
  'dd',
  'dt',
  'figcaption',
  'caption',
  'td',
  'th',
};

/// HTML's elements that never hold content: `<br></br>` would be read as two line breaks.
const _voidElements = {
  'area',
  'base',
  'br',
  'col',
  'embed',
  'hr',
  'img',
  'input',
  'link',
  'meta',
  'source',
  'track',
  'wbr',
};

Uint8List? _bytesAt(Archive archive, String path) {
  final entry = archive.find(path);
  if (entry == null || !entry.isFile) {
    return null;
  }
  // Into a stream of its own: decompressing in place keeps the bytes in the archive for as long
  // as the book is open, every photo of a cookbook included.
  final output = OutputMemoryStream();
  entry.decompress(output);
  return output.getBytes();
}

XmlDocument _xmlAt(Archive archive, String path) {
  final bytes =
      _bytesAt(archive, path) ??
      (throw FormatException('The book has no $path.'));
  return XmlDocument.parse(utf8.decode(bytes, allowMalformed: true));
}

/// Where the package file is, as `META-INF/container.xml` names it.
String _packagePath(XmlDocument container) {
  final rootfiles = container.findAllElements('rootfile', namespaceUri: '*');
  final path = rootfiles.isEmpty
      ? null
      : rootfiles.first.getAttribute('full-path');
  if (path == null || path.isEmpty) {
    throw const FormatException('The container names no package file.');
  }
  return path;
}

/// The archive paths of the spine's chapters, in order, and the side of a spread each that
/// declares one lies on, by its index among them; those it marks `linear="no"` stand outside the
/// reading order and are left out.
({List<String> chapters, Map<int, SpreadSide> sides}) _readingOrder(
  String packagePath,
  XmlDocument package,
) {
  final hrefs = {
    for (final item in package.findAllElements('item', namespaceUri: '*'))
      ?item.getAttribute('id'): item.getAttribute('href'),
  };
  final base = Uri(path: packagePath);
  final chapters = <String>[];
  final sides = <int, SpreadSide>{};
  for (final itemref in package.findAllElements('itemref', namespaceUri: '*')) {
    if (itemref.getAttribute('linear') == 'no') {
      continue;
    }
    if (hrefs[itemref.getAttribute('idref')] case final href?) {
      if (_sideOf(itemref) case final side?) {
        sides[chapters.length] = side;
      }
      chapters.add(Uri.decodeComponent(base.resolve(href).path));
    }
  }
  if (chapters.isEmpty) {
    throw const FormatException('The package file names no chapters.');
  }
  return (chapters: chapters, sides: sides);
}

/// The side of a spread [itemref] declares its page lies on: EPUB 3.0's `page-spread-left` and
/// `page-spread-right`, or the `rendition:` names of later versions; a page that asks to stand
/// alone, centred or outside any spread, lies in the middle.
SpreadSide? _sideOf(XmlElement itemref) {
  final properties = (itemref.getAttribute('properties') ?? '')
      .split(_whiteSpace)
      .toSet();
  bool declares(String side) =>
      properties.contains('page-spread-$side') ||
      properties.contains('rendition:page-spread-$side');
  if (declares('center') || properties.contains('rendition:spread-none')) {
    return SpreadSide.center;
  }
  if (declares('left')) {
    return SpreadSide.left;
  }
  if (declares('right')) {
    return SpreadSide.right;
  }
  return null;
}

/// Whether the package file asks for every page alone: `rendition:spread` none.
bool _singlePagesOnly(XmlDocument package) => package
    .findAllElements('meta', namespaceUri: '*')
    .any(
      (meta) =>
          meta.getAttribute('property') == 'rendition:spread' &&
          meta.innerText.trim() == 'none',
    );

/// Whether the spine runs the pages right to left: `page-progression-direction="rtl"`.
bool _isRightToLeft(XmlDocument package) => package
    .findAllElements('spine', namespaceUri: '*')
    .any(
      (spine) =>
          spine.getAttribute('page-progression-direction')?.trim() == 'rtl',
    );

/// Whether the package file declares the book `pre-paginated`, the EPUB term for fixed pages.
bool _isFixedLayout(XmlDocument package) => package
    .findAllElements('meta', namespaceUri: '*')
    .any(
      (meta) =>
          meta.getAttribute('property') == 'rendition:layout' &&
          meta.innerText.trim() == 'pre-paginated',
    );
