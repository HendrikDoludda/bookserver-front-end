import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/ui/checkpoint_list.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// Checkpoint [id] of book 7, at page [at].
  Checkpoint checkpoint(int id, {int at = 0, int? parent}) => (
    id: id,
    bookId: 7,
    position: at,
    total: null,
    name: 'Checkpoint $id',
    description: null,
    parentId: parent,
  );

  /// The ids of [entries], a sub-arc's negative.
  List<int> shape(List<StoryEntry> entries) => [
    for (final (:checkpoint, :sub) in entries)
      sub ? -checkpoint.id : checkpoint.id,
  ];

  test('each arc is followed by its sub-arcs, in the order the server lists both, also a sub-arc that '
      'starts before its arc', () {
    // As the server lists them: by place.
    final listed = [
      checkpoint(5, at: 0, parent: 2),
      checkpoint(1, at: 1),
      checkpoint(2, at: 2),
      checkpoint(3, at: 3, parent: 1),
      checkpoint(4, at: 4, parent: 2),
      checkpoint(6, at: 5, parent: 1),
      checkpoint(7, at: 6),
    ];

    expect(shape(storyOrder(listed)), [1, -3, -6, 2, -5, -4, 7]);
  });

  test("a sub-arc whose arc isn't listed, or is a sub-arc itself, counts as an arc where it is listed", () {
    final listed = [
      checkpoint(1, at: 0),
      checkpoint(2, at: 1, parent: 9),
      checkpoint(3, at: 2, parent: 1),
      checkpoint(4, at: 3, parent: 3),
    ];

    expect(shape(storyOrder(listed)), [1, -3, 2, 4]);
  });

  test('no checkpoints make no story', () {
    expect(storyOrder(const []), isEmpty);
  });
}
