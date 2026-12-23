import 'dart:math' as math;
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint, defaultTargetPlatform;
import 'package:flutter/semantics.dart' show SemanticsBinding;

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:provider/provider.dart';

import '../../core/bnh.dart';
import '../../core/free_texts.dart' show isFreeFile;
import '../../core/readalong/daf_words.dart';
import '../../core/workers.dart';
import '../../eink/eink.dart';
import '../../eink/progress.dart';
import '../../render/model.dart';
import '../../render/tzuras_hadaf.dart';
import '../../render/xml_renderer.dart';
import '../../state/library.dart' show LibraryState;
import '../../state/session.dart';
import '../../state/sync.dart';
import 'amud_panel.dart';
import 'daf_ink.dart';
import 'daf_raster.dart';
import 'daf_semantics.dart';
import 'read_along_marks.dart';
import 'learn_view.dart' show DafGlosses;
import 'marks.dart';
import 'page_zoom.dart';
import '../theme.dart';
import '../../core/catalog.dart';
import 'selection_tooltip.dart';
import 'statements.dart' show overlayTint;
import '../../state/settings.dart';
import '../../l10n/strings.dart';

/// Prints a PDF page on the reader's paper: white becomes the paper, black the
/// ink, and everything between maps along that line. In dark mode that turns
/// the page over, light text on the night paper, without re-rendering it.
Widget onPaper(BuildContext context, Widget page) {
  final paper = Paper.of(context);
  final bg = paper.bg, fg = paper.fg;
  // White paper and black ink make the filter the identity, and a filter is
  // not free: it renders the page into an offscreen layer at its on-screen
  // size, so zoomed 3x a daf costs a ~58 MB layer refilled every frame (on
  // the Kindle that was seconds per frame). Skip it when it changes nothing.
  if (bg.r == 1 && bg.g == 1 && bg.b == 1 && fg.r == 0 && fg.g == 0 && fg.b == 0) return page;
  // out = fg + (bg - fg) * in, per channel; the matrix works in 0..255.
  List<double> row(double b, double f, int channel) {
    final r = [0.0, 0.0, 0.0, 0.0, f * 255];
    r[channel] = b - f;
    return r;
  }

  return ColorFiltered(colorFilter: ColorFilter.matrix([...row(bg.r, fg.r, 0), ...row(bg.g, fg.g, 1), ...row(bg.b, fg.b, 2), 0, 0, 0, 1, 0]), child: page);
}

/// Opens a PDF once and keeps it open for the widget's lifetime.
///
/// `PdfDocumentViewBuilder` with a fresh `PdfDocumentRefData` per build sent
/// the reader into an endless reload: each load completing rebuilt the row,
/// which made a new reference, which loaded again, so nothing was ever
/// painted. Owning the document in State breaks that loop.
Future<PdfDocument> openPdf(Uint8List bytes, String name) async {
  await pdfrxFlutterInitialize();
  // pdfium may take ownership of (and detach) the buffer it is given on web,
  // so hand it a copy and keep the original intact for a reopen.
  return PdfDocument.openData(Uint8List.fromList(bytes), sourceName: name);
}

/// A PDF file of a volume (an appendix, a chart), page by page at the
/// reading width.
class PdfSectionView extends StatefulWidget {
  const PdfSectionView({super.key, required this.bytes, this.name = 'section.pdf'});
  final Uint8List bytes;
  final String name;

  @override
  State<PdfSectionView> createState() => _PdfSectionViewState();
}

class _PdfSectionViewState extends State<PdfSectionView> {
  late Future<PdfDocument> _document = openPdf(widget.bytes, widget.name);

  @override
  void didUpdateWidget(PdfSectionView old) {
    super.didUpdateWidget(old);
    if (!identical(old.bytes, widget.bytes)) {
      _close();
      _document = openPdf(widget.bytes, widget.name);
    }
  }

  void _close() => _document.then((d) => d.dispose()).ignore();

  @override
  void dispose() {
    _close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: FutureBuilder<PdfDocument>(
            future: _document,
            builder: (context, snap) {
              if (snap.hasError) {
                return Padding(
                  padding: const EdgeInsets.all(40),
                  child: Text(context.t.pdfFailed(snap.error!), style: TextStyle(color: paper.muted)),
                );
              }
              final document = snap.data;
              if (document == null) {
                return const Padding(
                  padding: EdgeInsets.all(60),
                  child: Center(child: Busy()),
                );
              }
              return Column(
                children: [
                  for (var i = 0; i < document.pages.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: AspectRatio(
                        aspectRatio: document.pages[i].width / document.pages[i].height,
                        child: onPaper(context, PdfPageView(document: document, pageNumber: i + 1, backgroundColor: Colors.white)),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// What a daf needs once fetched: the Vilna PDF's bytes, its tappable
/// layout, and the translation phrases it points into. Kept for the few most
/// recent dafim, so scrolling back up does not fetch and parse again.
class _DafData {
  _DafData(this.pdf, this.layout, this.pairs, [this.statementTypes = const {}]);
  final Uint8List pdf;
  final DafLayout layout;
  final Map<String, PhrasePair> pairs;

  /// Translation phrase id → the type of its statement: what a Gemara phrase
  /// (through its `rid`) is shaded by when statement breakdown is on.
  final Map<String, StatementType> statementTypes;

  /// The whole amud's elucidation, made when first asked for and kept with
  /// the daf, so the panel following the reader does not rebuild it.
  late final List<AmudEntry> entries = amudEntries(layout, pairs);

  /// Its words as they are read aloud, likewise, for read-along.
  late final List<DafSpoken> spoken = dafSpoken(layout, pairs);
}

final _dafCache = <String, _DafData>{};

/// Each daf's page proportions once its PDF has been opened, for drawing it
/// beside another before it is opened again.
final _dafAspects = <String, double>{};
const _dafCacheSize = 6;

void _remember(String file, _DafData data) {
  _dafCache.remove(file);
  _dafCache[file] = data;
  while (_dafCache.length > _dafCacheSize) {
    _dafCache.remove(_dafCache.keys.first);
  }
}

/// Lets only a couple of dafim fetch and open at once.
///
/// The reader lays out its neighbours around the one being read, and each
/// daf is three files and a pdfium document. Started together, a dozen of
/// them competed with the one on screen; queued, the visible one is first and
/// a daf scrolled past before its turn never starts at all.
class _DafGate {
  // On e-ink one at a time: the CPU is slow and RAM tight, and the page being
  // read should not share either with the ones around it.
  static int get _limit => Eink.enabled ? 1 : 2;
  static int _running = 0;
  static final _waiting = <(Completer<void>, double Function())>[];

  /// [distance] says how far the waiting daf is from the middle of the
  /// screen; whichever is nearest goes next, so the daf being read is never
  /// stuck behind the ones above it that the list happened to build first.
  static Future<void> acquire(Completer<void> ticket, double Function() distance) {
    _waiting.add((ticket, distance));
    // Handed out on the next turn of the event loop rather than at once: the
    // dafim the list lays out together all ask within the same moment, and
    // the nearest of them should start first, not the first to ask.
    _schedule();
    return ticket.future;
  }

  /// Gives a waiting ticket back without having run.
  static void cancel(Completer<void> ticket) => _waiting.removeWhere((w) => w.$1 == ticket);

  static void release() {
    _running = (_running - 1).clamp(0, _limit);
    _schedule();
  }

  static bool _pending = false;
  static void _schedule() {
    if (_pending) return;
    _pending = true;
    Timer.run(() {
      _pending = false;
      while (_running < _limit && _waiting.isNotEmpty) {
        var best = 0;
        var bestDistance = double.infinity;
        for (var i = 0; i < _waiting.length; i++) {
          final d = _waiting[i].$2();
          if (d < bestDistance) (best, bestDistance) = (i, d);
        }
        _running++;
        _waiting.removeAt(best).$1.complete();
      }
    });
  }
}

class _Daf {
  _Daf(this.file, this.pdf, this.data);
  final String file;
  final PdfDocument pdf;
  final _DafData data;

  /// Who is showing it: the page itself, and its picture beside another.
  int _holders = 0;

  /// The dafim open, the last few let go kept open a while: scrolled back
  /// to, or shown beside the next one, a page is there at once.
  static final _open = <String, _Daf>{};
  static int get _idleKept => Eink.enabled ? 0 : 4;

  /// [file]'s daf if it is open, held until [release]d.
  static _Daf? take(String file) {
    final daf = _open.remove(file);
    if (daf == null) return null;
    daf._holders++;
    return _open[file] = daf;
  }

  /// Holds a daf just opened; if the same one was opened meanwhile, that.
  static _Daf hold(_Daf daf) {
    if (take(daf.file) case final had?) {
      daf.pdf.dispose();
      return had;
    }
    daf._holders++;
    return _open[daf.file] = daf;
  }

  void release() {
    _holders--;
    final idle = [for (final d in _open.values) if (d._holders <= 0) d];
    for (final d in idle.take(math.max(0, idle.length - _idleKept))) {
      _open.remove(d.file);
      d.pdf.dispose();
    }
  }
}

typedef _DafText = ({DafLayout layout, Map<String, PhrasePair> pairs, Map<String, StatementType> types});

/// Reads a daf's coordinate map, and the elucidation beside it: tens of
/// milliseconds each (hundreds on a Kindle), so on a worker.
_DafText _readDaf(({Uint8List map, Uint8List? text, String name}) job) {
  final layout = parseDafLayout(utf8.decode(job.map, allowMalformed: true));
  final text = job.text;
  if (text == null) return (layout: layout, pairs: const {}, types: const {});
  final doc = renderSection(job.name, utf8.decode(text, allowMalformed: true), const RenderOptions(mode: 'interlinear'));
  // The page names the English edition's phrases; the Hebrew's are numbered
  // the same.
  String english(String id) => id.replaceFirst('-heb-', '-eng-');
  // The free edition's lines are nobody's phrases but its own.
  if (isFreeFile(job.name)) return (layout: dafByLines(layout, doc.pairs), pairs: doc.pairs, types: const {});
  return (
    layout: layout,
    pairs: {for (final e in doc.pairs.entries) english(e.key): e.value},
    types: {for (final e in doc.statementTypeOfPhrase.entries) english(e.key): e.value},
  );
}

/// Reader mode on traditional pages: each page lists its phrases in reading
/// order and can say where one is, so the reader can step through them, from
/// one amud into the next, exactly as it steps through text.
class DafSteps extends ChangeNotifier {
  final Map<String, DafHandle> pages = {};

  /// The whole-amud panel and the pages, kept in step (see [AmudFollow]).
  final follow = AmudFollow();

  @override
  void dispose() {
    follow.dispose();
    super.dispose();
  }

  String? file, phrase;

  /// Told when a page has been laid out and can say where its phrases are.
  void Function(String file)? onArrived;

  /// While stepping, a tap on the page is a step, not a selection.
  bool locked = false;

  /// A zoom asked for from the keyboard (ctrl +/-/0): which page, by how much
  /// (0 to fit), and a serial so a repeat is seen.
  String? zoomFile;
  double zoomDelta = 0;
  int zoomSerial = 0;

  void zoom(String file, double delta) {
    zoomFile = file;
    zoomDelta = delta;
    zoomSerial++;
    notifyListeners();
  }

  /// The page open in the zoomed viewer, and the viewer itself, for the
  /// keyboard and the reader's stepping to drive.
  String? viewing;
  PageZoomController? viewer;

  /// Told when a page's viewer opens or closes.
  VoidCallback? onViewer;

  /// Told when the open viewer comes to rest.
  VoidCallback? onRest;

  /// The reader's amud before or after [file] ([delta] -1 or 1) when it is a
  /// traditional page too, and the way there: for the viewer's arrows.
  String? Function(String file, int delta)? amudBeside;
  void Function(String file)? goTo;

  /// A zoom carried from one amud's viewer to the next: the page that opens
  /// it (once it is laid out), at what scale, and showing what.
  ///
  /// [exact] is a viewer moved on to the amud beside it: opened with the page
  /// exactly where [from], still open until then, drew it beside its own.
  /// [apart] is how far that is from [from]'s own page, on the scene: the
  /// reader may move or zoom it on before the next page is ready.
  ({String file, double scale, Offset offset, String? phrase, bool fromEnd, bool exact, PageZoomController? from, Offset apart})? carry;

  /// A carry not taken up by then (the page never came) is dropped, so it
  /// cannot spring the viewer open on that page later.
  DateTime carryUntil = DateTime(0);

  /// Moves the open viewer to [file]'s page: this one closes at once and
  /// that one opens at the same zoom when it can, at [phrase] or else at
  /// the start of the amud (its end, [fromEnd], going back). False when no
  /// viewer is open.
  bool carryTo(String file, {String? phrase, bool fromEnd = false}) {
    final open = viewer;
    if (open == null) return false;
    // At about fit (flying back to it, or pinched below it) there is no zoom
    // to carry: the page is only closed.
    if (open.scale <= 1.05) {
      open.close();
      return true;
    }
    carry = (file: file, scale: open.scale, offset: open.offset, phrase: phrase, fromEnd: fromEnd, exact: false, from: null, apart: Offset.zero);
    carryUntil = DateTime.now().add(const Duration(seconds: 8));
    open.close();
    notifyListeners();
    return true;
  }

  /// The open viewer, moved by the reader onto [file]'s page drawn beside
  /// its own: that page's viewer opens at [scale] with its top-left corner at
  /// [offset], and only then does this one close, so nothing in between is
  /// seen. Until the page has come (its files still being fetched, say) this
  /// one stays as it is, with the picture of that one in it.
  void handOff(String file, double scale, Offset offset) {
    final open = viewer;
    if (open == null) return;
    carry = (file: file, scale: scale, offset: offset, phrase: null, fromEnd: false, exact: true, from: open, apart: (offset - open.offset) / open.scale);
    notifyListeners();
  }

  /// Takes up a hand-off to [file] (see [handOff]) in its page's [zoom]:
  /// open there, and the viewer it came from closed in the same frame. False
  /// when there is none for [file], or the viewer could not open yet.
  bool takeHandOff(String file, PageZoomController zoom) {
    final c = carry;
    if (c == null || !c.exact || c.file != file) return false;
    final from = c.from;
    var scale = c.scale;
    var offset = c.offset;
    if (from != null && from != zoom) {
      // Closed since, or taken back to its own page: nothing to carry on.
      if (!from.viewing || from.reached == 0) {
        carry = null;
        return false;
      }
      // Under a finger, or still moving: taken up when it comes to rest,
      // which hands it over again.
      if (!from.atRest) return false;
      scale = from.scale;
      offset = from.offset + c.apart * scale;
    }
    zoom.open(scale, exact: offset);
    if (!zoom.viewing) return false;
    carry = null;
    if (c.from != zoom) c.from?.close();
    return true;
  }

  /// Brings [id] into view in [file]'s open viewer: true when it did, and
  /// the reader's list is not to be scrolled for it. A viewer open on
  /// another amud is carried over to [file] instead (and false returned, so
  /// the list brings that page up).
  bool reveal(String file, String id) {
    if (viewing == file) return pages[file]?.reveal?.call(id) ?? false;
    if (viewing != null) carryTo(file, phrase: id);
    return false;
  }

  void select(String? f, String? p) {
    if (f == file && p == phrase) return;
    file = f;
    phrase = p;
    notifyListeners();
  }
}

class DafHandle {
  DafHandle(this.order, this.pair, this.rect, [this.words, this.layout, this.entries, this.rid, this.reveal, this._spoken, this.wordRect, this.revealWord]);

  /// Everything read aloud on the page, for read-along; worked out when
  /// first asked for.
  late final List<DafSpoken> spoken = _spoken?.call() ?? const [];
  final List<DafSpoken> Function()? _spoken;

  /// Where a word read aloud is on screen now, and bringing it into view in
  /// the page's open viewer (false when it is not open).
  final Rect? Function(DafSpoken word)? wordRect;
  final bool Function(DafSpoken word)? revealWord;

  /// Pans the page's open viewer to the phrase; false when it is not open.
  final bool Function(String id)? reveal;
  final List<String> order;
  final PhrasePair? Function(String id) pair;

  /// The translation phrase a printed phrase pairs with: the id the text
  /// views use, so learn together can tell a partner on either.
  final String? Function(String id)? rid;

  /// The printed words of a phrase, for a mark made on it.
  final List<PageWord> Function(String id)? words;

  /// Where the phrase is on screen now (its first line), or null.
  final Rect? Function(String id) rect;

  /// A Vilna page's layout, for the reader's sheet to list what is on it.
  final DafLayout? layout;

  /// A Vilna page's whole-amud elucidation, for the panel.
  final List<AmudEntry>? entries;
}

/// Tzuras HaDaf: the traditional Vilna page, with every printed phrase
/// tappable for its elucidated translation, the Rashi and Tosafos on the
/// tapped words lit up, and zoom that moves like a map (see [PageZoom]).
class DafPageView extends StatefulWidget {
  const DafPageView({super.key, required this.file, required this.onPhrase, this.steps, this.onRecord, this.partner});
  final String file;

  /// Learn together: the partner's phrase (a translation id) and colour,
  /// painted on the printed words it pairs with.
  final (String, Color)? partner;
  final void Function(PhrasePair? pair, String id) onPhrase;
  final DafSteps? steps;

  /// A note or bookmark badge on the page tapped.
  final void Function(BnhRecord record, Offset? at)? onRecord;

  @override
  State<DafPageView> createState() => _DafPageViewState();
}

class _DafPageViewState extends State<DafPageView> {
  /// The daf once open, held; what kept it from opening; or neither yet.
  _Daf? _open;
  Object? _error;
  bool _loading = false;
  Timer? _settle;
  Completer<void>? _ticket;
  bool _disposed = false;

  String? _selected;
  String? _selectedComment;
  final _sceneKey = GlobalKey();

  /// The loaded page's real proportions, once known.
  double? _aspect;
  double _sx = 1, _sy = 1;
  DafLayout? _layout;

  int _zoomSeen = 0;

  void _onSteps() {
    final steps = widget.steps!;
    if (steps.zoomSerial != _zoomSeen) {
      _zoomSeen = steps.zoomSerial;
      if (steps.zoomFile == widget.file) steps.zoomDelta == 0 ? _zoom.fit() : _zoom.zoomBy(steps.zoomDelta);
    }
    _takeCarry();
    final sel = steps.file == widget.file ? steps.phrase : null;
    if (sel != _selected && !_disposed) {
      setState(() {
        _selected = sel;
        _selectedComment = null;
      });
    }
  }

  /// A phrase's first line on the scene (the page at fit), or null.
  Rect? _sceneRectOf(String id) {
    final phrase = _layout?.phrases.where((p) => p.id == id).firstOrNull;
    if (phrase == null || phrase.rects.isEmpty) return null;
    final r = phrase.rects.first;
    return Rect.fromLTRB(r.left * _sx, (r.top + (r.bottom - r.top) * 0.36) * _sy, r.right * _sx, r.bottom * _sy);
  }

  /// Where a phrase is on screen.
  Rect? _rectOf(String id) => _globalRect(_sceneRectOf(id));

  /// A rectangle of the scene on screen: through the scene's own transform,
  /// so it is right in the list and in the zoomed viewer alike.
  Rect? _globalRect(Rect? local) {
    final box = _sceneKey.currentContext?.findRenderObject();
    if (local == null || box is! RenderBox || !box.attached) return null;
    return MatrixUtils.transformRect(box.getTransformTo(null), local);
  }

  /// Where a word read aloud is printed, on the scene.
  Rect? _wordRect(DafSpoken word) {
    final rects = [for (final id in word.words) ...?_layout?.words[id]?.rects];
    if (rects.isEmpty) return _sceneRectOf(word.phrase);
    final r = rects.first;
    return Rect.fromLTRB(r.left * _sx, (r.top + (r.bottom - r.top) * 0.36) * _sy, r.right * _sx, r.bottom * _sy);
  }

  bool _revealWord(DafSpoken word) {
    final rect = _wordRect(word);
    // With the line or two after it, which are read next.
    return rect != null && _zoom.reveal(Rect.fromLTRB(rect.left, rect.top, rect.right, rect.bottom + _gemaraLinePt * _sy * 2));
  }

  bool _reveal(String id) {
    final phrase = _layout?.phrases.where((p) => p.id == id).firstOrNull;
    final first = _sceneRectOf(id);
    if (phrase == null || first == null) return false;
    // Its first line, where the tooltip sits: the whole of a wrapped phrase
    // is as wide as the column, more than a zoomed-in screen.
    return _zoom.reveal(first, above: _tooltipRoom(phrase));
  }

  /// The page last built, for what is asked of it between builds.
  _Daf? _built;

  /// About how much room the phrase's tooltip takes over it, on screen: the
  /// tooltip keeps one size at any zoom, so this is pixels, not page.
  double _tooltipRoom(PagePhrase phrase) {
    final daf = _built;
    if (daf == null) return 0;
    final runs = _tooltipFor(daf, phrase)?.$1;
    if (runs == null || runs.isEmpty) return 0;
    final font = (_gemaraLinePt * _sy * _tooltipLineRatio).clamp(_tooltipMinFont, _tooltipMaxFont);
    final screen = MediaQuery.sizeOf(context).width;
    final width = math.min(screen - 24, 380.0 * font / 14.5) - 24;
    final chars = runs.fold<int>(0, (n, r) => n + r.text.length);
    final lines = (chars * font * 0.5 / math.max(width, 80)).ceil().clamp(1, 12);
    return lines * font * 1.35 + 15 + DafTooltipLayout.gap;
  }

  final _zoom = PageZoomController();

  /// The zoom at rest, for what is redone only once a move ends: the page's
  /// raster and the Learn glosses' size.
  double _settled = 1;
  bool _wasViewing = false;

  /// The page's own raster follows the zoom by itself (see [DafRaster]).
  void _onSettled() {
    final s = _zoom.settled.value;
    if (!_disposed && s != _settled) setState(() => _settled = s);
  }

  /// The viewer opened or closed: the reader is told, so its keys and its
  /// stepping go to the viewer while it is open.
  void _onZoom() {
    final viewing = _zoom.viewing;
    if (viewing == _wasViewing) return;
    _wasViewing = viewing;
    // Zoomed once, the hint has done its work.
    if (viewing && _hint) setState(() => _hint = false);
    final steps = widget.steps;
    if (steps == null) return;
    if (viewing && !Eink.enabled) {
      // This page's own picture, ready for the next amud's viewer to show
      // it beside that one once the reader moves on. Not before the move is
      // over: it is as much work as the page itself.
      Timer(const Duration(milliseconds: 500), () {
        if (_disposed || !_zoom.viewing) return;
        if (_built?.pdf case final pdf?) AmudPictures.draw(widget.file, pdf, AmudPictures.widthFor(context)).ignore();
      });
    }
    if (viewing) {
      steps
        ..viewing = widget.file
        ..viewer = _zoom;
    } else if (steps.viewer == _zoom) {
      steps
        ..viewing = null
        ..viewer = null;
    }
    steps.onViewer?.call();
  }

  /// Opens this page's viewer for a zoom carried from the amud before or
  /// after, once the page is laid out.
  ///
  /// Left with the steps until taken: going to the page may rebuild the
  /// reader's list, and this state with it, before the frame it waits for.
  void _takeCarry() {
    final steps = widget.steps;
    final carry = steps?.carry;
    if (carry == null || carry.file != widget.file || _layout == null) return;
    if (!carry.exact && DateTime.now().isAfter(steps!.carryUntil)) {
      steps.carry = null;
      return;
    }
    // A post-frame callback asks for no frame: one is asked for here, so
    // the viewer opens without waiting on something else to draw.
    WidgetsBinding.instance.scheduleFrame();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed || !identical(steps!.carry, carry)) return;
      if (carry.exact) {
        steps.takeHandOff(widget.file, _zoom);
        return;
      }
      steps.carry = null;
      final phrase = carry.phrase == null ? null : _layout?.phrases.where((p) => p.id == carry.phrase).firstOrNull;
      final show = carry.phrase == null ? null : _sceneRectOf(carry.phrase!);
      _zoom.open(
        carry.scale,
        show: show,
        corner: carry.fromEnd ? Alignment.bottomLeft : Alignment.topRight,
        at: carry.offset,
        above: phrase == null ? 0 : _tooltipRoom(phrase),
      );
    });
  }

  /// Whether the open viewer goes to the amud before and after by buttons,
  /// rather than by moving the page on into it: on e-ink, and for a screen
  /// reader, which has no use for a page half seen, and for which the list
  /// must not be made anew beneath the viewer (Flutter loses track of what a
  /// hidden list, its pages carried over, says; the viewer is closed first).
  bool get _turnByButton => Eink.enabled || SemanticsBinding.instance.semanticsEnabled;

  /// From the open viewer to the amud before or after, at the same zoom.
  VoidCallback? _turn(int delta) {
    final steps = widget.steps;
    final to = steps?.amudBeside?.call(widget.file, delta);
    final goTo = steps?.goTo;
    if (to == null || goTo == null) return null;
    return () {
      steps!.carryTo(to, fromEnd: delta < 0);
      goTo(to);
    };
  }

  /// The amud before and after this one, drawn beside it in the viewer, and
  /// the move on to either once the reader is looking at it.
  PageNeighbours? _neighbours() {
    final steps = widget.steps;
    final beside = steps?.amudBeside;
    final goTo = steps?.goTo;
    if (beside == null || goTo == null) return null;
    final before = beside(widget.file, -1), after = beside(widget.file, 1);
    if (before == null && after == null) return null;
    PageNeighbour of(String file) => PageNeighbour(aspect: _dafAspects[file] ?? dafAspect(file), builder: (_) => AmudPreview(file: file));
    return PageNeighbours(
      before: before == null ? null : of(before),
      after: after == null ? null : of(after),
      onReach: (delta, scale, offset) {
        final to = delta < 0 ? before : after;
        if (to == null) return;
        steps!.handOff(to, scale, offset);
        goTo(to);
      },
    );
  }

  /// The one-time hint, claimed by the first page read.
  static bool _hintClaimed = false;
  bool _hint = false;

  @override
  void initState() {
    super.initState();
    _zoom
      ..addListener(_onZoom)
      ..onRest = (() => widget.steps?.onRest?.call())
      ..settled.addListener(_onSettled);
    widget.steps?.addListener(_onSteps);
    // Open still from a moment ago: there at once.
    _open = _Daf.take(widget.file);
    if (_open != null) return;
    // A daf the list only lays out while being flung past is gone again
    // before this fires, and so never fetches anything.
    _settle = Timer(Duration(milliseconds: _dafCache.containsKey(widget.file) ? 0 : 180), _start);
  }

  Future<void> _start() async {
    if (_disposed) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final daf = _Daf.hold(await _load());
      if (_disposed) {
        daf.release();
        return;
      }
      setState(() => _open = daf);
    } catch (e) {
      if (_disposed) return;
      debugPrint('OpenScroll: ${widget.file} did not open ($e)');
      setState(() => _error = e);
    }
  }

  Future<_Daf> _load() async {
    var data = _dafCache[widget.file];
    final session = context.read<Session>();
    if (data == null) {
      // On e-ink a daf more than a screen from the middle waits until it is
      // scrolled near instead of loading (and costing RAM) eagerly.
      if (Eink.enabled) {
        await WidgetsBinding.instance.endOfFrame; // laid out, so it has a place
        while (!_disposed && mounted && _distanceFromCentre() > MediaQuery.sizeOf(context).height) {
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        if (_disposed) throw StateError('closed');
      }
      final ticket = _ticket = Completer<void>();
      await _DafGate.acquire(ticket, _distanceFromCentre);
      try {
        if (_disposed) throw StateError('closed');
        final companions = tzurasHadafCompanions(widget.file)!;
        final (pdf, map, text) = await (session.file(companions.pdf), session.file(companions.xml), _elucidation(session, companions.translation)).wait;
        final read = await Workers.run(_readDaf, (map: map, text: text?.$2, name: text?.$1 ?? companions.translation), weight: 1 << 20, urgent: true);
        data = _DafData(pdf, read.layout, read.pairs, read.types);
        _remember(widget.file, data);
      } finally {
        _ticket = null;
        _DafGate.release();
      }
    }
    final pdf = await openPdf(data.pdf, tzurasHadafCompanions(widget.file)!.pdf);
    if (_disposed) {
      pdf.dispose();
      throw StateError('closed');
    }
    return _Daf(widget.file, pdf, data);
  }

  /// Refused by the account this launch: not asked for again at every daf.
  static final _refused = <String>{};

  /// The elucidation the page's phrases are linked to, and its file's name:
  /// the English edition's, or, for an account without it, the Hebrew's, or
  /// for one with neither the free edition's Steinsaltz. It is extra: the
  /// Vilna edition reads without any, so a page is never kept from opening.
  static Future<(String, Uint8List)?> _elucidation(Session session, String own) async {
    final names = isFreeFile(own)
        ? [own]
        : [own, own.replaceFirst('-eng-', '-heb-'), if (own.startsWith('tal-bav-') && session.settings.fetchSefaria) own.replaceFirst('-eng-', '-sef-')];
    for (final name in names) {
      // Another account may be linked meanwhile.
      final key = '${session.linked} $name';
      if (_refused.contains(key)) continue;
      try {
        return (name, await session.file(name));
      } catch (e) {
        if (LibraryState.isRefusal(e)) _refused.add(key);
      }
    }
    return null;
  }

  /// How far this daf is from the middle of the screen, for [_DafGate].
  double _distanceFromCentre() {
    final box = context.findRenderObject();
    if (_disposed || box is! RenderBox || !box.attached || !box.hasSize) return double.infinity;
    final top = box.localToGlobal(Offset.zero).dy;
    final centre = MediaQuery.sizeOf(context).height / 2;
    final bottom = top + box.size.height;
    if (top <= centre && bottom >= centre) return 0;
    return top > centre ? top - centre : centre - bottom;
  }

  @override
  void dispose() {
    _disposed = true;
    widget.steps?.removeListener(_onSteps);
    widget.steps?.pages.remove(widget.file);
    if (widget.steps?.viewer == _zoom) {
      widget.steps!
        ..viewer = null
        ..viewing = null;
    }
    _zoom.dispose();
    _settle?.cancel();
    final ticket = _ticket;
    if (ticket != null && !ticket.isCompleted) _DafGate.cancel(ticket);
    _open?.release();
    super.dispose();
  }

  // ── Selection ─────────────────────────────────────────────────────────────

  void _tapPhrase(_Daf daf, PagePhrase phrase) {
    if (widget.steps?.locked ?? false) return;
    widget.steps?.select(widget.file, phrase.id);
    // With the whole amud open, its English comes up in the panel too.
    if (context.read<Settings>().wholeAmud) widget.steps?.follow.pageTapped(widget.file, phrase.id);
    setState(() {
      _selected = phrase.id;
      _selectedComment = null;
    });
    widget.onPhrase(daf.data.pairs[phrase.rid], phrase.rid);
  }

  /// A lit Rashi or Tosafos tapped: it, and the Gemara words it is on.
  void _tapComment(_Daf daf, PageComment comment, PagePhrase citing) {
    if (widget.steps?.locked ?? false) return;
    setState(() {
      _selected = null;
      _selectedComment = comment.id;
    });
    widget.onPhrase(daf.data.pairs[citing.rid], citing.rid);
  }

  /// A tap while reading along moves the reading to the word tapped.
  void _tapReadAlong(DafLayout layout, Offset at) {
    PagePhrase? phrase;
    String? word;
    var nearest = double.infinity;
    for (final p in layout.phrases) {
      if (!p.rects.any((r) => at.dx >= r.left * _sx && at.dx <= r.right * _sx && at.dy >= r.top * _sy && at.dy <= r.bottom * _sy)) continue;
      phrase = p;
      for (final id in p.words) {
        for (final r in layout.words[id]?.rects ?? const <PageRect>[]) {
          final d = (Offset((r.left + r.right) / 2 * _sx, (r.top + r.bottom) / 2 * _sy) - at).distance;
          if (d < nearest) (nearest, word) = (d, id);
        }
      }
      break;
    }
    if (phrase != null) readAlongDafTap?.call(widget.file, phrase.id, word);
  }

  /// The tooltip's text and the line it sits over, when a phrase here is
  /// selected, has a translation, and the reader wants tooltips. The margin's
  /// notes are not in it: they are on the page, beside the Gemara.
  (List<Run>, PageRect)? _tooltipFor(_Daf daf, PagePhrase? selected) {
    if (selected == null || selected.rects.isEmpty) return null;
    if (!context.read<Settings>().translationCard && !(widget.steps?.locked ?? false)) return null;
    final runs = tooltipSide(daf.data.pairs[selected.rid], ViewMode.tzurasHadaf) ?? const <Run>[];
    if (runs.isEmpty) return null;
    return (runs, selected.rects.first);
  }

  /// Where the selected phrase's tooltip sits, decided once (see
  /// [DafTooltipLayout]); a new one for each phrase selected.
  TooltipPin? _pin;
  String? _pinned;
  TooltipPin _pinFor(String id) {
    if (_pinned != id || _pin == null) {
      _pinned = id;
      _pin = TooltipPin();
    }
    return _pin!;
  }

  /// The Gemara's column on the scene where [at] is: how wide the Gemara is
  /// printed on the few lines around it, not over the whole page. The
  /// Gemara is narrow between Rashi and Tosafos and runs the full width
  /// below them, so the page's whole extent let the tooltip spread over the
  /// commentaries beside a narrow stretch.
  ///
  /// Each line's own extent, then the median of their edges: a paragraph's
  /// short last line, or one line of the wide part at the edge of the band,
  /// does not pull the column in or out.
  Rect? _gemaraRect(DafLayout layout, Rect at) {
    final line = _gemaraLinePt * _sy;
    final top = at.top - line * 3.5, bottom = at.bottom + line * 3.5;
    final lines = <int, (double, double)>{};
    Rect? all;
    for (final p in layout.phrases) {
      for (final r in p.rects) {
        final box = Rect.fromLTRB(r.left * _sx, r.top * _sy, r.right * _sx, r.bottom * _sy);
        if (box.center.dy < top || box.center.dy > bottom) continue;
        all = all == null ? box : all.expandToInclude(box);
        final key = (box.center.dy / (line * 0.6)).round();
        final seen = lines[key];
        lines[key] = seen == null ? (box.left, box.right) : (math.min(seen.$1, box.left), math.max(seen.$2, box.right));
      }
    }
    if (all == null || lines.isEmpty) return all;
    double median(List<double> v) => (v..sort())[v.length ~/ 2];
    final left = median([for (final e in lines.values) e.$1]);
    final right = median([for (final e in lines.values) e.$2]);
    return right - left < line ? all : Rect.fromLTRB(left, all.top, right, all.bottom);
  }

  /// The part of [context]'s box that its scrolling list shows, in that
  /// box's coordinates; null outside a list.
  static Rect? Function()? _visibleIn(BuildContext context) {
    final scrollable = Scrollable.maybeOf(context);
    if (scrollable == null) return null;
    Rect? last;
    return () {
      final box = context.findRenderObject();
      final port = scrollable.context.findRenderObject();
      if (box is! RenderBox || port is! RenderBox || !box.attached || !port.attached || !port.hasSize) return null;
      // From one to the other, not by way of the whole screen: this is asked
      // in the middle of layout, and the page is never scaled in the list.
      try {
        return last = -MatrixUtils.transformPoint(box.getTransformTo(port), Offset.zero) & port.size;
      } on AssertionError {
        // Debug builds only: the list stretched past its end is a transform
        // that must not be asked for its size just now. A frame ago will do.
        return last;
      }
    };
  }

  /// The tooltip tapped: it goes, and the selection with it.
  void _dismissTooltip(_Daf daf) {
    setState(() {
      _selected = null;
      _selectedComment = null;
    });
    widget.steps?.select(null, null);
    widget.onPhrase(null, '');
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Center(
      // The traditional page takes the whole width it is given.
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: double.infinity),
        child: Padding(
          padding: EdgeInsets.zero,
          // The same box whether loaded or not, so nothing moves on arrival.
          // The box takes the printed page's own proportions (the Yerushalmi's
          // sheet is not the Bavli's): drawn into a box of other proportions
          // the page was letterboxed while the highlights filled the box, and
          // drifted further off down the page.
          child: AspectRatio(
            // At fit in the list; zoomed, the page is shown in a viewer over
            // the reader and this keeps its place (see [PageZoom]).
            aspectRatio: _aspect ?? dafAspect(widget.file),
            child: switch ((_open, _error)) {
              (final daf?, _) => _page(daf),
              (_, != null) => _failed(),
              _ => _placeholder(loading: _loading),
            },
          ),
        ),
      ),
    );
  }

  Widget _placeholder({required bool loading}) {
    final paper = Paper.of(context);
    final m = RegExp(r'-([a-z_]+)-(\d+)([ab])\.xml$').firstMatch(widget.file);
    final label = m == null ? '' : '${m[1]![0].toUpperCase()}${m[1]!.substring(1).replaceAll('_', ' ')} ${int.parse(m[2]!)}${m[3]}';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: paper.panel,
        border: Border.all(color: paper.border),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 18, color: paper.muted),
            ),
            const SizedBox(height: 14),
            SizedBox(width: 22, height: 22, child: loading ? Busy(strokeWidth: 2, color: paper.muted) : null),
          ],
        ),
      ),
    );
  }

  Widget _failed() {
    final paper = Paper.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: paper.panel,
        border: Border.all(color: paper.border),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(context.t.dafFailed, style: TextStyle(color: paper.muted)),
            TextButton(onPressed: _start, child: Text(context.t.retry)),
          ],
        ),
      ),
    );
  }

  Widget _badgeAt(PageRect r, double sx, double sy, BnhRecord record) {
    final paper = Paper.of(context);
    final size = ((r.bottom - r.top) * sy * 0.9).clamp(9.0, 22.0);
    return Positioned(
      left: r.right * sx - size * 0.55,
      top: r.top * sy - size * 0.35,
      width: size,
      height: size,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTapUp: (d) => widget.onRecord?.call(record, d.globalPosition),
        child: DecoratedBox(
          decoration: BoxDecoration(color: paper.bg.withValues(alpha: 0.85), shape: BoxShape.circle),
          child: Icon(recordIcon(record.kind), size: size * 0.78, color: paper.accent),
        ),
      ),
    );
  }

  Widget _page(_Daf daf) {
    final paper = Paper.of(context);
    final document = daf.pdf;
    final layout = daf.data.layout;
    final pageW = document.pages.isEmpty ? vilnaPageWidth : document.pages.first.width;
    final pageH = document.pages.isEmpty ? vilnaPageHeight : document.pages.first.height;
    final aspect = pageW / pageH;
    _dafAspects[widget.file] = aspect;
    if (_aspect == null || (_aspect! - aspect).abs() > 0.0005) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_disposed) setState(() => _aspect = aspect);
      });
    }

    // What the reader has chosen to have lit and listed: one filter for the
    // lit comments, their tap targets, the lit margin notes and the popover,
    // so none of them disagrees with another.
    final settings = context.watch<Settings>();
    final filter = settings.dafFilter(widget.file);
    final selected = _selected == null ? null : layout.phrases.where((p) => p.id == _selected).firstOrNull;
    // A comment tapped before its commentary was switched off is let go.
    final selectedComment = switch (layout.comments[_selectedComment]) {
      final c? when filter.comment(c.kind) => c.id,
      _ => null,
    };
    final litComments = <String>{if (selected != null) ...layout.commentsOn(selected, filter), ?selectedComment};
    final litPhrases = <String>{?_selected, ...?(selectedComment == null ? null : layout.citedBy[selectedComment])};
    final litNotes = selected == null ? const <PageNote>[] : layout.notesOn(selected, filter);
    final phraseById = {for (final p in layout.phrases) p.id: p};
    final steps = widget.steps;
    final announce = steps != null && steps.pages[widget.file]?.layout != layout;
    _layout = layout;
    _built = daf;
    steps?.pages[widget.file] = DafHandle(
      [for (final p in layout.phrases) p.id],
      (id) => phraseById[id] == null ? null : daf.data.pairs[phraseById[id]!.rid],
      _rectOf,
      (id) => [for (final w in phraseById[id]?.words ?? const <String>[]) ?layout.words[w]],
      layout,
      daf.data.entries,
      (id) => phraseById[id]?.rid,
      _reveal,
      () => daf.data.spoken,
      (w) => _globalRect(_wordRect(w)),
      _revealWord,
    );
    _takeCarry();
    // Registered in build, which cannot notify: tell the panel after it, as
    // it may be waiting on this page's entries.
    if (announce) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_disposed) return;
        steps.follow.arrived();
        steps.onArrived?.call(widget.file);
      });
    }
    // The reader's own marks on this page: anchored to the Vilna page's words
    // (`…-talmud-w347`), by whichever app made them.
    final sync = context.watch<SyncStore>();
    final wordOrder = layout.words.keys.toList();
    final marks = <(BnhRecord, List<PageWord>)>[
      for (final r in sync.onFile(tzurasHadafCompanions(widget.file)!.xml))
        if (r.onVilnaWords && r.kind != BnhKind.ribbon) (r, [for (final id in expandAnchor(r.anchorIds, wordOrder)) ?layout.words[id]]),
    ];
    final markAlpha = highlightAlpha(paper.bg);
    final phraseTint = paper.highlight.withValues(alpha: 0.35);
    // Statement breakdown: each Gemara phrase shaded by the type of the
    // statement its translation is in, as the publisher's app shades the
    // page. Faint, and only as strong as leaves the letters readable.
    final statementTint = <StatementType, Color>{
      if (settings.statementBreakdown && daf.data.statementTypes.isNotEmpty)
        for (final t in StatementType.values) t: overlayTint(Color(settings.statementColor(t)), paper),
    };
    final commentTint = paper.accent2.withValues(alpha: 0.3);

    // The first page read says, once, how it zooms: the one across the
    // middle of the screen once laid out, not a neighbour the list built
    // off screen, which would spend the hint where nobody saw it.
    if (!settings.dafZoomHintSeen && !_hintClaimed && !_hint) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_disposed || _hintClaimed || settings.dafZoomHintSeen || _distanceFromCentre() != 0) return;
        _hintClaimed = true;
        setState(() => _hint = true);
        settings.update((s) => s.dafZoomHintSeen = true);
      });
    }
    final touch = switch (defaultTargetPlatform) {
      TargetPlatform.android || TargetPlatform.iOS || TargetPlatform.fuchsia => true,
      _ => false,
    };

    Widget scene(BuildContext context, Size size) {
      // The scene is the page at fit; zoomed, it is scaled as a whole.
      final sx = _sx = size.width / pageW;
      final sy = _sy = size.height / pageH;
      Rect box(PageRect r) => Rect.fromLTRB(r.left * sx, r.top * sy, r.right * sx, r.bottom * sy);

      final pdf = document.pages.isEmpty ? const SizedBox.shrink() : onPaper(context, DafRaster(document: document, zoom: _zoom));

      // What is lit, painted, and what can be tapped, found by where the tap
      // fell, each in one go: an amud has a thousand and more printed lines
      // and phrases, and a widget for every one made each redraw of the page
      // (another amud coming into view, a setting) a stumble.
      final linked = [
        for (final c in layout.comments.values)
          if (layout.citedBy[c.id] case final citing? when citing.isNotEmpty && filter.comment(c.kind)) c,
      ];
      void ink(List<DafInk> on, Iterable<PageRect> rects, Color? color, double radius) {
        if (color == null) return;
        for (final r in rects) {
          on.add(DafInk(box(r), color, radius));
        }
      }

      final lit = <DafInk>[];
      // Rashi and Tosafos (and the rest) that some Gemara words mark: lit
      // while their words are selected — those the reader has not switched
      // off.
      for (final c in linked) {
        if (litComments.contains(c.id)) ink(lit, c.rects, commentTint, 1.5);
      }
      // The selected phrase's margin notes, lit where they are printed so the
      // tooltip's references can be found on the page too. Not tappable: a
      // note has no phrase of its own to select.
      for (final note in litNotes) {
        ink(lit, note.rects, commentTint, 1.5);
      }
      for (final (record, words) in marks) {
        if (record.kind != BnhKind.highlight) continue;
        for (final w in words) {
          ink(lit, w.rects, Color(sync.colorOf(record) ?? 0xfff9f7a9).withValues(alpha: markAlpha * 0.7), 2);
        }
      }
      for (final phrase in layout.phrases) {
        // The learning partner's phrase, in their colour, as a highlight.
        if (widget.partner case (final rid, final color) when rid == phrase.rid) ink(lit, phrase.rects, color.withValues(alpha: markAlpha * 0.7), 2);
        ink(lit, phrase.rects, litPhrases.contains(phrase.id) ? phraseTint : statementTint[daf.data.statementTypes[phrase.rid]], 2);
      }

      return Stack(
        key: _sceneKey,
        children: [
          // The printed page is a picture to a screen reader; what it
          // says is in the semantics layer at the end.
          Positioned.fill(child: ExcludeSemantics(child: pdf)),
          Positioned.fill(
            child: DafTaps(
              // Phrases are asked first, as they lie over the comments.
              targets: [
                for (final phrase in layout.phrases.reversed)
                  for (final r in phrase.rects) (box(r), () => _tapPhrase(daf, phrase)),
                for (final c in linked)
                  for (final r in c.rects) (box(r), () => _tapComment(daf, c, phraseById[layout.citedBy[c.id]!.first]!)),
              ],
              onReadAlong: (at) => _tapReadAlong(layout, at),
              child: CustomPaint(painter: DafInkPainter(lit), child: const SizedBox.expand()),
            ),
          ),
          // The phrase being read in the whole-amud panel. A layer of its
          // own, so the panel's scrolling repaints this and not the page.
          if (steps != null && settings.wholeAmud)
            Positioned.fill(
              child: IgnorePointer(
                child: ListenableBuilder(
                  listenable: steps.follow,
                  builder: (context, _) {
                    final follow = steps.follow;
                    final phrase = follow.file == widget.file ? phraseById[follow.phrase] : null;
                    return CustomPaint(painter: DafInkPainter([for (final r in phrase?.rects ?? const <PageRect>[]) DafInk(box(r), paper.accent.withValues(alpha: 0.2), 2)]), child: const SizedBox.expand());
                  },
                ),
              ),
            ),
          // The word being read aloud.
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: ValueListenableBuilder(
                  valueListenable: readAlongDafMark,
                  builder: (context, mark, _) {
                    if (mark == null || mark.file != widget.file) return const SizedBox.shrink();
                    final rects = [for (final id in mark.word.words) ...?layout.words[id]?.rects];
                    return CustomPaint(
                      painter: DafInkPainter([for (final r in rects.isEmpty ? phraseById[mark.word.phrase]?.rects ?? const <PageRect>[] : rects) DafInk(box(r), paper.accent.withValues(alpha: 0.38), 2.5)]),
                      child: const SizedBox.expand(),
                    );
                  },
                ),
              ),
            ),
          ),
          // Learn mode on the page: glosses over the words not yet learned,
          // sized for the zoom at rest (redrawn once a move ends, not on
          // every frame of it).
          if (settings.learnOnDaf)
            Positioned.fill(
              child: ExcludeSemantics(
                child: DafGlosses(file: widget.file, layout: layout, pairs: daf.data.pairs, sx: sx, sy: sy, scale: _settled),
              ),
            ),
          // A note or bookmark: a small badge over the start of its first
          // word (the right-hand end: the line reads right to left).
          for (final (record, words) in marks)
            if (record.kind != BnhKind.highlight && words.isNotEmpty && words.first.rects.isNotEmpty) _badgeAt(words.first.rects.first, sx, sy, record),
          // On the scene, so it is transformed with the page: its rects are
          // where the words are drawn, zoomed or not.
          // Built only for a screen reader, being as much again as the page.
          Positioned.fill(
            child: WithSemantics(
              builder: (context) => DafSemantics(
              layout: layout,
              pairs: daf.data.pairs,
              filter: filter,
              sx: sx,
              sy: sy,
              selected: litPhrases,
              marks: marks,
              onPhrase: (p) => _tapPhrase(daf, p),
              onComment: (c, citing) => _tapComment(daf, c, citing),
              onRecord: widget.onRecord == null ? null : (r) => widget.onRecord!(r, null),
              ),
            ),
          ),
        ],
      );
    }

    return PageZoom(
      controller: _zoom,
      scene: scene,
      hint: _hint ? (touch ? context.t.zoomHintTouch : context.t.zoomHintMouse) : null,
      // In reader mode a double-tap steps back.
      doubleTap: () => !(widget.steps?.locked ?? false),
      // Zoomed, the amud before and after are on the screen above and below
      // this one, and a pan carries on into them. On e-ink (where a second
      // and third page's pixels are memory a Kindle does not have) the
      // viewer's arrows go there instead.
      neighbours: _turnByButton ? null : _neighbours(),
      onPrevious: _turnByButton ? _turn(-1) : null,
      onNext: _turnByButton ? _turn(1) : null,
      // Always to hand, on a phone too: it is how the whole amud's English
      // is opened from the page it belongs to.
      topEnd: Semantics(
        toggled: settings.wholeAmud,
        child: ZoomButton(icon: settings.wholeAmud ? Icons.subject : Icons.notes, tooltip: context.t.wholeAmud, onPressed: () => settings.update((s) => s.wholeAmud = !s.wholeAmud)),
      ),
      // The translation over the selected words, as a browser's tooltip is:
      // stuck to the words (it rides with them through every scroll, pan and
      // zoom), placed once when it appears and never moved off them after,
      // and gone when tapped.
      //
      // It is one size whatever the zoom, so it never grows or shrinks under
      // the fingers: sized to the page at fit (so a browser zoom, which
      // shrinks the fitted page, does not leave it outgrowing the print), no
      // wider than the Gemara's column at fit, and kept within that column.
      foreground: (context) => switch (_tooltipFor(daf, selected)) {
        (final runs, final r) => CustomSingleChildLayout(
          delegate: DafTooltipLayout(
            Rect.fromLTRB(r.left * _sx, (r.top + (r.bottom - r.top) * 0.36) * _sy, r.right * _sx, r.bottom * _sy),
            view: _zoom,
            pin: _pinFor(selected!.id),
            region: _gemaraRect(daf.data.layout, Rect.fromLTRB(r.left * _sx, r.top * _sy, r.right * _sx, r.bottom * _sy)),
            // In the list, only the part of the page scrolled into view is
            // the screen it keeps to (the viewer is all screen).
            visible: _visibleIn(context),
            scroll: Scrollable.maybeOf(context)?.position,
          ),
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear((_gemaraLinePt * _sy * _tooltipLineRatio).clamp(_tooltipMinFont, _tooltipMaxFont) / 14.5),
            ),
            child: TooltipFace(key: ValueKey(selected.id), runs: runs, hebrew: false, onDismiss: () => _dismissTooltip(daf)),
          ),
        ),
        _ => const SizedBox.shrink(),
      },
    );
  }
}

/// Pictures of whole amudim at about the screen's width, for drawing one
/// beside another in the zoomed viewer: kept for the last few, so the page
/// just moved away from is there at once in the next amud's viewer.
abstract final class AmudPictures {
  static final _images = <String, ui.Image>{};
  static final _pending = <String, Future<ui.Image?>>{};
  static const _kept = 4;

  /// A handle of its own on [file]'s picture, if one is kept: the holder
  /// disposes it.
  static ui.Image? take(String file) => _images[file]?.clone();

  /// [file]'s picture, drawn from [document] [width] pixels wide unless one
  /// is kept or under way.
  static Future<ui.Image?> draw(String file, PdfDocument document, double width) {
    if (_images[file] case final image?) return Future.value(image);
    return _pending[file] ??= () async {
      try {
        if (document.pages.isEmpty) return null;
        final page = document.pages.first;
        final w = width.clamp(200.0, 2400.0);
        final image = await page.renderForDisplay(width: w.round(), height: (w * page.height / page.width).round(), fullWidth: w, fullHeight: w * page.height / page.width, backgroundColor: 0xffffffff);
        if (image == null) return null;
        _images.remove(file)?.dispose();
        _images[file] = image;
        while (_images.length > _kept) {
          _images.remove(_images.keys.first)!.dispose();
        }
        return image;
      } catch (e) {
        debugPrint('OpenScroll: amud picture failed ($e)');
        return null;
      } finally {
        _pending.remove(file);
      }
    }();
  }

  /// How wide a picture is drawn for [context]'s screen, in pixels.
  static double widthFor(BuildContext context) => MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context);
}

/// An amud's printed page alone (no sharper copy, no tap targets): what the
/// zoomed viewer shows of the amud before and after the one open in it. The
/// viewer scales it with the page, so zoomed it is soft until the reader
/// moves on to it and it opens itself.
class AmudPreview extends StatefulWidget {
  const AmudPreview({super.key, required this.file});
  final String file;

  @override
  State<AmudPreview> createState() => _AmudPreviewState();
}

class _AmudPreviewState extends State<AmudPreview> {
  ui.Image? _image;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _image = AmudPictures.take(widget.file);
    if (_image == null) WidgetsBinding.instance.addPostFrameCallback((_) => _draw());
  }

  Future<void> _draw() async {
    final companions = tzurasHadafCompanions(widget.file);
    if (companions == null || _disposed) return;
    final width = AmudPictures.widthFor(context);
    final session = context.read<Session>();
    // Most often open already in the list, which lays out the amudim around
    // the one being read.
    final open = _Daf.take(widget.file);
    PdfDocument? document;
    try {
      if (open == null) {
        final bytes = _dafCache[widget.file]?.pdf ?? await session.file(companions.pdf);
        if (_disposed) return;
        document = await openPdf(bytes, companions.pdf);
        if (_disposed) return;
      }
      await AmudPictures.draw(widget.file, open?.pdf ?? document!, width);
      if (_disposed) return;
      setState(() => _image = AmudPictures.take(widget.file));
    } catch (_) {
      // Not to be had (offline, say): the space stays blank paper.
    } finally {
      open?.release();
      document?.dispose();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final image = _image;
    if (image == null) return DecoratedBox(decoration: BoxDecoration(color: paper.bg, border: Border.all(color: paper.border)));
    return onPaper(context, RawImage(image: image, fit: BoxFit.fill, filterQuality: FilterQuality.medium));
  }
}

/// The pitch of a Gemara line on the Vilna page, in points.
const _gemaraLinePt = 14.2;

/// The English type size as a share of a Gemara line (the letters fill the
/// lower two thirds of its box): at this it reads the size of the Hebrew.
const _tooltipLineRatio = 0.65;

/// The tooltip's type size stays within these, however large or small the
/// page is fitted: legible on a phone, not shouting on a wide screen.
const _tooltipMinFont = 12.0;
const _tooltipMaxFont = 16.0;

/// Where a tooltip sits relative to its words, decided the first time it is
/// laid out and kept from then on (see [DafTooltipLayout]).
class TooltipPin {
  /// Under the words rather than over them.
  bool? below;

  /// The tooltip's left edge, from the middle of the words, in screen pixels.
  double? dx;

  bool get placed => below != null;
}

/// Holds the tooltip to the selected words the way a browser holds its own:
/// placed once, as it appears, over the words (under them only when there is
/// no room over them then), centred on them and moved in from an edge it
/// would cross; and from then on carried with the words wherever they go.
/// It stays on screen while they do: an edge it reaches moves it in, or
/// over to the words' other side (see [getPositionForChild]). It is laid out
/// outside the page's zoom, so it keeps its size at any zoom.
///
/// Given a [region] (the Gemara's column), it is no wider than that column at
/// fit and kept inside it: the column moves and scales with the words, so
/// holding it there never slides it off them.
class DafTooltipLayout extends SingleChildLayoutDelegate {
  /// [anchor] and [region] are on the scene; [view], when given, places them
  /// where the scene is drawn now, and moves the tooltip on with every frame
  /// of a zoom. [pin] keeps the placement made at first layout; without one
  /// it is made afresh each time.
  ///
  /// [visible] is the part of the layout's box on screen, when that is less
  /// than all of it (the page in a scrolled list), and [scroll] says when
  /// it changes.
  DafTooltipLayout(Rect anchor, {this.view, TooltipPin? pin, this.region, this.visible, Listenable? scroll})
    : _anchor = anchor,
      _pin = pin ?? TooltipPin(),
      super(relayout: Listenable.merge([view, scroll]));
  final Rect _anchor;
  final PageZoomController? view;
  final TooltipPin _pin;
  final Rect? region;
  final Rect? Function()? visible;
  Rect get anchor => view?.place(_anchor) ?? _anchor;

  static const gap = 8.0, margin = 6.0;

  /// A column narrower than this is widened to it, a phone's page at fit
  /// leaving the Gemara too little room for a sentence.
  static const narrowest = 220.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final loose = constraints.loosen();
    final r = region;
    if (r == null) return loose;
    final most = math.max(0.0, constraints.maxWidth - 2 * margin);
    return loose.copyWith(maxWidth: math.min(most, math.max(r.width, narrowest)));
  }

  /// [left] moved into [lo]..[hi] for a box [w] wide; centred there when it
  /// is wider than the room.
  static double _within(double left, double w, double lo, double hi) => hi - lo < w ? (lo + hi - w) / 2 : left.clamp(lo, hi - w);

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final a = anchor;
    final w = childSize.width, h = childSize.height;
    var room = Offset.zero & size;
    if (visible?.call() case final v? when v.overlaps(room)) room = room.intersect(v);
    final lo = room.left + margin, hi = room.right - margin;
    final top = room.top + margin, bottom = room.bottom - margin;
    final column = region == null ? null : (view?.place(region!) ?? region!);
    final fits = column != null && column.width >= w - 0.5;
    if (!_pin.placed) {
      final double left;
      if (column == null) {
        left = _within(a.center.dx - w / 2, w, lo, hi);
      } else if (fits) {
        left = _within(a.center.dx - w / 2, w, math.max(lo, column.left), math.max(math.max(lo, column.left), math.min(hi, column.right)));
      } else {
        // Wider than the column (a phone's narrow stretch): centred on the
        // column, so it spills evenly over both commentaries rather than
        // onto one, and stays where the frames after this one put it.
        left = _within(column.center.dx - w / 2, w, lo, hi);
      }
      _pin
        ..dx = left - a.center.dx
        ..below = a.top - gap - h < top && a.bottom + gap + h <= bottom;
    }
    var x = a.center.dx + _pin.dx!;
    // Kept in the column through a zoom (a pan moves the column with it, so
    // this never slides the tooltip along).
    if (fits) x = _within(x, w, column.left, column.right);
    // On screen while its words are: moved in from a side it would cross...
    if (w <= hi - lo) x = x.clamp(lo, hi - w);
    // ...and going off a side with them, as they go: all of it on screen
    // while all of them are, none once none are, and every step between.
    // (Words wider than the screen, a zoomed line, count as filling it.)
    final wide = math.max(1.0, math.min(a.width, room.width));
    final shownLeft = ((a.right - room.left) / wide).clamp(0.0, 1.0);
    final shownRight = ((room.right - a.left) / wide).clamp(0.0, 1.0);
    if (shownLeft < 1) x = math.min(x, room.left - w + shownLeft * (hi - room.left));
    if (shownRight < 1) x = math.max(x, room.right - shownRight * (room.right - lo));
    // Over or under them, whichever has room once an edge reaches it: never
    // back again until that side runs out of room in turn.
    if (a.bottom > room.top && a.top < room.bottom) {
      final roomAbove = a.top - gap - h >= top, roomBelow = a.bottom + gap + h <= bottom;
      if (_pin.below! && !roomBelow && roomAbove) {
        _pin.below = false;
      } else if (!_pin.below! && !roomAbove && roomBelow) {
        _pin.below = true;
      }
    }
    final y = _pin.below! ? a.bottom + gap : a.top - gap - h;
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(DafTooltipLayout old) => old._anchor != _anchor || old.view != view || old.region != region || !identical(old._pin, _pin) || old.visible != visible;
}
