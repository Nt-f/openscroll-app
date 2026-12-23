import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:http/http.dart' as http;
import 'package:pointycastle/export.dart';

// What the two updaters share (eink/kindle_update.dart, state/app_update.dart):
// a statement signed with a release key, and a file that must hash to what
// the statement says. Where they came from is trusted for nothing but having
// them.

/// Whether [signature] (base64) is an RSA (PKCS#1, SHA-256) one of [statement]
/// by the key whose public half is given.
bool signedBy(String statement, String signature, {required BigInt modulus, required BigInt exponent}) {
  try {
    final signer = RSASigner(SHA256Digest(), '0609608648016503040201')..init(false, PublicKeyParameter<RSAPublicKey>(RSAPublicKey(modulus, exponent)));
    return signer.verifySignature(Uint8List.fromList(utf8.encode(statement)), RSASignature(base64Decode(signature)));
  } catch (_) {
    return false;
  }
}

Future<String> sha256Of(File f) async => (await crypto.sha256.bind(f.openRead()).first).toString();

/// Fetches [url] into [target], which is there only once it is whole and
/// hashes to [sha]; one already there that does is kept. [onProgress] hears
/// of every twentieth (each notice is a redraw, and on e-ink a redraw is
/// slow).
Future<void> downloadVerified(http.Client client, Uri url, File target, {required String sha, int? size, void Function(double progress)? onProgress}) async {
  if (await target.exists() && await sha256Of(target) == sha) return;
  onProgress?.call(0);
  final part = File('${target.path}.part');
  final response = await client.send(http.Request('GET', url)).timeout(const Duration(seconds: 60));
  if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}');
  final total = size ?? response.contentLength ?? 0;
  final out = part.openWrite();
  final digest = _DigestSink();
  final hashing = crypto.sha256.startChunkedConversion(digest);
  var got = 0;
  var told = 0;
  try {
    await for (final chunk in response.stream.timeout(const Duration(seconds: 60))) {
      out.add(chunk);
      hashing.add(chunk);
      got += chunk.length;
      if (total > 0 && got * 20 ~/ total != told) {
        told = got * 20 ~/ total;
        onProgress?.call((got / total).clamp(0, 1));
      }
    }
  } finally {
    await out.close();
    hashing.close();
  }
  if (digest.value.toString() != sha) {
    await part.delete();
    throw const FormatException('the download does not match its signed checksum');
  }
  await part.rename(target.path);
}

class _DigestSink implements Sink<crypto.Digest> {
  late crypto.Digest value;
  @override
  void add(crypto.Digest data) => value = data;
  @override
  void close() {}
}
