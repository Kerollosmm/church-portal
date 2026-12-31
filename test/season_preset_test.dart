// ADR-042: season preset (apply / restore / auto-revert), season verse sets,
// the assistant's season limit and section-aware topics, the wedding switch,
// the admin «تجهيز الموسم» screen, and the hero v2 video / poster budgets.
import 'dart:io';
import 'dart:typed_data';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/assistant_context.dart';
import 'package:church_portal/domain/assistant_settings.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/domain/season_verses.dart';
import 'package:church_portal/ui/admin/admin_page.dart' show adminDestinations;
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart' show todaySaveWithStagedLiveCleared;
import 'package:church_portal/ui/admin/season_preset_admin.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _start = DateTime.utc(2027, 4, 25, 4); // Palm Sunday eve, Cairo
final _end = DateTime.utc(2027, 5, 1, 22);

Season _holyWeek({bool active = false, bool replaces = false, DateTime? end}) => Season(
  id: 'hw',
  key: 'holy_week',
  nameAr: 'أسبوع الآلام',
  nameEn: 'Holy Week',
  startsAt: _start,
  endsAt: end ?? _end,
  active: active,
  replacesRegular: replaces,
);

/// In-memory admin backend recording batched writes.
class _Backend extends AdminBackend {
  _Backend({this.seasons = const [], this.liturgies = const [], this.features});
  final List<AdminDoc> seasons;
  final List<AdminDoc> liturgies;
  Map<String, dynamic>? features;
  final batches = <Map<String, Map<String, dynamic>>>[];

  @override
  String get actor => 'owner@example.org';
  @override
  Stream<List<AdminDoc>> watch(String collection) => Stream.value(
        collection == 'seasons' ? seasons : (collection == 'liturgies' ? liturgies : const []),
      );
  @override
  Stream<AdminDoc?> watchDoc(String path) => Stream.value(
    path == 'settings/features'
        ? (features != null ? AdminDoc('features', features!) : null)
        : seasons.where((d) => 'seasons/${d.id}' == path).firstOrNull,
  );
  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async => id ?? 'new';
  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {}
  @override
  Future<void> saveDocs(Map<String, Map<String, dynamic>> writes) async => batches.add(writes);
  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {}
  @override
  Future<void> delete(String collection, String id) async {}
  @override
  Future<void> reorder(String collection, List<String> ids, {int base = 0}) async {}
  @override
  Future<void> setAdmin(String uid, {required String email, required String role}) async {}
  @override
  Future<void> removeAdmin(String uid) async {}
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('season preset: apply / restore', () {
    PresetWrites apply(Set<String> options, {String live = '', String pdf = ''}) => planApply(
      r: PresetRequest(options: options, liveUrl: live, attachmentUrl: pdf, attachmentLabelAr: 'كتيب البصخة'),
      season: _holyWeek(),
      sections: {Sections.meetings: true},
      sectionKeys: Sections.all,
      heroMotion: true,
      weddingBookingOff: false,
      liveUrl: 'https://youtube.com/old',
      liveEndsAt: null,
      now: _start.subtract(const Duration(days: 2)),
    );

    test('Holy Week defaults: replace, hide meetings, hero still, no weddings', () {
      expect(PresetRequest.defaultsFor('holy_week'), {
        PresetOption.replaceRegular, PresetOption.hideMeetings, //
        PresetOption.heroMotionOff, PresetOption.weddingOff,
      });
      expect(PresetRequest.defaultsFor('pascha'), {PresetOption.replaceRegular});
      expect(PresetRequest.defaultsFor('revival_moses'), isEmpty);
    });

    test('apply only stages the preset (no live settings/features switch); restore puts the season back', () {
      final w = apply(PresetOption.all.toSet(), live: ' https://youtube.com/live/abc ', pdf: 'https://drive.google.com/file/d/x/view');
      expect(w.seasonId, 'hw');
      expect(w.season, {
        'active': true,
        'replacesRegular': true,
        'attachmentUrl': 'https://drive.google.com/file/d/x/view',
        'attachmentLabelAr': 'كتيب البصخة',
        'attachmentLabelEn': '',
      });
      // ADR-133: nothing is written live before the season starts; only the
      // staged preset travels in settings/features.
      expect(w.features.keys.toSet(), {'seasonPreset'});

      final p = SeasonPreset.fromMap(w.features['seasonPreset'])!;
      expect(p.seasonId, 'hw');
      expect(p.seasonKey, 'holy_week');
      expect(p.endsAt, _end);
      expect(p.isStaged, isTrue);
      expect(p.stagedLiveUrl, 'https://youtube.com/live/abc');
      expect(p.stagedLiveEndsAt, _end);
      // The theme item (ADR-043) needs the season's theme; none was given here,
      // so it is dropped (occasion_subthemes_test covers it).
      expect(p.options, [
        for (final o in PresetOption.all)
          if (o != PresetOption.theme) o,
      ]);
      // Only the season document's own values are kept for restore: the live
      // switches are never touched, so nothing else has to be put back.
      expect(p.previous, {
        PresetPrev.seasonActive: false,
        PresetPrev.replacesRegular: false,
        PresetPrev.attachmentUrl: '',
        PresetPrev.attachmentLabelAr: '',
        PresetPrev.attachmentLabelEn: '',
      });

      final r = planRestore(p, sections: {Sections.meetings: true}, sectionKeys: Sections.all);
      expect(r.features, {'seasonPreset': null});
      expect(r.season, {'active': false, 'replacesRegular': false, 'attachmentUrl': '', 'attachmentLabelAr': '', 'attachmentLabelEn': ''});
    });

    test('only the ticked options are staged and restored', () {
      final w = apply({PresetOption.heroMotionOff});
      expect(w.features.keys.toSet(), {'seasonPreset'});
      expect(w.season, {'active': true});
      final p = SeasonPreset.fromMap(w.features['seasonPreset'])!;
      expect(p.stagedLiveUrl, '');
      expect(p.stagedLiveEndsAt, isNull);
      final r = planRestore(p, sections: const {}, sectionKeys: Sections.all);
      expect(r.features, {'seasonPreset': null});
      expect(r.season, {'active': false});
    });

    test('bad links and a missing season are refused before any write', () {
      final s = _holyWeek();
      expect(presetProblem(const PresetRequest(), null), 'season');
      expect(presetProblem(const PresetRequest(options: {PresetOption.live}, liveUrl: 'youtube'), s), 'liveUrl');
      expect(
        presetProblem(const PresetRequest(options: {PresetOption.pdf}, attachmentUrl: 'http://drive.google.com/x'), s),
        'attachmentUrl',
      );
      expect(presetProblem(const PresetRequest(options: {PresetOption.live}, liveUrl: 'https://youtu.be/x'), s), isNull);
      // The rules' 500-character cap is checked before the dialog (CodeRabbit review).
      final long = 'https://youtu.be/${'x' * 490}';
      expect(presetProblem(PresetRequest(options: const {PresetOption.live}, liveUrl: long), s), 'liveUrl');
      expect(presetProblem(PresetRequest(options: const {PresetOption.pdf}, attachmentUrl: long), s), 'attachmentUrl');
    });

    test('fromMap ignores unknown options / keys and a bad season id', () {
      expect(SeasonPreset.fromMap(null), isNull);
      expect(SeasonPreset.fromMap({'seasonId': 'a/b'}), isNull);
      final p = SeasonPreset.fromMap({
        'seasonId': 'hw',
        'options': ['heroMotionOff', 'nuke'],
        'previous': {'heroMotion': true, 'evil': 1},
      })!;
      expect(p.options, ['heroMotionOff']);
      expect(p.previous, {'heroMotion': true});
      expect(p.isStaged, isFalse, reason: 'a missing staged map = a legacy pre-PR-2 preset');
      expect(p.expiredAt(DateTime.now()), isFalse, reason: 'no end = until restored by hand');
    });
  });

  group('season preset: staged model and date sync (ADR-133)', () {
    final pascha = Season(
      id: 'pas',
      key: 'pascha',
      nameAr: 'البصخة',
      nameEn: 'Pascha',
      startsAt: _start.add(const Duration(days: 60)),
      endsAt: _end.add(const Duration(days: 60)),
    );

    PresetWrites applyFor(Season season) => planApply(
      r: const PresetRequest(options: {PresetOption.hideMeetings}),
      season: season,
      sections: {Sections.meetings: true},
      sectionKeys: Sections.all,
      heroMotion: true,
      weddingBookingOff: false,
      liveUrl: '',
      liveEndsAt: null,
      now: _start,
    );

    test('fromMap reads the staged live target; null or a non-map staged is legacy', () {
      final staged = SeasonPreset.fromMap({
        'seasonId': 'hw',
        'staged': {'liveUrl': 'https://youtu.be/x', 'liveEndsAt': _end},
      })!;
      expect(staged.isStaged, isTrue);
      expect(staged.stagedLiveUrl, 'https://youtu.be/x');
      expect(staged.stagedLiveEndsAt, _end);
      for (final raw in [null, 'nope', 5]) {
        final legacy = SeasonPreset.fromMap({'seasonId': 'hw', 'staged': raw})!;
        expect(legacy.isStaged, isFalse, reason: '$raw');
        expect(legacy.stagedLiveUrl, '');
        expect(legacy.stagedLiveEndsAt, isNull);
      }
    });

    test('toMap keeps a staged map, empty when nothing is staged, and omits it for legacy presets', () {
      final empty = SeasonPreset(seasonId: 'hw', isStaged: true);
      expect(empty.toMap()['staged'], <String, dynamic>{});
      final legacy = SeasonPreset(seasonId: 'hw');
      expect(legacy.toMap().containsKey('staged'), isFalse);
      final live = SeasonPreset(seasonId: 'hw', isStaged: true, stagedLiveUrl: 'https://youtu.be/x', stagedLiveEndsAt: _end);
      expect(live.toMap()['staged'], {'liveUrl': 'https://youtu.be/x', 'liveEndsAt': _end});
      expect(SeasonPreset.fromMap(live.toMap())!.toMap()['staged'], live.toMap()['staged']);
    });

    test('planSyncDates moves startsAt and endsAt together; only a shortened season pulls the staged live end in', () {
      final p = SeasonPreset(
        seasonId: 'hw',
        seasonKey: 'holy_week',
        appliedAt: _start,
        startsAt: _start,
        endsAt: _end,
        options: const [PresetOption.live],
        stagedLiveUrl: 'https://youtu.be/x',
        stagedLiveEndsAt: _end,
        isStaged: true,
      );
      final laterStart = _start.add(const Duration(hours: 2));
      final laterEnd = _end.add(const Duration(days: 2));
      final moved = SeasonPreset.fromMap(planSyncDates(p, startsAt: laterStart, endsAt: laterEnd).features['seasonPreset'])!;
      expect(moved.startsAt, laterStart);
      expect(moved.endsAt, laterEnd);
      expect(moved.stagedLiveEndsAt, _end, reason: 'a later end never keeps a banner for days');

      final shorter = _end.subtract(const Duration(days: 1));
      final pulled = SeasonPreset.fromMap(planSyncDates(p, endsAt: shorter).features['seasonPreset'])!;
      expect(pulled.endsAt, shorter);
      expect(pulled.stagedLiveEndsAt, shorter);

      // A live end changed by hand since the apply is left alone.
      final edited = SeasonPreset.fromMap({
        ...p.toMap(),
        'staged': {'liveUrl': 'https://youtu.be/x', 'liveEndsAt': _start},
      })!;
      final untouched = SeasonPreset.fromMap(planSyncDates(edited, endsAt: shorter).features['seasonPreset'])!;
      expect(untouched.stagedLiveEndsAt, _start);

      final cleared = SeasonPreset.fromMap(planSyncDates(p, startsAt: null, endsAt: null).features['seasonPreset'])!;
      expect(cleared.startsAt, isNull);
      expect(cleared.endsAt, isNull);
    });

    test('planApplyOverExpired restores an expired staged preset of another season', () {
      final old = SeasonPreset(
        seasonId: 'old',
        seasonKey: 'holy_week',
        appliedAt: _start,
        startsAt: _start,
        endsAt: _end,
        options: const [PresetOption.replaceRegular, PresetOption.pdf],
        previous: const {
          PresetPrev.seasonActive: false,
          PresetPrev.replacesRegular: false,
          PresetPrev.attachmentUrl: 'https://drive.google.com/old',
        },
        isStaged: true,
      );
      final applied = applyFor(pascha);
      final w = planApplyOverExpired(applied, old, now: _end.add(const Duration(days: 1)), sections: {Sections.meetings: true});
      expect(w.features['seasonPreset'], applied.features['seasonPreset']);
      expect(w.seasonId, 'pas');
      expect(w.restoredSeasons, {
        'old': {'active': false, 'replacesRegular': false, 'attachmentUrl': 'https://drive.google.com/old'},
      });
      expect(w.docs.keys, containsAll(['settings/features', 'seasons/pas', 'seasons/old']));
    });

    test('planApplyOverExpired restores a legacy expired preset\'s live settings/features fields', () {
      final legacy = SeasonPreset(
        seasonId: 'old',
        seasonKey: 'holy_week',
        appliedAt: _start,
        endsAt: _end,
        options: const [PresetOption.heroMotionOff, PresetOption.weddingOff, PresetOption.live],
        previous: const {
          PresetPrev.seasonActive: false,
          PresetPrev.heroMotion: true,
          PresetPrev.weddingBookingOff: false,
          PresetPrev.liveUrl: 'https://youtu.be/old',
          PresetPrev.liveEndsAt: null,
        },
      );
      final w = planApplyOverExpired(applyFor(pascha), legacy, now: _end.add(const Duration(days: 1)), sections: {Sections.meetings: true});
      expect(w.features['heroMotion'], isTrue);
      expect(w.features['weddingBookingOff'], isFalse);
      expect(w.features['liveUrl'], 'https://youtu.be/old');
      expect(w.features.containsKey('liveEndsAt'), isTrue);
      expect(w.features['liveEndsAt'], isNull);
      expect(w.features['seasonPreset'], isNotNull);
      expect(w.restoredSeasons, {
        'old': {'active': false},
      });
    });

    test('planClearStagedLive clears only the edited staged field (Night-2)', () {
      final p = SeasonPreset(
        seasonId: 'hw',
        seasonKey: 'holy_week',
        appliedAt: _start,
        startsAt: _start,
        endsAt: _end,
        options: const [PresetOption.live],
        isStaged: true,
        stagedLiveUrl: 'https://youtu.be/staged',
        stagedLiveEndsAt: _end,
      );
      final urlCleared = SeasonPreset.fromMap(
        planClearStagedLive(p, clearLiveUrl: true, clearLiveEndsAt: false)!.features['seasonPreset'],
      )!;
      expect(urlCleared.stagedLiveUrl, '');
      expect(urlCleared.stagedLiveEndsAt, _end);
      expect(urlCleared.isStaged, isTrue);
      final endCleared = SeasonPreset.fromMap(
        planClearStagedLive(p, clearLiveUrl: false, clearLiveEndsAt: true)!.features['seasonPreset'],
      )!;
      expect(endCleared.stagedLiveUrl, 'https://youtu.be/staged');
      expect(endCleared.stagedLiveEndsAt, isNull);
      final both = SeasonPreset.fromMap(planClearStagedLive(p, clearLiveUrl: true, clearLiveEndsAt: true)!.features['seasonPreset'])!;
      expect(both.toMap()['staged'], <String, dynamic>{});
      // Legacy presets and already-empty staged fields have nothing to clear.
      expect(planClearStagedLive(SeasonPreset(seasonId: 'hw'), clearLiveUrl: true, clearLiveEndsAt: true), isNull);
      expect(planClearStagedLive(both, clearLiveUrl: true, clearLiveEndsAt: true), isNull);
    });

    test('today save clearing: editing liveUrl drops staged url, untouched values keep it', () {
      final stored = <String, dynamic>{
        'liveUrl': 'https://youtube.com/old',
        'liveEndsAt': _end,
        'seasonPreset': {
          'seasonId': 'hw',
          'seasonKey': 'holy_week',
          'appliedAt': _start,
          'startsAt': _start,
          'endsAt': _end,
          'options': ['live'],
          'previous': {'seasonActive': false},
          'staged': {'liveUrl': 'https://youtu.be/staged', 'liveEndsAt': _end},
        },
      };
      final urlEdited = todaySaveWithStagedLiveCleared({'liveUrl': 'https://youtube.com/new'}, stored);
      expect(((urlEdited['seasonPreset'] as Map)['staged'] as Map), {'liveEndsAt': _end});
      final later = _end.add(const Duration(days: 1));
      final endEdited = todaySaveWithStagedLiveCleared({'liveEndsAt': later}, stored);
      expect(((endEdited['seasonPreset'] as Map)['staged'] as Map), {'liveUrl': 'https://youtu.be/staged'});
      // Unchanged values and unrelated Today edits keep the staged preset as-is.
      expect(todaySaveWithStagedLiveCleared({'liveUrl': 'https://youtube.com/old'}, stored).containsKey('seasonPreset'), isFalse);
      expect(todaySaveWithStagedLiveCleared({'topEvent': false}, stored).containsKey('seasonPreset'), isFalse);
    });

    test('planApplyOverExpired never replaces a running preset or the same season', () {
      final applied = applyFor(pascha);
      final running = SeasonPreset(seasonId: 'old', seasonKey: 'holy_week', appliedAt: _start, startsAt: _start, endsAt: _end);
      final same = SeasonPreset(seasonId: 'pas', startsAt: _start, endsAt: _end, appliedAt: _start);
      final now = _start.add(const Duration(days: 1));
      expect(identical(planApplyOverExpired(applied, running, now: now, sections: const {}), applied), isTrue);
      expect(identical(planApplyOverExpired(applied, same, now: now, sections: const {}), applied), isTrue);
      expect(identical(planApplyOverExpired(applied, null, now: now, sections: const {}), applied), isTrue);
    });
  });

  group('season preset: visitors return to normal at the season end, with no write', () {
    final stored = FeatureSettings.fromMap({
      'sections': {'meetings': false},
      'heroMotion': false,
      'weddingBookingOff': true,
      'seasonPreset': {
        'seasonId': 'hw',
        'seasonKey': 'holy_week',
        'endsAt': _end,
        'options': ['hideMeetings', 'heroMotionOff', 'weddingOff'],
        'previous': {'meetings': true, 'heroMotion': true, 'weddingBookingOff': false},
      },
    });

    test('during the season the stored values apply', () {
      final f = stored.effectiveAt(_end.subtract(const Duration(minutes: 1)));
      expect(f.enabled(Sections.meetings), isFalse);
      expect(f.heroMotion, isFalse);
      expect(f.weddingBookingOff, isTrue);
    });

    test('after the season the previous values apply', () {
      final f = stored.effectiveAt(_end);
      expect(f.enabled(Sections.meetings), isTrue);
      expect(f.heroMotion, isTrue);
      expect(f.weddingBookingOff, isFalse);
      expect(f.seasonPreset, isNotNull, reason: 'the admin still gets the restore button');
    });

    test('preserves install and push settings when season preset expires', () {
      final custom = stored.copyWith(
        install: const InstallSettings(enabled: false, titleAr: 'تطبيق الكنيسة'),
        pushSettings: const PushSettings(enabled: true, vapidKey: 'vapid_test_key'),
      );
      final f = custom.effectiveAt(_end);
      expect(f.install.enabled, isFalse);
      expect(f.install.titleAr, 'تطبيق الكنيسة');
      expect(f.pushSettings.enabled, isTrue);
      expect(f.pushSettings.vapidKey, 'vapid_test_key');
    });
  });

  group('season verses', () {
    test('stored rows per season; bad rows skipped; at most 40', () {
      final v = SeasonVerses.fromList([
        'holy_week\u001fهوذا الحمل\u001fيو 1: 29',
        'pascha\u001fالمسيح قام',
        'nope\u001fx\u001fy',
        'holy_week\u001f  \u001fz',
        5,
        for (var i = 0; i < 50; i++) 'summer\u001fآية $i\u001f',
      ]);
      expect(v.bySeason['holy_week']!.single.refAr, 'يو 1: 29');
      expect(v.bySeason['pascha']!.single.refAr, '');
      expect(v.bySeason.values.expand((l) => l).length, SeasonVerses.max);
      expect(SeasonVerses.fromList('x').isEmpty, isTrue);
    });

    test('the active season set rotates; a fixed admin verse still wins; else the general list', () {
      final v = SeasonVerses.fromList(['holy_week\u001fهوذا الحمل\u001fيو 1: 29']);
      final during = _start.add(const Duration(days: 1));
      final set = v.activeSet([_holyWeek(active: true)], during);
      expect(set.single.textAr, 'هوذا الحمل');
      expect(v.activeSet([_holyWeek(active: false)], during), isEmpty);
      expect(v.activeSet([_holyWeek(active: true)], _end.add(const Duration(days: 1))), isEmpty);
      const general = [Verse(textAr: 'عامة', refAr: 'مز 23')];
      expect(resolveSeasonalVerse(DailyVerseConfig.defaults, general, during, seasonSet: set)!.textAr, 'هوذا الحمل');
      expect(
        resolveSeasonalVerse(
          const DailyVerseConfig(mode: DailyVerseConfig.fixed, textAr: 'ثابتة'),
          general,
          during,
          seasonSet: set,
        )!.textAr,
        'ثابتة',
      );
      expect(resolveSeasonalVerse(DailyVerseConfig.defaults, general, during)!.textAr, 'عامة');
    });

    test('admin field matches the rules format (seasonKey␟textAr␟refAr, 40 rows)', () {
      final f = seasonSettingsDoc.fields.firstWhere((f) => f.key == 'seasonVerses');
      expect(f.encodedRows, isTrue);
      expect(f.maxRows, 40);
      // ADR-047: + optional English text / reference, stored as a tail only when set.
      expect(f.subFields.map((s) => s.key), ['season', 'textAr', 'refAr', 'textEn', 'refEn']);
      expect(f.encodedOptionalTail, 2);
      expect(f.subFields.first.options, SeasonVerses.seasonKeys);
      final rules = File('firestore.rules').readAsStringSync();
      expect(rules, contains('function validSeasonVerses'));
      for (final k in ['seasonVerses', 'seasonPreset', 'weddingBookingOff', 'perDaySeason']) {
        expect(rules, contains("'$k'"), reason: k);
      }
    });
  });

  group('assistant (ADR-042)', () {
    test('season daily limit: 6 by default during exceptional seasons, not summer', () {
      const s = AssistantSettings.defaults;
      expect(s.perDayFor(const []), AssistantLimits.perDayDefault);
      expect(s.perDayFor(const ['holy_week']), 6);
      expect(s.perDayFor(const ['revival_maximus']), 6);
      expect(s.perDayFor(const ['summer']), AssistantLimits.perDayDefault);
      final custom = AssistantSettings.fromMap(const {'perDay': 2, 'perDaySeason': 500});
      expect(custom.perDaySeason, AssistantLimits.perDayMax, reason: 'clamped');
      expect(custom.withSeasonLimit(const ['pascha']).perDay, AssistantLimits.perDayMax);
      expect(custom.withSeasonLimit(const []).perDay, 2);
    });

    test('a season never lowers a higher ordinary daily limit (Sentry review)', () {
      final s = AssistantSettings.fromMap(const {'perDay': 10});
      expect(s.perDayFor(const ['holy_week']), 10);
      expect(AssistantSettings.fromMap(const {'perDay': 10, 'perDaySeason': 20}).perDayFor(const ['holy_week']), 20);
    });

    test('sync end: the preset end follows the season\'s new end; the live end is only ever pulled in (Sentry review, ADR-051)', () {
      final newEnd = _end.add(const Duration(days: 3));
      final p = SeasonPreset(seasonId: 'hw', seasonKey: 'holy_week', appliedAt: _start, endsAt: _end, options: const [PresetOption.live]);
      final w = planSyncEnd(p, newEnd, storedLiveEndsAt: _end);
      expect(SeasonPreset.fromMap(w.features['seasonPreset'])!.endsAt, newEnd);
      // A later season end never keeps a switched-on banner for days (CodeRabbit on PR #44).
      expect(w.features.containsKey('liveEndsAt'), isFalse);
      expect(w.season, isEmpty);
      final shorter = _end.subtract(const Duration(days: 1));
      expect(planSyncEnd(p, shorter, storedLiveEndsAt: _end).features['liveEndsAt'], shorter);
      // A live end changed by hand since the apply is left alone.
      expect(planSyncEnd(p, newEnd, storedLiveEndsAt: _start).features.containsKey('liveEndsAt'), isFalse);
    });

    test('topics of switched-off sections are dropped, the admin\'s own lines too', () {
      bool on(String s) => s != Sections.meetings;
      final t = AssistantSettings.defaults.topicsFor(on);
      expect(t.any((l) => l.toLowerCase().contains('clinic')), isFalse);
      expect(t.any((l) => l.toLowerCase().contains('meeting')), isFalse);
      expect(t.any((l) => l.toLowerCase().contains('liturgy')), isTrue);
      final admin = AssistantSettings.fromMap(const {'topics': 'مواعيد الاجتماعات\nالقداسات'});
      expect(admin.topicsFor(on), ['القداسات']);
    });

    test('a line naming two sections needs both: history off drops «history and milestones» (Codex review)', () {
      final t = AssistantSettings.defaults.topicsFor((s) => s != Sections.history);
      expect(t.any((l) => l.toLowerCase().contains('history')), isFalse);
      expect(AssistantSettings.defaults.topicsFor((_) => true).any((l) => l.toLowerCase().contains('history')), isTrue);
      final admin = AssistantSettings.fromMap(const {'topics': 'محطات الكنيسة\nتاريخ الكنيسة'});
      expect(admin.topicsFor((s) => s != Sections.history), ['محطات الكنيسة']);
    });

    test('instructions name the current season and the switched-off sections', () {
      final text = buildAssistantInstruction(
        AssistantPromptData(
          assistant: AssistantSettings.defaults,
          features: FeatureSettings.fromMap(const {
            'sections': {'meetings': false},
          }),
          settings: const ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: '', addressEn: ''),
          liturgies: const [],
          meetings: const [],
          activities: const [],
          facilities: const [],
          seasons: [_holyWeek(active: true)],
          now: _start.add(const Duration(days: 1)),
        ),
      );
      expect(text, contains('Current church season: Holy Week (أسبوع الآلام)'));
      expect(text, contains('Switched off on this website right now: '));
      expect(text, contains(Sections.labels[Sections.meetings]![1]));
    });

    test('the wedding choice is hidden while weddingBookingOff is on; condolences stay', () {
      final off = ContactSettings.defaults.withoutWedding();
      final booking = off.categories.firstWhere((c) => c.isBooking);
      expect(booking.subtypes.map((s) => s.key), isNot(contains('wedding')));
      expect(booking.subtypes.map((s) => s.key), contains('condolence'));
      expect(FeatureSettings.fromMap(const {}).weddingBookingOff, isFalse);
      expect(FeatureSettings.fromMap(const {'weddingBookingOff': true}).weddingBookingOff, isTrue);
    });

    test('a booking category whose only choice is the wedding is hidden while weddingBookingOff is on (Codex review)', () {
      final base = ContactSettings.defaults;
      final booking = base.categories.firstWhere((c) => c.isBooking);
      final weddingOnly = ContactSettings([
        for (final c in base.categories)
          c.isBooking
              ? c.copyWith(
                  subtypes: [
                    for (final s in c.subtypes)
                      if (s.key == 'wedding') s,
                  ],
                )
              : c,
      ]);
      expect(weddingOnly.categories.firstWhere((c) => c.isBooking).subtypes, hasLength(1));
      final off = weddingOnly.withoutWedding();
      expect(off.categories.any((c) => c.isBooking), isFalse);
      expect(off.categories.length, base.categories.length - 1);
      // A booking category with no choices to begin with is left as it is.
      final noChoices = ContactSettings([for (final c in base.categories) c.isBooking ? c.copyWith(subtypes: const []) : c])
          .withoutWedding();
      expect(noChoices.categories.firstWhere((c) => c.isBooking).slot, booking.slot);
    });
  });

  group('admin «تجهيز الموسم»', () {
    Future<void> pump(WidgetTester tester, _Backend b, DateTime now) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: SeasonPresetScreen(repo: b, now: () => now),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    test('listed in the dashboard for every role under merged seasons', () {
      for (final role in ['editor', 'owner']) {
        expect(adminDestinations(role).map((d) => d.id), contains('seasons'));
        expect(adminDestinations(role).map((d) => d.id), isNot(contains('seasonPreset')));
      }
    });

    testWidgets('apply: pick the season, keep the defaults, confirm → one batch of two documents', (tester) async {
      final b = _Backend(
        seasons: [
          AdminDoc('hw', {'key': 'holy_week', 'nameAr': 'أسبوع الآلام', 'nameEn': 'Holy Week', 'startsAt': _start, 'endsAt': _end}),
        ],
        liturgies: [
          AdminDoc('hw1', {'type': 'mass', 'nameAr': 'أحد الشعانين', 'seasonKey': 'holy_week', 'date': _start, 'start': '07:00', 'visible': true}),
        ],
        features: {'heroMotion': true},
      );
      await pump(tester, b, _start.subtract(const Duration(days: 3)));
      await tester.tap(find.byKey(const Key('presetSeason')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Holy Week').last);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(find.byKey(const Key('presetOpt-hideMeetings'))).value, isTrue);
      expect(tester.widget<CheckboxListTile>(find.byKey(const Key('presetOpt-live'))).value, isFalse);
      await tester.tap(find.byKey(const Key('presetApply')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('presetApplyDialog')), findsOneWidget);
      expect(b.batches, isEmpty, reason: 'nothing is written before the confirmation');
      await tester.tap(find.byKey(const Key('presetConfirm')));
      await tester.pumpAndSettle();
      expect(b.batches, hasLength(1));
      final w = b.batches.single;
      expect(w.keys.toSet(), {'settings/features', 'seasons/hw'});
      // ADR-133: apply writes no live switch; the preset is staged instead.
      expect(w['settings/features']!.keys.toSet(), {'seasonPreset'});
      expect((w['settings/features']!['seasonPreset'] as Map)['staged'], isA<Map>());
      expect(w['seasons/hw'], containsPair('replacesRegular', true));
    });

    testWidgets('a preset applied meanwhile by another admin is never overwritten (CodeRabbit review)', (tester) async {
      final b = _Backend(
        seasons: [
          AdminDoc('hw', {'key': 'holy_week', 'nameAr': 'أسبوع الآلام', 'nameEn': 'Holy Week', 'startsAt': _start, 'endsAt': _end}),
        ],
        liturgies: [
          AdminDoc('hw1', {'type': 'mass', 'nameAr': 'أحد الشعانين', 'seasonKey': 'holy_week', 'date': _start, 'start': '07:00', 'visible': true}),
        ],
        features: {'heroMotion': true},
      );
      await pump(tester, b, _start.subtract(const Duration(days: 3)));
      await tester.tap(find.byKey(const Key('presetSeason')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Holy Week').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('presetApply')));
      await tester.pumpAndSettle();
      // Another device applies a preset while the dialog is open.
      b.features = {
        'heroMotion': false,
        'seasonPreset': {
          'seasonId': 'hw',
          'seasonKey': 'holy_week',
          'appliedAt': _start,
          'endsAt': _end,
          'options': ['heroMotionOff'],
          'previous': {'seasonActive': false, 'heroMotion': true},
        },
      };
      await tester.tap(find.byKey(const Key('presetConfirm')));
      await tester.pumpAndSettle();
      expect(b.batches, isEmpty);
      expect(find.textContaining('nothing was saved'), findsOneWidget);
    });

    testWidgets('season end moved after the apply: one tap moves the auto-revert (Sentry review)', (tester) async {
      final later = _end.add(const Duration(days: 2));
      final b = _Backend(
        seasons: [
          AdminDoc('hw', {'key': 'holy_week', 'nameAr': 'أسبوع الآلام', 'startsAt': _start, 'endsAt': later, 'active': true}),
        ],
        features: {
          'heroMotion': false,
          'seasonPreset': {
            'seasonId': 'hw',
            'seasonKey': 'holy_week',
            'appliedAt': _start,
            'endsAt': _end,
            'options': ['heroMotionOff'],
            'previous': {'seasonActive': false, 'heroMotion': true},
          },
        },
      );
      await pump(tester, b, _start.add(const Duration(days: 1)));
      await tester.tap(find.byKey(const Key('presetSyncEnd')));
      await tester.pumpAndSettle();
      expect(b.batches, hasLength(1));
      final w = b.batches.single;
      expect(w.keys, ['settings/features']);
      expect((w['settings/features']!['seasonPreset'] as Map)['endsAt'], later);
    });

    testWidgets('an ended season can\'t be applied (CodeRabbit review)', (tester) async {
      final b = _Backend(
        seasons: [
          AdminDoc('hw', {'key': 'holy_week', 'nameAr': 'أسبوع الآلام', 'nameEn': 'Holy Week', 'startsAt': _start, 'endsAt': _end}),
        ],
        features: const {},
      );
      await pump(tester, b, _end.add(const Duration(days: 1)));
      await tester.tap(find.byKey(const Key('presetSeason')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Holy Week').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('presetEnded')), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const Key('presetApply'))).onPressed, isNull);
    });

    testWidgets('a bad live link shows an error and writes nothing', (tester) async {
      final b = _Backend(
        seasons: [
          AdminDoc('hw', {'key': 'holy_week', 'nameAr': 'أسبوع الآلام', 'startsAt': _start, 'endsAt': _end}),
        ],
        features: const {},
      );
      await pump(tester, b, _start);
      await tester.tap(find.byKey(const Key('presetSeason')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('أسبوع الآلام').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('presetOpt-live')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('presetLiveUrl')), 'not a link');
      await tester.tap(find.byKey(const Key('presetApply')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('presetApplyDialog')), findsNothing);
      expect(b.batches, isEmpty);
    });

    testWidgets('applied: after the season end it says visitors already see normal; restore writes back', (tester) async {
      final b = _Backend(
        seasons: [
          AdminDoc('hw', {'key': 'holy_week', 'nameAr': 'أسبوع الآلام', 'startsAt': _start, 'endsAt': _end, 'active': true}),
        ],
        features: {
          'heroMotion': false,
          'seasonPreset': {
            'seasonId': 'hw',
            'seasonKey': 'holy_week',
            'appliedAt': _start,
            'endsAt': _end,
            'options': ['heroMotionOff'],
            'previous': {'seasonActive': false, 'heroMotion': true},
          },
        },
      );
      await pump(tester, b, _end.add(const Duration(days: 1)));
      expect(find.byKey(const Key('presetExpired')), findsOneWidget);
      await tester.tap(find.byKey(const Key('presetRestore')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('presetRestoreDialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('presetConfirm')));
      await tester.pumpAndSettle();
      final w = b.batches.single;
      expect(w['settings/features'], {'seasonPreset': null, 'heroMotion': true});
      expect(w['seasons/hw'], {'active': false});
    });

    testWidgets('staged preset before its start says it activates at startsAt', (tester) async {
      final b = _Backend(
        seasons: [
          AdminDoc('hw', {'key': 'holy_week', 'nameAr': 'أسبوع الآلام', 'startsAt': _start, 'endsAt': _end, 'active': true}),
        ],
        features: {
          'seasonPreset': {
            'seasonId': 'hw',
            'seasonKey': 'holy_week',
            'appliedAt': _start.subtract(const Duration(days: 3)),
            'startsAt': _start,
            'endsAt': _end,
            'options': ['heroMotionOff'],
            'previous': {'seasonActive': false},
            'staged': <String, dynamic>{},
          },
        },
      );
      await pump(tester, b, _start.subtract(const Duration(days: 1)));
      expect(find.byKey(const Key('presetStaged')), findsOneWidget);
      expect(find.byKey(const Key('presetActive')), findsNothing);
      expect(find.byKey(const Key('presetExpired')), findsNothing);
    });

    testWidgets('moved startsAt and endsAt: sync moves both dates of the staged preset', (tester) async {
      final laterStart = _start.add(const Duration(hours: 2));
      final laterEnd = _end.add(const Duration(days: 2));
      final b = _Backend(
        seasons: [
          AdminDoc('hw', {'key': 'holy_week', 'nameAr': 'أسبوع الآلام', 'startsAt': laterStart, 'endsAt': laterEnd, 'active': true}),
        ],
        features: {
          'seasonPreset': {
            'seasonId': 'hw',
            'seasonKey': 'holy_week',
            'appliedAt': _start,
            'startsAt': _start,
            'endsAt': _end,
            'options': ['heroMotionOff'],
            'previous': {'seasonActive': false},
            'staged': <String, dynamic>{},
          },
        },
      );
      await pump(tester, b, _start.subtract(const Duration(days: 1)));
      expect(find.byKey(const Key('presetSyncEnd')), findsOneWidget);
      await tester.tap(find.byKey(const Key('presetSyncEnd')));
      await tester.pumpAndSettle();
      final synced = SeasonPreset.fromMap(b.batches.single['settings/features']!['seasonPreset'])!;
      expect(synced.startsAt, laterStart);
      expect(synced.endsAt, laterEnd);
    });

    testWidgets('applying over an expired preset of another season restores it in the same batch', (tester) async {
      final paschaStart = _end.add(const Duration(days: 60));
      final paschaEnd = paschaStart.add(const Duration(days: 7));
      final b = _Backend(
        seasons: [
          AdminDoc('hw', {'key': 'holy_week', 'nameAr': 'أسبوع الآلام', 'startsAt': _start, 'endsAt': _end, 'active': true}),
          AdminDoc('pas', {'key': 'pascha', 'nameAr': 'البصخة', 'nameEn': 'Pascha', 'startsAt': paschaStart, 'endsAt': paschaEnd}),
        ],
        liturgies: [
          AdminDoc('pas1', {'type': 'mass', 'nameAr': 'قداس القيامة', 'seasonKey': 'pascha', 'date': paschaStart, 'start': '07:00', 'visible': true}),
        ],
        features: {
          'seasonPreset': {
            'seasonId': 'hw',
            'seasonKey': 'holy_week',
            'appliedAt': _start,
            'startsAt': _start,
            'endsAt': _end,
            'options': ['replaceRegular'],
            'previous': {'seasonActive': false, 'replacesRegular': false},
            'staged': <String, dynamic>{},
          },
        },
      );
      await pump(tester, b, _end.add(const Duration(days: 1)));
      expect(find.byKey(const Key('presetExpired')), findsOneWidget);
      await tester.tap(find.byKey(const Key('presetSeason')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Pascha').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('presetApply')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('presetConfirm')));
      await tester.pumpAndSettle();
      expect(b.batches, hasLength(1));
      final w = b.batches.single;
      expect(w.keys.toSet(), {'settings/features', 'seasons/pas', 'seasons/hw'});
      expect((w['settings/features']!['seasonPreset'] as Map)['seasonId'], 'pas');
      expect(w['seasons/hw'], {'active': false, 'replacesRegular': false});
    });

    testWidgets('restore never recreates a deleted season', (tester) async {
      final b = _Backend(
        features: {
          'seasonPreset': {
            'seasonId': 'gone',
            'seasonKey': 'pascha',
            'options': ['replaceRegular'],
            'previous': {'seasonActive': true, 'replacesRegular': false},
          },
        },
      );
      await pump(tester, b, _start);
      expect(find.byKey(const Key('presetActive')), findsOneWidget);
      await tester.tap(find.byKey(const Key('presetRestore')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('presetConfirm')));
      await tester.pumpAndSettle();
      expect(b.batches.single.keys, ['settings/features']);
    });
  });

  group('hero v2 video and posters (budgets)', () {
    (int, int) webpSize(String path) {
      final b = File(path).readAsBytesSync();
      expect(String.fromCharCodes(b.sublist(0, 4)), 'RIFF', reason: path);
      final chunk = String.fromCharCodes(b.sublist(12, 16));
      final d = ByteData.sublistView(b);
      return switch (chunk) {
        'VP8 ' => (d.getUint16(26, Endian.little) & 0x3fff, d.getUint16(28, Endian.little) & 0x3fff),
        'VP8X' => (1 + (b[24] | b[25] << 8 | b[26] << 16), 1 + (b[27] | b[28] << 8 | b[29] << 16)),
        _ => ((d.getUint32(21, Endian.little) & 0x3fff) + 1, ((d.getUint32(21, Endian.little) >> 14) & 0x3fff) + 1),
      };
    }

    test('posters match the sizes index.html reserves (no layout shift)', () {
      final html = File('web/index.html').readAsStringSync();
      expect(webpSize('assets/art/hero_poster.webp'), (1280, 720));
      expect(webpSize('assets/art/hero_poster_tall.webp'), (432, 768));
      expect(html, contains('hero_poster_tall.webp" width="432" height="768"'));
      expect(html, contains('hero_poster.webp" alt="" width="1280" height="720"'));
      for (final f in ['assets/art/hero_poster.webp', 'assets/art/hero_poster_tall.webp']) {
        expect(File(f).lengthSync(), lessThan(24 * 1024), reason: f);
      }
    });

    test('9 s muted loops, moov before mdat (starts before the full download), small', () {
      for (final (f, max) in [('assets/video/hero_clouds.mp4', 320 * 1024)]) {
        final b = File(f).readAsBytesSync();
        expect(b.length, lessThan(max), reason: f);
        int find(String box) {
          final t = box.codeUnits;
          for (var i = 0; i + 4 <= b.length; i++) {
            if (b[i] == t[0] && b[i + 1] == t[1] && b[i + 2] == t[2] && b[i + 3] == t[3]) return i;
          }
          return -1;
        }

        final moov = find('moov'), mdat = find('mdat'), mvhd = find('mvhd');
        expect(moov, greaterThan(0), reason: f);
        expect(moov, lessThan(mdat), reason: '$f: faststart');
        final d = ByteData.sublistView(b);
        final v0 = b[mvhd + 4] == 0;
        final scale = d.getUint32(mvhd + (v0 ? 16 : 24));
        final dur = v0 ? d.getUint32(mvhd + 20) : d.getUint64(mvhd + 28);
        expect(dur / scale, closeTo(9, 0.2), reason: f);
        expect(find('soun'), -1, reason: '$f: no audio track');
      }
    });
  });

  group('planSeasonRevertPresetSync', () {
    final sStart = DateTime.utc(2027, 4, 25, 4);
    final sEnd = DateTime.utc(2027, 5, 1, 22);
    final earlierEnd = DateTime.utc(2027, 4, 29, 22);
    final laterEnd = DateTime.utc(2027, 5, 4, 22);

    SeasonPreset stagedPreset({
      String seasonId = 'hw',
      String seasonKey = 'holy_week',
      DateTime? startsAt,
      DateTime? endsAt,
      List<String> options = const [
        PresetOption.replaceRegular,
        PresetOption.hideMeetings,
        PresetOption.weddingOff,
        PresetOption.live,
        PresetOption.theme,
      ],
      String liveUrl = 'https://youtube.com/live/hw',
      DateTime? stagedLiveEndsAt,
    }) =>
        SeasonPreset(
          seasonId: seasonId,
          seasonKey: seasonKey,
          appliedAt: sStart.subtract(const Duration(days: 2)),
          startsAt: startsAt ?? sStart,
          endsAt: endsAt ?? sEnd,
          options: options,
          isStaged: true,
          stagedLiveUrl: liveUrl,
          stagedLiveEndsAt: stagedLiveEndsAt ?? endsAt ?? sEnd,
        );

    SeasonPreset legacyPreset({
      String seasonId = 'hw',
      String seasonKey = 'holy_week',
      DateTime? startsAt,
      DateTime? endsAt,
      List<String> options = const [
        PresetOption.replaceRegular,
        PresetOption.hideMeetings,
        PresetOption.heroMotionOff,
        PresetOption.weddingOff,
        PresetOption.live,
        PresetOption.theme,
      ],
    }) =>
        SeasonPreset(
          seasonId: seasonId,
          seasonKey: seasonKey,
          appliedAt: sStart.subtract(const Duration(days: 2)),
          startsAt: startsAt ?? sStart,
          endsAt: endsAt ?? sEnd,
          options: options,
          previous: const {
            PresetPrev.seasonActive: false,
            PresetPrev.replacesRegular: false,
            PresetPrev.meetings: true,
            PresetPrev.heroMotion: true,
            PresetPrev.weddingBookingOff: false,
            PresetPrev.liveUrl: 'https://youtube.com/old',
            PresetPrev.liveEndsAt: null,
            PresetPrev.theme: 'goldenHour',
          },
          isStaged: false,
        );

    test('staged preset owned by reverted inactive season clears seasonPreset', () {
      final plan = planSeasonRevertPresetSync(
        _holyWeek(active: false),
        SeasonRevertPresetContext(
          existingPreset: stagedPreset(),
          seasonTheme: 'holyWeek',
        ),
      );
      expect(plan.action, SeasonRevertPresetAction.clear);
      expect(plan.featuresWrites, const {'seasonPreset': null});
    });

    test('legacy preset owned by reverted inactive season restores previous switches and clears preset', () {
      final plan = planSeasonRevertPresetSync(
        _holyWeek(active: false),
        SeasonRevertPresetContext(
          existingPreset: legacyPreset(),
          seasonTheme: 'holyWeek',
          sections: {for (final k in Sections.all) k: k != Sections.meetings},
        ),
      );
      expect(plan.action, SeasonRevertPresetAction.clear);
      expect(plan.featuresWrites['seasonPreset'], isNull);
      expect((plan.featuresWrites['sections'] as Map)[Sections.meetings], isTrue);
      expect(plan.featuresWrites['heroMotion'], isTrue);
      expect(plan.featuresWrites['weddingBookingOff'], isFalse);
      expect(plan.featuresWrites['liveUrl'], 'https://youtube.com/old');
      expect(plan.featuresWrites['liveEndsAt'], isNull);
      expect(plan.featuresWrites['theme'], 'goldenHour');
    });

    test('active staged season resyncs dates and pulls in stagedLiveEndsAt when shortened, never extends', () {
      final shorter = planSeasonRevertPresetSync(
        _holyWeek(active: true, replaces: true, end: earlierEnd),
        SeasonRevertPresetContext(
          existingPreset: stagedPreset(stagedLiveEndsAt: sEnd),
          seasonTheme: 'holyWeek',
        ),
      );
      expect(shorter.action, SeasonRevertPresetAction.resync);
      final syncedShort = SeasonPreset.fromMap(shorter.featuresWrites['seasonPreset'])!;
      expect(syncedShort.endsAt, earlierEnd);
      expect(syncedShort.stagedLiveEndsAt, earlierEnd);
      expect(syncedShort.options, containsAll([PresetOption.hideMeetings, PresetOption.weddingOff, PresetOption.theme]));

      final longer = planSeasonRevertPresetSync(
        _holyWeek(active: true, replaces: true, end: laterEnd),
        SeasonRevertPresetContext(
          existingPreset: stagedPreset(stagedLiveEndsAt: sEnd),
          seasonTheme: 'holyWeek',
        ),
      );
      expect(longer.action, SeasonRevertPresetAction.resync);
      final syncedLong = SeasonPreset.fromMap(longer.featuresWrites['seasonPreset'])!;
      expect(syncedLong.endsAt, laterEnd);
      expect(syncedLong.stagedLiveEndsAt, sEnd);
    });

    test('active legacy season pulls in storedLiveEndsAt when shortened and leaves hand-edited liveEndsAt alone', () {
      final pulled = planSeasonRevertPresetSync(
        _holyWeek(active: true, replaces: true, end: earlierEnd),
        SeasonRevertPresetContext(
          existingPreset: legacyPreset(),
          seasonTheme: 'holyWeek',
          storedLiveEndsAt: sEnd,
        ),
      );
      expect(pulled.action, SeasonRevertPresetAction.resync);
      expect(pulled.featuresWrites['liveEndsAt'], earlierEnd);

      final customLiveEnd = DateTime.utc(2027, 4, 28, 21);
      final kept = planSeasonRevertPresetSync(
        _holyWeek(active: true, replaces: true, end: earlierEnd),
        SeasonRevertPresetContext(
          existingPreset: legacyPreset(),
          seasonTheme: 'holyWeek',
          storedLiveEndsAt: customLiveEnd,
        ),
      );
      expect(kept.action, SeasonRevertPresetAction.resync);
      expect(kept.featuresWrites.containsKey('liveEndsAt'), isFalse);
    });

    test('active season syncs seasonKey, drops theme when unmapped, and aligns replacesRegular', () {
      final reverted = Season(
        id: 'hw',
        key: 'revival_moses',
        nameAr: 'نهضة الأنبا موسى',
        nameEn: 'St. Moses Revival',
        startsAt: sStart,
        endsAt: sEnd,
        active: true,
        replacesRegular: false,
      );
      final plan = planSeasonRevertPresetSync(
        reverted,
        SeasonRevertPresetContext(
          existingPreset: stagedPreset(
            options: const [PresetOption.replaceRegular, PresetOption.hideMeetings, PresetOption.theme],
          ),
          seasonTheme: null,
        ),
      );
      expect(plan.action, SeasonRevertPresetAction.resync);
      final synced = SeasonPreset.fromMap(plan.featuresWrites['seasonPreset'])!;
      expect(synced.seasonKey, 'revival_moses');
      expect(synced.options, const [PresetOption.hideMeetings]);
    });

    test('clears preset when removing options leaves no active options', () {
      final reverted = Season(
        id: 'hw',
        key: 'revival_moses',
        nameAr: 'نهضة الأنبا موسى',
        nameEn: 'St. Moses Revival',
        startsAt: sStart,
        endsAt: sEnd,
        active: true,
        replacesRegular: false,
      );
      final plan = planSeasonRevertPresetSync(
        reverted,
        SeasonRevertPresetContext(
          existingPreset: stagedPreset(options: const [PresetOption.replaceRegular, PresetOption.theme]),
          seasonTheme: null,
        ),
      );
      expect(plan.action, SeasonRevertPresetAction.clear);
      expect(plan.featuresWrites, const {'seasonPreset': null});
    });

    test('active legacy preset updates stored theme on seasonKey change unless manually overridden', () {
      final revertedPascha = Season(
        id: 'hw',
        key: 'pascha',
        nameAr: 'الخماسين',
        nameEn: 'Pentecost',
        startsAt: sStart,
        endsAt: sEnd,
        active: true,
        replacesRegular: true,
      );
      final syncedPlan = planSeasonRevertPresetSync(
        revertedPascha,
        SeasonRevertPresetContext(
          existingPreset: legacyPreset(),
          seasonTheme: 'resurrection',
          previousSeasonTheme: 'holyWeek',
          storedTheme: 'holyWeek',
        ),
      );
      final syncedPreset = SeasonPreset.fromMap(syncedPlan.featuresWrites['seasonPreset'])!;
      expect(
        (syncedPlan.action, syncedPlan.featuresWrites['theme'], syncedPreset.seasonKey, syncedPreset.has(PresetOption.theme)),
        (SeasonRevertPresetAction.resync, 'resurrection', 'pascha', true),
      );

      final manualOverride = planSeasonRevertPresetSync(
        revertedPascha,
        SeasonRevertPresetContext(
          existingPreset: legacyPreset(),
          seasonTheme: 'resurrection',
          previousSeasonTheme: 'holyWeek',
          storedTheme: 'deepBlue',
        ),
      );
      final unmapped = planSeasonRevertPresetSync(
        revertedPascha,
        SeasonRevertPresetContext(
          existingPreset: legacyPreset(),
          seasonTheme: null,
          previousSeasonTheme: 'holyWeek',
          storedTheme: 'holyWeek',
        ),
      );
      expect(
        (
          manualOverride.action,
          manualOverride.featuresWrites.containsKey('theme'),
          unmapped.featuresWrites['theme'],
          SeasonPreset.fromMap(unmapped.featuresWrites['seasonPreset'])!.has(PresetOption.theme),
        ),
        (SeasonRevertPresetAction.resync, false, 'goldenHour', false),
      );

      final stagedKeyChange = planSeasonRevertPresetSync(
        revertedPascha,
        SeasonRevertPresetContext(
          existingPreset: stagedPreset(),
          seasonTheme: 'resurrection',
          previousSeasonTheme: 'holyWeek',
          storedTheme: 'goldenHour',
        ),
      );
      expect(
        (
          stagedKeyChange.action,
          stagedKeyChange.featuresWrites.containsKey('theme'),
          SeasonPreset.fromMap(stagedKeyChange.featuresWrites['seasonPreset'])!.seasonKey,
        ),
        (SeasonRevertPresetAction.resync, false, 'pascha'),
      );
    });

    test('leaves preset untouched when owned by a different season or already in sync', () {
      final otherOwner = planSeasonRevertPresetSync(
        _holyWeek(active: false),
        SeasonRevertPresetContext(
          existingPreset: stagedPreset(seasonId: 'other-season'),
          seasonTheme: 'holyWeek',
        ),
      );
      expect(otherOwner.action, SeasonRevertPresetAction.none);
      expect(otherOwner.hasWrites, isFalse);

      final alreadySynced = planSeasonRevertPresetSync(
        _holyWeek(active: true, replaces: true),
        SeasonRevertPresetContext(
          existingPreset: stagedPreset(),
          seasonTheme: 'holyWeek',
        ),
      );
      expect(alreadySynced.action, SeasonRevertPresetAction.none);
      expect(alreadySynced.hasWrites, isFalse);
    });
  });
}
