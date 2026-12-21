import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openscroll/core/api.dart';
import 'package:openscroll/core/transport.dart';

// Vectors produced by the web app's own logic (URLSearchParams, Node crypto);
// see tool/protocol-vectors.mjs.
const deviceId = '0123456789abcdef0123456789abcdef';
const params = {
  '_apiversion': '4',
  '_timestamp': '1700000000',
  '_nonce': '11111111-2222-4333-8444-555555555555',
  '_os': 'Android',
  'since_date': '0000-00-00',
  '_os_version': '36',
  '_app_version_code': '173',
  '_app_version_name': '7.4.0',
  '_method': 'file',
  '_token': 'tok en+/=',
  'filename': 'ksae-001.xml',
  'q': 'שבת & “quotes”',
};

void main() {
  final api = ArtScrollApi(deviceId, Transport());

  test('form encoding matches URLSearchParams', () {
    final sorted = params.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
    expect(
      formEncode([...sorted, const MapEntry('_secret', deviceId)]),
      '_apiversion=4&_app_version_code=173&_app_version_name=7.4.0&_method=file&_nonce=11111111-2222-4333-8444-555555555555&_os=Android&_os_version=36&_timestamp=1700000000&_token=tok+en%2B%2F%3D&filename=ksae-001.xml&q=%D7%A9%D7%91%D7%AA+%26+%E2%80%9Cquotes%E2%80%9D&since_date=0000-00-00&_secret=0123456789abcdef0123456789abcdef',
    );
  });

  test('request signature matches the web client', () {
    expect(api.signature(params), '2aca95e90b6d0eaaa93721a1058b2e8f354ed6a84c259a290e97d8af53d92046');
  });

  test('payload decryption', () {
    final json = jsonDecode(api.decryptPayload('ilS7qOXjkCaD3lUBVJESQZC1tAyrNyC31DadhJWFlbQsvh/qe9DvsCkxqCSE4YlZ'));
    expect(json, {'token': 'abc', 'note': 'שלום'});
  });

  test('device id is RSA-encrypted to a 2048-bit block', () {
    expect(base64.decode(api.encryptDeviceId()).length, 256);
  });

  test('cookie jar keeps and expires cookies per host', () {
    final jar = CookieJar();
    final uri = Uri.parse('https://inappstore.artscroll.com/store/account/link');
    jar.absorb(uri, ['XSRF-TOKEN=abc%3D; Path=/; Secure', 'artscroll-session=s1; HttpOnly']);
    expect(jar.headerFor(uri), 'XSRF-TOKEN=abc%3D; artscroll-session=s1');
    jar.absorb(uri, ['artscroll-session=; Max-Age=0']);
    expect(jar.headerFor(uri), 'XSRF-TOKEN=abc%3D');
    expect(jar.headerFor(Uri.parse('https://app.artscroll.com/')), '');
  });

  test('the account panel shows the address Cloudflare obfuscated in transit', () async {
    expect(decodeCfEmail('5a283f3b3e3f281a3f223b372a363f74393537'), 'reader@example.com');
    expect(decodeCfEmail('zz'), isNull);
    const page = '<div class="col-xs-12 bodybox"><h2>Connected</h2>'
        '<p>Email: <a href="/cdn-cgi/l/email-protection" class="__cf_email__" data-cfemail="5a283f3b3e3f281a3f223b372a363f74393537">[email&#160;protected]</a></p>\n'
        '<p>User ID: 42</p><script src="/cdn-cgi/scripts/5c5dd728/cloudflare-static/email-decode.min.js"></script></div>';
    final api = ArtScrollApi('dev', Transport(client: MockClient((r) async => http.Response(page, 200))));
    final status = await api.accountStatus();
    expect(status.connected, isTrue);
    expect(status.details, contains('Email: reader@example.com'));
    expect(status.details.join(), isNot(contains('protected')));
  });
}
