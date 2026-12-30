import 'dart:async';

import '../../data/admin_repository.dart';
import '../../domain/alert_schedule.dart' show parseAlertScheduleBoundary;
import '../../domain/cairo_time.dart';
import '../../domain/features.dart';
import '../../domain/models.dart';
import '../../domain/season_preset.dart' show PresetOption, SeasonPreset;

/// Inputs for computing the earliest future UTC schedule boundary in an admin list.
class AdminScheduleBoundaryInput {
  final String collectionName;
  final Iterable<AdminDoc> docs;
  final DateTime nowUtc;
  final Iterable<AdminDoc> entries;
  final Iterable<AdminDoc> sectionPages;
  final FeatureSettings? features;

  const AdminScheduleBoundaryInput({
    required this.collectionName,
    required this.docs,
    required this.nowUtc,
    this.entries = const [],
    this.sectionPages = const [],
    this.features,
  });
}

class _BoundaryFields {
  final bool start;
  final bool end;
  final bool announce;
  final bool validity;

  const _BoundaryFields({
    this.start = false,
    this.end = false,
    this.announce = false,
    this.validity = false,
  });
}

const _scheduleBoundaryFields = <String, _BoundaryFields>{
  'pages': _BoundaryFields(start: true, end: true),
  'entries': _BoundaryFields(start: true, end: true),
  'seasons': _BoundaryFields(start: true, end: true, announce: true),
  'alerts': _BoundaryFields(start: true, end: true),
  'liturgies': _BoundaryFields(validity: true),
  'meetings': _BoundaryFields(validity: true),
};

bool _isRegularLiturgy(Map<String, dynamic> data) =>
    parseDate(data['date']) == null && '${data['seasonKey'] ?? ''}'.trim().isEmpty;

class _NearestFutureBoundary {
  _NearestFutureBoundary(this.collectionName, this.nowUtc);

  final String collectionName;
  final DateTime nowUtc;
  DateTime? nearest;

  void _recordIfNearest(DateTime utc) {
    if (nearest == null || utc.isBefore(nearest!)) nearest = utc;
  }

  void addAfter(DateTime? dt) {
    if (dt == null) return;
    final utc = dt.toUtc();
    if (utc.isAfter(nowUtc)) _recordIfNearest(utc);
  }

  void addAtOrAfter(DateTime? dt) {
    if (dt == null) return;
    final utc = dt.toUtc();
    if (!utc.isBefore(nowUtc)) _recordIfNearest(utc);
  }

  void addRawAfter(Object? raw) => addAfter(parseDate(raw));

  void addRawAtOrAfter(Object? raw) => addAtOrAfter(parseDate(raw));

  void addCalendarDay(Object? raw, {int dayOffset = 0}) {
    final dt = parseDate(raw);
    if (dt == null) return;
    final cal = CairoTime.calendarDate(dt);
    addAfter(CairoTime.at(cal.year, cal.month, cal.day + dayOffset));
  }

  bool _hasValiditySchedule(Map<String, dynamic> data) {
    if (collectionName == 'liturgies') return _isRegularLiturgy(data);
    if (collectionName == 'meetings') return data['weekday'] != null;
    return false;
  }

  void addValidityDates(Map<String, dynamic> data) {
    if (!_hasValiditySchedule(data)) return;
    addCalendarDay(data['validFrom']);
    addCalendarDay(data['validUntil'], dayOffset: 1);
  }

  void addAlertDoc(Map<String, dynamic> data, _BoundaryFields fields) {
    if (fields.start) {
      addAfter(parseAlertScheduleBoundary(data['startsAt']).instant);
    }
    if (fields.end) {
      addAtOrAfter(parseAlertScheduleBoundary(data['endsAt'], endOfDay: true).instant);
    }
  }

  void addDoc(AdminDoc doc, _BoundaryFields fields) {
    if (collectionName == 'alerts') {
      addAlertDoc(doc.data, fields);
      return;
    }
    if (fields.start) addRawAfter(doc.data['startsAt']);
    if (fields.announce) addRawAfter(doc.data['announceFrom']);
    if (fields.end) addRawAtOrAfter(doc.data['endsAt']);
    if (fields.validity) addValidityDates(doc.data);
  }

  bool _isPresetRelevant(SeasonPreset preset) {
    if (collectionName == 'seasons') return true;
    if (!preset.has(PresetOption.hideMeetings)) return false;
    return const {'meetings', 'pages', 'categories'}.contains(collectionName);
  }

  void addSeasonPreset(SeasonPreset? preset) {
    if (preset == null || !_isPresetRelevant(preset)) return;
    addAfter(preset.startsAt);
    addAfter(preset.endsAt);
  }
}

/// Computes the earliest future UTC instant among `startsAt`/`endsAt`,
/// `validFrom`/`validUntil` (Cairo midnight boundaries for regular liturgies
/// and weekly meetings), season `announceFrom`, and staged season preset
/// start/end transitions relative to [input.nowUtc], or `null` if none.
DateTime? computeNearestAdminScheduleBoundaryUtc(AdminScheduleBoundaryInput input) {
  final isCategories = input.collectionName == 'categories';
  final fields = isCategories
      ? const _BoundaryFields(start: true, end: true)
      : _scheduleBoundaryFields[input.collectionName];
  final boundary = _NearestFutureBoundary(input.collectionName, input.nowUtc);
  boundary.addSeasonPreset(input.features?.seasonPreset);
  if (fields == null) return boundary.nearest;

  final scan = isCategories ? input.entries.followedBy(input.sectionPages) : input.docs;
  for (final doc in scan) {
    boundary.addDoc(doc, fields);
  }
  return boundary.nearest;
}

const Duration _maxPresetBoundaryDelay = Duration(hours: 24);

/// Returns the earliest future UTC transition instant (`startsAt` or `endsAt`)
/// of [preset] relative to [nowUtc], or `null` when none remains.
DateTime? nextSeasonPresetBoundaryUtc(SeasonPreset? preset, DateTime nowUtc) {
  if (preset == null) return null;
  final boundary = _NearestFutureBoundary('', nowUtc);
  boundary.addAfter(preset.startsAt);
  boundary.addAfter(preset.endsAt);
  return boundary.nearest;
}

/// Returns the earliest future UTC transition instant (`startsAt` or `endsAt`)
/// of a custom page relative to [nowUtc], or `null` when none remains.
DateTime? nextPageScheduleBoundaryUtc(Map<String, dynamic> data, DateTime nowUtc) {
  final boundary = _NearestFutureBoundary('pages', nowUtc);
  boundary.addRawAfter(data['startsAt']);
  boundary.addRawAtOrAfter(data['endsAt']);
  return boundary.nearest;
}

/// Schedules a one-shot [Timer] for the next [SeasonPreset] or page schedule
/// transition so editors refresh presentation automatically without mutating
/// form state or marking the form dirty.
class SeasonPresetBoundaryTimer {
  SeasonPresetBoundaryTimer({required this.onBoundary});

  final void Function() onBoundary;
  Timer? _timer;
  DateTime? _targetUtc;
  bool _capped = false;

  bool _isAlreadyScheduled(DateTime nextUtc, bool isCapped) {
    if (_timer == null) return false;
    if (_targetUtc != nextUtc) return false;
    return _capped == isCapped;
  }

  void sync(SeasonPreset? preset, DateTime nowUtc) =>
      syncTarget(nextSeasonPresetBoundaryUtc(preset, nowUtc), nowUtc);

  void syncTarget(DateTime? nextUtc, DateTime nowUtc) {
    if (nextUtc == null) {
      cancel();
      return;
    }
    final rawDelay = nextUtc.difference(nowUtc) + const Duration(seconds: 1);
    final clampedDelay =
        rawDelay < const Duration(seconds: 1) ? const Duration(seconds: 1) : rawDelay;
    final isCapped = clampedDelay > _maxPresetBoundaryDelay;
    final delay = isCapped ? _maxPresetBoundaryDelay : clampedDelay;
    if (_isAlreadyScheduled(nextUtc, isCapped)) return;
    cancel();
    _targetUtc = nextUtc;
    _capped = isCapped;
    _timer = Timer(delay, () {
      _timer = null;
      _targetUtc = null;
      _capped = false;
      onBoundary();
    });
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _targetUtc = null;
    _capped = false;
  }
}
