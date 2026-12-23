import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show SystemNavigator;
import 'package:go_router/go_router.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoDatePicker, CupertinoDatePickerMode;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../eink/eink_theme.dart';
import '../eink/progress.dart';
import '../core/api.dart';
import '../core/learn_model.dart' show LearnMechanic, bandCount;
import '../eink/eink.dart';
import '../eink/kindle_update.dart';
import '../core/transport.dart';
import '../render/model.dart' show StatementType;
import '../render/tzuras_hadaf.dart' show dafCatalogue;
import '../l10n/learn_strings.dart';
import '../state/learn.dart';
import '../state/reminder_service.dart';
import '../state/schedules.dart';
import '../state/app_update.dart';
import '../state/session.dart';
import '../state/ownership.dart';
import '../state/settings.dart';
import '../state/sync.dart';
import '../state/today_feed.dart';
import 'chazarah.dart' show programName;
import 'downloads_page.dart' show keepReadingLine, readingLimitLabel;
import 'reader/daf_toggles.dart';
import 'native_chrome.dart';
import 'theme.dart';
import 'widgets/common.dart';
import 'widgets/skeleton.dart';
import 'widgets/sync_status.dart';
import 'widgets/menus.dart';
import 'widgets/popover.dart' show rectOf;
import '../l10n/strings.dart';

part 'learn_settings.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  static const highlights = [0xFF00E5FF, 0xFFFFE066, 0xFFA7F3D0, 0xFFFBCFE8, 0xFFC7D2FE];

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final paper = Paper.of(context);
    void set(void Function(Settings s) f) => settings.update(f);

    final sections = [
      _Section('account', Icons.person_outline, context.t.artscrollAccount, [
        const _AccountCard(),
        // For a linked account, its subscription's cycle; or, bought whole,
        // that it is (state/ownership.dart).
        if (context.watch<Session>().linked)
          if (context.select<Ownership?, bool>((o) => o?.ownsLibrary ?? false)) ...[
            _Label(context.t.ownedSection),
            _Group([
              _Row(title: context.t.ownedWhole, help: context.t.ownedWholeHelp, trailing: Icon(Icons.verified_outlined, color: paper.accent)),
            ]),
          ] else ...[
            _Label(context.t.subscriptionSection),
            const _SubscriptionCard(),
          ],
      ]),
      _Section('appearance', Icons.palette_outlined, context.t.appearance, [_Group([
          // Titled in all three languages, so it can be found whichever
          // the interface is in; each choice is named in its own language.
          _ChoiceRow<UiLanguage>(
            title: context.t.languageRow,
            value: settings.uiLanguage,
            options: {
              UiLanguage.system: context.t.languageSystem,
              UiLanguage.english: 'English',
              UiLanguage.hebrew: 'עברית',
              UiLanguage.yiddish: 'ייִדיש',
            },
            onChanged: (v) => set((s) => s.uiLanguage = v),
          ),
          // E-ink has one look: black on white.
          if (!Eink.enabled)
          _ChoiceRow<AppTheme>(
            title: context.t.theme,
            value: settings.theme,
            options: {
              AppTheme.system: context.t.themeAuto,
              AppTheme.light: context.t.themeLight,
              AppTheme.dark: context.t.themeDark,
              AppTheme.custom: context.t.themeCustom,
            },
            onChanged: (v) => set((s) => s.theme = v),
          ),
          if (settings.theme == AppTheme.custom && !Eink.enabled) const _CustomColours(),
          // The iOS app only, and only where there is glass to give up.
          if (NativeChrome.liquidGlass && !Eink.enabled)
            _SwitchRow(context.t.nativeChrome, settings.nativeChrome, (v) => set((s) => s.nativeChrome = v), help: context.t.nativeChromeHelp),
          _ChoiceRow<ReadingLook>(
            title: context.t.readingStyle,
            value: settings.look,
            options: {ReadingLook.print: context.t.print, ReadingLook.modern: context.t.modern},
            help: context.t.readingStyleHelp,
            onChanged: (v) => set((s) => s.look = v),
          ),
          // Warmth tints the light paper only; night has one palette, and
          // a custom page is exactly the colour picked.
          if (Theme.of(context).brightness == Brightness.light && settings.theme != AppTheme.custom && !Eink.enabled)
            _SliderRow(
              title: context.t.paperWarmth,
              value: settings.warmth,
              min: 0,
              max: 1,
              display: settings.warmth == 0 ? context.t.cool : (settings.warmth >= 0.95 ? context.t.ember : '${(settings.warmth * 100).round()}%'),
              onChanged: (v) => set((s) => s.warmth = (v * 20).round() / 20),
            ),
          if (!Eink.enabled)
          _Row(
            title: context.t.highlight,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final c in highlights)
                  Semantics(
                    button: true,
                    selected: settings.highlightColor == c,
                    label: context.t.highlightColour,
                    child: InkResponse(
                      onTap: () => set((s) => s.highlightColor = c),
                      radius: 22,
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: Container(
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                            color: Color(c),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: settings.highlightColor == c ? paper.fg : paper.border,
                              width: settings.highlightColor == c ? 2.5 : 1,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ])]),
      _Section('text', Icons.text_fields, context.t.text, [_Group([
          _Row(title: context.t.size, trailing: const TextSizeStepper()),
          _SliderRow(
            title: context.t.lineSpacing,
            value: settings.lineHeight,
            min: 1.3,
            max: 2.2,
            display: settings.lineHeight.toStringAsFixed(1),
            onChanged: (v) => set((s) => s.lineHeight = (v * 10).round() / 10),
          ),
          _SliderRow(
            title: context.t.columnWidth,
            value: settings.columnWidth,
            min: Settings.columnRange.$1,
            max: Settings.columnRange.$2,
            display: '${settings.columnWidth.round()}',
            onChanged: (v) => set((s) => s.columnWidth = (v / 20).round() * 20),
          ),
          _SwitchRow(context.t.justify, settings.justify, (v) => set((s) => s.justify = v)),
          _SwitchRow(context.t.boldQuoted, settings.bold, (v) => set((s) => s.bold = v)),
          _SwitchRow(context.t.italics, settings.italics, (v) => set((s) => s.italics = v)),
          _SwitchRow(context.t.footnoteMarkers, settings.footnotes, (v) => set((s) => s.footnotes = v)),
          _SwitchRow(
            context.t.notesUnderPassage,
            settings.inlineNotes,
            (v) => set((s) => s.inlineNotes = v),
            help: context.t.notesUnderPassageHelp,
          ),
          _SwitchRow(context.t.citations, settings.sourceLinks, (v) => set((s) => s.sourceLinks = v)),
          _SwitchRow(context.t.editorialIntros, settings.showIntros, (v) => set((s) => s.showIntros = v)),
          _SwitchRow(context.t.ruleBetween, settings.translationSeparator, (v) => set((s) => s.translationSeparator = v)),
          _SwitchRow(
            context.t.statementBreakdown,
            settings.statementBreakdown,
            (v) => set((s) => s.statementBreakdown = v),
            help: context.t.statementBreakdownHelp,
          ),
          if (settings.statementBreakdown) const _StatementColours(),
          _ChoiceRow<SubnoteMode>(
            title: context.t.subnotesTitle,
            value: settings.subnotes,
            options: {for (final m in SubnoteMode.values) m: context.t.subnoteMode(m)},
            help: context.t.subnotesHelp,
            onChanged: (v) => set((s) => s.subnotes = v),
          ),
        ])]),
      // The traditional page's interactive layer. Settings has no daf
      // open, so it lists every commentary and apparatus each Talmud
      // prints; the reader's own sheet lists only the daf's.
      _Section('page', Icons.article_outlined, context.t.onThePage, [_Group([
          _SwitchRow(
            context.t.dafLightCommentaries,
            settings.dafLightCommentaries,
            (v) => set((s) => s.dafLightCommentaries = v),
            help: context.t.dafTogglesHelp,
          ),
          _SwitchRow(context.t.dafShowMarginNotes, settings.dafMarginNotes, (v) => set((s) => s.dafMarginNotes = v)),
          _SwitchRow(context.t.wholeAmud, settings.wholeAmud, (v) => set((s) => s.wholeAmud = v), help: context.t.wholeAmudHelp),
          for (final MapEntry(key: shelf, value: kinds) in dafCatalogue.entries)
            ExpansionTile(
              title: Text(context.t.dafShelfName(shelf), style: const TextStyle(fontSize: 15.5)),
              shape: const Border(),
              collapsedShape: const Border(),
              childrenPadding: const EdgeInsetsDirectional.fromSTEB(16, 0, 12, 12),
              children: [DafPageToggles(shelf: shelf, comments: kinds.comments, notes: kinds.notes, heading: false, masters: false)],
            ),
        ])]),
      _Section('reading', Icons.menu_book_outlined, context.t.reading, [_Group([
          _ChoiceRow<OpenReferencesIn>(
            title: context.t.citationsOpenIn,
            value: settings.openReferencesIn,
            options: {OpenReferencesIn.preview: context.t.preview, OpenReferencesIn.reader: context.t.reader},
            help: context.t.citationsHelp,
            onChanged: (v) => set((s) => s.openReferencesIn = v),
          ),
          _SwitchRow(context.t.translationTooltip, settings.translationCard, (v) => set((s) => s.translationCard = v)),
          _SwitchRow(context.t.sefariaPreviews, settings.fetchSefaria, (v) => set((s) => s.fetchSefaria = v), help: context.t.sefariaHelp),
          _SwitchRow(context.t.celebrateDay, settings.celebrateFinish, (v) => set((s) => s.celebrateFinish = v)),
          _SwitchRow(context.t.celebrateSiyum, settings.celebrateSiyum, (v) => set((s) => s.celebrateSiyum = v)),
          _Row(
            title: context.t.chazarahPlans,
            trailing: Icon(Icons.chevron_right, color: paper.muted),
            onTap: () => GoRouter.of(context).push('/chazarah'),
          ),
          _Row(
            title: context.t.stats,
            trailing: Icon(Icons.chevron_right, color: paper.muted),
            onTap: () => GoRouter.of(context).push('/stats'),
          ),
        ])]),
      // Android and iOS: the web and the desktop schedule none (ReminderService).
      if (ReminderService.supported) _Section('reminders', Icons.notifications_none, context.t.reminders, const [_Reminders()]),
      _Section('storage', Icons.offline_pin_outlined, context.t.storage, [_Group([
          _Row(
            title: context.t.onThisDevice,
            trailing: Icon(Icons.chevron_right, color: paper.muted),
            onTap: () => GoRouter.of(context).push('/downloads'),
          ),
          // No Wi-Fi-only choice: nothing in the app can tell Wi-Fi from
          // mobile data yet (no connectivity package).
          _ChoiceRow<int>(
            title: context.t.prefetchTitle,
            value: settings.prefetchDays,
            options: {for (final n in Settings.prefetchChoices) n: n == 0 ? context.t.off : context.t.nextDays(n)},
            help: context.t.prefetchHelp,
            onChanged: (v) => set((s) => s.prefetchDays = v),
          ),
          _SwitchRow(
            context.t.checkUpdatesOnLaunch,
            settings.checkUpdates,
            (v) => set((s) => s.checkUpdates = v),
            help: context.t.checkUpdatesHelp,
          ),
          if (settings.checkUpdates)
            _SwitchRow(
              context.t.autoUpdate,
              settings.autoUpdate,
              (v) => set((s) => s.autoUpdate = v),
              help: context.t.autoUpdateHelp,
            ),
          _SwitchRow(
            context.t.keepPagesRead,
            settings.keepReading,
            (v) => set((s) => s.keepReading = v),
            help: keepReadingLine(context, settings),
          ),
          if (settings.keepReading)
            _ChoiceRow<int>(
              title: context.t.readingLimit,
              value: settings.readingLimitMb,
              options: {for (final mb in Settings.readingLimitChoices) mb: readingLimitLabel(context, mb)},
              onChanged: (v) => set((s) => s.readingLimitMb = v),
            ),
        ])]),
      _Section('learn', Icons.school_outlined, context.lt.title, const [_LearnSection()]),
      if (!kIsWeb)
        _Section('eink', Icons.chrome_reader_mode_outlined, context.t.einkSection, [
          _Group([
            // The Kindle launcher turns it on itself; elsewhere it is a
            // preference, read at start-up.
            if (!Eink.fromEnvironment)
              _SwitchRow(context.t.einkMode, settings.einkPreferred, (v) => set((s) => s.einkPreferred = v), help: context.t.einkModeHelp),
            if (Eink.enabled)
              _ChoiceRow<int>(
                title: context.t.einkRefresh,
                value: settings.einkRefreshEvery,
                options: {for (final n in Settings.einkRefreshChoices) n: n == 0 ? context.t.off : context.t.everyTurns(n)},
                help: context.t.einkRefreshHelp,
                onChanged: (v) => set((s) => s.einkRefreshEvery = v),
              ),
          ]),
          // The Kindle build's version and its updates.
          if (context.watch<KindleUpdate?>() case final update?) _KindleUpdateGroup(update: update),
        ]),
      if (Transport.isWeb) _Section('proxy', Icons.dns_outlined, context.t.proxy, const [_ProxyCard()]),
      _Section('about', Icons.info_outline, context.t.about, [_Group([
          _Row(
            title: 'OpenScroll',
            help: context.t.aboutText,
          ),
            if (context.watch<AppUpdate?>() != null) const _AppUpdateRow(),
          _Row(
            title: context.t.licenses,
            trailing: Icon(Icons.chevron_right, color: paper.muted),
            onTap: () => showLicensePage(context: context, applicationName: 'OpenScroll'),
          ),
        ])]),
    ];

    final title = Text(context.t.settings, style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700));
    return SafeArea(
      bottom: false,
      child: LayoutBuilder(
        // By the page's own width, not the window's: beside the rail.
        builder: (context, box) => box.maxWidth >= _SettingsPanes.least
            ? _SettingsPanes(title: title, sections: sections)
            : PageBody(
                maxWidth: 680,
                slivers: [
                  SliverToBoxAdapter(child: Padding(padding: EdgeInsets.only(top: MediaQuery.sizeOf(context).width < 600 ? 18 : 28), child: title)),
                  // On a Kindle the device's own interface may be stopped while
                  // the app runs: this is the way back to it.
                  if (Eink.enabled)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: _Group([
                          _Row(
                            title: context.t.exitApp,
                            help: context.t.exitAppHelp,
                            trailing: const Icon(Icons.logout),
                            onTap: () => SystemNavigator.pop(),
                          ),
                        ]),
                      ),
                    ),
                  for (final s in sections) ...[
                    SliverToBoxAdapter(child: _Label(s.title)),
                    for (final w in s.children) SliverToBoxAdapter(child: w),
                  ],
                ],
              ),
      ),
    );
  }
}

/// One part of the settings: a heading over its panels on a phone, a place in
/// the list beside them on a desktop.
class _Section {
  const _Section(this.id, this.icon, this.title, this.children);
  final String id, title;
  final IconData icon;
  final List<Widget> children;
}

/// Settings on a wide page: every section listed down the side, and the one
/// chosen beside it, so nothing is a long scroll away and a row's control is
/// never a screen's width from its name.
class _SettingsPanes extends StatefulWidget {
  const _SettingsPanes({required this.title, required this.sections});
  final Widget title;
  final List<_Section> sections;

  /// The least width with room for both.
  static const least = 860.0;
  static const _list = 232.0, _pane = 680.0, _gap = 36.0, _gutter = 28.0;

  /// The section last open, for coming back to.
  static String _open = 'account';

  @override
  State<_SettingsPanes> createState() => _SettingsPanesState();
}

class _SettingsPanesState extends State<_SettingsPanes> {
  void _choose(String id) => setState(() => _SettingsPanes._open = id);

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    // A section can go (a sign-out, another platform's): then the first.
    final open = widget.sections.where((s) => s.id == _SettingsPanes._open).firstOrNull ?? widget.sections.first;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _SettingsPanes._list + _SettingsPanes._gap + _SettingsPanes._pane + _SettingsPanes._gutter * 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: _SettingsPanes._list + _SettingsPanes._gutter,
              child: ListView(
                primary: false,
                padding: const EdgeInsetsDirectional.fromSTEB(_SettingsPanes._gutter, 28, 0, 32),
                children: [
                  Padding(padding: const EdgeInsetsDirectional.only(start: 12, bottom: 18), child: widget.title),
                  for (final s in widget.sections)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Semantics(
                        button: true,
                        selected: s.id == open.id,
                        child: Material(
                          color: s.id == open.id ? paper.panelStrong : Colors.transparent,
                          borderRadius: BorderRadius.circular(Corners.control),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => _choose(s.id),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              child: Row(
                                children: [
                                  Icon(s.icon, size: 20, color: s.id == open.id ? paper.fg : paper.muted),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      s.title,
                                      style: TextStyle(fontSize: 15, color: paper.fg, fontWeight: s.id == open.id ? FontWeight.w600 : FontWeight.w400),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: _SettingsPanes._gap),
            Expanded(
              // Each section from its own top.
              child: ListView(
                key: ValueKey(open.id),
                padding: const EdgeInsetsDirectional.fromSTEB(0, 34, _SettingsPanes._gutter, 40),
                children: [
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 16, bottom: 14),
                    child: Semantics(header: true, child: Text(open.title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700))),
                  ),
                  ...open.children,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The custom theme's four colours, each a swatch that opens a picker, and a
/// warning when the text would be hard to read on the page.
class _CustomColours extends StatelessWidget {
  const _CustomColours();

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final paper = Paper.of(context);
    final colours = settings.customColors;
    Color of(String key) => Color(colours[key] ?? Settings.defaultCustomColors[key]!);
    final names = {
      'bg': context.t.customBackground,
      'fg': context.t.customText,
      'accent': context.t.customAccent,
      'accent2': context.t.customAccent2,
    };
    final ratio = Paper.contrast(of('fg'), of('bg'));
    void reset() => settings.update((s) => s.customColors = Map.of(Settings.defaultCustomColors));
    return Column(
      children: [
        // The group draws the rule above the first of these itself.
        for (final MapEntry(:key, :value) in names.entries) ...[
          if (key != names.keys.first) Divider(height: 1, indent: 16, color: paper.border),
          _Row(
            title: value,
            trailing: _Swatch(color: of(key)),
            onTap: () async {
              final picked = await showDialog<Color>(
                context: context,
                builder: (_) => _ColourDialog(
                  title: value,
                  initial: of(key),
                  // The page and its ink are judged against each other while
                  // either is being picked; the accents carry no body text.
                  against: switch (key) {
                    'bg' => of('fg'),
                    'fg' => of('bg'),
                    _ => null,
                  },
                ),
                animationStyle: einkNoAnimation,
              );
              if (picked != null) settings.update((s) => s.customColors = {...s.customColors, key: picked.toARGB32() | 0xFF000000});
            },
          ),
        ],
        Divider(height: 1, indent: 16, color: paper.border),
        // With faint text the reset goes in the warning, in its legible ink:
        // a row in the text colour would be as hard to find as the text.
        if (ratio < Paper.minContrast)
          _ContrastWarning(ratio: ratio, on: paper.panel, onReset: reset)
        else
          _Row(title: context.t.resetColours, onTap: reset),
      ],
    );
  }
}

/// Statement breakdown's colours: one per type, or one for all, each a
/// swatch that opens the picker. Any colour will do — the reader mixes it
/// into the page only as far as the text stays readable (StatementInk).
class _StatementColours extends StatelessWidget {
  const _StatementColours();

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final paper = Paper.of(context);
    final t = context.t;
    Future<void> pick(String title, Color initial, void Function(Settings s, int argb) apply) async {
      final picked = await showDialog<Color>(context: context, builder: (_) => _ColourDialog(title: title, initial: initial));
      if (picked != null) settings.update((s) => apply(s, picked.toARGB32() | 0xFF000000));
    }

    Widget divider() => Divider(height: 1, indent: 16, color: paper.border);
    return Column(
      children: [
        _SwitchRow(t.singleColour, settings.statementSingleColor, (v) => settings.update((s) => s.statementSingleColor = v)),
        if (settings.statementSingleColor) ...[
          divider(),
          _Row(
            title: t.singleColourName,
            trailing: _Swatch(color: Color(settings.statementSameColor)),
            onTap: () => pick(t.singleColourName, Color(settings.statementSameColor), (s, c) => s.statementSameColor = c),
          ),
        ] else
          for (final type in StatementType.values) ...[
            divider(),
            _Row(
              title: t.statementType(type),
              trailing: _Swatch(color: Color(settings.statementColor(type))),
              onTap: () => pick(t.statementType(type), Color(settings.statementColor(type)), (s, c) => s.statementColors = {...s.statementColors, type.name: c}),
            ),
          ],
        divider(),
        _Row(
          title: t.resetColours,
          onTap: () => settings.update((s) {
            s.statementColors = Map.of(Settings.defaultStatementColors);
            s.statementSameColor = Settings.defaultStatementSameColor;
          }),
        ),
      ],
    );
  }
}

/// Said when body text falls under 4.5:1, in black or white whichever the
/// panel carries: the panel is painted in the very colours being warned
/// about, so its own muted ink may be the thing that cannot be read.
class _ContrastWarning extends StatelessWidget {
  const _ContrastWarning({required this.ratio, required this.on, this.onReset});
  final double ratio;
  final Color on;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final ink = Paper.inkOn(on);
    return Container(
      color: on,
      padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 12, 10),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded, size: 20, color: ink),
          const SizedBox(width: 10),
          Expanded(child: Text(context.t.lowContrast(ratio.toStringAsFixed(1)), style: TextStyle(fontSize: 13, color: ink))),
          if (onReset != null) TextButton(onPressed: onReset, style: TextButton.styleFrom(foregroundColor: ink), child: Text(context.t.resetColours)),
        ],
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.color, this.selected = false, this.size = 26});
  final Color color;
  final bool selected;
  final double size;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: selected ? paper.fg : paper.border, width: selected ? 2.5 : 1),
      ),
    );
  }
}

/// A colour picker small enough not to need a package: a palette of papers,
/// inks and accents, and a hex field for anything else.
class _ColourDialog extends StatefulWidget {
  const _ColourDialog({required this.title, required this.initial, this.against});
  final String title;
  final Color initial;

  /// The colour this one must stand out from, when it is the page or its ink.
  final Color? against;

  // Papers light and dark, inks, then accents: enough to build a page from
  // without typing a hex code.
  static const palette = [
    0xFFFFFFFF, 0xFFFAF7EF, 0xFFFBF2DC, 0xFFF6E5A0, 0xFFE8F0E8, 0xFFE6EEF7,
    0xFF15120F, 0xFF1E1E1E, 0xFF0F172A, 0xFF1F2A1F, 0xFF2A1C0A, 0xFF000000,
    0xFFEDE6D8, 0xFFCBD5E1, 0xFF475569, 0xFF6B4B2A, 0xFF7A2E2A, 0xFFB91C1C,
    0xFFA16207, 0xFFD9B36A, 0xFF15803D, 0xFF0E7490, 0xFF2563EB, 0xFF7C3AED,
  ];

  @override
  State<_ColourDialog> createState() => _ColourDialogState();
}

class _ColourDialogState extends State<_ColourDialog> {
  late Color _color = widget.initial;
  late final _hex = TextEditingController(text: hexOf(widget.initial));

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  void _pick(Color c) => setState(() {
        _color = c;
        _hex.text = hexOf(c);
      });

  @override
  Widget build(BuildContext context) {
    final against = widget.against;
    final ratio = against == null ? null : Paper.contrast(_color, against);
    final panel = Paper.of(context).panel;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final c in _ColourDialog.palette)
                  Semantics(
                    button: true,
                    selected: _color.toARGB32() == c,
                    label: hexOf(Color(c)),
                    child: InkResponse(
                      onTap: () => _pick(Color(c)),
                      radius: 22,
                      child: Padding(padding: const EdgeInsets.all(4), child: _Swatch(color: Color(c), selected: _color.toARGB32() == c, size: 34)),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                _Swatch(color: _color, size: 34),
                const SizedBox(width: 12),
                Expanded(
                  // A hex code reads left to right whatever the interface does.
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: TextField(
                      controller: _hex,
                      decoration: InputDecoration(labelText: context.t.hexColour, hintText: '#1D1A16'),
                      autocorrect: false,
                      onChanged: (v) {
                        final c = parseHex(v);
                        if (c != null) setState(() => _color = c);
                      },
                    ),
                  ),
                ),
              ],
            ),
            if (ratio != null && ratio < Paper.minContrast) ...[const SizedBox(height: 12), _ContrastWarning(ratio: ratio, on: panel)],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.t.cancel)),
        FilledButton(onPressed: () => Navigator.of(context).pop(_color), child: Text(context.t.apply)),
      ],
    );
  }
}

/// "#RRGGBB" for an opaque colour.
String hexOf(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// A colour from "#RGB" or "#RRGGBB" (the hash optional), else null.
Color? parseHex(String input) {
  var h = input.trim().replaceFirst('#', '');
  if (!RegExp(r'^([0-9a-fA-F]{3}|[0-9a-fA-F]{6})$').hasMatch(h)) return null;
  if (h.length == 3) h = h.split('').map((d) => '$d$d').join();
  return Color(0xFF000000 | int.parse(h, radix: 16));
}

/// The label over a group.
class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 28, 16, 8),
    child: Text(
      text,
      style: labelStyle(Paper.of(context)),
    ),
  );
}

/// Rows in one rounded panel, a hairline between each.
class _Group extends StatelessWidget {
  const _Group(this.rows);
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return Material(
      color: paper.panel,
      borderRadius: BorderRadius.circular(Corners.panel),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[if (i > 0) Divider(height: 1, indent: 16, color: paper.border), rows[i]],
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.title, this.help, this.trailing, this.onTap, this.below});
  final String title;
  final String? help;
  final Widget? trailing;
  final Widget? below;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: const TextStyle(fontSize: 15.5)),
                        if (help != null) ...[const SizedBox(height: 2), Text(help!, style: TextStyle(fontSize: 12.5, color: paper.muted))],
                      ],
                    ),
                  ),
                  if (trailing != null) ...[const SizedBox(width: 12), trailing!],
                ],
              ),
              ?below,
            ],
          ),
        ),
      ),
    );
  }
}

/// A setting with a few named values: shows the current one, and picks from
/// a short sheet, which fits a phone where a segmented button does not.
class _ChoiceRow<T> extends StatelessWidget {
  const _ChoiceRow({required this.title, required this.value, required this.options, required this.onChanged, this.help});
  final String title;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;
  final String? help;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return _Row(
      title: title,
      help: help,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(options[value] ?? '', style: TextStyle(color: paper.muted, fontSize: 14.5)),
          Icon(Icons.chevron_right, color: paper.muted),
        ],
      ),
      onTap: () async {
        // At the row, not a sheet from the bottom of the screen: iOS's
        // pull-down menu, Android's radio dialog, a dropdown elsewhere.
        final picked = await pickChoice<T>(context: context, title: title, options: options, value: value, anchor: rectOf(context));
        if (picked != null) onChanged(picked);
      },
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({required this.title, required this.value, required this.min, required this.max, required this.display, required this.onChanged});
  final String title;
  final double value, min, max;
  final String display;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => _Row(
    title: title,
    trailing: Text(display, style: TextStyle(color: Paper.of(context).muted, fontSize: 14)),
    below: SliderTheme(
      data: SliderTheme.of(context).copyWith(overlayShape: const RoundSliderOverlayShape(overlayRadius: 18)),
      child: Slider(value: value.clamp(min, max), min: min, max: max, onChanged: onChanged),
    ),
  );
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow(this.title, this.value, this.onChanged, {this.help});
  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;
  final String? help;

  @override
  Widget build(BuildContext context) => _Row(
    title: title,
    help: help,
    onTap: () => onChanged(!value),
    trailing: AdaptiveSwitch(value: value, onChanged: onChanged),
  );
}

/// A − 100% A+ : text size in steps, usable with a thumb.
class TextSizeStepper extends StatelessWidget {
  const TextSizeStepper({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final paper = Paper.of(context);
    final (lo, hi) = Settings.fontScaleRange;
    void step(double d) => settings.update((s) => s.fontScale = ((s.fontScale + d) * 20).round().clamp(lo * 20, hi * 20) / 20);
    ButtonStyle style() => OutlinedButton.styleFrom(
      fixedSize: const Size(44, 44),
      minimumSize: const Size(44, 44),
      padding: EdgeInsets.zero,
      shape: const CircleBorder(),
      side: BorderSide(color: paper.border),
      foregroundColor: paper.fg,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: context.t.smallerText,
          child: OutlinedButton(
            style: style(),
            onPressed: settings.fontScale <= lo ? null : () => step(-0.1),
            child: const Text(
              'A',
              style: TextStyle(fontFamily: serif, fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
        ),
        SizedBox(
          width: 56,
          child: Text(
            '${(settings.fontScale * 100).round()}%',
            textAlign: TextAlign.center,
            style: TextStyle(color: paper.muted, fontSize: 13.5),
          ),
        ),
        Tooltip(
          message: context.t.largerText,
          child: OutlinedButton(
            style: style(),
            onPressed: settings.fontScale >= hi ? null : () => step(0.1),
            child: const Text(
              'A',
              style: TextStyle(fontFamily: serif, fontSize: 19, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    );
  }
}

class _AccountCard extends StatefulWidget {
  const _AccountCard();

  @override
  State<_AccountCard> createState() => _AccountCardState();
}

class _AccountCardState extends State<_AccountCard> {
  Future<AccountStatus>? _status;
  bool _showForm = false;
  bool _busy = false;
  String _error = '';
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _card = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _card.dispose();
    super.dispose();
  }

  void _refresh(Session session) {
    setState(() {
      _status = session.ready().then((_) => session.api.accountStatus()).then((s) {
        session.setLinked(s.connected);
        return s;
      });
    });
  }

  Future<void> _link(Session session) async {
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final sync = context.read<SyncStore>();
      final switching = session.linked;
      await session.api.linkAccount(email: _email.text.trim(), password: _password.text, card: _card.text.replaceAll(RegExp(r'\D'), ''));
      // Another account: the last one's bookmarks and notes are not this
      // one's (and must not be uploaded into it).
      if (switching) sync.forgetAccount();
      session.setLinked(true);
      // Linked again (or to another account): what was refused before is
      // asked again.
      if (switching) session.accountChanged();
      // Linked already, so the session does not change: start this account's
      // first sync here.
      if (switching && mounted) context.read<SyncDriver>().syncNow(full: true);
      _password.clear();
      _card.clear();
      _showForm = false;
      _refresh(session);
    } on ArtScrollApiError catch (e) {
      _error = e.apiError;
    } catch (e) {
      _error = '$e';
    }
    if (mounted) setState(() => _busy = false);
  }

  /// The fields that link an account.
  List<Widget> _form(Session session) => [
        Text(context.t.linkPrompt, style: TextStyle(color: Paper.of(context).muted)),
        const SizedBox(height: 12),
        AutofillGroup(
          child: Column(
            children: [
              TextField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                decoration: InputDecoration(labelText: context.t.email),
              ),
              TextField(
                controller: _password,
                obscureText: true,
                autofillHints: const [AutofillHints.password],
                decoration: InputDecoration(labelText: context.t.password),
              ),
              TextField(
                controller: _card,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: context.t.cardNumber,
                  helperText: context.t.cardHelp,
                ),
              ),
            ],
          ),
        ),
        if (_error.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(_error, style: const TextStyle(color: Colors.red)),
          ),
        const SizedBox(height: 14),
        Row(
          children: [
            FilledButton(
              onPressed: _busy ? null : () => _link(session),
              child: _busy ? const SizedBox(width: 18, height: 18, child: Busy(strokeWidth: 2)) : Text(context.t.linkAccount),
            ),
            if (_showForm) TextButton(onPressed: () => setState(() => _showForm = false), child: Text(context.t.cancel)),
          ],
        ),
      ];

  /// What the card will show once the store has answered, at the size it will
  /// have: the account as linked, or the form, as this device last knew it.
  /// Only what the store says stands blank; the rest is known, and is there.
  List<Widget> _waiting(Session session) {
    final paper = Paper.of(context);
    if (!session.linked) return [SkeletonPulse(child: ExcludeFocus(child: IgnorePointer(child: Opacity(opacity: 0.45, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _form(session))))))];
    return [
      SkeletonPulse(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.verified_user_outlined, color: paper.muted),
                const SizedBox(width: 10),
                const Expanded(child: SkeletonText('This Device is Currently Connected to Your ArtScroll.com Account', style: TextStyle(fontWeight: FontWeight.w600))),
              ],
            ),
            const SizedBox(height: 8),
            // The store's own lines, which are always these (and in English).
            for (final line in const ['This device is currently connected to', '"name@example.com"', 'on ArtScroll.com!', 'If you believe this is an error,', 'please call ArtScroll at 1-800-000-0000...000.', 'User ID: 000000'])
              SkeletonText(line),
          ],
        ),
      ),
      const SizedBox(height: 12),
      const SyncStatus(),
      const SizedBox(height: 12),
      _actions(session, enabled: false),
    ];
  }

  Widget _actions(Session session, {bool enabled = true}) => Wrap(
        spacing: 8,
        children: [
          OutlinedButton(onPressed: enabled ? () => setState(() => _showForm = true) : null, child: Text(context.t.useDifferentAccount)),
          TextButton(
            onPressed: enabled
                ? () async {
                    context.read<SyncStore>().forgetAccount();
                    await session.resetDevice();
                    setState(() => _status = null);
                  }
                : null,
            child: Text(context.t.signOut),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    final paper = Paper.of(context);
    if (_status == null && session.state == SessionState.ready) _refresh(session);

    // One card from the first look to the store's answer, never a small one
    // that grows and pushes the page down.
    if (session.state == SessionState.connecting) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Semantics(
            label: context.t.connecting,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _waiting(session)),
          ),
        ),
      );
    }
    if (session.state != SessionState.ready) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.cloud_off_outlined),
          title: Text(context.t.notConnected),
          subtitle: sessionProblem(context, session).isEmpty ? null : Text(sessionProblem(context, session)),
          trailing: TextButton(onPressed: session.connect, child: Text(context.t.retry)),
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: FutureBuilder<AccountStatus>(
          future: _status,
          builder: (context, snap) {
            final status = snap.data;
            final children = <Widget>[];
            if (snap.connectionState != ConnectionState.done) {
              children.addAll(_waiting(session));
            } else if (snap.hasError) {
              children.add(Text(context.t.accountStatusFailed(snap.error!), style: TextStyle(color: paper.muted)));
            } else if (status != null && status.connected && !_showForm) {
              children.addAll([
                Row(
                  children: [
                    Icon(Icons.verified_user_outlined, color: paper.accent),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(status.headline.isEmpty ? context.t.linkedTo : status.headline, style: const TextStyle(fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                for (final line in status.details.take(6)) Text(line, style: TextStyle(color: paper.muted)),
                const SizedBox(height: 12),
                const SyncStatus(),
                const SizedBox(height: 12),
                _actions(session),
              ]);
            } else {
              children.addAll(_form(session));
            }
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
          },
        ),
      ),
    );
  }
}

class _ProxyCard extends StatefulWidget {
  const _ProxyCard();

  @override
  State<_ProxyCard> createState() => _ProxyCardState();
}

class _ProxyCardState extends State<_ProxyCard> {
  late final _controller = TextEditingController(text: context.read<Settings>().proxyBase);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(context.t.proxyHelp, style: TextStyle(color: paper.muted)),
            TextField(
              controller: _controller,
              decoration: InputDecoration(labelText: context.t.proxyAddress, hintText: 'https://reader.example.com'),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: FilledButton(
                onPressed: () {
                  final settings = context.read<Settings>();
                  final value = Settings.normaliseProxy(_controller.text);
                  settings.update((s) => s.proxyBase = value);
                  _controller.text = value;
                  context.read<Session>().reconfigure();
                  toast(context, value.isEmpty ? context.t.usingThisSite : context.t.proxySet(value));
                },
                child: Text(context.t.save),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Daily reminders: one for each reading followed (programmes, then the
/// reader's own schedules), one for whatever is still unticked by a time,
/// and quiet on Shabbos and Yom Tov. Planned in core/reminders.dart, and
/// kept scheduled by TodayFeed as the settings change.
class _Reminders extends StatelessWidget {
  const _Reminders();

  /// What a new reminder starts at, before the reader picks.
  static const _readingDefault = 8 * 60;
  static const _catchAllDefault = 21 * 60;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final schedules = context.watch<ScheduleStore>().active;
    void set(void Function(Settings s) f) => settings.update(f);
    return _Group([
      _ReminderRow(
        title: context.t.remindIfNotLearned,
        help: context.t.remindIfNotLearnedHelp,
        minutes: settings.remindIfNotLearnedBy,
        initial: _catchAllDefault,
        onChanged: (m) => set((s) => s.remindIfNotLearnedBy = m),
      ),
      for (final (calendar, name) in [
        for (final c in settings.followed) (c, programName(context, c)),
        for (final s in schedules) (s.calendar, s.displayName),
      ])
        _ReminderRow(
          title: name,
          help: context.t.readingReminderHelp,
          minutes: settings.reminderTimes[calendar],
          initial: _readingDefault,
          onChanged: (m) => set((s) => m == null ? s.reminderTimes.remove(calendar) : s.reminderTimes[calendar] = m),
        ),
      _SwitchRow(
        context.t.quietOnRestDays,
        settings.quietOnRestDays,
        (v) => set((s) => s.quietOnRestDays = v),
        help: context.t.quietOnRestDaysHelp,
      ),
    ]);
  }
}

/// A reminder's switch and, when on, its time; tapping the row changes it.
class _ReminderRow extends StatelessWidget {
  const _ReminderRow({required this.title, required this.help, required this.minutes, required this.initial, required this.onChanged});
  final String title, help;
  final int? minutes;
  final int initial;
  final ValueChanged<int?> onChanged;

  Future<void> _pick(BuildContext context, {required bool turningOn}) async {
    if (turningOn) {
      // Asked for only now, when a reminder is wanted (Android 13's
      // POST_NOTIFICATIONS, iOS's prompt); refused, the switch stays off.
      final messenger = ScaffoldMessenger.of(context);
      final denied = context.t.remindersDenied;
      if (!await context.read<TodayFeed>().reminders.requestPermission()) {
        messenger.showSnackBar(SnackBar(content: Text(denied)));
        return;
      }
      if (!context.mounted) return;
    }
    final at = minutes ?? initial;
    // iOS: the time wheel iOS itself shows, in a sheet; elsewhere
    // Material's clock.
    if (iosMenus(context)) {
      var chosen = at;
      final ok = await showModalBottomSheet<bool>(
        context: context,
        useSafeArea: true,
        backgroundColor: Paper.of(context).panel,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
        builder: (context) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(20, 14, 12, 0),
              child: Row(
                children: [
                  Expanded(child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: Text(MaterialLocalizations.of(context).okButtonLabel, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 216,
              child: CupertinoDatePicker(
                mode: CupertinoDatePickerMode.time,
                use24hFormat: MediaQuery.alwaysUse24HourFormatOf(context),
                initialDateTime: DateTime(2000, 1, 1, at ~/ 60, at % 60),
                onDateTimeChanged: (t) => chosen = t.hour * 60 + t.minute,
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      );
      if (ok == true) onChanged(chosen);
      return;
    }
    final picked = await showTimePicker(context: context, initialTime: TimeOfDay(hour: at ~/ 60, minute: at % 60));
    if (picked != null) onChanged(picked.hour * 60 + picked.minute);
  }

  @override
  Widget build(BuildContext context) {
    final m = minutes;
    final time = m == null
        ? null
        : MaterialLocalizations.of(context).formatTimeOfDay(
            TimeOfDay(hour: m ~/ 60, minute: m % 60),
            alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
          );
    return _Row(
      title: title,
      help: help,
      onTap: () => _pick(context, turningOn: m == null),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (time != null)
            NativeChrome.controls(context)
                // iOS shows a set time as a tinted pill that opens the wheel.
                ? Container(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                    margin: const EdgeInsetsDirectional.only(end: 8),
                    decoration: BoxDecoration(color: Paper.of(context).panelStrong, borderRadius: BorderRadius.circular(16)),
                    child: Text(time, style: TextStyle(color: Paper.of(context).accent, fontSize: 15.5)),
                  )
                : Text(time, style: TextStyle(color: Paper.of(context).muted, fontSize: 14.5)),
          AdaptiveSwitch(value: m != null, onChanged: (on) => on ? _pick(context, turningOn: true) : onChanged(null)),
        ],
      ),
    );
  }
}

/// What the account holds by subscription, and the period it is in.
class _SubscriptionCard extends StatefulWidget {
  const _SubscriptionCard();

  @override
  State<_SubscriptionCard> createState() => _SubscriptionCardState();
}

class _SubscriptionCardState extends State<_SubscriptionCard> {
  bool _checking = false;

  Future<void> _check() async {
    setState(() => _checking = true);
    await context.read<OwnershipDriver?>()?.checkNow();
    if (mounted) setState(() => _checking = false);
  }

  @override
  Widget build(BuildContext context) {
    final ownership = context.watch<Ownership?>();
    if (ownership == null) return const SizedBox.shrink();
    final t = context.t;
    final end = ownership.periodEnd;
    final checked = ownership.lastCheck;
    final String state;
    if (checked == null && end == null) {
      state = t.subscriptionNeverChecked;
    } else if (end == null) {
      state = t.noSubscription;
    } else {
      state = switch (ownership.standing) {
        Holding.grace => t.subscriptionGrace(t.longDate(end.add(Ownership.grace))),
        Holding.ended => t.subscriptionEndedOn(t.longDate(end)),
        _ => t.subscriptionPeriodEnds(t.longDate(end)),
      };
    }
    return _Group([
      if (ownership.subscriptions.isNotEmpty) _Row(title: t.subscriptionPlan(ownership.subscriptions.join(', '))),
      _Row(title: state, help: end == null ? null : t.subscriptionBooks(ownership.subscriptionVolumes)),
      _Row(
        title: checked == null ? t.subscriptionNeverChecked : t.subscriptionLastChecked(timeAgo(checked.millisecondsSinceEpoch, t)),
        help: t.subscriptionCheckHelp,
        trailing: _checking ? const SizedBox(width: 22, height: 22, child: Busy(strokeWidth: 2)) : TextButton(onPressed: _check, child: Text(t.checkAgain)),
      ),
    ]);
  }
}

/// A copy from the site: which version it is, and its update
/// (state/app_update.dart).
class _AppUpdateRow extends StatelessWidget {
  const _AppUpdateRow();

  @override
  Widget build(BuildContext context) {
    final update = context.watch<AppUpdate?>();
    if (update == null) return const SizedBox.shrink();
    final t = context.t;
    final found = update.state == AppUpdateState.ready || update.state == AppUpdateState.available;
    return _Row(
      title: t.appVersion(update.currentVersion, update.currentBuild),
      help: switch (update.state) {
        AppUpdateState.checking => t.updateChecking,
        AppUpdateState.downloading => t.updateDownloading((update.progress * 100).round()),
        AppUpdateState.ready || AppUpdateState.available => t.updateAvailable(update.availableVersion),
        AppUpdateState.upToDate => t.updateUpToDate,
        AppUpdateState.failed => t.updateFailed(update.error),
        AppUpdateState.idle => update.lastCheck == null ? null : t.updateUpToDate,
      },
      trailing: found
          ? FilledButton(onPressed: update.install, child: Text(update.state == AppUpdateState.ready && update.automatic ? t.updateRestart : t.updateInstall))
          : update.busy
              ? const SizedBox(width: 22, height: 22, child: Busy(strokeWidth: 2))
              : TextButton(onPressed: () => update.check(manual: true), child: Text(t.checkForUpdates)),
      // An app that cannot replace itself says so, and here is the new one.
      below: update.state == AppUpdateState.failed
          ? Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(onPressed: () => launchUrl(Uri.parse(AppUpdate.page), mode: LaunchMode.externalApplication), child: const Text('openscroll.ink')),
            )
          : null,
    );
  }
}

/// The Kindle build: which it is, and its update (eink/kindle_update.dart).
class _KindleUpdateGroup extends StatelessWidget {
  const _KindleUpdateGroup({required this.update});
  final KindleUpdate update;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final status = switch (update.state) {
      KindleUpdateState.checking => t.updateChecking,
      KindleUpdateState.downloading => t.updateDownloading((update.progress * 100).round()),
      KindleUpdateState.ready => t.updateReadyBuild(update.availableBuild ?? 0),
      KindleUpdateState.upToDate => t.updateUpToDate,
      KindleUpdateState.failed => t.updateFailed(update.error),
      KindleUpdateState.idle => update.lastCheck == null ? t.updateHelp : t.updateUpToDate,
    };
    final busy = update.state == KindleUpdateState.checking || update.state == KindleUpdateState.downloading;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: _Group([
        _Row(
          title: update.currentBuild == null ? 'OpenScroll' : t.appVersion(update.currentVersion, update.currentBuild!),
          help: status,
          trailing: update.state == KindleUpdateState.ready
              ? FilledButton(onPressed: update.restart, child: Text(t.updateRestart))
              : busy
                  ? const SizedBox(width: 22, height: 22, child: Busy(strokeWidth: 2))
                  : TextButton(onPressed: () => update.check(manual: true), child: Text(t.checkForUpdates)),
        ),
      ]),
    );
  }
}
