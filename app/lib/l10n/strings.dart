import 'package:material_ui/material_ui.dart';

import '../core/catalog.dart';
import '../core/schedules.dart';
import '../core/together_signalling.dart' show TogetherFailure;
import '../render/model.dart' show StatementType;
import '../state/settings.dart';

/// The interface's words, in English, Hebrew and Yiddish.
///
/// One abstract class, one implementation per language: a string added here
/// and not translated is a compile error, not a blank on someone's screen.
/// The books keep their own languages; only the interface changes.
abstract class S {
  const S();

  static const S en = SEn();
  static const S he = SHe();
  static const S yi = SYi();

  /// The strings for the locale the app is showing (see app.dart).
  static S of(BuildContext context) => forCode(Localizations.maybeLocaleOf(context)?.languageCode);

  static S forCode(String? code) => switch (code) {
        'he' => he,
        'yi' => yi,
        _ => en,
      };

  /// For code that runs before the app's localizations exist (the splash).
  static S forSetting(UiLanguage language) => switch (language) {
        UiLanguage.english => en,
        UiLanguage.hebrew => he,
        UiLanguage.yiddish => yi,
        UiLanguage.system => forCode(WidgetsBinding.instance.platformDispatcher.locale.languageCode),
      };

  String get code;
  bool get rtl => code != 'en';

  // ── Common ────────────────────────────────────────────────────────────────
  String get retry;
  String get tryAgain;
  String get cancel;
  String get save;
  String get delete;
  String get close;
  String get back;
  String get continueLabel;
  String get edit;
  String get clear;
  String get change;
  String get account;
  String get settings;
  String get onThisDevice;
  String get contents;
  String get introduction;
  String get frontMatter;
  String get search;
  String get notes;
  String books(int n);
  String volumes(int n);
  String volumeLabel(String label);

  // ── Dates ─────────────────────────────────────────────────────────────────
  /// [weekday] as DateTime.weekday (1 Monday … 7 Sunday).
  String weekday(int weekday);
  String weekdayShort(int weekday);
  String month(int month);
  String monthShort(int month);

  /// "THURSDAY · 19 NOVEMBER" (already in the case the masthead prints).
  String mastheadDate(DateTime d);
  String shortDate(DateTime d) => '${weekdayShort(d.weekday)} ${d.day} ${monthShort(d.month)}';
  String longDate(DateTime d) => '${shortDate(d)} ${d.year}';
  String get justNow;
  String minutesAgo(int n);
  String hoursAgo(int n);
  String daysAgo(int n);

  // ── Catalog names ─────────────────────────────────────────────────────────
  String shelfTitle(Category c);
  String shelfDescription(Category c);

  /// A daily-learning program's name, by its calendar id.
  String program(String type, String fallback);
  String viewMode(ViewMode m);
  String language(String lang);
  String unitOne(UnitKind k);
  String unitMany(UnitKind k);
  String unitCount(UnitKind k, int n);

  // ── Shell ─────────────────────────────────────────────────────────────────
  String get navToday;
  String get navLibrary;
  String get navSaved;
  String get accountAndSettings;

  // ── Today ─────────────────────────────────────────────────────────────────
  String get today;
  String get dailyLearning;
  String learnedOf(int total);
  String get chooseToBuild;
  String get nothingScheduled;
  String following(int n, int total);
  String followingWithSchedules(int n, int total, int schedules);
  String get continueCaps;
  String get yourSchedulesCaps;
  String get paused;
  String get newSchedule;
  String get whatDoYouLearn;
  String get markLearned;
  String get markNotLearned;
  String get scheduleTooltip;
  String owed(int n);
  String finding(String reference);

  // ── Library ───────────────────────────────────────────────────────────────
  String get library;
  String get findBookHint;
  String get nothingByThatName;
  String get tryAnotherSpelling;

  // ── ArtScroll links (pasted or shared; ui/open_link.dart) ────────────────
  String get pasteLink;
  String get pasteLinkHint;
  String get openPastedLink;
  String get openLinkFromClipboard;
  String get openingLink;
  String get linkNotArtScroll;
  String get linkUnsupported;
  String get linkUnreadable;
  String get linkBookUnknown;
  String get edition;
  String get scrollLeft;
  String get scrollRight;
  String spineLabel(String title, int vols, bool offline);
  String get noSuchShelf;

  // ── Book page and contents ────────────────────────────────────────────────
  String get bookNotFound;
  String get bookNotFoundMessage;
  String get startReading;
  String get continueReading;
  String get download;
  String get downloadAll;

  /// Download all, from a shelf: asked first, as it may be many volumes.
  String downloadAllTitle(String what);
  String downloadAllMessage(int vols);
  String get downloadAllChecking;
  String get downloadAllNone;
  String downloadAllQueued(int vols);
  String get downloadEverything;
  String get downloadEverythingTitle;
  String downloadEverythingMessage(int vols);
  String downloadCheckingCount(int done, int total);
  String get waitingForConnection;
  String booksToGo(int n);
  String moreWaiting(int n);
  String get stopAll;
  String downloadVolume(String label);
  String get contentsCaps;
  String get notInLibrary;
  String get notInLibraryMessage;
  String get readFreeEdition;
  String get contentsFailed;
  String get goToDaf;
  String noDaf(String daf);
  String pages(int n);
  String amudimRead(int total);
  String amudSemantics(String label, bool read, bool today);

  // ── Reader ────────────────────────────────────────────────────────────────
  String get readerModeOff;
  String get readerModeOn;
  String get readerModeMoved;
  String get pageExtras;
  String get bookmarkRemoved;
  String bookmarked(String place);
  String finishedToday(String program);
  String get volumeCouldNotOpen;
  String get sectionDidntLoad;
  String get searchShortcut;
  String get toLibrary;
  String get copyPassage;
  String get passageCopied;
  String get readerModeStart;
  String get readerModeStop;
  String get readAlong;
  String get readAlongStop;
  String readAlongDownloading(int percent);
  String get readAlongPreparing;
  String get readAlongNoText;
  String get readAlongStart;
  String get readAlongFollowing;
  String get readAlongOffText;
  String get readAlongPaused;
  String get readAlongEngine;
  String get readAlongCopyReport;
  String get readAlongShareRecording;
  String get readAlongUseCpu;
  String get readAlongUseAne;
  String get textAndView;

  /// The free Vilna edition has the printed page and nothing else.
  String get vilnaOnly;
  String openInEdition(String language);
  String get editionNotOwned;
  String get studyAids;
  String get noneShown;
  String get bookmark;
  String get removeBookmark;
  String get bookmarkThisPlace;
  String get view;
  String get size;
  String get look;
  String get print;
  String get modern;
  String get moreReadingSettings;
  String notesTitle(String section);
  String get allNotes;
  String get printTitle;
  String get printRestDays;
  String get printSchedule;
  String get printRestDaysIntro;
  String get printScheduleIntro;
  String get printNotes;
  String get printBookmark;
  String get printMiniBook;
  String get printMake;
  String get printSave;
  String printPages(int n);
  String printWorking(int done, int total);
  String get printNothing;
  String printSkipped(String what);
  String printSaved(String path);
  String get printDownloaded;
  String printFailed(Object error);
  String printYearFrom(String date);
  String get printCut;
  String get citation;
  String get passageFailed;
  String get noPreview;
  String get sefaria;
  String get openLink;
  String get goToPassage;
  String get searchHint;
  String get thisVolume;
  String get thisBook;
  String get everything;
  String passagesIn(int hits, int volumes);
  String get searchOffline;
  String notDownloaded(int n);
  String get entireLibrary;
  String get allTheseWords;
  String get exactPhrase;
  String get anyOfTheseWords;
  String get searchTranslation;
  String get searchOriginal;
  String get searchLibraryHint;
  String searchLibraryCount(int n);
  String get searchLibraryOffline;
  String searchLibraryFailed(String message);
  String get notInYourLibrary;
  String get loadMoreResults;
  String get closeEsc;
  String get noCounterpart;
  String get readerMode;
  String get segment;
  String get previous;
  String get next;
  String get leaveReaderMode;
  String get readerModeSegment;
  String get backTo;
  String pdfFailed(Object error);
  String get dafFailed;
  String get mishnahFailed;
  String get zoomIn;
  String get zoomOut;
  String get fitPage;
  String get previousAmud;
  String get nextAmud;
  String get zoomHintTouch;
  String get zoomHintMouse;
  String get stopTracking;
  String readingSemantics(String program, String reference, int percent, bool finished);
  String dafSemantics(String daf, int percent);
  String get siyumCaps;
  String get finishedMesechta;
  String get sections;
  String volumeWord(int n);

  // ── Settings ──────────────────────────────────────────────────────────────
  String get languageRow;
  String get languageSystem;
  String get artscrollAccount;
  String get appearance;
  String get theme;
  String get themeAuto;
  String get themeLight;
  String get themeDark;
  String get themeCustom;
  String get customBackground;
  String get customText;
  String get customAccent;
  String get customAccent2;
  String get hexColour;
  String get resetColours;
  String get apply;

  /// Body text against the page falls short of 4.5:1 ([ratio] as "3.2").
  String lowContrast(String ratio);
  String get readingStyle;
  String get readingStyleHelp;
  String get paperWarmth;
  String get cool;
  String get ember;
  String get highlight;
  String get highlightColour;
  String get text;
  String get lineSpacing;
  String get columnWidth;
  String get justify;
  String get boldQuoted;
  String get italics;
  String get footnoteMarkers;
  String get notesUnderPassage;
  String get notesUnderPassageHelp;
  String get citations;
  String get editorialIntros;
  String get ruleBetween;
  String get reading;
  String get citationsOpenIn;
  String get preview;
  String get reader;
  String get citationsHelp;
  String get translationTooltip;

  /// The head of the margin's notes in the Vilna page's tooltip, with how
  /// many there are, so a collapsed list still says what it holds.
  String marginNotes(int n);
  String get sefariaPreviews;
  String get sefariaHelp;
  String get celebrateDay;
  String get celebrateSiyum;
  String get storage;
  String get proxy;
  String get about;
  String get aboutText;
  String get licenses;
  String get smallerText;
  String get largerText;
  String get connecting;
  String unreachable(bool needsProxy);
  String indexing(String volume);
  String get notConnected;
  String accountStatusFailed(Object error);
  String get linkedTo;
  String get useDifferentAccount;
  String get signOut;
  String get linkPrompt;
  String get email;
  String get password;
  String get cardNumber;
  String get cardHelp;
  String get linkAccount;
  String get proxyHelp;
  String get proxyAddress;
  String get usingThisSite;
  String proxySet(String value);

  // ── Downloads ─────────────────────────────────────────────────────────────
  String get offline;
  String get offlineIntro;
  String get queue;
  String get removeEverything;
  String get removeEverythingMessage;
  String get removeAll;
  String get nothingDownloaded;
  String get nothingDownloadedMessage;
  String get removeFromDevice;
  String get browseLibrary;
  String readingContents(int done, int total);
  String files(int done, int total, int failed);

  /// A download's second phase: diagrams, and what its citations cite.
  String extras(int done, int total);
  String get stopped;
  String incomplete(int volumes, int files);
  String get done;
  String get stop;
  String get dismiss;

  // Subscription (state/ownership.dart).
  String get subscriptionEnded;
  String subscriptionEndedMessage(String date);
  String get checkAgain;
  String subscriptionGraceBanner(String date, String until);
  String get subscriptionSection;
  String get noSubscription;

  /// Over the section that stands where Subscription does for an account that
  /// holds nothing by subscription, and its first row when that is all of it.
  String get ownedSection;
  String get ownedWhole;
  String get ownedWholeHelp;
  String subscriptionPlan(String plans);
  String subscriptionPeriodEnds(String date);
  String subscriptionEndedOn(String date);
  String subscriptionGrace(String until);
  String subscriptionBooks(int subscribed);
  String subscriptionLastChecked(String when);
  String get subscriptionNeverChecked;
  String get subscriptionCheckHelp;

  // ── Offline shelves ───────────────────────────────────────────────────────
  String storageOnDevice(String size);
  String storageAllowed(String size);
  String legendDownloaded(String size);
  String legendKept(String size);
  String get showFilter;
  String get filterAll;
  String get filterDownloaded;
  String get filterFromReading;
  String shelfComplete(int done, int total);

  /// A spine's accessible name on the Offline shelves.
  String spineStored(String title, int percent);
  String bookStored(int vols, int percent);
  String get volDownloaded;
  String volKept(int percent);
  String get volMissing;
  String downloadRest(int vols);
  String get checkForUpdates;

  // Kindle updates (eink/kindle_update.dart).
  String get updateReady;
  String get updateLater;
  String get updateRestart;

  /// A new version found and not yet fetched, and the button that fetches and
  /// installs it (Android; the desktop has it ready by itself).
  String updateAvailable(String version);
  String get updateInstall;
  String appVersion(String version, int build);
  String get updateChecking;
  String get updateUpToDate;
  String updateDownloading(int percent);
  String updateReadyBuild(int build);
  String updateFailed(String why);
  String get updateHelp;

  /// The Offline page's banner after a check (state/updates.dart).
  String updatesAvailable(int n);
  String get updateAll;
  String get update;
  String get checkingForUpdates;
  String get upToDate;

  /// A downloaded volume's line when an update is waiting for it.
  String get volUpdateAvailable;
  String get checkUpdatesOnLaunch;
  String get checkUpdatesHelp;
  String get autoUpdate;
  String get autoUpdateHelp;
  String get openBook;
  String get remove;
  String removeBook(String title);
  String get removeBookMessage;
  String get keepPagesRead;

  /// Under "Keep pages I read": the limit, or null for none.
  String keepLimit(String? limit);
  String get keepOff;
  String get readingLimit;
  String get noLimit;
  String get prefetchTitle;
  String get einkSection;
  String get einkMode;
  String get einkModeHelp;
  String get einkRefresh;
  String get einkRefreshHelp;
  String everyTurns(int n);
  String get exitApp;
  String get exitAppHelp;
  String get frontlight;
  String get refreshScreen;
  String get wifiOn;
  String get wifiOff;
  String battery(int percent, bool charging);
  String get prefetchHelp;
  String get off;
  String nextDays(int n);

  // ── Reminders and the home-screen widget ─────────────────────────────────
  String get reminders;
  String get remindIfNotLearned;
  String get remindIfNotLearnedHelp;
  String get readingReminderHelp;
  String get quietOnRestDays;
  String get quietOnRestDaysHelp;
  String get remindersDenied;
  String get remindersChannel;
  String get reminderTapToOpen;
  String get notYetLearned;
  String get allLearnedToday;
  String get widgetOpenApp;
  String reviewsOwed(int n);
  String readyOffline(int n);

  // ── Saved ─────────────────────────────────────────────────────────────────
  String get savedTitle;
  String get savedRemoved;
  String get undo;
  String get bookmarks;
  String savedCount(int n);
  String get noBookmarks;
  String get noBookmarksMessage;
  String get addNote;
  String get history;
  String get nothingRead;
  String get nothingReadMessage;
  String get noteHint;

  // ── Sync, highlights, notes ───────────────────────────────────────────────
  String get removeHighlight;
  String get highlighted;
  String get highlights;
  String get noteLabel;
  String get editNote;
  String get noteSaved;
  String get ribbon;
  String get ribbons;
  String get ribbonPage;
  String get ribbonRemove;
  String get tags;
  String get savedAll;
  String get savedAllTags;
  String get savedNothingMatches;
  String get noSaved;
  String get noSavedMessage;
  String get syncTitle;
  String get syncExplain;
  String get syncLocalOnly;
  String get syncNow;
  String get syncing;
  String get syncNever;
  String get syncOffline;
  String syncedAt(String ago);
  String syncPending(int n);
  String syncFailed(String error);

  // ── Schedules ─────────────────────────────────────────────────────────────
  String get scheduleGone;
  String contentsUnavailable(Object error);
  String progressLearned(int percent, int done, int total);
  String get pausedLower;
  String get streak;
  String get finishes;
  String get behind;
  String perDay(int n);
  String learnLabel(String label);
  String get pause;
  String get resume;
  String owedTitle(int n);
  String get calendar;
  String get finishedMazelTov;
  String get nothingInWeeks;
  String get showMoreWeeks;
  String deleteTitle(String name);
  String get deleteScheduleMessage;
  String get missed;
  String get editSchedule;
  String get book;
  String get stepBy;
  String rangeLabel(int count, int total, UnitKind k);
  String get noContentsYet;
  String noUnits(UnitKind k);
  String get from;
  String get to;
  String get pace;
  String get soMuchADay;
  String get finishByDate;
  String get fewer;
  String get more;
  String unitsADay(UnitKind k);
  String get finishBy;
  String get days;
  String get start;
  String get learnOn;
  String get daysOff;
  String get addDayOff;
  String get ifMissed;
  String get keepDates;
  String get pushForward;
  String get keepDatesHelp;
  String get pushForwardHelp;
  String get name;
  String get hebrewNameOptional;
  String get noLearningDays;
  String planSpan(String from, String to, int days);
  String firstPortion(String label);
  String get createSchedule;
  String get whichBookHint;
  String get addToCalendar;
  String get next30Days;
  String get untilFinish;
  String calendarSaved(String path);
  String get calendarDownloaded;
  String calendarFailed(Object error);
  String get nothingToExport;

  // ── Celebrations and boot ─────────────────────────────────────────────────
  String get loading;
  String couldNotStart(Object error);
  String get installApp;

  // ── Chazarah and stats ────────────────────────────────────────────────────
  String get chazarah;
  String get chazarahCaps;

  /// A review's distance from the learning: "1 week", "3 days".
  String spacingLabel(int days);
  String get wholeReview;
  String lateBy(int days);
  String get skip;
  String skipHeld(int n);
  String get chazarahPlans;
  String get chazarahHelp;
  String get noProgrammes;
  String get chazarahOff;
  String get reviewEachPortion;
  String get reviewEachHelp;
  String get addInterval;
  String get resetDefault;
  String get reviewWhole;
  String get reviewWholeHelp;
  String get stats;
  String get statsShort;
  String get thisWeek;
  String get thisMonth;
  String get currentStreak;
  String get longestStreak;

  /// Reading time: "1 h 20 m", "12 m".
  String duration(int seconds);
  String daysCount(int n);
  String get readingTime;
  String get readingTimeHelp;
  String get mostRead;
  String get completed;
  String portions(int n);
  String reviewsDoneCount(int n);
  String paceLine(String what, String date);
  String onPlan(String date);
  String daysOf(int n, int of);
  String perWeek(String n, String units);
  String get noPace;
  String get siyumim;
  String get noSiyumim;
  // ── Statements and iyunim ─────────────────────────────────────────────────
  String statementType(StatementType t);
  String get statementBreakdown;
  String get statementBreakdownHelp;
  String get statementColours;
  String get singleColour;
  String get singleColourName;
  String get sugyaOutline;
  String get outlineEmpty;
  String get newSugya;
  String get continuedStatement;
  String get subnotesTitle;
  String get subnotesHelp;
  String subnoteMode(SubnoteMode m);

  // ── Tzuras HaDaf: what is on the page, the whole amud, screen readers ────
  String get onThePage;
  String get dafLightCommentaries;
  String get dafShowMarginNotes;
  String get dafTogglesHelp;
  String get dafCommentaries;
  String get dafAnnotations;
  String get dafNothingLinked;

  /// `bav` or `yer`: the Talmud a page's choices are kept for.
  String dafShelfName(String shelf);
  String get wholeAmud;
  String get wholeAmudHelp;
  String get nativeChrome;
  String get nativeChromeHelp;
  String amudPanelTitle(String label);
  String get amudNoTranslation;
  String get gemaraRegion;
  String get yourMarks;
  // ── Learn together ─────────────────────────────────────────────────────────
  String get togetherTitle;
  String get togetherIntro;
  String get togetherPrivacy;
  String get togetherYourName;
  String get togetherYourColour;
  String get togetherHost;
  String get togetherJoin;
  String get togetherCodeLabel;
  String get togetherShareCode;
  String togetherShareText(String code);
  String get togetherWaiting;
  String get togetherConnecting;
  String togetherWith(String name);
  String get togetherPartner;
  String get togetherRelayed;
  String get togetherDirect;
  String get togetherFollow;
  String get togetherFollowHelp;
  String get togetherGoToPartner;
  String get togetherBring;
  String get togetherBrought;
  String get togetherLeave;
  String get togetherEnded;
  String togetherMoved(String name, String place);
  String togetherAsks(String name, String place);
  String get togetherGo;
  String get togetherNotNow;
  String get togetherServer;
  String get togetherServerHelp;
  String togetherFailure(TogetherFailure f);
}

// ═════════════════════════════════════════════════════════════════════════════
// English
// ═════════════════════════════════════════════════════════════════════════════

class SEn extends S {
  const SEn();

  @override
  String get code => 'en';

  String _n(int n, String one, String many) => '$n ${n == 1 ? one : many}';

  @override
  String get retry => 'Retry';
  @override
  String get tryAgain => 'Try again';
  @override
  String get cancel => 'Cancel';
  @override
  String get save => 'Save';
  @override
  String get delete => 'Delete';
  @override
  String get close => 'Close';
  @override
  String get back => 'Back';
  @override
  String get continueLabel => 'Continue';
  @override
  String get edit => 'Edit';
  @override
  String get clear => 'Clear';
  @override
  String get change => 'Change';
  @override
  String get account => 'Account';
  @override
  String get settings => 'Settings';
  @override
  String get onThisDevice => 'On this device';
  @override
  String get contents => 'Contents';
  @override
  String get introduction => 'Introduction';
  @override
  String get frontMatter => 'Front matter';
  @override
  String get search => 'Search';
  @override
  String get notes => 'Notes';
  @override
  String books(int n) => _n(n, 'book', 'books');
  @override
  String volumes(int n) => _n(n, 'volume', 'volumes');
  @override
  String volumeLabel(String label) => 'Vol. $label';

  static const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Shabbos', 'Sunday'];
  static const _weekdaysShort = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Shabbos', 'Sun'];
  static const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

  @override
  String weekday(int w) => _weekdays[w - 1];
  @override
  String weekdayShort(int w) => _weekdaysShort[w - 1];
  @override
  String month(int m) => _months[m - 1];
  @override
  String monthShort(int m) => _months[m - 1].substring(0, 3);
  @override
  String mastheadDate(DateTime d) => '${weekday(d.weekday)}, ${d.day} ${month(d.month)}';
  @override
  String get justNow => 'just now';
  @override
  String minutesAgo(int n) => '$n min ago';
  @override
  String hoursAgo(int n) => '$n h ago';
  @override
  String daysAgo(int n) => '$n d ago';

  @override
  String shelfTitle(Category c) => c.title;
  @override
  String shelfDescription(Category c) => c.description;
  @override
  String program(String type, String fallback) => fallback;
  @override
  String viewMode(ViewMode m) => m.label;
  @override
  String language(String lang) => languageName(lang);
  @override
  String unitOne(UnitKind k) => k.one;
  @override
  String unitMany(UnitKind k) => k.many;
  @override
  String unitCount(UnitKind k, int n) => '$n ${n == 1 ? k.one.toLowerCase() : k.many.toLowerCase()}';

  @override
  String get navToday => 'Today';
  @override
  String get navLibrary => 'Library';
  @override
  String get navSaved => 'Saved';
  @override
  String get accountAndSettings => 'Account and settings';

  @override
  String get today => 'Today';
  @override
  String get dailyLearning => 'Daily learning';
  @override
  String learnedOf(int total) => ' of $total learned';
  @override
  String get chooseToBuild => 'Choose what you learn to build your seder.';
  @override
  String get nothingScheduled => 'Nothing scheduled for this day.';
  @override
  String following(int n, int total) => 'Following $n of $total · Choose';
  @override
  String followingWithSchedules(int n, int total, int schedules) => 'Following $n of $total + $schedules of your own · Choose';
  @override
  String get continueCaps => 'Continue';
  @override
  String get yourSchedulesCaps => 'Your schedules';
  @override
  String get paused => 'Paused';
  @override
  String get newSchedule => 'New schedule';
  @override
  String get whatDoYouLearn => 'What do you learn?';
  @override
  String get markLearned => 'Mark as learned';
  @override
  String get markNotLearned => 'Mark as not learned';
  @override
  String get scheduleTooltip => 'Schedule';
  @override
  String owed(int n) => '$n owed';
  @override
  String finding(String reference) => 'Finding $reference…';

  @override
  String get library => 'Library';
  @override
  String get findBookHint => 'Find a book — Berachos, Kitzur, Tehillim…';
  @override
  String get nothingByThatName => 'Nothing by that name';
  @override
  String get tryAnotherSpelling => 'Try another spelling — Shabbos, Shabbat…';
  @override
  String get pasteLink => 'Open a link';
  @override
  String get pasteLinkHint => 'Copy a link from the ArtScroll app or an email, then tap Open a link — or paste it into the search';
  @override
  String get openPastedLink => 'Open this ArtScroll link';
  @override
  String get openLinkFromClipboard => 'Open the ArtScroll link you copied';
  @override
  String get openingLink => 'Opening the link…';
  @override
  String get linkNotArtScroll => "That isn't an ArtScroll library link";
  @override
  String get linkUnsupported => 'That link is to the ArtScroll store or a web page, not a page of a book';
  @override
  String get linkUnreadable => "Couldn't tell which page that link points to";
  @override
  String get linkBookUnknown => "Couldn't find the book that link points to";
  @override
  String get edition => 'Edition';
  @override
  String get scrollLeft => 'Scroll left';
  @override
  String get scrollRight => 'Scroll right';
  @override
  String spineLabel(String title, int vols, bool offline) => '$title, ${volumes(vols)}${offline ? ', on this device' : ''}';
  @override
  String get noSuchShelf => 'No such shelf';

  @override
  String get bookNotFound => 'Book not found';
  @override
  String get bookNotFoundMessage => 'It may have been renamed in the catalog.';
  @override
  String get startReading => 'Start reading';
  @override
  String get continueReading => 'Continue';
  @override
  String get download => 'Download';
  @override
  String get downloadAll => 'Download all';
  @override
  String downloadAllTitle(String what) => 'Download all of $what?';
  @override
  String downloadAllMessage(int vols) =>
      '${volumes(vols)} not yet on this device. Only those your account can open are downloaded; they show under Downloads as they come.';
  @override
  String get downloadAllChecking => 'Checking which volumes your account can open…';
  @override
  String get downloadAllNone => 'Nothing to download: all of it is on this device already, or not in your account.';
  @override
  String downloadAllQueued(int vols) => 'Downloading ${volumes(vols)}';
  @override
  String get downloadEverything => 'Download everything';
  @override
  String get downloadEverythingTitle => 'Download your whole library?';
  @override
  String downloadEverythingMessage(int vols) =>
      '${volumes(vols)} not yet on this device. Those your account can open are downloaded, one book after another: it can take hours and many gigabytes, so best on Wi-Fi. If OpenScroll is closed it goes on from there when next opened.';
  @override
  String downloadCheckingCount(int done, int total) => 'Checking what your account can open: $done/$total';
  @override
  String get waitingForConnection => 'Waiting for a connection…';
  @override
  String booksToGo(int n) => n == 1 ? '1 book to go' : '$n books to go';
  @override
  String moreWaiting(int n) => 'And $n more waiting';
  @override
  String get stopAll => 'Stop all';
  @override
  String downloadVolume(String label) => 'Download volume $label'.trim();
  @override
  String get contentsCaps => 'Contents';
  @override
  String get notInLibrary => 'Not in your library';
  @override
  String get notInLibraryMessage => 'This edition is not on the ArtScroll account linked to this device. Switch to an edition you have, or link your account.';
  @override
  String get readFreeEdition => 'Read the free edition';
  @override
  String get contentsFailed => 'The contents could not be loaded.';
  @override
  String get goToDaf => 'Go to daf…';
  @override
  String noDaf(String daf) => 'No daf $daf in this tractate';
  @override
  String pages(int n) => _n(n, 'page', 'pages');
  @override
  String amudimRead(int total) => ' of $total amudim read';
  @override
  String amudSemantics(String label, bool read, bool today) => '$label${read ? ', read' : ''}${today ? ', today' : ''}';

  @override
  String get readerModeOff => 'Reader mode off';
  @override
  String get readerModeOn => 'Reader mode — tap to go on, double-tap to go back, hold to stop';
  @override
  String get readerModeMoved => 'Moved to the selected phrase';
  @override
  String get pageExtras => 'Extras';
  @override
  String get bookmarkRemoved => 'Bookmark removed';
  @override
  String bookmarked(String place) => 'Bookmarked $place';
  @override
  String finishedToday(String program) => 'Finished today’s $program — well done!';
  @override
  String get volumeCouldNotOpen => 'This volume could not be opened';
  @override
  String get sectionDidntLoad => 'This section didn’t load';
  @override
  String get searchShortcut => 'Search (Ctrl+F)';
  @override
  String get toLibrary => 'Library home';
  @override
  String get copyPassage => 'Copy with citation';
  @override
  String get passageCopied => 'Copied, with where it is from';
  @override
  String get readerModeStart => 'Reader mode: step phrase by phrase';
  @override
  String get readerModeStop => 'Stop reader mode';
  @override
  String get readAlong => 'Read along';
  @override
  String get readAlongStop => 'Stop reading along';
  @override
  String readAlongDownloading(int percent) => 'Downloading the read-along model… $percent%';
  @override
  String get readAlongPreparing => 'Getting ready to listen…';
  @override
  String get readAlongNoText => 'There is no Hebrew text here to read along with.';
  @override
  String get readAlongStart => 'Start reading aloud';
  @override
  String get readAlongFollowing => 'Following';
  @override
  String get readAlongOffText => 'Off the text';
  @override
  String get readAlongPaused => 'Paused';
  @override
  String get readAlongEngine => 'Read-along engine';
  @override
  String get readAlongCopyReport => 'Copy report';
  @override
  String get readAlongShareRecording => 'Share recording';
  @override
  String get readAlongUseCpu => 'Use the CPU';
  @override
  String get readAlongUseAne => 'Use the Neural Engine';
  @override
  String get textAndView => 'Text & view';
  @override
  String get vilnaOnly => 'This is the free Vilna edition: the printed page only. The other views need an edition with the text.';
  @override
  String openInEdition(String language) => 'Open in $language';
  @override
  String get editionNotOwned => 'That edition of this daf is not in your library';
  @override
  String get studyAids => 'Study aids';
  @override
  String get noneShown => 'None shown';
  @override
  String get bookmark => 'Bookmark';
  @override
  String get removeBookmark => 'Remove bookmark';
  @override
  String get bookmarkThisPlace => 'Bookmark this place';
  @override
  String get view => 'View';
  @override
  String get size => 'Size';
  @override
  String get look => 'Look';
  @override
  String get print => 'Print';
  @override
  String get modern => 'Modern';
  @override
  String get moreReadingSettings => 'More reading settings →';
  @override
  String notesTitle(String section) => 'Notes · $section';
  @override
  String get allNotes => 'All notes';
  @override
  String get printTitle => 'Print';
  @override
  String get printRestDays => 'Shabbos & Yom Tov';
  @override
  String get printSchedule => 'Schedule';
  @override
  String get printRestDaysIntro => 'The learning for the days ahead, printed to learn from without a device.';
  @override
  String get printScheduleIntro => 'A year of the schedule, to keep in your sefer.';
  @override
  String get printNotes => 'Footnotes';
  @override
  String get printBookmark => 'Bookmark';
  @override
  String get printMiniBook => 'Mini book';
  @override
  String get printMake => 'Make PDF';
  @override
  String get printSave => 'Save PDF';
  @override
  String printPages(int n) => n == 1 ? '1 page' : '$n pages';
  @override
  String printWorking(int done, int total) => 'Preparing $done of $total…';
  @override
  String get printNothing => 'Nothing is learned on these days.';
  @override
  String printSkipped(String what) => "Couldn't print $what";
  @override
  String printSaved(String path) => 'Saved to $path';
  @override
  String get printDownloaded => 'PDF downloaded';
  @override
  String printFailed(Object error) => 'Could not make the PDF: $error';
  @override
  String printYearFrom(String date) => 'Twelve months from $date';
  @override
  String get printCut => 'Cut along the dashed lines.';
  @override
  String get citation => 'Citation';
  @override
  String get passageFailed => 'The passage could not be loaded.';
  @override
  String get noPreview => 'No preview for this citation.';
  @override
  String get sefaria => 'Sefaria';
  @override
  String get openLink => 'Open link';
  @override
  String get goToPassage => 'Go to passage';
  @override
  String get searchHint => 'Search downloaded text — English, Hebrew or transliteration';
  @override
  String get thisVolume => 'This volume';
  @override
  String get thisBook => 'This book';
  @override
  String get everything => 'Everything';
  @override
  String passagesIn(int hits, int vols) => '${_n(hits, 'passage', 'passages')} in ${volumes(vols)}';
  @override
  String get searchOffline => 'Search reads only downloaded volumes, so it works offline. Download this volume to search it.';
  @override
  String notDownloaded(int n) => '$n not downloaded';
  @override
  String get entireLibrary => 'Entire ArtScroll library';
  @override
  String get allTheseWords => 'All these words';
  @override
  String get exactPhrase => 'Exact phrase';
  @override
  String get anyOfTheseWords => 'Any of these words';
  @override
  String get searchTranslation => 'Translation';
  @override
  String get searchOriginal => 'Original';
  @override
  String get searchLibraryHint => 'Search every ArtScroll volume online';
  @override
  String searchLibraryCount(int n) => _n(n, 'result', 'results');
  @override
  String get searchLibraryOffline => 'Searching the entire library needs a connection. The other scopes search what is downloaded, and work offline.';
  @override
  String searchLibraryFailed(String message) => 'ArtScroll could not search: $message';
  @override
  String get notInYourLibrary => 'Not in your library';
  @override
  String get loadMoreResults => 'More results';
  @override
  String get closeEsc => 'Close (Esc)';
  @override
  String get noCounterpart => 'No counterpart text for this segment.';
  @override
  String get readerMode => 'Reader mode';
  @override
  String get segment => 'Segment';
  @override
  String get previous => 'Previous (←)';
  @override
  String get next => 'Next (→ / Space)';
  @override
  String get leaveReaderMode => 'Leave reader mode';
  @override
  String get readerModeSegment => 'Reader mode: step through segment by segment';
  @override
  String get backTo => 'Back to ';
  @override
  String pdfFailed(Object error) => 'This PDF could not be shown: $error';
  @override
  String get dafFailed => 'The traditional page for this daf could not be loaded.';
  @override
  String get mishnahFailed => 'This mishnah could not be loaded.';
  @override
  String get zoomIn => 'Zoom in';
  @override
  String get zoomOut => 'Zoom out';
  @override
  String get fitPage => 'Fit the page';
  @override
  String get previousAmud => 'Previous amud';
  @override
  String get nextAmud => 'Next amud';
  @override
  String get zoomHintTouch => 'Pinch or double-tap to zoom · drag to move';
  @override
  String get zoomHintMouse => 'Double-click or ctrl + scroll to zoom · drag to move';
  @override
  String get stopTracking => 'Stop tracking this reading';
  @override
  String readingSemantics(String program, String reference, int percent, bool finished) =>
      '$program $reference, $percent percent${finished ? ', finished' : ''}';
  @override
  String dafSemantics(String daf, int percent) => '$daf, $percent percent read';
  @override
  String get siyumCaps => 'Siyum';
  @override
  String get finishedMesechta => 'You have finished the mesechta.';
  @override
  String get sections => 'Sections';
  @override
  String volumeWord(int n) => n == 1 ? 'Volume' : 'Volumes';

  @override
  String get languageRow => 'Language · שפּראַך / שפה';
  @override
  String get languageSystem => 'Device';
  @override
  String get artscrollAccount => 'ArtScroll account';
  @override
  String get appearance => 'Appearance';
  @override
  String get theme => 'Theme';
  @override
  String get themeAuto => 'Auto';
  @override
  String get themeLight => 'Light';
  @override
  String get themeDark => 'Dark';
  @override
  String get themeCustom => 'Custom';
  @override
  String get customBackground => 'Background';
  @override
  String get customText => 'Text colour';
  @override
  String get customAccent => 'Accent';
  @override
  String get customAccent2 => 'Second accent';
  @override
  String get hexColour => 'Hex colour';
  @override
  String get resetColours => 'Reset colours';
  @override
  String get apply => 'Apply';
  @override
  String lowContrast(String ratio) => 'Text contrast is $ratio:1, under the 4.5:1 that reads comfortably.';
  @override
  String get readingStyle => 'Reading style';
  @override
  String get readingStyleHelp => 'Print: the book\'s serif type, justified, as printed. Modern: a clean sans-serif, ragged right, with more open lines.';
  @override
  String get paperWarmth => 'Paper warmth';
  @override
  String get cool => 'Cool';
  @override
  String get ember => 'Ember';
  @override
  String get highlight => 'Highlight';
  @override
  String get highlightColour => 'Highlight colour';
  @override
  String get text => 'Text';
  @override
  String get lineSpacing => 'Line spacing';
  @override
  String get columnWidth => 'Column width';
  @override
  String get justify => 'Justify';
  @override
  String get boldQuoted => 'Bold for the quoted text';
  @override
  String get italics => 'Italics';
  @override
  String get footnoteMarkers => 'Footnote markers';
  @override
  String get notesUnderPassage => 'Notes under the passage';
  @override
  String get notesUnderPassageHelp => 'On shelves with short notes, such as Mishnayos';
  @override
  String get citations => 'Citations';
  @override
  String get editorialIntros => 'Editorial introductions';
  @override
  String get ruleBetween => 'Rule between Hebrew and English';
  @override
  String get reading => 'Reading';
  @override
  String get citationsOpenIn => 'Citations open in';
  @override
  String get preview => 'Preview';
  @override
  String get reader => 'Reader';
  @override
  String get citationsHelp => 'The preview keeps your place; the reader suits following a chain of sources.';
  @override
  String get translationTooltip => 'Translation tooltip on tap';
  @override
  String marginNotes(int n) => 'Margin notes · $n';
  @override
  String get sefariaPreviews => 'Texts from Sefaria';
  @override
  String get sefariaHelp => 'Fetches cited texts, and the free edition of the library (Steinsaltz and others), from sefaria.org. Off, the free edition is not shown.';
  @override
  String get celebrateDay => 'Celebrate the day’s learning';
  @override
  String get celebrateSiyum => 'Celebrate a siyum';
  @override
  String get storage => 'Storage';
  @override
  String get proxy => 'Proxy';
  @override
  String get about => 'About';
  @override
  String get aboutText =>
      'An offline-first reader for the ArtScroll digital library. Schedules from @hebcal/learning (BSD-2). Fonts: Literata, Frank Ruhl Libre and Noto Rashi Hebrew (SIL OFL).';
  @override
  String get licenses => 'Licenses';
  @override
  String get smallerText => 'Smaller text';
  @override
  String get largerText => 'Larger text';
  @override
  String get connecting => 'Connecting to ArtScroll…';
  @override
  String unreachable(bool needsProxy) => needsProxy
      ? 'Could not reach ArtScroll. The web build needs the OpenScroll proxy — set its address in Settings.'
      : 'Could not reach ArtScroll. Downloaded books still read offline.';
  @override
  String indexing(String volume) => 'Indexing $volume…';
  @override
  String get notConnected => 'Not connected';
  @override
  String accountStatusFailed(Object error) => 'Could not read the account status: $error';
  @override
  String get linkedTo => 'Linked to artscroll.com';
  @override
  String get useDifferentAccount => 'Use a different account';
  @override
  String get signOut => 'Sign out';
  @override
  String get linkPrompt => 'Link your artscroll.com account to open the volumes you own.';
  @override
  String get email => 'Email';
  @override
  String get password => 'Password';
  @override
  String get cardNumber => 'Card number on the account';
  @override
  String get cardHelp => 'ArtScroll asks for it to confirm the account is yours';
  @override
  String get linkAccount => 'Link account';
  @override
  String get proxyHelp => 'Leave empty when this page is served by the proxy itself (same origin).';
  @override
  String get proxyAddress => 'Proxy address';
  @override
  String get usingThisSite => 'Using this site as the proxy';
  @override
  String proxySet(String value) => 'Proxy set to $value';

  @override
  String get offline => 'Offline';
  @override
  String get offlineIntro => 'Everything on these shelves opens without a connection. Pages you read are kept here as well.';
  @override
  String get queue => 'Queue';
  @override
  String get removeEverything => 'Remove everything?';
  @override
  String get removeEverythingMessage => 'Every downloaded volume, every page kept from reading and every search index will be deleted from this device.';
  @override
  String get removeAll => 'Remove all';
  @override
  String get nothingDownloaded => 'Nothing on this device yet';
  @override
  String get nothingDownloadedMessage => 'Download a book, or simply read: the pages you open are kept here.';
  @override
  String get removeFromDevice => 'Remove from device';
  @override
  String get browseLibrary => 'Browse the library';
  @override
  String readingContents(int done, int total) => 'Reading contents $done/$total';
  @override
  String files(int done, int total, int failed) => '$done/$total files${failed > 0 ? ' · $failed failed' : ''}';
  @override
  String extras(int done, int total) => 'Diagrams and references $done/$total';
  @override
  String get stopped => 'Stopped';
  @override
  String incomplete(int v, int f) => '$v incomplete · $f files failed';
  @override
  String get done => 'Done';
  @override
  String get stop => 'Stop';
  @override
  String get dismiss => 'Dismiss';
  @override
  String get subscriptionEnded => 'Subscription ended';
  @override
  String subscriptionEndedMessage(String date) =>
      'This book came with your ArtScroll subscription, which ended on $date. Once it renews, the book opens again.';
  @override
  String get checkAgain => 'Check again';
  @override
  String subscriptionGraceBanner(String date, String until) =>
      'Your ArtScroll subscription was due to renew on $date. Go online by $until to keep reading its books.';
  @override
  String get subscriptionSection => 'Subscription';
  @override
  String get ownedSection => 'Your library';
  @override
  String get ownedWhole => 'The entire library is yours';
  @override
  String get ownedWholeHelp => 'Bought once. Every book opens for good, online and off, with nothing to renew.';
  @override
  String get noSubscription => 'No subscription. Every book in your library is yours to keep, online and off.';
  @override
  String subscriptionPlan(String plans) => 'Plan: $plans';
  @override
  String subscriptionPeriodEnds(String date) => 'This period ends $date, and renews then if your subscription goes on.';
  @override
  String subscriptionEndedOn(String date) => 'Ended $date, and not renewed.';
  @override
  String subscriptionGrace(String until) => 'Not confirmed since it was due. Its books read offline until $until.';
  @override
  String subscriptionBooks(int subscribed) => '${volumes(subscribed)} by subscription. Books you bought are yours for good.';
  @override
  String subscriptionLastChecked(String when) => 'Last checked $when';
  @override
  String get subscriptionNeverChecked => 'Not checked yet';
  @override
  String get subscriptionCheckHelp => 'Checked with ArtScroll whenever you are online, every few hours.';

  @override
  String storageOnDevice(String size) => '$size on this device';
  @override
  String storageAllowed(String size) => 'of $size allowed';
  @override
  String legendDownloaded(String size) => 'Downloaded · $size';
  @override
  String legendKept(String size) => 'Kept from reading · $size';
  @override
  String get showFilter => 'Show';
  @override
  String get filterAll => 'All';
  @override
  String get filterDownloaded => 'Downloaded';
  @override
  String get filterFromReading => 'From reading';
  @override
  String shelfComplete(int done, int total) => done == total ? '$total complete' : '$done of $total complete';
  @override
  String spineStored(String title, int percent) => '$title, $percent% on this device';
  @override
  String bookStored(int vols, int percent) => '${volumes(vols)} · $percent% on this device';
  @override
  String get volDownloaded => 'Downloaded';
  @override
  String volKept(int percent) => '$percent% kept from reading';
  @override
  String get volMissing => 'Not on this device';
  @override
  String downloadRest(int vols) => 'Download the rest (${volumes(vols)})';
  @override
  String get checkForUpdates => 'Check for updates';
  @override
  String get updateReady => 'A new version is ready';
  @override
  String get updateLater => 'Later';
  @override
  String get updateRestart => 'Restart';
  @override
  String updateAvailable(String version) => 'OpenScroll $version is out';
  @override
  String get updateInstall => 'Update';
  @override
  String appVersion(String version, int build) => 'OpenScroll $version (build $build)';
  @override
  String get updateChecking => 'Checking for updates…';
  @override
  String get updateUpToDate => 'Up to date';
  @override
  String updateDownloading(int percent) => 'Downloading an update… $percent%';
  @override
  String updateReadyBuild(int build) => 'Build $build is ready. Restart to use it.';
  @override
  String updateFailed(String why) => 'Could not update: $why';
  @override
  String get updateHelp => 'Updates download by themselves while you are online, and are used when you restart.';
  @override
  String updatesAvailable(int n) => n == 1 ? '1 update available' : '$n updates available';
  @override
  String get updateAll => 'Update all';
  @override
  String get update => 'Update';
  @override
  String get checkingForUpdates => 'Checking for updates…';
  @override
  String get upToDate => 'Everything is up to date';
  @override
  String get volUpdateAvailable => 'Update available';
  @override
  String get checkUpdatesOnLaunch => 'Check for updates on launch';
  @override
  String get checkUpdatesHelp => 'Once a day, quietly, for downloaded books. Only what changed is fetched when you update.';
  @override
  String get autoUpdate => 'Install updates automatically';
  @override
  String get autoUpdateHelp => 'What changed downloads in the background, without waiting for you to tap Update.';
  @override
  String get openBook => 'Open';
  @override
  String get remove => 'Remove';
  @override
  String removeBook(String title) => 'Remove $title?';
  @override
  String get removeBookMessage => 'Its downloaded volumes and the pages kept from reading will be deleted from this device.';
  @override
  String get keepPagesRead => 'Keep pages I read';
  @override
  String keepLimit(String? limit) => limit == null ? 'no limit, until you remove them' : 'up to $limit, oldest let go first';
  @override
  String get keepOff => 'Pages you open are used until you close the app, then let go';
  @override
  String get readingLimit => 'Keep up to';
  @override
  String get noLimit => 'No limit';

  @override
  String get prefetchTitle => 'Keep upcoming learning';
  @override
  String get einkSection => 'E-ink';
  @override
  String get einkMode => 'E-ink mode';
  @override
  String get einkModeHelp => 'Black on white, no animation, page turns and an on-screen keyboard. Applies when the app next starts.';
  @override
  String get einkRefresh => 'Full refresh';
  @override
  String get einkRefreshHelp => 'Flash the screen clean after this many page turns.';
  @override
  String everyTurns(int n) => 'Every $n pages';
  @override
  String get exitApp => 'Exit OpenScroll';
  @override
  String get exitAppHelp => 'Close the app and go back to the device.';
  @override
  String get frontlight => 'Light';
  @override
  String get refreshScreen => 'Refresh screen';
  @override
  String get wifiOn => 'Wi-Fi connected';
  @override
  String get wifiOff => 'Wi-Fi off';
  @override
  String battery(int percent, bool charging) => charging ? 'Battery $percent%, charging' : 'Battery $percent%';

  @override
  String get prefetchHelp => 'Quietly saves the coming days’ readings of what you follow, so they open with no connection.';

  @override
  String get off => 'Off';

  @override
  String get reminders => 'Reminders';
  @override
  String get remindIfNotLearned => 'Remind me if I haven’t learned by';
  @override
  String get remindIfNotLearnedHelp => 'Names what is still not ticked by then.';
  @override
  String get readingReminderHelp => 'With the day’s reading. Not sent once it is ticked.';
  @override
  String get quietOnRestDays => 'Quiet on Shabbos and Yom Tov';
  @override
  String get quietOnRestDaysHelp => 'No reminders on Shabbos and Yom Tov, nor after midday the day before.';
  @override
  String get remindersDenied => 'Notifications are turned off for OpenScroll. Allow them in the system settings.';
  @override
  String get remindersChannel => 'Learning reminders';
  @override
  String get reminderTapToOpen => 'Tap to open it.';
  @override
  String get notYetLearned => 'Not learned yet today';
  @override
  String get allLearnedToday => 'All learned today';
  @override
  String get widgetOpenApp => 'Open OpenScroll for today’s learning';
  @override
  String reviewsOwed(int n) => 'Chazarah · $n';

  @override
  String nextDays(int n) => 'Next $n days';

  @override
  String readyOffline(int n) => 'Next $n days ready offline';

  @override
  String get savedTitle => 'Saved';
  @override
  String get savedRemoved => 'Removed';
  @override
  String get undo => 'Undo';
  @override
  String get bookmarks => 'Bookmarks';
  @override
  String savedCount(int n) => '$n saved';
  @override
  String get noBookmarks => 'No bookmarks yet';
  @override
  String get noBookmarksMessage => 'Tap the bookmark in the reader to keep your place in any book.';
  @override
  String get addNote => 'Add a note';
  @override
  String get history => 'History';
  @override
  String get nothingRead => 'Nothing read yet';
  @override
  String get nothingReadMessage => 'Places you read are remembered here.';
  @override
  String get noteHint => 'A note to yourself';
  @override
  String get removeHighlight => 'Remove highlight';
  @override
  String get highlighted => 'Highlighted';
  @override
  String get highlights => 'Highlights';
  @override
  String get noteLabel => 'Note';
  @override
  String get editNote => 'Edit note';
  @override
  String get noteSaved => 'Note saved';
  @override
  String get ribbon => 'Ribbon';
  @override
  String get ribbons => 'Ribbons';
  @override
  String get ribbonPage => 'Mark this page with a ribbon';
  @override
  String get ribbonRemove => 'Remove the ribbon';
  @override
  String get tags => 'Tags';
  @override
  String get savedAll => 'All';
  @override
  String get savedAllTags => 'All tags';
  @override
  String get savedNothingMatches => 'Nothing matches these filters';
  @override
  String get noSaved => 'Nothing saved yet';
  @override
  String get noSavedMessage => 'Select a phrase in the reader to bookmark, highlight or annotate it, or tap the ribbon over a page.';
  @override
  String get syncTitle => 'Bookmarks, notes & highlights';
  @override
  String get syncExplain => 'Synced with your ArtScroll account: the same ones the ArtScroll app shows.';
  @override
  String get syncLocalOnly => 'Kept on this device. Link an ArtScroll account to sync them with the ArtScroll app.';
  @override
  String get syncNow => 'Sync now';
  @override
  String get syncing => 'Syncing…';
  @override
  String get syncNever => 'Not synced yet';
  @override
  String get syncOffline => 'Offline: changes will sync once you are back online';
  @override
  String syncedAt(String ago) => 'Synced $ago';
  @override
  String syncPending(int n) => n == 1 ? 'One change waiting to sync' : '$n changes waiting to sync';
  @override
  String syncFailed(String error) => 'Sync stopped: $error';

  @override
  String get scheduleGone => 'This schedule no longer exists.';
  @override
  String contentsUnavailable(Object e) => 'Contents unavailable: $e';
  @override
  String progressLearned(int p, int d, int t) => '$p% · $d of $t learned';
  @override
  String get pausedLower => 'paused';
  @override
  String get streak => 'Streak';
  @override
  String get finishes => 'Finishes';
  @override
  String get behind => 'Behind';
  @override
  String perDay(int n) => '$n a day';
  @override
  String learnLabel(String label) => 'Learn $label';
  @override
  String get pause => 'Pause';
  @override
  String get resume => 'Resume';
  @override
  String owedTitle(int n) => 'Owed · $n';
  @override
  String get calendar => 'Calendar';
  @override
  String get finishedMazelTov => 'Finished. Mazel tov!';
  @override
  String get nothingInWeeks => 'Nothing scheduled in these weeks.';
  @override
  String get showMoreWeeks => 'Show four more weeks';
  @override
  String deleteTitle(String name) => 'Delete $name?';
  @override
  String get deleteScheduleMessage => 'The schedule and its plan are removed. Days already marked learned stay in your history.';
  @override
  String get missed => 'missed';
  @override
  String get editSchedule => 'Edit schedule';
  @override
  String get book => 'Book';
  @override
  String get stepBy => 'Step by';
  @override
  String rangeLabel(int count, int total, UnitKind k) => 'Range · $count of $total ${k.many.toLowerCase()}';
  @override
  String get noContentsYet => 'No contents for this book yet. Open it in the Library once online, then try again.';
  @override
  String noUnits(UnitKind k) => 'This book has no ${k.many.toLowerCase()}; try another step.';
  @override
  String get from => 'From';
  @override
  String get to => 'To';
  @override
  String get pace => 'Pace';
  @override
  String get soMuchADay => 'So much a day';
  @override
  String get finishByDate => 'Finish by a date';
  @override
  String get fewer => 'Fewer';
  @override
  String get more => 'More';
  @override
  String unitsADay(UnitKind k) => '${k.many} a day';
  @override
  String get finishBy => 'Finish by';
  @override
  String get days => 'Days';
  @override
  String get start => 'Start';
  @override
  String get learnOn => 'Learn on';
  @override
  String get daysOff => 'Days off';
  @override
  String get addDayOff => 'Add a day off';
  @override
  String get ifMissed => 'If a day is missed';
  @override
  String get keepDates => 'Keep the dates';
  @override
  String get pushForward => 'Push it forward';
  @override
  String get keepDatesHelp => 'Every day keeps its own portion; a missed one is owed.';
  @override
  String get pushForwardHelp => 'The plan waits for you: a missed portion becomes the next day’s.';
  @override
  String get name => 'Name';
  @override
  String get hebrewNameOptional => 'Hebrew name (optional)';
  @override
  String get noLearningDays => 'No learning days in this plan.';
  @override
  String planSpan(String from, String to, int days) => 'From $from to $to · $days learning days';
  @override
  String firstPortion(String label) => 'First: $label';
  @override
  String get createSchedule => 'Create schedule';
  @override
  String get whichBookHint => 'Which book? Shabbos, Kitzur, Mishnah Berachos…';

  @override
  String get addToCalendar => 'Add to calendar';

  @override
  String get next30Days => 'Next 30 days';

  @override
  String get untilFinish => 'Until the finish';

  @override
  String calendarSaved(String path) => 'Calendar saved to $path';

  @override
  String get calendarDownloaded => 'Calendar file downloaded';

  @override
  String calendarFailed(Object error) => 'Could not save the calendar: $error';

  @override
  String get nothingToExport => 'Nothing scheduled to add.';

  @override
  String get loading => 'OpenScroll is loading';
  @override
  String couldNotStart(Object error) => 'OpenScroll could not start.\n$error';
  @override
  String get installApp => 'Install OpenScroll';

  // ── Chazarah and stats ──
  @override
  String get chazarah => 'Chazarah';
  @override
  String get chazarahCaps => 'Chazarah';
  @override
  String spacingLabel(int days) => switch (days) { 1 => '1 day', 7 => '1 week', 14 => '2 weeks', 30 => '1 month', 60 => '2 months', 90 => '3 months', 180 => '6 months', 365 => '1 year', _ => '$days days' };
  @override
  String get wholeReview => 'Whole masechta';
  @override
  String lateBy(int days) => days == 1 ? '1 day late' : '$days days late';
  @override
  String get skip => 'Skip';
  @override
  String skipHeld(int n) => '$n more waiting · Skip them';
  @override
  String get chazarahPlans => 'Chazarah plans';
  @override
  String get chazarahHelp => 'Go back over what you learned. Reviews come from the days you actually marked learned, appear on Today under Chazarah, and wait for you if you miss them — up to a point.';
  @override
  String get noProgrammes => 'Follow a programme or make a schedule to plan its chazarah.';
  @override
  String get chazarahOff => 'Off';
  @override
  String get reviewEachPortion => 'Review each portion';
  @override
  String get reviewEachHelp => 'Spaced: again after each of these';
  @override
  String get addInterval => 'Add';
  @override
  String get resetDefault => 'Reset to 1 day · 1 week · 1 month';
  @override
  String get reviewWhole => 'Review the whole masechta once finished';
  @override
  String get reviewWholeHelp => 'When the last portion of a masechta or book is learned';
  @override
  String get stats => 'Learning stats';
  @override
  String get statsShort => 'Stats';
  @override
  String get thisWeek => 'This week';
  @override
  String get thisMonth => 'This month';
  @override
  String get currentStreak => 'Current streak';
  @override
  String get longestStreak => 'Longest streak';
  @override
  String duration(int seconds) { final m = seconds ~/ 60; return m < 60 ? '$m m' : '${m ~/ 60} h ${m % 60} m'; }
  @override
  String daysCount(int n) => n == 1 ? '1 day' : '$n days';
  @override
  String get readingTime => 'Reading time';
  @override
  String get readingTimeHelp => 'Counted while a book is open in front of you; it stops two minutes after the last scroll or tap.';
  @override
  String get mostRead => 'Most read this month';
  @override
  String get completed => 'Completed';
  @override
  String portions(int n) => n == 1 ? '1 day learned' : '$n days learned';
  @override
  String reviewsDoneCount(int n) => n == 1 ? '1 review done' : '$n reviews done';
  @override
  String paceLine(String what, String date) => 'At this pace you’ll finish $what on $date';
  @override
  String onPlan(String date) => 'on schedule $date';
  @override
  String daysOf(int n, int of) => '$n of the last $of days';
  @override
  String perWeek(String n, String units) => '$n $units a week';
  @override
  String get noPace => 'Not enough learning lately to tell a pace.';
  @override
  String get siyumim => 'Siyumim';
  @override
  String get noSiyumim => 'No siyumim yet — every masechta you finish will be here.';
  // ── Statements and iyunim ──
  @override
  String statementType(StatementType t) => switch (t) {
        StatementType.statement => 'Statement',
        StatementType.question => 'Question',
        StatementType.answer => 'Answer',
        StatementType.inquiry => 'Inquiry',
        StatementType.proof => 'Proof',
      };
  @override
  String get statementBreakdown => 'Colour questions & answers';
  @override
  String get statementBreakdownHelp => 'Marks each passage of the Gemara as a statement, question, answer, inquiry or proof';
  @override
  String get statementColours => 'Statement colours';
  @override
  String get singleColour => 'One colour for all';
  @override
  String get singleColourName => 'The one colour';
  @override
  String get sugyaOutline => 'Sugya outline';
  @override
  String get outlineEmpty => 'No marked statements in this section.';
  @override
  String get newSugya => 'New sugya';
  @override
  String get continuedStatement => 'Continued';
  @override
  String get subnotesTitle => 'Iyunim and textual variants';
  @override
  String get subnotesHelp => 'Deeper notes cited from within the notes, in the Mishnah and the Yerushalmi';
  @override
  String subnoteMode(SubnoteMode m) => switch (m) {
        SubnoteMode.inline => 'Inline',
        SubnoteMode.collapsed => 'Collapsed',
        SubnoteMode.hidden => 'Hidden',
        SubnoteMode.bottom => 'At the end',
      };

  @override
  String get onThePage => 'On the page';
  @override
  String get dafLightCommentaries => 'Light up commentaries on tap';
  @override
  String get dafShowMarginNotes => 'Show margin notes';
  @override
  String get dafTogglesHelp => 'Chooses what a tap lights up and what its popover lists. The printed page itself is not changed.';
  @override
  String get dafCommentaries => 'Commentaries';
  @override
  String get dafAnnotations => 'Margin notes';
  @override
  String get dafNothingLinked => 'Nothing on this page is linked to its words';
  @override
  String dafShelfName(String shelf) => shelf == 'yer' ? 'Talmud Yerushalmi' : 'Talmud Bavli';
  @override
  String get wholeAmud => 'Whole amud elucidation';
  @override
  String get wholeAmudHelp => 'The English of the whole amud beside the page, following as you scroll';
  @override
  String get nativeChrome => 'iOS Liquid Glass bars';
  @override
  String get nativeChromeHelp => 'The system\'s own tab bar and buttons. Off, the app draws its own';
  @override
  String amudPanelTitle(String label) => 'Elucidation · $label';
  @override
  String get amudNoTranslation => 'The elucidation of this amud is not in your library';
  @override
  String get gemaraRegion => 'Gemara';
  @override
  String get yourMarks => 'Your marks';
  // ── Learn together ─────────────────────────────────────────────────────────
  @override
  String get togetherTitle => 'Learn together';
  @override
  String get togetherIntro => 'Follow the same page as a chavrusa on another device, and see the phrase they are on.';
  @override
  String get togetherPrivacy => 'Your devices connect to each other directly. The OpenScroll site only introduces them: it never sees what you learn, and the code expires after ten minutes. Nothing from your account is shared.';
  @override
  String get togetherYourName => 'Your name';
  @override
  String get togetherYourColour => 'Your colour';
  @override
  String get togetherHost => 'Start a session';
  @override
  String get togetherJoin => 'Join';
  @override
  String get togetherCodeLabel => 'Code from your partner';
  @override
  String get togetherShareCode => 'Share code';
  @override
  String togetherShareText(String code) => 'Learn with me in OpenScroll: open Learn together and enter $code';
  @override
  String get togetherWaiting => 'Waiting for your partner to enter this code…';
  @override
  String get togetherConnecting => 'Connecting…';
  @override
  String togetherWith(String name) => 'Learning with $name';
  @override
  String get togetherPartner => 'Partner';
  @override
  String get togetherRelayed => 'Through the relay';
  @override
  String get togetherDirect => 'Direct';
  @override
  String get togetherFollow => 'Follow partner';
  @override
  String get togetherFollowHelp => 'Go where they go. In the middle of reading, you are asked first.';
  @override
  String get togetherGoToPartner => 'Go to partner';
  @override
  String get togetherBring => 'Bring partner here';
  @override
  String get togetherBrought => 'Asked your partner to come here';
  @override
  String get togetherLeave => 'Leave';
  @override
  String get togetherEnded => 'The session has ended';
  @override
  String togetherMoved(String name, String place) => '$name is at $place';
  @override
  String togetherAsks(String name, String place) => '$name asks you to come to $place';
  @override
  String get togetherGo => 'Go';
  @override
  String get togetherNotNow => 'Not now';
  @override
  String get togetherServer => 'OpenScroll site';
  @override
  String get togetherServerHelp => 'Learning together needs an OpenScroll site to introduce the two devices. Enter its address.';
  @override
  String togetherFailure(TogetherFailure f) => switch (f) {
        TogetherFailure.unavailable => 'Learning together is not available on this site.',
        TogetherFailure.notFound => 'No session with that code. Check it, or ask for a new one: a code lasts ten minutes.',
        TogetherFailure.taken => 'Someone has already joined with that code.',
        TogetherFailure.rateLimited => 'Too many tries. Wait a minute and try again.',
        TogetherFailure.offline => 'Could not reach the site. Check the connection.',
        TogetherFailure.connection => 'The two devices could not connect to each other.',
      };
}

// ═════════════════════════════════════════════════════════════════════════════
// Hebrew
// ═════════════════════════════════════════════════════════════════════════════

/// Shared by Hebrew and Yiddish: loshn koydesh names that are the same in both.
const _shelvesHe = <String, (String, String)>{
  'siddur': ('סידור', 'תפילות לימות החול, לשבת ולחג'),
  'torah-chumash': ('תורה / חומש', 'חמשה חומשי תורה עם מפרשים'),
  'talmud-bavli': ('תלמוד בבלי', 'התלמוד הבבלי'),
  'talmud-yerushalmi': ('תלמוד ירושלמי', 'התלמוד הירושלמי'),
  'mishnios': ('משניות', 'ששה סדרי משנה'),
  'halachah': ('הלכה', 'הלכה למעשה'),
  'jewish-thought': ('מחשבה ומוסר', 'השקפה, מוסר ומחשבה'),
  'daily-dose-of-torah': ('מנה יומית של תורה', 'דברי תורה קצרים ליום יום'),
  'rambam': ('רמב״ם', 'משנה תורה ומורה נבוכים'),
  'ebooks': ('ספרים דיגיטליים', 'ספרי קודש וקריאה להורדה'),
};

const _programsHe = <String, String>{
  'dafyomi': 'דף יומי',
  'dirshuamudyomi': 'עמוד יומי',
  'oraysa': 'אורייתא',
  'dafweekly': 'דף שבועי',
  'yerushalmi-schottenstein': 'ירושלמי יומי',
  'mishnayomi': 'משנה יומית',
  'perekyomi': 'פרק יומי',
  'kitzurshulchanaruch': 'קיצור יומי',
  'chofetzchaim': 'חפץ חיים',
  'shemirathalashon': 'שמירת הלשון',
  'rambam1': 'רמב״ם (פרק ליום)',
  'rambam3': 'רמב״ם (ג׳ פרקים)',
  'seferhamitzvot': 'ספר המצוות',
};

class SHe extends S {
  const SHe();

  @override
  String get code => 'he';

  @override
  String get retry => 'נסה שוב';
  @override
  String get tryAgain => 'נסה שוב';
  @override
  String get cancel => 'ביטול';
  @override
  String get save => 'שמירה';
  @override
  String get delete => 'מחיקה';
  @override
  String get close => 'סגירה';
  @override
  String get back => 'חזרה';
  @override
  String get continueLabel => 'המשך';
  @override
  String get edit => 'עריכה';
  @override
  String get clear => 'ניקוי';
  @override
  String get change => 'שינוי';
  @override
  String get account => 'חשבון';
  @override
  String get settings => 'הגדרות';
  @override
  String get onThisDevice => 'במכשיר זה';
  @override
  String get contents => 'תוכן העניינים';
  @override
  String get introduction => 'הקדמה';
  @override
  String get frontMatter => 'פתח דבר';
  @override
  String get search => 'חיפוש';
  @override
  String get notes => 'הערות';
  @override
  String books(int n) => n == 1 ? 'ספר אחד' : '$n ספרים';
  @override
  String volumes(int n) => n == 1 ? 'כרך אחד' : '$n כרכים';
  @override
  String volumeLabel(String label) => 'כרך $label';

  static const _weekdays = ['יום שני', 'יום שלישי', 'יום רביעי', 'יום חמישי', 'יום שישי', 'שבת', 'יום ראשון'];
  static const _weekdaysShort = ['ב׳', 'ג׳', 'ד׳', 'ה׳', 'ו׳', 'שבת', 'א׳'];
  static const _months = ['ינואר', 'פברואר', 'מרץ', 'אפריל', 'מאי', 'יוני', 'יולי', 'אוגוסט', 'ספטמבר', 'אוקטובר', 'נובמבר', 'דצמבר'];

  @override
  String weekday(int w) => _weekdays[w - 1];
  @override
  String weekdayShort(int w) => _weekdaysShort[w - 1];
  @override
  String month(int m) => _months[m - 1];
  @override
  String monthShort(int m) => _months[m - 1];
  @override
  String mastheadDate(DateTime d) => '${weekday(d.weekday)}, ${d.day} ב${month(d.month)}';
  @override
  String get justNow => 'זה עתה';
  @override
  String minutesAgo(int n) => 'לפני $n דק׳';
  @override
  String hoursAgo(int n) => 'לפני $n שע׳';
  @override
  String daysAgo(int n) => n == 1 ? 'אתמול' : 'לפני $n ימים';

  @override
  String shelfTitle(Category c) => _shelvesHe[c.id]?.$1 ?? c.title;
  @override
  String shelfDescription(Category c) => _shelvesHe[c.id]?.$2 ?? c.description;
  @override
  String program(String type, String fallback) => _programsHe[type] ?? fallback;
  @override
  String viewMode(ViewMode m) => switch (m) {
        ViewMode.hebrew => 'עברית',
        ViewMode.translation => 'אנגלית',
        ViewMode.both => 'זה לצד זה',
        ViewMode.interlinear => 'בין השיטין',
        ViewMode.tzurasHadaf => 'צורת הדף',
        ViewMode.learn => 'לימוד מילים',
      };
  @override
  String language(String lang) => switch (lang) {
        'english' => 'אנגלית',
        'hebrew' => 'עברית',
        'french' => 'צרפתית',
        'yiddish' => 'יידיש',
        'vilna' => 'וילנא',
        'free' => 'חופשי',
        _ => languageName(lang),
      };
  @override
  String unitOne(UnitKind k) => switch (k) {
        UnitKind.amud => 'עמוד',
        UnitKind.daf => 'דף',
        UnitKind.chapter => 'פרק',
        UnitKind.section => 'סעיף',
        UnitKind.siman => 'סימן',
      };
  @override
  String unitMany(UnitKind k) => switch (k) {
        UnitKind.amud => 'עמודים',
        UnitKind.daf => 'דפים',
        UnitKind.chapter => 'פרקים',
        UnitKind.section => 'סעיפים',
        UnitKind.siman => 'סימנים',
      };
  @override
  String unitCount(UnitKind k, int n) => n == 1 ? '${unitOne(k)} אחד' : '$n ${unitMany(k)}';

  @override
  String get navToday => 'היום';
  @override
  String get navLibrary => 'ספרייה';
  @override
  String get navSaved => 'שמורים';
  @override
  String get accountAndSettings => 'חשבון והגדרות';

  @override
  String get today => 'היום';
  @override
  String get dailyLearning => 'הלימוד היומי';
  @override
  String learnedOf(int total) => ' מתוך $total נלמדו';
  @override
  String get chooseToBuild => 'בחרו מה אתם לומדים כדי לבנות את הסדר שלכם.';
  @override
  String get nothingScheduled => 'אין לימוד מתוכנן ליום זה.';
  @override
  String following(int n, int total) => 'עוקבים אחרי $n מתוך $total · בחירה';
  @override
  String followingWithSchedules(int n, int total, int schedules) => 'עוקבים אחרי $n מתוך $total + $schedules משלכם · בחירה';
  @override
  String get continueCaps => 'המשך קריאה';
  @override
  String get yourSchedulesCaps => 'התוכניות שלכם';
  @override
  String get paused => 'מושהה';
  @override
  String get newSchedule => 'תוכנית חדשה';
  @override
  String get whatDoYouLearn => 'מה אתם לומדים?';
  @override
  String get markLearned => 'סימון כנלמד';
  @override
  String get markNotLearned => 'ביטול סימון';
  @override
  String get scheduleTooltip => 'תוכנית לימוד';
  @override
  String owed(int n) => '$n בפיגור';
  @override
  String finding(String reference) => 'מחפש את $reference…';

  @override
  String get library => 'ספרייה';
  @override
  String get findBookHint => 'חיפוש ספר — ברכות, קיצור, תהלים…';
  @override
  String get nothingByThatName => 'לא נמצא ספר בשם זה';
  @override
  String get tryAnotherSpelling => 'נסו כתיב אחר — שבת, Shabbos…';
  @override
  String get pasteLink => 'פתיחת קישור';
  @override
  String get pasteLinkHint => 'העתיקו קישור מאפליקציית ArtScroll או ממייל, ואז הקישו על פתיחת קישור — או הדביקו אותו בחיפוש';
  @override
  String get openPastedLink => 'פתיחת קישור ArtScroll זה';
  @override
  String get openLinkFromClipboard => 'פתיחת קישור ArtScroll שהועתק';
  @override
  String get openingLink => 'פותח את הקישור…';
  @override
  String get linkNotArtScroll => 'זה אינו קישור לספריית ArtScroll';
  @override
  String get linkUnsupported => 'הקישור מוביל לחנות ArtScroll או לדף אינטרנט, לא לדף בספר';
  @override
  String get linkUnreadable => 'לא ברור לאיזה דף הקישור מוביל';
  @override
  String get linkBookUnknown => 'לא נמצא הספר שהקישור מוביל אליו';
  @override
  String get edition => 'מהדורה';
  @override
  String get scrollLeft => 'גלילה שמאלה';
  @override
  String get scrollRight => 'גלילה ימינה';
  @override
  String spineLabel(String title, int vols, bool offline) => '$title, ${volumes(vols)}${offline ? ', במכשיר זה' : ''}';
  @override
  String get noSuchShelf => 'אין מדף כזה';

  @override
  String get bookNotFound => 'הספר לא נמצא';
  @override
  String get bookNotFoundMessage => 'ייתכן ששמו שונה בקטלוג.';
  @override
  String get startReading => 'התחלת קריאה';
  @override
  String get continueReading => 'המשך';
  @override
  String get download => 'הורדה';
  @override
  String get downloadAll => 'הורדת הכל';
  @override
  String downloadAllTitle(String what) => 'להוריד את כל $what?';
  @override
  String downloadAllMessage(int vols) =>
      '${volumes(vols)} עדיין לא במכשיר. יורדים רק אלה שהחשבון שלך יכול לפתוח; הם מופיעים בהורדות בזמן שהם יורדים.';
  @override
  String get downloadAllChecking => 'בודק אילו כרכים החשבון שלך יכול לפתוח…';
  @override
  String get downloadAllNone => 'אין מה להוריד: הכל כבר במכשיר, או שאינו בחשבון שלך.';
  @override
  String downloadAllQueued(int vols) => 'מוריד ${volumes(vols)}';
  @override
  String get downloadEverything => 'הורדת כל הספרייה';
  @override
  String get downloadEverythingTitle => 'להוריד את כל הספרייה שלך?';
  @override
  String downloadEverythingMessage(int vols) =>
      '${volumes(vols)} עדיין לא במכשיר. אלה שהחשבון שלך יכול לפתוח יורדים ספר אחר ספר: זה עשוי לקחת שעות ונפח של הרבה ג׳יגה, ולכן עדיף ב-Wi-Fi. אם OpenScroll נסגר, ההורדה ממשיכה משם בפתיחה הבאה.';
  @override
  String downloadCheckingCount(int done, int total) => 'בודק מה החשבון שלך יכול לפתוח: $done/$total';
  @override
  String get waitingForConnection => 'ממתין לחיבור…';
  @override
  String booksToGo(int n) => n == 1 ? 'נותר ספר אחד' : 'נותרו $n ספרים';
  @override
  String moreWaiting(int n) => 'ועוד $n ממתינים';
  @override
  String get stopAll => 'עצירת הכל';
  @override
  String downloadVolume(String label) => 'הורדת כרך $label'.trim();
  @override
  String get contentsCaps => 'תוכן העניינים';
  @override
  String get notInLibrary => 'לא בספרייה שלכם';
  @override
  String get notInLibraryMessage => 'מהדורה זו אינה בחשבון ArtScroll המקושר למכשיר הזה. עברו למהדורה שיש לכם, או קשרו את החשבון.';
  @override
  String get readFreeEdition => 'קריאה במהדורה החופשית';
  @override
  String get contentsFailed => 'לא ניתן היה לטעון את תוכן העניינים.';
  @override
  String get goToDaf => 'מעבר לדף…';
  @override
  String noDaf(String daf) => 'אין דף $daf במסכת זו';
  @override
  String pages(int n) => n == 1 ? 'עמוד אחד' : '$n עמודים';
  @override
  String amudimRead(int total) => ' מתוך $total עמודים נלמדו';
  @override
  String amudSemantics(String label, bool read, bool today) => '$label${read ? ', נלמד' : ''}${today ? ', של היום' : ''}';

  @override
  String get readerModeOff => 'מצב קריאה כבוי';
  @override
  String get readerModeOn => 'מצב קריאה — הקשה להמשך, הקשה כפולה לחזרה, לחיצה ארוכה לעצירה';
  @override
  String get readerModeMoved => 'עבר לקטע הנבחר';
  @override
  String get pageExtras => 'פריטים נוספים';
  @override
  String get bookmarkRemoved => 'הסימנייה הוסרה';
  @override
  String bookmarked(String place) => 'נשמרה סימנייה ב$place';
  @override
  String finishedToday(String program) => 'סיימתם את ה$program של היום — יישר כח!';
  @override
  String get volumeCouldNotOpen => 'לא ניתן היה לפתוח את הכרך';
  @override
  String get sectionDidntLoad => 'קטע זה לא נטען';
  @override
  String get searchShortcut => 'חיפוש (Ctrl+F)';
  @override
  String get toLibrary => 'לדף הספרייה';
  @override
  String get copyPassage => 'העתקה עם מראה מקום';
  @override
  String get passageCopied => 'הועתק, עם מראה המקום';
  @override
  String get readerModeStart => 'מצב קריאה: מעבר מקטע לקטע';
  @override
  String get readerModeStop => 'יציאה ממצב קריאה';
  @override
  String get readAlong => 'קריאה בקול';
  @override
  String get readAlongStop => 'הפסקת הקריאה בקול';
  @override
  String readAlongDownloading(int percent) => 'מוריד את מודל הקריאה… $percent%';
  @override
  String get readAlongPreparing => 'מתכונן להאזין…';
  @override
  String get readAlongNoText => 'אין כאן טקסט עברי לקרוא בקול.';
  @override
  String get readAlongStart => 'התחילו לקרוא בקול';
  @override
  String get readAlongFollowing => 'עוקב';
  @override
  String get readAlongOffText => 'מחוץ לטקסט';
  @override
  String get readAlongPaused => 'מושהה';
  @override
  String get readAlongEngine => 'מנוע הקריאה';
  @override
  String get readAlongCopyReport => 'העתקת הדוח';
  @override
  String get readAlongShareRecording => 'שיתוף ההקלטה';
  @override
  String get readAlongUseCpu => 'להשתמש במעבד';
  @override
  String get readAlongUseAne => 'להשתמש במנוע הנוירונים';
  @override
  String get textAndView => 'טקסט ותצוגה';
  @override
  String get vilnaOnly => 'זוהי מהדורת וילנא החינמית: הדף המודפס בלבד. התצוגות האחרות דורשות מהדורה עם הטקסט.';
  @override
  String openInEdition(String language) => 'פתח ב$language';
  @override
  String get editionNotOwned => 'מהדורה זו של הדף אינה בספרייה שלך';
  @override
  String get studyAids => 'עזרי לימוד';
  @override
  String get noneShown => 'אין';
  @override
  String get bookmark => 'סימנייה';
  @override
  String get removeBookmark => 'הסרת סימנייה';
  @override
  String get bookmarkThisPlace => 'שמירת המקום';
  @override
  String get view => 'תצוגה';
  @override
  String get size => 'גודל';
  @override
  String get look => 'מראה';
  @override
  String get print => 'דפוס';
  @override
  String get modern => 'מודרני';
  @override
  String get moreReadingSettings => 'עוד הגדרות קריאה ←';
  @override
  String notesTitle(String section) => 'הערות · $section';
  @override
  String get allNotes => 'כל ההערות';
  @override
  String get printTitle => 'הדפסה';
  @override
  String get printRestDays => 'שבת ויום טוב';
  @override
  String get printSchedule => 'לוח';
  @override
  String get printRestDaysIntro => 'הלימוד לימים הבאים, מודפס ללימוד בלי מכשיר.';
  @override
  String get printScheduleIntro => 'שנה שלמה של הלוח, לשמור בתוך הספר.';
  @override
  String get printNotes => 'הערות שוליים';
  @override
  String get printBookmark => 'סימנייה';
  @override
  String get printMiniBook => 'חוברת קטנה';
  @override
  String get printMake => 'יצירת PDF';
  @override
  String get printSave => 'שמירת PDF';
  @override
  String printPages(int n) => n == 1 ? 'עמוד אחד' : '$n עמודים';
  @override
  String printWorking(int done, int total) => 'מכין $done מתוך $total…';
  @override
  String get printNothing => 'אין לימוד לימים אלה.';
  @override
  String printSkipped(String what) => 'לא ניתן להדפיס את $what';
  @override
  String printSaved(String path) => 'נשמר ב-$path';
  @override
  String get printDownloaded => 'קובץ ה-PDF הורד';
  @override
  String printFailed(Object error) => 'לא ניתן ליצור PDF: $error';
  @override
  String printYearFrom(String date) => 'שנים עשר חודשים מ-$date';
  @override
  String get printCut => 'יש לגזור לאורך הקווים המקווקווים.';
  @override
  String get citation => 'מקור';
  @override
  String get passageFailed => 'לא ניתן היה לטעון את הקטע.';
  @override
  String get noPreview => 'אין תצוגה מקדימה למקור זה.';
  @override
  String get sefaria => 'ספריא';
  @override
  String get openLink => 'פתיחת קישור';
  @override
  String get goToPassage => 'מעבר לקטע';
  @override
  String get searchHint => 'חיפוש בטקסט שהורד — עברית, אנגלית או תעתיק';
  @override
  String get thisVolume => 'כרך זה';
  @override
  String get thisBook => 'ספר זה';
  @override
  String get everything => 'הכל';
  @override
  String passagesIn(int hits, int vols) => '${hits == 1 ? 'קטע אחד' : '$hits קטעים'} ב${volumes(vols)}';
  @override
  String get searchOffline => 'החיפוש קורא רק כרכים שהורדו, ולכן פועל גם בלי חיבור. הורידו כרך זה כדי לחפש בו.';
  @override
  String notDownloaded(int n) => '$n לא הורדו';
  @override
  String get entireLibrary => 'כל ספריית ארטסקרול';
  @override
  String get allTheseWords => 'כל המילים';
  @override
  String get exactPhrase => 'ביטוי מדויק';
  @override
  String get anyOfTheseWords => 'אחת המילים';
  @override
  String get searchTranslation => 'תרגום';
  @override
  String get searchOriginal => 'מקור';
  @override
  String get searchLibraryHint => 'חיפוש בכל כרכי ארטסקרול ברשת';
  @override
  String searchLibraryCount(int n) => n == 1 ? 'תוצאה אחת' : '$n תוצאות';
  @override
  String get searchLibraryOffline => 'החיפוש בכל הספרייה דורש חיבור. שאר האפשרויות מחפשות במה שהורד, ופועלות גם בלי חיבור.';
  @override
  String searchLibraryFailed(String message) => 'ארטסקרול לא הצליחה לחפש: $message';
  @override
  String get notInYourLibrary => 'לא בספרייה שלך';
  @override
  String get loadMoreResults => 'עוד תוצאות';
  @override
  String get closeEsc => 'סגירה (Esc)';
  @override
  String get noCounterpart => 'אין טקסט מקביל לקטע זה.';
  @override
  String get readerMode => 'מצב קריאה';
  @override
  String get segment => 'קטע';
  @override
  String get previous => 'הקודם (→)';
  @override
  String get next => 'הבא (← / רווח)';
  @override
  String get leaveReaderMode => 'יציאה ממצב קריאה';
  @override
  String get readerModeSegment => 'מצב קריאה: מעבר מקטע לקטע';
  @override
  String get backTo => 'חזרה אל ';
  @override
  String pdfFailed(Object error) => 'לא ניתן להציג את קובץ ה-PDF: $error';
  @override
  String get dafFailed => 'לא ניתן היה לטעון את צורת הדף.';
  @override
  String get mishnahFailed => 'לא ניתן היה לטעון משנה זו.';
  @override
  String get zoomIn => 'הגדלה';
  @override
  String get zoomOut => 'הקטנה';
  @override
  String get fitPage => 'התאמה לעמוד';
  @override
  String get previousAmud => 'העמוד הקודם';
  @override
  String get nextAmud => 'העמוד הבא';
  @override
  String get zoomHintTouch => 'צביטה או הקשה כפולה להגדלה · גרירה להזזה';
  @override
  String get zoomHintMouse => 'לחיצה כפולה או ctrl + גלילה להגדלה · גרירה להזזה';
  @override
  String get stopTracking => 'הפסקת מעקב אחר הלימוד';
  @override
  String readingSemantics(String program, String reference, int percent, bool finished) =>
      '$program $reference, $percent אחוז${finished ? ', הושלם' : ''}';
  @override
  String dafSemantics(String daf, int percent) => '$daf, $percent אחוז נקרא';
  @override
  String get siyumCaps => 'סיום';
  @override
  String get finishedMesechta => 'סיימתם את המסכת.';
  @override
  String get sections => 'קטעים';
  @override
  String volumeWord(int n) => n == 1 ? 'כרך' : 'כרכים';

  @override
  String get languageRow => 'שפה · Language';
  @override
  String get languageSystem => 'לפי המכשיר';
  @override
  String get artscrollAccount => 'חשבון ArtScroll';
  @override
  String get appearance => 'מראה';
  @override
  String get theme => 'ערכת צבע';
  @override
  String get themeAuto => 'אוטומטי';
  @override
  String get themeLight => 'בהיר';
  @override
  String get themeDark => 'כהה';
  @override
  String get themeCustom => 'מותאם אישית';
  @override
  String get customBackground => 'רקע';
  @override
  String get customText => 'צבע הטקסט';
  @override
  String get customAccent => 'צבע הדגשה';
  @override
  String get customAccent2 => 'צבע הדגשה שני';
  @override
  String get hexColour => 'קוד צבע';
  @override
  String get resetColours => 'איפוס הצבעים';
  @override
  String get apply => 'החל';
  @override
  String lowContrast(String ratio) => 'ניגודיות הטקסט היא $ratio:1, פחות מ־4.5:1 הנוח לקריאה.';
  @override
  String get readingStyle => 'סגנון קריאה';
  @override
  String get readingStyleHelp => 'דפוס: אות ספר ושורות מיושרות, כמו בספר המודפס. מודרני: אות נקייה ללא תגים ושורות מרווחות יותר.';
  @override
  String get paperWarmth => 'חמימות הנייר';
  @override
  String get cool => 'קריר';
  @override
  String get ember => 'גחלת';
  @override
  String get highlight => 'הדגשה';
  @override
  String get highlightColour => 'צבע ההדגשה';
  @override
  String get text => 'טקסט';
  @override
  String get lineSpacing => 'מרווח שורות';
  @override
  String get columnWidth => 'רוחב העמודה';
  @override
  String get justify => 'יישור לשני הצדדים';
  @override
  String get boldQuoted => 'הדגשת לשון המקור';
  @override
  String get italics => 'נטוי';
  @override
  String get footnoteMarkers => 'סימני הערות שוליים';
  @override
  String get notesUnderPassage => 'הערות מתחת לקטע';
  @override
  String get notesUnderPassageHelp => 'במדפים עם הערות קצרות, כמו משניות';
  @override
  String get citations => 'מראי מקומות';
  @override
  String get editorialIntros => 'הקדמות העורכים';
  @override
  String get ruleBetween => 'קו בין העברית לאנגלית';
  @override
  String get reading => 'קריאה';
  @override
  String get citationsOpenIn => 'מראי מקומות נפתחים ב';
  @override
  String get preview => 'תצוגה מקדימה';
  @override
  String get reader => 'קורא';
  @override
  String get citationsHelp => 'התצוגה המקדימה שומרת על מקומכם; הקורא מתאים למעקב אחר שרשרת מקורות.';
  @override
  String get translationTooltip => 'תרגום בהקשה';
  @override
  String marginNotes(int n) => 'בשולי הדף · $n';
  @override
  String get sefariaPreviews => 'טקסטים מספריא';
  @override
  String get sefariaHelp => 'מביא מ-sefaria.org טקסטים מצוטטים ואת המהדורה החופשית של הספרייה (שטיינזלץ ועוד). כשזה כבוי, המהדורה החופשית אינה מוצגת.';
  @override
  String get celebrateDay => 'חגיגה בסיום הלימוד היומי';
  @override
  String get celebrateSiyum => 'חגיגת סיום';
  @override
  String get storage => 'אחסון';
  @override
  String get proxy => 'שרת מתווך';
  @override
  String get about => 'אודות';
  @override
  String get aboutText =>
      'קורא לספריית ArtScroll הדיגיטלית, הפועל גם בלי חיבור. לוחות לימוד מ-@hebcal/learning (BSD-2). גופנים: Literata, Frank Ruhl Libre ו-Noto Rashi Hebrew (SIL OFL).';
  @override
  String get licenses => 'רישיונות';
  @override
  String get smallerText => 'טקסט קטן יותר';
  @override
  String get largerText => 'טקסט גדול יותר';
  @override
  String get connecting => 'מתחבר ל-ArtScroll…';
  @override
  String unreachable(bool needsProxy) => needsProxy
      ? 'אין חיבור ל-ArtScroll. גרסת הדפדפן צריכה את השרת המתווך של OpenScroll — הגדירו את כתובתו בהגדרות.'
      : 'אין חיבור ל-ArtScroll. ספרים שהורדו נקראים גם בלי חיבור.';
  @override
  String indexing(String volume) => 'מכין את $volume לחיפוש…';
  @override
  String get notConnected => 'לא מחובר';
  @override
  String accountStatusFailed(Object error) => 'לא ניתן היה לקרוא את מצב החשבון: $error';
  @override
  String get linkedTo => 'מקושר ל-artscroll.com';
  @override
  String get useDifferentAccount => 'שימוש בחשבון אחר';
  @override
  String get signOut => 'התנתקות';
  @override
  String get linkPrompt => 'קשרו את חשבון artscroll.com שלכם כדי לפתוח את הכרכים שבבעלותכם.';
  @override
  String get email => 'דוא״ל';
  @override
  String get password => 'סיסמה';
  @override
  String get cardNumber => 'מספר הכרטיס שבחשבון';
  @override
  String get cardHelp => 'ArtScroll מבקשים אותו כדי לוודא שהחשבון שלכם';
  @override
  String get linkAccount => 'קישור החשבון';
  @override
  String get proxyHelp => 'השאירו ריק כשהדף מוגש על ידי השרת המתווך עצמו.';
  @override
  String get proxyAddress => 'כתובת השרת המתווך';
  @override
  String get usingThisSite => 'האתר הזה משמש כשרת המתווך';
  @override
  String proxySet(String value) => 'השרת המתווך נקבע ל-$value';

  @override
  String get offline => 'ללא חיבור';
  @override
  String get offlineIntro => 'כל מה שעל המדפים האלה נפתח בלי חיבור. גם דפים שקראתם נשמרים כאן.';
  @override
  String get queue => 'בתור';
  @override
  String get removeEverything => 'למחוק הכל?';
  @override
  String get removeEverythingMessage => 'כל הכרכים שהורדו, הדפים שנשמרו מקריאה ומפתחות החיפוש יימחקו מהמכשיר.';
  @override
  String get removeAll => 'מחיקת הכל';
  @override
  String get nothingDownloaded => 'עדיין אין כאן דבר';
  @override
  String get nothingDownloadedMessage => 'הורידו ספר, או פשוט קראו: הדפים שפותחים נשמרים כאן.';
  @override
  String get removeFromDevice => 'הסרה מהמכשיר';
  @override
  String get browseLibrary => 'לעיון בספרייה';
  @override
  String readingContents(int done, int total) => 'קורא תוכן עניינים $done/$total';
  @override
  String files(int done, int total, int failed) => '$done/$total קבצים${failed > 0 ? ' · $failed נכשלו' : ''}';
  @override
  String extras(int done, int total) => 'איורים ומראי מקומות $done/$total';
  @override
  String get stopped => 'נעצר';
  @override
  String incomplete(int v, int f) => '$v לא הושלמו · $f קבצים נכשלו';
  @override
  String get done => 'הושלם';
  @override
  String get stop => 'עצירה';
  @override
  String get dismiss => 'סגירה';
  @override
  String get subscriptionEnded => 'המנוי הסתיים';
  @override
  String subscriptionEndedMessage(String date) => 'ספר זה הגיע עם המנוי שלך ל־ArtScroll, שהסתיים ב־$date. כשהמנוי יתחדש, הספר ייפתח שוב.';
  @override
  String get checkAgain => 'בדיקה חוזרת';
  @override
  String subscriptionGraceBanner(String date, String until) => 'המנוי שלך ל־ArtScroll היה אמור להתחדש ב־$date. יש להתחבר לאינטרנט עד $until כדי להמשיך לקרוא את ספריו.';
  @override
  String get subscriptionSection => 'מנוי';
  @override
  String get ownedSection => 'הספרייה שלך';
  @override
  String get ownedWhole => 'הספרייה כולה שלך';
  @override
  String get ownedWholeHelp => 'נקנתה פעם אחת. כל ספר נפתח לתמיד, עם חיבור ובלעדיו, ואין מה לחדש.';
  @override
  String get noSubscription => 'אין מנוי. כל ספר בספרייה שלך שלך לתמיד, עם חיבור ובלעדיו.';
  @override
  String subscriptionPlan(String plans) => 'תוכנית: $plans';
  @override
  String subscriptionPeriodEnds(String date) => 'התקופה הנוכחית מסתיימת ב־$date, ומתחדשת אז אם המנוי נמשך.';
  @override
  String subscriptionEndedOn(String date) => 'הסתיים ב־$date ולא חודש.';
  @override
  String subscriptionGrace(String until) => 'החידוש לא אומת מאז מועדו. ספריו נקראים ללא חיבור עד $until.';
  @override
  String subscriptionBooks(int subscribed) => '${volumes(subscribed)} במנוי. ספרים שקנית שלך לתמיד.';
  @override
  String subscriptionLastChecked(String when) => 'נבדק לאחרונה $when';
  @override
  String get subscriptionNeverChecked => 'טרם נבדק';
  @override
  String get subscriptionCheckHelp => 'נבדק מול ArtScroll בכל פעם שיש חיבור, כל כמה שעות.';

  @override
  String storageOnDevice(String size) => '$size במכשיר זה';
  @override
  String storageAllowed(String size) => 'מתוך $size המותרים';
  @override
  String legendDownloaded(String size) => 'הורד · $size';
  @override
  String legendKept(String size) => 'נשמר מקריאה · $size';
  @override
  String get showFilter => 'הצגה';
  @override
  String get filterAll => 'הכל';
  @override
  String get filterDownloaded => 'הורדו';
  @override
  String get filterFromReading => 'מקריאה';
  @override
  String shelfComplete(int done, int total) => done == total ? '$total שלמים' : '$done מתוך $total שלמים';
  @override
  String spineStored(String title, int percent) => '$title, $percent% במכשיר זה';
  @override
  String bookStored(int vols, int percent) => '${volumes(vols)} · $percent% במכשיר זה';
  @override
  String get volDownloaded => 'הורד';
  @override
  String volKept(int percent) => '$percent% נשמר מקריאה';
  @override
  String get volMissing => 'לא במכשיר זה';
  @override
  String downloadRest(int vols) => 'הורדת השאר (${volumes(vols)})';
  @override
  String get checkForUpdates => 'בדיקת עדכונים';
  @override
  String get updateReady => 'גרסה חדשה מוכנה';
  @override
  String get updateLater => 'אחר כך';
  @override
  String get updateRestart => 'הפעלה מחדש';
  @override
  String updateAvailable(String version) => 'גרסה $version של OpenScroll יצאה';
  @override
  String get updateInstall => 'עדכון';
  @override
  String appVersion(String version, int build) => 'OpenScroll $version (גרסת בנייה $build)';
  @override
  String get updateChecking => 'בודק אם יש עדכונים…';
  @override
  String get updateUpToDate => 'מעודכן';
  @override
  String updateDownloading(int percent) => 'מוריד עדכון… $percent%';
  @override
  String updateReadyBuild(int build) => 'גרסת בנייה $build מוכנה. יש להפעיל מחדש כדי להשתמש בה.';
  @override
  String updateFailed(String why) => 'העדכון נכשל: $why';
  @override
  String get updateHelp => 'עדכונים יורדים מעצמם כשיש חיבור, ונכנסים לשימוש בהפעלה הבאה.';
  @override
  String updatesAvailable(int n) => n == 1 ? 'עדכון אחד זמין' : '$n עדכונים זמינים';
  @override
  String get updateAll => 'עדכון הכול';
  @override
  String get update => 'עדכון';
  @override
  String get checkingForUpdates => 'בודק עדכונים…';
  @override
  String get upToDate => 'הכול מעודכן';
  @override
  String get volUpdateAvailable => 'יש עדכון';
  @override
  String get checkUpdatesOnLaunch => 'בדיקת עדכונים בפתיחה';
  @override
  String get checkUpdatesHelp => 'פעם ביום, בשקט, לספרים שהורדו. בעדכון יורד רק מה שהשתנה.';
  @override
  String get autoUpdate => 'התקנת עדכונים אוטומטית';
  @override
  String get autoUpdateHelp => 'מה שהשתנה יורד ברקע, בלי לחכות ללחיצה על עדכון.';
  @override
  String get openBook => 'פתיחה';
  @override
  String get remove => 'הסרה';
  @override
  String removeBook(String title) => 'להסיר את $title?';
  @override
  String get removeBookMessage => 'הכרכים שהורדו והדפים שנשמרו מקריאה יימחקו מהמכשיר.';
  @override
  String get keepPagesRead => 'לשמור דפים שקראתי';
  @override
  String keepLimit(String? limit) => limit == null ? 'ללא הגבלה, עד שתסירו אותם' : 'עד $limit, הישנים יוצאים ראשונים';
  @override
  String get keepOff => 'דפים שנפתחים משמשים עד סגירת האפליקציה, ואז נמחקים';
  @override
  String get readingLimit => 'לשמור עד';
  @override
  String get noLimit => 'ללא הגבלה';

  @override
  String get prefetchTitle => 'שמירת הלימוד הקרוב';
  @override
  String get einkSection => 'דיו אלקטרוני';
  @override
  String get einkMode => 'מצב דיו אלקטרוני';
  @override
  String get einkModeHelp => 'שחור על לבן, בלי הנפשות, דפדוף ומקלדת על המסך. ייכנס לתוקף בהפעלה הבאה.';
  @override
  String get einkRefresh => 'רענון מלא';
  @override
  String get einkRefreshHelp => 'ניקוי המסך בהבזק אחרי מספר דפדופים זה.';
  @override
  String everyTurns(int n) => 'כל $n עמודים';
  @override
  String get exitApp => 'יציאה מ־OpenScroll';
  @override
  String get exitAppHelp => 'סגירת היישום וחזרה למכשיר.';
  @override
  String get frontlight => 'תאורה';
  @override
  String get refreshScreen => 'רענון המסך';
  @override
  String get wifiOn => 'Wi-Fi מחובר';
  @override
  String get wifiOff => 'Wi-Fi כבוי';
  @override
  String battery(int percent, bool charging) => charging ? 'סוללה $percent%, בטעינה' : 'סוללה $percent%';

  @override
  String get prefetchHelp => 'שומר בשקט את לימוד הימים הבאים במה שאתם עוקבים אחריו, כדי שייפתח גם בלי חיבור.';

  @override
  String get off => 'כבוי';

  @override
  String get reminders => 'תזכורות';
  @override
  String get remindIfNotLearned => 'להזכיר לי אם לא למדתי עד';
  @override
  String get remindIfNotLearnedHelp => 'עם מה שעדיין לא סומן עד אז.';
  @override
  String get readingReminderHelp => 'עם הלימוד של היום. לא נשלחת אחרי שסומן.';
  @override
  String get quietOnRestDays => 'שקט בשבת ויום טוב';
  @override
  String get quietOnRestDaysHelp => 'ללא תזכורות בשבת וביום טוב, וגם לא אחרי חצות היום בערב שבת ויום טוב.';
  @override
  String get remindersDenied => 'ההתראות של OpenScroll כבויות. אפשר להפעיל אותן בהגדרות המכשיר.';
  @override
  String get remindersChannel => 'תזכורות לימוד';
  @override
  String get reminderTapToOpen => 'הקישו לפתיחה.';
  @override
  String get notYetLearned => 'עדיין לא נלמד היום';
  @override
  String get allLearnedToday => 'הכול נלמד היום';
  @override
  String get widgetOpenApp => 'פתחו את OpenScroll ללימוד של היום';
  @override
  String reviewsOwed(int n) => 'חזרה · $n';

  @override
  String nextDays(int n) => '$n הימים הבאים';

  @override
  String readyOffline(int n) => '$n הימים הבאים זמינים בלי חיבור';

  @override
  String get savedTitle => 'שמורים';
  @override
  String get savedRemoved => 'הוסר';
  @override
  String get undo => 'ביטול';
  @override
  String get bookmarks => 'סימניות';
  @override
  String savedCount(int n) => '$n שמורים';
  @override
  String get noBookmarks => 'עדיין אין סימניות';
  @override
  String get noBookmarksMessage => 'הקישו על הסימנייה בקורא כדי לשמור את מקומכם בכל ספר.';
  @override
  String get addNote => 'הוספת הערה';
  @override
  String get history => 'היסטוריה';
  @override
  String get nothingRead => 'עדיין לא נקרא דבר';
  @override
  String get nothingReadMessage => 'מקומות שקראתם נשמרים כאן.';
  @override
  String get noteHint => 'הערה לעצמכם';
  @override
  String get removeHighlight => 'הסרת ההדגשה';
  @override
  String get highlighted => 'הודגש';
  @override
  String get highlights => 'הדגשות';
  @override
  String get noteLabel => 'הערה';
  @override
  String get editNote => 'עריכת ההערה';
  @override
  String get noteSaved => 'ההערה נשמרה';
  @override
  String get ribbon => 'סרט סימון';
  @override
  String get ribbons => 'סרטי סימון';
  @override
  String get ribbonPage => 'סימון העמוד בסרט';
  @override
  String get ribbonRemove => 'הסרת סרט הסימון';
  @override
  String get tags => 'תגיות';
  @override
  String get savedAll => 'הכול';
  @override
  String get savedAllTags => 'כל התגיות';
  @override
  String get savedNothingMatches => 'אין פריטים התואמים לסינון';
  @override
  String get noSaved => 'עדיין לא נשמר דבר';
  @override
  String get noSavedMessage => 'בחרו קטע בקורא כדי לסמן, להדגיש או להעיר עליו, או הקישו על סרט הסימון שמעל העמוד.';
  @override
  String get syncTitle => 'סימניות, הערות והדגשות';
  @override
  String get syncExplain => 'מסונכרנים עם חשבון ArtScroll שלכם: אותם פריטים שמופיעים באפליקציית ArtScroll.';
  @override
  String get syncLocalOnly => 'נשמרים במכשיר זה. קשרו חשבון ArtScroll כדי לסנכרן אותם עם אפליקציית ArtScroll.';
  @override
  String get syncNow => 'סנכרון עכשיו';
  @override
  String get syncing => 'מסנכרן…';
  @override
  String get syncNever => 'עדיין לא סונכרן';
  @override
  String get syncOffline => 'אין חיבור: השינויים יסונכרנו כשהחיבור יחזור';
  @override
  String syncedAt(String ago) => 'סונכרן $ago';
  @override
  String syncPending(int n) => n == 1 ? 'שינוי אחד ממתין לסנכרון' : '$n שינויים ממתינים לסנכרון';
  @override
  String syncFailed(String error) => 'הסנכרון נעצר: $error';

  @override
  String get scheduleGone => 'תוכנית זו כבר אינה קיימת.';
  @override
  String contentsUnavailable(Object e) => 'תוכן העניינים אינו זמין: $e';
  @override
  String progressLearned(int p, int d, int t) => '$p% · $d מתוך $t נלמדו';
  @override
  String get pausedLower => 'מושהה';
  @override
  String get streak => 'רצף';
  @override
  String get finishes => 'מסתיים';
  @override
  String get behind => 'בפיגור';
  @override
  String perDay(int n) => '$n ליום';
  @override
  String learnLabel(String label) => 'ללמוד $label';
  @override
  String get pause => 'השהיה';
  @override
  String get resume => 'חידוש';
  @override
  String owedTitle(int n) => 'בפיגור · $n';
  @override
  String get calendar => 'לוח';
  @override
  String get finishedMazelTov => 'הושלם. מזל טוב!';
  @override
  String get nothingInWeeks => 'אין לימוד מתוכנן בשבועות אלה.';
  @override
  String get showMoreWeeks => 'עוד ארבעה שבועות';
  @override
  String deleteTitle(String name) => 'למחוק את $name?';
  @override
  String get deleteScheduleMessage => 'התוכנית והלוח שלה יימחקו. ימים שכבר סומנו כנלמדו נשארים בהיסטוריה שלכם.';
  @override
  String get missed => 'הוחמץ';
  @override
  String get editSchedule => 'עריכת תוכנית';
  @override
  String get book => 'ספר';
  @override
  String get stepBy => 'יחידת לימוד';
  @override
  String rangeLabel(int count, int total, UnitKind k) => 'טווח · $count מתוך $total ${unitMany(k)}';
  @override
  String get noContentsYet => 'עדיין אין תוכן עניינים לספר זה. פתחו אותו בספרייה כשיש חיבור, ונסו שוב.';
  @override
  String noUnits(UnitKind k) => 'אין בספר זה ${unitMany(k)}; נסו יחידה אחרת.';
  @override
  String get from => 'מ';
  @override
  String get to => 'עד';
  @override
  String get pace => 'קצב';
  @override
  String get soMuchADay => 'כמות ליום';
  @override
  String get finishByDate => 'סיום עד תאריך';
  @override
  String get fewer => 'פחות';
  @override
  String get more => 'יותר';
  @override
  String unitsADay(UnitKind k) => '${unitMany(k)} ליום';
  @override
  String get finishBy => 'סיום עד';
  @override
  String get days => 'ימים';
  @override
  String get start => 'התחלה';
  @override
  String get learnOn => 'ימי לימוד';
  @override
  String get daysOff => 'ימי חופש';
  @override
  String get addDayOff => 'הוספת יום חופש';
  @override
  String get ifMissed => 'אם יום הוחמץ';
  @override
  String get keepDates => 'לשמור על התאריכים';
  @override
  String get pushForward => 'לדחות קדימה';
  @override
  String get keepDatesHelp => 'לכל יום החלק שלו; מה שהוחמץ נשאר בפיגור.';
  @override
  String get pushForwardHelp => 'התוכנית מחכה לכם: חלק שהוחמץ עובר ליום הבא.';
  @override
  String get name => 'שם';
  @override
  String get hebrewNameOptional => 'שם בעברית (רשות)';
  @override
  String get noLearningDays => 'אין ימי לימוד בתוכנית זו.';
  @override
  String planSpan(String from, String to, int days) => 'מ$from עד $to · $days ימי לימוד';
  @override
  String firstPortion(String label) => 'ראשון: $label';
  @override
  String get createSchedule => 'יצירת תוכנית';
  @override
  String get whichBookHint => 'איזה ספר? שבת, קיצור, משנה ברכות…';

  @override
  String get addToCalendar => 'הוספה ללוח השנה';

  @override
  String get next30Days => '30 הימים הבאים';

  @override
  String get untilFinish => 'עד הסיום';

  @override
  String calendarSaved(String path) => 'הלוח נשמר ב־$path';

  @override
  String get calendarDownloaded => 'קובץ הלוח הורד';

  @override
  String calendarFailed(Object error) => 'לא ניתן לשמור את הלוח: $error';

  @override
  String get nothingToExport => 'אין לימוד מתוכנן להוספה.';

  @override
  String get loading => 'OpenScroll נטען';
  @override
  String couldNotStart(Object error) => 'לא ניתן היה להפעיל את OpenScroll.\n$error';
  @override
  String get installApp => 'התקנת OpenScroll';

  // ── Chazarah and stats ──
  @override
  String get chazarah => 'חזרה';
  @override
  String get chazarahCaps => 'חזרה';
  @override
  String spacingLabel(int days) => switch (days) { 1 => 'יום', 2 => 'יומיים', 7 => 'שבוע', 14 => 'שבועיים', 30 => 'חודש', 60 => 'חודשיים', 90 => '3 חודשים', 180 => 'חצי שנה', 365 => 'שנה', _ => '$days ימים' };
  @override
  String get wholeReview => 'המסכת כולה';
  @override
  String lateBy(int days) => days == 1 ? 'באיחור של יום' : 'באיחור של $days ימים';
  @override
  String get skip => 'דילוג';
  @override
  String skipHeld(int n) => 'עוד $n ממתינות · לדלג עליהן';
  @override
  String get chazarahPlans => 'תוכניות חזרה';
  @override
  String get chazarahHelp => 'לחזור על מה שלמדתם. החזרות נגזרות מהימים שסימנתם כנלמדו, מופיעות בדף היום תחת „חזרה”, ומחכות לכם אם החמצתם — עד גבול מסוים.';
  @override
  String get noProgrammes => 'עקבו אחרי לימוד יומי או צרו תוכנית כדי לתכנן לה חזרה.';
  @override
  String get chazarahOff => 'כבוי';
  @override
  String get reviewEachPortion => 'חזרה על כל מנה';
  @override
  String get reviewEachHelp => 'במרווחים: שוב אחרי כל אחד מאלה';
  @override
  String get addInterval => 'הוספה';
  @override
  String get resetDefault => 'איפוס ליום · שבוע · חודש';
  @override
  String get reviewWhole => 'חזרה על המסכת כולה בסיומה';
  @override
  String get reviewWholeHelp => 'כשנלמדה המנה האחרונה של מסכת או ספר';
  @override
  String get stats => 'סטטיסטיקת לימוד';
  @override
  String get statsShort => 'סטטיסטיקה';
  @override
  String get thisWeek => 'השבוע';
  @override
  String get thisMonth => 'החודש';
  @override
  String get currentStreak => 'רצף נוכחי';
  @override
  String get longestStreak => 'הרצף הארוך';
  @override
  String duration(int seconds) { final m = seconds ~/ 60; return m < 60 ? '$m דק׳' : '${m ~/ 60} שע׳ ${m % 60} דק׳'; }
  @override
  String daysCount(int n) => n == 1 ? 'יום אחד' : '$n ימים';
  @override
  String get readingTime => 'זמן לימוד';
  @override
  String get readingTimeHelp => 'נמדד כשספר פתוח לפניכם; נעצר שתי דקות אחרי הגלילה או הנגיעה האחרונה.';
  @override
  String get mostRead => 'הנלמדים ביותר החודש';
  @override
  String get completed => 'הושלם';
  @override
  String portions(int n) => n == 1 ? 'יום לימוד אחד' : '$n ימי לימוד';
  @override
  String reviewsDoneCount(int n) => n == 1 ? 'חזרה אחת' : '$n חזרות';
  @override
  String paceLine(String what, String date) => 'בקצב הזה תסיימו את $what ב־$date';
  @override
  String onPlan(String date) => 'לפי התוכנית $date';
  @override
  String daysOf(int n, int of) => '$n מתוך $of הימים האחרונים';
  @override
  String perWeek(String n, String units) => '$n $units בשבוע';
  @override
  String get noPace => 'לא נלמד מספיק לאחרונה כדי לקבוע קצב.';
  @override
  String get siyumim => 'סיומים';
  @override
  String get noSiyumim => 'עדיין אין סיומים — כל מסכת שתסיימו תופיע כאן.';
  // ── Statements and iyunim ──
  @override
  String statementType(StatementType t) => switch (t) {
        StatementType.statement => 'מימרא',
        StatementType.question => 'קושיא',
        StatementType.answer => 'תירוץ',
        StatementType.inquiry => 'איבעי',
        StatementType.proof => 'ראיה',
      };
  @override
  String get statementBreakdown => 'צביעת קושיות ותירוצים';
  @override
  String get statementBreakdownHelp => 'מסמן כל קטע בגמרא כמימרא, קושיא, תירוץ, איבעי או ראיה';
  @override
  String get statementColours => 'צבעי הקטעים';
  @override
  String get singleColour => 'צבע אחד לכולם';
  @override
  String get singleColourName => 'הצבע האחיד';
  @override
  String get sugyaOutline => 'מהלך הסוגיא';
  @override
  String get outlineEmpty => 'אין בקטע זה מימרות מסומנות.';
  @override
  String get newSugya => 'סוגיא חדשה';
  @override
  String get continuedStatement => 'המשך';
  @override
  String get subnotesTitle => 'עיונים ושינויי נוסחאות';
  @override
  String get subnotesHelp => 'הערות מעמיקות המובאות מתוך ההערות, במשניות ובירושלמי';
  @override
  String subnoteMode(SubnoteMode m) => switch (m) {
        SubnoteMode.inline => 'בתוך ההערה',
        SubnoteMode.collapsed => 'מקופל',
        SubnoteMode.hidden => 'מוסתר',
        SubnoteMode.bottom => 'בסוף',
      };

  @override
  String get onThePage => 'על הדף';
  @override
  String get dafLightCommentaries => 'הדגש מפרשים בהקשה';
  @override
  String get dafShowMarginNotes => 'הצג הגהות שבשולי הדף';
  @override
  String get dafTogglesHelp => 'קובע מה מודגש בהקשה ומה מופיע בחלונית. הדף המודפס עצמו אינו משתנה.';
  @override
  String get dafCommentaries => 'מפרשים';
  @override
  String get dafAnnotations => 'הגהות';
  @override
  String get dafNothingLinked => 'אין בדף זה דבר המקושר למילותיו';
  @override
  String dafShelfName(String shelf) => shelf == 'yer' ? 'תלמוד ירושלמי' : 'תלמוד בבלי';
  @override
  String get wholeAmud => 'ביאור כל העמוד';
  @override
  String get wholeAmudHelp => 'הביאור האנגלי של כל העמוד לצד הדף, עוקב אחר הגלילה';
  @override
  String get nativeChrome => 'סרגלי זכוכית של iOS';
  @override
  String get nativeChromeHelp => 'סרגל הלשוניות והכפתורים של המערכת. כבוי, היישום מצייר משלו';
  @override
  String amudPanelTitle(String label) => 'ביאור · $label';
  @override
  String get amudNoTranslation => 'הביאור של עמוד זה אינו בספרייה שלך';
  @override
  String get gemaraRegion => 'גמרא';
  @override
  String get yourMarks => 'הסימונים שלך';
  // ── Learn together ─────────────────────────────────────────────────────────
  @override
  String get togetherTitle => 'לימוד בחברותא';
  @override
  String get togetherIntro => 'עוקבים יחד אחרי אותו דף עם חברותא במכשיר אחר, ורואים באיזה קטע הוא אוחז.';
  @override
  String get togetherPrivacy => 'המכשירים מתחברים זה לזה ישירות. האתר של OpenScroll רק מפגיש ביניהם: הוא אינו רואה מה לומדים, והקוד פג אחרי עשר דקות. שום דבר מהחשבון אינו משותף.';
  @override
  String get togetherYourName => 'השם שלך';
  @override
  String get togetherYourColour => 'הצבע שלך';
  @override
  String get togetherHost => 'פתיחת חברותא';
  @override
  String get togetherJoin => 'הצטרפות';
  @override
  String get togetherCodeLabel => 'הקוד מהחברותא';
  @override
  String get togetherShareCode => 'שיתוף הקוד';
  @override
  String togetherShareText(String code) => 'בוא ללמוד איתי ב-OpenScroll: פתח את לימוד בחברותא והקלד $code';
  @override
  String get togetherWaiting => 'ממתינים שהחברותא יקליד את הקוד…';
  @override
  String get togetherConnecting => 'מתחברים…';
  @override
  String togetherWith(String name) => 'לומדים עם $name';
  @override
  String get togetherPartner => 'החברותא';
  @override
  String get togetherRelayed => 'דרך שרת ממסר';
  @override
  String get togetherDirect => 'ישיר';
  @override
  String get togetherFollow => 'לעקוב אחרי החברותא';
  @override
  String get togetherFollowHelp => 'לעבור לאן שהוא עובר. באמצע קריאה תישאלו קודם.';
  @override
  String get togetherGoToPartner => 'לעבור אל החברותא';
  @override
  String get togetherBring => 'להביא את החברותא לכאן';
  @override
  String get togetherBrought => 'ביקשת מהחברותא לבוא לכאן';
  @override
  String get togetherLeave => 'יציאה';
  @override
  String get togetherEnded => 'הלימוד המשותף הסתיים';
  @override
  String togetherMoved(String name, String place) => '$name נמצא ב$place';
  @override
  String togetherAsks(String name, String place) => '$name מבקש שתבוא ל$place';
  @override
  String get togetherGo => 'מעבר';
  @override
  String get togetherNotNow => 'לא עכשיו';
  @override
  String get togetherServer => 'אתר OpenScroll';
  @override
  String get togetherServerHelp => 'לימוד בחברותא צריך אתר OpenScroll שיפגיש בין שני המכשירים. הזינו את כתובתו.';
  @override
  String togetherFailure(TogetherFailure f) => switch (f) {
        TogetherFailure.unavailable => 'לימוד בחברותא אינו זמין באתר הזה.',
        TogetherFailure.notFound => 'אין חברותא עם הקוד הזה. בדקו אותו או בקשו קוד חדש: קוד תקף עשר דקות.',
        TogetherFailure.taken => 'מישהו כבר הצטרף עם הקוד הזה.',
        TogetherFailure.rateLimited => 'יותר מדי ניסיונות. המתינו דקה ונסו שוב.',
        TogetherFailure.offline => 'אין גישה לאתר. בדקו את החיבור לרשת.',
        TogetherFailure.connection => 'המכשירים לא הצליחו להתחבר זה לזה.',
      };
}

// ═════════════════════════════════════════════════════════════════════════════
// Yiddish
// ═════════════════════════════════════════════════════════════════════════════

const _shelvesYi = <String, (String, String)>{
  'siddur': ('סידור', 'תפילות פאר וואכנטאג, שבת און יום טוב'),
  'torah-chumash': ('תורה / חומש', 'די חמשה חומשי תורה מיט מפרשים'),
  'talmud-bavli': ('תלמוד בבלי', 'דער תלמוד בבלי'),
  'talmud-yerushalmi': ('תלמוד ירושלמי', 'דער תלמוד ירושלמי'),
  'mishnios': ('משניות', 'די ששה סדרי משנה'),
  'halachah': ('הלכה', 'הלכה למעשה'),
  'jewish-thought': ('מחשבה און מוסר', 'השקפה, מוסר און מחשבה'),
  'daily-dose-of-torah': ('א טעגליכע ווארט תורה', 'קורצע דברי תורה פאר יעדן טאג'),
  'rambam': ('רמב״ם', 'משנה תורה און מורה נבוכים'),
  'ebooks': ('דיגיטאלע ספרים', 'ספרים צום אראפנעמען'),
};

const _programsYi = <String, String>{
  'dafyomi': 'דף יומי',
  'dirshuamudyomi': 'עמוד יומי',
  'oraysa': 'אורייתא',
  'dafweekly': 'דף פון דער וואך',
  'yerushalmi-schottenstein': 'ירושלמי יומי',
  'mishnayomi': 'משנה יומית',
  'perekyomi': 'פרק יומי',
  'kitzurshulchanaruch': 'קיצור יומי',
  'chofetzchaim': 'חפץ חיים',
  'shemirathalashon': 'שמירת הלשון',
  'rambam1': 'רמב״ם (א פרק א טאג)',
  'rambam3': 'רמב״ם (ג׳ פרקים)',
  'seferhamitzvot': 'ספר המצוות',
};

class SYi extends S {
  const SYi();

  @override
  String get code => 'yi';

  @override
  String get retry => 'פרובירט נאכאמאל';
  @override
  String get tryAgain => 'פרובירט נאכאמאל';
  @override
  String get cancel => 'בטל';
  @override
  String get save => 'היטן';
  @override
  String get delete => 'אויסמעקן';
  @override
  String get close => 'פארמאכן';
  @override
  String get back => 'צוריק';
  @override
  String get continueLabel => 'ווייטער';
  @override
  String get edit => 'רעדאגירן';
  @override
  String get clear => 'אויסליידיגן';
  @override
  String get change => 'טוישן';
  @override
  String get account => 'קאנטע';
  @override
  String get settings => 'איינשטעלונגען';
  @override
  String get onThisDevice => 'אויף דעם מכשיר';
  @override
  String get contents => 'תוכן העניינים';
  @override
  String get introduction => 'הקדמה';
  @override
  String get frontMatter => 'פתח דבר';
  @override
  String get search => 'זוכן';
  @override
  String get notes => 'הערות';
  @override
  String books(int n) => n == 1 ? 'איין ספר' : '$n ספרים';
  @override
  String volumes(int n) => n == 1 ? 'איין באנד' : '$n בענד';
  @override
  String volumeLabel(String label) => 'באנד $label';

  static const _weekdays = ['מאָנטיק', 'דינסטיק', 'מיטוואָך', 'דאָנערשטיק', 'פֿרײַטיק', 'שבת', 'זונטיק'];
  static const _weekdaysShort = ['מאָנ׳', 'דינ׳', 'מיט׳', 'דאָנ׳', 'פֿרײַ׳', 'שבת', 'זונ׳'];
  static const _months = ['יאנואר', 'פעברואר', 'מערץ', 'אפריל', 'מיי', 'יוני', 'יולי', 'אויגוסט', 'סעפטעמבער', 'אקטאבער', 'נאוועמבער', 'דעצעמבער'];

  @override
  String weekday(int w) => _weekdays[w - 1];
  @override
  String weekdayShort(int w) => _weekdaysShort[w - 1];
  @override
  String month(int m) => _months[m - 1];
  @override
  String monthShort(int m) => _months[m - 1];
  @override
  String mastheadDate(DateTime d) => '${weekday(d.weekday)}, ${d.day}טן ${month(d.month)}';
  @override
  String get justNow => 'יעצט';
  @override
  String minutesAgo(int n) => 'פאר $n מינוט';
  @override
  String hoursAgo(int n) => 'פאר $n שעה';
  @override
  String daysAgo(int n) => n == 1 ? 'נעכטן' : 'פאר $n טעג';

  @override
  String shelfTitle(Category c) => _shelvesYi[c.id]?.$1 ?? c.title;
  @override
  String shelfDescription(Category c) => _shelvesYi[c.id]?.$2 ?? c.description;
  @override
  String program(String type, String fallback) => _programsYi[type] ?? fallback;
  @override
  String viewMode(ViewMode m) => switch (m) {
        ViewMode.hebrew => 'לשון קודש',
        ViewMode.translation => 'ענגליש',
        ViewMode.both => 'זייט ביי זייט',
        ViewMode.interlinear => 'צווישן שורות',
        ViewMode.tzurasHadaf => 'צורת הדף',
        ViewMode.learn => 'ווערטער לערנען',
      };
  @override
  String language(String lang) => switch (lang) {
        'english' => 'ענגליש',
        'hebrew' => 'לשון קודש',
        'french' => 'פראנצויזיש',
        'yiddish' => 'אידיש',
        'vilna' => 'ווילנא',
        'free' => 'פריי',
        _ => languageName(lang),
      };
  @override
  String unitOne(UnitKind k) => switch (k) {
        UnitKind.amud => 'עמוד',
        UnitKind.daf => 'דף',
        UnitKind.chapter => 'פרק',
        UnitKind.section => 'סעיף',
        UnitKind.siman => 'סימן',
      };
  @override
  String unitMany(UnitKind k) => switch (k) {
        UnitKind.amud => 'עמודים',
        UnitKind.daf => 'דפים',
        UnitKind.chapter => 'פרקים',
        UnitKind.section => 'סעיפים',
        UnitKind.siman => 'סימנים',
      };
  @override
  String unitCount(UnitKind k, int n) => n == 1 ? 'איין ${unitOne(k)}' : '$n ${unitMany(k)}';

  @override
  String get navToday => 'היינט';
  @override
  String get navLibrary => 'ביבליאָטעק';
  @override
  String get navSaved => 'געהיטן';
  @override
  String get accountAndSettings => 'קאנטע און איינשטעלונגען';

  @override
  String get today => 'היינט';
  @override
  String get dailyLearning => 'דער טאָג\'ס לערנען';
  @override
  String learnedOf(int total) => ' פון $total געלערנט';
  @override
  String get chooseToBuild => 'קלייבט אויס וואס איר לערנט, און בויט אויף אייער סדר.';
  @override
  String get nothingScheduled => 'גארנישט נישט פלאנירט פאר דעם טאג.';
  @override
  String following(int n, int total) => '$n פון $total · אויסקלייבן';
  @override
  String followingWithSchedules(int n, int total, int schedules) => '$n פון $total + $schedules אייגענע · אויסקלייבן';
  @override
  String get continueCaps => 'ווייטער לערנען';
  @override
  String get yourSchedulesCaps => 'אייערע סדרים';
  @override
  String get paused => 'אפגעשטעלט';
  @override
  String get newSchedule => 'נייער סדר';
  @override
  String get whatDoYouLearn => 'וואס לערנט איר?';
  @override
  String get markLearned => 'צייכענען אלס געלערנט';
  @override
  String get markNotLearned => 'אראפנעמען דעם צייכן';
  @override
  String get scheduleTooltip => 'לערן־סדר';
  @override
  String owed(int n) => '$n שולדיג';
  @override
  String finding(String reference) => 'מ׳זוכט $reference…';

  @override
  String get library => 'ביבליאָטעק';
  @override
  String get findBookHint => 'זוכט א ספר — ברכות, קיצור, תהלים…';
  @override
  String get nothingByThatName => 'נישטא קיין ספר מיט דעם נאמען';
  @override
  String get tryAnotherSpelling => 'פרובירט אנדערש אויסלייגן — שבת, Shabbos…';
  @override
  String get pasteLink => 'עפֿנט א לינק';
  @override
  String get pasteLinkHint => 'קאָפּירט א לינק פֿון דער ArtScroll אַפּ אָדער פֿון אן אימעיל, דערנאָך דריקט עפֿנט א לינק — אָדער לייגט אים אריין אינעם זוכן';
  @override
  String get openPastedLink => 'עפֿנט דעם ArtScroll לינק';
  @override
  String get openLinkFromClipboard => 'עפֿנט דעם ArtScroll לינק וואָס איר האָט קאָפּירט';
  @override
  String get openingLink => 'מ׳עפֿנט דעם לינק…';
  @override
  String get linkNotArtScroll => 'דאָס איז נישט קיין לינק צו דער ArtScroll ביבליאָטעק';
  @override
  String get linkUnsupported => 'דער לינק פֿירט צום ArtScroll געשעפֿט אָדער א וועבזייטל, נישט צו א בלאַט אין א ספר';
  @override
  String get linkUnreadable => 'מ׳קען נישט זען צו וועלכן בלאַט דער לינק פֿירט';
  @override
  String get linkBookUnknown => 'מ׳געפֿינט נישט דעם ספר וואָס דער לינק פֿירט צו';
  @override
  String get edition => 'אויסגאבע';
  @override
  String get scrollLeft => 'רוקן לינקס';
  @override
  String get scrollRight => 'רוקן רעכטס';
  @override
  String spineLabel(String title, int vols, bool offline) => '$title, ${volumes(vols)}${offline ? ', אויף דעם מכשיר' : ''}';
  @override
  String get noSuchShelf => 'נישטא אזא פאליצע';

  @override
  String get bookNotFound => 'דער ספר איז נישט געפונען';
  @override
  String get bookNotFoundMessage => 'מעגליך אז מ׳האט געטוישט דעם נאמען אינעם קאטאלאג.';
  @override
  String get startReading => 'אנהייבן לערנען';
  @override
  String get continueReading => 'ווייטער';
  @override
  String get download => 'אראפנעמען';
  @override
  String get downloadAll => 'אראפנעמען אלעס';
  @override
  String downloadAllTitle(String what) => 'אראפנעמען אלעס פון $what?';
  @override
  String downloadAllMessage(int vols) =>
      '${volumes(vols)} זענען נאך נישט אויפן מכשיר. מען נעמט אראפ נאר די וואס דיין חשבון קען עפענען; זיי ווייזן זיך אין די אראפגענומענע ווען זיי קומען.';
  @override
  String get downloadAllChecking => 'מען קוקט וועלכע בענד דיין חשבון קען עפענען…';
  @override
  String get downloadAllNone => 'גארנישט אראפצונעמען: אלעס איז שוין אויפן מכשיר, אדער נישט אין דיין חשבון.';
  @override
  String downloadAllQueued(int vols) => 'מען נעמט אראפ ${volumes(vols)}';
  @override
  String get downloadEverything => 'אראפנעמען די גאנצע ספרייה';
  @override
  String get downloadEverythingTitle => 'אראפנעמען דיין גאנצע ספרייה?';
  @override
  String downloadEverythingMessage(int vols) =>
      '${volumes(vols)} זענען נאך נישט אויפן מכשיר. די וואס דיין חשבון קען עפענען נעמט מען אראפ, א ספר נאך א ספר: עס קען נעמען שעות און אסאך פלאץ, בעסער אויף Wi-Fi. אויב OpenScroll ווערט פארמאכט, גייט עס ווייטער פון דארט ווען מען עפנט עס ווידער.';
  @override
  String downloadCheckingCount(int done, int total) => 'מען קוקט וואס דיין חשבון קען עפענען: $done/$total';
  @override
  String get waitingForConnection => 'מען ווארט אויף א פארבינדונג…';
  @override
  String booksToGo(int n) => n == 1 ? 'נאך איין ספר' : 'נאך $n ספרים';
  @override
  String moreWaiting(int n) => 'און נאך $n ווארטן';
  @override
  String get stopAll => 'אפשטעלן אלעס';
  @override
  String downloadVolume(String label) => 'אראפנעמען באנד $label'.trim();
  @override
  String get contentsCaps => 'תוכן העניינים';
  @override
  String get notInLibrary => 'נישט אין אייער ביבליאָטעק';
  @override
  String get notInLibraryMessage => 'די אויסגאבע איז נישט אויף דער ArtScroll קאנטע וואס איז פארבונדן מיט דעם מכשיר. גייט איבער צו אן אויסגאבע וואס איר האט, אדער פארבינדט אייער קאנטע.';
  @override
  String get readFreeEdition => 'לייענען די פרייע אויסגאבע';
  @override
  String get contentsFailed => 'מ׳האט נישט געקענט ארויפברענגען דעם תוכן העניינים.';
  @override
  String get goToDaf => 'גיין צו דף…';
  @override
  String noDaf(String daf) => 'נישטא קיין דף $daf אין דער מסכת';
  @override
  String pages(int n) => n == 1 ? 'איין זייט' : '$n זייטן';
  @override
  String amudimRead(int total) => ' פון $total עמודים געלערנט';
  @override
  String amudSemantics(String label, bool read, bool today) => '$label${read ? ', געלערנט' : ''}${today ? ', פון היינט' : ''}';

  @override
  String get readerModeOff => 'לערן־מאדוס אויסגעלאשן';
  @override
  String get readerModeOn => 'לערן־מאדוס — טאפט צו גיין ווייטער, צוויי מאל צוריק, האלט צו אפשטעלן';
  @override
  String get readerModeMoved => 'אריבער צום אויסגעקליבענעם שטיקל';
  @override
  String get pageExtras => 'צוגאבן';
  @override
  String get bookmarkRemoved => 'דער צייכן איז אראפגענומען';
  @override
  String bookmarked(String place) => 'געהיטן $place';
  @override
  String finishedToday(String program) => 'איר האט געענדיגט היינטיגע $program — יישר כח!';
  @override
  String get volumeCouldNotOpen => 'מ׳האט נישט געקענט עפענען דעם באנד';
  @override
  String get sectionDidntLoad => 'דער שטיקל האט זיך נישט ארויפגעלאדן';
  @override
  String get searchShortcut => 'זוכן (Ctrl+F)';
  @override
  String get toLibrary => 'צום ביבליאָטעק';
  @override
  String get copyPassage => 'קאפירן מיטן מקור';
  @override
  String get passageCopied => 'קאפירט, מיטן מקור';
  @override
  String get readerModeStart => 'לערן־מאדוס: שטיקל נאך שטיקל';
  @override
  String get readerModeStop => 'אפשטעלן לערןמאדוס';
  @override
  String get readAlong => 'הויך לייענען';
  @override
  String get readAlongStop => 'אפשטעלן הויך לייענען';
  @override
  String readAlongDownloading(int percent) => 'מען לאדט אראפ דעם לייען־מאדעל… $percent%';
  @override
  String get readAlongPreparing => 'מען גרייט זיך צו הערן…';
  @override
  String get readAlongNoText => 'דא איז נישטא קיין העברעישער טעקסט צו לייענען הויך.';
  @override
  String get readAlongStart => 'הייבט אן לייענען הויך';
  @override
  String get readAlongFollowing => 'מען גייט נאך';
  @override
  String get readAlongOffText => 'ארויס פונעם טעקסט';
  @override
  String get readAlongPaused => 'אפגעשטעלט';
  @override
  String get readAlongEngine => 'דער לייען־מאטאר';
  @override
  String get readAlongCopyReport => 'קאפירן דעם באריכט';
  @override
  String get readAlongShareRecording => 'טיילן די אויפנאמע';
  @override
  String get readAlongUseCpu => 'ניצן דעם CPU';
  @override
  String get readAlongUseAne => 'ניצן דעם נייראן־מאטאר';
  @override
  String get textAndView => 'טעקסט און אויסזען';
  @override
  String get vilnaOnly => 'דאָס איז די פֿרייע ווילנער אויסגאַבע: נאָר דער געדרוקטער בלאַט. די אַנדערע אויסזענען דאַרפֿן אַן אויסגאַבע מיטן טעקסט.';
  @override
  String openInEdition(String language) => 'עפֿענען אין $language';
  @override
  String get editionNotOwned => 'די אויסגאַבע פֿון דעם בלאַט איז נישט אין דײַן ביבליאָטעק';
  @override
  String get studyAids => 'לערן־הילף';
  @override
  String get noneShown => 'קיינע';
  @override
  String get bookmark => 'צייכן';
  @override
  String get removeBookmark => 'אראפנעמען דעם צייכן';
  @override
  String get bookmarkThisPlace => 'היטן דעם ארט';
  @override
  String get view => 'אויסזען';
  @override
  String get size => 'גרייס';
  @override
  String get look => 'סטיל';
  @override
  String get print => 'דרוק';
  @override
  String get modern => 'מאדערן';
  @override
  String get moreReadingSettings => 'נאך איינשטעלונגען ←';
  @override
  String notesTitle(String section) => 'הערות · $section';
  @override
  String get allNotes => 'אַלע הערות';
  @override
  String get printTitle => 'דרוקן';
  @override
  String get printRestDays => 'שבת און יום טוב';
  @override
  String get printSchedule => 'לוח';
  @override
  String get printRestDaysIntro => 'דער לימוד פאר די קומענדיגע טעג, געדרוקט צו לערנען אן א מכשיר.';
  @override
  String get printScheduleIntro => 'א גאנץ יאר פונעם לוח, צו האלטן אינעם ספר.';
  @override
  String get printNotes => 'הערות';
  @override
  String get printBookmark => 'בוקמארק';
  @override
  String get printMiniBook => 'קליין ביכל';
  @override
  String get printMake => 'מאכן PDF';
  @override
  String get printSave => 'אפהיטן PDF';
  @override
  String printPages(int n) => n == 1 ? 'איין זייט' : '$n זייטן';
  @override
  String printWorking(int done, int total) => 'גרייט צו $done פון $total…';
  @override
  String get printNothing => 'קיין לימוד אויף די טעג.';
  @override
  String printSkipped(String what) => 'מען קען נישט דרוקן $what';
  @override
  String printSaved(String path) => 'אפגעהיטן אין $path';
  @override
  String get printDownloaded => 'PDF אראפגעלאדן';
  @override
  String printFailed(Object error) => 'מען קען נישט מאכן דעם PDF: $error';
  @override
  String printYearFrom(String date) => 'צוועלף חדשים פון $date';
  @override
  String get printCut => 'שניידט לויט די געשטריכלטע ליניעס.';
  @override
  String get citation => 'מקור';
  @override
  String get passageFailed => 'מ׳האט נישט געקענט ארויפברענגען דעם שטיקל.';
  @override
  String get noPreview => 'נישטא קיין פארקוק פאר דעם מקור.';
  @override
  String get sefaria => 'ספריא';
  @override
  String get openLink => 'עפענען דעם לינק';
  @override
  String get goToPassage => 'גיין צום שטיקל';
  @override
  String get searchHint => 'זוכן אין אראפגענומענע ספרים — לשון קודש, ענגליש אדער טראנסקריפציע';
  @override
  String get thisVolume => 'דער באנד';
  @override
  String get thisBook => 'דער ספר';
  @override
  String get everything => 'אלעס';
  @override
  String passagesIn(int hits, int vols) => '${hits == 1 ? 'איין שטיקל' : '$hits שטיקלעך'} אין ${volumes(vols)}';
  @override
  String get searchOffline => 'זוכן ליינט נאר אראפגענומענע בענד, דערפאר ארבעט עס אן אינטערנעט. נעמט אראפ דעם באנד כדי צו זוכן אין אים.';
  @override
  String notDownloaded(int n) => '$n נישט אראפגענומען';
  @override
  String get entireLibrary => 'די גאנצע ארטסקראל ביבליאטעק';
  @override
  String get allTheseWords => 'אלע ווערטער';
  @override
  String get exactPhrase => 'גענוי ווי געשריבן';
  @override
  String get anyOfTheseWords => 'סיי וועלכע ווארט';
  @override
  String get searchTranslation => 'איבערזעצונג';
  @override
  String get searchOriginal => 'מקור';
  @override
  String get searchLibraryHint => 'זוכן אין אלע ארטסקראל בענד אנליין';
  @override
  String searchLibraryCount(int n) => n == 1 ? 'איין רעזולטאט' : '$n רעזולטאטן';
  @override
  String get searchLibraryOffline => 'זוכן אין דער גאנצער ביבליאטעק דארף אן אינטערנעט. די אנדערע זוכן אין וואס איז אראפגענומען, און ארבעטן אן אינטערנעט.';
  @override
  String searchLibraryFailed(String message) => 'ארטסקראל האט נישט געקענט זוכן: $message';
  @override
  String get notInYourLibrary => 'נישט אין אייער ביבליאטעק';
  @override
  String get loadMoreResults => 'נאך רעזולטאטן';
  @override
  String get closeEsc => 'פארמאכן (Esc)';
  @override
  String get noCounterpart => 'נישטא קיין פאראלעלער טעקסט פאר דעם שטיקל.';
  @override
  String get readerMode => 'לערן־מאדוס';
  @override
  String get segment => 'שטיקל';
  @override
  String get previous => 'פריערדיגע (→)';
  @override
  String get next => 'קומענדיגע (← / רווח)';
  @override
  String get leaveReaderMode => 'ארויס פון לערן־מאדוס';
  @override
  String get readerModeSegment => 'לערן־מאדוס: שטיקל נאך שטיקל';
  @override
  String get backTo => 'צוריק צו ';
  @override
  String pdfFailed(Object error) => 'מ׳קען נישט ווייזן דעם PDF: $error';
  @override
  String get dafFailed => 'מ׳האט נישט געקענט ארויפברענגען די צורת הדף.';
  @override
  String get mishnahFailed => 'מ׳האט נישט געקענט ארויפברענגען די משנה.';
  @override
  String get zoomIn => 'פארגרעסערן';
  @override
  String get zoomOut => 'פארקלענערן';
  @override
  String get fitPage => 'פאסן צום זייט';
  @override
  String get previousAmud => 'פֿריִערדיקער עמוד';
  @override
  String get nextAmud => 'קומענדיקער עמוד';
  @override
  String get zoomHintTouch => 'קניפּ אָדער טאָפּל־טאַפּ צו פֿאַרגרעסערן · שלעפּ צו רירן';
  @override
  String get zoomHintMouse => 'טאָפּל־קליק אָדער ctrl + סקראָל צו פֿאַרגרעסערן · שלעפּ צו רירן';
  @override
  String get stopTracking => 'אפשטעלן נאכפאלגן דעם לערנען';
  @override
  String readingSemantics(String program, String reference, int percent, bool finished) =>
      '$program $reference, $percent פראצענט${finished ? ', געענדיגט' : ''}';
  @override
  String dafSemantics(String daf, int percent) => '$daf, $percent פראצענט געלערנט';
  @override
  String get siyumCaps => 'סיום';
  @override
  String get finishedMesechta => 'איר האט געענדיגט די מסכת.';
  @override
  String get sections => 'שטיקלעך';
  @override
  String volumeWord(int n) => n == 1 ? 'באנד' : 'בענד';

  @override
  String get languageRow => 'שפּראַך · Language';
  @override
  String get languageSystem => 'לויט דעם מכשיר';
  @override
  String get artscrollAccount => 'ArtScroll קאנטע';
  @override
  String get appearance => 'אויסזען';
  @override
  String get theme => 'קאליר';
  @override
  String get themeAuto => 'אויטאמאטיש';
  @override
  String get themeLight => 'ליכטיג';
  @override
  String get themeDark => 'טונקל';
  @override
  String get themeCustom => 'אייגענע';
  @override
  String get customBackground => 'הינטערגרונט';
  @override
  String get customText => 'טעקסט־קאליר';
  @override
  String get customAccent => 'אקצענט';
  @override
  String get customAccent2 => 'צווייטער אקצענט';
  @override
  String get hexColour => 'קאליר־קאד';
  @override
  String get resetColours => 'צוריקשטעלן די קאלירן';
  @override
  String get apply => 'נוצן';
  @override
  String lowContrast(String ratio) => 'דער קאנטראסט פונעם טעקסט איז $ratio:1, ווייניגער ווי 4.5:1 וואס לייענט זיך גרינג.';
  @override
  String get readingStyle => 'לערן־סטיל';
  @override
  String get readingStyleHelp => 'דרוק: די אותיות פונעם ספר, אויסגעגליכן ווי געדרוקט. מאדערן: א ריינער שריפט אן עקן, מיט מער פלאץ צווישן די שורות.';
  @override
  String get paperWarmth => 'ווארעמקייט פון פאפיר';
  @override
  String get cool => 'קיל';
  @override
  String get ember => 'גלוט';
  @override
  String get highlight => 'אונטערשטרייכן';
  @override
  String get highlightColour => 'קאליר פון אונטערשטרייכן';
  @override
  String get text => 'טעקסט';
  @override
  String get lineSpacing => 'אפשטאנד צווישן שורות';
  @override
  String get columnWidth => 'ברייט פון דער קאלום';
  @override
  String get justify => 'אויסגלייכן ביידע זייטן';
  @override
  String get boldQuoted => 'דיקע אותיות פאר דעם לשון המקור';
  @override
  String get italics => 'שיפע אותיות';
  @override
  String get footnoteMarkers => 'צייכנס פון הערות';
  @override
  String get notesUnderPassage => 'הערות אונטער דעם שטיקל';
  @override
  String get notesUnderPassageHelp => 'אויף פאליצעס מיט קורצע הערות, ווי משניות';
  @override
  String get citations => 'מראה מקומות';
  @override
  String get editorialIntros => 'הקדמות פון די רעדאקטארן';
  @override
  String get ruleBetween => 'שטריך צווישן לשון קודש און ענגליש';
  @override
  String get reading => 'לערנען';
  @override
  String get citationsOpenIn => 'מראה מקומות עפענען זיך אין';
  @override
  String get preview => 'פארקוק';
  @override
  String get reader => 'לייענער';
  @override
  String get citationsHelp => 'דער פארקוק היט אייער ארט; דער לייענער פאסט זיך צו נאכגיין א קייט פון מקורות.';
  @override
  String get translationTooltip => 'איבערזעצונג ביים טאפן';
  @override
  String marginNotes(int n) => 'אויפֿן ראַנד פֿון בלאַט · $n';
  @override
  String get sefariaPreviews => 'טעקסטן פון ספריא';
  @override
  String get sefariaHelp => 'ברענגט פון sefaria.org ציטירטע טעקסטן און די פרייע אויסגאבע פון די ביבליאטעק (שטיינזאלץ און אנדערע). אויסגעלאשן, ווייזט מען נישט די פרייע אויסגאבע.';
  @override
  String get celebrateDay => 'פייערן דאס טאג׳ס לערנען';
  @override
  String get celebrateSiyum => 'פייערן א סיום';
  @override
  String get storage => 'אפגעהיטענע ספרים';
  @override
  String get proxy => 'פראקסי';
  @override
  String get about => 'וועגן';
  @override
  String get aboutText =>
      'א לייענער פאר דער דיגיטאלער ArtScroll ביבליאָטעק, וואס ארבעט אויך אן אינטערנעט. לערן־לוחות פון @hebcal/learning (BSD-2). שריפטן: Literata, Frank Ruhl Libre און Noto Rashi Hebrew (SIL OFL).';
  @override
  String get licenses => 'ליצענצן';
  @override
  String get smallerText => 'קלענערע אותיות';
  @override
  String get largerText => 'גרעסערע אותיות';
  @override
  String get connecting => 'מ׳פארבינדט זיך מיט ArtScroll…';
  @override
  String unreachable(bool needsProxy) => needsProxy
      ? 'מ׳קען נישט דערגרייכן ArtScroll. די וועב־ווערסיע דארף דעם OpenScroll פראקסי — שטעלט איין זיין אדרעס אין די איינשטעלונגען.'
      : 'מ׳קען נישט דערגרייכן ArtScroll. אראפגענומענע ספרים לאזן זיך ליינען אן אינטערנעט.';
  @override
  String indexing(String volume) => 'מ׳גרייט צו $volume צום זוכן…';
  @override
  String get notConnected => 'נישט פארבונדן';
  @override
  String accountStatusFailed(Object error) => 'מ׳האט נישט געקענט ליינען דעם מצב פון דער קאנטע: $error';
  @override
  String get linkedTo => 'פארבונדן מיט artscroll.com';
  @override
  String get useDifferentAccount => 'נוצן אן אנדערע קאנטע';
  @override
  String get signOut => 'ארויסגיין';
  @override
  String get linkPrompt => 'פארבינדט אייער artscroll.com קאנטע כדי צו עפענען די בענד וואס איר פארמאגט.';
  @override
  String get email => 'אימעיל';
  @override
  String get password => 'פאסווארט';
  @override
  String get cardNumber => 'נומער פון קארטל אויף דער קאנטע';
  @override
  String get cardHelp => 'ArtScroll פרעגט עס כדי צו זיין זיכער אז די קאנטע איז אייערע';
  @override
  String get linkAccount => 'פארבינדן די קאנטע';
  @override
  String get proxyHelp => 'לאזט ליידיג ווען דער פראקסי אליין שטעלט צו דעם בלאט.';
  @override
  String get proxyAddress => 'אדרעס פון פראקסי';
  @override
  String get usingThisSite => 'דער זייטל ווערט גענוצט אלס פראקסי';
  @override
  String proxySet(String value) => 'פראקסי איינגעשטעלט אויף $value';

  @override
  String get offline => 'אן אינטערנעט';
  @override
  String get offlineIntro => 'אלעס אויף די פאליצעס עפנט זיך אן אינטערנעט. בלעטער וואס איר לערנט ווערן אויך דא אפגעהיט.';
  @override
  String get queue => 'אין דער ריי';
  @override
  String get removeEverything => 'אויסמעקן אלעס?';
  @override
  String get removeEverythingMessage => 'יעדער אראפגענומענער באנד, די בלעטער אפגעהיט פון לערנען און די זוך־אינדעקסן וועלן ווערן אויסגעמעקט פון דעם מכשיר.';
  @override
  String get removeAll => 'אויסמעקן אלעס';
  @override
  String get nothingDownloaded => 'נאך גארנישט דא';
  @override
  String get nothingDownloadedMessage => 'נעמט אראפ א ספר, אדער לערנט פשוט: בלעטער וואס איר עפנט ווערן דא אפגעהיט.';
  @override
  String get removeFromDevice => 'אראפנעמען פון מכשיר';
  @override
  String get browseLibrary => 'צו דער ביבליאָטעק';
  @override
  String readingContents(int done, int total) => 'ליינט תוכן העניינים $done/$total';
  @override
  String files(int done, int total, int failed) => '$done/$total פיילס${failed > 0 ? ' · $failed דורכגעפאלן' : ''}';
  @override
  String extras(int done, int total) => 'בילדער און מראי מקומות $done/$total';
  @override
  String get stopped => 'אפגעשטעלט';
  @override
  String incomplete(int v, int f) => '$v נישט פארטיג · $f פיילס דורכגעפאלן';
  @override
  String get done => 'פארטיג';
  @override
  String get stop => 'אפשטעלן';
  @override
  String get dismiss => 'פארמאכן';
  @override
  String get subscriptionEnded => 'דער אבאנעמענט האט זיך געענדיקט';
  @override
  String subscriptionEndedMessage(String date) => 'דער ספר איז געקומען מיט דיין ArtScroll אבאנעמענט, וואס האט זיך געענדיקט $date. ווען ער באנייט זיך, עפנט זיך דער ספר ווידער.';
  @override
  String get checkAgain => 'נאכאמאל קוקן';
  @override
  String subscriptionGraceBanner(String date, String until) => 'דיין ArtScroll אבאנעמענט האט געדארפט באנייט ווערן $date. גיי אויפן אינטערנעט ביז $until כדי ווייטער צו לייענען זיינע ספרים.';
  @override
  String get subscriptionSection => 'אבאנעמענט';
  @override
  String get ownedSection => 'דיין ביבליאטעק';
  @override
  String get ownedWhole => 'די גאנצע ביבליאטעק געהערט צו דיר';
  @override
  String get ownedWholeHelp => 'איין מאל געקויפט. יעדער ספר עפנט זיך אויף שטענדיק, מיט און אן אינטערנעט, און עס איז גארנישט דא צו באנייען.';
  @override
  String get noSubscription => 'קיין אבאנעמענט. יעדער ספר אין דיין ביבליאטעק איז דיינער אויף שטענדיק, מיט און אן אינטערנעט.';
  @override
  String subscriptionPlan(String plans) => 'פלאן: $plans';
  @override
  String subscriptionPeriodEnds(String date) => 'די יעצטיגע תקופה ענדיקט זיך $date, און באנייט זיך דעמאלט אויב דער אבאנעמענט גייט ווייטער.';
  @override
  String subscriptionEndedOn(String date) => 'געענדיקט $date, און נישט באנייט.';
  @override
  String subscriptionGrace(String until) => 'נישט באשטעטיקט זינט עס איז געווען פעליג. זיינע ספרים לייענען זיך אן אינטערנעט ביז $until.';
  @override
  String subscriptionBooks(int subscribed) => '${volumes(subscribed)} דורך אבאנעמענט. ספרים וואס דו האסט געקויפט זענען דיינע אויף שטענדיק.';
  @override
  String subscriptionLastChecked(String when) => 'לעצטנס געקוקט $when';
  @override
  String get subscriptionNeverChecked => 'נאך נישט געקוקט';
  @override
  String get subscriptionCheckHelp => 'געקוקט ביי ArtScroll יעדעס מאל ווען דו ביסט אויפן אינטערנעט, יעדע פאר שעה.';

  @override
  String storageOnDevice(String size) => '$size אויף דעם מכשיר';
  @override
  String storageAllowed(String size) => 'פון $size ערלויבט';
  @override
  String legendDownloaded(String size) => 'אראפגענומען · $size';
  @override
  String legendKept(String size) => 'אפגעהיט פון לערנען · $size';
  @override
  String get showFilter => 'ווייזן';
  @override
  String get filterAll => 'אלעס';
  @override
  String get filterDownloaded => 'אראפגענומען';
  @override
  String get filterFromReading => 'פון לערנען';
  @override
  String shelfComplete(int done, int total) => done == total ? '$total פולע' : '$done פון $total פולע';
  @override
  String spineStored(String title, int percent) => '$title, $percent% אויף דעם מכשיר';
  @override
  String bookStored(int vols, int percent) => '${volumes(vols)} · $percent% אויף דעם מכשיר';
  @override
  String get volDownloaded => 'אראפגענומען';
  @override
  String volKept(int percent) => '$percent% אפגעהיט פון לערנען';
  @override
  String get volMissing => 'נישט אויף דעם מכשיר';
  @override
  String downloadRest(int vols) => 'אראפנעמען די איבעריגע (${volumes(vols)})';
  @override
  String get checkForUpdates => 'קוקן פאר דערהיינטיגונגען';
  @override
  String get updateReady => 'א נייע ווערסיע איז גרייט';
  @override
  String get updateLater => 'שפעטער';
  @override
  String get updateRestart => 'נאכאמאל אנהייבן';
  @override
  String updateAvailable(String version) => 'OpenScroll $version איז ארויס';
  @override
  String get updateInstall => 'דערהיינטיקן';
  @override
  String appVersion(String version, int build) => 'OpenScroll $version (בויאונג $build)';
  @override
  String get updateChecking => 'מען קוקט פאר דערהיינטיגונגען…';
  @override
  String get updateUpToDate => 'דערהיינטיקט';
  @override
  String updateDownloading(int percent) => 'מען נעמט אראפ א דערהיינטיגונג… $percent%';
  @override
  String updateReadyBuild(int build) => 'בויאונג $build איז גרייט. הייב נאכאמאל אן כדי עס צו נוצן.';
  @override
  String updateFailed(String why) => 'נישט געקענט דערהיינטיקן: $why';
  @override
  String get updateHelp => 'דערהיינטיגונגען נעמען זיך אראפ אליין ווען דו ביסט אויפן אינטערנעט, און ווערן גענוצט ביים נאכאמאל אנהייבן.';
  @override
  String updatesAvailable(int n) => n == 1 ? 'איין דערהיינטיגונג פאראן' : '$n דערהיינטיגונגען פאראן';
  @override
  String get updateAll => 'דערהיינטיקן אלעס';
  @override
  String get update => 'דערהיינטיקן';
  @override
  String get checkingForUpdates => 'מען קוקט פאר דערהיינטיגונגען…';
  @override
  String get upToDate => 'אלעס איז דערהיינטיקט';
  @override
  String get volUpdateAvailable => 'א דערהיינטיגונג איז פאראן';
  @override
  String get checkUpdatesOnLaunch => 'קוקן פאר דערהיינטיגונגען ביים עפענען';
  @override
  String get checkUpdatesHelp => 'איינמאל א טאג, שטילערהייט, פאר אראפגענומענע ספרים. ביים דערהיינטיקן קומט נאר וואס האט זיך געביטן.';
  @override
  String get autoUpdate => 'אינסטאלירן דערהיינטיגונגען אויטאמאטיש';
  @override
  String get autoUpdateHelp => 'וואס האט זיך געביטן קומט אראפ אינעם הינטערגרונט, אן ווארטן מען זאל דריקן דערהיינטיקן.';
  @override
  String get openBook => 'עפענען';
  @override
  String get remove => 'אוועקנעמען';
  @override
  String removeBook(String title) => 'אוועקנעמען $title?';
  @override
  String get removeBookMessage => 'די אראפגענומענע בענד און די בלעטער אפגעהיט פון לערנען ווערן אויסגעמעקט פון דעם מכשיר.';
  @override
  String get keepPagesRead => 'אפהיטן בלעטער וואס איך לערן';
  @override
  String keepLimit(String? limit) => limit == null ? 'אן א גרענעץ, ביז איר נעמט זיי אוועק' : 'ביז $limit, די עלטסטע גייען ערשט';
  @override
  String get keepOff => 'געעפנטע בלעטער ווערן גענוצט ביז איר מאכט צו די אפליקאציע';
  @override
  String get readingLimit => 'אפהיטן ביז';
  @override
  String get noLimit => 'אן א גרענעץ';

  @override
  String get prefetchTitle => 'היטן דאס קומענדיקע לערנען';
  @override
  String get einkSection => 'עלעקטראָנישע טינט';
  @override
  String get einkMode => 'עלעקטראָנישע־טינט מאָדע';
  @override
  String get einkModeHelp => 'שוואַרץ אויף ווײַס, אָן אַנימאַציע, בלעטערן און אַ קלאַוויאַטור אויפֿן עקראַן. גילט ווען די אַפּ הייבט זיך ווידער אָן.';
  @override
  String get einkRefresh => 'פֿולער רענעוו';
  @override
  String get einkRefreshHelp => 'רייניקן דעם עקראַן נאָך אַזוי פֿיל בלעטערונגען.';
  @override
  String everyTurns(int n) => 'יעדע $n זײַטן';
  @override
  String get exitApp => 'אַרויס פֿון OpenScroll';
  @override
  String get exitAppHelp => 'פֿאַרמאַכן די אַפּ און צוריק צום מכשיר.';
  @override
  String get frontlight => 'ליכט';
  @override
  String get refreshScreen => 'דערפֿרישן דעם עקראַן';
  @override
  String get wifiOn => 'Wi-Fi פֿאַרבונדן';
  @override
  String get wifiOff => 'Wi-Fi אויסגעלאָשן';
  @override
  String battery(int percent, bool charging) => charging ? 'באַטעריע $percent%, לאָדט זיך' : 'באַטעריע $percent%';

  @override
  String get prefetchHelp => 'היט שטילערהייט אפ די קומענדיקע טעג לערנען פון וואס איר גייט נאך, כדי עס זאל זיך עפענען אן אינטערנעט.';

  @override
  String get off => 'אויסגעלאשן';

  @override
  String get reminders => 'דערמאנונגען';
  @override
  String get remindIfNotLearned => 'דערמאנט מיך אויב איך האב נישט געלערנט ביז';
  @override
  String get remindIfNotLearnedHelp => 'מיט וואס איז ביז דעמאלט נאך נישט אנגעצייכנט.';
  @override
  String get readingReminderHelp => 'מיט דעם טאגס לימוד. ווערט נישט געשיקט ווען עס איז שוין אנגעצייכנט.';
  @override
  String get quietOnRestDays => 'שטיל אום שבת און יום טוב';
  @override
  String get quietOnRestDaysHelp => 'קיין דערמאנונגען נישט אום שבת און יום טוב, און נישט נאך חצות דעם טאג פריער.';
  @override
  String get remindersDenied => 'מעלדונגען פאר OpenScroll זענען אויסגעלאשן. דערלויבט זיי אין די סיסטעם־איינשטעלונגען.';
  @override
  String get remindersChannel => 'לערן־דערמאנונגען';
  @override
  String get reminderTapToOpen => 'טאפט עס צו עפענען.';
  @override
  String get notYetLearned => 'נאך נישט געלערנט היינט';
  @override
  String get allLearnedToday => 'אלעס געלערנט היינט';
  @override
  String get widgetOpenApp => 'עפנט OpenScroll פאר היינטיקן לימוד';
  @override
  String reviewsOwed(int n) => 'חזרה · $n';

  @override
  String nextDays(int n) => 'די קומענדיקע $n טעג';

  @override
  String readyOffline(int n) => 'די קומענדיקע $n טעג גרייט אן אינטערנעט';

  @override
  String get savedTitle => 'געהיטן';
  @override
  String get savedRemoved => 'אַוועקגענומען';
  @override
  String get undo => 'צוריק';
  @override
  String get bookmarks => 'צייכנס';
  @override
  String savedCount(int n) => '$n געהיטן';
  @override
  String get noBookmarks => 'נאך קיין צייכנס';
  @override
  String get noBookmarksMessage => 'טאפט דעם צייכן אין לייענער צו היטן אייער ארט אין יעדן ספר.';
  @override
  String get addNote => 'צולייגן א הערה';
  @override
  String get history => 'היסטאריע';
  @override
  String get nothingRead => 'נאך גארנישט געלערנט';
  @override
  String get nothingReadMessage => 'ערטער וואס איר לערנט ווערן דא געדענקט.';
  @override
  String get noteHint => 'א הערה פאר זיך';
  @override
  String get removeHighlight => 'אראפנעמען דאס אונטערשטרייכן';
  @override
  String get highlighted => 'אונטערגעשטראכן';
  @override
  String get highlights => 'אונטערשטרייכונגען';
  @override
  String get noteLabel => 'הערה';
  @override
  String get editNote => 'רעדאקטירן די הערה';
  @override
  String get noteSaved => 'די הערה איז געהיטן';
  @override
  String get ribbon => 'בענדל';
  @override
  String get ribbons => 'בענדלעך';
  @override
  String get ribbonPage => 'צייכענען דעם בלאט מיט א בענדל';
  @override
  String get ribbonRemove => 'אראפנעמען דאס בענדל';
  @override
  String get tags => 'טעגס';
  @override
  String get savedAll => 'אלע';
  @override
  String get savedAllTags => 'אלע טעגס';
  @override
  String get savedNothingMatches => 'גארנישט פאסט צו די פילטערס';
  @override
  String get noSaved => 'נאך גארנישט געהיטן';
  @override
  String get noSavedMessage => 'קלייבט אויס א פראזע אינעם לייענער צו צייכענען, אונטערשטרייכן אדער שרייבן א הערה, אדער טאפט דאס בענדל איבער א בלאט.';
  @override
  String get syncTitle => 'צייכנס, הערות און אונטערשטרייכונגען';
  @override
  String get syncExplain => 'סינכראניזירט מיט אייער ArtScroll חשבון: די זעלבע וואס די ArtScroll אפליקאציע ווייזט.';
  @override
  String get syncLocalOnly => 'געהיטן אויף דעם מכשיר. פארבינדט אן ArtScroll חשבון צו סינכראניזירן זיי מיט דער ArtScroll אפליקאציע.';
  @override
  String get syncNow => 'סינכראניזירן יעצט';
  @override
  String get syncing => 'סינכראניזירט…';
  @override
  String get syncNever => 'נאך נישט סינכראניזירט';
  @override
  String get syncOffline => 'נישט פארבונדן: די ענדערונגען וועלן סינכראניזירט ווערן ווען איר זענט צוריק אנליין';
  @override
  String syncedAt(String ago) => 'סינכראניזירט $ago';
  @override
  String syncPending(int n) => n == 1 ? 'איין ענדערונג ווארט אויף סינכראניזירן' : '$n ענדערונגען ווארטן אויף סינכראניזירן';
  @override
  String syncFailed(String error) => 'דאס סינכראניזירן האט זיך אפגעשטעלט: $error';

  @override
  String get scheduleGone => 'דער סדר עקזיסטירט שוין נישט.';
  @override
  String contentsUnavailable(Object e) => 'דער תוכן העניינים איז נישט צו באקומען: $e';
  @override
  String progressLearned(int p, int d, int t) => '$p% · $d פון $t געלערנט';
  @override
  String get pausedLower => 'אפגעשטעלט';
  @override
  String get streak => 'נאכאנאנד';
  @override
  String get finishes => 'ענדיגט זיך';
  @override
  String get behind => 'שולדיג';
  @override
  String perDay(int n) => '$n א טאג';
  @override
  String learnLabel(String label) => 'לערנען $label';
  @override
  String get pause => 'אפשטעלן';
  @override
  String get resume => 'ווייטער פירן';
  @override
  String owedTitle(int n) => 'שולדיג · $n';
  @override
  String get calendar => 'לוח';
  @override
  String get finishedMazelTov => 'געענדיגט. מזל טוב!';
  @override
  String get nothingInWeeks => 'גארנישט פלאנירט אין די וואכן.';
  @override
  String get showMoreWeeks => 'נאך פיר וואכן';
  @override
  String deleteTitle(String name) => 'אויסמעקן $name?';
  @override
  String get deleteScheduleMessage => 'דער סדר מיט זיין פלאן ווערט אויסגעמעקט. טעג וואס זענען שוין אנגעצייכנט אלס געלערנט בלייבן אין אייער היסטאריע.';
  @override
  String get missed => 'פארפעלט';
  @override
  String get editSchedule => 'רעדאגירן דעם סדר';
  @override
  String get book => 'ספר';
  @override
  String get stepBy => 'לערנען לויט';
  @override
  String rangeLabel(int count, int total, UnitKind k) => 'פון ביז · $count פון $total ${unitMany(k)}';
  @override
  String get noContentsYet => 'נאך קיין תוכן העניינים פאר דעם ספר. עפנט אים אין דער ביבליאָטעק ווען איר זענט פארבונדן, און פרובירט נאכאמאל.';
  @override
  String noUnits(UnitKind k) => 'דער ספר האט נישט קיין ${unitMany(k)}; פרובירט אן אנדער מאס.';
  @override
  String get from => 'פון';
  @override
  String get to => 'ביז';
  @override
  String get pace => 'טעמפא';
  @override
  String get soMuchADay => 'אזויפיל א טאג';
  @override
  String get finishByDate => 'ענדיגן ביז א דאטום';
  @override
  String get fewer => 'ווייניגער';
  @override
  String get more => 'מער';
  @override
  String unitsADay(UnitKind k) => '${unitMany(k)} א טאג';
  @override
  String get finishBy => 'ענדיגן ביז';
  @override
  String get days => 'טעג';
  @override
  String get start => 'אנהייבן';
  @override
  String get learnOn => 'לערנען אום';
  @override
  String get daysOff => 'פרייע טעג';
  @override
  String get addDayOff => 'צולייגן א פרייען טאג';
  @override
  String get ifMissed => 'אויב מ׳פארפעלט א טאג';
  @override
  String get keepDates => 'היטן די דאטומס';
  @override
  String get pushForward => 'אפלייגן ווייטער';
  @override
  String get keepDatesHelp => 'יעדער טאג האט זיין חלק; א פארפעלטער בלייבט שולדיג.';
  @override
  String get pushForwardHelp => 'דער פלאן ווארט אויף אייך: א פארפעלטער חלק ווערט דעם קומענדיגן טאג׳ס.';
  @override
  String get name => 'נאמען';
  @override
  String get hebrewNameOptional => 'נאמען אויף לשון קודש (ברשות)';
  @override
  String get noLearningDays => 'נישטא קיין לערן־טעג אין דעם פלאן.';
  @override
  String planSpan(String from, String to, int days) => 'פון $from ביז $to · $days לערן־טעג';
  @override
  String firstPortion(String label) => 'ערשטע: $label';
  @override
  String get createSchedule => 'שאפן דעם סדר';
  @override
  String get whichBookHint => 'וועלכער ספר? שבת, קיצור, משנה ברכות…';

  @override
  String get addToCalendar => 'צולייגן צום קאלענדאר';

  @override
  String get next30Days => 'די קומענדיקע 30 טעג';

  @override
  String get untilFinish => 'ביזן סיום';

  @override
  String calendarSaved(String path) => 'דער קאלענדאר איז געהיט אין $path';

  @override
  String get calendarDownloaded => 'די קאלענדאר־טעקע איז אראפגענומען';

  @override
  String calendarFailed(Object error) => 'קען נישט היטן דעם קאלענדאר: $error';

  @override
  String get nothingToExport => 'גארנישט פלאנירט צוצולייגן.';

  @override
  String get loading => 'OpenScroll לאדט זיך';
  @override
  String couldNotStart(Object error) => 'OpenScroll האט זיך נישט געקענט אנהייבן.\n$error';
  @override
  String get installApp => 'אינסטאלירן OpenScroll';

  // ── Chazarah and stats ──
  @override
  String get chazarah => 'חזרה';
  @override
  String get chazarahCaps => 'חזרה';
  @override
  String spacingLabel(int days) => switch (days) { 1 => 'אַ טאָג', 7 => 'אַ וואָך', 14 => '2 וואָכן', 30 => 'אַ חודש', 60 => '2 חדשים', 90 => '3 חדשים', 180 => 'אַ האַלב יאָר', 365 => 'אַ יאָר', _ => '$days טעג' };
  @override
  String get wholeReview => 'די גאַנצע מסכתא';
  @override
  String lateBy(int days) => days == 1 ? 'אַ טאָג שפּעטער' : '$days טעג שפּעטער';
  @override
  String get skip => 'איבערשפּרינגען';
  @override
  String skipHeld(int n) => 'נאָך $n וואַרטן · איבערשפּרינגען';
  @override
  String get chazarahPlans => 'חזרה־פּלענער';
  @override
  String get chazarahHelp => 'חזר׳ן וואָס איר האָט געלערנט. די חזרות קומען פון די טעג וואָס איר האָט אָנגעצייכנט ווי געלערנט, ווײַזן זיך אויפֿן היינטיקן בלאַט אונטער „חזרה”, און וואַרטן אויף אײַך אויב איר האָט פֿאַרפֿעלט — ביז אַ געוויסער גרענעץ.';
  @override
  String get noProgrammes => 'גייט נאָך אַ טעגלעכן לימוד אָדער מאַכט אַ סדר כּדי צו פּלאַנירן אירע חזרות.';
  @override
  String get chazarahOff => 'אויסגעלאָשן';
  @override
  String get reviewEachPortion => 'חזר׳ן יעדן חלק';
  @override
  String get reviewEachHelp => 'מיט אַ צווישנצײַט: נאָך אַ מאָל נאָך יעדן פֿון די';
  @override
  String get addInterval => 'צולייגן';
  @override
  String get resetDefault => 'צוריק צו אַ טאָג · אַ וואָך · אַ חודש';
  @override
  String get reviewWhole => 'חזר׳ן די גאַנצע מסכתא בײַם סיום';
  @override
  String get reviewWholeHelp => 'ווען דער לעצטער חלק פֿון אַ מסכתא אָדער ספֿר איז געלערנט';
  @override
  String get stats => 'לערן־סטאַטיסטיק';
  @override
  String get statsShort => 'סטאַטיסטיק';
  @override
  String get thisWeek => 'די וואָך';
  @override
  String get thisMonth => 'דעם חודש';
  @override
  String get currentStreak => 'יעצטיקער נאכאנאנד';
  @override
  String get longestStreak => 'לענגסטער נאכאנאנד';
  @override
  String duration(int seconds) { final m = seconds ~/ 60; return m < 60 ? '$m מינ׳' : '${m ~/ 60} שע׳ ${m % 60} מינ׳'; }
  @override
  String daysCount(int n) => n == 1 ? 'אַ טאָג' : '$n טעג';
  @override
  String get readingTime => 'לערן־צײַט';
  @override
  String get readingTimeHelp => 'געציילט ווען אַ ספֿר איז אָפֿן פֿאַר אײַך; עס שטעלט זיך אָפּ צוויי מינוט נאָכן לעצטן בלעטערן אָדער אָנרירן.';
  @override
  String get mostRead => 'מערסט געלערנט דעם חודש';
  @override
  String get completed => 'געענדיקט';
  @override
  String portions(int n) => n == 1 ? 'אַ טאָג געלערנט' : '$n טעג געלערנט';
  @override
  String reviewsDoneCount(int n) => n == 1 ? 'איין חזרה' : '$n חזרות';
  @override
  String paceLine(String what, String date) => 'אין דעם טעמפּאָ וועט איר ענדיקן $what דעם $date';
  @override
  String onPlan(String date) => 'לויטן סדר $date';
  @override
  String daysOf(int n, int of) => '$n פֿון די לעצטע $of טעג';
  @override
  String perWeek(String n, String units) => '$n $units אַ וואָך';
  @override
  String get noPace => 'נישט גענוג געלערנט לעצטנס צו זאָגן אַ טעמפּאָ.';
  @override
  String get siyumim => 'סיומים';
  @override
  String get noSiyumim => 'נאָך קיין סיומים — יעדע מסכתא וואָס איר ענדיקט וועט זײַן דאָ.';
  // ── Statements and iyunim ──
  @override
  String statementType(StatementType t) => switch (t) {
        StatementType.statement => 'מימרא',
        StatementType.question => 'קשיא',
        StatementType.answer => 'תירוץ',
        StatementType.inquiry => 'איבעיא',
        StatementType.proof => 'ראיה',
      };
  @override
  String get statementBreakdown => 'פארבן קשיות און תירוצים';
  @override
  String get statementBreakdownHelp => 'צייכנט יעדן שטיקל גמרא ווי א מימרא, קשיא, תירוץ, איבעיא אדער ראיה';
  @override
  String get statementColours => 'קאלירן פון די שטיקלעך';
  @override
  String get singleColour => 'איין קאליר פאר אלע';
  @override
  String get singleColourName => 'דער איינציקער קאליר';
  @override
  String get sugyaOutline => 'מהלך פון דער סוגיא';
  @override
  String get outlineEmpty => 'אין דעם שטיקל זענען נישטא קיין צייכנטע מימרות.';
  @override
  String get newSugya => 'נייע סוגיא';
  @override
  String get continuedStatement => 'המשך';
  @override
  String get subnotesTitle => 'עיונים און שינויי נוסחאות';
  @override
  String get subnotesHelp => 'טיפערע הערות וואס די הערות ווייזן אָן, אין משניות און ירושלמי';
  @override
  String subnoteMode(SubnoteMode m) => switch (m) {
        SubnoteMode.inline => 'אין דער הערה',
        SubnoteMode.collapsed => 'צונויפגעלייגט',
        SubnoteMode.hidden => 'באהאלטן',
        SubnoteMode.bottom => 'צום סוף',
      };

  @override
  String get onThePage => 'אויפֿן בלאַט';
  @override
  String get dafLightCommentaries => 'צייכן אָן מפֿרשים ביים טאַפּן';
  @override
  String get dafShowMarginNotes => 'ווײַז די הגהות פֿון ראַנד';
  @override
  String get dafTogglesHelp => 'באַשטימט וואָס ווערט אָנגעצייכנט ביים טאַפּן און וואָס ווײַזט זיך אין פֿענצטערל. דער געדרוקטער בלאַט אַליין ענדערט זיך נישט.';
  @override
  String get dafCommentaries => 'מפֿרשים';
  @override
  String get dafAnnotations => 'הגהות';
  @override
  String get dafNothingLinked => 'גאָרנישט אויף דעם בלאַט איז פֿאַרבונדן מיט זײַנע ווערטער';
  @override
  String dafShelfName(String shelf) => shelf == 'yer' ? 'תּלמוד ירושלמי' : 'תּלמוד בבֿלי';
  @override
  String get wholeAmud => 'ביאור פֿון גאַנצן עמוד';
  @override
  String get wholeAmudHelp => 'דער ענגלישער ביאור פֿון גאַנצן עמוד לעבן בלאַט, וואָס גייט נאָך ביים סקראָלן';
  @override
  String get nativeChrome => 'iOS גלאָז־פּאַסן';
  @override
  String get nativeChromeHelp => 'דער סיסטעמס אייגענע לשונות־פּאַס און קנעפּלעך. אויסגעלאָשן, ציכנט די אַפּ אירע אייגענע';
  @override
  String amudPanelTitle(String label) => 'ביאור · $label';
  @override
  String get amudNoTranslation => 'דער ביאור פֿון דעם עמוד איז נישט אין דײַן ביבליאָטעק';
  @override
  String get gemaraRegion => 'גמרא';
  @override
  String get yourMarks => 'דײַנע צייכנס';
  // ── Learn together ─────────────────────────────────────────────────────────
  @override
  String get togetherTitle => 'לערנען בחברותא';
  @override
  String get togetherIntro => 'גייט מיט אויפן זעלבן בלאט ווי א חברותא אויף אן אנדער מכשיר, און זעט ביי וועלכן שטיקל ער האלט.';
  @override
  String get togetherPrivacy => 'די מכשירים פארבינדן זיך גלייך איינער מיטן אנדערן. דער OpenScroll זייטל שטעלט זיי נאר צוזאמען: ער זעט נישט וואס מען לערנט, און דער קאד גייט אויס נאך צען מינוט. גארנישט פון דעם חשבון ווערט געטיילט.';
  @override
  String get togetherYourName => 'דיין נאמען';
  @override
  String get togetherYourColour => 'דיין קאליר';
  @override
  String get togetherHost => 'אנהייבן א חברותא';
  @override
  String get togetherJoin => 'זיך אנשליסן';
  @override
  String get togetherCodeLabel => 'דער קאד פון דיין חברותא';
  @override
  String get togetherShareCode => 'שיקן דעם קאד';
  @override
  String togetherShareText(String code) => 'קום לערנען מיט מיר אין OpenScroll: עפן לערנען בחברותא און קלאפ אריין $code';
  @override
  String get togetherWaiting => 'מען ווארט אז די חברותא זאל אריינקלאפן דעם קאד…';
  @override
  String get togetherConnecting => 'מען פארבינדט זיך…';
  @override
  String togetherWith(String name) => 'לערנט מיט $name';
  @override
  String get togetherPartner => 'די חברותא';
  @override
  String get togetherRelayed => 'דורך א רעלעי';
  @override
  String get togetherDirect => 'גלייך';
  @override
  String get togetherFollow => 'נאכגיין די חברותא';
  @override
  String get togetherFollowHelp => 'גיין וואו ער גייט. אינמיטן ליינען פרעגט מען פריער.';
  @override
  String get togetherGoToPartner => 'גיין צו דער חברותא';
  @override
  String get togetherBring => 'ברענגען די חברותא אהער';
  @override
  String get togetherBrought => 'געבעטן די חברותא צו קומען אהער';
  @override
  String get togetherLeave => 'ארויסגיין';
  @override
  String get togetherEnded => 'דאס לערנען צוזאמען האט זיך געענדיגט';
  @override
  String togetherMoved(String name, String place) => '$name איז ביי $place';
  @override
  String togetherAsks(String name, String place) => '$name בעט דו זאלסט קומען צו $place';
  @override
  String get togetherGo => 'גיין';
  @override
  String get togetherNotNow => 'נישט יעצט';
  @override
  String get togetherServer => 'OpenScroll זייטל';
  @override
  String get togetherServerHelp => 'לערנען בחברותא דארף א OpenScroll זייטל וואס זאל צוזאמענשטעלן די צוויי מכשירים. שרייבט אריין זיין אדרעס.';
  @override
  String togetherFailure(TogetherFailure f) => switch (f) {
        TogetherFailure.unavailable => 'לערנען בחברותא איז נישטא אויף דעם זייטל.',
        TogetherFailure.notFound => 'קיין חברותא מיט דעם קאד. קוקט עס איבער אדער בעט א נייעם: א קאד האלט צען מינוט.',
        TogetherFailure.taken => 'עמעצער האט זיך שוין אנגעשלאסן מיט דעם קאד.',
        TogetherFailure.rateLimited => 'צו פיל פרואוון. ווארט א מינוט און פרובירט נאכאמאל.',
        TogetherFailure.offline => 'מען קען נישט דערגרייכן דעם זייטל. קוקט איבער די פארבינדונג.',
        TogetherFailure.connection => 'די מכשירים האבן זיך נישט געקענט פארבינדן.',
      };
}

/// The interface's strings, from anywhere with a context.
extension StringsContext on BuildContext {
  S get t => S.of(this);
}
