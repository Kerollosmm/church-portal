import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_env_guard.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/advanced_owner_screen.dart';
import 'package:church_portal/ui/admin/notifications_admin.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _RecordingAdminRepo extends AdminBackend {
  final Map<String, Map<String, dynamic>> docs;
  final List<({String path, Map<String, dynamic> data})> savedDocs = [];

  _RecordingAdminRepo([Map<String, Map<String, dynamic>>? initial]) : docs = initial ?? {};

  @override
  String get actor => 'owner@test';

  @override
  Stream<List<AdminDoc>> watch(String collection) => Stream.value(const []);

  @override
  Stream<AdminDoc?> watchDoc(String path) => Stream.value(
        docs.containsKey(path) ? AdminDoc(path.split('/').last, docs[path]!) : null,
      );

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async => id ?? 'new';

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {
    savedDocs.add((path: path, data: Map<String, dynamic>.from(data)));
    docs[path] = {...?docs[path], ...data};
  }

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

Widget _wrap(Widget child, {Locale locale = const Locale('ar'), double textScale = 1.0}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: Scaffold(body: child),
      ),
    );

void main() {
  setUpAll(CairoTime.ensureInitialized);
  tearDown(() => AdminEnvGuard.debugOverride = null);

  group('isProdAdminEnvironment', () {
    test('allows only exact HTTPS production web hosts in release+production', () {
      expect(
        isProdAdminEnvironment(
          isWeb: true,
          isRelease: true,
          sentryEnv: 'production',
          baseUri: Uri.parse('https://maximos-domadios-church.web.app/admin'),
        ),
        isTrue,
      );
      expect(
        isProdAdminEnvironment(
          isWeb: true,
          isRelease: true,
          sentryEnv: 'production',
          baseUri: Uri.parse('https://maximos-domadios-church.pages.dev/admin'),
        ),
        isTrue,
      );
      expect(
        isProdAdminEnvironment(
          isWeb: true,
          isRelease: true,
          sentryEnv: 'production',
          baseUri: Uri.parse('https://MAXIMOS-DOMADIOS-CHURCH.WEB.APP/admin'),
        ),
        isTrue,
      );
    });

    test('blocks firebaseapp.com, preview subdomains, localhost, http, debug, and non-prod sentryEnv', () {
      final blockedUris = [
        'https://maximos-domadios-church.firebaseapp.com/admin',
        'https://asafra-church-portal.web.app/admin',
        'https://pr-123.maximos-domadios-church.pages.dev/admin',
        'http://maximos-domadios-church.web.app/admin',
        'http://localhost:8080/admin',
        'http://127.0.0.1:8080/admin',
      ];
      for (final raw in blockedUris) {
        expect(
          isProdAdminEnvironment(
            isWeb: true,
            isRelease: true,
            sentryEnv: 'production',
            baseUri: Uri.parse(raw),
          ),
          isFalse,
          reason: 'Expected blocked: $raw',
        );
      }
      expect(
        isProdAdminEnvironment(
          isWeb: true,
          isRelease: false,
          sentryEnv: 'production',
          baseUri: Uri.parse('https://maximos-domadios-church.web.app/admin'),
        ),
        isFalse,
      );
      expect(
        isProdAdminEnvironment(
          isWeb: true,
          isRelease: true,
          sentryEnv: 'preview',
          baseUri: Uri.parse('https://maximos-domadios-church.web.app/admin'),
        ),
        isFalse,
      );
    });

    test('allows release Android only with an explicit SENTRY_ENVIRONMENT=production define', () {
      expect(isProdAdminEnvironment(isWeb: false, isRelease: true, sentryEnv: 'production'), isTrue);
      expect(isProdAdminEnvironment(isWeb: false, isRelease: true, sentryEnv: ''), isFalse);
      expect(isProdAdminEnvironment(isWeb: false, isRelease: true), isFalse);
      expect(isProdAdminEnvironment(isWeb: false, isRelease: true, sentryEnv: 'staging'), isFalse);
      expect(isProdAdminEnvironment(isWeb: false, isRelease: false, sentryEnv: 'production'), isFalse);
    });
  });

  group('isBlockedNonProdWrite', () {
    test('blocks settings/notifications and all 7 push keys outside production while allowing UI keys', () {
      expect(isBlockedNonProdWrite('settings/notifications', const ['schedule'], isProd: false), isTrue);
      expect(isBlockedNonProdWrite('settings/notifications', const ['schedule'], isProd: true), isFalse);

      for (final key in kNotificationFeatureKeys) {
        expect(isBlockedNonProdWrite('settings/features', [key], isProd: false), isTrue, reason: key);
        expect(isBlockedNonProdWrite('settings/features', [key, 'bannerAr'], isProd: false), isTrue, reason: key);
        expect(isBlockedNonProdWrite('settings/features', [key], isProd: true), isFalse, reason: key);
      }
      expect(isBlockedNonProdWrite('settings/features', const ['bannerAr', 'theme'], isProd: false), isFalse);
      expect(isBlockedNonProdWrite('settings/church', const ['nameAr'], isProd: false), isFalse);
    });
  });

  group('NonProdAdminBanner responsive & liveRegion', () {
    testWidgets('renders cleanly at 320, 400, and 1400 px in RTL and LTR at 200% scale', (tester) async {
      registerAdminStrings();
      for (final (locale, width) in [
        (const Locale('ar'), 320.0),
        (const Locale('en'), 320.0),
        (const Locale('ar'), 400.0),
        (const Locale('en'), 400.0),
        (const Locale('ar'), 1400.0),
        (const Locale('en'), 1400.0),
      ]) {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(_wrap(
          const SingleChildScrollView(
            child: Column(
              children: [
                NonProdAdminBanner(isProdOverride: false),
                NonProdAdminBanner(scopedToNotifications: true, isProdOverride: false),
              ],
            ),
          ),
          locale: locale,
          textScale: 2.0,
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'overflow at $width $locale');
        expect(find.textContaining('asafra-church-portal'), findsOneWidget);
        expect(find.byWidgetPredicate((w) => w is Semantics && w.properties.liveRegion == true), findsWidgets);
      }
    });

    testWidgets('hides completely in production', (tester) async {
      await tester.pumpWidget(_wrap(const NonProdAdminBanner(isProdOverride: true)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('non-prod-admin-banner')), findsNothing);
    });
  });

  group('Non-prod write guards in UI', () {
    testWidgets('AdvancedOwnerScreen blocks saving pushVapidKey outside production', (tester) async {
      AdminEnvGuard.debugOverride = false;
      tester.view.physicalSize = const Size(900, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = _RecordingAdminRepo({
        'settings/features': {'pushVapidKey': ''},
      });
      await tester.pumpWidget(_wrap(AdvancedOwnerScreen(
        repo: repo,
        appCheckActive: true,
        onSendTestError: () async => true,
      )));
      await tester.pumpAndSettle();

      final saveBtn = tester.widget<FilledButton>(find.byKey(const ValueKey('adv-save-vapid')));
      expect(saveBtn.onPressed, isNull);
      expect(repo.savedDocs, isEmpty);
    });

    testWidgets('NotificationsAdminSection shows scoped banner and blocks save/delete/clear outside production',
        (tester) async {
      AdminEnvGuard.debugOverride = false;
      tester.view.physicalSize = const Size(1000, 3200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.now().toUtc();
      final repo = _RecordingAdminRepo({
        'settings/features': {
          'push': true,
          'pushVapidKey': '',
          'pushTypes': ['announcements'],
          'reminderLeads': [0, 15],
          'reminderDefaultLead': 15,
          'reminderSources': 'lit',
        },
        'settings/notifications': {
          'schedule': [
            'r1\u001f${now.add(const Duration(days: 1)).toIso8601String()}\u001fall\u001fتست\u001fTest\u001fنص\u001fBody\u001f/\u001f',
          ],
          'sentLog': ['r0\u001f${now.subtract(const Duration(hours: 2)).toIso8601String()}\u001fsent\u001fتست\u001fcron'],
          'health': {'lastRunAt': now.toIso8601String()},
        },
      });

      await tester.pumpWidget(_wrap(NotificationsAdminSection(repo: repo, role: 'owner')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('non-prod-notifications-banner')), findsOneWidget);
      final delBtn = tester.widget<Widget>(find.byKey(const ValueKey('delete-r1')));
      expect(delBtn is IconButton ? delBtn.onPressed : (delBtn as ButtonStyleButton).onPressed, isNull);
      expect(repo.savedDocs, isEmpty);

      // Flipping a setting makes the bar dirty: Save stays blocked, Discard stays usable.
      await tester.tap(find.byKey(const ValueKey('push-master-switch')));
      await tester.pumpAndSettle();
      final saveBtn = tester.widget<FilledButton>(find.byKey(const ValueKey('save-settings')));
      final discardBtn = tester.widget<TextButton>(find.byKey(const ValueKey('discard-settings')));
      expect(saveBtn.onPressed, isNull);
      expect(discardBtn.onPressed, isNotNull);

      await tester.tap(find.byKey(const ValueKey('discard-settings')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('discard-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);
      expect(repo.savedDocs, isEmpty);
    });
  });
}
