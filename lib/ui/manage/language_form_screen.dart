import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/manage/translation_editor_screen.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// A language's name, icon, whether it is offered, whether it is the default, and its place in the
/// order — for [language], or a new language's code, name and icon when it is null. A language the
/// server has opens the editor of its texts, but for English, whose texts come with the server.
/// Saving closes the form; [onChanged] hears of each change the server took, its texts' included.
class LanguageFormScreen extends StatefulWidget {
  const LanguageFormScreen({
    super.key,
    required this.session,
    required this.onChanged,
    this.language,
  });

  final SessionController session;
  final VoidCallback onChanged;

  /// The language to edit; null for a new one.
  final ManagedLanguage? language;

  @override
  State<LanguageFormScreen> createState() => _LanguageFormScreenState();
}

class _LanguageFormScreenState extends State<LanguageFormScreen> {
  final _code = TextEditingController();
  late final _name = TextEditingController(text: widget.language?.displayName);
  late final _icon = TextEditingController(text: widget.language?.icon);
  late final _order = TextEditingController(
    text: switch (widget.language) {
      final language? => '${language.sortOrder}',
      null => '',
    },
  );
  late var _enabled = widget.language?.enabled ?? false;
  late var _default = widget.language?.isDefault ?? false;

  var _busy = false;
  String? _errorKey;

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    _icon.dispose();
    _order.dispose();
    super.dispose();
  }

  /// Adds the language, or sends what changed of it, and closes the form.
  Future<void> _save() async {
    final language = widget.language;
    final name = _name.text;
    final icon = _icon.text.trim().isEmpty ? null : _icon.text;
    setState(() {
      _busy = true;
      _errorKey = null;
    });
    try {
      if (language == null) {
        final code = _code.text.trim();
        await widget.session.authorized(
          (api, token) => ManageApi(api)
              .addLanguage(token, code: code, displayName: name, icon: icon),
        );
        widget.onChanged();
      } else {
        final makeDefault = _default && !language.isDefault;
        // The default is always offered, so the language made it is offered too.
        final enabled = _enabled || makeDefault;
        final order = int.parse(_order.text);
        if (name != language.displayName ||
            icon != language.icon ||
            enabled != language.enabled ||
            makeDefault ||
            order != language.sortOrder) {
          await widget.session.authorized(
            (api, token) => ManageApi(api).changeLanguage(
              token,
              language.code,
              displayName: name != language.displayName ? name : null,
              icon: icon != language.icon ? Change(icon) : null,
              enabled: enabled != language.enabled ? enabled : null,
              makeDefault: makeDefault,
              sortOrder: order != language.sortOrder ? order : null,
            ),
          );
          widget.onChanged();
        }
      }
      if (mounted) {
        Navigator.of(context).pop();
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

  /// Opens the editor of the language's texts.
  Future<void> _translate(ManagedLanguage language) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => TranslationEditorScreen(
          session: widget.session,
          language: language,
          onSaved: widget.onChanged,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final language = widget.language;
    final ready = !_busy && (language == null || _order.text.isNotEmpty);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          context.t(
            language == null ? 'manage.new_language' : 'manage.edit_language',
          ),
        ),
        actions: [
          TextButton(
            onPressed: ready ? _save : null,
            child: Text(context.t('manage.save')),
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          _content(context, language),
          if (_busy)
            const Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    );
  }

  Widget _content(BuildContext context, ManagedLanguage? language) {
    final theme = Theme.of(context);
    return Align(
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
            if (language == null) ...[
              TextField(
                controller: _code,
                enabled: !_busy,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: context.t('manage.language_code'),
                  helperText: context.t('manage.language_code_help'),
                  helperMaxLines: 3,
                ),
              ),
              const SizedBox(height: Spacing.medium),
            ],
            TextField(
              controller: _name,
              enabled: !_busy,
              decoration: InputDecoration(
                labelText: context.t('manage.name'),
                helperText: context.t('manage.language_name_help'),
                helperMaxLines: 3,
              ),
            ),
            const SizedBox(height: Spacing.medium),
            TextField(
              controller: _icon,
              enabled: !_busy,
              decoration: InputDecoration(
                labelText: context.t('manage.language_icon'),
                helperText: context.t('manage.language_icon_help'),
                helperMaxLines: 3,
              ),
            ),
            if (language != null) ...[
              const SizedBox(height: Spacing.medium),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _enabled || _default,
                title: Text(context.t('manage.language_offered')),
                subtitle: Text(
                  context.t(
                    _default
                        ? 'manage.language_offered_default'
                        : 'manage.language_offered_help',
                  ),
                ),
                onChanged: _busy || _default
                    ? null
                    : (on) => setState(() => _enabled = on),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _default,
                title: Text(context.t('manage.default_language')),
                subtitle: Text(
                  context.t(
                    language.isDefault
                        ? 'manage.default_language_current'
                        : 'manage.default_language_help',
                  ),
                ),
                // The default moves only by making another language the default.
                onChanged: _busy || language.isDefault
                    ? null
                    : (on) => setState(() => _default = on),
              ),
              const SizedBox(height: Spacing.small),
              TextField(
                controller: _order,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  // Far below the server's 64-bit limit, which a longer number could pass.
                  LengthLimitingTextInputFormatter(9),
                ],
                decoration: InputDecoration(
                  labelText: context.t('manage.language_order'),
                  helperText: context.t('manage.language_order_help'),
                  helperMaxLines: 3,
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (!language.isSource) ...[
                const SizedBox(height: Spacing.large),
                OutlinedButton(
                  onPressed: _busy ? null : () => _translate(language),
                  child: Text(context.t('manage.translate_texts')),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
