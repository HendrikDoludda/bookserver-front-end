import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/reports_api.dart';
import 'package:bookserver/data/reports_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/date_text.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/manage/directory_form_screen.dart';
import 'package:bookserver/ui/name_dialog.dart';
import 'package:bookserver/ui/reports/report_screen.dart';
import 'package:bookserver/ui/reports/sheet_screen.dart';
import 'package:bookserver/ui/reports/slide_screen.dart';
import 'package:bookserver/ui/reports/word_screen.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// What lies in the [folder] of [library]: its folders by name, then its reports, the last changed
/// first, with the [libraries] beside them if they are known, and New report, which makes one there
/// and opens it. Without a [library], the reports kept on the device, in the folders of all their
/// libraries. Admins can give a library without a folder its one. The list loads again as a report
/// or a folder closes.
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
    this.library,
    this.libraries,
    this.folder = '',
  });

  final ReportsController reports;
  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final AudiobookPlayer audiobooks;
  final MediaServersController mediaServers;
  final Library? library;
  final List<Library>? libraries;

  /// A path inside the library's folder, `/` between the names; empty for that one itself.
  final String folder;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  final _reloads = ValueNotifier(0);

  /// Whether the library has no folder, as far as an admin's app found out.
  var _lacksFolder = false;

  @override
  void dispose() {
    _reloads.dispose();
    super.dispose();
  }

  Future<void> _open(ReportSummary report) => _show(switch (report.kind) {
    ReportKind.markdown => ReportScreen(
      reports: widget.reports,
      report: report,
    ),
    ReportKind.word => WordScreen(reports: widget.reports, report: report),
    ReportKind.excel => SheetScreen(reports: widget.reports, report: report),
    ReportKind.powerpoint => SlideScreen(
      reports: widget.reports,
      report: report,
    ),
  });

  Future<void> _openFolder(String name) => _show(
    ReportsScreen(
      reports: widget.reports,
      session: widget.session,
      catalogs: widget.catalogs,
      account: widget.account,
      downloads: widget.downloads,
      audiobooks: widget.audiobooks,
      mediaServers: widget.mediaServers,
      library: widget.library,
      libraries: widget.libraries,
      folder: '$_inside$name',
    ),
  );

  Future<void> _addFolder(Library library) => _show(
    DirectoryFormScreen(session: widget.session, libraryId: library.id),
  );

  Future<void> _show(Widget screen) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
    if (mounted) {
      _reloads.value++;
    }
  }

  /// What the paths of everything in the folder start with.
  String get _inside => widget.folder.isEmpty ? '' : '${widget.folder}/';

  Future<ReportKind?> _askKind() => showDialog<ReportKind>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(context.t('reports.new')),
      children: [
        for (final kind in ReportKind.values.where((kind) => kind.startsEmpty))
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(kind),
            child: Row(
              spacing: Spacing.medium,
              children: [
                Icon(_iconOf(kind)),
                Expanded(child: Text(context.t(_nameOf(kind)))),
              ],
            ),
          ),
      ],
    ),
  );

  static IconData _iconOf(ReportKind kind) => switch (kind) {
    ReportKind.markdown => Icons.description,
    ReportKind.word => Icons.article,
    ReportKind.excel => Icons.table_chart,
    ReportKind.powerpoint => Icons.slideshow,
  };

  static String _nameOf(ReportKind kind) => switch (kind) {
    ReportKind.markdown => 'reports.kind_markdown',
    ReportKind.word => 'reports.kind_word',
    ReportKind.excel => 'reports.kind_excel',
    ReportKind.powerpoint => 'reports.kind_powerpoint',
  };

  Future<void> _create(Library library) async {
    final kind = await _askKind();
    if (kind == null || !mounted) {
      return;
    }
    final created = await askName<ReportSummary>(
      context,
      title: context.t('reports.new'),
      labelKey: 'reports.name',
      save: (title) => widget.reports.create(
        library.id,
        title,
        folder: widget.folder,
        kind: kind,
      ),
    );
    if (created != null && mounted) {
      await _open(created);
    }
  }

  /// The reports in the folder and in those inside it.
  Future<List<ReportSummary>> _load() async {
    final library = widget.library;
    if (library == null) {
      return _within(widget.reports.kept);
    }
    final reports = await widget.reports.reports(library.id);
    final lacksFolder =
        widget.account.isAdmin &&
        reports.every((report) => report.file == null) &&
        await _hasNoFolder(library);
    if (mounted) {
      setState(() => _lacksFolder = lacksFolder);
    }
    return _within(reports);
  }

  List<ReportSummary> _within(List<ReportSummary> reports) => [
    for (final report in reports)
      if ('${report.folder}/'.startsWith(_inside)) report,
  ];

  Future<bool> _hasNoFolder(Library library) async {
    try {
      final folders = await widget.session.authorized(
        (api, token) => ManageApi(api).directories(token),
      );
      return folders.every((folder) => folder.libraryId != library.id);
    } on Exception {
      // The reports are there to read all the same.
      return false;
    }
  }

  /// The names of the folders in this one that hold [reports], in order.
  List<String> _foldersOf(List<ReportSummary> reports) => {
    for (final report in reports)
      if (report.folder != widget.folder)
        report.folder.substring(_inside.length).split('/').first,
  }.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

  Widget? _folderNotice(BuildContext context) => switch (widget.library) {
    final library? when _lacksFolder => Column(
      spacing: Spacing.small,
      children: [
        Text(context.t('reports.no_folder'), textAlign: TextAlign.center),
        FilledButton.tonal(
          onPressed: () => unawaited(_addFolder(library)),
          child: Text(context.t('manage.add_folder')),
        ),
      ],
    ),
    _ => null,
  };

  @override
  Widget build(BuildContext context) => ListScreen<ReportSummary>(
    title: widget.folder.isEmpty
        ? widget.library?.name ?? context.t('reports.title')
        : widget.folder.split('/').last,
    emptyHeader: _folderNotice(context),
    emptyKey: 'reports.empty',
    emptyAction: switch (widget.library) {
      final library? => TextButton(
        onPressed: () => unawaited(_create(library)),
        child: Text(context.t('reports.new')),
      ),
      null => null,
    },
    reloadKey: 'browse.reload',
    reloadOn: _reloads,
    load: _load,
    actions: [
      if (widget.library case final library?)
        IconButton(
          icon: const Icon(Icons.note_add),
          tooltip: context.t('reports.new'),
          onPressed: () => unawaited(_create(library)),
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
        current: widget.library,
      ),
      null => null,
    },
    builder: (context, reports) {
      final notice = _folderNotice(context);
      final folders = _foldersOf(reports);
      final here = [
        for (final report in reports)
          if (report.folder == widget.folder) report,
      ];
      return CustomScrollView(
        slivers: [
          SliverPadding(
            padding: MediaQuery.paddingOf(context),
            sliver: SliverMainAxisGroup(
              slivers: [
                if (notice != null)
                  SliverPadding(
                    padding: const EdgeInsets.all(Spacing.medium),
                    sliver: SliverToBoxAdapter(child: notice),
                  ),
                SliverList.builder(
                  itemCount: folders.length,
                  itemBuilder: (_, index) => ListTile(
                    leading: const Icon(Icons.folder),
                    title: Text(folders[index]),
                    onTap: () => unawaited(_openFolder(folders[index])),
                  ),
                ),
                SliverList.builder(
                  itemCount: here.length,
                  itemBuilder: (context, index) => _tile(context, here[index]),
                ),
              ],
            ),
          ),
        ],
      );
    },
  );

  Widget _tile(BuildContext context, ReportSummary report) => ListTile(
    leading: Icon(
      _iconOf(report.kind),
      semanticLabel: context.t(_nameOf(report.kind)),
    ),
    title: Text(report.title),
    subtitle: Text(
      context.t('reports.changed', {
        'date': dateTimeText(context, report.updatedAt),
      }),
    ),
    onTap: () => unawaited(_open(report)),
  );
}
