// A real WebRTC pairing, both ends in one browser page: the connector,
// non-trickle descriptions and the data channel, with no server and no
// network beyond the machine. Browser only (flutter test --platform chrome);
// the plain VM has no WebRTC.
@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/together.dart';
import 'package:openscroll/core/together_link.dart';
import 'package:openscroll/core/together_webrtc.dart';

void main() {
  test('offer, answer, accept, and messages both ways', () async {
    const connector = WebRtcConnector();
    // No ICE servers: host candidates are enough inside one machine.
    final host = await connector.offer(const []);
    expect(host.localDescription, startsWith('v=0'));
    expect(host.localDescription, contains('a=candidate'));
    final guest = await connector.answer(const [], host.localDescription);
    await host.accept(guest.localDescription);

    Future<void> opened(PeerLink l) => l.state == LinkState.open ? Future.value() : l.states.firstWhere((s) => s == LinkState.open);
    await Future.wait([opened(host.link), opened(guest.link)]).timeout(const Duration(seconds: 20));

    final atGuest = guest.link.messages.first;
    host.link.send(encodeMessage(const Hello(name: 'Reuven', color: 0xFF8EC5FF)));
    expect(decodeMessage(await atGuest.timeout(const Duration(seconds: 5))), isA<Hello>());

    final atHost = host.link.messages.first;
    guest.link.send(encodeMessage(const PositionUpdate(TogetherPosition(sku: 'S', file: 'f.xml'), 1)));
    expect(decodeMessage(await atHost.timeout(const Duration(seconds: 5))), isA<PositionUpdate>());

    expect(await host.link.relayed(), isFalse);
    final closed = guest.link.states.firstWhere((s) => s == LinkState.closed);
    await host.link.close();
    await closed.timeout(const Duration(seconds: 20));
  }, timeout: const Timeout(Duration(seconds: 60)));
}
