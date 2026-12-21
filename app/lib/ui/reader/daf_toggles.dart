import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../l10n/strings.dart';
import '../../render/tzuras_hadaf.dart';
import '../../state/settings.dart';
import '../native_chrome.dart';
import '../theme.dart';

/// "On the page": the commentaries and margin apparatus a Vilna page links
/// to its words, each switchable, under the two master switches.
///
/// Lists what it is given: the reader's sheet passes the kinds on the daf in
/// front of it, Settings the whole catalogue of a Talmud. Choices are kept
/// per Talmud ([shelf]), since the Bavli and Yerushalmi print different
/// commentaries around their text.
///
/// Only the interactive layer answers to these: the PDF is the printed page,
/// and its ink is drawn whatever is chosen here. The help line says so, as
/// a reader turning Rashi "off" would otherwise expect it to vanish.
class DafPageToggles extends StatelessWidget {
  const DafPageToggles({super.key, required this.shelf, required this.comments, required this.notes, this.heading = true, this.masters = true});
  final String shelf;
  final List<String> comments, notes;

  /// Whether the help line is shown above the rows.
  final bool heading;

  /// Whether the two master switches are shown among the kinds. Settings
  /// shows them once, above both Talmuds' lists.
  final bool masters;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final paper = Paper.of(context);
    final t = context.t;
    final hiddenComments = settings.dafHiddenCommentaries[shelf] ?? const <String>{};
    final hiddenNotes = settings.dafHiddenNotes[shelf] ?? const <String>{};

    Widget row(String title, bool value, ValueChanged<bool>? onChanged, {bool hebrew = false, bool indent = false}) => MergeSemantics(
      child: InkWell(
        onTap: onChanged == null ? null : () => onChanged(!value),
        child: Padding(
          padding: EdgeInsetsDirectional.only(start: indent ? 14 : 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: hebrew ? 16 : 15.5,
                    // The names are the page's own, in its Hebrew, whatever
                    // the interface's language.
                    fontFamily: hebrew ? hebrewSerif : null,
                    fontFamilyFallback: serifFallback,
                    color: onChanged == null ? paper.muted : null,
                  ),
                ),
              ),
              AdaptiveSwitch(value: value, onChanged: onChanged),
            ],
          ),
        ),
      ),
    );

    Widget sub(String text) => Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 2),
      child: Text(text, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: paper.muted)),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (heading) ...[
          Text(t.dafTogglesHelp, style: TextStyle(fontSize: 12.5, color: paper.muted)),
          const SizedBox(height: 6),
        ],
        if (masters) row(t.dafLightCommentaries, settings.dafLightCommentaries, (v) => settings.update((s) => s.dafLightCommentaries = v)),
        if (comments.isNotEmpty) ...[
          sub(t.dafCommentaries),
          for (final kind in comments)
            row(
              commentaryName(kind),
              !hiddenComments.contains(kind),
              settings.dafLightCommentaries ? (v) => settings.setDafKind(shelf, kind, annotation: false, on: v) : null,
              hebrew: true,
              indent: true,
            ),
        ],
        const SizedBox(height: 6),
        if (masters) row(t.dafShowMarginNotes, settings.dafMarginNotes, (v) => settings.update((s) => s.dafMarginNotes = v)),
        if (notes.isNotEmpty) ...[
          sub(t.dafAnnotations),
          for (final kind in notes)
            row(
              apparatusName(kind),
              !hiddenNotes.contains(kind),
              settings.dafMarginNotes ? (v) => settings.setDafKind(shelf, kind, annotation: true, on: v) : null,
              hebrew: true,
              indent: true,
            ),
        ],
        if (masters && comments.isEmpty && notes.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(t.dafNothingLinked, style: TextStyle(fontSize: 13, color: paper.muted)),
          ),
      ],
    );
  }
}
