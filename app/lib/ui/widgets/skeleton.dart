import 'package:material_ui/material_ui.dart';

import '../../eink/eink.dart';
import '../theme.dart';

/// A line of text still to come: a bar where it will stand, taking just the
/// room [text], a line much like it, would in [style], wrapped where it would
/// wrap and at the reader's own text size.
class SkeletonText extends StatelessWidget {
  const SkeletonText(this.text, {super.key, this.style});
  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          heightFactor: 1,
          child: Stack(
            children: [
              Text(text, style: (style ?? const TextStyle()).copyWith(color: Colors.transparent)),
              Positioned.fill(
                top: 3,
                bottom: 3,
                child: DecoratedBox(decoration: BoxDecoration(color: Paper.of(context).panelStrong, borderRadius: BorderRadius.circular(6))),
              ),
            ],
          ),
        ),
      );
}

/// Breathes slowly while something loads; still on e-ink, and where motion is
/// left out.
class SkeletonPulse extends StatefulWidget {
  const SkeletonPulse({super.key, required this.child});
  final Widget child;

  @override
  State<SkeletonPulse> createState() => _SkeletonPulseState();
}

class _SkeletonPulseState extends State<SkeletonPulse> with SingleTickerProviderStateMixin {
  late final _breath = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  late final _opacity = Tween(begin: 1.0, end: 0.5).animate(CurvedAnimation(parent: _breath, curve: Curves.easeInOut));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Eink.still(context)) {
      _breath
        ..stop()
        ..value = 0;
    } else if (!_breath.isAnimating) {
      _breath.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(opacity: _opacity, child: widget.child);
}
