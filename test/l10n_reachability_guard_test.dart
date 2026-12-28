import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/l10n.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart' show SeedRepository;
import 'package:church_portal/data/seed_data.dart' show SeedData;
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:church_portal/ui/pages/custom_page.dart';
import 'package:church_portal/ui/pages/donations_page.dart';
import 'package:church_portal/ui/pages/item_detail_page.dart';
import 'package:church_portal/ui/pages/mass_schedule_page.dart';
import 'package:church_portal/ui/pages/notifications_page.dart';
import 'package:church_portal/ui/pages/readings_page.dart';
import 'package:church_portal/ui/widgets/install_banner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Map<String, String> _parseStringTable(String source, String mapName) {
  final re = RegExp('const Map<String, List<String>> $mapName\\s*=\\s*\\{(.*?)\\n\\};', dotAll: true);
  final match = re.firstMatch(source);
  if (match == null) return const {};
  final body = match.group(1)!;
  final out = <String, String>{};
  for (final km in RegExp(r"^\s*'([^']+)':\s*\[", multiLine: true).allMatches(body)) {
    out[km.group(1)!] = km.group(0)!;
  }
  return out;
}

List<File> _allDartFiles(String root) => Directory(root)
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart'))
    .toList()
  ..sort((a, b) => a.path.compareTo(b.path));

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
  });

  group('l10n.dart reachability & duplicate guard (Golden Rule 12)', () {
    final l10nFile = File('lib/core/l10n.dart');
    final l10nSource = l10nFile.readAsStringSync();
    final mainTableKeys = _parseStringTable(l10nSource, '_strings').keys.toSet();
    final l10nAfterMap = l10nSource.substring(l10nSource.indexOf('\n};') + 3);
    final libFiles = _allDartFiles('lib')
        .where((f) => f.path.replaceAll('\\', '/') != 'lib/core/l10n.dart')
        .toList();
    final libContents = <String, String>{
      for (final f in libFiles) f.path.replaceAll('\\', '/'): f.readAsStringSync(),
    };

    test('zero duplicate keys between _strings and any deferred chunk table', () {
      final duplicates = <String>[];
      final tableRe = RegExp(r'const Map<String, List<String>> (\w+)\s*=\s*\{(.*?)\n\};', dotAll: true);
      for (final entry in libContents.entries) {
        if (!entry.key.startsWith('lib/ui/')) continue;
        for (final m in tableRe.allMatches(entry.value)) {
          final tableName = m.group(1)!;
          final body = m.group(2)!;
          for (final km in RegExp(r"^\s*'([^']+)':\s*\[", multiLine: true).allMatches(body)) {
            final k = km.group(1)!;
            if (mainTableKeys.contains(k)) {
              duplicates.add('${entry.key}:$tableName -> $k');
            }
          }
        }
      }
      expect(duplicates, isEmpty, reason: 'Keys in _strings must not be duplicated in deferred chunk tables');
    });

    test('zero dead keys in lib/core/l10n.dart _strings', () {
      final dead = <String>[];
      for (final key in mainTableKeys) {
        // Dynamic prefix keys are resolved via 'opt_$v' / 'accent_$v'.
        if (key.startsWith('opt_') || key.startsWith('accent_')) continue;
        final escaped = RegExp.escape(key);
        final literalRe = RegExp('[\'"]$escaped[\'"]');
        if (literalRe.hasMatch(l10nAfterMap)) continue;
        // Require at least one UI/core/router/state caller (not solely a Firestore field name in models/push/etc.).
        final hasUiOrTrCaller = libContents.entries.any((e) {
          if (!literalRe.hasMatch(e.value)) return false;
          if (e.key.startsWith('lib/ui/') || e.key.startsWith('lib/core/') || e.key == 'lib/router.dart') {
            return true;
          }
          // Domain/state files returning l10n keys directly (e.g. LocalizedMessage / tr).
          return RegExp('(?:\\.tr|trOrNull|LocalizedMessage)\\s*\\(\\s*[\'"]$escaped[\'"]').hasMatch(e.value);
        });
        if (!hasUiOrTrCaller) {
          dead.add(key);
        }
      }
      expect(dead, isEmpty, reason: 'Dead l10n keys with no UI/l10n caller must not remain in lib/core/l10n.dart');
    });

    test('zero admin-only keys remain in lib/core/l10n.dart _strings', () {
      final adminOnly = <String>[];
      for (final key in mainTableKeys) {
        if (key.startsWith('opt_') || key.startsWith('accent_')) continue;
        final escaped = RegExp.escape(key);
        final literalRe = RegExp('[\'"]$escaped[\'"]');
        if (literalRe.hasMatch(l10nAfterMap)) continue;
        final uiFiles = libContents.entries
            .where((e) =>
                (e.key.startsWith('lib/ui/') || e.key.startsWith('lib/core/') || e.key == 'lib/router.dart') &&
                literalRe.hasMatch(e.value))
            .map((e) => e.key)
            .toList();
        if (uiFiles.isNotEmpty && uiFiles.every((p) => p.startsWith('lib/ui/admin/'))) {
          adminOnly.add('$key (${uiFiles.join(', ')})');
        }
      }
      expect(
        adminOnly,
        isEmpty,
        reason: 'Admin-only keys belong in lib/ui/admin/admin_strings.dart, not lib/core/l10n.dart',
      );
    });
  });

  group('Moved deferred string tables resolve cleanly in AR and EN', () {
    Future<void> verifyTableResolved(
      WidgetTester tester,
      Map<String, List<String>> table,
      Locale locale,
    ) async {
      registerStrings(table);
      late BuildContext captured;
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Builder(builder: (context) {
            captured = context;
            return const SizedBox.shrink();
          }),
        ),
      );
      for (final entry in table.entries) {
        final resolved = captured.tr(entry.key);
        final expected = locale.languageCode == 'ar' ? entry.value[0] : entry.value[1];
        expect(captured.trOrNull(entry.key), expected, reason: 'Key ${entry.key} missing in ${locale.languageCode}');
        expect(resolved, expected, reason: 'Key ${entry.key} failed in ${locale.languageCode}');
      }
    }

    for (final locale in const [Locale('ar'), Locale('en')]) {
      testWidgets('all extracted chunk tables resolve in ${locale.languageCode}', (tester) async {
        await verifyTableResolved(tester, contactPageStrings, locale);
        await verifyTableResolved(tester, massSchedulePageStrings, locale);
        await verifyTableResolved(tester, itemDetailPageStrings, locale);
        await verifyTableResolved(tester, customPageStrings, locale);
        await verifyTableResolved(tester, installBannerStrings, locale);
        await verifyTableResolved(tester, readingsPageStrings, locale);
        await verifyTableResolved(tester, donationsPageStrings, locale);
        await verifyTableResolved(tester, notificationsPageStrings, locale);
        await verifyTableResolved(tester, adminStrings, locale);
      });
    }

    testWidgets('deferred pages render in AR and EN without leaking raw translation keys', (tester) async {
      final seed = SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);
      final allChunkKeys = <String>{
        ...contactPageStrings.keys,
        ...massSchedulePageStrings.keys,
        ...itemDetailPageStrings.keys,
        ...customPageStrings.keys,
        ...installBannerStrings.keys,
        ...readingsPageStrings.keys,
        ...donationsPageStrings.keys,
        ...notificationsPageStrings.keys,
        ...adminStrings.keys,
      };

      Future<void> pumpAndCheckNoRawKeys(Widget page, Locale locale) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              repositoryProvider.overrideWithValue(SeedRepository(seed)),
              featuresProvider.overrideWithValue(FeatureSettings.defaults),
            ],
            child: MaterialApp(
              locale: locale,
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: buildTheme(locale),
              home: Scaffold(body: page),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final rawKeyLeaks = <String>[];
        for (final w in tester.widgetList<Text>(find.byType(Text))) {
          final data = w.data?.trim();
          if (data != null && data.isNotEmpty && allChunkKeys.contains(data)) {
            rawKeyLeaks.add(data);
          }
        }
        expect(rawKeyLeaks, isEmpty, reason: 'Raw translation keys leaked in ${page.runtimeType} ($locale)');
      }

      const donationBlock = PageBlock(
        type: BlockTypes.donation,
        textAr: 'بيانات التبرع',
        textEn: 'Donation info',
        url: 'بنك مصر\x1e123456\x1eEG001234',
      );

      for (final locale in const [Locale('ar'), Locale('en')]) {
        await pumpAndCheckNoRawKeys(const ContactPage(), locale);
        await pumpAndCheckNoRawKeys(const MassSchedulePage(), locale);
        await pumpAndCheckNoRawKeys(const DonationsPage(), locale);
        await pumpAndCheckNoRawKeys(const ReadingsPage(dateIso: '2026-04-01'), locale);
        await pumpAndCheckNoRawKeys(const NotificationsPage(), locale);
        await pumpAndCheckNoRawKeys(const AdminPage(), locale);
        await pumpAndCheckNoRawKeys(const AssistantPage(), locale);
        await pumpAndCheckNoRawKeys(const DonationInfoCard(block: donationBlock), locale);
      }
      // Dispose pending timers cleanly
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}
