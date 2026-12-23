import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/app_links.dart';
import 'package:openscroll/core/passage.dart';
import 'package:openscroll/core/widget_payload.dart';
import 'package:openscroll/state/library.dart';

String? _route(String link) => switch (parseAppLink(link)) { PageLink(:final route) => route, _ => null };

void main() {
  test('a place is the same place on the device and on the web', () {
    const place = Place(sku: 'TBE1', file: 'tal-bav-eng-berachos-002a.xml', anchor: 'tal-bav-eng-berachos-002a-ph-3', cat: 'talmud-bavli');
    expect(_route(deviceLink(place.route)), place.route);
    expect(_route(passageLink(Uri.parse(webHome), place)!), place.route);
  });

  test('pages by name', () {
    expect(_route('openscroll://today'), '/');
    expect(_route('https://openscroll.ink/app/'), '/');
    expect(_route('https://openscroll.ink/app/#/stats'), '/stats');
    expect(_route('openscroll://library/talmud-bavli/berachos'), '/library/talmud-bavli/berachos');
    expect(_route('openscroll://search?q=bava%20kama'), '/library?q=bava+kama');
    expect(_route('openscroll://search'), '/library');
    expect(parseAppLink('openscroll://continue'), isA<ContinueLink>());
  });

  test('every kind of link works as a full URL', () {
    expect(_route('https://openscroll.ink/app/#/today'), '/');
    expect(_route('https://openscroll.ink/app/#/search?q=yoma'), '/library?q=yoma');
    expect(parseAppLink('https://openscroll.ink/app/#/continue'), isA<ContinueLink>());
    expect((parseAppLink('https://openscroll.ink/app/#/daf/berachos/2a')! as DafLink).file, 'tal-bav-vil-berachos-002a.xml');
    for (final base in ['https://openscroll.ink/app/#/', 'openscroll://']) {
      final learn = parseAppLink('${base}learn?cal=dafyomi&day=2026-12-23')! as LearnLink;
      expect((learn.calendar, learn.day), ('dafyomi', DateTime(2026, 12, 23)), reason: base);
      expect(parseAppLink('${base}learn'), isNull);
    }
  });

  test('a daf, however it is said', () {
    for (final link in ['openscroll://daf?tractate=Bava%20Kamma&daf=27b', 'openscroll://daf/bava-kamma/027b', 'openscroll://daf/bava_kamma/27%D7%91']) {
      expect((parseAppLink(link)! as DafLink).file, 'tal-bav-vil-bava_kamma-027b.xml', reason: link);
    }
    expect((parseAppLink('openscroll://daf/yoma/9')! as DafLink).file, 'tal-bav-vil-yoma-009a.xml');
    for (final bad in ['openscroll://daf/yoma', 'openscroll://daf/yoma/1a', 'openscroll://daf/../2a', 'openscroll://daf/nowhere/2a', 'openscroll://daf/yoma/999a']) {
      expect(parseAppLink(bad), isNull, reason: bad);
    }
  });

  test('nothing but the pages here, and nothing smuggled in with them', () {
    for (final bad in [
      'https://example.com/app/#/read/TBE1', 'https://openscroll.ink.example.com/app/#/read/TBE1', 'http://openscroll.ink/app/#/stats', //
      'https://openscroll.ink/privacy.html', 'https://openscroll.ink:8443/app/#/stats', 'artscroll://artscroll/page/x',
      'openscroll://read', 'openscroll://read/..%2F..%2Fx', 'openscroll://read/TBE1?file=..%2Fsecret', 'openscroll://learnmore',
      'https://openscroll.ink/app/#https://example.com/', 'openscroll://library/a/b/c', 'openscroll://settings/reset', 'openscroll://read/%zz', '', 'x',
    ]) {
      expect(parseAppLink(bad), isNull, reason: bad);
    }
    // A link shows a page; it does not mark a day learned.
    expect(_route('openscroll://read/TBE1?file=a.xml&learn=dafyomi&until=a.xml&label=x&at=%3Cscript%3E'), '/read/TBE1?file=a.xml');
  });

  test('ticks made on a widget: in order, each once, a garbled one passed over', () {
    const json = '[{"id":5,"cal":"dafyomi","day":"2026-12-22","done":false},{"id":3,"cal":"dafyomi","day":"2026-12-22","done":true},{"id":4},"x",{"id":2,"cal":"old","day":"2026-12-21","done":true}]';
    expect([for (final t in WidgetTick.parse(json, taken: 2)) (t.id, t.calendar, t.day, t.done)], [
      (3, 'dafyomi', DateTime(2026, 12, 22), true),
      (5, 'dafyomi', DateTime(2026, 12, 22), false),
    ]);
    expect(WidgetTick.parse('nonsense'), isEmpty);
    expect(WidgetTick.parse(null), isEmpty);
  });
}
