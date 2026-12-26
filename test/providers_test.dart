// ADR-133 (Phase 10 PR-2 Task 1): featuresProvider watches the staged
// season preset's 3-state phase (beforeStart / running / expired) —
// including a preset whose endsAt is null — and the explicit owner test:
// an active season with a future startsAt and announceUpcoming: false has
// ZERO effect before startsAt.
import 'dart:async';

import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/schedule.dart';
import 'package:church_portal/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final _start = CairoTime.at(2027, 4, 25, 4 * 60); // 04:00 Cairo
final _end = CairoTime.at(2027, 5, 1, 22 * 60); // 22:00 Cairo
final _before = _start.subtract(const Duration(days: 3));
final _during = _start.add(const Duration(days: 1));

FeatureSettings _stagedFeatures({DateTime? endsAt}) => FeatureSettings.fromMap({
      'sections': {'meetings': true},
      'heroMotion': true,
      'weddingBookingOff': false,
      'theme': 'navy',
      'liveUrl': 'https://youtu.be/regular',
      'seasonPreset': {
        'seasonId': 'hw',
        'seasonKey': 'holy_week',
        'appliedAt': _before,
        'startsAt': _start,
        'endsAt': endsAt,
        'options': ['hideMeetings', 'heroMotionOff', 'weddingOff', 'theme', 'live'],
        'previous': const {'seasonActive': false},
        'staged': {'liveUrl': 'https://youtu.be/staged', 'liveEndsAt': _end},
      },
    });

ProviderContainer _container(FeatureSettings features, DateTime now) => ProviderContainer(overrides: [
      featuresStreamProvider.overrideWithValue(AsyncData(features)),
      nowProvider.overrideWithValue(AsyncData(now)),
    ]);

Map<String, Object?> _stagedSnapshot(FeatureSettings f) => {
      'meetings': f.enabled(Sections.meetings),
      'heroMotion': f.heroMotion,
      'weddingBookingOff': f.weddingBookingOff,
      'theme': f.theme,
      'liveUrl': f.today.liveUrl,
    };

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('featuresProvider staged preset phase (ADR-133)', () {
    for (final (label, at, expected) in [
      (
        'before startsAt the staged preset has no effect',
        _before,
        const {
          'meetings': true,
          'heroMotion': true,
          'weddingBookingOff': false,
          'theme': 'navy',
          'liveUrl': 'https://youtu.be/regular',
        },
      ),
      (
        'inside [startsAt, endsAt) the ticked options overlay',
        _during,
        const {
          'meetings': false,
          'heroMotion': false,
          'weddingBookingOff': true,
          'theme': 'holyWeek',
          'liveUrl': 'https://youtu.be/staged',
        },
      ),
    ]) {
      test(label, () {
        final c = _container(_stagedFeatures(endsAt: _end), at);
        addTearDown(c.dispose);
        expect(_stagedSnapshot(c.read(featuresProvider)), expected);
      });
    }

    test('at endsAt the baseline is back', () {
      final c = _container(_stagedFeatures(endsAt: _end), _end);
      addTearDown(c.dispose);
      final f = c.read(featuresProvider);
      expect(f.enabled(Sections.meetings), isTrue);
      expect(f.heroMotion, isTrue);
      expect(f.today.liveUrl, 'https://youtu.be/regular');
    });

    testWidgets('endsAt == null still transitions beforeStart -> running at startsAt', (tester) async {
      final clock = StreamController<DateTime>();
      addTearDown(clock.close);
      final c = ProviderContainer(overrides: [
        featuresStreamProvider.overrideWithValue(AsyncData(_stagedFeatures())),
        nowProvider.overrideWith((_) => clock.stream),
      ]);
      c.listen(featuresProvider, (_, _) {});
      clock.add(_before);
      await tester.pump();
      expect(c.read(featuresProvider).enabled(Sections.meetings), isTrue, reason: 'before start: untouched');

      clock.add(_start);
      await tester.pump();
      final running = c.read(featuresProvider);
      expect(running.enabled(Sections.meetings), isFalse, reason: 'at startsAt: overlay on');
      expect(running.heroMotion, isFalse);
      expect(running.today.liveUrl, 'https://youtu.be/staged');
      c.dispose(); // before the binding checks for pending timers
    });
  });

  group('owner test: future active season is invisible before startsAt (ADR-133)', () {
    final startsAt = CairoTime.at(2027, 1, 8, 18 * 60); // Friday 18:00 Cairo
    final before = CairoTime.at(2027, 1, 6, 10 * 60); // Wednesday before
    final season = Season(
      id: 'draft-nat',
      key: 'nativity',
      nameAr: 'عيد الميلاد مسودة',
      nameEn: 'Nativity Draft',
      startsAt: startsAt,
      endsAt: CairoTime.at(2027, 1, 9, 23 * 60 + 59),
      active: true,
      replacesRegular: true,
      announceUpcoming: false,
    );
    final regularFriday = Liturgy(
      id: 'reg-fri',
      type: 'mass',
      nameAr: 'قداس الجمعة المعتاد',
      nameEn: 'Regular Friday Mass',
      weekday: 5,
      start: '07:00',
      end: '09:00',
    );
    final draftMass = Liturgy(
      id: 'draft-fri-mass',
      type: 'mass',
      nameAr: 'قداس الموسم السري',
      nameEn: 'Draft Season Mass',
      date: CairoTime.at(2027, 1, 8),
      start: '06:00',
      end: '08:00',
      seasonKey: 'nativity',
    );
    final liturgies = [regularFriday, draftMass];
    final startDay = CairoTime.at(2027, 1, 8);

    test('ZERO effect before startsAt on schedule, next mass, season lists and keys provider', () async {
      // occurrencesForDay / regularSupersededOn: identical to having no season at all.
      final withSeason = occurrencesForDay(liturgies: liturgies, seasons: [season], day: startDay, dayOffset: 0, now: before)
          .map((o) => o.liturgy.id)
          .toList();
      final withoutSeason =
          occurrencesForDay(liturgies: liturgies, seasons: const [], day: startDay, dayOffset: 0, now: before)
              .map((o) => o.liturgy.id)
              .toList();
      expect(withSeason, withoutSeason);
      expect(withSeason, ['reg-fri']);
      expect(regularSupersededOn(liturgies: liturgies, seasons: [season], day: startDay, now: before), isEmpty);

      // computeNextMass: the regular Friday mass is next; no active season.
      final next = computeNextMass(liturgies: liturgies, seasons: [season], now: before);
      expect(next.next?.liturgy.id, 'reg-fri');
      expect(next.activeSeasons, isEmpty);

      // Season visibility helpers.
      expect(activeSeasonsAt([season], before), isEmpty);
      expect(isSeasonAnnounced(season, before), isFalse);

      // activeSeasonKeysProvider with the season loaded.
      final c = ProviderContainer(overrides: [
        seasonsProvider.overrideWithValue(AsyncData([season])),
        nowProvider.overrideWithValue(AsyncData(before)),
        featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
      ]);
      addTearDown(c.dispose);
      expect(c.read(activeSeasonKeysProvider), '');
    });
  });

  group('public providers filter test/draft/placeholder records (PR-24.1)', () {
    test('alertsProvider, priestsProvider, and saintsProvider drop test/draft records', () async {
      final seed = SeedData({
        'alerts': {
          'a-real': {'titleAr': 'تنويه حقيقي', 'titleEn': 'Real notice', 'visible': true, 'order': 1},
          'a-draft': {'titleAr': 'مسودة تنويه', 'titleEn': 'Draft notice', 'visible': true, 'order': 2},
          'a-pending': {'titleAr': 'في انتظار تأكيد الكنيسة.', 'visible': true, 'order': 3},
        },
        'priests': {
          'p-real': {'name': 'القمص بولا كمال', 'nameEn': 'Fr. Paula Kamal', 'visible': true, 'order': 1},
          'p-test': {'name': 'أبونا إختبار', 'nameEn': '', 'visible': true, 'order': 2},
          'p-fr-draft': {'name': '', 'nameEn': 'Fr. Draft', 'visible': true, 'order': 3},
        },
        'saints': {
          's-real': {'nameAr': 'الأنبا موسى الأسود', 'nameEn': 'St. Moses', 'visible': true, 'order': 1},
          's-wip': {'nameAr': 'قديس [WIP]', 'nameEn': '', 'visible': true, 'order': 2},
        },
      });
      final c = ProviderContainer(overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(seed)),
      ]);
      addTearDown(c.dispose);
      final alertsSub = c.listen(alertsProvider, (_, _) {});
      final priestsSub = c.listen(priestsProvider, (_, _) {});
      final saintsSub = c.listen(saintsProvider, (_, _) {});
      addTearDown(() {
        alertsSub.close();
        priestsSub.close();
        saintsSub.close();
      });

      expect((await c.read(alertsProvider.future)).map((a) => a.id), ['a-real']);
      expect((await c.read(priestsProvider.future)).map((p) => p.id), ['p-real']);
      expect((await c.read(saintsProvider.future)).map((s) => s.id), ['s-real']);
    });
  });
}
