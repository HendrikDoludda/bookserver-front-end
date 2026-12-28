import 'package:bookserver/data/word_document.dart';

/// Places of a table that form a rectangle, the last row and column included.
typedef TableRange = ({int top, int left, int bottom, int right});

/// A cell and where its upper left corner is.
typedef PlacedCell = ({WordCell cell, int row, int column});

/// The changes to a table's shape. Each answers the table as it is then, or null where it isn't
/// possible: where it would cut through a merged cell, or make the table too large.
extension WordTableEdits on WordTable {
  /// Word's limit, and the server's: a larger table is only shown.
  static const _mostColumns = 63;
  static const _mostCells = 2000;

  /// The cell at each place, by row and column.
  List<List<PlacedCell>> get places {
    final found = [
      for (final _ in rows) List<PlacedCell?>.filled(columns.length, null),
    ];
    for (final (row, WordRow(:cells)) in rows.indexed) {
      for (final cell in cells) {
        final column = found[row].indexOf(null);
        for (final covered in found.skip(row).take(cell.rows)) {
          covered.fillRange(column, column + cell.columns, (
            cell: cell,
            row: row,
            column: column,
          ));
        }
      }
    }
    return [
      for (final row in found) [for (final place in row) place!],
    ];
  }

  /// Every cell once, in reading order.
  List<PlacedCell> get placed => [
    for (final (row, places) in places.indexed)
      for (final (column, place) in places.indexed)
        if (place.row == row && place.column == column) place,
  ];

  /// The cell [number] in its place; null once it is gone.
  PlacedCell? placeOf(int number) =>
      placed.where((place) => place.cell.number == number).firstOrNull;

  /// The smallest rectangle that holds [one] and [other] and cuts through no cell.
  TableRange rangeOf(PlacedCell one, PlacedCell other) {
    var range = (
      top: one.row < other.row ? one.row : other.row,
      left: one.column < other.column ? one.column : other.column,
      bottom: one.row > other.row ? one.row : other.row,
      right: one.column > other.column ? one.column : other.column,
    );
    final placed = this.placed;
    while (true) {
      final before = range;
      for (final (:cell, :row, :column) in placed) {
        final (bottom, right) = (
          row + cell.rows - 1,
          column + cell.columns - 1,
        );
        if (row <= range.bottom &&
            bottom >= range.top &&
            column <= range.right &&
            right >= range.left) {
          range = (
            top: row < range.top ? row : range.top,
            left: column < range.left ? column : range.left,
            bottom: bottom > range.bottom ? bottom : range.bottom,
            right: right > range.right ? right : range.right,
          );
        }
      }
      if (range == before) {
        return range;
      }
    }
  }

  List<PlacedCell> cellsIn(TableRange range) => [
    for (final place in placed)
      if (place.row >= range.top &&
          place.row <= range.bottom &&
          place.column >= range.left &&
          place.column <= range.right)
        place,
  ];

  WordTable _with({List<int>? columns, required List<WordRow> rows}) =>
      WordTable(number: number, columns: columns ?? this.columns, rows: rows);

  /// It with [change] made to its cells; those it answers null for go.
  WordTable _mapped(WordCell? Function(WordCell cell) change) => _with(
    rows: [
      for (final row in rows)
        WordRow(
          number: row.number,
          cells: [for (final cell in row.cells) ?change(cell)],
        ),
    ],
  );

  WordTable withCell(WordCell changed) =>
      _mapped((cell) => cell.number == changed.number ? changed : cell);

  WordTable filled(TableRange range, int? fill) {
    final within = {for (final place in cellsIn(range)) place.cell.number};
    return _mapped(
      (cell) => within.contains(cell.number) ? cell.withFill(fill) : cell,
    );
  }

  /// With a row before the row [at], or after the last, with cells as wide and coloured as those
  /// of the row [like].
  WordTable? withRow(int at, {required int like}) {
    final places = this.places;
    final cuts =
        at > 0 && at < rows.length && places[at].any((place) => place.row < at);
    final cells = <WordCell>[];
    for (var column = 0; column < columns.length;) {
      final cell = places[like][column].cell;
      cells.add(_emptyLike(cell).copyWith(columns: cell.columns));
      column += cell.columns;
    }
    return cuts || _count + cells.length > _mostCells
        ? null
        : _with(
            rows: [...rows]
              ..insert(at, WordRow(number: newNumber(), cells: cells)),
          );
  }

  /// With a column before the column [at], or after the last, with cells as high and coloured as
  /// those of the column [like]. The table stays as wide as it was.
  WordTable? withColumn(int at, {required int like}) {
    final places = this.places;
    final cuts =
        at > 0 &&
        at < columns.length &&
        places.any((row) => row[at].column < at);
    if (cuts ||
        columns.length == _mostColumns ||
        _count + rows.length > _mostCells) {
      return null;
    }
    final widths = [...columns]..insert(at, columns[like]);
    final sum = columns.fold<int>(0, _sum);
    final wide = sum + columns[like];
    for (final (column, width) in [...widths].indexed) {
      final scaled = width * sum ~/ wide;
      widths[column] = scaled < 1 ? 1 : scaled;
    }
    // What the rounding left over.
    final rest = sum - widths.fold<int>(0, _sum);
    widths[at] = widths[at] + rest < 1 ? 1 : widths[at] + rest;
    final changed = [
      for (final row in rows) [...row.cells],
    ];
    for (var row = 0; row < rows.length;) {
      final cell = places[row][like].cell;
      final before = _beginning(places[row], row, before: at);
      changed[row].insert(before, _emptyLike(cell).copyWith(rows: cell.rows));
      row += cell.rows;
    }
    return _with(
      columns: widths,
      rows: [
        for (final (index, row) in rows.indexed)
          WordRow(number: row.number, cells: changed[index]),
      ],
    );
  }

  WordTable? withoutRows(TableRange range) {
    final gone = range.bottom - range.top + 1;
    final cuts = placed.any(
      (place) => _isCut(place.row, place.cell.rows, range.top, range.bottom),
    );
    return cuts || gone == rows.length
        ? null
        : _with(rows: [...rows]..removeRange(range.top, range.bottom + 1));
  }

  WordTable? withoutColumns(TableRange range) {
    final gone = range.right - range.left + 1;
    final cuts = placed.any(
      (place) =>
          _isCut(place.column, place.cell.columns, range.left, range.right),
    );
    if (cuts || gone == columns.length) {
      return null;
    }
    final within = {
      for (final place in placed)
        if (place.column >= range.left && place.column <= range.right)
          place.cell.number,
    };
    return _with(
      columns: [...columns]..removeRange(range.left, range.right + 1),
      rows: _mapped((cell) => within.contains(cell.number) ? null : cell).rows,
    );
  }

  /// With the cells in [range] as one, their texts one under the other as in Word.
  WordTable? merged(TableRange range) {
    final within = cellsIn(range);
    if (within.length < 2) {
      return null;
    }
    final first = within.first.cell;
    final texts = [
      for (final place in within)
        for (final block in place.cell.blocks)
          if (block is! WordParagraph || block.spans.isNotEmpty) block,
    ];
    final gone = {for (final place in within.skip(1)) place.cell.number};
    return _mapped(
      (cell) => cell.number == first.number
          ? first.copyWith(
              columns: range.right - range.left + 1,
              rows: range.bottom - range.top + 1,
              blocks: cellBlocks(
                texts.isEmpty ? first.blocks.take(1).toList() : texts,
              ),
            )
          : gone.contains(cell.number)
          ? null
          : cell,
    );
  }

  /// With the merged cell at [place] as single ones, its text in the first.
  WordTable? split(PlacedCell place) {
    final places = this.places;
    final (:cell, :row, :column) = place;
    if (cell.rows == 1 && cell.columns == 1) {
      return null;
    }
    final changed = [
      for (final row in rows) [...row.cells],
    ];
    for (var below = row; below < row + cell.rows; below++) {
      final at = _beginning(places[below], below, before: column);
      final isFirst = below == row;
      changed[below].replaceRange(at, isFirst ? at + 1 : at, [
        for (var across = 0; across < cell.columns; across++)
          isFirst && across == 0
              ? cell.copyWith(columns: 1, rows: 1)
              : _emptyLike(cell),
      ]);
    }
    return _with(
      rows: [
        for (final (index, row) in rows.indexed)
          WordRow(number: row.number, cells: changed[index]),
      ],
    );
  }

  /// As the server counts them: once for each row a cell is in.
  int get _count => cells.fold(0, (sum, cell) => sum + cell.rows);

  static int _sum(int one, int other) => one + other;

  /// Whether [first] to [last] hold a part of the [length] places from [start] on, but not all.
  static bool _isCut(int start, int length, int first, int last) {
    final end = start + length - 1;
    final touches = start <= last && end >= first;
    return touches && (start < first || end > last);
  }

  /// How many cells begin in [row], whose [places] these are, left of the column [before].
  static int _beginning(
    List<PlacedCell> places,
    int row, {
    required int before,
  }) => {
    for (final place in places.take(before))
      if (place.row == row) place.column,
  }.length;

  /// An empty cell that looks like [cell] and goes on in the style of its text.
  static WordCell _emptyLike(WordCell cell) {
    final last = cell.blocks.whereType<WordParagraph>().lastOrNull;
    return WordCell(
      number: newNumber(),
      fill: cell.fill,
      blocks: [
        WordParagraph(
          heading: last?.heading,
          style: last?.style,
          align: last?.align,
        ),
      ],
    );
  }
}

/// [blocks] as a cell can hold them: Word takes one for damaged that doesn't end with a paragraph.
List<WordBlock> cellBlocks(List<WordBlock> blocks) => [
  ...blocks,
  if (blocks.lastOrNull is! WordParagraph) const WordParagraph(),
];

/// An empty table over a text [wide] twentieths of a point.
WordTable newTable({
  required int rows,
  required int columns,
  required int wide,
}) => WordTable(
  number: newNumber(),
  columns: List.filled(columns, wide ~/ columns),
  rows: [
    for (var row = 0; row < rows; row++)
      WordRow(
        number: newNumber(),
        cells: [
          for (var column = 0; column < columns; column++)
            WordCell(number: newNumber(), blocks: const [WordParagraph()]),
        ],
      ),
  ],
);
