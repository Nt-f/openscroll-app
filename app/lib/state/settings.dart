import 'dart:convert';

import 'package:flutter/foundation.dart' hide Category;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/catalog.dart';
import '../core/learn_model.dart' show LearnMechanic;
import '../render/model.dart';
import '../render/tzuras_hadaf.dart' show DafFilter, dafShelf;

enum AppTheme { system, light, dark, custom }

/// The interface's language. System follows the device; the books keep their
/// own languages whatever this says.
enum UiLanguage { system, english, hebrew, yiddish }

enum OpenReferencesIn { preview, reader }

/// Print follows the printed edition's typography; Modern is set for screens.
enum ReadingLook { print, modern }

/// Where a note's iyunim (the Mishnah's) or textual variants (the
/// Yerushalmi's) go — the publisher's four choices, one setting for both, as
/// its own app reads one or the other into the same switch. Inline: under the
/// note that cites them. Collapsed: there too, folded until tapped. Hidden:
/// not at all. Bottom: after all the notes, as the printed page sets them.
enum SubnoteMode { inline, collapsed, hidden, bottom }

/// Everything the reader remembers between sessions.
class Settings extends ChangeNotifier {
  Settings(this._prefs) {
    _load();
  }

  final SharedPreferences _prefs;
  static const _key = 'openscroll.settings.v2';

  // Appearance
  AppTheme theme = AppTheme.system;
  UiLanguage uiLanguage = UiLanguage.system;

  /// 0 is cool white paper, 1 is deep parchment. See ui/theme.dart.
  double warmth = 0;
  int highlightColor = 0xFF00E5FF;

  /// The custom theme's four colours, as ARGB. The rest of its palette is
  /// derived from them (Paper.custom); the highlight stays its own setting.
  static const defaultCustomColors = {'bg': 0xFFFFFFFF, 'fg': 0xFF0F172A, 'accent': 0xFF2563EB, 'accent2': 0xFF7C3AED};
  Map<String, int> customColors = Map.of(defaultCustomColors);

  // Reading
  ReadingLook look = ReadingLook.print;
  double fontScale = 1.0;
  double lineHeight = 1.7;
  double columnWidth = 720;
  bool italics = true;
  bool bold = true;
  bool footnotes = true;
  bool inlineNotes = true;
  bool sourceLinks = true;
  bool translationSeparator = true;
  bool showIntros = true;
  bool translationCard = true;
  bool justify = true;

  /// Statement breakdown: each statement of the Talmud marked with its type
  /// (statement, question, answer, inquiry, proof) and that type's colour.
  /// Off by default, as in the publisher's app.
  bool statementBreakdown = false;

  /// The publisher's own defaults, from its app's resources.
  static const defaultStatementColors = {
    'statement': 0xFFFFD479,
    'question': 0xFFFF7D78,
    'answer': 0xFFD4FF79,
    'inquiry': 0xFFFFB7E7,
    'proof': 0xFF75D6FF,
  };
  static const defaultStatementSameColor = 0xFFBFBFBF;
  Map<String, int> statementColors = Map.of(defaultStatementColors);

  /// One colour for every type: the statements' bounds without their kinds.
  bool statementSingleColor = false;
  int statementSameColor = defaultStatementSameColor;

  /// The colour [type] is marked in, as chosen (or the single colour).
  int statementColor(StatementType type) =>
      statementSingleColor ? statementSameColor : statementColors[type.name] ?? defaultStatementColors[type.name]!;

  SubnoteMode subnotes = SubnoteMode.inline;

  // ── Tzuras HaDaf: the interactive layer over the printed page ──
  /// Tapped words light the commentaries on them; the publisher's
  /// `vilna_highlight_commentaries`.
  bool dafLightCommentaries = true;

  /// A tapped phrase's margin notes are lit and listed in its popover; the
  /// publisher's `vilna_highlight_annotations`.
  bool dafMarginNotes = true;

  /// The commentaries and apparatus switched off, per Talmud (`bav`, `yer`:
  /// see [dafShelf]), as the two print different ones.
  Map<String, Set<String>> dafHiddenCommentaries = {};
  Map<String, Set<String>> dafHiddenNotes = {};

  /// Which groups of the reader's Text & view sheet are open, by name;
  /// a group not named here takes the sheet's own default.
  Map<String, bool> displayOpen = {};

  /// The whole amud's elucidation beside (or under) the traditional page.
  bool wholeAmud = false;

  /// On the iOS app, the system's own Liquid Glass tab bar, buttons and
  /// glass bars (ui/native_chrome.dart). Off falls back to the Material
  /// chrome every other platform has, should a native view misbehave.
  bool nativeChrome = true;

  /// What the interactive layer shows on [file]'s page.
  DafFilter dafFilter(String file) {
    final shelf = dafShelf(file) ?? '';
    return DafFilter(
      lightComments: dafLightCommentaries,
      showNotes: dafMarginNotes,
      hiddenComments: dafHiddenCommentaries[shelf] ?? const {},
      hiddenNotes: dafHiddenNotes[shelf] ?? const {},
    );
  }

  /// Switches one commentary ([annotation] false) or apparatus on or off.
  void setDafKind(String shelf, String kind, {required bool annotation, required bool on}) => update((s) {
        final map = annotation ? s.dafHiddenNotes : s.dafHiddenCommentaries;
        final hidden = map.putIfAbsent(shelf, () => {});
        on ? hidden.remove(kind) : hidden.add(kind);
        if (hidden.isEmpty) map.remove(shelf);
      });

  /// The view mode last chosen on each shelf.
  Map<String, String> viewModes = {};

  /// The edition (language) chosen per shelf: English, Hebrew, French….
  Map<String, String> shelfLang = {};

  /// The edition a shelf shows: the one chosen, else one the reader can
  /// open ([owned], learned from the store), else Hebrew, else English.
  String? langFor(String categoryId, List<String> langs, [Set<String> owned = const {}]) {
    if (langs.isEmpty) return null;
    final chosen = shelfLang[categoryId];
    if (chosen != null && langs.contains(chosen)) return chosen;
    for (final l in ['english', 'hebrew', ...langs]) {
      if (owned.contains(l) && langs.contains(l)) return l;
    }
    if (langs.contains('hebrew')) return 'hebrew';
    if (langs.contains('english')) return 'english';
    return langs.first;
  }

  // Behaviour
  OpenReferencesIn openReferencesIn = OpenReferencesIn.preview;
  bool fetchSefaria = true;
  bool celebrateFinish = true;
  bool celebrateSiyum = true;

  /// The daily-learning programs on the Today page, by calendar id. Null
  /// until the reader has chosen: then [defaultFollowing].
  List<String>? following;
  static const defaultFollowing = ['dafyomi', 'mishnayomi', 'kitzurshulchanaruch', 'rambam1', 'chofetzchaim'];
  List<String> get followed => following ?? defaultFollowing;

  /// How many days of the followed learning (today first) to keep on the
  /// device ahead of time; 0 is off. See state/prefetch.dart.
  int prefetchDays = 3;
  static const prefetchChoices = [0, 3, 7, 14];

  /// Whether downloaded volumes are checked for updates when the app opens,
  /// at most once a day (state/updates.dart). Checking fetches no files.
  bool checkUpdates = true;

  /// Whether what a check finds is applied at once, as a download job,
  /// rather than offered in a banner (state/updates.dart).
  bool autoUpdate = true;

  /// Whether pages opened while reading are kept on the device, as a
  /// download is, and how many megabytes of them (0: no limit) before the
  /// ones read longest ago are let go. Downloads never count against it.
  bool keepReading = true;
  int readingLimitMb = 0;
  static const readingLimitChoices = [0, 500, 1024, 2048];

  /// Daily reminders (state/reminder_service.dart), Android and iOS only:
  /// calendar id → minutes after midnight, for a reminder of that
  /// programme's or schedule's reading of the day.
  Map<String, int> reminderTimes = {};

  /// "Remind me if I haven't learned by…", minutes after midnight; null off.
  int? remindIfNotLearnedBy;

  /// No reminders on Shabbos and Yom Tov (core/rest_days.dart), and none
  /// after noon the day before.
  bool quietOnRestDays = true;

  /// E-ink: asked for on a device that does not announce itself as one
  /// (the Kindle launcher does); applies at the next start.
  bool einkPreferred = false;

  /// E-ink: page turns between full, flashing refreshes; 0 is never.
  int einkRefreshEvery = 6;
  static const einkRefreshChoices = [0, 3, 6, 10, 20];

  /// Web only: the origin of the OpenScroll proxy, when it is not this one.
  String proxyBase = '';

  // ── Learn mode (core/learn_model.dart) ──
  LearnMechanic learnMechanic = LearnMechanic.count;

  /// Readings before a word is eligible to lose its gloss.
  int learnHideAfter = 5;
  static const learnHideAfterRange = (1, 15);

  /// Count mechanic: the share of eligible words that go per further reading.
  double learnHideRate = 0.5;

  /// Credit for reading another form of the same root.
  double learnLemmaWeight = 0.5;

  /// Glosses drawn on the Tzuras HaDaf page, over each printed word.
  bool learnOnDaf = false;

  /// The traditional page's one-time hint on how it zooms has been shown.
  bool dafZoomHintSeen = false;

  /// Learn progress synced across devices through the Learn server.
  bool learnSync = true;

  /// The deployment that serves /learn (deploy/cloudflare). Empty: on the web
  /// the proxy (or this site), natively [defaultLearnServer].
  String learnServer = '';
  static const defaultLearnServer = String.fromEnvironment('OPENSCROLL_LEARN_SERVER');

  /// Where Learn requests go: an origin, or empty for this page's own.
  String learnBase({required bool web}) {
    if (learnServer.isNotEmpty) return learnServer;
    if (web) return proxyBase;
    return normaliseProxy(defaultLearnServer);
  }

  /// Learn together: the name and colour a partner sees, and (for a native
  /// app, which has no site of its own) the OpenScroll site that pairs the
  /// two devices. Empty server: this site on the web, else the build's
  /// default (see core/together_signalling.dart).
  String togetherName = '';
  int togetherColor = 0;
  String togetherServer = '';

  static const fontScaleRange = (0.8, 1.8);
  static const columnRange = (480.0, 1200.0);

  ViewMode viewModeFor(Category? category) {
    final saved = ViewMode.parse(viewModes[category?.id ?? '']);
    if (category == null) return viewModes.containsKey('') ? saved : ViewMode.interlinear;
    if (!viewModes.containsKey(category.id)) return category.modeFor(ViewMode.interlinear);
    return category.modeFor(saved);
  }

  void setViewMode(Category? category, ViewMode mode) {
    viewModes[category?.id ?? ''] = mode.name;
    save();
  }

  RenderOptions renderOptions(ViewMode mode, {required bool inlineNotesShelf}) => RenderOptions(
        // Learn draws the Hebrew page; its glosses are a pass of their own.
        mode: switch (mode) {
          ViewMode.tzurasHadaf => 'translation',
          ViewMode.learn => 'hebrew',
          _ => mode.name,
        },
        italics: italics,
        bold: bold,
        footnotes: footnotes,
        inlineNotes: inlineNotes && inlineNotesShelf,
        sourceLinks: sourceLinks,
        translationSeparator: translationSeparator,
        showIntros: showIntros,
      );

  void update(void Function(Settings s) change) {
    change(this);
    save();
  }

  /// A change shown at once but not yet written, for a control being
  /// dragged: [save] when the drag ends.
  void preview(void Function(Settings s) change) {
    change(this);
    notifyListeners();
  }

  void save() {
    _prefs.setString(_key, jsonEncode(_toJson()));
    notifyListeners();
  }

  Map<String, dynamic> _toJson() => {
        'theme': theme.name,
        'uiLanguage': uiLanguage.name,
        'warmth': warmth,
        'highlightColor': highlightColor,
        'customColors': customColors,
        'fontScale': fontScale,
        'lineHeight': lineHeight,
        'columnWidth': columnWidth,
        'italics': italics,
        'bold': bold,
        'footnotes': footnotes,
        'inlineNotes': inlineNotes,
        'sourceLinks': sourceLinks,
        'translationSeparator': translationSeparator,
        'showIntros': showIntros,
        'translationCard': translationCard,
        'justify': justify,
        'statementBreakdown': statementBreakdown,
        'statementColors': statementColors,
        'statementSingleColor': statementSingleColor,
        'statementSameColor': statementSameColor,
        'subnotes': subnotes.name,
        'dafLightCommentaries': dafLightCommentaries,
        'dafMarginNotes': dafMarginNotes,
        'dafHiddenCommentaries': {for (final e in dafHiddenCommentaries.entries) e.key: e.value.toList()},
        'dafHiddenNotes': {for (final e in dafHiddenNotes.entries) e.key: e.value.toList()},
        'displayOpen': displayOpen,
        'wholeAmud': wholeAmud,
        'nativeChrome': nativeChrome,
        'look': look.name,
        'viewModes': viewModes,
        'shelfLang': shelfLang,
        'openReferencesIn': openReferencesIn.name,
        'fetchSefaria': fetchSefaria,
        'celebrateFinish': celebrateFinish,
        'celebrateSiyum': celebrateSiyum,
        'proxyBase': proxyBase,
        'togetherName': togetherName,
        'togetherColor': togetherColor,
        'togetherServer': togetherServer,
        'following': following,
        'prefetchDays': prefetchDays,
        'checkUpdates': checkUpdates,
        'autoUpdate': autoUpdate,
        'keepReading': keepReading,
        'readingLimitMb': readingLimitMb,
        'reminderTimes': reminderTimes,
        'remindIfNotLearnedBy': remindIfNotLearnedBy,
        'quietOnRestDays': quietOnRestDays,
        'learnMechanic': learnMechanic.name,
        'learnHideAfter': learnHideAfter,
        'learnHideRate': learnHideRate,
        'learnLemmaWeight': learnLemmaWeight,
        'learnOnDaf': learnOnDaf,
        'dafZoomHintSeen': dafZoomHintSeen,
        'learnSync': learnSync,
        'learnServer': learnServer,
        'einkPreferred': einkPreferred,
        'einkRefreshEvery': einkRefreshEvery,
      };

  void _load() {
    final raw = _prefs.getString(_key);
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      T read<T>(String k, T fallback) => j[k] is T ? j[k] as T : fallback;
      double num_(String k, double fallback) => (j[k] as num?)?.toDouble() ?? fallback;
      theme = AppTheme.values.firstWhere((t) => t.name == j['theme'], orElse: () => AppTheme.system);
      // By name, or by language code ('he', 'yi', 'en') as a test may seed it.
      uiLanguage = switch (j['uiLanguage']) {
        'en' => UiLanguage.english,
        'he' => UiLanguage.hebrew,
        'yi' => UiLanguage.yiddish,
        final v => UiLanguage.values.firstWhere((t) => t.name == v, orElse: () => UiLanguage.system),
      };
      warmth = num_('warmth', 0).clamp(0, 1);
      highlightColor = read('highlightColor', highlightColor);
      // Each colour on its own, so one bad value costs only that colour;
      // and opaque, as a page with see-through paper would show the app's
      // black behind it.
      final custom = j['customColors'];
      customColors = {
        for (final MapEntry(:key, :value) in defaultCustomColors.entries)
          key: custom is Map && custom[key] is int ? (custom[key] as int) | 0xFF000000 : value,
      };
      fontScale = num_('fontScale', 1).clamp(fontScaleRange.$1, fontScaleRange.$2);
      lineHeight = num_('lineHeight', 1.7).clamp(1.3, 2.2);
      columnWidth = num_('columnWidth', 720).clamp(columnRange.$1, columnRange.$2);
      italics = read('italics', true);
      bold = read('bold', true);
      footnotes = read('footnotes', true);
      inlineNotes = read('inlineNotes', true);
      sourceLinks = read('sourceLinks', true);
      translationSeparator = read('translationSeparator', true);
      showIntros = read('showIntros', true);
      translationCard = read('translationCard', true);
      justify = read('justify', true);
      statementBreakdown = read('statementBreakdown', false);
      // Each on its own, as the custom colours are, and opaque: a see-through
      // colour would leave the band's strength to whatever it was mixed at.
      final colours = j['statementColors'];
      statementColors = {
        for (final MapEntry(:key, :value) in defaultStatementColors.entries)
          key: colours is Map && colours[key] is int ? (colours[key] as int) | 0xFF000000 : value,
      };
      statementSingleColor = read('statementSingleColor', false);
      final same = j['statementSameColor'];
      statementSameColor = same is int ? same | 0xFF000000 : defaultStatementSameColor;
      dafLightCommentaries = read('dafLightCommentaries', true);
      dafMarginNotes = read('dafMarginNotes', true);
      Map<String, Set<String>> kinds(Object? v) => {
            if (v is Map)
              for (final e in v.entries)
                if (e.value is List) '${e.key}': {for (final k in e.value as List) '$k'},
          };
      dafHiddenCommentaries = kinds(j['dafHiddenCommentaries']);
      dafHiddenNotes = kinds(j['dafHiddenNotes']);
      displayOpen = {
        for (final e in ((j['displayOpen'] as Map?) ?? const {}).entries)
          if (e.value is bool) '${e.key}': e.value as bool,
      };
      wholeAmud = read('wholeAmud', false);
      nativeChrome = read('nativeChrome', true);
      subnotes = SubnoteMode.values.firstWhere((m) => m.name == j['subnotes'], orElse: () => SubnoteMode.inline);
      look = ReadingLook.values.firstWhere((l) => l.name == j['look'], orElse: () => ReadingLook.print);
      viewModes = (j['viewModes'] as Map?)?.map((k, v) => MapEntry('$k', '$v')) ?? {};
      shelfLang = (j['shelfLang'] as Map?)?.map((k, v) => MapEntry('$k', '$v')) ?? {};
      following = (j['following'] as List?)?.map((e) => '$e').toList();
      openReferencesIn = OpenReferencesIn.values.firstWhere((o) => o.name == j['openReferencesIn'], orElse: () => OpenReferencesIn.preview);
      fetchSefaria = read('fetchSefaria', true);
      celebrateFinish = read('celebrateFinish', true);
      celebrateSiyum = read('celebrateSiyum', true);
      proxyBase = read('proxyBase', '');
      togetherName = read('togetherName', '');
      togetherColor = read('togetherColor', 0);
      togetherServer = read('togetherServer', '');
      final days = (j['prefetchDays'] as num?)?.toInt() ?? 3;
      prefetchDays = prefetchChoices.contains(days) ? days : 3;
      checkUpdates = read('checkUpdates', true);
      autoUpdate = read('autoUpdate', true);
      keepReading = read('keepReading', true);
      final limit = (j['readingLimitMb'] as num?)?.toInt() ?? 0;
      readingLimitMb = readingLimitChoices.contains(limit) ? limit : 0;
      bool minutes(Object? v) => v is int && v >= 0 && v < 24 * 60;
      reminderTimes = {
        for (final e in ((j['reminderTimes'] as Map?) ?? const {}).entries)
          if (minutes(e.value)) '${e.key}': e.value as int,
      };
      remindIfNotLearnedBy = minutes(j['remindIfNotLearnedBy']) ? j['remindIfNotLearnedBy'] as int : null;
      quietOnRestDays = read('quietOnRestDays', true);
      learnMechanic = LearnMechanic.values.firstWhere((m) => m.name == j['learnMechanic'], orElse: () => LearnMechanic.count);
      learnHideAfter = ((j['learnHideAfter'] as num?)?.toInt() ?? 5).clamp(learnHideAfterRange.$1, learnHideAfterRange.$2);
      learnHideRate = num_('learnHideRate', 0.5).clamp(0.1, 1);
      learnLemmaWeight = num_('learnLemmaWeight', 0.5).clamp(0, 1);
      learnOnDaf = read('learnOnDaf', false);
      dafZoomHintSeen = read('dafZoomHintSeen', false);
      learnSync = read('learnSync', true);
      learnServer = read('learnServer', '');
      einkPreferred = read('einkPreferred', false);
      final every = (j['einkRefreshEvery'] as num?)?.toInt() ?? 6;
      einkRefreshEvery = einkRefreshChoices.contains(every) ? every : 6;
    } catch (e) {
      debugPrint('OpenScroll: settings unreadable, using defaults ($e)');
    }
  }

  /// Normalises a proxy address to an origin with no trailing slash.
  static String normaliseProxy(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return '';
    final withScheme = RegExp('^https?://', caseSensitive: false).hasMatch(trimmed) ? trimmed : 'https://$trimmed';
    final uri = Uri.tryParse(withScheme);
    if (uri == null || uri.host.isEmpty) return '';
    return '${uri.origin}${uri.path}'.replaceFirst(RegExp(r'/+$'), '');
  }
}
