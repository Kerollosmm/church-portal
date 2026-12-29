import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/occasion_theme.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/widgets/common.dart';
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

const _expectedEnglishMaterial3Spacing = <String, double>{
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

void _registerDomainTests() {
  test('localeNeedsZeroLetterSpacing matches Arabic tags only', () {
    const cases = <(String, bool)>[
      ('ar', true),
      ('AR', true),
      (' ar ', true),
      ('ar-EG', true),
      ('ar_EG', true),
      ('en', false),
      ('en-US', false),
      ('fr', false),
      ('arx', false),
      ('', false),
    ];
    for (final (code, expected) in cases) {
      expect(localeNeedsZeroLetterSpacing(code), expected, reason: 'code="$code"');
    }
  });
}

void _registerThemeBuilderTests() {
  test('buildTheme zeroes letterSpacing on all 15 styles for Arabic', () {
    for (final key in const [ThemePresets.goldenHour, ThemePresets.holyWeek]) {
      final theme = buildTheme(const Locale('ar'), palette: ThemePresets.palettes[key]!, key: key);
      for (final entry in _allTextStyles(theme.textTheme).entries) {
        expect(entry.value?.letterSpacing, 0.0, reason: '$key textTheme.${entry.key}');
      }
      for (final entry in _allTextStyles(theme.primaryTextTheme).entries) {
        expect(entry.value?.letterSpacing, 0.0, reason: '$key primaryTextTheme.${entry.key}');
      }
    }
  });

  test('buildTheme preserves Material 3 letterSpacing for English and metrics for Arabic', () {
    final enLocalized = ThemeData.localize(buildTheme(const Locale('en')), Typography.material2021().englishLike);
    final arLocalized = ThemeData.localize(buildTheme(const Locale('ar')), Typography.material2021().tall);
    final enStyles = _allTextStyles(enLocalized.textTheme);
    final arStyles = _allTextStyles(arLocalized.textTheme);

    for (final entry in _expectedEnglishMaterial3Spacing.entries) {
      final en = enStyles[entry.key]!;
      final ar = arStyles[entry.key]!;
      expect(en.letterSpacing, entry.value, reason: 'en.${entry.key} letterSpacing');
      expect(ar.letterSpacing, 0.0, reason: 'ar.${entry.key} letterSpacing');
      expect(ar.fontFamily, en.fontFamily, reason: '${entry.key} fontFamily');
      expect(ar.fontWeight, en.fontWeight, reason: '${entry.key} fontWeight');
    }
  });
}

Future<ThemeData> _pumpLocalizedTheme(WidgetTester tester, Locale locale) async {
  late ThemeData effectiveTheme;
  await tester.pumpWidget(
    MaterialApp(
      key: ValueKey(locale.languageCode),
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: appLocalizationsDelegates,
      theme: buildTheme(locale),
      home: Builder(
        builder: (context) {
          effectiveTheme = Theme.of(context);
          return Column(
            children: [
              Text('عنوان', style: effectiveTheme.textTheme.displayLarge),
              Text('نص تجريبي', style: effectiveTheme.textTheme.bodyMedium),
              Text('وسم', style: effectiveTheme.textTheme.labelMedium),
            ],
          );
        },
      ),
    ),
  );
  return effectiveTheme;
}

void _registerLocalizedThemeWidgetTests() {
  testWidgets('localized MaterialApp theme keeps zero Arabic spacing and M3 English spacing', (tester) async {
    final arTheme = await _pumpLocalizedTheme(tester, const Locale('ar'));
    for (final entry in _allTextStyles(arTheme.textTheme).entries) {
      expect(entry.value?.letterSpacing, 0.0, reason: 'localized ar.${entry.key}');
    }
    final arBody = tester.widget<Text>(find.text('نص تجريبي'));
    expect(arBody.style?.letterSpacing, 0.0);

    final enTheme = await _pumpLocalizedTheme(tester, const Locale('en'));
    for (final entry in _expectedEnglishMaterial3Spacing.entries) {
      expect(_allTextStyles(enTheme.textTheme)[entry.key]?.letterSpacing, entry.value,
          reason: 'localized en.${entry.key}');
    }
  });
}

void _registerPhoneSpacingTests() {
  testWidgets('LTR phone number widgets keep explicit letterSpacing in Arabic and English', (tester) async {
    const phone = PhoneEntry(labelAr: 'مكتب الكنيسة', labelEn: 'Church office', number: '01001234567', isMobile: true);
    const settings = ChurchSettings(
      nameAr: 'الكنيسة',
      nameEn: 'Church',
      addressAr: 'الإسكندرية',
      addressEn: 'Alexandria',
      phones: [phone],
    );
    final seed = SeedData(const {});
    for (final locale in const [Locale('ar'), Locale('en')]) {
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey('phone-${locale.languageCode}'),
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(seed)),
            settingsProvider.overrideWithStream((_) => Stream.value(settings)),
            featuresProvider.overrideWithValue(const FeatureSettings()),
            featuresReadyProvider.overrideWithValue(true),
          ],
          child: MaterialApp(
            locale: locale,
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: appLocalizationsDelegates,
            theme: buildTheme(locale),
            home: const Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    PhoneRow(phone: phone),
                    Footer(),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final rowText = tester.widget<Text>(find.descendant(of: find.byType(PhoneRow), matching: find.text(phone.number)));
      final footerText = tester.widget<Text>(
        find.descendant(of: find.byKey(Key('footerPhone-${phone.number}')), matching: find.text(phone.number)),
      );
      expect(rowText.style?.letterSpacing, 0.5, reason: '${locale.languageCode} PhoneRow');
      expect(footerText.style?.letterSpacing, 0.4, reason: '${locale.languageCode} Footer phone');
    }
  });
}

void main() {
  _registerDomainTests();
  _registerThemeBuilderTests();
  _registerLocalizedThemeWidgetTests();
  _registerPhoneSpacingTests();
}
