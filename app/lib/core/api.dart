import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:pointycastle/asn1.dart';
import 'package:pointycastle/export.dart';

import 'bnh.dart';
import 'catalog.dart' show isFreeSku;
import 'entry_codec.dart' show cipherFor;
import 'free_texts.dart';
import 'server_search.dart';
import 'transport.dart';
import 'workers.dart';

/// The API refused the request — a permission or account problem, as opposed
/// to the network failing. A cache keeps serving stale content through a
/// network failure but must drop it on one of these.
class ArtScrollApiError implements Exception {
  ArtScrollApiError(this.apiError);
  final String apiError;
  @override
  String toString() => 'ArtScroll: $apiError';
}

/// The answer for a file asked for with a `since_date` it has not changed
/// since: the stored copy is current.
class FileUnchanged {
  const FileUnchanged();
}

class HttpStatusError implements Exception {
  HttpStatusError(this.status, [this.detail = '']);
  final int status;
  final String detail;
  @override
  String toString() => detail.isNotEmpty ? detail : 'HTTP error $status';
}

/// An address Cloudflare's Email Address Obfuscation encoded: hex, the
/// first byte the key and every byte after it XORed with it. Null when it is
/// not one.
@visibleForTesting
String? decodeCfEmail(String hex) {
  if (hex.length < 4 || hex.length.isOdd || !RegExp(r'^[0-9a-fA-F]+$').hasMatch(hex)) return null;
  final key = int.parse(hex.substring(0, 2), radix: 16);
  final bytes = [for (var i = 2; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16) ^ key];
  try {
    return utf8.decode(bytes);
  } catch (_) {
    return null;
  }
}

/// The store's own description of the linked account.
class AccountStatus {
  AccountStatus({required this.connected, required this.headline, required this.details});
  final bool connected;
  final String headline;

  /// Plain-text lines from the store's status panel (email, user id, …).
  final List<String> details;
}

/// The ArtScroll content API, as spoken by the Android app.
///
/// Every request is form-encoded, HMAC-signed with the device id as the key,
/// and answered with an AES-CBC payload keyed by the same id. Registration
/// sends the id RSA-encrypted to the publisher's public key, and gets back a
/// session token that every later call carries.
class ArtScrollApi implements BnhApi {
  ArtScrollApi(this.deviceId, this.transport);

  final String deviceId;
  final Transport transport;
  String token = '';

  // ── Crypto ────────────────────────────────────────────────────────────────

  /// Decrypts a response payload: AES-256-CBC, zero IV, keyed by the device id.
  @visibleForTesting
  String decryptPayload(String encodedB64) => _decryptPayload(encodedB64, deviceId);

  /// HMAC-SHA256 over the sorted, form-encoded parameters plus the secret.
  @visibleForTesting
  String signature(Map<String, String> params) {
    final sorted = params.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
    final query = formEncode([...sorted, MapEntry('_secret', deviceId)]);
    final hmac = crypto.Hmac(crypto.sha256, utf8.encode(deviceId));
    return hmac.convert(utf8.encode(query)).toString();
  }

  static const _publicKeyHex =
      '30820122300d06092a864886f70d01010105000382010f003082010a0282010100b5d95fe4e377ca44e607de85f3ff1614f2712336b587b8a7fb7c92248820f3bcac66a2c2f7c453ca176fdc7b597d841b248e5bbf87cd64ccaad8c6b193c837c12ed19bce358566226c7accc4c55da69b89abb5683ebfe2df06cb1248b8ad549425ca62b5c38622be2a3200dbe8727e6ea6d3a0f340746fa672639e8f7ce9ee1050143577fbcd1752445c5e44b20dd51ea947467ab9a15832d3483339384c0387acaf8680d179ae0ae86486c715514cfa931b76c430dcb85220250aa5ca4b47357498dd6ce2ac27433962615b248df0b35bc83b84df8a97d3e50bc44fc423ecb41fc79f5aed3b2ae7662f703265da60f28df0572d504a7b92658e19a566d113cb0203010001';

  @visibleForTesting
  String encryptDeviceId() {
    final der = _hexToBytes(_publicKeyHex);
    final spki = ASN1Parser(der).nextObject() as ASN1Sequence;
    final bitString = spki.elements![1] as ASN1BitString;
    final keySeq = ASN1Parser(Uint8List.fromList(bitString.stringValues!)).nextObject() as ASN1Sequence;
    final modulus = (keySeq.elements![0] as ASN1Integer).integer!;
    final exponent = (keySeq.elements![1] as ASN1Integer).integer!;
    final engine = PKCS1Encoding(RSAEngine())
      ..init(true, PublicKeyParameter<RSAPublicKey>(RSAPublicKey(modulus, exponent)));
    return base64.encode(engine.process(Uint8List.fromList(utf8.encode(deviceId))));
  }

  // ── Requests ──────────────────────────────────────────────────────────────

  /// The signed, form-encoded body of one API call.
  String _signedForm(String method, [Map<String, String> extra = const {}]) {
    final params = <String, String>{
      '_apiversion': '4',
      '_timestamp': (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString(),
      '_nonce': _uuid(),
      '_os': 'Android',
      'since_date': '0000-00-00',
      '_os_version': '36',
      '_app_version_code': '173',
      '_app_version_name': '7.4.0',
      '_method': method,
      '_token': token,
      ...extra,
    };
    params['_signature'] = signature(params);
    return formEncode(params.entries);
  }

  Future<_Answer> _send(String method, [Map<String, String> extra = const {}]) async {
    final response = await transport.send(
      'POST',
      '/api/',
      headers: {'content-type': 'application/x-www-form-urlencoded'},
      body: _signedForm(method, extra),
    );
    return (status: response.statusCode, body: response.bodyBytes);
  }

  Future<Map<String, dynamic>> _call(String method, [Map<String, String> extra = const {}]) async {
    final answer = await _send(method, extra);
    return _parse(answer.status, utf8.decode(answer.body));
  }

  /// An /api answer: the JSON envelope, or the error it carries.
  static Map<String, dynamic> _parse(int status, String body) {
    if (status < 200 || status >= 300) throw HttpStatusError(status);
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) throw const FormatException('Unexpected API response');
    // The official client reads the word "null" as no error, too.
    if (decoded['error'] != null && decoded['error'] != '' && decoded['error'] != 'null') {
      throw ArtScrollApiError(decoded['error'].toString());
    }
    return decoded;
  }

  /// The decrypted payload of an answer; a long one (a volume's contents) is
  /// read on a worker.
  Future<dynamic> _decrypted(String method, [Map<String, String> extra = const {}]) async {
    final response = await _send(method, extra);
    return Workers.run(_readPayload, (response: response, method: method, deviceId: deviceId), weight: response.body.length);
  }

  /// Registers this device and keeps the session token it is issued.
  Future<void> registerDevice() async {
    final registration = await _decrypted('register', {
      'device_id': encryptDeviceId(),
      'google_play_user_id': deviceId,
      'ios': 'Android',
      'ios_version': '12.12.0',
      'app_version': '7.4.0',
      'model': 'Pixel 6',
    });
    token = (registration is Map ? registration['token'] : null)?.toString() ?? '';
    if (token.isEmpty) {
      throw ArtScrollApiError('ArtScroll registered this device but issued no session token.');
    }
  }

  /// One file of a volume — XML, XHTML, PDF or an image — as raw bytes.
  Future<Uint8List> getFile(String filename) async => (await _fetchFile(filename, null))!;

  /// The free edition's texts, which are not ArtScroll's: its volumes and
  /// files are answered from there and never asked of ArtScroll.
  static FreeTexts? free;
  FreeTexts get _freeTexts => free ?? (throw FreeTextUnavailable('no list of books'));

  /// Called before the files of [skus] are downloaded one by one.
  Future<void> prepare(Iterable<String> skus) async {
    for (final sku in skus.where(isFreeSku)) {
      await _freeTexts.prepare(sku);
    }
  }

  /// The file as it came, read on a worker: decrypting and unpacking one is
  /// milliseconds on the interface's thread, many times a second in a
  /// download.
  Future<Uint8List?> _fetchFile(String filename, String? since) async {
    if (isFreeFile(filename)) return _freeTexts.page(filename);
    final response = await _send('file', _sinceParams(filename, since));
    final file = await Workers.run(_readFile, (response: response, filename: filename, deviceId: deviceId, since: since != null), weight: response.body.length);
    return file == null ? null : _keepServed(filename, file);
  }

  Uint8List _keepServed(String filename, _ServedFile file) {
    _served[filename] = (date: file.date, gzip: file.gzip);
    // Taken as each file is stored; what nobody stored is not kept for good.
    while (_served.length > 64) {
      _served.remove(_served.keys.first);
    }
    return file.bytes;
  }

  /// What came with each file served, by name, until the store takes it as
  /// it writes the file: the server's `date_modified` ([takeServedDate]) and
  /// the file as it was compressed ([takeServedGzip]). A side table rather
  /// than a new return type for [getFile]: test doubles override [getFile]
  /// as it is, and one that never fills this in simply leaves both unknown,
  /// which the store already allows for (files stored before dates were kept
  /// have none either).
  final Map<String, ({String? date, Uint8List? gzip})> _served = {};

  /// The date the server stamped on [filename] when it last served it, once.
  String? takeServedDate(String filename) => _served.remove(filename)?.date;

  /// [filename] as the server compressed it, once. Asked for before
  /// [takeServedDate], which lets go of the rest.
  Uint8List? takeServedGzip(String filename) {
    final held = _served[filename];
    if (held == null) return null;
    _served[filename] = (date: held.date, gzip: null);
    return held.gzip;
  }

  /// [filename] if the server's copy changed after [since] (a date it gave
  /// us, sent back verbatim); null if not.
  ///
  /// The official app asks every file this way (`since_date` = the stored
  /// copy's `date_modified`): an unchanged file answers `{"total":0}` — a
  /// few bytes instead of the whole file. That answer, which [getFile]
  /// would take for a missing file, means "you have it" here.
  Future<Uint8List?> getFileIfChanged(String filename, String since) => _fetchFile(filename, since);

  static Map<String, String> _sinceParams(String filename, String? since) => {
        'filename': filename,
        if (since != null && since.isNotEmpty) ...{'since_date': since, 'start': '0', 'limit': '1'},
      };

  /// A volume's files kept apart from its contents (diagrams, originals),
  /// with the server's date for each: what the official app compares against
  /// its stored copies to refresh them. Empty when the volume has none.
  Future<Map<String, String>> getExtraFiles(String sku) async {
    if (isFreeSku(sku)) return const {};
    final result = await _call('extra_files', {'sku': sku});
    final payload = result['data'];
    if (payload is! String || payload.isEmpty) return const {};
    final data = jsonDecode(decryptPayload(payload));
    if (data is! Map) return const {};
    final names = data['extra_files'], dates = data['extra_files_dates'];
    if (names is! List || dates is! List) return const {};
    return {
      for (var i = 0; i < names.length && i < dates.length; i++)
        if (names[i] is String && dates[i] is String) names[i] as String: dates[i] as String,
    };
  }

  // ── Batching (web only) ───────────────────────────────────────────────────

  /// How many files go in one `/api/batch` request. The proxy accepts up to
  /// 24 (bounded by the Worker's subrequest limit); eight keeps each answer
  /// small enough to arrive steadily and lets several batches run at once.
  static const batchSize = 8;

  /// Set once a proxy answers that it has no `/api/batch`, so the rest of the
  /// session goes back to one request per file without asking again.
  bool batchUnsupported = false;

  /// Whether downloads should use [getFiles]. Only the web build: native apps
  /// talk to ArtScroll directly, where there is no batch endpoint and no
  /// round trip through a proxy to save.
  bool get canBatch => (Transport.isWeb || debugForceBatch) && !batchUnsupported;

  /// Lets tests exercise the web-only batch path on the VM.
  @visibleForTesting
  bool debugForceBatch = false;

  /// Several files in one round trip through the proxy's `/api/batch`.
  ///
  /// Each item is the same signed body [getFile] would send; the proxy
  /// forwards them in parallel and answers in order. The result maps each
  /// name to its bytes or to the error it failed with — one failure does not
  /// fail the rest. A proxy without the endpoint (404/405) turns batching off
  /// for the session and the names are fetched one by one instead.
  Future<Map<String, Object>> getFiles(List<String> filenames) => getFilesIfChanged(filenames, const {});

  /// [getFiles], with a `since_date` for the names in [since]: those answer
  /// [FileUnchanged] when the server has nothing newer (see
  /// [getFileIfChanged]). Names without one are fetched outright.
  Future<Map<String, Object>> getFilesIfChanged(List<String> filenames, Map<String, String> since) async {
    if (!canBatch || filenames.length == 1 || filenames.any(isFreeFile)) return _oneByOne(filenames, since);
    final forms = [for (final f in filenames) _signedForm('file', _sinceParams(f, since[f]))];
    final response = await transport.send(
      'POST',
      '/api/batch',
      headers: {'content-type': 'application/json'},
      body: encodeBatch(forms),
    );
    if (response.statusCode == 404 || response.statusCode == 405) {
      batchUnsupported = true;
      return _oneByOne(filenames, since);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) throw HttpStatusError(response.statusCode);
    final items = decodeBatch(utf8.decode(response.bodyBytes));
    if (items.length != filenames.length) throw const FormatException('Batch answered the wrong number of items');
    final out = <String, Object>{};
    for (var i = 0; i < filenames.length; i++) {
      final name = filenames[i];
      try {
        final file = _fileIn(_parse(items[i].status, items[i].body), name, deviceId, since: since.containsKey(name));
        out[name] = file == null ? const FileUnchanged() : _keepServed(name, file);
      } catch (e) {
        out[name] = e;
      }
    }
    return out;
  }

  Future<Map<String, Object>> _oneByOne(List<String> filenames, Map<String, String> since) async {
    final out = <String, Object>{};
    for (final name in filenames) {
      try {
        final date = since[name];
        out[name] = date == null ? await getFile(name) : (await getFileIfChanged(name, date) ?? const FileUnchanged());
      } catch (e) {
        out[name] = e;
      }
    }
    return out;
  }

  /// The body of an `/api/batch` request.
  @visibleForTesting
  static String encodeBatch(List<String> forms) => jsonEncode({'requests': forms});

  /// The items of an `/api/batch` answer, in request order.
  @visibleForTesting
  static List<({int status, String body})> decodeBatch(String json) {
    final decoded = jsonDecode(json);
    final list = decoded is Map ? decoded['responses'] : null;
    if (list is! List) throw const FormatException('Malformed batch response');
    return [
      for (final item in list)
        if (item is Map)
          (status: (item['status'] as num?)?.toInt() ?? 502, body: (item['body'] ?? '') as String)
        else
          (status: 502, body: ''),
    ];
  }

  Future<Map<String, dynamic>> _getPage(String sku, int start, int limit) async {
    final data = await _decrypted('page', {'sku': sku, 'start': '$start', 'limit': '$limit'});
    if (data is! Map<String, dynamic>) throw FormatException('Malformed contents for $sku');
    return data;
  }

  /// Rows asked for per `page` request. The server honours far more than
  /// the 20 the official app asks for (a 97-row volume came back whole at
  /// 1000), so most volumes' contents are one request — which is what makes
  /// checking every downloaded volume for updates cheap.
  static const contentsPageSize = 200;

  /// A volume's whole table of contents, as the JSON array the API pages it in.
  /// What the account holds for a time rather than for good: the official
  /// app's `rentals` call (p036s/g.q), answered with the subscriptions in
  /// force (`active_subscriptions`, their identifiers), the volumes held
  /// until a date (`rentals`, each `{sku, expires}`), and the server's clock
  /// (`server_time`). The official app lets a volume that came by
  /// subscription be read offline for 30 days after the last such answer,
  /// and not after its rental expires; a volume bought outright is read
  /// offline for good, with no check at all.
  Future<Map<String, dynamic>> rentals() async {
    final result = await _call('rentals');
    final data = result['data'];
    final payload = data is String && data.isNotEmpty ? jsonDecode(decryptPayload(data)) : result;
    return payload is Map<String, dynamic> ? payload : <String, dynamic>{};
  }

  Future<String> getContents(String sku) async {
    if (isFreeSku(sku)) return jsonEncode(_freeTexts.book(sku)?.contents ?? (throw FormatException('No free volume $sku')));
    final first = await _getPage(sku, 0, contentsPageSize);
    final items = <dynamic>[...(first['pages'] as List? ?? const [])];
    final total = _asInt(first['total']);
    final limit = max(1, _asInt(first['limit']));
    if (total > limit) {
      final needed = (total / limit).ceil();
      for (var i = 1; i < needed; i++) {
        final more = await _getPage(sku, i * limit, limit);
        items.addAll(more['pages'] as List? ?? const []);
      }
    }
    return jsonEncode(items);
  }

  // ── Search ────────────────────────────────────────────────────────────────

  /// The publisher's own full-text search, over the entire library — owned
  /// or not. Its answer has come back as a plain `{total, results}`
  /// envelope; an encrypted payload, should it ever be one, is read too.
  Future<ServerPage> search(ServerQuery query, {int start = 0, int limit = ServerPager.pageSize}) async {
    final result = await _call('search', {...query.params, 'start': '$start', 'limit': '$limit'});
    final data = result['data'];
    return ServerPage.fromJson(data is String && data.isNotEmpty ? jsonDecode(decryptPayload(data)) : result);
  }

  /// Whether this account may open [sku], at the cost of one row of its
  /// contents: true, false on the store's refusal. A network failure throws.
  Future<bool> canOpen(String sku) async {
    if (isFreeSku(sku)) return true;
    try {
      await _getPage(sku, 0, 1);
      return true;
    } on ArtScrollApiError catch (e) {
      if ('$e'.toLowerCase().contains('access')) return false;
      rethrow;
    }
  }

  // ── Bookmarks, notes, highlights (see core/bnh.dart) ─────────────────────

  /// One of the `get_*` sync tables: [listKey] is where its rows are, and
  /// `date_modified` the cursor (the `since_date` every call carries is
  /// ignored by these methods).
  Future<List<Map<String, dynamic>>> _bnhTable(String method, String listKey, String since) async {
    final result = await _call(method, {'date_modified': since});
    // Nothing changed since the cursor (or nothing at all, an account with
    // no tags) may come back as an envelope with no payload: no rows, not a
    // failure.
    final payload = result['data'];
    if (payload is! String || payload.isEmpty) return const [];
    final data = jsonDecode(decryptPayload(payload));
    final rows = data is Map ? data[listKey] : null;
    if (rows is! List) return const [];
    return [for (final r in rows) if (r is Map) r.map((k, v) => MapEntry('$k', v))];
  }

  @override
  Future<List<Map<String, dynamic>>> getBookmarks({String since = '0000-00-00'}) => _bnhTable('get_bookmark', 'bookmarks', since);

  @override
  Future<List<Map<String, dynamic>>> getHighlightColors() => _bnhTable('get_highlightcolor', 'highlightcolors', '0000-00-00');

  @override
  Future<List<Map<String, dynamic>>> getTags() => _bnhTable('get_tag', 'tags', '0000-00-00');

  // Sic: the server pluralises it so.
  @override
  Future<List<Map<String, dynamic>>> getCategories() => _bnhTable('get_category', 'categorys', '0000-00-00');

  @override
  Future<BnhReply> setBookmark(Map<String, String> wire, {required bool exists}) async {
    final Map<String, dynamic> result;
    try {
      result = await _call('set_bookmark', {'bookmark': jsonEncode(wire), 'exists': exists ? '1' : '0'});
    } on ArtScrollApiError catch (e) {
      // What the official app treats as done: the server has this already.
      if (e.apiError.contains('UNMODIFIED_SYNC_OBJECT')) return const BnhReply(unmodified: true);
      rethrow;
    }
    // Accepted only with the stamp and row id the server gives a stored row,
    // as the official client requires: an answer without them is not taken
    // as the server having the record.
    final data = result['data'];
    final reply = data is String && data.isNotEmpty ? jsonDecode(decryptPayload(data)) : null;
    final stamp = reply is Map ? bnhString(reply['date_modified']) : '';
    if (stamp.isEmpty) throw ArtScrollApiError('set_bookmark: no record in the answer');
    return BnhReply(dateModified: stamp, rowId: bnhString((reply as Map)['id']));
  }

  // ── Account linking ───────────────────────────────────────────────────────

  /// Links this device to an artscroll.com account.
  ///
  /// The store answers acceptance and refusal alike — same 200, same page —
  /// and its `<h2>` is all that tells them apart: "Thank you!" means linked,
  /// anything else is the store's own explanation of why not.
  Future<void> linkAccount({required String email, required String password, required String card}) async {
    final response = await transport.send(
      'POST',
      '/store-restore.php',
      headers: {
        'content-type': 'application/x-www-form-urlencoded',
        'x-artscroll-device': token,
      },
      body: formEncode({
        'action': 'artscroll_dot_com_login',
        'email': email,
        'password': password,
        'cc_num': card,
      }.entries),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpStatusError(response.statusCode);
    }
    final doc = html_parser.parse(utf8.decode(response.bodyBytes, allowMalformed: true));
    final heading = _collapse(doc.querySelector('h2')?.text ?? '');
    if (!RegExp(r'^thank you', caseSensitive: false).hasMatch(heading)) {
      throw ArtScrollApiError(heading.isEmpty ? 'Login failed' : heading);
    }
  }

  /// Reads back whether this device is linked, and to whom.
  Future<AccountStatus> accountStatus() async {
    final response = await transport.send(
      'GET',
      '/store-restore.php?action=login_artscroll_dot_com_form',
      headers: {'x-artscroll-device': token},
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpStatusError(response.statusCode);
    }
    final doc = html_parser.parse(utf8.decode(response.bodyBytes, allowMalformed: true));
    final panel = doc.querySelector('.col-xs-12.bodybox');
    if (panel == null) return AccountStatus(connected: false, headline: '', details: const []);
    final heading = _collapse(panel.querySelector('h2')?.text ?? '');
    // The panel is served whether or not this device is linked; its heading
    // is the only thing that says which.
    if (RegExp('not connected', caseSensitive: false).hasMatch(heading)) {
      return AccountStatus(connected: false, headline: heading, details: const []);
    }
    panel.querySelector('h2')?.remove();
    // Through the web build's proxy, Cloudflare's Email Address Obfuscation
    // (a setting of the zone the proxy runs on, not ArtScroll's) swaps every
    // address in the page for "[email protected]", keeping the address
    // encoded beside it. Put the address back.
    for (final e in panel.querySelectorAll('[data-cfemail]')) {
      final address = decodeCfEmail(e.attributes['data-cfemail'] ?? '');
      if (address != null) e.replaceWith(dom.Text(address));
    }
    panel.querySelectorAll('form, script, style, button, input').forEach((e) => e.remove());
    final lines = panel.text
        .split('\n')
        .map(_collapse)
        .where((line) => line.isNotEmpty)
        .toList();
    return AccountStatus(connected: true, headline: heading, details: lines);
  }

  /// Sheds the store session. Natively that is our own cookie jar; on the web
  /// the cookies are HttpOnly and only the proxy that set them can expire them.
  Future<void> logout() async {
    transport.cookies.clear();
    if (!Transport.isWeb) return;
    try {
      await transport.send('POST', '/store-logout');
    } catch (_) {
      // Offline there is no session to shed.
    }
  }
}

// ── Reading an answer ───────────────────────────────────────────────────────
//
// Plain functions of what they are given, so that a worker can run them.

typedef _Answer = ({int status, Uint8List body});
typedef _ServedFile = ({Uint8List bytes, Uint8List gzip, String? date});

/// AES-256-CBC, zero IV, keyed by the device id. By the cipher the store
/// uses, several times faster than pointycastle's; it takes the IV from the
/// first block, so one of zeros goes in front.
String _decryptPayload(String encodedB64, String deviceId) {
  final secret = utf8.encode(deviceId);
  final key = Uint8List(32)..setRange(0, min(32, secret.length), secret);
  final sealed = base64.decode(encodedB64);
  final input = Uint8List(16 + sealed.length)..setRange(16, 16 + sealed.length, sealed);
  final out = Uint8List(input.length);
  final n = cipherFor(key).decrypt(input, 0, input.length, out, 0);
  return utf8.decode(Uint8List.sublistView(out, 0, n), allowMalformed: true);
}

dynamic _payloadOf(Map<String, dynamic> result, String method, String deviceId) {
  final data = result['data'];
  if (data is! String || data.isEmpty) {
    throw FormatException('No data in response to "$method"');
  }
  return jsonDecode(_decryptPayload(data, deviceId));
}

dynamic _readPayload(({_Answer response, String method, String deviceId}) job) =>
    _payloadOf(ArtScrollApi._parse(job.response.status, utf8.decode(job.response.body)), job.method, job.deviceId);

_ServedFile? _readFile(({_Answer response, String filename, String deviceId, bool since}) job) =>
    _fileIn(ArtScrollApi._parse(job.response.status, utf8.decode(job.response.body)), job.filename, job.deviceId, since: job.since);

/// The file in an answer to `file`. Asked with a date ([since]), null when
/// the server had nothing newer.
_ServedFile? _fileIn(Map<String, dynamic> envelope, String filename, String deviceId, {required bool since}) {
  final payload = envelope['data'];
  // Nothing newer may also come back as an envelope with no payload.
  if (since && (payload is! String || payload.isEmpty)) return null;
  final data = _payloadOf(envelope, 'file', deviceId);
  if (data is! Map) throw FormatException('Malformed file response for $filename');
  if (since && _asInt(data['total']) == 0 && data['files'] == null) return null;
  final files = data['files'];
  if (files is List) {
    for (final file in files) {
      if (file is Map && file['filename'] == filename) {
        final gz = base64.decode(file['base64'] as String);
        final date = file['date_modified'];
        final bytes = const GZipDecoder().decodeBytes(gz);
        return (bytes: bytes, gzip: gz, date: date is String && date.isNotEmpty ? date : null);
      }
    }
  }
  throw FormatException('$filename was not in the response');
}

// ── Utilities ───────────────────────────────────────────────────────────────

/// `application/x-www-form-urlencoded`, byte-for-byte as the browser's
/// `URLSearchParams` writes it — the signature is computed over this string,
/// so any difference in escaping is a rejected request.
String formEncode(Iterable<MapEntry<String, String>> entries) =>
    entries.map((e) => '${_formComponent(e.key)}=${_formComponent(e.value)}').join('&');

String _formComponent(String value) {
  final out = StringBuffer();
  for (final byte in utf8.encode(value)) {
    final c = byte;
    final safe = (c >= 0x30 && c <= 0x39) ||
        (c >= 0x41 && c <= 0x5a) ||
        (c >= 0x61 && c <= 0x7a) ||
        c == 0x2a ||
        c == 0x2d ||
        c == 0x2e ||
        c == 0x5f;
    if (safe) {
      out.writeCharCode(c);
    } else if (c == 0x20) {
      out.write('+');
    } else {
      out.write('%${c.toRadixString(16).toUpperCase().padLeft(2, '0')}');
    }
  }
  return out.toString();
}

Uint8List _hexToBytes(String hex) {
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

String _uuid() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

int _asInt(dynamic value) => value is int ? value : int.tryParse('$value') ?? 0;

String _collapse(String value) => value.replaceAll(RegExp(r'\s+'), ' ').trim();

/// A fresh random device id: 16 bytes as hex, the shape the app uses.
String newDeviceId() {
  final r = Random.secure();
  return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}
