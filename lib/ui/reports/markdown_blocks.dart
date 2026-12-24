import 'package:markdown/markdown.dart';

/// [text], Markdown as GitHub writes it, as the HTML of its blocks: paragraphs, headings, lists
/// and so on, one each. HTML in it stays text, and of a picture only its description is left:
/// loading one would tell the server it lies on that the report was opened.
List<String> markdownBlocks(String text) {
  final document = Document(
    // The package's own sets let HTML through.
    withDefaultBlockSyntaxes: false,
    extensionSet: ExtensionSet(
      const [
        FencedCodeBlockSyntax(),
        TableSyntax(),
        EmptyBlockSyntax(),
        SetextHeaderSyntax(),
        HeaderSyntax(),
        CodeBlockSyntax(),
        BlockquoteSyntax(),
        HorizontalRuleSyntax(),
        UnorderedListWithCheckboxSyntax(),
        OrderedListWithCheckboxSyntax(),
        LinkReferenceDefinitionSyntax(),
        ParagraphSyntax(),
      ],
      [StrikethroughSyntax(), AutolinkExtensionSyntax()],
    ),
  );
  return [
    for (final node in document.parse(text)) renderToHtml([_shown(node)]),
  ];
}

Node _shown(Node node) {
  if (node is! Element) {
    return node;
  }
  switch (node.tag) {
    case 'img':
      return Text(node.attributes['alt'] ?? '');
    case 'input':
      return Text(node.attributes['checked'] == 'true' ? '☑ ' : '☐ ');
  }
  final children = node.children;
  return children == null
      ? node
      : (Element(node.tag, [for (final child in children) _shown(child)])
          ..attributes.addAll(node.attributes));
}
