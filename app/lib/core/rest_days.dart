import 'schedules.dart' show dateOnly;

/// Shabbos and Yom Tov, for what should keep quiet on them (reminders).
///
/// The app has no holiday calendar, but it has the Hebrew date of every day
/// (LearningTable.hebrewDate, hebcal's own rendering), and Yom Tov falls on
/// fixed Hebrew dates. So the days are read from there rather than from a
/// second calendar that could disagree with the luach on the Today page.
///
/// The diaspora's days, second days included: a reminder held back on a day
/// that is Isru Chag in Israel costs nothing, one sent on Yom Tov sheni in
/// chutz la'aretz would be wrong. Outside the table's range (before 2025,
/// after 2045) the Hebrew date is unknown and only Shabbos is kept.

/// Days of Yom Tov in the diaspora, by hebcal's month name.
const _yomTov = <String, Set<int>>{
  // Rosh Hashanah, Yom Kippur, Sukkos (two days), Shemini Atzeres and
  // Simchas Torah.
  'Tishrei': {1, 2, 10, 15, 16, 22, 23},
  // Pesach: the first two days and the last two.
  'Nisan': {15, 16, 21, 22},
  // Shavuos.
  'Sivan': {6, 7},
};

/// Whether a day, given as hebcal renders it ("15th of Nisan, 5787"), is
/// Yom Tov. False for anything it cannot read.
bool isYomTov(String hebrewDate) {
  final m = RegExp(r'^(\d+)\D* of (.+), \d+$').firstMatch(hebrewDate.trim());
  if (m == null) return false;
  return _yomTov[m[2]]?.contains(int.parse(m[1]!)) ?? false;
}

/// Whether [day] is Shabbos or Yom Tov. [hebrewDate] names a civil day's
/// Hebrew date, '' where it is not known.
bool isRestDay(DateTime day, String Function(DateTime day) hebrewDate) {
  final d = dateOnly(day);
  return d.weekday == DateTime.saturday || isYomTov(hebrewDate(d));
}

/// Whether the day after [day] is Shabbos or Yom Tov, so [day]'s evening is
/// already that day's.
bool isErevRestDay(DateTime day, String Function(DateTime day) hebrewDate) =>
    isRestDay(DateTime(day.year, day.month, day.day + 1), hebrewDate);
