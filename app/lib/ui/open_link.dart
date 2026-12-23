import 'dart:convert';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../eink/eink_theme.dart';
import '../core/catalog.dart';
import '../core/daily_learning.dart';
import '../core/links.dart';
import '../core/toc.dart';
import '../l10n/strings.dart';
import '../state/library.dart';
import '../state/session.dart';
import '../state/settings.dart';

/// Opens an ArtScroll link the reader brought to the app — pasted, or
/// shared from another app (core/links.dart says why only those ways).
///
/// Takes its services rather than a context, since a shared link arrives
/// from outside any page: app.dart passes the app's own router and
/// messenger.
Future<void> openArtScrollLink(
  String text, {
  required Session session,
  required Settings settings,
  required LibraryState library,
  required GoRouter router,
  required ScaffoldMessengerState? messenger,
  required S t,
}) async {
  void say(String message) => messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 4)), snackBarAnimationStyle: einkSnack);

  final parse = parseArtScrollLink(text);
  final target = parse.target;
  if (target == null) {
    say(switch (parse.problem!) {
      LinkProblem.notALink => t.linkNotArtScroll,
      LinkProblem.unsupported => t.linkUnsupported,
      LinkProblem.unreadable => t.linkUnreadable,
    });
    return;
  }
  await openTarget(target, session: session, settings: settings, library: library, router: router, messenger: messenger, t: t);
}

/// Opens the place a link names, finding first which volume holds it when
/// the link does not say.
Future<void> openTarget(
  LinkTarget target, {
  required Session session,
  required Settings settings,
  required LibraryState library,
  required GoRouter router,
  required ScaffoldMessengerState? messenger,
  required S t,
}) async {
  void say(String message) => messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 4)), snackBarAnimationStyle: einkSnack);

  final known = target.sku != null && session.catalog.volumeBySku(target.sku!) != null;
  if (known && target.file == null) {
    router.push(Place(sku: target.sku!, file: '').route);
    return;
  }

  var place = known ? Place(sku: target.sku!, file: target.file!, anchor: target.ids.join(' ')) : null;
  if (place == null && target.file != null) {
    messenger?.showSnackBar(SnackBar(content: Text(t.openingLink), duration: const Duration(seconds: 8)), snackBarAnimationStyle: einkSnack);
    place = await _findTalmudPage(target, session, settings, library);
  }
  messenger?.hideCurrentSnackBar();
  if (place == null) {
    say(t.linkBookUnknown);
    return;
  }
  router.push(place.route);
}

/// Where the free edition has [book], for an account that does not: at the
/// page [file] is, for a daf; else at its start. Null when it has it not.
Place? freeInstead(Catalog catalog, CatalogBook book, String? file) {
  final free = catalog.sibling(book, freeLang);
  if (free == null || !catalog.books.contains(free)) return null;
  final daf = file == null ? null : RegExp(r'^tal-bav-(?:eng|heb)-([a-z_]+)-(\d{3}[ab])').firstMatch(file);
  return Place(sku: free.volumes.first.sku, file: daf == null ? '' : 'tal-bav-sef-${daf[1]}-${daf[2]}.xml', cat: book.category);
}

const _editionLangs = {'eng': 'english', 'heb': 'hebrew', 'vil': 'vilna', 'sef': freeLang};

/// A Talmud page the link named without its volume (every `/page/` link):
/// the tractate and daf are in the file's name, the catalog says which
/// volumes hold the tractate, and each volume's contents settle which holds
/// the page — a daf at a volume's edge is printed in both.
/// The same daf as [file] (a Talmud file of any edition) in the first of
/// [langs] the account can open, or null. Only volumes whose contents could
/// be read count: this is for moving a reader somewhere that will open.
Future<Place?> talmudPageIn(String file, List<String> langs, Session session, Settings settings, LibraryState library) =>
    _findTalmudPage(LinkTarget(file: file), session, settings, library, only: langs);

Future<Place?> _findTalmudPage(LinkTarget target, Session session, Settings settings, LibraryState library, {List<String>? only}) async {
  final parts = talmudFile(target.file!);
  if (parts == null) return null;
  final catalog = session.catalog;
  final categoryId = parts.talmud == 'bav' ? 'talmud-bavli' : 'talmud-yerushalmi';
  final named = _editionLangs[parts.edition]!;
  final anchor = target.ids.join(' ');

  // The editions to try, best first. A bare page link opens first in the
  // edition this shelf is read in, as the official app does with its
  // `-vil-` placeholder; a link to particular elements keeps its own, since
  // only that file has those ids. Then the link's own edition, then the
  // rest: not every tractate is on every edition's shelf, the Yerushalmi's
  // Vilna pages belong to its Hebrew volumes, and an edition the store
  // refuses is passed over, as daily learning does (ui/learning.dart).
  final langs = catalog.languagesIn(categoryId);
  final preferred = target.ids.isEmpty ? settings.langFor(categoryId, langs, catalog.ownedLangs(categoryId, library.access)) : null;
  final order = only?.toSet() ?? <String>{?preferred, named, 'hebrew', 'english', if (langs.contains(freeLang)) freeLang, 'vilna'};

  Place? likely;
  var unseen = false;
  for (final lang in order) {
    final code = _editionLangs.entries.where((e) => e.value == lang).firstOrNull?.key;
    if (code == null) continue;
    final book = talmudBook(catalog, categoryId, lang, parts.tractate);
    if (book == null || book.volumes.isEmpty) continue;
    final file = target.file!.replaceFirst(RegExp('^tal-${parts.talmud}-[a-z]+-'), 'tal-${parts.talmud}-$code-');
    final first = parts.daf == null ? null : Catalog.volumeCovering(book, parts.daf!);
    // Where the page most likely is, should no contents be readable: the
    // link's own edition if it has the tractate, else the first that does.
    if (likely == null || lang == named) {
      likely = Place(sku: (first ?? book.volumes.first).sku, file: file, anchor: anchor);
    }
    // Every volume is asked, whatever was learned before: a book bought
    // since a refusal would otherwise never open from a link. (Only the
    // background downloads go by what was learned: LibraryState.access.)
    for (final v in [?first, ...book.volumes.where((v) => v != first)]) {
      try {
        final toc = TocEntry.listFrom(jsonDecode(await session.contents(v.sku)) as List);
        library.noteAccess(v.sku, true);
        if (toc.any((e) => e.filename == file)) return Place(sku: v.sku, file: file, anchor: anchor);
      } catch (e) {
        if (LibraryState.isRefusal(e)) library.noteAccess(v.sku, false);
        unseen = true;
      }
    }
  }
  // Every volume's contents read, and none has the page: it is not here.
  // Otherwise the likeliest place, where the reader says why it cannot open.
  return unseen && only == null ? likely : null;
}

/// The tractate a Talmud file names (`bava_kamma`), in one edition of a
/// shelf. The file's spelling is the catalog's slug more often than not;
/// where it is not (the Yerushalmi's `moed-kattan`, a volume binding several
/// tractates) the title matching daily learning uses finds it.
CatalogBook? talmudBook(Catalog catalog, String categoryId, String lang, String tractate) {
  final shelf = catalog.inCategory(categoryId, lang);
  final slug = tractate.replaceAll('_', '-');
  final loose = _loose(slug);
  return shelf.where((b) => b.slug == slug).firstOrNull ??
      shelf.where((b) => _loose(b.slug) == loose).firstOrNull ??
      pickBook(shelf, tractate.replaceAll('_', ' ')) ??
      shelf.where((b) => b.slug.split('-').contains(slug)).firstOrNull;
}

/// A slug without the spellings that vary between the publisher's files and
/// its catalog: a final h (`avodah`, `avoda`) and doubled letters (`katan`,
/// `kattan`).
String _loose(String slug) =>
    slug.split('-').map((w) => w.replaceFirst(RegExp(r'h$'), '')).join('-').replaceAllMapped(RegExp(r'(.)\1+'), (m) => m[1]!);
