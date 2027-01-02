import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:church_portal/core/push_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/assistant_conversation.dart';
import 'package:church_portal/domain/assistant_quota.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/occasion_theme.dart';
import 'package:church_portal/domain/reminders.dart';
import 'package:church_portal/domain/rules.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/about_page.dart';
import 'package:church_portal/ui/pages/activities_page.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:church_portal/ui/pages/education_page.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/pages/mass_schedule_page.dart';
import 'package:church_portal/ui/pages/public_services_page.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:church_portal/ui/widgets/remind_me.dart';

class _FakeModel implements AssistantModel {
  final Future<String?> future;
  _FakeModel(this.future);

  @override
  Future<String?> generate({
    required String model,
    required String instruction,
    required List<AssistantTurn> history,
    required String prompt,
  }) =>
      future;

  @override
  Future<void> warmUp() async {}

  @override
  Future<void> refreshToken() async {}
}

class _StubPushEnv extends PlatformPushEnv {
  @override
  bool get isSupported => true;

  @override
  String get permission => 'granted';
}

class _FixedRemindersNotifier extends UserRemindersNotifier {
  final List<Reminder> initial;
  _FixedRemindersNotifier(this.initial);

  @override
  List<Reminder> build() => initial;
}

class _FixedPushPrefsNotifier extends PushPrefsNotifier {
  final PushPrefs initial;
  _FixedPushPrefsNotifier(this.initial);

  @override
  PushPrefs build() => initial;
}

SeedData _loadSeed() =>
    SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);

class _WrapOptions {
  final Locale locale;
  final List<dynamic> overrides;
  final String themeKey;
  final double textScale;
  const _WrapOptions({
    this.locale = const Locale('ar'),
    this.overrides = const [],
    this.themeKey = ThemePresets.goldenHour,
    this.textScale = 1.0,
  });
}

Widget _wrap(Widget child, [_WrapOptions opts = const _WrapOptions()]) => ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
        ...opts.overrides,
      ].cast(),
      child: MaterialApp(
        locale: opts.locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(opts.locale, palette: ThemePresets.palettes[opts.themeKey]!, key: opts.themeKey),
        builder: (context, c) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(opts.textScale)),
          child: c ?? const SizedBox.shrink(),
        ),
        home: Scaffold(body: child),
      ),
    );

void main() {
  group('P0.1: isTestOrDraftPriest guard', () {
    test('filters test/draft/placeholder priest records while keeping real clergy', () {
      const testPriest = Priest(
        id: 'p-test-1',
        name: 'A test 2026-11-30',
        nameEn: 'A test 2026-11-30',
        rank: 'priest',
      );
      const arabicTestPriest = Priest(
        id: 'p-ar-test',
        name: 'تجربة اختبار',
        nameEn: '',
        rank: 'priest',
      );
      const realPriest = Priest(
        id: 'p-real-1',
        name: 'القمص بولا كمال',
        nameEn: 'Fr. Paula Kamal',
        rank: 'hegumen',
        ordinationDate: '2001-05-12',
      );

      expect(isTestOrDraftPriest(testPriest), isTrue);
      expect(isTestOrDraftPriest(arabicTestPriest), isTrue);
      expect(isTestOrDraftPriest(realPriest), isFalse);

      // Expanded hamza variants, draft/WIP tokens, and clerical prefixes (PR-24.1).
      for (final name in [
        'أبونا إختبار',
        'القمص أختبار 2',
        'القس مسودة',
        'المتنيح القمص قيد الإعداد',
        'تحت الإنشاء',
        'Fr. Test',
        'Father Draft',
        'Fr.Mina (WIP)',
        'أبونا مينا - اختبار 1',
      ]) {
        expect(isTestOrDraftPriest(Priest(id: 'x', name: name)), isTrue, reason: name);
      }
      expect(
        isTestOrDraftPriest(const Priest(id: 'p-en', name: '', nameEn: 'Fr. Paula Kamal')),
        isFalse,
      );
      expect(isTestOrDraftPriest(const Priest(id: 'p-only-prefix', name: 'أبونا')), isFalse);
      expect(isTestOrDraftPriest(const Priest(id: 'p-empty', name: '', nameEn: '   ')), isTrue);

      // Saints and alerts guards + Alert.fromMap pending-placeholder stripping.
      expect(isTestOrDraftSaint(const Saint(id: 's1', nameAr: 'القديس مارجرجس - مسودة', nameEn: '')), isTrue);
      expect(isTestOrDraftSaint(const Saint(id: 's2', nameAr: 'الأنبا موسى', nameEn: 'St. Moses')), isFalse);
      expect(isTestOrDraftAlert(const Alert(id: 'a1', titleAr: 'تنويه قيد الإعداد', titleEn: '')), isTrue);
      expect(isTestOrDraftAlert(const Alert(id: 'a2', titleAr: 'في انتظار تأكيد الكنيسة', titleEn: '')), isTrue);
      expect(isTestOrDraftAlert(const Alert(id: 'a3', titleAr: 'اجتماع عن تجربة أيوب الصديق', titleEn: '')), isFalse);

      final strippedAlert = Alert.fromMap('al-pending', {
        'titleAr': 'إعلان قداس (في انتظار تأكيد الكنيسة)',
        'titleEn': 'Mass notice (pending church confirmation)',
        'bodyAr': 'التفاصيل غير مُؤكَّدة.',
        'bodyEn': 'Details not yet confirmed.',
      });
      expect(strippedAlert.titleAr, 'إعلان قداس');
      expect(strippedAlert.titleEn, 'Mass notice');
      expect(strippedAlert.bodyAr, '');
      expect(strippedAlert.bodyEn, '');
      expect(isTestOrDraftAlert(strippedAlert), isFalse);

      final emptyAfterStrip = Alert.fromMap('al-only-pending', {
        'titleAr': 'في انتظار تأكيد الكنيسة.',
        'titleEn': 'Pending confirmation',
      });
      expect(isTestOrDraftAlert(emptyAfterStrip), isTrue);
    });

    test('preserves Arabic alert titles starting with تجربة/اختبار while rejecting explicit test labels', () {
      expect({
        'jobStart': isTestOrDraftAlert(const Alert(id: 'a4', titleAr: 'تجربة أيوب الصديق', titleEn: 'The trial of Job')),
        'faithTest': isTestOrDraftAlert(const Alert(id: 'a5', titleAr: 'اختبار الإيمان', titleEn: '')),
        'afterDash': isTestOrDraftAlert(const Alert(id: 'a6', titleAr: 'عظة الجمعة - تجربة أيوب الصديق', titleEn: '')),
        'numberedLabel': isTestOrDraftAlert(const Alert(id: 'a7', titleAr: 'اختبار 1', titleEn: '')),
        'dashLabel': isTestOrDraftAlert(const Alert(id: 'a8', titleAr: 'تجربة - تنويه', titleEn: '')),
      }, {
        'jobStart': false,
        'faithTest': false,
        'afterDash': false,
        'numberedLabel': true,
        'dashLabel': true,
      });
    });
  });

  group('P0.8, P0.9, P1.6: Arabic digit, prose & BiDi helpers', () {
    test('localizeArabicDisplayDigits normalizes numerals to Western while preserving URLs, emails, and Latin IDs', () {
      expect(localizeArabicDisplayDigits('تأسست عام ١٩٦٨ الساعة ٠٧:٣٠'), 'تأسست عام 1968 الساعة 07:30');
      expect(
        localizeArabicDisplayDigits('الرابط https://example.com/123 والبريد a1@b.com وكود sun-1 في ٢٠٢٦'),
        'الرابط https://example.com/123 والبريد a1@b.com وكود sun-1 في 2026',
      );
      expect(
        localizeArabicDisplayDigits('الرابط https://example.com/١٢٣ و www.example.com/٤٥٦ والبريد a١@b.com في ٢٠٢٦'),
        'الرابط https://example.com/١٢٣ و www.example.com/٤٥٦ والبريد a١@b.com في 2026',
      );
    });

    test('formatArabicProse normalizes 408م to 408 م in Arabic', () {
      expect(formatArabicProse('تنيح عام 408م بسلام', arabic: true), 'تنيح عام 408 م بسلام');
      expect(formatArabicProse('استشهد عام ٤٠٨م.', arabic: true), 'استشهد عام 408 م.');
      expect(formatArabicProse('Died in 408 AD', arabic: false), 'Died in 408 AD');
    });

    test('formatTransportDisplay fixes cramped بالـGPS and BiDi-isolates GPS and +20', () {
      final out = formatTransportDisplay('الوصول بالـGPS. اتصل على +201001234567', arabic: true);
      expect(out, contains('بنظام \u2066GPS\u2069.'));
      expect(out, contains('\u2066\u200E+\u200E20\u2069'));
      expect(out, isNot(contains('بالـGPS')));
    });

    test('isolatePlus20Bidi isolates +20/+٢٠ cleanly in Arabic', () {
      expect(isolatePlus20Bidi('يقبل +20', arabic: true), 'يقبل \u2066\u200E+\u200E20\u2069');
      expect(isolatePlus20Bidi('Accepts +20', arabic: false), 'Accepts +20');
    });
  });

  group('P0.1, P0.6, P1.3, P1.6: AboutPage visual & data-hygiene fixes', () {
    testWidgets('hides test priest records, shows real priests, and formats saint prose spacing', (tester) async {
      tester.view.physicalSize = const Size(1280, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const priests = [
        Priest(id: 'test-2026', name: 'A test 2026-11-30', nameEn: 'A test 2026-11-30', rank: 'priest'),
        Priest(
          id: 'fr-real',
          name: 'القمص مرقس صادق',
          nameEn: 'Fr. Marcos Sadek',
          rank: 'hegumen',
          ordinationDate: '1998-03-15',
          bioAr: 'رُسم قسًا في 1998 ويخدم الكنيسة بمحبة.',
        ),
      ];
      const saints = [
        Saint(
          id: 'st-moussa',
          nameAr: 'الأنبا موسى الأسود',
          nameEn: 'St. Moses the Strong',
          feastCopticAr: '٢٤ بؤونة',
          feastGregorianAr: '١ يوليو',
          bioAr: 'استشهد عام 408م.',
        ),
      ];

      await tester.pumpWidget(_wrap(
        const AboutPage(),
        _WrapOptions(
          overrides: [
            priestsProvider.overrideWithValue(const AsyncData(priests)),
            saintsProvider.overrideWithValue(const AsyncData(saints)),
            milestonesProvider.overrideWithValue(const AsyncData([])),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            customPagesProvider.overrideWithValue(const AsyncData([])),
          ],
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.text('A test 2026-11-30'), findsNothing);
      expect(find.text('القمص مرقس صادق'), findsOneWidget);
      expect(find.text('استشهد عام 408 م.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('P0.7: AssistantPage compact utility header & parchment chat surface', () {
    testWidgets('uses compact header, parchment PosterSurfaceCard, and assistant-thinking copy', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final pending = Completer<String?>();
      await tester.pumpWidget(_wrap(
        const AssistantPage(),
        _WrapOptions(
          overrides: [
            assistantVisibleProvider.overrideWithValue(true),
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true, appCheckActive: true)),
            assistantModelProvider.overrideWithValue(_FakeModel(pending.future)),
            assistantUsageStoreProvider.overrideWith((ref) async => MemoryUsageStore()),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
          ],
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(PageHeader), findsNothing);
      expect(find.byType(PosterSurfaceCard), findsNothing);
      expect(find.byKey(const Key('askChatList')), findsOneWidget);
      expect(find.byKey(const Key('askComposer')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('askInput')), 'ما مواعيد القداسات؟');
      await tester.pump();
      await tester.tap(find.byTooltip('إرسال'));
      await tester.pump();

      expect(find.text('جارٍ تجهيز الإجابة'), findsOneWidget);
      pending.complete('الجمعة الساعة ٧:٠٠ صباحًا');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('P0.8, P1.5, P1.7: ContactPage social icons, BiDi & form labels', () {
    testWidgets('uses Icons.chat_rounded for WhatsApp channel and isolates GPS/phone BiDi', (tester) async {
      tester.view.physicalSize = const Size(1280, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const settings = ChurchSettings(
        nameAr: 'كنيسة مارجرجس',
        nameEn: 'St. George Church',
        addressAr: 'الفنت، الفشن',
        addressEn: 'El-Fant',
        transportAr: 'يمكنك الوصول بالـGPS.',
        whatsappChannel: 'https://whatsapp.com/channel/example',
      );

      await tester.pumpWidget(_wrap(
        const ContactPage(),
        _WrapOptions(
          overrides: [
            settingsProvider.overrideWithValue(const AsyncData(settings)),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            priestsProvider.overrideWithValue(const AsyncData([])),
            customPagesProvider.overrideWithValue(const AsyncData([])),
          ],
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.chat_rounded), findsWidgets);
      expect(find.byIcon(Icons.campaign_outlined), findsNothing);
      expect(find.textContaining('بنظام \u2066GPS\u2069.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('PR #496 Step 1: Espresso gold AAA contrast & unified RemindMeButton', () {
    test('espressoGoldInk achieves >= 7.0:1 (AAA) on all 3 espresso grounds across every theme preset', () {
      for (final key in ThemePresets.keys) {
        final oc = OccasionColors(ThemePresets.palettes[key]!, key: key);
        final poster = oc.poster;
        final goldInk = espressoGoldInk(oc);
        final grounds = [
          poster.espressoSurface,
          Color.alphaBlend(poster.espressoTranslucent, oc.background),
          espressoTintSurface(oc),
        ];
        for (final ground in grounds) {
          expect(
            contrastRatio(goldInk.toARGB32(), ground.toARGB32()),
            greaterThanOrEqualTo(kAaaContrast),
            reason: 'espressoGoldInk AAA contrast on $key ground $ground',
          );
        }
      }
    });

    testWidgets('RemindMeButton renders outlined StadiumBorder pill >= 48px for onEspresso and light, unset and set',
        (tester) async {
      CairoTime.ensureInitialized();
      final now = CairoTime.at(2026, 11, 1, 8 * 60);
      final startsAt = CairoTime.at(2026, 11, 1, 10 * 60);
      final reminder = Reminder(
        eventKey: 'lit-m1',
        lead: 60,
        title: const {'ar': 'قداس', 'en': 'Mass'},
        startsAt: startsAt,
        createdAt: now,
      );

      for (final onEspresso in [true, false]) {
        for (final isSet in [false, true]) {
          await tester.pumpWidget(_wrap(
            Center(
              child: RemindMeButton(
                eventKey: 'lit-m1',
                title: const {'ar': 'قداس', 'en': 'Mass'},
                startsAt: startsAt,
                onEspresso: onEspresso,
              ),
            ),
            _WrapOptions(
              overrides: [
                pushSettingsProvider.overrideWithValue(const PushSettings(enabled: true)),
                pushEnvProvider.overrideWithValue(_StubPushEnv()),
                pushPrefsProvider.overrideWith(
                  () => _FixedPushPrefsNotifier(PushPrefs(types: const {NotifyType.reminders}, updatedAt: now)),
                ),
                userRemindersProvider.overrideWith(() => _FixedRemindersNotifier(isSet ? [reminder] : const [])),
                nowProvider.overrideWithValue(AsyncData(now)),
              ],
            ),
          ));
          await tester.pumpAndSettle();

          final btnFinder = find.byType(OutlinedButton);
          expect(btnFinder, findsOneWidget, reason: 'onEspresso=$onEspresso isSet=$isSet');
          final btn = tester.widget<OutlinedButton>(btnFinder);
          expect(btn.style?.shape?.resolve(const {}), isA<StadiumBorder>());
          expect(tester.getSize(btnFinder).height, greaterThanOrEqualTo(48.0));
          expect(tester.takeException(), isNull);
        }
      }
    });
  });

  group('PR #496 Step 2: Unified espresso NextMassCard & single Western numeral system', () {
    test('toWesternDigits converts Arabic-Indic and Extended Arabic-Indic digits', () {
      expect(toWesternDigits('٠١٢٣٤٥٦٧٨٩'), '0123456789');
      expect(toWesternDigits('۰۱۲۳۴۵۶۷۸۹'), '0123456789');
      expect(toWesternDigits('قداس ١ و۲ في 07:00 ص'), 'قداس 1 و2 في 07:00 ص');
    });

    testWidgets('/mass-schedule renders NextMassCard inside espresso PosterSurfaceCard without legacy band',
        (tester) async {
      CairoTime.ensureInitialized();
      tester.view.physicalSize = const Size(1366, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(
        const MassSchedulePage(),
        _WrapOptions(
          overrides: [
            nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 1, 8 * 60))),
            seasonsProvider.overrideWithValue(const AsyncData([])),
            customPagesProvider.overrideWithValue(const AsyncData([])),
          ],
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('nextMassBand')), findsNothing);
      expect(find.byKey(const Key('nextMassPosterHeader')), findsOneWidget);
      final cardFinder = find.descendant(
        of: find.byType(NextMassCard),
        matching: find.byType(PosterSurfaceCard),
      );
      expect(cardFinder, findsOneWidget);
      expect(tester.widget<PosterSurfaceCard>(cardFinder).variant, PosterSurfaceVariant.espresso);
      expect(tester.takeException(), isNull);
    });

    testWidgets('NextMassCard in Arabic uses zero Arabic-Indic digits while preserving 03:30 ص / 07:00 ص / 12:00 ص',
        (tester) async {
      CairoTime.ensureInitialized();
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const running = Liturgy(
        id: 'now-1',
        type: 'mass',
        nameAr: 'قداس ١ الجاري',
        nameEn: 'Running Mass 1',
        weekday: 7,
        start: '01:00',
        end: '03:30',
        placeAr: 'قاعة ٢',
        placeEn: 'Hall 2',
        audienceAr: 'شباب ٢',
        audienceEn: 'Youth 2',
      );
      const upcoming = Liturgy(
        id: 'next-1',
        type: 'mass',
        nameAr: 'قداس ٢ القادم',
        nameEn: 'Next Mass 2',
        weekday: 7,
        start: '07:00',
        end: '00:00',
        placeAr: 'الكنيسة الكبرى ٣',
        placeEn: 'Main Church 3',
        audienceAr: 'عام ٤',
        audienceEn: 'All 4',
        program: ProgramInfo(speakerAr: 'أبونا رقم ٥'),
      );
      const parallelLater = Liturgy(
        id: 'par-1',
        type: 'mass',
        nameAr: 'قداس موازي ٦',
        nameEn: 'Parallel Mass 6',
        weekday: 7,
        start: '09:00',
        end: '11:00',
        placeAr: 'قاعة ٧',
        placeEn: 'Hall 7',
      );

      final arabicIndicRe = RegExp(r'[\u0660-\u0669]');
      await tester.pumpWidget(_wrap(
        const SingleChildScrollView(child: NextMassCard()),
        _WrapOptions(
          overrides: [
            nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 1, 2 * 60))),
            liturgiesProvider.overrideWithValue(const AsyncData([running, upcoming, parallelLater])),
            seasonsProvider.overrideWithValue(const AsyncData([])),
            featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
          ],
        ),
      ));
      await tester.pumpAndSettle();

      final texts = tester
          .widgetList<Text>(find.descendant(of: find.byType(NextMassCard), matching: find.byType(Text)))
          .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
          .toList();
      final joined = texts.join(' | ');
      expect(arabicIndicRe.hasMatch(joined), isFalse, reason: 'Found Arabic-Indic digit in: $joined');
      expect(joined, contains('03:30 ص'));
      expect(joined, contains('07:00 ص'));
      expect(joined, contains('12:00 ص'));

      // Also verify dayOffset >= 2 uses Western digits.
      await tester.pumpWidget(_wrap(
        const SingleChildScrollView(child: NextMassCard()),
        _WrapOptions(
          overrides: [
            nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 1, 14 * 60))),
            liturgiesProvider.overrideWithValue(const AsyncData([
              Liturgy(
                id: 'later-1',
                type: 'mass',
                nameAr: 'قداس ٣ بعد أيام',
                nameEn: 'Later Mass 3',
                weekday: 4,
                start: '07:00',
                end: '00:00',
                placeAr: 'الكنيسة ٢',
                placeEn: 'Church 2',
              ),
            ])),
            seasonsProvider.overrideWithValue(const AsyncData([])),
            featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
          ],
        ),
      ));
      await tester.pumpAndSettle();

      final laterTexts = tester
          .widgetList<Text>(find.descendant(of: find.byType(NextMassCard), matching: find.byType(Text)))
          .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
          .join(' | ');
      expect(arabicIndicRe.hasMatch(laterTexts), isFalse, reason: 'Found Arabic-Indic digit in: $laterTexts');
      expect(laterTexts, contains('07:00 ص'));
      expect(laterTexts, contains('12:00 ص'));
      expect(tester.takeException(), isNull);
    });
  });

  group('PR #496 Step 3: Home paired row single-pass alignment', () {
    for (final width in [1366.0, 1024.0]) {
      for (final locale in const [Locale('ar'), Locale('en')]) {
        testWidgets('NextMassCard and _QuickContacts sit side-by-side top-aligned without IntrinsicHeight at ${width.toInt()}px ($locale)',
            (tester) async {
          CairoTime.ensureInitialized();
          tester.view.physicalSize = Size(width, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(_wrap(
            const HomePage(),
            _WrapOptions(
              locale: locale,
              overrides: [
                nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 1, 10 * 60))),
                contentReadyProvider.overrideWith((ref) => true),
              ],
            ),
          ));
          await tester.pumpAndSettle();

          final pairFinder = find.byKey(const ValueKey('home-nextMass+quickContacts'));
          await tester.scrollUntilVisible(pairFinder, 300, scrollable: find.byType(Scrollable).first);
          await tester.pumpAndSettle();

          expect(
            find.descendant(of: pairFinder, matching: find.byType(IntrinsicHeight)),
            findsNothing,
          );
          final nextRect = tester.getRect(find.byKey(const Key('homeNextServiceCard')));
          final contactsRect = tester.getRect(find.byKey(const Key('homeQuickContactsCard')));
          expect((nextRect.top - contactsRect.top).abs(), lessThanOrEqualTo(1.0),
              reason: 'nextTop=${nextRect.top} contactsTop=${contactsRect.top} at ${width.toInt()}px ($locale)');
          expect((nextRect.center.dx - contactsRect.center.dx).abs(), greaterThan(100),
              reason: 'expected side-by-side columns at ${width.toInt()}px ($locale)');
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('PR #496 Step 4: Balanced AlertBanner layout', () {
    testWidgets('pairs 2 non-cover alerts side-by-side without IntrinsicHeight on 1366px desktop and stacks on 390px mobile',
        (tester) async {
      const a1 = Alert(
        id: 'don-alert',
        titleAr: 'تنبيه التبرعات',
        titleEn: 'Donations alert',
        bodyAr: 'رسالة قصيرة للتبرعات.',
        bodyEn: 'Short donations note.',
        priority: 10,
      );
      const a2 = Alert(
        id: 'ann-alert',
        titleAr: 'إعلان هام جدًا',
        titleEn: 'Important announcement',
        bodyAr: 'نص أطول قليلًا لتجربة توازن البطاقتين جنبًا إلى جنب على سطح المكتب مع رابط لمعرفة المزيد.',
        bodyEn: 'Longer announcement body to test side-by-side equal height cards on desktop with a link.',
        link: '/news',
        priority: 9,
      );

      tester.view.physicalSize = const Size(1366, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(
        const SingleChildScrollView(child: AlertBanner()),
        _WrapOptions(
          overrides: [
            featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
            visibleAlertsProvider.overrideWithValue(const [a1, a2]),
          ],
        ),
      ));
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: find.byType(AlertBanner), matching: find.byType(IntrinsicHeight)),
        findsNothing,
      );
      final c1 = find.ancestor(of: find.text('تنبيه التبرعات'), matching: find.byType(Container)).first;
      final c2 = find.ancestor(of: find.text('إعلان هام جدًا'), matching: find.byType(Container)).first;
      final r1 = tester.getRect(c1);
      final r2 = tester.getRect(c2);
      expect((r1.top - r2.top).abs(), lessThanOrEqualTo(1.0));
      expect((r1.center.dx - r2.center.dx).abs(), greaterThan(100));
      expect(r1.height, greaterThanOrEqualTo(112.0));
      expect(r2.height, greaterThanOrEqualTo(112.0));
      expect(find.byKey(const Key('alertBannerNewsLink')), findsOneWidget);

      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      final m1 = tester.getRect(find.ancestor(of: find.text('تنبيه التبرعات'), matching: find.byType(Container)).first);
      final m2 = tester.getRect(find.ancestor(of: find.text('إعلان هام جدًا'), matching: find.byType(Container)).first);
      expect(m2.top, greaterThan(m1.bottom - 1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('constrains lone short no-link alert to <= 640px on 1366px desktop', (tester) async {
      tester.view.physicalSize = const Size(1366, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const lone = Alert(
        id: 'lone-1',
        titleAr: 'تنبيه قصير',
        titleEn: 'Short notice',
        bodyAr: 'نص مختصر.',
        bodyEn: 'Brief text.',
      );

      await tester.pumpWidget(_wrap(
        const SingleChildScrollView(child: AlertBanner()),
        _WrapOptions(
          overrides: [
            featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
            visibleAlertsProvider.overrideWithValue(const [lone]),
          ],
        ),
      ));
      await tester.pumpAndSettle();

      final box = find.ancestor(of: find.text('تنبيه قصير'), matching: find.byType(Container)).first;
      expect(tester.getSize(box).width, lessThanOrEqualTo(640.0));
      expect(tester.takeException(), isNull);
    });
  });

  group('PR #496 Step 5: PageHeader bounds & lastUpdated pill on /mass-schedule', () {
    for (final (width, height, scale, minH) in [
      (1366.0, 900.0, 1.0, 290.0),
      (390.0, 844.0, 1.0, 236.0),
      (390.0, 844.0, 2.0, 236.0),
    ]) {
      testWidgets('keeps title and accent inside PageHeader bounds at ${width.toInt()}px scale=$scale',
          (tester) async {
        CairoTime.ensureInitialized();
        tester.view.physicalSize = Size(width, height);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(_wrap(
          const MassSchedulePage(),
          _WrapOptions(
            textScale: scale,
            overrides: [
              nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 1, 8 * 60))),
              seasonsProvider.overrideWithValue(const AsyncData([])),
              customPagesProvider.overrideWithValue(const AsyncData([])),
            ],
          ),
        ));
        await tester.pumpAndSettle();

        final headerFinder = find.byType(PageHeader);
        final headerRect = tester.getRect(headerFinder);
        expect(headerRect.height, greaterThanOrEqualTo(minH));

        final titleRect = tester.getRect(find.descendant(of: headerFinder, matching: find.text('مواعيد القداسات')));
        final accentRect = tester.getRect(find.descendant(of: headerFinder, matching: find.text('تعالوا نصلّي')));
        expect(titleRect.top, greaterThanOrEqualTo(headerRect.top));
        expect(titleRect.bottom, lessThanOrEqualTo(headerRect.bottom));
        expect(accentRect.top, greaterThanOrEqualTo(headerRect.top));
        expect(accentRect.bottom, lessThanOrEqualTo(headerRect.bottom));
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('PR #496 Step 6: Reveal web safety helper', () {
    test('revealShouldStayStatic stays static on web, reduced motion, or disallowed ambient loop', () {
      expect(revealShouldStayStatic(isWeb: true, reducedMotion: false, ambientLoopAllowed: true), isTrue);
      expect(revealShouldStayStatic(isWeb: false, reducedMotion: false, ambientLoopAllowed: true), isFalse);
      expect(revealShouldStayStatic(isWeb: false, reducedMotion: true, ambientLoopAllowed: true), isTrue);
      expect(revealShouldStayStatic(isWeb: false, reducedMotion: false, ambientLoopAllowed: false), isTrue);
    });
  });

  group('PR #496 Step 7: Cross-page poster surface unification', () {
    testWidgets('migrated listing pages render PosterSurfaceCard cleanly across widths, locales, toggles, and dark holyWeek',
        (tester) async {
      CairoTime.ensureInitialized();
      final pages = <String, Widget>{
        '/mass-schedule': const MassSchedulePage(),
        '/church-education': const EducationPage(),
        '/church-activities': const ActivitiesPage(),
        '/public-services': const PublicServicesPage(),
        '/about': const AboutPage(),
      };

      for (final (width, locale, themeKey, imagesOn) in [
        (320.0, const Locale('ar'), ThemePresets.goldenHour, true),
        (400.0, const Locale('en'), ThemePresets.holyWeek, false),
        (1366.0, const Locale('ar'), ThemePresets.goldenHour, true),
      ]) {
        tester.view.physicalSize = Size(width, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final features = FeatureSettings.defaults.copyWith(
          sections: {
            Sections.media: imagesOn,
            Sections.alerts: imagesOn,
          },
        );
        for (final entry in pages.entries) {
          await tester.pumpWidget(_wrap(
            entry.value,
            _WrapOptions(
              locale: locale,
              themeKey: themeKey,
              overrides: [
                nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 1, 8 * 60))),
                seasonsProvider.overrideWithValue(const AsyncData([])),
                customPagesProvider.overrideWithValue(const AsyncData([])),
                featuresStreamProvider.overrideWithValue(AsyncData(features)),
              ],
            ),
          ));
          await tester.pumpAndSettle();

          expect(
            find.byType(PosterSurfaceCard),
            findsWidgets,
            reason: '${entry.key} should use PosterSurfaceCard at ${width.toInt()}px ($locale, $themeKey)',
          );
          expect(
            tester.takeException(),
            isNull,
            reason: 'No exception on ${entry.key} at ${width.toInt()}px ($locale, $themeKey)',
          );
        }
      }
    });
  });
}
