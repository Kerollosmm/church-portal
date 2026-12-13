import 'dart:async';
import 'dart:convert';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/readings.dart';
import 'package:church_portal/data/readings_store.dart';
import 'package:church_portal/state/notify_providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final sampleFixture = {
    'date': '2026-11-08',
    'coptic': '29/2/1743',
    'titleAr': 'تذكار الأعياد الثلاثة السيدية',
    'titleEn': 'Feast of the Three Major Feasts',
    'sections': [
      {
        'key': 'vespers',
        'titleAr': 'العشية',
        'titleEn': 'Vespers',
        'readings': [
          {
            'kind': 'psalm',
            'titleAr': 'المزمور',
            'titleEn': 'Psalm',
            'refAr': 'مزامير 144:5,7',
            'refEn': 'Psalms 144:5,7',
            'introAr': 'مزمور لداود',
            'introEn': '',
            'textAr': 'يَارَبُّ، طَأْطِئْ سَمَاوَاتِكَ',
            'textEn': '',
            'conclusionAr': 'هللويا',
            'conclusionEn': '',
          },
          {
            'kind': 'gospel',
            'titleAr': 'الإنجيل',
            'titleEn': 'Gospel',
            'refAr': 'لوقا 7:36-50',
            'refEn': 'Luke 7:36-50',
            'introAr': '',
            'introEn': '',
            'textAr': 'وَسَأَلَهُ وَاحِدٌ مِنَ ٱلْفَرِّيسِيِّينَ',
            'textEn': '',
            'conclusionAr': '',
            'conclusionEn': '',
          },
        ],
      },
      {
        'key': 'liturgy',
        'titleAr': 'قداس',
        'titleEn': 'Liturgy',
        'readings': [
          {
            'kind': 'pauline',
            'titleAr': 'البولس',
            'titleEn': 'Pauline Epistle',
            'refAr': 'رومية 3:1-31',
            'refEn': 'Romans 3:1-31',
            'introAr': 'فصل من رسالة بولس',
            'introEn': '',
            'textAr': 'إِذًا مَا هُوَ فَضْلُ ٱلْيَهُودِيِّ',
            'textEn': '',
            'conclusionAr': '',
            'conclusionEn': '',
          },
          {
            'kind': 'gospel',
            'titleAr': 'الإنجيل',
            'titleEn': 'Gospel',
            'refAr': 'يوحنا 15:1-12',
            'refEn': 'John 15:1-12',
            'introAr': '',
            'introEn': '',
            'textAr': 'أَنَا ٱلْكَرْمَةُ ٱلْحَقِيقِيَّةُ',
            'textEn': '',
            'conclusionAr': '',
            'conclusionEn': '',
          },
        ],
      },
    ],
    'source': 'api.katameros.app',
    'bibleAr': 'Van Dyck',
    'bibleEn': 'refs-only',
  };

  group('DayReadings model', () {
    test('parses full fixture correctly', () {
      final readings = DayReadings.fromJson(sampleFixture);
      expect(readings.date, '2026-11-08');
      expect(readings.coptic, '29/2/1743');
      expect(readings.title(true), 'تذكار الأعياد الثلاثة السيدية');
      expect(readings.title(false), 'Feast of the Three Major Feasts');
      expect(readings.sections.length, 2);

      final vespers = readings.sections[0];
      expect(vespers.key, 'vespers');
      expect(vespers.readings.length, 2);
      expect(vespers.readings[0].kind, 'psalm');
      expect(vespers.readings[0].refAr, 'مزامير 144:5,7');
      expect(vespers.readings[0].refEn, 'Psalms 144:5,7');

      final liturgy = readings.sections[1];
      expect(liturgy.key, 'liturgy');
      expect(liturgy.readings[1].kind, 'gospel');
      expect(liturgy.readings[1].refEn, 'John 15:1-12');

      // Liturgy gospel getter
      final liturgyGospel = readings.liturgyGospel;
      expect(liturgyGospel, isNotNull);
      expect(liturgyGospel!.refAr, 'يوحنا 15:1-12');
      expect(liturgyGospel.refEn, 'John 15:1-12');
    });

    test('tolerates missing and malformed fields', () {
      final empty = DayReadings.fromJson({});
      expect(empty.date, '');
      expect(empty.coptic, '');
      expect(empty.sections, isEmpty);
      expect(empty.liturgyGospel, isNull);
    });

    test('toJson roundtrip preserves data', () {
      final original = DayReadings.fromJson(sampleFixture);
      final json = original.toJson();
      final roundtrip = DayReadings.fromJson(json);

      expect(roundtrip.date, original.date);
      expect(roundtrip.sections.length, original.sections.length);
      expect(roundtrip.sections[0].readings.length, original.sections[0].readings.length);
      expect(roundtrip.sections[0].readings[0].refEn, original.sections[0].readings[0].refEn);
    });

    test('formatKatamerosApiDate converts YYYY-MM-DD to dd-MM-yyyy', () {
      expect(formatKatamerosApiDate('2026-11-30'), '30-11-2026');
      expect(formatKatamerosApiDate('2026-01-05'), '05-01-2026');
    });

    test('DayReadings.fromKatamerosApi normalizes sections, kinds, refs, HTML fallback, and CopticDate', () {
      final raw = <String, dynamic>{
        'title': 'الأحد الرابع من هاتور',
        'copticDate': '',
        'sections': [
          {
            'id': 1,
            'title': 'العشية',
            'subSections': [
              {
                'id': 1,
                'title': 'المزمور والإنجيل',
                'readings': [
                  {
                    'title': 'مزمور',
                    'introduction': 'مزمور لداود',
                    'conclusion': 'هللويا',
                    'passages': [
                      {
                        'bookId': 19,
                        'bookTranslation': 'مزامير',
                        'ref': '23:1-3',
                        'verses': [
                          {'text': 'الرَّبُّ رَاعِيَّ فَلَا يُعْوِزُنِي شَيْءٌ.'},
                        ],
                      },
                    ],
                  },
                  {
                    'title': 'إنجيل',
                    'passages': [
                      {
                        'bookId': 43,
                        'bookTranslation': 'يوحنا',
                        'ref': '10:11',
                        'verses': [
                          {'text': 'أَنَا هُوَ الرَّاعِي الصَّالِحُ.'},
                        ],
                      },
                    ],
                  },
                ],
              },
            ],
          },
          {
            'id': 2,
            'title': 'باكر',
            'subSections': [],
          },
          {
            'id': 3,
            'title': 'القداس',
            'subSections': [
              {
                'id': 3,
                'title': 'البولس',
                'readings': [
                  {
                    'passages': [
                      {'bookId': 45, 'bookTranslation': 'رومية', 'ref': '8:1', 'verses': []},
                    ],
                  },
                ],
              },
              {
                'id': 4,
                'title': 'الكاثوليكون',
                'readings': [
                  {
                    'passages': [
                      {'bookId': 62, 'bookTranslation': '١ يوحنا', 'ref': '1:5', 'verses': []},
                    ],
                  },
                ],
              },
              {
                'id': 5,
                'title': 'الإبركسيس',
                'readings': [
                  {
                    'passages': [
                      {'bookId': 44, 'bookTranslation': 'أعمال', 'ref': '2:1', 'verses': []},
                    ],
                  },
                ],
              },
              {
                'id': 10,
                'title': 'السنكسار',
                'readings': [
                  {
                    'title': 'استشهاد القديس',
                    'html': '<p>في مثل هذا <b>اليوم</b> استشهد القديس.</p>',
                    'passages': [],
                  },
                ],
              },
            ],
          },
          {
            'id': 99,
            'title': 'قسم خاص',
            'subSections': [
              {
                'id': 99,
                'title': 'قراءة أخرى',
                'readings': [
                  {
                    'title': 'نبوة',
                    'passages': [
                      {'bookId': 23, 'bookTranslation': 'إشعياء', 'ref': '40:1', 'verses': []},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      };

      final parsed = DayReadings.fromKatamerosApi(raw, '2026-11-30');
      expect(parsed.date, '2026-11-30');
      expect(parsed.coptic, '21/3/1743');
      expect(parsed.titleAr, 'الأحد الرابع من هاتور');
      expect(parsed.source, 'api.katameros.app');
      expect(parsed.bibleAr, 'Van Dyck');
      expect(parsed.bibleEn, 'refs-only');
      expect(bibleBooksEn.length, 66);

      expect(parsed.sections.map((s) => s.key).toList(), ['vespers', 'matins', 'liturgy', 'other']);
      expect(parsed.sections[0].titleEn, 'Vespers');
      expect(parsed.sections[0].readings[0].kind, 'psalm');
      expect(parsed.sections[0].readings[0].refEn, 'Psalms 23:1-3');
      expect(parsed.sections[0].readings[1].kind, 'gospel');
      expect(parsed.sections[0].readings[1].refEn, 'John 10:11');

      expect(parsed.sections[2].readings[0].kind, 'pauline');
      expect(parsed.sections[2].readings[0].refEn, 'Romans 8:1');
      expect(parsed.sections[2].readings[1].kind, 'catholic');
      expect(parsed.sections[2].readings[1].refEn, '1 John 1:5');
      expect(parsed.sections[2].readings[2].kind, 'acts');
      expect(parsed.sections[2].readings[2].refEn, 'Acts 2:1');
      expect(parsed.sections[2].readings[3].kind, 'synaxarium');
      expect(parsed.sections[2].readings[3].titleAr, 'استشهاد القديس');
      expect(parsed.sections[2].readings[3].textAr, 'في مثل هذا اليوم استشهد القديس.');

      expect(parsed.sections[3].readings[0].kind, 'other');
      expect(parsed.sections[3].readings[0].refEn, 'Isaiah 40:1');
    });
  });

  group('buildReadingsOutline', () {
    ReadingItem reading(String kind, {String titleAr = '', String titleEn = ''}) => ReadingItem(
          kind: kind,
          titleAr: titleAr,
          titleEn: titleEn,
          refAr: '',
          refEn: '',
          introAr: '',
          introEn: '',
          textAr: 'نص',
          textEn: 'Text',
          conclusionAr: '',
          conclusionEn: '',
        );

    test('derives ordered targets for Vespers, Matins, Liturgy, and key Liturgy sub-readings', () {
      final day = DayReadings(
        date: '2026-11-08',
        coptic: '29/2/1743',
        titleAr: 'الأحد',
        titleEn: 'Sunday',
        sections: [
          ReadingsSection(
            key: 'vespers',
            titleAr: 'العشية',
            titleEn: 'Vespers',
            readings: [reading('psalm'), reading('gospel')],
          ),
          ReadingsSection(
            key: 'matins',
            titleAr: 'باكر',
            titleEn: 'Matins',
            readings: [reading('psalm'), reading('gospel')],
          ),
          ReadingsSection(
            key: 'liturgy',
            titleAr: 'القداس',
            titleEn: 'Liturgy',
            readings: [
              reading('pauline', titleAr: 'البولس', titleEn: 'Pauline Epistle'),
              reading('catholic', titleAr: 'الكاثوليكون', titleEn: 'Catholic Epistle'),
              reading('acts', titleAr: 'الإبركسيس', titleEn: 'Acts of the Apostles'),
              reading('synaxarium', titleAr: 'استشهاد القديس مارجرجس الروماني', titleEn: 'Synaxarium'),
              reading('synaxarium', titleAr: 'تذكار ثانٍ', titleEn: 'Synaxarium'),
              reading('psalm', titleAr: 'المزمور', titleEn: 'Psalm'),
              reading('gospel', titleAr: 'الإنجيل', titleEn: 'Gospel'),
            ],
          ),
        ],
        source: 'api.katameros.app',
        bibleAr: 'Van Dyck',
        bibleEn: 'refs-only',
      );

      final outline = buildReadingsOutline(day);

      expect(
        outline.map((e) => e.id).toList(),
        [
          'section_vespers',
          'section_matins',
          'section_liturgy',
          'reading_liturgy_0',
          'reading_liturgy_1',
          'reading_liturgy_2',
          'reading_liturgy_3',
          'reading_liturgy_6',
        ],
      );
      expect(
        outline.map((e) => e.label(true)).toList(),
        ['العشية', 'باكر', 'القداس', 'البولس', 'الكاثوليكون', 'الإبركسيس', 'السنكسار', 'الإنجيل'],
      );
      expect(
        outline.map((e) => e.label(false)).toList(),
        ['Vespers', 'Matins', 'Liturgy', 'Pauline', 'Catholic', 'Acts', 'Synaxarium', 'Gospel'],
      );
      expect(outline[0].isSectionHeader, isTrue);
      expect(outline[3].isSectionHeader, isFalse);
      expect(outline[3].readingIndex, 0);
      expect(outline[3].kind, 'pauline');
    });

    test('skips empty sections and disambiguates repeated section keys', () {
      final day = DayReadings(
        date: '2026-11-08',
        coptic: '29/2/1743',
        titleAr: '',
        titleEn: '',
        sections: [
          const ReadingsSection(key: 'matins', titleAr: 'باكر', titleEn: 'Matins', readings: []),
          ReadingsSection(key: 'other', titleAr: 'النبوات ١', titleEn: 'Prophecies 1', readings: [reading('other')]),
          ReadingsSection(key: 'other', titleAr: 'النبوات ٢', titleEn: 'Prophecies 2', readings: [reading('other')]),
        ],
        source: 'api.katameros.app',
        bibleAr: 'Van Dyck',
        bibleEn: 'refs-only',
      );

      final outline = buildReadingsOutline(day);
      expect(outline.map((e) => e.id).toList(), ['section_other', 'section_other_1']);
      expect(outline.map((e) => e.label(false)).toList(), ['Prophecies 1', 'Prophecies 2']);
    });

    test('includes section ordinal in repeated liturgy sub-reading ids and skips empty liturgy sections', () {
      final day = DayReadings(
        date: '2026-11-08',
        coptic: '29/2/1743',
        titleAr: '',
        titleEn: '',
        sections: [
          const ReadingsSection(key: 'liturgy', titleAr: 'قداس فارغ', titleEn: 'Empty Liturgy', readings: []),
          ReadingsSection(
            key: 'liturgy',
            titleAr: 'القداس ١',
            titleEn: 'Liturgy 1',
            readings: [reading('pauline'), reading('gospel')],
          ),
          ReadingsSection(
            key: 'liturgy',
            titleAr: 'القداس ٢',
            titleEn: 'Liturgy 2',
            readings: [reading('pauline'), reading('gospel')],
          ),
        ],
        source: 'api.katameros.app',
        bibleAr: 'Van Dyck',
        bibleEn: 'refs-only',
      );

      final outline = buildReadingsOutline(day);
      final ids = outline.map((e) => e.id).toList();
      expect(ids, [
        'section_liturgy',
        'reading_liturgy_0',
        'reading_liturgy_1',
        'section_liturgy_1',
        'reading_liturgy_1_0',
        'reading_liturgy_1_1',
      ]);
      expect(ids.toSet().length, ids.length);
    });
  });

  group('formatBidiScriptureRef', () {
    test('isolates every trailing numeric range in single and multi-passage Arabic refs', () {
      expect(formatBidiScriptureRef('', isRtl: true), '');
      expect(formatBidiScriptureRef('متى 10:24-33', isRtl: true), 'متى \u206610:24-33\u2069');
      expect(
        formatBidiScriptureRef('1 كورنثوس 12: 1-11', isRtl: true),
        '1 كورنثوس \u206612: 1-11\u2069',
      );
      expect(
        formatBidiScriptureRef('مزامير 144:5,7; مزامير 145:1-3', isRtl: true),
        'مزامير \u2066144:5,7\u2069; مزامير \u2066145:1-3\u2069',
      );
      expect(
        formatBidiScriptureRef('1 كورنثوس 12: 1-11; 2 كورنثوس 4: 6-10', isRtl: true),
        '1 كورنثوس \u206612: 1-11\u2069; 2 كورنثوس \u20664: 6-10\u2069',
      );
      expect(
        formatBidiScriptureRef('يوحنا ٣: ١٦; رومية ٨: ٢٨', isRtl: true),
        'يوحنا \u2066٣: ١٦\u2069; رومية \u2066٨: ٢٨\u2069',
      );
      expect(formatBidiScriptureRef('1 كورنثوس', isRtl: true), '1 كورنثوس');
      expect(
        formatBidiScriptureRef('1 Corinthians 12:1-11; 2 Corinthians 4:6-10', isRtl: false),
        '1 Corinthians 12:1-11; 2 Corinthians 4:6-10',
      );
    });
  });

  group('ReadingItem RTL fallback helpers', () {
    test('detects RTL in Arabic mode and when English fields fall back to Arabic', () {
      const arabicFallback = ReadingItem(
        kind: 'psalm',
        titleAr: 'المزمور',
        titleEn: 'Psalm',
        refAr: 'مزامير 23:1-3',
        refEn: '',
        introAr: 'مزمور لداود',
        introEn: '',
        textAr: 'الرَّبُّ رَاعِيَّ',
        textEn: '',
        conclusionAr: 'هللويا',
        conclusionEn: '',
      );

      expect(arabicFallback.isReferenceRtl(true), isTrue);
      expect(arabicFallback.isIntroRtl(true), isTrue);
      expect(arabicFallback.isTextRtl(true), isTrue);
      expect(arabicFallback.isConclusionRtl(true), isTrue);

      expect(arabicFallback.isReferenceRtl(false), isTrue);
      expect(arabicFallback.isIntroRtl(false), isTrue);
      expect(arabicFallback.isTextRtl(false), isTrue);
      expect(arabicFallback.isConclusionRtl(false), isTrue);

      const bilingual = ReadingItem(
        kind: 'gospel',
        titleAr: 'الإنجيل',
        titleEn: 'Gospel',
        refAr: 'يوحنا 3:16',
        refEn: 'John 3:16',
        introAr: 'مقدمة',
        introEn: 'Intro',
        textAr: 'نص',
        textEn: 'English text',
        conclusionAr: 'خاتمة',
        conclusionEn: 'Conclusion',
      );

      expect(bilingual.isReferenceRtl(false), isFalse);
      expect(bilingual.isIntroRtl(false), isFalse);
      expect(bilingual.isTextRtl(false), isFalse);
      expect(bilingual.isConclusionRtl(false), isFalse);

      const mixedRefsOnly = ReadingItem(
        kind: 'pauline',
        titleAr: 'البولس',
        titleEn: 'Pauline Epistle',
        refAr: 'رومية 8:1',
        refEn: 'Romans 8:1',
        introAr: '',
        introEn: '',
        textAr: 'نص عربي',
        textEn: '',
        conclusionAr: '',
        conclusionEn: '',
      );

      expect(mixedRefsOnly.isReferenceRtl(false), isFalse);
      expect(mixedRefsOnly.isIntroRtl(false), isFalse);
      expect(mixedRefsOnly.isTextRtl(false), isTrue);
      expect(mixedRefsOnly.isConclusionRtl(false), isFalse);
    });
  });

  group('resolveActiveReadingsOutlineId', () {
    const outline = [
      ReadingsOutlineEntry(id: 'section_vespers', sectionKey: 'vespers', labelAr: 'العشية', labelEn: 'Vespers'),
      ReadingsOutlineEntry(id: 'section_liturgy', sectionKey: 'liturgy', labelAr: 'القداس', labelEn: 'Liturgy'),
      ReadingsOutlineEntry(
        id: 'reading_liturgy_0',
        sectionKey: 'liturgy',
        readingIndex: 0,
        kind: 'pauline',
        labelAr: 'البولس',
        labelEn: 'Pauline',
      ),
      ReadingsOutlineEntry(
        id: 'reading_liturgy_1',
        sectionKey: 'liturgy',
        readingIndex: 1,
        kind: 'gospel',
        labelAr: 'الإنجيل',
        labelEn: 'Gospel',
      ),
    ];

    test('handles empty outline, top-of-scroll reset, progressive scroll, and unmounted anchors', () {
      expect(
        resolveActiveReadingsOutlineId(
          outline: const [],
          anchorTops: const {},
          thresholdY: 120,
          scrollOffset: 0,
        ),
        isNull,
      );

      expect(
        resolveActiveReadingsOutlineId(
          outline: outline,
          anchorTops: const {'section_liturgy': 80},
          thresholdY: 120,
          scrollOffset: 24.0,
        ),
        'section_vespers',
      );

      expect(
        resolveActiveReadingsOutlineId(
          outline: outline,
          anchorTops: const {
            'section_vespers': -200,
            'section_liturgy': 110,
            'reading_liturgy_0': 200,
          },
          thresholdY: 120,
          scrollOffset: 300,
        ),
        'section_liturgy',
      );

      expect(
        resolveActiveReadingsOutlineId(
          outline: outline,
          anchorTops: const {
            'reading_liturgy_0': 90,
            'reading_liturgy_1': 450,
          },
          thresholdY: 120,
          scrollOffset: 600,
        ),
        'reading_liturgy_0',
      );

      // Earlier anchor scrolled off and unmounted; next mounted anchor still below threshold.
      expect(
        resolveActiveReadingsOutlineId(
          outline: outline,
          anchorTops: const {
            'section_liturgy': 320,
            'reading_liturgy_0': 480,
          },
          thresholdY: 120,
          scrollOffset: 200,
        ),
        'section_vespers',
      );

      // First anchor mounted below threshold.
      expect(
        resolveActiveReadingsOutlineId(
          outline: outline,
          anchorTops: const {'section_vespers': 180},
          thresholdY: 120,
          scrollOffset: 40,
        ),
        'section_vespers',
      );

      // No anchors mounted while scrolled past 24.0 -> preserve current active id.
      expect(
        resolveActiveReadingsOutlineId(
          outline: outline,
          anchorTops: const {},
          thresholdY: 120,
          scrollOffset: 900,
        ),
        isNull,
      );
    });
  });

  group('ReadingsStore', () {
    test('returns cached readings without network call', () async {
      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': jsonEncode(sampleFixture),
      });
      final store = ReadingsStore();

      final result = await store.getReadings('2026-11-08');
      expect(result, isNotNull);
      expect(result!.date, '2026-11-08');
      expect(result.sections.length, 2);
    });

    test('prunes cached dates older than yesterday', () async {
      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-05': jsonEncode(sampleFixture),
        'church_portal_readings_2026-11-06': jsonEncode(sampleFixture),
        'church_portal_readings_2026-11-07': jsonEncode(sampleFixture),
        'church_portal_readings_2026-11-08': jsonEncode(sampleFixture),
      });

      final store = ReadingsStore();
      final removed = await store.pruneOldReadings('2026-11-07');
      expect(removed, 2); // 11-05 and 11-06 removed

      final remaining = await store.listCachedDates();
      expect(remaining, ['2026-11-07', '2026-11-08']);
    });

    test('getReadings times out stalled HTTP request after 8 s and falls back cleanly', () async {
      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-08': jsonEncode(sampleFixture),
      });
      await SharedPreferences.getInstance();

      fakeAsync((async) {
        final neverCompletes = Completer<http.Response>();
        final store = ReadingsStore(client: MockClient((_) => neverCompletes.future));

        DayReadings? cachedFallback;
        var resolvedCached = false;
        store.getReadings('2026-11-08', forceFetch: true).then((v) {
          cachedFallback = v;
          resolvedCached = true;
        });

        DayReadings? missingResult;
        var resolvedMissing = false;
        store.getReadings('2026-11-09').then((v) {
          missingResult = v;
          resolvedMissing = true;
        });

        async.elapse(const Duration(seconds: 7));
        expect(resolvedCached, isFalse);
        expect(resolvedMissing, isFalse);

        async.elapse(const Duration(seconds: 1, milliseconds: 10));
        expect(resolvedCached, isTrue);
        expect(cachedFallback?.date, '2026-11-08');
        expect(resolvedMissing, isTrue);
        expect(missingResult, isNull);
      });
    });

    test('prefetchUpcomingDays fetches 11 Cairo days (yesterday..+9) and prunes older than yesterday at 18:30 & 23:30 EEST',
        () async {
      CairoTime.ensureInitialized();
      // 2026-07-15 23:30 EEST (UTC+3) = 2026-07-15 20:30Z -> still 2026-07-15 in Cairo (#135),
      // while also post-18:00 (#112). Also seed pre-cached 2026-07-16 to prove missing-only fetch.
      Map<String, dynamic> fixtureFor(String iso) => {...sampleFixture, 'date': iso};
      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-07-13': jsonEncode(fixtureFor('2026-07-13')), // older than yesterday -> pruned
        'church_portal_readings_2026-07-14': jsonEncode(fixtureFor('2026-07-14')), // yesterday -> kept
        'church_portal_readings_2026-07-16': jsonEncode(fixtureFor('2026-07-16')), // already cached -> skipped
      });

      final requestedDates = <String>[];
      final store = ReadingsStore(
        client: MockClient((req) async {
          final name = req.url.pathSegments.last;
          final iso = name.replaceAll('.json', '');
          requestedDates.add(iso);
          return http.Response.bytes(utf8.encode(jsonEncode(fixtureFor(iso))), 200);
        }),
      );

      await store.prefetchUpcomingDays(
        todayCairo: DateTime.utc(2026, 7, 15, 20, 30),
      );

      expect(requestedDates, [
        '2026-07-15',
        '2026-07-17',
        '2026-07-18',
        '2026-07-19',
        '2026-07-20',
        '2026-07-21',
        '2026-07-22',
        '2026-07-23',
        '2026-07-24',
      ]);
      expect(await store.listCachedDates(), [
        '2026-07-14',
        '2026-07-15',
        '2026-07-16',
        '2026-07-17',
        '2026-07-18',
        '2026-07-19',
        '2026-07-20',
        '2026-07-21',
        '2026-07-22',
        '2026-07-23',
        '2026-07-24',
      ]);

      // Also verify post-18:00 UTC-vs-Cairo midnight rollover: 2026-07-15 21:15Z == 2026-07-16 00:15 EEST.
      requestedDates.clear();
      await executeReadingsPrefetchTask(
        now: DateTime.utc(2026, 7, 15, 21, 15),
        store: store,
      );
      expect(requestedDates, ['2026-07-25']);
      expect(await store.listCachedDates(), isNot(contains('2026-07-14')));
    });
  });
}
