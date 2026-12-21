import '../../eink/eink_theme.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/bnh.dart';
import '../../l10n/strings.dart';
import '../../render/model.dart';
import '../../state/sync.dart';
import '../widgets/common.dart';
import '../widgets/popover.dart';

/// The bookmarks, notes and highlights on one rendered section, resolved to
/// what the text draws: a colour behind a phrase, a badge after it.
///
/// An anchor is a phrase id (`…-eng-…-ph-58`, `…-heb-ph-130`) or, in older
/// records and the official app's paragraph marks, an element id (`…-p-3`);
/// a range (`a:b`) covers the phrases between. Phrases are looked up first,
/// then elements, and an anchor this rendering does not have is left out.
class SectionMarks {
  SectionMarks._();

  factory SectionMarks.build(List<BnhRecord> records, SectionDoc doc, int? Function(BnhRecord) colorOf) {
    final m = SectionMarks._();
    for (final r in records) {
      final kind = r.kind;
      if (kind == null || kind == BnhKind.ribbon || r.onVilnaWords) continue;
      final ids = expandAnchor(r.anchorIds, doc.phraseOrder);
      String? lastPhrase;
      String? lastElement;
      for (final id in ids) {
        if (doc.phraseIndex.containsKey(id)) {
          lastPhrase = id;
          if (kind == BnhKind.highlight) m.phraseColor[id] = Color(colorOf(r) ?? 0xfff9f7a9);
        } else if (doc.idIndex.containsKey(id)) {
          lastElement = id;
          if (kind == BnhKind.highlight) m.elementColor[id] = Color(colorOf(r) ?? 0xfff9f7a9);
        }
      }
      if (kind == BnhKind.highlight) continue;
      if (lastPhrase != null) {
        m.phraseBadges.putIfAbsent(lastPhrase, () => []).add(r);
      } else if (lastElement != null) {
        m.elementBadges.putIfAbsent(lastElement, () => []).add(r);
      }
    }
    return m;
  }

  final Map<String, Color> phraseColor = {};
  final Map<String, Color> elementColor = {};
  final Map<String, List<BnhRecord>> phraseBadges = {};
  final Map<String, List<BnhRecord>> elementBadges = {};

  bool get isEmpty => phraseColor.isEmpty && elementColor.isEmpty && phraseBadges.isEmpty && elementBadges.isEmpty;

  /// A whole paragraph's colour, when a record is anchored to the paragraph.
  Color? blockColor(Block b) {
    for (final id in b.ids) {
      final c = elementColor[id];
      if (c != null) return c;
    }
    return null;
  }

  List<BnhRecord> blockBadges(Block b) => [for (final id in b.ids) ...?elementBadges[id]];
}

/// The icon a record is drawn with.
IconData recordIcon(BnhKind? kind) => switch (kind) {
      BnhKind.note => Icons.sticky_note_2,
      BnhKind.highlight => Icons.border_color,
      BnhKind.ribbon => Icons.bookmark_added,
      _ => Icons.bookmark,
    };

/// How opaque a highlight is painted: the account's colours are pastels made
/// for white paper, and at full strength on a dark page they swallow the
/// light text over them.
double highlightAlpha(Color background) => background.computeLuminance() < 0.3 ? 0.42 : 0.85;

/// What the colour picker answered: a colour, or to take the highlight off.
sealed class ColorChoice {}

class PickedColor extends ColorChoice {
  PickedColor(this.color);
  final HighlightColor color;
}

class RemoveColor extends ColorChoice {}

/// The account's highlight colours, as a row of swatches.
Future<ColorChoice?> pickHighlightColor(BuildContext context, {required List<HighlightColor> palette, String? current, Rect? anchor}) {
  return showPopover<ColorChoice>(
    context: context,
    anchor: anchor,
    width: 320,
    builder: (context) {
      final s = S.of(context);
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(s.highlight, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final c in palette)
                  Tooltip(
                    message: c.title,
                    child: InkResponse(
                      onTap: () => Navigator.pop(context, PickedColor(c)),
                      radius: 24,
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: Color(c.argb),
                          shape: BoxShape.circle,
                          border: Border.all(color: c.id == current ? Theme.of(context).colorScheme.onSurface : Colors.black26, width: c.id == current ? 3 : 1),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            if (current != null) ...[
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () => Navigator.pop(context, RemoveColor()),
                icon: const Icon(Icons.format_color_reset_outlined),
                label: Text(s.removeHighlight),
              ),
            ],
          ],
        ),
      );
    },
  );
}

/// Asks for a note's text. Null when cancelled; [onDelete] adds a Delete.
Future<String?> editNoteText(BuildContext context, {required String title, String initial = '', VoidCallback? onDelete}) async {
  final controller = TextEditingController(text: initial);
  final saved = await showDialog<String>(
    context: context,
    animationStyle: einkNoAnimation,
    builder: (context) {
      final s = S.of(context);
      return AlertDialog(
        title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
        content: TextField(controller: controller, autofocus: true, minLines: 2, maxLines: 6, decoration: InputDecoration(hintText: s.noteHint)),
        actions: [
          if (onDelete != null)
            TextButton(
              onPressed: () {
                Navigator.pop(context);
                onDelete();
              },
              child: Text(s.delete, style: const TextStyle(color: Colors.red)),
            ),
          TextButton(onPressed: () => Navigator.pop(context), child: Text(s.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text), child: Text(s.save)),
        ],
      );
    },
  );
  controller.dispose();
  return saved?.trim();
}

/// Opens a record where it is drawn: a note to edit, a highlight to recolour,
/// a bookmark to annotate or take away.
Future<void> editRecord(BuildContext context, SyncStore sync, BnhRecord r, {Rect? anchor}) async {
  final s = S.of(context);
  switch (r.kind) {
    case BnhKind.highlight:
      final choice = await pickHighlightColor(context, palette: sync.palette, current: r.colorId, anchor: anchor);
      switch (choice) {
        case PickedColor(:final color):
          sync.update(r, {'highlightcolor_id': color.id}, color: color.hex);
        case RemoveColor():
          sync.delete(r);
        case null:
          break;
      }
    case BnhKind.note:
      final text = await editNoteText(context, title: r.title.isNotEmpty ? r.title : s.editNote, initial: r.text, onDelete: () => sync.delete(r));
      if (text == null) return;
      if (text.isEmpty) {
        sync.delete(r);
      } else {
        sync.update(r, {'text': text});
      }
    case BnhKind.bookmark || BnhKind.ribbon || null:
      final text = await editNoteText(context, title: r.title.isNotEmpty ? r.title : s.bookmark, initial: r.text, onDelete: () {
        sync.delete(r);
        if (context.mounted) toast(context, s.bookmarkRemoved);
      });
      if (text != null) sync.update(r, {'text': text});
  }
}
