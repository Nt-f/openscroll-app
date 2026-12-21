import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/learn_model.dart';
import '../l10n/learn_strings.dart';
import '../l10n/strings.dart';
import '../state/learn.dart';
import 'theme.dart';

/// A bare-letter form as a reader expects to see it: the band table folds
/// final letters (so both spellings count as one word), and a word ending in
/// an ordinary mem looks misspelled.
String displayForm(String form) {
  if (form.isEmpty) return form;
  const finals = {'כ': 'ך', 'מ': 'ם', 'נ': 'ן', 'פ': 'ף', 'צ': 'ץ'};
  final last = form[form.length - 1];
  return finals.containsKey(last) && form.length > 1 ? form.substring(0, form.length - 1) + finals[last]! : form;
}

/// Calibration: a few words from each frequency band, commonest first; the
/// reader taps the ones they know. A band they mostly know gets a floor —
/// its words go unglossed from the start and never come back by decay — and
/// every band starts with the credit its share earns.
class CalibrationPage extends StatefulWidget {
  const CalibrationPage({super.key});

  /// Words shown per band.
  static const sampleSize = 10;

  @override
  State<CalibrationPage> createState() => _CalibrationPageState();
}

class _CalibrationPageState extends State<CalibrationPage> {
  late final List<(int, List<String>)> _samples;
  final Map<int, Set<String>> _known = {};
  int _step = 0;

  @override
  void initState() {
    super.initState();
    final bands = context.read<LearnStore>().book.bands;
    final byBand = <int, List<String>>{};
    for (final MapEntry(:key, :value) in bands.entries) {
      // Two-letter forms are mostly prefixes and abbreviations: poor tests.
      if (key.length >= 3) byBand.putIfAbsent(value, () => []).add(key);
    }
    final random = math.Random();
    _samples = [
      for (var band = 1; band <= bandCount; band++)
        if (byBand[band] case final forms? when forms.isNotEmpty) (band, (forms.toList()..shuffle(random)).take(CalibrationPage.sampleSize).toList()),
    ];
  }

  void _finish() {
    final answers = <int, (int, int)>{
      for (final (band, words) in _samples) band: ((_known[band] ?? const {}).length, words.length),
    };
    final store = context.read<LearnStore>();
    store.calibrate(Calibration.fromAnswers(answers, store.now()));
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final paper = Paper.of(context);
    if (_samples.isEmpty) {
      return Scaffold(appBar: AppBar(title: Text(lt.calibrate)), body: Center(child: Text(lt.reviewEmpty)));
    }
    final (band, words) = _samples[_step];
    final known = _known.putIfAbsent(band, () => {});
    final last = _step == _samples.length - 1;
    return Scaffold(
      appBar: AppBar(
        title: Text(lt.calibrate),
        // Skipping keeps whatever calibration there was.
        actions: [TextButton(onPressed: () => Navigator.of(context).maybePop(), child: Text(lt.skip))],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(lt.calibrationTitle, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Text(lt.calibrationGroup(_step + 1, _samples.length), style: TextStyle(color: paper.muted)),
                const SizedBox(height: 4),
                Text(lt.calibrationTap, style: TextStyle(color: paper.muted)),
                const SizedBox(height: 20),
                Wrap(
                  textDirection: TextDirection.rtl,
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final w in words)
                      _WordChip(
                        word: displayForm(w),
                        selected: known.contains(w),
                        onTap: () => setState(() => known.contains(w) ? known.remove(w) : known.add(w)),
                      ),
                  ],
                ),
                const SizedBox(height: 28),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FilledButton(
                    onPressed: () => last ? _finish() : setState(() => _step++),
                    child: Text(last ? lt.finish : lt.next),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A word to mark as known. Choosing it changes colours only: the chip's
/// size, border width and type stay put, and the tick is drawn over its
/// corner rather than set beside the word, so the words around it never move.
class _WordChip extends StatefulWidget {
  const _WordChip({required this.word, required this.selected, required this.onTap});
  final String word;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_WordChip> createState() => _WordChipState();
}

class _WordChipState extends State<_WordChip> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final selected = widget.selected;
    const duration = Duration(milliseconds: 160);
    // Reachable by Tab and chosen with Space or Enter, as a chip was. The
    // focus ring is drawn around the chip, outside its box, so it moves
    // nothing either.
    return FocusableActionDetector(
      mouseCursor: SystemMouseCursors.click,
      onShowFocusHighlight: (on) => setState(() => _focused = on),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
          widget.onTap();
          return null;
        }),
      },
      child: Semantics(
        button: true,
        selected: selected,
        child: GestureDetector(
          onTap: widget.onTap,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              if (_focused)
                Positioned(
                  left: -4,
                  top: -4,
                  right: -4,
                  bottom: -4,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(29), border: Border.all(color: paper.accent, width: 2)),
                    ),
                  ),
                ),
              AnimatedContainer(
                duration: duration,
                curve: Curves.easeOut,
                height: 50,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                decoration: BoxDecoration(
                  color: selected ? paper.accent.withValues(alpha: 0.14) : paper.panel,
                  borderRadius: BorderRadius.circular(25),
                  border: Border.all(color: selected ? paper.accent : paper.border, width: 1.5),
                ),
                child: Align(
                  widthFactor: 1,
                  child: AnimatedDefaultTextStyle(
                    duration: duration,
                    style: TextStyle(fontFamily: hebrewSerif, fontFamilyFallback: serifFallback, fontSize: 22, height: 1.2, color: selected ? paper.accent : paper.fg),
                    child: Text(widget.word, textDirection: TextDirection.rtl),
                  ),
                ),
              ),
              PositionedDirectional(
                top: -5,
                end: -3,
                child: AnimatedScale(
                  duration: duration,
                  curve: Curves.easeOutBack,
                  scale: selected ? 1 : 0,
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(color: paper.accent, shape: BoxShape.circle, border: Border.all(color: paper.bg, width: 2)),
                    child: Icon(Icons.check, size: 12, color: paper.accentContrast),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The review deck: the words the reader struggles with, as flashcards —
/// the word in the line it was met in, then its meaning, then "knew it" or
/// not, which feeds the same counts and schedules as reading does.
class ReviewPage extends StatefulWidget {
  const ReviewPage({super.key});

  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage> {
  /// Taken once: answering a card changes the ranking, and a deck that
  /// reshuffled itself under the reader would show the same card twice.
  late final List<String> _deck = context.read<LearnStore>().reviewKeys(limit: 30);
  int _at = 0;
  bool _shown = false;

  void _answer(bool knew) {
    context.read<LearnStore>().answerCard(_deck[_at], knew: knew);
    setState(() {
      _at++;
      _shown = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final paper = Paper.of(context);
    final store = context.read<LearnStore>();
    Widget body;
    if (_deck.isEmpty || _at >= _deck.length) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(_deck.isEmpty ? lt.reviewEmpty : lt.reviewDone, textAlign: TextAlign.center, style: TextStyle(color: paper.muted, fontSize: 16)),
        ),
      );
    } else {
      final key = _deck[_at];
      final example = store.examples[key]!;
      final hebrew = TextStyle(fontFamily: hebrewSerif, fontSize: 26, height: 1.6, color: paper.fg);
      body = ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(lt.cardsLeft(_deck.length - _at), style: TextStyle(color: paper.muted)),
          const SizedBox(height: 24),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  Text.rich(
                    TextSpan(children: [
                      for (final (i, t) in example.tokens.indexed)
                        TextSpan(
                          text: '$t ',
                          style: i == example.at ? hebrew.copyWith(fontWeight: FontWeight.w700, color: paper.accent) : hebrew.copyWith(color: paper.muted),
                        ),
                    ]),
                    textDirection: TextDirection.rtl,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  if (_shown) ...[
                    Text(example.gloss, textAlign: TextAlign.center, style: TextStyle(fontSize: 20, color: paper.fg, fontWeight: FontWeight.w600)),
                    if (example.hint.isNotEmpty) Text(example.hint, textAlign: TextAlign.center, style: TextStyle(color: paper.muted, fontStyle: FontStyle.italic)),
                  ] else
                    OutlinedButton(onPressed: () => setState(() => _shown = true), child: Text(lt.showMeaning)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          if (_shown)
            Row(
              children: [
                Expanded(child: OutlinedButton(onPressed: () => _answer(false), child: Text(lt.didntKnow))),
                const SizedBox(width: 12),
                Expanded(child: FilledButton(onPressed: () => _answer(true), child: Text(lt.knewIt))),
              ],
            ),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(lt.review), leading: BackButton(onPressed: () => Navigator.of(context).maybePop())),
      body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: body))),
      bottomNavigationBar: _at < _deck.length ? null : Padding(padding: const EdgeInsets.all(16), child: TextButton(onPressed: () => Navigator.of(context).maybePop(), child: Text(context.t.close))),
    );
  }
}
