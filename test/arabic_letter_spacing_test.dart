import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/occasion_theme.dart';
import 'package:church_portal/domain/typography.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/home_page.dart' show PhoneRow;
import 'package:church_portal/ui/widgets/common.dart' show Footer;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Map<String, TextStyle?> _allTextStyles(TextTheme t) => {
      'displayLarge': t.displayLarge,
      'displayMedium': t.displayMedium,
      'displaySmall': t.displaySmall,
      'headlineLarge': t.headlineLarge,
      'headlineMedium': t.headlineMedium,
      'headlineSmall': t.headlineSmall,
      'titleLarge': t.titleLarge,
      'titleMedium': t.titleMedium,
      'titleSmall': t.titleSmall,
      'bodyLarge': t.bodyLarge,
      'bodyMedium': t.bodyMedium,
      'bodySmall': t.bodySmall,
      'labelLarge': t.labelLarge,
      'labelMedium': t.labelMedium,
      'labelSmall': t.labelSmall,
    };

const _englishMaterial3LetterSpacing = <String, double>{
  'displayLarge': -0.25,
  'displayMedium': 0.0,
  'displaySmall': 0.0,
  'headlineLarge': 0.0,
  'headlineMedium': 0.0,
  'headlineSmall': 0.0,
  'titleLarge': 0.0,
  'titleMedium': 0.15,
  'titleSmall': 0.1,
  'bodyLarge': 0.5,
  'bodyMedium': 0.25,
  'bodySmall': 0.4,
  'labelLarge': 0.1,
  'labelMedium': 0.5,
  'labelSmall': 0.5,
};

void _registerPureRuleTests() {
  test('shouldZeroLetterSpacing matches Arabic codes and ignores others', () {
    const cases = <String, bool>{
      'ar': true,
      'AR': true,
      ' ar ': true,
      'ar-EG': true,
      'ar_EG': true,
      'en': false,
      'en-US': false,
      'fr': false,
      'arm': false,
      '': false,
    };
    for (final entry in cases.entries) {
      expect(shouldZeroLetterSpacing(entry.key), entry.value, reason: entry.key);
    }
  });
}

void _expectAllLetterSpacing(TextTheme textTheme, double? expected, String label) {
  for (final entry in _allTextStyles(textTheme).entries) {
    expect(entry.value?.letterSpacing, expected, reason: '$label.${entry.key}');
  }
}

void _registerThemeBuilderTests() {
  test('buildTheme zeroes letterSpacing on all 15 styles for Arabic', () {
    final tall = Typography.material2021().tall;
    for (final key in ThemePresets.occasions) {
      final raw = buildTheme(const Locale('ar'), palette: ThemePresets.palettes[key]!, key: key);
      _expectAllLetterSpacing(raw.textTheme, 0.0, 'raw.$key');
      _expectAllLetterSpacing(ThemeData.localize(raw, tall).textTheme, 0.0, 'localized.$key');
      expect((raw.textTheme.bodyLarge?.height, raw.textTheme.bodyMedium?.height), (1.75, 1.7));
    }
  });

  test('buildTheme preserves Material 3 letterSpacing on all 15 styles for English', () {
    final raw = buildTheme(const Locale('en'));
    _expectAllLetterSpacing(raw.textTheme, null, 'raw.en');
    final localized = ThemeData.localize(raw, Typography.material2021().englishLike);
    final styles = _allTextStyles(localized.textTheme);
    for (final entry in _englishMaterial3LetterSpacing.entries) {
      expect(styles[entry.key]?.letterSpacing, entry.value, reason: entry.key);
    }
    expect((raw.textTheme.bodyLarge?.height, raw.textTheme.bodyMedium?.height), (1.75, 1.7));
  });
}

Future<void> _pumpLocalized(WidgetTester tester, Locale locale, Widget child) async {
  final seed = SeedData(const {
    'settings': {
      'church': {
        'nameAr': 'كنيسة القديسين مكسيموس ودوماديوس',
        'nameEn': 'Church of Saints Maximus & Domadius',
        'phones': [
          {'labelAr': 'مكتب الكنيسة', 'labelEn': 'Church office', 'number': '01001234567'},
        ],
      },
      'features': {},
    },
  });
  await tester.pumpWidget(ProviderScope(
    overrides: [repositoryProvider.overrideWithValue(SeedRepository(seed))],
    child: MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: appLocalizationsDelegates,
      theme: buildTheme(locale),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  ));
  await tester.pumpAndSettle();
}

void _registerWidgetTests() {
  testWidgets('localized MaterialApp keeps zero Arabic letterSpacing and LTR phone overrides', (tester) async {
    const phone = PhoneEntry(labelAr: 'مكتب الكنيسة', labelEn: 'Church office', number: '01001234567');
    TextTheme? captured;
    TextStyle? capturedDefault;
    await _pumpLocalized(
      tester,
      const Locale('ar'),
      Builder(builder: (context) {
        captured = Theme.of(context).textTheme;
        capturedDefault = DefaultTextStyle.of(context).style;
        return const Column(children: [
          Text('مواعيد القداسات'),
          PhoneRow(phone: phone),
          Footer(),
        ]);
      }),
    );

    for (final entry in _allTextStyles(captured!).entries) {
      expect(entry.value?.letterSpacing, 0.0, reason: 'localized ar ${entry.key}');
    }
    expect(capturedDefault?.letterSpacing, 0.0);

    final phoneRowText = tester.widget<Text>(find.descendant(of: find.byType(PhoneRow), matching: find.text('01001234567')));
    final footerPhoneText = tester.widget<Text>(find.descendant(of: find.byKey(const Key('footerPhone-01001234567')), matching: find.text('01001234567')));
    expect((phoneRowText.style?.letterSpacing, footerPhoneText.style?.letterSpacing), (0.5, 0.4));
  });

  testWidgets('localized MaterialApp preserves English Material 3 letterSpacing and LTR phone overrides', (tester) async {
    const phone = PhoneEntry(labelAr: 'مكتب الكنيسة', labelEn: 'Church office', number: '01001234567');
    TextTheme? captured;
    await _pumpLocalized(
      tester,
      const Locale('en'),
      Builder(builder: (context) {
        captured = Theme.of(context).textTheme;
        return const Column(children: [
          Text('Mass Schedule'),
          PhoneRow(phone: phone),
          Footer(),
        ]);
      }),
    );

    for (final entry in _englishMaterial3LetterSpacing.entries) {
      expect(_allTextStyles(captured!)[entry.key]?.letterSpacing, entry.value, reason: 'localized en ${entry.key}');
    }
    final phoneRowText = tester.widget<Text>(find.descendant(of: find.byType(PhoneRow), matching: find.text('01001234567')));
    final footerPhoneText = tester.widget<Text>(find.descendant(of: find.byKey(const Key('footerPhone-01001234567')), matching: find.text('01001234567')));
    expect((phoneRowText.style?.letterSpacing, footerPhoneText.style?.letterSpacing), (0.5, 0.4));
  });
}

void main() {
  _registerPureRuleTests();
  _registerThemeBuilderTests();
  _registerWidgetTests();
}
