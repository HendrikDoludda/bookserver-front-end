import 'dart:ui' show Rect;

import 'package:bookserver/data/api_client.dart';

/// What the signed-in user marked in a PDF: the places [rects] on [page], counted from 0, each from
/// 0 to 1 of the page as it is shown, from its top left; with a [comment], or a plain highlight.
typedef BookAnnotation = ({
  int id,
  int page,
  List<Rect> rects,
  String? comment,
});

/// An annotation as the server sends one; a [FormatException] for anything else.
BookAnnotation annotationFrom(Object? json) => switch (json) {
  {
    'id': int id,
    'page': int page,
    'rects': List<Object?> rects,
    'comment': String? comment,
  } =>
    (
      id: id,
      page: page,
      rects: [for (final rect in rects) _rectFrom(rect)],
      comment: comment,
    ),
  _ => throw const FormatException('Not an annotation.'),
};

Rect _rectFrom(Object? json) => switch (json) {
  [num left, num top, num right, num bottom] => Rect.fromLTRB(
    left.toDouble(),
    top.toDouble(),
    right.toDouble(),
    bottom.toDouble(),
  ),
  _ => throw const FormatException('Not a place on a page.'),
};

/// The calls about what the signed-in user marked in PDFs.
class AnnotationsApi {
  const AnnotationsApi(this._client);

  final ApiClient _client;

  /// What the user marked in the book [bookId], by page.
  Future<List<BookAnnotation>> annotationsOf(
    int bookId,
    String sessionToken,
  ) async => switch (await _client.getJson(
    '/api/v1/books/$bookId/annotations',
    bearer: sessionToken,
  )) {
    final List<Object?> annotations => [
      for (final annotation in annotations) annotationFrom(annotation),
    ],
    _ => throw const FormatException('Not a list of annotations.'),
  };

  /// Marks [rects] on [page] of the book [bookId], with [comment] or none, and answers it. Refused
  /// with `invalid_annotation` or `annotation_too_long`.
  Future<BookAnnotation> add(
    String sessionToken,
    int bookId, {
    required int page,
    required List<Rect> rects,
    String? comment,
  }) async => annotationFrom(
    await _client.postJson(
      '/api/v1/books/$bookId/annotations',
      body: {
        'page': page,
        'rects': [
          for (final rect in rects)
            [rect.left, rect.top, rect.right, rect.bottom],
        ],
        'comment': ?comment,
      },
      bearer: sessionToken,
    ),
  );

  /// Gives the annotation [id] the [comment], null for none, and answers it. Refused with
  /// `annotation_too_long`.
  Future<BookAnnotation> setComment(
    String sessionToken,
    int id,
    String? comment,
  ) async => annotationFrom(
    await _client.patchJson(
      '/api/v1/annotations/$id',
      body: {'comment': comment},
      bearer: sessionToken,
    ),
  );

  Future<void> remove(String sessionToken, int id) async {
    await _client.deleteJson('/api/v1/annotations/$id', bearer: sessionToken);
  }
}
