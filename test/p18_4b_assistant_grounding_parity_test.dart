// P18-4b (ADR-215): Lane A client-only assistant grounding parity tests
// covering route/slug visibility gating across all link surfaces and
// boundary-aware custom-page block budgeting within _pageTextBudget = 2500.
import 'package:church_portal/domain/assistant_context.dart';
import 'package:church_portal/domain/assistant_notices.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

const _church = ChurchSettings(
  nameAr: 'كنيسة تجريبية',
  nameEn: 'Test Church',
  addressAr: 'العصافرة',
  addressEn: 'El-Asafra',
);

final _now = DateTime.utc(2026, 11, 3, 10);

class _CustomFixture {
  const _CustomFixture({
    this.pages = const [],
    this.categories = const [],
    this.entries = const [],
  });

  final List<CustomPage> pages;
  final List<CustomCategory> categories;
  final List<CategoryEntry> entries;
}

String _buildPrompt({
  FeatureSettings features = FeatureSettings.defaults,
  List<Alert> alerts = const [],
  _CustomFixture custom = const _CustomFixture(),
}) =>
    buildAssistantInstruction(AssistantPromptData(
      settings: _church,
      liturgies: const [],
      seasons: const [],
      meetings: const [],
      activities: const [],
      facilities: const [],
      now: _now,
      features: features,
      alerts: alerts,
      categories: custom.categories,
      entries: custom.entries,
      pages: custom.pages,
    ));

String _pageBlockBody(String prompt, String slug) {
  final marker = '(page /page/$slug)\n';
  final start = prompt.indexOf(marker);
  if (start == -1) return '';
  final rest = prompt.substring(start + marker.length);
  final nextSection = rest.indexOf('\n## ');
  final body = nextSection == -1 ? rest : rest.substring(0, nextSection);
  return body.endsWith('\n') ? body.substring(0, body.length - 1) : body;
}

List<String> _pageBlockLines(String prompt, String slug) =>
    [for (final line in _pageBlockBody(prompt, slug).split('\n')) if (line.isNotEmpty) line];

int _totalLineChars(List<String> lines) => lines.join('\n').length;

void _expectAllTrue(Map<String, bool> checks) => expect(checks, {for (final k in checks.keys) k: true});

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('route & slug visibility gating across all client link surfaces', () {
    final publicPage = CustomPage(
      id: 'p-open',
      slug: 'open-page',
      titleAr: 'صفحة متاحة',
      titleEn: 'Open Page',
      blocks: const [PageBlock(type: BlockTypes.paragraph, textEn: 'Public body.')],
    );
    final donationsPage = CustomPage(
      id: 'p-don',
      slug: 'donations',
      titleAr: 'التبرعات',
      titleEn: 'Donations',
      blocks: const [PageBlock(type: BlockTypes.paragraph, textEn: 'Giving info.')],
    );
    final hiddenPage = CustomPage(
      id: 'p-hid',
      slug: 'hidden-page',
      titleAr: 'مخفية',
      titleEn: 'Hidden',
      visible: false,
    );
    final futurePage = CustomPage(
      id: 'p-fut',
      slug: 'future-page',
      titleAr: 'مستقبلية',
      titleEn: 'Future',
      startsAt: _now.add(const Duration(days: 5)),
    );
    final publicCat = const CustomCategory(
      id: 'c-open',
      slug: 'open-cat',
      nameAr: 'قسم متاح',
      nameEn: 'Open Section',
    );
    final hiddenCat = const CustomCategory(
      id: 'c-hid',
      slug: 'hidden-cat',
      nameAr: 'قسم مخفي',
      nameEn: 'Hidden Section',
      visible: false,
    );

    test('Alert.link gates disabled sections, legacy aliases, unknown/admin, hidden slugs while keeping external links', () {
      final features = FeatureSettings.fromMap({
        'sections': {'activities': false, 'meetings': false, 'priests': false, 'departedPriests': false, 'history': false, 'saints': false, 'milestones': false},
      });
      final alerts = [
        Alert(id: 'a1', titleAr: 'تنبيه ١', titleEn: 'Disabled alias', bodyAr: 'نص ١', bodyEn: 'Body 1', link: '/activities'),
        Alert(id: 'a2', titleAr: 'تنبيه ٢', titleEn: 'Admin route', bodyAr: 'نص ٢', bodyEn: 'Body 2', link: '/admin'),
        Alert(id: 'a3', titleAr: 'تنبيه ٣', titleEn: 'Hidden page', bodyAr: 'نص ٣', bodyEn: 'Body 3', link: '/page/hidden-page'),
        Alert(id: 'a4', titleAr: 'تنبيه ٤', titleEn: 'Future page', bodyAr: 'نص ٤', bodyEn: 'Body 4', link: '/page/future-page'),
        Alert(id: 'a5', titleAr: 'تنبيه ٥', titleEn: 'Hidden sec', bodyAr: 'نص ٥', bodyEn: 'Body 5', link: '/section/hidden-cat'),
        Alert(id: 'a6', titleAr: 'تنبيه ٦', titleEn: 'Missing page', bodyAr: 'نص ٦', bodyEn: 'Body 6', link: '/page/missing'),
        Alert(id: 'a7', titleAr: 'تنبيه ٧', titleEn: 'Valid alias', bodyAr: 'نص ٧', bodyEn: 'Body 7', link: '/donations'),
        Alert(id: 'a8', titleAr: 'تنبيه ٨', titleEn: 'External', bodyAr: 'نص ٨', bodyEn: 'Body 8', link: 'https://example.org/info'),
        Alert(id: 'a9', titleAr: 'تنبيه ٩', titleEn: 'Phone', bodyAr: 'نص ٩', bodyEn: 'Body 9', link: 'tel:01000000000'),
      ];
      final prompt = _buildPrompt(
        features: features,
        alerts: alerts,
        custom: _CustomFixture(
          pages: [publicPage, donationsPage, hiddenPage, futurePage],
          categories: [publicCat, hiddenCat],
        ),
      );
      _expectAllTrue({
        'keepsDisabledTitle': prompt.contains('Disabled alias (تنبيه ١): Body 1 (نص ١)'),
        'omitsActivities': !prompt.contains('/activities') && !prompt.contains('/church-activities'),
        'omitsAdmin': !prompt.contains('/admin'),
        'omitsHiddenPage': !prompt.contains('/page/hidden-page'),
        'omitsFuturePage': !prompt.contains('/page/future-page'),
        'omitsHiddenCat': !prompt.contains('/section/hidden-cat'),
        'omitsMissing': !prompt.contains('/page/missing'),
        'canonicalDonations': prompt.contains('Valid alias (تنبيه ٧): Body 7 (نص ٧) Link: /page/donations'),
        'keepsHttps': prompt.contains('Link: https://example.org/info'),
        'keepsTel': prompt.contains('Link: tel:01000000000'),
      });
    });

    test('DayEvent.link gates legacy aliases, unknown/admin routes, and hidden/unscheduled custom targets', () {
      final features = FeatureSettings.fromMap({
        'sections': {'activities': false},
        'dayEvents': [
          {'date': '2026-11-04', 'titleAr': 'حدث ١', 'titleEn': 'Event Alias Off', 'link': '/activities', 'visible': true},
          {'date': '2026-11-04', 'titleAr': 'حدث ٢', 'titleEn': 'Event Hidden Page', 'link': '/page/hidden-page', 'visible': true},
          {'date': '2026-11-04', 'titleAr': 'حدث ٣', 'titleEn': 'Event Unknown', 'link': '/unknown-route', 'visible': true},
          {'date': '2026-11-04', 'titleAr': 'حدث ٤', 'titleEn': 'Event Canonical', 'link': '/donations', 'visible': true},
          {'date': '2026-11-04', 'titleAr': 'حدث ٥', 'titleEn': 'Event External', 'link': 'https://example.org/event', 'visible': true},
        ],
      });
      final prompt = _buildPrompt(
        features: features,
        custom: _CustomFixture(
          pages: [donationsPage, hiddenPage],
          categories: [publicCat],
        ),
      );
      _expectAllTrue({
        'keepsEventTitle': prompt.contains('Event Alias Off (حدث ١)'),
        'omitsDisabledAlias': !prompt.contains('/activities') && !prompt.contains('/church-activities'),
        'omitsHiddenPage': !prompt.contains('/page/hidden-page'),
        'omitsUnknown': !prompt.contains('/unknown-route'),
        'canonicalDonations': prompt.contains('Event Canonical (حدث ٤); more: /page/donations'),
        'keepsExternal': prompt.contains('Event External (حدث ٥); more: https://example.org/event'),
      });
    });

    test('CategoryEntry.externalUrl gates disabled/hidden/unknown routes while preserving entry text and phone', () {
      final features = FeatureSettings.fromMap({
        'sections': {'meetings': false},
      });
      final entries = [
        const CategoryEntry(
          id: 'e1',
          categoryId: 'c-open',
          titleAr: 'بند ١',
          titleEn: 'Disabled target',
          contactPhone: '01011111111',
          externalUrl: '/church-education',
        ),
        const CategoryEntry(
          id: 'e2',
          categoryId: 'c-open',
          titleAr: 'بند ٢',
          titleEn: 'Hidden target',
          externalUrl: '/page/hidden-page',
        ),
        const CategoryEntry(
          id: 'e3',
          categoryId: 'c-open',
          titleAr: 'بند ٣',
          titleEn: 'Admin target',
          externalUrl: '/admin',
        ),
        const CategoryEntry(
          id: 'e4',
          categoryId: 'c-open',
          titleAr: 'بند ٤',
          titleEn: 'Valid alias',
          externalUrl: '/activities',
        ),
        const CategoryEntry(
          id: 'e5',
          categoryId: 'c-open',
          titleAr: 'بند ٥',
          titleEn: 'External link',
          externalUrl: 'https://example.org/form',
        ),
      ];
      final prompt = _buildPrompt(
        features: features,
        custom: _CustomFixture(
          categories: [publicCat, hiddenCat],
          entries: entries,
          pages: [publicPage, hiddenPage],
        ),
      );
      _expectAllTrue({
        'keepsTextAndPhone': prompt.contains('- Disabled target (بند ١); phone 01011111111\n'),
        'omitsDisabledRoute': !prompt.contains('/church-education'),
        'omitsHiddenPage': !prompt.contains('/page/hidden-page'),
        'omitsAdmin': !prompt.contains('/admin'),
        'canonicalActivities': prompt.contains('- Valid alias (بند ٤); link: /church-activities'),
        'keepsExternal': prompt.contains('- External link (بند ٥); link: https://example.org/form'),
      });
    });

    test('Custom page button/link blocks filter through isPageBlockVisible and canonicalize internal links', () {
      final features = FeatureSettings.fromMap({
        'sections': {'meetings': false},
      });
      final hub = CustomPage(
        id: 'p-hub',
        slug: 'hub',
        titleAr: 'مركز',
        titleEn: 'Hub',
        blocks: const [
          PageBlock(type: BlockTypes.button, textEn: 'Off section', url: '/church-education'),
          PageBlock(type: BlockTypes.link, textEn: 'Hidden page', url: '/page/hidden-page'),
          PageBlock(type: BlockTypes.button, textEn: 'Future page', url: '/page/future-page'),
          PageBlock(type: BlockTypes.link, textEn: 'Hidden cat', url: '/section/hidden-cat'),
          PageBlock(type: BlockTypes.button, textEn: 'Admin', url: '/admin'),
          PageBlock(type: BlockTypes.button, textEn: 'Alias button', url: '/activities'),
          PageBlock(type: BlockTypes.link, textEn: 'Open page link', url: '/page/open-page'),
          PageBlock(type: BlockTypes.link, textEn: 'External', url: 'https://example.org/docs'),
          PageBlock(type: BlockTypes.button, textEn: 'Call us', url: 'tel:0123456789'),
        ],
      );
      final prompt = _buildPrompt(
        features: features,
        custom: _CustomFixture(
          pages: [hub, publicPage, hiddenPage, futurePage],
          categories: [publicCat, hiddenCat],
        ),
      );
      _expectAllTrue({
        'omitsOffSection': !prompt.contains('Off section'),
        'omitsHiddenPage': !prompt.contains('Hidden page'),
        'omitsFuturePage': !prompt.contains('Future page'),
        'omitsHiddenCat': !prompt.contains('Hidden cat'),
        'omitsAdmin': !prompt.contains('/admin'),
        'canonicalAlias': prompt.contains('- Alias button: /church-activities'),
        'keepsOpenPage': prompt.contains('- Open page link: /page/open-page'),
        'keepsHttps': prompt.contains('- External: https://example.org/docs'),
        'keepsTel': prompt.contains('- Call us: tel:0123456789'),
      });
    });

    test('Home banner notice gates legacy aliases and hidden/missing custom targets consistently', () {
      final hiddenBanner = FeatureSettings.fromMap({
        'bannerEnabled': true,
        'bannerAr': 'إعلان',
        'bannerEn': 'Notice',
        'bannerLink': '/page/hidden-page',
      });
      final aliasBanner = FeatureSettings.fromMap({
        'bannerEnabled': true,
        'bannerAr': 'إعلان',
        'bannerEn': 'Notice',
        'bannerLink': '/donations',
      });
      final promptHidden = _buildPrompt(features: hiddenBanner, custom: _CustomFixture(pages: [hiddenPage]));
      final promptAlias = _buildPrompt(features: aliasBanner, custom: _CustomFixture(pages: [donationsPage]));
      final direct = resolveHomeBannerNotice(aliasBanner, pageSlugs: const {'donations'});
      _expectAllTrue({
        'hiddenBannerTextKept': promptHidden.contains('## Home announcement banner'),
        'hiddenBannerLinkOmitted': !promptHidden.contains('/page/hidden-page'),
        'aliasBannerCanonical': promptAlias.contains('Link: /page/donations'),
        'directHelperMatches': direct?.link == '/page/donations',
      });
    });
  });

  group('boundary-aware custom-page block budgeting (2500-char ceiling)', () {
    test('oversized bilingual BlockTypes.list (20 long items) emits clipped leading items with ellipsis', () {
      final longList = PageBlock.list(
        items: [
          for (var i = 1; i <= 20; i++)
            (ar: 'بند عربي رقم $i ${'أ' * 120}', en: 'English item $i ${'x' * 120}'),
        ],
      );
      final page = CustomPage(
        id: 'p-list',
        slug: 'big-list',
        titleAr: 'قائمة طويلة',
        titleEn: 'Big List',
        blocks: [longList],
      );
      final prompt = _buildPrompt(custom: _CustomFixture(pages: [page]));
      final lines = _pageBlockLines(prompt, 'big-list');
      _expectAllTrue({
        'nonEmpty': lines.length == 1,
        'hasItem1': lines.first.contains('English item 1'),
        'omitsItem20': !lines.first.contains('English item 20'),
        'endsWithEllipsis': lines.first.endsWith('…'),
        'withinBudget': _totalLineChars(lines) <= 2500,
      });
    });

    test('oversized bilingual BlockTypes.details preserves summary and clips body within remaining budget', () {
      final page = CustomPage(
        id: 'p-det',
        slug: 'big-details',
        titleAr: 'تفاصيل',
        titleEn: 'Details Page',
        blocks: [
          for (var i = 0; i < 5; i++) PageBlock(type: BlockTypes.paragraph, textEn: 'p' * 400),
          PageBlock.details(
            summaryAr: 'ملخص مهم',
            summaryEn: 'Important FAQ Summary',
            bodyAr: 'تفاصيل طويلة ${'ب' * 380}',
            bodyEn: 'Long answer body ${'y' * 380}',
          ),
        ],
      );
      final prompt = _buildPrompt(custom: _CustomFixture(pages: [page]));
      final lines = _pageBlockLines(prompt, 'big-details');
      final detailLine = lines.last;
      _expectAllTrue({
        'hasSummary': detailLine.startsWith('- Important FAQ Summary (ملخص مهم): '),
        'hasBodyStart': detailLine.contains('Long answer body'),
        'endsWithEllipsis': detailLine.endsWith('…'),
        'withinBudget': _totalLineChars(lines) <= 2500,
      });
    });

    test('multi-block page with long narrative blocks preserves trailing donation and visible link in order', () {
      final page = CustomPage(
        id: 'p-mix',
        slug: 'mixed-page',
        titleAr: 'صفحة مختلطة',
        titleEn: 'Mixed Page',
        blocks: [
          for (var i = 0; i < 5; i++) PageBlock(type: BlockTypes.paragraph, textEn: 'a' * 400),
          PageBlock.list(
            items: [
              for (var i = 1; i <= 10; i++) (ar: 'عنصر $i ${'ج' * 80}', en: 'Item $i ${'z' * 80}'),
            ],
          ),
          PageBlock.details(
            summaryAr: 'سؤال',
            summaryEn: 'Question',
            bodyAr: 'جواب ${'د' * 300}',
            bodyEn: 'Answer ${'w' * 300}',
          ),
          const PageBlock(type: BlockTypes.donation, wallet: '01099999999', instapay: 'church@instapay'),
          const PageBlock(type: BlockTypes.button, textEn: 'Contact Office', url: '/contact'),
        ],
      );
      final prompt = _buildPrompt(custom: _CustomFixture(pages: [page]));
      final lines = _pageBlockLines(prompt, 'mixed-page');
      final joined = lines.join('\n');
      final donIdx = joined.indexOf('mobile wallet 01099999999');
      final btnIdx = joined.indexOf('- Contact Office: /contact');
      _expectAllTrue({
        'hasDonation': donIdx != -1,
        'hasButton': btnIdx != -1,
        'preservesOrder': donIdx > 0 && btnIdx > donIdx,
        'hasClippedList': joined.contains('Item 1'),
        'withinBudget': _totalLineChars(lines) <= 2500,
      });
    });

    test('assistantCustomSignature updates when link visibility or clipped page content changes', () {
      final target = CustomPage(id: 'p-t', slug: 'target', titleAr: 'هدف', titleEn: 'Target');
      final targetHidden = CustomPage(id: 'p-t', slug: 'target', titleAr: 'هدف', titleEn: 'Target', visible: false);
      final host = CustomPage(
        id: 'p-h',
        slug: 'host',
        titleAr: 'رئيسية',
        titleEn: 'Host',
        blocks: const [
          PageBlock(type: BlockTypes.button, textEn: 'Go Target', url: '/page/target'),
          PageBlock(type: BlockTypes.link, textEn: 'Activities', url: '/activities'),
        ],
      );
      final sigVisible = assistantCustomSignature(features: FeatureSettings.defaults, pages: [host, target]);
      final sigHidden = assistantCustomSignature(features: FeatureSettings.defaults, pages: [host, targetHidden]);
      final sigOffActivities = assistantCustomSignature(
        features: FeatureSettings.fromMap({'sections': {'activities': false}}),
        pages: [host, target],
      );
      _expectAllTrue({
        'changesOnHiddenTarget': sigVisible != sigHidden,
        'changesOnSectionToggle': sigVisible != sigOffActivities,
        'canonicalInVisibleSig': sigVisible.contains('/church-activities') && sigVisible.contains('/page/target'),
      });
    });
  });
}
