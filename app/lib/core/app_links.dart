import 'links.dart' show safeFile, safeId, safeSku;

/// OpenScroll's own links: what the widgets, shortcuts, App Intents and
/// AppFunctions open, and what a shared passage carries.
///
/// Two spellings of one thing:
///
///  * `https://openscroll.ink/app/#/read/SKU?file=…`, the one to give anyone:
///    it opens the app where that is installed, the web reader where it is not;
///  * `openscroll://read/SKU?file=…`, for the app's own widgets and shortcuts.
///
/// A link can come from any app or page, so nothing in one is passed on as
/// it is: only pages named here open, each with only the parameters it
/// knows, in the shapes they have. No link does anything but show a page.

/// The public address of the web reader, which the installed apps also open.
const webHome = 'https://openscroll.ink/app/';
const _webHosts = {'openscroll.ink', 'www.openscroll.ink'};

/// What a link asks for.
sealed class AppLink {
  const AppLink();
}

/// A page of the app, as the router names it.
class PageLink extends AppLink {
  const PageLink(this.route);
  final String route;
  @override
  String toString() => 'PageLink($route)';
}

/// A day's learning in a programme.
class LearnLink extends AppLink {
  const LearnLink(this.calendar, this.day);
  final String calendar;
  final DateTime day;
  @override
  String toString() => 'LearnLink($calendar $day)';
}

/// The place last read.
class ContinueLink extends AppLink {
  const ContinueLink();
}

/// A daf by name, in whichever edition the reader reads.
class DafLink extends AppLink {
  const DafLink(this.tractate, this.daf, this.side);

  /// As the publisher's files spell it: `bava_kamma`.
  final String tractate;
  final int daf;
  final String side;

  /// The page's file in the Vilna edition; the reader's own edition is found
  /// from it (ui/open_link.dart).
  String get file => 'tal-bav-vil-$tractate-${'$daf'.padLeft(3, '0')}$side.xml';
  @override
  String toString() => 'DafLink($tractate $daf$side)';
}

/// The Bavli's tractates as the files spell them, with how each is said.
const tractates = {
  'berachos': 'Berachos', 'shabbos': 'Shabbos', 'eruvin': 'Eruvin', 'pesachim': 'Pesachim', 'shekalim': 'Shekalim', //
  'yoma': 'Yoma', 'succah': 'Succah', 'beitzah': 'Beitzah', 'rosh_hashanah': 'Rosh Hashanah', 'taanis': 'Taanis',
  'megillah': 'Megillah', 'moed_katan': 'Moed Katan', 'chagigah': 'Chagigah', 'yevamos': 'Yevamos', 'kesubos': 'Kesubos',
  'nedarim': 'Nedarim', 'nazir': 'Nazir', 'sotah': 'Sotah', 'gittin': 'Gittin', 'kiddushin': 'Kiddushin',
  'bava_kamma': 'Bava Kamma', 'bava_metzia': 'Bava Metzia', 'bava_basra': 'Bava Basra', 'sanhedrin': 'Sanhedrin',
  'makkos': 'Makkos', 'shevuos': 'Shevuos', 'avodah_zarah': 'Avodah Zarah', 'horayos': 'Horayos', 'zevachim': 'Zevachim',
  'menachos': 'Menachos', 'chullin': 'Chullin', 'bechoros': 'Bechoros', 'arachin': 'Arachin', 'temurah': 'Temurah',
  'kereisos': 'Kereisos', 'meilah': 'Meilah', 'kinnim': 'Kinnim', 'tamid': 'Tamid', 'middos': 'Middos', 'niddah': 'Niddah',
};

const _continue = ContinueLink();

/// Pages with nothing to them but their address.
const _plain = {'library', 'saved', 'downloads', 'settings', 'chazarah', 'stats', 'print', 'schedules'};

/// Reads [link]; null for one that is not OpenScroll's or names nothing here.
AppLink? parseAppLink(String? link) {
  if (link == null || link.length > 2000) return null;
  final uri = Uri.tryParse(link.trim());
  if (uri == null) return null;
  try {
    if (uri.scheme == 'openscroll') {
      return _page([uri.host, ...uri.pathSegments], uri.queryParameters);
    }
    if (uri.scheme != 'https' || !_webHosts.contains(uri.host) || uri.hasPort && uri.port != 443) return null;
    if (uri.pathSegments.firstOrNull != 'app') return null;
    // The web reader's pages are after the '#'.
    final page = Uri.tryParse(uri.fragment.isEmpty ? '/' : uri.fragment);
    return page == null || page.hasScheme || page.hasAuthority ? null : _page(page.pathSegments, page.queryParameters);
  } catch (_) {
    // Broken percent-encoding.
    return null;
  }
}

AppLink? _page(List<String> path, Map<String, String> query) {
  final parts = [for (final p in path) if (p.isNotEmpty) p];
  if (parts.isEmpty) return const PageLink('/');
  final rest = parts.skip(1).toList();
  switch (parts.first) {
    case 'today' when rest.isEmpty:
      return const PageLink('/');
    case 'continue' when rest.isEmpty:
      return _continue;
    case 'learn' when rest.isEmpty:
      final cal = query['cal'] ?? '', day = DateTime.tryParse(query['day'] ?? '');
      if (!RegExp(r'^[A-Za-z0-9:_-]{1,80}$').hasMatch(cal)) return null;
      final on = day ?? DateTime.now();
      return LearnLink(cal, DateTime(on.year, on.month, on.day));
    case 'search' when rest.isEmpty:
      return _search(query['q']);
    case 'library' when rest.isEmpty && query['q'] != null:
      return _search(query['q']);
    case 'library' when rest.length == 1 || rest.length == 2:
      return rest.every(_slug.hasMatch) ? PageLink('/library/${rest.join('/')}') : null;
    case 'daf':
      return _daf(rest.isNotEmpty ? rest[0] : query['tractate'], rest.length > 1 ? rest[1] : query['daf']);
    case 'read' when rest.length == 1 && safeSku(rest[0]):
      return _read(rest[0], query);
    case final name when rest.isEmpty && _plain.contains(name):
      // A schedule's list is on Today; it has no page of its own.
      return PageLink(name == 'schedules' ? '/' : '/$name');
  }
  return null;
}

final _slug = RegExp(r'^[a-z0-9][a-z0-9-]{0,80}$');

AppLink _search(String? q) {
  final words = (q ?? '').replaceAll(RegExp(r'[\x00-\x1f]'), ' ').trim();
  if (words.isEmpty) return const PageLink('/library');
  return PageLink(Uri(path: '/library', queryParameters: {'q': words.length > 120 ? words.substring(0, 120) : words}).toString());
}

AppLink? _read(String sku, Map<String, String> query) {
  final file = query['file'], at = query['at'], cat = query['cat'];
  if (file != null && !safeFile(file)) return null;
  final ids = [for (final id in (at ?? '').split(' ')) if (safeId(id)) id];
  final kept = {
    'file': ?file,
    if (ids.isNotEmpty) 'at': ids.join(' '),
    if (cat != null && _slug.hasMatch(cat)) 'cat': cat,
  };
  // Never `learn` or `until`: those tick a day off as learned.
  return PageLink(Uri(path: '/read/$sku', queryParameters: kept.isEmpty ? null : kept).toString());
}

AppLink? _daf(String? tractate, String? daf) {
  final name = tractateNamed(tractate ?? '');
  final m = RegExp(r'^0*(\d{1,3})\s*([abאב.:]?)').firstMatch((daf ?? '').trim().toLowerCase());
  if (name == null || m == null) return null;
  final n = int.parse(m[1]!);
  if (n < 2 || n > 180) return null;
  return DafLink(name, n, const {'b', 'ב', ':'}.contains(m[2]) ? 'b' : 'a');
}

/// The tractate [said] names, however it is spelled out: `Bava Kamma`,
/// `bava-kamma`, `bava_kamma`.
String? tractateNamed(String said) {
  final key = said.trim().toLowerCase().replaceAll(RegExp(r'[\s-]+'), '_');
  return tractates.containsKey(key) ? key : null;
}

/// [route] as a link for this device's own widgets and shortcuts.
String deviceLink(String route) => 'openscroll://${route.replaceFirst(RegExp('^/+'), '')}';
