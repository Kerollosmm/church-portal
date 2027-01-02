import 'package:church_portal/core/launch.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/news_archive_service.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/item_detail.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/about_page.dart';
import 'package:church_portal/ui/pages/activities_page.dart';
import 'package:church_portal/ui/pages/home_page.dart' show PhoneRow;
import 'package:church_portal/ui/pages/item_detail_page.dart';
import 'package:church_portal/ui/pages/news_page.dart';
import 'package:church_portal/ui/pages/public_services_page.dart';
import 'package:church_portal/ui/pages/readings_date_picker.dart';
import 'package:church_portal/ui/pages/search_page.dart';
import 'package:church_portal/ui/widgets/common.dart' show Footer;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

final _easternDigitsRe = RegExp(r'[\u0660-\u0669\u06F0-\u06F9]');

class _BidiMigrationRepo extends SeedRepository implements NewsArchiveService {
  final List<Activity> activitiesList;
  final List<Facility> facilitiesList;
  final List<Priest> priestsList;
  final List<Alert> alertsList;
  final ChurchSettings? settingsOverride;

  _BidiMigrationRepo({
    this.activitiesList = const [],
    this.facilitiesList = const [],
    this.priestsList = const [],
    this.alertsList = const [],
    this.settingsOverride,
  }) : super(SeedData(const {}));

  @override
  Stream<ChurchSettings> settings() =>
      settingsOverride != null ? Stream.value(settingsOverride!) : super.settings();

  @override
  Future<NewsArchivePage> newsArchivePage({
    int limit = 25,
    Object? startAfter,
    DateTime? now,
  }) async =>
      NewsArchivePage(items: alertsList);

  @override
  Stream<List<T>> watchCollection<T>(
    String collection,
    T Function(String id, Map<String, dynamic> data) fromMap, {
    int Function(T a, T b)? sort,
  }) =>
      switch (collection) {
        'activities' => Stream.value(activitiesList as List<T>),
        'facilities' => Stream.value(facilitiesList as List<T>),
        'priests' => Stream.value(priestsList as List<T>),
        'alerts' => Stream.value(alertsList as List<T>),
        _ => super.watchCollection(collection, fromMap, sort: sort),
      };
}

Widget _wrapAr(Widget home, {ContentRepository? repo}) {
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (_, _) => Scaffold(body: home)),
      GoRoute(path: '/search', builder: (_, _) => const Scaffold(body: SearchPage())),
      GoRoute(path: '/news', builder: (_, _) => const Scaffold(body: NewsPage())),
      GoRoute(
        path: '/church-activities/:id',
        builder: (_, st) => Scaffold(body: ItemDetailPage(kind: DetailKind.activity, id: st.pathParameters['id']!)),
      ),
      GoRoute(
        path: '/public-services/:id',
        builder: (_, st) => Scaffold(body: ItemDetailPage(kind: DetailKind.facility, id: st.pathParameters['id']!)),
      ),
    ],
  );
  return ProviderScope(
    overrides: [
      repositoryProvider.overrideWithValue(repo ?? _BidiMigrationRepo()),
      featuresProvider.overrideWithValue(FeatureSettings.defaults),
    ],
    child: MaterialApp.router(
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(const Locale('ar')),
      routerConfig: router,
    ),
  );
}

String _allVisibleText(WidgetTester tester) => [
      ...tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? ''),
      ...tester.widgetList<SelectableText>(find.byType(SelectableText)).map((t) => t.data ?? ''),
    ].join('\n');

String _keyText(WidgetTester tester, Key key) => tester
    .widgetList<Text>(find.descendant(of: find.byKey(key), matching: find.byType(Text)))
    .map((t) => t.data ?? '')
    .join(' ');

void main() {
  testWidgets('/activities normalizes and isolates title, schedule, and desc in Arabic RTL', (tester) async {
    final repo = _BidiMigrationRepo(
      activitiesList: const [
        Activity(
          id: 'act-1',
          category: 'choir',
          titleAr: 'كورال قاعة ٣',
          titleEn: 'Choir Hall 3',
          scheduleAr: 'السبت ٠٨:٠٠ – ١٠:٠٠',
          scheduleEn: 'Sat 08:00 - 10:00',
          descAr: 'للحجز +٢٠ ١٢ ٣٤٥٦ ٧٨٩٠ بنسبة 100%',
          descEn: 'Call +20 12 3456 7890',
        ),
      ],
    );
    await tester.pumpWidget(_wrapAr(const ActivitiesPage(), repo: repo));
    await tester.pumpAndSettle();

    final text = _allVisibleText(tester);
    expect(_easternDigitsRe.hasMatch(text), isFalse, reason: text);
    expect(
      text,
      allOf(
        contains('كورال قاعة \u20663\u2069'),
        contains('\u206608:00 – 10:00\u2069'),
        contains('\u2066+20 12 3456 7890\u2069'),
        contains('\u2066100%\u2069'),
      ),
    );
  });

  testWidgets('/public-services normalizes and isolates facility name, desc, and hours in Arabic RTL', (tester) async {
    final repo = _BidiMigrationRepo(
      facilitiesList: const [
        Facility(
          id: 'fac-1',
          type: 'nursery',
          nameAr: 'حضانة رقم ٢',
          nameEn: 'Nursery 2',
          descAr: 'تستقبل ٢٠ طفل يومياً',
          descEn: '20 kids',
          hoursAr: '٠٨:٠٠ – ١٤:٠٠',
          hoursEn: '08:00 - 14:00',
        ),
      ],
    );
    await tester.pumpWidget(_wrapAr(const PublicServicesPage(), repo: repo));
    await tester.pumpAndSettle();

    final text = _allVisibleText(tester);
    expect(_easternDigitsRe.hasMatch(text), isFalse, reason: text);
    expect(
      text,
      allOf(
        contains('حضانة رقم \u20662\u2069'),
        contains('تستقبل \u206620\u2069 طفل يومياً'),
        contains('\u206608:00 – 14:00\u2069'),
      ),
    );
  });

  testWidgets('/news normalizes and isolates title, body, and formatted date in Arabic RTL', (tester) async {
    final repo = _BidiMigrationRepo(
      alertsList: [
        Alert(
          id: 'news-1',
          titleAr: 'إعلان نهضة ٢٠٢٦',
          titleEn: 'Revival 2026',
          bodyAr: 'من ٠٨:٠٠ - ١٠:٠٠ للاستعلام +٢٠ ١٢ ٣٤٥٦ ٧٨٩٠',
          bodyEn: '08:00 - 10:00',
          startsAt: DateTime.utc(2026, 6, 15, 8),
          updatedAt: DateTime.utc(2026, 6, 15, 8),
        ),
      ],
    );
    final nativeShares = <({String title, String text, String? url})>[];
    debugNativeShare = ({required String title, required String text, String? url}) async {
      nativeShares.add((title: title, text: text, url: url));
      return ShareOutcome.shared;
    };
    addTearDown(() => debugNativeShare = null);

    await tester.pumpWidget(_wrapAr(const NewsPage(), repo: repo));
    await tester.pumpAndSettle();

    final text = _allVisibleText(tester);
    expect(_easternDigitsRe.hasMatch(text), isFalse, reason: text);
    expect(
      text,
      allOf(
        contains('إعلان نهضة \u20662026\u2069'),
        contains('\u206608:00 - 10:00\u2069'),
        contains('\u2066+20 12 3456 7890\u2069'),
        contains('\u206615\u2069 يونيو \u20662026\u2069'),
      ),
    );

    final shareBtn = find.byKey(const ValueKey('newsShare-news-1'));
    expect(tester.widget<IconButton>(find.descendant(of: shareBtn, matching: find.byType(IconButton))).tooltip,
        contains('إعلان نهضة \u20662026\u2069'));
    await tester.tap(shareBtn);
    await tester.pump();
    expect(nativeShares, hasLength(1));
    expect(nativeShares.single.title, 'إعلان نهضة ٢٠٢٦');
    expect(nativeShares.single.title, isNot(contains('\u2066')));
  });

  testWidgets('ItemDetailPage normalizes and isolates schedule, summary, details, note, and custom fields', (tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = _BidiMigrationRepo(
      activitiesList: const [
        Activity(
          id: 'act-detail',
          category: 'youth',
          titleAr: 'اجتماع الشباب',
          titleEn: 'Youth',
          scheduleAr: 'الجمعة ١٨:٠٠ – ٢٠:٠٠',
          scheduleEn: 'Fri 18:00 - 20:00',
          descAr: 'حضور ٥٠ شاباً',
          descEn: '50 youth',
          details: ItemDetails(
            detailsAr: 'التفاصيل لعام ٢٠٢٦ بنسبة 100%',
            contactNoteAr: 'اتصل من ٠٩:٠٠ - ١٢:٠٠',
            extraFields: [
              CustomField(titleAr: 'قاعة رقم ٤', valueAr: 'سعة ١٢٠ فرد'),
            ],
          ),
        ),
      ],
    );
    await tester.pumpWidget(_wrapAr(const ItemDetailPage(kind: DetailKind.activity, id: 'act-detail'), repo: repo));
    await tester.pumpAndSettle();

    final text = _allVisibleText(tester);
    expect(_easternDigitsRe.hasMatch(text), isFalse, reason: text);
    expect(
      text,
      allOf(
        contains('\u206618:00 – 20:00\u2069'),
        contains('حضور \u206650\u2069 شاباً'),
        contains('لعام \u20662026\u2069 بنسبة \u2066100%\u2069'),
        contains('\u206609:00 - 12:00\u2069'),
        contains('قاعة رقم \u20664\u2069'),
        contains('سعة \u2066120\u2069 فرد'),
      ),
    );
  });

  testWidgets('/about PriestCard isolates ordination, hegumen, and departed dates in Arabic RTL', (tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = _BidiMigrationRepo(
      priestsList: const [
        Priest(
          id: 'p-1',
          name: 'القمص المتنيح تادرس',
          rank: 'hegumen',
          status: 'departed',
          ordinationDate: '1987-06-14',
          hegumenDate: '2010',
          departedDate: '2024-01-05',
        ),
      ],
    );
    await tester.pumpWidget(_wrapAr(const AboutPage(), repo: repo));
    await tester.pumpAndSettle();

    final text = _allVisibleText(tester);
    expect(
      text,
      allOf(
        contains('\u206614\u2069 يونيو \u20661987\u2069'),
        contains('\u20662010\u2069'),
        contains('\u20665\u2069 يناير \u20662024\u2069'),
      ),
    );
  });

  testWidgets('ReadingsDatePickerDialog isolates Coptic year and preview numerals in Arabic RTL', (tester) async {
    await tester.pumpWidget(
      _wrapAr(
        ReadingsDatePickerDialog(
          initialDate: DateTime.utc(2026, 12, 25),
          firstDate: DateTime.utc(2026, 1, 1),
          lastDate: DateTime.utc(2027, 12, 31),
          pal: OccasionColors.golden,
          isAr: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final yearText = tester.widget<Text>(find.byKey(const Key('datePickerYearLabel'))).data ?? '';
    final previewText = tester.widget<Text>(
      find.descendant(of: find.byKey(const Key('datePickerPreview')), matching: find.byType(Text)),
    ).data ?? '';
    expect(yearText, '\u20661743\u2069 ش');
    expect(previewText, allOf(contains('\u20661743\u2069'), contains('\u206625\u2069'), contains('\u20662026\u2069')));
  });

  testWidgets('/search normalizes and isolates result tiles, group headers, and filter chip counts', (tester) async {
    final repo = _BidiMigrationRepo(
      activitiesList: const [
        Activity(
          id: 'a1',
          category: 'choir',
          titleAr: 'فصل ١ للترانيم',
          titleEn: 'Choir 1',
          scheduleAr: 'الأحد ٠٩:٠٠ – ١١:٠٠',
          scheduleEn: 'Sun 09:00 - 11:00',
          descAr: 'للمرحلة ٥ للترانيم',
          descEn: 'Grade 5',
        ),
      ],
      facilitiesList: const [
        Facility(
          id: 'f1',
          type: 'library',
          nameAr: 'مكتبة الترانيم ٢',
          nameEn: 'Hymns Library 2',
          hoursAr: '١٠:٠٠ – ١٢:٠٠',
          hoursEn: '10:00 - 12:00',
        ),
      ],
    );
    await tester.pumpWidget(_wrapAr(const SearchPage(initialQuery: 'ترانيم'), repo: repo));
    await tester.pumpAndSettle();

    final text = _allVisibleText(tester);
    expect(_easternDigitsRe.hasMatch(text), isFalse, reason: text);
    expect(
      text,
      allOf(
        contains('فصل \u20661\u2069 للترانيم'),
        contains('\u206609:00 – 11:00\u2069'),
      ),
    );
    expect(
      {
        'filterAll': _keyText(tester, const Key('search-filter-all')),
        'filterActivity': _keyText(tester, const ValueKey('search-filter-activity')),
        'filterFacility': _keyText(tester, const ValueKey('search-filter-facility')),
        'groupActivity': _keyText(tester, const ValueKey('search-group-activity')),
        'groupFacility': _keyText(tester, const ValueKey('search-group-facility')),
      },
      {
        'filterAll': contains('(\u20662\u2069)'),
        'filterActivity': contains('(\u20661\u2069)'),
        'filterFacility': contains('(\u20661\u2069)'),
        'groupActivity': contains('(\u20661\u2069)'),
        'groupFacility': contains('(\u20661\u2069)'),
      },
    );
  });

  testWidgets('PhoneRow and Footer normalize Eastern Arabic digits while preserving LTR directionality', (tester) async {
    const arPhone = PhoneEntry(labelAr: 'مكتب الكنيسة', labelEn: 'Office', number: '٠١٢٣٤٥٦٧٨٩٠', isMobile: true);
    final repo = _BidiMigrationRepo(
      settingsOverride: const ChurchSettings(
        nameAr: 'الكنيسة',
        nameEn: 'Church',
        addressAr: 'العصافرة',
        addressEn: 'El-Asafra',
        phones: [arPhone],
      ),
    );
    await tester.pumpWidget(
      _wrapAr(
        SingleChildScrollView(
          child: Column(
            children: const [
              PhoneRow(phone: arPhone),
              Footer(),
            ],
          ),
        ),
        repo: repo,
      ),
    );
    await tester.pumpAndSettle();

    final phoneRowTexts = tester.widgetList<Text>(
      find.descendant(of: find.byType(PhoneRow), matching: find.byType(Text)),
    );
    final footerBtnText = tester.widget<Text>(
      find.descendant(of: find.byKey(const Key('footerPhone-٠١٢٣٤٥٦٧٨٩٠')), matching: find.byType(Text)),
    );
    expect(phoneRowTexts.any((t) => t.data == '01234567890'), isTrue);
    expect(footerBtnText.data, '01234567890');
    expect(footerBtnText.textDirection, TextDirection.ltr);
  });
}
