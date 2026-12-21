import 'package:material_ui/material_ui.dart';

import 'strings.dart';

/// Learn mode's words, in English, Hebrew and Yiddish.
///
/// Kept apart from strings.dart so a feature this size does not collide with
/// every other branch that adds a string there, under the same rule: one
/// abstract class, one implementation per language, so a string added and
/// not translated is a compile error.
abstract class LearnStrings {
  const LearnStrings();

  static LearnStrings of(BuildContext context) => forCode(S.of(context).code);
  static LearnStrings forCode(String code) => switch (code) {
        'he' => const _He(),
        'yi' => const _Yi(),
        _ => const _En(),
      };

  String get title;
  String get intro;
  String get mechanic;
  String get mechanicCount;
  String get mechanicSpaced;
  String get mechanicCountHelp;
  String get mechanicSpacedHelp;
  String hideAfter(int n);
  String get hideRate;
  String get lemmaWeight;
  String get calibrate;
  String get recalibrate;
  String get calibrateHelp;
  String get notCalibrated;
  String calibratedKnown(int bands, int total);
  String get calibrationTitle;
  String calibrationGroup(int n, int total);
  String get calibrationTap;
  String get next;
  String get finish;
  String get skip;
  String get review;
  String get reviewHelp;
  String get reviewEmpty;
  String get showMeaning;
  String get knewIt;
  String get didntKnow;
  String get reviewDone;
  String cardsLeft(int n);
  String progress(int met, int known);
  String get startOver;
  String get startOverConfirm;
  String get onDaf;
  String get onDafHelp;
  String get sync;
  String get syncPrivacy;
  String get analysisPrivacy;
  String get syncNeedsAccount;
  String get syncNow;
  String get syncing;
  String syncFailed(String why);
  String get server;
  String get serverHelpWeb;
  String get serverHelpNative;
  String unavailable(String why);

  /// A paragraph whose glosses are still with the model.
  String get glossing;

  /// The section's analysis on its way: [done] of [total] phrases in.
  String glossingProgress(int done, int total);
  String get analysing;
  String get settingsLink;
}

class _En extends LearnStrings {
  const _En();
  @override
  String get title => 'Learn';
  @override
  String get intro =>
      'A gloss under every Hebrew and Aramaic word. Once you have read a word often enough, its gloss goes. Tap a bare word once for a hint and again for its meaning — asking for the meaning sets the word back.';
  @override
  String get mechanic => 'How words are learned';
  @override
  String get mechanicCount => 'By readings';
  @override
  String get mechanicSpaced => 'Spaced repetition';
  @override
  String get mechanicCountHelp => 'A word loses its gloss once it has been read enough times.';
  @override
  String get mechanicSpacedHelp =>
      'Each word is due again after an interval that grows each time you read it without help. A word you have not met for a long while gets its gloss back.';
  @override
  String hideAfter(int n) => 'Hide after $n ${n == 1 ? 'reading' : 'readings'}';
  @override
  String get hideRate => 'How fast they go';
  @override
  String get lemmaWeight => 'Credit for other forms of a word';
  @override
  String get calibrate => 'Calibrate';
  @override
  String get recalibrate => 'Recalibrate';
  @override
  String get calibrateHelp => 'Mark the words you already know, so the commonest words are not glossed for you.';
  @override
  String get notCalibrated => 'Not calibrated yet';
  @override
  String calibratedKnown(int bands, int total) => 'You know $bands of $total word groups';
  @override
  String get calibrationTitle => 'Which of these words do you know?';
  @override
  String calibrationGroup(int n, int total) => 'Group $n of $total · from the commonest words to the rarest';
  @override
  String get calibrationTap => 'Tap every word you would understand in a sentence.';
  @override
  String get next => 'Next';
  @override
  String get finish => 'Finish';
  @override
  String get skip => 'Skip';
  @override
  String get review => 'Word review';
  @override
  String get reviewHelp => 'The words you ask about most, as flashcards.';
  @override
  String get reviewEmpty => 'Nothing to review yet. Words you ask about in Learn mode collect here.';
  @override
  String get showMeaning => 'Show meaning';
  @override
  String get knewIt => 'Knew it';
  @override
  String get didntKnow => "Didn't know";
  @override
  String get reviewDone => 'That is all for now.';
  @override
  String cardsLeft(int n) => '$n left';
  @override
  String progress(int met, int known) => '$met words met · $known learned';
  @override
  String get startOver => 'Start over';
  @override
  String get startOverConfirm => 'Forget every word you have learned, on all your devices?';
  @override
  String get onDaf => 'Glosses on the page';
  @override
  String get onDafHelp => 'Tiny glosses over the words you have not learned yet. Zoom in to read them.';
  @override
  String get sync => 'Sync progress across devices';
  @override
  String get syncPrivacy =>
      'What syncs is which words you have read and how often — numbers, no text. To prove which account it is, the app sends the server its ArtScroll session for a moment; the server keeps only an anonymous code made from the account — never your account number, email, session or device id. Off keeps progress on this device only.';
  @override
  String get analysisPrivacy =>
      'To gloss a page, its Hebrew words and their English translation are sent to the OpenScroll server, which asks a model on Cloudflare Workers AI. Only the glosses are kept — shared by every reader, so each page is analysed once — never the text itself.';
  @override
  String get syncNeedsAccount => 'Link an ArtScroll account to sync.';
  @override
  String get syncNow => 'Sync now';
  @override
  String get syncing => 'Syncing…';
  @override
  String syncFailed(String why) => 'Not synced: $why';
  @override
  String get server => 'Learn server';
  @override
  String get serverHelpWeb => 'The OpenScroll deployment that serves Learn mode. Empty: this site.';
  @override
  String get serverHelpNative => 'The address of the OpenScroll deployment (Cloudflare) that serves Learn mode.';
  @override
  String unavailable(String why) => 'Learn mode is unavailable: $why';
  @override
  String get glossing => 'Glossing…';
  @override
  String glossingProgress(int done, int total) => 'Glossing… $done of $total phrases';
  @override
  String get analysing => 'Analysing…';
  @override
  String get settingsLink => 'Learn settings';
}

class _He extends LearnStrings {
  const _He();
  @override
  String get title => 'לימוד מילים';
  @override
  String get intro =>
      'תרגום קצר מתחת לכל מילה בעברית ובארמית. מילה שקראת די פעמים מאבדת את התרגום. הקשה אחת על מילה חשופה נותנת רמז, והקשה שנייה את פירושה — ובקשת הפירוש מחזירה את המילה לאחור.';
  @override
  String get mechanic => 'איך לומדים מילים';
  @override
  String get mechanicCount => 'לפי מספר קריאות';
  @override
  String get mechanicSpaced => 'חזרה מרווחת';
  @override
  String get mechanicCountHelp => 'מילה מאבדת את התרגום אחרי שנקראה מספיק פעמים.';
  @override
  String get mechanicSpacedHelp => 'כל מילה חוזרת אחרי מרווח שגדל בכל פעם שקראת אותה בלי עזרה. מילה שלא פגשת זמן רב מקבלת שוב את התרגום.';
  @override
  String hideAfter(int n) => 'הסתר אחרי $n ${n == 1 ? 'קריאה' : 'קריאות'}';
  @override
  String get hideRate => 'באיזה קצב הן נעלמות';
  @override
  String get lemmaWeight => 'זיכוי על צורות אחרות של המילה';
  @override
  String get calibrate => 'כיול';
  @override
  String get recalibrate => 'כיול מחדש';
  @override
  String get calibrateHelp => 'סמן את המילים שאתה כבר יודע, כדי שהמילים הנפוצות לא יתורגמו לך.';
  @override
  String get notCalibrated => 'עוד לא כויל';
  @override
  String calibratedKnown(int bands, int total) => 'אתה יודע $bands מתוך $total קבוצות מילים';
  @override
  String get calibrationTitle => 'אילו מהמילים האלה אתה יודע?';
  @override
  String calibrationGroup(int n, int total) => 'קבוצה $n מתוך $total · מהנפוצות לנדירות';
  @override
  String get calibrationTap => 'הקש על כל מילה שהיית מבין במשפט.';
  @override
  String get next => 'הבא';
  @override
  String get finish => 'סיום';
  @override
  String get skip => 'דלג';
  @override
  String get review => 'חזרה על מילים';
  @override
  String get reviewHelp => 'המילים ששאלת עליהן הכי הרבה, ככרטיסיות.';
  @override
  String get reviewEmpty => 'אין עדיין על מה לחזור. מילים ששאלת עליהן בלימוד מילים נאספות כאן.';
  @override
  String get showMeaning => 'הצג פירוש';
  @override
  String get knewIt => 'ידעתי';
  @override
  String get didntKnow => 'לא ידעתי';
  @override
  String get reviewDone => 'זה הכל לעכשיו.';
  @override
  String cardsLeft(int n) => 'נותרו $n';
  @override
  String progress(int met, int known) => '$met מילים נפגשו · $known נלמדו';
  @override
  String get startOver => 'להתחיל מחדש';
  @override
  String get startOverConfirm => 'לשכוח את כל המילים שלמדת, בכל המכשירים?';
  @override
  String get onDaf => 'תרגום על הדף';
  @override
  String get onDafHelp => 'תרגום זעיר מעל המילים שעוד לא למדת. הגדל כדי לקרוא.';
  @override
  String get sync => 'סנכרון ההתקדמות בין מכשירים';
  @override
  String get syncPrivacy =>
      'מה שמסונכרן הוא אילו מילים קראת וכמה פעמים — מספרים, בלי טקסט. כדי להוכיח איזה חשבון זה, האפליקציה שולחת לשרת לרגע את חיבור ArtScroll שלה; השרת שומר רק קוד אנונימי שנגזר מהחשבון — לעולם לא את מספר החשבון, הדוא״ל, החיבור או מזהה המכשיר. כבוי — ההתקדמות נשארת במכשיר זה בלבד.';
  @override
  String get analysisPrivacy =>
      'כדי לתרגם דף, מילותיו בעברית ותרגומן לאנגלית נשלחים לשרת של OpenScroll, השואל מודל ב־Cloudflare Workers AI. נשמרים רק התרגומים הקצרים — משותפים לכל הקוראים, כך שכל דף מנותח פעם אחת — ולעולם לא הטקסט עצמו.';
  @override
  String get syncNeedsAccount => 'קשר חשבון ArtScroll כדי לסנכרן.';
  @override
  String get syncNow => 'סנכרן עכשיו';
  @override
  String get syncing => 'מסנכרן…';
  @override
  String syncFailed(String why) => 'לא סונכרן: $why';
  @override
  String get server => 'שרת לימוד המילים';
  @override
  String get serverHelpWeb => 'התקנת OpenScroll המשרתת את לימוד המילים. ריק: האתר הזה.';
  @override
  String get serverHelpNative => 'הכתובת של התקנת OpenScroll (Cloudflare) המשרתת את לימוד המילים.';
  @override
  String unavailable(String why) => 'לימוד המילים אינו זמין: $why';
  @override
  String get glossing => 'מכין תרגום מילים…';
  @override
  String glossingProgress(int done, int total) => 'מכין תרגום מילים… $done מתוך $total קטעים';
  @override
  String get analysing => 'מנתח…';
  @override
  String get settingsLink => 'הגדרות לימוד המילים';
}

class _Yi extends LearnStrings {
  const _Yi();
  @override
  String get title => 'ווערטער לערנען';
  @override
  String get intro =>
      'א קורצער טייטש אונטער יעדן ווארט אין לשון קודש און ארמיש. א ווארט וואס דו האסט גענוג מאל געלייענט פארלירט דעם טייטש. איין מאל טאפן א נאקעט ווארט גיט א רמז, נאכאמאל — דעם פשט; און בעטן דעם פשט שטעלט דאס ווארט צוריק.';
  @override
  String get mechanic => 'ווי אזוי מען לערנט ווערטער';
  @override
  String get mechanicCount => 'לויט וויפיל מאל געלייענט';
  @override
  String get mechanicSpaced => 'חזרה מיט אינטערוואלן';
  @override
  String get mechanicCountHelp => 'א ווארט פארלירט דעם טייטש ווען מען האט עס גענוג מאל געלייענט.';
  @override
  String get mechanicSpacedHelp => 'יעדעס ווארט קומט צוריק נאך אן אינטערוואל וואס וואקסט יעדעס מאל דו לייענסט עס אן הילף. א ווארט וואס דו האסט לאנג נישט געטראפן באקומט צוריק דעם טייטש.';
  @override
  String hideAfter(int n) => 'באהאלטן נאך $n מאל';
  @override
  String get hideRate => 'ווי שנעל זיי גייען אוועק';
  @override
  String get lemmaWeight => 'קרעדיט פאר אנדערע פארמען פונעם ווארט';
  @override
  String get calibrate => 'קאליברירן';
  @override
  String get recalibrate => 'נאכאמאל קאליברירן';
  @override
  String get calibrateHelp => 'צייכן אן די ווערטער וואס דו קענסט שוין, כדי די געוויינלעכסטע ווערטער זאלן נישט ווערן געטייטשט.';
  @override
  String get notCalibrated => 'נאך נישט קאליברירט';
  @override
  String calibratedKnown(int bands, int total) => 'דו קענסט $bands פון $total גרופעס ווערטער';
  @override
  String get calibrationTitle => 'וועלכע פון די ווערטער קענסטו?';
  @override
  String calibrationGroup(int n, int total) => 'גרופע $n פון $total · פון די געוויינלעכסטע ביז די זעלטנסטע';
  @override
  String get calibrationTap => 'טאפ יעדעס ווארט וואס דו וואלסט פארשטאנען אין א זאץ.';
  @override
  String get next => 'ווייטער';
  @override
  String get finish => 'ענדיגן';
  @override
  String get skip => 'איבערשפרינגען';
  @override
  String get review => 'חזרה אויף ווערטער';
  @override
  String get reviewHelp => 'די ווערטער וואס דו פרעגסט די מערסטע, ווי קארטלעך.';
  @override
  String get reviewEmpty => 'נאך גארנישט צו חזרן. ווערטער וואס דו פרעגסט אין ווערטער לערנען קלייבן זיך דא.';
  @override
  String get showMeaning => 'ווייז דעם פשט';
  @override
  String get knewIt => 'געוואוסט';
  @override
  String get didntKnow => 'נישט געוואוסט';
  @override
  String get reviewDone => 'דאס איז אלעס פאר יעצט.';
  @override
  String cardsLeft(int n) => 'נאך $n';
  @override
  String progress(int met, int known) => '$met ווערטער געטראפן · $known געלערנט';
  @override
  String get startOver => 'אנהייבן פון דאס ניי';
  @override
  String get startOverConfirm => 'פארגעסן אלע ווערטער וואס דו האסט געלערנט, אויף אלע מכשירים?';
  @override
  String get onDaf => 'טייטש אויפן דף';
  @override
  String get onDafHelp => 'קליינטשיקע טייטשן איבער די ווערטער וואס דו האסט נאך נישט געלערנט. פארגרעסער צו לייענען.';
  @override
  String get sync => 'סינכראניזירן דעם פארשריט צווישן מכשירים';
  @override
  String get syncPrivacy =>
      'וואס ווערט סינכראניזירט איז וועלכע ווערטער דו האסט געלייענט און וויפיל מאל — נומערן, קיין טעקסט. כדי צו באווייזן וועלכער חשבון, שיקט די אפליקאציע דעם סערווער פאר א רגע איר ArtScroll פארבינדונג; דער סערווער האלט נאר אן אנאנימען קאד געמאכט פונעם חשבון — קיינמאל נישט דעם חשבון נומער, אימעיל, פארבינדונג אדער מכשיר נומער. אויסגעלאשן — דער פארשריט בלייבט נאר אויף דעם מכשיר.';
  @override
  String get analysisPrivacy =>
      'כדי צו טייטשן א בלאט, ווערן אירע ווערטער און זייער ענגלישער טייטש געשיקט צום OpenScroll סערווער, וואס פרעגט א מאדעל אויף Cloudflare Workers AI. מען האלט נאר די טייטשן — געמיינזאם פאר אלע לייענער, אז יעדער בלאט ווערט אנאליזירט איין מאל — קיינמאל נישט דעם טעקסט אליין.';
  @override
  String get syncNeedsAccount => 'פארבינד אן ArtScroll חשבון צו סינכראניזירן.';
  @override
  String get syncNow => 'סינכראניזיר יעצט';
  @override
  String get syncing => 'סינכראניזירט…';
  @override
  String syncFailed(String why) => 'נישט סינכראניזירט: $why';
  @override
  String get server => 'ווערטער־לערנען סערווער';
  @override
  String get serverHelpWeb => 'די OpenScroll אינסטאלאציע וואס באדינט ווערטער לערנען. ליידיג: דער זייטל.';
  @override
  String get serverHelpNative => 'די אדרעס פון דער OpenScroll אינסטאלאציע (Cloudflare) וואס באדינט ווערטער לערנען.';
  @override
  String unavailable(String why) => 'ווערטער לערנען איז נישט פאראן: $why';
  @override
  String get glossing => 'מען גרייט צו די ווערטער־טייטשן…';
  @override
  String glossingProgress(int done, int total) => 'מען גרייט צו די ווערטער־טייטשן… $done פון $total שטיקלעך';
  @override
  String get analysing => 'אנאליזירט…';
  @override
  String get settingsLink => 'באשטימונגען פאר ווערטער לערנען';
}

extension LearnStringsContext on BuildContext {
  LearnStrings get lt => LearnStrings.of(this);
}
