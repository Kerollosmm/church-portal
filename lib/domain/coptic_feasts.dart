// Computed feast list (ADR-039): the offline fallback of the "top event of
// the day" when the Katameros commemoration is unavailable (offline, API
// down, admin switched it off). Pure Dart.
//
// Only well-established feasts are listed: the fixed ones by their Coptic
// date (the Nativity on 29 Kiahk, plus 28 Kiahk in years after a Coptic leap
// year) and the movable ones from the Coptic Easter computus already
// used by the Holy Week theme (orthodoxEaster in occasion_theme.dart).
// Dates were checked against api.katameros.app (docs/CONTENT_SOURCES.md).

import 'coptic_calendar.dart';
import 'occasion_theme.dart' show orthodoxEaster;
import 'season_keys.dart';

/// Higher ranks win when several feasts fall on one day.
enum FeastRank { commemoration, minor, fast, major }

class CopticFeast {
  final String ar, en;
  final FeastRank rank;
  const CopticFeast(this.ar, this.en, this.rank);

  @override
  bool operator ==(Object other) => other is CopticFeast && other.ar == ar && other.en == en && other.rank == rank;

  @override
  int get hashCode => Object.hash(ar, en, rank);

  @override
  String toString() => 'CopticFeast($en)';
}

/// An ongoing Coptic Orthodox fast active on a calendar day.
class CopticFast {
  final String ar, en;

  /// True for the recurring Wednesday/Friday weekly fast (as opposed to a
  /// multi-day fasting season or Paramoun).
  final bool isWeekly;
  const CopticFast(this.ar, this.en, {this.isWeekly = false});

  @override
  bool operator ==(Object other) => other is CopticFast && other.ar == ar && other.en == en;

  @override
  int get hashCode => Object.hash(ar, en);

  @override
  String toString() => 'CopticFast($en)';
}

const _greatLentFast = CopticFast('الصوم الكبير وأسبوع الآلام', 'Great Lent and Holy Week');
const _jonahFast = CopticFast('صوم يونان (نينوى)', 'Fast of Nineveh (Jonah)');
const _apostlesFast = CopticFast('صوم الرسل', 'Apostles\' Fast');
const _nativityParamounFast = CopticFast('برمون عيد الميلاد المجيد', 'Nativity Paramoun');
const _epiphanyParamounFast = CopticFast('برمون عيد الغطاس المجيد', 'Epiphany Paramoun');
const _nativityFast = CopticFast('صوم الميلاد المجيد', 'Nativity Fast');
const _virginMaryFast = CopticFast('صوم السيدة العذراء', 'Fast of the Virgin Mary');
const _weeklyFast = CopticFast('صوم الأربعاء والجمعة', 'Wednesday/Friday weekly fast', isWeekly: true);

const _gloriousCross = CopticFeast('عيد الصليب المجيد', 'Feast of the Glorious Cross', FeastRank.major);
const _nativityParamounFeast = CopticFeast('برمون عيد الميلاد المجيد', 'Nativity Paramoun', FeastRank.fast);
const _epiphanyParamounFeast = CopticFeast('برمون عيد الغطاس المجيد', 'Epiphany Paramoun', FeastRank.fast);

/// Fixed feasts by Coptic (month, day).
const Map<(int, int), CopticFeast> _fixed = {
  (1, 1): CopticFeast('عيد النيروز (رأس السنة القبطية)', 'Feast of El-Nayrouz (Coptic New Year)', FeastRank.major),
  (1, 17): _gloriousCross,
  (1, 18): _gloriousCross,
  (1, 19): _gloriousCross,
  (3, 16): CopticFeast('بدء صوم الميلاد', 'Beginning of the Nativity Fast', FeastRank.fast),
  (5, 6): CopticFeast('عيد الختان', 'Feast of the Circumcision', FeastRank.minor),
  (5, 11): CopticFeast('عيد الغطاس المجيد (الظهور الإلهي)', 'Feast of the Theophany (Epiphany)', FeastRank.major),
  (5, 13): CopticFeast('عيد عرس قانا الجليل', 'Feast of the Wedding at Cana', FeastRank.minor),
  (6, 8): CopticFeast('عيد دخول السيد المسيح الهيكل', 'Feast of the Presentation in the Temple', FeastRank.minor),
  (7, 10): CopticFeast('تذكار الصليب المجيد', 'Commemoration of the Glorious Cross', FeastRank.minor),
  (7, 29): CopticFeast('عيد البشارة المجيد', 'Feast of the Annunciation', FeastRank.major),
  (9, 24): CopticFeast('عيد دخول السيد المسيح أرض مصر', 'Entry of the Lord into Egypt', FeastRank.minor),
  (11, 5): CopticFeast('عيد الرسولين بطرس وبولس', 'Feast of the Apostles Peter and Paul', FeastRank.minor),
  (12, 1): CopticFeast('بدء صوم السيدة العذراء', 'Beginning of the Fast of the Virgin Mary', FeastRank.fast),
  (12, 13): CopticFeast('عيد التجلي المجيد', 'Feast of the Transfiguration', FeastRank.minor),
  (12, 16): CopticFeast('عيد صعود جسد السيدة العذراء', 'Assumption of the Body of the Virgin Mary', FeastRank.major),
};

const _nativity = CopticFeast('عيد الميلاد المجيد', 'Feast of the Nativity (Christmas)', FeastRank.major);
const _monthly29 = CopticFeast('تذكار البشارة والميلاد والقيامة', 'Commemoration of the Annunciation, Nativity and Resurrection',
    FeastRank.commemoration);

/// Movable days by their offset from Coptic Easter Sunday.
const Map<int, CopticFeast> _movable = {
  -69: CopticFeast('بدء صوم يونان (نينوى)', 'Beginning of the Fast of Nineveh (Jonah)', FeastRank.fast),
  -66: CopticFeast('فصح يونان', 'Jonah\'s Passover', FeastRank.minor),
  -55: CopticFeast('بدء الصوم الكبير', 'Beginning of Great Lent', FeastRank.fast),
  -8: CopticFeast('سبت لعازر', 'Lazarus Saturday', FeastRank.minor),
  -7: CopticFeast('أحد الشعانين', 'Palm Sunday', FeastRank.major),
  -6: CopticFeast('اثنين البصخة', 'Holy Monday', FeastRank.fast),
  -5: CopticFeast('ثلاثاء البصخة', 'Holy Tuesday', FeastRank.fast),
  -4: CopticFeast('أربعاء البصخة', 'Holy Wednesday', FeastRank.fast),
  -3: CopticFeast('خميس العهد', 'Covenant Thursday', FeastRank.major),
  -2: CopticFeast('الجمعة العظيمة', 'Good Friday', FeastRank.major),
  -1: CopticFeast('سبت النور', 'Joyous Saturday', FeastRank.major),
  0: CopticFeast('عيد القيامة المجيد', 'Feast of the Resurrection (Easter)', FeastRank.major),
  7: CopticFeast('أحد توما', 'Thomas Sunday', FeastRank.minor),
  39: CopticFeast('عيد الصعود المجيد', 'Feast of the Ascension', FeastRank.major),
  49: CopticFeast('عيد العنصرة (حلول الروح القدس)', 'Feast of Pentecost', FeastRank.major),
  50: CopticFeast('بدء صوم الرسل', 'Beginning of the Apostles\' Fast', FeastRank.fast),
};

final Map<(int, int, int), List<CopticFeast>> _feastCache = {};

/// Number of Paramoun fasting days preceding Nativity or Epiphany:
/// 3 days when the feast falls on Monday, 2 on Sunday, 1 on Tuesday–Saturday.
int _paramounDays(int feastWeekday) => switch (feastWeekday) {
      DateTime.monday => 3,
      DateTime.sunday => 2,
      _ => 1,
    };

/// First Kiahk day of Nativity: 28 Kiahk after a Coptic leap year (when 6 days
/// of Nasie shift 28 Kiahk to 7 January and 29 Kiahk to 8 January), else 29 Kiahk.
int _nativityStartKiahkDay(int copticYear) => CopticDate.isLeapYear(copticYear - 1) ? 28 : 29;

/// Nativity falls on 29 Kiahk, and also on 28 Kiahk in years following a Coptic
/// leap year (keeping the feast on 7–8 January in 1900–2099).
bool _isNativity(CopticDate c) => c.month == 4 && (c.day == 29 || c.day == _nativityStartKiahkDay(c.year));

bool _isNativityParamoun(CopticDate c) {
  if (c.month != 4) return false;
  final feastDay = _nativityStartKiahkDay(c.year);
  if (c.day >= feastDay || c.day < feastDay - 3) return false;
  final startDay = feastDay - _paramounDays(CopticDate(c.year, 4, feastDay).toGregorian().weekday);
  return c.day >= startDay;
}

bool _isEpiphanyParamoun(CopticDate c) {
  if (c.month != 5 || c.day < 8 || c.day > 10) return false;
  final startDay = 11 - _paramounDays(CopticDate(c.year, 5, 11).toGregorian().weekday);
  return c.day >= startDay;
}

bool _isHolyWeekToEaster(int easterOffset) => easterOffset >= -8 && easterOffset <= 0;

bool _is29thCommemoration(CopticDate c) =>
    c.day == 29 && c.month != 4 && c.month != 5 && c.month != 6;

List<CopticFeast> _computeCopticFeasts(DateTime d) {
  final c = CopticDate.fromGregorian(d);
  final easterOffset = d.difference(orthodoxEaster(d.year)).inDays;
  final suppressAnnunciation = _isHolyWeekToEaster(easterOffset);
  final out = <CopticFeast>[];
  final movable = _movable[easterOffset];
  if (movable != null) out.add(movable);
  if (_isNativity(c)) out.add(_nativity);
  if (_isNativityParamoun(c)) out.add(_nativityParamounFeast);
  if (_isEpiphanyParamoun(c)) out.add(_epiphanyParamounFeast);
  final fixed = (c.month == 7 && c.day == 29 && suppressAnnunciation) ? null : _fixed[(c.month, c.day)];
  if (fixed != null) out.add(fixed);
  // The 29th of each month, except Kiahk (the Nativity), Touba, Amshir, and Holy Week–Easter.
  if (_is29thCommemoration(c) && !suppressAnnunciation && out.isEmpty) out.add(_monthly29);
  out.sort((a, b) => b.rank.index.compareTo(a.rank.index));
  return List<CopticFeast>.unmodifiable(out);
}

/// Feasts on the Gregorian calendar date [date] (y/m/d only), highest rank
/// first. Memoised per calendar day.
List<CopticFeast> copticFeastsOn(DateTime date) {
  final key = (date.year, date.month, date.day);
  final cached = _feastCache[key];
  if (cached != null) return cached;
  final result = _computeCopticFeasts(DateTime.utc(date.year, date.month, date.day));
  if (_feastCache.length >= 64) _feastCache.clear();
  _feastCache[key] = result;
  return result;
}

bool _isApostlesFast(int easterOffset, CopticDate c) =>
    easterOffset >= 50 && (c.month == 9 || c.month == 10 || (c.month == 11 && c.day <= 4));

bool _isNativityFast(CopticDate c) =>
    (c.month == 3 && c.day >= 16) || (c.month == 4 && c.day < _nativityStartKiahkDay(c.year));

bool _isWeeklyFastExcluded(CopticDate c, int easterOffset) =>
    (easterOffset >= 0 && easterOffset <= 49) ||
    _isNativity(c) ||
    (c.month == 5 && c.day == 11);

/// Ongoing Coptic Orthodox fast active on the Gregorian calendar date [date]
/// (y/m/d only), or `null` when no multi-day or weekly fast applies.
CopticFast? copticFastOn(DateTime date) {
  final d = DateTime.utc(date.year, date.month, date.day);
  final c = CopticDate.fromGregorian(d);
  final easterOffset = d.difference(orthodoxEaster(d.year)).inDays;
  if (easterOffset >= -55 && easterOffset <= -1) return _greatLentFast;
  if (easterOffset >= -69 && easterOffset <= -67) return _jonahFast;
  if (_isApostlesFast(easterOffset, c)) return _apostlesFast;
  if (_isNativityParamoun(c)) return _nativityParamounFast;
  if (_isNativityFast(c)) return _nativityFast;
  if (_isEpiphanyParamoun(c)) return _epiphanyParamounFast;
  if (c.month == 12 && c.day >= 1 && c.day <= 15) return _virginMaryFast;
  final isWedOrFri = d.weekday == DateTime.wednesday || d.weekday == DateTime.friday;
  if (isWedOrFri && !_isWeeklyFastExcluded(c, easterOffset)) return _weeklyFast;
  return null;
}

bool _isPreKiahkNativityFast(CopticDate c) => c.month == 3 && c.day >= 16;

bool _isKiahkSeason(CopticDate c) => c.month == 4 && c.day < _nativityStartKiahkDay(c.year);

bool _isNativitySeason(CopticDate c) =>
    (c.month == 4 && c.day >= _nativityStartKiahkDay(c.year)) || (c.month == 5 && c.day == 1);

bool _isEpiphanySeason(CopticDate c) =>
    _isEpiphanyParamoun(c) || (c.month == 5 && c.day >= 10 && c.day <= 12);

bool _isNayrouzSeason(CopticDate c) => c.month == 1 && c.day >= 1 && c.day <= 17;

bool _isVirginMarySeason(CopticDate c) => c.month == 12 && c.day <= 16;

/// Pure-Dart liturgical season key for the Gregorian date [date] (y/m/d only),
/// derived deterministically from the Coptic calendar and Orthodox Easter
/// computus without Firestore or network access.
///
/// Returns one of [SeasonKeys.holyWeek], [SeasonKeys.greatLent],
/// [SeasonKeys.jonahFast], [SeasonKeys.pascha], [SeasonKeys.apostles],
/// [SeasonKeys.marian], [SeasonKeys.nayrouz], [SeasonKeys.fast],
/// [SeasonKeys.kiahk], [SeasonKeys.nativity], or [SeasonKeys.epiphany], or
/// `null` during Ordinary Time.
String? localLiturgicalSeasonKey(DateTime date) {
  final d = DateTime.utc(date.year, date.month, date.day);
  final c = CopticDate.fromGregorian(d);
  final easterOffset = d.difference(orthodoxEaster(d.year)).inDays;
  if (easterOffset >= -8 && easterOffset <= -1) return SeasonKeys.holyWeek;
  if (easterOffset >= -55 && easterOffset <= -9) return SeasonKeys.greatLent;
  if (easterOffset >= -69 && easterOffset <= -66) return SeasonKeys.jonahFast;
  if (easterOffset >= 0 && easterOffset <= 49) return SeasonKeys.pascha;
  if (_isApostlesFast(easterOffset, c)) return SeasonKeys.apostles;
  if (_isVirginMarySeason(c)) return SeasonKeys.marian;
  if (_isNayrouzSeason(c)) return SeasonKeys.nayrouz;
  if (_isPreKiahkNativityFast(c)) return SeasonKeys.fast;
  if (_isKiahkSeason(c)) return SeasonKeys.kiahk;
  if (_isNativitySeason(c)) return SeasonKeys.nativity;
  if (_isEpiphanySeason(c)) return SeasonKeys.epiphany;
  return null;
}

/// Ongoing multi-day Coptic Orthodox fast (including Paramoun) active on the
/// Gregorian calendar date [date], excluding the standalone weekly Wed/Fri fast.
CopticFast? copticMultiDayFastOn(DateTime date) {
  final fast = copticFastOn(date);
  return fast == null || fast.isWeekly ? null : fast;
}
