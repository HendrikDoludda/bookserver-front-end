import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/detail_header.dart';
import 'package:bookserver/ui/metadata_source.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// [item]'s title; a season or an episode the server knows only by its number goes by that.
String mediaTitle(BuildContext context, MediaItem item) =>
    switch ((item.title, item.kind, item.number)) {
      ('', MediaItemKind.season, 0) => context.t('media.season_specials'),
      ('', MediaItemKind.season, final number?) => context.t(
        'media.season_number',
        {'number': number},
      ),
      ('', MediaItemKind.episode, final number?) => context.t(
        'media.episode_number',
        {'number': number},
      ),
      (final title, _, _) => title,
    };

/// An episode's place in its show, such as S2·E3; its title where it has no numbers.
String episodeCode(BuildContext context, MediaItem episode) =>
    switch ((episode.season, episode.number)) {
      (final season?, final number?) => context.t('media.episode_code', {
        'season': season,
        'number': number,
      }),
      _ => mediaTitle(context, episode),
    };

/// [episode]'s season and number, then its title if it has one, as Next episode and Continue
/// watching name it.
String episodeName(BuildContext context, MediaItem episode) =>
    episode.season != null && episode.number != null && episode.title.isNotEmpty
    ? '${episodeCode(context, episode)} · ${episode.title}'
    : episodeCode(context, episode);

/// The critics' score as a percentage and the audience's out of 10, the first of each kind; null
/// when there is neither.
String? ratingsText(BuildContext context, List<MediaRating> ratings) {
  MediaRating? first(RatingKind kind) =>
      ratings.where((rating) => rating.kind == kind).firstOrNull;
  final parts = [
    if (first(RatingKind.critic) case final critic?)
      context.t('media.rating_critics', {
        'score': context.number((critic.score * 10).round()),
      }),
    if (first(RatingKind.audience) case final audience?)
      context.t('media.rating_audience', {
        'score': context.number((audience.score * 10).round() / 10),
      }),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// What is known about a movie, a show or an episode, under its title in its page's header:
/// [line], its ratings, [scores], [actions] — Play and the like, or why the details didn't load —
/// its tagline, its overview cut to its first lines until More, its genres, [collections], [credits], [file] and the
/// online source it all comes from.
class MediaAbout extends StatelessWidget {
  const MediaAbout({
    super.key,
    required this.details,
    this.line,
    this.scores,
    this.actions,
    this.collections,
    this.credits = const [],
    this.file,
  });

  /// Null until the server answers.
  final MediaDetails? details;
  final String? line;

  /// The users' own scores.
  final Widget? scores;
  final Widget? actions;

  /// Links to the collections it is in.
  final Widget? collections;

  /// Lines naming who made it — a show's network, a movie's directors and writers.
  final List<String> credits;
  final String? file;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final details = this.details;
    final line = this.line;
    final ratings = details == null
        ? null
        : ratingsText(context, details.ratings);
    final tagline = details?.tagline;
    final summary = details?.summary?.trim() ?? '';
    final genres = details?.genres ?? const [];
    final file = this.file;
    final subdued = TextStyle(color: theme.colorScheme.onSurfaceVariant);
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: Widths.reading),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.small,
          children: [
            if (line != null && line.isNotEmpty)
              Text(line, style: theme.textTheme.titleSmall),
            if (ratings != null) Text(ratings),
            ?scores,
            ?actions,
            if (tagline != null)
              Text(
                tagline,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontStyle: FontStyle.italic,
                ),
              ),
            if (summary.isNotEmpty) ExpandableText(summary),
            if (genres.isNotEmpty)
              Wrap(
                spacing: Spacing.small,
                runSpacing: Spacing.small,
                children: [
                  for (final genre in genres)
                    Chip(
                      label: Text(genre),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            ?collections,
            for (final credit in credits) Text(credit),
            if (file != null) Text(file, style: subdued),
            if (details?.source case final source?)
              SourceCredit(
                provider: source,
                entryId: details?.entryId,
                imdbId: details?.imdbId,
              ),
          ],
        ),
      ),
    );
  }
}

/// Why an item's details didn't load, with Reload under it.
class DetailsFailure extends StatelessWidget {
  const DetailsFailure({
    super.key,
    required this.errorKey,
    required this.onReload,
  });

  final String errorKey;

  /// Null while a load runs.
  final VoidCallback? onReload;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: Spacing.small,
    children: [
      Text(
        context.t(errorKey),
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
      FilledButton.tonal(
        onPressed: onReload,
        child: Text(context.t('home.reload')),
      ),
    ],
  );
}
