import 'references.dart';

/// Links to the ArtScroll Digital Library, read without claiming them.
///
/// The official app owns `artscroll://` and app links for app.artscroll.com;
/// registering either here would fight it for every tap and look like an
/// impersonation. So a link reaches OpenScroll only because the reader chose
/// to bring it — pasted into the library's search, or shared to the app —
/// and this file turns its text into a place.
///
/// What the official app's own handler accepts (and so what links in the
/// wild look like), all three spellings going down one path:
///
///  * `https://app.artscroll.com/…`, `https://appstage.artscroll.com/…`
///    and `artscroll://artscroll/…`;
///  * `/page/<rxmlpage>` — a page of Talmud, the file `<rxmlpage>.xml`;
///  * `/extref/<key>=<value>;<key>=<value>…` — the attributes of an
///    `<extref>` citation (`category`, `rxmlpage`, `rid`, `book`,
///    `filename`, `link-type`, …), so it reads as one (core/references.dart).
///
/// Assumed, because nothing in the official app writes these links (they
/// come from the publisher's emails and site): which of those keys a real
/// link carries. So the reading is tolerant — `&` as well as `;`, a
/// `?query` as well as the path, percent-encoding, and the plain names one
/// might expect (`sku`, `file`, `page_id`, `phrase`, `id`) for the
/// publisher's own — and anything it cannot place says so instead of
/// guessing.
///
/// `https://appstore.artscroll.com/Books/<id>.html` is what the official
/// app appends to text it shares. That the id is the volume's sku is
/// assumed (the official app fills it from the volume's own `id`); it is
/// opened only if the catalog knows it, at the volume's start, since the
/// shared text says nothing of the passage that machines can read.

/// Why a piece of text is not a place OpenScroll can open.
enum LinkProblem {
  /// Not an ArtScroll library link at all.
  notALink,

  /// A link to the store, a web page, Sefaria: nothing to read here.
  unsupported,

  /// An ArtScroll link whose target cannot be read out of it.
  unreadable,
}

/// Where a link points: a volume (when it names one), a file, and the
/// elements to land on. [sku] may be missing — a `/page/` link names only
/// the page — and is then found from the catalog (ui/open_link.dart).
class LinkTarget {
  const LinkTarget({this.sku, this.file, this.ids = const [], this.category});

  final String? sku;
  final String? file;
  final List<String> ids;

  /// The `<extref>` category the link gave (talmud, sefarim, tanach, …).
  final String? category;

  @override
  String toString() => 'LinkTarget($sku, $file, $ids, $category)';
}

/// A parse: a [target], or the [problem] that stopped it.
class LinkParse {
  const LinkParse.ok(LinkTarget this.target) : problem = null;
  const LinkParse.failed(LinkProblem this.problem) : target = null;

  final LinkTarget? target;
  final LinkProblem? problem;
}

const _webHosts = {'app.artscroll.com', 'appstage.artscroll.com'};
const _storeHost = 'appstore.artscroll.com';

/// The first ArtScroll link in [text] — shared text is prose ("Pesachim 2a
/// … From the ArtScroll Digital Library") with the link somewhere in it.
String? findArtScrollLink(String text) {
  final candidates = RegExp(r'''(?:https?|artscroll)://[^\s<>"']+''', caseSensitive: false);
  for (final m in candidates.allMatches(text)) {
    // Trailing punctuation belongs to the sentence, not the link.
    final link = m[0]!.replaceFirst(RegExp(r'[.,;:!?)\]]+$'), '');
    if (_isArtScroll(Uri.tryParse(link))) return link;
  }
  return null;
}

/// Whether [text] holds an ArtScroll link worth offering to open.
bool looksLikeArtScrollLink(String text) => findArtScrollLink(text) != null;

/// Hosts are matched exactly: links now arrive from any app, and
/// `app.artscroll.com.example.net` is not ArtScroll's.
bool _isArtScroll(Uri? uri) {
  if (uri == null) return false;
  final scheme = uri.scheme.toLowerCase();
  final host = uri.host.toLowerCase();
  if (scheme == 'artscroll') return host == 'artscroll';
  if (scheme != 'https' && scheme != 'http') return false;
  return _webHosts.contains(host) || host == _storeHost;
}

/// Reads an ArtScroll link out of [text] (a bare link, or text holding one).
LinkParse parseArtScrollLink(String text) {
  final link = findArtScrollLink(text.trim());
  if (link == null) return const LinkParse.failed(LinkProblem.notALink);
  try {
    return _parse(Uri.parse(link), link);
  } catch (_) {
    return const LinkParse.failed(LinkProblem.unreadable);
  }
}

LinkParse _parse(Uri uri, String raw) {
  final host = uri.host.toLowerCase();
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if (segments.isEmpty) return const LinkParse.failed(LinkProblem.unsupported);

  if (host == _storeHost) {
    // /Books/<SKU>.html: a volume, nothing more.
    if (segments.length == 2 && segments[0].toLowerCase() == 'books') {
      final sku = segments[1].replaceFirst(RegExp(r'\.html?$', caseSensitive: false), '');
      if (_safeSku(sku)) return LinkParse.ok(LinkTarget(sku: sku));
    }
    return const LinkParse.failed(LinkProblem.unsupported);
  }

  final kind = segments.first.toLowerCase();
  final fields = <String, String>{};
  if (kind == 'page') {
    // The official app reads a /page/ link as Talmud, the page its second
    // segment.
    fields['category'] = 'talmud';
    if (segments.length > 1) fields['rxmlpage'] = segments[1];
  } else if (kind == 'extref') {
    // Everything after `/extref/`, not path segments: a value may itself
    // hold a `/` (a `uri` attribute does).
    final at = raw.toLowerCase().indexOf('/extref/');
    var rest = at < 0 ? '' : raw.substring(at + '/extref/'.length);
    final hash = rest.indexOf('#');
    if (hash >= 0) rest = rest.substring(0, hash);
    final question = rest.indexOf('?');
    if (question >= 0) rest = rest.substring(0, question);
    // A link encoded whole, by a mail client or a share sheet, has its
    // separators encoded too.
    if (!rest.contains('=')) rest = _decode(rest);
    fields.addAll(_pairs(rest));
  } else {
    // The store, the account pages, the purchase flows: the official app's
    // business, not a place in a book.
    return const LinkParse.failed(LinkProblem.unsupported);
  }
  // A query string, in case a link spells its fields that way instead.
  for (final e in uri.queryParameters.entries) {
    fields.putIfAbsent(e.key, () => e.value);
  }
  return _target(_canonical(fields));
}

/// `key=value` pairs split on `;` (the publisher's) or `&`.
Map<String, String> _pairs(String text) {
  final out = <String, String>{};
  for (final part in text.split(RegExp('[;&]'))) {
    if (part.isEmpty) continue;
    final eq = part.indexOf('=');
    final key = _decode(eq < 0 ? part : part.substring(0, eq)).trim();
    final value = eq < 0 ? '' : _decode(part.substring(eq + 1).replaceAll('+', ' ')).trim();
    if (key.isNotEmpty) out.putIfAbsent(key, () => value);
  }
  return out;
}

String _decode(String value) {
  try {
    return Uri.decodeComponent(value);
  } catch (_) {
    return value;
  }
}

/// Plain names one might give the fields, mapped onto the `<extref>`
/// attribute each stands for. The publisher's own names win.
const _aliases = {
  'book': ['book', 'sku', 'SKU'],
  'rxmlpage': ['rxmlpage', 'XMLID', 'xmlid', 'page', 'page_id', 'pageid', 'file'],
  'filename': ['filename'],
  'rid': ['rid', 'id', 'phrase', 'phrase_id', 'at'],
};

Map<String, String> _canonical(Map<String, String> fields) {
  final out = Map<String, String>.of(fields);
  for (final MapEntry(key: name, value: spellings) in _aliases.entries) {
    for (final s in spellings) {
      final v = fields[s];
      if (v != null && v.isNotEmpty) {
        out[name] = v;
        break;
      }
    }
  }
  // A page named as a file is still the page.
  final page = out['rxmlpage'];
  if (page != null) out['rxmlpage'] = page.replaceFirst(RegExp(r'\.xml$', caseSensitive: false), '');
  return out;
}

LinkParse _target(Map<String, String> fields) {
  final linkType = fields['link-type'];
  // A web page or a Sefaria text is not ours to open, and a link from
  // anywhere must never launch a browser by itself.
  if (linkType == 'web' || linkType == 'sefaria' || fields['category'] == 'apppdf') {
    return const LinkParse.failed(LinkProblem.unsupported);
  }
  final category = fields['category'];
  // An epub chapter is named by its file, not an XML page.
  final named = fields['filename'];
  final epub = category == 'epub' && named != null && named.isNotEmpty;
  final reference = referenceFromAttributes(epub ? {'rxmlpage': named, ...fields} : fields);
  if (reference == null) return const LinkParse.failed(LinkProblem.unreadable);

  final file = epub ? named : reference.file;
  if (file == null || file == '.xml' || !_safeFile(file)) return const LinkParse.failed(LinkProblem.unreadable);

  // A verse's page names its set even when the link names no volume.
  final sku = reference.sku ??
      switch (file) {
        _ when file.startsWith('tan-') => 'TANACH',
        _ when file.startsWith('rmbm-') => 'RAMBAM',
        _ => null,
      };
  if (sku != null && !_safeSku(sku)) return const LinkParse.failed(LinkProblem.unreadable);
  return LinkParse.ok(LinkTarget(
    sku: sku,
    file: file,
    ids: reference.ids.where(_safeId).toList(),
    category: category,
  ));
}

/// Conservative shapes for what goes into a route and a store request: a
/// link from anywhere must not smuggle a path or a query through.
bool _safeSku(String sku) => RegExp(r'^[A-Za-z0-9_-]{2,24}$').hasMatch(sku);
bool _safeFile(String file) => RegExp(r"^[A-Za-z0-9][A-Za-z0-9 _.'-]{0,160}$").hasMatch(file) && !file.contains('..');
bool _safeId(String id) => RegExp(r'^[A-Za-z0-9_.:-]{1,160}$').hasMatch(id);

/// A Talmud page's file, `tal-bav-eng-pesachim-002a.xml`, in its parts: the
/// Talmud (bav, yer), the edition (eng, heb, vil), the tractate as the file
/// spells it, and the daf (Bavli only; a Yerushalmi page counts otherwise).
({String talmud, String edition, String tractate, int? daf})? talmudFile(String file) {
  final m = RegExp(r'^tal-(bav|yer)-(eng|heb|vil)-(.+?)-0*(\d+)([ab]?)\.xml$').firstMatch(file);
  if (m == null) return null;
  return (talmud: m[1]!, edition: m[2]!, tractate: m[3]!, daf: m[1] == 'bav' ? int.tryParse(m[4]!) : null);
}
