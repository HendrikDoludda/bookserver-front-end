import 'dart:async';

import 'package:pdfrx/pdfrx.dart';

/// A document of [FakePdfPage]s, for a viewer without PDFium: its pages have text, and draw blank.
class FakePdfDocument implements PdfDocument {
  FakePdfDocument(List<FakePdfPage> pages) {
    for (final (index, page) in pages.indexed) {
      page
        ..document = this
        ..pageNumber = index + 1;
    }
    this.pages = pages;
  }

  @override
  late final List<PdfPage> pages;

  @override
  String get sourceName => 'fake';

  @override
  PdfPermissions? get permissions => null;

  @override
  bool get isEncrypted => false;

  @override
  Stream<PdfDocumentEvent> get events => const Stream.empty();

  @override
  Future<List<PdfOutlineNode>> loadOutline() async => const [];

  @override
  bool isIdenticalDocumentHandle(Object? other) => identical(this, other);

  @override
  Future<void> loadPagesProgressively<T>({
    PdfPageLoadingCallback<T>? onPageLoadProgress,
    T? data,
    int? startPageNumber,
    Duration loadUnitDuration = const Duration(milliseconds: 250),
  }) async {}

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A page of [width] × [height] points as it is shown, turned by [rotation], with [lines] of text:
/// each character 10 points wide and 20 high, the lines 40 apart, the first at 100 from the left
/// and the top of the page before it was turned.
class FakePdfPage implements PdfPage {
  FakePdfPage({
    this.width = 600,
    this.height = 800,
    this.rotation = PdfPageRotation.none,
    this.lines = const [],
  });

  final List<String> lines;

  @override
  final double width;

  @override
  final double height;

  @override
  final PdfPageRotation rotation;

  @override
  late final PdfDocument document;

  @override
  late final int pageNumber;

  @override
  bool get isLoaded => true;

  @override
  Future<PdfPageRawText?> loadText() async {
    final unturned = rotation.index.isOdd ? width : height;
    final text = StringBuffer();
    final rects = <PdfRect>[];
    for (final (line, characters) in lines.indexed) {
      final top = unturned - 100 - line * 40;
      final shown = line == lines.length - 1 ? characters : '$characters\n';
      for (var at = 0; at < shown.length; at++) {
        final left = 100.0 + at * 10;
        rects.add(PdfRect(left, top, left + 10, top - 20));
      }
      text.write(shown);
    }
    return PdfPageRawText(text.toString(), rects);
  }

  @override
  Future<List<PdfLink>> loadLinks({
    bool compact = false,
    bool enableAutoLinkDetection = true,
  }) async => const [];

  @override
  PdfPageRenderCancellationToken createCancellationToken() => _Token();

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      invocation.memberName == #render
      ? Future<PdfImage?>.value()
      : super.noSuchMethod(invocation);
}

class _Token implements PdfPageRenderCancellationToken {
  @override
  bool isCanceled = false;

  @override
  Future<void> cancel() async => isCanceled = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
