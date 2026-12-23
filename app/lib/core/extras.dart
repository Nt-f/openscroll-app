import 'dart:async';
import 'dart:typed_data';

import '../render/tzuras_hadaf.dart' show isVilnaFile, tzurasHadafCompanions;
import 'api.dart';
import 'references.dart';
import 'storage.dart';

// ── Reading a stored section for what it points at ─────────────────────────
//
// A section's text is scanned, not parsed: a downloaded volume has hundreds
// of them, and building a document of each only to find a few tags would
// stall the interface on the web, where it all runs on one thread.

final _imgTag = RegExp(r'<img\b[^>]*>', caseSensitive: false);
final _extrefTag = RegExp(r'<extref\b[^>]*>', caseSensitive: false);
final _attribute = RegExp(r'''([\w:.-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')''');
final _entity = RegExp(r'&(#x[0-9a-fA-F]+|#[0-9]+|amp|lt|gt|quot|apos);');

String _unescape(String value) => value.contains('&')
    ? value.replaceAllMapped(_entity, (m) {
        final e = m[1]!;
        return switch (e) {
          'amp' => '&',
          'lt' => '<',
          'gt' => '>',
          'quot' => '"',
          'apos' => "'",
          _ when e.startsWith('#x') => String.fromCharCode(int.parse(e.substring(2), radix: 16)),
          _ => String.fromCharCode(int.parse(e.substring(1))),
        };
      })
    : value;

Map<String, String> _attributesOf(String tag) => {
      for (final m in _attribute.allMatches(tag)) m[1]!: _unescape(m[2] ?? m[3] ?? ''),
    };

/// The diagrams a section shows, by the file name the reader asks for: the
/// last part of the `src`, as the renderers take it (render/xml_renderer.dart
/// `imageFilename`). Case is kept — the store's names are case-sensitive.
List<String> imagesIn(String xml) {
  final out = <String>{};
  for (final m in _imgTag.allMatches(xml)) {
    final src = _attributesOf(m[0]!)['src'] ?? '';
    final name = src.split('/').last.trim();
    if (name.isNotEmpty && !name.contains('?')) out.add(name);
  }
  return out.toList();
}

/// The citations a section makes, read as the reader reads them when one is
/// tapped (core/references.dart). Separators are not citations.
List<Reference> citationsIn(String xml) => [
      for (final m in _extrefTag.allMatches(xml)) ?referenceFromTag(_attributesOf(m[0]!)),
    ];

// ── What to fetch beside a volume ──────────────────────────────────────────

/// A page another volume holds, cited from this one.
class CitedFile {
  const CitedFile(this.sku, this.name);
  final String sku, name;
  @override
  bool operator ==(Object other) => other is CitedFile && other.name == name;
  @override
  int get hashCode => name.hashCode;
  @override
  String toString() => '$sku/$name';
}

class ExtrasPlan {
  const ExtrasPlan({
    required this.own,
    required this.cited,
    required this.sefaria,
    required this.beyondCap,
    required this.skipped,
  });

  /// The volume's own files beyond its contents — diagrams, and PDFs its
  /// pages cite as its own — stored or not; the store records them all as
  /// the volume's.
  final List<String> own;

  /// Single pages of other volumes the account may open, not yet stored.
  final List<CitedFile> cited;

  /// Sefaria refs not yet stored.
  final List<String> sefaria;

  /// Citations left past [maxCitations]: they stay a live fetch when tapped.
  final int beyondCap;

  /// Citations not fetched at all: refused volumes, PDFs of other books,
  /// citations that name no one page.
  final int skipped;
}

/// Citations fetched per volume at most. A volume of commentary can cite
/// thousands of passages; a few hundred covers most of what is tapped, and
/// past that the download would be mostly other books' pages.
const maxCitations = 300;

/// The volume a scripture citation's page belongs to when it names none
/// (as core/links.dart reads a link to one).
String? _citedSku(Reference r) =>
    r.sku ??
    switch (r.file) {
      final f? when f.startsWith('tan-') => 'TANACH',
      final f? when f.startsWith('rmbm-') => 'RAMBAM',
      _ => null,
    };

/// A file name as core/links.dart accepts one from outside: a citation is
/// data from the page, and must not smuggle a path into a store request.
bool _safeName(String file) => RegExp(r"^[A-Za-z0-9][A-Za-z0-9 _.,'()-]{0,160}$").hasMatch(file) && !file.contains('..');

String _stem(String name) => name.split(RegExp('[-_.]')).first.toLowerCase();

/// What one section points at, read from its text and kept without it: a
/// volume's sections together can run to many megabytes, their links to a
/// few kilobytes.
class SectionLinks {
  SectionLinks(this.name, String xml)
      : images = imagesIn(xml),
        citations = citationsIn(xml);
  final String name;
  final List<String> images;
  final List<Reference> citations;
}

SectionLinks _linksIn(String xml, String name) => SectionLinks(name, xml);

/// Works out what [sku]'s [sections] (in reading order) need beyond the
/// volume's own [volumeFiles] for every diagram and cited passage to open
/// offline.
///
/// Citations inside the volume, and those the account was refused
/// ([access] false, or [refused]), are dropped first, then the rest are
/// deduplicated, and only then capped at [cap] — so the many citations of a
/// volume's own pages do not use up the allowance. A citation already
/// stored keeps its place under the cap: the same first [cap] are the set
/// every time, and a refresh (or tomorrow's prefetch of the same pages)
/// does not reach on to the next few hundred.
///
/// A cited page of another volume is fetched alone: never its volume, and
/// nothing a citation names that is not one page. A PDF is fetched only
/// when it is the volume's own. Diagrams are never capped. [sefaria] false
/// leaves Sefaria out, and [otherVolumes] false every page of another
/// volume.
ExtrasPlan planExtras({
  required String sku,
  required List<SectionLinks> sections,
  required Set<String> volumeFiles,
  required bool Function(String name) stored,
  required bool Function(String ref) sefariaStored,
  required Map<String, bool> access,
  Set<String> refused = const {},
  bool sefaria = true,
  bool otherVolumes = true,
  int cap = maxCitations,
}) {
  final images = <String>{}, pdfs = <String>{};
  final cited = <CitedFile>[];
  final refs = <String>[];
  // Every citation given a place under the cap, stored or not.
  final slots = <String>{};
  final beyond = <String>{};
  var skipped = 0;
  final names = {for (final s in sections) s.name};

  /// Whether [key] has a place under the cap, taking one if there is room.
  bool place(String key) {
    if (slots.contains(key)) return false;
    if (slots.length >= cap) {
      beyond.add(key);
      return false;
    }
    slots.add(key);
    return true;
  }

  for (final section in sections) {
    for (final image in section.images) {
      if (!volumeFiles.contains(image)) images.add(image);
    }
    for (final r in section.citations) {
      switch (r.kind) {
        case ReferenceKind.sefaria:
          final ref = r.sefariaRef ?? '';
          if (!sefaria || ref.isEmpty) {
            skipped++;
          } else if (place('sefaria:$ref') && !sefariaStored(ref)) {
            refs.add(ref);
          }
        case ReferenceKind.pdf:
          final file = r.file ?? '';
          if (file.isEmpty || volumeFiles.contains(file)) continue;
          // Its own when it says so, or when it names no book and shares the
          // volume's file stem (`chu-eng-999-a1-01.pdf` from `chu-eng-1-1`);
          // an appendix of another book is that book's.
          final mine = r.sku == sku || (r.sku == null && _stem(file) == _stem(section.name));
          if (mine && _safeName(file)) {
            pdfs.add(file);
          } else {
            skipped++;
          }
        case ReferenceKind.artscroll || ReferenceKind.scripture:
          final file = r.file ?? '';
          if (file.isEmpty || file == '.xml' || !_safeName(file)) {
            skipped++;
            continue;
          }
          // The volume's own pages are the download itself.
          if (volumeFiles.contains(file) || names.contains(file)) continue;
          final target = _citedSku(r);
          // A page with no volume to answer for it cannot be checked
          // against what the account owns, so it is left to the tap.
          if (!otherVolumes || target == null || target == sku || access[target] == false || refused.contains(target)) {
            skipped++;
            continue;
          }
          if (place(file) && !stored(file)) cited.add(CitedFile(target, file));
        case ReferenceKind.local || ReferenceKind.unknown:
          // A local link is within the section being read: nothing to fetch.
          break;
      }
    }
  }
  return ExtrasPlan(
    // Diagrams first: they are what a page cannot do without, and a PDF the
    // server turns out not to have must not stand in front of them.
    own: [...images, ...pdfs.where((p) => !images.contains(p))],
    cited: cited,
    sefaria: refs,
    beyondCap: beyond.length,
    skipped: skipped,
  );
}

/// The printed Vilna pages of [files], which no volume's contents list
/// although the server has them beside each amud: the page's PDF for the
/// Vilna edition's own files, which are nothing without it, and with
/// [beside] the PDF and its map for an elucidated edition's.
List<String> dafPagesOf(Iterable<String> files, {required bool beside}) => [
      for (final f in files)
        if (tzurasHadafCompanions(f) case final c?)
          if (isVilnaFile(f)) c.pdf else if (beside) ...[c.pdf, c.xml],
    ];

// ── Fetching it ────────────────────────────────────────────────────────────

/// Fetches one Sefaria passage as the API answers it. Null when Sefaria
/// answered with no passage (an unknown ref); throws when it could not be
/// reached or would not answer (a timeout, a 429, a 5xx). Injected, so
/// tests never touch the network.
typedef SefariaFetch = Future<Uint8List?> Function(String ref);

/// How far an extras pass got.
class ExtrasProgress {
  int done = 0, total = 0, failed = 0;
}

/// Fetches what [planExtras] found for one volume, after its own files.
///
/// Its own diagrams first (they are small, and they are the volume's), then
/// cited pages, then Sefaria — politely: one request at a time, and after a
/// few failures in a row the rest are left for another day rather than
/// retried. Nothing here fails the volume: whatever does not arrive is
/// fetched live when tapped, as before.
class ExtrasRunner {
  ExtrasRunner({
    required this.store,
    required this.api,
    required this.access,
    this.fetchSefaria,
    this.proceed,
    this.isRefusal,
    this.noteRefused,
    this.lanes = 2,
    this.cap = maxCitations,
    this.otherVolumes = true,
    this.dafPages = false,
  });

  /// Whether the traditional pages of a Talmud volume are fetched with it:
  /// when that is how the reader has its shelf set. (The Vilna edition's own
  /// are always.)
  final bool dafPages;

  final ContentStore store;
  final ArtScrollApi api;

  /// What the account is known to own (see LibraryState.access).
  final Map<String, bool> access;

  /// Null leaves Sefaria out (the setting is off).
  final SefariaFetch? fetchSefaria;

  /// Awaited before every request: holds it back while the reader is
  /// fetching, or answers false to stop.
  final Future<bool> Function()? proceed;

  final bool Function(Object error)? isRefusal;

  /// Told of a volume that refused a cited page, once per volume per run.
  final void Function(String sku)? noteRefused;
  final int lanes;
  final int cap;

  /// Whether pages of other volumes are fetched at all.
  final bool otherVolumes;

  /// Volumes that refused a page this run: the rest of their pages are not
  /// asked for.
  final Set<String> refused = {};

  static const _sefariaFailuresInARow = 3;

  /// Reads [sku]'s stored sections among [files] and plans its extras.
  Future<ExtrasPlan> plan(String sku, Iterable<String> files) async {
    final names = [for (final f in files) if (f.endsWith('.xml') || f.endsWith('.xhtml')) f];
    // A few at once, each read on a worker; kept in the files' order.
    final read = List<SectionLinks?>.filled(names.length, null);
    var next = 0;
    Future<void> lane() async {
      while (next < names.length) {
        final i = next++;
        read[i] = await store.readWith(names[i], _linksIn, names[i]);
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) lane()]);
    final sections = [...read.nonNulls];
    final plan = planExtras(
      sku: sku,
      sections: sections,
      volumeFiles: {...?store.volumeFiles(sku)},
      stored: store.isStored,
      sefariaStored: store.hasSefaria,
      access: access,
      refused: refused,
      sefaria: fetchSefaria != null,
      otherVolumes: otherVolumes,
      cap: cap,
    );
    final pages = dafPagesOf(names, beside: dafPages);
    if (pages.isEmpty) return plan;
    return ExtrasPlan(own: {...pages, ...plan.own}.toList(), cited: plan.cited, sefaria: plan.sefaria, beyondCap: plan.beyondCap, skipped: plan.skipped);
  }

  /// Fetches [plan] for [sku]. [ownAs] is how its own diagrams are stored:
  /// [StoreAs.download] when the volume is being downloaded, else as read.
  Future<ExtrasProgress> run(
    String sku,
    ExtrasPlan plan, {
    StoreAs ownAs = StoreAs.download,
    void Function(ExtrasProgress)? onProgress,
    ExtrasProgress? progress,
  }) async {
    final p = progress ?? ExtrasProgress();
    final ownMissing = plan.own.where((n) => !store.isStored(n)).toList();
    p.total += ownMissing.length + plan.cited.length + plan.sefaria.length;
    onProgress?.call(p);
    await store.claimExtras(sku, plan.own);

    void tick(Object? error) {
      p.done++;
      if (error != null) p.failed++;
      onProgress?.call(p);
    }

    var stopped = false;
    Future<bool> go() async {
      if (stopped) return false;
      final ok = proceed == null || await proceed!();
      if (!ok) stopped = true;
      return ok;
    }

    if (ownMissing.isNotEmpty) {
      await store.fetchFiles(api, ownMissing, lanes: lanes, proceed: go, storeAs: ownAs, onEach: (_, e) => tick(e));
    }

    if (plan.cited.isNotEmpty && !stopped && !store.offline) {
      final skuOf = {for (final c in plan.cited) c.name: c.sku};
      await store.fetchFiles(
        api,
        [for (final c in plan.cited) c.name],
        lanes: lanes,
        proceed: go,
        storeAs: StoreAs.aside,
        skip: (name) => refused.contains(skuOf[name]),
        onEach: (name, e) {
          if (e != null && (isRefusal?.call(e) ?? false)) {
            final target = skuOf[name]!;
            if (refused.add(target)) noteRefused?.call(target);
          }
          tick(e);
        },
      );
    }

    final fetch = fetchSefaria;
    if (fetch != null && plan.sefaria.isNotEmpty) {
      var inARow = 0;
      for (final ref in plan.sefaria) {
        if (inARow >= _sefariaFailuresInARow || !await go()) {
          // Counted, so the bar still ends; not fetched, so a tap fetches.
          tick(null);
          continue;
        }
        try {
          final body = await fetch(ref);
          // Answered, with or without a passage: Sefaria is there.
          inARow = 0;
          if (body != null && body.isNotEmpty) await store.keepSefaria(ref, body);
          tick(null);
        } catch (e) {
          // Only not being answered counts towards giving up.
          inARow++;
          tick(e);
        }
      }
    }
    return p;
  }
}
