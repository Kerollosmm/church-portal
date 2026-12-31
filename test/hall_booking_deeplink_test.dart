import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/contact_submit_service.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/item_detail.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/rules.dart';
import 'package:church_portal/domain/season_keys.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/contact_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:church_portal/ui/pages/item_detail_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FixedLocale extends LocaleNotifier {
  final Locale _loc;
  _FixedLocale(this._loc);
  @override
  Locale build() => _loc;
}

class _FakeHallRepo extends SeedRepository with ContactSubmitService {
  final List<Map<String, dynamic>> sent = [];
  Completer<void>? queueCommit;

  _FakeHallRepo(super.seed);

  @override
  Future<ContactSubmitResult> submitContact(Map<String, dynamic> payload, {required String lang}) async {
    sent.add(Map<String, dynamic>.from(payload));
    if (queueCommit != null) {
      return ContactSubmitResult.queuedOffline(msgId: 'msg-hall-1', pendingCommit: queueCommit!.future);
    }
    return ContactSubmitResult.sent;
  }
}

class _InboxRepo implements AdminBackend {
  final List<AdminDoc> messages;
  _InboxRepo(this.messages);

  @override
  String get actor => 'admin@church.org';

  @override
  Stream<List<AdminDoc>> watchOpenMessages({int limit = 100}) => Stream.value(messages);

  @override
  Stream<List<AdminDoc>> watchLatest(String collection, {int limit = 50}) => Stream.value(messages);

  @override
  Stream<List<AdminDoc>> watchDeleted(String collection, {int limit = 50}) => Stream.value(const []);

  @override
  Stream<AdminDoc?> watchDoc(String path) => Stream.value(null);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SeedData _seedWithHalls() {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  raw['facilities'] = <String, dynamic>{
    'halls': {
      'type': 'halls',
      'nameAr': 'قاعة العزاء والمناسبات',
      'nameEn': 'Condolence & Events Hall',
      'descAr': 'قاعة مجهزة لاستقبال العزاءات والمناسبات الكنسية',
      'descEn': 'Hall available for condolence and parish occasions',
      'visible': true,
      'order': 1,
      'details': {'enabled': true},
    },
    'nursery': {
      'type': 'nursery',
      'nameAr': 'حضانة الكنيسة',
      'nameEn': 'Church Nursery',
      'descAr': 'حضانة للأطفال',
      'descEn': 'Children nursery',
      'visible': true,
      'order': 2,
      'details': {'enabled': true},
    },
  };
  return SeedData(raw);
}

final _cairoNoon = CairoTime.at(2026, 11, 1, 14 * 60 + 30).toUtc();

class _RouterTestConfig {
  final String initial;
  final Locale locale;
  final Size size;
  final FeatureSettings? features;
  const _RouterTestConfig(
    this.initial, {
    this.locale = const Locale('ar'),
    this.size = const Size(400, 1400),
    this.features,
  });
}

Future<(GoRouter, _FakeHallRepo)> _pumpRouterApp(
  WidgetTester tester,
  _RouterTestConfig config,
) async {
  tester.view.physicalSize = config.size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  MediaCache.instance.clear();
  final repo = _FakeHallRepo(_seedWithHalls());
  final container = ProviderContainer(overrides: [
    repositoryProvider.overrideWithValue(repo),
    mediaRepositoryProvider.overrideWithValue(null),
    nowProvider.overrideWith((ref) => Stream.value(_cairoNoon)),
    localeProvider.overrideWith(() => _FixedLocale(config.locale)),
    if (config.features != null) featuresProvider.overrideWithValue(config.features!),
  ]);
  addTearDown(container.dispose);
  final router = container.read(routerProvider);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        locale: config.locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        theme: buildTheme(config.locale),
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();
  router.go(config.initial);
  await tester.pumpAndSettle();
  return (router, repo);
}

void _registerBookingTimeValidationTests() {
  final bookingCat = ContactSettings.defaults.bySlot('c2')!;

  group('validateContactForm booking time (ADR-178)', () {
    test('accepts valid condolence booking with Cairo-future time and deceasedName', () {
      final v = validateContactForm(ContactFormInput(
        name: '  مينا   جرجس ',
        phone: '01012345678',
        message: 'طلب حجز قاعة العزاء مساءً',
        category: bookingCat,
        bookingType: 'condolence',
        preferredDate: '2026-11-01',
        preferredTime: '18:00',
        deceasedName: '  المرحوم  جرجس  حنا ',
        now: _cairoNoon,
      ));
      expect(v.isValid, isTrue);
      expect(v.payload!['preferredTime'], '18:00');
      expect(v.payload!['deceasedName'], 'المرحوم جرجس حنا');
    });

    test('rejects invalid or missing preferredTime formats', () {
      for (final bad in ['', '24:00', '9:00', '12:60', 'ab:cd']) {
        final v = validateContactForm(ContactFormInput(
          name: 'Mina',
          phone: '01012345678',
          message: 'Hall booking request',
          category: bookingCat,
          bookingType: 'wedding',
          preferredDate: '2026-11-05',
          preferredTime: bad,
          now: _cairoNoon,
        ));
        expect(v.errors[ContactField.time], ContactError.timeInvalid, reason: 'bad=$bad');
      }
    });

    test('rejects past Cairo time on today but allows equal/later time or future date', () {
      final past = validateContactForm(ContactFormInput(
        name: 'Mina',
        phone: '01012345678',
        message: 'Hall booking request',
        category: bookingCat,
        bookingType: 'wedding',
        preferredDate: '2026-11-01',
        preferredTime: '14:29',
        now: _cairoNoon,
      ));
      expect(past.errors[ContactField.time], ContactError.timeInPast);

      final futureDay = validateContactForm(ContactFormInput(
        name: 'Mina',
        phone: '01012345678',
        message: 'Hall booking request',
        category: bookingCat,
        bookingType: 'wedding',
        preferredDate: '2026-11-02',
        preferredTime: '08:00',
        now: _cairoNoon,
      ));
      expect(futureDay.isValid, isTrue);
      expect(futureDay.payload!.containsKey('deceasedName'), isFalse);
    });
  });
}

void _registerDeceasedAndNonBookingTests() {
  final bookingCat = ContactSettings.defaults.bySlot('c2')!;
  final generalCat = ContactSettings.defaults.bySlot('c1')!;
  final anonCat = ContactSettings.defaults.bySlot('c3')!;

  group('validateContactForm deceasedName & non-booking omission (ADR-178)', () {

    test('requires deceasedName (2-80 chars) only on condolence and omits it elsewhere', () {
      final missing = validateContactForm(ContactFormInput(
        name: 'Mina',
        phone: '01012345678',
        message: 'Condolence booking',
        category: bookingCat,
        bookingType: 'condolence',
        preferredDate: '2026-11-02',
        preferredTime: '18:00',
        deceasedName: '   ',
        now: _cairoNoon,
      ));
      expect(missing.errors[ContactField.deceasedName], ContactError.deceasedNameLength);

      final tooLong = validateContactForm(ContactFormInput(
        name: 'Mina',
        phone: '01012345678',
        message: 'Condolence booking',
        category: bookingCat,
        bookingType: 'condolence',
        preferredDate: '2026-11-02',
        preferredTime: '18:00',
        deceasedName: 'A' * 81,
        now: _cairoNoon,
      ));
      expect(tooLong.errors[ContactField.deceasedName], ContactError.deceasedNameLength);

      final wedding = validateContactForm(ContactFormInput(
        name: 'Mina',
        phone: '01012345678',
        message: 'Wedding booking',
        category: bookingCat,
        bookingType: 'wedding',
        preferredDate: '2026-11-02',
        preferredTime: '18:00',
        deceasedName: 'Should Be Omitted',
        now: _cairoNoon,
      ));
      expect(wedding.isValid, isTrue);
      expect(wedding.payload!.containsKey('deceasedName'), isFalse);
    });

    test('omits preferredTime and deceasedName on general and anonymous messages', () {
      final general = validateContactForm(ContactFormInput(
        name: 'Mina',
        phone: '01012345678',
        message: 'General question',
        category: generalCat,
        preferredTime: '18:00',
        deceasedName: 'Ignored',
      ));
      expect(general.payload!.containsKey('preferredTime'), isFalse);
      expect(general.payload!.containsKey('deceasedName'), isFalse);

      final anon = validateContactForm(ContactFormInput(
        name: 'Mina',
        message: 'Anonymous note',
        category: anonCat,
        anonymous: true,
        preferredTime: '18:00',
        deceasedName: 'Ignored',
      ));
      expect(anon.payload!.containsKey('preferredTime'), isFalse);
      expect(anon.payload!.containsKey('deceasedName'), isFalse);
    });
  });
}

void _registerCtaAndQueryTests() {
  group('Hall booking CTAs & /contact query deep-linking', () {
    testWidgets('Book hall CTA appears only on halls card and navigates to pre-selected condolence form',
        (tester) async {
      final (router, _) = await _pumpRouterApp(tester, const _RouterTestConfig('/public-services'));
      expect(find.byKey(const ValueKey('bookHall-halls')), findsOneWidget);
      expect(find.byKey(const ValueKey('bookHall-nursery')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('bookHall-halls')));
      await tester.pumpAndSettle();

      expect(router.routeInformationProvider.value.uri.toString(), '/contact?category=c2&subtype=condolence');
      expect(find.byKey(const Key('preferredTime')), findsOneWidget);
      expect(find.byKey(const Key('deceasedName')), findsOneWidget);
    });

    testWidgets('ItemDetailPage shows Book hall CTA for halls and hides it when contactForm is off', (tester) async {
      final (router, _) = await _pumpRouterApp(tester, const _RouterTestConfig('/public-services/halls'));
      expect(find.byKey(const Key('detailBookHall')), findsOneWidget);

      await tester.tap(find.byKey(const Key('detailBookHall')));
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.toString(), '/contact?category=c2&subtype=condolence');

      final disabled = FeatureSettings.fromMap({'sections': {'contactForm': false}});
      await _pumpRouterApp(tester, _RouterTestConfig('/public-services/halls', features: disabled));
      expect(find.byKey(const Key('detailBookHall')), findsNothing);
    });

    testWidgets('invalid query falls back to first visible category and weddingBookingOff keeps condolence',
        (tester) async {
      await _pumpRouterApp(tester, const _RouterTestConfig('/contact?category=missing&subtype=condolence'));
      expect(find.byKey(const Key('preferredTime')), findsNothing);
      expect(find.byKey(const Key('deceasedName')), findsNothing);

      final fasting = FeatureSettings.fromMap({'weddingBookingOff': true});
      await _pumpRouterApp(
        tester,
        _RouterTestConfig('/contact?category=c2&subtype=condolence', features: fasting),
      );
      expect(find.byKey(const ValueKey('subtype-wedding')), findsNothing);
      expect(find.byKey(const ValueKey('subtype-condolence')), findsOneWidget);
      expect(find.byKey(const Key('deceasedName')), findsOneWidget);
    });

    testWidgets('/public-services applies effectiveContactSettings during active fasting season and ignores 30s ticks',
        (tester) async {
      tester.view.physicalSize = const Size(400, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      MediaCache.instance.clear();

      final nowCtrl = StreamController<DateTime>.broadcast();
      addTearDown(nowCtrl.close);
      final fastNow = CairoTime.at(2026, 10, 8, 12 * 60).toUtc();
      final activeMarian = Season(
        id: 'marian-services',
        key: SeasonKeys.marian,
        nameAr: 'صوم العذراء',
        nameEn: 'St. Mary Fast',
        startsAt: CairoTime.at(2026, 10, 1).toUtc(),
        endsAt: CairoTime.at(2026, 10, 15).toUtc(),
        active: true,
      );
      const weddingOnly = ContactSettings([
        ContactCategory(
          slot: 'c2',
          labelAr: 'حجز أفراح',
          labelEn: 'Wedding hall',
          kind: ContactKinds.booking,
          order: 10,
          subtypes: [ContactSubtype('wedding', 'فرح', 'Wedding')],
        ),
      ]);

      final container = ProviderContainer(overrides: [
        repositoryProvider.overrideWithValue(_FakeHallRepo(_seedWithHalls())),
        mediaRepositoryProvider.overrideWithValue(null),
        nowProvider.overrideWith((_) => nowCtrl.stream),
        seasonsProvider.overrideWith((_) => Stream.value([activeMarian])),
        contactSettingsProvider.overrideWith((_) => Stream.value(weddingOnly)),
        featuresProvider.overrideWithValue(FeatureSettings.defaults),
        localeProvider.overrideWith(() => _FixedLocale(const Locale('ar'))),
      ]);
      addTearDown(container.dispose);
      final router = container.read(routerProvider);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: appLocalizationsDelegates,
            theme: buildTheme(const Locale('ar')),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      router.go('/public-services');
      nowCtrl.add(fastNow);
      await tester.pumpAndSettle();

      // Active fasting season hides the wedding-only hall CTA even when weddingBookingOff is false.
      expect(find.byKey(const ValueKey('bookHall-halls')), findsNothing);

      // 30s tick inside the same Cairo day keeps the widget stable with zero errors.
      final beforeKey = container.read(seasonsScheduleNowProvider);
      nowCtrl.add(fastNow.add(const Duration(seconds: 30)));
      await tester.pumpAndSettle();
      expect(container.read(seasonsScheduleNowProvider), beforeKey);
      expect(tester.takeException(), isNull);
    });
  });
}

const _weddingOnlySettings = ContactSettings([
  ContactCategory(
    slot: 'c2',
    labelAr: 'حجز أفراح',
    labelEn: 'Wedding hall',
    kind: ContactKinds.booking,
    order: 10,
    subtypes: [ContactSubtype('wedding', 'فرح', 'Wedding')],
  ),
]);

class _DetailPolicyConfig {
  final String facilityId;
  final Stream<DateTime> nowStream;
  final Stream<List<Season>> seasonsStream;
  final ContactSettings contactSettings;

  const _DetailPolicyConfig({
    this.facilityId = 'halls',
    required this.nowStream,
    required this.seasonsStream,
    this.contactSettings = _weddingOnlySettings,
  });
}

Future<(ProviderContainer, GoRouter)> _pumpDetailPolicyApp(
  WidgetTester tester,
  _DetailPolicyConfig config,
) async {
  tester.view.physicalSize = const Size(400, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  MediaCache.instance.clear();
  final container = ProviderContainer(overrides: [
    repositoryProvider.overrideWithValue(_FakeHallRepo(_seedWithHalls())),
    mediaRepositoryProvider.overrideWithValue(null),
    nowProvider.overrideWith((_) => config.nowStream),
    seasonsProvider.overrideWith((_) => config.seasonsStream),
    contactSettingsProvider.overrideWith((_) => Stream.value(config.contactSettings)),
    featuresProvider.overrideWithValue(FeatureSettings.defaults),
    localeProvider.overrideWith(() => _FixedLocale(const Locale('ar'))),
  ]);
  addTearDown(container.dispose);
  final router = GoRouter(
    initialLocation: '/public-services/${config.facilityId}',
    routes: [
      GoRoute(
        path: '/public-services/:id',
        builder: (_, s) => ItemDetailPage(kind: DetailKind.facility, id: s.pathParameters['id']!),
      ),
      GoRoute(path: '/contact', builder: (_, _) => const Scaffold(body: SizedBox.shrink())),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        theme: buildTheme(const Locale('ar')),
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (container, router);
}

Future<void> _testDetailGreatLentHidesWedding(WidgetTester tester) async {
  // 2026-03-15 is inside Great Lent (Coptic Easter 2026 is April 12).
  final lentNow = CairoTime.at(2026, 3, 15, 12 * 60).toUtc();
  await _pumpDetailPolicyApp(
    tester,
    _DetailPolicyConfig(nowStream: Stream.value(lentNow), seasonsStream: Stream.value(const [])),
  );
  expect(find.byKey(const Key('detailBookHall')), findsNothing);
}

Future<void> _testDetailActiveFastAnd30sTicks(WidgetTester tester) async {
  final nowCtrl = StreamController<DateTime>.broadcast();
  addTearDown(nowCtrl.close);
  final fastNow = CairoTime.at(2026, 10, 8, 12 * 60).toUtc();
  final activeMarian = Season(
    id: 'marian-detail',
    key: SeasonKeys.marian,
    nameAr: 'صوم العذراء',
    nameEn: 'St. Mary Fast',
    startsAt: CairoTime.at(2026, 10, 1).toUtc(),
    endsAt: CairoTime.at(2026, 10, 15).toUtc(),
    active: true,
  );
  final (container, _) = await _pumpDetailPolicyApp(
    tester,
    _DetailPolicyConfig(nowStream: nowCtrl.stream, seasonsStream: Stream.value([activeMarian])),
  );
  nowCtrl.add(fastNow);
  await tester.pumpAndSettle();

  expect(find.byKey(const Key('detailBookHall')), findsNothing);
  final beforeKey = container.read(seasonsScheduleNowProvider);
  nowCtrl.add(fastNow.add(const Duration(seconds: 30)));
  await tester.pumpAndSettle();
  expect(container.read(seasonsScheduleNowProvider), beforeKey);
  expect(tester.takeException(), isNull);
}

Future<void> _testDetailCondolenceDuringLent(WidgetTester tester) async {
  final lentNow = CairoTime.at(2026, 3, 15, 12 * 60).toUtc();
  final (_, router) = await _pumpDetailPolicyApp(
    tester,
    _DetailPolicyConfig(
      nowStream: Stream.value(lentNow),
      seasonsStream: Stream.value(const []),
      contactSettings: ContactSettings.defaults,
    ),
  );
  expect(find.byKey(const Key('detailBookHall')), findsOneWidget);
  await tester.tap(find.byKey(const Key('detailBookHall')));
  await tester.pumpAndSettle();
  expect(router.routeInformationProvider.value.uri.toString(), '/contact?category=c2&subtype=condolence');
}

Future<void> _testNonHallDetailSkipsSeasonsWatch(WidgetTester tester) async {
  var seasonsListens = 0;
  final seasonsCtrl = StreamController<List<Season>>.broadcast(onListen: () => seasonsListens++);
  addTearDown(seasonsCtrl.close);
  await _pumpDetailPolicyApp(
    tester,
    _DetailPolicyConfig(
      facilityId: 'nursery',
      nowStream: Stream.value(_cairoNoon),
      seasonsStream: seasonsCtrl.stream,
    ),
  );
  expect(find.byKey(const Key('detailBookHall')), findsNothing);
  expect(seasonsListens, 0);
}

void _registerItemDetailPolicyTests() {
  group('ItemDetailPage liturgical booking policy', () {
    testWidgets('hides wedding-only CTA during Great Lent multi-day fast when weddingBookingOff is false',
        _testDetailGreatLentHidesWedding);
    testWidgets('hides wedding-only CTA during active fasting season and stays stable across 30s ticks',
        _testDetailActiveFastAnd30sTicks);
    testWidgets('keeps condolence booking CTA reachable during Great Lent multi-day fast',
        _testDetailCondolenceDuringLent);
    testWidgets('non-hall detail page does not watch seasonsProvider', _testNonHallDetailSkipsSeasonsWatch);
  });
}

void _registerDraftAndLayoutTests() {
  group('Hall booking offline draft & responsive layout', () {
    testWidgets('offline draft preserves preferredTime and deceasedName on queue failure', (tester) async {
      final (_, repo) = await _pumpRouterApp(
        tester,
        const _RouterTestConfig('/contact?category=c2&subtype=condolence', size: Size(420, 2400)),
      );
      repo.queueCommit = Completer<void>();

      await tester.tap(find.byKey(const Key('preferredDate')));
      await tester.pumpAndSettle();
      final okLabel = MaterialLocalizations.of(tester.element(find.byType(DatePickerDialog))).okButtonLabel;
      await tester.tap(find.text(okLabel));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('preferredTime')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(okLabel));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('deceasedName')), 'جرجس حنا');
      await tester.enterText(find.byKey(const Key('contactNameField')), 'مينا جرجس');
      await tester.enterText(find.byKey(const Key('contactPhoneField')), '01012345678');
      await tester.enterText(find.byKey(const Key('contactMessageField')), 'نرجو حجز قاعة العزاء');
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();

      await tester.ensureVisible(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('contactSendButton')));
      await tester.pumpAndSettle();
      expect(repo.sent.single['deceasedName'], 'جرجس حنا');
      expect(repo.sent.single['preferredTime'], '14:30');

      repo.queueCommit!.completeError(StateError('offline-reject'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(const Key('deceasedName'))).controller!.text, 'جرجس حنا');
      expect(tester.widget<TextField>(find.byKey(const Key('preferredTime'))).controller!.text, '14:30');
    });

    testWidgets('condolence form renders without overflow at 320px, 390px, and 1400px in RTL and LTR', (tester) async {
      for (final (width, loc) in const [
        (320.0, Locale('ar')),
        (390.0, Locale('ar')),
        (1400.0, Locale('en')),
      ]) {
        await _pumpRouterApp(
          tester,
          _RouterTestConfig('/contact?category=c2&subtype=condolence', locale: loc, size: Size(width, 1600)),
        );
        expect(tester.takeException(), isNull, reason: 'overflow at $width ${loc.languageCode}');
        expect(find.byKey(const Key('preferredTime')), findsOneWidget);
        expect(find.byKey(const Key('deceasedName')), findsOneWidget);
      }
    });
  });
}

void _registerAdminInboxTests() {
  group('Admin inbox preferredTime & deceasedName chips and search', () {
    test('messageMatchesQuery matches preferredTime and deceasedName', () {
      const doc = AdminDoc('b1', {
        'kind': ContactKinds.booking,
        'category': 'c2',
        'bookingType': 'condolence',
        'name': 'Mina',
        'phone': '01012345678',
        'preferredDate': '2026-12-12',
        'preferredTime': '18:00',
        'deceasedName': 'المرحوم جرجس حنا',
        'message': 'حجز قاعة',
        'status': MessageStatus.newMsg,
      });
      for (final q in const ['18:00', 'جرجس', '6:00 PM']) {
        expect(messageMatchesQuery(doc, ContactSettings.defaults, q), isTrue, reason: 'query=$q');
      }
      expect(messageMatchesQuery(doc, ContactSettings.defaults, 'unmatched-xyz'), isFalse);
    });

    testWidgets('MessagesScreen renders preferredTime and deceasedName chips', (tester) async {
      final repo = _InboxRepo([
        const AdminDoc('b1', {
          'kind': ContactKinds.booking,
          'category': 'c2',
          'bookingType': 'condolence',
          'name': 'Mina',
          'phone': '01012345678',
          'preferredDate': '2026-12-12',
          'preferredTime': '18:00',
          'deceasedName': 'Girgis Hanna',
          'message': 'Condolence hall request',
          'status': MessageStatus.newMsg,
        }),
      ]);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(body: MessagesScreen(repo: repo)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('🕒 06:00 PM'), findsOneWidget);
      expect(find.text('Deceased name: Girgis Hanna'), findsOneWidget);
    });
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    CairoTime.ensureInitialized();
    registerAdminStrings();
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    resetContactRateLimiterForTest();
  });

  _registerBookingTimeValidationTests();
  _registerDeceasedAndNonBookingTests();
  _registerCtaAndQueryTests();
  _registerItemDetailPolicyTests();
  _registerDraftAndLayoutTests();
  _registerAdminInboxTests();
}
