import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/push_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/reminders.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/unsaved_guard.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/pages/notification_health_page.dart';
import 'package:church_portal/ui/pages/notifications_page.dart';
import 'package:church_portal/ui/widgets/deferred_date_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _fixedNow = DateTime.utc(2026, 11, 10, 10);
late SeedData _seedData;

class _FixedLocale extends LocaleNotifier {
  final Locale value;
  _FixedLocale(this.value);
  @override
  Locale build() => value;
}

class _StubPushEnv implements PushEnv {
  final Map<String, String> _storage = <String, String>{};
  @override bool get isSupported => true;
  @override String get permission => 'granted';
  @override Future<List<WebInboxItem>> readInbox() async => const [];
  @override Future<bool> clearInbox() async => true;
  @override Future<String> requestPermission() async => 'granted';
  @override Future<String> refreshPermission() async => 'granted';
  @override Future<bool> openSystemSettings() async => true;
  @override Future<bool> showLocalNotification(String title, String body, {String? icon, String? link}) async => true;
  @override Future<String?> enableAndGetToken({required String vapidKey, required Map<String, dynamic> firebaseConfig}) async => 'stub-token';
  @override Future<String?> getWebToken({required String vapidKey, required Map<String, dynamic> firebaseConfig}) async => 'stub-token';
  @override Future<bool> deleteWebToken({required Map<String, dynamic> firebaseConfig}) async => true;
  @override Future<bool> showSwTestNotification({String? title, String? body, String? link}) async => true;
  @override Future<bool> syncQuietHours({required bool enabled, required String start, required String end, bool remindersRespectQuietHours = false}) async => true;
  @override String? readStorage(String key) => _storage[key];
  @override void writeStorage(String key, String value) => _storage[key] = value;
  @override Stream<String> get deepLinks => const Stream.empty();
  @override Stream<WebInboxItem> get inboxEvents => const Stream.empty();
}

class _StubInstallEnv implements InstallEnv {
  final Map<String, dynamic> _storage = <String, dynamic>{};
  @override String get userAgent => 'Mozilla/5.0 (Linux; Android 14) Chrome/120.0.0.0 Mobile Safari/537.36';
  @override String get platform => 'Linux armv8l';
  @override int get maxTouchPoints => 5;
  @override bool get isStandalone => false;
  @override bool get hasDeferredPrompt => false;
  @override bool get installedEventReceived => false;
  @override void Function() listenInstallChanges(void Function() onChange) => () {};
  @override void clearInstalledSessionFlag() {}
  @override Future<bool> promptInstall() async => false;
  @override Map<String, dynamic>? readJson(String key) => _storage[key] as Map<String, dynamic>?;
  @override void writeJson(String key, Map<String, dynamic> data) => _storage[key] = data;
  @override void remove(String key) => _storage.remove(key);
}

class _StubRemindersNotifier extends UserRemindersNotifier {
  @override
  List<Reminder> build() => const [];
}

String? _findTapHint(WidgetTester tester, Finder scope) => tester
    .widgetList<Semantics>(find.descendant(of: scope, matching: find.byType(Semantics)))
    .map((s) => s.properties.hintOverrides?.onTapHint)
    .whereType<String>()
    .firstOrNull;

Widget _wrapApp({required Locale locale, required Widget home}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: appLocalizationsDelegates,
      theme: buildTheme(locale),
      home: home,
    );

Future<void> _switchPickerToInputMode(WidgetTester tester) async {
  final editOutlined = find.byIcon(Icons.edit_outlined);
  final editIcon = editOutlined.evaluate().isNotEmpty ? editOutlined : find.byIcon(Icons.edit);
  await tester.tap(editIcon);
  await tester.pumpAndSettle();
}

Future<DateTime?> _submitDateInScope(
  WidgetTester tester, {
  required Locale locale,
  required String input,
}) async {
  DateTime? picked;
  String? dialogMonth;
  late MaterialLocalizations loc;

  await tester.pumpWidget(
    _wrapApp(
      locale: locale,
      home: DeferredDateLocalizationsScope(
        child: Builder(
          builder: (ctx) => Scaffold(
            body: ElevatedButton(
              onPressed: () async {
                loc = MaterialLocalizations.of(ctx);
                picked = await showDatePicker(
                  context: ctx,
                  initialDate: DateTime(2026, 12, 10),
                  firstDate: DateTime(2020, 1, 1),
                  lastDate: DateTime(2030, 12, 31),
                );
              },
              child: const Text('pick-date'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('pick-date'));
  await tester.pumpAndSettle();

  final dialogCtx = tester.element(find.byType(DatePickerDialog));
  dialogMonth = MaterialLocalizations.of(dialogCtx).formatMonthYear(DateTime(2026, 12, 10));
  expect(dialogMonth, contains(locale.languageCode == 'ar' ? 'ديسمبر' : 'December'));

  await _switchPickerToInputMode(tester);
  await tester.enterText(find.byType(TextFormField), input);
  await tester.pump();
  await tester.tap(find.text(loc.okButtonLabel));
  await tester.pumpAndSettle();
  return picked;
}

Future<void> _verifyHomeLocale(WidgetTester tester, Locale locale) async {
  final errors = <FlutterErrorDetails>[];
  final prevOnError = FlutterError.onError;
  FlutterError.onError = errors.add;
  addTearDown(() => FlutterError.onError = prevOnError);

  late MaterialLocalizations mat;
  late TextDirection dir;
  final seed = SeedRepository(_seedData);

  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(seed),
        mediaRepositoryProvider.overrideWithValue(null),
        connectivityProvider.overrideWith((_) => Stream.value(true)),
        nowProvider.overrideWith((_) => Stream.value(_fixedNow)),
        localeProvider.overrideWith(() => _FixedLocale(locale)),
      ],
      child: _wrapApp(
        locale: locale,
        home: Scaffold(
          body: Builder(
            builder: (ctx) {
              mat = MaterialLocalizations.of(ctx);
              dir = Directionality.of(ctx);
              return const HomePage();
            },
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();

  expect(errors, isEmpty, reason: 'HomePage in $locale emitted localization errors');
  final expected = locale.languageCode == 'ar'
      ? <String, Object>{
          'dir': TextDirection.rtl,
          'isLightweight': true,
          'isIntl': false,
          'back': 'رجوع',
          'ok': 'حسنًا',
          'am': 'ص',
        }
      : <String, Object>{
          'dir': TextDirection.ltr,
          'isLightweight': true,
          'isIntl': false,
          'back': 'Back',
          'ok': 'OK',
          'am': 'AM',
        };
  expect(<String, Object>{
    'dir': dir,
    'isLightweight': locale.languageCode == 'ar'
        ? mat is ArabicMaterialLocalizations
        : mat is DefaultMaterialLocalizations,
    'isIntl': mat is MaterialLocalizationAr || mat is MaterialLocalizationEn,
    'back': mat.backButtonTooltip,
    'ok': mat.okButtonLabel,
    'am': mat.anteMeridiemAbbreviation,
  }, expected);
}

Future<void> _verifyContactPickers(WidgetTester tester, Locale locale) async {
  tester.view.physicalSize = const Size(1000, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final seed = SeedRepository(_seedData);
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(seed),
        mediaRepositoryProvider.overrideWithValue(null),
        connectivityProvider.overrideWith((_) => Stream.value(true)),
        nowProvider.overrideWith((_) => Stream.value(_fixedNow)),
        localeProvider.overrideWith(() => _FixedLocale(locale)),
      ],
      child: _wrapApp(
        locale: locale,
        home: const Scaffold(
          body: ContactPage(initialCategory: 'c2', initialSubtype: 'wedding'),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();

  expect(find.byType(DeferredDateLocalizationsScope), findsOneWidget);

  final dateField = find.byKey(const Key('preferredDate'));
  await tester.ensureVisible(dateField);
  await tester.tap(dateField);
  await tester.pumpAndSettle();
  expect(find.byType(DatePickerDialog), findsOneWidget);

  final dialogCtx = tester.element(find.byType(DatePickerDialog));
  final dialogLoc = MaterialLocalizations.of(dialogCtx);
  expect(
    locale.languageCode == 'ar'
        ? dialogLoc is MaterialLocalizationAr
        : dialogLoc is MaterialLocalizationEn,
    isTrue,
  );
  await tester.tap(find.text(dialogLoc.cancelButtonLabel));
  await tester.pumpAndSettle();

  final timeField = find.byKey(const Key('preferredTime'));
  await tester.ensureVisible(timeField);
  await tester.tap(timeField);
  await tester.pumpAndSettle();
  expect(find.byType(TimePickerDialog), findsOneWidget);
  await tester.tap(find.text(dialogLoc.cancelButtonLabel));
  await tester.pumpAndSettle();
}

Future<void> _verifyAdminPickers(WidgetTester tester, Locale locale) async {
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        firebaseStatusProvider.overrideWithValue(
          const FirebaseStatus(available: false),
        ),
        localeProvider.overrideWith(() => _FixedLocale(locale)),
      ],
      child: _wrapApp(locale: locale, home: const AdminPage()),
    ),
  );
  await tester.pumpAndSettle();

  expect(find.byType(DeferredDateLocalizationsScope), findsOneWidget);
  final adminCtx = tester.element(find.byType(Scaffold));
  final adminLoc = MaterialLocalizations.of(adminCtx);
  expect(
    locale.languageCode == 'ar'
        ? adminLoc is MaterialLocalizationAr
        : adminLoc is MaterialLocalizationEn,
    isTrue,
  );

  // Verify pushAdminRoute bridges DeferredDateLocalizationsScope onto pushed editors.
  pushAdminRoute<void>(
    adminCtx,
    builder: (routeCtx) => Scaffold(
      body: Column(
        children: [
          ElevatedButton(
            onPressed: () => showDatePicker(
              context: routeCtx,
              initialDate: DateTime(2026, 12, 10),
              firstDate: DateTime(2020, 1, 1),
              lastDate: DateTime(2030, 12, 31),
            ),
            child: const Text('admin-date'),
          ),
          ElevatedButton(
            onPressed: () => showTimePicker(
              context: routeCtx,
              initialTime: const TimeOfDay(hour: 9, minute: 30),
            ),
            child: const Text('admin-time'),
          ),
        ],
      ),
    ),
  );
  await tester.pumpAndSettle();

  await tester.tap(find.text('admin-date'));
  await tester.pumpAndSettle();
  expect(find.byType(DatePickerDialog), findsOneWidget);
  await tester.tap(find.text(adminLoc.cancelButtonLabel));
  await tester.pumpAndSettle();

  await tester.tap(find.text('admin-time'));
  await tester.pumpAndSettle();
  expect(find.byType(TimePickerDialog), findsOneWidget);
  expect(
    find.descendant(
      of: find.byType(TimePickerDialog),
      matching: find.text(locale.languageCode == 'ar' ? 'ص' : 'AM'),
    ),
    findsWidgets,
  );
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    CairoTime.ensureInitialized();
    _seedData = await SeedData.load();
    await NotificationsPage.preloadWebPushForTest();
  });

  group('Home (/) eager lightweight localizations', () {
    testWidgets('Locale(ar) renders HomePage with zero localization assertions', (tester) async {
      await _verifyHomeLocale(tester, const Locale('ar'));
    });

    testWidgets('Locale(en) renders HomePage with zero localization assertions', (tester) async {
      await _verifyHomeLocale(tester, const Locale('en'));
    });
  });

  group('DeferredDateLocalizationsScope showDatePicker', () {
    testWidgets('Locale(ar) accepts Latin, Arabic-Indic, and Persian digits', (tester) async {
      for (final input in const ['10/12/2026', '١٠/١٢/٢٠٢٦', '۱۰/۱۲/۲۰۲۶']) {
        final picked = await _submitDateInScope(
          tester,
          locale: const Locale('ar'),
          input: input,
        );
        expect(picked, DateTime(2026, 12, 10), reason: 'input=$input');
      }
    });

    testWidgets('Locale(en) preserves US M/d/y parsing', (tester) async {
      final picked = await _submitDateInScope(
        tester,
        locale: const Locale('en'),
        input: '05/06/2026',
      );
      expect(picked, DateTime(2026, 5, 6));
    });
  });

  group('ContactPage & AdminPage deferred pickers', () {
    testWidgets('ContactPage opens showDatePicker & showTimePicker in Locale(ar)', (tester) async {
      await _verifyContactPickers(tester, const Locale('ar'));
    });

    testWidgets('ContactPage opens showDatePicker & showTimePicker in Locale(en)', (tester) async {
      await _verifyContactPickers(tester, const Locale('en'));
    });

    testWidgets('AdminPage & pushAdminRoute open pickers in Locale(ar)', (tester) async {
      await _verifyAdminPickers(tester, const Locale('ar'));
    });

    testWidgets('AdminPage & pushAdminRoute open pickers in Locale(en)', (tester) async {
      await _verifyAdminPickers(tester, const Locale('en'));
    });
  });

  group('Eager ArabicMaterialLocalizations digits, semantics & routes', () {
    test('formats Arabic-Indic digits, hours, minutes, scrim, tab & char counts', () {
      const loc = ArabicMaterialLocalizations();
      expect(<String, Object>{
        'dec0': loc.formatDecimal(0),
        'dec12': loc.formatDecimal(12),
        'dec1234': loc.formatDecimal(1234),
        'hour12': loc.formatHour(const TimeOfDay(hour: 7, minute: 5)),
        'hour24': loc.formatHour(const TimeOfDay(hour: 7, minute: 5), alwaysUse24HourFormat: true),
        'min05': loc.formatMinute(const TimeOfDay(hour: 7, minute: 5)),
        'time': loc.formatTimeOfDay(const TimeOfDay(hour: 22, minute: 5)),
        'scrim': loc.scrimOnTapHint('بطاقة سفلية'),
        'tab': loc.tabLabel(tabIndex: 1, tabCount: 3),
        'rem0': loc.remainingTextFieldCharacterCount(0),
        'rem1': loc.remainingTextFieldCharacterCount(1),
        'rem2': loc.remainingTextFieldCharacterCount(2),
        'rem5': loc.remainingTextFieldCharacterCount(5),
        'rem12': loc.remainingTextFieldCharacterCount(12),
        'rem100': loc.remainingTextFieldCharacterCount(100),
      }, <String, Object>{
        'dec0': '٠',
        'dec12': '١٢',
        'dec1234': '١٬٢٣٤',
        'hour12': '٧',
        'hour24': '٠٧',
        'min05': '٠٥',
        'time': '١٠:٠٥ م',
        'scrim': 'إغلاق "بطاقة سفلية"',
        'tab': 'علامة التبويب ١ من ٣',
        'rem0': 'لا أحرف متبقية',
        'rem1': 'حرف واحد متبقٍ',
        'rem2': 'حرفان (٢) متبقيان',
        'rem5': '٥ أحرف متبقية',
        'rem12': '١٢ حرفًا متبقيًا',
        'rem100': '١٠٠ حرف متبقٍ',
      });
    });

    testWidgets('/notifications quiet-hours showTimePicker uses Arabic-Indic digits in Locale(ar)', (tester) async {
      SharedPreferences.setMockInitialValues({
        'push_prefs_v1': '{"enabled":true,"types":["announcements"],"quietHoursEnabled":true,"quietFrom":"22:05","quietTo":"07:00"}',
      });
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final seed = SeedRepository(_seedData);
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            repositoryProvider.overrideWithValue(seed),
            nowProvider.overrideWith((_) => Stream.value(_fixedNow)),
            featuresStreamProvider.overrideWith((_) => Stream.value(FeatureSettings.defaults)),
            pushSettingsProvider.overrideWithValue(const PushSettings(enabled: true, offered: [NotifyType.announcements])),
            pushEnvProvider.overrideWithValue(_StubPushEnv()),
            installEnvProvider.overrideWithValue(_StubInstallEnv()),
            connectivityProvider.overrideWith((_) => Stream.value(true)),
            userRemindersProvider.overrideWith(_StubRemindersNotifier.new),
            localeProvider.overrideWith(() => _FixedLocale(const Locale('ar'))),
          ],
          child: _wrapApp(locale: const Locale('ar'), home: const Scaffold(body: NotificationsPage(isWeb: false))),
        ),
      );
      await tester.pumpAndSettle();

      final fromBtn = find.byKey(const Key('quietHoursFromBtn'));
      await tester.ensureVisible(fromBtn);
      await tester.tap(fromBtn);
      await tester.pumpAndSettle();

      final picker = find.byType(TimePickerDialog);
      expect(picker, findsOneWidget);
      final texts = tester
          .widgetList<Text>(find.descendant(of: picker, matching: find.byType(Text)))
          .map((t) => t.data ?? '')
          .toList();
      expect(<String, bool>{
        'hasArabicHour10': texts.contains('١٠'),
        'hasArabicMin00': texts.contains('٠٠'),
        'hasArabicPm': texts.contains('م'),
        'hasArabicHelp': texts.contains('اختيار الوقت'),
        'hasNoLatinHour10': !texts.contains('10'),
        'hasNoLatinMin00': !texts.contains('00'),
      }, <String, bool>{
        'hasArabicHour10': true,
        'hasArabicMin00': true,
        'hasArabicPm': true,
        'hasArabicHelp': true,
        'hasNoLatinHour10': true,
        'hasNoLatinMin00': true,
      });
    });

    testWidgets('NotificationHealthPage ExpansionTile semantics are Arabic in Locale(ar)', (tester) async {
      const deviceChannel = MethodChannel('church_portal/device');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(deviceChannel, (call) async {
        if (call.method == 'getDiagnostics') {
          return <String, dynamic>{
            'manufacturer': 'Xiaomi',
            'brand': 'Redmi',
            'isIgnoringBatteryOptimizations': true,
            'canScheduleExactAlarms': true,
            'notificationsAllowed': true,
          };
        }
        return null;
      });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(deviceChannel, null),
      );

      final handle = tester.ensureSemantics();
      try {
        tester.view.physicalSize = const Size(1000, 3200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              repositoryProvider.overrideWithValue(SeedRepository(_seedData)),
              featuresStreamProvider.overrideWith((_) => Stream.value(FeatureSettings.defaults)),
              localeProvider.overrideWith(() => _FixedLocale(const Locale('ar'))),
            ],
            child: _wrapApp(locale: const Locale('ar'), home: const Scaffold(body: NotificationHealthPage(isWeb: false))),
          ),
        );
        await tester.pumpAndSettle();

        final tile = find.byType(ExpansionTile).first;
        await tester.ensureVisible(tile);
        final collapsedSem = tester.getSemantics(tile).toStringDeep();
        expect(<String, Object?>{
          'hasArabicState': collapsedSem.contains('مصغَّر'),
          'tapHint': _findTapHint(tester, tile),
          'hasNoEnglish': !collapsedSem.contains('Expand') && !collapsedSem.contains('Collapsed'),
        }, <String, Object?>{
          'hasArabicState': true,
          'tapHint': 'وسِّع المربّع لعرض مزيد من التفاصيل.',
          'hasNoEnglish': true,
        });

        await tester.tap(tile);
        await tester.pumpAndSettle();
        final expandedSem = tester.getSemantics(tile).toStringDeep();
        expect(<String, Object?>{
          'hasArabicState': expandedSem.contains('موسَّع'),
          'tapHint': _findTapHint(tester, tile),
          'hasNoEnglish': !expandedSem.contains('Collapse') && !expandedSem.contains('Expanded'),
        }, <String, Object?>{
          'hasArabicState': true,
          'tapHint': 'تصغير',
          'hasNoEnglish': true,
        });
      } finally {
        handle.dispose();
      }
    });
  });
}
