import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../../eink/eink.dart';
import '../../eink/progress.dart';
import '../../core/catalog.dart';
import '../../core/previews.dart';
import '../../core/references.dart';
import '../../render/model.dart';
import '../../state/library.dart';
import '../../state/reader.dart';
import '../../state/session.dart';
import '../../state/settings.dart';
import '../theme.dart';
import '../widgets/popover.dart';
import '../widgets/toc_view.dart';
import 'block_view.dart';
import '../../l10n/strings.dart';

// ── Contents ────────────────────────────────────────────────────────────────

class ContentsSheet extends StatelessWidget {
  const ContentsSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final reader = context.watch<ReaderController>();
    final paper = Paper.of(context);
    final book = reader.book;
    return PopoverScroll(
      builder: (context, controller) => ListView(
        controller: controller,
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
        children: [
          Text(reader.title, style: Theme.of(context).textTheme.titleLarge),
          if (reader.volume != null && (book?.volumes.length ?? 0) > 1) Text(reader.volume!.displayName, style: TextStyle(color: paper.muted)),
          if (book != null && book.volumes.length > 1) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 40,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: book.volumes.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, i) {
                  final v = book.volumes[i];
                  final current = v.sku == reader.currentSku;
                  return ChoiceChip(
                    label: Text(v.range.isNotEmpty ? v.range : (v.label.isNotEmpty ? v.label : context.t.volumeLabel('${i + 1}'))),
                    selected: current,
                    onSelected: current
                        ? null
                        : (_) {
                            Navigator.pop(context);
                            GoRouter.of(context).pushReplacement('/read/${v.sku}');
                          },
                  );
                },
              ),
            ),
          ],
          const SizedBox(height: 16),
          TocView(
            entries: reader.toc,
            categoryId: reader.category?.id,
            current: reader.currentFile,
            onOpen: (e) {
              Navigator.pop(context);
              reader.goTo(e.filename);
            },
          ),
        ],
      ),
    );
  }
}

// ── Notes ───────────────────────────────────────────────────────────────────

class _NotesList extends StatefulWidget {
  const _NotesList({required this.onReference, this.controller, this.padding = const EdgeInsets.fromLTRB(20, 0, 20, 32), this.follow = false});
  final void Function(int section, int index) onReference;
  final ScrollController? controller;
  final EdgeInsets padding;

  /// Keep the notes for what is on screen at the top as the text scrolls
  /// (the side panel; not the popover, which is opened on purpose).
  final bool follow;

  @override
  State<_NotesList> createState() => _NotesListState();
}

class _NotesListState extends State<_NotesList> {
  final Map<String, GlobalKey> _keys = {};
  String? _shown;

  ItemPositionsListener? _attached;
  Timer? _settle;
  String? _followed;
  DateTime _userScrolledAt = DateTime(0);

  void _attach(ReaderController reader) {
    if (!widget.follow || identical(_attached, reader.positions)) return;
    _attached?.itemPositions.removeListener(_onTextMoved);
    _attached = reader.positions..itemPositions.addListener(_onTextMoved);
  }

  void _onTextMoved() {
    // Throttled, not debounced: the list reports positions every frame, even
    // at rest, so waiting for it to fall quiet meant waiting forever.
    if (_settle?.isActive ?? false) return;
    _settle = Timer(const Duration(milliseconds: 150), () {
      if (!mounted) return;
      // Someone reading the notes themselves is left alone for a moment.
      if (DateTime.now().difference(_userScrolledAt) < const Duration(seconds: 3)) return;
      final note = context.read<ReaderController>().firstNoteOnScreen();
      if (note == null || note == _followed) return;
      _followed = note;
      final ctx = _keys[note]?.currentContext;
      if (ctx != null) Scrollable.ensureVisible(ctx, duration: Eink.duration(context, const Duration(milliseconds: 380)), curve: Curves.easeOutCubic, alignment: 0.0);
    });
  }

  @override
  void dispose() {
    _settle?.cancel();
    _attached?.itemPositions.removeListener(_onTextMoved);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reader = context.watch<ReaderController>();
    _attach(reader);
    final settings = context.watch<Settings>();
    final paper = Paper.of(context);
    final style = ReadingStyle(settings, paper, hebrewView: false, scale: 0.92);
    final notes = reader.currentNotes;
    final section = reader.currentSection;
    final active = reader.activeNote;
    if (active != null && active != _shown) {
      _shown = active;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _keys[active]?.currentContext;
        if (ctx != null) Scrollable.ensureVisible(ctx, duration: Eink.duration(context, const Duration(milliseconds: 260)), alignment: 0.1);
      });
    }
    final actions = BlockActions(onPhrase: (_, _) {}, onReference: (i) => widget.onReference(section, i), onNote: reader.showNote);
    // Every note is built, not just the ones on screen: scrolling to a note
    // (tapped in the text, or followed as the text scrolls) needs it to exist.
    // A lazy list never built the ones further down, so nothing moved.
    final list = SingleChildScrollView(
      controller: widget.controller,
      padding: widget.padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(context.t.notesTitle(sectionTitle(reader)), style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          for (final e in arrangeNotes(notes, settings.subnotes, (id) => reader.docAt(section)?.note(id)))
            Container(
              key: _keys.putIfAbsent(e.note.id, GlobalKey.new),
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: e.note.id == active ? paper.accent.withValues(alpha: 0.09) : paper.panel,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: e.note.id == active ? paper.accent.withValues(alpha: 0.5) : paper.border),
              ),
              child: NoteWithSubnotes(entry: e, style: style, actions: actions, active: active, keyOf: (id) => _keys.putIfAbsent(id, GlobalKey.new)),
            ),
        ],
      ),
    );
    if (!widget.follow) return list;
    return NotificationListener<ScrollStartNotification>(
      onNotification: (n) {
        if (n.dragDetails != null) _userScrolledAt = DateTime.now();
        return false;
      },
      child: Listener(onPointerSignal: (_) => _userScrolledAt = DateTime.now(), child: list),
    );
  }
}

String sectionTitle(ReaderController reader) => reader.sectionTitle.isEmpty ? reader.title : reader.sectionTitle;

class NotesSheet extends StatelessWidget {
  const NotesSheet({super.key, required this.onReference});
  final void Function(int section, int index) onReference;

  @override
  Widget build(BuildContext context) => PopoverScroll(
    builder: (context, controller) => _NotesList(onReference: onReference, controller: controller, padding: const EdgeInsets.fromLTRB(20, 16, 20, 20)),
  );
}

/// One footnote, as tapped: its label and text in a small card by the
/// marker, with the section's whole list a tap away. Cleaner than opening
/// every note of the section to show one.
class NoteCard extends StatefulWidget {
  const NoteCard({super.key, required this.id, required this.onReference, required this.onAllNotes});
  final String id;
  final void Function(int section, int index) onReference;
  final VoidCallback onAllNotes;

  @override
  State<NoteCard> createState() => _NoteCardState();
}

class _NoteCardState extends State<NoteCard> {
  /// The note shown: the one tapped, then any iyun tapped inside it.
  late String _id = widget.id;
  final _back = <String>[];

  /// The note and the section it belongs to: the section being read first,
  /// then whichever loaded section has it.
  (Note, int)? _find(ReaderController reader, String id) {
    final current = reader.currentSection;
    final order = [current, for (var i = 0; i < reader.files.length; i++) if (i != current) i];
    for (final s in order) {
      final note = reader.docAt(s)?.note(id);
      if (note != null) return (note, s);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final reader = context.watch<ReaderController>();
    final settings = context.watch<Settings>();
    final paper = Paper.of(context);
    final found = _find(reader, _id);
    if (found == null) return const SizedBox.shrink();
    final (note, section) = found;
    final style = ReadingStyle(settings, paper, hebrewView: false, scale: 1.0);
    final actions = BlockActions(
      onPhrase: (_, _) {},
      onReference: (i) => widget.onReference(section, i),
      onNote: (id) => setState(() {
        _back.add(_id);
        _id = id;
      }),
    );
    return PopoverScroll(
      builder: (context, controller) => SingleChildScrollView(
        controller: controller,
        padding: const EdgeInsets.fromLTRB(18, 10, 10, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (_back.isNotEmpty)
                  IconButton(
                    tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() => _id = _back.removeLast()),
                    icon: const BackButtonIcon(),
                  ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(color: paper.accent.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(99)),
                  child: Text(
                    note.label.isEmpty ? '•' : note.label,
                    style: TextStyle(color: paper.accent, fontWeight: FontWeight.w700, fontSize: 13, height: 1.2),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    sectionTitle(reader),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: paper.muted, fontSize: 12.5, letterSpacing: 0.2),
                  ),
                ),
                IconButton(
                  tooltip: context.t.close,
                  visualDensity: VisualDensity.compact,
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: Icon(Icons.close_rounded, size: 20, color: paper.muted),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              // An iyun's marker in it opens the iyun here, with a way back.
              child: NoteBody(key: ValueKey(_id), note: note, style: style, actions: actions, scale: 0.92, showLabel: false),
            ),
            const SizedBox(height: 6),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                onPressed: widget.onAllNotes,
                icon: const Icon(Icons.format_list_bulleted_rounded, size: 18),
                label: Text(context.t.allNotes),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class NotesPanel extends StatelessWidget {
  const NotesPanel({super.key, required this.onReference, required this.onClose});
  final void Function(int section, int index) onReference;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return ColoredBox(
      color: paper.bgSoft,
      child: SafeArea(
        child: Column(
          children: [
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: IconButton(tooltip: context.t.close, onPressed: onClose, icon: const Icon(Icons.close)),
            ),
            Expanded(
              child: _NotesList(onReference: onReference, follow: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 32)),
            ),
          ],
        ),
      ),
    );
  }
}

// ── References ──────────────────────────────────────────────────────────────

class ReferenceSheet extends StatefulWidget {
  const ReferenceSheet({super.key, required this.reference, required this.hebrewView, this.onFollow, this.onOpenUrl});
  final Reference reference;
  final bool hebrewView;
  final VoidCallback? onFollow;
  final VoidCallback? onOpenUrl;

  @override
  State<ReferenceSheet> createState() => _ReferenceSheetState();
}

class _ReferenceSheetState extends State<ReferenceSheet> {
  late final Future<List<PreviewPara>> _preview;

  @override
  void initState() {
    super.initState();
    final session = context.read<Session>();
    final settings = context.read<Settings>();
    _preview = previewParas(session, widget.reference, hebrewView: widget.hebrewView, fetchSefaria: settings.fetchSefaria);
  }

  /// One paragraph set in its own direction, its Hebrew in the Hebrew face,
  /// with the passage's bold and italics.
  Widget _para(PreviewPara p) {
    TextStyle face(bool hebrew) => hebrew
        ? const TextStyle(fontFamily: hebrewSerif, fontFamilyFallback: [serif], fontSize: 17, height: 1.5)
        : const TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 15, height: 1.5);
    return Text.rich(
      TextSpan(
        style: face(p.rtl),
        children: [
          for (final r in p.runs)
            TextSpan(
              text: r.text,
              style: (r.style & RunStyle.original != 0 && !p.rtl ? face(true) : const TextStyle()).copyWith(
                fontWeight: r.style & RunStyle.bold != 0 ? FontWeight.w700 : null,
                fontStyle: r.style & RunStyle.italic != 0 ? FontStyle.italic : null,
              ),
            ),
        ],
      ),
      textDirection: p.rtl ? TextDirection.rtl : TextDirection.ltr,
      textAlign: TextAlign.start,
    );
  }

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final ref = widget.reference;
    final catalog = context.read<Session>().catalog;
    final book = ref.sku == null ? null : catalog.bookBySku(ref.sku!);
    final heading = [book?.title ?? '', ref.description].where((s) => s.isNotEmpty).join(' · ');
    return SafeArea(
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 4, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ref.label.isEmpty ? context.t.citation : ref.label,
                          style: const TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 17, fontWeight: FontWeight.w600, height: 1.25),
                        ),
                        if (heading.isNotEmpty) Text(heading, style: TextStyle(color: paper.muted, fontSize: 13)),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: context.t.close,
                  icon: const Icon(Icons.close, size: 20),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 12),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.36),
                child: FutureBuilder<List<PreviewPara>>(
                  future: _preview,
                  builder: (context, snap) {
                    if (snap.connectionState != ConnectionState.done) {
                      return const Padding(
                        padding: EdgeInsets.all(14),
                        child: Center(child: Busy(strokeWidth: 2)),
                      );
                    }
                    final paras = snap.data ?? const <PreviewPara>[];
                    if (paras.isEmpty) {
                      return Text(
                        snap.hasError ? context.t.passageFailed : context.t.noPreview,
                        style: TextStyle(color: paper.muted, fontStyle: FontStyle.italic),
                      );
                    }
                    return SingleChildScrollView(
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                        decoration: BoxDecoration(color: paper.bgSoft, borderRadius: BorderRadius.circular(10)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final (i, p) in paras.indexed) ...[
                              if (i > 0) const SizedBox(height: 8),
                              _para(p),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            if (widget.onOpenUrl != null || widget.onFollow != null) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 12),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  children: [
                    if (widget.onOpenUrl != null)
                      TextButton.icon(
                        onPressed: widget.onOpenUrl,
                        icon: const Icon(Icons.open_in_new, size: 16),
                        label: Text(ref.kind == ReferenceKind.sefaria ? context.t.sefaria : context.t.openLink),
                      ),
                    if (widget.onFollow != null)
                      FilledButton.tonalIcon(
                        onPressed: () {
                          Navigator.pop(context);
                          widget.onFollow!();
                        },
                        icon: const Icon(Icons.arrow_forward, size: 16),
                        label: Text(context.t.goToPassage),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ── The translation card ────────────────────────────────────────────────────

class TranslationCard extends StatelessWidget {
  const TranslationCard({
    super.key,
    required this.pair,
    required this.mode,
    required this.readerMode,
    required this.onClose,
    this.onPrevious,
    this.onNext,
    this.onReaderMode,
    this.embedded = false,
  });

  final PhrasePair? pair;
  final ViewMode mode;
  final bool readerMode;
  final VoidCallback onClose;
  final VoidCallback? onPrevious, onNext, onReaderMode;
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final settings = context.watch<Settings>();
    final style = ReadingStyle(settings, paper, hebrewView: false, scale: 0.88);
    final p = pair;
    // Whichever side the page is not already showing; both where it shows both.
    final showHebrew = mode != ViewMode.hebrew && mode != ViewMode.learn;
    final showEnglish = mode != ViewMode.translation;

    Widget runs(List<Run> list, {required bool hebrew}) => Text.rich(
      TextSpan(
        children: [
          for (final r in list)
            TextSpan(
              text: r.text,
              style: style.forRun(r, root: hebrew ? style.hebrew : style.base),
            ),
        ],
      ),
      textDirection: hebrew ? TextDirection.rtl : TextDirection.ltr,
      style: hebrew ? style.hebrew : style.base,
    );

    final hebrew = showHebrew && p != null && p.original.isNotEmpty;
    final english = showEnglish && p != null && p.translation.isNotEmpty;
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!hebrew && !english)
          Text(
            context.t.noCounterpart,
            style: TextStyle(color: paper.muted, fontStyle: FontStyle.italic),
          ),
        if (hebrew) runs(p.original, hebrew: true),
        if (hebrew && english) const SizedBox(height: 8),
        if (english) runs(p.translation, hebrew: false),
      ],
    );

    if (embedded) return SafeArea(child: content);

    return SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Card(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            elevation: 8,
            shadowColor: Colors.black26,
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.translate, size: 16, color: paper.accent),
                      const SizedBox(width: 8),
                      Text(
                        readerMode ? context.t.readerMode : context.t.segment,
                        style: TextStyle(color: paper.accent, fontWeight: FontWeight.w600, fontSize: 12.5),
                      ),
                      const Spacer(),
                      if (onPrevious != null) IconButton(tooltip: context.t.previous, onPressed: onPrevious, icon: const Icon(Icons.chevron_left)),
                      if (onNext != null) IconButton(tooltip: context.t.next, onPressed: onNext, icon: const Icon(Icons.chevron_right)),
                      if (onReaderMode != null)
                        IconButton(
                          tooltip: readerMode ? context.t.leaveReaderMode : context.t.readerModeSegment,
                          isSelected: readerMode,
                          onPressed: onReaderMode,
                          icon: const Icon(Icons.slideshow_outlined),
                          selectedIcon: Icon(Icons.slideshow, color: paper.accent),
                        ),
                      IconButton(tooltip: context.t.closeEsc, onPressed: onClose, icon: const Icon(Icons.close)),
                    ],
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.32),
                    child: SingleChildScrollView(padding: const EdgeInsetsDirectional.only(end: 8), child: content),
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

// ── Small pieces ────────────────────────────────────────────────────────────

class JumpBackBar extends StatelessWidget {
  const JumpBackBar({super.key, required this.origin, required this.onBack, required this.onDismiss});
  final JumpOrigin origin;
  final VoidCallback onBack;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return Material(
      color: paper.panelStrong,
      child: InkWell(
        onTap: onBack,
        child: Container(
          height: 40,
          padding: const EdgeInsetsDirectional.only(start: 12),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: paper.border)),
          ),
          child: Row(
            children: [
              Icon(Icons.undo, size: 18, color: paper.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: context.t.backTo,
                        style: TextStyle(color: paper.muted),
                      ),
                      TextSpan(
                        text: origin.label,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(iconSize: 18, onPressed: onDismiss, icon: const Icon(Icons.close)),
            ],
          ),
        ),
      ),
    );
  }
}
