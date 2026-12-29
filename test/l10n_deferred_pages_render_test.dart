import 'dart:convert';
import 'dart:io';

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
import 'package:church_portal/ui/pages/contact_form_fields.dart';
import 'package:church_portal/ui/pages/contact_info_column.dart';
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

const _donationBlock = PageBlock(
  type: BlockTypes.donation,
  textAr: 'بيانات التبرع',
  textEn: 'Donation info',
  url: 'بنك مصر\x1e123456\x1eEG001234',
);

final _allChunkKeys = <String>{
  ...contactPageStrings.keys,
  ...contactInfoColumnStrings.keys,
  ...contactFormFieldsStrings.keys,
  ...massSchedulePageStrings.keys,
  ...itemDetailPageStrings.keys,
  ...customPageStrings.keys,
  ...installBannerStrings.keys,
  ...readingsPageStrings.keys,
  ...donationsPageStrings.keys,
  ...notificationsPageStrings.keys,
  ...adminStrings.keys,
  ...assistantPageStrings.keys,
};

SeedData _loadSeedData() {
  final raw = File('assets/seed/seed.json').readAsStringSync();
  return SeedData(jsonDecode(raw) as Map<String, dynamic>);
}

List<String> _findRawKeyLeaks(WidgetTester tester) => {
      ...tester
          .widgetList<Text>(find.byType(Text))
          .map((w) => w.data?.trim())
          .whereType<String>()
          .where(_allChunkKeys.contains),
      for (final tf in tester.widgetList<TextField>(find.byType(TextField))) ...[
        if (tf.decoration?.labelText case final label? when _allChunkKeys.contains(label.trim())) label.trim(),
        if (tf.decoration?.hintText case final hint? when _allChunkKeys.contains(hint.trim())) hint.trim(),
      ],
    }.toList();

Future<void> _pumpAndVerifyNoRawKeys(
  WidgetTester tester,
  SeedData seed,
  Widget page,
  Locale locale,
) async {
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

  expect(
    _findRawKeyLeaks(tester),
    isEmpty,
    reason: 'Raw translation keys leaked in ${page.runtimeType} ($locale)',
  );
}

List<Widget> _deferredPages() => const [
      ContactPage(),
      MassSchedulePage(),
      DonationsPage(),
      ReadingsPage(dateIso: '2026-04-01'),
      NotificationsPage(),
      AdminPage(),
      AssistantPage(),
      DonationInfoCard(block: _donationBlock),
    ];

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
  });

  // Runs in its own isolate so the global l10n chunk registry starts empty,
  // ensuring each deferred page self-registers its string table before build.
  testWidgets('deferred pages self-register strings and render in AR and EN without raw keys', (tester) async {
    final seed = _loadSeedData();
    for (final locale in const [Locale('ar'), Locale('en')]) {
      for (final page in _deferredPages()) {
        await _pumpAndVerifyNoRawKeys(tester, seed, page, locale);
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('_findRawKeyLeaks detects raw translation keys on TextField labels and hints (#18)', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: TextField(
            decoration: InputDecoration(
              labelText: 'askInputLabel',
              hintText: 'askHint',
            ),
          ),
        ),
      ),
    );
    expect(_findRawKeyLeaks(tester), ['askInputLabel', 'askHint']);
  });
}
