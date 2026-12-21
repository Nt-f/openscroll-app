import 'dart:ui' show ImageFilter;

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../eink/progress.dart';
import '../../eink/eink_theme.dart';
import '../../core/catalog.dart';
import '../../core/learn_model.dart' show LearnMechanic;
import '../../l10n/learn_strings.dart';
import '../../l10n/strings.dart';
import '../../core/links.dart' show talmudFile;
import '../../render/tzuras_hadaf.dart' show commentaryName, apparatusName, tzurasHadafCompanions, isVilnaFile;
import '../../state/library.dart';
import '../../state/session.dart';
import '../open_link.dart' show talmudBook, talmudPageIn;
import '../../state/learn.dart';
import '../../state/reader.dart';
import '../../state/settings.dart';
import '../native_chrome.dart';
import '../theme.dart';
import '../widgets/menus.dart' show iosMenus;
import '../widgets/popover.dart';
import 'block_view.dart' show ReadingStyle;
import 'daf_toggles.dart';

/// What a Vilna page carries, for the sheet's "On the page" group.
typedef DafKinds = ({String shelf, List<String> comments, List<String> notes});

/// Opens the Text & view sheet: a draggable sheet on a phone, a card hung
/// from [anchor] on a wider screen. Its barrier is light, so the page behind,
/// which changes as the controls do, stays in view.
Future<void> showDisplaySheet(
  BuildContext context, {
  required ReaderController reader,
  Rect? anchor,
  DafKinds? dafKinds,
  VoidCallback? onOutline,
}) {
  Widget sheet(ScrollController? controller) => ChangeNotifierProvider.value(
    value: reader,
    child: DisplaySheet(dafKinds: dafKinds, onOutline: onOutline, controller: controller),
  );
  if (MediaQuery.sizeOf(context).width < 600 && iosMenus(context)) {
    // iOS 26's partial sheet: inset from the screen's edges, its corners
    // concentric with the screen's, frosted over the page.
    final paper = Paper.of(context);
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      barrierColor: Colors.black.withValues(alpha: 0.08),
      backgroundColor: Colors.transparent,
      elevation: 0,
      builder: (_) => Padding(
        padding: EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.62,
          minChildSize: 0.3,
          maxChildSize: 0.94,
          snap: true,
          snapSizes: const [0.62],
          builder: (_, controller) => ClipRRect(
            borderRadius: BorderRadius.circular(38),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: paper.panel.withValues(alpha: 0.86),
                  borderRadius: BorderRadius.circular(38),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.5)),
                ),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 8, bottom: 4),
                      child: Container(width: 36, height: 5, decoration: BoxDecoration(color: paper.muted.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(3))),
                    ),
                    Expanded(child: sheet(controller)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
  if (MediaQuery.sizeOf(context).width < 600) {
    return showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: einkNoAnimation,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      barrierColor: Colors.black.withValues(alpha: 0.08),
      backgroundColor: Paper.of(context).panel,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      clipBehavior: Clip.antiAlias,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.62,
        minChildSize: 0.3,
        maxChildSize: 0.94,
        snap: true,
        snapSizes: const [0.62],
        builder: (_, controller) => sheet(controller),
      ),
    );
  }
  return showPopover<void>(context: context, anchor: anchor, width: 420, maxHeightFactor: 0.86, builder: (_) => sheet(null));
}

/// The reader's Text & view sheet: only what changes the page being read,
/// every change applied as it is made.
///
/// The view first, as large tiles; then the text's size, spacing and look,
/// over a line set as the page sets it; then groups that only appear where
/// they mean something (the Talmud's study aids, a Vilna page's
/// commentaries, Learn), each folding away and remembered that way.
class DisplaySheet extends StatelessWidget {
  const DisplaySheet({super.key, this.dafKinds, this.onOutline, this.controller});

  /// On a Vilna page: its commentaries and margin notes, each switchable.
  final DafKinds? dafKinds;

  /// Opens the sugya outline; null where the section has none.
  final VoidCallback? onOutline;

  /// The draggable sheet's scroll controller, on a phone.
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final reader = context.watch<ReaderController>();
    final settings = context.watch<Settings>();
    final paper = Paper.of(context);
    final t = context.t;
    final modes = reader.category?.viewModes ?? ViewMode.values.where((m) => m != ViewMode.tzurasHadaf).toList();
    final daf = reader.mode == ViewMode.tzurasHadaf;
    final study = reader.currentStatements.isNotEmpty || daf;
    final learn = reader.mode == ViewMode.learn || (daf && settings.learnOnDaf);

    final header = Padding(
      padding: EdgeInsetsDirectional.fromSTEB(20, controller != null ? 0 : 10, 8, 4),
      child: Row(
        children: [
          Expanded(child: Text(t.textAndView, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
          IconButton(tooltip: t.close, icon: const Icon(Icons.close), onPressed: () => Navigator.of(context).maybePop()),
        ],
      ),
    );

    final body = <Widget>[
      // The free Vilna edition's files are only ever the printed page, so a
      // mode picker there switched to modes that changed nothing and the
      // page looked stuck. Say so, and offer this daf in an edition with
      // text where the account has one.
      if (isVilnaFile(reader.currentFile)) ...[
        _VilnaOnly(file: reader.currentFile),
        const SizedBox(height: 18),
      ] else if (modes.length > 1) ...[
        _ModePicker(
          modes: modes,
          value: reader.mode,
          onChanged: (m) {
            // Choosing Learn is deliberate: whatever was wrong with the
            // server a moment ago is worth asking about again.
            if (m == ViewMode.learn) context.read<LearnAnalyses>().retry();
            reader.setMode(m);
          },
        ),
        const SizedBox(height: 18),
      ],
      _Label(t.text),
      const _TextControls(),
      // What the editors set around the text, to turn off in any view.
      _Group(
        id: 'extras',
        title: t.pageExtras,
        icon: Icons.layers_clear_outlined,
        initiallyOpen: false,
        children: [
          _SwitchRow(icon: Icons.short_text, title: t.editorialIntros, value: settings.showIntros, onChanged: (v) => settings.update((s) => s.showIntros = v)),
          _SwitchRow(icon: Icons.notes, title: t.notesUnderPassage, value: settings.inlineNotes, onChanged: (v) => settings.update((s) => s.inlineNotes = v)),
          _SwitchRow(icon: Icons.superscript, title: t.footnoteMarkers, value: settings.footnotes, onChanged: (v) => settings.update((s) => s.footnotes = v)),
          _SwitchRow(icon: Icons.link, title: t.citations, value: settings.sourceLinks, onChanged: (v) => settings.update((s) => s.sourceLinks = v)),
        ],
      ),
      if (study)
        _Group(
          id: 'study',
          title: t.studyAids,
          icon: Icons.school_outlined,
          children: [
            _SwitchRow(
                icon: Icons.format_color_fill,
                title: t.statementBreakdown,
                value: settings.statementBreakdown,
                onChanged: (v) => settings.update((s) => s.statementBreakdown = v),
              ),
            if (onOutline case final open?)
              _NavRow(
                icon: Icons.account_tree_outlined,
                title: t.sugyaOutline,
                onTap: () => closeThen(context, open),
              ),
            if (daf) _SwitchRow(icon: Icons.vertical_split_outlined, title: t.wholeAmud, value: settings.wholeAmud, onChanged: (v) => settings.update((s) => s.wholeAmud = v)),
            // Only on the Talmud's Vilna pages: the Mishnah's traditional
            // page has no word boxes to draw glosses at.
            if (daf && tzurasHadafCompanions(reader.currentFile) != null)
              _SwitchRow(icon: Icons.translate, title: context.lt.onDaf, value: settings.learnOnDaf, onChanged: (v) => settings.update((s) => s.learnOnDaf = v)),
          ],
        ),
      if (dafKinds case final kinds? when daf)
        _Group(
          id: 'page',
          title: t.onThePage,
          icon: Icons.layers_outlined,
          initiallyOpen: false,
          summary: _pageSummary(context, settings, kinds),
          children: [DafPageToggles(shelf: kinds.shelf, comments: kinds.comments, notes: kinds.notes)],
        ),
      if (learn) _Group(id: 'learn', title: context.lt.title, icon: Icons.psychology_outlined, children: const [_LearnControls()]),
      const SizedBox(height: 8),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          icon: const Icon(Icons.settings_outlined, size: 18),
          label: Text(t.moreReadingSettings),
          onPressed: () {
            final router = GoRouter.of(context);
            Navigator.pop(context);
            router.push('/settings');
          },
        ),
      ),
    ];

    final list = ListView(
      controller: controller,
      shrinkWrap: controller == null,
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
      children: body,
    );

    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          Divider(height: 1, color: paper.border),
          Flexible(child: list),
        ],
      ),
    );
  }

  /// Closes the sheet, then [next]: off the stack first (pop is immediate,
  /// unlike maybePop), so what opens next does not open over the sheet.
  static void closeThen(BuildContext context, VoidCallback next) {
    Navigator.of(context).pop();
    next();
  }

  /// "Rashi, Tosafos +4": the first of what is on, and how many more.
  static String _pageSummary(BuildContext context, Settings settings, DafKinds kinds) {
    final hiddenComments = settings.dafHiddenCommentaries[kinds.shelf] ?? const <String>{};
    final hiddenNotes = settings.dafHiddenNotes[kinds.shelf] ?? const <String>{};
    final on = [
      if (settings.dafLightCommentaries)
        for (final k in kinds.comments)
          if (!hiddenComments.contains(k)) commentaryName(k),
      if (settings.dafMarginNotes)
        for (final k in kinds.notes)
          if (!hiddenNotes.contains(k)) apparatusName(k),
    ];
    if (on.isEmpty) return context.t.noneShown;
    final shown = on.take(2).join(', ');
    // The count isolated left-to-right, so the Hebrew names around it do
    // not turn "+3" into "3+".
    return on.length > 2 ? '$shown \u2066+${on.length - 2}\u2069' : shown;
  }
}

// ── The view ────────────────────────────────────────────────────────────────

/// A view's mark: the scripts themselves for the one-language views, a
/// picture of the arrangement for the rest.
class _ModeIcon extends StatelessWidget {
  const _ModeIcon({required this.mode, required this.color});
  final ViewMode mode;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final glyph = switch (mode) {
      ViewMode.hebrew => 'אב',
      ViewMode.translation => 'Ab',
      _ => null,
    };
    if (glyph != null) {
      return SizedBox(
        height: 24,
        child: Text(
          glyph,
          textDirection: mode == ViewMode.hebrew ? TextDirection.rtl : TextDirection.ltr,
          style: TextStyle(fontFamily: mode == ViewMode.hebrew ? hebrewSerif : serif, fontFamilyFallback: serifFallback, fontSize: 19, height: 1.2, fontWeight: FontWeight.w600, color: color),
        ),
      );
    }
    final icon = switch (mode) {
      ViewMode.both => Icons.view_column_outlined,
      ViewMode.interlinear => Icons.view_agenda_outlined,
      ViewMode.tzurasHadaf => Icons.auto_stories_outlined,
      _ => Icons.psychology_outlined,
    };
    return Icon(icon, size: 24, color: color);
  }
}

/// The views as tiles, three to a row: an icon and a name each, the chosen
/// one filled in the accent. Only colours change between states, so nothing
/// moves under the finger.
class _ModePicker extends StatelessWidget {
  const _ModePicker({required this.modes, required this.value, required this.onChanged});
  final List<ViewMode> modes;
  final ViewMode value;
  final ValueChanged<ViewMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final columns = modes.length == 4 ? 2 : (modes.length < 3 ? modes.length : 3);
    const gap = 8.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final m in modes)
              SizedBox(
                width: width,
                height: 62,
                child: Semantics(
                  button: true,
                  selected: m == value,
                  label: context.t.viewMode(m),
                  excludeSemantics: true,
                  child: _Tile(
                    selected: m == value,
                    onTap: () => onChanged(m),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _ModeIcon(mode: m, color: m == value ? paper.accentContrast : paper.fg),
                        const SizedBox(height: 4),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              context.t.viewMode(m),
                              maxLines: 1,
                              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: m == value ? paper.accentContrast : paper.fg),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// A tile that fills with the accent when chosen, the change animated.
class _Tile extends StatelessWidget {
  const _Tile({required this.selected, required this.onTap, required this.child});
  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      decoration: BoxDecoration(
        color: selected ? paper.accent : paper.panelStrong,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: selected ? paper.accent : paper.border, width: 1.5),
        boxShadow: selected ? [BoxShadow(color: paper.accent.withValues(alpha: 0.28), blurRadius: 10, offset: const Offset(0, 3))] : const [],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            NativeChrome.tick();
            onTap();
          },
          child: child,
        ),
      ),
    );
  }
}

// ── The text ────────────────────────────────────────────────────────────────

/// A line set as the page sets it, then size, line spacing and look.
class _TextControls extends StatelessWidget {
  const _TextControls();

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final paper = Paper.of(context);
    final t = context.t;
    final style = ReadingStyle(settings, paper, hebrewView: false);
    final (lo, hi) = Settings.fontScaleRange;
    final muted = TextStyle(color: paper.muted, fontSize: 12.5, fontFeatures: const [FontFeature.tabularFigures()]);

    Widget slider({required IconData icon, required String label, required String display, required double value, required double min, required double max, required int divisions, required ValueChanged<double> onChanged}) => Row(
      children: [
        Tooltip(message: label, child: Icon(icon, size: 20, color: paper.muted)),
        Expanded(
          // Shown as it is dragged, written once when it is let go.
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            label: display,
            semanticFormatterCallback: (_) => '$label $display',
            onChanged: onChanged,
            onChangeEnd: (_) => settings.save(),
          ),
        ),
        SizedBox(width: 40, child: Text(display, textAlign: TextAlign.end, style: muted)),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The sample: a line of each script, at the page's own size and
        // spacing, so a change is seen before the sheet is closed.
        AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          decoration: BoxDecoration(color: paper.bg, borderRadius: BorderRadius.circular(12), border: Border.all(color: paper.border)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('שִׁוִּיתִי ה׳ לְנֶגְדִּי תָמִיד', maxLines: 1, overflow: TextOverflow.fade, softWrap: false, textDirection: TextDirection.rtl, style: style.hebrew),
              Text('I have set Hashem before me constantly', maxLines: 1, overflow: TextOverflow.fade, softWrap: false, style: style.base),
            ],
          ),
        ),
        const SizedBox(height: 6),
        slider(
          icon: Icons.format_size,
          label: t.size,
          display: '${(settings.fontScale * 100).round()}%',
          value: settings.fontScale,
          min: lo,
          max: hi,
          divisions: ((hi - lo) * 20).round(),
          onChanged: (v) {
            final snapped = (v * 20).round() / 20;
            if (snapped != settings.fontScale) settings.preview((s) => s.fontScale = snapped);
          },
        ),
        slider(
          icon: Icons.format_line_spacing,
          label: t.lineSpacing,
          display: settings.lineHeight.toStringAsFixed(1),
          value: settings.lineHeight,
          min: 1.3,
          max: 2.2,
          divisions: 9,
          onChanged: (v) {
            final snapped = (v * 10).round() / 10;
            if (snapped != settings.lineHeight) settings.preview((s) => s.lineHeight = snapped);
          },
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Icon(Icons.palette_outlined, size: 20, color: paper.muted),
            const SizedBox(width: 12),
            Expanded(child: Text(t.look, style: const TextStyle(fontSize: 15))),
            SizedBox(
              width: 200,
              child: _Segments<ReadingLook>(
                value: settings.look,
                options: {ReadingLook.print: t.print, ReadingLook.modern: t.modern},
                onChanged: (v) => settings.update((s) => s.look = v),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// A segmented track: the chosen segment slides under the labels.
class _Segments<T> extends StatelessWidget {
  const _Segments({required this.value, required this.options, required this.onChanged});
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final keys = options.keys.toList();
    final at = keys.indexOf(value);
    return Container(
      height: 40,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: paper.panelStrong, borderRadius: BorderRadius.circular(10)),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: AlignmentDirectional(keys.length < 2 ? 0 : -1 + 2 * at / (keys.length - 1), 0).resolve(Directionality.of(context)),
            child: FractionallySizedBox(
              widthFactor: 1 / keys.length,
              heightFactor: 1,
              child: DecoratedBox(decoration: BoxDecoration(color: paper.fg, borderRadius: BorderRadius.circular(8))),
            ),
          ),
          Row(
            children: [
              for (final k in keys)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: k == value,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => onChanged(k),
                      child: Center(
                        child: AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 180),
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: k == value ? paper.bg : paper.fg),
                          child: Text(options[k]!, maxLines: 1),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Learn ───────────────────────────────────────────────────────────────────

/// How far the reader has got, how words are learned, and the ways to the
/// deck, calibration and Learn's own settings.
class _LearnControls extends StatelessWidget {
  const _LearnControls();

  @override
  Widget build(BuildContext context) {
    final learn = context.watch<LearnStore>();
    final settings = context.watch<Settings>();
    final analyses = context.watch<LearnAnalyses>();
    final paper = Paper.of(context);
    final lt = context.lt;
    final (met, known) = learn.progress;
    void go(String path) {
      final router = GoRouter.of(context);
      Navigator.pop(context);
      router.push(path);
    }

    final why = analyses.unavailable.isNotEmpty ? analyses.unavailable : analyses.failed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(lt.progress(met, known), style: TextStyle(color: paper.muted, fontSize: 13.5)),
        // Here as well as under each heading: on the Vilna page there is no
        // heading to carry it, and a page with no glosses must say why.
        if (why.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(lt.unavailable(why), style: TextStyle(color: paper.muted, fontSize: 13)),
          ),
        const SizedBox(height: 10),
        _Segments<LearnMechanic>(
          value: settings.learnMechanic,
          options: {LearnMechanic.count: lt.mechanicCount, LearnMechanic.spaced: lt.mechanicSpaced},
          onChanged: (v) => settings.update((s) => s.learnMechanic = v),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ActionChip(avatar: const Icon(Icons.style_outlined, size: 18), label: Text(lt.review), onPressed: () => go('/learn/review')),
            ActionChip(
              avatar: const Icon(Icons.tune, size: 18),
              label: Text(learn.book.calibration.isEmpty ? lt.calibrate : lt.recalibrate),
              onPressed: () => go('/learn/calibrate'),
            ),
            ActionChip(avatar: const Icon(Icons.settings_outlined, size: 18), label: Text(lt.settingsLink), onPressed: () => go('/settings')),
          ],
        ),
      ],
    );
  }
}

// ── Pieces ──────────────────────────────────────────────────────────────────

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text.toUpperCase(),
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 1.1, color: Paper.of(context).muted),
    ),
  );
}

/// A group that folds under its header, open or folded as the reader last
/// left it (kept in Settings, by [id]). Folded, the header says what it holds.
class _Group extends StatelessWidget {
  const _Group({required this.id, required this.title, required this.icon, required this.children, this.summary, this.initiallyOpen = true});
  final String id;
  final String title;
  final IconData icon;
  final String? summary;
  final bool initiallyOpen;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final paper = Paper.of(context);
    final open = settings.displayOpen[id] ?? initiallyOpen;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 10),
        Divider(height: 1, color: paper.border),
        Semantics(
          button: true,
          expanded: open,
          child: InkWell(
            onTap: () => settings.update((s) => s.displayOpen = {...s.displayOpen, id: !open}),
            child: SizedBox(
              height: 48,
              child: Row(
                children: [
                  Icon(icon, size: 18, color: paper.accent),
                  const SizedBox(width: 10),
                  Text(
                    title.toUpperCase(),
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 1.1, color: paper.muted),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 150),
                      opacity: open || summary == null ? 0 : 1,
                      child: Text(
                        summary ?? '',
                        // The names are the page's own, in its Hebrew.
                        textDirection: summary != null && RegExp('[\u0590-\u05FF]').hasMatch(summary!) ? TextDirection.rtl : null,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        // Against the chevron, whichever way the text runs.
                        textAlign: Directionality.of(context) == TextDirection.ltr ? TextAlign.right : TextAlign.left,
                        style: TextStyle(fontSize: 13, color: paper.fg, fontFamilyFallback: const [hebrewSerif]),
                      ),
                    ),
                  ),
                  AnimatedRotation(
                    duration: const Duration(milliseconds: 180),
                    turns: open ? 0.5 : 0,
                    child: Icon(Icons.expand_more, color: paper.muted),
                  ),
                ],
              ),
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: open
              ? Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({required this.icon, required this.title, required this.value, required this.onChanged});
  final IconData icon;
  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return MergeSemantics(
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => onChanged(!value),
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              Icon(icon, size: 20, color: value ? paper.accent : paper.muted),
              const SizedBox(width: 12),
              Expanded(child: Text(title, style: const TextStyle(fontSize: 15))),
              AdaptiveSwitch(value: value, onChanged: onChanged),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavRow extends StatelessWidget {
  const _NavRow({required this.icon, required this.title, required this.onTap});
  final IconData icon;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            Icon(icon, size: 20, color: paper.muted),
            const SizedBox(width: 12),
            Expanded(child: Text(title, style: const TextStyle(fontSize: 15))),
            Icon(Icons.chevron_right, color: paper.muted),
          ],
        ),
      ),
    );
  }
}

/// On the free Vilna edition: what the page is, and the same daf in an
/// edition with text, for each such edition the catalog has this tractate in.
class _VilnaOnly extends StatefulWidget {
  const _VilnaOnly({required this.file});
  final String file;

  @override
  State<_VilnaOnly> createState() => _VilnaOnlyState();
}

class _VilnaOnlyState extends State<_VilnaOnly> {
  String? _busy;

  Future<void> _open(String lang) async {
    final session = context.read<Session>();
    final settings = context.read<Settings>();
    final library = context.read<LibraryState>();
    final router = GoRouter.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final t = context.t;
    setState(() => _busy = lang);
    final place = await talmudPageIn(widget.file, [lang], session, settings, library);
    if (!mounted) return;
    setState(() => _busy = null);
    if (place == null) {
      messenger?.showSnackBar(SnackBar(content: Text(t.editionNotOwned)));
      return;
    }
    // Asked for this edition's text, so open on its text: the shelf's saved
    // view is the printed page, which is what was being left.
    final category = categoryById(talmudFile(widget.file)?.talmud == 'yer' ? 'talmud-yerushalmi' : 'talmud-bavli');
    settings.setViewMode(category, lang == 'hebrew' ? ViewMode.hebrew : ViewMode.translation);
    settings.shelfLang[category?.id ?? ''] = lang;
    Navigator.of(context).maybePop();
    router.pushReplacement(place.route);
  }

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final t = context.t;
    final parts = talmudFile(widget.file);
    final catalog = context.read<Session>().catalog;
    final category = parts?.talmud == 'yer' ? 'talmud-yerushalmi' : 'talmud-bavli';
    final langs = [
      if (parts != null)
        for (final lang in const ['english', 'hebrew'])
          if (talmudBook(catalog, category, lang, parts.tractate) != null) lang,
    ];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: paper.panelStrong, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.auto_stories_outlined, size: 20, color: paper.accent),
              const SizedBox(width: 10),
              Expanded(child: Text(t.vilnaOnly, style: TextStyle(color: paper.fg, height: 1.35))),
            ],
          ),
          if (langs.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final lang in langs)
                  FilledButton.tonalIcon(
                    onPressed: _busy == null ? () => _open(lang) : null,
                    icon: _busy == lang
                        ? const SizedBox(width: 16, height: 16, child: Busy(strokeWidth: 2))
                        : const Icon(Icons.open_in_new, size: 18),
                    label: Text(t.openInEdition(t.language(lang))),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
