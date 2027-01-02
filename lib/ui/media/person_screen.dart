import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/video_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/detail_header.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/media/media_about.dart';
import 'package:bookserver/ui/media/media_cast_reviews.dart';
import 'package:bookserver/ui/media/media_image.dart';
import 'package:bookserver/ui/media/media_item_grid.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/sidebar_scaffold.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The page of someone in a cast of the book server's: their portrait and name, from the cast at
/// once, then the movies and shows they are in, the newest first, each with their part and
/// opening, playing and marked as in its library; and under them the others of the same name, who
/// may be the same person, each opening their own page.
class PersonScreen extends StatefulWidget {
  const PersonScreen({
    super.key,
    required this.place,
    required this.personId,
    required this.person,
  });

  final MediaPlace place;
  final int personId;
  final MediaPerson person;

  @override
  State<PersonScreen> createState() => _PersonScreenState();
}

class _PersonScreenState extends State<PersonScreen> {
  VideoPerson? _found;
  String? _errorKey;
  var _loading = true;

  /// Counts the loads asked for: an answer to any but the last one is out of date.
  var _loads = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _reload() {
    if (mounted) {
      setState(() => _loading = true);
      _load();
    }
  }

  Future<void> _load() async {
    final load = ++_loads;
    try {
      final found = await widget.place.session.authorized(
        (api, token) => VideoApi(api).person(token, widget.personId),
      );
      if (mounted && load == _loads) {
        setState(() {
          _found = found;
          _errorKey = null;
        });
      }
    } on Exception catch (error) {
      if (mounted && load == _loads) {
        setState(
          () => _errorKey = errorTextKey(error, CatalogScope.of(context)),
        );
      }
    } finally {
      if (mounted && load == _loads) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final place = widget.place;
    final person = _found?.person ?? widget.person;
    final titles = _found?.titles ?? const <PersonTitle>[];
    final sameName = _found?.sameName ?? const <MediaPerson>[];
    final padding = coverPagePadding(context);
    return SidebarScaffold(
      title: person.name,
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: context.t('home.reload'),
          onPressed: _loading ? null : _reload,
        ),
        place.userMenu(),
      ],
      sidebar: place.sidebar(),
      body: Stack(
        fit: StackFit.expand,
        children: [
          CustomScrollView(
            slivers: [
              SliverPadding(
                padding: padding.copyWith(bottom: 0),
                sliver: SliverToBoxAdapter(
                  child: DetailHeader(
                    picture: MediaCover(
                      mediaServers: place.mediaServers,
                      recordId: place.record.id,
                      path: person.image,
                      icon: Icons.person,
                    ),
                    title: person.name,
                    details: [
                      if (_errorKey case final errorKey?)
                        DetailsFailure(
                          errorKey: errorKey,
                          onReload: _loading ? null : _reload,
                        ),
                    ],
                    heading: titles.isEmpty
                        ? null
                        : context.t('media.person_titles'),
                  ),
                ),
              ),
              SliverPadding(
                padding: padding.copyWith(top: Spacing.small),
                sliver: SliverCoverGrid(
                  itemCount: titles.length,
                  withDetail: true,
                  itemBuilder: (_, index) => mediaPageCard(
                    context,
                    place,
                    titles[index].item,
                    detail: _parts(context, titles[index]),
                    onChanged: _reload,
                  ),
                ),
              ),
              if (sameName.isNotEmpty) ...[
                SliverPadding(
                  padding: padding.copyWith(top: 0, bottom: 0),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            context.t('media.person_same_name'),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        const Divider(),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: padding.copyWith(top: Spacing.small),
                  sliver: CastGrid(
                    place: place,
                    people: sameName,
                    onClosed: _reload,
                  ),
                ),
              ],
            ],
          ),
          if (_loading)
            const Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    );
  }

  /// Every part they have in [title], such as "Director, Writer"; null where none is named.
  static String? _parts(BuildContext context, PersonTitle title) {
    final parts = {for (final part in title.parts) ?personPart(context, part)};
    return parts.isEmpty ? null : parts.join(', ');
  }
}
