import 'dart:async';
import 'dart:typed_data';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/data/readings_store.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/simple_markdown.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/readings_page.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/map_embed.dart';
import 'package:church_portal/ui/widgets/milestone_card.dart';
import 'package:church_portal/ui/widgets/styled_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
  });

  group('PR C: /contact map scroll & TapRegion relock', () {
    testWidgets('vertical drag over inactive MapInteractionGuard scrolls parent list and tap outside relocks',
        (tester) async {
      var activeState = false;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildTheme(const Locale('ar')),
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(
              body: Column(
                children: [
                  const SizedBox(height: 60, child: Center(child: Text('Outside target'))),
                  Expanded(
                    child: ListView(
                      children: [
                        SizedBox(
                          height: 300,
                          child: MapInteractionGuard(
                            onActiveChanged: (v) => activeState = v,
                            child: const ColoredBox(color: Colors.grey),
                          ),
                        ),
                        const SizedBox(height: 900, child: Align(alignment: Alignment.bottomCenter, child: Text('Bottom form'))),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Dragging vertically over the map shield must scroll the page (not trap scroll).
      await tester.drag(find.byKey(const Key('mapInteractShield')), const Offset(0, -350));
      await tester.pumpAndSettle();
      expect(activeState, isFalse);

      // Scroll back up to shield, tap to activate map, then tap outside to relock via TapRegion.
      await tester.scrollUntilVisible(find.byKey(const Key('mapInteractShield')), -350);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('mapInteractShield')));
      await tester.pumpAndSettle();
      expect(activeState, isTrue);
      expect(find.byKey(const Key('mapLockScrollBtn')), findsOneWidget);

      await tester.tap(find.text('Outside target'));
      await tester.pumpAndSettle();
      expect(activeState, isFalse);
      expect(find.byKey(const Key('mapInteractShield')), findsOneWidget);
    });
  });

  group('PR C: Cold deep-link /about/priests/<id> back arrow', () {
    testWidgets('cold deep link to /about/priests/<id> navigates back to /about on app-bar arrow', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      debugBackIsWeb = true;
      addTearDown(() => debugBackIsWeb = null);

      final seed = SeedData({
        'priests': [
          {
            'id': 'p-cold',
            'nameAr': 'أبونا كيرلس',
            'nameEn': 'Fr. Kyrillos',
            'rank': 'priest',
            'details': {'detailsEnabled': true, 'bioAr': 'سيرة الأب'},
          },
        ],
        'settings': {'nameAr': 'كنيسة العصافرة', 'nameEn': 'Asafra Church'},
      });
      final repo = SeedRepository(seed);
      final routerProvider = Provider((ref) => buildAppRouter(ref, isWeb: true, initialLocation: '/about/priests/p-cold'));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(repo),
            featuresReadyProvider.overrideWith((ref) => true),
          ],
          child: Consumer(builder: (context, ref, _) {
            final router = ref.watch(routerProvider);
            return MaterialApp.router(
              routerConfig: router,
              theme: buildTheme(const Locale('ar')),
              locale: const Locale('ar'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
            );
          }),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('backParent')), findsOneWidget);
      await tester.tap(find.byKey(const Key('backParent')));
      await tester.pumpAndSettle();
      expect(
        ProviderScope.containerOf(tester.element(find.byType(AppShell))).read(routerProvider).routeInformationProvider.value.uri.path,
        '/about',
      );
    });
  });

  group('PR C: /readings/2026-02-29 invalid-date notice', () {
    testWidgets('invalid date 2026-02-29 shows invalid-date notice and Go to today button', (tester) async {
      var fetchCount = 0;
      final store = ReadingsStore(
        client: MockClient((_) async {
          fetchCount++;
          return http.Response('{}', 200);
        }),
      );
      addTearDown(store.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            nowProvider.overrideWith((ref) => Stream.value(DateTime.utc(2026, 3, 1, 10))),
          ],
          child: MaterialApp(
            theme: buildTheme(const Locale('ar')),
            locale: const Locale('ar'),
            home: Scaffold(body: ReadingsPage(dateIso: '2026-02-29', store: store)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(fetchCount, 0);
      expect(find.byKey(const Key('readingsInvalidDateNotice')), findsOneWidget);
      expect(find.byKey(const Key('readingsGoToTodayButton')), findsOneWidget);
    });
  });

  group('PR C: /ask Arabic formatting (ص/م, clickable /contact, Arabic digits)', () {
    test('formatAssistantReply converts AM/PM and bare /contact in Arabic while preserving URLs', () {
      const raw = 'القداس الساعة 06:30 AM وحتى 7:00 PM. للمزيد تواصل عبر /contact أو https://example.org/page-12.';
      final formatted = formatAssistantReply(raw, arabic: true);

      expect(formatted, contains('06:30 ص'));
      expect(formatted, contains('7:00 م'));
      expect(formatted, contains('[صفحة تواصل معنا](/contact)'));
      expect(formatted, contains('https://example.org/page-12'));
      expect(formatted, isNot(contains('AM')));
      expect(formatted, isNot(contains('PM')));
    });

    test('formatAssistantReply keeps existing Markdown links and English replies clean', () {
      const arLinked = 'تواصل عبر [صفحة تواصل معنا](/contact) الساعة 08:00 AM.';
      expect(formatAssistantReply(arLinked, arabic: true), 'تواصل عبر [صفحة تواصل معنا](/contact) الساعة 08:00 ص.');

      const contactAsLabel = 'See [/contact](/contact)';
      expect(formatAssistantReply(contactAsLabel, arabic: false), contactAsLabel);
      expect(formatAssistantReply(contactAsLabel, arabic: true), contactAsLabel);

      const urlWithPm = '[الموعد 7 PM](https://example.org/events/7PM)';
      expect(formatAssistantReply(urlWithPm, arabic: true), '[الموعد 7 م](https://example.org/events/7PM)');

      const mixedStart = '7 PM موعد الاجتماع، للمزيد /contact';
      expect(arabicScriptRe.hasMatch(mixedStart), isTrue);
      expect(formatAssistantReply(mixedStart, arabic: arabicScriptRe.hasMatch(mixedStart)),
          '7 م موعد الاجتماع، للمزيد [صفحة تواصل معنا](/contact)');

      const en = 'Liturgy is at 06:30 AM. See /contact.';
      expect(formatAssistantReply(en, arabic: false), 'Liturgy is at 06:30 AM. See [Contact page](/contact).');

      // Expanded bare internal route linking + routeEnabled gating (ADR-197).
      expect(
        formatAssistantReply('Check /mass-schedule and /readings/2027-03-15 today.', arabic: false),
        'Check [Mass schedule](/mass-schedule) and [Daily readings](/readings/2027-03-15) today.',
      );
      expect(
        formatAssistantReply('راجع /readings و /section/youth و /page/donate الآن.', arabic: true),
        'راجع [القراءات اليومية](/readings) و [صفحة القسم](/section/youth) و [صفحة الكنيسة](/page/donate) الآن.',
      );
      // Disabled route degrades to localized label; existing Markdown links stay intact; bare external URLs auto-link (ADR-240).
      expect(
        formatAssistantReply(
          'Visit /church-activities or [Schedule](/mass-schedule) or https://example.org/readings.',
          arabic: false,
          routeEnabled: (r) => r != '/church-activities',
        ),
        'Visit Church activities or [Schedule](/mass-schedule) or [example.org](https://example.org/readings).',
      );
    });
  });

  group('PR C: MilestoneCard / FittedCover loading placeholder & ADR-017 parity', () {
    testWidgets('FittedCover shows loading placeholder while media bytes are pending', (tester) async {
      final completer = Completer<Uint8List?>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            mediaRepositoryProvider.overrideWithValue(_PendingMediaRepo(completer.future)),
          ],
          child: MaterialApp(
            theme: buildTheme(const Locale('ar')),
            home: Scaffold(
              body: FittedCover(
                image: const MediaImage.inline('m-slow', alt: 'صورة'),
                label: 'محطة',
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('coverLoadingPlaceholder')), findsOneWidget);
    });

    testWidgets('MilestoneCard without image renders no CardCover (ADR-017 parity)', (tester) async {
      const m = Milestone(
        id: 'ms1',
        year: 1980,
        titleAr: 'تأسيس الكنيسة',
        titleEn: 'Church founded',
        descAr: 'بداية الخدمة',
        descEn: 'Ministry start',
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildTheme(const Locale('ar')),
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const Scaffold(body: MilestoneCard(m)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cardCover')), findsNothing);
      expect(find.byKey(const Key('coverLoadingPlaceholder')), findsNothing);
      expect(find.text('1980'), findsOneWidget);
    });
  });
}

class _PendingMediaRepo implements MediaRepository {
  final Future<Uint8List?> _future;
  _PendingMediaRepo(this._future);

  @override
  String get source => MediaSource.inline;

  @override
  Future<Uint8List?> load(String mediaId) => _future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
