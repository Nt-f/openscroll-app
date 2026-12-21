import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'together_link.dart';
import 'together_signalling.dart';

/// Learn together over WebRTC: one ordered data channel, no audio or video
/// (so no camera or microphone permission is ever asked for).
///
/// ICE is not trickled: each side waits for its candidates to be gathered
/// and sends one description with all of them, so the pairing is a fixed
/// handful of calls to the site instead of one per candidate.
class WebRtcConnector implements PeerConnector {
  const WebRtcConnector();

  /// Gathering usually completes in well under a second, a TURN allocation in
  /// one or two; past this, what has been gathered is sent. A host candidate
  /// and Cloudflare's STUN answer first, so a cut-off loses at most a relay.
  static const gatherLimit = Duration(seconds: 5);

  static const _label = 'openscroll-together';

  Future<RTCPeerConnection> _connection(List<IceServer> servers) => createPeerConnection({
        'iceServers': [for (final s in servers) s.toJson()],
        'sdpSemantics': 'unified-plan',
      });

  @override
  Future<PendingPeer> offer(List<IceServer> servers) async {
    final pc = await _connection(servers);
    final link = _WebRtcLink(pc);
    link._attach(await pc.createDataChannel(_label, RTCDataChannelInit()..ordered = true));
    final description = await pc.createOffer({});
    await pc.setLocalDescription(description);
    return _Pending(pc, link, await _gathered(pc));
  }

  @override
  Future<PendingPeer> answer(List<IceServer> servers, String offer) async {
    final pc = await _connection(servers);
    final link = _WebRtcLink(pc);
    pc.onDataChannel = link._attach;
    await pc.setRemoteDescription(RTCSessionDescription(offer, 'offer'));
    final description = await pc.createAnswer({});
    await pc.setLocalDescription(description);
    return _Pending(pc, link, await _gathered(pc));
  }

  /// The local description once every candidate is in it (or [gatherLimit]).
  static Future<String> _gathered(RTCPeerConnection pc) async {
    final done = Completer<void>();
    void check(RTCIceGatheringState s) {
      if (s == RTCIceGatheringState.RTCIceGatheringStateComplete && !done.isCompleted) done.complete();
    }

    pc.onIceGatheringState = check;
    if (pc.iceGatheringState != null) check(pc.iceGatheringState!);
    await done.future.timeout(gatherLimit, onTimeout: () {});
    final local = await pc.getLocalDescription();
    final sdp = local?.sdp;
    if (sdp == null) throw const TogetherException(TogetherFailure.connection, 'no local description');
    return sdp;
  }
}

class _Pending implements PendingPeer {
  _Pending(this._pc, this.link, this.localDescription);
  final RTCPeerConnection _pc;
  @override
  final _WebRtcLink link;
  @override
  final String localDescription;

  @override
  Future<void> accept(String answer) => _pc.setRemoteDescription(RTCSessionDescription(answer, 'answer'));
}

class _WebRtcLink implements PeerLink {
  _WebRtcLink(this._pc) {
    _pc.onConnectionState = (s) {
      // "Disconnected" can heal by itself (a phone changing networks for a
      // moment); failed and closed cannot.
      if (s == RTCPeerConnectionState.RTCPeerConnectionStateFailed || s == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        _set(LinkState.closed);
      }
    };
  }

  final RTCPeerConnection _pc;
  RTCDataChannel? _channel;
  final _messages = StreamController<String>.broadcast();
  final _states = StreamController<LinkState>.broadcast();
  LinkState _state = LinkState.connecting;

  @override
  Stream<String> get messages => _messages.stream;
  @override
  Stream<LinkState> get states => _states.stream;
  @override
  LinkState get state => _state;

  void _set(LinkState s) {
    if (_state == s || _state == LinkState.closed) return;
    _state = s;
    _states.add(s);
    if (s == LinkState.closed) unawaited(close());
  }

  void _attach(RTCDataChannel channel) {
    _channel = channel;
    channel.onMessage = (m) {
      if (!m.isBinary) _messages.add(m.text);
    };
    channel.onDataChannelState = (s) {
      switch (s) {
        case RTCDataChannelState.RTCDataChannelOpen:
          _set(LinkState.open);
        case RTCDataChannelState.RTCDataChannelClosed:
          _set(LinkState.closed);
        default:
          break;
      }
    };
    if (channel.state == RTCDataChannelState.RTCDataChannelOpen) _set(LinkState.open);
  }

  @override
  void send(String text) {
    final c = _channel;
    if (c == null || _state != LinkState.open) return;
    unawaited(c.send(RTCDataChannelMessage(text)).catchError((Object e) => debugPrint('together: send failed ($e)')));
  }

  /// From the connection's statistics: the candidate pair in use, and
  /// whether our end of it is a relay candidate.
  @override
  Future<bool> relayed() async {
    try {
      final reports = await _pc.getStats();
      final byId = {for (final r in reports) r.id: r};
      String? pairId;
      for (final r in reports) {
        if (r.type == 'transport' && r.values['selectedCandidatePairId'] is String) pairId = r.values['selectedCandidatePairId'] as String;
      }
      pairId ??= reports
          .where((r) => r.type == 'candidate-pair' && r.values['state'] == 'succeeded' && (r.values['nominated'] == true || r.values['selected'] == true))
          .firstOrNull
          ?.id;
      final pair = byId[pairId];
      final local = byId[pair?.values['localCandidateId']];
      return local?.values['candidateType'] == 'relay';
    } catch (_) {
      return false;
    }
  }

  bool _closed = false;

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _set(LinkState.closed);
    try {
      await _channel?.close();
    } catch (_) {}
    try {
      await _pc.close();
    } catch (_) {}
    await _messages.close();
    await _states.close();
  }
}
