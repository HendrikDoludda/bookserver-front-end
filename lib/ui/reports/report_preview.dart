import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/open_link.dart';
import 'package:bookserver/ui/reports/markdown_blocks.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:material_ui/material_ui.dart';

/// A report's [text] as its Markdown means it. A link to a web page or a mail address opens
/// outside the app; any other does nothing.
class ReportPreview extends StatefulWidget {
  const ReportPreview({
    super.key,
    required this.text,
    this.openLink = openExternally,
  });

  final String text;
  final OpenLink openLink;

  @override
  State<ReportPreview> createState() => _ReportPreviewState();
}

class _ReportPreviewState extends State<ReportPreview> {
  late var _blocks = markdownBlocks(widget.text);

  @override
  void didUpdateWidget(ReportPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _blocks = markdownBlocks(widget.text);
    }
  }

  Future<bool> _open(String url) async {
    final link = Uri.tryParse(url);
    if (link != null &&
        const {'http', 'https', 'mailto'}.contains(link.scheme)) {
      await widget.openLink(link);
    }
    // Taken either way: the package would open it by itself otherwise.
    return true;
  }

  @override
  Widget build(BuildContext context) {
    if (_blocks.isEmpty) {
      return Notice(text: context.t('reports.preview_empty'));
    }
    final colors = Theme.of(context).colorScheme;
    return SelectionArea(
      child: ListView.builder(
        padding:
            MediaQuery.paddingOf(context) + const EdgeInsets.all(Spacing.large),
        itemCount: _blocks.length,
        itemBuilder: (context, index) => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: Widths.reading),
            child: Padding(
              padding: const EdgeInsets.only(bottom: Spacing.medium),
              child: SizedBox(
                width: double.infinity,
                child: HtmlWidget(
                  _blocks[index],
                  buildAsync: false,
                  onTapUrl: _open,
                  textStyle: Theme.of(context).textTheme.bodyLarge,
                  customStylesBuilder: (element) => switch (element.localName) {
                    'a' => {'color': _css(colors.primary)},
                    'td' || 'th' => {
                      'border': '1px solid ${_css(colors.outlineVariant)}',
                      'padding': '4px 8px',
                    },
                    'table' => {'border-collapse': 'collapse'},
                    _ => null,
                  },
                  rebuildTriggers: [colors],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String _css(Color color) =>
      '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}';
}
