import 'package:church_portal/core/date_localizations.dart';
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

import 'notifications_page_widget_test.dart' show FakeTestInstallEnv, FakeTestPushEnv;

final _fixedNow = DateTime.utc(2026, 11, 10, 10);
late SeedData _seedData;

class _FixedLocale extends LocaleNotifier {
  final Locale value;
  _FixedLocale(this.value);
  @override
  Locale build() => value;
}

class _StubRemindersNotifier extends UserRemindersNotifier {
  @override
  List<Reminder> build() => const [];
}

void _installDeviceDiagnosticsMock() {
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

  final hasScope = find.byType(DeferredDateLocalizationsScope).evaluate().length == 1;

  final dateField = find.byKey(const Key('preferredDate'));
  await tester.ensureVisible(dateField);
  await tester.tap(dateField);
  await tester.pumpAndSettle();
  final hasDateDialog = find.byType(DatePickerDialog).evaluate().length == 1;

  final dialogLoc = MaterialLocalizations.of(tester.element(find.byType(DatePickerDialog)));
  final hasExpectedIntl = locale.languageCode == 'ar'
      ? dialogLoc is MaterialLocalizationAr
      : dialogLoc is MaterialLocalizationEn;
  await tester.tap(find.text(dialogLoc.cancelButtonLabel));
  await tester.pumpAndSettle();

  final timeField = find.byKey(const Key('preferredTime'));
  await tester.ensureVisible(timeField);
  await tester.tap(timeField);
  await tester.pumpAndSettle();
  final hasTimeDialog = find.byType(TimePickerDialog).evaluate().length == 1;
  await tester.tap(find.text(dialogLoc.cancelButtonLabel));
  await tester.pumpAndSettle();

  expect(<String, bool>{
    'hasScope': hasScope,
    'hasDateDialog': hasDateDialog,
    'hasExpectedIntl': hasExpectedIntl,
    'hasTimeDialog': hasTimeDialog,
  }, <String, bool>{
    'hasScope': true,
    'hasDateDialog': true,
    'hasExpectedIntl': true,
    'hasTimeDialog': true,
  });
}

void _pushAdminPickerProbe(BuildContext adminCtx) {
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

  final hasScope = find.byType(DeferredDateLocalizationsScope).evaluate().length == 1;
  final adminCtx = tester.element(find.byType(Scaffold));
  final adminLoc = MaterialLocalizations.of(adminCtx);
  final hasExpectedIntl = locale.languageCode == 'ar'
      ? adminLoc is MaterialLocalizationAr
      : adminLoc is MaterialLocalizationEn;

  _pushAdminPickerProbe(adminCtx);
  await tester.pumpAndSettle();

  await tester.tap(find.text('admin-date'));
  await tester.pumpAndSettle();
  final hasDateDialog = find.byType(DatePickerDialog).evaluate().length == 1;
  await tester.tap(find.text(adminLoc.cancelButtonLabel));
  await tester.pumpAndSettle();

  await tester.tap(find.text('admin-time'));
  await tester.pumpAndSettle();
  final hasTimeDialog = find.byType(TimePickerDialog).evaluate().length == 1;
  final hasPeriod = find
      .descendant(
        of: find.byType(TimePickerDialog),
        matching: find.text(locale.languageCode == 'ar' ? 'ص' : 'AM'),
      )
      .evaluate()
      .isNotEmpty;

  expect(<String, bool>{
    'hasScope': hasScope,
    'hasExpectedIntl': hasExpectedIntl,
    'hasDateDialog': hasDateDialog,
    'hasTimeDialog': hasTimeDialog,
    'hasPeriod': hasPeriod,
  }, <String, bool>{
    'hasScope': true,
    'hasExpectedIntl': true,
    'hasDateDialog': true,
    'hasTimeDialog': true,
    'hasPeriod': true,
  });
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
        'dec0': '0',
        'dec12': '12',
        'dec1234': '1,234',
        'hour12': '7',
        'hour24': '07',
        'min05': '05',
        'time': '10:05 م',
        'scrim': 'إغلاق "بطاقة سفلية"',
        'tab': 'علامة التبويب 1 من 3',
        'rem0': 'لا أحرف متبقية',
        'rem1': 'حرف واحد متبقٍ',
        'rem2': 'حرفان (2) متبقيان',
        'rem5': '5 أحرف متبقية',
        'rem12': '12 حرفًا متبقيًا',
        'rem100': '100 حرف متبقٍ',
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
            featuresStreamProvider.overrideWithStream((_) => Stream.value(FeatureSettings.defaults)),
            pushSettingsProvider.overrideWithValue(const PushSettings(enabled: true, offered: [NotifyType.announcements])),
            pushEnvProvider.overrideWithValue(FakeTestPushEnv(permission: 'granted')),
            installEnvProvider.overrideWithValue(FakeTestInstallEnv()),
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
        'hasWesternHour10': texts.contains('10'),
        'hasWesternMin00': texts.contains('00'),
        'hasArabicPm': texts.contains('م'),
        'hasArabicHelp': texts.contains('اختيار الوقت'),
        'hasNoEasternHour10': !texts.contains('١٠'),
        'hasNoEasternMin00': !texts.contains('٠٠'),
      }, <String, bool>{
        'hasWesternHour10': true,
        'hasWesternMin00': true,
        'hasArabicPm': true,
        'hasArabicHelp': true,
        'hasNoEasternHour10': true,
        'hasNoEasternMin00': true,
      });
    });

    testWidgets('NotificationHealthPage ExpansionTile semantics are Arabic in Locale(ar)', (tester) async {
      _installDeviceDiagnosticsMock();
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
              featuresStreamProvider.overrideWithStream((_) => Stream.value(FeatureSettings.defaults)),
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
