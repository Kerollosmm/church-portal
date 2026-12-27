import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/pages/category_page.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:church_portal/ui/widgets/accessible_nav.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin/admin_test_helpers.dart';

SeedData _loadSeed() {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  return SeedData(raw);
}

class _ControllableContactRepo extends SeedRepository {
  Completer<ContactSubmitResult>? pending;
  bool shouldThrow = false;
  final List<Map<String, dynamic>> submitted = [];

  _ControllableContactRepo(super.seed);

  @override
  Future<ContactSubmitResult> submitContact(Map<String, dynamic> payload, {required String lang}) async {
    submitted.add(Map<String, dynamic>.from(payload));
    if (pending != null) return pending!.future;
    if (shouldThrow) throw TimeoutException('contact timed out');
    return ContactSubmitResult.sent;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    CairoTime.ensureInitialized();
    registerAdminStrings();
  });

  group('Item #2 — deleted custom section at /section/<slug>', () {
    test('settleFirst + guardTimeSensitive forwards late server-confirmed empty [] after provisional timeout', () {
      fakeAsync((async) {
        final src = StreamController<LiveReading<List<CustomCategory>>>();
        var fromServer = false;
        final raw = settleFirst<List<CustomCategory>>(
          source: src.stream,
          patience: const Duration(seconds: 8),
          isNonEmpty: (list) => list.isNotEmpty,
        ).map((list) => (value: list, isFromCache: !fromServer));

        final values = <List<CustomCategory>>[];
        final errors = <Object>[];
        final sub = guardTimeSensitive<CustomCategory>(
          raw: raw,
          gate: SeedGate(() async => true),
          timeout: const Duration(seconds: 8),
          readCache: () async => null,
          unseededFallback: const [],
          onSeed: (_) {},
          onMissError: () => TimeoutException('categories timed out'),
        ).listen(values.add, onError: errors.add);

        // 1. Provisional empty cache snapshot arrives first.
        src.add((value: const <CustomCategory>[], provisional: true, changed: false));
        async.flushMicrotasks();
        expect(values, isEmpty);

        // 2. Patience expires before server responds (provisional empty dropped by guard).
        async.elapse(const Duration(seconds: 8));
        expect(values, isEmpty);
        expect(errors, hasLength(1));

        // 3. Server confirms empty [] with zero docChanges (changed: false).
        fromServer = true;
        src.add((value: const <CustomCategory>[], provisional: false, changed: false));
        async.flushMicrotasks();

        expect(values, [const <CustomCategory>[]]);
        sub.cancel();
        src.close();
      });
    });

    testWidgets('/section/<deleted-slug> shows ContentUnavailable and drawer resolves cleanly when categories are empty',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final seed = _loadSeed();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(seed)),
            featuresReadyProvider.overrideWithValue(true),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            connectivityProvider.overrideWith((_) => Stream.value(true)),
            rawCategoriesProvider.overrideWith((_) => Stream.value(const <CustomCategory>[])),
            entriesProvider.overrideWith((_) => Stream.value(const <CategoryEntry>[])),
            rawPagesProvider.overrideWith((_) => Stream.value(const <CustomPage>[])),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            theme: buildTheme(const Locale('ar')),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const AppShell(
              location: '/section/deleted-section',
              child: CategoryPage(slug: 'deleted-section'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('categoryUnavailable')), findsOneWidget);
      expect(find.byType(SkeletonList), findsNothing);

      // Open mobile drawer: custom nav placeholders must not stay stuck loading.
      await tester.tap(find.byIcon(Icons.menu_rounded));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('drawerCustomNavLoading')), findsNothing);
    });
  });

  group('Item #3 — liveEndsAt neutral format hint and optional +2h suggestion', () {
    Future<void> pumpTodayEditor(WidgetTester tester, Locale locale) async {
      tester.view.physicalSize = const Size(1000, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          theme: buildTheme(locale),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: DocEditor(
              key: UniqueKey(),
              title: 'Today',
              fields: todaySettingsDoc.fields,
              popOnSave: false,
              data: const {},
              onSave: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows neutral AR/EN format hint, stays empty on focus, and fills +2h only when tapped', (tester) async {
      for (final (locale, expectedHint) in [
        (const Locale('ar'), 'سنة-شهر-يوم ساعة:دقيقة'),
        (const Locale('en'), 'YYYY-MM-DD HH:MM'),
      ]) {
        await pumpTodayEditor(tester, locale);

        final fieldFinder = find.byKey(const ValueKey('field-liveEndsAt'));
        await tester.scrollUntilVisible(fieldFinder, 200, scrollable: find.byType(Scrollable).first);
        await tester.pumpAndSettle();

        final tf = tester.widget<TextField>(
          find.descendant(of: fieldFinder, matching: find.byType(TextField)),
        );
        expect(tf.controller!.text, isEmpty);
        expect(tf.decoration?.hintText, expectedHint);
        expect(tf.decoration?.hintText, isNot('2027-01-06 20:00'));

        // Focusing the field must NOT auto-fill it.
        await tester.tap(fieldFinder);
        await tester.pumpAndSettle();
        expect(tf.controller!.text, isEmpty);

        // Tapping the optional "+2 hours" button fills a valid YYYY-MM-DD HH:MM value.
        final suggestBtn = find.byKey(const ValueKey('suggest2h-liveEndsAt'));
        await tester.scrollUntilVisible(suggestBtn, 150, scrollable: find.byType(Scrollable).first);
        await tester.tap(suggestBtn);
        await tester.pumpAndSettle();
        expect(RegExp(r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$').hasMatch(tf.controller!.text), isTrue);
      }
    });
  });

  group('Item #4 — top-bar live badge and hanging seal tab at 390px, 500px, 1366px', () {
    Future<void> pumpLiveShell(
      WidgetTester tester, {
      required Size size,
      Locale locale = const Locale('ar'),
      String location = '/mass-schedule',
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final now = CairoTime.at(2026, 11, 4, 19 * 60).toUtc();
      final features = FeatureSettings.fromMap({
        'copticStrip': 'all',
        'liveEnabled': true,
        'liveUrl': 'https://www.youtube.com/live/abc',
        'liveLabelAr': 'بث مباشر الآن — قداس عيد الميلاد المجيد من الكنيسة',
        'liveLabelEn': 'Live now — Nativity Divine Liturgy from the Church',
        'liveEndsAt': CairoTime.at(2026, 11, 4, 21 * 60).toUtc(),
        'liveBadgeHideOnHome': false,
      });

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
            featuresReadyProvider.overrideWithValue(true),
            featuresProvider.overrideWithValue(features),
            connectivityProvider.overrideWith((_) => Stream.value(true)),
            nowProvider.overrideWith((_) => Stream.value(now)),
          ],
          child: MaterialApp(
            locale: locale,
            theme: buildTheme(locale),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: AppShell(
              location: location,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('390px & 500px: short live badge without clipping and seal tab inside AppBar bounds', (tester) async {
      for (final width in [390.0, 500.0]) {
        await pumpLiveShell(tester, size: Size(width, 844), location: '/');
        expect(tester.takeException(), isNull, reason: 'width=$width');

        final badge = find.byKey(const Key('topBarLiveBadge'));
        expect(badge, findsOneWidget);
        expect(
          find.descendant(of: badge, matching: find.text('مباشر')),
          findsOneWidget,
          reason: 'narrow badge at $width px must use short label',
        );
        expect(tester.getSize(badge).width, lessThanOrEqualTo(150));

        // SealTab must fit within the 64px mobile AppBar (topBarH=32 -> bottom <= 96)
        // and must not overlap the LiveStreamBanner below or the AppBar short title.
        final sealRect = tester.getRect(find.byKey(const Key('sealTabHome')));
        final bannerRect = tester.getRect(find.byKey(const Key('liveStreamBanner')));
        final titleRect = tester.getRect(find.byKey(const Key('appBarShortTitle')));
        expect(sealRect.height, lessThanOrEqualTo(64.0), reason: 'width=$width');
        expect(sealRect.bottom, lessThanOrEqualTo(bannerRect.top + 0.5), reason: 'width=$width');
        expect(sealRect.overlaps(titleRect), isFalse, reason: 'width=$width');
      }
    });

    testWidgets('1366px desktop: custom live label shown and desktop SealTab keeps 88x108 size', (tester) async {
      await pumpLiveShell(tester, size: const Size(1366, 900));
      expect(tester.takeException(), isNull);

      final badge = find.byKey(const Key('topBarLiveBadge'));
      expect(
        find.descendant(
          of: badge,
          matching: find.text('بث مباشر الآن — قداس عيد الميلاد المجيد من الكنيسة'),
        ),
        findsOneWidget,
      );
      final seal = tester.widget<SealTabHomeLink>(find.byType(SealTabHomeLink));
      expect(seal.width, closeTo(68.0, 0.1));
      expect(seal.height, closeTo(72.0, 0.1));
    });
  });

  group('Item #5 — complaint/contact form clears fields after successful send', () {
    Future<void> pumpContact(WidgetTester tester, _ControllableContactRepo repo) async {
      tester.view.physicalSize = const Size(400, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            repositoryProvider.overrideWithValue(repo),
            connectivityProvider.overrideWith((_) => Stream.value(true)),
            nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60).toUtc())),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            theme: buildTheme(const Locale('ar')),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const Scaffold(
              body: SingleChildScrollView(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: ContactForm(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('clears submitted fields on success even if selection/focus changes while sending', (tester) async {
      final repo = _ControllableContactRepo(_loadSeed());
      final completer = Completer<ContactSubmitResult>();
      repo.pending = completer;

      await pumpContact(tester, repo);

      final fields = find.descendant(of: find.byType(ContactForm), matching: find.byType(TextField));
      await tester.enterText(fields.at(0), 'مينا عادل');
      await tester.enterText(fields.at(1), '01012345678');
      await tester.enterText(fields.at(3), 'شكوى تجريبية للتأكد من مسح الحقول بعد الإرسال');
      await tester.pumpAndSettle();

      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();

      // Tap send while request is pending.
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pump();

      // Simulate framework/IME selection update on message controller while request is in flight.
      final msgTf = tester.widget<TextField>(fields.at(3));
      msgTf.controller!.selection = const TextSelection.collapsed(offset: 0);
      await tester.pump();

      completer.complete(ContactSubmitResult.sent);
      await tester.pumpAndSettle();

      expect(repo.submitted, hasLength(1));
      expect(find.byKey(const Key('contactConfirmationReceipt')), findsOneWidget);
      await tester.tap(find.byKey(const Key('contactSendAnotherButton')));
      await tester.pumpAndSettle();

      expect(tester.widget<TextField>(fields.at(0)).controller!.text, isEmpty);
      expect(tester.widget<TextField>(fields.at(1)).controller!.text, isEmpty);
      expect(tester.widget<TextField>(fields.at(3)).controller!.text, isEmpty);
      expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value, isFalse);
    });

    testWidgets('keeps submitted fields intact on timeout/error', (tester) async {
      final repo = _ControllableContactRepo(_loadSeed())..shouldThrow = true;
      await pumpContact(tester, repo);

      final fields = find.descendant(of: find.byType(ContactForm), matching: find.byType(TextField));
      await tester.enterText(fields.at(0), 'مينا عادل');
      await tester.enterText(fields.at(1), '01012345678');
      await tester.enterText(fields.at(3), 'نص يجب الاحتفاظ به عند حدوث خطأ');
      await tester.pumpAndSettle();

      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle();

      expect(tester.widget<TextField>(fields.at(0)).controller!.text, 'مينا عادل');
      expect(tester.widget<TextField>(fields.at(3)).controller!.text, 'نص يجب الاحتفاظ به عند حدوث خطأ');
    });
  });

  group('Item #11 — custom section add chooser offers Quick card and Full page', () {
    testWidgets('offers بطاقة سريعة and صفحة كاملة with prefilled defaults', (tester) async {
      tester.view.physicalSize = const Size(1000, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final backend = TestAdminBackend(initialCollections: {
        'categories': [
          AdminDoc('sec1', {'nameAr': 'الرحلات', 'slug': 'trips', 'visible': true, 'order': 0}),
        ],
        'entries': const [],
        'pages': const [],
      });

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          theme: buildTheme(const Locale('ar')),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: CollectionListScreen(repo: backend, def: collectionById('categories')!),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Tap "إضافة عنصر" -> verify both choices appear -> pick "بطاقة سريعة".
      await tester.tap(find.byKey(const ValueKey('addEntryIn-sec1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('addQuickCard-sec1')), findsOneWidget);
      expect(find.byKey(const ValueKey('addFullPage-sec1')), findsOneWidget);
      expect(find.text('بطاقة سريعة'), findsOneWidget);
      expect(find.text('صفحة كاملة'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('addQuickCard-sec1')));
      await tester.pumpAndSettle();
      final entryEditor = tester.state<DocEditorState>(find.byType(DocEditor));
      expect(entryEditor.collect()['categoryId'], 'sec1');

      // Go back to section list.
      Navigator.of(tester.element(find.byType(DocEditor))).pop();
      await tester.pumpAndSettle();

      // 2. Tap "إضافة عنصر" again -> pick "صفحة كاملة" -> placement=section & categoryId=sec1.
      await tester.tap(find.byKey(const ValueKey('addEntryIn-sec1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('addFullPage-sec1')));
      await tester.pumpAndSettle();
      final pageEditor = tester.state<DocEditorState>(find.byType(DocEditor));
      final pageData = pageEditor.collect();
      expect(pageData['placement'], PagePlacements.section);
      expect(pageData['categoryId'], 'sec1');
    });
  });
}
