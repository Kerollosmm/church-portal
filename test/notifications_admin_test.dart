// TDD tests for PR B: neutral loading state in _statusCard (no stopped flash)
// and visible, PII/token-scrubbed E1 composer error banner on validation/save failures.
import 'dart:async';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/error_privacy.dart';
import 'package:church_portal/ui/admin/admin_env_guard.dart';
import 'package:church_portal/ui/admin/notifications_admin.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _PendingNotifRepo extends Fake implements AdminBackend {
  final StreamController<AdminDoc?> featuresCtrl =
      StreamController<AdminDoc?>.broadcast();
  final StreamController<AdminDoc?> notifCtrl =
      StreamController<AdminDoc?>.broadcast();

  Object? nextSaveError;
  int saveCalls = 0;

  @override
  String get actor => 'test-admin@example.org';

  @override
  Stream<List<AdminDoc>> watch(String collection) => Stream.value(const []);

  @override
  Stream<AdminDoc?> watchDoc(String path) => switch (path) {
        'settings/features' => featuresCtrl.stream,
        'settings/notifications' => notifCtrl.stream,
        _ => const Stream.empty(),
      };

  @override
  Future<void> saveDocsFresh(
    List<String> paths,
    Map<String, Map<String, dynamic>> Function(
      Map<String, Map<String, dynamic>?> current,
    ) build,
  ) async {
    saveCalls++;
    if (nextSaveError != null) throw nextSaveError!;
  }

  void dispose() {
    featuresCtrl.close();
    notifCtrl.close();
  }
}

Widget _wrap(Widget child, {Locale locale = const Locale('ar')}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: Scaffold(body: child),
    );

void _emitReadyDocs(_PendingNotifRepo repo) {
  repo.featuresCtrl.add(const AdminDoc('features', {
    'push': true,
    'pushVapidKey': '',
    'pushTypes': ['announcements'],
    'reminderLeads': [0, 15, 60],
    'reminderDefaultLead': 60,
    'reminderSources': 'lit,mtg,day',
    'notifyTypes': <String>[],
    'englishEnabled': true,
  }));
  repo.notifCtrl.add(AdminDoc('notifications', {
    'health': {
      'lastRunAt': DateTime.now().toUtc().toIso8601String(),
      'status': 'ok',
    },
    'schedule': const <String>[],
  }));
}

Future<void> _testPendingStreamShowsNeutralLoading(WidgetTester tester) async {
  final repo = _PendingNotifRepo();
  addTearDown(repo.dispose);

  await tester.pumpWidget(_wrap(NotificationsAdminSection(repo: repo)));
  await tester.pump();

  // While _notificationsStream has not emitted any snapshot yet, never flash
  // stopped or never-run copy; render neutral loading state instead.
  expect(find.byKey(const ValueKey('sender-health-loading')), findsOneWidget);
  expect(find.text('خدمة الإرسال متوقفة'), findsNothing);
  expect(find.text('خدمة الإرسال لم تعمل بعد'), findsNothing);

  _emitReadyDocs(repo);
  await tester.pumpAndSettle();

  expect(find.byKey(const ValueKey('sender-health-loading')), findsNothing);
  expect(find.byKey(const ValueKey('sender-health')), findsOneWidget);
  expect(find.text('خدمة الإرسال تعمل'), findsOneWidget);
}

Future<void> _testComposerValidationErrors(WidgetTester tester) async {
  final repo = _PendingNotifRepo();
  addTearDown(repo.dispose);

  await tester.pumpWidget(_wrap(NotificationsAdminSection(repo: repo)));
  await tester.pump();
  _emitReadyDocs(repo);
  await tester.pumpAndSettle();

  await tester.ensureVisible(find.byKey(const ValueKey('addScheduledPush')));
  await tester.tap(find.byKey(const ValueKey('addScheduledPush')));
  await tester.pumpAndSettle();

  await tester.ensureVisible(find.byKey(const ValueKey('save-push')));
  await tester.tap(find.byKey(const ValueKey('save-push')));
  await tester.pumpAndSettle();

  expect(repo.saveCalls, 0);
  expect(find.text('اكتب عنوان الإشعار بالعربي.'), findsOneWidget);
  expect(find.text('اكتب نص الإشعار بالعربي.'), findsOneWidget);
}

Future<void> _testComposerSaveFailureScrubsTokensAndShowsBanner(WidgetTester tester) async {
  final repo = _PendingNotifRepo();
  addTearDown(repo.dispose);

  const fakeFcm = 'dGhpcyBpcyBhIGZha2U:APA91bFakeSecretTokenValue1234567890';
  const fakeEmail = 'secret-admin@church.org';
  const fakeBody = 'نص سري لا يجب ظهوره في تقرير الخطأ';

  final captured = <Object>[];
  final prevSink = ErrorReporting.debugSink;
  ErrorReporting.debugSink = (err, _, _) => captured.add(err);
  addTearDown(() => ErrorReporting.debugSink = prevSink);

  repo.nextSaveError = Exception(
    'FCM enqueue failed for $fakeFcm user=$fakeEmail text="$fakeBody"',
  );

  await tester.pumpWidget(_wrap(NotificationsAdminSection(repo: repo)));
  await tester.pump();
  _emitReadyDocs(repo);
  await tester.pumpAndSettle();

  await tester.ensureVisible(find.byKey(const ValueKey('addScheduledPush')));
  await tester.tap(find.byKey(const ValueKey('addScheduledPush')));
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(const ValueKey('draft-titleAr')), 'إعلان تجريبي');
  await tester.enterText(find.byKey(const ValueKey('draft-bodyAr')), fakeBody);
  await tester.pumpAndSettle();

  await tester.ensureVisible(find.byKey(const ValueKey('when-soon')));
  await tester.tap(find.byKey(const ValueKey('when-soon')));
  await tester.pumpAndSettle();

  // Select 'web' target so confirmation dialog uses nm_sendNowBtn directly.
  await tester.ensureVisible(find.byKey(const ValueKey('target-web')));
  await tester.tap(find.byKey(const ValueKey('target-web')));
  await tester.pumpAndSettle();

  await tester.ensureVisible(find.byKey(const ValueKey('save-push')));
  await tester.tap(find.byKey(const ValueKey('save-push')));
  await tester.pumpAndSettle();

  await tester.tap(find.text('إرسال الآن'));
  await tester.pumpAndSettle();

  // Visible Arabic composer error banner is shown, with raw token/PII scrubbed.
  final banner = find.byKey(const ValueKey('draft-error'));
  expect(banner, findsOneWidget);
  final bannerText = tester.widget<Text>(find.descendant(of: banner, matching: find.byType(Text))).data ?? '';
  expect(bannerText, contains('تعذّر الحفظ'));
  expect(bannerText, isNot(contains(fakeFcm)));
  expect(bannerText, isNot(contains(fakeEmail)));
  expect(bannerText, isNot(contains(fakeBody)));

  // ErrorReporting received scrubbed report with zero token/email/form text.
  expect(captured, hasLength(1));
  final reported = captured.single.toString();
  expect(reported, isNot(contains(fakeFcm)));
  expect(reported, isNot(contains(fakeEmail)));
  expect(reported, isNot(contains(fakeBody)));
}

void _testScrubTextIsIdempotent() {
  const raw = 'FCM failed token=secret_123 "token":"q_secret" token="qq_val" '
      'uid=u999 Bearer abc.def.ghi mariam@abcdefghijklmnopqrstuvwxyzabcd.org '
      'dGhpcyBpcyBhIGZha2U:APA91bFakeSecretTokenValue1234567890';
  final once = scrubText(raw);
  final twice = scrubText(once);
  expect(twice, once);
  expect(once, contains('token=[token]'));
  expect(once, isNot(contains('token=[token]]')));
  expect(once, isNot(contains('q_secret')));
  expect(once, isNot(contains('qq_val')));
  expect(once, isNot(contains('mariam@')));
  expect(once, contains('[email]'));

  final redacted = redact('echo: اجتماع للخدام لمناقشة طلب خاص', ['اجتماع', 'اجتماع للخدام لمناقشة طلب خاص']);
  expect(redacted, 'echo: [redacted]');
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  setUp(() => AdminEnvGuard.debugOverride = true);
  tearDown(() => AdminEnvGuard.debugOverride = null);

  test('scrubText is idempotent for labeled and bearer tokens', _testScrubTextIsIdempotent);
  testWidgets('pending stream shows neutral loading instead of stopped flash', _testPendingStreamShowsNeutralLoading);
  testWidgets('composer validation failure shows visible Arabic inline errors', _testComposerValidationErrors);
  testWidgets('composer save failure shows visible banner and scrubs tokens and PII', _testComposerSaveFailureScrubsTokensAndShowsBanner);
}
