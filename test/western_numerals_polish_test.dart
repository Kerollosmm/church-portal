import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/reminders.dart';
import 'package:church_portal/domain/rules.dart';
import 'package:church_portal/domain/site_search.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/doc_editor.dart' show blockSnippetSummary;
import 'package:church_portal/ui/pages/custom_page.dart' show PageBlockView;
import 'package:church_portal/ui/pages/readings_date_picker.dart';
import 'package:church_portal/ui/widgets/apk_install_guide.dart' show installGuideStrings;
import 'package:church_portal/ui/widgets/image_viewer_dialog.dart';
import 'package:church_portal/ui/widgets/reminder_sheet.dart' show reminderSheetStrings;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _easternDigitsRe = RegExp(r'[\u0660-\u0669\u06F0-\u06F9]');

const _donationStringKeys = {
  'donationMethodsTooMany',
  'donationMethodTooLong',
  'donationMethodInvalidMobile',
  'donationMethodInvalidIban',
};

const _allowedToArabicDigitsFiles = {
  'lib/domain/rules.dart',
  'lib/ui/pages/donations_page.dart',
};

Widget _wrapAr(Widget child) => MaterialApp(
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(const Locale('ar')),
      home: Scaffold(body: child),
    );

void _expectNoEasternDigits(String value, String reason) {
  expect(_easternDigitsRe.hasMatch(value), isFalse, reason: reason);
}

void _expectStringTableWestern(
  Map<String, List<String>> table,
  String tableName, {
  Set<String> skipKeys = const {},
}) {
  final entries = table.entries.where((e) => !skipKeys.contains(e.key));
  for (final entry in entries) {
    _expectNoEasternDigits(entry.value[0], '$tableName[${entry.key}]');
  }
}

void _expectAdminSchemaWestern() {
  final fields = adminCollections.expand(
    (col) => col.fields.map((f) => (colId: col.id, field: f)),
  );
  for (final item in fields) {
    _expectNoEasternDigits(item.field.labelAr, '${item.colId}.${item.field.key}.labelAr');
    _expectNoEasternDigits(item.field.hintAr, '${item.colId}.${item.field.key}.hintAr');
  }
}

List<String> _findNonDonationToArabicDigitsCallers() {
  return Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .map((f) => (file: f, rel: f.path.replaceAll('\\', '/')))
      .where((item) => !_allowedToArabicDigitsFiles.contains(item.rel))
      .where((item) => item.file.readAsStringSync().contains('toArabicDigits'))
      .map((item) => item.rel)
      .toList();
}

void main() {
  group('PR6 polish: remaining displayed numerals emit Western 0-9', () {
    test('domain helpers (leadLabel, placeholderSamplesAr, site search milestone, blockSnippetSummary) emit Western digits', () {
      for (final lead in const [5, 10, 15, 30, 45, 180, 240, 720]) {
        final label = leadLabel(lead, 'ar');
        _expectNoEasternDigits(label, 'leadLabel($lead, ar) = "$label"');
      }
      expect(leadLabel(15, 'ar'), 'قبل 15 دقيقة');
      expect(leadLabel(180, 'ar'), 'قبل 3 ساعات');

      for (final entry in placeholderSamplesAr.entries) {
        _expectNoEasternDigits(
          entry.value,
          'placeholderSamplesAr[${entry.key}] = "${entry.value}"',
        );
      }

      final groups = searchSite(
        '1980',
        const SiteSearchInput(
          features: FeatureSettings.defaults,
          milestones: [
            Milestone(id: 'm1', year: 1980, titleAr: 'تأسيس الكنيسة', titleEn: 'Founding', visible: true),
          ],
        ),
      );
      expect(groups, isNotEmpty);
      expect(groups.first.items.first.subtitleAr, '1980');

      expect(
        blockSnippetSummary(type: BlockTypes.list, textAr: 'بند أول\u001eبند ثانٍ\u001eبند ثالث', isAr: true),
        'بند أول (+2)',
      );
    });

    test('non-donation UI string tables & admin schema labels/hints contain no Eastern Arabic digits', () {
      _expectStringTableWestern(reminderSheetStrings, 'reminderSheetStrings');
      _expectStringTableWestern(installGuideStrings, 'installGuideStrings');
      _expectStringTableWestern(adminStrings, 'adminStrings', skipKeys: _donationStringKeys);
      _expectAdminSchemaWestern();
    });

    testWidgets('ReadingsDatePickerDialog, PageBlockView numbered list, and ImageViewerDialog emit Western digits in Arabic', (tester) async {
      await tester.pumpWidget(_wrapAr(
        ReadingsDatePickerDialog(
          initialDate: DateTime.utc(2026, 12, 25),
          firstDate: DateTime.utc(2026, 1, 1),
          lastDate: DateTime.utc(2027, 12, 31),
          pal: OccasionColors.golden,
          isAr: true,
        ),
      ));
      await tester.pumpAndSettle();

      final pickerTexts = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? '').join(' ');
      _expectNoEasternDigits(pickerTexts, 'Found Eastern digit in ReadingsDatePickerDialog: $pickerTexts');
      expect(find.text('1743 ش'), findsOneWidget);

      final block = PageBlock.list(
        items: const [(ar: 'أول بند', en: 'First'), (ar: 'ثاني بند', en: 'Second')],
        style: ListStyles.numbered,
      );
      await tester.pumpWidget(_wrapAr(PageBlockView(block: block)));
      await tester.pumpAndSettle();
      expect(find.text('1.'), findsOneWidget);
      expect(find.text('2.'), findsOneWidget);
      expect(find.text('١.'), findsNothing);

      await tester.pumpWidget(_wrapAr(
        Builder(
          builder: (ctx) => ElevatedButton(
            onPressed: () => showImageViewerDialog(ctx, (
              images: const [
                MediaImage(source: MediaSource.url, url: 'https://example.com/1.jpg'),
                MediaImage(source: MediaSource.url, url: 'https://example.com/2.jpg'),
              ],
              labels: const ['صورة 1', 'صورة 2'],
              initialIndex: 0,
              loader: null,
            )),
            child: const Text('open'),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pump();
      expect(find.text('1 / 2'), findsOneWidget);
      expect(find.text('١ / ٢'), findsNothing);
    });

    test('no non-donation toArabicDigits display calls remain in lib/ while toArabicDigits itself stays intact', () {
      expect(toArabicDigits('0123456789'), '٠١٢٣٤٥٦٧٨٩');
      expect(normalizeDigits('٠١٢٣٤٥٦٧٨٩'), '0123456789');

      final callers = _findNonDonationToArabicDigitsCallers();
      expect(callers, isEmpty, reason: 'Unexpected non-donation toArabicDigits references: $callers');
    });
  });
}
