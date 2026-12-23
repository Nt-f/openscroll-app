import 'dart:async';
import 'dart:convert';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../eink/eink.dart';
import '../../eink/eink_theme.dart';
import '../../eink/progress.dart';
import '../../core/catalog.dart';
import '../../core/daily_learning.dart';
import '../../core/toc.dart';
import '../../state/library.dart';
import '../../state/session.dart';
import '../theme.dart';
import 'bookshelf.dart' show tractateHebrew, shelfHebrew;
import '../../l10n/strings.dart';

Color get _ink => einkOr(const Color(0xFFFFFFFF), const Color(0xFF1D1A16));

/// The store refused every volume of the book: it is not on the account.
class NotInLibrary implements Exception {
  const NotInLibrary();
}

Color get _cream => einkOr(const Color(0xFF000000), const Color(0xFFF4ECDC));
Color get _gold => einkOr(const Color(0xFF000000), const Color(0xFFE6C983));

/// The contents of a whole book, every volume in one continuous scroll.
///
/// Talmud gets the amud map (a perek rail beside a grid of amudim, read and
/// unread, with today's daf marked); every other kind of book gets a
/// printed-style table of contents with Hebrew numerals and leaders.
class ContentsView extends StatefulWidget {
  const ContentsView({
    super.key,
    required this.book,
    required this.category,
    required this.onOpen,
    this.currentSku,
    this.currentFile,
    this.fallback,
    this.onClose,
    this.header,
    this.volumeTrailing,
    this.onBack,
  });

  /// When the contents is the whole page (the book page): its header is the
  /// page's header, with the way back in it, running up under the status bar.
  final VoidCallback? onBack;

  final CatalogBook? book;
  final Category? category;
  final String? currentSku, currentFile;
  final void Function(String sku, String file) onOpen;

  /// The contents to show when the book is not in the catalog: one volume.
  final ({String sku, List<TocEntry> toc})? fallback;
  final VoidCallback? onClose;

  /// Extra controls under the title (the book page's Start reading, Download).
  final Widget? header;

  /// Per-volume trailing control, such as a download button.
  final Widget Function(CatalogVolume volume)? volumeTrailing;

  static bool amudMap(Category? c) => c?.id == 'talmud-bavli' || c?.id == 'talmud-yerushalmi';

  @override
  State<ContentsView> createState() => _ContentsViewState();
}

class _Vol {
  _Vol(this.sku, this.numeral, this.range, this.volume, this.entries);
  final String sku, numeral, range;
  final CatalogVolume? volume;
  final List<TocEntry> entries;
}

/// A chapter of the continuous list: its heading, intro, and entries.
class _Chapter {
  _Chapter({required this.vol, required this.title, required this.entries, this.intro, this.number, this.front = false});
  final _Vol vol;
  final String title;
  final List<TocEntry> entries;
  final TocEntry? intro;
  final int? number;
  final bool front;
  final key = GlobalKey();
}

final _frontWords = RegExp(
  r'dedicat|patron|tribute|copyright|haskam|acknowledg|invitation|prayer before|mesorah|guardians|associates|benefactor|sponsor|memoriam|digital edition|publisher|foundation',
  caseSensitive: false,
);

const _ordinals = {
  'one': 1,
  'two': 2,
  'three': 3,
  'four': 4,
  'five': 5,
  'six': 6,
  'seven': 7,
  'eight': 8,
  'nine': 9,
  'ten': 10,
  'eleven': 11,
  'twelve': 12,
  'thirteen': 13,
  'fourteen': 14,
  'fifteen': 15,
  'sixteen': 16,
  'seventeen': 17,
  'eighteen': 18,
  'nineteen': 19,
  'twenty': 20,
  'twenty-one': 21,
  'twenty-two': 22,
  'twenty-three': 23,
  'twenty-four': 24,
};

/// "Chapter Two" → 2, "Siman 14" → 14, "3. Laws of …" → 3.
const _hebrewOrdinals = {'ראשון': 1, 'שני': 2, 'שלישי': 3, 'רביעי': 4, 'חמישי': 5, 'שישי': 6, 'ששי': 6, 'שביעי': 7, 'שמיני': 8, 'תשיעי': 9, 'עשירי': 10};

/// The value of a Hebrew numeral: יא → 11, טו → 15.
int? hebrewNumeralValue(String s) {
  const values = {
    'א': 1,
    'ב': 2,
    'ג': 3,
    'ד': 4,
    'ה': 5,
    'ו': 6,
    'ז': 7,
    'ח': 8,
    'ט': 9,
    'י': 10,
    'כ': 20,
    'ל': 30,
    'מ': 40,
    'נ': 50,
    'ס': 60,
    'ע': 70,
    'פ': 80,
    'צ': 90,
    'ק': 100,
    'ר': 200,
    'ש': 300,
    'ת': 400,
  };
  var n = 0;
  for (final c in s.replaceAll(RegExp('[׳״\'"]'), '').split('')) {
    final v = values[c];
    if (v == null) return null;
    n += v;
  }
  return n == 0 ? null : n;
}

int? headingNumber(String title) {
  // "פרק ראשון", "פרק יא"
  final he = RegExp(r'^פרק\s+(\S+)').firstMatch(title.trim());
  if (he != null) return _hebrewOrdinals[he[1]] ?? hebrewNumeralValue(he[1]!);
  final t = title.toLowerCase().trim();
  final digits = RegExp(r'^(?:chapter|perek|siman|section|part|ch\.?)?\s*(\d+)\b').firstMatch(t);
  if (digits != null) return int.tryParse(digits[1]!);
  final word = RegExp(r'^(?:chapter|perek)\s+([a-z-]+)').firstMatch(t);
  return word == null ? null : _ordinals[word[1]];
}

class _ContentsViewState extends State<ContentsView> {
  late Future<List<_Vol>> _load = _fetch();
  final _scroll = ScrollController();
  final _listKey = GlobalKey();
  final _go = TextEditingController();
  List<_Chapter> _chapters = const [];
  final Map<String, GlobalKey> _volKeys = {};
  int _active = 0;
  bool _placed = false;

  /// Hidden until it has been scrolled to the reader's place, so it does not
  /// draw at the top and then jump.
  bool _shown = false;
  final Set<_Chapter> _open = {};
  Timer? _spy;

  Future<List<_Vol>> _fetch() async {
    final session = context.read<Session>();
    final book = widget.book;
    if (book == null || book.volumes.isEmpty) {
      final f = widget.fallback;
      return f == null ? [] : [_Vol(f.sku, '', '', null, f.toc.where((e) => e.filename.isNotEmpty).toList())];
    }
    final library = context.read<LibraryState>();
    var refused = 0;
    Future<List<TocEntry>> load(CatalogVolume v) async {
      try {
        final toc = TocEntry.listFrom(jsonDecode(await session.contents(v.sku)) as List);
        library.noteAccess(v.sku, true);
        return toc;
      } catch (e) {
        if (!LibraryState.isRefusal(e)) rethrow;
        library.noteAccess(v.sku, false);
        refused++;
        return const [];
      }
    }

    final tocs = await Future.wait(book.volumes.map(load));
    if (refused == book.volumes.length) throw const NotInLibrary();
    return [
      for (var i = 0; i < book.volumes.length; i++)
        _Vol(
          book.volumes[i].sku,
          book.volumes.length > 1 ? book.volumes[i].label : '',
          book.volumes[i].range.replaceAll('-', '–'),
          book.volumes[i],
          tocs[i].where((e) => e.filename.isNotEmpty).toList(),
        ),
    ];
  }

  List<_Chapter> _chaptersOf(List<_Vol> vols) {
    final out = <_Chapter>[];
    for (final v in vols) {
      final sections = groupToc(v.entries);
      final front = <TocEntry>[];
      var lead = true;
      for (final s in sections) {
        final entries = switch (s) {
          TocDense(:final entries) => entries,
          TocGroup(:final intro, :final entries) => [?intro, ...entries],
        };
        final isFront =
            (s is TocGroup && _frontWords.hasMatch(s.name1)) || (entries.isNotEmpty && entries.every((e) => _frontWords.hasMatch('${e.name1} ${e.name2}')));
        if (lead && isFront) {
          front.addAll(entries);
          continue;
        }
        lead = false;
        switch (s) {
          case TocGroup(:final name1, :final intro, :final entries):
            final title = shortenTitle(tocHeading(name1), widget.category?.id);
            out.add(_Chapter(vol: v, title: title, entries: entries, intro: intro, number: headingNumber(title)));
          case TocDense(:final entries):
            out.add(_Chapter(vol: v, title: '', entries: entries));
        }
      }
      if (front.isNotEmpty) {
        final at = out.indexWhere((c) => c.vol == v);
        out.insert(at < 0 ? out.length : at, _Chapter(vol: v, title: 'Front matter', entries: front, front: true));
      }
    }
    return out;
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      _spy?.cancel();
      _spy = Timer(const Duration(milliseconds: 60), _spyChapter);
    });
  }

  @override
  void dispose() {
    _spy?.cancel();
    _scroll.dispose();
    _go.dispose();
    super.dispose();
  }

  /// Which chapter is at the top of the list, for the rail.
  void _spyChapter() {
    if (!mounted || DateTime.now().isBefore(_railHeldUntil)) return;
    final listBox = _listKey.currentContext?.findRenderObject() as RenderBox?;
    if (listBox == null || !listBox.attached) return;
    var active = 0;
    var lastVisible = -1;
    for (var i = 0; i < _chapters.length; i++) {
      final box = _chapters[i].key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      final y = box.localToGlobal(Offset.zero, ancestor: listBox).dy;
      if (y <= 48) active = i;
      if (y < listBox.size.height * 0.6) lastVisible = i;
    }
    // At the end of the list the last chapters can never reach the top: the
    // rail follows what is in view instead of sticking on an earlier one.
    final p = _scroll.position;
    if (p.hasContentDimensions && p.pixels >= p.maxScrollExtent - 2 && lastVisible > active) active = lastVisible;
    if (active != _active) setState(() => _active = active);
  }

  /// While a tapped chapter is being scrolled to, the rail shows it, even
  /// when it is too near the end to reach the top of the list.
  DateTime _railHeldUntil = DateTime(0);

  void _jumpToChapter(int i) {
    setState(() => _active = i);
    _railHeldUntil = DateTime.now().add(const Duration(milliseconds: 600));
    _jumpTo(_chapters[i].key);
  }

  void _jumpTo(GlobalKey key, {bool animate = true}) {
    final ctx = key.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(ctx, duration: animate && !Eink.still(context) ? const Duration(milliseconds: 320) : Duration.zero, curve: Curves.easeOutCubic, alignment: 0.0);
  }

  bool _isCurrent(_Vol v, TocEntry e) => v.sku == widget.currentSku && e.filename == widget.currentFile;

  /// Puts the current place in view once, when the contents first appear.
  void _placeOnce() {
    if (_placed) return;
    _placed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final i = _chapters.indexWhere((c) => c.entries.any((e) => _isCurrent(c.vol, e)) || (c.intro != null && _isCurrent(c.vol, c.intro!)));
      if (i >= 0) {
        _jumpTo(_chapters[i].key, animate: false);
        _active = i;
      }
      if (mounted) setState(() => _shown = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<_Vol>>(
      future: _load,
      builder: (context, snap) {
        final paper = Paper.of(context);
        if (snap.error is NotInLibrary) {
          // Not an error to show raw: this edition is not on the account.
          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              if (widget.header != null) ...[widget.header!, const SizedBox(height: 24)],
              Text(
                context.t.notInLibrary,
                style: TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 22, fontWeight: FontWeight.w800, color: paper.fg),
              ),
              const SizedBox(height: 8),
              Text(
                context.t.notInLibraryMessage,
                style: TextStyle(color: paper.muted, height: 1.4),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  if (widget.book case final book?)
                    if (context.read<Session>().catalog.sibling(book, freeLang) case final free?)
                      FilledButton.icon(
                        onPressed: () => GoRouter.of(context).pushReplacement(free.path),
                        icon: const Icon(Icons.menu_book_outlined),
                        label: Text(context.t.readFreeEdition),
                      ),
                  OutlinedButton.icon(
                    onPressed: () => GoRouter.of(context).push('/settings'),
                    icon: const Icon(Icons.person_outline),
                    label: Text(context.t.account),
                  ),
                ],
              ),
            ],
          );
        }
        if (snap.hasError) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(context.t.contentsFailed, style: TextStyle(color: paper.muted)),
                TextButton(onPressed: () => setState(() => _load = _fetch()), child: Text(context.t.retry)),
              ],
            ),
          );
        }
        if (!snap.hasData) return const SizedBox.expand();
        final vols = snap.data!;
        if (_chapters.isEmpty || _chapters.first.vol != (vols.isEmpty ? null : vols.first)) {
          _chapters = _chaptersOf(vols);
          for (final v in vols) {
            _volKeys.putIfAbsent(v.sku, GlobalKey.new);
          }
          // The chapter being read starts open in the book style.
          for (final c in _chapters) {
            if (c.entries.any((e) => _isCurrent(c.vol, e))) _open.add(c);
          }
        }
        _placeOnce();
        final view = ContentsView.amudMap(widget.category) ? _amudMap(context, vols) : _bookStyle(context, vols);
        return AnimatedOpacity(opacity: _shown ? 1 : 0, duration: Eink.duration(context, const Duration(milliseconds: 140)), child: view);
      },
    );
  }

  // ── A: the amud map ──────────────────────────────────────────────────────

  Set<String> _todayCells() {
    final session = context.read<Session>();
    final category = widget.category;
    final book = widget.book;
    if (category == null || book == null) return const {};
    String fold(String s) => s.toLowerCase().replaceAll(RegExp('[^a-z]'), '');
    final title = fold(book.title);
    final out = <String>{};
    for (final r in session.learning.readingsFor(category)) {
      final name = fold(r.book);
      if (r.position == null || name.length < 4 || title.length < 4 || name.substring(0, 4) != title.substring(0, 4)) continue;
      if (r.amud == null || r.amud == 'a') out.add('${r.position}a');
      if (r.amud == null || r.amud == 'b') out.add('${r.position}b');
    }
    return out;
  }

  Widget _amudMap(BuildContext context, List<_Vol> vols) {
    final paper = Paper.of(context);
    final library = context.watch<LibraryState>();
    final today = _todayCells();
    final phone = MediaQuery.sizeOf(context).width < 600;
    final book = widget.book;
    final amudim = [
      for (final c in _chapters)
        if (!c.front)
          for (final e in c.entries)
            if (RegExp(r'^\d+[ab]$').hasMatch(toCell(e, categoryId: widget.category?.id).index)) (c.vol.sku, e.filename),
    ];
    final read = amudim.where((a) => library.isRead(a.$1, a.$2)).length;
    final heb = book == null ? '' : tractateHebrew(book.title);
    final activeVol = _chapters.isEmpty ? null : _chapters[_active.clamp(0, _chapters.length - 1)].vol;

    final header = Container(
      decoration: BoxDecoration(color: _ink, border: Eink.enabled ? const Border(bottom: BorderSide(width: 2)) : null),
      padding: EdgeInsetsDirectional.fromSTEB(widget.onBack != null ? 4 : (phone ? 16 : 20), 14 + (widget.onBack != null ? MediaQuery.paddingOf(context).top : 0), 8, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (widget.onBack != null) IconButton(tooltip: context.t.back, onPressed: widget.onBack, icon: const BackButtonIcon(), color: _cream),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      // A Hebrew or Yiddish interface leads with the Hebrew name.
                      if (context.t.rtl && heb.isNotEmpty) ...[
                        TextSpan(text: heb, style: TextStyle(fontFamily: hebrewSerif, fontSize: 26, fontWeight: FontWeight.w700, color: _cream)),
                        TextSpan(text: '   ${book?.title ?? ''}', style: TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 17, color: _gold)),
                      ] else ...[
                        TextSpan(
                          text: book?.title ?? context.t.contents,
                          style: TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 24, fontWeight: FontWeight.w800, color: _cream),
                        ),
                        if (heb.isNotEmpty)
                          TextSpan(
                            text: '   $heb',
                            style: TextStyle(fontFamily: hebrewSerif, fontSize: 20, color: _gold),
                          ),
                      ],
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (widget.onClose != null)
                IconButton(
                  tooltip: context.t.close,
                  onPressed: widget.onClose,
                  icon: Icon(Icons.close, color: _cream),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Padding(
            padding: EdgeInsetsDirectional.only(start: widget.onBack != null ? 12 : 0),
            child: Row(
              children: [
                Text(
                  '$read',
                  style: TextStyle(color: _gold, fontWeight: FontWeight.w800, fontSize: 15),
                ),
                Text(context.t.amudimRead(amudim.length), style: TextStyle(color: faded(_cream, 0.75), fontSize: 13)),
                const SizedBox(width: 12),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: BusyBar(
                      value: amudim.isEmpty ? 0 : read / amudim.length,
                      minHeight: 5,
                      color: _gold,
                      backgroundColor: faded(_cream, 0.15),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: EdgeInsetsDirectional.only(start: widget.onBack != null ? 12 : 0),
            child: Row(
              children: [
                if (vols.length > 1)
                  for (final v in vols)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 6),
                      child: Material(
                        color: v == activeVol ? _cream : Colors.transparent,
                        shape: StadiumBorder(side: BorderSide(color: faded(_cream, 0.35))),
                        child: InkWell(
                          customBorder: const StadiumBorder(),
                          onTap: () => _jumpTo(_volKeys[v.sku]!),
                          child: SizedBox(
                            height: 36,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              child: Center(
                                child: Text(
                                  v.numeral,
                                  style: TextStyle(fontFamily: serif, fontWeight: FontWeight.w800, color: v == activeVol ? _ink : _cream, fontSize: 15),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                const Spacer(),
                SizedBox(
                  width: phone ? 120 : 150,
                  height: 36,
                  child: TextField(
                    controller: _go,
                    style: TextStyle(color: _cream, fontSize: 14),
                    cursorColor: _gold,
                    textInputAction: TextInputAction.go,
                    onSubmitted: (_) => _goTo(),
                    decoration: InputDecoration(
                      hintText: context.t.goToDaf,
                      hintStyle: TextStyle(color: faded(_cream, 0.5), fontSize: 14),
                      prefixIcon: Icon(Icons.search, size: 18, color: faded(_cream, 0.6)),
                      prefixIconConstraints: const BoxConstraints(minWidth: 34),
                      contentPadding: EdgeInsets.zero,
                      filled: true,
                      fillColor: Eink.enabled ? Colors.white : faded(_cream, 0.08),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: Eink.enabled ? const BorderSide(width: 1.5) : BorderSide.none),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
            ),
          ),
          if (widget.header != null) ...[
            const SizedBox(height: 12),
            Padding(
              padding: EdgeInsetsDirectional.only(start: widget.onBack != null ? 12 : 0),
              child: widget.header!,
            ),
          ],
        ],
      ),
    );

    // One rail entry per perek, even when a perek runs across two volumes;
    // the entry lights for whichever part of it is at the top of the list.
    final railEntries = <int, int>{}; // perek number -> first chapter index
    for (var i = 0; i < _chapters.length; i++) {
      final n = _chapters[i].number;
      if (n != null) railEntries.putIfAbsent(n, () => i);
    }
    final activeNumber = _chapters.isEmpty ? null : _chapters[_active.clamp(0, _chapters.length - 1)].number;
    final rail = SizedBox(
      width: 52,
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 10),
        children: [
          for (final MapEntry(key: n, value: i) in railEntries.entries)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Tooltip(
                message: _chapters[i].title,
                child: Material(
                  color: n == activeNumber ? paper.accent : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => _jumpToChapter(i),
                    child: SizedBox(
                      height: 44,
                      child: Center(
                        child: Text(
                          gematria(n),
                          style: TextStyle(
                            fontFamily: hebrewSerif,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: n == activeNumber ? paper.accentContrast : paper.fg,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    // Every chapter is built, not only those on screen: opening on the
    // current chapter needs it to exist (a lazy list never had it).
    final list = SingleChildScrollView(
      key: _listKey,
      controller: _scroll,
      padding: EdgeInsetsDirectional.fromSTEB(phone ? 10 : 16, 12, phone ? 12 : 20, 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final c in _chapters) ...[
            if (vols.length > 1 && c == _chapters.firstWhere((x) => x.vol == c.vol)) _volumeDivider(context, c.vol),
            Container(key: c.key, child: _amudChapter(context, c, library, today)),
          ],
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  border: BorderDirectional(end: BorderSide(color: paper.border)),
                ),
                child: rail,
              ),
              Expanded(child: list),
            ],
          ),
        ),
      ],
    );
  }

  Widget _volumeDivider(BuildContext context, _Vol v) {
    final paper = Paper.of(context);
    return Padding(
      key: _volKeys[v.sku],
      padding: const EdgeInsets.only(top: 18, bottom: 6),
      child: Row(
        children: [
          Text(
            v.numeral,
            style: TextStyle(fontFamily: serif, fontSize: 26, fontWeight: FontWeight.w800, color: paper.accent, height: 1),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              v.range,
              style: TextStyle(color: paper.muted, fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
          if (v.volume != null && widget.volumeTrailing != null) widget.volumeTrailing!(v.volume!),
        ],
      ),
    );
  }

  Widget _amudChapter(BuildContext context, _Chapter c, LibraryState library, Set<String> today) {
    final paper = Paper.of(context);
    if (c.front) return _foldedRow(context, c);
    final cells = c.entries.map((e) => (e, toCell(e, categoryId: widget.category?.id))).toList();
    final grid = cells.every((x) => RegExp(r'^\d+[ab]$').hasMatch(x.$2.index));
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (c.title.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            // A Hebrew or Yiddish interface names a bare
                            // "Chapter Two" as the perek itself; a title that
                            // carries a name keeps it.
                            text: _barePerek(context, c) ? 'פרק ${gematria(c.number!)}' : c.title,
                            style: TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontWeight: FontWeight.w800, fontSize: 17, color: paper.fg),
                          ),
                          if (c.number != null && !_barePerek(context, c))
                            TextSpan(
                              text: '   פרק ${gematria(c.number!)}',
                              style: TextStyle(fontFamily: hebrewSerif, fontSize: 15, color: paper.muted),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (c.intro != null && c.title.toLowerCase() != 'introduction')
                    TextButton(
                      onPressed: () => widget.onOpen(c.vol.sku, c.intro!.filename),
                      style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                      child: Text(context.t.introduction),
                    ),
                ],
              ),
            ),
          if (c.intro != null && c.title.toLowerCase() == 'introduction') _textRow(context, c.vol, c.intro!, toCell(c.intro!, categoryId: widget.category?.id)),
          if (grid)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (e, cell) in cells)
                  _AmudTile(
                    label: cell.index,
                    hebrew: cell.hebrew,
                    current: _isCurrent(c.vol, e),
                    read: library.isRead(c.vol.sku, e.filename),
                    today: today.contains(cell.index),
                    onTap: () => widget.onOpen(c.vol.sku, e.filename),
                  ),
              ],
            )
          else
            for (final (e, cell) in cells) _textRow(context, c.vol, e, cell),
        ],
      ),
    );
  }

  Widget _foldedRow(BuildContext context, _Chapter c) {
    final paper = Paper.of(context);
    final open = _open.contains(c);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() => open ? _open.remove(c) : _open.add(c)),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              child: Row(
                children: [
                  Text(
                    context.t.frontMatter,
                    style: TextStyle(color: paper.muted, fontWeight: FontWeight.w600),
                  ),
                  Text('  ·  ${context.t.pages(c.entries.length)}', style: TextStyle(color: paper.muted, fontSize: 12.5)),
                  const Spacer(),
                  Icon(open ? Icons.expand_less : Icons.expand_more, color: paper.muted, size: 20),
                ],
              ),
            ),
          ),
          if (open)
            for (final e in c.entries) _textRow(context, c.vol, e, toCell(e, categoryId: widget.category?.id)),
        ],
      ),
    );
  }

  Widget _textRow(BuildContext context, _Vol v, TocEntry e, TocCell cell, {double indent = 0}) {
    final paper = Paper.of(context);
    final current = _isCurrent(v, e);
    final label = cell.label.isNotEmpty ? cell.label : cell.full;
    final index = cell.index.length <= 6 && cell.label.isNotEmpty ? cell.index : '';
    return Material(
      color: current ? paper.accent.withValues(alpha: 0.10) : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => widget.onOpen(v.sku, e.filename),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(8 + indent, 8, 8, 8),
            child: Row(
              children: [
                if (index.isNotEmpty)
                  SizedBox(
                    width: 42,
                    child: Text(
                      index,
                      style: TextStyle(color: paper.accent, fontWeight: FontWeight.w700, fontSize: 13.5),
                    ),
                  ),
                Flexible(
                  child: Text(
                    label,
                    style: TextStyle(fontSize: 15, fontWeight: current ? FontWeight.w700 : FontWeight.w400, color: paper.fg),
                  ),
                ),
                const SizedBox(width: 8),
                const Expanded(child: _Leader()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _goTo() {
    final q = _go.text.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '');
    final m = RegExp(r'^(\d+)([ab])?$').firstMatch(q);
    if (m == null) return;
    final want = '${m[1]}${m[2] ?? 'a'}';
    for (final c in _chapters) {
      for (final e in c.entries) {
        if (toCell(e, categoryId: widget.category?.id).index == want) {
          widget.onOpen(c.vol.sku, e.filename);
          return;
        }
      }
    }
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.t.noDaf(want))), snackBarAnimationStyle: einkSnack);
  }

  // ── C: the printed table of contents ─────────────────────────────────────

  Widget _bookStyle(BuildContext context, List<_Vol> vols) {
    final paper = Paper.of(context);
    final book = widget.book;
    final phone = MediaQuery.sizeOf(context).width < 600;
    final heb = book == null ? '' : (tractateHebrew(book.title).isNotEmpty ? tractateHebrew(book.title) : (shelfHebrew[book.category] ?? ''));
    return SingleChildScrollView(
      key: _listKey,
      controller: _scroll,
      padding: EdgeInsets.fromLTRB(phone ? 14 : 24, 18 + (widget.onBack != null ? MediaQuery.paddingOf(context).top : 0), phone ? 14 : 24, 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.onBack != null)
                Padding(padding: const EdgeInsetsDirectional.only(end: 4, top: 4), child: IconButton(tooltip: context.t.back, onPressed: widget.onBack, icon: const BackButtonIcon())),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.t.contentsCaps,
                      style: labelStyle(paper, color: paper.accent),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      book?.title ?? context.t.contents,
                      style: TextStyle(
                        fontFamily: serif,
                        fontFamilyFallback: serifFallback,
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                        color: paper.fg,
                        height: 1.15,
                      ),
                    ),
                    if (heb.isNotEmpty)
                      Text(
                        heb,
                        textDirection: TextDirection.rtl,
                        style: TextStyle(fontFamily: hebrewSerif, fontSize: 18, color: paper.muted),
                      ),
                  ],
                ),
              ),
              if (widget.onClose != null) IconButton(tooltip: context.t.close, onPressed: widget.onClose, icon: const Icon(Icons.close)),
            ],
          ),
          if (widget.header != null) ...[const SizedBox(height: 14), widget.header!],
          const SizedBox(height: 10),
          Divider(color: paper.fg, thickness: 2, height: 18),
          for (final c in _chapters) ...[
            if (vols.length > 1 && c == _chapters.firstWhere((x) => x.vol == c.vol)) _volumeDivider(context, c.vol),
            Container(key: c.key, child: c.front ? _foldedRow(context, c) : _bookChapter(context, c)),
          ],
        ],
      ),
    );
  }

  Widget _bookChapter(BuildContext context, _Chapter c) {
    final paper = Paper.of(context);
    final cells = c.entries.map((e) => (e, toCell(e, categoryId: widget.category?.id))).toList();
    // A run of loose entries (no heading) reads as rows of their own.
    if (c.title.isEmpty) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final (e, cell) in cells) _textRow(context, c.vol, e, cell)]);
    }
    final single = c.entries.length <= 1 && c.intro == null;
    final open = _open.contains(c);
    final current = c.entries.any((e) => _isCurrent(c.vol, e)) || (c.intro != null && _isCurrent(c.vol, c.intro!));
    final count = c.entries.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () {
              if (single) {
                final target = c.entries.isNotEmpty ? c.entries.first : c.intro;
                if (target != null) widget.onOpen(c.vol.sku, target.filename);
              } else {
                setState(() => open ? _open.remove(c) : _open.add(c));
              }
            },
            child: Container(
              constraints: const BoxConstraints(minHeight: 52),
              decoration: BoxDecoration(
                border: BorderDirectional(
                  start: BorderSide(color: current ? paper.accent : Colors.transparent, width: 4),
                  bottom: BorderSide(color: paper.border),
                ),
              ),
              padding: const EdgeInsetsDirectional.fromSTEB(10, 10, 6, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 40,
                    child: Text(
                      c.number == null ? '' : gematria(c.number!),
                      textDirection: TextDirection.rtl,
                      style: TextStyle(fontFamily: hebrewSerif, fontSize: 20, fontWeight: FontWeight.w700, color: paper.accent),
                    ),
                  ),
                  Flexible(
                    child: Text(
                      c.title,
                      style: TextStyle(
                        fontFamily: serif,
                        fontFamilyFallback: serifFallback,
                        fontSize: 16.5,
                        fontWeight: current ? FontWeight.w800 : FontWeight.w700,
                        color: paper.fg,
                        height: 1.25,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Expanded(child: _Leader()),
                  const SizedBox(width: 8),
                  if (!single) ...[
                    Text(
                      '$count',
                      style: TextStyle(color: paper.muted, fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    Icon(open ? Icons.expand_less : Icons.expand_more, color: paper.muted, size: 20),
                  ],
                ],
              ),
            ),
          ),
        ),
        if (open && !single) ...[
          if (c.intro != null) _textRow(context, c.vol, c.intro!, toCell(c.intro!, categoryId: widget.category?.id), indent: 40),
          for (final (e, cell) in cells) _textRow(context, c.vol, e, cell, indent: 40),
          const SizedBox(height: 6),
        ],
      ],
    );
  }
}

class _AmudTile extends StatelessWidget {
  const _AmudTile({required this.label, required this.hebrew, required this.current, required this.read, required this.today, required this.onTap});
  final String label, hebrew;
  final bool current, read, today;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final bg = current ? paper.accent : (read ? paper.accent.withValues(alpha: 0.16) : paper.panel);
    final fg = current ? paper.accentContrast : paper.fg;
    return Semantics(
      button: true,
      selected: current,
      label: context.t.amudSemantics(label, read, today),
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: BorderSide(color: today ? const Color(0xFFA27A2E) : (current ? paper.accent : paper.border), width: today ? 2.5 : 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(9),
          onTap: onTap,
          child: SizedBox(
            width: 52,
            height: 48,
            child: ExcludeSemantics(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    label,
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: fg),
                  ),
                  if (hebrew.isNotEmpty)
                    Text(
                      hebrew,
                      textDirection: TextDirection.rtl,
                      style: TextStyle(fontFamily: hebrewSerif, fontSize: 11.5, color: current ? fg : paper.muted, height: 1.1),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Dotted leaders, as a printed contents page runs from title to number.
class _Leader extends StatelessWidget {
  const _Leader();

  @override
  Widget build(BuildContext context) => SizedBox(height: 12, child: CustomPaint(painter: _LeaderPainter(Paper.of(context).muted.withValues(alpha: 0.5))));
}

class _LeaderPainter extends CustomPainter {
  _LeaderPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (var x = 2.0; x < size.width - 2; x += 6) {
      canvas.drawCircle(Offset(x, size.height - 3), 0.9, paint);
    }
  }

  @override
  bool shouldRepaint(_LeaderPainter old) => old.color != color;
}

/// A chapter titled only by its number ("Chapter Two", "Perek 3"), in a
/// Hebrew or Yiddish interface: shown as "פרק ב" instead.
bool _barePerek(BuildContext context, _Chapter c) =>
    context.t.rtl && c.number != null && RegExp(r'^(chapter|perek)\s+\S+$', caseSensitive: false).hasMatch(c.title.trim());
