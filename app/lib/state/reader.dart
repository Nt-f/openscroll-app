import 'dart:async';
import 'dart:convert';

import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart' hide Category;
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../eink/eink.dart';
import '../core/catalog.dart';
import '../core/references.dart';
import '../core/toc.dart';
import '../render/html_renderer.dart';
import '../render/model.dart';
import '../render/mishnah_page.dart';
import '../render/tzuras_hadaf.dart';
import '../render/xml_renderer.dart';
import 'library.dart';
import 'ownership.dart';
import 'session.dart';
import 'settings.dart';

enum SectionKind { xml, html, pdf, daf, other }

enum ItemKind { header, block, loading, error, pdfPage, daf }

/// A place on the page to the pixel: a row and where its top edge was, as a
/// fraction of the viewport (negative when scrolled into it), with its
/// height in the same measure.
class ReaderSpot {
  const ReaderSpot(this.item, this.leading, this.extent);
  final ReaderItem item;
  final double leading, extent;
}

/// One row of the reader's list.
class ReaderItem {
  const ReaderItem(this.kind, this.section, [this.index = 0]);
  final ItemKind kind;

  /// Index into [ReaderController.files].
  final int section;

  /// The block, or the PDF page, within the section.
  final int index;
}

class LoadedSection {
  LoadedSection(this.file, this.kind);
  final String file;
  final SectionKind kind;
  SectionDoc? doc;
  Uint8List? bytes;
  int pdfPages = 0;
  String? error;
  RenderOptions? renderedWith;
  bool loading = true;
}

/// What the reader is doing for daily learning, if anything.
class LearningSession {
  LearningSession({required this.calendar, required this.label, required this.until, this.start, this.adopted = false});
  final String calendar;
  final String label;

  /// The last file the reading covers.
  final String until;

  /// The first file it covers, when known; else where the reader opened.
  final String? start;

  /// Taken up on the way, the reader having come to the day's daf by
  /// reading on rather than by opening it from Today: it is finished only
  /// once seen unfinished (by the reading bar), never by opening at its end.
  final bool adopted;
}

/// Drives one open volume.
///
/// The volume is a flat list of rows — a header per section, then its blocks —
/// held for a window of sections around the reader and grown as they scroll.
/// Each section renders on a background isolate. Landing on an element is an
/// index lookup; nothing is guessed, measured or held.
class ReaderController extends ChangeNotifier {
  ReaderController({
    required this.session,
    required this.settings,
    required this.library,
    required this.sku,
    String? file,
    String? anchor,
    String? cat,
    this.learning,
    this.ownership,
  })  : _requestedFile = file,
        _requestedAnchor = anchor {
    book = session.catalog.bookBySku(sku);
    volume = session.catalog.volumeBySku(sku);
    category = categoryById(cat) ?? categoryById(book?.category);
    mode = settings.viewModeFor(category);
    positions.itemPositions.addListener(_onPositions);
    settings.addListener(_onSettings);
    _lastOptions = _options;
    _init();
  }

  final Session session;
  final Settings settings;
  final LibraryState library;
  final String sku;
  LearningSession? learning;

  /// Takes up [session] as the reading in hand, when none is: the reader has
  /// come to the day's daf by reading on.
  void adoptLearning(LearningSession session) {
    if (learning != null) return;
    learning = session;
    _notify();
  }

  CatalogBook? book;
  CatalogVolume? _openedVolume;
  CatalogVolume? get volume => session.catalog.volumeBySku(currentSku) ?? _openedVolume;
  set volume(CatalogVolume? v) => _openedVolume = v;
  Category? category;
  late ViewMode mode;

  /// The list is re-created, already scrolled, whenever the reader lands
  /// somewhere or rows are inserted above them: `initialScrollIndex` is exact
  /// on the first frame, where a `jumpTo` against the old row count is not.
  ItemScrollController scroll = ItemScrollController();
  ItemPositionsListener positions = ItemPositionsListener.create();
  ScrollOffsetController offsets = ScrollOffsetController();
  int listGeneration = 0;
  int initialIndex = 0;
  double initialAlignment = 0;

  List<TocEntry> toc = const [];
  List<String> files = const [];
  final Map<String, TocEntry> entryByFile = {};

  /// Which volume each section belongs to: the reader runs through the book.
  final Map<String, String> skuByFile = {};

  /// The volume of the section being read.
  String get currentSku => skuByFile[currentFile] ?? sku;

  static final _endMatter = RegExp(r'glossary|index|appendix|hadran', caseSensitive: false);

  static final _frontMatter = RegExp(
    r'dedicat|patron|tribute|copyright|haskam|acknowledg|invitation|prayer before|mesorah|guardians|associates|benefactor|sponsor|memoriam|digital edition|publisher|foundation|preface',
    caseSensitive: false,
  );
  final Map<int, LoadedSection> sections = {};
  List<ReaderItem> items = const [];

  int _lo = 0, _hi = -1;
  String? error;

  /// The store refused this volume: the account does not have it.
  bool notInLibrary = false;

  /// What the account holds by subscription (state/ownership.dart); null in
  /// tests and anywhere it is not provided, where nothing is closed.
  final Ownership? ownership;

  /// The volume came by a subscription whose period has ended: it does not
  /// open, until a check shows it renewed. The date it ended.
  DateTime? subscriptionEnded;
  bool get ready => files.isNotEmpty;

  /// True from the start of a jump until the target row is on screen.
  bool landing = true;

  final String? _requestedFile;
  final String? _requestedAnchor;

  // Position
  int currentSection = -1;
  String currentAnchor = '';
  String currentUnit = '';
  bool atEnd = false;

  // Selection
  String? selectedPhrase;
  int selectedSection = -1;
  bool readerMode = false;

  /// The note most recently asked for, by marker or by panel.
  String? activeNote;

  late RenderOptions _lastOptions;
  bool _disposed = false;
  bool userScrolling = false;
  final List<void Function()> _afterScroll = [];
  Timer? _placeTimer;

  // ── Derived ───────────────────────────────────────────────────────────────

  String get title => book?.title ?? volume?.displayName ?? sku;

  String get currentFile => currentSection >= 0 && currentSection < files.length ? files[currentSection] : '';

  TocEntry? get currentEntry => entryByFile[currentFile];

  String get sectionTitle => sectionLabel(currentEntry);

  RenderOptions get _options => settings.renderOptions(mode, inlineNotesShelf: category?.inlineNotes ?? false);

  /// The printed place of the reading position: "12b:4", "128:5".
  String get position {
    final regex = category?.position;
    final source = currentUnit.isNotEmpty ? currentUnit : currentAnchor;
    if (regex == null || source.isEmpty) return '';
    final m = regex.firstMatch(source);
    if (m == null || m.groupCount < 2) return '';
    final chapter = m[1]!.replaceFirst(RegExp(r'^0+(?=\d)'), '');
    if (chapter == '0') return '';
    return '$chapter:${m[2]}';
  }

  Place get place => Place(sku: currentSku, file: currentFile, anchor: currentAnchor, cat: category?.id ?? '');

  String get placeLabel {
    final p = position;
    final s = sectionTitle;
    if (p.isNotEmpty) return '${s.isNotEmpty ? s : title} $p';
    return s.isNotEmpty ? s : title;
  }

  SectionDoc? docAt(int section) => sections[section]?.doc;

  List<Note> get currentNotes => docAt(currentSection)?.notes ?? const [];

  /// The current section's statements, for the sugya outline.
  List<StatementInfo> get currentStatements => docAt(currentSection)?.statements ?? const [];

  PhrasePair? get selectedPair => selectedPhrase == null ? null : docAt(selectedSection)?.pairs[selectedPhrase];

  bool get isHebrewView => mode == ViewMode.hebrew || mode == ViewMode.learn;

  // ── Loading ───────────────────────────────────────────────────────────────

  Future<void> _init() async {
    try {
      // The whole book, every volume, as one run of sections, so reading on
      // past the last amud of a volume carries straight into the next. The
      // opened volume's contents are required; another volume the account
      // does not have is simply left out.
      final holding = ownership?.of(sku);
      if (holding != null && !holding.readable) {
        subscriptionEnded = holding.until;
        error = 'subscription ended';
        landing = false;
        _notify();
        return;
      }
      // Another volume of the book whose subscription has ended is left out,
      // as one the account does not have is.
      final skus = [
        for (final v in book?.volumes ?? const <CatalogVolume>[])
          if (v.sku == sku || (ownership?.readable(v.sku) ?? true)) v.sku,
      ];
      if (!skus.contains(sku)) {
        skus
          ..clear()
          ..add(sku);
      }
      final tocs = await Future.wait(skus.map((s) async {
        try {
          return (s, TocEntry.listFrom(jsonDecode(await session.contents(s)) as List));
        } catch (e) {
          if (s == sku) rethrow;
          return (s, const <TocEntry>[]);
        }
      }));
      final ordered = <String>[];
      for (final (s, all) in tocs) {
        if (s == sku) toc = all;
        // Likewise a volume's glossary and indexes before the next volume
        // begins, unless that is what was asked for.
        var entries = all;
        if (s != skus.last) {
          var end = all.length;
          while (end > 0 && (all[end - 1].filename.isEmpty || (_endMatter.hasMatch('${all[end - 1].name1} ${all[end - 1].name2} ${all[end - 1].filename}') && all[end - 1].filename != _requestedFile))) {
            end--;
          }
          entries = all.sublist(0, end);
        }
        // A later volume's dedications and patrons would interrupt the text;
        // its contents still list them.
        var leading = s != skus.first;
        for (final e in entries) {
          if (e.filename.isEmpty) continue;
          if (leading && _frontMatter.hasMatch('${e.name1} ${e.name2}')) continue;
          leading = false;
          entryByFile.putIfAbsent(e.filename, () => e);
          skuByFile.putIfAbsent(e.filename, () => s);
          if (!ordered.contains(e.filename)) ordered.add(e.filename);
        }
      }
      files = ordered;
      if (files.isEmpty) throw StateError('This volume has no readable sections.');
    } catch (e) {
      error = '$e';
      notInLibrary = LibraryState.isRefusal(e);
      if (notInLibrary) library.noteAccess(sku, false);
      landing = false;
      _notify();
      return;
    }

    final last = library.lastPlaceIn(sku);
    var start = files.indexOf(_requestedFile ?? '');
    var anchor = _requestedAnchor ?? '';
    if (start == -1 && last != null) {
      start = files.indexOf(last.file);
      if (anchor.isEmpty) anchor = last.anchor;
    } else if (start != -1 && anchor.isEmpty && last != null && last.file == files[start]) {
      anchor = last.anchor;
    }
    if (start == -1) start = _firstReadable();
    await _openAt(start, anchor.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList());
  }

  int _firstReadable() {
    for (var i = 0; i < files.length; i++) {
      if (entryByFile[files[i]]?.readable ?? true) return i;
    }
    return 0;
  }

  SectionKind _kindOf(String file) {
    final lower = file.toLowerCase();
    if (lower.endsWith('.xml')) {
      // The Vilna edition's own files only ever show as the traditional page.
      if (isVilnaFile(file) && tzurasHadafCompanions(file) != null) return SectionKind.daf;
      // The traditional Mishnah page, typeset by the app: the edition's own
      // files always, and any mishnah's in Tzuras HaDaf mode.
      if (isMishnahOriginal(file)) return SectionKind.daf;
      if (mode == ViewMode.tzurasHadaf && mishnahCompanions(file) != null) return SectionKind.daf;
      if (mode == ViewMode.tzurasHadaf && tzurasHadafCompanions(file) != null) return SectionKind.daf;
      return SectionKind.xml;
    }
    if (lower.endsWith('.xhtml') || lower.endsWith('.html') || lower.endsWith('.htm')) return SectionKind.html;
    if (lower.endsWith('.pdf')) return SectionKind.pdf;
    return SectionKind.other;
  }

  /// Opens the window on one section and lands on [ids] (or its top).
  Future<void> _openAt(int index, List<String> ids) async {
    landing = true;
    _afterScroll.clear();
    _prependPending = false;
    sections.clear();
    _lo = index;
    _hi = index;
    currentSection = index;
    _rebuildItems();
    _notify();
    await _load(index);
    if (_disposed) return;
    _land(index, ids);
    // Neighbours, so there is something either side to scroll into.
    unawaited(_extend(forward: true));
  }

  Future<void> _load(int index) async {
    final file = files[index];
    final section = sections[index] ??= LoadedSection(file, _kindOf(file));
    section.loading = true;
    try {
      if (section.kind == SectionKind.daf) {
        // The page loads its own companions; nothing to fetch here.
      } else {
        final bytes = section.bytes ??= await session.file(file);
        switch (section.kind) {
          case SectionKind.xml:
            final options = _options;
            section.doc = await compute(_renderXml, (file, utf8.decode(bytes, allowMalformed: true), options));
            section.renderedWith = options;
          case SectionKind.html:
            section.doc = await compute(_renderHtml, (file, utf8.decode(bytes, allowMalformed: true)));
          case SectionKind.pdf:
            section.pdfPages = -1; // counted by the page widget
          case SectionKind.daf || SectionKind.other:
            break;
        }
      }
      section.error = null;
    } catch (e) {
      section.error = '$e';
    }
    section.loading = false;
    if (_disposed) return;
    _rebuildItems();
    _notify();
  }

  bool _extending = false;

  /// A section loaded above the reader, waiting for scrolling to stop.
  bool _prependPending = false;

  Future<void> _extend({required bool forward}) async {
    if (_extending || !ready || (!forward && _prependPending)) return;
    if (forward ? _hi >= files.length - 1 : _lo <= 0) return;
    _extending = true;
    try {
      if (forward) {
        final next = _hi + 1;
        _hi = next;
        await _load(next);
      } else {
        final previous = _lo - 1;
        // Loaded off-list first: rows inserted above the reader must not move
        // what they are reading.
        final file = files[previous];
        final section = sections[previous] ??= LoadedSection(file, _kindOf(file));
        await _loadDetached(previous, section);
        if (_disposed) return;
        _prependPending = true;
        _whenIdle(() {
          _prependPending = false;
          if (_lo != previous + 1) return; // the window moved meanwhile
          final before = _firstVisible();
          final added = _rowsFor(previous).length;
          _lo = previous;
          _rebuildItems();
          if (before != null) _anchor(before.$1 + added, before.$2);
          _notify();
        });
      }
    } finally {
      _extending = false;
    }
  }

  Future<void> _loadDetached(int index, LoadedSection section) async {
    final file = section.file;
    try {
      if (section.kind != SectionKind.daf) {
        final bytes = section.bytes ??= await session.file(file);
        if (section.kind == SectionKind.xml) {
          final options = _options;
          section.doc = await compute(_renderXml, (file, utf8.decode(bytes, allowMalformed: true), options));
          section.renderedWith = options;
        } else if (section.kind == SectionKind.html) {
          section.doc = await compute(_renderHtml, (file, utf8.decode(bytes, allowMalformed: true)));
        }
      }
    } catch (e) {
      section.error = '$e';
    }
    section.loading = false;
  }

  void _anchor(int index, double alignment) {
    positions.itemPositions.removeListener(_onPositions);
    scroll = ItemScrollController();
    offsets = ScrollOffsetController();
    positions = ItemPositionsListener.create()..itemPositions.addListener(_onPositions);
    initialIndex = index.clamp(0, items.isEmpty ? 0 : items.length - 1);
    initialAlignment = alignment;
    listGeneration++;
  }

  void _whenIdle(void Function() action) {
    if (!userScrolling) {
      action();
    } else {
      _afterScroll.add(action);
    }
  }

  void scrollEnded() {
    userScrolling = false;
    final pending = [..._afterScroll];
    _afterScroll.clear();
    for (final a in pending) {
      a();
    }
  }

  List<ReaderItem> _rowsFor(int s) {
    final section = sections[s];
    final rows = <ReaderItem>[ReaderItem(ItemKind.header, s)];
    if (section == null || section.loading) {
      rows.add(ReaderItem(ItemKind.loading, s));
    } else if (section.error != null) {
      rows.add(ReaderItem(ItemKind.error, s));
    } else if (section.kind == SectionKind.daf) {
      rows.add(ReaderItem(ItemKind.daf, s));
    } else if (section.kind == SectionKind.pdf) {
      rows.add(ReaderItem(ItemKind.pdfPage, s));
    } else if (section.doc != null) {
      for (var i = 0; i < section.doc!.blocks.length; i++) {
        rows.add(ReaderItem(ItemKind.block, s, i));
      }
    }
    return rows;
  }

  void _rebuildItems() {
    final out = <ReaderItem>[];
    for (var s = _lo; s <= _hi; s++) {
      out.addAll(_rowsFor(s));
    }
    items = out;
  }

  int _rowOf(int section, {String? id}) {
    final doc = docAt(section);
    final blockIndex = id == null ? null : doc?.blockOf(id);
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      if (item.section != section) continue;
      if (blockIndex == null) return i;
      if (item.kind == ItemKind.block && item.index == blockIndex) return i;
    }
    return -1;
  }

  void _land(int section, List<String> ids) {
    String? hit;
    final doc = docAt(section);
    if (doc != null) {
      for (final id in preferredIds(ids, hebrew: isHebrewView)) {
        if (doc.blockOf(id) != null) {
          hit = id;
          break;
        }
      }
    }
    final row = _rowOf(section, id: hit);
    currentSection = section;
    if (hit != null) currentAnchor = hit;
    if (row >= 0) _anchor(row, hit == null ? 0 : 0.12);
    landing = false;
    _notify();
  }

  // ── Navigation ────────────────────────────────────────────────────────────

  /// Goes to a file of this volume, and an element in it if given.
  Future<void> goTo(String file, {List<String> ids = const []}) async {
    final index = files.indexOf(file);
    if (index == -1) return;
    selectedPhrase = null;
    if (index >= _lo && index <= _hi && !(sections[index]?.loading ?? true)) {
      _land(index, ids);
      return;
    }
    await _openAt(index, ids);
  }

  Future<void> retry(int section) => _load(section);

  void setMode(ViewMode next) {
    if (next == mode) return;
    final wasDaf = mode == ViewMode.tzurasHadaf || next == ViewMode.tzurasHadaf;
    mode = next;
    settings.setViewMode(category, next);
    if (wasDaf) {
      final anchor = currentAnchor;
      final at = currentSection;
      sections.clear();
      _openAt(at < 0 ? 0 : at, anchor.isEmpty ? const [] : [anchor]);
    }
  }

  void _onSettings() {
    final next = _options;
    if (next == _lastOptions) {
      _notify();
      return;
    }
    _lastOptions = next;
    _rerender();
  }

  /// Re-renders every loaded section in place, keeping the reader on the same
  /// passage: their ids survive the change of mode, their row numbers do not.
  Future<void> _rerender() async {
    final anchor = currentAnchor;
    final at = currentSection;
    final options = _options;
    await Future.wait([
      for (final entry in sections.entries)
        if (entry.value.kind == SectionKind.xml && entry.value.bytes != null)
          compute(_renderXml, (entry.value.file, utf8.decode(entry.value.bytes!, allowMalformed: true), options)).then((doc) {
            entry.value.doc = doc;
            entry.value.renderedWith = options;
          }),
    ]);
    if (_disposed) return;
    _rebuildItems();
    _notify();
    if (at >= 0) _land(at, anchor.isEmpty ? const [] : [anchor]);
  }

  // ── Position ──────────────────────────────────────────────────────────────

  (int, double)? _firstVisible() {
    final visible = positions.itemPositions.value.where((p) => p.itemTrailingEdge > 0).toList();
    if (visible.isEmpty) return null;
    visible.sort((a, b) => a.index.compareTo(b.index));
    return (visible.first.index, visible.first.itemLeadingEdge);
  }

  void _onPositions() {
    if (landing || items.isEmpty) return;
    final visible = positions.itemPositions.value.toList();
    if (visible.isEmpty) return;
    visible.sort((a, b) => a.index.compareTo(b.index));

    // The row at the top of the reading area.
    final top = visible.firstWhere((p) => p.itemTrailingEdge > 0.18, orElse: () => visible.first);
    if (top.index < items.length) {
      final item = items[top.index];
      final changedSection = item.section != currentSection;
      currentSection = item.section;
      final doc = docAt(item.section);
      if (item.kind == ItemKind.block && doc != null && item.index < doc.blocks.length) {
        final block = doc.blocks[item.index];
        if (block.ids.isNotEmpty) currentAnchor = block.ids.first;
        if (block.unitId.isNotEmpty) currentUnit = block.unitId;
      } else if (changedSection) {
        currentAnchor = '';
        currentUnit = '';
      }
      if (changedSection) activeNote = null;
    }

    final lastVisible = visible.last.index;
    atEnd = _hi >= files.length - 1 && lastVisible >= items.length - 1 && visible.last.itemTrailingEdge <= 1.02;

    if (lastVisible >= items.length - 12) unawaited(_extend(forward: true));
    if (visible.first.index <= 6) unawaited(_extend(forward: false));

    // The list reports its positions after every frame it lays out, moved
    // or not; notifying on an unchanged report rebuilt the reader, which
    // laid the list out again, which reported again: a frame on every tick,
    // forever, while the reader sat still.
    //
    // Nor on every pixel scrolled: that rebuilt the whole reader on every
    // frame of a scroll (on a traditional page, hundreds of tap targets
    // each time), and the scroll stuttered. Only which rows are on screen,
    // and where the reader is, are news; what follows the scroll itself
    // (the reading bars, the notes panel, the reader page's progress)
    // listens to [positions] directly.
    final key = Object.hashAll([
      for (final p in visible) p.index,
      currentSection, currentAnchor, currentUnit, activeNote, atEnd, items.length,
    ]);
    if (key == _lastPositions) return;
    _lastPositions = key;
    _schedulePlace();
    _notify();
  }

  int? _lastPositions;

  void _schedulePlace() {
    _placeTimer?.cancel();
    _placeTimer = Timer(const Duration(milliseconds: 900), () {
      if (_disposed || currentFile.isEmpty) return;
      library.notePlace(place, title: placeLabel, book: title);
    });
  }

  /// Whether a section's last row is on screen — the reading is finished.
  bool sectionEndVisible(String file) {
    final s = files.indexOf(file);
    if (s < _lo || s > _hi) return false;
    // A section still loading is only its header and a spinner, so its "end"
    // is on screen at once: that marked readings finished (and amudim read)
    // the moment they opened. Only a loaded section, after the landing, counts.
    final section = sections[s];
    if (landing || section == null || section.loading || (section.doc == null && section.bytes == null)) return false;
    var last = -1;
    for (var i = 0; i < items.length; i++) {
      if (items[i].section == s) last = i;
    }
    return positions.itemPositions.value.any((p) => p.index == last && p.itemTrailingEdge <= 1.0);
  }

  // ── Phrases ───────────────────────────────────────────────────────────────

  void selectPhrase(int section, String? id) {
    if (id != null && selectedPhrase == id && selectedSection == section && !readerMode) {
      selectedPhrase = null;
    } else {
      selectedPhrase = id;
      selectedSection = section;
    }
    _notify();
  }

  void clearSelection() {
    if (selectedPhrase == null && !readerMode) return;
    selectedPhrase = null;
    readerMode = false;
    _notify();
  }

  void setReaderMode(bool on) {
    readerMode = on;
    if (on && selectedPhrase == null) {
      // Start from the first phrase on screen.
      final visible = positions.itemPositions.value.toList()..sort((a, b) => a.index.compareTo(b.index));
      for (final p in visible) {
        if (p.itemLeadingEdge < 0 || p.index >= items.length) continue;
        final item = items[p.index];
        final doc = docAt(item.section);
        if (item.kind != ItemKind.block || doc == null) continue;
        final phrase = _phrasesOf(doc.blocks[item.index]).firstOrNull;
        if (phrase != null) {
          selectedPhrase = phrase;
          selectedSection = item.section;
          break;
        }
      }
    }
    _notify();
  }

  Iterable<String> _phrasesOf(Block b) sync* {
    final seen = <String>{};
    for (final x in [b, ...b.hebrew, ...b.english]) {
      for (final r in x.runs) {
        if (r.phraseId != null && seen.add(r.phraseId!)) yield r.phraseId!;
      }
    }
  }

  /// Moves the selection [delta] phrases on, across sections, and (with
  /// [follow]) keeps its paragraph in view. Returns whether it moved. The
  /// reader page passes `follow: false` and follows the phrase itself, which
  /// in a long paragraph can be off screen while the paragraph is not.
  bool stepPhrase(int delta, {bool follow = true}) {
    var s = selectedSection;
    var doc = docAt(s);
    if (selectedPhrase == null || doc == null) {
      setReaderMode(true);
      return selectedPhrase != null;
    }
    SectionDoc cur = doc;
    var i = cur.phraseOrder.indexOf(selectedPhrase!) + delta;
    while (i < 0 || i >= cur.phraseOrder.length) {
      if (i < 0) {
        final previous = docAt(s - 1);
        if (previous == null || previous.phraseOrder.isEmpty) return false;
        s--;
        i += previous.phraseOrder.length;
        cur = previous;
      } else {
        final next = docAt(s + 1);
        if (next == null || next.phraseOrder.isEmpty) return false;
        i -= cur.phraseOrder.length;
        s++;
        cur = next;
      }
    }
    selectedPhrase = cur.phraseOrder[i];
    selectedSection = s;
    final block = cur.phraseIndex[selectedPhrase!];
    if (block != null && follow) {
      final row = _rowOf(s, id: cur.blocks[block].ids.firstOrNull);
      final target = items.indexWhere((it) => it.section == s && it.kind == ItemKind.block && it.index == block);
      final r = target >= 0 ? target : row;
      final shown = positions.itemPositions.value.where((p) => p.index == r).firstOrNull;
      if (r >= 0 && scroll.isAttached && (shown == null || shown.itemLeadingEdge > 0.75 || shown.itemTrailingEdge < 0.15)) {
        if (Eink.enabled) {
          scroll.jumpTo(index: r, alignment: 0.2);
        } else {
          scroll.scrollTo(index: r, alignment: 0.2, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
        }
      }
    }
    _notify();
    return true;
  }

  /// The row of the selected phrase's paragraph, or -1.
  int get selectedRow {
    final doc = docAt(selectedSection);
    final block = selectedPhrase == null ? null : doc?.phraseIndex[selectedPhrase!];
    if (doc == null || block == null) return -1;
    final target = items.indexWhere((it) => it.section == selectedSection && it.kind == ItemKind.block && it.index == block);
    return target >= 0 ? target : _rowOf(selectedSection, id: doc.blocks[block].ids.firstOrNull);
  }

  /// Exactly where the page is: the top row on screen and how far up or down
  /// the screen its top edge is. Rows are kept by what they show, not their
  /// number, which shifts as sections load above.
  ReaderSpot? spot() {
    final visible = positions.itemPositions.value.where((p) => p.itemTrailingEdge > 0 && p.index < items.length).toList();
    if (visible.isEmpty) return null;
    visible.sort((a, b) => a.index.compareTo(b.index));
    final p = visible.first;
    return ReaderSpot(items[p.index], p.itemLeadingEdge, p.itemTrailingEdge - p.itemLeadingEdge);
  }

  /// Back to the same point through [spot]'s row now that rows may have a
  /// new height: a reader a third of the way into a paragraph stays a third
  /// of the way into it.
  void keepThrough(ReaderSpot spot) {
    final i = items.indexWhere((it) => it.kind == spot.item.kind && it.section == spot.item.section && it.index == spot.item.index);
    if (i < 0 || !scroll.isAttached) return;
    final now = positions.itemPositions.value.where((p) => p.index == i).firstOrNull;
    if (now == null) {
      scroll.jumpTo(index: i, alignment: spot.leading.clamp(0, 1));
      return;
    }
    final through = spot.leading < 0 && spot.extent > 0 ? (-spot.leading / spot.extent).clamp(0.0, 1.0) : 0.0;
    final alignment = through > 0 ? -through * (now.itemTrailingEdge - now.itemLeadingEdge) : spot.leading;
    if ((alignment - now.itemLeadingEdge).abs() < 0.002) return;
    scroll.jumpTo(index: i, alignment: alignment);
  }

  /// Back to [spot], to the pixel when the rows have not changed height.
  bool returnTo(ReaderSpot spot) {
    final i = items.indexWhere((it) => it.kind == spot.item.kind && it.section == spot.item.section && it.index == spot.item.index);
    if (i < 0 || !scroll.isAttached) return false;
    scroll.jumpTo(index: i, alignment: spot.leading);
    return true;
  }

  /// The first note whose marker is on screen, reading down: what the notes
  /// panel keeps at its top as the text scrolls.
  String? firstNoteOnScreen() {
    final shown = positions.itemPositions.value.where((p) => p.itemTrailingEdge > 0.02 && p.itemLeadingEdge < 0.98).toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    for (final p in shown) {
      if (p.index >= items.length) continue;
      final item = items[p.index];
      if (item.kind != ItemKind.block) continue;
      final doc = docAt(item.section);
      if (doc == null || item.index >= doc.blocks.length) continue;
      final block = doc.blocks[item.index];
      for (final x in [block, ...block.hebrew, ...block.english]) {
        for (final r in x.runs) {
          if (r.noteId != null) return r.noteId;
        }
      }
    }
    return null;
  }

  // ── Notes ─────────────────────────────────────────────────────────────────

  void showNote(String? id) {
    activeNote = id;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _placeTimer?.cancel();
    if (currentFile.isNotEmpty) library.notePlace(place, title: placeLabel, book: title);
    positions.itemPositions.removeListener(_onPositions);
    settings.removeListener(_onSettings);
    super.dispose();
  }
}

SectionDoc _renderXml((String, String, RenderOptions) args) => renderSection(args.$1, args.$2, args.$3);

SectionDoc _renderHtml((String, String) args) => renderHtmlSection(args.$1, args.$2);
