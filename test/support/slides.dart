/// A presentation's parts as the server answers them.
library;

const _look = {'size': 20.0, 'color': 0xFF000000};

/// A paragraph that says [text], or the pieces [spans].
Map<String, Object?> paragraph(
  String text, {
  int level = 0,
  String? bullet,
  bool numbered = false,
  double size = 20,
  int color = 0xFF000000,
  List<Map<String, Object?>>? spans,
}) => {
  'level': level,
  'align': 'left',
  'margin': 27.0 * level,
  'indent': bullet == null ? 0 : -18.0,
  'before': 0.0,
  'line': 1.0,
  'bullet': bullet,
  'numbered': numbered,
  'look': {'size': size, 'color': color},
  'spans':
      spans ??
      [
        if (text.isNotEmpty)
          {
            'type': 'text',
            'text': text,
            'bold': false,
            'italic': false,
            'size': size,
            'color': color,
          },
      ],
};

Map<String, Object?> textBox(
  int? number,
  List<Map<String, Object?>> paragraphs, {
  String anchor = 'top',
}) => {
  'number': number,
  'anchor': anchor,
  'insets': [7.2, 3.6, 7.2, 3.6],
  'wraps': true,
  'paragraphs': paragraphs,
};

/// A shape at [at]: left, top, width and height.
Map<String, Object?> shape(
  List<double> at, {
  String form = 'rectangle',
  double rotation = 0,
  int? fill,
  Map<String, Object?>? line,
  int? picture,
  Map<String, Object?>? text,
  Map<String, Object?>? table,
  String? placeholder,
}) => {
  'frame': {
    'x': at[0],
    'y': at[1],
    'width': at[2],
    'height': at[3],
    'rotation': rotation,
  },
  'form': form,
  'fill': fill,
  'line': line,
  'picture': picture,
  'cropped': false,
  'text': text,
  'table': table,
  'placeholder': placeholder,
};

Map<String, Object?> slide(
  List<Map<String, Object?>> shapes, {
  bool hidden = false,
  Map<String, Object?>? notes,
  int background = 0xFFFFFFFF,
}) => {
  'backdrop': 0,
  'hidden': hidden,
  'background': background,
  'background_picture': null,
  'shapes': shapes,
  'notes': notes,
};

/// The texts of [slide] that are edited, by their numbers.
Map<int, Map<String, Object?>> textsOf(Map<String, Object?> slide) => {
  for (final text in [
    for (final shape in (slide['shapes']! as List).cast<Map>()) ...[
      shape['text'],
      if (shape['table'] case {'cells': final List<Object?> cells})
        for (final cell in cells.cast<Map>()) cell['text'],
    ],
    slide['notes'],
  ])
    if (text case {'number': final int number})
      number: text as Map<String, Object?>,
};

/// Makes [text] say [paragraphs], as an app sends them, the way the server then reads the file.
void rewriteText(Map<String, Object?> text, List<Object?> paragraphs) {
  var kept = 0;
  text['paragraphs'] = [
    for (final sent in paragraphs.cast<Map<String, Object?>>())
      paragraph(
        '',
        level: sent['level']! as int,
        spans: [
          for (final span in (sent['spans']! as List).cast<Map>())
            {
              ...span.cast<String, Object?>(),
              ..._look,
              if (span['type'] == 'kept') ...{
                'kept': kept++,
                'kind': 'field',
                'text': '7',
              },
            },
        ],
      ),
  ];
}
