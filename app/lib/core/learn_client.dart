import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'learn_text.dart';

/// Talking to the Learn endpoints of the Cloudflare deployment
/// (deploy/cloudflare/src/learn): the shared word analysis, and progress sync.
///
/// Learn mode is the one part of this reader that needs a server of ours:
/// the model needs a credential an app cannot keep, and the cache is only
/// worth having because it is shared. The web build calls its own origin
/// (or the proxy it is set to); a native build needs the deployment's
/// address, from Settings or `--dart-define=OPENSCROLL_LEARN_SERVER=…`.

/// One phrase to analyse: the client's tokens and the published English.
///
/// The English is the publisher's text, sent so the gloss fits the sentence;
/// it is in transit only — the server keys its cache on it and stores none
/// of it.
class LearnSegment {
  const LearnSegment(this.id, this.tokens, this.english);
  final String id;
  final List<String> tokens;
  final String english;
}

/// The endpoint is not there, or not configured: the mode says so rather
/// than drawing a page in which no word happens to have a gloss.
class LearnUnavailable implements Exception {
  const LearnUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Answered, but not now (rate limited, or the model failed this time).
class LearnFailed implements Exception {
  const LearnFailed(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The server's caps, mirrored so a request never trips them.
abstract final class LearnLimits {
  /// A token the server accepts (deploy/cloudflare/src/learn/analyse.ts,
  /// TOKEN): Hebrew letters, points and presentation forms, and the
  /// punctuation measured among them in the publisher's text.
  static final serverToken = RegExp('^[\u0591-\u05F4\uFB1D-\uFB4F.,:;!?\'"()\\[\\]{}\\-\u2013\u2014*·\u2018\u2019\u201C\u201D\u201E0-9]{1,40}\$');

  /// What stands in for a token the server would refuse (a Latin
  /// abbreviation, an ellipsis), so the phrase is still sent with its indices
  /// intact. Whatever the model says about it is dropped on the way back.
  static const mask = '-';

  // One request is one model call on the server (its CHUNK_SEGMENTS and
  // CHUNK_TOKENS in deploy/cloudflare/src/learn/analyse.ts). A request worth
  // several calls ran past what a connection is held open for — the edge
  // dropped it at ~80 s and the reader saw nothing — and nothing could be
  // drawn until the slowest call was back. Small requests, several in
  // flight, each drawn as it lands.
  static const segmentsPerRequest = 6;
  static const tokensPerRequest = 80;
  static const lanes = 4;
  static const tokensPerSegment = 60;
  static const englishChars = 600;
  static const bodyBytes = 60 * 1024;
  static const entriesPerPush = 500;
}

class LearnClient {
  LearnClient({required this.base, http.Client? client}) : _http = client ?? http.Client();

  /// The deployment's origin, e.g. `https://openscroll.example`; empty for
  /// this page's own origin on the web, and for "not set" natively.
  final String base;
  final http.Client _http;

  /// Whether a request could go anywhere at all.
  bool get configured => base.isNotEmpty || Uri.base.scheme.startsWith('http');

  Uri _uri(String path) => base.isEmpty ? Uri.base.resolve(path) : Uri.parse('$base$path');

  /// Analyses [segments]. The answer maps each segment id to its annotations,
  /// or to null for a segment the server could not analyse this time.
  ///
  /// A phrase longer than the server takes is split into pieces sent as
  /// segments of their own, and joined again here with their indices
  /// shifted, so the caller never sees the cap.
  ///
  /// [onPartial] hears each request's phrases as they are answered (every
  /// piece of a split phrase in), so a section fills in while the rest are
  /// still with the model.
  ///
  /// [rank] orders what is sent: each free lane takes the request whose
  /// phrases rank lowest at that moment (the reader's place, so what is on
  /// screen is glossed first, wherever in the section it is). It changes
  /// only the order. The requests themselves are made up in the section's
  /// own order whatever the rank, because the server's shared cache is
  /// keyed by a request's phrases: grouped by where one reader happened to
  /// be, two readers of the same daf would each miss the other's analysis.
  Future<Map<String, List<Annotation>?>> analyse(
    List<LearnSegment> segments, {
    void Function(Map<String, List<Annotation>?> answered)? onPartial,
    double Function(String id)? rank,
  }) async {
    if (!configured) throw const LearnUnavailable('no Learn server is set');
    final out = <String, List<Annotation>?>{};
    final pieces = <(String, int, LearnSegment)>[]; // (phrase id, offset, piece)
    final masked = <String, Set<int>>{};
    for (final original in segments) {
      // One stray token must not cost the phrase: the server refuses a
      // segment with any token it does not take as Hebrew.
      final mask = {for (var i = 0; i < original.tokens.length; i++) if (!LearnLimits.serverToken.hasMatch(original.tokens[i])) i};
      var letters = 0;
      for (var i = 0; i < original.tokens.length; i++) {
        if (!mask.contains(i) && wordForm(original.tokens[i]).isNotEmpty) letters++;
      }
      // Mostly not Hebrew: nothing here for the model to gloss (and the
      // server would refuse it). Answered as analysed with nothing to say, so
      // the section counts as complete and is not asked about again.
      if (letters * 2 < original.tokens.length) {
        out[original.id] = const [];
        continue;
      }
      if (mask.isNotEmpty) masked[original.id] = mask;
      final s = mask.isEmpty
          ? original
          : LearnSegment(original.id, [for (var i = 0; i < original.tokens.length; i++) mask.contains(i) ? LearnLimits.mask : original.tokens[i]], original.english);
      final english = s.english.length > LearnLimits.englishChars ? s.english.substring(0, LearnLimits.englishChars) : s.english;
      for (var at = 0; at < s.tokens.length; at += LearnLimits.tokensPerSegment) {
        final end = (at + LearnLimits.tokensPerSegment).clamp(0, s.tokens.length);
        pieces.add((s.id, at, LearnSegment(at == 0 ? s.id : '${s.id}~$at', s.tokens.sublist(at, end), english)));
      }
    }

    // Requests within the server's caps, [LearnLimits.lanes] at a time.
    final requests = <List<(String, int, LearnSegment)>>[];
    var current = <(String, int, LearnSegment)>[];
    var bytes = 0;
    var tokens = 0;
    for (final p in pieces) {
      final size = utf8.encode(jsonEncode(_wire(p.$3))).length;
      final count = p.$3.tokens.length;
      if (current.isNotEmpty &&
          (current.length >= LearnLimits.segmentsPerRequest || bytes + size > LearnLimits.bodyBytes || tokens + count > LearnLimits.tokensPerRequest)) {
        requests.add(current);
        current = [];
        bytes = 0;
        tokens = 0;
      }
      current.add(p);
      bytes += size;
      tokens += count;
    }
    if (current.isNotEmpty) requests.add(current);

    Object? failure;
    var answered = 0;
    final waiting = [for (var i = 0; i < requests.length; i++) i];
    // The request to send next: lowest rank, then the section's order.
    List<(String, int, LearnSegment)> take() {
      var best = 0;
      if (rank != null) {
        var bestRank = double.infinity;
        for (var w = 0; w < waiting.length; w++) {
          var r = double.infinity;
          for (final (phrase, _, _) in requests[waiting[w]]) {
            final v = rank(phrase);
            if (v < r) r = v;
          }
          if (r < bestRank) {
            bestRank = r;
            best = w;
          }
        }
      }
      return requests[waiting.removeAt(best)];
    }

    // How many pieces each phrase was sent as, and how many are back, so a
    // split phrase is reported once, whole.
    final piecesOf = <String, int>{};
    for (final (phrase, _, _) in pieces) {
      piecesOf[phrase] = (piecesOf[phrase] ?? 0) + 1;
    }
    final back = <String, int>{};
    void report(List<(String, int, LearnSegment)> batch) {
      if (onPartial == null) return;
      final done = <String, List<Annotation>?>{
        for (final (phrase, _, _) in batch)
          if ((back[phrase] = (back[phrase] ?? 0) + 1) == piecesOf[phrase]) phrase: out[phrase],
      };
      if (done.isNotEmpty) onPartial(done);
    }
    Future<void> lane() async {
      while (waiting.isNotEmpty) {
        final batch = take();
        try {
          final reply = await _post([for (final p in batch) p.$3]);
          answered++;
          for (final (phrase, offset, piece) in batch) {
            final words = reply[piece.id];
            if (words == null) {
              out[phrase] = null;
              continue;
            }
            if (out.containsKey(phrase) && out[phrase] == null && offset > 0) continue;
            (out[phrase] ??= <Annotation>[]).addAll([
              for (final a in words)
                if (!(masked[phrase]?.contains(a.i + offset) ?? false)) Annotation(a.i + offset, lemma: a.lemma, gloss: a.gloss, hint: a.hint),
            ]);
          }
        } catch (e) {
          failure ??= e;
          for (final (phrase, _, _) in batch) {
            out[phrase] = null;
          }
        }
        report(batch);
      }
    }

    await Future.wait([for (var i = 0; i < LearnLimits.lanes; i++) lane()]);
    // Nothing came back at all: say why, rather than returning a section of
    // phrases that all "could not be analysed".
    if (answered == 0 && failure != null) throw failure!;
    return out;
  }

  static Map<String, Object> _wire(LearnSegment s) => {'id': s.id, 'tokens': s.tokens, 'english': s.english};

  Future<Map<String, List<Annotation>?>> _post(List<LearnSegment> batch) async {
    final http.Response response;
    try {
      response = await _http
          .post(_uri('/learn/segments'), headers: {'content-type': 'application/json'}, body: jsonEncode({'segments': [for (final s in batch) _wire(s)]}))
          .timeout(const Duration(seconds: 90));
    } on TimeoutException {
      throw const LearnFailed('the analysis took too long');
    } catch (e) {
      throw LearnUnavailable('could not reach the Learn server ($e)');
    }
    switch (response.statusCode) {
      case 200:
        break;
      // No function at that path (a host without the Learn endpoints), or one
      // without a model bound.
      case 404 || 405 || 503:
        throw const LearnUnavailable('this server does not offer Learn mode');
      case 429:
        throw const LearnFailed('too many analyses for now; try again in a minute');
      default:
        throw LearnFailed('analysis failed (${response.statusCode})');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } catch (_) {
      // A static host answering every path with the app's own index.html.
      throw const LearnUnavailable('this server does not offer Learn mode');
    }
    final list = decoded is Map ? decoded['segments'] : null;
    if (list is! List) throw const LearnFailed('the analysis came back malformed');
    final out = <String, List<Annotation>?>{};
    for (final s in list) {
      if (s is! Map || s['id'] is! String) continue;
      final words = s['words'];
      out[s['id'] as String] = s['error'] != null || words is! List ? null : [for (final w in words) ?Annotation.fromJson(w)];
    }
    return out;
  }

  /// One round of progress sync. [token] is the device's ArtScroll session
  /// token: the server proves the linked account from it and keeps only an
  /// anonymous id.
  Future<Map<String, dynamic>> syncProgress(String token, Map<String, Object?> body) async {
    final http.Response response;
    try {
      response = await _http
          .post(_uri('/learn/progress'), headers: {'content-type': 'application/json', 'x-artscroll-device': token}, body: jsonEncode(body))
          .timeout(const Duration(seconds: 30));
    } catch (e) {
      throw LearnUnavailable('could not reach the Learn server ($e)');
    }
    if (response.statusCode == 503 || response.statusCode == 404) throw const LearnUnavailable('this server does not sync Learn progress');
    if (response.statusCode == 403) throw const LearnFailed('this device is not linked to an ArtScroll account');
    if (response.statusCode != 200) throw LearnFailed('sync failed (${response.statusCode})');
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) throw const LearnFailed('sync came back malformed');
    return decoded;
  }

  void close() => _http.close();
}
