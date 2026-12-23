import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;

import 'transport_native.dart' if (dart.library.js_interop) 'transport_web.dart' as platform;

/// Where requests go, and how cookies travel.
///
/// Native builds talk to ArtScroll directly: there is no browser, so there is
/// no CORS, and the store's session cookies are kept in [CookieJar].
///
/// The web build cannot — the upstream sends no CORS headers — so it goes
/// through a proxy: the Cloudflare Pages Worker (`deploy/cloudflare/`) or the
/// Go binary (`proxy/`), either same-origin (empty [proxyBase]) or on another
/// origin with credentials. Both also offer `/api/batch`; see
/// [ArtScrollApi.getFiles].
class Transport {
  Transport({this.proxyBase = '', @visibleForTesting http.Client? client})
      : _client = client ?? platform.createClient(withCredentials: proxyBase.isNotEmpty);

  /// The proxy's origin on the web, e.g. `https://reader.example.com`.
  /// Ignored on native builds.
  final String proxyBase;
  final http.Client _client;
  final CookieJar cookies = CookieJar();

  static bool get isWeb => platform.isWeb;

  static const appHost = 'https://app.artscroll.com';
  static const storeHost = 'https://inappstore.artscroll.com';

  /// Resolves an API path. On the web every path goes through the proxy,
  /// which routes `/api` and `/store-restore.php` to the app host and `/store`
  /// to the in-app store; natively the same routing is done here.
  Uri resolve(String path) {
    if (isWeb) return Uri.parse('$proxyBase$path');
    final host = path.startsWith('/store/') ? storeHost : appHost;
    return Uri.parse('$host$path');
  }

  Future<http.Response> send(
    String method,
    String path, {
    Map<String, String> headers = const {},
    String? body,
    bool followRedirects = true,
  }) async {
    final uri = resolve(path);
    final request = http.Request(method, uri)
      ..followRedirects = followRedirects
      ..headers.addAll(headers);
    if (!isWeb) {
      final cookie = cookies.headerFor(uri);
      if (cookie.isNotEmpty) request.headers['cookie'] = cookie;
    }
    if (body != null) request.body = body;
    final streamed = await _client.send(request).timeout(const Duration(seconds: 45));
    // A connection that goes quiet half way through an answer would
    // otherwise be waited on for good, and a download's request with it.
    final response = await http.Response.fromStream(http.StreamedResponse(
      streamed.stream.timeout(const Duration(seconds: 45)),
      streamed.statusCode,
      contentLength: streamed.contentLength,
      request: streamed.request,
      headers: streamed.headers,
      isRedirect: streamed.isRedirect,
      persistentConnection: streamed.persistentConnection,
      reasonPhrase: streamed.reasonPhrase,
    ));
    if (!isWeb) cookies.absorb(uri, response.headersSplitValues['set-cookie'] ?? const []);
    return response;
  }

  void close() => _client.close();
}

/// A deliberately small cookie jar: name/value per host, honouring expiry by
/// deletion only. The store flow needs nothing more than to send back what it
/// set — XSRF token, session, device token.
class CookieJar {
  final Map<String, Map<String, String>> _byHost = {};

  String headerFor(Uri uri) {
    final jar = _byHost[uri.host];
    if (jar == null || jar.isEmpty) return '';
    return jar.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  String? value(String host, String name) => _byHost[host]?[name];

  void absorb(Uri uri, List<String> setCookies) {
    for (final line in setCookies) {
      final parts = line.split(';');
      final pair = parts.first;
      final eq = pair.indexOf('=');
      if (eq <= 0) continue;
      final name = pair.substring(0, eq).trim();
      final value = pair.substring(eq + 1).trim();
      final attrs = parts.skip(1).map((p) => p.trim().toLowerCase());
      final expired = attrs.any((a) => a == 'max-age=0' || a.startsWith('max-age=-')) || value.isEmpty;
      final jar = _byHost.putIfAbsent(uri.host, () => {});
      if (expired) {
        jar.remove(name);
      } else {
        jar[name] = value;
      }
    }
  }

  void clear() => _byHost.clear();
}
