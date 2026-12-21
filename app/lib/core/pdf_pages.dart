import 'dart:convert';
import 'dart:typed_data';

import 'zlib.dart';

/// One printed page: a grey picture of it, [width] by [height] pixels, one
/// byte a pixel (0 black, 255 white), to be drawn [pointsWide] by
/// [pointsHigh] on paper.
class GreyPage {
  GreyPage({required this.width, required this.height, required this.pixels, required this.pointsWide, required this.pointsHigh})
      : assert(pixels.length == width * height);
  final int width, height;
  final Uint8List pixels;
  final double pointsWide, pointsHigh;
}

/// A PDF of [pages], each a full-page picture.
///
/// The pages are laid out by the app's own text engine and photographed
/// (see ui/print), so Hebrew with its vowels prints exactly as the reader
/// shows it, on every platform, without a PDF font engine of its own. The
/// file is the least PDF that is one: a catalogue, a page tree, and per page
/// a page, its drawing and its picture, Flate-compressed.
class PdfPages {
  final _objects = <Uint8List>[];

  /// The pages' compressed pictures, as they are added.
  final _pages = <(int image, double w, double h)>[];

  int _add(List<int> body) {
    _objects.add(body is Uint8List ? body : Uint8List.fromList(body));
    return _objects.length; // object numbers start at 1
  }

  /// Adds [page]; its pixels can be let go once this returns.
  void add(GreyPage page) {
    final packed = zlibEncode(page.pixels);
    final head = ascii.encode('<< /Type /XObject /Subtype /Image /Width ${page.width} /Height ${page.height} '
        '/ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /FlateDecode /Length ${packed.length} >>\nstream\n');
    final image = _add([...head, ...packed, ...ascii.encode('\nendstream')]);
    _pages.add((image, page.pointsWide, page.pointsHigh));
  }

  int get length => _pages.length;

  Uint8List build() {
    final out = BytesBuilder(copy: false);
    final offsets = <int>[];
    var at = 0;
    void write(List<int> bytes) {
      out.add(bytes);
      at += bytes.length;
    }

    void object(int number, List<int> body) {
      while (offsets.length < number) {
        offsets.add(0);
      }
      offsets[number - 1] = at;
      write(ascii.encode('$number 0 obj\n'));
      write(body);
      write(ascii.encode('\nendobj\n'));
    }

    // Images take 1..n; then the catalogue, the tree, and each page with its
    // drawing.
    final images = _objects.length;
    final catalogue = images + 1, tree = images + 2;
    final kids = <int>[];
    for (var i = 0; i < _pages.length; i++) {
      kids.add(tree + 1 + i * 2);
    }

    write([...ascii.encode('%PDF-1.4\n%'), 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]);
    for (var i = 0; i < images; i++) {
      object(i + 1, _objects[i]);
    }
    object(catalogue, ascii.encode('<< /Type /Catalog /Pages $tree 0 R >>'));
    object(tree, ascii.encode('<< /Type /Pages /Kids [${kids.map((k) => '$k 0 R').join(' ')}] /Count ${kids.length} >>'));
    for (var i = 0; i < _pages.length; i++) {
      final (image, w, h) = _pages[i];
      final page = kids[i], drawing = page + 1;
      final draw = ascii.encode('q ${_n(w)} 0 0 ${_n(h)} 0 0 cm /P$i Do Q');
      object(page, ascii.encode('<< /Type /Page /Parent $tree 0 R /MediaBox [0 0 ${_n(w)} ${_n(h)}] '
          '/Resources << /XObject << /P$i $image 0 R >> >> /Contents $drawing 0 R >>'));
      object(drawing, [...ascii.encode('<< /Length ${draw.length} >>\nstream\n'), ...draw, ...ascii.encode('\nendstream')]);
    }
    final xref = at;
    final table = StringBuffer('xref\n0 ${offsets.length + 1}\n0000000000 65535 f \n');
    for (final o in offsets) {
      table.write('${o.toString().padLeft(10, '0')} 00000 n \n');
    }
    table.write('trailer\n<< /Size ${offsets.length + 1} /Root $catalogue 0 R >>\nstartxref\n$xref\n%%EOF\n');
    write(ascii.encode(table.toString()));
    return out.takeBytes();
  }

  static String _n(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);
}
