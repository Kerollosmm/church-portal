import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/item_detail.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/schedule_date_preview.dart';
import 'package:church_portal/ui/pages/education_page.dart';
import 'package:church_portal/ui/pages/item_detail_page.dart';
import 'package:church_portal/ui/pages/mass_schedule_page.dart';
import 'package:church_portal/ui/widgets/cards.dart'
    show AddToCalendarButton, LiturgyCard, preloadEventCardMenuForTest;
import 'package:church_portal/ui/widgets/ics_download.dart';
import 'package:church_portal/ui/widgets/remind_me.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

tz.TZDateTime _cairo(int y, int m, int d, [int h = 0, int min = 0]) =>
    CairoTime.at(y, m, d, h * 60 + min);

/// ADR-142: each occurrence tile is keyed by `preview-hit-<id>-<epochMs>`.
Finder _previewHit(String liturgyId) => find.byWidgetPredicate(
      (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('preview-hit-$liturgyId-'),
      description: 'preview tile of $liturgyId',
    );

class _FakeBackend extends AdminBackend {
  final Map<String, List<AdminDoc>> _lists;
  final List<(String col, String? id, Map<String, dynamic> data)> saves = [];

  _FakeBackend(Map<String, List<AdminDoc>> lists)
      : _lists = {for (final e in lists.entries) e.key: List<AdminDoc>.of(e.value)};

  @override
  String get actor => 'admin@church.org';

  @override
  Stream<List<AdminDoc>> watch(String collection) =>
      Stream.value(List<AdminDoc>.of(_lists[collection] ?? const []));

  @override
  Stream<AdminDoc?> watchDoc(String path) => Stream.value(null);

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async {
    saves.add((collection, id, Map<String, dynamic>.from(data)));
    return id ?? 'new-1';
  }

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {}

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

class _PublicRepo extends SeedRepository {
  final List<Liturgy> lits;
  final List<Meeting> meetingsList;

  _PublicRepo(
    super.seed, {
    this.lits = const [],
    this.meetingsList = const [],
  });

  @override
  Stream<List<Liturgy>> liturgies() => Stream.value(lits);

  @override
  Stream<List<Season>> seasons() => Stream.value(const []);

  @override
  Stream<List<T>> watchCollection<T>(
    String collection,
    T Function(String id, Map<String, dynamic> data) fromMap, {
    int Function(T a, T b)? sort,
  }) =>
      collection == 'meetings'
          ? Stream.value(meetingsList as List<T>)
          : super.watchCollection(collection, fromMap, sort: sort);

  @override
  Stream<FeatureSettings> features() => Stream.value(const FeatureSettings(
        pushSettings: PushSettings(enabled: true, reminderSources: {'lit', 'mtg'}),
      ));
}

Widget _wrap(Widget child, {Locale locale = const Locale('ar')}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(
        locale,
        palette: ThemePresets.palettes[ThemePresets.goldenHour]!.normalized(),
        key: ThemePresets.goldenHour,
      ),
      home: Scaffold(body: child),
    );

void main() {
  late SeedData seed;

  setUpAll(() async {
    CairoTime.ensureInitialized();
    registerAdminStrings();
    await RemindMeButton.preloadSheetForTest();
    await preloadEventCardMenuForTest();
    final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
    seed = SeedData(raw);
  });

  group('MassSchedulePage validity window across 320/400/1400 px RTL & LTR (#163)', () {
    // 2026-11-13 is Friday (weekday 5) .. 2026-11-27 is Friday
    final from = DateTime.utc(2026, 11, 12, 22, 0); // 2026-11-13 Cairo
    final until = DateTime.utc(2026, 11, 26, 22, 0); // 2026-11-27 Cairo
    final limitedLit = Liturgy(
      id: 'lit-limited',
      type: 'mass',
      nameAr: 'قداس شتوي محدود',
      nameEn: 'Limited Winter Mass',
      weekday: 5,
      start: '09:00',
      end: '11:00',
      validFrom: from,
      validUntil: until,
    );

    testWidgets('before / inside (with Until pill) / after validity window', (tester) async {
      final before = _cairo(2026, 11, 1, 12, 0); // > 7 days before validFrom
      final inside = _cairo(2026, 11, 20, 8, 0); // Friday inside window
      final after = _cairo(2026, 11, 28, 12, 0);

      for (final width in [320.0, 400.0, 1400.0]) {
        for (final locale in const [Locale('ar'), Locale('en')]) {
          tester.view.physicalSize = Size(width, 2800);
          tester.view.devicePixelRatio = 1;

          final name = locale.languageCode == 'ar' ? 'قداس شتوي محدود' : 'Limited Winter Mass';
          final fridayLabel = locale.languageCode == 'ar' ? 'الجمعة' : 'Friday';

          Future<void> selectFriday() async {
            final chip = find.widgetWithText(ChoiceChip, fridayLabel);
            await tester.ensureVisible(chip);
            await tester.tap(chip);
            await tester.pumpAndSettle();
          }

          // Before validFrom
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpWidget(ProviderScope(
            key: ValueKey('ms-before-$width-${locale.languageCode}'),
            overrides: [
              repositoryProvider.overrideWithValue(_PublicRepo(seed, lits: [limitedLit])),
              nowProvider.overrideWith((ref) => Stream.value(before)),
            ],
            child: _wrap(const MassSchedulePage(), locale: locale),
          ));
          await tester.pumpAndSettle();
          await selectFriday();
          expect(find.text(name), findsNothing, reason: 'before w=$width locale=$locale');
          expect(find.byType(LiturgyCard), findsNothing);
          expect(find.byKey(const ValueKey('validUntilPill-lit-limited')), findsNothing);
          expect(tester.takeException(), isNull);

          // Inside window (select Friday tab deterministically)
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpWidget(ProviderScope(
            key: ValueKey('ms-inside-$width-${locale.languageCode}'),
            overrides: [
              repositoryProvider.overrideWithValue(_PublicRepo(seed, lits: [limitedLit])),
              nowProvider.overrideWith((ref) => Stream.value(inside)),
            ],
            child: _wrap(const MassSchedulePage(), locale: locale),
          ));
          await tester.pumpAndSettle();
          await selectFriday();
          expect(find.text(name), findsWidgets, reason: 'inside w=$width locale=$locale');
          expect(find.byType(LiturgyCard), findsOneWidget);
          expect(find.byKey(const ValueKey('validUntilPill-lit-limited')), findsOneWidget);
          expect(
            find.text(locale.languageCode == 'ar'
                ? 'حتى \u206627\u2069 نوفمبر \u20662026\u2069'
                : 'Until \u206627\u2069 Nov \u20662026\u2069'),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);

          // After validUntil
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpWidget(ProviderScope(
            key: ValueKey('ms-after-$width-${locale.languageCode}'),
            overrides: [
              repositoryProvider.overrideWithValue(_PublicRepo(seed, lits: [limitedLit])),
              nowProvider.overrideWith((ref) => Stream.value(after)),
            ],
            child: _wrap(const MassSchedulePage(), locale: locale),
          ));
          await tester.pumpAndSettle();
          await selectFriday();
          expect(find.text(name), findsNothing, reason: 'after w=$width locale=$locale');
          expect(find.byType(LiturgyCard), findsNothing);
          expect(find.byKey(const ValueKey('validUntilPill-lit-limited')), findsNothing);
          expect(tester.takeException(), isNull);
        }
      }
      tester.view.reset();
    });
  });

  group('EducationPage validity window across 320/400/1400 px RTL & LTR (#163)', () {
    final from = DateTime.utc(2026, 11, 14, 22, 0); // 2026-11-15 Cairo
    final until = DateTime.utc(2026, 11, 21, 22, 0); // 2026-11-22 Cairo
    final limitedMtg = Meeting(
      id: 'mtg-limited',
      stage: 'youth',
      nameAr: 'لقاء موسمي للشباب',
      nameEn: 'Seasonal Youth Meeting',
      weekday: 5, // Friday
      start: '19:00',
      end: '21:00',
      validFrom: from,
      validUntil: until,
    );

    testWidgets('before / inside / after validity window', (tester) async {
      final before = _cairo(2026, 11, 14, 12, 0);
      final inside = _cairo(2026, 11, 18, 12, 0);
      final after = _cairo(2026, 11, 23, 12, 0);

      for (final width in [320.0, 400.0, 1400.0]) {
        for (final locale in const [Locale('ar'), Locale('en')]) {
          tester.view.physicalSize = Size(width, 1800);
          tester.view.devicePixelRatio = 1;
          final name = locale.languageCode == 'ar' ? 'لقاء موسمي للشباب' : 'Seasonal Youth Meeting';

          for (final (tag, now, visible) in [
            ('before', before, false),
            ('inside', inside, true),
            ('after', after, false),
          ]) {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpWidget(ProviderScope(
              key: ValueKey('edu-$tag-$width-${locale.languageCode}'),
              overrides: [
                repositoryProvider.overrideWithValue(_PublicRepo(seed, meetingsList: [limitedMtg])),
                nowProvider.overrideWith((ref) => Stream.value(now)),
              ],
              child: _wrap(const EducationPage(), locale: locale),
            ));
            await tester.pumpAndSettle();
            expect(find.text(name), visible ? findsOneWidget : findsNothing,
                reason: '$tag w=$width locale=$locale');
            expect(tester.takeException(), isNull, reason: '$tag w=$width locale=$locale');
          }
        }
      }
      tester.view.reset();
    });
  });

  group('ItemDetailPage meeting validity window across 320/400/1400 px RTL & LTR (#163)', () {
    final from = DateTime.utc(2026, 11, 14, 22, 0); // 2026-11-15 Cairo
    final until = DateTime.utc(2026, 11, 21, 22, 0); // 2026-11-22 Cairo
    final mtg = Meeting(
      id: 'mtg-detail',
      stage: 'youth',
      nameAr: 'اجتماع متابعة',
      nameEn: 'Follow-up Meeting',
      weekday: 5, // Friday
      start: '19:00',
      end: '21:00',
      validFrom: from,
      validUntil: until,
      details: const ItemDetails(detailsEnabled: true),
    );

    testWidgets('active shows RemindMe/Calendar + validity fact; expired hides them and shows Paused',
        (tester) async {
      final inside = _cairo(2026, 11, 18, 12, 0); // Wed before Fri Nov 20 <= Nov 22
      final after = _cairo(2026, 11, 25, 12, 0); // After Nov 22 -> nextStart == null

      for (final width in [320.0, 400.0, 1400.0]) {
        for (final locale in const [Locale('ar'), Locale('en')]) {
          tester.view.physicalSize = Size(width, 2000);
          tester.view.devicePixelRatio = 1;

          // Inside window -> RemindMe & AddToCalendar visible, paused pill hidden
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpWidget(ProviderScope(
            key: ValueKey('det-in-$width-${locale.languageCode}'),
            overrides: [
              repositoryProvider.overrideWithValue(_PublicRepo(seed, meetingsList: [mtg])),
              nowProvider.overrideWith((ref) => Stream.value(inside)),
            ],
            child: _wrap(const ItemDetailPage(kind: DetailKind.meeting, id: 'mtg-detail'), locale: locale),
          ));
          await tester.pumpAndSettle();
          expect(find.byType(RemindMeButton), findsOneWidget, reason: 'in w=$width locale=$locale');
          expect(find.byKey(const Key('detailAddToCalendar')), findsOneWidget);
          expect(find.byKey(const Key('detailPausedPill')), findsNothing);
          expect(find.text(locale.languageCode == 'ar' ? 'فترة السريان' : 'Active window'), findsOneWidget);
          expect(tester.takeException(), isNull);

          // After window -> RemindMe & AddToCalendar hidden, «متوقف حاليًا» shown
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpWidget(ProviderScope(
            key: ValueKey('det-out-$width-${locale.languageCode}'),
            overrides: [
              repositoryProvider.overrideWithValue(_PublicRepo(seed, meetingsList: [mtg])),
              nowProvider.overrideWith((ref) => Stream.value(after)),
            ],
            child: _wrap(const ItemDetailPage(kind: DetailKind.meeting, id: 'mtg-detail'), locale: locale),
          ));
          await tester.pumpAndSettle();
          expect(find.byType(RemindMeButton), findsNothing, reason: 'out w=$width locale=$locale');
          expect(find.byKey(const Key('detailAddToCalendar')), findsNothing);
          expect(find.byKey(const Key('detailPausedPill')), findsOneWidget);
          expect(find.text(locale.languageCode == 'ar' ? 'متوقف حاليًا' : 'Currently paused'), findsOneWidget);
          expect(find.text(locale.languageCode == 'ar' ? 'فترة السريان' : 'Active window'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      }
      tester.view.reset();
    });
  });

  group('ScheduleDatePreviewSheet validity window across 320/400/1400 px RTL & LTR (#163)', () {
    final limited = Liturgy(
      id: 'prev-lit',
      type: 'mass',
      nameAr: 'قداس معاينة',
      nameEn: 'Preview Mass',
      weekday: 5, // Friday
      start: '08:00',
      end: '10:00',
      validFrom: DateTime(2026, 11, 20), // Friday
      validUntil: DateTime(2026, 11, 20), // Friday
    );

    testWidgets('shows service only on dates inside [validFrom, validUntil]', (tester) async {
      for (final width in [320.0, 400.0, 1400.0]) {
        for (final locale in const [Locale('ar'), Locale('en')]) {
          tester.view.physicalSize = Size(width, 1400);
          tester.view.devicePixelRatio = 1;

          for (final (tag, day, shown) in [
            ('before', DateTime(2026, 11, 13), false), // Fri before
            ('inside', DateTime(2026, 11, 20), true), // Fri on window
            ('after', DateTime(2026, 11, 27), false), // Fri after
          ]) {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpWidget(_wrap(
              ScheduleDatePreviewSheet(
                key: ValueKey('prev-$tag-$width-${locale.languageCode}'),
                liturgies: [limited],
                seasons: const [],
                initialDate: day,
                now: _cairo(2026, 11, 10),
              ),
              locale: locale,
            ));
            await tester.pumpAndSettle();
            expect(
              _previewHit('prev-lit'),
              shown ? findsOneWidget : findsNothing,
              reason: '$tag w=$width locale=$locale',
            );
            expect(tester.takeException(), isNull);
          }
        }
      }
      tester.view.reset();
    });
  });

  group('Admin DocEditor & CollectionListScreen validity window (#163)', () {
    final litDef = collectionById('liturgies')!;
    final mtgDef = collectionById('meetings')!;

    testWidgets('DocEditor shows validFrom/validUntil on regular liturgy and hides/clears when seasonKey or date is set',
        (tester) async {
      final editorKey = GlobalKey<DocEditorState>();
      await tester.pumpWidget(_wrap(
        DocEditor(
          key: editorKey,
          title: 'Edit liturgy',
          fields: litDef.fields,
          def: litDef,
          data: {
            'type': 'mass',
            'nameAr': 'قداس منتظم',
            'weekday': 5,
            'start': '07:00',
            'validFrom': DateTime.utc(2026, 11, 14, 22, 0),
            'validUntil': DateTime.utc(2026, 11, 29, 22, 0),
          },
          onSave: (_) async {},
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Initially regular -> validFrom & validUntil visible and populated
      expect(find.byKey(const ValueKey('field-validFrom')), findsOneWidget);
      expect(find.byKey(const ValueKey('field-validUntil')), findsOneWidget);
      expect(editorKey.currentState!.collect()['validFrom'], isNotNull);
      expect(editorKey.currentState!.collect()['validUntil'], isNotNull);

      // Setting a one-off date hides and clears validFrom/validUntil
      await tester.enterText(find.byKey(const ValueKey('field-date')), '2026-12-25');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('field-validFrom')), findsNothing);
      expect(find.byKey(const ValueKey('field-validUntil')), findsNothing);
      expect(editorKey.currentState!.collect()['validFrom'], isNull);
      expect(editorKey.currentState!.collect()['validUntil'], isNull);

      // Clearing date restores visibility (and fields were cleared)
      await tester.enterText(find.byKey(const ValueKey('field-date')), '');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('field-validFrom')), findsOneWidget);
      expect(find.byKey(const ValueKey('field-validUntil')), findsOneWidget);
      expect(editorKey.currentState!.collect()['validFrom'], isNull);

      // Existing seasonal liturgy also hides and clears validFrom/validUntil
      final seasonalKey = GlobalKey<DocEditorState>();
      await tester.pumpWidget(_wrap(
        DocEditor(
          key: seasonalKey,
          title: 'Seasonal liturgy',
          fields: litDef.fields,
          def: litDef,
          data: {
            'type': 'mass',
            'nameAr': 'قداس موسمي',
            'weekday': 5,
            'seasonKey': 'nativity',
            'start': '07:00',
            'validFrom': DateTime.utc(2026, 11, 14, 22, 0),
          },
          onSave: (_) async {},
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('field-validFrom')), findsNothing);
      expect(find.byKey(const ValueKey('field-validUntil')), findsNothing);
      expect(seasonalKey.currentState!.collect()['validFrom'], isNull);
    });

    testWidgets('DocEditor with popOnSave:false preserves date listener after discard/reset to initial',
        (tester) async {
      final editorKey = GlobalKey<DocEditorState>();
      await tester.pumpWidget(_wrap(
        DocEditor(
          key: editorKey,
          title: 'Edit liturgy',
          fields: litDef.fields,
          def: litDef,
          popOnSave: false,
          data: {
            'type': 'mass',
            'nameAr': 'قداس منتظم',
            'weekday': 5,
            'start': '07:00',
            'validFrom': DateTime.utc(2026, 11, 14, 22, 0),
            'validUntil': DateTime.utc(2026, 11, 29, 22, 0),
          },
          onSave: (_) async {},
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Edit a field so UnsavedBar appears, then discard/reset to initial.
      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'قداس معدل');
      await tester.pump();
      expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('unsaved-bar-cancel')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('discard-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);
      expect(editorKey.currentState!.collect()['validFrom'], isNotNull);
      expect(editorKey.currentState!.collect()['validUntil'], isNotNull);

      // Typing a one-off date after reset must still hide & clear validity fields.
      await tester.enterText(find.byKey(const ValueKey('field-date')), '2026-12-25');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('field-validFrom')), findsNothing);
      expect(find.byKey(const ValueKey('field-validUntil')), findsNothing);
      expect(editorKey.currentState!.collect()['validFrom'], isNull);
      expect(editorKey.currentState!.collect()['validUntil'], isNull);

      // Clearing the date must not bring back stale validity values.
      await tester.enterText(find.byKey(const ValueKey('field-date')), '');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('field-validFrom')), findsOneWidget);
      expect(find.byKey(const ValueKey('field-validUntil')), findsOneWidget);
      expect(editorKey.currentState!.collect()['validFrom'], isNull);
      expect(editorKey.currentState!.collect()['validUntil'], isNull);
    });

    testWidgets('CollectionListScreen shows Expired pill on past validUntil liturgies and meetings', (tester) async {
      final past = DateTime.utc(2020, 1, 1, 0, 0);
      final backend = _FakeBackend({
        'liturgies': [
          AdminDoc('l-exp', {'nameAr': 'قداس منتهي', 'weekday': 5, 'start': '07:00', 'validUntil': past}),
        ],
        'meetings': [
          AdminDoc('m-exp', {'stage': 'youth', 'nameAr': 'اجتماع منتهي', 'weekday': 5, 'validUntil': past}),
        ],
      });

      await tester.pumpWidget(_wrap(CollectionListScreen(repo: backend, def: litDef), locale: const Locale('ar')));
      await tester.pumpAndSettle();
      expect(find.text('منتهي'), findsOneWidget);

      await tester.pumpWidget(_wrap(CollectionListScreen(repo: backend, def: mtgDef), locale: const Locale('en')));
      await tester.pumpAndSettle();
      expect(find.text('Expired'), findsOneWidget);
    });
  });

  group('Bounded calendar exports for validUntil (#163)', () {
    test('Liturgy.calendarRecurUntil returns validUntil only for regular weekly liturgies', () {
      final until = DateTime.utc(2026, 11, 26, 22, 0);
      final regular =
          Liturgy(id: 'reg', type: 'mass', nameAr: 'ق', nameEn: 'M', weekday: 5, start: '07:00', end: '09:00', validUntil: until);
      final seasonal = Liturgy(
          id: 'sea',
          type: 'mass',
          nameAr: 'م',
          nameEn: 'S',
          weekday: 5,
          seasonKey: 'nativity',
          start: '07:00',
          end: '09:00',
          validUntil: until);
      final dated = Liturgy(
          id: 'dat',
          type: 'mass',
          nameAr: 'خ',
          nameEn: 'D',
          date: DateTime(2026, 12, 25),
          start: '07:00',
          end: '09:00',
          validUntil: until);
      expect(regular.calendarRecurUntil, until);
      expect(seasonal.calendarRecurUntil, isNull);
      expect(dated.calendarRecurUntil, isNull);
    });

    testWidgets('LiturgyCard regular liturgy passes UNTIL; seasonal liturgy omits UNTIL', (tester) async {
      final downloaded = <({String content, String filename})>[];
      debugOnIcsDownload = (content, filename) => downloaded.add((content: content, filename: filename));
      addTearDown(() => debugOnIcsDownload = null);

      final launched = <String>[];
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments;
        if (args is Map && args['url'] is String) launched.add(args['url'] as String);
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
      addTearDown(() => debugCalendarIsWeb = null);

      final until = DateTime.utc(2026, 11, 26, 22, 0); // 2026-11-27 Cairo -> 20261127T215959Z
      final now = _cairo(2026, 11, 18, 12, 0);
      final regularLit = Liturgy(
        id: 'reg-cal',
        type: 'mass',
        nameAr: 'قداس منتظم',
        nameEn: 'Regular Mass',
        weekday: 5,
        start: '07:00',
        end: '09:00',
        validUntil: until,
      );
      final seasonalLit = Liturgy(
        id: 'sea-cal',
        type: 'mass',
        nameAr: 'قداس موسمي',
        nameEn: 'Seasonal Mass',
        weekday: 5,
        seasonKey: 'nativity',
        start: '07:00',
        end: '09:00',
        validUntil: until, // even if populated, seasonal must stay unbounded
      );

      await tester.pumpWidget(ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(_PublicRepo(seed, lits: [regularLit, seasonalLit])),
          nowProvider.overrideWith((ref) => Stream.value(now)),
        ],
        child: _wrap(
          SingleChildScrollView(
            child: Column(children: [
              LiturgyCard(liturgy: regularLit),
              LiturgyCard(liturgy: seasonalLit),
            ]),
          ),
          locale: const Locale('en'),
        ),
      ));
      await tester.pumpAndSettle();

      final regCard = find.ancestor(of: find.text('Regular Mass'), matching: find.byType(LiturgyCard));
      final seaCard = find.ancestor(of: find.text('Seasonal Mass'), matching: find.byType(LiturgyCard));
      expect(find.byType(AddToCalendarButton), findsNothing);

      Future<void> exportFromCard(Finder card) async {
        await tester.ensureVisible(card);
        await tester.longPress(card);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('cardMenuAddToCalendar')));
        await tester.pumpAndSettle();
      }

      // Web .ics exports
      debugCalendarIsWeb = true;
      await exportFromCard(regCard);
      expect(downloaded.last.content, contains('RRULE:FREQ=WEEKLY;BYDAY=FR;UNTIL=20261127T215959Z\r\n'));

      await exportFromCard(seaCard);
      expect(downloaded.last.content, contains('RRULE:FREQ=WEEKLY;BYDAY=FR\r\n'));
      expect(downloaded.last.content, isNot(contains('UNTIL=')));

      // Native Google Calendar exports
      debugCalendarIsWeb = false;
      await exportFromCard(regCard);
      expect(Uri.parse(launched.last).queryParameters['recur'], 'RRULE:FREQ=WEEKLY;BYDAY=FR;UNTIL=20261127T215959Z');

      await exportFromCard(seaCard);
      expect(Uri.parse(launched.last).queryParameters['recur'], 'RRULE:FREQ=WEEKLY;BYDAY=FR');

      // RemindMeButton carries recurUntil only for regular liturgy
      final remindBtns = tester.widgetList<RemindMeButton>(find.byType(RemindMeButton)).toList();
      expect(remindBtns[0].recurUntil, until);
      expect(remindBtns[1].recurUntil, isNull);
    });

    testWidgets('ItemDetailPage meeting with validUntil exports bounded RRULE UNTIL on web and native', (tester) async {
      final downloaded = <({String content, String filename})>[];
      debugOnIcsDownload = (content, filename) => downloaded.add((content: content, filename: filename));
      addTearDown(() => debugOnIcsDownload = null);

      final launched = <String>[];
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments;
        if (args is Map && args['url'] is String) launched.add(args['url'] as String);
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
      addTearDown(() => debugCalendarIsWeb = null);

      final until = DateTime.utc(2026, 11, 21, 22, 0); // 2026-11-22 Cairo -> 20261122T215959Z
      final mtg = Meeting(
        id: 'mtg-bounded',
        stage: 'youth',
        nameAr: 'اجتماع محدود',
        nameEn: 'Bounded Meeting',
        weekday: 5,
        start: '19:00',
        end: '21:00',
        validUntil: until,
        details: const ItemDetails(detailsEnabled: true),
      );
      final now = _cairo(2026, 11, 18, 12, 0);

      await tester.pumpWidget(ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(_PublicRepo(seed, meetingsList: [mtg])),
          nowProvider.overrideWith((ref) => Stream.value(now)),
        ],
        child: _wrap(const ItemDetailPage(kind: DetailKind.meeting, id: 'mtg-bounded'), locale: const Locale('en')),
      ));
      await tester.pumpAndSettle();

      final calBtn = find.byKey(const Key('detailAddToCalendar'));
      debugCalendarIsWeb = true;
      await tester.ensureVisible(calBtn);
      await tester.tap(calBtn);
      await tester.pumpAndSettle();
      expect(downloaded.single.content, contains('RRULE:FREQ=WEEKLY;BYDAY=FR;UNTIL=20261122T215959Z\r\n'));

      debugCalendarIsWeb = false;
      await tester.tap(calBtn);
      await tester.pumpAndSettle();
      expect(Uri.parse(launched.single).queryParameters['recur'], 'RRULE:FREQ=WEEKLY;BYDAY=FR;UNTIL=20261122T215959Z');

      expect(tester.widget<AddToCalendarButton>(calBtn).recurUntil, until);
      expect(tester.widget<RemindMeButton>(find.byType(RemindMeButton)).recurUntil, until);
    });

    testWidgets('EducationPage RemindMeButton forwards meeting validUntil as recurUntil', (tester) async {
      final until = DateTime.utc(2026, 11, 21, 22, 0);
      final mtg = Meeting(
        id: 'mtg-edu-bounded',
        stage: 'youth',
        nameAr: 'اجتماع',
        nameEn: 'Youth Meeting',
        weekday: 5,
        start: '19:00',
        end: '21:00',
        validUntil: until,
      );
      final now = _cairo(2026, 11, 18, 12, 0);

      await tester.pumpWidget(ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(_PublicRepo(seed, meetingsList: [mtg])),
          nowProvider.overrideWith((ref) => Stream.value(now)),
        ],
        child: _wrap(const EducationPage(), locale: const Locale('en')),
      ));
      await tester.pumpAndSettle();

      expect(tester.widget<RemindMeButton>(find.byType(RemindMeButton)).recurUntil, until);
    });
  });
}
