import 'dart:math' as math;

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/catalog.dart';
import '../core/quota.dart';
import '../eink/eink_theme.dart';
import '../eink/progress.dart';
import '../core/storage.dart';
import '../state/downloads.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../state/updates.dart';
import 'theme.dart';
import 'widgets/bookshelf.dart';
import 'widgets/common.dart';
import 'widgets/download_all.dart';
import '../l10n/strings.dart';

/// A reading limit as the settings name it: "No limit", "500 MB", "1 GB".
String readingLimitLabel(BuildContext context, int mb) =>
    mb == 0 ? context.t.noLimit : (mb >= 1024 ? '${mb ~/ 1024} GB' : '$mb MB');

/// The line under "Keep pages I read": what keeping means as set now.
String keepReadingLine(BuildContext context, Settings settings) {
  if (!settings.keepReading) return context.t.keepOff;
  final mb = settings.readingLimitMb;
  return context.t.keepLimit(mb == 0 ? null : readingLimitLabel(context, mb));
}

enum _Filter { all, downloaded, reading }

/// A book on the Offline shelves, with what of each volume is here.
class _Stored {
  _Stored(this.book, this.volumes) : gauge = SpineGauge.of(volumes);
  final CatalogBook book;
  final List<VolumePresence> volumes;
  final SpineGauge gauge;
}

/// The Offline library: what is on this device, as shelves like the
/// library's, each spine gauged by how much of the book is here.
///
/// Built entirely from the store's presence index, so drawing it reads no
/// files; it redraws when the store says something changed (via
/// [Downloads], which forwards the store's notices).
class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  _Filter _filter = _Filter.all;
  String? _picked;
  final _detailKey = GlobalKey();
  late final Future<int?> _quota = storageQuota();

  /// Wide enough for the side panel beside the shelves (past the shell's
  /// rail, which appears at 840).
  static const _sideBreakpoint = 1100.0;

  List<_Stored> _books(Session session) {
    final store = session.store;
    final skus = store.storedSkus.toSet();
    return [
      for (final b in session.catalog.books)
        if (b.volumes.any((v) => skus.contains(v.sku))) _Stored(b, [for (final v in b.volumes) store.presence(v.sku)]),
    ];
  }

  bool _passes(_Stored s) => switch (_filter) {
        _Filter.all => true,
        _Filter.downloaded => s.gauge.downloaded > 0,
        _Filter.reading => s.gauge.kept > 0,
      };

  void _pick(String id, bool side) {
    setState(() => _picked = id);
    if (side) return;
    // On a phone the details are below the shelves: bring them into view.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _detailKey.currentContext;
      if (c != null) {
        Scrollable.ensureVisible(c,
            duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    final downloads = context.watch<Downloads>();
    final settings = context.watch<Settings>();
    final paper = Paper.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final side = width >= _sideBreakpoint;
    final phone = width < 600;
    final jobs = downloads.jobs;

    final all = _books(session);
    final shown = all.where(_passes).toList();
    final selected = shown.where((s) => s.book.id == _picked).firstOrNull ?? shown.firstOrNull;

    final heading = Text(context.t.offline, style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700));
    final intro = Text(context.t.offlineIntro, style: TextStyle(color: paper.muted, fontSize: phone ? 14 : 15, height: 1.45));
    final chips = Semantics(
      container: true,
      label: context.t.showFilter,
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (f, label) in [
            (_Filter.all, context.t.filterAll),
            (_Filter.downloaded, context.t.filterDownloaded),
            (_Filter.reading, context.t.filterFromReading),
          ])
            ChoiceChip(
              label: Text(label),
              selected: _filter == f,
              showCheckmark: false,
              selectedColor: paper.accent,
              labelStyle: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5, color: _filter == f ? paper.accentContrast : paper.fg),
              onSelected: (_) => setState(() => _filter = f),
            ),
        ],
      ),
    );

    final spineHeight = side ? 168.0 : 156.0;
    final main = <Widget>[
      Padding(
        padding: EdgeInsets.only(top: phone ? 4 : 12),
        child: side
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading, const SizedBox(height: 4), intro])),
                  const SizedBox(width: 24),
                  if (all.isNotEmpty) chips,
                ],
              )
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading, const SizedBox(height: 4), intro]),
      ),
      if (all.isNotEmpty) ...[
        const SizedBox(height: 18),
        FutureBuilder<int?>(
          future: _quota,
          builder: (context, snap) => _StorageCard(totals: session.store.totals(), quota: snap.data, wide: side, settings: settings),
        ),
      ],
      // Nullable: a page test's provider tree may have no update checker.
      if (context.watch<Updates?>() case final updates? when session.store.downloadedSkus.isNotEmpty) ...[
        const SizedBox(height: 12),
        _UpdatesBar(updates: updates),
      ],
      if (all.isNotEmpty) ...[
        const SizedBox(height: 12),
        Align(alignment: AlignmentDirectional.centerStart, child: DownloadAllButton.everything(books: session.catalog.licensed)),
      ],
      if (jobs.isNotEmpty || downloads.checking != null) ...[
        SectionHeading(
          context.t.queue,
          trailing: downloads.unfinished > 1 || downloads.checking != null
              ? TextButton.icon(onPressed: downloads.cancelAll, icon: const Icon(Icons.stop_circle_outlined, size: 18), label: Text(context.t.stopAll))
              : null,
        ),
        ..._queue(context, downloads),
      ],
      if (all.isEmpty && jobs.isEmpty && downloads.checking == null)
        EmptyState(
          icon: Icons.download_for_offline_outlined,
          title: context.t.nothingDownloaded,
          message: context.t.nothingDownloadedMessage,
          action: Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.tonal(onPressed: () => context.go('/library'), child: Text(context.t.browseLibrary)),
              DownloadAllButton.everything(books: session.catalog.licensed),
            ],
          ),
        ),
      if (all.isNotEmpty && !side) ...[const SizedBox(height: 18), chips],
      for (final (category, books) in _shelves(shown))
        Padding(
          padding: const EdgeInsets.only(top: 18),
          child: ShelfRow(
            category: category,
            books: [for (final s in books) s.book],
            total: books.length,
            summary: context.t.shelfComplete(books.where((s) => s.gauge.complete).length, books.length),
            // Headroom for the selected spine, which lifts 8px with a ring.
            spineHeight: spineHeight + 12,
            spineBuilder: (context, book) {
              final s = books.firstWhere((s) => s.book.id == book.id);
              return BookSpine(
                book: book,
                height: spineHeight,
                gauge: s.gauge,
                selected: s == selected,
                onTap: () => _pick(book.id, side),
              );
            },
          ),
        ),
      if (selected != null && !side) ...[
        const SizedBox(height: 18),
        _BookDetail(key: _detailKey, stored: selected, wide: false),
      ],
      if (all.isNotEmpty)
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Padding(
            padding: const EdgeInsets.only(top: 18),
            child: TextButton(
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: Text(context.t.removeEverything),
                    content: Text(context.t.removeEverythingMessage),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(context, false), child: Text(context.t.cancel)),
                      FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(context.t.removeAll)),
                    ],
                  ),
                  animationStyle: einkNoAnimation,
                );
                if (ok == true) await downloads.clearAll();
              },
              child: Text(context.t.removeAll),
            ),
          ),
        ),
    ];

    if (!side) {
      return SafeArea(
        bottom: false,
        child: PageBody(slivers: [SliverList(delegate: SliverChildListDelegate(main))]),
      );
    }
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 48),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: ListView(padding: const EdgeInsets.only(bottom: 32), children: main)),
            const SizedBox(width: 40),
            SizedBox(
              width: 360,
              child: selected == null
                  ? const SizedBox.shrink()
                  : SingleChildScrollView(
                      padding: const EdgeInsets.only(top: 12, bottom: 32),
                      child: _BookDetail(stored: selected, wide: true),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  /// The queue: what is under way and what ended, each on its card, and of a
  /// long wait only its length — a whole library is hundreds of books.
  List<Widget> _queue(BuildContext context, Downloads downloads) {
    final t = context.t;
    final muted = TextStyle(color: Paper.of(context).muted, fontSize: 13);
    final waiting = downloads.jobs.where((j) => j.running && !j.cancelled && !j.active).toList();
    final hidden = waiting.length > 3 ? waiting.skip(2).toSet() : const <DownloadJob>{};
    final check = downloads.checking;
    return [
      if (downloads.waitingForConnection || check != null || downloads.unfinished > 1)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            [
              if (downloads.waitingForConnection) t.waitingForConnection,
              if (check != null) t.downloadCheckingCount(check.asked, check.total),
              if (downloads.unfinished > 1) t.booksToGo(downloads.unfinished),
            ].join('  ·  '),
            style: muted,
          ),
        ),
      for (final job in downloads.jobs)
        if (!hidden.contains(job)) Padding(key: ValueKey(job.id), padding: const EdgeInsets.only(bottom: 8), child: _JobCard(job: job)),
      if (hidden.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(t.moreWaiting(hidden.length), style: muted)),
    ];
  }

  /// The shown books by shelf, in the library's shelf order.
  List<(Category, List<_Stored>)> _shelves(List<_Stored> books) => [
        for (final c in categories)
          if (books.where((s) => s.book.category == c.id).toList() case final on when on.isNotEmpty) (c, on),
      ];
}

/// How much is on the device, against what the platform allows when it says.
class _StorageCard extends StatelessWidget {
  const _StorageCard({required this.totals, required this.quota, required this.wide, required this.settings});
  final StorageTotals totals;
  final int? quota;
  final bool wide;
  final Settings settings;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    // Against the quota when known; otherwise the bar is the split itself.
    final whole = math.max(1, quota ?? totals.total).toDouble();
    final summary = [
      Text(context.t.storageOnDevice(formatBytes(totals.total)), style: TextStyle(fontSize: wide ? 18 : 17, fontWeight: FontWeight.w700)),
      if (quota != null) Text(context.t.storageAllowed(formatBytes(quota!)), style: TextStyle(fontSize: 12.5, color: paper.muted)),
    ];
    Widget legendItem(bool striped, String text) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 12,
              height: 12,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: CustomPaint(
                  painter: _BarPainter(downloaded: striped ? 0 : 1, kept: striped ? 1 : 0, solid: paper.accent2, track: Colors.transparent, rtl: false),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(text, style: const TextStyle(fontSize: 12.5)),
          ],
        );
    final bar = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StoredBar(downloaded: totals.downloaded / whole, kept: totals.kept / whole, height: 10),
        const SizedBox(height: 8),
        Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [
            legendItem(false, context.t.legendDownloaded(formatBytes(totals.downloaded))),
            legendItem(true, context.t.legendKept(formatBytes(totals.kept))),
          ],
        ),
      ],
    );
    final decoration = BoxDecoration(color: paper.panel, borderRadius: BorderRadius.circular(14), border: Border.all(color: paper.border));
    if (!wide) {
      return Container(
        decoration: decoration,
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.end, spacing: 8, children: summary),
            const SizedBox(height: 10),
            bar,
          ],
        ),
      );
    }
    return Container(
      decoration: decoration,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Row(
        children: [
          Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: summary),
          const SizedBox(width: 24),
          Expanded(child: bar),
          const SizedBox(width: 24),
          _KeepToggle(settings: settings),
        ],
      ),
    );
  }
}

/// "Keep pages I read", with its limit a tap away.
class _KeepToggle extends StatelessWidget {
  const _KeepToggle({required this.settings});
  final Settings settings;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final line = keepReadingLine(context, settings);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Checkbox(value: settings.keepReading, onChanged: (v) => settings.update((s) => s.keepReading = v ?? true)),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              onTap: () => settings.update((s) => s.keepReading = !s.keepReading),
              child: Text(context.t.keepPagesRead, style: const TextStyle(fontSize: 13.5)),
            ),
            if (settings.keepReading)
              PopupMenuButton<int>(
                tooltip: context.t.readingLimit,
                popUpAnimationStyle: einkNoAnimation,
                initialValue: settings.readingLimitMb,
                onSelected: (mb) => settings.update((s) => s.readingLimitMb = mb),
                itemBuilder: (context) => [
                  for (final mb in Settings.readingLimitChoices)
                    CheckedPopupMenuItem(value: mb, checked: mb == settings.readingLimitMb, child: Text(readingLimitLabel(context, mb))),
                ],
                child: Text(line, style: TextStyle(fontSize: 12, color: paper.muted, decoration: TextDecoration.underline, decorationColor: paper.border)),
              )
            else
              Text(line, style: TextStyle(fontSize: 12, color: paper.muted)),
          ],
        ),
      ],
    );
  }
}

/// A horizontal bar: solid for the downloaded share, striped for the share
/// kept from reading, the track for the rest. Fills from the reading start.
class StoredBar extends StatelessWidget {
  const StoredBar({super.key, required this.downloaded, required this.kept, this.height = 8});
  final double downloaded, kept, height;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return SizedBox(
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(height / 2),
        child: CustomPaint(
          painter: _BarPainter(
            downloaded: downloaded,
            kept: kept,
            solid: paper.accent2,
            track: paper.fg.withValues(alpha: Theme.of(context).brightness == Brightness.dark ? 0.10 : 0.09),
            rtl: Directionality.of(context) == TextDirection.rtl,
          ),
        ),
      ),
    );
  }
}

class _BarPainter extends CustomPainter {
  const _BarPainter({required this.downloaded, required this.kept, required this.solid, required this.track, required this.rtl});
  final double downloaded, kept;
  final Color solid, track;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    if (rtl) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    final w = size.width, h = size.height;
    canvas.drawRect(Offset.zero & size, Paint()..color = track);
    final dl = downloaded.clamp(0.0, 1.0);
    final d = w * dl;
    final k = w * kept.clamp(0.0, 1.0 - dl);
    canvas.drawRect(Rect.fromLTWH(0, 0, d, h), Paint()..color = solid);
    if (k <= 0) return;
    // Diagonal stripes, 3px of the colour and 3px of it faint.
    final area = Rect.fromLTWH(d, 0, k, h);
    canvas.save();
    canvas.clipRect(area);
    canvas.drawRect(area, Paint()..color = solid.withValues(alpha: 0.28));
    final stripe = Paint()..color = solid;
    for (var x = d - h; x < d + k; x += 6) {
      canvas.drawPath(
        Path()
          ..moveTo(x, h)
          ..lineTo(x + 3, h)
          ..lineTo(x + 3 + h, 0)
          ..lineTo(x + h, 0)
          ..close(),
        stripe,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.downloaded != downloaded || old.kept != kept || old.solid != solid || old.track != track || old.rtl != rtl;
}

/// The selected book: each volume's share on the device, and what can be
/// done about it.
class _BookDetail extends StatelessWidget {
  const _BookDetail({super.key, required this.stored, required this.wide});
  final _Stored stored;
  final bool wide;

  /// A kept share as a whole percent that never claims all or nothing.
  static int _percent(double f) => (f * 100).round().clamp(f > 0 ? 1 : 0, 99);

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final downloads = context.watch<Downloads>();
    final updates = context.watch<Updates?>();
    final book = stored.book;
    final updatable = [for (final v in book.volumes) if (updates?.of(v.sku) != null) v.sku];
    final title = displayTitle(context, book.title);
    final heb = context.t.rtl ? '' : tractateHebrew(book.title);
    final missing = [for (final v in stored.volumes) if (!v.downloaded) v.sku];
    final busy = book.volumes.any((v) => downloads.jobFor(v.sku) != null);
    final line = context.t.bookStored(book.volumes.length, stored.gauge.percent);
    final chip = Container(
      width: wide ? 12 : 10,
      height: wide ? 56 : 44,
      decoration: BoxDecoration(color: clothFor(book.category, book.id), borderRadius: BorderRadius.circular(2)),
    );

    Widget volume(CatalogVolume v, VolumePresence p) {
      final name = v.displayName.isEmpty ? title : v.displayName;
      final state = p.downloaded
          ? (updates?.of(v.sku) != null ? context.t.volUpdateAvailable : context.t.volDownloaded)
          : (p.any ? context.t.volKept(_percent(p.keptFraction)) : context.t.volMissing);
      // Stored bytes only: what a volume not yet here would take is unknown.
      final size = p.any ? formatBytes(p.bytes) : '';
      final muted = TextStyle(color: paper.muted, fontSize: wide ? 12.5 : 13);
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: Text(name, style: TextStyle(fontWeight: FontWeight.w600, fontSize: wide ? 13.5 : 13))),
                const SizedBox(width: 8),
                Text(wide ? size : [state, if (size.isNotEmpty) size].join(' · '), style: muted),
              ],
            ),
            const SizedBox(height: 5),
            StoredBar(downloaded: p.downloadedFraction, kept: p.keptFraction),
            if (wide) ...[const SizedBox(height: 6), Text(state, style: muted)],
          ],
        ),
      );
    }

    // Missing volumes first; then an update a check found; else checking
    // this book now, which fetches only what changed (core/updates.dart).
    final cta = FilledButton.icon(
      onPressed: busy
          ? null
          : missing.isNotEmpty
              ? () => downloads.enqueue(book.title, missing)
              : updatable.isNotEmpty
                  ? () => updates!.apply(updatable)
                  : () => downloads.enqueue(book.title, [for (final v in book.volumes) v.sku], refresh: true),
      icon: busy
          ? const SizedBox(width: 16, height: 16, child: Busy(strokeWidth: 2))
          : Icon(missing.isNotEmpty ? Icons.download_outlined : (updatable.isNotEmpty ? Icons.system_update_alt : Icons.refresh)),
      label: Text(missing.isNotEmpty
          ? context.t.downloadRest(missing.length)
          : (updatable.isNotEmpty ? context.t.update : context.t.checkForUpdates)),
      style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
    );
    final ghost = OutlinedButton.styleFrom(minimumSize: const Size(0, 44), foregroundColor: paper.fg, side: BorderSide(color: paper.border));
    final open = OutlinedButton(onPressed: () => context.push(book.path), style: ghost, child: Text(context.t.openBook));
    final remove = OutlinedButton(onPressed: busy ? null : () => _remove(context, downloads), style: ghost, child: Text(context.t.remove));

    return Semantics(
      container: true,
      label: title,
      child: Container(
        padding: EdgeInsets.all(wide ? 22 : 16),
        decoration: BoxDecoration(color: paper.panel, borderRadius: BorderRadius.circular(wide ? 18 : 16), border: Border.all(color: paper.border)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                chip,
                SizedBox(width: wide ? 14 : 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (wide) ...[
                        Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, fontFamily: serif, fontFamilyFallback: serifFallback)),
                        if (heb.isNotEmpty) Text(heb, textDirection: TextDirection.rtl, style: TextStyle(fontFamily: hebrewSerif, fontSize: 18, color: paper.muted)),
                      ] else ...[
                        Text.rich(TextSpan(children: [
                          TextSpan(text: title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, fontFamily: serif, fontFamilyFallback: serifFallback)),
                          if (heb.isNotEmpty) TextSpan(text: ' $heb', style: TextStyle(fontFamily: hebrewSerif, fontSize: 18, color: paper.muted)),
                        ])),
                        const SizedBox(height: 2),
                        Text(line, style: TextStyle(fontSize: 13, color: paper.muted)),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (wide) ...[
              const SizedBox(height: 14),
              Text(line, style: TextStyle(fontSize: 13.5, color: paper.muted)),
              const SizedBox(height: 14),
              Divider(height: 1, color: paper.border),
            ],
            for (var i = 0; i < book.volumes.length; i++) volume(book.volumes[i], stored.volumes[i]),
            const SizedBox(height: 16),
            if (wide) ...[
              cta,
              const SizedBox(height: 8),
              Row(children: [Expanded(child: open), const SizedBox(width: 8), Expanded(child: remove)]),
            ] else
              Wrap(spacing: 8, runSpacing: 8, children: [cta, open, remove]),
          ],
        ),
      ),
    );
  }

  Future<void> _remove(BuildContext context, Downloads downloads) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.t.removeBook(displayTitle(context, stored.book.title))),
        content: Text(context.t.removeBookMessage),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(context.t.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(context.t.remove)),
        ],
      ),
      animationStyle: einkNoAnimation,
    );
    if (ok != true) return;
    for (final v in stored.volumes) {
      if (v.any || v.downloaded) await downloads.delete(v.sku);
    }
  }
}

/// Updates for downloaded volumes: the banner when a check found some
/// (Update all, or close it), the check under way, or the button to check.
class _UpdatesBar extends StatelessWidget {
  const _UpdatesBar({required this.updates});
  final Updates updates;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final muted = TextStyle(color: paper.muted, fontSize: 13);
    final n = updates.count;
    if (updates.checking) {
      return Row(
        children: [
          const SizedBox(width: 16, height: 16, child: Busy(strokeWidth: 2)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              updates.toCheck > 0 ? '${context.t.checkingForUpdates} ${updates.checked}/${updates.toCheck}' : context.t.checkingForUpdates,
              style: muted,
            ),
          ),
        ],
      );
    }
    if (n > 0 && !updates.dismissed) {
      return Container(
        padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 4, 8),
        decoration: BoxDecoration(
          color: faded(paper.accent, 0.10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: faded(paper.accent, 0.35)),
        ),
        child: Row(
          children: [
            Icon(Icons.system_update_alt, size: 20, color: paper.accent),
            const SizedBox(width: 10),
            Expanded(child: Text(context.t.updatesAvailable(n), style: const TextStyle(fontWeight: FontWeight.w600))),
            FilledButton(onPressed: updates.applyAll, child: Text(context.t.updateAll)),
            IconButton(tooltip: context.t.dismiss, onPressed: updates.dismiss, icon: const Icon(Icons.close)),
          ],
        ),
      );
    }
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        TextButton.icon(
          onPressed: () => updates.check(),
          icon: const Icon(Icons.refresh, size: 18),
          label: Text(context.t.checkForUpdates),
        ),
        if (updates.upToDate) Text(context.t.upToDate, style: muted),
      ],
    );
  }
}

class _JobCard extends StatelessWidget {
  const _JobCard({required this.job});
  final DownloadJob job;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: job, builder: (context, _) => _card(context));

  Widget _card(BuildContext context) {
    final paper = Paper.of(context);
    final downloads = context.read<Downloads>();
    final p = job.progress;
    final result = job.result;
    final String status;
    if (result == null) {
      status = switch (p.phase) {
        'toc' => context.t.readingContents(p.tocDone, p.tocTotal),
        'extras' => context.t.extras(p.extrasDone, p.extrasTotal),
        _ => context.t.files(p.filesDone, p.filesTotal, p.failed),
      };
    } else if (result.stopped) {
      status = context.t.stopped;
    } else if (result.ok) {
      status = context.t.done;
    } else {
      status = context.t.incomplete(result.incomplete.length, result.failedFiles.length);
    }
    return Card(
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(job.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  if (result == null) BusyBar(value: p.ratio == 0 ? null : p.ratio, borderRadius: BorderRadius.circular(4)),
                  const SizedBox(height: 4),
                  Text(status, style: TextStyle(color: paper.muted, fontSize: 12.5)),
                ],
              ),
            ),
            if (result == null)
              IconButton(tooltip: context.t.stop, onPressed: () => downloads.cancel(job), icon: const Icon(Icons.stop_circle_outlined))
            else ...[
              if (!result.ok && !result.stopped)
                IconButton(tooltip: context.t.tryAgain, onPressed: () {
                  downloads.dismiss(job);
                  downloads.enqueue(job.title, job.skus, refresh: job.refresh);
                }, icon: const Icon(Icons.refresh)),
              IconButton(tooltip: context.t.dismiss, onPressed: () => downloads.dismiss(job), icon: const Icon(Icons.close)),
            ],
          ],
        ),
      ),
    );
  }
}
