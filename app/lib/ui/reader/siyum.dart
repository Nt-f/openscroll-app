import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../eink/eink.dart';
import '../theme.dart';
import '../widgets/fireworks.dart';
import '../../l10n/strings.dart';

/// The siyum: a night sky, a fireworks display over it, and a card saying
/// what was finished. Anywhere off the card, Continue or Escape puts the
/// show away. Ported from the web reader's `Siyum.svelte`.
Future<void> showSiyum(BuildContext context, {required String title, required int sections, required int volumes}) {
  return Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: false,
      transitionDuration: Eink.duration(context, const Duration(milliseconds: 700)),
      reverseTransitionDuration: Eink.duration(context, const Duration(milliseconds: 250)),
      pageBuilder: (context, _, _) => _Siyum(title: title, sections: sections, volumes: volumes),
      transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut), child: child),
    ),
  );
}

class _Siyum extends StatelessWidget {
  const _Siyum({required this.title, required this.sections, required this.volumes});
  final String title;
  final int sections, volumes;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    // E-ink, or reduced motion: the card on the page, no sky, no fireworks.
    final still = Eink.still(context);
    void close() => Navigator.of(context).maybePop();
    Widget stat(String label, String value) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label.toUpperCase(), style: TextStyle(fontSize: 11, letterSpacing: 1.2, fontWeight: FontWeight.w700, color: paper.muted)),
            const SizedBox(height: 2),
            Text(value, style: TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 20, fontWeight: FontWeight.w700, color: paper.fg)),
          ],
        );
    return Focus(
      autofocus: true,
      onKeyEvent: (_, e) {
        if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
          close();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Stack(
        children: [
          // The sky the sparks need behind them.
          Positioned.fill(
            child: GestureDetector(
              onTap: close,
              child: still
                  ? const SizedBox.expand()
                  : const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(center: Alignment(0, 0.24), radius: 1.1, colors: [Color(0xD1060A1A), Color(0xF002040C)]),
                      ),
                    ),
            ),
          ),
          if (!still) const Positioned.fill(child: IgnorePointer(child: FireworksView())),
          Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: Material(
                  color: paper.panel,
                  elevation: Eink.enabled ? 0 : 24,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: Eink.enabled ? BorderSide(color: paper.fg, width: 2) : BorderSide.none,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(28, 26, 28, 22),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(context.t.siyumCaps, style: TextStyle(fontSize: 12, letterSpacing: 2, fontWeight: FontWeight.w800, color: paper.accent)),
                        const SizedBox(height: 6),
                        Text('הֲדַרַן עֲלָךְ', textDirection: TextDirection.rtl, style: TextStyle(fontFamily: hebrewSerif, fontSize: 30, fontWeight: FontWeight.w700, color: paper.fg)),
                        const SizedBox(height: 4),
                        Text(title, textAlign: TextAlign.center, style: TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 26, fontWeight: FontWeight.w800, color: paper.fg)),
                        const SizedBox(height: 6),
                        Text(context.t.finishedMesechta, style: TextStyle(color: paper.muted, fontSize: 15)),
                        const SizedBox(height: 18),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [stat(context.t.sections, '$sections'), stat(context.t.volumeWord(volumes), '$volumes')],
                        ),
                        const SizedBox(height: 20),
                        SizedBox(width: double.infinity, child: FilledButton(onPressed: close, child: Text(context.t.continueLabel))),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
