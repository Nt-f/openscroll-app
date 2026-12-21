import 'dart:convert';
import 'dart:typed_data';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../eink/eink.dart';
import '../eink/eink_theme.dart';
import '../eink/progress.dart';
import '../core/catalog.dart';
import '../core/ics.dart';
import '../core/save_file.dart';
import '../core/schedules.dart';
import '../core/toc.dart';
import '../state/library.dart';
import '../state/schedules.dart';
import '../state/session.dart';
import 'chazarah.dart' show showPlanEditor;
import 'native_chrome.dart';
import 'theme.dart';
import 'widgets/bookshelf.dart' show clothFor, displayTitle;
import '../l10n/strings.dart';

Color get _ink => einkOr(const Color(0xFFFFFFFF), const Color(0xFF1D1A16));
Color get _cream => einkOr(const Color(0xFF000000), const Color(0xFFF4ECDC));
Color get _gold => einkOr(const Color(0xFF000000), const Color(0xFFE6C983));


/// A schedule's engine as of now, with completion read from the library.
ScheduleEngine engineFor(BuildContext context, LearningSchedule s, {bool listen = true}) {
  final library = listen ? context.watch<LibraryState>() : context.read<LibraryState>();
  return ScheduleEngine(s, isDoneOn: (d) => library.isDone(s.calendar, d), today: DateTime.now());
}

/// Opens the reader at an assignment, tracking it so reaching its end marks
/// the day learned — or, for a review, the review ([learn], [label]).
void openAssignment(BuildContext context, LearningSchedule s, Assignment a, {String? learn, String? label}) {
  final first = a.first;
  // The reader holds one volume: the reading runs to the last file of the
  // assignment that is in the volume it starts in.
  final sameVolume = a.units.where((u) => u.sku == first.sku).toList();
  final until = sameVolume.last.files.last;
  final query = <String, String>{
    if (s.category.isNotEmpty) 'cat': s.category,
    'file': first.files.first,
    'learn': learn ?? s.calendar,
    'label': label ?? '${s.displayName}: ${a.label}',
    'until': until,
  };
  GoRouter.of(context).push(Uri(path: '/read/${first.sku}', queryParameters: query).toString());
}

// ── Detail ──────────────────────────────────────────────────────────────────

class ScheduleDetailPage extends StatefulWidget {
  const ScheduleDetailPage({super.key, required this.id});
  final String id;

  @override
  State<ScheduleDetailPage> createState() => _ScheduleDetailPageState();
}

class _ScheduleDetailPageState extends State<ScheduleDetailPage> {
  int _ahead = 28;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ScheduleStore>();
    final library = context.watch<LibraryState>();
    final paper = Paper.of(context);
    final s = store.byId(widget.id);
    if (s == null) {
      return Scaffold(appBar: AppBar(), body: Center(child: Text(context.t.scheduleGone, style: TextStyle(color: paper.muted))));
    }
    final e = engineFor(context, s);
    final today = dateOnly(DateTime.now());
    final todays = e.assignmentFor(today);
    final missed = e.missed;
    final finish = e.projectedFinish;
    final phone = MediaQuery.sizeOf(context).width < 600;

    Widget stat(String value, String label) => Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: _cream, fontSize: 17, fontWeight: FontWeight.w800)),
              Text(label.toUpperCase(), style: TextStyle(color: _gold, fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 1.1)),
            ],
          ),
        );

    final days = [
      for (var d = today.subtract(const Duration(days: 7)); !d.isAfter(today.add(Duration(days: _ahead))); d = DateTime(d.year, d.month, d.day + 1))
        ?e.assignmentFor(d),
    ];

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 48,
        leading: ChromeBackButton(onPressed: () => context.canPop() ? context.pop() : context.go('/')),
      ),
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          Container(
            decoration: BoxDecoration(color: _ink, border: Eink.enabled ? const Border(bottom: BorderSide(width: 2)) : null),
            padding: EdgeInsets.fromLTRB(phone ? 16 : 28, 18, phone ? 16 : 28, 18),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(width: 6, height: 40, color: clothFor(s.category, s.bookId)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(s.displayName, style: TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 26, fontWeight: FontWeight.w800, color: _cream, height: 1.1)),
                              if (s.nameHe.isNotEmpty)
                                Text(s.nameHe, textDirection: TextDirection.rtl, style: TextStyle(fontFamily: hebrewSerif, fontSize: 18, color: _gold)),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${s.bookTitle} · ${context.t.unitCount(s.kind, e.total)}${s.paused ? ' · ${context.t.pausedLower}' : ''}',
                      style: TextStyle(color: faded(_cream, 0.7), fontSize: 13.5),
                    ),
                    const SizedBox(height: 14),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: BusyBar(value: e.progress, minHeight: 8, color: _gold, backgroundColor: faded(_cream, 0.15)),
                    ),
                    const SizedBox(height: 6),
                    Text(context.t.progressLearned((e.progress * 100).round(), e.completedUnits, e.total), style: TextStyle(color: faded(_cream, 0.8), fontSize: 12.5)),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        stat('${e.streak}', context.t.streak),
                        stat(context.t.perDay(e.pace), context.t.unitMany(s.kind)),
                        stat(finish == null ? '—' : context.t.shortDate(finish), context.t.finishes),
                        if (s.catchUp == CatchUp.fixed) stat('${missed.length}', context.t.behind),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (todays != null && !s.paused)
                          FilledButton.icon(
                            style: FilledButton.styleFrom(backgroundColor: _gold, foregroundColor: _ink),
                            onPressed: () => openAssignment(context, s, todays),
                            icon: const Icon(Icons.auto_stories),
                            label: Text(context.t.learnLabel(todays.label)),
                          ),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(foregroundColor: _cream, side: BorderSide(color: faded(_cream, 0.4))),
                          onPressed: () => context.push('/schedules/${s.id}/edit'),
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          label: Text(context.t.edit),
                        ),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(foregroundColor: _cream, side: BorderSide(color: faded(_cream, 0.4))),
                          onPressed: () => showPlanEditor(context, s.calendar),
                          icon: const Icon(Icons.replay, size: 18),
                          label: Text(context.t.chazarah),
                        ),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(foregroundColor: _cream, side: BorderSide(color: faded(_cream, 0.4))),
                          onPressed: () => store.setPaused(s.id, !s.paused),
                          icon: Icon(s.paused ? Icons.play_arrow : Icons.pause, size: 18),
                          label: Text(s.paused ? context.t.resume : context.t.pause),
                        ),
                        MenuAnchor(
                          menuChildren: [
                            MenuItemButton(onPressed: () => _export(context, s, IcsSpan.days30), child: Text(context.t.next30Days)),
                            MenuItemButton(onPressed: () => _export(context, s, IcsSpan.untilFinish), child: Text(context.t.untilFinish)),
                          ],
                          builder: (context, menu, _) => OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(foregroundColor: _cream, side: BorderSide(color: faded(_cream, 0.4))),
                            onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                            icon: const Icon(Icons.event_outlined, size: 18),
                            label: Text(context.t.addToCalendar),
                          ),
                        ),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(foregroundColor: _cream, side: BorderSide(color: faded(_cream, 0.4))),
                          onPressed: () => _delete(context, store, s),
                          icon: const Icon(Icons.delete_outline, size: 18),
                          label: Text(context.t.delete),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Padding(
                padding: EdgeInsets.fromLTRB(phone ? 12 : 24, 16, phone ? 12 : 24, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (missed.isNotEmpty) ...[
                      _label(context, context.t.owedTitle(missed.length)),
                      for (final a in missed.reversed.take(14)) _DayRow(schedule: s, a: a, today: today, library: library, owed: true),
                      const SizedBox(height: 12),
                    ],
                    _label(context, context.t.calendar),
                    for (final a in days) _DayRow(schedule: s, a: a, today: today, library: library),
                    if (days.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(e.finished ? context.t.finishedMazelTov : context.t.nothingInWeeks, style: TextStyle(color: paper.muted))),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton(onPressed: () => setState(() => _ahead += 28), child: Text(context.t.showMoreWeeks)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _label(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
        child: Text(text.toUpperCase(), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: Paper.of(context).muted)),
      );

  /// Writes the coming assignments as an iCalendar file and hands it over
  /// (see core/save_file.dart for how, per platform).
  Future<void> _export(BuildContext context, LearningSchedule s, IcsSpan span) async {
    final messenger = ScaffoldMessenger.of(context);
    final t = context.t;
    final now = DateTime.now();
    final events = scheduleEvents(engineFor(context, s, listen: false), from: now, span: span);
    if (events.isEmpty) {
      messenger.showSnackBar(SnackBar(content: Text(t.nothingToExport)), snackBarAnimationStyle: einkSnack);
      return;
    }
    final ics = icsCalendar(events, name: s.displayName, now: now);
    // Where an iPad's share popover points from; the page will do.
    final box = context.findRenderObject();
    final origin = box is RenderBox && box.hasSize ? box.localToGlobal(Offset.zero) & box.size : null;
    try {
      final out = await saveFile(icsFileName(s.displayName), 'text/calendar', Uint8List.fromList(utf8.encode(ics)), origin: origin);
      final message = switch (out.kind) {
        SaveKind.saved => t.calendarSaved(out.path ?? ''),
        SaveKind.downloaded => t.calendarDownloaded,
        // The share sheet was the answer; the app picked says the rest.
        SaveKind.shared || SaveKind.dismissed => null,
      };
      if (message != null) messenger.showSnackBar(SnackBar(content: Text(message)), snackBarAnimationStyle: einkSnack);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(t.calendarFailed(e))), snackBarAnimationStyle: einkSnack);
    }
  }

  Future<void> _delete(BuildContext context, ScheduleStore store, LearningSchedule s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(context.t.deleteTitle(s.displayName)),
        content: Text(context.t.deleteScheduleMessage),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(context.t.cancel)),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(context.t.delete)),
        ],
      ),
      animationStyle: einkNoAnimation,
    );
    if (ok != true || !context.mounted) return;
    store.delete(s.id);
    context.canPop() ? context.pop() : context.go('/');
  }
}

class _DayRow extends StatelessWidget {
  const _DayRow({required this.schedule, required this.a, required this.today, required this.library, this.owed = false});
  final LearningSchedule schedule;
  final Assignment a;
  final DateTime today;
  final LibraryState library;
  final bool owed;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final done = library.isDone(schedule.calendar, a.date);
    final isToday = a.date == today;
    final future = a.date.isAfter(today);
    final missed = !done && a.date.isBefore(today);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: isToday ? paper.accent.withValues(alpha: 0.10) : paper.panel,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => openAssignment(context, schedule, a),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 8, 6),
              child: Row(
                children: [
                  SizedBox(
                    width: 92,
                    child: Text(
                      isToday ? context.t.today : context.t.shortDate(a.date),
                      style: TextStyle(fontWeight: isToday ? FontWeight.w800 : FontWeight.w600, fontSize: 13.5, color: isToday ? paper.accent : paper.muted),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      a.label,
                      style: TextStyle(
                        fontFamily: serif,
                        fontFamilyFallback: serifFallback,
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                        color: future ? paper.muted : paper.fg,
                        decoration: done ? TextDecoration.lineThrough : null,
                        decorationColor: paper.muted,
                      ),
                    ),
                  ),
                  if (missed && !owed) Padding(padding: const EdgeInsetsDirectional.only(end: 6), child: Text(context.t.missed, style: TextStyle(color: paper.accent, fontSize: 12, fontWeight: FontWeight.w700))),
                  if (!future)
                    Tooltip(
                      message: done ? context.t.markNotLearned : context.t.markLearned,
                      child: InkResponse(
                        radius: 24,
                        onTap: () => library.setDone(schedule.calendar, !done, a.date),
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: done ? paper.accent : Colors.transparent,
                            border: Border.all(color: done ? paper.accent : paper.muted.withValues(alpha: 0.5), width: 2),
                          ),
                          child: done ? Icon(Icons.check_rounded, color: paper.accentContrast, size: 22) : null,
                        ),
                      ),
                    )
                  else
                    const SizedBox(width: 40),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Editor ──────────────────────────────────────────────────────────────────

class ScheduleEditorPage extends StatefulWidget {
  const ScheduleEditorPage({super.key, this.id});

  /// The schedule to edit; none for a new one.
  final String? id;

  @override
  State<ScheduleEditorPage> createState() => _ScheduleEditorPageState();
}

class _ScheduleEditorPageState extends State<ScheduleEditorPage> {
  final _query = TextEditingController();
  final _name = TextEditingController();
  final _nameHe = TextEditingController();
  CatalogBook? _book;
  UnitKind _kind = UnitKind.section;
  List<(String, List<TocEntry>)>? _contents;
  List<ScheduleUnit> _all = const [];
  bool _loading = false;
  String _error = '';
  int _from = 0, _to = 0;
  bool _byDate = false;
  int _perDay = 1;
  DateTime _start = dateOnly(DateTime.now());
  DateTime? _finishBy;
  Set<int> _weekdays = {1, 2, 3, 4, 5, 6, 7};
  final Set<String> _daysOff = {};
  CatchUp _catchUp = CatchUp.fixed;
  LearningSchedule? _editing;

  @override
  void initState() {
    super.initState();
    final id = widget.id;
    if (id != null) {
      final s = context.read<ScheduleStore>().byId(id);
      if (s != null) {
        _editing = s;
        _name.text = s.name;
        _nameHe.text = s.nameHe;
        _kind = s.kind;
        _perDay = s.perDay;
        _byDate = s.finishBy != null;
        _finishBy = s.finishBy;
        _start = dateOnly(s.start);
        _weekdays = {...s.weekdays};
        _daysOff.addAll(s.daysOff);
        _catchUp = s.catchUp;
        final catalog = context.read<Session>().catalog;
        for (final b in catalog.books) {
          if (b.id == s.bookId) _book = b;
        }
        if (_book != null) WidgetsBinding.instance.addPostFrameCallback((_) => _loadContents(keep: s));
      }
    }
  }

  @override
  void dispose() {
    _query.dispose();
    _name.dispose();
    _nameHe.dispose();
    super.dispose();
  }

  Future<void> _choose(CatalogBook book) async {
    setState(() {
      _book = book;
      _kind = unitKindsFor(book.category).first;
      if (_name.text.isEmpty || _name.text == _book?.title) _name.text = book.title;
    });
    await _loadContents();
  }

  Future<void> _loadContents({LearningSchedule? keep}) async {
    final book = _book;
    if (book == null) return;
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final session = context.read<Session>();
      final tocs = await Future.wait(book.volumes.map((v) async => (v.sku, TocEntry.listFrom(jsonDecode(await session.contents(v.sku)) as List))));
      if (!mounted) return;
      setState(() {
        _contents = tocs;
        _rebuild(keep: keep);
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '$e';
        });
      }
    }
  }

  void _rebuild({LearningSchedule? keep}) {
    final contents = _contents;
    if (contents == null || _book == null) return;
    _all = buildUnits(contents, _kind, categoryId: _book!.category);
    _from = 0;
    _to = _all.isEmpty ? 0 : _all.length - 1;
    if (keep != null && keep.units.isNotEmpty) {
      int find(ScheduleUnit u) => _all.indexWhere((x) => x.sku == u.sku && x.label == u.label);
      final f = find(keep.units.first), t = find(keep.units.last);
      if (f >= 0) _from = f;
      if (t >= f && t >= 0) _to = t;
    }
  }

  LearningSchedule? _draft() {
    final book = _book;
    if (book == null || _all.isEmpty || _to < _from) return null;
    return LearningSchedule(
      id: _editing?.id ?? ScheduleStore.newId(),
      name: _name.text.trim().isEmpty ? book.title : _name.text.trim(),
      nameHe: _nameHe.text.trim(),
      bookId: book.id,
      bookTitle: book.title,
      category: book.category,
      kind: _kind,
      units: _all.sublist(_from, _to + 1),
      start: _start,
      perDay: _perDay,
      finishBy: _byDate ? (_finishBy ?? _start.add(const Duration(days: 30))) : null,
      weekdays: _weekdays,
      daysOff: {..._daysOff},
      catchUp: _catchUp,
      paused: _editing?.paused ?? false,
    );
  }

  String _unitName(int i) {
    final u = _all[i];
    final vols = _book?.volumes ?? const [];
    final vol = vols.length > 1 ? vols.firstWhere((v) => v.sku == u.sku, orElse: () => vols.first).label : '';
    return vol.isEmpty ? u.label : '$vol · ${u.label}';
  }

  Future<DateTime?> _pick(DateTime initial, {DateTime? first}) => showDatePicker(
        context: context,
        initialDate: initial,
        firstDate: first ?? DateTime(2020),
        lastDate: DateTime(2060),
      );

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final phone = MediaQuery.sizeOf(context).width < 600;
    final draft = _draft();
    final preview = draft == null ? null : ScheduleEngine(draft, isDoneOn: (_) => false, today: _start);
    final finish = preview?.projectedFinish;

    Widget label(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(4, 22, 4, 8),
          child: Text(text.toUpperCase(), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: paper.muted)),
        );
    Widget group(List<Widget> children) => Material(
          color: paper.panel,
          borderRadius: BorderRadius.circular(14),
          child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)),
        );

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 48,
        leading: ChromeBackButton(onPressed: () => context.canPop() ? context.pop() : context.go('/')),
        title: Text(_editing == null ? context.t.newSchedule : context.t.editSchedule),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: EdgeInsets.fromLTRB(phone ? 14 : 24, 4, phone ? 14 : 24, 40),
            children: [
              label(context.t.book),
              if (_book == null) _bookSearch(context) else _chosenBook(context),
              if (_book != null) ...[
                if (_loading) const Padding(padding: EdgeInsets.all(24), child: Center(child: Busy())),
                if (_error.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(children: [
                      Expanded(child: Text(context.t.contentsUnavailable(_error), style: TextStyle(color: paper.muted))),
                      TextButton(onPressed: _loadContents, child: Text(context.t.retry)),
                    ]),
                  ),
                if (_contents != null && !_loading) ...[
                  label(context.t.stepBy),
                  _Segments<UnitKind>(
                    value: _kind,
                    options: {for (final k in unitKindsFor(_book!.category)) k: context.t.unitOne(k)},
                    onChanged: (k) => setState(() {
                      _kind = k;
                      _rebuild();
                    }),
                  ),
                  label(context.t.rangeLabel(_all.isEmpty ? 0 : _to - _from + 1, _all.length, _kind)),
                  if (_all.isEmpty)
                    Text(_contents!.every((c) => c.$2.isEmpty) ? context.t.noContentsYet : context.t.noUnits(_kind), style: TextStyle(color: paper.muted))
                  else
                    group([
                      _UnitPicker(title: context.t.from, names: [for (var i = 0; i < _all.length; i++) _unitName(i)], value: _from, onChanged: (i) => setState(() {
                            _from = i;
                            if (_to < _from) _to = _from;
                          })),
                      const SizedBox(height: 10),
                      _UnitPicker(title: context.t.to, names: [for (var i = 0; i < _all.length; i++) _unitName(i)], value: _to, onChanged: (i) => setState(() {
                            _to = i;
                            if (_from > _to) _from = _to;
                          })),
                    ]),
                  label(context.t.pace),
                  _Segments<bool>(value: _byDate, options: {false: context.t.soMuchADay, true: context.t.finishByDate}, onChanged: (v) => setState(() => _byDate = v)),
                  const SizedBox(height: 10),
                  group([
                    if (!_byDate)
                      Row(children: [
                        Expanded(child: Text(context.t.unitsADay(_kind), style: const TextStyle(fontSize: 15.5))),
                        IconButton.outlined(tooltip: context.t.fewer, onPressed: _perDay > 1 ? () => setState(() => _perDay--) : null, icon: const Icon(Icons.remove)),
                        SizedBox(width: 48, child: Text('$_perDay', textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800))),
                        IconButton.outlined(tooltip: context.t.more, onPressed: () => setState(() => _perDay++), icon: const Icon(Icons.add)),
                      ])
                    else
                      _DateRow(
                        title: context.t.finishBy,
                        value: _finishBy ?? _start.add(const Duration(days: 30)),
                        onTap: () async {
                          final d = await _pick(_finishBy ?? _start.add(const Duration(days: 30)), first: _start);
                          if (d != null) setState(() => _finishBy = dateOnly(d));
                        },
                      ),
                  ]),
                  label(context.t.days),
                  group([
                    _DateRow(
                      title: context.t.start,
                      value: _start,
                      onTap: () async {
                        final d = await _pick(_start);
                        if (d != null) setState(() => _start = dateOnly(d));
                      },
                    ),
                    const SizedBox(height: 12),
                    Text(context.t.learnOn, style: TextStyle(color: paper.muted, fontSize: 13)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final wd in const [7, 1, 2, 3, 4, 5, 6])
                          FilterChip(
                            label: Text(context.t.weekdayShort(wd)),
                            selected: _weekdays.contains(wd),
                            onSelected: (on) => setState(() {
                              if (on) {
                                _weekdays.add(wd);
                              } else if (_weekdays.length > 1) {
                                _weekdays.remove(wd);
                              }
                            }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(children: [
                      Expanded(child: Text(context.t.daysOff, style: TextStyle(color: paper.muted, fontSize: 13))),
                      TextButton.icon(
                        onPressed: () async {
                          final d = await _pick(_start, first: _start);
                          if (d != null) setState(() => _daysOff.add(dayKey(d)));
                        },
                        icon: const Icon(Icons.add, size: 18),
                        label: Text(context.t.addDayOff),
                      ),
                    ]),
                    if (_daysOff.isNotEmpty)
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final k in (_daysOff.toList()..sort()))
                            InputChip(label: Text(context.t.shortDate(DateTime.parse(k))), onDeleted: () => setState(() => _daysOff.remove(k))),
                        ],
                      ),
                  ]),
                  label(context.t.ifMissed),
                  _Segments<CatchUp>(
                    value: _catchUp,
                    options: {CatchUp.fixed: context.t.keepDates, CatchUp.pushForward: context.t.pushForward},
                    onChanged: (v) => setState(() => _catchUp = v),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
                    child: Text(
                      _catchUp == CatchUp.fixed ? context.t.keepDatesHelp : context.t.pushForwardHelp,
                      style: TextStyle(color: paper.muted, fontSize: 12.5),
                    ),
                  ),
                  label(context.t.name),
                  group([
                    TextField(controller: _name, decoration: InputDecoration(labelText: context.t.name), onChanged: (_) => setState(() {})),
                    TextField(
                      controller: _nameHe,
                      textDirection: TextDirection.rtl,
                      style: const TextStyle(fontFamily: hebrewSerif, fontSize: 18),
                      decoration: InputDecoration(labelText: context.t.hebrewNameOptional),
                    ),
                  ]),
                  const SizedBox(height: 22),
                  if (draft != null && preview != null)
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(color: _ink, borderRadius: BorderRadius.circular(14), border: Eink.enabled ? Border.all(width: 2) : null),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${context.t.unitCount(_kind, draft.units.length)} · ${context.t.perDay(preview.pace)}',
                            style: TextStyle(color: _cream, fontSize: 18, fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            finish == null ? context.t.noLearningDays : context.t.planSpan(context.t.longDate(_start), context.t.longDate(finish), preview.learningDaysBetween(_start, finish.add(const Duration(days: 1)))),
                            style: TextStyle(color: faded(_cream, 0.8), fontSize: 13.5),
                          ),
                          if (preview.assignmentFor(_start) case final a?) ...[
                            const SizedBox(height: 4),
                            Text(context.t.firstPortion(a.label), style: TextStyle(color: _gold, fontSize: 13.5, fontWeight: FontWeight.w600)),
                          ],
                        ],
                      ),
                    ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      if (_editing != null)
                        TextButton.icon(
                          onPressed: () {
                            context.read<ScheduleStore>().delete(_editing!.id);
                            context.go('/');
                          },
                          icon: const Icon(Icons.delete_outline),
                          label: Text(context.t.delete),
                        ),
                      const Spacer(),
                      FilledButton.icon(
                        onPressed: draft == null
                            ? null
                            : () {
                                context.read<ScheduleStore>().save(draft);
                                if (_editing == null) {
                                  context.pushReplacement('/schedules/${draft.id}');
                                } else {
                                  context.canPop() ? context.pop() : context.go('/schedules/${draft.id}');
                                }
                              },
                        icon: const Icon(Icons.check),
                        label: Text(_editing == null ? context.t.createSchedule : context.t.save),
                      ),
                    ],
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _bookSearch(BuildContext context) {
    final paper = Paper.of(context);
    final catalog = context.read<Session>().catalog;
    final q = _query.text.trim().toLowerCase();
    bool fuzzy(String title) {
      final t = title.toLowerCase();
      if (t.contains(q)) return true;
      var i = 0;
      for (final c in q.runes) {
        i = t.indexOf(String.fromCharCode(c), i);
        if (i < 0) return false;
        i++;
      }
      return true;
    }

    final matches = q.isEmpty ? const <CatalogBook>[] : catalog.books.where((b) => fuzzy(b.title)).take(40).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _query,
          autofocus: true,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: context.t.whichBookHint,
            prefixIcon: const Icon(Icons.search),
            filled: true,
            fillColor: paper.panel,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide(color: paper.border)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide(color: paper.border)),
          ),
        ),
        const SizedBox(height: 8),
        for (final b in matches)
          Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => _choose(b),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 52),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  child: Row(
                    children: [
                      Container(width: 6, height: 34, decoration: BoxDecoration(color: clothFor(b.category, b.id), borderRadius: BorderRadius.circular(2))),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(displayTitle(context, b.title), style: const TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontWeight: FontWeight.w700, fontSize: 16)),
                            Text(
                              [if (categoryById(b.category) case final c?) context.t.shelfTitle(c), '\u2068${context.t.language(b.lang)}\u2069', context.t.volumes(b.volumes.length)].where((x) => x.isNotEmpty).join(' · '),
                              style: TextStyle(color: paper.muted, fontSize: 12.5),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _chosenBook(BuildContext context) {
    final paper = Paper.of(context);
    final b = _book!;
    return Material(
      color: paper.panel,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 7, color: clothFor(b.category, b.id)),
            Expanded(
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 6, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(displayTitle(context, b.title), style: const TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontWeight: FontWeight.w800, fontSize: 19)),
                    Text(
                      [if (categoryById(b.category) case final c?) context.t.shelfTitle(c), '\u2068${context.t.language(b.lang)}\u2069', context.t.volumes(b.volumes.length)].where((x) => x.isNotEmpty).join(' · '),
                      style: TextStyle(color: paper.muted, fontSize: 13),
                    ),
                  ],
                ),
              ),
            ),
            if (_editing == null)
              Center(
                child: TextButton(
                  onPressed: () => setState(() {
                    _book = null;
                    _contents = null;
                    _all = const [];
                  }),
                  child: Text(context.t.change),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _UnitPicker extends StatelessWidget {
  const _UnitPicker({required this.title, required this.names, required this.value, required this.onChanged});
  final String title;
  final List<String> names;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(width: 56, child: Text(title, style: const TextStyle(fontSize: 15.5))),
        Expanded(
          child: DropdownButton<int>(
            isExpanded: true,
            value: value.clamp(0, names.length - 1),
            menuMaxHeight: 420,
            items: [for (var i = 0; i < names.length; i++) DropdownMenuItem(value: i, child: Text(names[i], overflow: TextOverflow.ellipsis))],
            onChanged: (v) => v == null ? null : onChanged(v),
          ),
        ),
      ],
    );
  }
}

class _DateRow extends StatelessWidget {
  const _DateRow({required this.title, required this.value, required this.onTap});
  final String title;
  final DateTime value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          children: [
            Expanded(child: Text(title, style: const TextStyle(fontSize: 15.5))),
            Text(context.t.longDate(value), style: TextStyle(fontWeight: FontWeight.w700, color: paper.fg)),
            const SizedBox(width: 6),
            Icon(Icons.calendar_today_outlined, size: 18, color: paper.muted),
          ],
        ),
      ),
    );
  }
}

/// A segmented track whose labels shrink rather than overflow on a phone.
class _Segments<T> extends StatelessWidget {
  const _Segments({required this.value, required this.options, required this.onChanged});
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: paper.panelStrong, borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          for (final e in options.entries)
            Expanded(
              child: Semantics(
                button: true,
                selected: e.key == value,
                child: Material(
                  color: e.key == value ? paper.fg : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(9),
                    onTap: () => onChanged(e.key),
                    child: SizedBox(
                      height: 42,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              e.value,
                              style: TextStyle(fontSize: 14, fontWeight: e.key == value ? FontWeight.w700 : FontWeight.w500, color: e.key == value ? paper.bg : paper.fg),
                            ),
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
  }
}
