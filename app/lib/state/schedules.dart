import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/schedules.dart';

/// The reader's own learning schedules, kept on the device.
class ScheduleStore extends ChangeNotifier {
  ScheduleStore(this._prefs) {
    _load();
  }

  final SharedPreferences _prefs;
  static const _key = 'openscroll.schedules';
  static const _version = 1;

  final List<LearningSchedule> schedules = [];

  void _load() {
    try {
      final raw = _prefs.getString(_key);
      if (raw == null) return;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      if ((j['v'] as num?)?.toInt() != _version) return;
      for (final s in (j['schedules'] as List? ?? const [])) {
        try {
          schedules.add(LearningSchedule.fromJson(s as Map<String, dynamic>));
        } catch (_) {}
      }
    } catch (_) {}
  }

  void _save() {
    _prefs.setString(_key, jsonEncode({'v': _version, 'schedules': [for (final s in schedules) s.toJson()]}));
    notifyListeners();
  }

  LearningSchedule? byId(String id) {
    for (final s in schedules) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// Active schedules, for the Today page.
  List<LearningSchedule> get active => schedules.where((s) => !s.paused).toList();

  static String newId() => '${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}${math.Random().nextInt(1 << 20).toRadixString(36)}';

  void save(LearningSchedule schedule) {
    final i = schedules.indexWhere((s) => s.id == schedule.id);
    if (i < 0) {
      schedules.add(schedule);
    } else {
      schedules[i] = schedule;
    }
    _save();
  }

  void delete(String id) {
    schedules.removeWhere((s) => s.id == id);
    _save();
  }

  void setPaused(String id, bool paused) {
    final s = byId(id);
    if (s == null) return;
    s.paused = paused;
    _save();
  }
}
