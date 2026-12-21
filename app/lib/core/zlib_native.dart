import 'dart:io' show ZLibCodec;
import 'dart:typed_data';

/// zlib (a PDF's FlateDecode), by the platform's own library.
Uint8List zlibEncode(Uint8List bytes) => Uint8List.fromList(ZLibCodec(level: 6).encode(bytes));
