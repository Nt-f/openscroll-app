import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:hive_ce/hive.dart';

/// How a file is held in the store (core/storage.dart), and the work of
/// putting it so and reading it back. Plain functions of their arguments, so
/// they run on a worker as well as here (core/workers.dart).
//
//   [8-byte timestamp][zlib payload]                     before encryption
//   [8-byte timestamp][0x00 0x01][16-byte IV][AES-256-CBC of the zlib payload]
//
// A zlib stream starts 0x78, never 0x00, so the two cannot be mistaken
// for each other. The timestamp stays in the clear: freshness is judged
// from it without decrypting anything, and it says nothing of the text.

const _sealedMark = 0x01;

bool isSealed(Uint8List entry) => entry.length > 10 && entry[8] == 0x00 && entry[9] == _sealedMark;

Uint8List? _cipherKey;
HiveAesCipher? _cipher;

/// The cipher for [key], kept: every entry of a store has the same one, and
/// making it works the key out into its tables.
HiveAesCipher cipherFor(Uint8List key) {
  final held = _cipherKey;
  if (held != null && held.length == key.length) {
    var same = true;
    for (var i = 0; i < key.length; i++) {
      if (held[i] != key[i]) {
        same = false;
        break;
      }
    }
    if (same) return _cipher!;
  }
  _cipherKey = key;
  return _cipher = HiveAesCipher(key);
}

typedef PackJob = ({Uint8List data, Uint8List? gzip, int at, Uint8List? key});

/// An entry holding `data`, stamped `at` (ms since the epoch), encrypted
/// with `key` when there is one.
///
/// `gzip`, when given, is `data` as the server sent it: the same compressed
/// stream a zlib entry holds, in another wrapper, so it is rewrapped rather
/// than compressed afresh, which was most of what storing a file cost.
Uint8List packEntry(PackJob job) {
  final data = job.data;
  final compressed = (job.gzip == null ? null : zlibOfGzip(job.gzip!, data)) ?? _bytes(const ZLibEncoder().encode(data, level: 6));
  final key = job.key;
  final Uint8List out;
  if (key == null) {
    out = Uint8List(8 + compressed.length)..setRange(8, 8 + compressed.length, compressed);
  } else {
    final cipher = cipherFor(key);
    final sealed = Uint8List(cipher.maxEncryptedSize(compressed));
    final n = cipher.encrypt(compressed, 0, compressed.length, sealed, 0);
    out = Uint8List(10 + n)
      ..[8] = 0x00
      ..[9] = _sealedMark
      ..setRange(10, 10 + n, sealed);
  }
  stampEntry(out, job.at);
  return out;
}

void stampEntry(Uint8List entry, int at) {
  final view = ByteData.sublistView(entry);
  // Two 32-bit halves: 64-bit ByteData accessors do not exist on the web.
  view.setUint32(0, at ~/ 0x100000000);
  view.setUint32(4, at % 0x100000000);
}

int entryStamp(Uint8List entry) {
  final view = ByteData.sublistView(entry);
  return view.getUint32(0) * 0x100000000 + view.getUint32(4);
}

typedef UnpackJob = ({Uint8List entry, Uint8List? key});

/// What an entry holds; null when it holds nothing, or was encrypted with a
/// key this install no longer has (or none could be had this time): as good
/// as absent, so it is fetched again.
Uint8List? unpackEntry(UnpackJob job) {
  final entry = job.entry;
  if (entry.length <= 8) return null;
  try {
    var compressed = Uint8List.sublistView(entry, 8);
    if (isSealed(entry)) {
      final key = job.key;
      if (key == null) return null;
      final body = Uint8List.sublistView(entry, 10);
      final out = Uint8List(body.length);
      final n = cipherFor(key).decrypt(body, 0, body.length, out, 0);
      compressed = Uint8List.sublistView(out, 0, n);
    }
    final data = _bytes(const ZLibDecoder().decodeBytes(compressed));
    return data.isEmpty ? null : data;
  } catch (_) {
    return null;
  }
}

Uint8List _bytes(List<int> data) => data is Uint8List ? data : Uint8List.fromList(data);

/// [gzip]'s compressed stream as a zlib one, [plain] being what it holds;
/// null when it is anything but the single plain gzip member the server
/// sends, or does not read back as [plain].
Uint8List? zlibOfGzip(Uint8List gzip, Uint8List plain) {
  final n = gzip.length;
  if (n < 18 || gzip[0] != 0x1f || gzip[1] != 0x8b || gzip[2] != 8) return null;
  final flags = gzip[3];
  var at = 10;
  if (flags & 4 != 0) {
    if (at + 2 > n) return null;
    at += 2 + gzip[at] + (gzip[at + 1] << 8);
  }
  for (final named in [8, 16]) {
    if (flags & named == 0) continue;
    while (at < n && gzip[at] != 0) {
      at++;
    }
    at++;
  }
  if (flags & 2 != 0) at += 2;
  if (at >= n - 8) return null;
  final size = ByteData.sublistView(gzip).getUint32(n - 4, Endian.little);
  if (size != plain.length) return null;
  final body = n - 8 - at;
  final out = Uint8List(2 + body + 4)
    ..[0] = 0x78
    ..[1] = 0x9c
    ..setRange(2, 2 + body, gzip, at);
  ByteData.sublistView(out).setUint32(2 + body, getAdler32(plain));
  // Read back once: a file stored wrong would be found out only when it is
  // opened, perhaps with no connection to fetch it again.
  try {
    final back = const ZLibDecoder().decodeBytes(out);
    if (back.length != plain.length) return null;
    for (var i = 0; i < plain.length; i++) {
      if (back[i] != plain[i]) return null;
    }
  } catch (_) {
    return null;
  }
  return out;
}
