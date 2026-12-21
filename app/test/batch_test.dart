import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openscroll/core/api.dart';
import 'package:openscroll/core/transport.dart';
import 'package:pointycastle/export.dart';

const deviceId = '0123456789abcdef0123456789abcdef';

/// What ArtScroll would answer for one `file` call: the envelope with the
/// payload AES-encrypted to the device id, the file gzipped inside it.
String fileEnvelope(String name, String content) {
  final payload = jsonEncode({
    'total': 1,
    'limit': 1,
    'files': [
      {'filename': name, 'base64': base64.encode(const GZipEncoder().encodeBytes(utf8.encode(content)))},
    ],
  });
  final cipher = PaddedBlockCipherImpl(PKCS7Padding(), CBCBlockCipher(AESEngine()))
    ..init(true, PaddedBlockCipherParameters(ParametersWithIV(KeyParameter(Uint8List.fromList(utf8.encode(deviceId))), Uint8List(16)), null));
  return jsonEncode({'data': base64.encode(cipher.process(Uint8List.fromList(utf8.encode(payload))))});
}

void main() {
  test('batch body and answer round-trip', () {
    expect(ArtScrollApi.encodeBatch(['a=1', 'b=2']), '{"requests":["a=1","b=2"]}');
    final items = ArtScrollApi.decodeBatch('{"responses":[{"status":200,"body":"x"},{"status":502,"body":"","error":"down"},7]}');
    expect(items.map((i) => i.status), [200, 502, 502]);
    expect(items.first.body, 'x');
    expect(() => ArtScrollApi.decodeBatch('{"oops":1}'), throwsFormatException);
  });

  test('getFiles sends signed file calls in one request and unpacks each', () async {
    late Map<String, dynamic> sent;
    final client = MockClient((request) async {
      expect(request.url.path, '/api/batch');
      sent = jsonDecode(request.body) as Map<String, dynamic>;
      final forms = (sent['requests'] as List).cast<String>();
      final responses = [
        for (final form in forms)
          Uri.splitQueryString(form)['filename'] == 'missing.xml'
              ? {'status': 200, 'body': jsonEncode({'error': 'File by Filename Does Not Exist!'})}
              : {'status': 200, 'body': fileEnvelope(Uri.splitQueryString(form)['filename']!, 'content of ${Uri.splitQueryString(form)['filename']}')},
      ];
      return http.Response(jsonEncode({'responses': responses}), 200);
    });
    final api = ArtScrollApi(deviceId, Transport(client: client))..debugForceBatch = true;
    final got = await api.getFiles(['a.xml', 'missing.xml', 'b.xml']);

    final forms = (sent['requests'] as List).cast<String>();
    expect(forms.length, 3);
    // Each item is a normal signed /api body.
    for (final f in forms) {
      final p = Uri.splitQueryString(f);
      expect(p['_method'], 'file');
      expect(p['_signature'], hasLength(64));
    }
    expect(utf8.decode(got['a.xml'] as Uint8List), 'content of a.xml');
    expect(utf8.decode(got['b.xml'] as Uint8List), 'content of b.xml');
    expect(got['missing.xml'], isA<ArtScrollApiError>());
  });

  test('a proxy without /api/batch turns batching off and falls back', () async {
    var batchCalls = 0;
    var singleCalls = 0;
    final client = MockClient((request) async {
      if (request.url.path == '/api/batch') {
        batchCalls++;
        return http.Response('not found', 404);
      }
      singleCalls++;
      final name = Uri.splitQueryString(request.body)['filename']!;
      return http.Response(fileEnvelope(name, name), 200);
    });
    final api = ArtScrollApi(deviceId, Transport(client: client))..debugForceBatch = true;
    final got = await api.getFiles(['x.xml', 'y.xml']);
    expect(api.batchUnsupported, isTrue);
    expect(api.canBatch, isFalse);
    expect(batchCalls, 1);
    expect(singleCalls, 2);
    expect(utf8.decode(got['y.xml'] as Uint8List), 'y.xml');
  });
}
