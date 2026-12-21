import 'dart:async';
import 'dart:convert';

/// Learn together: what two readers' apps say to each other.
///
/// Small JSON messages over a WebRTC data channel, peer to peer. The server
/// only introduced the two (core/together_signalling.dart) and never sees
/// these. Everything from the partner is treated as untrusted input: sizes
/// are capped, every field is type-checked, and a place is rebuilt from its
/// parts rather than taken as a route.
///
/// No Flutter and no WebRTC here, so it is tested with plain Dart.

/// The version of these messages. A partner on a newer app that sends a
/// higher one is still read: unknown fields are ignored, unknown kinds
/// dropped.
const togetherProtocol = 1;

/// The largest message read. A position is ~300 bytes.
const togetherMessageMax = 4096;

/// Where a reader is: enough to open the same place, and the phrase they
/// have selected (an XML phrase id — on the Vilna page, the id of the
/// translation it pairs with, so text and page views share them).
class TogetherPosition {
  const TogetherPosition({required this.sku, required this.file, this.at = '', this.cat = '', this.phrase, this.mode = '', this.label = ''});

  final String sku;
  final String file;

  /// The element at the top of the reading.
  final String at;
  final String cat;
  final String? phrase;

  /// The view mode, for the presence chip ("on the daf"); never imposed.
  final String mode;

  /// "Berachos 2a:3", for the prompt that offers to follow.
  final String label;

  /// The same page and paragraph: a partner there need not move. A side
  /// with no paragraph (the traditional page has none) is on the same place
  /// anywhere in the file.
  bool samePlace(TogetherPosition other) => sku == other.sku && file == other.file && (at == other.at || at.isEmpty || other.at.isEmpty);

  Map<String, dynamic> toJson() => {
        'sku': sku,
        'file': file,
        if (at.isNotEmpty) 'at': at,
        if (cat.isNotEmpty) 'cat': cat,
        if (phrase != null) 'phrase': phrase,
        if (mode.isNotEmpty) 'mode': mode,
        if (label.isNotEmpty) 'label': label,
      };

  static TogetherPosition? fromJson(Object? j) {
    if (j is! Map) return null;
    final sku = _id(j['sku'], 64);
    final file = _id(j['file'], 200);
    if (sku == null || sku.isEmpty || file == null) return null;
    return TogetherPosition(
      sku: sku,
      file: file,
      at: _id(j['at'], 200) ?? '',
      cat: _id(j['cat'], 40) ?? '',
      phrase: _id(j['phrase'], 200),
      mode: _id(j['mode'], 20) ?? '',
      label: _text(j['label'], 120) ?? '',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TogetherPosition &&
      other.sku == sku &&
      other.file == file &&
      other.at == at &&
      other.cat == cat &&
      other.phrase == phrase &&
      other.mode == mode &&
      other.label == label;

  @override
  int get hashCode => Object.hash(sku, file, at, cat, phrase, mode, label);
}

/// Ids are the publisher's file names and element ids. Mostly letters,
/// digits and dashes, but not only (some Shabbos files have a space), so they
/// are capped and kept free of control characters rather than matched to a
/// pattern. They are only ever looked up, and a place is rebuilt from them
/// with every part encoded (Place.route), so nothing in one can steer the
/// router.
final _controls = RegExp(r'[\u0000-\u001f\u007f]');

String? _id(Object? v, int max) => v is String && v.length <= max && !_controls.hasMatch(v) ? v : null;

/// Free text shown to the reader (a name, a label): capped, no controls.
String? _text(Object? v, int max) {
  if (v is! String) return null;
  final clean = v.replaceAll(_controls, ' ').trim();
  return clean.length > max ? clean.substring(0, max) : clean;
}

sealed class TogetherMessage {
  const TogetherMessage();
}

/// Who is on the other end, sent once the channel opens.
class Hello extends TogetherMessage {
  const Hello({required this.name, required this.color});
  final String name;

  /// ARGB, opaque.
  final int color;
}

/// Where the sender is now. [seq] grows with every one sent, so a late
/// message can never move a reader back.
class PositionUpdate extends TogetherMessage {
  const PositionUpdate(this.position, this.seq);
  final TogetherPosition position;
  final int seq;
}

/// "Come here": the sender asks the partner to open [position].
class Bring extends TogetherMessage {
  const Bring(this.position);
  final TogetherPosition position;
}

/// The sender left; the session is over.
class Bye extends TogetherMessage {
  const Bye();
}

String encodeMessage(TogetherMessage m) => jsonEncode({
      'v': togetherProtocol,
      ...switch (m) {
        Hello(:final name, :final color) => {'t': 'hello', 'name': name, 'color': color},
        PositionUpdate(:final position, :final seq) => {'t': 'pos', 'seq': seq, 'pos': position.toJson()},
        Bring(:final position) => {'t': 'bring', 'pos': position.toJson()},
        Bye() => {'t': 'bye'},
      },
    });

/// The message in [raw], or null for anything malformed, oversized or of a
/// kind this app does not know.
TogetherMessage? decodeMessage(String raw) {
  if (raw.length > togetherMessageMax) return null;
  final Object? j;
  try {
    j = jsonDecode(raw);
  } on FormatException {
    return null;
  }
  if (j is! Map || j['v'] is! int) return null;
  switch (j['t']) {
    case 'hello':
      final color = j['color'];
      return Hello(
        name: _text(j['name'], 40) ?? '',
        color: color is int && color >= 0 && color <= 0xFFFFFFFF ? color | 0xFF000000 : 0,
      );
    case 'pos':
      final seq = j['seq'];
      final p = TogetherPosition.fromJson(j['pos']);
      return p == null || seq is! int ? null : PositionUpdate(p, seq);
    case 'bring':
      final p = TogetherPosition.fromJson(j['pos']);
      return p == null ? null : Bring(p);
    case 'bye':
      return const Bye();
  }
  return null;
}

// ── Throttling ──────────────────────────────────────────────────────────────

/// Sends at most one value per [interval], always ending on the latest.
///
/// A scroll moves the position many times a second; the partner needs where
/// it settled, and a step through phrases should still show each step. The
/// first change goes at once, the rest are folded into one trailing send,
/// and a value equal to the last one sent is not sent again.
class Throttle<T> {
  Throttle(this.interval, this.send, {DateTime Function()? now, Timer Function(Duration, void Function())? timer})
      : _now = now ?? DateTime.now,
        _timer = timer ?? Timer.new;

  final Duration interval;
  final void Function(T value) send;
  final DateTime Function() _now;
  final Timer Function(Duration, void Function()) _timer;

  DateTime? _lastAt;
  T? _last;
  bool _hasLast = false;
  T? _pending;
  bool _hasPending = false;
  Timer? _scheduled;

  void push(T value) {
    if (_hasLast && _last == value && !_hasPending) return;
    final now = _now();
    final since = _lastAt == null ? interval : now.difference(_lastAt!);
    if (since >= interval && _scheduled == null) {
      _emit(value, now);
      return;
    }
    _pending = value;
    _hasPending = true;
    _scheduled ??= _timer(interval - since, _flush);
  }

  void _flush() {
    _scheduled = null;
    if (!_hasPending) return;
    final v = _pending as T;
    _hasPending = false;
    _pending = null;
    if (_hasLast && _last == v) return;
    _emit(v, _now());
  }

  void _emit(T value, DateTime at) {
    _last = value;
    _hasLast = true;
    _lastAt = at;
    send(value);
  }

  /// Forgets what was sent, so the next value goes even if it is the same
  /// (a new partner has seen nothing).
  void reset() {
    _hasLast = false;
    _last = null;
  }

  void cancel() {
    _scheduled?.cancel();
    _scheduled = null;
    _hasPending = false;
    _pending = null;
  }
}

// ── Following ───────────────────────────────────────────────────────────────

enum FollowAction {
  /// Nothing to do.
  stay,

  /// Open the partner's place now.
  move,

  /// Offer to: the reader is in the middle of something.
  prompt,
}

/// How long after the reader last scrolled, tapped or typed they count as
/// busy reading, so a partner's move is offered rather than imposed.
const busyFor = Duration(seconds: 12);

/// What to do when the partner's position changes (or they ask to [bring]
/// the reader to it).
///
/// Following moves with them, unless the reader touched the page in the last
/// [busyFor] — then a prompt, so nobody loses their line mid-sentence. Not
/// following, a partner simply moving is shown, not acted on; asking to
/// bring is always at least a prompt. Already there: nothing.
FollowAction decideFollow({
  required TogetherPosition partner,
  required TogetherPosition? mine,
  required bool following,
  required bool bring,
  required DateTime? lastActivity,
  required DateTime now,
}) {
  if (mine != null && mine.samePlace(partner)) return FollowAction.stay;
  if (!following && !bring) return FollowAction.stay;
  final busy = lastActivity != null && now.difference(lastActivity) < busyFor;
  if (following && !busy) return FollowAction.move;
  return FollowAction.prompt;
}
