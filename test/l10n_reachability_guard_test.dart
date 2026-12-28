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

const _uiOrCorePrefixes = ['lib/ui/', 'lib/core/'];
const _dynamicKeyPrefixes = ['opt_', 'accent_'];

final _tableDeclRe = RegExp(
  r'const Map<String, List<String>> (\w+)\s*=\s*\{(.*?)\n\};',
  dotAll: true,
);
final _tableKeyRe = RegExp(r"^\s*'([^']+)':\s*\[", multiLine: true);

bool _isUiOrCorePath(String path) {
  if (path == 'lib/router.dart') return true;
  return _uiOrCorePrefixes.any(path.startsWith);
}

bool _isDynamicPrefixKey(String key) => _dynamicKeyPrefixes.any(key.startsWith);

Map<String, String> _parseStringTable(String source, String mapName) {
  final re = RegExp('const Map<String, List<String>> $mapName\\s*=\\s*\\{(.*?)\\n\\};', dotAll: true);
  final match = re.firstMatch(source);
  if (match == null) return const {};
  final body = match.group(1)!;
  return {
    for (final km in _tableKeyRe.allMatches(body)) km.group(1)!: km.group(0)!,
  };
}

List<File> _allDartFiles(String root) => Directory(root)
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart'))
    .toList()
  ..sort((a, b) => a.path.compareTo(b.path));

List<String> _findTableDuplicates(
  String filePath,
  String tableName,
  String body,
  Set<String> mainTableKeys,
) =>
    _tableKeyRe
        .allMatches(body)
        .map((km) => km.group(1)!)
        .where(mainTableKeys.contains)
        .map((k) => '$filePath:$tableName -> $k')
        .toList();

List<String> _findFileDuplicates(
  String filePath,
  String source,
  Set<String> mainTableKeys,
) {
  final duplicates = <String>[];
  for (final m in _tableDeclRe.allMatches(source)) {
    duplicates.addAll(_findTableDuplicates(filePath, m.group(1)!, m.group(2)!, mainTableKeys));
  }
  return duplicates;
}

bool _fileReferencesKey(String path, String source, String escaped, RegExp literalRe) {
  if (!literalRe.hasMatch(source)) return false;
  if (_isUiOrCorePath(path)) return true;
  final trCallRe = RegExp('(?:\\.tr|trOrNull|LocalizedMessage)\\s*\\(\\s*[\'"]$escaped[\'"]');
  return trCallRe.hasMatch(source);
}

bool _isKeyReachable(String key, String l10nAfterMap, Map<String, String> libContents) {
  if (_isDynamicPrefixKey(key)) return true;
  final escaped = RegExp.escape(key);
  final literalRe = RegExp('[\'"]$escaped[\'"]');
  if (literalRe.hasMatch(l10nAfterMap)) return true;
  return libContents.entries.any((e) => _fileReferencesKey(e.key, e.value, escaped, literalRe));
}

List<String> _matchingUiFiles(RegExp literalRe, Map<String, String> libContents) =>
    libContents.entries
        .where((e) => _isUiOrCorePath(e.key))
        .where((e) => literalRe.hasMatch(e.value))
        .map((e) => e.key)
        .toList();

String? _adminOnlyKeyViolation(String key, String l10nAfterMap, Map<String, String> libContents) {
  if (_isDynamicPrefixKey(key)) return null;
  final literalRe = RegExp('[\'"]${RegExp.escape(key)}[\'"]');
  if (literalRe.hasMatch(l10nAfterMap)) return null;
  final uiFiles = _matchingUiFiles(literalRe, libContents);
  if (uiFiles.isEmpty) return null;
  if (!uiFiles.every((p) => p.startsWith('lib/ui/admin/'))) return null;
  return '$key (${uiFiles.join(', ')})';
}

List<String> _findRawKeyLeaks(WidgetTester tester, Set<String> allChunkKeys) =>
    tester
        .widgetList<Text>(find.byType(Text))
        .map((w) => w.data?.trim())
        .whereType<String>()
        .where(allChunkKeys.contains)
        .toList();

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
      for (final entry in libContents.entries.where((e) => e.key.startsWith('lib/ui/'))) {
        duplicates.addAll(_findFileDuplicates(entry.key, entry.value, mainTableKeys));
      }
      expect(duplicates, isEmpty, reason: 'Keys in _strings must not be duplicated in deferred chunk tables');
    });

    test('zero dead keys in lib/core/l10n.dart _strings', () {
      final dead = mainTableKeys
          .where((key) => !_isKeyReachable(key, l10nAfterMap, libContents))
          .toList();
      expect(dead, isEmpty, reason: 'Dead l10n keys with no UI/l10n caller must not remain in lib/core/l10n.dart');
    });

    test('zero admin-only keys remain in lib/core/l10n.dart _strings', () {
      final adminOnly = mainTableKeys
          .map((key) => _adminOnlyKeyViolation(key, l10nAfterMap, libContents))
          .whereType<String>()
          .toList();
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

        final rawKeyLeaks = _findRawKeyLeaks(tester, allChunkKeys);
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
