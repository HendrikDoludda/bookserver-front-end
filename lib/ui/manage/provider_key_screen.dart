import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/metadata_source.dart';
import 'package:bookserver/ui/open_link.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Sets, replaces or removes the key of [source], an online source that answers only with the
/// admin's own key, and links to where its website makes one. The key typed lives only in this
/// screen's field, and goes from there straight into the request. Saving or removing closes the
/// screen with `true`.
class ProviderKeyScreen extends StatefulWidget {
  const ProviderKeyScreen({
    super.key,
    required this.session,
    required this.source,
    this.openLink = openExternally,
  });

  final SessionController session;
  final MetadataProvider source;
  final OpenLink openLink;

  @override
  State<ProviderKeyScreen> createState() => _ProviderKeyScreenState();
}

class _ProviderKeyScreenState extends State<ProviderKeyScreen> {
  final _key = TextEditingController();
  var _busy = false;
  String? _errorKey;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _save() => _run(() async {
    final key = _key.text;
    await widget.session.authorized(
      (api, token) =>
          ManageApi(api).setProviderKey(token, widget.source.name, key),
    );
  });

  Future<void> _remove() async {
    final confirmed = await confirmDelete(
      context,
      titleKey: 'manage.remove_key_question',
      explanationKey: 'manage.remove_key_explanation',
      confirmKey: 'manage.remove',
      values: {'provider': sourceName(context, widget.source.name)},
    );
    if (!confirmed || !mounted) {
      return;
    }
    await _run(
      () => widget.session.authorized(
        (api, token) =>
            ManageApi(api).removeProviderKey(token, widget.source.name),
      ),
    );
  }

  /// Runs [call] with the screen busy, and closes the screen once it went through; a failure is
  /// said above the field.
  Future<void> _run(Future<void> Function() call) async {
    setState(() {
      _busy = true;
      _errorKey = null;
    });
    try {
      await call();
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = sourceName(context, widget.source.name);
    final keyPage = sourceKeyPage(widget.source.name);
    return Scaffold(
      appBar: AppBar(
        title: Text(name),
        actions: [
          ListenableBuilder(
            listenable: _key,
            builder: (context, _) => TextButton(
              onPressed: _busy || _key.text.trim().isEmpty ? null : _save,
              child: Text(context.t('manage.save')),
            ),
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
                  Text(
                    context.t(
                      widget.source.keySet
                          ? 'manage.key_set'
                          : 'manage.key_missing',
                    ),
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: Spacing.medium),
                  TextField(
                    controller: _key,
                    enabled: !_busy,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: context.t('manage.provider_key'),
                      helperText: context.t(
                        widget.source.keySet
                            ? 'manage.provider_key_replace_help'
                            : 'manage.provider_key_help',
                        {'provider': name},
                      ),
                      helperMaxLines: 3,
                    ),
                  ),
                  if (widget.source.name == 'comicvine') ...[
                    const SizedBox(height: Spacing.medium),
                    Text(
                      context.t('manage.comicvine_terms'),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                  if (keyPage != null) ...[
                    const SizedBox(height: Spacing.medium),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        icon: const Icon(Icons.open_in_new),
                        label: Text(
                          context.t('manage.get_key', {'provider': name}),
                        ),
                        onPressed: () => widget.openLink(keyPage),
                      ),
                    ),
                  ],
                  if (widget.source.keySet) ...[
                    const SizedBox(height: Spacing.large),
                    OutlinedButton(
                      onPressed: _busy ? null : _remove,
                      child: Text(context.t('manage.remove_key')),
                    ),
                  ],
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
