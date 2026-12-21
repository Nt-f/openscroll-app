import 'dart:typed_data';

import 'package:archive/archive.dart';

/// zlib (a PDF's FlateDecode): no platform library on the web.
Uint8List zlibEncode(Uint8List bytes) => const ZLibEncoder().encodeBytes(bytes, level: 6);
