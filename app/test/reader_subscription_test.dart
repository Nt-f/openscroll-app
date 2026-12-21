import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:openscroll/core/catalog.dart';
import 'package:openscroll/core/daily_learning.dart';
import 'package:openscroll/core/storage.dart';
import 'package:openscroll/state/library.dart';
import 'package:openscroll/state/ownership.dart';
import 'package:openscroll/state/reader.dart';
import 'package:openscroll/state/session.dart';
import 'package:openscroll/state/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory dir;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('reader_subscription_test');
    Hive.init(dir.path);
  });
  tearDownAll(() => dir.delete(recursive: true));

  testWidgets('a volume whose subscription has ended does not open, and is never fetched', (tester) async {
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = Settings(prefs);
      final session = Session(prefs: prefs, settings: settings, store: await ContentStore.open(null), catalog: Catalog(const []), learning: await LearningTable.load());
      var now = DateTime.utc(2026, 11, 22);
      final ownership = Ownership(prefs, clock: () => now)
        ..applyCheck({
          'rentals': [
            {'sku': 'TBR1', 'expires': '2026-12-20 00:00:00'},
          ],
          'server_time': '2026-11-22 00:00:00',
        });
      // Past the date, and checked since without a renewal.
      now = DateTime.utc(2026, 12, 21);
      ownership.applyCheck({'rentals': [{'sku': 'TBR1', 'expires': '2026-12-20 00:00:00'}], 'server_time': '2026-12-21 00:00:00'});
      final reader = ReaderController(session: session, settings: settings, library: LibraryState(prefs), sku: 'TBR1', ownership: ownership);
      await Future<void>.delayed(Duration.zero);
      expect(reader.subscriptionEnded, DateTime.utc(2026, 12, 20));
      expect(reader.ready, isFalse);
      expect(reader.notInLibrary, isFalse, reason: 'not a refusal: the account may renew');
      reader.dispose();
    });
  });
}
