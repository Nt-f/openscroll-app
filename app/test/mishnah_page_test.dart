import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/render/mishnah_page.dart';

// Hand-written: the shape of a traditional Mishnah file, not its text.
const _fixture = '''<?xml version="1.0" encoding="UTF-8"?>
<page id="mis-org-09-02-03" orig-tractate="מסכת" orig-chapter-nbr="ב" orig-statement-nbr="ג" orig-chapter-name="שם">
<originaltext><orig-section><orig-statement>
<orig-source>[ref]</orig-source>
<orig-statement-para><statement-label>[ג]</statement-label> <orig-phrase id="o-ph-1" rid="e-ph-1"><extref rid="e-ph-1"></extref><comment-sep contents="x" rid="o-rav-1" id="o-sep-1" content-type="rav"></comment-sep><starting-words>אלף</starting-words> בית גימל, </orig-phrase> <orig-phrase id="o-ph-2" rid="e-ph-2">דלת הא, <comment-sep id="o-sepx-1" rid="o-rav-1" content-type="rav"></comment-sep><comment-sep rid="o-rav-2" content-type="rav"></comment-sep></orig-phrase><orig-phrase id="o-ph-3" rid="e-ph-3">וו זין.</orig-phrase></orig-statement-para>
</orig-statement></orig-section></originaltext>
<commentaries><comment-group content-type="rav">
<comment id="o-rav-1"><starting-words>אלף בית.</starting-words> פירוש ראשון.</comment>
<comment id="o-rav-2"><starting-words>דלת.</starting-words> פירוש שני.</comment>
</comment-group></commentaries></page>''';

void main() {
  test('companions pair the original with its English', () {
    final c = mishnahCompanions('mis-eng-09-02-03.xml')!;
    expect(c.original, 'mis-org-09-02-03.xml');
    expect(c.translation, 'mis-eng-09-02-03.xml');
    expect(mishnahCompanions('mis-eng-patrons.pdf'), isNull);
    expect(isMishnahOriginal('mis-org-09-02-03.xml'), isTrue);
  });

  test('phrases, links and commentaries', () {
    final p = parseMishnahPage(_fixture);
    expect(p.tractate, 'מסכת');
    expect(p.perek, 'ב');
    expect(p.label, '[ג]');
    expect(p.phrases.map((x) => x.id), ['o-ph-1', 'o-ph-2', 'o-ph-3']);
    expect(p.phrases.first.rid, 'e-ph-1');
    expect(p.phrases.first.lead, 'אלף');
    expect(p.phrases.first.text.trim(), 'בית גימל,');
    expect(p.phrases[1].comments, ['o-rav-1', 'o-rav-2']);
    expect(p.citedBy['o-rav-1'], ['o-ph-1', 'o-ph-2']);
    final rav = p.comments['rav']!;
    expect(rav.map((c) => c.startingWords), ['אלף בית.', 'דלת.']);
    expect(rav.first.body, 'פירוש ראשון.');
    expect(commentaryTitle('rav'), 'ברטנורא');
  });
}
