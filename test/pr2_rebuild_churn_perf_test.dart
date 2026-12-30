import 'dart:async';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/item_detail.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/reminders.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/activities_page.dart';
import 'package:church_portal/ui/pages/category_page.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:church_portal/ui/pages/custom_page.dart';
import 'package:church_portal/ui/pages/education_page.dart';
import 'package:church_portal/ui/pages/item_detail_page.dart';
import 'package:church_portal/ui/pages/search_page.dart';
import 'package:church_portal/ui/widgets/reminder_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _PerfRepo extends SeedRepository {
  final StreamController<FeatureSettings> featuresCtrl;
  final List<Meeting> meetingList;
  final List<Activity> activityList;
  final List<CustomCategory> categoryList;
  final List<CustomPage> pageList;
  int seasonsSubscribes = 0;
  _PerfRepo({required this.featuresCtrl, this.meetingList = const [], this.activityList = const [], this.categoryList = const [], this.pageList = const []}) : super(SeedData(const {}));
  @override Stream<FeatureSettings> features() => featuresCtrl.stream;
  @override
  Stream<List<T>> watchCollection<T>(
    String collection,
    T Function(String id, Map<String, dynamic> data) fromMap, {
    int Function(T a, T b)? sort,
  }) =>
      switch (collection) {
        'meetings' => Stream.value(meetingList as List<T>),
        'activities' => Stream.value(activityList as List<T>),
        _ => super.watchCollection(collection, fromMap, sort: sort),
      };
  @override Stream<List<CustomCategory>> categories() => Stream.value(categoryList);
  @override Stream<List<CustomPage>> pages() => Stream.value(pageList);
  @override Stream<List<Season>> seasons() { seasonsSubscribes++; return Stream.value(const []); }
}

class _FixedReminders extends UserRemindersNotifier {
  final List<Reminder> initial;
  _FixedReminders(this.initial);
  @override List<Reminder> build() => initial;
}

Future<int> _countRebuilds(WidgetTester tester, String typeName, Future<void> Function() run) async {
  var count = 0;
  final prev = debugOnRebuildDirtyWidget;
  debugOnRebuildDirtyWidget = (Element e, bool builtOnce) {
    if (e.widget.runtimeType.toString() == typeName) count++;
    prev?.call(e, builtOnce);
  };
  try { await run(); } finally { debugOnRebuildDirtyWidget = prev; }
  return count;
}

Widget _app(List<dynamic> overrides, Widget child) => ProviderScope(key: UniqueKey(), overrides: overrides.cast(), child: MaterialApp(locale: const Locale('ar'), supportedLocales: const [Locale('ar'), Locale('en')], localizationsDelegates: GlobalMaterialLocalizations.delegates, theme: buildTheme(const Locale('ar')), home: Scaffold(body: child)));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CairoTime.ensureInitialized);

  test('providers skip idle 30s ticks and unrelated FeatureSettings mutations', () async {
    final nowCtrl = StreamController<DateTime>.broadcast();
    final featCtrl = StreamController<FeatureSettings>.broadcast();
    addTearDown(() async { await nowCtrl.close(); await featCtrl.close(); });
    const mass = Liturgy(id: 'm1', type: 'mass', nameAr: 'قداس', nameEn: 'Mass', weekday: 5, start: '07:00', end: '09:00');
    final c = ProviderContainer(overrides: [nowProvider.overrideWith((_) => nowCtrl.stream), featuresStreamProvider.overrideWithStream((_) => featCtrl.stream), liturgiesProvider.overrideWith((_) => Stream.value([mass])), seasonsProvider.overrideWith((_) => Stream.value(const [])), rawPagesProvider.overrideWith((_) => Stream.value(const [])), entriesProvider.overrideWith((_) => Stream.value(const []))]);
    addTearDown(c.dispose);
    var massN = 0, customN = 0, themeN = 0;
    c.listen(nextMassProvider, (_, _) => massN++);
    c.listen(customScheduleNowProvider, (_, _) => customN++);
    c.listen(activeThemeProvider, (_, _) => themeN++);
    featCtrl.add(FeatureSettings.defaults);
    nowCtrl.add(CairoTime.at(2026, 12, 11, 6 * 60));
    await pumpEventQueue();
    for (var i = 0;
        i < 50 &&
            (!c.read(nowProvider).hasValue ||
                !c.read(featuresStreamProvider).hasValue ||
                !c.read(liturgiesProvider).hasValue ||
                !c.read(seasonsProvider).hasValue ||
                !c.read(rawPagesProvider).hasValue ||
                !c.read(entriesProvider).hasValue);
        i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await pumpEventQueue();
    }
    final bMass = massN, bCustom = customN, bTheme = themeN;
    nowCtrl.add(CairoTime.at(2026, 12, 11, 6 * 60 + 1));
    featCtrl.add(FeatureSettings.defaults.copyWith(englishEnabled: false, heroMotion: false));
    await pumpEventQueue();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await pumpEventQueue();
    expect((massN, customN, themeN), (bMass, bCustom, bTheme));
    nowCtrl.add(CairoTime.at(2026, 12, 11, 7 * 60 + 1));
    await pumpEventQueue();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await pumpEventQueue();
    expect(massN, bMass + 1);
  });

  testWidgets('ItemDetailPage, ReminderSheet, MyRemindersSection skip idle 30s ticks and update at boundaries', (tester) async {
    final nowCtrl = StreamController<DateTime>.broadcast();
    final featCtrl = StreamController<FeatureSettings>.broadcast();
    addTearDown(() async { await nowCtrl.close(); await featCtrl.close(); });
    const mtg = Meeting(id: 'mtg1', stage: 'youth', nameAr: 'شباب', nameEn: 'Youth', weekday: 5, start: '18:00', end: '19:30', details: ItemDetails(detailsEnabled: true, detailsAr: 'تفاصيل'));
    final repo = _PerfRepo(featuresCtrl: featCtrl, meetingList: const [mtg]);
    final t0 = CairoTime.at(2026, 12, 11, 17 * 60);
    await tester.pumpWidget(_app([repositoryProvider.overrideWithValue(repo), nowProvider.overrideWith((_) => nowCtrl.stream)], const ItemDetailPage(kind: DetailKind.meeting, id: 'mtg1')));
    await tester.pumpAndSettle();
    featCtrl.add(FeatureSettings.defaults); nowCtrl.add(t0); await tester.pumpAndSettle();
    expect(await _countRebuilds(tester, '_DetailView', () async { nowCtrl.add(t0.add(const Duration(seconds: 30))); await tester.pumpAndSettle(); }), 0);
    expect(await _countRebuilds(tester, '_DetailView', () async { nowCtrl.add(CairoTime.at(2026, 12, 11, 18 * 60 + 1)); await tester.pumpAndSettle(); }), greaterThan(0));
    await tester.pumpWidget(_app([repositoryProvider.overrideWithValue(repo), priestsProvider.overrideWith((_) => Stream.value(const [Priest(id: 'p1', name: 'أبونا', nameEn: 'Fr', details: ItemDetails(detailsEnabled: true, detailsAr: 'سيرة'))]))], const ItemDetailPage(kind: DetailKind.priest, id: 'p1')));
    await tester.pumpAndSettle(); featCtrl.add(FeatureSettings.defaults); await tester.pumpAndSettle();
    expect(await _countRebuilds(tester, 'ItemDetailPage', () async { featCtrl.add(FeatureSettings.defaults.copyWith(englishEnabled: false, heroMotion: false)); await tester.pumpAndSettle(); }), 0);
    featCtrl.add(FeatureSettings.defaults.copyWith(sections: const {Sections.priests: false})); await tester.pumpAndSettle();
    expect(find.text('أبونا'), findsNothing);
    final startsAt = CairoTime.at(2026, 12, 11, 19 * 60);
    await tester.pumpWidget(_app([repositoryProvider.overrideWithValue(repo), nowProvider.overrideWith((_) => nowCtrl.stream)], Builder(builder: (ctx) => ElevatedButton(onPressed: () => showReminderSheet(ctx, eventKey: 'mass:m1', title: const {'ar': 'قداس', 'en': 'Mass'}, startsAt: startsAt, recurring: false, isWeb: false), child: const Text('open')))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('open')); await tester.pumpAndSettle();
    featCtrl.add(FeatureSettings.defaults); nowCtrl.add(t0); await tester.pumpAndSettle();
    expect(await _countRebuilds(tester, '_ReminderConfigSheet', () async { nowCtrl.add(CairoTime.at(2026, 12, 11, 17 * 60 + 1)); await tester.pumpAndSettle(); }), 0);
    expect(await _countRebuilds(tester, '_ReminderConfigSheet', () async { nowCtrl.add(CairoTime.at(2026, 12, 11, 18 * 60 + 50)); await tester.pumpAndSettle(); }), greaterThan(0));

    final rem = Reminder(eventKey: 'mass:m1', title: const {'ar': 'قداس', 'en': 'Mass'}, startsAt: startsAt, lead: 15, createdAt: t0);
    await tester.pumpWidget(_app([repositoryProvider.overrideWithValue(repo), nowProvider.overrideWith((_) => nowCtrl.stream), userRemindersProvider.overrideWith(() => _FixedReminders([rem]))], const MyRemindersSection()));
    await tester.pumpAndSettle();
    nowCtrl.add(t0); await tester.pumpAndSettle();
    expect(await _countRebuilds(tester, 'MyRemindersSection', () async { nowCtrl.add(CairoTime.at(2026, 12, 11, 17 * 60 + 1)); await tester.pumpAndSettle(); }), 0);
    expect(await _countRebuilds(tester, 'MyRemindersSection', () async { nowCtrl.add(CairoTime.at(2026, 12, 11, 19 * 60 + 1)); await tester.pumpAndSettle(); }), greaterThan(0));
  });

  testWidgets('Scoped public pages skip unrelated FeatureSettings mutations & idle /search has 0 seasons reads', (tester) async {
    final featCtrl = StreamController<FeatureSettings>.broadcast();
    addTearDown(featCtrl.close);
    final t0 = CairoTime.at(2026, 12, 11, 10 * 60);
    final repo = _PerfRepo(featuresCtrl: featCtrl, activityList: const [Activity(id: 'a1', category: 'scouts', titleAr: 'كشافة', titleEn: 'Scouts', link: 'https://example.com')], meetingList: const [Meeting(id: 'm1', stage: 'youth', nameAr: 'شباب', nameEn: 'Youth', weekday: 5, start: '18:00')], categoryList: const [CustomCategory(id: 'c1', slug: 'youth-cat', nameAr: 'شباب', nameEn: 'Youth')], pageList: const [CustomPage(id: 'p1', slug: 'info', titleAr: 'معلومات', titleEn: 'Info', blocks: [PageBlock(type: BlockTypes.paragraph, textAr: 'نص', textEn: 'Text')])]);
    Future<void> checkPage(Widget w, String typeName) async {
      await tester.pumpWidget(_app([repositoryProvider.overrideWithValue(repo), nowProvider.overrideWith((_) => Stream.value(t0))], w));
      await tester.pumpAndSettle(); featCtrl.add(FeatureSettings.defaults); await tester.pumpAndSettle();
      expect(await _countRebuilds(tester, typeName, () async { featCtrl.add(FeatureSettings.defaults.copyWith(englishEnabled: false, heroMotion: false)); await tester.pumpAndSettle(); }), 0, reason: typeName);
    }
    await checkPage(const ActivitiesPage(), '_ActivityCard');
    await checkPage(const EducationPage(), '_MeetingCard');
    await checkPage(const CategoryPage(slug: 'youth-cat'), 'CategoryPage');
    await checkPage(const CustomPageView(slug: 'info'), 'CustomPageView');
    await checkPage(const ContactPage(), 'ContactPage');
    repo.seasonsSubscribes = 0;
    await tester.pumpWidget(_app([repositoryProvider.overrideWithValue(repo), nowProvider.overrideWith((_) => Stream.value(t0))], const SearchPage()));
    await tester.pumpAndSettle(); featCtrl.add(FeatureSettings.defaults); await tester.pumpAndSettle();
    expect(repo.seasonsSubscribes, 0);
  });
}
