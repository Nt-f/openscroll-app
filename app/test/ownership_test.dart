import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/state/ownership.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late SharedPreferences prefs;
  late DateTime now;
  Ownership make() => Ownership(prefs, clock: () => now);

  // The server's clock runs five hours behind this device's (it keeps US
  // Eastern time): only the distance between its dates may count.
  final serverNow = DateTime.utc(2026, 11, 22, 10);
  Map<String, dynamic> reply({String expires = '2026-12-20 10:00:00', List<String> skus = const ['TBR1'], String serverTime = '2026-11-22 10:00:00'}) => {
        'active_subscriptions': ['APPALL'],
        'rentals': [for (final s in skus) {'sku': s, 'expires': expires}],
        'server_time': serverTime,
      };

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = serverNow.add(const Duration(hours: 5));
  });

  test('a book bought outright is the reader\'s for good; a subscription book until its date', () {
    final o = make()..applyCheck(reply());
    expect(o.of('BOUGHT').holding, Holding.owned);
    expect(o.of('TBR1').holding, Holding.active);
    // Its date, 28 days on from the check on this device's clock.
    expect(o.of('TBR1').until, now.add(const Duration(days: 28)));
    expect(o.subscriptions, ['APPALL']);
    now = now.add(const Duration(days: 365 * 5));
    expect(o.of('BOUGHT').readable, isTrue);
  });

  test('online after the date and not renewed: closed at once', () {
    final o = make()..applyCheck(reply());
    now = now.add(const Duration(days: 29));
    // Before a check it is in grace (not known to have lapsed)…
    expect(o.of('TBR1').holding, Holding.grace);
    // …and a check that shows the same date says it did not renew.
    o.applyCheck(reply(serverTime: '2026-12-21 10:00:00'));
    expect(o.of('TBR1').holding, Holding.ended);
    expect(o.of('TBR1').readable, isFalse);
    expect(o.showGraceBanner, isFalse);
  });

  test('renewed: the new date carries on', () {
    final o = make()..applyCheck(reply());
    now = now.add(const Duration(days: 29));
    o.applyCheck(reply(expires: '2027-01-20 10:00:00', serverTime: '2026-12-21 10:00:00'));
    expect(o.of('TBR1').holding, Holding.active);
  });

  test('offline since the date: a week\'s grace with a banner that can be dismissed, then closed', () {
    final o = make()..applyCheck(reply());
    now = now.add(const Duration(days: 28, hours: 1));
    expect(o.of('TBR1').holding, Holding.grace);
    expect(o.of('TBR1').readable, isTrue);
    expect(o.showGraceBanner, isTrue);
    o.dismissGraceBanner();
    expect(o.showGraceBanner, isFalse);
    expect(make().showGraceBanner, isFalse, reason: 'dismissed for this period, across a restart');
    now = now.add(const Duration(days: 7));
    expect(o.of('TBR1').holding, Holding.ended);
  });

  test('a subscription volume no longer listed has lapsed; it is not taken for a purchase', () {
    final o = make()..applyCheck(reply(skus: ['TBR1', 'TBR2']));
    now = now.add(const Duration(days: 3));
    o.applyCheck(reply(skus: ['TBR1'], serverTime: '2026-11-25 10:00:00'));
    expect(o.of('TBR2').holding, Holding.ended);
    expect(o.of('TBR1').holding, Holding.active);
  });

  test('another account starts from nothing; what was learned survives a restart', () {
    final o = make()..applyCheck(reply());
    expect(make().of('TBR1').holding, Holding.active);
    o.forget();
    expect(o.of('TBR1').holding, Holding.owned);
    expect(o.lastCheck, isNull);
  });

  group('the whole library, bought once', () {
    Map<String, dynamic> none() => {'active_subscriptions': <String>[], 'rentals': <Object>[], 'server_time': '2026-11-22 10:00:00'};

    test('is asked about only when nothing is held by subscription, and stands across a restart', () {
      final o = make();
      expect(o.wholeDue, isFalse, reason: 'nothing checked yet');
      o.applyCheck(reply());
      expect(o.wholeDue, isFalse, reason: 'a subscription opens every book too');
      o
        ..forget()
        ..applyCheck(none());
      expect(o.wholeDue, isTrue);
      expect(o.ownsLibrary, isFalse, reason: 'no subscription is not every book');
      o.noteWhole();
      expect(o.ownsLibrary, isTrue);
      expect(o.wholeDue, isFalse);
      expect(make().ownsLibrary, isTrue);
      now = now.add(const Duration(days: 31));
      expect(o.wholeDue, isTrue);
    });

    test('one refusal says no, and is what is asked about first next time', () {
      final o = make()
        ..applyCheck(none())
        ..noteWhole(refused: 'TBR1');
      expect(o.ownsLibrary, isFalse);
      expect(make().lastRefused, 'TBR1');
      expect(o.wholeDue, isTrue, reason: 'it may be bought since');
    });

    test('bought after a subscription lapsed: the lapse closes nothing', () {
      final o = make()..applyCheck(reply());
      now = now.add(const Duration(days: 40));
      o.applyCheck(none());
      expect(o.of('TBR1').holding, Holding.ended);
      expect(o.wholeDue, isTrue);
      o.noteWhole();
      expect(o.of('TBR1').holding, Holding.owned);
    });

    test('a subscription taken, or another account, ends it', () {
      final o = make()
        ..applyCheck(none())
        ..noteWhole()
        ..applyCheck(reply());
      expect(o.ownsLibrary, isFalse);
      o
        ..applyCheck(none())
        ..noteWhole()
        ..forget();
      expect(o.ownsLibrary, isFalse);
    });
  });
}
