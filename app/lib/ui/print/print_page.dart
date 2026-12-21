import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/catalog.dart';
import '../../core/print_plan.dart';
import '../../core/save_file.dart';
import '../../core/schedules.dart';
import '../../core/seder.dart';
import '../../core/toc.dart' show sectionLabel;
import '../../eink/eink_theme.dart';
import '../../eink/progress.dart';
import '../../l10n/strings.dart';
import '../../state/library.dart';
import '../../state/ownership.dart';
import '../../state/schedules.dart';
import '../../state/session.dart';
import '../../state/settings.dart';
import '../learning.dart' show findReading;
import '../theme.dart';
import '../widgets/bookshelf.dart' show displayReference;
import '../widgets/popover.dart' show rectOf;
import 'print_jobs.dart';
import 'sheets.dart';

/// Printing the learning for days with no device: the coming Shabbos or
/// Yom Tov's text, or a year of a schedule as a bookmark or a mini book.
class PrintPage extends StatefulWidget {
  const PrintPage({super.key});

  @override
  State<PrintPage> createState() => _PrintPageState();
}

/// One thing learned on one of the coming rest days.
class _RestItem {
  _RestItem({required this.key, required this.day, required this.label, required this.reference, required this.entry});
  final String key;
  final DateTime day;
  final String label, reference;
  final SederEntry entry;
}

/// A schedule that can be printed for a year: a programme or the reader's
/// own.
class _Plan {
  _Plan({required this.key, required this.title, required this.readingOn});
  final String key, title;
  final String? Function(DateTime day) readingOn;
}

class _PrintPageState extends State<PrintPage> {
  bool _schedule = false;
  bool _notes = false;
  bool _bookmark = true;
  final _off = <String>{};
  String? _plan;
  (int, int)? _progress;
  Printout? _result;
  final _skipped = <String>[];

  @override
  void dispose() {
    _result?.dispose();
    super.dispose();
  }

  void _clear() {
    _result?.dispose();
    _result = null;
    _skipped.clear();
  }

  List<_RestItem> _restItems(BuildContext context) {
    final session = context.read<Session>();
    final settings = context.watch<Settings>();
    final library = context.watch<LibraryState>();
    final schedules = context.watch<ScheduleStore>().active;
    final table = session.learning;
    final today = DateTime.now();
    final t = context.t;
    return [
      for (final day in nextRestDays(today, table.hebrewDate))
        for (final entry in sederFor(table: table, followed: settings.followed, schedules: schedules, isDone: library.isDone, day: day, today: today))
          switch (entry) {
            ProgrammeEntry(:final reading) => _RestItem(
                key: '${day.toIso8601String()}|${reading.calendar}',
                day: day,
                label: t.program(reading.calendar, reading.label),
                reference: displayReference(context, reading.reference),
                entry: entry,
              ),
            ScheduleEntry(:final schedule, :final assignment) => _RestItem(
                key: '${day.toIso8601String()}|${schedule.calendar}',
                day: day,
                label: schedule.displayName,
                reference: assignment.label,
                entry: entry,
              ),
          },
    ];
  }

  List<_Plan> _plans(BuildContext context) {
    final session = context.read<Session>();
    final settings = context.read<Settings>();
    final library = context.read<LibraryState>();
    final table = session.learning;
    final t = context.t;
    final plans = <_Plan>[];
    for (final c in categories) {
      for (final program in c.yomi) {
        if (!settings.followed.contains(program.type)) continue;
        plans.add(_Plan(
          key: program.type,
          title: t.program(program.type, program.label),
          readingOn: (day) {
            final r = table.readingsFor(c, day).where((r) => r.calendar == program.type).firstOrNull;
            return r == null ? null : displayReference(context, r.reference);
          },
        ));
      }
    }
    for (final s in context.read<ScheduleStore>().active) {
      final engine = ScheduleEngine(s, isDoneOn: (d) => library.isDone(s.calendar, d), today: DateTime.now());
      plans.add(_Plan(key: s.calendar, title: s.displayName, readingOn: (day) => engine.assignmentFor(day)?.label));
    }
    // Followed order first, as on Today.
    plans.sort((a, b) {
      final i = settings.followed.indexOf(a.key), j = settings.followed.indexOf(b.key);
      return (i < 0 ? 1 << 20 : i).compareTo(j < 0 ? 1 << 20 : j);
    });
    return plans;
  }

  /// The text of [item]: the sections it covers, in the edition the reader
  /// would open, rendered as its shelf is read. Null when it cannot be had.
  Future<PrintReading?> _readingFor(BuildContext context, _RestItem item) async {
    final settings = context.read<Settings>();
    final ownership = context.read<Ownership?>();
    final t = context.t;
    final dayName = t.weekday(item.day.weekday);
    final heading = '$dayName · ${item.label} · ${item.reference}';
    final List<(String sku, List<PrintSection> sections)> parts;
    final Category? category;
    switch (item.entry) {
      case ProgrammeEntry(category: final c, :final reading):
        category = c;
        final found = await findReading(context, c, reading);
        final volume = found.volume;
        if (volume == null || found.entries.isEmpty) return null;
        parts = [
          (volume.sku, [for (final e in found.entries) PrintSection(file: e.filename, title: sectionLabel(e))]),
        ];
      case ScheduleEntry(:final schedule, :final assignment):
        category = categoryById(schedule.category);
        parts = [
          for (final u in assignment.units) (u.sku, [for (final f in u.files) PrintSection(file: f, title: u.label)]),
        ];
    }
    // A volume whose subscription has ended is closed to print as it is to
    // reading; only the text itself is printed (not a PDF page or a picture
    // section).
    final sections = <PrintSection>[
      for (final (sku, list) in parts)
        if (ownership?.readable(sku) ?? true)
          for (final s in list)
            if (s.file.toLowerCase().endsWith('.xml')) s,
    ];
    if (sections.isEmpty) return null;
    final mode = settings.viewModeFor(category);
    return PrintReading(
      heading: heading,
      sections: sections,
      options: settings.renderOptions(mode, inlineNotesShelf: category?.inlineNotes ?? false),
      hebrewView: mode == ViewMode.hebrew || mode == ViewMode.learn,
    );
  }

  Future<void> _makeRest(List<_RestItem> items) async {
    final t = context.t;
    final chosen = items.where((i) => !_off.contains(i.key)).toList();
    if (chosen.isEmpty) return;
    setState(() {
      _clear();
      _progress = (0, chosen.length);
    });
    try {
      final readings = <PrintReading>[];
      for (final item in chosen) {
        final r = await _readingFor(context, item);
        if (!mounted) return;
        if (r == null) {
          _skipped.add('${item.label} · ${item.reference}');
        } else {
          readings.add(r);
        }
      }
      if (readings.isEmpty) {
        setState(() => _progress = null);
        return;
      }
      final stage = offscreenFor(context);
      final out = await printReadings(
        context,
        stage,
        readings,
        footnotes: _notes,
        progress: (done, total) {
          if (mounted) setState(() => _progress = (done, total));
        },
        skipped: (file, _) => _skipped.add(file),
      );
      if (!mounted) return out.dispose();
      setState(() {
        _result = out;
        _progress = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _progress = null);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t.printFailed(e))), snackBarAnimationStyle: einkSnack);
    }
  }

  Future<void> _makeSchedule(_Plan plan) async {
    final t = context.t;
    final table = context.read<Session>().learning;
    final rows = scheduleRows(from: DateTime.now(), days: 365, readingOn: plan.readingOn, hebrewDate: table.hebrewDate);
    final sheets = scheduleSheets(ScheduleSheetInfo(title: plan.title, hebrewDate: table.hebrewDate), rows, bookmark: _bookmark);
    setState(() {
      _clear();
      _progress = (0, sheets.length);
    });
    try {
      final out = await printSheets(offscreenFor(context), sheets, progress: (done, total) {
        if (mounted) setState(() => _progress = (done, total));
      });
      if (!mounted) return out.dispose();
      setState(() {
        _result = out;
        _progress = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _progress = null);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t.printFailed(e))), snackBarAnimationStyle: einkSnack);
    }
  }

  Future<void> _save(String name, Rect? origin) async {
    final result = _result;
    if (result == null) return;
    final t = context.t;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final out = await saveFile(name, 'application/pdf', result.pdf, origin: origin);
      final message = switch (out.kind) {
        SaveKind.saved => t.printSaved(out.path ?? ''),
        SaveKind.downloaded => t.printDownloaded,
        SaveKind.shared || SaveKind.dismissed => null,
      };
      if (message != null) messenger.showSnackBar(SnackBar(content: Text(message)), snackBarAnimationStyle: einkSnack);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(t.printFailed(e))), snackBarAnimationStyle: einkSnack);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final paper = Paper.of(context);
    final busy = _progress != null;
    final rest = _restItems(context);
    final plans = _plans(context);
    final plan = plans.where((p) => p.key == _plan).firstOrNull ?? plans.firstOrNull;
    final days = {for (final i in rest) i.day}.toList();

    final controls = <Widget>[
      SegmentedButton<bool>(
        segments: [
          ButtonSegment(value: false, icon: const Icon(Icons.menu_book_outlined), label: Text(t.printRestDays)),
          ButtonSegment(value: true, icon: const Icon(Icons.calendar_month_outlined), label: Text(t.printSchedule)),
        ],
        selected: {_schedule},
        onSelectionChanged: busy ? null : (v) => setState(() {
          _schedule = v.first;
          _clear();
        }),
      ),
      const SizedBox(height: 16),
      Text(_schedule ? t.printScheduleIntro : t.printRestDaysIntro, style: TextStyle(color: paper.muted)),
      const SizedBox(height: 12),
      if (!_schedule) ...[
        if (rest.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text(t.printNothing, style: TextStyle(color: paper.muted))),
        for (final day in days) ...[
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 2),
            child: Text(
              '${t.weekday(day.weekday)} · ${day.day} ${t.month(day.month)}',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          for (final item in rest.where((i) => i.day == day))
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: !_off.contains(item.key),
              onChanged: busy
                  ? null
                  : (v) => setState(() {
                        v == true ? _off.remove(item.key) : _off.add(item.key);
                        _clear();
                      }),
              title: Text(item.label),
              subtitle: Text(item.reference),
            ),
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(t.printNotes),
          value: _notes,
          onChanged: busy ? null : (v) => setState(() {
            _notes = v;
            _clear();
          }),
        ),
      ] else ...[
        if (plans.isEmpty)
          Text(t.printNothing, style: TextStyle(color: paper.muted))
        else ...[
          DropdownButton<String>(
            isExpanded: true,
            value: plan?.key,
            items: [for (final p in plans) DropdownMenuItem(value: p.key, child: Text(p.title))],
            onChanged: busy ? null : (k) => setState(() {
              _plan = k;
              _clear();
            }),
          ),
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: true, label: Text(t.printBookmark)),
              ButtonSegment(value: false, label: Text(t.printMiniBook)),
            ],
            selected: {_bookmark},
            onSelectionChanged: busy ? null : (v) => setState(() {
              _bookmark = v.first;
              _clear();
            }),
          ),
          const SizedBox(height: 8),
          Text('${t.printYearFrom('${DateTime.now().day} ${t.month(DateTime.now().month)} ${DateTime.now().year}')} · ${t.printCut}', style: TextStyle(color: paper.muted, fontSize: 13)),
        ],
      ],
      const SizedBox(height: 16),
      Row(
        children: [
          FilledButton.icon(
            onPressed: busy || (_schedule ? plan == null : rest.every((i) => _off.contains(i.key)))
                ? null
                : () => _schedule ? _makeSchedule(plan!) : _makeRest(rest),
            icon: const Icon(Icons.picture_as_pdf_outlined),
            label: Text(t.printMake),
          ),
          const SizedBox(width: 16),
          if (_progress case (final done, final total)) ...[
            const SizedBox(width: 18, height: 18, child: Busy(strokeWidth: 2)),
            const SizedBox(width: 10),
            Flexible(child: Text(t.printWorking(done, total), style: TextStyle(color: paper.muted))),
          ],
        ],
      ),
      for (final s in _skipped) Padding(padding: const EdgeInsets.only(top: 6), child: Text(t.printSkipped(s), style: TextStyle(color: paper.muted, fontSize: 12.5))),
      if (_result case final result?) ...[
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(child: Text(t.printPages(result.pages), style: Theme.of(context).textTheme.titleMedium)),
            Builder(
              builder: (b) => FilledButton.tonalIcon(
                onPressed: () {
                  final name = _schedule ? 'OpenScroll ${plan?.title ?? ''}.pdf' : 'OpenScroll ${t.printRestDays}.pdf';
                  _save(name.replaceAll(RegExp(r'[\\/:*?"<>|&]'), ' ').replaceAll(RegExp(r'\s+'), ' '), rectOf(b));
                },
                icon: const Icon(Icons.save_alt),
                label: Text(t.printSave),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final image in result.thumbnails)
              DecoratedBox(
                decoration: BoxDecoration(border: Border.all(color: paper.border), boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 6, offset: Offset(0, 2))]),
                child: RawImage(image: image, width: 150, height: 150 * image.height / image.width, fit: BoxFit.fill),
              ),
          ],
        ),
      ],
    ];

    return Scaffold(
      appBar: AppBar(title: Text(t.printTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: controls),
            ),
          ),
        ],
      ),
    );
  }
}
