import 'dart:convert';
import 'dart:io';

import 'package:church_portal/domain/assistant_context.dart';
import 'package:church_portal/domain/assistant_notices.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/schedule.dart';
import 'package:flutter_test/flutter_test.dart';

const _church = ChurchSettings(
  nameAr: 'كنيسة',
  nameEn: 'Church',
  addressAr: 'العصافرة',
  addressEn: 'El-Asafra',
  phones: [PhoneEntry(labelAr: 'المكتب', labelEn: 'Office', number: '035368888')],
);

Map<String, dynamic> _loadFixture(String name) =>
    jsonDecode(File('test/fixtures/$name').readAsStringSync()) as Map<String, dynamic>;

Season _seasonFromJson(Map<String, dynamic> m) => Season.fromMap(m['id'] as String, m);

Liturgy _liturgyFromJson(Map<String, dynamic> m) => Liturgy.fromMap(m['id'] as String, m);

String _buildPrompt({
  required DateTime now,
  List<Liturgy> liturgies = const [],
  List<Season> seasons = const [],
  FeatureSettings features = FeatureSettings.defaults,
}) =>
    buildAssistantInstruction(AssistantPromptData(
      settings: _church,
      liturgies: liturgies,
      seasons: seasons,
      meetings: const [],
      activities: const [],
      facilities: const [],
      now: now,
      features: features,
      contact: ContactSettings.defaults,
    ));

void main() {
  setUpAll(CairoTime.ensureInitialized);

  final scheduleFixture = _loadFixture('assistant_schedule_parity.json');
  final noticesFixture = _loadFixture('assistant_notices_contract.json');

  group('Shared schedule parity fixtures (Dart)', () {
    test('midnight overnight vigil shows ONGOING and NOT held regular mass', () {
      final c = scheduleFixture['midnightOvernightVigil'] as Map<String, dynamic>;
      final prompt = _buildPrompt(
        now: DateTime.parse(c['nowUtc'] as String),
        seasons: [_seasonFromJson(c['season'] as Map<String, dynamic>)],
        liturgies: [
          _liturgyFromJson(c['vigilLiturgy'] as Map<String, dynamic>),
          _liturgyFromJson(c['earlyRegularLiturgy'] as Map<String, dynamic>),
        ],
      );
      expect(prompt, contains(c['expectedOngoingSubstring'] as String));
      expect(prompt, contains(c['expectedNotHeldSubstring'] as String));
    });

    test('future unannounced season hidden while announced overnight vigil shows CONTINUES', () {
      final c = scheduleFixture['futureAnnouncedAndUnannounced'] as Map<String, dynamic>;
      final prompt = _buildPrompt(
        now: DateTime.parse(c['nowUtc'] as String),
        seasons: [
          _seasonFromJson(c['unannouncedSeason'] as Map<String, dynamic>),
          _seasonFromJson(c['announcedVigilSeason'] as Map<String, dynamic>),
        ],
        liturgies: [
          _liturgyFromJson(c['unannouncedLiturgy'] as Map<String, dynamic>),
          _liturgyFromJson(c['announcedVigilLiturgy'] as Map<String, dynamic>),
        ],
      );
      expect(prompt, isNot(contains('Hidden Revival')));
      expect(prompt, isNot(contains('Hidden Prayer')));
      expect(prompt, contains(c['expectedContinuesSubstring'] as String));
    });

    test('seven-weekday replaceWeekdays classifies as fullPause and renders REPLACES header', () {
      final c = scheduleFixture['sevenWeekdayFullPause'] as Map<String, dynamic>;
      final season = _seasonFromJson(c['season'] as Map<String, dynamic>);
      expect(classifySeasonMode(season).name, c['expectedMode']);
      final prompt = _buildPrompt(
        now: DateTime.parse(c['nowUtc'] as String),
        seasons: [season],
        liturgies: [Liturgy.fromMap('hw-1', {'nameAr': 'بصخة', 'nameEn': 'Pascha', 'type': 'other', 'seasonKey': 'holy_week', 'date': '2027-04-02', 'start': '18:00', 'end': '20:00'})],
      );
      expect(prompt, contains(c['expectedHeaderSubstring'] as String));
    });

    test('empty bounded weekdayShift avoids contradictory full-pause line', () {
      final c = scheduleFixture['emptyBoundedWeekdayShift'] as Map<String, dynamic>;
      final season = _seasonFromJson(c['season'] as Map<String, dynamic>);
      expect(classifySeasonMode(season).name, c['expectedMode']);
      final prompt = _buildPrompt(
        now: DateTime.parse(c['nowUtc'] as String),
        seasons: [season],
      );
      expect(prompt, isNot(contains(c['forbiddenSubstring'] as String)));
      expect(prompt, contains('No season services are listed yet: regular services continue.'));
    });

    test('season program metadata is rendered and invalidates assistantProgrammeSignature', () {
      final c = scheduleFixture['seasonProgramMetadata'] as Map<String, dynamic>;
      final season = _seasonFromJson(c['season'] as Map<String, dynamic>);
      final liturgy = _liturgyFromJson(c['liturgy'] as Map<String, dynamic>);
      final prompt = _buildPrompt(
        now: DateTime.parse(c['nowUtc'] as String),
        seasons: [season],
        liturgies: [liturgy],
      );
      for (final sub in (c['expectedSubstrings'] as List).cast<String>()) {
        expect(prompt, contains(sub));
      }

      final now = DateTime.parse(c['nowUtc'] as String);
      final sigWithProgram = assistantProgrammeSignature(
        liturgies: [liturgy],
        seasons: [season],
        features: FeatureSettings.defaults,
        now: now,
      );
      final clearedSeason = Season.fromMap(season.id, {
        ...(c['season'] as Map<String, dynamic>),
        'speakerAr': '',
        'speakerEn': '',
        'topicAr': '',
        'topicEn': '',
        'choirAr': '',
        'choirEn': '',
        'venue': '',
        'audience': '',
        'attachmentLabelAr': '',
        'attachmentLabelEn': '',
        'attachmentUrl': '',
      });
      final sigWithoutProgram = assistantProgrammeSignature(
        liturgies: [liturgy],
        seasons: [clearedSeason],
        features: FeatureSettings.defaults,
        now: now,
      );
      expect(sigWithProgram, isNot(sigWithoutProgram));
    });
  });

  group('Shared notices contract fixtures (Dart)', () {
    final seasons = (noticesFixture['seasons'] as List)
        .cast<Map<String, dynamic>>()
        .map(_seasonFromJson)
        .toList();

    for (final raw in (noticesFixture['stagedPresetCases'] as List).cast<Map<String, dynamic>>()) {
      test('preset case: ${raw['name']}', () {
        final now = DateTime.parse(raw['nowUtc'] as String);
        final rawFeatures = FeatureSettings.fromMap(raw['features'] as Map<String, dynamic>);
        final effective = rawFeatures.effectiveAt(now);

        expect(effective.enabled(Sections.meetings), raw['expectMeetingsEnabled']);
        expect(effective.weddingBookingOff, raw['expectWeddingBookingOff']);
        expect(effective.today.liveUrl, raw['expectLiveUrl']);

        final notice = resolveSeasonPresetNotice(rawFeatures, seasons, now);
        final prompt = _buildPrompt(now: now, seasons: seasons, features: rawFeatures);
        if (raw['expectNoticeEmpty'] == true) {
          expect(notice, isNull);
        } else {
          expect(notice, isNotNull);
          for (final sub in (raw['expectNoticeContains'] as List).cast<String>()) {
            expect(prompt, contains(sub));
          }
        }
      });
    }

    for (final raw in (noticesFixture['bannerCases'] as List).cast<Map<String, dynamic>>()) {
      test('banner case: ${raw['name']}', () {
        final features = FeatureSettings.fromMap(raw['features'] as Map<String, dynamic>);
        final banner = resolveHomeBannerNotice(features);
        if (raw['expectVisible'] == true) {
          expect(banner, isNotNull);
          expect(banner!.link, raw['expectLink']);
          final prompt = _buildPrompt(now: DateTime.utc(2027, 4, 20, 10), features: features);
          expect(prompt, contains('## Home announcement banner'));
          if ((raw['expectLink'] as String).isNotEmpty) {
            expect(prompt, contains(raw['expectLink'] as String));
          }
        } else {
          expect(banner, isNull);
        }
      });
    }
  });
}
