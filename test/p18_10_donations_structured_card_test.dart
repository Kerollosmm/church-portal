import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/domain/assistant_context.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/site_search.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_validators.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/pages/custom_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

// Obviously fake placeholders only (ADR-225: never real-looking account/IBAN/phone numbers).
const _sampleDonation = (
  bank: 'Sample Parish Bank — Example Branch',
  account: 'ACCOUNT-PLACEHOLDER-0001',
  iban: 'XX00-PLACEHOLDER-IBAN-0001',
  instapay: 'example@instapay.test',
  wallet: 'WALLET-PLACEHOLDER-0001',
  notesAr: 'ملاحظات تجريبية للعرض فقط.',
  notesEn: 'Sample placeholder notes for display only.',
  warningAr: 'تنبيه تجريبي: لا توجد أي حسابات رسمية أخرى.',
  warningEn: 'Sample warning: no other official church accounts exist.',
);

Widget _wrapCard(Widget child, {Locale locale = const Locale('ar'), double width = 400}) {
  return MaterialApp(
    locale: locale,
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: buildTheme(locale),
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: width,
          child: SingleChildScrollView(child: child),
        ),
      ),
    ),
  );
}

void main() {
  group('P18-10: PageBlock.donation packing, unpacking & legacy fallback', () {
    test('packs extra fields with U+001E and round-trips through PageBlock.encode/fromStored', () {
      final block = PageBlock.donation(_sampleDonation);
      final encoded = block.encode();
      final decoded = PageBlock.fromStored(encoded)!;
      final d = decoded.donation;
      expect(
        {
          'bank': d.bank,
          'account': d.account,
          'iban': d.iban,
          'instapay': d.instapay,
          'wallet': d.wallet,
          'notesAr': d.notesAr,
          'notesEn': d.notesEn,
          'warningAr': d.warningAr,
          'warningEn': d.warningEn,
          'isEmpty': decoded.isEmpty,
          'usesPackSep': decoded.account.contains(PageBlock.listSeparator),
        },
        {
          'bank': _sampleDonation.bank,
          'account': _sampleDonation.account,
          'iban': _sampleDonation.iban,
          'instapay': _sampleDonation.instapay,
          'wallet': _sampleDonation.wallet,
          'notesAr': _sampleDonation.notesAr,
          'notesEn': _sampleDonation.notesEn,
          'warningAr': _sampleDonation.warningAr,
          'warningEn': _sampleDonation.warningEn,
          'isEmpty': false,
          'usesPackSep': true,
        },
      );
    });

    test('legacy unpacked donation block decodes cleanly and omits U+001E when no extra fields', () {
      const legacy = PageBlock(
        type: BlockTypes.donation,
        account: 'LEGACY-ACCOUNT-PLACEHOLDER',
        instapay: 'legacy@instapay.test',
        wallet: 'LEGACY-WALLET',
        textAr: 'ملاحظات قديمة',
        textEn: 'Legacy notes',
      );
      final d = legacy.donation;
      final repacked = PageBlock.donation(d);
      expect(
        {
          'bank': d.bank,
          'account': d.account,
          'iban': d.iban,
          'warningAr': d.warningAr,
          'warningEn': d.warningEn,
          'notesAr': d.notesAr,
          'repackedAccount': repacked.account,
          'repackedTextAr': repacked.textAr,
        },
        {
          'bank': '',
          'account': 'LEGACY-ACCOUNT-PLACEHOLDER',
          'iban': '',
          'warningAr': '',
          'warningEn': '',
          'notesAr': 'ملاحظات قديمة',
          'repackedAccount': 'LEGACY-ACCOUNT-PLACEHOLDER',
          'repackedTextAr': 'ملاحظات قديمة',
        },
      );
    });

    test('assistant context and site search unpack structured donation without leaking U+001E', () {
      const settings = ChurchSettings(
        nameAr: 'الكنيسة',
        nameEn: 'Church',
        addressAr: 'العصافرة',
        addressEn: 'El-Asafra',
      );
      final page = CustomPage(
        id: 'donations',
        slug: 'donations',
        titleAr: 'التبرعات',
        titleEn: 'Donations',
        blocks: [PageBlock.donation(_sampleDonation)],
      );
      final prompt = buildAssistantInstruction(
        AssistantPromptData(
          settings: settings,
          features: const FeatureSettings(),
          liturgies: const [],
          seasons: const [],
          meetings: const [],
          activities: const [],
          facilities: const [],
          now: DateTime.utc(2026, 12, 16, 10),
          pages: [page],
        ),
      );
      final search = searchSite('PLACEHOLDER', SiteSearchInput(settings: settings, pages: [page]));
      expect(
        {
          'promptHasBank': prompt.contains(_sampleDonation.bank),
          'promptHasIban': prompt.contains(_sampleDonation.iban),
          'promptHasNoSep': !prompt.contains(PageBlock.listSeparator),
          'searchFound': search.isNotEmpty,
          'searchNoSep': search.every((g) => g.items.every((i) => !i.matchSnippetAr.contains(PageBlock.listSeparator))),
        },
        {
          'promptHasBank': true,
          'promptHasIban': true,
          'promptHasNoSep': true,
          'searchFound': true,
          'searchNoSep': true,
        },
      );
    });
  });

  group('P18-10: DonationInfoCard UI, copy confirmation, warning banner & legacy fallback', () {
    testWidgets('renders structured fields and bilingual warning banner in AR and EN', (tester) async {
      final block = PageBlock.donation(_sampleDonation);

      await tester.pumpWidget(_wrapCard(DonationInfoCard(block: block), locale: const Locale('ar'), width: 320));
      await tester.pumpAndSettle();
      expect(
        {
          'warningBanner': find.byKey(const Key('donationWarningBanner')).evaluate().length,
          'warningAr': find.text(_sampleDonation.warningAr).evaluate().length,
          'bankField': find.byKey(const Key('donationField-bank')).evaluate().length,
          'accountField': find.byKey(const Key('donationField-account')).evaluate().length,
          'ibanField': find.byKey(const Key('donationField-iban')).evaluate().length,
          'instapayField': find.byKey(const Key('donationField-instapay')).evaluate().length,
          'walletField': find.byKey(const Key('donationField-wallet')).evaluate().length,
          'overflow': tester.takeException(),
        },
        {
          'warningBanner': 1,
          'warningAr': 1,
          'bankField': 1,
          'accountField': 1,
          'ibanField': 1,
          'instapayField': 1,
          'walletField': 1,
          'overflow': null,
        },
      );

      await tester.pumpWidget(_wrapCard(DonationInfoCard(block: block), locale: const Locale('en'), width: 400));
      await tester.pumpAndSettle();
      expect(
        {
          'warningEn': find.text(_sampleDonation.warningEn).evaluate().length,
          'notesEn': find.text(_sampleDonation.notesEn).evaluate().length,
          'vodafoneLabel': find.text('Vodafone Cash / Mobile wallet').evaluate().length,
        },
        {'warningEn': 1, 'notesEn': 1, 'vodafoneLabel': 1},
      );
    });

    testWidgets('per-field copy buttons copy exact value, show inline confirmation, and reset after 2s', (
      tester,
    ) async {
      String? copiedText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

      final block = PageBlock.donation(_sampleDonation);
      await tester.pumpWidget(_wrapCard(DonationInfoCard(block: block), locale: const Locale('en')));
      await tester.pumpAndSettle();

      final ibanBtn = find.byKey(const Key('donationCopy-iban'));
      final btnSize = tester.getSize(ibanBtn);
      await tester.tap(ibanBtn);
      await tester.pump();

      expect(
        {
          'minTargetOk': btnSize.width >= 48 && btnSize.height >= 48,
          'copiedText': copiedText,
          'inlineConfirmShown': find.byKey(const Key('donationCopied-iban')).evaluate().length,
        },
        {'minTargetOk': true, 'copiedText': _sampleDonation.iban, 'inlineConfirmShown': 1},
      );

      await tester.pump(const Duration(seconds: 2));
      expect(find.byKey(const Key('donationCopied-iban')), findsNothing);
    });

    testWidgets('legacy unpacked donation block renders cleanly without warning banner or empty rows', (tester) async {
      const legacy = PageBlock(
        type: BlockTypes.donation,
        account: 'LEGACY-ACC-PLACEHOLDER',
        textAr: 'ملاحظات قديمة فقط',
      );
      await tester.pumpWidget(_wrapCard(const DonationInfoCard(block: legacy), locale: const Locale('ar')));
      await tester.pumpAndSettle();

      expect(
        {
          'warningBanner': find.byKey(const Key('donationWarningBanner')).evaluate().length,
          'bankField': find.byKey(const Key('donationField-bank')).evaluate().length,
          'accountField': find.byKey(const Key('donationField-account')).evaluate().length,
          'ibanField': find.byKey(const Key('donationField-iban')).evaluate().length,
          'instapayField': find.byKey(const Key('donationField-instapay')).evaluate().length,
          'walletField': find.byKey(const Key('donationField-wallet')).evaluate().length,
          'notesVisible': find.text('ملاحظات قديمة فقط').evaluate().length,
        },
        {
          'warningBanner': 0,
          'bankField': 0,
          'accountField': 1,
          'ibanField': 0,
          'instapayField': 0,
          'walletField': 0,
          'notesVisible': 1,
        },
      );
    });
  });

  group('P18-10: Admin schema, validator, snippet & zero-seed guard', () {
    test('admin schema exposes structured donation subFields, validator accepts them, snippet hides U+001E', () {
      final blocksField = collectionById('pages')!.fields.singleWhere((f) => f.key == 'blocks');
      final keys = {for (final sf in blocksField.subFields) sf.key};
      final packed = PageBlock.donation(_sampleDonation);
      final snippet = blockSnippetSummary(
        type: BlockTypes.donation,
        textAr: packed.textAr,
        textEn: packed.textEn,
        account: packed.account,
        instapay: packed.instapay,
        wallet: packed.wallet,
      );
      expect(
        {
          'hasBank': keys.contains('bank'),
          'hasIban': keys.contains('iban'),
          'hasWarningAr': keys.contains('warningAr'),
          'hasWarningEn': keys.contains('warningEn'),
          'bankOnlyValid': validateDonationBlock({'bank': 'Sample Bank'}, BlockTypes.donation),
          'warningOnlyValid': validateDonationBlock({'warningAr': 'تنبيه'}, BlockTypes.donation),
          'emptyInvalid': validateDonationBlock(const {}, BlockTypes.donation),
          'snippetClean': !(snippet ?? '').contains(PageBlock.listSeparator),
        },
        {
          'hasBank': true,
          'hasIban': true,
          'hasWarningAr': true,
          'hasWarningEn': true,
          'bankOnlyValid': null,
          'warningOnlyValid': null,
          'emptyInvalid': 'blockDonationRequired',
          'snippetClean': true,
        },
      );
    });

    String encodeDonationText(
      ({String notesAr, String notesEn, String warningAr, String warningEn}) d,
    ) =>
        PageBlock.donation((
          bank: '',
          account: '',
          iban: '',
          instapay: '',
          wallet: '',
          notesAr: d.notesAr,
          notesEn: d.notesEn,
          warningAr: d.warningAr,
          warningEn: d.warningEn,
        )).encode();

    test('donation validators enforce packed 4000-char notes+warning cap while keeping 4000-char notes valid alone', () {
      final notes4000Ar = 'ن' * blockTextMax;
      final notes4000En = 'n' * blockTextMax;
      final notes3499 = 'ن' * (blockTextMax - blockWarningMax - 1);
      final warning500 = 'ت' * blockWarningMax;
      expect(
        {
          'accountSumFits': blockAccountMax + blockBankMax + blockIbanMax + 2 == blockAccountPackedMax,
          'row4000AloneAr': validateDonationBlock({'textAr': notes4000Ar}, BlockTypes.donation),
          'row4000AloneEn': validateDonationBlock({'textEn': notes4000En}, BlockTypes.donation),
          'rowExact4000Packed': validateDonationBlock({'textAr': notes3499, 'warningAr': warning500}, BlockTypes.donation),
          'rowOver4000Ar': validateDonationBlock({'textAr': notes4000Ar, 'warningAr': 'ت'}, BlockTypes.donation),
          'rowOver4000En': validateDonationBlock({'textEn': notes4000En, 'warningEn': 'w'}, BlockTypes.donation),
          'encodedOkAlone': validatePageBlocks([
            encodeDonationText((notesAr: notes4000Ar, notesEn: notes4000En, warningAr: '', warningEn: '')),
          ]),
          'encodedOkCombined': validatePageBlocks([
            encodeDonationText((notesAr: notes3499, notesEn: '', warningAr: warning500, warningEn: '')),
          ]),
          'encodedTooLongAr': validatePageBlocks([
            encodeDonationText((notesAr: notes4000Ar, notesEn: '', warningAr: 'ت', warningEn: '')),
          ]),
          'encodedTooLongEn': validatePageBlocks([
            encodeDonationText((notesAr: '', notesEn: notes4000En, warningAr: '', warningEn: 'w')),
          ]),
        },
        {
          'accountSumFits': true,
          'row4000AloneAr': null,
          'row4000AloneEn': null,
          'rowExact4000Packed': null,
          'rowOver4000Ar': 'blockDonationNotesWarningTooLong',
          'rowOver4000En': 'blockDonationNotesWarningTooLong',
          'encodedOkAlone': null,
          'encodedOkCombined': null,
          'encodedTooLongAr': 'blockDonationNotesWarningTooLong',
          'encodedTooLongEn': 'blockDonationNotesWarningTooLong',
        },
      );
    });

    test('tool/gen_seed.py contains zero donation blocks or payment numbers (strict owner rule)', () {
      final seedScript = File('tool/gen_seed.py').readAsStringSync();
      expect(
        {
          'hasDonationBlock': seedScript.contains('donation\u001f') || seedScript.contains("'donation'"),
          'hasInstapay': RegExp(r'instapay', caseSensitive: false).hasMatch(seedScript),
          'hasIban': RegExp(r'\bEG\d{25,27}\b', caseSensitive: false).hasMatch(seedScript),
          'hasVodafoneCash': RegExp(r'vodafone\s*cash|فودافون\s*كاش', caseSensitive: false).hasMatch(seedScript),
        },
        {'hasDonationBlock': false, 'hasInstapay': false, 'hasIban': false, 'hasVodafoneCash': false},
      );
    });
  });
}
