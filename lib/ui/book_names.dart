import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:flutter/widgets.dart';

/// Years of release: one year, the first and the last, or the first alone while there is no last;
/// null without a first.
String? releaseYears(BuildContext context, int? start, int? end) =>
    switch ((start, end)) {
      (final start?, final end?) when start == end => context.number(start),
      (final start?, final end?) => context.t('browse.years', {
        'start': context.number(start),
        'end': context.number(end),
      }),
      (final start?, null) => context.t('browse.year_from', {
        'start': context.number(start),
      }),
      _ => null,
    };

/// A book's name within its series: its volume and chapter, or its title when it has neither —
/// its display title, else the one its file name gives.
String bookName(BuildContext context, Book book) =>
    numbersName(context, book.volume, book.chapter) ?? book.shownTitle;

/// A book's [volume] and [chapter] as its name in its series says them, such as "Volume 3"; null
/// when it has neither.
String? numbersName(BuildContext context, int? volume, num? chapter) =>
    switch ((volume, chapter)) {
      (final volume?, final chapter?) => context.t('browse.volume_chapter', {
        'volume': context.number(volume),
        'chapter': context.number(chapter),
      }),
      (final volume?, null) => context.t('browse.volume', {
        'number': context.number(volume),
      }),
      (null, final chapter?) => context.t('browse.chapter', {
        'number': context.number(chapter),
      }),
      (null, null) => null,
    };
