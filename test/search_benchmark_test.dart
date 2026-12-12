import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/site_search.dart';
import 'package:flutter_test/flutter_test.dart';

/// Scales synthetic search corpus sizes for benchmark tests (1x, 4x, …).
final class SyntheticSearchCorpusScale {
  const SyntheticSearchCorpusScale(this.factor);

  final int factor;

  int scaled(int base) => base * factor;

  int get categoryCount => scaled(25);
  int get pageCount => scaled(25);
}

List<Liturgy> _syntheticLiturgies(SyntheticSearchCorpusScale scale) => [
      for (var i = 0; i < scale.scaled(20); i++)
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

List<Meeting> _syntheticMeetings(SyntheticSearchCorpusScale scale) => [
      for (var i = 0; i < scale.scaled(25); i++)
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

List<Activity> _syntheticActivities(SyntheticSearchCorpusScale scale) => [
      for (var i = 0; i < scale.scaled(15); i++)
        Activity(
          id: 'act-$i',
          titleAr: 'كورال وكشافة رقم $i',
          titleEn: 'Choir and Scouts $i',
          descAr: 'نشاط كنسي للشباب والأطفال $i',
          descEn: 'Church fellowship activity $i',
          category: 'choir',
        ),
    ];

List<Facility> _syntheticFacilities(SyntheticSearchCorpusScale scale) => [
      for (var i = 0; i < scale.scaled(10); i++)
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

List<Priest> _syntheticPriests(SyntheticSearchCorpusScale scale) => [
      for (var i = 0; i < scale.scaled(10); i++)
        Priest(
          id: 'priest-$i',
          name: 'أبونا يوحنا $i',
          nameEn: 'Fr. John $i',
          rank: i.isEven ? 'hegumen' : 'priest',
          bioAr: 'سيرة كاهن الكنيسة رقم $i',
          bioEn: 'Parish priest biography $i',
        ),
    ];

List<Saint> _syntheticSaints(SyntheticSearchCorpusScale scale) => [
      for (var i = 0; i < scale.scaled(8); i++)
        Saint(
          id: 'saint-$i',
          nameAr: 'القديس مكسيموس $i',
          nameEn: 'St. Maximus $i',
          bioAr: 'سيرة شفيع الكنيسة $i',
          bioEn: 'Patron saint biography $i',
        ),
    ];

List<Milestone> _syntheticMilestones(SyntheticSearchCorpusScale scale) => [
      for (var i = 0; i < scale.scaled(10); i++)
        Milestone(
          id: 'ms-$i',
          year: 1970 + (i % 50),
          titleAr: 'محطة تاريخية $i',
          titleEn: 'Historical Milestone $i',
          descAr: 'تأسيس وتدشين الكنيسة $i',
          descEn: 'Church founding milestone $i',
        ),
    ];

List<CustomCategory> _syntheticCategories(SyntheticSearchCorpusScale scale) => [
      for (var i = 0; i < scale.categoryCount; i++)
        CustomCategory(
          id: 'cat-$i',
          slug: 'section-$i',
          nameAr: 'قسم مخصص رقم $i',
          nameEn: 'Custom Section $i',
          introAr: 'مقدمة القسم المخصص $i',
          order: scale.categoryCount - i,
        ),
    ];

List<CategoryEntry> _syntheticEntries(SyntheticSearchCorpusScale scale) => [
      for (var i = 0; i < scale.categoryCount * 4; i++)
        CategoryEntry(
          id: 'entry-$i',
          categoryId: 'cat-${i % scale.categoryCount}',
          titleAr: 'عنصر خدمة رقم $i',
          titleEn: 'Section Entry $i',
          descAr: 'تفاصيل العنصر في القسم رقم ${i % scale.categoryCount}',
          descEn: 'Entry details $i',
          order: i % 10,
        ),
    ];

List<PageBlock> _syntheticPageBlocks(SyntheticSearchCorpusScale scale, int pageIndex) => [
      for (var b = 0; b < pageMaxBlocks; b++)
        PageBlock(
          type: b.isEven ? BlockTypes.link : BlockTypes.button,
          textAr: 'رابط داخلي $b في صفحة $pageIndex',
          textEn: 'Internal link $b on page $pageIndex',
          url: b.isEven
              ? '/page/page-${(pageIndex + b) % scale.pageCount}'
              : '/section/section-${(pageIndex + b) % scale.categoryCount}',
        ),
    ];

List<CustomPage> _syntheticPages(SyntheticSearchCorpusScale scale) => [
      for (var i = 0; i < scale.pageCount; i++)
        CustomPage(
          id: 'page-$i',
          slug: 'page-$i',
          titleAr: 'صفحة كنسية رقم $i',
          titleEn: 'Custom Page $i',
          subtitleAr: 'معلومات مهمة رقم $i',
          placement: i % 3 == 0 ? PagePlacements.section : PagePlacements.link,
          categoryId: i % 3 == 0 ? 'cat-${i % scale.categoryCount}' : '',
          order: scale.pageCount - i,
          blocks: _syntheticPageBlocks(scale, i),
        ),
    ];

/// Builds a synthetic [SiteSearchInput] scaled by [scaleFactor] (1, 4, …),
/// including custom categories, entries, and custom pages with up to
/// [pageMaxBlocks] internal `/page/<slug>` and `/section/<slug>` link blocks.
SiteSearchInput _buildSyntheticCorpus(int scaleFactor, {required DateTime now}) {
  final scale = SyntheticSearchCorpusScale(scaleFactor);
  return SiteSearchInput(
    features: FeatureSettings.defaults,
    now: now,
    liturgies: _syntheticLiturgies(scale),
    seasons: [
      Season(
        id: 's-0',
        key: 'season-0',
        nameAr: 'صوم الميلاد',
        nameEn: 'Nativity Fast',
        active: true,
        startsAt: now.subtract(const Duration(days: 5)),
        endsAt: now.add(const Duration(days: 30)),
      ),
    ],
    meetings: _syntheticMeetings(scale),
    activities: _syntheticActivities(scale),
    facilities: _syntheticFacilities(scale),
    priests: _syntheticPriests(scale),
    saints: _syntheticSaints(scale),
    milestones: _syntheticMilestones(scale),
    categories: _syntheticCategories(scale),
    entries: _syntheticEntries(scale),
    pages: _syntheticPages(scale),
  );
}

const _benchmarkQueries = [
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

void _expectIndexedMatchesBaseline(SearchIndex index, SiteSearchInput corpus, List<String> queries) {
  for (final q in queries) {
    final baseline = searchSite(q, corpus);
    final indexed = index.query(q);
    expect(indexed.map((g) => g.kind).toList(), baseline.map((g) => g.kind).toList());
    for (var i = 0; i < baseline.length; i++) {
      expect(
        indexed[i].items.map((r) => (r.id, r.route, r.titleMatched)).toList(),
        baseline[i].items.map((r) => (r.id, r.route, r.titleMatched)).toList(),
      );
    }
  }
}

double _measurePerQueryUs(List<String> queries, void Function(String query) runQuery, {int repeats = 1}) {
  final sw = Stopwatch()..start();
  for (var r = 0; r < repeats; r++) {
    for (final q in queries) {
      runQuery(q);
    }
  }
  sw.stop();
  return sw.elapsedMicroseconds / (queries.length * repeats);
}

void main() {
  test('SearchIndex repeated queries outperform unindexed searchSite and scale linearly from 1x to 4x', () {
    final now = DateTime.utc(2026, 12, 5, 10, 0);
    final corpus1x = _buildSyntheticCorpus(1, now: now);
    final corpus4x = _buildSyntheticCorpus(4, now: now);

    final index1x = SearchIndex(corpus1x);
    final index4x = SearchIndex(corpus4x);

    _expectIndexedMatchesBaseline(index1x, corpus1x, _benchmarkQueries);

    // Warm up JIT.
    _measurePerQueryUs(_benchmarkQueries, index1x.query);
    _measurePerQueryUs(_benchmarkQueries, index4x.query);
    _measurePerQueryUs(_benchmarkQueries, (q) => searchSite(q, corpus1x));

    const indexedRepeats = 20;
    final baselinePerQueryUs = _measurePerQueryUs(_benchmarkQueries, (q) => searchSite(q, corpus1x));
    final indexed1xPerQueryUs = _measurePerQueryUs(_benchmarkQueries, index1x.query, repeats: indexedRepeats);
    final indexed4xPerQueryUs = _measurePerQueryUs(_benchmarkQueries, index4x.query, repeats: indexedRepeats);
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