import 'dart:async';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/ui/admin/admin_env_guard.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/advanced_owner_screen.dart';
import 'package:church_portal/ui/admin/appearance_editor.dart';
import 'package:church_portal/ui/admin/banner_editor.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/contact_admin.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:church_portal/ui/admin/notifications_admin.dart';
import 'package:church_portal/ui/admin/season_preset_admin.dart';
import 'package:church_portal/ui/admin/unsaved_guard.dart';
import 'package:church_portal/ui/admin/web_push_health.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'admin_test_helpers.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);
  setUp(() => AdminEnvGuard.debugOverride = true);
  tearDown(() => AdminEnvGuard.debugOverride = null);

  group('PR 3E: P2-18 grouped navigation, badge, season hub & owner guards', () {
    testWidgets('shows 7 editor groups (20 entries) for editor and all 8 groups (25 entries) for owner', (tester) async {
      tester.view.physicalSize = const Size(1280, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final editorDests = adminDestinations(AdminRoles.editor);
      final ownerDests = adminDestinations(AdminRoles.owner);
      expect(editorDests, hasLength(20));
      expect(ownerDests, hasLength(25));
      expect(ownerDests.map((d) => d.icon).toSet(), hasLength(25));
      expect(editorDests.any((d) => d.group == AdminGroup.ownerSettings), isFalse);

      final repo = TestAdminBackend();
      await tester.pumpWidget(ProviderScope(
        child: adminTestApp(
          AdminDashboard(
            repo: repo,
            uid: 'u-editor',
            email: 'editor@church.org',
            role: AdminRoles.editor,
            onSignOut: () {},
          ),
          locale: const Locale('ar'),
        ),
      ));
      await tester.pumpAndSettle();

      for (final g in AdminGroup.values.where((g) => g != AdminGroup.ownerSettings)) {
        expect(find.byKey(ValueKey('nav-group-${g.name}')), findsOneWidget, reason: g.name);
      }
      expect(find.byKey(const ValueKey('nav-group-ownerSettings')), findsNothing);
      for (final d in editorDests) {
        expect(find.byKey(ValueKey('nav-${d.id}')), findsOneWidget, reason: d.id);
      }

      // Now mount as owner and verify 8th group appears with all 5 owner destinations.
      await tester.pumpWidget(ProviderScope(
        child: adminTestApp(
          AdminDashboard(
            repo: repo,
            uid: 'u-owner',
            email: 'owner@church.org',
            role: AdminRoles.owner,
            onSignOut: () {},
          ),
          locale: const Locale('ar'),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('nav-group-ownerSettings')), findsOneWidget);
      for (final d in ownerDests) {
        expect(find.byKey(ValueKey('nav-${d.id}')), findsOneWidget, reason: d.id);
      }
    });

    testWidgets('nav-messages-badge shows open message count and hides when zero', (tester) async {
      tester.view.physicalSize = const Size(1280, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repoWithMsgs = TestAdminBackend(initialCollections: {
        'contact_messages': [
          AdminDoc('m1', {'status': 'new', 'message': 'first'}),
          AdminDoc('m2', {'status': 'new', 'message': 'second'}),
          AdminDoc('m3', {'status': 'done', 'message': 'closed'}),
          AdminDoc('m4', {'status': 'new', 'message': 'trashed', 'deletedAt': DateTime.utc(2026, 11, 14)}),
        ],
      });

      await tester.pumpWidget(ProviderScope(
        child: adminTestApp(
          AdminDashboard(
            repo: repoWithMsgs,
            uid: 'u1',
            email: 'a@church.org',
            role: AdminRoles.editor,
            onSignOut: () {},
          ),
          locale: const Locale('ar'),
        ),
      ));
      await tester.pumpAndSettle();

      final badge = find.byKey(const ValueKey('nav-messages-badge'));
      expect(badge, findsOneWidget);
      expect(find.descendant(of: badge, matching: find.text('2')), findsOneWidget);

      // Zero open messages -> badge is hidden.
      final emptyRepo = TestAdminBackend(initialCollections: {
        'contact_messages': [
          AdminDoc('m1', {'status': 'done', 'message': 'closed'}),
        ],
      });
      await tester.pumpWidget(ProviderScope(
        child: adminTestApp(
          AdminDashboard(
            repo: emptyRepo,
            uid: 'u2',
            email: 'b@church.org',
            role: AdminRoles.editor,
            onSignOut: () {},
          ),
          locale: const Locale('ar'),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nav-messages-badge')), findsNothing);
    });

    testWidgets('seasonPreset deep link opens SeasonsHubScreen on preset tab & editor is blocked from owner screens',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend();
      await tester.pumpWidget(ProviderScope(
        child: adminTestApp(
          AdminDashboard(
            repo: repo,
            uid: 'u1',
            email: 'e@church.org',
            role: AdminRoles.editor,
            initial: 'seasonPreset',
            onSignOut: () {},
          ),
          locale: const Locale('ar'),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(SeasonsHubScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('seasons-tab-list')), findsNothing);
      expect(find.byKey(const ValueKey('seasons-tab-preset')), findsNothing);
      expect(find.byKey(const ValueKey('seasons-list')), findsOneWidget);

      // Owner-only destinations reject non-owner editors (assistant is now editor-accessible per ADR-199).
      for (final ownerScreen in ['admins', 'contactCats', 'seasonSettings', 'advanced']) {
        await tester.pumpWidget(ProviderScope(
          child: adminTestApp(
            AdminDashboard(
              key: ValueKey('dash-$ownerScreen'),
              repo: repo,
              uid: 'u1',
              email: 'e@church.org',
              role: AdminRoles.editor,
              initial: ownerScreen,
              onSignOut: () {},
            ),
            locale: const Locale('ar'),
          ),
        ));
        await tester.pumpAndSettle();
        expect(find.text('هذه الصفحة للمالك فقط'), findsOneWidget, reason: ownerScreen);
      }
    });
  });

  group('PR 3E: P2-19 screen title and one-line help headers', () {
    test('every CollectionDef and settings DocDef has non-empty helpAr and helpEn', () {
      for (final c in adminCollections) {
        expect(c.helpAr.trim(), isNotEmpty, reason: '${c.id}.helpAr');
        expect(c.helpEn.trim(), isNotEmpty, reason: '${c.id}.helpEn');
      }
      for (final doc in [
        churchInfoDoc,
        todaySettingsDoc,
        seasonSettingsDoc,
        assistantSettingsDoc,
        appInstallDoc,
      ]) {
        expect(doc.helpAr.trim(), isNotEmpty, reason: '${doc.path} (${doc.labelEn}).helpAr');
        expect(doc.helpEn.trim(), isNotEmpty, reason: '${doc.path} (${doc.labelEn}).helpEn');
      }
    });

    testWidgets('every admin screen renders screen-title and screen-help cleanly at 320px and 200% text',
        (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final repo = TestAdminBackend();
      final screens = <String, Widget Function()>{
        'overview': () => OverviewScreen(repo: repo, role: AdminRoles.editor, onOpen: (_) {}),
        'liturgies': () => CollectionListScreen(repo: repo, def: collectionById('liturgies')!),
        'church': () => ChurchInfoScreen(repo: repo),
        'features': () => FeaturesScreen(repo: repo),
        'banner': () => BannerScreen(repo: repo),
        'appearance': () => AppearanceScreen(repo: repo),
        'app': () => AppAndNotificationsScreen(repo: repo, role: AdminRoles.editor),
        'seasons': () => SeasonsHubScreen(repo: repo),
        'messages': () => MessagesScreen(repo: repo),
        'contactCats': () => ContactCategoriesScreen(repo: repo),
        'admins': () => AdminsScreen(repo: repo, selfUid: 'self-uid'),
        'advanced': () => AdvancedOwnerScreen(repo: repo, onSendTestError: () async => true),
      };

      for (final locale in [const Locale('ar'), const Locale('en')]) {
        for (final entry in screens.entries) {
          await tester.pumpWidget(adminTestApp(Scaffold(body: entry.value()), locale: locale));
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('screen-title')),
            findsOneWidget,
            reason: '${entry.key} (${locale.languageCode}) title',
          );
          expect(
            find.byKey(const Key('screen-help')),
            findsOneWidget,
            reason: '${entry.key} (${locale.languageCode}) help',
          );
          expect(
            tester.takeException(),
            isNull,
            reason: '${entry.key} (${locale.languageCode}) overflow/exception',
          );
        }
      }
    });
  });

  group('PR 3E: P2-21 owner advanced screen & criterion S3 editor copy', () {
    testWidgets('non-owner editor screens never render Firebase, UID, App Check, Sentry, APK, or HH:mm',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {
        'liturgies': [AdminDoc('l1', {'titleAr': 'قداس الجمعة', 'weekday': 5, 'start': '07:00', 'end': '09:00'})],
        'contact_messages': [AdminDoc('m1', {'status': 'new', 'name': 'زائر', 'message': 'سلام'})],
      });
      final forbidden = RegExp(r'\b(Firebase|UID|App Check|Sentry|APK|HH:mm)\b');

      for (final locale in [const Locale('ar'), const Locale('en')]) {
        for (final d in adminDestinations(AdminRoles.editor)) {
          await tester.pumpWidget(ProviderScope(
            child: adminTestApp(
              AdminDashboard(
                key: ValueKey('s3-${locale.languageCode}-${d.id}'),
                repo: repo,
                uid: 'u1',
                email: 'editor@church.org',
                role: AdminRoles.editor,
                initial: d.id,
                onSignOut: () {},
              ),
              locale: locale,
            ),
          ));
          await tester.pumpAndSettle();

          for (final w in tester.widgetList<Text>(find.byType(Text))) {
            final text = w.data ?? '';
            expect(
              forbidden.hasMatch(text),
              isFalse,
              reason: 'Forbidden technical term in editor screen "${d.id}" (${locale.languageCode}): "$text"',
            );
          }
          expect(find.byType(FeaturesScreen).evaluate().length <= 1, isTrue);
          expect(tester.takeException(), isNull, reason: '${d.id} (${locale.languageCode})');
        }
      }
    });

    testWidgets('AdvancedOwnerScreen shows App Check status, validates & saves VAPID, queue cap banner, and APK tab',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialDocs: {
        'settings/features': {'errorReporting': true},
        'meta/push_topics': {
          'cronQueue': {'capReached': true},
        },
        'meta/push_plan': {
          'lastPlanAt': DateTime.now().toUtc().toIso8601String(),
        },
      });

      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: AdvancedOwnerScreen(
            repo: repo,
            appCheckActive: true,
            onSendTestError: () async => true,
          ),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('adv-app-check')), findsOneWidget);
      expect(find.text('مفعّل ✓'), findsOneWidget);
      expect(find.byKey(const ValueKey('adv-vapid-queues')), findsOneWidget);
      // Cap reached banner appears when cronQueue.capReached == true
      expect(find.textContaining('1000 تذكير'), findsOneWidget);

      // Invalid VAPID key shows validation error without saving
      await tester.enterText(find.byKey(const ValueKey('vapid')), 'short-bad-key');
      await tester.tap(find.byKey(const ValueKey('adv-save-vapid')));
      await tester.pumpAndSettle();
      expect(repo.savedPaths, isNot(contains('settings/features')));
      expect(find.textContaining('80–100'), findsOneWidget);

      // Valid VAPID key saves to settings/features
      final validKey = 'B' * 87;
      await tester.enterText(find.byKey(const ValueKey('vapid')), validKey);
      await tester.tap(find.byKey(const ValueKey('adv-save-vapid')));
      await tester.pumpAndSettle();
      expect(repo.savedPaths, contains('settings/features'));
      expect(repo.docs['settings/features']?['pushVapidKey'], validKey);

      // Switch to APK tab -> displays app-install-doc
      await tester.tap(find.byKey(const ValueKey('adv-tab-apk')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('app-install-doc')), findsOneWidget);
    });

    testWidgets('AdvancedOwnerScreen falls back to cronQueue.lastIdleAt for drain health when lastDrainAt is absent',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialDocs: {
        'settings/features': {'errorReporting': true},
        'meta/push_topics': {
          'cronQueue': {
            'lastIdleAt': DateTime.now().toUtc().toIso8601String(),
          },
        },
        'meta/push_plan': {
          'lastPlanAt': DateTime.now().toUtc().toIso8601String(),
        },
      });

      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: AdvancedOwnerScreen(
            repo: repo,
            appCheckActive: true,
            onSendTestError: () async => true,
          ),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.text('تفريغ طابور الاشتراكات يعمل بانتظام'), findsOneWidget);
      expect(find.text('طابور الاشتراكات لم يعمل بعد'), findsNothing);
    });

    testWidgets('AdvancedOwnerScreen updates web-push drain & plan rows live when watchDoc emits fresh data after stale cache',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final now = DateTime.now().toUtc();
      final repo = StreamingDocBackend(initialDocs: {
        'settings/features': {'errorReporting': true},
        'meta/push_topics': {
          'cronQueue': {
            'lastDrainAt': now.subtract(const Duration(days: 10)).toIso8601String(),
          },
        },
        'meta/push_plan': {
          'lastPlanAt': now.subtract(const Duration(days: 10)).toIso8601String(),
        },
      });
      addTearDown(repo.dispose);

      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: AdvancedOwnerScreen(
            repo: repo,
            appCheckActive: true,
            onSendTestError: () async => true,
          ),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // First (stale cache) snapshot shows both rows late.
      expect(find.text('تأخر تفريغ طابور الاشتراكات (أكثر من 45 دقيقة)'), findsOneWidget);
      expect(find.text('تأخر مجدول التذكيرات (أكثر من 7 ساعات)'), findsOneWidget);
      expect(find.text('تفريغ طابور الاشتراكات يعمل بانتظام'), findsNothing);
      expect(find.text('مجدول التذكيرات يعمل بانتظام'), findsNothing);

      // Fresh meta/push_topics arrives -> drain row flips from late to OK.
      repo.emitDoc('meta/push_topics', {
        'cronQueue': {
          'lastDrainAt': now.subtract(const Duration(minutes: 2)).toIso8601String(),
        },
      });
      await tester.pumpAndSettle();

      expect(find.text('تفريغ طابور الاشتراكات يعمل بانتظام'), findsOneWidget);
      expect(find.text('تأخر تفريغ طابور الاشتراكات (أكثر من 45 دقيقة)'), findsNothing);
      expect(find.text('تأخر مجدول التذكيرات (أكثر من 7 ساعات)'), findsOneWidget);

      // Fresh meta/push_plan arrives -> plan row flips from late to OK.
      repo.emitDoc('meta/push_plan', {
        'lastPlanAt': now.subtract(const Duration(hours: 1)).toIso8601String(),
      });
      await tester.pumpAndSettle();

      expect(find.text('مجدول التذكيرات يعمل بانتظام'), findsOneWidget);
      expect(find.text('تأخر مجدول التذكيرات (أكثر من 7 ساعات)'), findsNothing);
    });

    testWidgets('WebPushHealthRows refreshes age every minute, re-binds on repo change, and fits 320px RTL/LTR',
        (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      var currentUtc = DateTime.utc(2026, 11, 26, 12, 0);
      final repoA = StreamingDocBackend(initialDocs: {
        'meta/push_topics': {
          'cronQueue': {
            // 44m30s ago -> initially OK, crosses >45m after 1 minute tick.
            'lastDrainAt': currentUtc.subtract(const Duration(minutes: 44, seconds: 30)).toIso8601String(),
          },
        },
        'meta/push_plan': {
          'lastPlanAt': currentUtc.subtract(const Duration(hours: 1)).toIso8601String(),
        },
      });
      addTearDown(repoA.dispose);

      await tester.pumpWidget(adminTestApp(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
          child: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: WebPushHealthRows(repo: repoA, now: () => currentUtc),
            ),
          ),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.text('تفريغ طابور الاشتراكات يعمل بانتظام'), findsOneWidget);
      expect(find.text('مجدول التذكيرات يعمل بانتظام'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Advance clock past 45 min threshold and trigger the 1-minute periodic timer.
      currentUtc = currentUtc.add(const Duration(minutes: 1));
      await tester.pump(const Duration(minutes: 1));

      expect(find.text('تأخر تفريغ طابور الاشتراكات (أكثر من 45 دقيقة)'), findsOneWidget);

      // Swapping repo re-binds subscriptions and resets stale cached data (English LTR check).
      final repoB = StreamingDocBackend(initialDocs: {
        'meta/push_topics': {
          'cronQueue': {
            'lastDrainAt': currentUtc.subtract(const Duration(minutes: 5)).toIso8601String(),
          },
        },
        'meta/push_plan': {
          'lastPlanAt': currentUtc.subtract(const Duration(hours: 8)).toIso8601String(),
        },
      });
      addTearDown(repoB.dispose);

      await tester.pumpWidget(adminTestApp(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
          child: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: WebPushHealthRows(repo: repoB, now: () => currentUtc),
            ),
          ),
        ),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      expect(find.text('Subscription queue drain is running normally'), findsOneWidget);
      expect(find.text('Reminder planner is delayed (> 7 hours)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AdvancedOwnerScreen registers VAPID edits with UnsavedGuard and preserves edits during pending save',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = SlowSaveBackend(initialDocs: {
        'settings/features': {'errorReporting': true, 'pushVapidKey': ''},
      });
      await tester.pumpWidget(ProviderScope(
        child: adminTestApp(
          AdminDashboard(
            repo: repo,
            uid: 'u-own',
            email: 'owner@church.org',
            role: AdminRoles.owner,
            initial: 'advanced',
            onSignOut: () {},
          ),
          locale: const Locale('ar'),
        ),
      ));
      await tester.pumpAndSettle();

      final draftKey = 'A' * 87;
      await tester.enterText(find.byKey(const ValueKey('vapid')), draftKey);
      await tester.pump();

      // Navigating to another destination while VAPID is dirty prompts confirmDiscardChanges
      await tester.tap(find.byKey(const ValueKey('nav-overview')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('discard-keep')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('discard-keep')));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(const ValueKey('vapid'))).controller!.text, draftKey);

      // Start saving -> TextField disables while save is pending
      repo.holdNextSave();
      await tester.tap(find.byKey(const ValueKey('adv-save-vapid')));
      await tester.pump();
      expect(tester.widget<TextField>(find.byKey(const ValueKey('vapid'))).enabled, isFalse);

      // Simulate an edit arriving while save is in flight -> dirty stays true and text is not clobbered
      final newerKey = 'C' * 87;
      tester.widget<TextField>(find.byKey(const ValueKey('vapid'))).controller!.text = newerKey;
      repo.releaseNextSave();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(const ValueKey('vapid'))).controller!.text, newerKey);
      expect(tester.widget<TextField>(find.byKey(const ValueKey('vapid'))).enabled, isTrue);

      // Save the newer key cleanly -> UnsavedGuard clears so navigation proceeds without prompt
      await tester.tap(find.byKey(const ValueKey('adv-save-vapid')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('nav-overview')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('discard-keep')), findsNothing);
      expect(find.byKey(const ValueKey('quick-tasks')), findsOneWidget);
    });
  });

  group('PR 3E: P2-23 OverviewScreen attention section and quick tasks', () {
    testWidgets('shows attention-section items and routes on tap, and triggers all 6 quick task buttons',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final fixedNow = DateTime.utc(2026, 11, 14, 12, 0);
      final repo = TestAdminBackend(
        initialDocs: {
          'settings/features': {'liveEnabled': true, 'liveUrl': ''},
        },
        initialCollections: {
          'contact_messages': [
            AdminDoc('m1', {'status': 'new', 'message': 'hi'}),
          ],
          'alerts': [
            AdminDoc('a1', {
              'titleAr': 'تنويه',
              'visible': true,
              'active': true,
              'endsAt': fixedNow.add(const Duration(hours: 12)),
            }),
          ],
          'priests': [
            AdminDoc('p1', {'nameAr': 'أبونا', 'sample': true}),
          ],
        },
      );

      final opened = <String>[];
      await tester.pumpWidget(adminTestApp(
        OverviewScreen(
          repo: repo,
          role: AdminRoles.editor,
          onOpen: opened.add,
          now: () => fixedNow,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('attention-section')), findsOneWidget);
      expect(find.byKey(const ValueKey('attention-all-clear')), findsNothing);
      expect(find.byKey(const ValueKey('attention-newMessages')), findsOneWidget);
      expect(find.byKey(const ValueKey('attention-expiringAlerts')), findsOneWidget);
      expect(find.byKey(const ValueKey('attention-unconfirmedData')), findsOneWidget);
      expect(find.byKey(const ValueKey('attention-streamWithoutLink')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('attention-newMessages')));
      await tester.tap(find.byKey(const ValueKey('attention-expiringAlerts')));
      await tester.tap(find.byKey(const ValueKey('attention-unconfirmedData')));
      await tester.tap(find.byKey(const ValueKey('attention-streamWithoutLink')));
      expect(opened, ['messages', 'alerts', 'priests', 'today']);

      opened.clear();
      const quickTargets = [
        ('task-schedules', 'liturgies'),
        ('task-announcement', 'app'),
        ('task-inbox', 'messages'),
        ('task-service', 'facilities'),
        ('task-priest', 'priests'),
      ];
      for (final (btnKey, target) in quickTargets) {
        final finder = find.byKey(ValueKey(btnKey));
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pump();
        expect(opened.last, target, reason: btnKey);
      }
      expect(find.byKey(const ValueKey('task-donations')), findsNothing);
    });

    testWidgets('shows attention-all-clear when nothing needs attention', (tester) async {
      final fixedNow = DateTime.utc(2026, 11, 14, 12, 0);
      final repo = TestAdminBackend(
        initialDocs: {
          'settings/features': {'liveEnabled': false, 'liveUrl': ''},
        },
        initialCollections: {
          'contact_messages': [
            AdminDoc('m1', {'status': 'done', 'message': 'ok'}),
          ],
          'alerts': [
            AdminDoc('a1', {
              'titleAr': 'تنويه',
              'titleEn': 'Notice',
              'visible': true,
              'active': true,
              'endsAt': fixedNow.add(const Duration(days: 5)),
            }),
          ],
          'priests': [
            AdminDoc('p1', {'nameAr': 'أبونا', 'sample': false}),
          ],
        },
      );

      await tester.pumpWidget(adminTestApp(
        OverviewScreen(
          repo: repo,
          role: AdminRoles.editor,
          onOpen: (_) {},
          now: () => fixedNow,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('attention-all-clear')), findsOneWidget);
      expect(find.byKey(const ValueKey('attention-section')), findsNothing);
    });

    testWidgets('waits for all streams before all-clear and offers retry when any stream fails', (tester) async {
      final alertsCtrl = StreamController<List<AdminDoc>>.broadcast();
      addTearDown(alertsCtrl.close);
      final repo = ControllableOverviewBackend(
        alertsStream: () => alertsCtrl.stream,
        initialDocs: {
          'settings/features': {'liveEnabled': false, 'liveUrl': ''},
        },
      );

      await tester.pumpWidget(adminTestApp(
        OverviewScreen(
          repo: repo,
          role: AdminRoles.editor,
          onOpen: (_) {},
          now: () => DateTime.utc(2026, 11, 14, 12, 0),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pump();

      // Alerts stream has not emitted yet -> loading indicator shown, NOT all-clear
      expect(find.byKey(const ValueKey('attention-all-clear')), findsNothing);
      expect(find.byKey(const ValueKey('attention-loading')), findsOneWidget);

      // Stream error -> shows retryable error state instead of all-clear or infinite loading
      alertsCtrl.addError(StateError('permission-denied'));
      await tester.pump();
      expect(find.byKey(const ValueKey('attention-all-clear')), findsNothing);
      expect(find.byKey(const ValueKey('attention-loading')), findsNothing);
      expect(find.byKey(const ValueKey('attention-error')), findsOneWidget);

      // Retry with a healthy alerts stream -> transitions to all-clear
      repo.useEmptyAlerts = true;
      await tester.tap(find.byKey(const ValueKey('attention-retry')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('attention-error')), findsNothing);
      expect(find.byKey(const ValueKey('attention-all-clear')), findsOneWidget);
    });

    testWidgets('refreshes time-based alert attention automatically as time crosses 48h and expiry boundaries',
        (tester) async {
      var fakeNow = DateTime.utc(2026, 11, 14, 12, 0);
      final endsAt = fakeNow.add(const Duration(hours: 48, seconds: 30));
      final repo = TestAdminBackend(
        initialDocs: {
          'settings/features': {'liveEnabled': false, 'liveUrl': ''},
        },
        initialCollections: {
          'alerts': [
            AdminDoc('a1', {
              'titleAr': 'تنويه',
              'titleEn': 'Notice',
              'visible': true,
              'active': true,
              'endsAt': endsAt,
            }),
          ],
        },
      );

      await tester.pumpWidget(adminTestApp(
        OverviewScreen(
          repo: repo,
          role: AdminRoles.editor,
          onOpen: (_) {},
          now: () => fakeNow,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pump();

      // 30s outside the 48h window -> all clear
      expect(find.byKey(const ValueKey('attention-all-clear')), findsOneWidget);
      expect(find.byKey(const ValueKey('attention-expiringAlerts')), findsNothing);

      // Advance 1 minute -> enters 48h window without any Firestore snapshot arriving
      fakeNow = fakeNow.add(const Duration(minutes: 1));
      await tester.pump(const Duration(minutes: 1));
      expect(find.byKey(const ValueKey('attention-expiringAlerts')), findsOneWidget);
      expect(find.byKey(const ValueKey('attention-all-clear')), findsNothing);

      // Advance past endsAt -> warning expires automatically
      fakeNow = endsAt.add(const Duration(seconds: 5));
      await tester.pump(const Duration(minutes: 1));
      expect(find.byKey(const ValueKey('attention-expiringAlerts')), findsNothing);
      expect(find.byKey(const ValueKey('attention-all-clear')), findsOneWidget);
    });

    testWidgets('OverviewScreen shows dash and retry after 10s when features stream stalls, without hiding loaded alerts',
        (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      var featuresWatches = 0;
      final featuresCtl = StreamController<AdminDoc?>.broadcast();
      addTearDown(featuresCtl.close);
      final repo = SilentOverviewBackend(
        initialCollections: {
          'contact_messages': [
            AdminDoc('m1', {'status': 'new', 'message': 'hi'}),
          ],
        },
        onWatchDoc: (path) {
          if (path == 'settings/features') {
            featuresWatches++;
            return featuresCtl.stream;
          }
          return null;
        },
      );

      await tester.pumpWidget(adminTestApp(
        OverviewScreen(repo: repo, role: AdminRoles.owner, onOpen: (_) {}),
        locale: const Locale('ar'),
      ));
      await tester.pump();

      expect(featuresWatches, 1);
      // Loaded sections still render while settings/features is pending.
      expect(find.byKey(const ValueKey('attention-newMessages')), findsOneWidget);
      final summaryBefore = find.byKey(const ValueKey('sections-summary'));
      expect(find.descendant(of: summaryBefore, matching: find.text('…')), findsOneWidget);

      await tester.pump(const Duration(seconds: 10));

      expect(find.descendant(of: summaryBefore, matching: find.text('—')), findsOneWidget);
      expect(find.descendant(of: summaryBefore, matching: find.text('…')), findsNothing);
      expect(find.byKey(const ValueKey('attention-newMessages')), findsOneWidget);
      expect(find.byKey(const ValueKey('attention-error')), findsOneWidget);
      expect(find.byKey(const ValueKey('attention-retry')), findsOneWidget);
      expect(find.byKey(const ValueKey('sections-retry')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Tapping Retry re-subscribes and recovers once settings/features emits.
      await tester.ensureVisible(find.byKey(const ValueKey('sections-retry')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('sections-retry')));
      await tester.pump();
      expect(featuresWatches, 2);

      featuresCtl.add(AdminDoc('features', const {'liveEnabled': false, 'liveUrl': ''}));
      await tester.pump();
      expect(find.descendant(of: summaryBefore, matching: find.textContaining('${Sections.all.length}/${Sections.all.length}')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('attention-error')), findsNothing);
      expect(find.byKey(const ValueKey('sections-retry')), findsNothing);
    });

    testWidgets('OverviewScreen partial collection stall marks attention error after 10s and cancels timers on dispose',
        (tester) async {
      final messagesCtl = StreamController<List<AdminDoc>>.broadcast();
      addTearDown(messagesCtl.close);
      final repo = SilentOverviewBackend(
        initialDocs: {
          'settings/features': {'liveEnabled': false, 'liveUrl': ''},
        },
        onWatchCollection: (name) => name == 'contact_messages' ? messagesCtl.stream : null,
      );

      await tester.pumpWidget(adminTestApp(
        OverviewScreen(repo: repo, role: AdminRoles.owner, onOpen: (_) {}),
        locale: const Locale('en'),
      ));
      await tester.pump();

      await tester.pump(const Duration(seconds: 10));
      expect(find.byKey(const ValueKey('attention-error')), findsOneWidget);
      expect(find.byKey(const ValueKey('attention-retry')), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(const ValueKey('sections-summary')), matching: find.text('—')),
        findsNothing,
      );

      // Dispose before retry timer fires leaves no leaked active timers.
      await tester.tap(find.byKey(const ValueKey('attention-retry')));
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 15));
    });
  });

  group('AdminSection & scrolled sidebar navigation hardening', () {
    test('AdminSection.parse resolves canonical IDs, legacy aliases, seasonPreset, and unknown fallback', () {
      for (final s in AdminSection.values) {
        expect(AdminSection.parse(s.id), s, reason: s.id);
      }
      expect(AdminSection.parse('entries'), AdminSection.categories);
      expect(AdminSection.parse('departedPriests'), AdminSection.priests);
      expect(AdminSection.parse('seasonPreset').sidebarSection, AdminSection.seasons);
      expect(AdminSection.parse('unknown-section'), AdminSection.overview);
      expect(AdminSection.parse(''), AdminSection.overview);
    });

    for (final locale in const [Locale('ar'), Locale('en')]) {
      testWidgets('scrolled desktop sidebar (${locale.languageCode}) navigates reliably and preserves scroll offset',
          (tester) async {
        tester.view.physicalSize = const Size(1280, 700);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final repo = TestAdminBackend();
        await tester.pumpWidget(ProviderScope(
          child: adminTestApp(
            AdminDashboard(
              repo: repo,
              uid: 'u-owner',
              email: 'owner@church.org',
              role: AdminRoles.owner,
              onSignOut: () {},
            ),
            locale: locale,
          ),
        ));
        await tester.pumpAndSettle();

        final sidebarScroll = find.byKey(const PageStorageKey<String>('admin-sidebar-scroll'));
        expect(sidebarScroll, findsOneWidget);
        final scrollable = tester.widget<Scrollable>(
          find.descendant(of: sidebarScroll, matching: find.byType(Scrollable)),
        );
        final controller = scrollable.controller!;
        expect(controller.offset, 0);

        // Scroll sidebar down to lower destinations.
        controller.jumpTo(450);
        await tester.pumpAndSettle();
        final savedOffset = controller.offset;
        expect(savedOffset, greaterThan(300));

        final checks = <(AdminSection, Type, String)>[
          (AdminSection.priests, CollectionListScreen, 'priests'),
          (AdminSection.saints, CollectionListScreen, 'saints'),
          (AdminSection.milestones, CollectionListScreen, 'milestones'),
          (AdminSection.church, ChurchInfoScreen, 'church'),
          (AdminSection.facilities, CollectionListScreen, 'facilities'),
          (AdminSection.activities, CollectionListScreen, 'activities'),
          (AdminSection.features, FeaturesScreen, 'features'),
          (AdminSection.appearance, AppearanceScreen, 'appearance'),
          (AdminSection.categories, CollectionListScreen, 'categories'),
        ];

        final dests = adminDestinations(AdminRoles.owner);
        for (final (section, screenType, label) in checks) {
          final tileFinder = find.byKey(ValueKey('nav-${section.id}'));
          await tester.ensureVisible(tileFinder);
          await tester.pump();
          await tester.tap(tileFinder);
          await tester.pumpAndSettle();

          final dest = dests.firstWhere((d) => d.section == section);
          final expectedTitle = locale.languageCode == 'ar' ? dest.labelAr : dest.labelEn;
          expect(
            find.descendant(of: find.byType(AppBar), matching: find.textContaining(expectedTitle)),
            findsOneWidget,
            reason: 'AppBar title for $label',
          );
          expect(tester.widget<ListTile>(tileFinder).selected, isTrue, reason: 'selected tile $label');
          expect(find.byType(screenType), findsOneWidget, reason: 'active screen $label');
          expect(controller.offset, greaterThan(200), reason: 'sidebar stayed scrolled for $label');
        }
      });
    }

    testWidgets('scrolled sidebar navigates cleanly while delete-undo SnackBar is visible and after dismissal',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {
        'priests': [
          AdminDoc('p1', {'nameAr': 'أبونا فلان', 'nameEn': 'Fr. Test', 'order': 1}),
        ],
      });
      await tester.pumpWidget(ProviderScope(
        child: adminTestApp(
          AdminDashboard(
            repo: repo,
            uid: 'u-owner',
            email: 'owner@church.org',
            role: AdminRoles.owner,
            onSignOut: () {},
          ),
          locale: const Locale('en'),
        ),
      ));
      await tester.pumpAndSettle();

      final sidebarScroll = find.byKey(const PageStorageKey<String>('admin-sidebar-scroll'));
      final controller = tester
          .widget<Scrollable>(find.descendant(of: sidebarScroll, matching: find.byType(Scrollable)))
          .controller!;
      controller.jumpTo(400);
      await tester.pumpAndSettle();

      // Open priests and delete an item to show the undo SnackBar.
      await tester.ensureVisible(find.byKey(const ValueKey('nav-priests')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('nav-priests')));
      await tester.pumpAndSettle();

      await confirmDeleteTap(tester, find.byIcon(Icons.delete_outline).first);
      await tester.pump();
      expect(find.byType(SnackBar), findsOneWidget);

      // Navigate while SnackBar is visible.
      for (final (section, screenType) in const [
        (AdminSection.church, ChurchInfoScreen),
        (AdminSection.appearance, AppearanceScreen),
      ]) {
        final tileFinder = find.byKey(ValueKey('nav-${section.id}'));
        await tester.ensureVisible(tileFinder);
        await tester.pump();
        await tester.tap(tileFinder);
        await tester.pumpAndSettle();

        expect(tester.widget<ListTile>(tileFinder).selected, isTrue);
        expect(find.byType(screenType), findsOneWidget);
        expect(controller.offset, greaterThan(200));
      }

      // Dismiss SnackBar and navigate again.
      ScaffoldMessenger.of(tester.element(find.byType(Scaffold).first)).hideCurrentSnackBar();
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);

      final catTile = find.byKey(const ValueKey('nav-categories'));
      await tester.ensureVisible(catTile);
      await tester.pump();
      await tester.tap(catTile);
      await tester.pumpAndSettle();
      expect(tester.widget<ListTile>(catTile).selected, isTrue);
      expect(find.byType(CollectionListScreen), findsOneWidget);
      expect(controller.offset, greaterThan(200));
    });

    testWidgets('dirty discard guard prevents overlapping dialogs and preserves current section on cancel',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend();
      await tester.pumpWidget(ProviderScope(
        child: adminTestApp(
          AdminDashboard(
            repo: repo,
            uid: 'u-owner',
            email: 'owner@church.org',
            role: AdminRoles.owner,
            initial: 'church',
            onSignOut: () {},
          ),
          locale: const Locale('en'),
        ),
      ));
      await tester.pumpAndSettle();

      // Mark form dirty via UnsavedGuardScope.
      final churchFinder = find.byType(ChurchInfoScreen);
      expect(churchFinder, findsOneWidget);
      final guard = UnsavedGuardScope.of(tester.element(churchFinder));
      guard.register('church');
      await tester.pump();

      // Tap another destination to trigger discard dialog.
      await tester.tap(find.byKey(const ValueKey('nav-overview')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      // Re-entering via another nav tap callback while dialog is open must not spawn a second dialog.
      tester.widget<ListTile>(find.byKey(const ValueKey('nav-liturgies'))).onTap!();
      await tester.pump();
      expect(find.byType(AlertDialog), findsOneWidget);

      // Cancelling keeps current section ('church') intact.
      await tester.tap(find.byKey(const ValueKey('discard-keep')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(ChurchInfoScreen), findsOneWidget);
      final navChurch = find.byKey(const ValueKey('nav-church'));
      await tester.scrollUntilVisible(
        navChurch,
        100,
        scrollable: find.descendant(
          of: find.byKey(const PageStorageKey<String>('admin-sidebar-scroll')),
          matching: find.byType(Scrollable),
        ),
      );
      expect(tester.widget<ListTile>(navChurch).selected, isTrue);
    });

    testWidgets('back navigation returns to previous admin screen before exiting /admin', (tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend();
      final router = GoRouter(
        initialLocation: '/admin?lang=en',
        routes: [
          GoRoute(path: '/', builder: (_, _) => const Scaffold(body: Text('Public Home'))),
          GoRoute(
            path: '/admin',
            builder: (_, _) => AdminDashboard(
              repo: repo,
              uid: 'u-owner',
              email: 'owner@church.org',
              role: AdminRoles.owner,
              onSignOut: () {},
            ),
          ),
        ],
      );

      await tester.pumpWidget(ProviderScope(
        child: MaterialApp.router(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          routerConfig: router,
        ),
      ));
      await tester.pumpAndSettle();

      // Overview -> Liturgies -> Meetings syncs URL with ?section= while preserving ?lang=en.
      await tester.tap(find.byKey(const ValueKey('nav-liturgies')));
      await tester.pumpAndSettle();
      expect(router.routerDelegate.currentConfiguration.uri.toString(), '/admin?lang=en&section=liturgies');
      expect(tester.widget<ListTile>(find.byKey(const ValueKey('nav-liturgies'))).selected, isTrue);

      await tester.tap(find.byKey(const ValueKey('nav-meetings')));
      await tester.pumpAndSettle();
      expect(router.routerDelegate.currentConfiguration.uri.toString(), '/admin?lang=en&section=meetings');
      expect(tester.widget<ListTile>(find.byKey(const ValueKey('nav-meetings'))).selected, isTrue);

      // PopScope / system back steps back to Liturgies instead of exiting /admin (clean: no dialog).
      final nav = tester.state<NavigatorState>(find.byType(Navigator).last);
      nav.maybePop();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(AdminDashboard), findsOneWidget);
      expect(tester.widget<ListTile>(find.byKey(const ValueKey('nav-liturgies'))).selected, isTrue);
      expect(router.routerDelegate.currentConfiguration.uri.toString(), '/admin?lang=en&section=liturgies');

      // Browser back (router URL change back to /admin?lang=en) returns to Overview without dialog when clean.
      router.go('/admin?lang=en');
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(AdminDashboard), findsOneWidget);
      expect(tester.widget<ListTile>(find.byKey(const ValueKey('nav-overview'))).selected, isTrue);
    });

    testWidgets('admin back navigation guards unsaved changes and restores URL when cancelled', (tester) async {
      tester.view.physicalSize = const Size(1280, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialDocs: {
        'settings/church': {'nameAr': 'كنيسة'},
      });
      final router = GoRouter(
        initialLocation: '/admin?lang=en',
        routes: [
          GoRoute(path: '/', builder: (_, _) => const Scaffold(body: Text('Public Home'))),
          GoRoute(
            path: '/admin',
            builder: (_, _) => AdminDashboard(
              repo: repo,
              uid: 'u-owner',
              email: 'owner@church.org',
              role: AdminRoles.owner,
              onSignOut: () {},
            ),
          ),
        ],
      );

      await tester.pumpWidget(ProviderScope(
        child: MaterialApp.router(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          routerConfig: router,
        ),
      ));
      await tester.pumpAndSettle();

      // Navigate Overview -> Liturgies -> Church Info and make Church Info dirty.
      await tester.tap(find.byKey(const ValueKey('nav-liturgies')));
      await tester.pumpAndSettle();
      final navChurch = find.byKey(const ValueKey('nav-church'));
      await tester.scrollUntilVisible(
        navChurch,
        100,
        scrollable: find.descendant(
          of: find.byKey(const PageStorageKey<String>('admin-sidebar-scroll')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(navChurch);
      await tester.pumpAndSettle();
      expect(router.routerDelegate.currentConfiguration.uri.toString(), '/admin?lang=en&section=church');

      final guard = UnsavedGuardScope.of(tester.element(find.byType(ChurchInfoScreen)));
      guard.register('church');
      await tester.pump();

      // Browser back while dirty prompts discard; cancelling keeps section, history, and restores URL.
      router.go('/admin?lang=en&section=liturgies');
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(ChurchInfoScreen), findsOneWidget);

      // Re-entrant router change while dialog is open must not spawn a second dialog.
      router.go('/admin?lang=en');
      await tester.pump();
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('discard-keep')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(ChurchInfoScreen), findsOneWidget);
      expect(router.routerDelegate.currentConfiguration.uri.toString(), '/admin?lang=en&section=church');

      // Browser back while dirty and confirming discard navigates to Liturgies and preserves history to Overview.
      router.go('/admin?lang=en&section=liturgies');
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('discard-confirm')));
      await tester.pumpAndSettle();
      expect(find.byType(ChurchInfoScreen), findsNothing);
      expect(tester.widget<ListTile>(find.byKey(const ValueKey('nav-liturgies'))).selected, isTrue);
      expect(router.routerDelegate.currentConfiguration.uri.toString(), '/admin?lang=en&section=liturgies');

      // PopScope back while dirty prompts discard; cancelling keeps section/history, confirming returns to Overview.
      final listGuard = UnsavedGuardScope.of(tester.element(find.byType(CollectionListScreen)));
      listGuard.register('liturgies');
      await tester.pump();
      final nav = tester.state<NavigatorState>(find.byType(Navigator).last);
      nav.maybePop();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('discard-keep')));
      await tester.pumpAndSettle();
      expect(tester.widget<ListTile>(find.byKey(const ValueKey('nav-liturgies'))).selected, isTrue);
      expect(router.routerDelegate.currentConfiguration.uri.toString(), '/admin?lang=en&section=liturgies');

      nav.maybePop();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('discard-confirm')));
      await tester.pumpAndSettle();
      expect(tester.widget<ListTile>(find.byKey(const ValueKey('nav-overview'))).selected, isTrue);
      expect(router.routerDelegate.currentConfiguration.uri.toString(), '/admin?lang=en');
    });

    testWidgets('deep-linked /admin?section=<id> steps back to Overview on system Back instead of exiting /admin',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend();
      final router = GoRouter(
        initialLocation: '/admin?lang=en&section=liturgies',
        routes: [
          GoRoute(path: '/', builder: (_, _) => const Scaffold(body: Text('Public Home'))),
          GoRoute(
            path: '/admin',
            builder: (_, _) => AdminDashboard(
              repo: repo,
              uid: 'u-owner',
              email: 'owner@church.org',
              role: AdminRoles.owner,
              onSignOut: () {},
            ),
          ),
        ],
      );

      await tester.pumpWidget(ProviderScope(
        child: MaterialApp.router(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          routerConfig: router,
        ),
      ));
      await tester.pumpAndSettle();

      expect(tester.widget<ListTile>(find.byKey(const ValueKey('nav-liturgies'))).selected, isTrue);
      expect(router.routerDelegate.currentConfiguration.uri.toString(), '/admin?lang=en&section=liturgies');
      final popScopeFinder = find
          .descendant(of: find.byType(AdminDashboard), matching: find.byWidgetPredicate((w) => w is PopScope))
          .first;
      // Even when clean with empty history, PopScope must block exiting /admin from a non-Overview deep link.
      expect(tester.widget<PopScope>(popScopeFinder).canPop, isFalse);

      // Dirty deep-linked section: system Back prompts discard; cancelling stays on section and URL.
      final guard = UnsavedGuardScope.of(tester.element(find.byType(CollectionListScreen)));
      guard.register('liturgies');
      await tester.pump();
      final nav = tester.state<NavigatorState>(find.byType(Navigator).last);
      nav.maybePop();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('discard-keep')));
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboard), findsOneWidget);
      expect(tester.widget<ListTile>(find.byKey(const ValueKey('nav-liturgies'))).selected, isTrue);
      expect(router.routerDelegate.currentConfiguration.uri.toString(), '/admin?lang=en&section=liturgies');

      // Dirty deep-linked section: confirming discard steps back to Overview and syncs URL.
      nav.maybePop();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('discard-confirm')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(AdminDashboard), findsOneWidget);
      expect(tester.widget<ListTile>(find.byKey(const ValueKey('nav-overview'))).selected, isTrue);
      expect(router.routerDelegate.currentConfiguration.uri.toString(), '/admin?lang=en');

      // Fresh clean deep-linked section: system Back steps back to Overview without dialog and syncs URL.
      final cleanRouter = GoRouter(
        initialLocation: '/admin?lang=en&section=liturgies',
        routes: [
          GoRoute(path: '/', builder: (_, _) => const Scaffold(body: Text('Public Home'))),
          GoRoute(
            path: '/admin',
            builder: (_, _) => AdminDashboard(
              key: const ValueKey('deep-link-clean'),
              repo: repo,
              uid: 'u-owner',
              email: 'owner@church.org',
              role: AdminRoles.owner,
              onSignOut: () {},
            ),
          ),
        ],
      );
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp.router(
          key: const ValueKey('deep-link-clean-app'),
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          routerConfig: cleanRouter,
        ),
      ));
      await tester.pumpAndSettle();

      expect(tester.widget<ListTile>(find.byKey(const ValueKey('nav-liturgies'))).selected, isTrue);
      expect(tester.widget<PopScope>(popScopeFinder).canPop, isFalse);
      final cleanNav = tester.state<NavigatorState>(find.byType(Navigator).last);
      cleanNav.maybePop();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(AdminDashboard), findsOneWidget);
      expect(tester.widget<ListTile>(find.byKey(const ValueKey('nav-overview'))).selected, isTrue);
      expect(cleanRouter.routerDelegate.currentConfiguration.uri.toString(), '/admin?lang=en');
      // Now on clean Overview with empty history, PopScope allows popping /admin.
      expect(tester.widget<PopScope>(popScopeFinder).canPop, isTrue);
    });
  });
}
