import 'together_signalling.dart';

/// Learn together: the direct link between two devices, behind an interface
/// so the session (state/together.dart) is tested with a fake one and the
/// WebRTC plugin stays in one file (together_webrtc.dart).

enum LinkState { connecting, open, closed }

/// One open (or opening) channel to the partner.
abstract class PeerLink {
  /// Text messages from the partner, in order.
  Stream<String> get messages;

  /// Changes of state; [LinkState.closed] is final.
  Stream<LinkState> get states;

  LinkState get state;

  /// Whether the channel goes through the TURN relay rather than directly.
  /// Known once open; checked again when asked.
  Future<bool> relayed();

  void send(String text);

  Future<void> close();
}

/// One side of a pairing in progress: its own description (with every ICE
/// candidate in it), and the link it will become.
abstract class PendingPeer {
  String get localDescription;
  PeerLink get link;

  /// The host's last step: the guest's answer.
  Future<void> accept(String answer);
}

abstract class PeerConnector {
  /// The host: a data channel and an offer for it.
  Future<PendingPeer> offer(List<IceServer> servers);

  /// The guest: an answer to [offer].
  Future<PendingPeer> answer(List<IceServer> servers, String offer);
}
