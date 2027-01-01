// Admin notification manager (ADR-059) — widget tests, incl. the PR #55 UX
// review: friendly labels (no raw keys), delete confirmation, inline
// validation, rows the rules and the sender accept, and the settings save.
import 'dart:async';
import 'dart:io';

import 'package:church_portal/core/push_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/core/web_push_bridge.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/push.dart';
import 'package:church_portal/ui/admin/admin_draft_store.dart';
import 'package:church_portal/ui/admin/admin_env_guard.dart';
import 'package:church_portal/ui/admin/notifications_admin.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// In-memory backend with Firestore-like top-level merge on save.
class _FakeAdminRepo extends AdminBackend {
  final Map<String, Map<String, dynamic>> docs = {};
  final saves = <String, List<Map<String, dynamic>>>{};
  final _controllers = <String, StreamController<AdminDoc?>>{};
  Completer<void>? saveGate;

  _FakeAdminRepo([Map<String, Map<String, dynamic>>? initial]) {
    if (initial != null) docs.addAll(initial);
  }

  @override
  String get actor => 'test-admin@example.org';

  @override
  Stream<List<AdminDoc>> watch(String collection) => Stream.value(const []);

  @override
  Stream<AdminDoc?> watchDoc(String path) {
    final c = _controllers.putIfAbsent(path, () => StreamController<AdminDoc?>.broadcast());
    scheduleMicrotask(() {
      if (!c.isClosed) c.add(docs.containsKey(path) ? AdminDoc(path.split('/').last, docs[path]!) : null);
    });
    return c.stream;
  }

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async => id ?? 'new';

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {
    final gate = saveGate;
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
    saves.putIfAbsent(path, () => []).add(data);
    docs[path] = {...?docs[path], ...data};
    _controllers[path]?.add(AdminDoc(path.split('/').last, docs[path]!));
  }

  void emitDoc(String path, Map<String, dynamic>? data) {
    if (data == null) {
      docs.remove(path);
      _controllers[path]?.add(null);
      return;
    }
    docs[path] = data;
    _controllers[path]?.add(AdminDoc(path.split('/').last, data));
  }

  Map<String, dynamic>? lastSave(String path) => saves[path]?.last;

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

  void dispose() {
    for (final c in _controllers.values) {
      c.close();
    }
  }
}

class _FakePushEnv extends PushEnv implements WebPushBridge {
  int shown = 0;
  int refreshCalls = 0;
  final bool supported;
  String currentPermission;
  final String? nextPermission;
  final bool showResult;

  _FakePushEnv({
    this.supported = true,
    this.currentPermission = 'granted',
    this.nextPermission,
    this.showResult = true,
  });

  @override
  bool get isSupported => supported;
  @override
  String get permission => currentPermission;
  @override
  Future<String> refreshPermission() async {
    refreshCalls++;
    if (nextPermission != null) currentPermission = nextPermission!;
    return currentPermission;
  }
  @override
  Future<String> requestPermission() async => currentPermission;
  @override
  Future<bool> showLocalNotification(WebPushNotificationPayload payload) async {
    shown++;
    return showResult;
  }
  @override
  Future<String?> enableAndGetToken(WebPushTokenRequest request) async => 'test_token';
  @override
  Future<String?> getWebToken(WebPushTokenRequest request) async => 'test_token';
  @override
  Future<bool> showSwTestNotification([
    WebPushTestNotificationPayload payload = (title: null, body: null, link: null),
  ]) async =>
      true;
  @override
  Future<List<WebInboxItem>> readInbox() async => const [];
  @override
  Future<bool> clearInbox() async => true;
  @override
  Future<bool> syncQuietHours(PushPrefs prefs) async => true;
  @override
  Stream<String> get deepLinks => const Stream.empty();
  @override
  Stream<WebInboxItem> get inboxEvents => const Stream.empty();
}

Widget _app(Widget child, {Locale locale = const Locale('ar'), double textScale = 1.0}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: Scaffold(body: child),
      ),
    );

String _iso(DateTime d) => scheduleIso(d);
const _s = '\u001f';

/// `validNotifyRow`'s regex, read from firestore.rules (so this test breaks if
/// the rule and the client drift apart).
RegExp _rulesRowRegex() {
  final rules = File('firestore.rules').readAsStringSync();
  final fn = rules.substring(rules.indexOf('function validNotifyRow('));
  final m = RegExp(r"s\.matches\('(.+?)'\);").firstMatch(fn)!;
  final pattern = m.group(1)!.replaceAll(r'\\', r'\').replaceAll(r'\x1f', '\u001f');
  return RegExp(pattern);
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  late _FakeAdminRepo repo;
  final now = DateTime.now().toUtc();

  Map<String, Map<String, dynamic>> seed({
    Map<String, dynamic>? health,
    List<String>? notifyTypes,
    bool englishEnabled = true,
    List<String>? schedule,
  }) =>
      {
        'settings/features': {
          'push': true,
          'pushVapidKey': '',
          'pushTypes': ['announcements', 'verse_daily', 'reminders'],
          'reminderLeads': [0, 15, 60],
          'reminderDefaultLead': 60,
          'reminderSources': 'lit,mtg,day',
          'notifyTypes': notifyTypes ?? <String>[],
          'englishEnabled': englishEnabled,
        },
        'settings/notifications': {
          'schedule': schedule ??
              [
                ['row1', _iso(now.subtract(const Duration(hours: 3))), 'all', 'عظة الأحد', 'Sunday Sermon', 'تفاصيل العظة', 'Sermon details', '/', 'lit-123'].join(_s),
                ['row2', _iso(now.add(const Duration(days: 2))), 'all', 'نهضة العذراء', '', 'تبدأ ٧ مساءً', '', '/mass-schedule', ''].join(_s),
              ],
          'status': {
            'row1': {'state': 'error', 'appState': 'error', 'webState': 'error'},
          },
          'sentLog': [
            ['row1', _iso(now.subtract(const Duration(hours: 3))), 'error', 'عظة الأحد', 'cron'].join(_s),
          ],
          'health': health ?? {'lastRunAt': _iso(now.subtract(const Duration(minutes: 10)))},
        },
      };

  setUp(() {
    AdminEnvGuard.debugOverride = true;
    repo = _FakeAdminRepo(seed());
  });
  tearDown(() {
    AdminEnvGuard.debugOverride = null;
    repo.dispose();
  });

  Future<void> pump(WidgetTester tester, {Size size = const Size(1000, 4000), String role = 'owner', _FakePushEnv? env, double textScale = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(
      env == null
          ? AppAndNotificationsScreen(repo: repo, role: role)
          : NotificationsAdminSection(repo: repo, role: role, pushEnv: env, webPushBridge: env),
      textScale: textScale,
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final f = find.byKey(ValueKey(key));
    // The save bar is not in the list; ensureVisible would scroll the
    // surrounding TabBarView instead.
    if (!key.endsWith('-settings')) await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  testWidgets('no layout errors at 320 px (200% text), 390 px and 1280 px', (tester) async {
    for (final (size, scale) in [(const Size(320, 3000), 2.0), (const Size(390, 3000), 1.0), (const Size(1280, 2400), 1.0)]) {
      await pump(tester, size: size, textScale: scale);
      expect(find.byType(NotificationsAdminSection), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'no overflow at ${size.width}px');
    }
  });

  testWidgets('every label is plain text: no raw l10n keys, stored codes or W:/A: markers', (tester) async {
    await pump(tester);
    final raw = RegExp(r'^(nm_|err_)|^[a-z]+[A-Z][A-Za-z]+$|^[WA]:|^(ALL|APP|WEB)$|^(lit|mtg|day)$');
    final texts = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? '').where((s) => s.isNotEmpty);
    final bad = texts.where(raw.hasMatch).toList();
    expect(bad, isEmpty);
    expect(find.byKey(const Key('screen-title')), findsOneWidget);
    expect(find.byKey(const Key('screen-help')), findsOneWidget);
    expect(find.text('الإعلانات والإشعارات'), findsOneWidget);
    expect(find.byKey(const ValueKey('nm-advanced')), findsNothing);
    expect(find.text('تشغيل الإشعارات'), findsOneWidget);
    expect(find.text('خدمة الإرسال تعمل'), findsOneWidget);
    // Friendly status names and the explanation of what to do.
    expect(find.text('فشل'), findsWidgets);
    expect(find.text('مجدول'), findsOneWidget);
    expect(find.textContaining('أعد الإرسال'), findsWidgets);
    expect(find.text('الجميع'), findsWidgets);
  });

  testWidgets('sender status: never run / stopped are explained, not shown as an error code', (tester) async {
    repo = _FakeAdminRepo(seed(health: {}));
    await pump(tester);
    expect(find.text('خدمة الإرسال لم تعمل بعد'), findsOneWidget);
    repo = _FakeAdminRepo(seed(health: {'lastRunAt': _iso(now.subtract(const Duration(hours: 5)))}));
    await pump(tester);
    expect(find.text('خدمة الإرسال متوقفة'), findsOneWidget);
  });

  testWidgets('delete asks for confirmation; cancel keeps the row, confirm removes only it', (tester) async {
    await pump(tester);
    await tapKey(tester, 'delete-row2');
    expect(find.text('حذف هذا الإعلان؟'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
    await tester.pumpAndSettle();
    expect(repo.lastSave('settings/notifications'), isNull);

    await tapKey(tester, 'delete-row2');
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    final saved = repo.lastSave('settings/notifications')!['schedule'] as List;
    expect(saved, hasLength(1));
    expect((saved.single as String).split(_s).first, 'row1');
    expect(find.text('تم الحذف.'), findsOneWidget);
  });

  testWidgets('new announcement: inline validation for missing Arabic title and body', (tester) async {
    await pump(tester);
    await tapKey(tester, 'addScheduledPush');
    await tapKey(tester, 'save-push');
    expect(find.text('اكتب عنوان الإشعار بالعربي.'), findsOneWidget);
    expect(repo.lastSave('settings/notifications'), isNull);

    await tester.enterText(find.byKey(const ValueKey('draft-titleAr')), 'قداس عيد الملاك');
    await tapKey(tester, 'save-push');
    expect(find.text('اكتب نص الإشعار بالعربي.'), findsOneWidget, reason: 'rules and sender both require the Arabic body');
    expect(repo.lastSave('settings/notifications'), isNull);
  });

  testWidgets('new announcement saved as a row the rules regex and the sender accept', (tester) async {
    await pump(tester);
    await tapKey(tester, 'addScheduledPush');
    // Default is a set time (tomorrow 9 AM Cairo), shown in words.
    expect(find.byKey(const ValueKey('when-summary')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('draft-titleAr')), 'قداس عيد الملاك');
    await tester.enterText(find.byKey(const ValueKey('draft-bodyAr')), 'القداس غدًا الساعة ٦ صباحًا');
    await tapKey(tester, 'target-app');
    // Preview mirrors the text.
    expect(find.descendant(of: find.byKey(const ValueKey('push-preview')), matching: find.text('قداس عيد الملاك')), findsOneWidget);
    await tapKey(tester, 'save-push');

    final rows = (repo.lastSave('settings/notifications')!['schedule'] as List).cast<String>();
    expect(rows, hasLength(3));
    final added = rows.last;
    expect(_rulesRowRegex().hasMatch(added), isTrue, reason: added);
    expect(added.split(_s)[1], matches(RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$')), reason: 'no milliseconds');
    final parsed = ScheduledNotification.fromRow(added)!;
    expect(parsed.targets, 'app');
    final c = CairoTime.fromInstant(parsed.atUtc);
    expect((c.hour, c.minute), (9, 0), reason: 'default send time is 9:00 Cairo');
    expect(find.byKey(const ValueKey('push-editor')), findsNothing);
  });

  testWidgets('the old millisecond timestamp is what the rules rejected', (tester) async {
    final re = _rulesRowRegex();
    final base = ['r1', 'T', 'all', 'عنوان', '', 'نص', '', '/', ''];
    String row(String t) => (List.of(base)..[1] = t).join(_s);
    expect(re.hasMatch(row('2026-11-10T10:00:00Z')), isTrue);
    expect(re.hasMatch(row(DateTime.utc(2026, 11, 10, 10).toIso8601String())), isFalse);
    expect(re.hasMatch(ScheduledNotification(id: 'r1', atUtc: DateTime.utc(2026, 11, 10, 10, 0, 0, 123), titleAr: 'ع', bodyAr: 'ن').toRow()), isTrue);
  });

  testWidgets('a scheduled row can be edited; a failed row offers «أعد الإرسال» instead', (tester) async {
    await pump(tester);
    expect(find.byKey(const ValueKey('edit-row2')), findsOneWidget);
    expect(find.byKey(const ValueKey('edit-row1')), findsNothing);
    expect(find.byKey(const ValueKey('retry-row1')), findsOneWidget);

    await tapKey(tester, 'edit-row2');
    expect(find.text('تعديل الإعلان'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('draft-titleAr')), 'نهضة العذراء — معدّلة');
    await tapKey(tester, 'save-push');
    await tapKey(tester, 'confirm-ok');
    final rows = (repo.lastSave('settings/notifications')!['schedule'] as List).cast<String>();
    expect(rows, hasLength(2), reason: 'edited in place, not added');
    expect(rows.firstWhere((r) => r.startsWith('row2')).split(_s)[3], 'نهضة العذراء — معدّلة');

    await tapKey(tester, 'retry-row1');
    expect(find.text('إعلان جديد'), findsWidgets);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('draft-titleAr'))).controller!.text, 'عظة الأحد');
  });

  testWidgets('settings: friendly switches save pushTypes, sources and leads; unknown placeholder blocks save', (tester) async {
    await pump(tester);
    expect(find.byKey(const ValueKey('save-settings')), findsNothing, reason: 'loading stored settings never marks the form dirty');

    await tapKey(tester, 'offer-katameros_daily');
    await tapKey(tester, 'src-day');
    await tapKey(tester, 'lead-1440');
    await tapKey(tester, 'lead-30');
    expect(find.text('يمكن اختيار 4 مدد على الأكثر. ألغِ واحدة أولًا.'), findsOneWidget);
    await tapKey(tester, 'save-settings');

    final saved = repo.lastSave('settings/features')!;
    expect(saved.containsKey('pushVapidKey'), isFalse, reason: 'showTechnical=false omits owner-only pushVapidKey');
    expect(saved['pushTypes'], ['announcements', 'verse_daily', 'katameros_daily', 'reminders']);
    expect(saved['reminderSources'], 'lit,mtg');
    expect(saved['reminderLeads'], [0, 15, 60, 1440]);
    expect(saved.containsKey('notifyTypes'), isFalse, reason: 'unchanged push keys are not rewritten');
    expect(saved.containsKey('push'), isFalse);
    expect(repo.docs['settings/features']!['notifyTypes'], isEmpty, reason: 'unchanged templates are not stored');

    await tapKey(tester, 'customize-verse_daily');
    final title = find.descendant(of: find.byKey(const ValueKey('type_verse_daily')), matching: find.byType(TextField)).first;
    await tester.enterText(title, 'آية {bogus}');
    await tester.pumpAndSettle();
    expect(find.textContaining('{bogus}'), findsWidgets);
    final before = repo.saves['settings/features']!.length;
    await tapKey(tester, 'save-settings');
    expect(repo.saves['settings/features']!.length, before, reason: 'invalid template not saved');
  });

  testWidgets('customised templates load without marking dirty and the placeholder chips are named', (tester) async {
    repo = _FakeAdminRepo(seed(notifyTypes: [
      ['seasons', '08:00', '2', 'موسم {season}', '', '', ''].join(_s),
    ]));
    await pump(tester);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('save-settings')), findsNothing);
    expect(find.textContaining('08:00 ص'), findsWidgets);
    await tapKey(tester, 'customize-seasons');
    expect(find.text('اسم الموسم'), findsWidgets);
    expect(find.text('{season}'), findsNothing);
  });

  testWidgets('clear log (owner) asks first; editors do not see it', (tester) async {
    await pump(tester);
    await tapKey(tester, 'clear-log');
    expect(find.text('مسح السجل'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(repo.lastSave('settings/notifications'), {'sentLog': <String>[]});

    await pump(tester, role: 'editor');
    expect(find.byKey(const ValueKey('clear-log')), findsNothing);
    expect(find.text('تشغيل أو إيقاف الإشعارات العامة متاح للمالك فقط.'), findsOneWidget);
    final switchWidget = tester.widget<Switch>(
      find.descendant(of: find.byKey(const ValueKey('push-master-switch')), matching: find.byType(Switch)),
    );
    expect(switchWidget.onChanged, isNull);
  });

  testWidgets('test on this device uses the draft text', (tester) async {
    final env = _FakePushEnv();
    await pump(tester, env: env);
    await tapKey(tester, 'addScheduledPush');
    await tapKey(tester, 'test-device');
    expect(env.shown, 1);
  });

  testWidgets('AppAndNotificationsScreen excludes technical VAPID/APK controls', (tester) async {
    await pump(tester, size: const Size(800, 1000));
    expect(find.byKey(const ValueKey('app-install-doc')), findsNothing);
    expect(find.byKey(const ValueKey('nm-advanced')), findsNothing);
    expect(find.byType(NotificationsAdminSection), findsOneWidget);
  });

  testWidgets('send-to-everyone / «دلوقتي» prompts confirmNamedAction with title', (tester) async {
    await pump(tester);
    await tapKey(tester, 'addScheduledPush');
    await tester.enterText(find.byKey(const ValueKey('draft-titleAr')), 'نهضة القديسين');
    await tester.enterText(find.byKey(const ValueKey('draft-bodyAr')), 'تفاصيل النهضة');
    // Select when-soon for immediate send
    await tapKey(tester, 'when-soon');
    await tapKey(tester, 'save-push');
    expect(find.text('سيُرسل لجميع المشتركين الآن: نهضة القديسين'), findsOneWidget);
    expect(find.text('إرسال للجميع'), findsOneWidget);
    expect(find.byKey(const ValueKey('confirm-ok')), findsOneWidget);
    expect(find.byKey(const ValueKey('confirm-cancel')), findsOneWidget);

    // Cancel doesn't save
    await tapKey(tester, 'confirm-cancel');
    expect(repo.lastSave('settings/notifications'), isNull);

    // Confirm saves once
    await tapKey(tester, 'save-push');
    await tapKey(tester, 'confirm-ok');
    expect(repo.lastSave('settings/notifications'), isNotNull);
  });

  testWidgets('future scheduled announcement to all shows scheduled confirmation with date', (tester) async {
    await pump(tester);
    await tapKey(tester, 'addScheduledPush');
    await tester.enterText(find.byKey(const ValueKey('draft-titleAr')), 'قداس العيد');
    await tester.enterText(find.byKey(const ValueKey('draft-bodyAr')), 'تفاصيل القداس');
    // Default is tomorrow 9:00 AM (not soon), targets: all
    await tapKey(tester, 'save-push');
    expect(find.textContaining('سيُرسل لجميع المشتركين'), findsOneWidget);
    expect(find.textContaining('الآن:'), findsNothing);
    expect(find.text('تأكيد الجدولة'), findsOneWidget);
    await tapKey(tester, 'confirm-cancel');
    expect(repo.lastSave('settings/notifications'), isNull);
  });

  testWidgets('immediate send targeted to app shows target-specific confirmation', (tester) async {
    await pump(tester);
    await tapKey(tester, 'addScheduledPush');
    await tester.enterText(find.byKey(const ValueKey('draft-titleAr')), 'تنبيه للتطبيق');
    await tester.enterText(find.byKey(const ValueKey('draft-bodyAr')), 'خاص بالتطبيق');
    await tapKey(tester, 'when-soon');
    await tapKey(tester, 'target-app');
    await tapKey(tester, 'save-push');
    expect(find.text('سيُرسل إلى (تطبيق أندرويد فقط) الآن: تنبيه للتطبيق'), findsOneWidget);
    expect(find.text('إرسال الآن'), findsOneWidget);
    await tapKey(tester, 'confirm-cancel');
    expect(repo.lastSave('settings/notifications'), isNull);
  });

  testWidgets('cancelling or closing a dirty draft prompts discardChanges; clean draft closes immediately', (tester) async {
    await pump(tester);
    // Clean draft opens and closes immediately with editor-close
    await tapKey(tester, 'addScheduledPush');
    expect(find.byKey(const ValueKey('draft-titleAr')), findsOneWidget);
    await tapKey(tester, 'editor-close');
    expect(find.byKey(const ValueKey('draft-titleAr')), findsNothing);

    // Dirty draft with draft-cancel prompts confirmDiscardChanges
    await tapKey(tester, 'addScheduledPush');
    await tester.enterText(find.byKey(const ValueKey('draft-titleAr')), 'تعديل جديد');
    await tapKey(tester, 'draft-cancel');
    expect(find.byKey(const ValueKey('discard-keep')), findsOneWidget);
    expect(find.byKey(const ValueKey('discard-confirm')), findsOneWidget);

    // Keeping editing leaves draft open
    await tapKey(tester, 'discard-keep');
    expect(find.byKey(const ValueKey('draft-titleAr')), findsOneWidget);

    // Confirming discard closes draft
    await tapKey(tester, 'editor-close');
    await tapKey(tester, 'discard-confirm');
    expect(find.byKey(const ValueKey('draft-titleAr')), findsNothing);
  });

  test('season defaults shown in the admin are the ones the sender uses (tool/push_daily.js)', () {
    final js = File('tool/push_daily.js').readAsStringSync();
    final block = js.substring(js.indexOf('DEFAULT_SEASONS_SPEC = {'), js.indexOf('};', js.indexOf('DEFAULT_SEASONS_SPEC = {')));
    String field(String k) => RegExp("$k: '([^']*)'").firstMatch(block)!.group(1)!;
    final d = NotifyTypeSpec.builtInDefaults[NotifyType.seasons]!;
    expect(d.time, field('time'));
    expect(d.titleAr, field('titleAr'));
    expect(d.titleEn, field('titleEn'));
    expect(d.bodyAr, field('bodyAr'));
    expect(d.bodyEn, field('bodyEn'));
    expect(d.defaultLink, field('defaultLink'));
    expect('${d.daysBefore}', RegExp(r'daysBefore: (\d+)').firstMatch(block)!.group(1));
  });

  testWidgets('English draft errors render under draft-titleEn/draft-bodyEn, auto-expand draft-english, and do not highlight Arabic fields',
      (tester) async {
    await pump(tester);
    await tapKey(tester, 'addScheduledPush');
    await tester.enterText(find.byKey(const ValueKey('draft-titleAr')), 'قداس تجربة');
    await tester.enterText(find.byKey(const ValueKey('draft-bodyAr')), 'تفاصيل القداس تجربة');

    // Expand temporarily to enter an English title > 120 UTF-16 units (emojis) and \u001f in bodyEn, then collapse via header.
    final enHeader = find.descendant(
      of: find.byKey(const ValueKey('draft-english')),
      matching: find.byIcon(Icons.translate),
    );
    await tester.ensureVisible(enHeader);
    await tester.pumpAndSettle();
    await tester.tap(enHeader);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('draft-titleEn')), '🙏' * 61);
    await tester.enterText(find.byKey(const ValueKey('draft-bodyEn')), 'Bad\u001fBody');
    await tester.ensureVisible(enHeader);
    await tester.pumpAndSettle();
    await tester.tap(enHeader);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-titleEn')), findsNothing);

    await tapKey(tester, 'save-push');
    // English tile auto-expanded, errors appear under titleEn and bodyEn (not titleAr/bodyAr, no banner).
    expect(find.byKey(const ValueKey('draft-titleEn')), findsOneWidget);
    expect(find.byKey(const ValueKey('draft-error')), findsNothing);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('draft-titleAr'))).decoration?.errorText, isNull);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('draft-bodyAr'))).decoration?.errorText, isNull);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('draft-titleEn'))).decoration?.errorText, isNotNull);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('draft-bodyEn'))).decoration?.errorText, isNotNull);

    // Editing only titleEn clears only titleEn's error while bodyEn's error stays.
    await tester.enterText(find.byKey(const ValueKey('draft-titleEn')), 'Valid title');
    await tester.pump();
    expect(tester.widget<TextField>(find.byKey(const ValueKey('draft-titleEn'))).decoration?.errorText, isNull);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('draft-bodyEn'))).decoration?.errorText, isNotNull);
  });

  testWidgets('englishEnabled false hides draft-english and English preview chip for normal drafts, but auto-reveals on legacy English error',
      (tester) async {
    final legacyBad = [
      'row_bad',
      _iso(now.add(const Duration(days: 2))),
      'all',
      'إعلان تجربة',
      'x' * 125,
      'نص الإعلان',
      '',
      '/',
      '',
    ].join(_s);
    repo = _FakeAdminRepo(seed(englishEnabled: false, schedule: [legacyBad]));
    await pump(tester);

    // New draft: draft-english and English preview chip are hidden.
    await tapKey(tester, 'addScheduledPush');
    expect(find.byKey(const ValueKey('draft-english')), findsNothing);
    expect(find.text('English'), findsNothing);
    await tapKey(tester, 'editor-close');

    // Legacy draft with invalid stored titleEn: hidden until save validates it, then auto-revealed & expanded.
    await tapKey(tester, 'edit-row_bad');
    expect(find.byKey(const ValueKey('draft-english')), findsNothing);
    await tapKey(tester, 'save-push');
    expect(find.byKey(const ValueKey('draft-english')), findsOneWidget);
    expect(find.byKey(const ValueKey('draft-titleEn')), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('draft-titleEn'))).decoration?.errorText, isNotNull);

    // Tapping or partially editing draft-titleEn under englishEnabled: false must NOT unmount draft-english
    // out from under the admin's fingers, nor lose the English preview chip before save.
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ChoiceChip>(find.ancestor(of: find.text('English'), matching: find.byType(ChoiceChip))).selected,
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey('draft-titleEn')));
    await tester.pump();
    expect(find.byKey(const ValueKey('draft-english')), findsOneWidget);
    expect(find.byKey(const ValueKey('draft-titleEn')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('draft-titleEn')), 'y' * 121);
    await tester.pump();
    expect(find.byKey(const ValueKey('draft-english')), findsOneWidget);
    expect(find.byKey(const ValueKey('draft-titleEn')), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('draft-titleEn'))).decoration?.errorText, isNull);
    await tester.enterText(find.byKey(const ValueKey('draft-titleEn')), 'Fixed English');
    await tester.pump();
    expect(find.byKey(const ValueKey('draft-english')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('push-preview')), matching: find.text('Fixed English')), findsOneWidget);
    expect(
      tester.widget<Directionality>(find.ancestor(of: find.byKey(const ValueKey('push-preview')), matching: find.byType(Directionality)).first).textDirection,
      TextDirection.ltr,
    );

    // Saving closes editor and resets revealed/expanded state so a new draft stays collapsed/hidden.
    await tapKey(tester, 'save-push');
    await tapKey(tester, 'confirm-ok');
    expect(find.byKey(const ValueKey('push-editor')), findsNothing);
  });

  testWidgets('shared _englishTileCtrl collapses between consecutive drafts under englishEnabled: true',
      (tester) async {
    final rowWithEn = [
      'row_en',
      _iso(now.add(const Duration(days: 2))),
      'all',
      'إعلان تجربة',
      'English headline',
      'نص الإعلان',
      'English body',
      '/',
      '',
    ].join(_s);
    final rowArOnly = [
      'row_ar',
      _iso(now.add(const Duration(days: 3))),
      'all',
      'إعلان عربي فقط',
      '',
      'نص عربي فقط',
      '',
      '/',
      '',
    ].join(_s);
    repo = _FakeAdminRepo(seed(englishEnabled: true, schedule: [rowWithEn, rowArOnly]));
    await pump(tester);

    // 1. Open draft with English text -> draft-english starts expanded (draft-titleEn visible).
    await tapKey(tester, 'edit-row_en');
    expect(find.byKey(const ValueKey('draft-english')), findsOneWidget);
    expect(find.byKey(const ValueKey('draft-titleEn')), findsOneWidget);
    await tapKey(tester, 'editor-close');

    // 2. Open Arabic-only draft -> draft-english must start collapsed (draft-titleEn not shown).
    await tapKey(tester, 'edit-row_ar');
    expect(find.byKey(const ValueKey('draft-english')), findsOneWidget);
    expect(find.byKey(const ValueKey('draft-titleEn')), findsNothing);
  });

  testWidgets('simultaneous empty Arabic fields and bad char show inline under each field, scroll to first error, and keep server conflicts on draft-error banner',
      (tester) async {
    await pump(tester, size: const Size(400, 520));
    final listScroll = find.byType(Scrollable).first;
    final addBtn = find.byKey(const ValueKey('addScheduledPush'));
    await tester.scrollUntilVisible(addBtn, 200, scrollable: listScroll);
    await tester.pumpAndSettle();
    await tester.tap(addBtn);
    await tester.pumpAndSettle();

    // Scroll down to save-push so draft-titleAr is off-screen above, then tap save-push with empty fields.
    final saveBtn = find.byKey(const ValueKey('save-push'));
    await tester.scrollUntilVisible(saveBtn, 200, scrollable: listScroll);
    await tester.pumpAndSettle();
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-error')), findsNothing);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('draft-titleAr'))).decoration?.errorText,
        'اكتب عنوان الإشعار بالعربي.');
    expect(tester.widget<TextField>(find.byKey(const ValueKey('draft-bodyAr'))).decoration?.errorText,
        'اكتب نص الإشعار بالعربي.');
    // First invalid field was scrolled back into view.
    final titleRect = tester.getRect(find.byKey(const ValueKey('draft-titleAr')));
    expect(titleRect.top, greaterThanOrEqualTo(0));
    expect(titleRect.bottom, lessThanOrEqualTo(520));

    // Fixing only titleAr clears titleAr error while bodyAr error remains.
    await tester.enterText(find.byKey(const ValueKey('draft-titleAr')), 'عنوان\u001fسيء');
    await tester.pump();
    expect(tester.widget<TextField>(find.byKey(const ValueKey('draft-titleAr'))).decoration?.errorText, isNull);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('draft-bodyAr'))).decoration?.errorText,
        'اكتب نص الإشعار بالعربي.');

    // Submitting bad char in titleAr + empty bodyAr shows bad char inline on titleAr (never on draft-error banner).
    await tester.scrollUntilVisible(saveBtn, 200, scrollable: listScroll);
    await tester.pumpAndSettle();
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-error')), findsNothing);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('draft-titleAr'))).decoration?.errorText, isNotNull);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('draft-bodyAr'))).decoration?.errorText, isNotNull);

    // Server/concurrency conflict (row deleted elsewhere) still uses form-level draft-error banner.
    await tapKey(tester, 'editor-close');
    await tapKey(tester, 'discard-confirm');
    await tester.scrollUntilVisible(find.byKey(const ValueKey('edit-row2')), 200, scrollable: listScroll);
    await tapKey(tester, 'edit-row2');
    repo.docs['settings/notifications'] = {'schedule': <String>[]};
    await tester.scrollUntilVisible(saveBtn, 200, scrollable: listScroll);
    await tester.pumpAndSettle();
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();
    await tapKey(tester, 'confirm-ok');
    expect(find.byKey(const ValueKey('draft-error')), findsOneWidget);
    expect(find.textContaining('حُذف هذا الإعلان'), findsOneWidget);
  });

  testWidgets('NotificationsAdminSection (showTechnical) updates web-push drain & plan rows live after stale cache',
      (tester) async {
    final seeded = seed()
      ..['meta/push_topics'] = {
        'cronQueue': {
          'lastDrainAt': _iso(now.subtract(const Duration(days: 10))),
        },
      }
      ..['meta/push_plan'] = {
        'lastPlanAt': _iso(now.subtract(const Duration(days: 10))),
      };
    repo = _FakeAdminRepo(seeded);

    tester.view.physicalSize = const Size(1000, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_app(
      NotificationsAdminSection(
        repo: repo,
        role: 'owner',
        showTechnical: true,
        pushEnv: _FakePushEnv(),
      ),
    ));
    await tester.pumpAndSettle();

    // First (stale cache) snapshot renders late status for both rows.
    expect(find.text('تأخر تفريغ طابور الاشتراكات (أكثر من 45 دقيقة)'), findsOneWidget);
    expect(find.text('تأخر مجدول التذكيرات (أكثر من 7 ساعات)'), findsOneWidget);
    expect(find.text('تفريغ طابور الاشتراكات يعمل بانتظام'), findsNothing);
    expect(find.text('مجدول التذكيرات يعمل بانتظام'), findsNothing);

    // Fresh meta/push_topics (also exercising lastIdleAt fallback) flips drain row to OK.
    repo.emitDoc('meta/push_topics', {
      'cronQueue': {
        'lastIdleAt': _iso(now.subtract(const Duration(minutes: 2))),
      },
    });
    await tester.pumpAndSettle();

    expect(find.text('تفريغ طابور الاشتراكات يعمل بانتظام'), findsOneWidget);
    expect(find.text('تأخر تفريغ طابور الاشتراكات (أكثر من 45 دقيقة)'), findsNothing);
    expect(find.text('تأخر مجدول التذكيرات (أكثر من 7 ساعات)'), findsOneWidget);

    // Fresh meta/push_plan flips plan row to OK.
    repo.emitDoc('meta/push_plan', {
      'lastPlanAt': _iso(now.subtract(const Duration(hours: 1))),
    });
    await tester.pumpAndSettle();

    expect(find.text('مجدول التذكيرات يعمل بانتظام'), findsOneWidget);
    expect(find.text('تأخر مجدول التذكيرات (أكثر من 7 ساعات)'), findsNothing);
  });

  testWidgets('ADR-162: seasons send time inside quiet hours (22:00-05:59) shows error and blocks save', (tester) async {
    for (final badHm in const ['22:30', '05:30', '٢٣:٠٠', '\u200F٠٥:٣٠']) {
      repo = _FakeAdminRepo(seed(notifyTypes: [
        ['seasons', badHm, '3', '', '', '', ''].join(_s),
      ]));
      await pump(tester);

      await tapKey(tester, 'customize-seasons');
      expect(find.byKey(const ValueKey('err-seasons-quiet-time')), findsOneWidget, reason: 'hm=$badHm');

      // Flip a switch so the unsaved bar appears, then try to save — must be blocked by quiet-hours error.
      await tapKey(tester, 'src-mtg');
      await tapKey(tester, 'save-settings');
      expect(repo.saves['settings/features'] ?? const [], isEmpty, reason: 'hm=$badHm must not save');
    }
  });

  testWidgets('Arabic-Indic time and daysBefore save canonical ASCII and open time picker safely', (tester) async {
    repo = _FakeAdminRepo(seed(notifyTypes: [
      ['seasons', '\u200F٠٨:٠٠\u200E', '\u200F٥', '', '', '', ''].join(_s),
    ]));
    await pump(tester);

    await tapKey(tester, 'customize-seasons');
    expect(find.byKey(const ValueKey('err-seasons-quiet-time')), findsNothing);
    // Dropdown reflects normalized daysBefore = 5 (not fallback 3).
    final dropdown = tester.widget<DropdownButton<int>>(find.byKey(const ValueKey('daysBefore-seasons')));
    expect(dropdown.value, 5);

    // Tapping the time button opens showTimePicker without FormatException.
    await tapKey(tester, 'time-seasons');
    expect(tester.takeException(), isNull);
    expect(find.byType(TimePickerDialog), findsOneWidget);
    final cancelLabel = MaterialLocalizations.of(tester.element(find.byType(TimePickerDialog))).cancelButtonLabel;
    await tester.tap(find.text(cancelLabel));
    await tester.pumpAndSettle();

    // Edit seasons title so notifyTypes is included in the diff payload and confirm canonical ASCII digits are saved.
    final titleField = find.descendant(of: find.byKey(const ValueKey('type_seasons')), matching: find.byType(TextField)).first;
    await tester.enterText(titleField, 'تذكير موسم خاص');
    await tester.pumpAndSettle();
    await tapKey(tester, 'save-settings');
    final saved = repo.lastSave('settings/features');
    expect(saved, isNotNull);
    final rows = List<String>.from(saved!['notifyTypes'] as List);
    expect(rows.any((r) => r.startsWith('seasons${_s}08:00${_s}5$_sتذكير موسم خاص$_s')), isTrue, reason: 'rows=$rows');
  });

  testWidgets('PR-24.4: clearSentLog rejects stale overwrite when settings/notifications updatedAt advances', (tester) async {
    final t0 = DateTime.utc(2026, 12, 26, 10);
    final t1 = DateTime.utc(2026, 12, 26, 10, 5);
    final initial = seed();
    initial['settings/notifications'] = {
      'updatedAt': t0,
      'sentLog': ['2026-12-26T08:00:00Z${_s}announcements${_s}ok${_s}1${_s}0$_sقديم'],
    };
    repo = _FakeAdminRepo(initial);
    await pump(tester);

    await tapKey(tester, 'clear-log');
    expect(find.byType(AlertDialog), findsOneWidget);

    // Push worker appends a new sentLog entry while the confirmation dialog is open.
    repo.emitDoc('settings/notifications', {
      'updatedAt': t1,
      'sentLog': [
        '2026-12-26T10:05:00Z${_s}announcements${_s}ok${_s}2${_s}0$_sجديد',
        '2026-12-26T08:00:00Z${_s}announcements${_s}ok${_s}1${_s}0$_sقديم',
      ],
    });
    await tester.pump();

    await tapKey(tester, 'confirm-ok');
    expect(repo.saves['settings/notifications'] ?? const [], isEmpty);
    expect((repo.docs['settings/notifications']!['sentLog'] as List), hasLength(2));
    expect(find.textContaining('عدّل مشرف آخر هذا العنصر'), findsOneWidget);
  });

  testWidgets('test on this device checks actual permission instead of claiming blocked when granted (#43)',
      (tester) async {
    final envGranted = _FakePushEnv(
      supported: true,
      currentPermission: 'granted',
      showResult: false,
    );
    await pump(tester, env: envGranted);
    await tapKey(tester, 'addScheduledPush');
    await tapKey(tester, 'test-device');
    expect(envGranted.refreshCalls, 1);
    expect(find.text('هذا المتصفح لا يعرض إشعارات تجريبية.'), findsOneWidget);
    expect(find.textContaining('الإشعارات مرفوضة'), findsNothing);

    final envDenied = _FakePushEnv(
      supported: true,
      currentPermission: 'default',
      nextPermission: 'denied',
      showResult: false,
    );
    await pump(tester, env: envDenied);
    await tapKey(tester, 'addScheduledPush');
    await tapKey(tester, 'test-device');
    expect(envDenied.refreshCalls, 1);
    expect(find.textContaining('الإشعارات مرفوضة'), findsOneWidget);
  });

  testWidgets('scheduled push WhatsApp warnings handle BiDi-wrapped disabled routes and invalid internal paths',
      (tester) async {
    final s = seed(
      schedule: [
        ['r_bidi', _iso(now.add(const Duration(days: 2))), 'all', 'تنبيه', '', 'نص', '', '\u200E/news\u200F', '']
            .join(_s),
        ['r_bad', _iso(now.add(const Duration(days: 3))), 'all', 'تنبيه آخر', '', 'نص', '', '/unknown-path', '']
            .join(_s),
      ],
    );
    s['settings/features']!['sections'] = {'alerts': false};
    repo = _FakeAdminRepo(s);
    await pump(tester, size: const Size(1200, 4000));

    await tapKey(tester, 'copy-wa-r_bidi');
    expect(find.textContaining('يشير إلى قسم متوقف'), findsOneWidget);
    await tester.tap(find.byKey(const Key('wa-sheet-close-btn')));
    await tester.pumpAndSettle();

    await tapKey(tester, 'copy-wa-r_bad');
    expect(find.textContaining('يشير إلى قسم متوقف'), findsOneWidget);
  });

  testWidgets('restored draft with committed id recognizes existing schedule row and rejects duplicate new ids',
      (tester) async {
    Future<void> pumpWithDraft(
      AdminDraftStore store,
      String uid, {
      Size size = const Size(1200, 4000),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_app(
        NotificationsAdminSection(repo: repo, role: 'owner', draftStore: store, draftUid: uid),
      ));
      await tester.pumpAndSettle();
    }

    final store = AdminDraftStore(storage: _TestMemDraftStorage());
    final futureDay = now.add(const Duration(days: 4));
    final futureIso = _iso(futureDay);
    final row1Str = ['committed_1', futureIso, 'all', 'إعلان محفوظ', '', 'تفاصيل قديمة', '', '/', ''].join(_s);
    repo = _FakeAdminRepo(seed(schedule: [row1Str]));
    store.saveFormDraft(
      uid: 'u-notif',
      formId: 'notifications_composer',
      values: {
        'id': 'committed_1',
        'editingExisting': false,
        'soon': false,
        'day': DateTime(futureDay.year, futureDay.month, futureDay.day),
        'minutes': 12 * 60,
        'targets': 'all',
        'link': '/',
        'linkLabelAr': 'الرئيسية',
        'linkLabelEn': 'Home',
        'eventKey': '',
        'titleAr': 'إعلان محفوظ معدل',
        'titleEn': '',
        'bodyAr': 'تفاصيل محدثة',
        'bodyEn': '',
      },
    );

    await pumpWithDraft(store, 'u-notif');
    await tapKey(tester, 'draft-restore-btn');
    await tapKey(tester, 'save-push');
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();

    final savedList = (repo.docs['settings/notifications']?['schedule'] as List?) ?? const [];
    final matching = [
      for (final raw in savedList)
        if (raw is String && raw.startsWith('committed_1$_s')) raw,
    ];
    expect(matching, hasLength(1));

    // Also: if a restored new draft's ID arrives in Firestore *after* restore (so _editingExisting is false
    // when save starts), saveDocsFresh rejects duplicate insertion cleanly instead of appending twice.
    final raceDay = now.add(const Duration(days: 5));
    final raceDraft = {
      'id': 'raced_1',
      'editingExisting': false,
      'soon': false,
      'day': DateTime(raceDay.year, raceDay.month, raceDay.day),
      'minutes': 10 * 60,
      'targets': 'all',
      'link': '/',
      'linkLabelAr': 'الرئيسية',
      'linkLabelEn': 'Home',
      'eventKey': '',
      'titleAr': 'إعلان متزامن',
      'titleEn': '',
      'bodyAr': 'تفاصيل',
      'bodyEn': '',
    };
    repo = _FakeAdminRepo(seed(schedule: []));
    store.saveFormDraft(
      uid: 'u-notif2',
      formId: 'notifications_composer',
      values: raceDraft,
    );
    await pumpWithDraft(store, 'u-notif2');
    await tapKey(tester, 'draft-restore-btn');

    // Simulate concurrent commit of raced_1 from another device right before saving.
    repo.docs['settings/notifications']!['schedule'] = [
      ['raced_1', futureIso, 'all', 'إعلان متزامن', '', 'تفاصيل', '', '/', ''].join(_s),
    ];
    await tapKey(tester, 'save-push');
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();

    final afterRace = (repo.docs['settings/notifications']?['schedule'] as List?) ?? const [];
    expect(
      [for (final r in afterRace) if (r is String && r.startsWith('raced_1$_s')) r],
      hasLength(1),
    );
    expect(find.byKey(const ValueKey('draft-error')), findsOneWidget);
  });

  testWidgets('settings save skips announcements template check, _deleteRow clears draft, and bad_char reveals EN',
      (tester) async {
    final store = AdminDraftStore(storage: _TestMemDraftStorage());
    final futureIso = _iso(now.add(const Duration(days: 2)));
    final rowDel = ['del_1', futureIso, 'all', 'للحذف', '', 'نص', '', '/', ''].join(_s);
    final s = seed(
      schedule: [rowDel],
      englishEnabled: false,
      notifyTypes: [
        ['announcements', '', '0', 'باد\u001eتخريب', '', 'ok', ''].join(_s),
        ['feasts', '08:00', '0', '', 'bad\u001echar', '', ''].join(_s),
      ],
    );
    repo = _FakeAdminRepo(s);
    tester.view.physicalSize = const Size(1200, 6000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(
      NotificationsAdminSection(repo: repo, role: 'owner', draftStore: store, draftUid: 'u-notif3'),
    ));
    await tester.pumpAndSettle();

    // Expanding feasts tile when englishEnabled is off reveals EN field with err_bad_char inline error.
    final customizeFeasts = find.byKey(const ValueKey('customize-feasts'));
    await tester.ensureVisible(customizeFeasts);
    await tester.tap(customizeFeasts);
    await tester.pumpAndSettle();
    expect(find.textContaining('النص يحتوي على رمز غير مسموح به'), findsWidgets);

    // Fix feasts EN bad char, save settings -> announcements corrupted template data must NOT block save!
    final badEnField = find.widgetWithText(TextField, 'bad\u001echar');
    await tester.ensureVisible(badEnField);
    await tester.enterText(badEnField, 'Clean Title');
    await tester.pumpAndSettle();
    await tapKey(tester, 'save-settings');
    expect(find.byKey(const ValueKey('settings-error-summary')), findsNothing);
    expect(repo.saves.keys, contains('settings/features'));

    // Edit del_1 to populate draft storage, then delete del_1: draft storage must be cleared!
    await tapKey(tester, 'edit-del_1');
    await tester.enterText(find.byKey(const ValueKey('draft-titleAr')), 'عنوان مسودة');
    await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));
    expect(store.loadFormDraft(uid: 'u-notif3', formId: 'notifications_composer'), isNotNull);
    await tapKey(tester, 'delete-del_1');
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(store.loadFormDraft(uid: 'u-notif3', formId: 'notifications_composer'), isNull);
  });

  testWidgets('deleting a row clears matching pending draft, preserves other dirty draft, and keeps unrelated pending draft',
      (tester) async {
    Map<String, dynamic> draftPayload(String id, String titleAr) => {
          'id': id,
          'editingExisting': true,
          'soon': false,
          'day': DateTime(now.year, now.month, now.day + 2),
          'minutes': 10 * 60,
          'targets': 'all',
          'link': '/',
          'linkLabelAr': 'الرئيسية',
          'linkLabelEn': 'Home',
          'eventKey': '',
          'titleAr': titleAr,
          'titleEn': '',
          'bodyAr': 'تفاصيل المسودة',
          'bodyEn': '',
        };

    Future<void> pumpDraftSection(AdminDraftStore store, String uid) async {
      tester.view.physicalSize = const Size(1200, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_app(
        NotificationsAdminSection(repo: repo, role: 'owner', draftStore: store, draftUid: uid),
      ));
      await tester.pumpAndSettle();
    }

    final futureIso = _iso(now.add(const Duration(days: 2)));
    final rowA = ['row_a', futureIso, 'all', 'إعلان أ', '', 'تفاصيل أ', '', '/', ''].join(_s);
    final rowB = ['row_b', futureIso, 'all', 'إعلان ب', '', 'تفاصيل ب', '', '/', ''].join(_s);

    // 1. Composer closed + matching recovered pendingDraft -> clears store and hides banner.
    final store1 = AdminDraftStore(storage: _TestMemDraftStorage());
    repo = _FakeAdminRepo(seed(schedule: [rowA, rowB]));
    store1.saveFormDraft(uid: 'u-del1', formId: 'notifications_composer', values: draftPayload(' row_a ', 'مسودة أ'));
    await pumpDraftSection(store1, 'u-del1');
    expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);

    await tapKey(tester, 'delete-row_a');
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-restore-banner')), findsNothing);
    expect(store1.loadFormDraft(uid: 'u-del1', formId: 'notifications_composer'), isNull);

    // 2. Editing a different row + matching pendingDraft -> clears stale banner, keeps composer open, flushes other row's dirty draft.
    final store2 = AdminDraftStore(storage: _TestMemDraftStorage());
    repo = _FakeAdminRepo(seed(schedule: [rowA, rowB]));
    store2.saveFormDraft(uid: 'u-del2', formId: 'notifications_composer', values: draftPayload('row_a', 'مسودة أ القديمة'));
    await pumpDraftSection(store2, 'u-del2');
    expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);

    await tapKey(tester, 'edit-row_b');
    await tester.enterText(find.byKey(const ValueKey('draft-titleAr')), 'تعديل إعلان ب');
    await tester.pump();
    expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);

    await tapKey(tester, 'delete-row_a');
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-restore-banner')), findsNothing);
    final titleField = tester.widget<TextField>(find.byKey(const ValueKey('draft-titleAr')));
    expect(titleField.controller?.text, 'تعديل إعلان ب');
    final savedForB = store2.loadFormDraft(uid: 'u-del2', formId: 'notifications_composer');
    expect(savedForB, isNotNull);
    expect(savedForB!.values['id'], 'row_b');
    expect(savedForB.values['titleAr'], 'تعديل إعلان ب');

    // 3. Deleting a row when pendingDraft belongs to a different row -> preserves unrelated pendingDraft.
    final store3 = AdminDraftStore(storage: _TestMemDraftStorage());
    repo = _FakeAdminRepo(seed(schedule: [rowA, rowB]));
    store3.saveFormDraft(uid: 'u-del3', formId: 'notifications_composer', values: draftPayload('row_b', 'مسودة ب'));
    await pumpDraftSection(store3, 'u-del3');
    expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);

    await tapKey(tester, 'delete-row_a');
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
    final preserved = store3.loadFormDraft(uid: 'u-del3', formId: 'notifications_composer');
    expect(preserved, isNotNull);
    expect(preserved!.values['id'], 'row_b');
  });

  testWidgets('composer-opening buttons disable while a save or guarded action is in flight', (tester) async {
    repo = _FakeAdminRepo(seed());
    await pump(tester, size: const Size(1200, 4000));

    ButtonStyleButton btn(String key) => tester.widget<ButtonStyleButton>(find.byKey(ValueKey(key)));

    // Initially all three composer-opening buttons are enabled.
    expect(btn('addScheduledPush').onPressed, isNotNull);
    expect(btn('edit-row2').onPressed, isNotNull);
    expect(btn('retry-row1').onPressed, isNotNull);

    // 1. Hold a settings save in flight -> all three composer-opening buttons disable.
    await tapKey(tester, 'offer-katameros_daily');
    final settingsGate = Completer<void>();
    repo.saveGate = settingsGate;
    await tester.tap(find.byKey(const ValueKey('save-settings')));
    await tester.pump();

    expect(btn('addScheduledPush').onPressed, isNull);
    expect(btn('edit-row2').onPressed, isNull);
    expect(btn('retry-row1').onPressed, isNull);

    settingsGate.complete();
    await tester.pumpAndSettle();
    expect(btn('addScheduledPush').onPressed, isNotNull);
    expect(btn('edit-row2').onPressed, isNotNull);
    expect(btn('retry-row1').onPressed, isNotNull);

    // 2. Hold a row delete in flight -> all three composer-opening buttons disable.
    final deleteGate = Completer<void>();
    repo.saveGate = deleteGate;
    await tapKey(tester, 'delete-row1');
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pump();

    expect(btn('addScheduledPush').onPressed, isNull);
    expect(btn('edit-row2').onPressed, isNull);
    expect(btn('retry-row1').onPressed, isNull);

    deleteGate.complete();
    await tester.pumpAndSettle();
    expect(btn('addScheduledPush').onPressed, isNotNull);
    expect(btn('edit-row2').onPressed, isNotNull);
  });
}

class _TestMemDraftStorage implements DraftKeyValueStorage {
  final Map<String, String> _m = {};
  @override
  String? getItem(String key) => _m[key];
  @override
  void setItem(String key, String value) => _m[key] = value;
  @override
  void removeItem(String key) => _m.remove(key);
  @override
  List<String> keys() => _m.keys.toList();
}
