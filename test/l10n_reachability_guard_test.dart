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

final _mainTableRe = RegExp(
  r'const Map<String, List<String>> _strings\s*=\s*\{(.*?)\n\};',
  dotAll: true,
);
final _tableDeclRe = RegExp(
  r'const Map<String, List<String>> (\w+)\s*=\s*\{(.*?)\n\};',
  dotAll: true,
);
final _tableKeyRe = RegExp(r"^\s*'([^']+)':\s*\[", multiLine: true);

class _SourceFile {
  final String path;
  final String content;

  const _SourceFile(this.path, this.content);

  bool get isUi => path.startsWith('lib/ui/');
  bool get isAdmin => path.startsWith('lib/ui/admin/');
  bool get isUiOrCore => path == 'lib/router.dart' || _uiOrCorePrefixes.any(path.startsWith);
}

class _KeyMatcher {
  final String key;
  final RegExp literalRe;
  final RegExp trCallRe;

  _KeyMatcher(this.key)
      : literalRe = RegExp('[\'"]${RegExp.escape(key)}[\'"]'),
        trCallRe = RegExp('(?:\\.tr|trOrNull|LocalizedMessage)\\s*\\(\\s*[\'"]${RegExp.escape(key)}[\'"]');

  bool get isDynamicPrefix => _dynamicKeyPrefixes.any(key.startsWith);
}

class _L10nGuardWorkspace {
  final Set<String> mainTableKeys;
  final String l10nAfterMap;
  final List<_SourceFile> libFiles;

  const _L10nGuardWorkspace({
    required this.mainTableKeys,
    required this.l10nAfterMap,
    required this.libFiles,
  });

  factory _L10nGuardWorkspace.load() {
    final l10nSource = File('lib/core/l10n.dart').readAsStringSync();
    final match = _mainTableRe.firstMatch(l10nSource);
    final body = match?.group(1) ?? '';
    final mainTableKeys = _tableKeyRe.allMatches(body).map((m) => m.group(1)!).toSet();
    final l10nAfterMap = l10nSource.substring(l10nSource.indexOf('\n};') + 3);
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .map((f) => _SourceFile(f.path.replaceAll('\\', '/'), f.readAsStringSync()))
        .where((f) => f.path != 'lib/core/l10n.dart')
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    return _L10nGuardWorkspace(
      mainTableKeys: mainTableKeys,
      l10nAfterMap: l10nAfterMap,
      libFiles: files,
    );
  }

  List<String> findDuplicates() {
    final duplicates = <String>[];
    for (final file in libFiles.where((f) => f.isUi)) {
      duplicates.addAll(_findFileDuplicates(file));
    }
    return duplicates;
  }

  List<String> _findFileDuplicates(_SourceFile file) {
    final duplicates = <String>[];
    for (final match in _tableDeclRe.allMatches(file.content)) {
      duplicates.addAll(_findTableDuplicates(file, match));
    }
    return duplicates;
  }

  List<String> _findTableDuplicates(_SourceFile file, RegExpMatch match) {
    final tableName = match.group(1)!;
    final body = match.group(2)!;
    return _tableKeyRe
        .allMatches(body)
        .map((km) => km.group(1)!)
        .where(mainTableKeys.contains)
        .map((k) => '${file.path}:$tableName -> $k')
        .toList();
  }

  List<String> findDeadKeys() => mainTableKeys
      .map(_KeyMatcher.new)
      .where((matcher) => !_isKeyReachable(matcher))
      .map((matcher) => matcher.key)
      .toList();

  bool _isKeyReachable(_KeyMatcher matcher) {
    if (matcher.isDynamicPrefix) return true;
    if (matcher.literalRe.hasMatch(l10nAfterMap)) return true;
    return libFiles.any((file) => _fileReferencesKey(file, matcher));
  }

  bool _fileReferencesKey(_SourceFile file, _KeyMatcher matcher) {
    if (!matcher.literalRe.hasMatch(file.content)) return false;
    if (file.isUiOrCore) return true;
    return matcher.trCallRe.hasMatch(file.content);
  }

  List<String> findAdminOnlyKeys() => mainTableKeys
      .map(_KeyMatcher.new)
      .map(_adminOnlyViolation)
      .whereType<String>()
      .toList();

  List<_SourceFile> _matchingUiFiles(_KeyMatcher matcher) => libFiles
      .where((file) => file.isUiOrCore)
      .where((file) => matcher.literalRe.hasMatch(file.content))
      .toList();

  String? _adminOnlyViolation(_KeyMatcher matcher) {
    if (matcher.isDynamicPrefix) return null;
    if (matcher.literalRe.hasMatch(l10nAfterMap)) return null;
    final uiFiles = _matchingUiFiles(matcher);
    if (uiFiles.isEmpty) return null;
    if (!uiFiles.every((file) => file.isAdmin)) return null;
    final paths = uiFiles.map((file) => file.path).join(', ');
    return '${matcher.key} ($paths)';
  }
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
    final workspace = _L10nGuardWorkspace.load();

    test('zero duplicate keys between _strings and any deferred chunk table', () {
      expect(
        workspace.findDuplicates(),
        isEmpty,
        reason: 'Keys in _strings must not be duplicated in deferred chunk tables',
      );
    });

    test('zero dead keys in lib/core/l10n.dart _strings', () {
      expect(
        workspace.findDeadKeys(),
        isEmpty,
        reason: 'Dead l10n keys with no UI/l10n caller must not remain in lib/core/l10n.dart',
      );
    });

    test('zero admin-only keys remain in lib/core/l10n.dart _strings', () {
      expect(
        workspace.findAdminOnlyKeys(),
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
