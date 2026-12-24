import 'read_along_bar.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart' show GestureBinding, PointerDeviceKind, PointerScrollEvent, PointerSignalEvent, kPrimaryButton;
import 'package:flutter/semantics.dart' show SemanticsBinding;
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_links.dart' show webHome;
import '../../core/bnh.dart';
import '../../eink/eink_theme.dart';
import '../../eink/eink.dart';
import '../../eink/eink_scroll.dart';
import '../../eink/progress.dart';
import '../../core/catalog.dart';
import '../../core/daily_learning.dart' show dafOf, dailyReadingAt, todaysReadings;
import '../../core/passage.dart';
import '../../core/references.dart';
import '../../core/toc.dart' show sectionLabel;
import '../../render/model.dart';
import '../../render/tzuras_hadaf.dart' show dafShelf, tzurasHadafCompanions;
import '../../state/learn.dart';
import '../../state/library.dart';
import '../../state/ownership.dart';
import '../widgets/menus.dart';
import '../widgets/update_banner.dart';
import '../widgets/subscription_banner.dart';
import '../../state/read_along.dart';
import '../../state/reader.dart';
import '../../state/session.dart';
import '../../state/settings.dart';
import '../../state/sync.dart';
import '../native_chrome.dart';
import '../../state/together.dart';
import '../../core/together.dart' show TogetherPosition;
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/confetti.dart';
import '../widgets/contents_view.dart';
import '../widgets/popover.dart';
import 'amud_panel.dart';
import 'block_view.dart';
import 'daf_semantics.dart';
import 'engagement.dart';
import 'learn_view.dart' show LearnNotice;
import 'marks.dart';
import '../../render/mishnah_page.dart';
import 'mishnah_page.dart';
import 'page_views.dart';
import '../open_link.dart' show freeInstead;
import 'reader_panels.dart';
import 'reading_bar.dart';
import 'search_sheet.dart';
import 'siyum.dart';
import 'statements.dart' show OutlineSheet;
import 'selection_tooltip.dart';
import 'display_sheet.dart';
import 'together.dart';
import '../../l10n/strings.dart';

class ReaderPage extends StatelessWidget {
  const ReaderPage({super.key, required this.sku, this.file, this.anchor, this.cat, this.learn, this.learnLabel, this.until});

  final String sku;
  final String? file;
  final String? anchor;
  final String? cat;
  final String? learn;
  final String? learnLabel;
  final String? until;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (context) => ReaderController(
        session: context.read<Session>(),
        settings: context.read<Settings>(),
        library: context.read<LibraryState>(),
        sku: sku,
        file: file,
        anchor: anchor,
        cat: cat,
        learning: learn == null ? null : LearningSession(calendar: learn!, label: learnLabel ?? '', until: until ?? file ?? ''),
        ownership: context.read<Ownership?>(),
      ),
      // Engaged reading time, for the learning stats.
      child: const EngagementTracker(child: _Reader()),
    );
  }
}

class _Reader extends StatefulWidget {
  const _Reader();

  @override
  State<_Reader> createState() => _ReaderState();
}

class _ReaderState extends State<_Reader> {
  final _confetti = ConfettiController();

  /// Read-along (iOS and macOS): made on first use.
  ReadAlongSession? _readAlong;

  Future<void> _toggleReadAlong() async {
    final s = _readAlong ?? _newReadAlong();
    setState(() {});
    if (s.on) {
      await s.stop();
    } else {
      await s.start();
    }
    if (mounted) setState(() {});
  }

  ReadAlongSession _newReadAlong() {
    final s = _readAlong = ReadAlongSession(_reader, daf: _daf, viewport: () => _viewportKey.currentContext == null ? null : rectOf(_viewportKey.currentContext!), onPhrase: _onReadAlongPhrase);
    // the bar's mic button follows the session: rebuild when it turns on or off
    var wasOn = false;
    s.addListener(() {
      if (s.on != wasOn && mounted) setState(() => wasOn = s.on);
    });
    return s;
  }

  /// The reading has come into a phrase: it is selected, as if stepped to,
  /// so its translation goes along with it.
  void _onReadAlongPhrase(String file, String phrase, {required bool onDaf}) {
    if (!mounted) return;
    final reader = _reader;
    if (onDaf) {
      if (_daf.pages[file] case final page?) _selectOnDaf(file, page, phrase, reveal: !reader.userScrolling);
      return;
    }
    if (_daf.phrase != null) _daf.select(null, null);
    if (_dafPair != null) setState(() => _dafPair = null);
    final section = reader.files.indexOf(file);
    // Selecting what is selected already would let it go.
    if (reader.selectedPhrase == phrase && reader.selectedSection == section) return;
    reader.selectPhrase(section, phrase);
    WidgetsBinding.instance.addPostFrameCallback((_) => _revealPhrase(null));
  }

  final _focus = FocusNode();
  bool _chromeVisible = true;
  bool _notesOpen = false;
  bool _contentsOpen = false;
  bool _celebratedLearning = false;
  bool _checkedSiyum = false;
  double _lastPixels = 0;

  /// How far the list has gone since it last turned: positive down the text.
  double _chromeTravel = 0;

  /// Where the selected phrase is, for the tooltip over it.
  final _anchors = SelectionAnchors();

  /// The text's own viewport: under the top bar and the bars below it,
  /// above the amud dock. The selection's actions keep inside it.
  final _viewportKey = GlobalKey();

  /// A phrase tapped on the traditional page: shown in the tooltip at the
  /// tap, until the page scrolls or the tooltip is tapped.
  PhrasePair? _dafPair;

  /// The traditional page [_dafPair] was tapped on: the steps' own file is
  /// not moved by a tapped Rashi or Tosafos, so it cannot say.
  String? _dafFile;

  /// Stepping through traditional pages (reader mode in Tzuras HaDaf).
  final _daf = DafSteps();

  /// On the page's own section, and not merely because a phrase was selected
  /// on one once: back in the text that left every step going to pages no
  /// longer there.
  bool get _inDaf {
    final reader = _reader;
    bool shown(int section) => reader.sections[section]?.kind == SectionKind.daf;
    return shown(reader.currentSection) || (_daf.phrase != null && _daf.file != null && shown(reader.files.indexOf(_daf.file!)));
  }

  /// The phrase to begin at on [file]'s page: the first that starts on
  /// screen, or the page's first.
  String _firstPhraseOnScreen(DafHandle page) {
    final view = _viewportKey.currentContext == null ? null : rectOf(_viewportKey.currentContext!);
    if (view != null) {
      for (final id in page.order) {
        final r = page.rect(id);
        if (r != null && r.top >= view.top && r.bottom <= view.bottom && r.right > view.left && r.left < view.right) return id;
      }
    }
    return page.order.first;
  }

  /// A phrase to take up on a page not open yet (see [_onArrived]): the one
  /// the translation's id [rid] names, or the page's first ([last], last).
  ({String file, String? rid, bool select, bool last})? _awaited;

  void _awaitPhrase(String file, {String? rid, bool select = true, bool last = false}) {
    _awaited = (file: file, rid: rid, select: select, last: last);
    if (_daf.pages.containsKey(file)) WidgetsBinding.instance.addPostFrameCallback((_) => _onArrived(file));
  }

  void _onArrived(String file) {
    if (!mounted) return;
    final page = _daf.pages[file];
    if (page == null || page.order.isEmpty) return;
    final want = _awaited;
    if (want != null && want.file == file) {
      _awaited = null;
      final id = want.rid == null
          ? (want.last ? page.order.last : _firstPhraseOnScreen(page))
          : page.order.where((id) => page.rid?.call(id) == want.rid).firstOrNull ?? (want.select ? page.order.first : null);
      if (id != null) want.select ? _selectOnDaf(file, page, id) : _revealOnDaf(file, page, id);
    } else if (_reader.readerMode && _daf.phrase == null && file == _reader.currentFile) {
      _selectOnDaf(file, page, _firstPhraseOnScreen(page));
    }
  }

  /// What is being read on the traditional page, for a change of view.
  ({String file, String phrase, bool selected})? _dafPlace() {
    final reader = _reader;
    final selected = _daf.phrase != null && (_reader.readerMode || _daf.file == reader.currentFile);
    final file = selected ? _daf.file! : reader.currentFile;
    final page = _daf.pages[file];
    if (page == null || page.order.isEmpty) return null;
    final phrase = page.rid?.call(selected ? _daf.phrase! : _firstPhraseOnScreen(page));
    return phrase == null ? null : (file: file, phrase: phrase, selected: selected);
  }

  /// The view changed between the text and the traditional page: what was
  /// selected in the one is let go, and taken up in the other.
  void _onViewCrossed(String file, String? phrase, bool selected) {
    _lastTap = null;
    _listMoving = false;
    _holdTimer?.cancel();
    _daf
      ..carry = null
      ..select(null, null);
    _daf.follow.show(null);
    _dafPair = null;
    _dafFile = null;
    _awaited = null;
    if (_reader.mode == ViewMode.tzurasHadaf && phrase != null) {
      _awaitPhrase(file, rid: phrase.replaceFirst('-heb-', '-eng-'), select: selected);
    }
  }

  void _onJump(String file) {
    _awaited = null;
    if (_daf.phrase == null && _dafPair == null) return;
    _daf.select(null, null);
    _dafPair = null;
    _dafFile = null;
    // Reader mode begins again there, once the page is open.
    if (_reader.readerMode) _awaitPhrase(file);
  }

  /// Turns reader mode on or off, in the text or on the traditional page.
  void _setReaderMode(bool on) {
    _reader.setReaderMode(on);
    if (!on || !_inDaf || _daf.phrase != null) return;
    final file = _reader.currentFile;
    final page = _daf.pages[file];
    if (page != null && page.order.isNotEmpty) {
      _selectOnDaf(file, page, _firstPhraseOnScreen(page));
    } else {
      _awaitPhrase(file);
    }
  }

  /// Steps [delta] phrases through the traditional pages: within the amud,
  /// then on into the next (or back into the previous) one.
  bool _stepDaf(int delta) {
    final reader = _reader;
    var file = _daf.phrase == null ? reader.currentFile : _daf.file ?? reader.currentFile;
    // Scrolled so far from the phrase that its page is closed: on from here.
    if (!_daf.pages.containsKey(file)) file = reader.currentFile;
    final first = _daf.pages[file];
    if (first == null || first.order.isEmpty) {
      _awaitPhrase(file);
      return false;
    }
    DafHandle handle = first;
    final current = _daf.phrase == null ? -1 : handle.order.indexOf(_daf.phrase!);
    // Nothing selected yet: start with what is on screen.
    if (current < 0) {
      _selectOnDaf(file, handle, _firstPhraseOnScreen(handle));
      return true;
    }
    var i = current + delta;
    while (i < 0 || i >= handle.order.length) {
      final at = reader.files.indexOf(file) + (i < 0 ? -1 : 1);
      if (at < 0 || at >= reader.files.length) return false;
      final next = _daf.pages[reader.files[at]];
      if (next == null || next.order.isEmpty) {
        // Not open yet: gone to, and begun once it is.
        if (tzurasHadafCompanions(reader.files[at]) == null && mishnahCompanions(reader.files[at]) == null) return false;
        _awaitPhrase(reader.files[at], last: i < 0);
        unawaited(reader.moveTo(reader.files[at]));
        return false;
      }
      i = i < 0 ? next.order.length + i : i - handle.order.length;
      file = reader.files[at];
      handle = next;
    }
    _selectOnDaf(file, handle, handle.order[i]);
    return true;
  }

  /// Selects a phrase of a traditional page and brings it into view.
  void _selectOnDaf(String file, DafHandle handle, String id, {bool reveal = true}) {
    final reader = _reader;
    // One selection at a time, and this is it.
    if (reader.selectedPhrase != null) reader.selectPhrase(reader.selectedSection, null);
    _daf.select(file, id);
    setState(() {
      _dafPair = handle.pair(id);
      _dafFile = file;
    });
    // Keep the phrase on screen, as stepping through text does. (Its tooltip
    // is drawn by the page itself.) Zoomed, the viewer pans to it instead,
    // or follows it onto the next amud.
    if (reveal) _revealOnDaf(file, handle, id);
  }

  void _revealOnDaf(String file, DafHandle handle, String id) {
    final reader = _reader;
    if (_daf.reveal(file, id)) return;
    final rect = handle.rect(id);
    if (rect == null) return;
    // The least scroll that shows the phrase and, over it, its tooltip:
    // nothing while both are on screen, else only as far as it takes.
    final media = MediaQuery.of(context);
    final viewport = _viewportKey.currentContext == null ? null : rectOf(_viewportKey.currentContext!);
    final top = (viewport?.top ?? media.padding.top) + 8;
    final bottom = (viewport?.bottom ?? media.size.height - media.padding.bottom) - 16;
    const tooltipRoom = 110.0;
    double by = 0;
    if (rect.top - tooltipRoom < top) {
      by = rect.top - tooltipRoom - top;
    } else if (rect.bottom > bottom) {
      by = rect.bottom - bottom;
    }
    if (by != 0) {
      if (Eink.enabled) {
        // A page turn's worth on e-ink, where a glide is a smear: the phrase
        // a third of the way down.
        _jumpBy(rect.top - media.size.height * 0.35);
      } else {
        reader.offsets.animateScroll(offset: by, duration: _glide(by), curve: Curves.easeInOutCubic);
      }
    }
  }

  double? _laidOutWidth;
  ReaderSpot? _resizeSpot;

  /// Keeps the reader on the same words when the page changes width (the
  /// phone turned, a window resized). The list keeps its top row's top edge
  /// where it was, but a long paragraph rewrapped to a new width is a new
  /// height, and the reader who was halfway down it was carried a long way.
  /// So the place is kept as how far through that row it was.
  void _holdPlaceAcross(double width) {
    final last = _laidOutWidth;
    _laidOutWidth = width;
    if (last == null || (last - width).abs() < 1) return;
    final reader = _reader;
    if (reader.landing) return;
    // Read now, before this frame lays the list out at the new width; and
    // only once for a resize that goes through many widths (a window
    // dragged), so the place is not re-read from a half-settled list.
    final spot = _resizeSpot ??= reader.spot();
    if (spot == null) return;
    // The list reports its new positions after its own layout: wait for that.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _laidOutWidth != width) return;
        _resizeSpot = null;
        _reader.keepThrough(spot);
      });
      WidgetsBinding.instance.scheduleFrame();
    });
  }

  /// How long reader mode takes to scroll [by] pixels: slow enough to see
  /// where the text went, longer for further.
  static Duration _glide(double by) => Duration(milliseconds: (320 + by.abs() * 0.45).clamp(380, 750).round());

  bool _step(int delta) {
    if (_inDaf) return _stepDaf(delta);
    final reader = _reader;
    final origin = reader.spot();
    final moved = reader.stepPhrase(delta, follow: false);
    // Followed once the new phrase is laid out and its highlight can say
    // where it is.
    if (moved) WidgetsBinding.instance.addPostFrameCallback((_) => _revealPhrase(origin));
    return moved;
  }

  /// Keeps the selected phrase in reader mode on screen, with room above it
  /// for its tooltip: left where it is while it is in the upper part of the
  /// page; once it reaches the lower part (or is off the page), scrolled up
  /// to a quarter of the way down, so the next phrases are read in place
  /// before the page moves again. A move of more than a screen offers the
  /// way back.
  void _revealPhrase(ReaderSpot? origin) {
    if (!mounted) return;
    final reader = _reader;
    // A step taken back as a drag began (see _onScroll): the finger has the
    // page now.
    if (_listMoving || reader.userScrolling) return;
    final viewportContext = _viewportKey.currentContext;
    if (viewportContext == null) return;
    final viewport = rectOf(viewportContext);
    if (viewport == null) return;
    final rect = _anchors.bounds;
    const tooltipRoom = 110.0;
    final h = viewport.height;
    final target = viewport.top + math.max(tooltipRoom + 8, h * 0.25);
    if (rect != null) {
      final comfortable = rect.top - tooltipRoom >= viewport.top + 8 && rect.bottom <= viewport.top + h * 0.72;
      if (comfortable) return;
      final by = rect.top - target;
      if (Eink.enabled) {
        _jumpBy(by);
      } else {
        reader.offsets.animateScroll(offset: by, duration: _glide(by), curve: Curves.easeInOutCubic);
      }
      if (by.abs() > h && origin != null) _offerBack(origin);
      return;
    }
    // Not laid out: far from here. Go to its paragraph.
    final row = reader.selectedRow;
    if (row < 0 || !reader.scroll.isAttached) return;
    reader.glideToRow(row, 0.25, duration: const Duration(milliseconds: 650));
    if (origin != null) _offerBack(origin);
  }

  /// A toast with the way back to exactly where the page was before reader
  /// mode carried it off.
  void _offerBack(ReaderSpot origin) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final t = context.t;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(t.readerModeMoved),
          duration: const Duration(seconds: 6),
          action: SnackBarAction(label: t.back, onPressed: () => _reader.returnTo(origin)),
        ),
        snackBarAnimationStyle: einkSnack,
      );
  }

  // Reader mode by gesture, as in the web reader: hold to arm or disarm;
  // while armed, a tap anywhere steps on and a double-tap steps back.
  static const _holdTime = Duration(milliseconds: 450);

  /// How far a press may wander and still be a tap. Well inside the
  /// list's own drag slop (18): a finger setting off on a scroll moves a
  /// little before the list takes it, and that little must not step. A
  /// mouse is steadier.
  static const _touchSlop = 8.0, _mouseSlop = 5.0;

  /// A press held longer than this, short of the hold, is a finger resting
  /// on the glass (often the start of a scroll), not a tap.
  static const _tapTime = Duration(milliseconds: 350);

  /// For this long after the list stops moving, a tap is still taken as
  /// catching the list rather than as a step.
  static const _settleTime = Duration(milliseconds: 180);
  double _slop = _touchSlop;
  DateTime _pressStart = DateTime(0);

  /// Whether the reader's own scroll was under way when the press began (a
  /// tap that stops a fling), or moved during it. Only a scroll the reader
  /// started counts: the glide a step makes to keep its phrase in view must
  /// not swallow the next tap (or a double-tap's second).
  bool _pressCaughtScroll = false;
  bool _listMoving = false;
  DateTime _listStoppedAt = DateTime(0);

  /// Set by a footnote marker's tap, which arrives after the pointer's up:
  /// the step that up scheduled then gives way to the note.
  bool _tapClaimed = false;
  Offset _lastDown = Offset.zero;
  int? _pressId;
  Offset _pressAt = Offset.zero;
  bool _pressMoved = false;
  Timer? _holdTimer;
  bool _swallowUp = false;
  int _pointers = 0;
  DateTime _suppressTapsUntil = DateTime(0);
  ({DateTime at, Offset pos, bool stepped})? _lastTap;

  ReaderController get _reader => context.read<ReaderController>();

  /// Learn mode's progress: this sitting's decisions are let go with the page.
  late final LearnStore _learn;

  // ── E-ink page turns ──────────────────────────────────────────────────────
  //
  // On e-ink the list does not follow the finger: a swipe, a tap in the
  // top or bottom strip, a wheel notch or Page Up/Down moves exactly one
  // screen, less a little overlap, at once. The list keeps its own scroll
  // position private, so it is found under [_listKey] and jumped directly
  // (its controllers only animate, and an animation of zero length asserts).

  final _listKey = GlobalKey();
  double _dragDy = 0;

  /// The strips at the top and bottom of the text that turn the page.
  static const _topZone = 32.0, _bottomZone = 44.0;

  ScrollPosition? get _listPosition {
    final context = _listKey.currentContext;
    return context == null ? null : firstScrollPositionUnder(context);
  }

  /// How much of the last screen stays in view: about two lines, and never
  /// less than the two tap strips together, so a line hidden under one
  /// strip is clear of both after the turn.
  double get _overlap {
    final settings = context.read<Settings>();
    final line = 18 * settings.fontScale * settings.lineHeight;
    return (line * 2).clamp(_topZone + _bottomZone, 160.0);
  }

  void _jumpBy(double delta) {
    final p = _listPosition;
    if (p == null || !p.hasContentDimensions) return;
    final to = (p.pixels + delta).clamp(p.minScrollExtent, p.maxScrollExtent);
    if (to != p.pixels) p.jumpTo(to);
  }

  /// One screen forward (1) or back (-1).
  void _turnPage(int direction) {
    final p = _listPosition;
    if (p == null || !p.hasContentDimensions) return;
    final to = pageTurnTarget(
      pixels: p.pixels,
      viewport: p.viewportDimension,
      min: p.minScrollExtent,
      max: p.maxScrollExtent,
      direction: direction,
      overlap: _overlap,
    );
    if (to == p.pixels) return;
    if (_dafPair != null) setState(() => _dafPair = null);
    p.jumpTo(to);
    Eink.pageTurned();
  }

  void _onSwipeEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    final dy = _dragDy;
    _dragDy = 0;
    if (dy.abs() < 40 && v.abs() < 300) return;
    // Finger up: on through the book.
    _turnPage((dy.abs() >= 40 ? dy : v) < 0 ? 1 : -1);
  }

  @override
  void initState() {
    super.initState();
    _learn = context.read<LearnStore>();
    _daf.follow.addListener(_onFollow);
    _daf
      // Opening or leaving the zoomed page always brings the top bar back:
      // the viewer has no scroll of its own to bring it back with.
      ..onViewer = () {
        if (mounted && !_chromeVisible) setState(() => _chromeVisible = true);
      }
      ..amudBeside = (file, delta) {
        final reader = _reader;
        final i = reader.files.indexOf(file) + delta;
        if (i < 0 || i >= reader.files.length) return null;
        final next = reader.files[i];
        return tzurasHadafCompanions(next) == null || mishnahCompanions(next) != null ? null : next;
      }
      ..goTo = ((file) => _reader.moveTo(file))
      ..onArrived = _onArrived
      ..onRest = () => _reader.zoomSettled();
    _reader
      ..dafPlace = _dafPlace
      // For a screen reader the list is left alone for as long as the zoomed
      // page is open (see _DafPageViewState._turnByButton).
      ..zoomMoving = (() => _daf.viewer != null && (!_daf.viewer!.atRest || SemanticsBinding.instance.semanticsEnabled))
      ..onViewCrossed = _onViewCrossed
      ..onJump = _onJump;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _reader.addListener(_watchProgress);
      _focus.requestFocus();
    });
  }

  // ── Whole amud ────────────────────────────────────────────────────────────

  /// The Vilna page the reader is on, when it is one (the Mishnah's
  /// traditional page has no printed layout to follow).
  String? get _vilnaFile {
    final reader = _reader;
    final file = reader.currentFile;
    if (reader.sections[reader.currentSection]?.kind != SectionKind.daf) return null;
    if (tzurasHadafCompanions(file) == null || mishnahCompanions(file) != null) return null;
    return file;
  }

  /// Side by side from here; below it the panel docks under the page.
  static const _amudBesideWidth = 900.0;

  double _dockHeight(Size screen) => (screen.height * 0.38).clamp(200.0, 420.0);

  String _lastFile = '';
  int _revealSeen = 0;

  /// The panel scrolled (or an entry in it was tapped): bring the phrase it
  /// lit into view on the page, unless it is already comfortably there.
  void _onFollow() {
    final follow = _daf.follow;
    if (follow.revealSerial == _revealSeen || !mounted) return;
    _revealSeen = follow.revealSerial;
    final file = follow.file, id = follow.phrase;
    if (file != null && id != null && _daf.reveal(file, id)) return;
    final rect = file == null || id == null ? null : _daf.pages[file]?.rect(id);
    if (rect == null) return;
    final screen = MediaQuery.sizeOf(context);
    final docked = screen.width < _amudBesideWidth;
    final bottom = screen.height - (docked ? _dockHeight(screen) : 0) - 40;
    if (rect.top >= 140 && rect.bottom <= bottom) return;
    final target = docked ? 160.0 : screen.height * 0.35;
    _reader.offsets.animateScroll(offset: rect.top - target, duration: const Duration(milliseconds: 240), curve: Curves.easeOutCubic);
  }

  Widget _amudPanel(String file) => ListenableBuilder(
    listenable: _daf.follow,
    builder: (context, _) {
      // A page tapped elsewhere on screen is followed until the reader moves on.
      final shown = _daf.follow.file != null && _daf.pages[_daf.follow.file]?.entries != null ? _daf.follow.file! : file;
      final reader = _reader;
      final section = reader.files.indexOf(shown);
      return AmudPanel(
        file: shown,
        label: section < 0 ? '' : sectionLabelFor(reader, section),
        entries: _daf.pages[shown]?.entries,
        follow: _daf.follow,
        onClose: () => context.read<Settings>().update((s) => s.wholeAmud = false),
      );
    },
  );

  @override
  void dispose() {
    _readAlong?.dispose();
    // This sitting's decisions and reveals go with the page.
    _learn
      ..endSitting()
      ..flush();
    _positionsHeard?.itemPositions.removeListener(_watchProgress);
    _daf.follow.removeListener(_onFollow);
    _daf.dispose();
    _holdTimer?.cancel();
    _anchors.dispose();
    _confetti.dispose();
    _focus.dispose();
    super.dispose();
  }

  // ── Progress: daily learning and siyumim ──────────────────────────────────

  /// The list's positions, heard directly: the reader tells of a scroll
  /// only when the rows on screen change, and the end of a reading coming
  /// into view is a matter of pixels.
  ItemPositionsListener? _positionsHeard;

  void _watchProgress() {
    if (!mounted) return;
    final reader = _reader;
    if (!identical(_positionsHeard, reader.positions)) {
      // The list was made anew: a scroll of the last one never says it ended,
      // and taps were taken for catching it ever after.
      _listMoving = false;
      _positionsHeard?.itemPositions.removeListener(_watchProgress);
      _positionsHeard = reader.positions..itemPositions.addListener(_watchProgress);
    }
    final settings = context.read<Settings>();
    final library = context.read<LibraryState>();
    final file = reader.currentFile;
    if (file != _lastFile) {
      _lastFile = file;
      _daf.follow.show(file);
    }
    if (file.isNotEmpty && !library.isRead(reader.currentSku, file) && reader.sectionEndVisible(file)) {
      library.markRead(reader.currentSku, file);
    }
    if (file.isNotEmpty) _adoptYomi(file);
    final learning = reader.learning;
    // A reading taken up on the way is finished by the reading bar alone,
    // which counts it only once it has been seen unfinished.
    if (learning != null && !learning.adopted && learning.until.isNotEmpty && reader.sectionEndVisible(learning.until)) _finishLearning();
    final category = reader.category;
    final book = reader.book;
    if (!_checkedSiyum &&
        reader.atEnd &&
        category?.tractates == true &&
        book != null &&
        book.volumes.isNotEmpty &&
        book.volumes.last.sku == reader.currentSku) {
      _checkedSiyum = true;
      if (!library.celebrated(book.id) && settings.celebrateSiyum) {
        library.markSiyum(book.id);
        showSiyum(context, title: book.title, sections: library.readCount(book.volumes.map((v) => v.sku)), volumes: book.volumes.length);
      }
    }
  }

  String? _yomiChecked;

  /// Reading on into the day's daf (or amud) of a program the reader follows,
  /// without having opened it from Today: it is taken up as the day's
  /// reading, so the daf's slim track becomes the full reading bar, and
  /// finishing it ticks the day off and celebrates as opening it would.
  void _adoptYomi(String file) {
    final reader = _reader;
    if (reader.learning != null || file == _yomiChecked || !reader.ready) return;
    _yomiChecked = file;
    final entry = reader.entryByFile[file];
    final book = reader.book;
    if (entry == null || book == null || dafOf(entry) == null) return;
    final followed = context.read<Settings>().followed.toSet();
    final found = dailyReadingAt(
      readings: todaysReadings(context.read<Session>().learning).where((r) => followed.contains(r.$2.calendar)),
      categoryId: reader.category?.id,
      bookTitle: book.title,
      toc: reader.toc,
      files: reader.files,
      file: file,
    );
    if (found == null) return;
    final (:reading, :entries) = found;
    reader.adoptLearning(LearningSession(
      calendar: reading.calendar,
      label: '${reading.label}: ${reading.reference}',
      until: entries.last.filename,
      start: entries.first.filename,
      adopted: true,
    ));
  }

  /// The day's reading is done: tick it off and celebrate, once. Reached
  /// from the end coming on screen, or from the reading bar seeing it passed.
  void _finishLearning() {
    final learning = _reader.learning;
    if (!mounted || learning == null || _celebratedLearning) return;
    _celebratedLearning = true;
    final library = context.read<LibraryState>();
    if (library.isDone(learning.calendar)) return;
    library.setDone(learning.calendar, true);
    if (context.read<Settings>().celebrateFinish) _confetti.burst();
    toast(context, context.t.finishedToday(context.t.program(learning.calendar, learning.label.split(':').first)));
  }

  // ── Actions ───────────────────────────────────────────────────────────────

  bool get _wide => MediaQuery.sizeOf(context).width >= 1100;

  /// The section's notes, every one, in a popover (a phone's Notes).
  void _showAllNotes(Rect? anchor) {
    showPopover<void>(
      context: context,
      anchor: anchor,
      builder: (_) => ChangeNotifierProvider.value(
        value: _reader,
        child: NotesSheet(onReference: _openReferenceAt),
      ),
    );
  }

  void _openNote(String id) {
    final reader = _reader;
    reader.showNote(id);
    if (_wide) {
      setState(() => _notesOpen = true);
    } else {
      // The note tapped, on its own by the marker; the section's whole list
      // from there, or from the top bar's Notes.
      final anchor = _tapRect;
      showPopover<void>(
        context: context,
        anchor: anchor,
        width: 380,
        maxHeightFactor: 0.5,
        builder: (popover) => ChangeNotifierProvider.value(
          value: reader,
          child: NoteCard(
            id: id,
            onReference: (section, index) {
              Navigator.of(popover).pop();
              _openReferenceAt(section, index);
            },
            onAllNotes: () {
              Navigator.of(popover).pop();
              _showAllNotes(anchor);
            },
          ),
        ),
      );
    }
  }

  /// Selects a tapped phrase. In reader mode a tap steps instead (see the
  /// pointer handlers), so the phrase under the finger is not what it means.
  void _selectPhrase(int section, String id, Offset? at) {
    if (_reader.readerMode || DateTime.now().isBefore(_suppressTapsUntil)) return;
    _reader.selectPhrase(section, id);
    if (_daf.phrase != null) _daf.select(null, null);
    if (_dafPair != null) setState(() => _dafPair = null);
  }

  bool get _tapsSuppressed => _reader.readerMode || DateTime.now().isBefore(_suppressTapsUntil);

  void _onPointerDown(PointerDownEvent e) {
    _pointers++;
    _lastDown = e.position;
    if (_pointers > 1) {
      _cancelHold();
      _pressMoved = true;
      return;
    }
    if (e.kind == PointerDeviceKind.mouse && e.buttons != kPrimaryButton) return;
    _pressId = e.pointer;
    _pressAt = e.position;
    _pressMoved = false;
    _pressStart = DateTime.now();
    _slop = e.kind == PointerDeviceKind.mouse ? _mouseSlop : _touchSlop;
    _pressCaughtScroll = _listMoving || DateTime.now().difference(_listStoppedAt) < _settleTime;
    _holdTimer?.cancel();
    _holdTimer = Timer(_holdTime, () {
      if (_pressMoved || !mounted) return;
      _swallowUp = true;
      _suppressTapsUntil = DateTime.now().add(const Duration(milliseconds: 400));
      final reader = _reader;
      if (reader.readerMode) {
        reader.setReaderMode(false);
        toast(context, context.t.readerModeOff);
      } else {
        HapticFeedback.mediumImpact();
        _setReaderMode(true);
        toast(context, context.t.readerModeOn);
      }
    });
  }

  void _cancelHold() {
    _holdTimer?.cancel();
    _holdTimer = null;
  }

  /// Ctrl + wheel over text sizes the text, in fine steps, instead of the
  /// browser zooming the whole app. (A traditional page claims it first,
  /// for its own zoom.)
  void _onPointerSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    if (!(HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed)) {
      if (Eink.enabled && e.scrollDelta.dy != 0) {
        GestureBinding.instance.pointerSignalResolver.register(e, (ev) => _turnPage((ev as PointerScrollEvent).scrollDelta.dy > 0 ? 1 : -1));
      }
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(e, (ev) {
      final settings = context.read<Settings>();
      final (lo, hi) = Settings.fontScaleRange;
      final next = (settings.fontScale - (ev as PointerScrollEvent).scrollDelta.dy / 1500).clamp(lo, hi);
      settings.update((s) => s.fontScale = (next * 100).round() / 100);
    });
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (e.pointer != _pressId) return;
    if ((e.position - _pressAt).distance > _slop) {
      _pressMoved = true;
      _cancelHold();
    }
  }

  void _onPointerUp(PointerUpEvent e) {
    _pointers = (_pointers - 1).clamp(0, 10);
    if (e.pointer != _pressId) return;
    _pressId = null;
    _cancelHold();
    if (_swallowUp) {
      _swallowUp = false;
      return;
    }
    final reader = _reader;
    if (!reader.readerMode || _pressMoved || _pressCaughtScroll) return;
    final now = DateTime.now();
    if (now.difference(_pressStart) > _tapTime) return;
    // A footnote marker's tap comes after this up, from the gesture arena;
    // let it claim the tap first, and step only if nothing did.
    _tapClaimed = false;
    final kind = e.kind, position = e.position;
    scheduleMicrotask(() {
      if (!mounted || _tapClaimed || !_reader.readerMode) return;
      _readerTap(kind, position, now);
    });
  }

  void _readerTap(PointerDeviceKind kind, Offset position, DateTime now) {
    final last = _lastTap;
    final window = Duration(milliseconds: kind == PointerDeviceKind.mouse ? 400 : 280);
    if (last != null && now.difference(last.at) < window && (position - last.pos).distance < 40) {
      // The first tap of the pair already stepped on; undo it and go back one.
      _step(last.stepped ? -2 : -1);
      _lastTap = null;
    } else {
      _lastTap = (at: now, pos: position, stepped: _step(1));
    }
  }

  void _onPointerCancel(PointerCancelEvent e) {
    _pointers = (_pointers - 1).clamp(0, 10);
    if (e.pointer == _pressId) {
      _pressId = null;
      _cancelHold();
    }
  }

  Rect get _tapRect => Rect.fromCenter(center: _lastDown, width: 24, height: 24);

  void _openReferenceAt(int section, int index) {
    final reader = _reader;
    final doc = reader.docAt(section);
    if (doc == null || index >= doc.refs.length) return;
    final reference = doc.refs[index];
    // A link within the section (a siman's summary to its se'if) just goes.
    if (reference.kind == ReferenceKind.local && reference.file != null) {
      reader.goTo(reference.file!, ids: preferredIds(reference.ids, hebrew: reader.isHebrewView));
      return;
    }
    _openReference(reference);
  }

  void _openReference(Reference reference) {
    final settings = context.read<Settings>();
    if (settings.openReferencesIn == OpenReferencesIn.reader && reference.followable) {
      _follow(reference);
      return;
    }
    showPopover<void>(
      context: context,
      anchor: _tapRect,
      width: 400,
      builder: (_) => ReferenceSheet(
        reference: reference,
        hebrewView: _reader.isHebrewView,
        onFollow: reference.followable ? () => _follow(reference) : null,
        onOpenUrl: reference.url == null ? null : () => launchUrl(Uri.parse(reference.url!), mode: LaunchMode.externalApplication),
      ),
    );
  }

  /// Follows a citation, leaving a way back by name.
  void _follow(Reference reference) {
    final reader = _reader;
    final library = context.read<LibraryState>();
    if (reader.currentFile.isNotEmpty) {
      library.pushJump(JumpOrigin(place: reader.place, label: reader.placeLabel));
    }
    final ids = preferredIds(reference.ids, hebrew: reader.isHebrewView);
    if (reader.files.contains(reference.file)) {
      reader.goTo(reference.file!, ids: ids);
    } else {
      context.pushReplacement(Place(sku: reference.sku!, file: reference.file!, anchor: ids.join(' '), cat: '').route);
    }
  }

  void _jumpBack() {
    final library = context.read<LibraryState>();
    final origin = library.popJump();
    if (origin == null) return;
    final reader = _reader;
    if (reader.files.contains(origin.place.file)) {
      reader.goTo(origin.place.file, ids: origin.place.anchor.isEmpty ? const [] : [origin.place.anchor]);
    } else {
      context.pushReplacement(origin.place.route);
    }
  }

  /// Bookmarks the place being read (the paragraph at the top of the
  /// screen), as a B record on that paragraph's element id.
  void _toggleBookmark() {
    final reader = _reader;
    final sync = context.read<SyncStore>();
    final file = reader.currentFile;
    if (file.isEmpty) return;
    final existing = sync.find(BnhKind.bookmark, file, reader.currentAnchor);
    if (existing != null) {
      sync.delete(existing);
      toast(context, context.t.bookmarkRemoved);
    } else {
      final sku = reader.currentSku;
      sync.create(BnhKind.bookmark, {
        ..._pageFieldsOf(sku, file),
        'sku': sku,
        'filename': file,
        'entity_id': reader.currentAnchor,
        'entity_format': reader.currentAnchor.isEmpty ? '' : 'phrase',
        'section': 'T',
        'type': reader.isHebrewView ? 'O' : 'T',
        'title': reader.placeLabel,
      });
      toast(context, context.t.bookmarked(reader.placeLabel));
    }
    context.read<SyncDriver>().syncSoon();
  }

  // ── Marks: bookmarks, notes, highlights ───────────────────────────────────

  Map<String, String> _pageFieldsOf(String sku, String file) {
    final entry = _reader.entryByFile[file];
    return entry == null ? const {} : pageFields(context.read<Session>().catalog, sku, entry.raw);
  }

  Future<void> _openRecord(BnhRecord record, Offset? at) async {
    if (_tapsSuppressed) return;
    await editRecord(context, context.read<SyncStore>(), record, anchor: at == null ? null : Rect.fromCircle(center: at, radius: 12));
    if (mounted) context.read<SyncDriver>().syncSoon();
  }

  /// The whole book's contents: a panel beside the text on a wide screen, a
  /// page of its own on a phone.
  void _showContents([Rect? anchor]) {
    if (_wide) {
      setState(() {
        _contentsOpen = !_contentsOpen;
        if (_contentsOpen) _notesOpen = false;
      });
      return;
    }
    final reader = _reader;
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: Eink.duration(context, const Duration(milliseconds: 200)),
        pageBuilder: (routeContext, _, _) => Scaffold(
          body: SafeArea(
            child: ChangeNotifierProvider.value(
              value: reader,
              child: _contents(reader, onClose: () => Navigator.of(routeContext).pop(), closeOnOpen: () => Navigator.of(routeContext).pop()),
            ),
          ),
        ),
        transitionsBuilder: (_, a, _, child) => FadeTransition(
          opacity: a,
          child: SlideTransition(
            position: Tween(begin: const Offset(0, 0.03), end: Offset.zero).animate(a),
            child: child,
          ),
        ),
      ),
    );
  }

  Widget _contents(ReaderController reader, {required VoidCallback onClose, VoidCallback? closeOnOpen}) => ContentsView(
    key: ValueKey('contents-${reader.book?.id ?? reader.sku}'),
    book: reader.book,
    category: reader.category,
    currentSku: reader.currentSku,
    currentFile: reader.currentFile,
    fallback: (sku: reader.sku, toc: reader.toc),
    onClose: onClose,
    onOpen: (sku, file) {
      closeOnOpen?.call();
      if (reader.files.contains(file)) {
        reader.goTo(file);
      } else {
        context.pushReplacement(Place(sku: sku, file: file, cat: reader.category?.id ?? '').route);
      }
    },
  );

  void _showDisplay([Rect? anchor]) {
    final reader = _reader;
    // On a Vilna page, what it carries, each switchable.
    final file = _vilnaFile;
    final layout = file == null ? null : _daf.pages[file]?.layout;
    showDisplaySheet(
      context,
      reader: reader,
      anchor: anchor,
      dafKinds: file == null || layout == null ? null : (shelf: dafShelf(file) ?? '', comments: layout.commentKinds, notes: layout.noteKinds),
      onOutline: reader.currentStatements.isEmpty ? null : _showOutline,
    );
  }

  void _showOutline([Rect? anchor]) {
    final reader = _reader;
    showPopover<void>(
      context: context,
      anchor: anchor,
      width: 460,
      builder: (popover) => ChangeNotifierProvider.value(
        value: reader,
        child: OutlineSheet(
          onOpen: (id) {
            Navigator.of(popover).pop();
            reader.goTo(reader.currentFile, ids: [id]);
          },
        ),
      ),
    );
  }

  void _showSearch([Rect? anchor]) {
    final reader = _reader;
    showPopover<void>(
      context: context,
      anchor: anchor,
      width: 560,
      builder: (_) => ChangeNotifierProvider.value(
        value: reader,
        child: SearchSheet(
          onOpen: (sku, file, anchor) {
            Navigator.of(context).pop();
            if (reader.files.contains(file)) {
              context.read<LibraryState>().pushJump(JumpOrigin(place: reader.place, label: reader.placeLabel));
              reader.goTo(file, ids: [anchor]);
            } else {
              context.pushReplacement(Place(sku: sku, file: file, anchor: anchor).route);
            }
          },
        ),
      ),
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final reader = _reader;
    final key = event.logicalKey;
    final viewer = _daf.viewer;
    if (key == LogicalKeyboardKey.escape) {
      if (reader.selectedPhrase != null || reader.readerMode || _daf.phrase != null) {
        reader.clearSelection();
        _daf.select(null, null);
        if (_dafPair != null) setState(() => _dafPair = null);
        return KeyEventResult.handled;
      }
      // Then out of the zoomed page.
      if (viewer != null) {
        viewer.fit();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    // Zoomed, the arrows move the page, unless reader mode has them step
    // through phrases. (A phrase selected does not: the double-click that
    // zoomed in will usually have selected one.)
    if (viewer != null && !reader.readerMode) {
      const step = 90.0;
      final pan = switch (key) {
        LogicalKeyboardKey.arrowLeft => const Offset(step, 0),
        LogicalKeyboardKey.arrowRight => const Offset(-step, 0),
        LogicalKeyboardKey.arrowUp => const Offset(0, step),
        LogicalKeyboardKey.arrowDown => const Offset(0, -step),
        _ => null,
      };
      if (pan != null) {
        viewer.panBy(pan);
        return KeyEventResult.handled;
      }
    }
    if (reader.readerMode || reader.selectedPhrase != null || _dafPair != null) {
      if (key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.space) {
        _step(reader.isHebrewView && key == LogicalKeyboardKey.arrowRight ? -1 : 1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowUp) {
        _step(reader.isHebrewView && key == LogicalKeyboardKey.arrowLeft ? 1 : -1);
        return KeyEventResult.handled;
      }
    }
    if (Eink.enabled) {
      if (key == LogicalKeyboardKey.pageDown || key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.space) {
        _turnPage(1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.pageUp || key == LogicalKeyboardKey.arrowUp) {
        _turnPage(-1);
        return KeyEventResult.handled;
      }
    }
    final ctrl = HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed;
    // On a traditional page ctrl +/-/0 zooms the page, smoothly and in small
    // steps, instead of the browser zooming the whole app in big ones.
    if (ctrl && (viewer != null || reader.sections[reader.currentSection]?.kind == SectionKind.daf)) {
      final file = reader.currentFile;
      if (key == LogicalKeyboardKey.equal || key == LogicalKeyboardKey.add || key == LogicalKeyboardKey.numpadAdd) {
        viewer != null ? viewer.zoomBy(0.5) : _daf.zoom(file, 0.5);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.minus || key == LogicalKeyboardKey.numpadSubtract) {
        viewer != null ? viewer.zoomBy(-0.5) : _daf.zoom(file, -0.5);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.digit0 || key == LogicalKeyboardKey.numpad0) {
        viewer != null ? viewer.fit() : _daf.zoom(file, 0);
        return KeyEventResult.handled;
      }
    }
    // Only with the page itself focused: a field or selectable text in a
    // side panel keeps its own Ctrl+C.
    if (ctrl && key == LogicalKeyboardKey.keyC && _focus.hasPrimaryFocus) {
      final passage = _passage();
      if (passage != null) {
        _copyPassage(passage);
        return KeyEventResult.handled;
      }
    }
    if (ctrl && key == LogicalKeyboardKey.keyF) {
      _showSearch();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  bool _onScroll(ScrollNotification n) {
    final reader = _reader;
    if (n is ScrollUpdateNotification) {
      _anchors.moved();
      // The list moving under a press makes it a scroll, however little the
      // finger itself went.
      if (n.depth == 0 && _pressId != null && n.dragDetails != null && (n.scrollDelta ?? 0).abs() > 0.5) _pressCaughtScroll = true;
    }
    // A drag and the fling after it are one start and one end.
    if (n.depth == 0 && n is ScrollStartNotification && n.dragDetails != null) {
      _listMoving = true;
      // A touch that stepped and then turned straight into a scroll was the
      // scroll's first contact, not a tap: the step is taken back, as a
      // double-tap's first step is.
      final last = _lastTap;
      if (_reader.readerMode && last != null && last.stepped && DateTime.now().difference(last.at) < const Duration(milliseconds: 300)) {
        _step(-1);
        _lastTap = null;
      }
    }
    if (n.depth == 0 && n is ScrollEndNotification && _listMoving) {
      _listMoving = false;
      _listStoppedAt = DateTime.now();
    }
    if (n is ScrollStartNotification && n.dragDetails != null) reader.userScrolling = true;
    if (n is ScrollEndNotification) reader.scrollEnded();
    // Only the reader's own list hides and shows the bar. Every scrollable
    // inside it (the notes, the whole-amud panel, a table, a sideways strip)
    // bubbles its notifications up here too, and measuring one list's offset
    // against another's read as a huge downward drag: the bar vanished, and
    // only an upward drag of the main list could bring it back.
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    // By distance, not speed: the way travelled since the scroll last
    // turned. A slow drag down hides the bar after a short way; any turn
    // back up brings it in almost at once. A fling counts with the drag
    // that threw it; reader mode's own scrolling does not.
    if (n is ScrollUpdateNotification && (n.dragDetails != null || _listMoving)) {
      final delta = n.metrics.pixels - _lastPixels;
      if (delta != 0) {
        if ((delta > 0) != (_chromeTravel > 0)) _chromeTravel = 0;
        _chromeTravel += delta;
        if (_chromeTravel > 36 && _chromeVisible) setState(() => _chromeVisible = false);
        if (_chromeTravel < -6 && !_chromeVisible) setState(() => _chromeVisible = true);
      }
    }
    // Back at the top, or at the end with nowhere further to drag, the bar
    // returns on its own.
    if (!_chromeVisible && (n.metrics.pixels <= n.metrics.minScrollExtent + 1 || n.metrics.pixels >= n.metrics.maxScrollExtent - 1)) {
      setState(() => _chromeVisible = true);
    }
    _lastPixels = n.metrics.pixels;
    return false;
  }

  // ── Passing a phrase on ───────────────────────────────────────────────────

  /// The selected phrase as words, a citation and a link; null when nothing
  /// is selected. Built from the phrase's own section, not the scroll
  /// position, which may have moved on since the tap.
  Passage? _passage() {
    final reader = _reader;
    final String file;
    final PhrasePair pair;
    var anchor = '';
    final bool hebrew, translation;
    final id = reader.selectedPhrase;
    final selected = reader.selectedPair;
    if (id != null && selected != null && reader.selectedSection >= 0 && reader.selectedSection < reader.files.length) {
      file = reader.files[reader.selectedSection];
      pair = selected;
      // The link lands on the phrase's paragraph: `at=` takes a block's id,
      // not a phrase's.
      final doc = reader.docAt(reader.selectedSection);
      final at = doc?.phraseIndex[id];
      if (doc != null && at != null) {
        final block = doc.blocks[at];
        anchor = [...block.ids, for (final x in [...block.hebrew, ...block.english]) ...x.ids].firstOrNull ?? '';
      }
      // What the page shows: Tzuras HaDaf sets its text sections in English.
      (hebrew, translation) = switch (reader.mode) {
        ViewMode.hebrew || ViewMode.learn => (true, false),
        ViewMode.translation || ViewMode.tzurasHadaf => (false, true),
        _ => (true, true),
      };
    } else if (_dafPair != null && _dafFile != null && _daf.pages.containsKey(_dafFile)) {
      // The traditional page, while it is still built (a page scrolled well
      // away, or a change of view, takes its selection with it): the printed
      // Hebrew, and the translation its tooltip gives.
      file = _dafFile!;
      pair = _dafPair!;
      (hebrew, translation) = (true, true);
    } else {
      return null;
    }
    final category = reader.category;
    return Passage(
      text: passageWords(pair, hebrew: hebrew, translation: translation),
      citation: passageCitation(
        location: sectionLabel(reader.entryByFile[file]),
        book: reader.book?.title ?? reader.title,
        shelf: category == null ? '' : context.t.shelfTitle(category),
        free: reader.book?.lang == freeLang ? reader.book!.description : null,
      ),
      link: passageLink(
        // From an installed app, the web reader's address: it opens there, or
        // in the app where that is installed (core/app_links.dart).
        kIsWeb ? Uri.base : Uri.parse(webHome),
        Place(sku: reader.skuByFile[file] ?? reader.sku, file: file, anchor: anchor, cat: category?.id ?? ''),
      ),
    );
  }

  Future<void> _copyPassage(Passage passage) async {
    await Clipboard.setData(ClipboardData(text: '$passage'));
    if (mounted) toast(context, context.t.passageCopied);
  }

  /// The text, with swipes and the edge strips turning pages. Elsewhere a
  /// tap is the text's own (phrase, note, reference); under a strip it
  /// turns the page, and [_overlap] is at least both strips together, so a
  /// line under one strip lands clear of both after a turn. In reader mode
  /// a tap steps phrases instead, so the strips stand aside.
  Widget _pageTurns(ReaderController reader, Widget body) {
    Widget zone(int direction) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _turnPage(direction),
          excludeFromSemantics: true,
        );
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            onVerticalDragStart: (_) => _dragDy = 0,
            onVerticalDragUpdate: (d) => _dragDy += d.primaryDelta ?? 0,
            onVerticalDragEnd: _onSwipeEnd,
            child: body,
          ),
        ),
        if (!reader.readerMode) ...[
          Positioned(left: 0, right: 0, top: 0, height: _topZone, child: zone(-1)),
          Positioned(left: 0, right: 0, bottom: 0, height: _bottomZone, child: zone(1)),
        ],
      ],
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final reader = context.watch<ReaderController>();
    final settings = context.watch<Settings>();
    final library = context.watch<LibraryState>();
    final sync = context.watch<SyncStore>();
    _daf.locked = reader.readerMode;
    final paper = Paper.of(context);
    final wide = _wide;
    final screen = MediaQuery.sizeOf(context);
    _holdPlaceAcross(screen.width);
    final vilna = reader.ready ? _vilnaFile : null;
    final amud = settings.wholeAmud && vilna != null;
    final amudBeside = amud && screen.width >= _amudBesideWidth;
    // One side panel at a time: the whole amud, while open, is the one.
    final notesPanel = wide && _notesOpen && reader.currentNotes.isNotEmpty && !amudBeside;
    final bookmarked = reader.currentFile.isNotEmpty && sync.find(BnhKind.bookmark, reader.currentFile, reader.currentAnchor) != null;

    final topBar = _TopBar(
      reader: reader,
      bookmarked: bookmarked,
      onContents: _showContents,
      onSearch: _showSearch,
      onDisplay: _showDisplay,
      onBookmark: _toggleBookmark,
      togetherHere: () => readerPosition(_reader, _daf),
      notesOpen: _notesOpen,
      onOutline: reader.currentStatements.isEmpty ? null : _showOutline,
      onReaderMode: () => _setReaderMode(!reader.readerMode),
      onReadAlong: ReadAlong.supported ? _toggleReadAlong : null,
      readingAlong: _readAlong?.on ?? false,
      onNotes: reader.currentNotes.isEmpty
          ? null
          : (anchor) {
              if (wide) {
                setState(() {
                  _notesOpen = !_notesOpen;
                  if (_notesOpen) _contentsOpen = false;
                });
              } else {
                _showAllNotes(anchor);
              }
            },
    );

    Widget body;
    if (reader.subscriptionEnded case final ended?) {
      // Came by a subscription that has lapsed: closed until it renews. A
      // check is a tap away, for a subscription renewed since.
      body = EmptyState(
        icon: Icons.lock_clock_outlined,
        title: context.t.subscriptionEnded,
        message: context.t.subscriptionEndedMessage(context.t.longDate(ended)),
        action: FilledButton(
          onPressed: () async {
            await context.read<OwnershipDriver?>()?.checkNow();
            if (context.mounted) context.pushReplacement(Place(sku: reader.sku, file: '').route);
          },
          child: Text(context.t.checkAgain),
        ),
      );
    } else if (reader.error != null && reader.notInLibrary) {
      // Not a failure to show raw: this edition is not on the account. Offer
      // the book itself, where its other editions (Vilna is free) are a tap away.
      final book = reader.book;
      body = EmptyState(
        icon: Icons.lock_outline,
        title: context.t.notInLibrary,
        message: context.t.notInLibraryMessage,
        action: book == null
            ? null
            : Wrap(
                alignment: WrapAlignment.center,
                spacing: 10,
                runSpacing: 10,
                children: [
                  // The same page, when it can be told which that is.
                  if (freeInstead(context.read<Session>().catalog, book, reader.requestedFile) case final free?)
                    FilledButton(onPressed: () => context.pushReplacement(free.route), child: Text(context.t.readFreeEdition)),
                  OutlinedButton(onPressed: () => context.pushReplacement(book.path), child: Text(book.title)),
                ],
              ),
      );
    } else if (reader.error != null) {
      body = EmptyState(
        icon: Icons.cloud_off_outlined,
        title: context.t.volumeCouldNotOpen,
        message: reader.error!,
        action: FilledButton(
          onPressed: () => context.pushReplacement(Place(sku: reader.sku, file: '').route),
          child: Text(context.t.tryAgain),
        ),
      );
    } else if (!reader.ready) {
      body = const Center(child: Busy());
    } else {
      body = TogetherReaderScope(
        reader: reader,
        daf: _daf,
        child: NotificationListener<ScrollNotification>(
          key: _listKey,
          onNotification: _onScroll,
          child: _ReaderList(
            reader: reader,
            settings: settings,
            actions: (section) => BlockActions(
              onPhrase: (id, at) => _selectPhrase(section, id, at),
              onReference: (i) {
                if (!_tapsSuppressed) _openReferenceAt(section, i);
              },
              onNote: (id) {
                // A footnote opens in reader mode too: the tap is the
                // note's, and the step it would have been is let go.
                if (_reader.readerMode) {
                  if (DateTime.now().isBefore(_suppressTapsUntil)) return;
                  _tapClaimed = true;
                  _openNote(id);
                } else if (!_tapsSuppressed) {
                  _openNote(id);
                }
              },
              onRecord: _openRecord,
            ),
            onRecord: _openRecord,
            dafSteps: _daf,
            onPointerSignal: _onPointerSignal,
            onDafPhrase: (pair, file) {
              if (_tapsSuppressed) return;
              // The last thing tapped is the selection: a phrase of text
              // selected earlier gives way to this one.
              if (reader.selectedPhrase != null) reader.selectPhrase(reader.selectedSection, null);
              setState(() {
                _dafPair = pair;
                _dafFile = file;
              });
            },
          ),
        ),
      );
    }

    // The tooltip over the selection rides inside the text (see _Highlighted)
    // or the traditional page (DafPageView), so it scrolls with the words.
    final textRuns = reader.selectedPhrase != null && (settings.translationCard || reader.readerMode) ? tooltipSide(reader.selectedPair, reader.mode) : null;
    final textHebrew = textRuns != null && identical(textRuns, reader.selectedPair?.original);
    WidgetsBinding.instance.addPostFrameCallback((_) => _anchors.setTooltip(textRuns, hebrew: textHebrew));

    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: Scaffold(
        backgroundColor: paper.bg,
        body: Stack(
          children: [
            Row(
              children: [
                if (wide && _contentsOpen) ...[
                  SizedBox(width: 420, child: _contents(reader, onClose: () => setState(() => _contentsOpen = false))),
                  VerticalDivider(width: 1, color: paper.border),
                ],
                Expanded(
                  child: Column(
                    children: [
                      AnimatedSize(
                        duration: Eink.duration(context, const Duration(milliseconds: 180)),
                        child: _chromeVisible || wide
                            ? GlassBar(glass: readerBarGlass(native: NativeChrome.of(context), chromeVisible: true, onDafPage: _inDaf), child: topBar)
                            : const SafeArea(bottom: false, child: SizedBox(width: double.infinity)),
                      ),
                      if (library.jumps.isNotEmpty) JumpBackBar(origin: library.jumps.last, onBack: _jumpBack, onDismiss: library.clearJumps),
                      if (reader.learning != null && reader.ready)
                        ReadingBar(reader: reader, onFinished: _finishLearning)
                      else if (reader.ready && !Eink.enabled)
                        DafBar(reader: reader),
                      const TogetherBanner(),
                      // Under the bar, which already keeps clear of the notch.
                      const SubscriptionGraceBanner(safeTop: false),
                      const UpdateBanner(safeTop: false),
                      Expanded(
                        child: SelectionAnchorScope(
                          anchors: _anchors,
                          child: Listener(
                            key: _viewportKey,
                            onPointerSignal: _onPointerSignal,
                            onPointerDown: _onPointerDown,
                            onPointerMove: _onPointerMove,
                            onPointerUp: _onPointerUp,
                            onPointerCancel: _onPointerCancel,
                            // A new daf said aloud as it comes up, for a
                            // reader who cannot see the header change.
                            child: PageAnnouncer(
                              page: vilna ?? (reader.sections[reader.currentSection]?.kind == SectionKind.daf ? reader.currentFile : ''),
                              label: reader.currentSection < 0 || reader.currentSection >= reader.files.length ? '' : sectionLabelFor(reader, reader.currentSection),
                              // The zoomed traditional page opens over the
                              // reading area, in this overlay: under the bars
                              // and the panel, inside the reader's own
                              // pointer handling, below the selection's
                              // actions. A container of its own, so the
                              // viewer hiding the list from a screen reader
                              // hides nothing outside it.
                              child: Semantics(container: true, child: Overlay.wrap(child: Eink.enabled && reader.ready ? _pageTurns(reader, body) : body)),
                            ),
                          ),
                        ),
                      ),
                      if (amud && !amudBeside) ...[
                        Divider(height: 1, color: paper.border),
                        SizedBox(height: _dockHeight(screen), child: SafeArea(top: false, child: _amudPanel(vilna))),
                      ],
                    ],
                  ),
                ),
                if (amudBeside) ...[
                  VerticalDivider(width: 1, color: paper.border),
                  SizedBox(width: (screen.width * 0.3).clamp(320.0, 440.0), child: SafeArea(left: false, child: _amudPanel(vilna))),
                ],
                if (notesPanel) ...[
                  VerticalDivider(width: 1, color: paper.border),
                  SizedBox(
                    width: 380,
                    child: NotesPanel(onReference: _openReferenceAt, onClose: () => setState(() => _notesOpen = false)),
                  ),
                ],
              ],
            ),
            if (reader.landing && reader.error == null)
              Positioned.fill(
                child: IgnorePointer(
                  child: ColoredBox(
                    color: Eink.enabled ? paper.bg : paper.bg.withValues(alpha: 0.86),
                    child: const Center(child: Busy()),
                  ),
                ),
              ),
            if (_readAlong case final ra?)
              Positioned(left: 0, right: 0, bottom: 0, child: ReadAlongBar(session: ra)),
            Positioned.fill(
              child: IgnorePointer(child: ConfettiOverlay(controller: _confetti)),
            ),
          ],
        ),
      ),
    );
  }
}

/// One of the reader's actions, for the top bar or its menu: the same icon
/// and name in either place, so nothing is drawn bare in one of them.
class _BarAction {
  const _BarAction(this.id, this.icon, this.label, this.onTap, {this.selected = false, this.selectedIcon, this.tooltip, this.badge});
  final String id;
  final IconData icon;
  final String label;
  final void Function(Rect? anchor) onTap;
  final bool selected;
  final IconData? selectedIcon;
  final String? tooltip;

  /// A count over the icon in the bar, beside the name in the menu.
  final String? badge;
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.reader,
    required this.bookmarked,
    required this.onContents,
    required this.onSearch,
    required this.onDisplay,
    required this.onBookmark,
    required this.onNotes,
    required this.notesOpen,
    required this.togetherHere,
    required this.onReaderMode,
    this.onOutline,
    this.onReadAlong,
    this.readingAlong = false,
  });

  /// Read-along on or off; null where this build cannot (only the iOS and
  /// macOS apps have the model's engine).
  final VoidCallback? onReadAlong;
  final VoidCallback onReaderMode;
  final bool readingAlong;

  final ReaderController reader;
  final bool bookmarked;
  final void Function(Rect? anchor) onContents, onSearch, onDisplay;

  /// The sugya outline; null where the section has no typed statements.
  final void Function(Rect? anchor)? onOutline;
  final VoidCallback onBookmark;
  final void Function(Rect? anchor)? onNotes;
  final bool notesOpen;

  /// Where the reader is, for learn together's "bring partner here".
  final TogetherPosition? Function() togetherHere;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final t = context.t;
    final width = MediaQuery.sizeOf(context).width;
    final compact = width < 520;
    final subtitle = [reader.sectionTitle, reader.position].where((s) => s.isNotEmpty).join('  ·  ');
    final together = context.watch<TogetherSession?>();
    final togetherOn = together != null && (together.active || together.stage == TogetherStage.ended);

    // Every action, most used first. The bar shows as many as the width
    // allows; the menu holds the rest, in groups, and nothing twice.
    final notes = onNotes == null
        ? null
        : _BarAction(
            'notes',
            Icons.sticky_note_2_outlined,
            t.notes,
            onNotes!,
            selected: notesOpen,
            selectedIcon: Icons.sticky_note_2,
            // As the panel lists them: iyunim set under a note, or hidden,
            // are not counted again.
            badge: '${arrangeNotes(reader.currentNotes, reader.settings.subnotes, (id) => reader.docAt(reader.currentSection)?.note(id)).length}',
          );
    final groups = <List<_BarAction>>[
      [
        _BarAction('contents', Icons.toc, t.contents, onContents),
        _BarAction('search', Icons.search, t.search, onSearch, tooltip: t.searchShortcut),
        if (onOutline != null) _BarAction('outline', Icons.account_tree_outlined, t.sugyaOutline, onOutline!),
        ?notes,
      ],
      [
        _BarAction(
          'bookmark',
          Icons.bookmark_border,
          bookmarked ? t.removeBookmark : t.bookmarkThisPlace,
          (_) => onBookmark(),
          selected: bookmarked,
          selectedIcon: Icons.bookmark,
        ),
        // Reader mode is also a hold anywhere on the text; this is the way
        // in that needs no gesture.
        _BarAction(
          'reader',
          Icons.play_circle_outline,
          reader.readerMode ? t.readerModeStop : t.readerMode,
          (_) => onReaderMode(),
          selected: reader.readerMode,
          selectedIcon: Icons.play_circle,
          tooltip: reader.readerMode ? t.readerModeStop : t.readerModeStart,
        ),
        if (onReadAlong != null)
          _BarAction(
            'readalong',
            Icons.mic_none,
            readingAlong ? t.readAlongStop : t.readAlong,
            (_) => onReadAlong!(),
            selected: readingAlong,
            selectedIcon: Icons.mic,
          ),
      ],
      [
        // While a session is on, the bar carries its chip instead.
        if (together != null && !togetherOn)
          _BarAction('together', Icons.groups_outlined, t.togetherTitle, (anchor) => showTogetherSheet(context, here: togetherHere, anchor: anchor)),
      ],
      [
        _BarAction('library', Icons.auto_stories_outlined, t.toLibrary, (_) => context.go('/library')),
        _BarAction('settings', Icons.settings_outlined, t.settings, (_) => context.push('/settings')),
      ],
    ];
    // What the bar keeps, by width; Text & view and the menu always.
    final inBar = compact
        ? const {'contents', 'notes'}
        : width < 900
        ? const {'contents', 'search', 'notes', 'bookmark', 'readalong'}
        : const {'contents', 'search', 'outline', 'notes', 'reader', 'readalong', 'bookmark', 'together'};
    final bar = [for (final g in groups) ...g.where((a) => inBar.contains(a.id))];
    final menu = [
      for (final g in groups)
        if (g.where((a) => !inBar.contains(a.id)).toList() case final rest when rest.isNotEmpty) rest,
    ];

    Widget button(_BarAction a) => Builder(
      builder: (b) {
        final icon = Icon(a.selected ? (a.selectedIcon ?? a.icon) : a.icon, color: a.selected ? paper.accent : null);
        return IconButton(
          tooltip: a.tooltip ?? a.label,
          isSelected: a.selected,
          icon: a.badge == null ? icon : Badge(label: Text(a.badge!), backgroundColor: paper.accent, textColor: paper.accentContrast, child: icon),
          onPressed: () => a.onTap(rectOf(b)),
        );
      },
    );

    return Material(
      // Clear over the iOS glass (GlassBar), so the glass is the bar.
      color: GlassBar.glassBackground(context, paper.bg),
      child: SafeArea(
        bottom: false,
        child: Container(
          height: 60,
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: paper.border)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              IconButton(tooltip: t.back, icon: const BackButtonIcon(), onPressed: () => context.canPop() ? context.pop() : context.go('/')),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => onContents(null),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          reader.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontWeight: FontWeight.w600, fontSize: 16),
                        ),
                        if (subtitle.isNotEmpty)
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: paper.muted, fontSize: 12.5),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              for (final a in bar) button(a),
              if (togetherOn) TogetherTopBarItem(here: togetherHere, compact: compact),
              Builder(
                builder: (b) => IconButton(tooltip: t.textAndView, icon: const Icon(Icons.text_fields), onPressed: () => onDisplay(rectOf(b))),
              ),
              // On native glass, iOS's own menu from a Liquid Glass button;
              // otherwise the drawn one (menus.dart).
              if (GlassBar.on(context))
                NativeMenuButton<_BarAction>(
                  semanticLabel: t.more,
                  groups: [for (final g in menu) [for (final a in g) _menuAction(a)]],
                  onSelected: (a, anchor) => a.onTap(anchor),
                )
              else
                Builder(
                  builder: (b) => IconButton(
                    tooltip: t.more,
                    icon: const Icon(Icons.more_vert),
                    onPressed: () => _openMenu(context, rectOf(b), menu),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  static MenuAction<_BarAction> _menuAction(_BarAction a) =>
      MenuAction(value: a, label: a.label, icon: a.selected ? (a.selectedIcon ?? a.icon) : a.icon, checked: a.selected, badge: a.badge);

  /// The menu, grouped, every entry with its icon. Opened by hand rather than
  /// through a PopupMenuButton so an entry can hand its own anchor (the
  /// menu button's) on to the popover it opens.
  Future<void> _openMenu(BuildContext context, Rect? anchor, List<List<_BarAction>> groups) async {
    // iOS's pull-down menu grown from the button; Material's elsewhere.
    final chosen = await showActionMenu<_BarAction>(
      context: context,
      anchor: anchor,
      groups: [
        for (final g in groups) [for (final a in g) _menuAction(a)],
      ],
    );
    chosen?.onTap(anchor);
  }
}

/// The volume as one continuous column.
class _ReaderList extends StatelessWidget {
  const _ReaderList({
    required this.reader,
    required this.settings,
    required this.actions,
    required this.onDafPhrase,
    required this.dafSteps,
    required this.onPointerSignal,
    this.onRecord,
  });
  final DafSteps dafSteps;
  final void Function(BnhRecord record, Offset? at)? onRecord;
  final void Function(PointerSignalEvent) onPointerSignal;
  final ReaderController reader;
  final Settings settings;
  final BlockActions Function(int section) actions;
  final void Function(PhrasePair? pair, String file) onDafPhrase;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final gutter = width < 600 ? 18.0 : 32.0;
    final style = ReadingStyle(settings, paper, hebrewView: reader.isHebrewView);
    final measure = reader.mode == ViewMode.both ? settings.columnWidth * 1.6 : settings.columnWidth;
    final items = reader.items;
    // The reader's own marks, resolved once per section per build.
    final sync = context.watch<SyncStore>();
    // A learning partner's phrase is painted as a highlight in their colour.
    // (Nullable: a reader built without the app's providers, as in a test.)
    final together = context.watch<TogetherSession?>();
    (String, Color)? partnerOn(String file) {
      final phrase = together?.partnerPhraseOn(file);
      return phrase == null ? null : (phrase, Color(together!.partnerColor));
    }

    final marks = <int, SectionMarks?>{};
    SectionMarks? marksFor(int s) => marks.putIfAbsent(s, () {
          final section = reader.sections[s];
          final doc = section?.doc;
          if (section == null || doc == null) return null;
          final records = sync.onFile(section.file);
          final partner = partnerOn(section.file);
          if (records.isEmpty && partner == null) return null;
          final m = SectionMarks.build(records, doc, sync.colorOf);
          if (partner case (final id, final color) when doc.phraseIndex.containsKey(id)) m.phraseColor[id] = color;
          return m.isEmpty ? null : m;
        });

    return ScrollablePositionedList.builder(
      key: ValueKey(reader.listGeneration),
      initialScrollIndex: reader.initialIndex,
      initialAlignment: reader.initialAlignment,
      itemScrollController: reader.scroll,
      itemPositionsListener: reader.positions,
      scrollOffsetController: reader.offsets,
      // E-ink turns pages instead (see _ReaderState._turnPage).
      physics: Eink.enabled ? const NeverScrollableScrollPhysics() : null,
      itemCount: items.length,
      padding: const EdgeInsets.only(bottom: 180),
      minCacheExtent: 800,
      // Rows listen for ctrl + wheel themselves: inside the list they are
      // asked before it, so the list does not scroll the zoom away.
      itemBuilder: (context, i) => Listener(onPointerSignal: onPointerSignal, child: _row(context, i, items, style, measure, gutter, paper, marksFor, partnerOn)),
    );
  }

  Widget _row(BuildContext context, int i, List<ReaderItem> items, ReadingStyle style, double measure, double gutter, Paper paper, SectionMarks? Function(int) marksFor, (String, Color)? Function(String) partnerOn) {
    {
      final item = items[i];
      final section = reader.sections[item.section];
      Widget child;
      switch (item.kind) {
        case ItemKind.header:
          child = SectionHeader(reader: reader, section: item.section);
          if (reader.mode == ViewMode.learn) child = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [child, LearnNotice(file: section?.file, doc: section?.doc)]);
        case ItemKind.loading:
          child = const Padding(
            padding: EdgeInsets.symmetric(vertical: 80),
            child: Center(child: Busy(strokeWidth: 2.5)),
          );
        case ItemKind.error:
          child = Padding(
            padding: const EdgeInsets.symmetric(vertical: 40),
            child: EmptyState(
              icon: Icons.error_outline,
              title: context.t.sectionDidntLoad,
              message: section?.error ?? '',
              action: OutlinedButton(onPressed: () => reader.retry(item.section), child: Text(context.t.retry)),
            ),
          );
        case ItemKind.block:
          final doc = section!.doc!;
          child = BlockView(
            key: ValueKey('${section.file}#${item.index}'),
            block: doc.blocks[item.index],
            doc: doc,
            style: style,
            actions: actions(item.section),
            selectedPhrase: reader.selectedSection == item.section ? reader.selectedPhrase : null,
            marks: marksFor(item.section),
            learnFile: reader.mode == ViewMode.learn ? section.file : null,
          );
        case ItemKind.pdfPage:
          return PdfSectionView(bytes: section!.bytes!);
        case ItemKind.daf:
          if (mishnahCompanions(section!.file) != null) {
            return MishnahPageView(key: reader.dafKey(section.file), file: section.file, onPhrase: (pair, label) => onDafPhrase(pair, section.file), steps: dafSteps);
          }
          return DafPageView(key: reader.dafKey(section.file), file: section.file, onPhrase: (pair, label) => onDafPhrase(pair, section.file), steps: dafSteps, onRecord: onRecord, partner: partnerOn(section.file));
      }
      return Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: measure + gutter * 2),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            child: SizedBox(width: double.infinity, child: child),
          ),
        ),
      );
    }
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.reader, required this.section});
  final ReaderController reader;
  final int section;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final entry = reader.entryByFile[reader.files[section]];
    final label = sectionLabelFor(reader, section);
    final sub = entry == null ? '' : entry.name2;
    final sync = context.watch<SyncStore>();
    final ribbon = ribbonTarget(context, reader, section);
    final ribboned = ribbon != null && sync.hasRibbon(ribbon.file);
    // The page's ribbon: the official app's per-page marker, on the page's
    // own header where it is seen and taken off again.
    Widget ribbonButton(double size) => ribbon == null
        ? const SizedBox.shrink()
        : IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: ribboned ? context.t.ribbonRemove : context.t.ribbonPage,
            iconSize: size,
            icon: Icon(ribboned ? Icons.bookmark_added : Icons.bookmark_add_outlined, color: ribboned ? paper.accent : paper.muted.withValues(alpha: 0.6)),
            onPressed: () {
              sync.toggleRibbon(ribbon.file, ribbon.fields);
              context.read<SyncDriver>().syncSoon();
            },
          );
    // Between traditional pages a slim label: the printed page carries its own
    // header, and on a phone the full divider's spacing was a third of a page.
    if (reader.sections[section]?.kind == SectionKind.daf) {
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(width: 36),
            Text(
              label,
              textAlign: TextAlign.center,
              style: labelStyle(paper, size: 12),
            ),
            SizedBox(width: 36, child: ribbonButton(16)),
          ],
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.only(top: section == 0 ? 20 : 44, bottom: 14),
      child: Row(
        children: [
          Expanded(child: Divider(color: paper.border)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Column(
              children: [
                Text(
                  label,
                  style: labelStyle(paper, color: paper.accent),
                ),
                if (sub.isNotEmpty && !sub.toLowerCase().startsWith('pg') && sub != label) Text(sub, style: TextStyle(color: paper.muted, fontSize: 11.5)),
              ],
            ),
          ),
          Expanded(child: Divider(color: paper.border)),
          ribbonButton(18),
        ],
      ),
    );
  }
}

/// Where a section's ribbon goes: its own file, or on the traditional page
/// the Vilna page under the Vilna volume, as the official app files it.
({String file, Map<String, String> fields})? ribbonTarget(BuildContext context, ReaderController reader, int section) {
  final file = reader.files[section];
  final sku = reader.skuByFile[file] ?? reader.sku;
  final catalog = context.read<Session>().catalog;
  if (reader.sections[section]?.kind == SectionKind.daf) {
    final companions = tzurasHadafCompanions(file);
    final vilna = vilnaSkuFor(catalog, sku, file);
    if (companions == null || vilna == null) return null;
    return (file: companions.xml, fields: {'sku': vilna, 'filename': companions.xml, 'section': '', 'type': 'O'});
  }
  final entry = reader.entryByFile[file];
  return (
    file: file,
    fields: {
      if (entry != null) ...pageFields(catalog, sku, entry.raw),
      'sku': sku,
      'filename': file,
      'section': 'T',
      'type': 'T',
      'title': sectionLabelFor(reader, section),
    },
  );
}

String sectionLabelFor(ReaderController reader, int section) {
  final entry = reader.entryByFile[reader.files[section]];
  final page = RegExp(r'^pg\s*0*(\d+[ab]?)$', caseSensitive: false).firstMatch((entry?.name2 ?? '').trim());
  if (page != null) {
    final tractate = (entry?.tractateName ?? '').trim();
    return tractate.isNotEmpty ? '$tractate ${page[1]}' : page[1]!;
  }
  final name = (entry?.name1 ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  return name.isNotEmpty ? name : reader.files[section];
}
