import 'package:bookserver/ui/reports/markdown_blocks.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String html(String text) => markdownBlocks(text).join('|');

  test('each block is its own', () {
    expect(markdownBlocks('# Trip\n\nSome *text*.\n\n- a\n- b'), [
      '<h1>Trip</h1>',
      '<p>Some <em>text</em>.</p>',
      '<ul>\n<li>a</li>\n<li>b</li>\n</ul>',
    ]);
    expect(markdownBlocks(''), isEmpty);
    expect(markdownBlocks('\n\n'), isEmpty);
  });

  test('tables, code, struck text and check lists come out', () {
    expect(html('|a|b|\n|-|-|\n|1|2|'), contains('<td>1</td>'));
    expect(html('```\nx < y\n```'), contains('x &lt; y'));
    expect(html('~~old~~'), contains('<del>old</del>'));
    expect(
      html('- [x] done\n- [ ] open'),
      allOf(contains('☑ done'), contains('☐ open'), isNot(contains('<input'))),
    );
  });

  test('HTML in a report stays text, wherever it is', () {
    const tag = '<img src="https://evil.example.com/x.png">';
    for (final text in [
      tag,
      'in $tag a line',
      '<div style="background:url(https://evil.example.com/x)">\n$tag\n</div>',
      '- $tag\n  - $tag',
      '> $tag',
      '|a|\n|-|\n|$tag|',
      '# $tag',
      '[$tag](https://example.com)',
      '<script>alert(1)</script>',
      '<!-- $tag -->',
      '`$tag`',
      '    $tag',
    ]) {
      expect(
        html(text),
        isNot(matches(RegExp('<(img|div|script|!--)'))),
        reason: text,
      );
    }
    expect(html('a <b>c</b>'), '<p>a &lt;b&gt;c&lt;/b&gt;</p>');
  });

  test('of a picture only its description is left', () {
    for (final text in [
      '![a <b> view](https://evil.example.com/x.png)',
      '![a <b> view][x]\n\n[x]: https://evil.example.com/x.png',
      '[![a <b> view](https://evil.example.com/x.png)](https://example.com)',
    ]) {
      expect(html(text), isNot(contains('evil.example.com')), reason: text);
      expect(html(text), contains('a &lt;b&gt; view'), reason: text);
    }
  });
}
