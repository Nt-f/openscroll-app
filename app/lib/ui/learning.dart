import 'dart:convert';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../eink/eink_theme.dart';
import '../core/catalog.dart';
import '../core/daily_learning.dart';
import '../core/toc.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../state/library.dart';
import '../l10n/strings.dart';

/// Resolves a daily reading to the volume and section that hold it, and opens
/// the reader there — tracking it, so finishing it can be marked.
///
/// A review tracks it under its own [learn] id and [label] instead, so
/// finishing it ticks the review and not the day; with [track] off, the
/// reader just opens there.
Future<void> openReading(BuildContext context, Category category, DailyReading reading, {String? learn, String? label, bool track = true}) async {
  final messenger = ScaffoldMessenger.of(context);
  final router = GoRouter.of(context);
  final t = context.t;

  messenger.showSnackBar(SnackBar(content: Text(t.finding(reading.reference)), duration: const Duration(seconds: 8)), snackBarAnimationStyle: einkSnack);
  // If no edition opens, the first is shown and the reader says why.
  final found = await findReading(context, category, reading);
  final book = found.book, volume = found.volume;
  final file = found.entries.firstOrNull?.filename;
  final until = found.entries.lastOrNull?.filename;
  if (book == null || volume == null) {
    messenger.hideCurrentSnackBar();
    router.go('/library/${category.id}');
    return;
  }
  messenger.hideCurrentSnackBar();
  final query = <String, String>{
    'cat': category.id,
    'file': ?file,
    if (track) ...{
      'learn': learn ?? reading.calendar,
      'label': label ?? '${reading.label}: ${reading.reference}',
      'until': ?until,
    },
  };
  router.push(Uri(path: '/read/${volume.sku}', queryParameters: query).toString());
}

/// The volume and sections that hold [reading], in the edition the reader
/// would open: what [openReading] opens, and what a printout prints.
Future<ResolvedReading> findReading(BuildContext context, Category category, DailyReading reading) {
  final session = context.read<Session>();
  final catalog = session.catalog;
  final settings = context.read<Settings>();
  final library = context.read<LibraryState>();

  // The editions to try, best first: the one this shelf shows (chosen, or one
  // the account is known to open), then the others the account can open,
  // then the rest. An edition the store refuses is skipped (and remembered),
  // so a reader with only the free Vilna pages lands on them, not on an
  // English volume that cannot open.
  final langs = catalog.languagesIn(category.id);
  final owned = catalog.ownedLangs(category.id, library.access);
  final editions = editionOrder(langs, settings.langFor(category.id, langs, owned), owned);

  return resolveReading(
    catalog,
    category,
    reading,
    editions: editions,
    contents: (sku) async => TocEntry.listFrom(jsonDecode(await session.contents(sku)) as List),
    onOpened: (sku) => library.noteAccess(sku, true),
    onError: (sku, e) {
      if (LibraryState.isRefusal(e)) library.noteAccess(sku, false);
    },
  );
}

