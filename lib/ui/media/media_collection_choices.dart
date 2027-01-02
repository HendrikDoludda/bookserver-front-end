import 'dart:async';

import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/video_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/name_dialog.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// An admin's choice of the collections [item] is in, a movie or a show of the book server's own;
/// none for a member, or for anything else. [onChanged] runs after each change the server has.
/// [context] is the page's, which outlives the menu.
List<PopupMenuEntry<VoidCallback>> collectionChoices(
  BuildContext context,
  MediaPlace place,
  MediaItem item, {
  required VoidCallback onChanged,
}) => [
  if (place.manages(item))
    PopupMenuItem(
      value: () => unawaited(
        showDialog<void>(
          context: context,
          builder: (_) => _CollectionsDialog(
            place: place,
            item: item,
            onChanged: onChanged,
          ),
        ),
      ),
      child: Text(context.t('media.collections_choose')),
    ),
];

/// Asks for a collection's name, as [askName] does, [name] typed already.
Future<T?> askCollectionName<T extends Object>(
  BuildContext context, {
  required String titleKey,
  required Future<T> Function(String name) save,
  String name = '',
}) => askName(
  context,
  title: context.t(titleKey),
  labelKey: 'media.collection_name',
  save: save,
  name: name,
);

/// The collections made by hand in the library of [item], under New collection, those it is in
/// ticked: a tap puts it in one or takes it out at once.
class _CollectionsDialog extends StatefulWidget {
  const _CollectionsDialog({
    required this.place,
    required this.item,
    required this.onChanged,
  });

  final MediaPlace place;
  final MediaItem item;
  final VoidCallback onChanged;

  @override
  State<_CollectionsDialog> createState() => _CollectionsDialogState();
}

class _CollectionsDialogState extends State<_CollectionsDialog> {
  /// Null until the server answers.
  List<CollectionChoice>? _choices;

  /// Why the last request failed.
  String? _errorKey;

  /// Whether a request is on its way: nothing can be changed until it ends.
  var _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<T> _ask<T>(Future<T> Function(VideoApi api, String token) call) =>
      widget.place.session.authorized(
        (api, token) => call(VideoApi(api), token),
      );

  /// Runs [request], and says in the dialog why it failed.
  Future<void> _run(Future<void> Function() request) async {
    setState(() {
      _busy = true;
      _errorKey = null;
    });
    String? errorKey;
    try {
      await request();
    } on Exception catch (error) {
      if (mounted) {
        errorKey = errorTextKey(error, CatalogScope.of(context));
      }
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _errorKey = errorKey;
      });
    }
  }

  Future<void> _load() => _run(() async {
    _choices = await _ask(
      (api, token) => api.collectionChoices(token, widget.item.id),
    );
  });

  Future<void> _set(CollectionChoice choice, bool contains) => _run(() async {
    await _ask(
      (api, token) => api.setInCollection(
        token,
        widget.item.id,
        choice.id,
        contains: contains,
      ),
    );
    _choices = [
      for (final one in _choices ?? const <CollectionChoice>[])
        one.id == choice.id
            ? CollectionChoice(id: one.id, name: one.name, contains: contains)
            : one,
    ];
    widget.onChanged();
  });

  Future<void> _create() async {
    final created = await askCollectionName<CollectionChoice>(
      context,
      titleKey: 'media.collection_new',
      save: (name) => _ask(
        (api, token) => api.createCollection(token, widget.item.id, name),
      ),
    );
    if (created == null) {
      return;
    }
    widget.onChanged();
    if (mounted) {
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final choices = _choices;
    return SimpleDialog(
      title: Text(
        context.t('media.collections_of', {'title': widget.item.title}),
      ),
      children: [
        ListTile(
          leading: const Icon(Icons.add),
          title: Text(context.t('media.collection_new')),
          enabled: !_busy,
          onTap: () => unawaited(_create()),
        ),
        for (final choice in choices ?? const <CollectionChoice>[])
          CheckboxListTile(
            title: Text(choice.name),
            value: choice.contains,
            onChanged: _busy
                ? null
                : (contains) => unawaited(_set(choice, contains ?? false)),
          ),
        if (choices == null && _busy)
          const Padding(
            padding: EdgeInsets.all(Spacing.medium),
            child: LinearProgressIndicator(),
          ),
        if (_errorKey case final errorKey?)
          Padding(
            padding: const EdgeInsets.all(Spacing.medium),
            child: Text(
              context.t(errorKey),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Spacing.medium),
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(context.t('media.collections_done')),
            ),
          ),
        ),
      ],
    );
  }
}
