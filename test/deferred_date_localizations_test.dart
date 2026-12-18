import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/unsaved_guard.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/widgets/deferred_date_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _fixedNow = DateTime.utc(2026, 11, 10, 10);
late SeedData _seedData;

class _FixedLocale extends LocaleNotifier {
  final Locale value;
  _FixedLocale(this.value);
  @override
  Locale build() => value;
}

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
}
