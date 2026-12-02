import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// What the server stores as the author of a book whose authors no one knows.
const _unknownAuthor = 'Unknown Author';

/// Opens the form of the book [bookId] as the server holds it, from [context] — a book card's.
/// Answers whether the form saved; a book that doesn't load says why in a SnackBar.
Future<bool> openBookForm(
  BuildContext context,
  SessionController session,
  int bookId,
) async {
  // Taken before the wait: the card may be gone by the time the book is in.
  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final catalog = CatalogScope.of(context);
  final BookDetails book;
  try {
    book = await session.authorized(
      (api, token) => BrowseApi(api).book(bookId, token),
    );
  } on Exception catch (error) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
      );
    return false;
  }
  final saved = await navigator.push<bool>(
    MaterialPageRoute(
      builder: (_) =>
          BookFormScreen(session: session, bookId: bookId, book: book),
    ),
  );
  return saved ?? false;
}

/// A book's display title, authors, description, tags, volume and chapter. Saving sends only the
/// fields that changed — an emptied one as null, which hands it back to the scan and the online
/// source — and closes the form with `true`. A field set by hand says so under it.
class BookFormScreen extends StatefulWidget {
  const BookFormScreen({
    super.key,
    required this.session,
    required this.bookId,
    required this.book,
  });

  final SessionController session;
  final int bookId;

  /// The book as the server holds it.
  final BookDetails book;

  @override
  State<BookFormScreen> createState() => _BookFormScreenState();
}

class _BookFormScreenState extends State<BookFormScreen> {
  late final _title = TextEditingController(text: widget.book.displayTitle);
  late final _authors = TextEditingController(
    text: _authorsOf(widget.book).join(', '),
  );
  late final _description = TextEditingController(
    text: widget.book.description,
  );
  late final _tags = TextEditingController(text: widget.book.tags.join(', '));
  late final _volume = TextEditingController(
    text: widget.book.volume?.toString(),
  );
  late final _chapter = TextEditingController(
    text: widget.book.chapter?.toString(),
  );

  var _busy = false;
  String? _errorKey;

  @override
  void dispose() {
    _title.dispose();
    _authors.dispose();
    _description.dispose();
    _tags.dispose();
    _volume.dispose();
    _chapter.dispose();
    super.dispose();
  }

  /// Sends only the fields that changed; without any, the form just closes.
  Future<void> _save() async {
    final book = widget.book;
    final title = _title.text.trim().isEmpty ? null : _title.text.trim();
    final authors = commaSeparated(_authors.text);
    final description = _description.text.trim().isEmpty
        ? null
        : _description.text;
    final tags = commaSeparated(_tags.text);
    final volume = int.tryParse(_volume.text);
    final chapter = chapterNumber(_chapter.text);
    final titleChange = title != book.displayTitle ? Change(title) : null;
    final authorsChange = listEquals(authors, _authorsOf(book))
        ? null
        : Change(authors.isEmpty ? null : authors);
    final descriptionChange = description != book.description
        ? Change(description)
        : null;
    final tagsChange = listEquals(tags, book.tags)
        ? null
        : Change(tags.isEmpty ? null : tags);
    final volumeChange = volume != book.volume ? Change(volume) : null;
    final chapterChange = chapter != book.chapter ? Change(chapter) : null;
    if (titleChange == null &&
        authorsChange == null &&
        descriptionChange == null &&
        tagsChange == null &&
        volumeChange == null &&
        chapterChange == null) {
      Navigator.of(context).pop(false);
      return;
    }
    setState(() {
      _busy = true;
      _errorKey = null;
    });
    try {
      await widget.session.authorized(
        (api, token) => ManageApi(api).changeBook(
          token,
          widget.bookId,
          displayTitle: titleChange,
          authors: authorsChange,
          description: descriptionChange,
          tags: tagsChange,
          volume: volumeChange,
          chapter: chapterChange,
        ),
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _errorKey = errorTextKey(error, CatalogScope.of(context)),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  /// The note under a field: that it was set by hand, when [field] was.
  String? _note(HandField field) => widget.book.handEdited.contains(field)
      ? context.t('manage.set_by_hand')
      : null;

  InputDecoration _decoration(
    String labelKey,
    HandField field, {
    String? hintKey,
  }) => InputDecoration(
    labelText: context.t(labelKey),
    hintText: hintKey == null ? null : context.t(hintKey),
    helperText: _note(field),
    helperMaxLines: 3,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(context.t('manage.edit_book')),
        actions: [
          TextButton(
            onPressed: _busy ? null : _save,
            child: Text(context.t('manage.save')),
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: Widths.form),
              child: ListView(
                padding: const EdgeInsets.all(Spacing.medium),
                children: [
                  if (_errorKey case final errorKey?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Spacing.medium),
                      child: Text(
                        context.t(errorKey),
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  TextField(
                    controller: _title,
                    enabled: !_busy,
                    decoration: _decoration(
                      'manage.display_title',
                      HandField.displayTitle,
                    ),
                  ),
                  const SizedBox(height: Spacing.medium),
                  TextField(
                    controller: _authors,
                    enabled: !_busy,
                    decoration: _decoration(
                      'manage.authors',
                      HandField.authors,
                      hintKey: 'manage.comma_separated',
                    ),
                  ),
                  const SizedBox(height: Spacing.medium),
                  TextField(
                    controller: _description,
                    enabled: !_busy,
                    maxLines: null,
                    decoration: _decoration(
                      'manage.description',
                      HandField.description,
                    ),
                  ),
                  const SizedBox(height: Spacing.medium),
                  TextField(
                    controller: _tags,
                    enabled: !_busy,
                    decoration: _decoration(
                      'manage.tags',
                      HandField.tags,
                      hintKey: 'manage.comma_separated',
                    ),
                  ),
                  const SizedBox(height: Spacing.medium),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: Spacing.medium,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _volume,
                          enabled: !_busy,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(_maxDigits),
                          ],
                          decoration: _decoration(
                            'manage.volume',
                            HandField.volume,
                          ),
                        ),
                      ),
                      Expanded(
                        child: TextField(
                          controller: _chapter,
                          enabled: !_busy,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          inputFormatters: [_ChapterFormatter()],
                          decoration: _decoration(
                            'manage.chapter',
                            HandField.chapter,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (_busy)
            const Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    );
  }
}

// Far past any real volume or chapter, while an integer typed in full still fits the server's.
const _maxDigits = 6;

/// The names in [text], each trimmed, the empty ones left out.
@visibleForTesting
List<String> commaSeparated(String text) => [
  for (final name in text.split(','))
    if (name.trim() case final trimmed when trimmed.isNotEmpty) trimmed,
];

/// The chapter [text] names — `12`, `12.5`, or `12,5` as German writes it; null for none.
@visibleForTesting
num? chapterNumber(String text) {
  final number = text.replaceAll(',', '.');
  if (number.isEmpty || number == '.') {
    return null;
  }
  return num.tryParse(number.endsWith('.') ? '${number}0' : number);
}

/// The book's authors as names: its author split at every comma, as the server splits it, none for
/// `Unknown Author`.
List<String> _authorsOf(BookDetails book) => [
  for (final name in commaSeparated(book.author ?? ''))
    if (name != _unknownAuthor) name,
];

/// Lets through only an edit that leaves a number from 0 with at most one decimal separator.
class _ChapterFormatter extends TextInputFormatter {
  static final _number = RegExp('^\\d{0,$_maxDigits}([.,]\\d*)?\$');

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) => _number.hasMatch(newValue.text) ? newValue : oldValue;
}
