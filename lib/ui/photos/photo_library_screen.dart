import 'dart:async';
import 'dart:math' as math;

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/heic_support.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/photos_api.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/count_line.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/full_screen_route.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/photos/month_scroll_thumb.dart';
import 'package:bookserver/ui/photos/photo_tile.dart';
import 'package:bookserver/ui/photos/photo_viewer.dart';
import 'package:bookserver/ui/photos/timeline_layout.dart';
import 'package:bookserver/ui/photos/timeline_pages.dart';
import 'package:bookserver/ui/platform.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/sidebar_scaffold.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// A photo library's timeline: its photos under month headings, newest first, with the [libraries]
/// to switch to beside them. A device that can't display HEIC is told how many photos it is shown.
class PhotoLibraryScreen extends StatefulWidget {
  const PhotoLibraryScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.audiobooks,
    required this.mediaServers,
    required this.library,
    required this.libraries,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final AudiobookPlayer audiobooks;
  final MediaServersController mediaServers;
  final Library library;

  /// Every library, as the library grid loaded them.
  final List<Library> libraries;

  @override
  State<PhotoLibraryScreen> createState() => _PhotoLibraryScreenState();
}

class _PhotoLibraryScreenState extends State<PhotoLibraryScreen> {
  late final _pages = TimelinePages(
    loadMonths: () async {
      final heic = await HeicSupport.check();
      return widget.session.authorized(
        (api, token) =>
            PhotosApi(api).monthsOf(widget.library.id, token, heic: heic),
      );
    },
    loadPhotos: (offset, limit) async {
      final heic = await HeicSupport.check();
      return widget.session.authorized(
        (api, token) => PhotosApi(api).photosOf(
          widget.library.id,
          token,
          heic: heic,
          offset: offset,
          limit: limit,
        ),
      );
    },
  );

  @override
  void initState() {
    super.initState();
    unawaited(_pages.load());
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _pages,
    builder: (context, _) => SidebarScaffold(
      title: widget.library.name,
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: context.t('browse.reload'),
          onPressed: _pages.loading ? null : _pages.load,
        ),
        UserMenu(
          session: widget.session,
          catalogs: widget.catalogs,
          account: widget.account,
          downloads: widget.downloads,
          mediaServers: widget.mediaServers,
        ),
      ],
      sidebar: LibrarySidebar(
        session: widget.session,
        catalogs: widget.catalogs,
        account: widget.account,
        downloads: widget.downloads,
        audiobooks: widget.audiobooks,
        mediaServers: widget.mediaServers,
        libraries: widget.libraries,
        current: widget.library,
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          _content(context),
          if (_pages.loading)
            const Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    ),
  );

  Widget _content(BuildContext context) {
    if (_pages.error case final error?) {
      return Notice(
        text: context.t(errorTextKey(error, CatalogScope.of(context))),
        color: Theme.of(context).colorScheme.error,
        action: FilledButton.tonal(
          onPressed: _pages.loading ? null : _pages.load,
          child: Text(context.t('browse.reload')),
        ),
      );
    }
    final months = _pages.months;
    if (months == null) {
      return const SizedBox.shrink();
    }
    if (months.photoCount == 0) {
      return Notice(text: context.t('photos.empty'));
    }
    return withCountLine(
      months.listedCount == months.photoCount
          ? context.plural('photos.photo_count', months.photoCount)
          : context.plural('photos.shown_of', months.photoCount, {
              'listed': months.listedCount,
            }),
      // Flutter's grid asks a layout of its own for a first child even when there is none.
      months.listedCount == 0
          ? const SizedBox.expand()
          : _Timeline(session: widget.session, pages: _pages),
    );
  }
}

/// The scrolling part of a photo library: its headings and photos, and the handle that scrolls
/// along the months.
class _Timeline extends StatefulWidget {
  const _Timeline({required this.session, required this.pages});

  final SessionController session;
  final TimelinePages pages;

  @override
  State<_Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<_Timeline> {
  /// How long a dragged handle rests before the photos there load.
  static const _rest = Duration(milliseconds: 150);

  final _controller = ScrollController();
  TimelineLayout? _layout;
  Timer? _resting;
  var _dragging = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_scrolled);
  }

  @override
  void dispose() {
    _resting?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _scrolled() {
    _resting?.cancel();
    if (_dragging) {
      _resting = Timer(_rest, _wantShown);
    } else {
      _wantShown();
    }
  }

  void _setDragging(bool dragging) {
    _dragging = dragging;
    if (!dragging) {
      _resting?.cancel();
      _wantShown();
    }
  }

  /// Asks for the photos on screen, and a screenful before and after them.
  void _wantShown() {
    if (!mounted || !_controller.hasClients) {
      return;
    }
    final position = _controller.position;
    if (!position.hasViewportDimension) {
      return;
    }
    final screen = position.viewportDimension;
    final shown = _layout?.photosBetween(
      position.pixels - screen,
      position.pixels + 2 * screen,
    );
    if (shown != null) {
      widget.pages.want(shown.first, shown.last);
    }
  }

  /// Opens the photo at [index]; closed again, the photo looked at last is in view.
  Future<void> _open(int index) async {
    var last = index;
    await Navigator.of(context).push(
      FullScreenRoute<void>(
        builder: (_) => PhotoViewer(
          session: widget.session,
          pages: widget.pages,
          initialIndex: index,
          onShown: (index) => last = index,
        ),
      ),
    );
    final layout = _layout;
    if (!mounted ||
        !_controller.hasClients ||
        layout == null ||
        last >= layout.photoCount) {
      return;
    }
    final position = _controller.position;
    final place = layout.placeOf(last);
    final screen = position.viewportDimension;
    if (place.scrollOffset < position.pixels ||
        place.scrollOffset + place.mainAxisExtent > position.pixels + screen) {
      _controller.jumpTo(
        (place.scrollOffset - (screen - place.mainAxisExtent) / 2).clamp(
          0,
          position.maxScrollExtent,
        ),
      );
    }
  }

  /// The layout for [width], worked out again only when something it depends on changed; the photo
  /// at the top stays there.
  TimelineLayout _layoutFor(BuildContext context, double width) {
    final months = [
      for (final month in widget.pages.months!.months)
        if (month.count > 0) month,
    ];
    final headingHeight =
        Spacing.large +
        heightOfLines(context, 1, _headingStyle(context)) +
        Spacing.small;
    final rightToLeft = Directionality.of(context) == TextDirection.rtl;
    final old = _layout;
    if (old != null &&
        identical(_laidOut, widget.pages.months) &&
        old.width == width &&
        old.headingHeight == headingHeight &&
        old.rightToLeft == rightToLeft) {
      return old;
    }
    final layout = TimelineLayout(
      months: months,
      width: width,
      maxTileWidth: Photos.maxTileWidth,
      gap: Photos.gap,
      headingHeight: headingHeight,
      rightToLeft: rightToLeft,
    );
    if (old != null && _controller.hasClients) {
      final position = _controller.position;
      if (position.hasPixels) {
        // Without notifying: this runs while the timeline is being laid out.
        position.correctPixels(layout.offsetFrom(old, position.pixels));
      }
    }
    _laidOut = widget.pages.months;
    _layout = layout;
    WidgetsBinding.instance.addPostFrameCallback((_) => _wantShown());
    return layout;
  }

  /// The months [_layout] was worked out for.
  PhotoMonths? _laidOut;

  TextStyle _headingStyle(BuildContext context) =>
      Theme.of(context).textTheme.titleMedium!;

  Widget _child(BuildContext context, TimelineLayout layout, int index) {
    final (:month, :photo) = layout.childAt(index);
    if (photo != null) {
      return PhotoTile(
        session: widget.session,
        photo: widget.pages.photoAt(photo),
        onTap: () => _open(photo),
      );
    }
    final date = layout.months[month].month;
    return Padding(
      padding: const EdgeInsetsDirectional.only(
        start: Spacing.medium,
        bottom: Spacing.small,
      ),
      child: Align(
        alignment: AlignmentDirectional.bottomStart,
        child: Semantics(
          header: true,
          child: Text(
            MaterialLocalizations.of(context)
                .formatMonthYear(DateTime(date.year, date.month)),
            style: _headingStyle(context),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final onLeft =
        isPhoneOrTablet() &&
        PreferencesScope.of(context).preferences.handedness == Handedness.left;
    final padding = MediaQuery.paddingOf(context);
    return Padding(
      padding: EdgeInsets.only(left: padding.left, right: padding.right),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final layout = _layoutFor(context, math.max(0, constraints.maxWidth));
          return Stack(
            children: [
              // The controller stays silent when only the length changes, which moves the handle.
              NotificationListener<ScrollMetricsNotification>(
                onNotification: (_) {
                  setState(() {});
                  return false;
                },
                child: ScrollConfiguration(
                  // The handle takes the place of a desktop's scroll bar.
                  behavior: ScrollConfiguration.of(context)
                      .copyWith(scrollbars: false),
                  child: CustomScrollView(
                    controller: _controller,
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsets.only(bottom: padding.bottom),
                        sliver: SliverGrid.builder(
                          gridDelegate: TimelineGridDelegate(layout),
                          itemCount: layout.childCount,
                          itemBuilder: (context, index) =>
                              _child(context, layout, index),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Positioned.fill(
                bottom: padding.bottom,
                child: MonthScrollThumb(
                  controller: _controller,
                  layout: layout,
                  onLeft: onLeft,
                  onDragging: _setDragging,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
