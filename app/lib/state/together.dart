import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/together.dart';
import '../core/together_link.dart';
import '../core/together_signalling.dart';
import 'settings.dart';

enum TogetherStage {
  idle,

  /// Asking the site for a room.
  creating,

  /// Host: the code is up, waiting for the partner to type it.
  waiting,

  /// Guest: fetching the host's offer.
  joining,

  /// Descriptions exchanged; the direct link is opening.
  connecting,
  connected,

  /// The partner left, or the link dropped.
  ended,
  failed,
}

/// A move to make for the partner: now, or once the reader agrees.
class TogetherMove {
  const TogetherMove(this.position, {required this.prompt, this.bring = false});
  final TogetherPosition position;
  final bool prompt;

  /// The partner asked ("bring partner here") rather than simply moved.
  final bool bring;
}

/// The colours a reader can be painted in: pastels, as the highlight
/// colours are, so a partner's phrase reads like a highlight, not an alarm.
const togetherColors = [0xFF8EC5FF, 0xFFFFB38A, 0xFF9EDB7E, 0xFFD7A6FF, 0xFFFF9EB5, 0xFF6FD8CC];

/// Learn together: one session with one partner, for the whole app.
///
/// App-wide (main.dart) because a session outlives any one reader page:
/// following a partner into another volume opens a new one. The reader
/// tells it where it is ([publish]) and listens for [moves]; everything
/// else — pairing, the channel, the partner's state — happens here.
///
/// Only two readers per session: a code pairs once, then is spent.
class TogetherSession extends ChangeNotifier {
  TogetherSession({
    required this.settings,
    this.connector,
    SignallingClient Function(String site)? signalling,
    DateTime Function()? now,
    Timer Function(Duration, void Function())? timer,
    this.pageBase,
  })  : _signalling = signalling ?? SignallingClient.new,
        _now = now ?? DateTime.now {
    _throttle = Throttle<TogetherPosition>(const Duration(milliseconds: 500), _sendPosition, now: _now, timer: timer);
  }

  final Settings settings;
  /// The WebRTC side; tests give a fake.
  final PeerConnector? connector;
  final SignallingClient Function(String site) _signalling;
  final DateTime Function() _now;

  /// For tests: the page the web build was served from.
  final Uri? pageBase;

  late final Throttle<TogetherPosition> _throttle;

  TogetherStage stage = TogetherStage.idle;
  TogetherFailure? failure;
  bool isHost = false;
  String? code;

  String partnerName = '';
  int partnerColor = togetherColors[1];
  TogetherPosition? partner;
  bool relayed = false;

  /// Move with the partner. On for a guest (who usually joins to follow),
  /// off for the host; either can change it.
  bool following = false;

  /// A move waiting on the reader's yes, shown as a banner.
  TogetherMove? prompt;

  /// A move into another volume, on its way: the reader page that opens for
  /// it knows its landing is the partner's doing, not news to send back.
  TogetherPosition? expectedLanding;

  final _moves = StreamController<TogetherMove>.broadcast();

  /// Moves to make now: the open reader acts on them.
  Stream<TogetherMove> get moves => _moves.stream;

  TogetherPosition? _mine;
  DateTime? _lastActivity;
  int _seq = 0;
  int _partnerSeq = -1;
  int _generation = 0;
  PeerLink? _link;
  SignallingClient? _client;
  HostedRoom? _room;
  StreamSubscription<String>? _messageSub;
  StreamSubscription<LinkState>? _stateSub;
  Timer? _openTimeout;

  bool get active => stage != TogetherStage.idle && stage != TogetherStage.ended && stage != TogetherStage.failed;
  bool get connected => stage == TogetherStage.connected;

  /// The site pairing goes through, or null when there is none.
  String? get site => togetherSite(chosen: settings.togetherServer, proxyBase: settings.proxyBase, pageBase: pageBase);

  int get myColor => settings.togetherColor != 0 ? settings.togetherColor : togetherColors[0];

  /// The partner's phrase, when they are on [file].
  String? partnerPhraseOn(String file) => connected && partner?.file == file ? partner?.phrase : null;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  PeerConnector get _peers {
    final c = connector;
    if (c != null) return c;
    throw StateError('no peer connector');
  }

  // ── Pairing ───────────────────────────────────────────────────────────────

  Future<void> host() async {
    final gen = await _start(host: true);
    if (gen == null) return;
    try {
      stage = TogetherStage.creating;
      _notify();
      final room = await _client!.create();
      if (gen != _generation) return await _closeRoom(room);
      _room = room;
      code = room.code;
      stage = TogetherStage.waiting;
      _notify();
      final pending = await _peers.offer(room.iceServers);
      if (gen != _generation) return await pending.link.close();
      _hold(pending.link);
      var answer = await _client!.host(room, offer: pending.localDescription);
      // Each call is held 50 s by the site; the room itself lasts ten
      // minutes, after which the site answers "not found". A "not yet" that
      // comes back early (a proxy cutting the hold short) is not retried at
      // once, so a misbehaving path cannot turn this into a request storm.
      while (answer == null) {
        if (gen != _generation) return;
        final asked = DateTime.now();
        answer = await _client!.host(room);
        if (answer == null && DateTime.now().difference(asked) < const Duration(seconds: 5)) {
          await Future<void>.delayed(const Duration(seconds: 5));
        }
      }
      if (gen != _generation) return;
      _room = null;
      stage = TogetherStage.connecting;
      _notify();
      await pending.accept(answer);
      _watchOpen(gen);
    } on TogetherException catch (e) {
      if (gen == _generation) _fail(e.failure);
    } catch (e) {
      debugPrint('together: host failed ($e)');
      if (gen == _generation) _fail(TogetherFailure.connection);
    }
  }

  Future<void> join(String typed) async {
    final code = normaliseRoomCode(typed);
    if (code == null) {
      failure = TogetherFailure.notFound;
      stage = TogetherStage.failed;
      _notify();
      return;
    }
    final gen = await _start(host: false);
    if (gen == null) return;
    this.code = code;
    try {
      stage = TogetherStage.joining;
      _notify();
      // The host may still be gathering its offer: the site holds the call,
      // and a second try covers a slow host.
      JoinedRoom? room;
      for (var i = 0; i < 3 && room == null; i++) {
        room = await _client!.join(code);
        if (gen != _generation) return;
      }
      if (room == null) throw const TogetherException(TogetherFailure.notFound);
      final pending = await _peers.answer(room.iceServers, room.offer);
      if (gen != _generation) return await pending.link.close();
      _hold(pending.link);
      await _client!.answer(code, room, pending.localDescription);
      if (gen != _generation) return;
      stage = TogetherStage.connecting;
      _notify();
      _watchOpen(gen);
    } on TogetherException catch (e) {
      if (gen == _generation) _fail(e.failure);
    } catch (e) {
      debugPrint('together: join failed ($e)');
      if (gen == _generation) _fail(TogetherFailure.connection);
    }
  }

  /// Clears any previous session and sets up a new one; null when there is
  /// no site to pair through.
  Future<int?> _start({required bool host}) async {
    await _teardown(sayBye: true);
    final gen = ++_generation;
    isHost = host;
    following = !host;
    failure = null;
    code = null;
    partner = null;
    partnerName = '';
    prompt = null;
    relayed = false;
    final site = this.site;
    if (site == null) {
      _fail(TogetherFailure.unavailable);
      return null;
    }
    _client = _signalling(site);
    return gen;
  }

  void _hold(PeerLink link) {
    _link = link;
    _messageSub = link.messages.listen(_onMessage);
    _stateSub = link.states.listen(_onLinkState);
  }

  /// A link that has not opened 25 s after the descriptions crossed will not:
  /// no path between the two, not even through the relay.
  void _watchOpen(int gen) {
    if (_link?.state == LinkState.open) return _onLinkState(LinkState.open);
    _openTimeout?.cancel();
    _openTimeout = Timer(const Duration(seconds: 25), () {
      if (gen == _generation && stage == TogetherStage.connecting) {
        _fail(TogetherFailure.connection);
        unawaited(_teardown(sayBye: false));
      }
    });
  }

  void _onLinkState(LinkState s) {
    switch (s) {
      case LinkState.open:
        if (stage == TogetherStage.connected) return;
        _openTimeout?.cancel();
        stage = TogetherStage.connected;
        _send(Hello(name: settings.togetherName, color: myColor));
        _throttle.reset();
        if (_mine != null) _throttle.push(_mine!);
        _notify();
        // The relay is known once a candidate pair is chosen.
        Timer(const Duration(seconds: 2), () async {
          final link = _link;
          if (link == null) return;
          relayed = await link.relayed();
          _notify();
        });
      case LinkState.closed:
        if (stage == TogetherStage.connected) {
          stage = TogetherStage.ended;
          prompt = null;
          _cleanupLink();
          _notify();
        } else if (stage == TogetherStage.connecting) {
          _fail(TogetherFailure.connection);
        }
      case LinkState.connecting:
        break;
    }
  }

  void _fail(TogetherFailure f) {
    failure = f;
    stage = TogetherStage.failed;
    prompt = null;
    _cleanupLink();
    _notify();
  }

  // ── Messages ──────────────────────────────────────────────────────────────

  void _send(TogetherMessage m) => _link?.send(encodeMessage(m));

  void _sendPosition(TogetherPosition p) {
    if (connected) _send(PositionUpdate(p, ++_seq));
  }

  void _onMessage(String raw) {
    final m = decodeMessage(raw);
    switch (m) {
      case null:
        return;
      case Hello(:final name, :final color):
        partnerName = name;
        partnerColor = color == 0 || color == 0xFF000000 ? togetherColors[isHost ? 1 : 0] : color;
        _notify();
      case PositionUpdate(:final position, :final seq):
        // Out of order (cannot happen on an ordered channel, but costs nothing).
        if (seq <= _partnerSeq) return;
        _partnerSeq = seq;
        final previous = partner;
        partner = position;
        // Only a partner who went somewhere is followed: a new phrase, or the
        // same place said again, is painted, not chased — the follower may
        // have landed on a different paragraph of it (another view mode, a
        // shorter screen).
        if (previous == null || !previous.samePlace(position)) _consider(position, bring: false);
        _notify();
      case Bring(:final position):
        partner = position;
        _consider(position, bring: true);
        _notify();
      case Bye():
        stage = TogetherStage.ended;
        prompt = null;
        _cleanupLink();
        _notify();
    }
  }

  void _consider(TogetherPosition position, {required bool bring}) {
    final action = decideFollow(partner: position, mine: _mine, following: following, bring: bring, lastActivity: _lastActivity, now: _now());
    switch (action) {
      case FollowAction.stay:
        // Caught up by other means: an older offer to move is moot.
        if (prompt != null && !bring && _mine != null && _mine!.samePlace(prompt!.position)) prompt = null;
      case FollowAction.move:
        prompt = null;
        _moves.add(TogetherMove(position, prompt: false, bring: bring));
      case FollowAction.prompt:
        prompt = TogetherMove(position, prompt: true, bring: bring);
    }
  }

  // ── From the reader ───────────────────────────────────────────────────────

  /// Where this reader is now, after something the reader did (never after a
  /// move made for the partner, or the two would chase each other).
  void publish(TogetherPosition position) {
    _mine = position;
    if (connected) _throttle.push(position);
  }

  /// The reader scrolled, tapped or typed: busy, for [busyFor].
  void noteActivity() => _lastActivity = _now();

  /// A move made for the partner has landed: this is where we are now, but
  /// it is not news to send back.
  void landed(TogetherPosition position) {
    _mine = position;
    _lastActivity = null;
  }

  void setFollowing(bool on) {
    following = on;
    // Turning it on goes to the partner at once.
    final p = partner;
    if (on && p != null && connected && !(_mine?.samePlace(p) ?? false)) {
      prompt = null;
      _moves.add(TogetherMove(p, prompt: false));
    }
    _notify();
  }

  /// Go to the partner once, without following.
  void goToPartner() {
    final p = partner;
    if (p == null) return;
    prompt = null;
    _moves.add(TogetherMove(p, prompt: false));
    _notify();
  }

  /// "Bring partner here".
  void bring(TogetherPosition position) {
    _mine = position;
    if (connected) _send(Bring(position));
  }

  void acceptPrompt() {
    final p = prompt;
    if (p == null) return;
    prompt = null;
    _moves.add(TogetherMove(p.position, prompt: false, bring: p.bring));
    _notify();
  }

  void dismissPrompt() {
    if (prompt == null) return;
    prompt = null;
    _notify();
  }

  // ── Ending ────────────────────────────────────────────────────────────────

  /// Leaves the session (or stops waiting); the partner is told.
  Future<void> leave() async {
    _generation++;
    await _teardown(sayBye: true);
    stage = TogetherStage.idle;
    failure = null;
    code = null;
    partner = null;
    prompt = null;
    _notify();
  }

  Future<void> _closeRoom(HostedRoom room) => _client?.close(room) ?? Future.value();

  Future<void> _teardown({required bool sayBye}) async {
    _openTimeout?.cancel();
    final room = _room;
    _room = null;
    if (room != null) unawaited(_closeRoom(room));
    if (sayBye && connected) _send(const Bye());
    _cleanupLink();
  }

  void _cleanupLink() {
    _throttle.cancel();
    _openTimeout?.cancel();
    final link = _link;
    _link = null;
    unawaited(_messageSub?.cancel());
    unawaited(_stateSub?.cancel());
    _messageSub = null;
    _stateSub = null;
    if (link != null) unawaited(link.close());
    _seq = 0;
    _partnerSeq = -1;
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    unawaited(_teardown(sayBye: true));
    unawaited(_moves.close());
    super.dispose();
  }
}
