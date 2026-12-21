import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/pdf_pages.dart';

void main() {
  test('a PDF of picture pages that a strict reader opens', () async {
    final pdf = PdfPages();
    for (var p = 0; p < 2; p++) {
      const w = 200, h = 260;
      final pixels = Uint8List(w * h)..fillRange(0, w * h, 255);
      // A black bar, lower on the second page.
      for (var y = 40 + p * 60; y < 60 + p * 60; y++) {
        pixels.fillRange(y * w + 20, y * w + 180, 0);
      }
      pdf.add(GreyPage(width: w, height: h, pixels: pixels, pointsWide: 612, pointsHigh: 792));
    }
    final bytes = pdf.build();
    expect(String.fromCharCodes(bytes.sublist(0, 8)), '%PDF-1.4');
    // Every xref offset lands on its object.
    final text = String.fromCharCodes(bytes);
    final table = RegExp(r'(\d{10}) 00000 n').allMatches(text.substring(text.lastIndexOf('xref'))).toList();
    for (var i = 0; i < table.length; i++) {
      final at = int.parse(table[i][1]!);
      expect(text.substring(at, at + '${i + 1} 0 obj'.length), '${i + 1} 0 obj');
    }
    final info = Platform.environment['PDF_OUT'];
    if (info != null) File(info).writeAsBytesSync(bytes);
  });

}
