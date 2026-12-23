import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/readalong/daf_words.dart';
import 'package:openscroll/core/readalong/words.dart';
import 'package:openscroll/render/model.dart';
import 'package:openscroll/render/xml_renderer.dart';

/// "printed=read" for each pairing.
List<String> _pairs(List<String> printed, String pointed) => [
      for (final r in pairDafWords(printed, readWords(pointed))) '${r.printed.map((i) => printed[i]).join('+')}=${r.read.map((w) => w.text).join(' ')}',
    ];

void main() {
  test('word for word, whatever the spelling', () {
    expect(_pairs(['ומן', 'התפלין', 'וחייבין'], 'וּמִן הַתְּפִלִּין וְחַיָּיבִין'), ['ומן=וּמִן', 'התפלין=הַתְּפִלִּין', 'וחייבין=וְחַיָּיבִין']);
    expect(_pairs(['לשמוע'], 'לִשְׁמֹעַ'), ['לשמוע=לִשְׁמֹעַ']);
  });

  test('an abbreviation is read as it is written out', () {
    expect(_pairs(['ק"ש', 'פשיטא'], 'קְרִיאַת שְׁמַע פְּשִׁיטָא'), ['ק"ש=קְרִיאַת שְׁמַע', 'פשיטא=פְּשִׁיטָא']);
    expect(_pairs(['רשב"ג', 'אומר'], 'רַבָּן שִׁמְעוֹן בֶּן גַּמְלִיאֵל אוֹמֵר'), ['רשב"ג=רַבָּן שִׁמְעוֹן בֶּן גַּמְלִיאֵל', 'אומר=אוֹמֵר']);
    expect(_pairs(["ד'", 'אמות'], 'אַרְבַּע אַמּוֹת'), ["ד'=אַרְבַּע", 'אמות=אַמּוֹת']);
  });

  test('a word only one of the two has does not throw out the rest', () {
    expect(_pairs(['רב', 'נחמן', 'בר', 'יצחק', 'אומר'], 'רַב נַחְמָן אוֹמֵר'), ['רב=רַב', 'נחמן=נַחְמָן', 'בר=בר', 'יצחק=יצחק', 'אומר=אוֹמֵר']);
    expect(_pairs(['אמר', 'אביי'], 'אָמַר לֵיהּ אַבַּיֵּי'), ['אמר=אָמַר', 'אביי=אַבַּיֵּי']);
  });

  test('a reference in parentheses is not read', () {
    expect(_pairs(['שנאמר', '(דברים', 'ו)', 'ודברת'], 'שֶׁנֶּאֱמַר וְדִבַּרְתָּ'), ['שנאמר=שֶׁנֶּאֱמַר', 'ודברת=וְדִבַּרְתָּ']);
  });

  test('without the elucidation: the letters, and the common abbreviations', () {
    expect(_pairs(['תנו', 'ת"ר', 'וא"ר'], ''), ['תנו=תנו', 'ת"ר=תנו רבנן', 'וא"ר=ואמר רבי']);
  });

  test('the Name, however its geresh is typed, and with a prefix', () {
    for (final name in ["ה'", 'ה׳', 'ה’', 'ה‘']) {
      expect(readWords('$name אלהינו').first.slots, romanSlots('hashem'), reason: name);
    }
    expect(readWords("לה'").single.slots, romanSlots('lahashem'));
    // A quotation that ends on לָהּ is not the Name.
    expect(readWords('אמר לָהּ‘').last.slots, readWords('לָהּ').single.slots);
  });

  test("the Hebrew edition's Gemara, broken up by its explanation, is all there", () {
    final doc = renderSection(
      'tal-bav-heb-test-002a.xml',
      '<page type="translation"><section><statement><statement-para><phrase id="x"><original>מַה הוּא </original><translation>עצמו </translation>'
          '<original>דְּבַר כַּפָּרָה</original><translation>— שהוא ראוי</translation></phrase></statement-para></statement></section></page>',
      const RenderOptions(mode: 'interlinear'),
    );
    final pair = doc.pairs['x']!;
    expect(pair.original.map((r) => r.text).join(), 'מַה הוּא דְּבַר כַּפָּרָה');
    expect(pair.translation.map((r) => r.text).join(), 'עצמו — שהוא ראוי');
  });
}
