import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openscroll/app.dart' show supportedLocales, localizationsDelegates;
import 'package:openscroll/core/together.dart';
import 'package:openscroll/core/together_link.dart';
import 'package:openscroll/core/together_signalling.dart';
import 'package:openscroll/l10n/strings.dart';
import 'package:openscroll/state/settings.dart';
import 'package:openscroll/state/together.dart';
import 'package:openscroll/ui/reader/together.dart';
import 'package:openscroll/ui/theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const daf = TogetherPosition(sku: 'TBAV-BRA1', file: 'tal-bav-eng-berachos-002a.xml', at: 'tal-bav-eng-berachos-002a-p-3', phrase: 'tal-bav-eng-berachos-002a-ph-12', mode: 'tzurasHadaf', label: 'Berachos 2a:3');
const later = TogetherPosition(sku: 'TBAV-BRA1', file: 'tal-bav-eng-berachos-002b.xml', at: 'tal-bav-eng-berachos-002b-p-1', label: 'Berachos 2b:1');

// ── Fakes ───────────────────────────────────────────────────────────────────

/// Two links joined back to back, as a data channel joins two devices.
class FakeLink implements PeerLink {
  FakeLink? other;
  final _messages = StreamController<String>.broadcast(sync: true);
  final _states = StreamController<LinkState>.broadcast(sync: true);
  LinkState _state = LinkState.connecting;
  final sent = <String>[];
  bool viaRelay = false;

  @override
  Stream<String> get messages => _messages.stream;
  @override
  Stream<LinkState> get states => _states.stream;
  @override
  LinkState get state => _state;
  @override
  Future<bool> relayed() async => viaRelay;

  void open() => _set(LinkState.open);

  void _set(LinkState s) {
    if (_state == s || _state == LinkState.closed) return;
    _state = s;
    _states.add(s);
  }

  @override
  void send(String text) {
    sent.add(text);
    if (_state == LinkState.open) other?._messages.add(text);
  }

  @override
  Future<void> close() async {
    _set(LinkState.closed);
    other?._set(LinkState.closed);
  }
}

class FakePending implements PendingPeer {
  FakePending(this.localDescription, this.link, {this.onAccept});
  @override
  final String localDescription;
  @override
  final FakeLink link;
  final void Function(String)? onAccept;
  @override
  Future<void> accept(String answer) async => onAccept?.call(answer);
}

/// Pairs a host and a guest in memory: the guest's answer opens both ends.
class FakeConnector implements PeerConnector {
  FakeConnector(this.hostLink, this.guestLink);
  final FakeLink hostLink, guestLink;
  List<IceServer>? serversSeen;

  @override
  Future<PendingPeer> offer(List<IceServer> servers) async {
    serversSeen = servers;
    return FakePending('v=0 offer', hostLink, onAccept: (_) {
      hostLink.open();
      guestLink.open();
    });
  }

  @override
  Future<PendingPeer> answer(List<IceServer> servers, String offer) async {
    serversSeen = servers;
    return FakePending('v=0 answer', guestLink);
  }
}

/// The site's rooms, in memory, counting calls.
class FakeSite {
  final calls = <String>[];
  String? offer, answer;
  final _answered = Completer<void>();

  http.Client client() => MockClient((r) async {
        final path = r.url.path;
        calls.add(path);
        final body = jsonDecode(r.body) as Map<String, dynamic>;
        if (path == '/together/rooms') {
          return http.Response(jsonEncode({'code': 'AB3K7X', 'token': 'h' * 32, 'iceServers': [{'urls': ['stun:stun.cloudflare.com:3478']}, {'urls': ['turn:turn.cloudflare.com:3478?transport=udp'], 'username': 'u', 'credential': 'c'}]}), 201);
        }
        if (path.endsWith('/host')) {
          offer ??= body['offer'] as String?;
          // Held until the guest answers, as the site holds it.
          if (answer == null) await _answered.future.timeout(const Duration(seconds: 2), onTimeout: () {});
          return http.Response(jsonEncode({'answer': answer}), 200);
        }
        if (path.endsWith('/join')) {
          if (!path.contains('AB3K7X')) return http.Response('{"error":"no such room"}', 404);
          return http.Response(jsonEncode({'offer': offer, 'token': 'g' * 32, 'iceServers': [{'urls': ['stun:stun.cloudflare.com:3478']}]}), 200);
        }
        if (path.endsWith('/answer')) {
          answer = body['answer'] as String;
          _answered.complete();
          return http.Response('', 204);
        }
        return http.Response('{}', 404);
      });
}

Future<Settings> settings({String name = ''}) async {
  SharedPreferences.setMockInitialValues({});
  final s = Settings(await SharedPreferences.getInstance());
  s.togetherServer = 'https://reader.example';
  s.togetherName = name;
  return s;
}

/// A hand-wound clock and timer for the throttle.
class Clock {
  DateTime now = DateTime(2026, 11, 19, 9);
  final _timers = <(DateTime, void Function(), _FakeTimer)>[];

  Timer timer(Duration d, void Function() f) {
    final t = _FakeTimer();
    _timers.add((now.add(d), f, t));
    return t;
  }

  void advance(Duration d) {
    now = now.add(d);
    for (final (at, f, t) in [..._timers]) {
      if (!at.isAfter(now) && t.isActive) {
        t.isActive = false;
        f();
      }
    }
    _timers.removeWhere((e) => !e.$3.isActive);
  }
}

class _FakeTimer implements Timer {
  @override
  bool isActive = true;
  @override
  void cancel() => isActive = false;
  @override
  int get tick => 0;
}

/// Pairs two sessions through [site] and the fake links; returns them open.
Future<(TogetherSession, TogetherSession, FakeSite, FakeConnector)> paired({Clock? clock}) async {
  final site = FakeSite();
  final hostLink = FakeLink(), guestLink = FakeLink();
  hostLink.other = guestLink;
  guestLink.other = hostLink;
  final connector = FakeConnector(hostLink, guestLink);
  SignallingClient client(String s) => SignallingClient(s, client: site.client());
  final host = TogetherSession(settings: await settings(name: 'Reuven'), connector: connector, signalling: client, now: clock == null ? null : () => clock.now, timer: clock?.timer);
  final guest = TogetherSession(settings: await settings(name: 'Shimon'), connector: connector, signalling: client, now: clock == null ? null : () => clock.now, timer: clock?.timer);
  // The guest answers while the host's call is held.
  final hosting = host.host();
  await pumpUntil(() => site.offer != null);
  expect(host.stage, TogetherStage.waiting);
  expect(host.code, 'AB3K7X');
  await guest.join('ab3-k7x');
  await hosting;
  return (host, guest, site, connector);
}

Future<void> pumpUntil(bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('messages', () {
    test('round trip', () {
      for (final m in <TogetherMessage>[const Hello(name: 'Reuven', color: 0xFF8EC5FF), const PositionUpdate(daf, 7), const Bring(later), const Bye()]) {
        final back = decodeMessage(encodeMessage(m));
        expect(back.runtimeType, m.runtimeType);
        switch ((m, back)) {
          case (Hello a, Hello b):
            expect((b.name, b.color), (a.name, a.color));
          case (PositionUpdate a, PositionUpdate b):
            expect((b.position, b.seq), (a.position, a.seq));
          case (Bring a, Bring b):
            expect(b.position, a.position);
          default:
            break;
        }
      }
    });

    test('untrusted input: malformed, oversized, unknown, hostile fields', () {
      expect(decodeMessage('not json'), isNull);
      expect(decodeMessage('[]'), isNull);
      expect(decodeMessage('{"t":"pos"}'), isNull); // no version
      expect(decodeMessage('{"v":1,"t":"dance"}'), isNull);
      expect(decodeMessage('{"v":1,"t":"pos","seq":1,"pos":{"sku":"X"}}'), isNull); // no file
      expect(decodeMessage('{"v":1,"t":"pos","seq":"1","pos":{"sku":"X","file":"f"}}'), isNull);
      expect(decodeMessage(jsonEncode({'v': 1, 't': 'bring', 'pos': {'sku': 'X', 'file': 'a\nb'}})), isNull);
      expect(decodeMessage(jsonEncode({'v': 1, 't': 'bring', 'pos': {'sku': 'X' * 65, 'file': 'f'}})), isNull);
      // A real file name with a space (some Shabbos volumes) is a place.
      expect(decodeMessage(jsonEncode({'v': 1, 't': 'bring', 'pos': {'sku': 'X', 'file': 'bome-606-Parashas_ Ki_Savo.xml'}})), isA<Bring>());
      expect(decodeMessage(jsonEncode({'v': 1, 't': 'hello', 'name': 'x' * 5000})), isNull);
      // Too long a name is cut; control characters go.
      final hello = decodeMessage(jsonEncode({'v': 1, 't': 'hello', 'name': 'Re\nuven${'!' * 60}', 'color': -5}))! as Hello;
      expect(hello.name.length, 40);
      expect(hello.name.startsWith('Re uven'), isTrue);
      expect(hello.color, 0);
      // A newer partner's extra fields are ignored.
      final p = decodeMessage('{"v":2,"t":"pos","seq":3,"extra":true,"pos":{"sku":"TBAV-BRA1","file":"f.xml","at":"x","new":1}}')! as PositionUpdate;
      expect(p.position, const TogetherPosition(sku: 'TBAV-BRA1', file: 'f.xml', at: 'x'));
      // A bad optional field is dropped, not the message.
      final q = decodeMessage(jsonEncode({'v': 1, 't': 'pos', 'seq': 3, 'pos': {'sku': 'S', 'file': 'f.xml', 'phrase': 'x\u0000y'}}))! as PositionUpdate;
      expect(q.position.phrase, isNull);
    });
  });

  group('throttle', () {
    test('first at once, the rest folded into one trailing send, duplicates dropped', () {
      final clock = Clock();
      final sent = <int>[];
      final t = Throttle<int>(const Duration(milliseconds: 500), sent.add, now: () => clock.now, timer: clock.timer);
      t.push(1);
      expect(sent, [1]);
      t.push(2);
      t.push(3);
      t.push(4);
      expect(sent, [1]);
      clock.advance(const Duration(milliseconds: 499));
      expect(sent, [1]);
      clock.advance(const Duration(milliseconds: 1));
      expect(sent, [1, 4]);
      // The same again: nothing.
      clock.advance(const Duration(seconds: 2));
      t.push(4);
      expect(sent, [1, 4]);
      // Away and straight back: the partner must end where this reader did.
      t.push(5);
      t.push(4);
      clock.advance(const Duration(seconds: 1));
      expect(sent, [1, 4, 5, 4]);
      // A reset (a new partner) sends the same value again.
      t.reset();
      clock.advance(const Duration(seconds: 1));
      t.push(4);
      expect(sent, [1, 4, 5, 4, 4]);
    });

    test('a burst ending on the last value sent sends nothing more', () {
      final clock = Clock();
      final sent = <int>[];
      final t = Throttle<int>(const Duration(milliseconds: 500), sent.add, now: () => clock.now, timer: clock.timer);
      t.push(1);
      t.push(2);
      t.push(1);
      clock.advance(const Duration(seconds: 1));
      expect(sent, [1]);
    });
  });

  group('follow', () {
    final now = DateTime(2026, 11, 19, 9);
    FollowAction decide({bool following = true, bool bring = false, DateTime? active, TogetherPosition? mine}) =>
        decideFollow(partner: later, mine: mine ?? daf, following: following, bring: bring, lastActivity: active, now: now);

    test('following and idle: move', () => expect(decide(), FollowAction.move));
    test('following but mid-reading: prompt', () => expect(decide(active: now.subtract(const Duration(seconds: 3))), FollowAction.prompt));
    test('busy wears off', () => expect(decide(active: now.subtract(busyFor)), FollowAction.move));
    test('not following: stay', () => expect(decide(following: false), FollowAction.stay));
    test('not following, brought: prompt', () => expect(decide(following: false, bring: true), FollowAction.prompt));
    test('already there: stay', () => expect(decide(mine: later), FollowAction.stay));
  });

  group('session', () {
    test('pairs in four calls, ICE servers passed through', () async {
      final (host, guest, site, connector) = await paired();
      expect(host.stage, TogetherStage.connected);
      expect(guest.stage, TogetherStage.connected);
      expect(site.calls, [
        '/together/rooms',
        '/together/rooms/AB3K7X/host',
        '/together/rooms/AB3K7X/join',
        '/together/rooms/AB3K7X/answer',
      ]);
      expect(connector.serversSeen, isNotEmpty);
      // Names and colours crossed over the link.
      expect(host.partnerName, 'Shimon');
      expect(guest.partnerName, 'Reuven');
      expect(guest.partnerColor, host.myColor);
      // The guest follows by default; the host does not.
      expect(guest.following, isTrue);
      expect(host.following, isFalse);
    });

    test('a guest who follows is moved; a busy one is asked', () async {
      final clock = Clock();
      final (host, guest, _, _) = await paired(clock: clock);
      final moves = <TogetherMove>[];
      guest.moves.listen(moves.add);

      host.publish(daf);
      await pumpUntil(() => moves.isNotEmpty);
      expect(moves.single.position, daf);
      expect(moves.single.prompt, isFalse);
      guest.landed(daf);
      expect(guest.partnerPhraseOn(daf.file), daf.phrase);

      // Mid-reading: a prompt instead of a yank.
      guest.noteActivity();
      clock.advance(const Duration(seconds: 1));
      host.publish(later);
      await pumpUntil(() => guest.prompt != null);
      expect(moves, hasLength(1));
      expect(guest.prompt!.position, later);
      guest.acceptPrompt();
      await pumpUntil(() => moves.length == 2);
      expect(moves.last.position, later);
      expect(guest.prompt, isNull);
    });

    test('moves made for the partner are not sent back', () async {
      final clock = Clock();
      final (host, guest, _, connector) = await paired(clock: clock);
      host.setFollowing(true);
      final hostMoves = <TogetherMove>[];
      final guestMoves = <TogetherMove>[];
      host.moves.listen(hostMoves.add);
      guest.moves.listen(guestMoves.add);

      host.publish(daf);
      await pumpUntil(() => guestMoves.isNotEmpty);
      // The guest's reader lands there and reports it with landed(), not
      // publish(): nothing goes back, and the host is not moved.
      guest.landed(daf);
      clock.advance(const Duration(seconds: 2));
      await pumpUntil(() => false);
      final fromGuest = connector.guestLink.sent.map(decodeMessage).whereType<PositionUpdate>();
      expect(fromGuest, isEmpty);
      expect(hostMoves, isEmpty);
    });

    test('a new phrase, or the same place again, is painted, not chased', () async {
      final (host, guest, _, _) = await paired();
      final moves = <TogetherMove>[];
      guest.moves.listen(moves.add);
      host.publish(daf);
      await pumpUntil(() => moves.isNotEmpty);
      // The follower lands on another paragraph of the same page (a different
      // view mode): its own place differs from the partner's.
      guest.landed(const TogetherPosition(sku: 'TBAV-BRA1', file: 'tal-bav-eng-berachos-002a.xml', at: 'tal-bav-eng-berachos-002a-p-2'));
      // The partner taps phrase after phrase without scrolling.
      for (final ph in ['ph-13', 'ph-14', 'ph-15']) {
        host.publish(TogetherPosition(sku: daf.sku, file: daf.file, at: daf.at, phrase: 'tal-bav-eng-berachos-002a-$ph', label: daf.label));
        await Future<void>.delayed(const Duration(milliseconds: 520));
      }
      await pumpUntil(() => guest.partner?.phrase?.endsWith('ph-15') ?? false);
      expect(moves, hasLength(1));
      expect(guest.prompt, isNull);
      expect(guest.partnerPhraseOn(daf.file), 'tal-bav-eng-berachos-002a-ph-15');
    });

    test('a partner on the traditional page (no paragraph) moves a follower only between amudim', () async {
      final (host, guest, _, _) = await paired();
      final moves = <TogetherMove>[];
      guest.moves.listen(moves.add);
      const onDaf = TogetherPosition(sku: 'TBAV-BRA1', file: 'tal-bav-eng-berachos-002a.xml', phrase: 'tal-bav-eng-berachos-002a-ph-3', mode: 'tzurasHadaf');
      // Already reading that amud, in the text: nothing to do.
      guest.landed(daf);
      host.publish(onDaf);
      await pumpUntil(() => guest.partner != null);
      expect(moves, isEmpty);
      expect(guest.partnerPhraseOn(onDaf.file), onDaf.phrase);
      // The next amud: followed.
      await Future<void>.delayed(const Duration(milliseconds: 520));
      host.publish(const TogetherPosition(sku: 'TBAV-BRA1', file: 'tal-bav-eng-berachos-002b.xml', mode: 'tzurasHadaf'));
      await pumpUntil(() => moves.isNotEmpty);
      expect(moves.single.position.file, 'tal-bav-eng-berachos-002b.xml');
    });

    test('the offer to move goes when the session ends', () async {
      final (host, guest, _, _) = await paired();
      guest.setFollowing(false);
      host.bring(later);
      await pumpUntil(() => guest.prompt != null);
      await host.leave();
      await pumpUntil(() => guest.stage == TogetherStage.ended);
      expect(guest.prompt, isNull);
    });

    test('bring partner here asks even a reader who is not following', () async {
      final (host, guest, _, _) = await paired();
      guest.setFollowing(false);
      guest.publish(daf);
      host.bring(later);
      await pumpUntil(() => guest.prompt != null);
      expect(guest.prompt!.bring, isTrue);
      guest.dismissPrompt();
      expect(guest.prompt, isNull);
    });

    test('late or stale positions never move a reader back', () async {
      final (host, guest, _, connector) = await paired();
      guest.setFollowing(false);
      connector.hostLink.send(encodeMessage(const PositionUpdate(later, 10)));
      connector.hostLink.send(encodeMessage(const PositionUpdate(daf, 9)));
      await pumpUntil(() => false);
      expect(guest.partner, later);
    });

    test('leaving tells the partner and ends their session', () async {
      final (host, guest, _, _) = await paired();
      await host.leave();
      await pumpUntil(() => guest.stage == TogetherStage.ended);
      expect(host.stage, TogetherStage.idle);
      expect(guest.stage, TogetherStage.ended);
      expect(guest.partnerPhraseOn(daf.file), isNull);
    });

    test('a wrong code, and no site at all', () async {
      final site = FakeSite();
      final s = await settings();
      final guest = TogetherSession(settings: s, connector: FakeConnector(FakeLink(), FakeLink()), signalling: (u) => SignallingClient(u, client: site.client()));
      await guest.join('ZZZZZZ');
      expect(guest.stage, TogetherStage.failed);
      expect(guest.failure, TogetherFailure.notFound);
      await guest.join('not a code');
      expect(guest.failure, TogetherFailure.notFound);

      s.togetherServer = '';
      final nowhere = TogetherSession(settings: s, connector: FakeConnector(FakeLink(), FakeLink()));
      // Native (tests are not the web) and no OPENSCROLL_SITE: nothing to pair through.
      expect(nowhere.site, isNull);
      await nowhere.host();
      expect(nowhere.failure, TogetherFailure.unavailable);
    });
  });

  group('signalling', () {
    test('codes are typed any way', () {
      expect(normaliseRoomCode(' ab3-k7x '), 'AB3K7X');
      expect(normaliseRoomCode('AB0K7X'), isNull);
      expect(normaliseRoomCode('AB3K7'), isNull);
    });

    test('a site with no rooms is "unavailable", not "not found"', () async {
      final client = SignallingClient('https://old.example', client: MockClient((_) async => http.Response('<html>', 404)));
      await expectLater(client.create(), throwsA(isA<TogetherException>().having((e) => e.failure, 'failure', TogetherFailure.unavailable)));
      final html = SignallingClient('https://spa.example', client: MockClient((_) async => http.Response('<html>', 200)));
      await expectLater(html.create(), throwsA(isA<TogetherException>().having((e) => e.failure, 'failure', TogetherFailure.unavailable)));
      final busy = SignallingClient('https://x.example', client: MockClient((_) async => http.Response('{}', 429)));
      await expectLater(busy.join('AB3K7X'), throwsA(isA<TogetherException>().having((e) => e.failure, 'failure', TogetherFailure.rateLimited)));
    });

    test('ICE servers from the site, or STUN when it gives none', () {
      expect(IceServer.listFrom(null).single.urls, ['stun:stun.cloudflare.com:3478']);
      final l = IceServer.listFrom([
        {'urls': ['turn:t:3478'], 'username': 'u', 'credential': 'c'},
        {'urls': 'not a list'},
      ]);
      expect(l.single.toJson(), {'urls': ['turn:t:3478'], 'username': 'u', 'credential': 'c'});
    });
  });

  group('sheet', () {
    Future<void> pump(WidgetTester tester, TogetherSession session, Locale locale, Widget child) => tester.pumpWidget(MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: session.settings),
            ChangeNotifierProvider.value(value: session),
          ],
          child: MaterialApp(
            theme: buildTheme(Paper.light(0), Brightness.light),
            locale: locale,
            supportedLocales: supportedLocales,
            localizationsDelegates: localizationsDelegates,
            home: Scaffold(body: child),
          ),
        ));

    for (final (locale, s) in [(const Locale('en'), S.en), (const Locale('he'), S.he), (const Locale('yi'), S.yi)]) {
      testWidgets('idle, waiting and connected, in ${locale.languageCode}', (tester) async {
        final session = TogetherSession(settings: await settings(), connector: FakeConnector(FakeLink(), FakeLink()));
        await pump(tester, session, locale, TogetherSheet(here: () => daf));
        expect(find.text(s.togetherHost), findsOneWidget);
        expect(find.text(s.togetherPrivacy), findsOneWidget);

        session.stage = TogetherStage.waiting;
        session.code = 'AB3K7X';
        session.notifyListeners();
        await tester.pump();
        expect(find.text('AB3-K7X'), findsOneWidget);
        expect(find.text(s.togetherShareCode), findsOneWidget);

        session.stage = TogetherStage.connected;
        session.partnerName = 'Shimon';
        session.notifyListeners();
        await tester.pump();
        expect(find.text(s.togetherWith('Shimon')), findsOneWidget);
        expect(find.text(s.togetherFollow), findsOneWidget);
        expect(find.text(s.togetherBring), findsOneWidget);
      });
    }

    testWidgets('the top bar chip: the groups icon, with a dot for the state', (tester) async {
      final session = TogetherSession(settings: await settings(), connector: FakeConnector(FakeLink(), FakeLink()));
      await pump(tester, session, const Locale('en'), Row(children: [TogetherTopBarItem(here: () => daf, compact: false)]));
      // Idle: the bar and its menu offer it as an ordinary action.
      expect(find.byIcon(Icons.groups_outlined), findsNothing);

      Color dot() => ((tester.widget<Container>(find.descendant(of: find.byType(PositionedDirectional), matching: find.byType(Container))).decoration! as BoxDecoration).color)!;

      session.stage = TogetherStage.waiting;
      session.code = 'AB3K7X';
      session.notifyListeners();
      await tester.pump();
      expect(find.byIcon(Icons.groups_outlined), findsOneWidget);
      expect(find.text('AB3K7X'), findsOneWidget);
      expect(dot(), TogetherTopBarItem.stateColor(session));
      final waiting = dot();

      session.stage = TogetherStage.connected;
      session.partnerName = 'Shimon';
      session.notifyListeners();
      await tester.pump();
      expect(find.byIcon(Icons.groups_outlined), findsOneWidget);
      expect(find.text('Shimon'), findsOneWidget);
      expect(dot(), isNot(waiting));
    });

    testWidgets('the prompt banner offers the move and takes it', (tester) async {
      final session = TogetherSession(settings: await settings(), connector: FakeConnector(FakeLink(), FakeLink()));
      final moves = <TogetherMove>[];
      session.moves.listen(moves.add);
      session.partnerName = 'Shimon';
      session.prompt = const TogetherMove(later, prompt: true);
      await pump(tester, session, const Locale('en'), const Column(children: [TogetherBanner()]));
      expect(find.text(S.en.togetherMoved('Shimon', 'Berachos 2b:1')), findsOneWidget);
      await tester.tap(find.text(S.en.togetherGo));
      await tester.pumpAndSettle();
      expect(moves.single.position, later);
      expect(find.text(S.en.togetherGo), findsNothing);
    });
  });
}
