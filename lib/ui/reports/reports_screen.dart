import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/reports_api.dart';
import 'package:bookserver/data/reports_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/date_text.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/name_dialog.dart';
import 'package:bookserver/ui/reports/report_screen.dart';
import 'package:bookserver/ui/shortcuts.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// The user's reports, the last changed first, with the [libraries] beside them if they are known,
/// and New report, which opens the one it makes. The list loads again as a report closes.
class ReportsScreen extends StatefulWidget {
  const ReportsScreen({
    super.key,
    required this.reports,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.audiobooks,
    required this.mediaServers,
    this.libraries,
  });

  final ReportsController reports;
  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final AudiobookPlayer audiobooks;
  final MediaServersController mediaServers;
  final List<Library>? libraries;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  final _reloads = ValueNotifier(0);

  @override
  void dispose() {
    _reloads.dispose();
    super.dispose();
  }

  Future<void> _open(ReportSummary report) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReportScreen(reports: widget.reports, report: report),
      ),
    );
    if (mounted) {
      _reloads.value++;
    }
  }

  Future<void> _create() async {
    final created = await askName<ReportSummary>(
      context,
      title: context.t('reports.new'),
      labelKey: 'reports.name',
      save: widget.reports.create,
    );
    if (created != null && mounted) {
      await _open(created);
    }
  }

  @override
  Widget build(BuildContext context) => ListScreen<ReportSummary>(
    title: Shortcut.reports.title(context),
    emptyKey: 'reports.empty',
    emptyAction: TextButton(
      onPressed: () => unawaited(_create()),
      child: Text(context.t('reports.new')),
    ),
    reloadKey: 'browse.reload',
    reloadOn: _reloads,
    load: widget.reports.reports,
    actions: [
      IconButton(
        icon: const Icon(Icons.note_add),
        tooltip: context.t('reports.new'),
        onPressed: () => unawaited(_create()),
      ),
      UserMenu(
        session: widget.session,
        catalogs: widget.catalogs,
        account: widget.account,
        downloads: widget.downloads,
        mediaServers: widget.mediaServers,
      ),
    ],
    sidebar: switch (widget.libraries) {
      final libraries? => LibrarySidebar(
        session: widget.session,
        catalogs: widget.catalogs,
        account: widget.account,
        downloads: widget.downloads,
        audiobooks: widget.audiobooks,
        mediaServers: widget.mediaServers,
        libraries: libraries,
        currentShortcut: Shortcut.reports,
      ),
      null => null,
    },
    builder: (context, reports) => ListView.builder(
      padding: MediaQuery.paddingOf(context),
      itemCount: reports.length,
      itemBuilder: (context, index) {
        final report = reports[index];
        return ListTile(
          leading: const Icon(Icons.description),
          title: Text(report.title),
          subtitle: Text(
            context.t('reports.changed', {
              'date': dateTimeText(context, report.updatedAt),
            }),
          ),
          onTap: () => unawaited(_open(report)),
        );
      },
    ),
  );
}
