import 'dart:convert';
import 'dart:io';

import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/assistant_context.dart';
import 'package:church_portal/domain/assistant_settings.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

const _settings = ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: '', addressEn: '');

Map<String, dynamic> _details({bool enabled = true, bool contacts = true, bool socials = true}) => {
      'detailsEnabled': enabled,
      'showContacts': contacts,
      'showSocials': socials,
      'detailsAr': 'ت' * 400,
      'detailsEn': 'Long details ${'d' * 400}',
      'extraFields': [
        {'titleAr': 'المكان', 'titleEn': 'Place', 'valueAr': 'القاعة الكبرى', 'valueEn': 'Main hall'},
        {'titleAr': '', 'titleEn': '', 'valueAr': '', 'valueEn': ''},
      ],
      'contactPhone': '01011112222',
      'whatsapp': '01033334444',
      'contactNoteEn': 'Call after vespers',
      'whatsappUrl': 'https://chat.whatsapp.com/group-x',
      'facebookUrl': 'https://facebook.com/page-x',
      'youtubeUrl': 'https://youtube.com/@channel-x',
      'instagramUrl': 'https://instagram.com/insta-x',
      'externalUrl': 'https://forms.example.org/register-x',
      'externalLabelEn': 'Register',
      'gallery': [
        {'source': 'url', 'url': 'https://img.example.org/GALLERY-URL.jpg', 'alt': 'GALLERY-ALT'},
        {'source': 'inline', 'mediaId': 'GALLERY-MEDIA-ID', 'alt': 'GALLERY-ALT-2'},
      ],
      'image': {'source': 'inline', 'mediaId': 'COVER-MEDIA-ID', 'alt': 'COVER-ALT'},
    };

String _build({
  FeatureSettings f = FeatureSettings.defaults,
  Map<String, dynamic> d = const {},
  List<Milestone> milestones = const [],
  List<Meeting>? meetings,
  List<Activity>? activities,
  List<CustomCategory> categories = const [],
  List<CustomPage> pages = const [],
  DateTime? now,
}) =>
    buildAssistantInstruction(AssistantPromptData(
      settings: _settings,
      liturgies: const [],
      seasons: const [],
      meetings: meetings ?? [Meeting.fromMap('m', {'stage': 'youth', 'nameAr': 'اجتماع الشباب', ...d})],
      activities: activities ?? [Activity.fromMap('a', {'titleAr': 'الكورال', 'link': 'https://fb.example.org/choir', ...d})],
      facilities: [Facility.fromMap('f', {'nameAr': 'الحضانة', 'phone': '0366', ...d})],
      priests: [Priest.fromMap('p', {'name': 'أبونا يوسف', ...d})],
      saints: [Saint.fromMap('s', {'nameAr': 'الأنبا موسى', ...d})],
      milestones: milestones,
      categories: categories,
      pages: pages,
      now: now ?? CairoTime.at(2026, 11, 2, 600),
      features: f,
    ));

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('milestones', () {
    final ms = [
      Milestone.fromMap('v', {'titleAr': 'زيارة البابا', 'titleEn': "The Pope's visit", 'descEn': 'First pastoral visit', 'year': 2025}),
      Milestone.fromMap('h', {'titleAr': 'محطة مخفية', 'year': 1990}),
    ];

    test('are grounded when the section is on', () {
      final t = _build(milestones: ms);
      expect(t, contains('## Our story (milestones)'));
      expect(t, contains("- 2025: The Pope's visit (زيارة البابا): First pastoral visit"));
      expect(t, contains('- 1990: محطة مخفية'));
    });

    test('are left out when the section is off or there are none', () {
      expect(_build(milestones: ms, f: FeatureSettings.fromMap({'sections': {'milestones': false}})),
          isNot(contains('## Our story')));
      expect(_build(), isNot(contains('## Our story')));
    });
  });

  group('item details', () {
    test('details (clipped to 300 chars per language) and custom fields are grounded for enabled pages', () {
      final t = _build(d: _details());
      expect(t, contains('Details: Long details ${'d' * 287}…'));
      expect(t, contains('ت' * 300));
      expect(t, isNot(contains('ت' * 301)));
      expect(t, contains('Place (المكان): Main hall (القاعة الكبرى)'));
      // Every one of the 6 collections carries them.
      expect('Place (المكان): Main hall'.allMatches(t).length, 5); // + milestones below
      final withMs = _build(d: _details(), milestones: [Milestone.fromMap('x', {'titleAr': 'م', 'year': 2000, ..._details()})]);
      expect('Place (المكان): Main hall'.allMatches(withMs).length, 6);
    });

    test('a page that is not enabled adds nothing', () {
      // (Activities keep their own contactPhone field, grounded as before.)
      final t = _build(d: _details(enabled: false), activities: const []);
      expect(t, isNot(contains('Details:')));
      expect(t, isNot(contains('Main hall')));
      expect(t, isNot(contains('01011112222')));
      expect(t, isNot(contains('youtube.com/@channel-x')));
    });

    test('item contacts follow showContacts', () {
      final on = _build(d: _details());
      expect(on, contains('01011112222'));
      expect(on, contains('01033334444'));
      expect(on, contains('Call after vespers'));
      expect(on, contains('Phone 0366'));
      final off = _build(d: _details(contacts: false));
      for (final n in ['01011112222', '01033334444', 'Call after vespers', '0366']) {
        expect(off, isNot(contains(n)), reason: n);
      }
    });

    test('item links follow showSocials and the socials section', () {
      final links = [
        'chat.whatsapp.com/group-x', 'facebook.com/page-x', 'youtube.com/@channel-x', 'instagram.com/insta-x', //
        'forms.example.org/register-x', 'fb.example.org/choir',
      ];
      final on = _build(d: _details());
      for (final l in links) {
        expect(on, contains(l), reason: l);
      }
      expect(on, contains('Register: https://forms.example.org/register-x'));
      for (final off in [
        _build(d: _details(socials: false)),
        _build(d: _details(), f: FeatureSettings.fromMap({'sections': {'socials': false}})),
      ]) {
        for (final l in links) {
          expect(off, isNot(contains(l)), reason: l);
        }
      }
      // Without detail fields the activity link is still grounded (as before).
      expect(_build(), contains('Link: https://fb.example.org/choir'));
    });

    test('never carries image or gallery data', () {
      final t = _build(d: _details(), milestones: [Milestone.fromMap('x', {'titleAr': 'م', ..._details()})]);
      for (final s in ['GALLERY-URL', 'GALLERY-ALT', 'GALLERY-MEDIA-ID', 'COVER-MEDIA-ID', 'COVER-ALT', 'img.example.org']) {
        expect(t, isNot(contains(s)), reason: s);
      }
    });

    test('documents without detail fields ground exactly as before', () {
      final m = Meeting.fromMap('m', {
        'stage': 'youth',
        'nameAr': 'اجتماع',
        'facebookUrl': 'https://facebook.com/m',
        'whatsappUrl': 'https://chat.whatsapp.com/m',
      });
      final t = _build(meetings: [m]);
      expect(t, contains('- اجتماع [youth]: no fixed day (ask the church) ; Facebook https://facebook.com/m; WhatsApp https://chat.whatsapp.com/m'));
    });

    test('custom-field titles and values are clipped per language', () {
      final d = {
        ..._details(),
        'extraFields': [
          {'titleAr': 'ع' * 150, 'titleEn': 'T' * 150, 'valueAr': 'ق' * 2000, 'valueEn': 'V' * 2000},
        ],
      };
      final t = _build(d: d, meetings: const [], activities: const []);
      expect(t, contains('${'T' * 100}…'));
      expect(t, isNot(contains('T' * 101)));
      expect(t, contains('${'V' * 300}…'));
      expect(t, isNot(contains('V' * 301)));
      expect(t, isNot(contains('ق' * 301)));
    });
  });

  group('custom section and page topics (P2-29)', () {
    final cats = [
      CustomCategory.fromMap('c-vis', {
        'slug': 'scouts',
        'nameAr': 'الكشافة',
        'nameEn': 'Scouts',
        'visible': true,
      }),
      CustomCategory.fromMap('c-hid', {
        'slug': 'hidden-cat',
        'nameAr': 'قسم مخفي',
        'nameEn': 'Hidden Category',
        'visible': false,
      }),
      CustomCategory.fromMap('c-bad', {
        'slug': 'INVALID SLUG',
        'nameAr': 'قسم غير صالح',
        'nameEn': 'Bad Slug Category',
        'visible': true,
      }),
    ];
    final pages = [
      CustomPage.fromMap('p-vis', {
        'slug': 'building-fund',
        'titleAr': 'صندوق المبنى',
        'titleEn': 'Building Fund',
        'visible': true,
      }),
      CustomPage.fromMap('p-hid', {
        'slug': 'draft-page',
        'titleAr': 'صفحة مسودة',
        'titleEn': 'Draft Page',
        'visible': false,
      }),
      CustomPage.fromMap('p-bad', {
        'slug': 'Bad Slug!',
        'titleAr': 'صفحة غير صالحة',
        'titleEn': 'Invalid Slug Page',
        'visible': true,
      }),
    ];

    String allowedTopicsBlock(String prompt) {
      final start = prompt.indexOf('Allowed topics:');
      final end = prompt.indexOf('If a question is about anything else');
      expect(start, isNonNegative);
      expect(end, greaterThan(start));
      return prompt.substring(start, end);
    }

    test('visible usable custom sections and pages appear in Allowed topics; hidden/unusable do not', () {
      final topics = allowedTopicsBlock(_build(categories: cats, pages: pages));
      expect(topics, contains('- Scouts (الكشافة)'));
      expect(topics, contains('- Building Fund (صندوق المبنى)'));
      expect(topics, isNot(contains('Hidden Category')));
      expect(topics, isNot(contains('قسم مخفي')));
      expect(topics, isNot(contains('Bad Slug Category')));
      expect(topics, isNot(contains('Draft Page')));
      expect(topics, isNot(contains('صفحة مسودة')));
      expect(topics, isNot(contains('Invalid Slug Page')));
    });

    test('switched-off customSections or customPages omit their topic names from Allowed topics', () {
      final onlyPages = allowedTopicsBlock(_build(
        f: FeatureSettings.fromMap({'sections': {'customSections': false}}),
        categories: cats,
        pages: pages,
      ));
      expect(onlyPages, isNot(contains('Scouts')));
      expect(onlyPages, contains('- Building Fund (صندوق المبنى)'));

      final onlySections = allowedTopicsBlock(_build(
        f: FeatureSettings.fromMap({'sections': {'customPages': false}}),
        categories: cats,
        pages: pages,
      ));
      expect(onlySections, contains('- Scouts (الكشافة)'));
      expect(onlySections, isNot(contains('Building Fund')));
    });

    test('empty or all-hidden custom content leaves Allowed topics identical to baseline', () {
      final baseline = _build();
      final onlyHidden = _build(
        categories: [cats[1], cats[2]],
        pages: [pages[1], pages[2]],
      );
      expect(onlyHidden, equals(baseline));
    });

    test('excludes unscheduled and expired custom pages and entries from prompt (#164)', () {
      final now = DateTime.utc(2026, 12, 5, 10, 0);
      final schedEntries = [
        CategoryEntry(
          id: 'e-live',
          categoryId: 'c-vis',
          titleAr: 'نشاط جاري',
          titleEn: 'Live Activity',
          startsAt: DateTime.utc(2026, 12, 1),
          endsAt: DateTime.utc(2026, 12, 10),
        ),
        CategoryEntry(
          id: 'e-future',
          categoryId: 'c-vis',
          titleAr: 'نشاط مؤجل',
          titleEn: 'Future Activity',
          startsAt: DateTime.utc(2026, 12, 6),
        ),
      ];
      final schedPages = [
        CustomPage(
          id: 'p-live',
          slug: 'live-p',
          titleAr: 'صفحة جارية',
          titleEn: 'Live Page',
          startsAt: DateTime.utc(2026, 12, 1),
          endsAt: DateTime.utc(2026, 12, 10),
        ),
        CustomPage(
          id: 'p-expired',
          slug: 'expired-p',
          titleAr: 'صفحة منتهية',
          titleEn: 'Expired Page',
          endsAt: DateTime.utc(2026, 12, 4),
        ),
      ];
      final prompt = buildAssistantInstruction(AssistantPromptData(
        settings: const ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'ع', addressEn: 'A'),
        liturgies: const [],
        seasons: const [],
        meetings: const [],
        activities: const [],
        facilities: const [],
        now: now,
        categories: [cats[0]],
        entries: schedEntries,
        pages: schedPages,
      ));
      expect(prompt, contains('Live Activity'));
      expect(prompt, contains('Live Page'));
      expect(prompt, isNot(contains('Future Activity')));
      expect(prompt, isNot(contains('Expired Page')));
    });
  });

  group('golden matrix & report-only Stopwatch (PR 8.2b)', () {
    final seed = SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);

    String sha(String s) => sha256.convert(utf8.encode(s)).toString();

    String buildSeed({
      required DateTime now,
      bool mentionUnconfirmed = false,
      FeatureSettings? features,
    }) =>
        buildAssistantInstruction(AssistantPromptData(
          settings: seed.settings,
          liturgies: seed.liturgies,
          seasons: seed.seasons,
          meetings: seed.list('meetings', Meeting.fromMap),
          activities: seed.list('activities', Activity.fromMap),
          facilities: seed.list('facilities', Facility.fromMap),
          now: now,
          features: features ?? seed.features,
          alerts: seed.alerts,
          priests: seed.list('priests', Priest.fromMap, sort: (a, b) => a.order.compareTo(b.order)),
          saints: seed.saints,
          milestones: seed.milestones,
          assistant: AssistantSettings(mentionUnconfirmed: mentionUnconfirmed),
        ));

    test('byte-for-byte golden hashes across seed, seasons, sections, and mentionUnconfirmed', () {
      final allOff = FeatureSettings.fromMap({
        'sections': {
          for (final s in Sections.all) s: false,
        },
      });
      final cases = <String, String>{
        'seed_regular_unconfirmed_on': buildSeed(now: CairoTime.at(2026, 11, 2, 600), mentionUnconfirmed: true),
        'seed_regular_unconfirmed_off': buildSeed(now: CairoTime.at(2026, 11, 2, 600), mentionUnconfirmed: false),
        'seed_replacing_nativity': buildSeed(now: CairoTime.at(2027, 1, 6, 720), mentionUnconfirmed: true),
        'seed_additive_revival': buildSeed(now: CairoTime.at(2027, 1, 20, 720), mentionUnconfirmed: false),
        'seed_sections_all_off': buildSeed(now: CairoTime.at(2026, 11, 2, 600), features: allOff),
      };
      const expected = <String, String>{
        'seed_regular_unconfirmed_on': '66a207f7100f24c1e493183ac629b0c46f4315d1e71d247770c92c059e8e8c72',
        'seed_regular_unconfirmed_off': '161429bea760c01e25d31eb84535dd9c45993a4fc25db703bc0b6e2b9980a0d0',
        // PR-24.2: 2027-01-06 is Nativity Paramoun/Fast, so effectiveOff pauses weddings in the prompt.
        'seed_replacing_nativity': '3d2490452d5a540e3c89cddf051309fef7998123bb8e795d91357e976233540b',
        'seed_additive_revival': '3486de7d91eba0109797aee180622b36c5ff48d34eca6d64590f025ef3a4658f',
        'seed_sections_all_off': '74a398d43cb04380036959f6d7eb9e78690d71c78393f1947541ac940e2ae411',
      };
      expect({for (final e in cases.entries) e.key: sha(e.value)}, expected);
      expect(cases['seed_regular_unconfirmed_on'], contains('[UNCONFIRMED] '));
      expect(cases['seed_regular_unconfirmed_off'], isNot(contains('[UNCONFIRMED] ')));
    });

    test('expanded golden matrix covers every _append* helper (12 total origin/main hashes)', () {
      final expanded = <String, String>{
        'empty_data': buildAssistantInstruction(AssistantPromptData(
          settings: const ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: '', addressEn: ''),
          liturgies: const [],
          seasons: const [],
          meetings: const [],
          activities: const [],
          facilities: const [],
          now: CairoTime.at(2026, 11, 2, 600),
        )),
        'overnight_and_sorting': _overnightAndSortingPrompt(),
        'offToday_hidesToday_and_exceptions': _offTodayAndExceptionsPrompt(),
        'active_and_announced_empty_replacing': _activeAndAnnouncedPrompt(),
        'custom_topics_and_content_unconfirmed_on': _customTopicsAndContentPrompt(_build),
        'contacts_alerts_community_unconfirmed_on': _communityPrompt(mentionUnconfirmed: true),
        'contacts_alerts_community_unconfirmed_off': _communityPrompt(mentionUnconfirmed: false),
      };
      const expected = <String, String>{
        'empty_data': 'bc34c23cf60396b180e60cd1812a88a1160a3c1e5c5e9e31ff95cbefc932153a',
        'overnight_and_sorting': '6776b6986cb3cdb75b808891ba924da6c3990d5d51b5ad3fc5dd585f94630ae3',
        'offToday_hidesToday_and_exceptions': '9aa2e6e4ff06566f4ac09157a52a5c9103feeb373247fef82bf42287bb2f2ed5',
        'active_and_announced_empty_replacing': '86352b68fda7d248af6dd6ed8fa21fb1b78c48905a6238a5ca8924e3950c3571',
        'custom_topics_and_content_unconfirmed_on': '1129793be2f759cac29c486d6ac20fd56ffc4acd443557d9abe49403b734131d',
        // PR-24.2: effectiveContactSettings strips wedding from occasions when weddingBookingOff is true.
        'contacts_alerts_community_unconfirmed_on': 'c75f3e70c31bfde32a0c3489f786036b08eb5d5c7922af195c6ffda42a5b0be7',
        'contacts_alerts_community_unconfirmed_off': '2f84554dbced56b797c3779fb0c40dd8d7f3e593a763acca401b6a22fec696b2',
      };
      expect({for (final e in expanded.entries) e.key: sha(e.value)}, expected);
    });

    test('applies effectiveContactSettings and active fasting season parity in prompt', () {
      const legacyHidden = ContactSettings([
        ContactCategory(
          slot: 'c2',
          labelAr: 'حجز قاعة',
          labelEn: 'Hall booking',
          kind: ContactKinds.booking,
          on: false,
          subtypes: [
            ContactSubtype(ContactSettings.weddingSubtype, 'فرح', 'Wedding'),
            ContactSubtype(ContactSettings.condolenceSubtype, 'عزاء', 'Condolence'),
          ],
        ),
      ]);
      final marian = Season(
        id: 'm1',
        key: 'marian',
        nameAr: 'صوم السيدة العذراء',
        nameEn: 'St. Mary Fast',
        startsAt: CairoTime.at(2026, 10, 1).toUtc(),
        endsAt: CairoTime.at(2026, 10, 15).toUtc(),
        active: true,
      );
      final duringMarian = CairoTime.at(2026, 10, 8, 12 * 60).toUtc();

      final prompt = buildAssistantInstruction(AssistantPromptData(
        settings: _settings,
        liturgies: const [],
        seasons: [marian],
        meetings: const [],
        activities: const [],
        facilities: const [],
        contact: legacyHidden,
        now: duringMarian,
      ));
      expect(prompt, contains('occasions: Condolence (عزاء)'));
      expect(prompt, isNot(contains('occasions: Wedding (فرح)')));
      expect(prompt, contains('Wedding (فرح) hall bookings are NOT accepted'));
    });

    test('admin-authored literal [UNCONFIRMED] text is preserved when mentionUnconfirmed is false', () {
      final out = buildAssistantInstruction(AssistantPromptData(
        settings: _settings,
        liturgies: const [],
        seasons: const [],
        meetings: const [],
        activities: const [],
        facilities: const [],
        now: CairoTime.at(2026, 11, 2, 600),
        assistant: const AssistantSettings(
          instructions: 'Admin note with [UNCONFIRMED] literal marker',
          mentionUnconfirmed: false,
        ),
      ));
      expect(out, contains('Admin note with [UNCONFIRMED] literal marker'));
    });

    test('report-only 1000x Stopwatch benchmark on full seed', () {
      final now = CairoTime.at(2027, 1, 6, 720);
      buildSeed(now: now, mentionUnconfirmed: false);
      final sw = Stopwatch()..start();
      var totalLen = 0;
      for (var i = 0; i < 1000; i++) {
        totalLen += buildSeed(now: now, mentionUnconfirmed: false).length;
      }
      sw.stop();
      // ignore: avoid_print
      print('STOPWATCH 1000x buildAssistantInstruction: ${sw.elapsedMilliseconds} ms (totalLen=$totalLen)');
      expect(totalLen, greaterThan(0));
    });
  });

  group('prompt compaction & fact retention (PR 8.F2)', () {
    final seed = SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);

    String buildWithSeasons(List<Season> seasons, {DateTime? now, List<Liturgy> liturgies = const []}) =>
        buildAssistantInstruction(AssistantPromptData(
          settings: _settings,
          liturgies: liturgies,
          seasons: seasons,
          meetings: const [],
          activities: const [],
          facilities: const [],
          now: now ?? CairoTime.at(2027, 1, 6, 720),
        ));

    String holySeasonsSection(String prompt) {
      final start = prompt.indexOf('## Holy seasons');
      if (start == -1) return '';
      final next = prompt.indexOf('\n## ', start + 1);
      return next == -1 ? prompt.substring(start) : prompt.substring(start, next);
    }

    test('measures char/byte/token counts across golden matrix', () {
      final matrix = _compactionMatrix(seed, buildWithSeasons);
      for (final e in matrix.entries) {
        final bytes = utf8.encode(e.value).length;
        final estTokens = (bytes / 4).ceil();
        // ignore: avoid_print
        print('PROMPT_METRICS ${e.key}: chars=${e.value.length} bytes=$bytes estTokens=$estTokens');
      }
      expect(matrix.length, 5);
    });

    test('compacts day-bound timestamps to YYYY-MM-DD and omits ISO T...Z clutter', () {
      final out = buildWithSeasons([
        Season(
          id: 'rb',
          key: 'nativity',
          nameAr: 'عيد الميلاد',
          nameEn: 'Nativity',
          startsAt: CairoTime.at(2027, 1, 6),
          endsAt: CairoTime.at(2027, 1, 7, 23 * 60 + 59),
          replacesRegular: true,
          active: true,
        ),
      ], liturgies: [
        Liturgy.fromMap('rb1', {'nameAr': 'قداس', 'nameEn': 'Mass', 'type': 'mass', 'seasonKey': 'nativity', 'date': '2027-01-06', 'start': '19:00', 'end': '21:00'}),
      ]);
      final hs = holySeasonsSection(out);
      expect(hs, allOf(contains('2027-01-06 -> 2027-01-07'), contains('[REPLACES regular schedule]'), contains('[ACTIVE NOW]')));
      expect(hs, isNot(matches(RegExp(r'\d{4}-\d{2}-\d{2}T\d{2}:\d{2}'))));
    });

    test('preserves HH:mm Cairo bounds for non-midnight ADR-051 feast-night windows', () {
      final out = buildWithSeasons([
        Season(
          id: 'af',
          key: 'nayrouz',
          nameAr: 'النيروز',
          nameEn: 'Nayrouz',
          startsAt: CairoTime.at(2027, 9, 11, 18 * 60),
          endsAt: CairoTime.at(2027, 9, 11, 22 * 60),
          replacesRegular: false,
          active: true,
          replaceDates: const ['2027-09-11'],
        ),
      ], now: CairoTime.at(2027, 9, 11, 19 * 60), liturgies: [
        Liturgy.fromMap('af1', {
          'nameAr': 'تسبحة النيروز',
          'nameEn': 'Nayrouz Praises',
          'type': 'vespers',
          'seasonKey': 'nayrouz',
          'date': '2027-09-11',
          'start': '19:00',
          'end': '21:00',
        }),
      ]);
      final hs = holySeasonsSection(out);
      expect(hs, contains('2027-09-11 18:00 -> 2027-09-11 22:00'));
      expect(hs, contains('On 2027-09-11 this season REPLACES the regular services that start inside its window (2027-09-11 18:00 -> 2027-09-11 22:00; feast night)'));
      expect(hs, isNot(matches(RegExp(r'\d{4}-\d{2}-\d{2}T\d{2}:\d{2}'))));
    });

    test('preserves 00:00 on end bounds and 23:59 on start bounds', () {
      final out = buildWithSeasons([
        Season(
          id: 'eb',
          key: 'nativity',
          nameAr: 'عيد الميلاد',
          nameEn: 'Nativity',
          startsAt: CairoTime.at(2027, 1, 6, 23 * 60 + 59),
          endsAt: CairoTime.at(2027, 1, 8),
          replacesRegular: true,
          active: true,
        ),
      ], now: CairoTime.at(2027, 1, 7, 12 * 60));
      final hs = holySeasonsSection(out);
      expect(hs, contains('2027-01-06 23:59 -> 2027-01-08 00:00 (exclusive)'));
    });

    test('formats exclusive midnight endsAt inclusively in Current church season including year rollback', () {
      final holyWeek = buildWithSeasons([
        Season(
          id: 'hw',
          key: 'holy_week',
          nameAr: 'أسبوع الآلام',
          nameEn: 'Holy Week',
          startsAt: CairoTime.at(2026, 4, 5),
          endsAt: CairoTime.at(2026, 4, 12),
          replacesRegular: true,
          active: true,
        ),
      ], now: CairoTime.at(2026, 4, 8, 12 * 60));
      final yearRollback = buildWithSeasons([
        Season(
          id: 'yr',
          key: 'nativity_fast',
          nameAr: 'صوم الميلاد',
          nameEn: 'Nativity Fast',
          startsAt: CairoTime.at(2026, 12, 25),
          endsAt: CairoTime.at(2027, 1, 1),
          replacesRegular: false,
          active: true,
        ),
      ], now: CairoTime.at(2026, 12, 28, 12 * 60));
      expect(holyWeek, contains('Current church season: Holy Week (أسبوع الآلام) (2026-04-05 -> 2026-04-11).'));
      expect(yearRollback, contains('Current church season: Nativity Fast (صوم الميلاد) (2026-12-25 -> 2026-12-31).'));
    });

    test('handles Cairo April DST spring-forward 01:00 EEST day-start for start and exclusive end bounds', () {
      final seasons = [
        Season(
          id: 'dst-end',
          key: 'bright_week',
          nameAr: 'أسبوع القيامة',
          nameEn: 'Bright Week',
          startsAt: CairoTime.at(2026, 4, 20),
          endsAt: CairoTime.at(2026, 4, 24),
          replacesRegular: false,
          active: true,
        ),
        Season(
          id: 'dst-start',
          key: 'pentecost',
          nameAr: 'الخماسين',
          nameEn: 'Holy Fifty',
          startsAt: CairoTime.at(2026, 4, 24),
          endsAt: CairoTime.at(2026, 4, 30, 23 * 60 + 59),
          replacesRegular: false,
          replaceWeekdays: const [5],
          active: true,
        ),
      ];
      final liturgies = [
        Liturgy.fromMap('p1', {
          'nameAr': 'قداس الجمعة',
          'nameEn': 'Friday Liturgy',
          'type': 'mass',
          'seasonKey': 'pentecost',
          'weekday': 5,
          'start': '08:00',
          'end': '10:00',
        }),
      ];
      final beforeDst = buildWithSeasons(seasons, now: CairoTime.at(2026, 4, 22, 12 * 60), liturgies: liturgies);
      final afterDst = buildWithSeasons(seasons, now: CairoTime.at(2026, 4, 25, 12 * 60), liturgies: liturgies);
      expect(
        beforeDst,
        allOf(
          contains('Current church season: Bright Week (أسبوع القيامة) (2026-04-20 -> 2026-04-23).'),
          contains('Next upcoming season: Holy Fifty (الخماسين), starts 2026-04-24 (in 2 days).'),
        ),
      );
      expect(
        afterDst,
        allOf(
          contains('Current church season: Holy Fifty (الخماسين) (2026-04-24 -> 2026-04-30).'),
          contains('### Holy Fifty (الخماسين) 2026-04-24 -> 2026-04-30'),
          contains('(2026-04-24 -> 2026-04-30; weekday-shifted fast)'),
          isNot(contains('2026-04-24 01:00')),
        ),
      );
    });

    test('preserves HH:mm for non-midnight feast-night and 23:59 start bounds in season summary', () {
      final out = buildWithSeasons([
        Season(
          id: 'fn',
          key: 'nayrouz',
          nameAr: 'عيد النيروز',
          nameEn: 'Nayrouz',
          startsAt: CairoTime.at(2027, 9, 11, 18 * 60),
          endsAt: CairoTime.at(2027, 9, 11, 22 * 60),
          replacesRegular: false,
          active: true,
        ),
        Season(
          id: 'late-start',
          key: 'cross',
          nameAr: 'عيد الصليب',
          nameEn: 'Feast of the Cross',
          startsAt: CairoTime.at(2027, 9, 12, 23 * 60 + 59),
          endsAt: CairoTime.at(2027, 9, 14, 23 * 60 + 59),
          replacesRegular: false,
          active: true,
        ),
      ], now: CairoTime.at(2027, 9, 11, 19 * 60));
      expect(
        out,
        allOf(
          contains('Current church season: Nayrouz (عيد النيروز) (2027-09-11 18:00 -> 2027-09-11 22:00).'),
          contains('Next upcoming season: Feast of the Cross (عيد الصليب), starts 2027-09-12 23:59 (in 1 day).'),
        ),
      );
    });

    test('emits only bounded-replace rule prose when only bounded-replace seasons exist', () {
      final boundedOnly = holySeasonsSection(buildWithSeasons([
        Season(
          id: 'rb',
          key: 'nativity',
          nameAr: 'عيد الميلاد',
          nameEn: 'Nativity',
          startsAt: CairoTime.at(2027, 1, 6),
          endsAt: CairoTime.at(2027, 1, 7, 23 * 60 + 59),
          replacesRegular: true,
          active: true,
        ),
      ], liturgies: [
        Liturgy.fromMap('rb1', {'nameAr': 'قداس', 'nameEn': 'Mass', 'type': 'mass', 'seasonKey': 'nativity', 'date': '2027-01-06', 'start': '19:00', 'end': '21:00'}),
      ]));
      expect(boundedOnly, allOf(contains('A season marked [REPLACES regular schedule] replaces'), contains('Services today and the next 7 days')));
      expect(boundedOnly, isNot(contains('A season marked [REPLACES regular schedule on its service days]')));
      expect(boundedOnly, isNot(contains('A season marked [ADDITIVE]')));
    });

    test('emits only additive rule prose when only additive seasons exist', () {
      final additiveOnly = holySeasonsSection(buildWithSeasons([
        Season(
          id: 'ad',
          key: 'revival',
          nameAr: 'نهضة',
          nameEn: 'Revival',
          startsAt: CairoTime.at(2027, 1, 6),
          endsAt: CairoTime.at(2027, 1, 10, 23 * 60 + 59),
          replacesRegular: false,
          active: true,
        ),
      ], liturgies: [
        Liturgy.fromMap('ad1', {
          'nameAr': 'تسبحة',
          'nameEn': 'Praises',
          'type': 'vespers',
          'seasonKey': 'revival',
          'weekday': 3,
          'start': '19:00',
          'end': '21:00',
        }),
      ]));
      expect(additiveOnly, contains('A season marked [ADDITIVE]'));
      expect(additiveOnly, isNot(contains('A season marked [REPLACES regular schedule] replaces')));
      expect(additiveOnly, isNot(contains('A season marked [REPLACES regular schedule on its service days]')));
    });

    test('emits only unbounded-replace rule prose when only unbounded-replace seasons exist', () {
      final unboundedOnly = holySeasonsSection(buildWithSeasons([
        Season(id: 'ru', key: 'unbounded', nameAr: 'صوم', nameEn: 'Fast', replacesRegular: true, active: true),
      ], liturgies: [
        Liturgy.fromMap('ru1', {
          'nameAr': 'قداس',
          'nameEn': 'Mass',
          'type': 'mass',
          'seasonKey': 'unbounded',
          'weekday': 3,
          'start': '07:00',
          'end': '09:00',
        }),
      ]));
      expect(unboundedOnly, contains('A season marked [REPLACES regular schedule on its service days]'));
      expect(unboundedOnly, isNot(contains('A season marked [REPLACES regular schedule] replaces')));
      expect(unboundedOnly, isNot(contains('A season marked [ADDITIVE]')));
    });
  });

  _registerMeetingsPauseTests();
}

Map<String, String> _compactionMatrix(
  SeedData seed,
  String Function(List<Season> seasons, {DateTime? now, List<Liturgy> liturgies}) buildWithSeasons,
) =>
    <String, String>{
      'no_seasons': buildWithSeasons(const []),
      'replacing_bounded': buildWithSeasons([
        Season(
          id: 'rb',
          key: 'nativity',
          nameAr: 'عيد الميلاد',
          nameEn: 'Nativity',
          startsAt: CairoTime.at(2027, 1, 6),
          endsAt: CairoTime.at(2027, 1, 7, 23 * 60 + 59),
          replacesRegular: true,
          active: true,
        ),
      ]),
      'replacing_unbounded': buildWithSeasons([
        Season(id: 'ru', key: 'unbounded', nameAr: 'صوم', nameEn: 'Fast', replacesRegular: true, active: true),
      ], liturgies: [
        Liturgy.fromMap('sl1', {
          'nameAr': 'قداس',
          'nameEn': 'Mass',
          'type': 'mass',
          'seasonKey': 'unbounded',
          'weekday': 3,
          'start': '07:00',
          'end': '09:00',
        }),
      ]),
      'additive_feast_night': buildWithSeasons([
        Season(
          id: 'af',
          key: 'nayrouz',
          nameAr: 'النيروز',
          nameEn: 'Nayrouz',
          startsAt: CairoTime.at(2027, 9, 11, 18 * 60),
          endsAt: CairoTime.at(2027, 9, 11, 22 * 60),
          replacesRegular: false,
          active: true,
          replaceDates: const ['2027-09-11'],
        ),
      ], now: CairoTime.at(2027, 9, 11, 19 * 60), liturgies: [
        Liturgy.fromMap('af1', {
          'nameAr': 'تسبحة النيروز',
          'nameEn': 'Nayrouz Praises',
          'type': 'vespers',
          'seasonKey': 'nayrouz',
          'date': '2027-09-11',
          'start': '19:00',
          'end': '21:00',
        }),
      ]),
      'full_seed_nativity': buildAssistantInstruction(AssistantPromptData(
        settings: seed.settings,
        liturgies: seed.liturgies,
        seasons: seed.seasons,
        meetings: seed.list('meetings', Meeting.fromMap),
        activities: seed.list('activities', Activity.fromMap),
        facilities: seed.list('facilities', Facility.fromMap),
        now: CairoTime.at(2027, 1, 6, 720),
        features: seed.features,
        alerts: seed.alerts,
        priests: seed.list('priests', Priest.fromMap, sort: (a, b) => a.order.compareTo(b.order)),
        saints: seed.saints,
        milestones: seed.milestones,
      )),
    };

String _overnightAndSortingPrompt() => buildAssistantInstruction(AssistantPromptData(
      settings: _settings,
      liturgies: [
        Liturgy.fromMap('reg-overnight', {
          'nameAr': 'تسبحة', 'nameEn': 'Praises', 'type': 'vespers',
          'weekday': 1, 'start': '23:00', 'end': '01:00', 'order': 3,
        }),
        Liturgy.fromMap('reg-early', {
          'nameAr': 'قداس ١', 'nameEn': 'Mass 1', 'type': 'mass',
          'weekday': 1, 'start': '07:00', 'end': '09:00', 'order': 2,
        }),
        Liturgy.fromMap('reg-early-2', {
          'nameAr': 'قداس ٢', 'nameEn': 'Mass 2', 'type': 'mass',
          'weekday': 1, 'start': '07:00', 'end': '08:30', 'order': 1,
        }),
        Liturgy.fromMap('one-1', {
          'nameAr': 'صلاة ١', 'nameEn': 'Prayer 1', 'type': 'mass',
          'date': '2026-11-02', 'start': '18:00', 'end': '20:00', 'order': 2, 'sample': true,
        }),
        Liturgy.fromMap('one-2', {
          'nameAr': 'صلاة ٢', 'nameEn': 'Prayer 2', 'type': 'mass',
          'date': '2026-11-02', 'start': '18:00', 'end': '19:30', 'order': 1,
        }),
      ],
      seasons: const [],
      meetings: const [],
      activities: const [],
      facilities: const [],
      now: CairoTime.at(2026, 11, 2, 23 * 60),
      assistant: const AssistantSettings(mentionUnconfirmed: true),
    ));

String _offTodayAndExceptionsPrompt() => buildAssistantInstruction(AssistantPromptData(
      settings: _settings,
      liturgies: [
        Liturgy.fromMap('reg-wed', {
          'nameAr': 'قداس الأربعاء', 'nameEn': 'Wed Mass', 'type': 'mass',
          'weekday': 3, 'start': '07:00', 'end': '09:00', 'sample': false,
        }),
        Liturgy.fromMap('s1-wed', {
          'nameAr': 'قداس النهضة', 'nameEn': 'Revival Mass', 'type': 'mass',
          'seasonKey': 's1', 'weekday': 3, 'start': '07:00', 'end': '09:00',
          'sample': true, 'replacesDay': true,
        }),
        Liturgy.fromMap('s2-wed', {
          'nameAr': 'قداس العيد', 'nameEn': 'Feast Mass', 'type': 'mass',
          'seasonKey': 's2', 'weekday': 3, 'start': '07:00', 'end': '09:00',
          'sample': false,
        }),
      ],
      seasons: [
        Season(
          id: 's1', key: 's1', nameAr: 'نهضة', nameEn: 'Revival',
          startsAt: DateTime.utc(2027, 1, 19), endsAt: DateTime.utc(2027, 1, 22, 23),
          replacesRegular: false, active: true, replaceDates: const ['2027-01-21'],
        ),
        Season(
          id: 's2', key: 's2', nameAr: 'عيد', nameEn: 'Feast',
          startsAt: DateTime.utc(2027, 1, 20), endsAt: DateTime.utc(2027, 1, 20, 23),
          replacesRegular: true, active: true,
        ),
      ],
      meetings: const [],
      activities: const [],
      facilities: const [],
      now: CairoTime.at(2027, 1, 20, 600),
      assistant: const AssistantSettings(mentionUnconfirmed: true),
    ));

String _activeAndAnnouncedPrompt() => buildAssistantInstruction(AssistantPromptData(
      settings: _settings,
      liturgies: const [],
      seasons: [
        Season(
          id: 's-empty', key: 's-empty', nameAr: 'أسبوع', nameEn: 'Week',
          startsAt: DateTime.utc(2026, 11, 1), endsAt: DateTime.utc(2026, 11, 5),
          replacesRegular: true, active: true,
        ),
        Season(
          id: 's-ann', key: 's-ann', nameAr: 'صوم قادم', nameEn: 'Upcoming Fast',
          announceFrom: DateTime.utc(2026, 11, 1),
          startsAt: DateTime.utc(2026, 11, 10), endsAt: DateTime.utc(2026, 11, 20),
          replacesRegular: false, active: true,
        ),
      ],
      meetings: const [],
      activities: const [],
      facilities: const [],
      now: CairoTime.at(2026, 11, 2, 600),
    ));

String _customTopicsAndContentPrompt(
  String Function({
    Map<String, dynamic> d,
    List<CustomCategory> categories,
    List<CustomPage> pages,
  }) build,
) =>
    build(
      d: _details(),
      categories: [
        CustomCategory.fromMap('c1', {
          'slug': 'scouts', 'nameAr': 'الكشافة', 'nameEn': 'Scouts',
          'visible': true, 'introAr': 'مقدمة', 'introEn': 'Intro',
        }),
      ],
      pages: [
        CustomPage.fromMap('p1', {
          'slug': 'fund', 'titleAr': 'تبرعات', 'titleEn': 'Fund', 'visible': true,
          'blocks': [
            {'type': 'heading', 'textAr': 'عنوان', 'textEn': 'Heading'},
            {'type': 'text', 'textAr': 'نص', 'textEn': 'Body'},
            {'type': 'list', 'listItems': [{'ar': 'بند', 'en': 'Item'}]},
            {'type': 'details', 'details': {'summaryAr': 'ملخص', 'summaryEn': 'Sum', 'bodyAr': 'تفصيل', 'bodyEn': 'Det'}},
            {'type': 'donation', 'account': '123', 'instapay': 'church@instapay', 'wallet': '010', 'textAr': 'تبرع', 'textEn': 'Donate'},
            {'type': 'link', 'textAr': 'رابط', 'textEn': 'Link', 'url': 'https://example.org'},
          ],
        }),
      ],
    );

String _communityPrompt({required bool mentionUnconfirmed}) => buildAssistantInstruction(AssistantPromptData(
      settings: const ChurchSettings(
        nameAr: 'كنيسة مكسيموس', nameEn: 'St. Maximus Church',
        addressAr: 'شارع ٤٥', addressEn: 'Street 45',
        transportAr: 'مواصلات العصافرة', transportEn: 'Asafra bus',
        mapsUrl: 'https://maps.example.org/church',
        phones: [PhoneEntry(labelAr: 'المكتب', labelEn: 'Office', number: '035368888')],
        whatsapp: '01000000000', facebook: 'https://fb.com/church',
        youtube: 'https://yt.com/church', whatsappChannel: 'https://wa.com/channel',
        instagram: 'https://ig.com/church', bishopAr: 'الأنبا إرميا',
        bishopEn: 'Anba Jeremiah', historyAr: 'تاريخ الكنيسة', historyEn: 'Church history',
      ),
      liturgies: const [],
      seasons: const [],
      meetings: [Meeting.fromMap('m1', {'stage': 'youth', 'nameAr': 'شباب', 'nameEn': 'Youth', 'weekday': 5, 'start': '19:00', 'end': '20:30', 'sample': true, 'validUntil': '2026-12-31'})],
      activities: [Activity.fromMap('a1', {'titleAr': 'كورال', 'titleEn': 'Choir', 'descAr': 'وصف', 'descEn': 'Desc', 'sample': true})],
      facilities: [Facility.fromMap('f1', {'nameAr': 'حضانة', 'nameEn': 'Nursery', 'descAr': 'وصف', 'descEn': 'Desc', 'hoursAr': '٩-٢', 'hoursEn': '9-2', 'sample': true})],
      priests: [
        Priest.fromMap('p1', {'name': 'أبونا مرقس', 'nameEn': 'Fr. Mark', 'rank': 'hegumen', 'sample': true}),
        Priest.fromMap('p2', {'name': 'أبونا بطرس', 'nameEn': 'Fr. Peter', 'rank': 'presbyter', 'departed': true, 'departedDate': '2020-01-01', 'sample': true}),
      ],
      saints: [Saint.fromMap('sa1', {'nameAr': 'الأنبا موسى', 'nameEn': 'St. Moses', 'feastCopticAr': '٢٤ بؤونة', 'feastCopticEn': '24 Paoni'})],
      milestones: [Milestone.fromMap('mi1', {'titleAr': 'التأسيس', 'titleEn': 'Founding', 'year': 1980})],
      alerts: [Alert.fromMap('al1', {'titleAr': 'تنبيه', 'titleEn': 'Notice', 'bodyAr': 'تفاصيل', 'bodyEn': 'Details', 'link': 'https://example.org', 'active': true})],
      contact: const ContactSettings([
        ContactCategory(
          slot: 'b1', labelAr: 'حجز قاعة', labelEn: 'Hall', kind: ContactKinds.booking,
          subtypes: [
            ContactSubtype(ContactSettings.weddingSubtype, 'فرح', 'Wedding'),
            ContactSubtype('engagement', 'خطوبة', 'Engagement'),
          ],
        ),
      ]),
      features: FeatureSettings.fromMap({
        'today': {
          'topEvent': true, 'liveOn': true, 'liveUrl': 'https://yt.com/live',
          'liveLabelAr': 'قداس مباشر', 'liveLabelEn': 'Live Mass',
          'liveStartsAt': '2026-11-02T20:00:00Z', 'liveEndsAt': '2026-11-03T02:00:00Z',
        },
        'dayEvents': [{
          'id': 'ev1', 'titleAr': 'نهضة', 'titleEn': 'Revival', 'date': '2026-11-02',
          'endDate': '2026-11-04', 'start': '19:00', 'end': '21:00', 'speakerAr': 'أبونا',
          'speakerEn': 'Fr. Paul', 'topicAr': 'التوبة', 'topicEn': 'Repentance',
          'noteAr': 'ملاحظة', 'noteEn': 'Note', 'attachmentUrl': 'https://example.org/p.pdf',
          'link': '/mass-schedule', 'visible': true,
        }],
        'weddingBookingOff': true,
      }),
      now: CairoTime.at(2026, 11, 2, 23 * 60),
      assistant: AssistantSettings(mentionUnconfirmed: mentionUnconfirmed),
    ));

String _pauseMeetingsPrompt({
  required DateTime now,
  FeatureSettings f = FeatureSettings.defaults,
}) =>
    _build(
      now: now,
      f: f,
      meetings: [
        Meeting.fromMap('m-weekly', {
          'stage': 'youth',
          'nameAr': 'اجتماع الشباب',
          'nameEn': 'Youth Meeting',
          'weekday': 5,
          'start': '19:00',
          'end': '20:30',
        }),
        Meeting.fromMap('m-flex', {
          'stage': 'general',
          'nameAr': 'اجتماع عام',
          'nameEn': 'Open Meeting',
          'start': '18:00',
          'end': '19:00',
        }),
      ],
    );

void _registerMeetingsPauseTests() {
  group('meetings paused during Holy Week and hideMeetings presets', () {
    test('emits Holy Week paused directive across Palm Sunday through Bright Saturday without SeasonPreset', () {
      for (var day = 5; day <= 11; day++) {
        final prompt = _pauseMeetingsPrompt(now: CairoTime.at(2026, 4, day, 12 * 60));
        expect(
          prompt,
          allOf(
            contains('## Sunday school & meetings'),
            contains('paused during Holy Week (Cairo time).'),
            contains('Do not report regular weekly meeting times as active right now'),
            contains('/church-education'),
          ),
          reason: '2026-04-${day.toString().padLeft(2, '0')} should emit Holy Week pause directive',
        );
        expect(
          prompt,
          isNot(anyOf(contains('resume the following week'), contains('Youth Meeting'), contains('Open Meeting'))),
        );
      }
    });

    test('honors Cairo-time midnight boundaries before Palm Sunday and on Easter Sunday', () {
      expect(
        _pauseMeetingsPrompt(now: DateTime.utc(2026, 4, 4, 21, 59)),
        allOf(contains('Youth Meeting'), contains('Open Meeting'), isNot(contains('paused during Holy Week'))),
      );
      expect(
        _pauseMeetingsPrompt(now: DateTime.utc(2026, 4, 4, 22, 0)),
        allOf(
          contains('paused during Holy Week (Cairo time)'),
          isNot(contains('Youth Meeting')),
          isNot(contains('Open Meeting')),
        ),
      );
      expect(
        _pauseMeetingsPrompt(now: DateTime.utc(2026, 4, 11, 22, 0)),
        allOf(contains('Youth Meeting'), contains('Open Meeting'), isNot(contains('paused during Holy Week'))),
      );
    });

    test('suppresses active meetings when a hideMeetings SeasonPreset is active on raw FeatureSettings', () {
      final features = FeatureSettings.fromMap({
        'sections': {'meetings': true},
        'seasonPreset': {
          'seasonId': 's-revival',
          'seasonKey': 'revival',
          'options': ['hideMeetings'],
          'startsAt': '2026-11-01T00:00:00Z',
          'endsAt': '2026-11-10T00:00:00Z',
        },
      });
      final prompt = _pauseMeetingsPrompt(now: CairoTime.at(2026, 11, 2, 600), f: features);
      expect(
        prompt,
        allOf(
          contains('## Sunday school & meetings'),
          contains('paused for the active church season (Cairo time)'),
          contains('/church-education'),
        ),
      );
      expect(
        prompt,
        isNot(anyOf(contains('paused during Holy Week'), contains('Youth Meeting'), contains('Open Meeting'))),
      );
    });

    test('does not promise next-week resumption when Holy Week overlaps a hideMeetings preset', () {
      for (final endsAt in ['2026-04-30T00:00:00Z', null]) {
        final features = FeatureSettings.fromMap({
          'sections': {'meetings': true},
          'seasonPreset': {
            'seasonId': 's-extended',
            'seasonKey': 'holy_week',
            'options': ['hideMeetings'],
            'startsAt': '2026-04-05T00:00:00Z',
            'endsAt': ?endsAt,
          },
        });
        final prompt = _pauseMeetingsPrompt(now: CairoTime.at(2026, 4, 8, 600), f: features);
        expect(
          prompt,
          allOf(
            contains('## Sunday school & meetings'),
            contains('paused during Holy Week and the active church season (Cairo time)'),
            contains('/church-education'),
          ),
        );
        expect(
          prompt,
          isNot(anyOf(contains('resume the following week'), contains('Youth Meeting'), contains('Open Meeting'))),
        );
      }
    });

    test('keeps meetings section omitted when Sections.meetings is disabled during Holy Week', () {
      final features = FeatureSettings.fromMap({'sections': {'meetings': false}});
      final prompt = _pauseMeetingsPrompt(now: CairoTime.at(2026, 4, 8, 600), f: features);
      expect(prompt, isNot(contains('## Sunday school & meetings')));
      expect(prompt, isNot(contains('paused during Holy Week')));
    });

    test('preserves pause guidance after effectiveAt(now) for active hideMeetings presets unless manually disabled',
        () {
      final runningNow = CairoTime.at(2026, 11, 2, 600);
      final stagedEffective = FeatureSettings.fromMap({
        'sections': {'meetings': true},
        'seasonPreset': {
          'seasonId': 's-revival',
          'seasonKey': 'revival',
          'options': ['hideMeetings'],
          'startsAt': '2026-11-01T00:00:00Z',
          'endsAt': '2026-11-10T00:00:00Z',
          'staged': {},
        },
      }).effectiveAt(runningNow);
      expect(stagedEffective.enabled(Sections.meetings), isFalse);
      final stagedPrompt = _pauseMeetingsPrompt(now: runningNow, f: stagedEffective);
      expect(
        stagedPrompt,
        allOf(
          contains('## Sunday school & meetings'),
          contains('paused for the active church season (Cairo time)'),
          contains('/church-education'),
        ),
      );
      expect(
        stagedPrompt,
        isNot(anyOf(
          contains('Switched off on this website right now'),
          contains('Youth Meeting'),
          contains('Open Meeting'),
        )),
      );

      // Other genuinely disabled sections stay in the switched-off list, without Sunday school & meetings.
      final stagedWithOtherOff = FeatureSettings.fromMap({
        'sections': {'meetings': true, 'activities': false},
        'seasonPreset': {
          'seasonId': 's-revival',
          'seasonKey': 'revival',
          'options': ['hideMeetings'],
          'startsAt': '2026-11-01T00:00:00Z',
          'endsAt': '2026-11-10T00:00:00Z',
          'staged': {},
        },
      }).effectiveAt(runningNow);
      final stagedOtherOffPrompt = _pauseMeetingsPrompt(now: runningNow, f: stagedWithOtherOff);
      expect(stagedOtherOffPrompt, contains('Switched off on this website right now: Activities & choirs.'));
      expect(stagedOtherOffPrompt, isNot(contains('Switched off on this website right now: Sunday school & meetings')));

      // Overlap with Holy Week preserves both reasons when effectiveAt() disabled meetings for a staged preset.
      final holyWeekNow = CairoTime.at(2026, 4, 8, 600);
      final stagedHolyWeek = FeatureSettings.fromMap({
        'sections': {'meetings': true},
        'seasonPreset': {
          'seasonId': 's-hw',
          'seasonKey': 'holy_week',
          'options': ['hideMeetings'],
          'startsAt': '2026-04-05T00:00:00Z',
          'endsAt': '2026-04-12T00:00:00Z',
          'staged': {},
        },
      }).effectiveAt(holyWeekNow);
      expect(
        _pauseMeetingsPrompt(now: holyWeekNow, f: stagedHolyWeek),
        allOf(
          contains('## Sunday school & meetings'),
          contains('paused during Holy Week and the active church season (Cairo time)'),
          isNot(contains('Switched off on this website right now')),
        ),
      );

      // Staged preset must still respect manually disabled Sections.meetings = false.
      final stagedManualOff = FeatureSettings.fromMap({
        'sections': {'meetings': false},
        'seasonPreset': {
          'seasonId': 's-revival',
          'seasonKey': 'revival',
          'options': ['hideMeetings'],
          'startsAt': '2026-11-01T00:00:00Z',
          'endsAt': '2026-11-10T00:00:00Z',
          'staged': {},
        },
      }).effectiveAt(runningNow);
      final stagedManualOffPrompt = _pauseMeetingsPrompt(now: runningNow, f: stagedManualOff);
      expect(stagedManualOffPrompt, isNot(contains('## Sunday school & meetings')));
      expect(stagedManualOffPrompt, contains('Switched off on this website right now: Sunday school & meetings.'));

      // Legacy applied preset sets sections.meetings=false and saves previous.meetings=true/false.
      final legacyPresetOn = FeatureSettings.fromMap({
        'sections': {'meetings': false},
        'seasonPreset': {
          'seasonId': 's-legacy',
          'seasonKey': 'revival',
          'options': ['hideMeetings'],
          'previous': {'meetings': true},
          'startsAt': '2026-11-01T00:00:00Z',
          'endsAt': '2026-11-10T00:00:00Z',
        },
      }).effectiveAt(runningNow);
      expect(
        _pauseMeetingsPrompt(now: runningNow, f: legacyPresetOn),
        allOf(
          contains('## Sunday school & meetings'),
          contains('paused for the active church season (Cairo time)'),
          isNot(contains('Switched off on this website right now')),
        ),
      );

      final legacyManualOff = FeatureSettings.fromMap({
        'sections': {'meetings': false},
        'seasonPreset': {
          'seasonId': 's-legacy-manual-off',
          'seasonKey': 'revival',
          'options': ['hideMeetings'],
          'previous': {'meetings': false},
          'startsAt': '2026-11-01T00:00:00Z',
          'endsAt': '2026-11-10T00:00:00Z',
        },
      }).effectiveAt(runningNow);
      final legacyManualOffPrompt = _pauseMeetingsPrompt(now: runningNow, f: legacyManualOff);
      expect(legacyManualOffPrompt, isNot(contains('## Sunday school & meetings')));
      expect(legacyManualOffPrompt, contains('Switched off on this website right now: Sunday school & meetings.'));
    });
  });
}
