import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/site_search.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds a synthetic [SiteSearchInput] scaled by [scale] (1x, 4x, ...),
/// including custom categories, entries, and custom pages with up to
/// [pageMaxBlocks] internal `/page/<slug>` and `/section/<slug>` link blocks.
SiteSearchInput _buildSyntheticCorpus(int scale, {required DateTime now}) {
  final liturgies = [
    for (var i = 0; i < 20 * scale; i++)
      Liturgy(
        id: 'lit-$i',
        type: 'mass',
        nameAr: 'قداس الصباح رقم $i',
        nameEn: 'Morning Liturgy $i',
        placeAr: 'الكنيسة الكبرى',
        placeEn: 'Main Church',
        weekday: (i % 7) + 1,
        start: '07:00',
        end: '09:00',
        seasonKey: i % 5 == 0 ? 'season-0' : null,
      ),
  ];
  final seasons = [
    Season(
      id: 's-0',
      key: 'season-0',
      nameAr: 'صوم الميلاد',
      nameEn: 'Nativity Fast',
      active: true,
      startsAt: now.subtract(const Duration(days: 5)),
      endsAt: now.add(const Duration(days: 30)),
    ),
  ];
  final meetings = [
    for (var i = 0; i < 25 * scale; i++)
      Meeting(
        id: 'mtg-$i',
        stage: 'youth',
        nameAr: 'اجتماع الشباب رقم $i',
        nameEn: 'Youth Meeting $i',
        hallAr: 'قاعة مارمرقس',
        hallEn: 'St Mark Hall',
        notes: 'ملاحظات أسبوعية للخدمة $i',
        weekday: (i % 7) + 1,
        start: '18:00',
        end: '20:00',
      ),
  ];
  final activities = [
    for (var i = 0; i < 15 * scale; i++)
      Activity(
        id: 'act-$i',
        titleAr: 'كورال وكشافة رقم $i',
        titleEn: 'Choir and Scouts $i',
        descAr: 'نشاط كنسي للشباب والأطفال $i',
        descEn: 'Church fellowship activity $i',
        category: 'choir',
      ),
  ];
  final facilities = [
    for (var i = 0; i < 10 * scale; i++)
      Facility(
        id: 'fac-$i',
        type: 'library',
        nameAr: 'خدمة عامة رقم $i',
        nameEn: 'Public Service $i',
        descAr: 'تفاصيل الخدمة العامة رقم $i',
        descEn: 'Public service details $i',
        hoursAr: 'يومياً ٩ ص - ٥ م',
      ),
  ];
  final priests = [
    for (var i = 0; i < 10 * scale; i++)
      Priest(
        id: 'priest-$i',
        name: 'أبونا يوحنا $i',
        nameEn: 'Fr. John $i',
        rank: i.isEven ? 'hegumen' : 'priest',
        bioAr: 'سيرة كاهن الكنيسة رقم $i',
        bioEn: 'Parish priest biography $i',
      ),
  ];
  final saints = [
    for (var i = 0; i < 8 * scale; i++)
      Saint(
        id: 'saint-$i',
        nameAr: 'القديس مكسيموس $i',
        nameEn: 'St. Maximus $i',
        bioAr: 'سيرة شفيع الكنيسة $i',
        bioEn: 'Patron saint biography $i',
      ),
  ];
  final milestones = [
    for (var i = 0; i < 10 * scale; i++)
      Milestone(
        id: 'ms-$i',
        year: 1970 + (i % 50),
        titleAr: 'محطة تاريخية $i',
        titleEn: 'Historical Milestone $i',
        descAr: 'تأسيس وتدشين الكنيسة $i',
        descEn: 'Church founding milestone $i',
      ),
  ];

  final catCount = 25 * scale;
  final categories = [
    for (var i = 0; i < catCount; i++)
      CustomCategory(
        id: 'cat-$i',
        slug: 'section-$i',
        nameAr: 'قسم مخصص رقم $i',
        nameEn: 'Custom Section $i',
        introAr: 'مقدمة القسم المخصص $i',
        order: catCount - i,
      ),
  ];
  final entries = [
    for (var i = 0; i < catCount * 4; i++)
      CategoryEntry(
        id: 'entry-$i',
        categoryId: 'cat-${i % catCount}',
        titleAr: 'عنصر خدمة رقم $i',
        titleEn: 'Section Entry $i',
        descAr: 'تفاصيل العنصر في القسم رقم ${i % catCount}',
        descEn: 'Entry details $i',
        order: i % 10,
      ),
  ];
  final pageCount = 25 * scale;
  final pages = [
    for (var i = 0; i < pageCount; i++)
      CustomPage(
        id: 'page-$i',
        slug: 'page-$i',
        titleAr: 'صفحة كنسية رقم $i',
        titleEn: 'Custom Page $i',
        subtitleAr: 'معلومات مهمة رقم $i',
        placement: i % 3 == 0 ? PagePlacements.section : PagePlacements.link,
        categoryId: i % 3 == 0 ? 'cat-${i % catCount}' : '',
        order: pageCount - i,
        blocks: [
          for (var b = 0; b < pageMaxBlocks; b++)
            PageBlock(
              type: b.isEven ? BlockTypes.link : BlockTypes.button,
              textAr: 'رابط داخلي $b في صفحة $i',
              textEn: 'Internal link $b on page $i',
              url: b.isEven ? '/page/page-${(i + b) % pageCount}' : '/section/section-${(i + b) % catCount}',
            ),
        ],
      ),
  ];

  return SiteSearchInput(
    features: FeatureSettings.defaults,
    now: now,
    liturgies: liturgies,
    seasons: seasons,
    meetings: meetings,
    activities: activities,
    facilities: facilities,
    priests: priests,
    saints: saints,
    milestones: milestones,
    categories: categories,
    entries: entries,
    pages: pages,
  );
}

void main() {
  test('SearchIndex repeated queries outperform unindexed searchSite and scale linearly from 1x to 4x', () {
    final now = DateTime.utc(2026, 12, 5, 10, 0);
    final corpus1x = _buildSyntheticCorpus(1, now: now);
    final corpus4x = _buildSyntheticCorpus(4, now: now);

    const queries = [
      'شباب',
      'Youth Meeting',
      'قداس الصباح',
      'رابط داخلي',
      'خدمة عامة',
      'Custom Section',
      'أبونا يوحنا',
      'تأسيس الكنيسة',
      'no-match-token-xyz',
      '١٩٨٠',
    ];

    final index1x = SearchIndex(corpus1x);
    final index4x = SearchIndex(corpus4x);

    // Exact equivalence check on 1x corpus.
    for (final q in queries) {
      final baseline = searchSite(q, corpus1x);
      final indexed = index1x.query(q);
      expect(indexed.map((g) => g.kind).toList(), baseline.map((g) => g.kind).toList());
      for (var i = 0; i < baseline.length; i++) {
        expect(
          indexed[i].items.map((r) => (r.id, r.route, r.titleMatched)).toList(),
          baseline[i].items.map((r) => (r.id, r.route, r.titleMatched)).toList(),
        );
      }
    }

    // Warm up JIT.
    for (final q in queries) {
      index1x.query(q);
      index4x.query(q);
      searchSite(q, corpus1x);
    }

    // Measure unindexed baseline (searchSite rebuilds on every query) vs SearchIndex.query on 1x.
    final baselineSw = Stopwatch()..start();
    for (final q in queries) {
      searchSite(q, corpus1x);
    }
    baselineSw.stop();

    const indexedRepeats = 20;
    final indexed1xSw = Stopwatch()..start();
    for (var r = 0; r < indexedRepeats; r++) {
      for (final q in queries) {
        index1x.query(q);
      }
    }
    indexed1xSw.stop();

    final indexed4xSw = Stopwatch()..start();
    for (var r = 0; r < indexedRepeats; r++) {
      for (final q in queries) {
        index4x.query(q);
      }
    }
    indexed4xSw.stop();

    final baselinePerQueryUs = baselineSw.elapsedMicroseconds / queries.length;
    final indexed1xPerQueryUs = indexed1xSw.elapsedMicroseconds / (queries.length * indexedRepeats);
    final indexed4xPerQueryUs = indexed4xSw.elapsedMicroseconds / (queries.length * indexedRepeats);
    final speedup1x = baselinePerQueryUs / indexed1xPerQueryUs;
    final scalingRatio = indexed4xPerQueryUs / indexed1xPerQueryUs;

    // ignore: avoid_print
    print(
      'Search benchmark: baseline 1x=${baselinePerQueryUs.toStringAsFixed(1)} us/q, '
      'indexed 1x=${indexed1xPerQueryUs.toStringAsFixed(1)} us/q (${speedup1x.toStringAsFixed(1)}x faster), '
      'indexed 4x=${indexed4xPerQueryUs.toStringAsFixed(1)} us/q '
      '(4x/1x ratio=${scalingRatio.toStringAsFixed(2)}x, entries 1x=${index1x.entryCount}, 4x=${index4x.entryCount})',
    );

    // Indexed queries must be dramatically faster than unindexed per-query scans.
    expect(speedup1x, greaterThan(5.0));
    // O(N) scaling from 1x to 4x should be near ~4x (allow generous CI headroom < 10x, well below quadratic ~16x).
    expect(scalingRatio, lessThan(10.0));
  });

  test('CustomContentIndex / publicNonEmptyCategories avoids super-linear blowup from 1x to 4x', () {
    final now = DateTime.utc(2026, 12, 5, 10, 0);
    final corpus1x = _buildSyntheticCorpus(1, now: now);
    final corpus4x = _buildSyntheticCorpus(4, now: now);

    // Warm up JIT.
    publicNonEmptyCategories(corpus1x.categories, corpus1x.entries, corpus1x.pages, now: now);
    publicNonEmptyCategories(corpus4x.categories, corpus4x.entries, corpus4x.pages, now: now);

    const runs = 30;
    final sw1x = Stopwatch()..start();
    for (var i = 0; i < runs; i++) {
      final res = publicNonEmptyCategories(corpus1x.categories, corpus1x.entries, corpus1x.pages, now: now);
      expect(res.length, corpus1x.categories.length);
    }
    sw1x.stop();

    final sw4x = Stopwatch()..start();
    for (var i = 0; i < runs; i++) {
      final res = publicNonEmptyCategories(corpus4x.categories, corpus4x.entries, corpus4x.pages, now: now);
      expect(res.length, corpus4x.categories.length);
    }
    sw4x.stop();

    final us1x = sw1x.elapsedMicroseconds / runs;
    final us4x = sw4x.elapsedMicroseconds / runs;
    final ratio = us4x / us1x;

    // ignore: avoid_print
    print(
      'CustomContentIndex benchmark: 1x=${us1x.toStringAsFixed(1)} us, '
      '4x=${us4x.toStringAsFixed(1)} us (4x/1x ratio=${ratio.toStringAsFixed(2)}x)',
    );

    // O(C log C + E log E + P log P) scaling from 1x to 4x stays near ~4-5x (far below quadratic 16x+).
    expect(ratio, lessThan(10.0));
  });
}
