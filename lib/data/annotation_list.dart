import 'dart:ui' show Rect;

import 'package:bookserver/data/annotations_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:flutter/foundation.dart';

/// What the signed-in user marked in the PDF [bookId]: none until it has loaded. A change shows
/// once the server has it; a refused one throws and leaves the list as it was.
class AnnotationList extends ValueNotifier<List<BookAnnotation>> {
  AnnotationList({required this.session, required this.bookId})
    : super(const []);

  final SessionController session;
  final int bookId;
  var _disposed = false;

  /// Asks the server for them; whether it had an answer.
  Future<bool> load() async {
    try {
      final loaded = await session.authorized(
        (api, sessionToken) =>
            AnnotationsApi(api).annotationsOf(bookId, sessionToken),
      );
      // One added while they loaded may be in the answer as well.
      final ids = {for (final annotation in loaded) annotation.id};
      _show([
        ...loaded,
        for (final added in value)
          if (!ids.contains(added.id)) added,
      ]);
      return true;
    } on Exception {
      return false;
    }
  }

  Future<void> add({
    required int page,
    required List<Rect> rects,
    String? comment,
  }) async {
    final added = await session.authorized(
      (api, sessionToken) => AnnotationsApi(
        api,
      ).add(sessionToken, bookId, page: page, rects: rects, comment: comment),
    );
    _show([...value, added]);
  }

  Future<void> setComment(BookAnnotation annotation, String? comment) async {
    final changed = await session.authorized(
      (api, sessionToken) =>
          AnnotationsApi(api).setComment(sessionToken, annotation.id, comment),
    );
    _show([
      for (final shown in value) shown.id == changed.id ? changed : shown,
    ]);
  }

  Future<void> remove(BookAnnotation annotation) async {
    await session.authorized(
      (api, sessionToken) =>
          AnnotationsApi(api).remove(sessionToken, annotation.id),
    );
    _show([
      for (final shown in value)
        if (shown.id != annotation.id) shown,
    ]);
  }

  /// Shows [annotations], unless the reader has closed meanwhile.
  void _show(List<BookAnnotation> annotations) {
    if (!_disposed) {
      value = annotations;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
