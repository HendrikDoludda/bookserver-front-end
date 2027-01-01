import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/media/media_image.dart';
import 'package:bookserver/ui/open_link.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// What a media page shows under its header, each a tab once there are two.
enum MediaSection { episodes, cast, reviews }

/// Keeps a media page's sections and the tabs between them: a new [TabController] whenever the
/// sections change, as they do once the page loads, the tab shown kept where it still is.
mixin MediaSectionTabs<T extends StatefulWidget> on State<T>, TickerProvider {
  var _sections = const <MediaSection>[];
  TabController? _tabs;

  /// The section shown: the tab chosen, or the only one; null without any.
  MediaSection? get section => switch (_tabs) {
    final tabs? => _sections[tabs.index],
    null => _sections.firstOrNull,
  };

  /// Sets the sections, to be called inside `setState`.
  void showSections(List<MediaSection> sections) {
    if (listEquals(sections, _sections)) {
      return;
    }
    final shown = section;
    final old = _tabs;
    _sections = sections;
    _tabs = sections.length < 2
        ? null
        : (TabController(
            length: sections.length,
            vsync: this,
            initialIndex: sections.contains(shown)
                ? sections.indexOf(shown!)
                : 0,
          )..addListener(_tabChanged));
    if (old != null) {
      old.removeListener(_tabChanged);
      // The tab bar lets go of it in the frame this change builds.
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  void _tabChanged() => setState(() {});

  /// The tabs, for the header; null with fewer than two sections.
  Widget? sectionTabs(BuildContext context) => switch (_tabs) {
    final tabs? => TabBar(
      controller: tabs,
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      tabs: [
        for (final section in _sections)
          Tab(text: context.t(_titleKey(section))),
      ],
    ),
    null => null,
  };

  /// The only section's title, for the header's heading; null without exactly one.
  String? sectionHeading(BuildContext context) =>
      _sections.length == 1 ? context.t(_titleKey(_sections.single)) : null;

  static String _titleKey(MediaSection section) => switch (section) {
    MediaSection.episodes => 'media.episodes',
    MediaSection.cast => 'media.cast',
    MediaSection.reviews => 'media.reviews',
  };

  @override
  void dispose() {
    _tabs?.dispose();
    super.dispose();
  }
}

/// [people] as portraits in a cover grid, each with their name and the character they play, or
/// their job.
class CastGrid extends StatelessWidget {
  const CastGrid({
    super.key,
    required this.mediaServers,
    required this.recordId,
    required this.people,
  });

  final MediaServersController mediaServers;
  final String recordId;
  final List<MediaPerson> people;

  @override
  Widget build(BuildContext context) => SliverCoverGrid(
    itemCount: people.length,
    withDetail: true,
    itemBuilder: (context, index) {
      final person = people[index];
      return CoverCard(
        cover: MediaCover(
          mediaServers: mediaServers,
          recordId: recordId,
          path: person.image,
          icon: Icons.person,
        ),
        name: person.name,
        detail: _part(context, person),
        onTap: null,
        button: false,
      );
    },
  );

  static String? _part(BuildContext context, MediaPerson person) =>
      switch (person.kind) {
        PersonKind.director => context.t('media.job_director'),
        PersonKind.writer => context.t('media.job_writer'),
        PersonKind.producer => context.t('media.job_producer'),
        PersonKind.creator => context.t('media.job_creator'),
        PersonKind.actor ||
        PersonKind.guestStar ||
        PersonKind.other => person.role,
      };
}

/// A critic's review: who wrote it and where, whether Rotten Tomatoes counts it fresh, its text,
/// and Read the review, which opens the whole of it outside the app through [openLink].
class ReviewCard extends StatelessWidget {
  const ReviewCard({
    super.key,
    required this.review,
    this.openLink = openExternally,
  });

  final MediaReview review;
  final OpenLink openLink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subdued = TextStyle(color: theme.colorScheme.onSurfaceVariant);
    final link = review.link;
    final fresh = review.fresh;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(Spacing.medium),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.small,
          children: [
            Row(
              spacing: Spacing.small,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(review.critic, style: theme.textTheme.titleSmall),
                      if (review.publication case final publication?)
                        Text(publication, style: subdued),
                    ],
                  ),
                ),
                if (fresh != null)
                  Row(
                    spacing: Spacing.small,
                    children: [
                      Icon(
                        fresh
                            ? Icons.thumb_up_outlined
                            : Icons.thumb_down_outlined,
                        size: 18,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      Text(
                        context.t(
                          fresh ? 'media.review_fresh' : 'media.review_rotten',
                        ),
                        style: subdued,
                      ),
                    ],
                  ),
              ],
            ),
            Text(review.text),
            // The adapters keep only https links; a page never opens another kind.
            if (link != null && link.isScheme('https'))
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  icon: const Icon(Icons.open_in_new),
                  label: Text(context.t('media.review_read')),
                  onPressed: () => openLink(link),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// [reviews] one under the other, each on its own card, no wider than reading text.
class ReviewList extends StatelessWidget {
  const ReviewList({super.key, required this.reviews});

  final List<MediaReview> reviews;

  @override
  Widget build(BuildContext context) => SliverList.builder(
    itemCount: reviews.length,
    itemBuilder: (context, index) => Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: Widths.reading),
        child: ReviewCard(review: reviews[index]),
      ),
    ),
  );
}
