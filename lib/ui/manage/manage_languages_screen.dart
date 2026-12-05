import 'dart:async';

import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/language_icon.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/manage/language_form_screen.dart';
import 'package:material_ui/material_ui.dart';

/// Every language the server has, offered or not, with how much of the English it translates: to
/// add one, change one or translate its texts. Leaving it after a change picks the language on
/// screen again, as saving the language setting does, so the change shows at once.
class ManageLanguagesScreen extends StatefulWidget {
  const ManageLanguagesScreen({
    super.key,
    required this.session,
    required this.catalogs,
  });

  final SessionController session;
  final CatalogController catalogs;

  @override
  State<ManageLanguagesScreen> createState() => _ManageLanguagesScreenState();
}

class _ManageLanguagesScreenState extends State<ManageLanguagesScreen> {
  // A new key gives the list a new state, which loads the languages again.
  var _generation = 0;

  /// Whether the server took a change since the screen opened: a language's or a text's.
  var _changed = false;

  /// Opens the form for [language], or for a new one, and loads the list again once it closes:
  /// the texts the form's editor saved change the counts, whether the form saved or not.
  Future<void> _open(ManagedLanguage? language) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => LanguageFormScreen(
          session: widget.session,
          language: language,
          onChanged: () => _changed = true,
        ),
      ),
    );
    if (mounted) {
      setState(() => _generation++);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && _changed) {
          unawaited(widget.catalogs.pickAgain());
        }
      },
      child: ListScreen<ManagedLanguage>(
        key: ValueKey(_generation),
        title: context.t('manage.languages'),
        emptyKey: 'manage.languages_empty',
        reloadKey: 'manage.reload',
        load: () => widget.session.authorized(
          (api, token) => ManageApi(api).languages(token),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: context.t('manage.new_language'),
            onPressed: () => _open(null),
          ),
        ],
        builder: (context, languages) => ListView(
          children: [
            for (final language in languages)
              ListTile(
                leading: LanguageIcon(language.icon),
                title: Text(language.displayName),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      language.isSource
                          ? context.t('manage.language_source', {
                              'code': language.code,
                            })
                          : context.t('manage.language_translated', {
                              'code': language.code,
                              'translated': context.number(language.translated),
                              'total': context.number(language.total),
                            }),
                    ),
                    Text(
                      context.t(
                        language.isDefault
                            ? 'manage.default_language'
                            : language.enabled
                            ? 'manage.language_offered'
                            : 'manage.language_not_offered',
                      ),
                    ),
                  ],
                ),
                isThreeLine: true,
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _open(language),
              ),
          ],
        ),
      ),
    );
  }
}
