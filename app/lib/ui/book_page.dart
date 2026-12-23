import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../eink/eink.dart';
import '../eink/progress.dart';
import '../core/catalog.dart';
import '../state/downloads.dart';
import '../state/library.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'theme.dart';
import 'widgets/common.dart';
import 'widgets/contents_view.dart';
import '../l10n/strings.dart';

class BookPage extends StatelessWidget {
  const BookPage({super.key, required this.categoryId, required this.slug});
  final String categoryId;
  final String slug;

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    final downloads = context.watch<Downloads>();
    final book = session.catalog.bookBySlug(categoryId, slug);
    final paper = Paper.of(context);
    if (book == null) {
      return Scaffold(
        appBar: AppBar(),
        body: EmptyState(icon: Icons.help_outline, title: context.t.bookNotFound, message: context.t.bookNotFoundMessage),
      );
    }
    final offline = book.volumes.where((v) => downloads.isDownloaded(v.sku)).length;
    final pending = book.volumes.any((v) => downloads.jobFor(v.sku) != null);
    final single = book.volumes.length == 1;

    Widget volumeStatus(CatalogVolume v) {
      final job = downloads.jobFor(v.sku);
      if (job != null) {
        return ListenableBuilder(
          listenable: job,
          builder: (context, _) => SizedBox(width: 22, height: 22, child: Busy(value: job.progress.ratio == 0 ? null : job.progress.ratio, strokeWidth: 2.5)),
        );
      }
      if (downloads.isDownloaded(v.sku)) {
        return Tooltip(message: context.t.onThisDevice, child: Icon(Icons.download_done, size: 20, color: paper.muted));
      }
      final button = IconButton(
        tooltip: context.t.downloadVolume(v.label),
        visualDensity: VisualDensity.compact,
        onPressed: () => downloads.enqueue('${book.title}${v.label.isEmpty ? '' : ' · ${v.label}'}', [v.sku]),
        icon: Icon(Icons.download_outlined, size: 20, color: paper.muted),
      );
      // Part of the volume is here already, kept from reading: say how much,
      // as the Offline shelves do.
      final kept = session.store.presence(v.sku);
      if (!kept.any) return button;
      final pct = (kept.keptFraction * 100).round().clamp(1, 99);
      return Row(mainAxisSize: MainAxisSize.min, children: [
        Tooltip(
          message: context.t.volKept(pct),
          child: Text('$pct%', textDirection: TextDirection.ltr, style: TextStyle(fontSize: 12, color: paper.muted, fontWeight: FontWeight.w600)),
        ),
        button,
      ]);
    }

    final talmud = ContentsView.amudMap(categoryById(categoryId));
    // The buttons sit on the dark Talmud header, which e-ink draws as paper.
    final onDark = talmud && !Eink.enabled;
    final settings = context.watch<Settings>();
    // The same book in the shelf's other editions, switchable right here.
    final editions = [
      for (final l in session.catalog.languagesIn(categoryId))
        if (session.catalog.sibling(book, l) case final sib?) (l, sib),
    ];
    final actions = Wrap(
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (editions.length > 1)
          SegmentedButton<String>(
            segments: [for (final (l, _) in editions) ButtonSegment(value: l, label: Text(context.t.language(l)))],
            selected: {book.lang},
            showSelectedIcon: false,
            style: onDark
                ? SegmentedButton.styleFrom(
                    foregroundColor: const Color(0xFFF4ECDC),
                    selectedForegroundColor: const Color(0xFF1D1A16),
                    selectedBackgroundColor: const Color(0xFFF4ECDC),
                    side: const BorderSide(color: Color(0x66F4ECDC)),
                  )
                : null,
            onSelectionChanged: (s) {
              final l = s.first;
              final sib = editions.firstWhere((e) => e.$1 == l).$2;
              settings.update((x) => x.shelfLang[categoryId] = l);
              context.replace(sib.path);
            },
          ),
        FilledButton.icon(
          onPressed: () => _resume(context, book),
          style: onDark ? FilledButton.styleFrom(backgroundColor: const Color(0xFFE6C983), foregroundColor: const Color(0xFF1D1A16)) : null,
          icon: const Icon(Icons.auto_stories),
          label: Text(_resumePlace(context, book) == null ? context.t.startReading : context.t.continueReading),
        ),
        if (offline < book.volumes.length)
          OutlinedButton.icon(
            onPressed: pending ? null : () => downloads.enqueue(book.title, book.volumes.map((v) => v.sku).toList()),
            style: onDark
                ? OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFF4ECDC),
                    side: const BorderSide(color: Color(0x66F4ECDC)),
                  )
                : null,
            icon: pending ? const SizedBox(width: 16, height: 16, child: Busy(strokeWidth: 2)) : const Icon(Icons.download_outlined),
            label: Text(single ? context.t.download : context.t.downloadAll),
          ),
      ],
    );

    // The book page is its contents: every volume, one continuous scroll,
    // full width, and its header is the page's header.
    return Scaffold(
      body: ContentsView(
        key: ValueKey('book-${book.id}'),
        book: book,
        category: categoryById(categoryId),
        header: actions,
        volumeTrailing: volumeStatus,
        onBack: () => context.canPop() ? context.pop() : context.go('/library/$categoryId'),
        onOpen: (sku, file) => context.push(Place(sku: sku, file: file, cat: book.category).route),
      ),
    );
  }

  Place? _resumePlace(BuildContext context, CatalogBook book) {
    final library = context.read<LibraryState>();
    for (final r in library.recents) {
      if (book.volumes.any((v) => v.sku == r.place.sku)) return r.place;
    }
    return null;
  }

  void _resume(BuildContext context, CatalogBook book) {
    final place = _resumePlace(context, book) ?? Place(sku: book.volumes.first.sku, file: '', cat: book.category);
    context.push(place.route);
  }
}

/// "Chapters 1 - 2 - Dedicated by …" → "Chapters 1–2": the dedication is
/// the sponsor's, not a way to find a place.
String volumeDetail(CatalogVolume v) {
  final parts = <String>[
    if (v.range.isNotEmpty) v.range.replaceAll('-', '–'),
    if (v.label.isNotEmpty && v.subtitle.isNotEmpty)
      v.subtitle
          .split(RegExp(r"\s+-\s+(?=Dedicated|In memory|In honor|Sponsored|L'?zecher)", caseSensitive: false))
          .first
          .replaceAllMapped(RegExp(r'(\d+)\s+-\s+(\d+)'), (m) => '${m[1]}–${m[2]}')
          .trim(),
  ];
  return parts.where((s) => s.isNotEmpty).join(' · ');
}
