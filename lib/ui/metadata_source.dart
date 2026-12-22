import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/open_link.dart';
import 'package:material_ui/material_ui.dart';

/// The licence Wikipedia's text and Metron's data come under.
final _ccBySa = Uri.parse('https://creativecommons.org/licenses/by-sa/4.0/');

/// The licence MusicBrainz's genres come under.
final _ccByNcSa = Uri.parse(
  'https://creativecommons.org/licenses/by-nc-sa/4.0/',
);

/// The online source the server calls [name], named as it writes its name itself; [name] as it is
/// for one this version of the app doesn't know.
String sourceName(BuildContext context, String name) {
  final key = switch (name) {
    'anilist' => 'browse.provider_anilist',
    'comicvine' => 'browse.provider_comicvine',
    'mangadex' => 'browse.provider_mangadex',
    'mangaupdates' => 'browse.provider_mangaupdates',
    'metron' => 'browse.provider_metron',
    'musicbrainz' => 'browse.provider_musicbrainz',
    'openlibrary' => 'browse.provider_openlibrary',
    'wikidata' => 'browse.provider_wikidata',
    _ => null,
  };
  return key == null ? name : context.t(key);
}

/// The website of the online source the server calls [name]; null for one this version of the app
/// doesn't know.
Uri? sourceSite(String name) => switch (name) {
  'anilist' => Uri.parse('https://anilist.co'),
  'comicvine' => Uri.parse('https://comicvine.gamespot.com'),
  'mangadex' => Uri.parse('https://mangadex.org'),
  'mangaupdates' => Uri.parse('https://www.mangaupdates.com'),
  'metron' => Uri.parse('https://metron.cloud'),
  'musicbrainz' => Uri.parse('https://musicbrainz.org'),
  'openlibrary' => Uri.parse('https://openlibrary.org'),
  'wikidata' => Uri.parse('https://www.wikidata.org'),
  _ => null,
};

/// The page of the online source the server calls [name] where a signed-in account makes or shows
/// its key; null for one that takes none, or that this version of the app doesn't know.
Uri? sourceKeyPage(String name) => switch (name) {
  'comicvine' => Uri.parse('https://comicvine.gamespot.com/api/'),
  'metron' => Uri.parse('https://metron.cloud/accounts/tokens/'),
  _ => null,
};

/// Where a series' or an album's details came from, under them: "Details from {source}", opening
/// the source's website, and for Wikidata's, Metron's and MusicBrainz's the licence their texts
/// come under, opening it.
class SourceCredit extends StatelessWidget {
  const SourceCredit({
    super.key,
    required this.provider,
    this.openLink = openExternally,
  });

  /// The server's name of the source.
  final String provider;
  final OpenLink openLink;

  @override
  Widget build(BuildContext context) {
    final licence = switch (provider) {
      'wikidata' => (key: 'browse.wikipedia_licence', link: _ccBySa),
      'metron' => (key: 'browse.metron_licence', link: _ccBySa),
      'musicbrainz' => (key: 'browse.musicbrainz_licence', link: _ccByNcSa),
      _ => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Link(
          text: context.t('browse.details_from', {
            'provider': sourceName(context, provider),
          }),
          link: sourceSite(provider),
          openLink: openLink,
        ),
        if (licence != null)
          _Link(
            text: context.t(licence.key),
            link: licence.link,
            openLink: openLink,
          ),
      ],
    );
  }
}

/// [text] in small type, opening [link] when tapped; plain text without one.
class _Link extends StatelessWidget {
  const _Link({required this.text, required this.link, required this.openLink});

  final String text;
  final Uri? link;
  final OpenLink openLink;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    final link = this.link;
    if (link == null) {
      return Text(text, style: style);
    }
    return TextButton(
      style: TextButton.styleFrom(
        padding: EdgeInsets.zero,
        minimumSize: Size.zero,
        alignment: AlignmentDirectional.centerStart,
        textStyle: style,
      ),
      onPressed: () => openLink(link),
      child: Text(text),
    );
  }
}
