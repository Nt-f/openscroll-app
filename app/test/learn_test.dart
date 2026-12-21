import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/core/learn_client.dart';
import 'package:openscroll/core/learn_model.dart';
import 'package:openscroll/core/learn_segments.dart';
import 'package:openscroll/core/learn_text.dart';
import 'package:openscroll/render/model.dart';
import 'package:openscroll/state/learn.dart';
import 'package:openscroll/state/settings.dart';
import 'package:openscroll/app.dart' show localizationsDelegates, supportedLocales;
import 'package:openscroll/ui/learn_pages.dart';
import 'package:openscroll/ui/reader/block_view.dart';
import 'package:openscroll/ui/reader/display_sheet.dart';
import 'package:openscroll/ui/reader/learn_view.dart';
import 'package:openscroll/ui/reader/selection_tooltip.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:openscroll/ui/theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Learn mode: the tokeniser, the merge's safety, both mechanics, floors and
/// calibration, spaced repetition on a fake clock, and sync.

const verse = 'וַיֹּאמֶר ה׳ אֶל־מֹשֶׁה';
const day = 24 * 60 * 60 * 1000;

LearnWord word(String text, {String lemma = '', String gloss = 'g', String hint = 'h'}) =>
    LearnWord(text: text, form: wordForm(text), lemma: lemma, gloss: gloss, hint: hint);

void main() {
  group('tokeniser', () {
    test('splits at whitespace and after a maqaf, keeping the maqaf in print', () {
      final tokens = tokenize(verse);
      expect(tokens, hasLength(4));
      expect(tokens[2], 'אֶל־');
      expect(tokens.join(' ').replaceAll('־ ', '־'), verse);
    });

    test('a form is bare letters with finals folded, however it is pointed', () {
      expect(wordForm('מֹשֶׁה'), 'משה');
      expect(wordForm('וַיֹּאמֶר'), 'ויאמר');
      expect(wordForm('שָׁלוֹם'), wordForm('שלום'));
      expect(wordForm('שלום'), 'שלומ');
      expect(wordForm(':'), '');
      // A presentation form counts as the letter it spells.
      expect(wordForm('ﬠל'), 'על');
    });

    test('the deterministic spread is stable and spans [0, 1)', () {
      expect(spread('אמר'), spread('אמר'));
      final values = [for (var i = 0; i < 200; i++) spread('w$i')];
      expect(values.every((v) => v >= 0 && v < 1), isTrue);
      expect(values.where((v) => v < 0.5).length, inInclusiveRange(70, 130));
    });
  });

  group('merging a model\'s answer', () {
    test('a model that answers badly cannot change a word of the text', () {
      final tokens = tokenize(verse);
      final merged = mergeWords(tokens, [
        const Annotation(0, lemma: 'אָמַר', gloss: 'and he said', hint: 'speech'),
        const Annotation(0, gloss: 'a second answer for 0'),
        const Annotation(99, gloss: 'nowhere'),
        const Annotation(-1, gloss: 'nowhere either'),
        null,
        const Annotation(3, lemma: 'משה', gloss: 'Moshe'),
      ]);
      expect(merged.map((w) => w.text), tokens, reason: 'the words are the publisher\'s, in order');
      expect(merged, hasLength(tokens.length));
      expect(merged[0].gloss, 'and he said');
      expect(merged[0].lemma, 'אמר');
      expect(merged[1].gloss, '', reason: 'unanswered: no gloss, not someone else\'s');
      expect(merged[2].gloss, '');
      expect(merged[3].gloss, 'Moshe');
    });

    test('annotations parse only from well-formed entries', () {
      expect(Annotation.fromJson({'i': '1'}), isNull);
      expect(Annotation.fromJson('x'), isNull);
      expect(Annotation.fromJson({'i': 2, 'gloss': ' to '})!.gloss, 'to');
    });

    test('restoring a saved analysis keeps the tokens', () {
      final tokens = tokenize(verse);
      final saved = [for (final w in mergeWords(tokens, [const Annotation(1, gloss: 'Hashem')])) w.toJson()];
      final restored = restoreWords(tokens, jsonDecode(jsonEncode(saved)));
      expect(restored.map((w) => w.text), tokens);
      expect(restored[1].gloss, 'Hashem');
      expect(restoreWords(tokens, 'garbage').map((w) => w.text), tokens);
    });

    test('drawn tokens are matched to the phrase by form, never misplaced', () {
      final phrase = mergeWords(tokenize(verse), const []);
      expect(alignTokens(tokenize(verse), phrase), [0, 1, 2, 3]);
      // The second half of a phrase split across two blocks.
      expect(alignTokens(['אֶל־', 'מֹשֶׁה'], phrase), [2, 3]);
      // A word that is not in the phrase gets no place.
      expect(alignTokens(['שָׁלוֹם'], phrase), [-1]);
    });
  });

  group('the client', () {
    test('long phrases are split for the server and joined again; caps respected', () async {
      final requests = <List>[];
      final client = LearnClient(
        base: 'https://learn.example',
        client: MockClient((r) async {
          final segments = (jsonDecode(r.body) as Map)['segments'] as List;
          requests.add(segments);
          expect(segments.length, lessThanOrEqualTo(LearnLimits.segmentsPerRequest));
          expect(segments.fold<int>(0, (n, s) => n + (s['tokens'] as List).length), lessThanOrEqualTo(LearnLimits.tokensPerRequest));
          return http.Response(
            jsonEncode({
              'segments': [
                for (final s in segments)
                  {
                    'id': s['id'],
                    'words': [
                      for (var i = 0; i < (s['tokens'] as List).length; i++) {'i': i, 'gloss': '${s['id']}:$i'},
                    ],
                  },
              ],
            }),
            200,
          );
        }),
      );
      final long = LearnSegment('p0', List.filled(130, 'אמר'), 'said');
      final bulk = [for (var i = 0; i < 30; i++) LearnSegment('q$i', List.filled(55, 'אמר'), '')];
      final many = [for (var i = 1; i <= 60; i++) LearnSegment('p$i', ['אמר'], 'said')];
      final result = await client.analyse([long, ...many, ...bulk]);
      expect(result['q29'], hasLength(55));
      expect(result['p0'], hasLength(130));
      expect(result['p0']!.map((a) => a.i), List.generate(130, (i) => i), reason: 'offsets restored');
      expect(result['p0']![61].gloss, 'p0~60:1');
      expect(result['p60'], isNotNull);
      for (final segments in requests) {
        for (final s in segments) {
          expect((s['tokens'] as List).length, lessThanOrEqualTo(LearnLimits.tokensPerSegment));
        }
      }
    });

    test('a server without Learn says so; a failed segment is null', () async {
      final none = LearnClient(base: 'https://x', client: MockClient((r) async => http.Response('nope', 503)));
      expect(() => none.analyse([const LearnSegment('a', ['אמר'], '')]), throwsA(isA<LearnUnavailable>()));
      final html = LearnClient(base: 'https://x', client: MockClient((r) async => http.Response('<!doctype html>', 200)));
      expect(() => html.analyse([const LearnSegment('a', ['אמר'], '')]), throwsA(isA<LearnUnavailable>()));
      final partial = LearnClient(
        base: 'https://x',
        client: MockClient((r) async => http.Response(jsonEncode({'segments': [{'id': 'a', 'error': 'not analysed'}]}), 200)),
      );
      expect((await partial.analyse([const LearnSegment('a', ['אמר'], '')]))['a'], isNull);
      expect(() => LearnClient(base: '').analyse(const []), throwsA(isA<LearnUnavailable>()));
    });
  });

  group('the reader\'s place first', () {
    Map<String, Object> answer(List segments) => {
          'segments': [
            for (final s in segments) {'id': s['id'], 'words': [for (var i = 0; i < (s['tokens'] as List).length; i++) {'i': i, 'gloss': 'g'}]},
          ],
        };

    test('requests go out nearest first, but are made up in the section\'s order', () async {
      final sent = <List<String>>[];
      LearnClient client() => LearnClient(
            base: 'https://x',
            client: MockClient((r) async {
              final segments = (jsonDecode(r.body) as Map)['segments'] as List;
              sent.add([for (final s in segments) s['id'] as String]);
              return http.Response(jsonEncode(answer(segments)), 200);
            }),
          );
      final segments = [for (var i = 0; i < 60; i++) LearnSegment('p$i', const ['אמר'], '')];
      await client().analyse(segments);
      final inOrder = [...sent];
      sent.clear();
      // The reader is at p40: its request first, the rest after.
      await client().analyse(segments, rank: (id) => id == 'p40' ? 0 : double.infinity);
      expect(sent.first, contains('p40'));
      expect({for (final r in sent) r.join(',')}, {for (final r in inOrder) r.join(',')}, reason: 'the same requests, so the shared cache is hit the same');
    });

    test('progress and the phrases still waiting, until all are in', () async {
      final gate = <Completer<void>>[];
      final analyses = LearnAnalyses(
        store: null,
        client: () => LearnClient(
          base: 'https://x',
          client: MockClient((r) async {
            final c = Completer<void>();
            gate.add(c);
            await c.future;
            return http.Response(jsonEncode(answer((jsonDecode(r.body) as Map)['segments'] as List)), 200);
          }),
        ),
      );
      final segments = [for (var i = 0; i < 12; i++) LearnSegment('p$i', const ['אמר'], '')];
      final owner = Object();
      analyses.place('f', ['p11'], owner, () => 0);
      expect(analyses.progress('f', segments), isNull, reason: 'nothing asked yet');
      analyses.of('f', segments);
      await pumpEventQueue();
      expect(analyses.progress('f', segments), (0, 12));
      expect(analyses.waitingFor('f', segments, 'p11'), isTrue);
      gate.removeAt(0).complete(); // the first lane took the reader's request
      await pumpEventQueue();
      expect(analyses.waitingFor('f', segments, 'p11'), isFalse);
      expect(analyses.progress('f', segments)!.$1, 6);
      while (gate.isNotEmpty) {
        gate.removeAt(0).complete();
        await pumpEventQueue();
      }
      expect(analyses.progress('f', segments), isNull);
      expect(analyses.waitingFor('f', segments, 'p0'), isFalse);
      analyses.unplace('f', ['p11'], owner);
    });
  });

  group('masking and the analyses memo', () {
    test('a token the server would refuse is masked, and nothing comes back for it', () async {
      final sent = <List>[];
      final client = LearnClient(
        base: 'https://x',
        client: MockClient((r) async {
          final segments = (jsonDecode(r.body) as Map)['segments'] as List;
          sent.add(segments);
          return http.Response(
            jsonEncode({
              'segments': [
                for (final s in segments) {'id': s['id'], 'words': [for (var i = 0; i < (s['tokens'] as List).length; i++) {'i': i, 'gloss': 'g$i'}]},
              ],
            }),
            200,
          );
        }),
      );
      final result = await client.analyse([
        const LearnSegment('a', ['אָמַר', 'R.', 'יְהוּדָה'], 'R. Yehudah said'),
        const LearnSegment('b', ['ABC', 'DEF', 'אמר'], ''),
      ]);
      expect((sent.single.single as Map)['tokens'], ['אָמַר', '-', 'יְהוּדָה']);
      expect(result['a']!.map((a) => a.i), [0, 2]);
      expect(result['b'], isEmpty, reason: 'mostly not Hebrew: not sent, and complete with nothing');
    });

    test('a partial answer shows what it has, says why, and asks again for the rest only', () async {
      var now = 0;
      final asked = <List<String>>[];
      var fail = true;
      final analyses = LearnAnalyses(
        store: null,
        clock: () => now,
        client: () => LearnClient(
          base: 'https://x',
          client: MockClient((r) async {
            final segments = (jsonDecode(r.body) as Map)['segments'] as List;
            asked.add([for (final s in segments) s['id'] as String]);
            return http.Response(
              jsonEncode({
                'segments': [
                  for (final s in segments)
                    if (fail && s['id'] == 'b') {'id': 'b', 'error': 'not analysed'} else {'id': s['id'], 'words': [{'i': 0, 'gloss': 'said'}]},
                ],
              }),
              200,
            );
          }),
        ),
      );
      final segments = [const LearnSegment('a', ['אמר'], ''), const LearnSegment('b', ['אמר'], '')];
      expect(analyses.of('f', segments), isNull);
      await pumpEventQueue();
      final first = analyses.of('f', segments)!;
      expect(first.complete, isFalse);
      expect(first.words.keys, ['a']);
      expect(asked, hasLength(1));
      // Within the backoff: not asked again.
      analyses.of('f', segments);
      await pumpEventQueue();
      expect(asked, hasLength(1));
      // After it: only the missing phrase.
      now += LearnAnalyses.retryAfter.inMilliseconds;
      fail = false;
      analyses.of('f', segments);
      await pumpEventQueue();
      expect(asked.last, ['b']);
      expect(analyses.of('f', segments)!.complete, isTrue);

      // A refusal says why, for the notice under the heading.
      final busy = LearnAnalyses(store: null, client: () => LearnClient(base: 'https://x', client: MockClient((r) async => http.Response('', 429))));
      busy.of('g', segments);
      await pumpEventQueue();
      expect(busy.failed, contains('too many'));
      busy.retry();
      expect(busy.failed, isEmpty);
    });
  });

  group('count mechanic', () {
    const p = LearnParams(hideAfter: 3, hideRate: 1, lemmaWeight: 0.5);

    test('a word loses its gloss once read enough, and asking costs two', () {
      final book = LearnBook();
      final w = word('אָמַר');
      for (var i = 0; i < 2; i++) {
        book.noteExposure(w, p, 0, hidden: false);
      }
      expect(book.isHidden(w, p, 0), isFalse);
      book.noteExposure(w, p, 0, hidden: false);
      expect(book.isHidden(w, p, 0), isTrue);
      book.noteAsked(w, p, 0);
      expect(book.strengthOf(w, p), 1);
      expect(book.isHidden(w, p, 0), isFalse);
      book.noteExposure(w, p, 0, hidden: false);
      book.noteExposure(w, p, 0, hidden: false);
      expect(book.isHidden(w, p, 0), isTrue, reason: 'two clean readings repair one slip');
    });

    test('other forms of a lemma earn the reader\'s share of credit', () {
      final book = LearnBook();
      final said = word('אָמַר', lemma: 'אמר');
      final andSaid = word('וַיֹּאמֶר', lemma: 'אמר');
      for (var i = 0; i < 4; i++) {
        book.noteExposure(andSaid, p, 0, hidden: false);
      }
      expect(book.strengthOf(said, p), 2, reason: '4 readings of another form at 0.5');
      expect(book.strengthOf(said, const LearnParams(hideAfter: 3, lemmaWeight: 0)), 0);
    });

    test('a slower rate thins the page gradually, the same way every time', () {
      final book = LearnBook();
      const slow = LearnParams(hideAfter: 1, hideRate: 0.3);
      // Sixty distinct words: two letters each from the alphabet.
      const letters = 'אבגדהוזחטיכלמנסעפצקרשת';
      final words = [for (var i = 0; i < 60; i++) word('מ${letters[i % 22]}${letters[(i * 7 + 3) % 22]}${letters[i ~/ 22]}')];
      for (final w in words) {
        book.noteExposure(w, slow, 0, hidden: false);
      }
      final first = words.where((w) => book.isHidden(w, slow, 0)).toList();
      expect(first.length, inInclusiveRange(8, 30));
      expect(words.where((w) => book.isHidden(w, slow, 0)).toList(), first, reason: 'no flicker');
      for (final w in words) {
        book.noteExposure(w, slow, 0, hidden: false);
      }
      expect(words.where((w) => book.isHidden(w, slow, 0)).length, greaterThan(first.length));
    });

    test('punctuation and unglossed words are never hidden', () {
      final book = LearnBook();
      expect(book.isHidden(word(':'), p, 0), isFalse);
      expect(book.isHidden(word('אמר', gloss: ''), p, 0), isFalse);
    });
  });

  group('bands, floors and calibration', () {
    final bands = {'אמר': 1, 'רבי': 2, 'שקלא': 4};

    test('calibration turns answers into floors and starting strengths', () {
      final c = Calibration.fromAnswers({1: (10, 10), 2: (8, 10), 3: (2, 10)}, 5);
      expect(c.floorBands, {1, 2});
      expect(c.startStrength(3, 5), 1);
      expect(Calibration.fromJson(jsonDecode(jsonEncode(c.toJson()))).known, c.known);
    });

    test('a word in a known band starts unglossed and keeps its floor until asked twice', () {
      final book = LearnBook(bands: bands)..calibration = Calibration.fromAnswers({1: (10, 10)}, 1);
      const p = LearnParams(hideAfter: 5);
      final said = word('אָמַר');
      expect(book.isHidden(said, p, 0), isTrue);
      expect(book.isHidden(word('רַבִּי'), p, 0), isFalse, reason: 'band 2 not known');
      book.noteAsked(said, p, 0);
      expect(book.hasFloor(said), isTrue);
      book.noteAsked(said, p, 0);
      expect(book.hasFloor(said), isFalse);
      expect(book.isHidden(said, p, 0), isFalse);
    });

    test('a lemma in a common band lifts a rare form of it', () {
      expect(bandOf(word('וַיֹּאמְרוּ', lemma: 'אמר'), bands), 1);
      expect(bandOf(word('שקלא'), bands), 4);
      expect(bandOf(word('נדיר'), bands), bandCount);
    });

    test('the shipped band table is bare-letter forms and band numbers only', () {
      final bands = parseLearnBands(File('assets/data/learn_bands.json').readAsStringSync());
      expect(bands.length, greaterThan(3000));
      expect(bands.values.toSet().difference({1, 2, 3, 4}), isEmpty);
      final letters = RegExp('^[א-ת]+\$');
      expect(bands.keys.where((k) => !letters.hasMatch(k)), isEmpty, reason: 'no pointing, punctuation or text');
      expect(bands.keys.where((k) => RegExp('[ךםןףץ]').hasMatch(k)), isEmpty, reason: 'finals folded, as wordForm does');
    });
  });

  group('spaced repetition on a fake clock', () {
    const p = LearnParams(mechanic: LearnMechanic.spaced, hideAfter: 2, growth: 2.5);

    test('scheduled once learned; grows on a due review, once per review', () {
      final book = LearnBook();
      final w = word('אָמַר', lemma: 'אמר');
      var now = 0;
      book.noteExposure(w, p, now, hidden: false);
      expect(book.isHidden(w, p, now), isFalse);
      book.noteExposure(w, p, now, hidden: false);
      final e = book.entries['l:אמר']!;
      expect(e.interval, 1);
      expect(e.due, day);
      expect(book.isHidden(w, p, now), isTrue);

      // Read again the same day, hidden: not due, so no growth.
      book.noteExposure(w, p, now + 1000, hidden: true);
      expect(e.interval, 1);

      // Due: thirty sightings on one page are one review.
      now = day + 1;
      for (var i = 0; i < 30; i++) {
        book.noteExposure(w, p, now, hidden: true);
      }
      expect(e.interval, 2.5);
      expect(e.due, now + (2.5 * day).round());
    });

    test('a word unseen long past due decays and gets its gloss back; a refresher re-hides it', () {
      final book = LearnBook();
      final w = word('אָמַר');
      book.noteExposure(w, p, 0, hidden: false);
      book.noteExposure(w, p, 0, hidden: false);
      final e = book.entries['f:אמר']!;
      expect(book.isHidden(w, p, day + day ~/ 2), isTrue, reason: 'overdue but not yet decayed');
      expect(book.isHidden(w, p, 2 * day + 1), isFalse, reason: 'decayed');
      book.noteExposure(w, p, 2 * day + 1, hidden: false);
      expect(e.interval, 1);
      expect(book.isHidden(w, p, 2 * day + 2), isTrue);
    });

    test('asking resets the interval; floors survive decay', () {
      final book = LearnBook(bands: {'אמר': 1})..calibration = Calibration.fromAnswers({1: (10, 10)}, 1);
      final w = word('אָמַר');
      final rare = word('נָדִיר');
      book.noteExposure(rare, p, 0, hidden: false);
      book.noteExposure(rare, p, 0, hidden: false);
      book.noteAsked(rare, p, 10);
      expect(book.entries['f:נדיר']!.interval, 0);
      expect(book.isHidden(rare, p, 11), isFalse);
      // The floored word: never met at all, a year on, still unglossed.
      expect(book.isHidden(w, p, 365 * day), isTrue);
    });

    test('at a long interval: a particle shown, or a reveal, never shrinks it; knew-it grows it in full', () {
      final book = LearnBook();
      final w = word('אָמַר', lemma: 'אמר');
      final particle = word('אֶת', lemma: 'אמר', gloss: '');
      book.noteExposure(w, p, 0, hidden: false);
      book.noteExposure(w, p, 0, hidden: false);
      final e = book.entries['l:אמר']!..interval = 6;
      e.due = 6 * day;
      // Same lemma, nothing to gloss: never hidden, and not a decay.
      for (var i = 0; i < 5; i++) {
        book.noteExposure(particle, p, day, hidden: false);
      }
      expect(e.interval, 6);
      book.noteRecalled(w, p, 2 * day);
      expect(e.interval, 15);
      expect(e.due, 2 * day + 15 * day);
    });

    test('a flashcard answered "knew it" is a review even when not due', () {
      final book = LearnBook();
      final w = word('אָמַר');
      book.noteExposure(w, p, 0, hidden: false);
      book.noteExposure(w, p, 0, hidden: false);
      book.noteRecalled(w, p, 10);
      expect(book.entries['f:אמר']!.interval, 2.5);
    });
  });

  group('review deck', () {
    test('a word asked about leads the deck, and leaves it once read cleanly again', () {
      final book = LearnBook();
      const p = LearnParams(hideAfter: 3);
      final hard = word('קַשֶׁה');
      final easy = word('קַל');
      for (var i = 0; i < 3; i++) {
        book.noteExposure(hard, p, 0, hidden: false);
        book.noteExposure(easy, p, 0, hidden: false);
      }
      book.noteAsked(hard, p, 0);
      expect(book.struggling(p, (_) => true, 0), ['f:קשה']);
      for (var i = 0; i < 2; i++) {
        book.noteRecalled(hard, p, 0);
      }
      expect(book.struggling(p, (_) => true, 0), isEmpty);
    });
  });

  group('sync merge', () {
    test('counters by max, schedule by latest write — commutative', () {
      final a = LearnEntry(seen: 5, asked: 0, interval: 4, due: 50, last: 10, changed: 10);
      final b = LearnEntry(seen: 3, asked: 1, interval: 1, due: 30, last: 20, changed: 20);
      final ab = LearnEntry.merge(a, b);
      expect(ab.sameAs(LearnEntry.merge(b, a)), isTrue);
      expect((ab.seen, ab.asked, ab.interval, ab.due, ab.last, ab.changed), (5, 1, 1.0, 30, 20, 20));
    });

    test('an ask on one device survives another device\'s larger count', () {
      final phone = LearnBook();
      final tablet = LearnBook();
      const p = LearnParams(hideAfter: 3, hideRate: 1);
      final w = word('אָמַר');
      for (var i = 0; i < 6; i++) {
        tablet.noteExposure(w, p, 0, hidden: false);
      }
      for (var i = 0; i < 4; i++) {
        phone.noteExposure(w, p, 0, hidden: false);
      }
      phone.noteAsked(w, p, 1);
      phone.mergeAll(tablet.entries);
      expect(phone.strengthOf(w, p), 6 - 2);
    });
  });

  group('the store', () {
    late Settings settings;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      settings = Settings(await SharedPreferences.getInstance())
        ..learnHideAfter = 2
        ..learnHideRate = 1;
    });

    test('an occurrence counts once per sitting, and its decision is held', () async {
      var now = 0;
      final store = LearnStore(settings: settings, storage: MemoryLearnStorage(), clock: () => now);
      final words = mergeWords(tokenize(verse), [for (var i = 0; i < 4; i++) Annotation(i, gloss: 'g$i')]);
      final drawn = [for (var i = 0; i < 4; i++) ('f:p1:$i', words[i], words, i, 'f')];
      store.noteDrawn(drawn);
      store.noteDrawn(drawn);
      expect(store.book.entries['f:ויאמר']!.seen, 1);
      // Read elsewhere, enough to qualify: this occurrence keeps its decision.
      store.noteDrawn([('f:p2:0', words[0], words, 0, 'f')]);
      expect(store.hiddenAt('f:p1:0', words[0]), isFalse);
      expect(store.hiddenAt('f:p3:0', words[0]), isTrue);
      expect(store.examples['f:ויאמר']!.tokens, tokenize(verse));
      // Leaving the page lets go of its decisions, but the same occurrence is
      // not counted again while the app runs.
      store.endSitting();
      store.noteDrawn(drawn);
      expect(store.book.entries['f:ויאמר']!.seen, 2);
      expect(store.hiddenAt('f:p1:0', words[0]), isTrue, reason: 'decided afresh');
      now++;
    });

    test('tap: hint, then the gloss (which costs), then covered again', () {
      final store = LearnStore(settings: settings, storage: MemoryLearnStorage(), clock: () => 0);
      final w = word('אָמַר', hint: 'speech');
      store.reveal('o', w);
      expect(store.revealed['o'], Reveal.hint);
      expect(store.book.entries['f:אמר'], isNull);
      store.reveal('o', w);
      expect(store.revealed['o'], Reveal.gloss);
      expect(store.book.entries['f:אמר']!.asked, 1);
      store.reveal('o', w);
      expect(store.revealed['o'], isNull);
    });

    test('progress survives a restart', () async {
      final storage = MemoryLearnStorage();
      final a = LearnStore(settings: settings, storage: storage, clock: () => 0);
      final words = mergeWords(['אמר'], const [Annotation(0, gloss: 'said')]);
      a.noteDrawn([('o', words[0], words, 0, 'f')]);
      a.calibrate(Calibration.fromAnswers({1: (9, 10)}, 7));
      await a.flush();
      final b = LearnStore(settings: settings, storage: storage, clock: () => 0);
      await b.load();
      expect(b.book.entries['f:אמר']!.seen, 1);
      expect(b.book.calibration.floorBands, {1});
      expect(b.examples, contains('f:אמר'));
      a.dispose();
      b.dispose();
    });

    test('starting over before ever syncing does not wipe the account, and dispose is silent', () async {
      final sent = <Map>[];
      final client = LearnClient(
        base: 'https://learn.example',
        client: MockClient((r) async {
          sent.add(jsonDecode(r.body) as Map);
          return http.Response(jsonEncode({'epoch': 0, 'reset': false, 'cursor': 0, 'more': false, 'entries': [], 'account': 'acct1'}), 200);
        }),
      );
      final store = LearnStore(settings: settings, storage: MemoryLearnStorage(), clock: () => 0);
      var notified = 0;
      store.addListener(() => notified++);
      store.endSitting();
      expect(notified, 0);
      store.resetProgress();
      await store.sync(client, 'tok');
      expect(sent.last['account'], '', reason: 'never synced: the server ignores the epoch');
      expect(sent.last['fresh'], isTrue);
      expect(store.syncAccount, 'acct1');
      store.resetProgress();
      await store.sync(client, 'tok');
      expect(sent.last['account'], 'acct1', reason: 'synced as this account: the reset is meant');
      expect(sent.last.containsKey('fresh'), isFalse);
      store.forgetAccount();
      expect(store.syncAccount, isEmpty);
      await store.flush();
    });

    test('sync pushes what changed, merges what came back, and honours a reset elsewhere', () async {
      final sent = <Map>[];
      var reply = <String, dynamic>{};
      final client = LearnClient(
        base: 'https://learn.example',
        client: MockClient((r) async {
          expect(r.headers['x-artscroll-device'], 'tok');
          sent.add(jsonDecode(r.body) as Map);
          return http.Response.bytes(utf8.encode(jsonEncode(reply)), 200);
        }),
      );
      final store = LearnStore(settings: settings, storage: MemoryLearnStorage(), clock: () => 100);
      final words = mergeWords(['אמר'], const [Annotation(0, gloss: 'said')]);
      store.noteDrawn([('o', words[0], words, 0, 'f')]);
      reply = {
        'epoch': 0,
        'reset': false,
        'cursor': 9,
        'more': false,
        'entries': [
          {'k': 'f:אמר', 'seen': 7, 'asked': 1, 'ivl': 0, 'due': 0, 'last': 5, 't': 5},
        ],
      };
      await store.sync(client, 'tok');
      expect(store.syncError, '');
      expect((sent.single['entries'] as List).single['k'], 'f:אמר');
      expect(sent.single.containsKey('examples'), isFalse);
      expect(jsonEncode(sent.single).contains('said'), isFalse, reason: 'no glosses or text go up');
      expect(store.book.entries['f:אמר']!.seen, 7);
      expect(store.cursor, 9);
      expect(store.hasUnsynced, isFalse);

      // Another device started over.
      reply = {'epoch': 3, 'reset': true, 'cursor': 0, 'more': false, 'entries': []};
      await store.sync(client, 'tok');
      expect(store.book.entries, isEmpty);
      expect(store.epoch, 3);

      // This device starts over: its next push carries the new epoch.
      store.resetProgress();
      reply = {'epoch': 4, 'reset': false, 'cursor': 0, 'more': false, 'entries': []};
      await store.sync(client, 'tok');
      expect(sent.last['epoch'], 4);
    });

    test('a failed sync keeps everything, still waiting to go up', () async {
      final store = LearnStore(settings: settings, storage: MemoryLearnStorage(), clock: () => 0);
      final words = mergeWords(['אמר'], const [Annotation(0, gloss: 'said')]);
      store.noteDrawn([('o', words[0], words, 0, 'f')]);
      await store.sync(LearnClient(base: 'https://x', client: MockClient((r) async => http.Response('', 503))), 'tok');
      expect(store.syncError, isNotEmpty);
      expect(store.hasUnsynced, isTrue);
      expect(store.book.entries['f:אמר']!.seen, 1);
    });
  });

  testWidgets('Learn paragraph: the publisher\'s words over their glosses; a learned word opens to a hint', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = Settings(await SharedPreferences.getInstance())
      ..learnHideAfter = 1
      ..learnHideRate = 1;
    final store = LearnStore(settings: settings, storage: MemoryLearnStorage(), clock: () => 0);
    // 'אל' already known: its gloss is hidden.
    store.book.noteExposure(word('אֶל־'), store.params, 0, hidden: false);
    final analyses = LearnAnalyses(
      store: null,
      client: () => LearnClient(
        base: 'https://learn.example',
        client: MockClient((r) async {
          final segments = (jsonDecode(r.body) as Map)['segments'] as List;
          return http.Response(
            jsonEncode({
              'segments': [
                for (final s in segments)
                  {
                    'id': s['id'],
                    'words': [
                      {'i': 0, 'gloss': 'and he said'},
                      {'i': 2, 'gloss': 'to', 'hint': 'direction'},
                      {'i': 3, 'gloss': 'Moshe'},
                      {'i': 7, 'gloss': 'a word that is not there'},
                    ],
                  },
              ],
            }),
            200,
          );
        }),
      ),
    );

    final block = Block(BlockKind.paragraph, dir: Dir.rtl)..runs.add(Run(verse, style: RunStyle.original, phraseId: 'p1'));
    final doc = SectionDoc(
      file: 'f.xml',
      docType: 'translation',
      subType: '',
      blocks: [block],
      notes: const [],
      refs: const [],
      pairs: {
        'p1': PhrasePair([Run(verse)], [Run('And Hashem said to Moshe')]),
      },
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: store),
          ChangeNotifierProvider.value(value: analyses),
        ],
        child: MaterialApp(
          theme: buildTheme(Paper.light(0), Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => LearnParagraph(
                block: block,
                doc: doc,
                file: 'f.xml',
                style: ReadingStyle(settings, Paper.of(context), hebrewView: true),
                root: const TextStyle(fontSize: 20),
                actions: BlockActions(onPhrase: (_, _) {}, onReference: (_) {}, onNote: (_) {}),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final t in tokenize(verse)) {
      expect(find.text(t), findsOneWidget);
    }
    expect(find.text('and he said'), findsOneWidget);
    expect(find.text('Moshe'), findsOneWidget);
    expect(find.text('a word that is not there'), findsNothing);
    expect(find.text('to'), findsNothing, reason: 'learned');
    await tester.tap(find.text('אֶל־'));
    await tester.pump();
    expect(find.text('direction'), findsOneWidget);
    await tester.tap(find.text('אֶל־'));
    await tester.pump();
    expect(find.text('to'), findsOneWidget);
    expect(store.book.entries['f:אל']!.asked, 1);
    // Every word drawn with an analysis was booked once.
    expect(store.book.entries['f:ויאמר']!.seen, 1);
    await store.flush();
  });

  testWidgets('Learn paragraph: a selected phrase is one band, not a box per word', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = Settings(await SharedPreferences.getInstance());
    final store = LearnStore(settings: settings, storage: MemoryLearnStorage(), clock: () => 0);
    final analyses = LearnAnalyses(store: null, client: () => LearnClient(base: 'https://learn.example', client: MockClient((r) async => http.Response('{}', 500))));
    final block = Block(BlockKind.paragraph, dir: Dir.rtl)
      ..runs.addAll([Run('לפני ', style: RunStyle.original, phraseId: 'p0'), Run(verse, style: RunStyle.original, phraseId: 'p1'), Run(' אחרי', style: RunStyle.original, phraseId: 'p2')]);
    final doc = SectionDoc(file: 'f.xml', docType: 'translation', subType: '', blocks: [block], notes: const [], refs: const [], pairs: const {});
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: store),
          ChangeNotifierProvider.value(value: analyses),
        ],
        child: MaterialApp(
          theme: buildTheme(Paper.light(0), Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => LearnParagraph(
                block: block,
                doc: doc,
                file: 'f.xml',
                selectedPhrase: 'p1',
                style: ReadingStyle(settings, Paper.of(context), hebrewView: true),
                root: const TextStyle(fontSize: 20),
                actions: BlockActions(onPhrase: (_, _) {}, onReference: (_) {}, onNote: (_) {}),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final banded = find.byWidgetPredicate((w) => w is Container && w.decoration is BoxDecoration && (w.decoration! as BoxDecoration).color != null);
    final rects = [for (final e in banded.evaluate()) tester.getRect(find.byWidget(e.widget))];
    expect(rects, hasLength(tokenize(verse).length));
    // On each line, every word's band meets the next one's: no gaps.
    final rows = <double, List<Rect>>{};
    for (final r in rects) {
      rows.putIfAbsent(r.top, () => []).add(r);
    }
    for (final row in rows.values) {
      row.sort((a, b) => a.left.compareTo(b.left));
      for (var i = 1; i < row.length; i++) {
        expect(row[i].left, moreOrLessEquals(row[i - 1].right, epsilon: 0.01));
      }
    }
    await store.flush();
  });

  testWidgets('Calibration: choosing a word moves nothing', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = Settings(await SharedPreferences.getInstance());
    final store = LearnStore(
      settings: settings,
      storage: MemoryLearnStorage(),
      clock: () => 0,
      bands: {for (final (i, w) in ['אמר', 'הוא', 'כדי', 'שמעון', 'הלכה', 'אחת', 'עליה', 'גבי', 'הכא', 'בני'].indexed) w: 1 + i % 2},
    );
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: store,
        child: MaterialApp(
          theme: buildTheme(Paper.light(0), Brightness.light),
          localizationsDelegates: localizationsDelegates,
          supportedLocales: supportedLocales,
          home: const CalibrationPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final words = find.descendant(of: find.byType(Wrap), matching: find.byType(GestureDetector));
    Map<Key?, Rect> boxes() => {for (final (i, e) in words.evaluate().indexed) ValueKey(i): tester.getRect(find.byWidget(e.widget))};
    final before = boxes();
    expect(before, isNotEmpty);
    for (var i = 0; i < 3 && i < before.length; i++) {
      await tester.tap(words.at(i));
      await tester.pumpAndSettle();
    }
    expect(boxes(), before);
    await store.flush();
  });

  testWidgets('Learn paragraph: the selected words tell the reader where they are once laid out, and again when resized', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = Settings(await SharedPreferences.getInstance());
    final store = LearnStore(settings: settings, storage: MemoryLearnStorage(), clock: () => 0);
    final analyses = LearnAnalyses(store: null, client: () => LearnClient(base: 'https://learn.example', client: MockClient((r) async => http.Response('{}', 500))));
    final block = Block(BlockKind.paragraph, dir: Dir.rtl)..runs.add(Run(verse, style: RunStyle.original, phraseId: 'p1'));
    final doc = SectionDoc(file: 'f.xml', docType: 'translation', subType: '', blocks: [block], notes: const [], refs: const [], pairs: const {});
    // No tooltip: nothing else is going to ask where the phrase is.
    final anchors = SelectionAnchors();
    final seen = <Rect?>[];
    anchors.addListener(() => seen.add(anchors.bounds));
    Widget page(double size) => MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: store),
        ChangeNotifierProvider.value(value: analyses),
      ],
      child: MaterialApp(
        theme: buildTheme(Paper.light(0), Brightness.light),
        home: Scaffold(
          body: SelectionAnchorScope(
            anchors: anchors,
            child: Builder(
              builder: (context) => LearnParagraph(
                block: block,
                doc: doc,
                file: 'f.xml',
                selectedPhrase: 'p1',
                style: ReadingStyle(settings, Paper.of(context), hebrewView: true),
                root: TextStyle(fontSize: size),
                actions: BlockActions(onPhrase: (_, _) {}, onReference: (_) {}, onNote: (_) {}),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(page(20));
    await tester.pump();
    expect(seen.whereType<Rect>(), isNotEmpty, reason: 'ticked after layout, without a scroll');
    final before = anchors.bounds!;
    seen.clear();
    await tester.pumpWidget(page(34));
    await tester.pump();
    expect(seen.whereType<Rect>(), isNotEmpty);
    expect(anchors.bounds, isNot(before));
    await store.flush();
  });

  testWidgets('Calibration: Tab reaches the words and Space chooses one', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = Settings(await SharedPreferences.getInstance());
    final store = LearnStore(settings: settings, storage: MemoryLearnStorage(), clock: () => 0, bands: {for (final w in ['אמר', 'הוא', 'כדי', 'שמעון']) w: 1});
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: store,
        child: MaterialApp(
          theme: buildTheme(Paper.light(0), Brightness.light),
          localizationsDelegates: localizationsDelegates,
          supportedLocales: supportedLocales,
          home: const CalibrationPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final words = find.descendant(of: find.byType(Wrap), matching: find.byType(GestureDetector));
    Rect place(int i) => tester.getRect(words.at(i));
    final first = place(0);
    int chosen() => tester.widgetList<AnimatedScale>(find.byType(AnimatedScale)).where((a) => a.scale == 1).length;
    expect(chosen(), 0);
    // Tab past the app bar's Skip to the first word.
    for (var i = 0; i < 6 && FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<Wrap>() == null; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<Wrap>(), isNotNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(chosen(), 1);
    expect(place(0), first, reason: 'the focus ring and the tick move nothing');
    await store.flush();
  });

  testWidgets('Text & view: a choice that opens something else closes the sheet first', (tester) async {
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(navigatorKey: key, home: const Scaffold(body: Text('page'))));
    key.currentState!.push(MaterialPageRoute<void>(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => DisplaySheet.closeThen(context, () => key.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('outline'))))),
          child: const Text('sheet'),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('sheet'));
    await tester.pumpAndSettle();
    expect(find.text('outline'), findsOneWidget);
    // Back from the outline lands on the page, not on the sheet.
    key.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('sheet'), findsNothing);
    expect(find.text('page'), findsOneWidget);
  });
}
