import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

/// Learn together: the introduction through the OpenScroll site.
///
/// The site's /together rooms (deploy/cloudflare/together) pass one SDP offer
/// and one answer between two devices, under a six-character code. ICE is
/// gathered in full before each is sent, so a pairing is four calls:
///
///   host   create()            -> code, token, ICE servers
///   host   host(offer)         -> held until the answer (or "not yet")
///   guest  join(code)          -> offer, token, ICE servers
///   guest  answer(sdp)
///
/// and one more host() for each 50 s the guest takes. After that the devices
/// talk directly and this is not called again.

/// A STUN/TURN server, as RTCPeerConnection takes it.
class IceServer {
  const IceServer(this.urls, {this.username, this.credential});
  final List<String> urls;
  final String? username, credential;

  Map<String, dynamic> toJson() => {
        'urls': urls,
        if (username != null) 'username': username,
        if (credential != null) 'credential': credential,
      };

  static List<IceServer> listFrom(Object? j) {
    if (j is! List) return fallback;
    final out = <IceServer>[
      for (final s in j)
        if (s is Map && s['urls'] is List)
          IceServer(
            [for (final u in s['urls'] as List) if (u is String) u],
            username: s['username'] is String ? s['username'] as String : null,
            credential: s['credential'] is String ? s['credential'] as String : null,
          ),
    ];
    return out.isEmpty ? fallback : out;
  }

  /// Cloudflare's public STUN: what the site hands out without TURN keys.
  static const fallback = [IceServer(['stun:stun.cloudflare.com:3478'])];
}

class HostedRoom {
  const HostedRoom(this.code, this.token, this.iceServers);
  final String code, token;
  final List<IceServer> iceServers;
}

class JoinedRoom {
  const JoinedRoom(this.offer, this.token, this.iceServers);
  final String offer, token;
  final List<IceServer> iceServers;
}

enum TogetherFailure {
  /// No site to pair through, or it has no /together (an older deployment,
  /// the Go proxy).
  unavailable,

  /// No room by that code: mistyped, expired, or already used.
  notFound,

  /// Somebody else joined first.
  taken,

  /// Too many rooms or codes from here in the last minute.
  rateLimited,

  /// The site could not be reached.
  offline,

  /// The two devices could not connect, even through the relay.
  connection,
}

class TogetherException implements Exception {
  const TogetherException(this.failure, [this.detail = '']);
  final TogetherFailure failure;
  final String detail;
  @override
  String toString() => 'TogetherException($failure${detail.isEmpty ? '' : ': $detail'})';
}

/// The site that pairs devices: the reader's own choice, else this page's
/// site on the web (or its proxy), else the address the build was given.
/// A native build can name the rooms Worker itself
/// (`--dart-define=OPENSCROLL_TOGETHER=https://…`), which serves /together/
/// directly, so pairing does not wait on the site being deployed; otherwise
/// it pairs through the site (`--dart-define=OPENSCROLL_SITE=…`). Null when
/// there is none.
String? togetherSite({required String chosen, required String proxyBase, Uri? pageBase}) {
  String clean(String s) => s.trim().replaceFirst(RegExp(r'/+$'), '');
  if (chosen.trim().isNotEmpty) return clean(chosen);
  if (kIsWeb) {
    if (proxyBase.isNotEmpty) return clean(proxyBase);
    final base = pageBase ?? Uri.base;
    if (base.scheme == 'http' || base.scheme == 'https') return base.origin;
  }
  const rooms = String.fromEnvironment('OPENSCROLL_TOGETHER');
  if (rooms.isNotEmpty) return clean(rooms);
  const built = String.fromEnvironment('OPENSCROLL_SITE');
  return built.isEmpty ? null : clean(built);
}

/// Normalises a typed code: case, spaces and dashes do not matter. Null for
/// something that cannot be a code (the same alphabet as the server's).
String? normaliseRoomCode(String raw) {
  final c = raw.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');
  return RegExp(r'^[2-9A-HJKMNP-Z]{6}$').hasMatch(c) ? c : null;
}

class SignallingClient {
  SignallingClient(this.site, {http.Client? client}) : _client = client ?? http.Client();

  final String site;
  final http.Client _client;

  Future<Map<String, dynamic>?> _post(String path, [Map<String, dynamic>? body]) async {
    final http.Response r;
    try {
      r = await _client
          .post(Uri.parse('$site/together/$path'), headers: {'Content-Type': 'application/json'}, body: jsonEncode(body ?? const {}))
          // Longer than the server holds a call (50 s).
          .timeout(const Duration(seconds: 75));
    } catch (e) {
      throw TogetherException(TogetherFailure.offline, '$e');
    }
    switch (r.statusCode) {
      case 200 || 201:
        try {
          final j = jsonDecode(r.body);
          if (j is Map<String, dynamic>) return j;
        } on FormatException {
          // An HTML page where JSON should be: not our server.
        }
        throw const TogetherException(TogetherFailure.unavailable, 'not a together server');
      case 204:
        return null;
      case 404 when path == 'rooms':
        throw const TogetherException(TogetherFailure.unavailable);
      case 404 || 410:
        throw const TogetherException(TogetherFailure.notFound);
      case 409:
        throw const TogetherException(TogetherFailure.taken);
      case 429:
        throw const TogetherException(TogetherFailure.rateLimited);
      case 403 || 405:
        throw TogetherException(TogetherFailure.unavailable, 'HTTP ${r.statusCode}');
      default:
        throw TogetherException(TogetherFailure.offline, 'HTTP ${r.statusCode}');
    }
  }

  Future<HostedRoom> create() async {
    final j = await _post('rooms');
    final code = j?['code'], token = j?['token'];
    if (code is! String || token is! String) throw const TogetherException(TogetherFailure.unavailable);
    return HostedRoom(code, token, IceServer.listFrom(j!['iceServers']));
  }

  /// Posts the offer (the first time) and waits for the answer: null means
  /// "not yet, call again".
  Future<String?> host(HostedRoom room, {String? offer}) async {
    final j = await _post('rooms/${room.code}/host', {'token': room.token, 'offer': ?offer});
    final answer = j?['answer'];
    return answer is String ? answer : null;
  }

  /// The host's offer, or null when the host has not posted it yet.
  Future<JoinedRoom?> join(String code) async {
    final j = await _post('rooms/$code/join');
    final offer = j?['offer'], token = j?['token'];
    if (offer is! String || token is! String) return null;
    return JoinedRoom(offer, token, IceServer.listFrom(j!['iceServers']));
  }

  Future<void> answer(String code, JoinedRoom room, String sdp) => _post('rooms/$code/answer', {'token': room.token, 'answer': sdp});

  /// Frees the code early (the host gave up). Best effort.
  Future<void> close(HostedRoom room) async {
    try {
      await _post('rooms/${room.code}/close', {'token': room.token});
    } on TogetherException {
      // It expires on its own.
    }
  }

  void dispose() => _client.close();
}
