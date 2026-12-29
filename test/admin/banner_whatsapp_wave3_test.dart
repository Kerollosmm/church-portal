import 'package:church_portal/domain/admin_whatsapp.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/ui/admin/banner_editor.dart';
import 'package:church_portal/ui/admin/whatsapp_share_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _tapKey(WidgetTester tester, Key key) async {
  final finder = find.byKey(key);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _pumpBannerEditor(
  WidgetTester tester,
  FeatureSettings initial, {
  Locale locale = const Locale('ar'),
  Size size = const Size(390, 1600),
}) async {
  _setViewport(tester, size);
  await tester.pumpWidget(adminTestApp(
    BannerEditor(initial: initial, onSave: (_) async {}),
    locale: locale,
  ));
  await tester.pumpAndSettle();
}

Future<void> _testShareSheetFlowAndGuard(WidgetTester tester) async {
  String? copied;
  var clipboardWrites = 0;
  final launched = <String>[];
  debugLaunchAdminWhatsAppUrl = (u) async {
    launched.add(u);
    return true;
  };
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      clipboardWrites++;
      copied = (call.arguments as Map?)?['text'] as String?;
    }
    return null;
  });
  addTearDown(() {
    debugLaunchAdminWhatsAppUrl = null;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  await _pumpBannerEditor(
    tester,
    FeatureSettings.defaults.copyWith(
      bannerEnabled: true,
      bannerAr: 'قداس عيد الميلاد المجيد',
      bannerEn: 'Nativity Feast Liturgy',
      bannerLink: '/mass-schedule',
    ),
  );

  final triggerSize = tester.getSize(find.byKey(const Key('banner-copy-whatsapp')));
  await _tapKey(tester, const Key('banner-copy-whatsapp'));
  final clipboardWritesOnOpen = clipboardWrites;

  final arText = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text;
  await _tapKey(tester, const Key('wa-sheet-lang-en'));
  final enText = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text;

  await tester.enterText(find.byKey(const Key('wa-sheet-preview')), '$enText\nEdited line');
  await tester.pumpAndSettle();
  await _tapKey(tester, const Key('wa-sheet-copy-btn'));
  final feedbackInSheetOnCopy = find
      .descendant(
        of: find.byKey(const Key('admin-wa-share-sheet')),
        matching: find.byKey(const Key('wa-sheet-feedback')),
      )
      .evaluate()
      .length;
  final snackBarsOnCopy = find.byType(SnackBar).evaluate().length;
  await _tapKey(tester, const Key('wa-sheet-open-btn'));

  expect(
    {
      'triggerMinSize': triggerSize.width >= 48 && triggerSize.height >= 48,
      'sheetVisible': find.byKey(const Key('admin-wa-share-sheet')).evaluate().length,
      'noClipboardWriteOnOpen': clipboardWritesOnOpen == 0,
      'noWarningsOnClean': find.byKey(const Key('wa-sheet-warnings')).evaluate().isEmpty,
      'arHasText': arText.contains('قداس عيد الميلاد المجيد'),
      'enHasLink': enText.contains('/mass-schedule?lang=en&src=wa'),
      'copiedEdited': copied?.contains('Edited line') == true,
      'feedbackInSheetOnCopy': feedbackInSheetOnCopy,
      'snackBarsOnCopy': snackBarsOnCopy,
      'launchedWaMe': launched.length == 1 && launched.single.startsWith('https://wa.me/?text='),
    },
    {
      'triggerMinSize': true,
      'sheetVisible': 1,
      'noClipboardWriteOnOpen': true,
      'noWarningsOnClean': true,
      'arHasText': true,
      'enHasLink': true,
      'copiedEdited': true,
      'feedbackInSheetOnCopy': 1,
      'snackBarsOnCopy': 0,
      'launchedWaMe': true,
    },
  );
}

Future<void> _testLongMessageGuard(WidgetTester tester) async {
  String? copied;
  final launched = <String>[];
  debugLaunchAdminWhatsAppUrl = (u) async {
    launched.add(u);
    return true;
  };
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      copied = (call.arguments as Map?)?['text'] as String?;
    }
    return null;
  });
  addTearDown(() {
    debugLaunchAdminWhatsAppUrl = null;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  await _pumpBannerEditor(
    tester,
    FeatureSettings.defaults.copyWith(
      bannerEnabled: true,
      bannerAr: 'إعلان طويل جدًا ' * 35,
      bannerLink: '/mass-schedule',
    ),
  );

  await _tapKey(tester, const Key('banner-copy-whatsapp'));
  expect(copied, isNull);
  await _tapKey(tester, const Key('wa-sheet-open-btn'));

  expect(
    {
      'lengthWarningVisible': find.byKey(const Key('wa-sheet-length-warning')).evaluate().length,
      'fallbackFeedbackInSheet': find
          .descendant(
            of: find.byKey(const Key('admin-wa-share-sheet')),
            matching: find.byKey(const Key('wa-sheet-feedback')),
          )
          .evaluate()
          .length,
      'noParentSnackBar': find.byType(SnackBar).evaluate().length,
      'didNotLaunchWaMe': launched.isEmpty,
      'fallbackCopied': copied?.contains('إعلان طويل جدًا') == true,
    },
    {
      'lengthWarningVisible': 1,
      'fallbackFeedbackInSheet': 1,
      'noParentSnackBar': 0,
      'didNotLaunchWaMe': true,
      'fallbackCopied': true,
    },
  );
}

Future<void> _testAllFourBannerWarnings(WidgetTester tester) async {
  await _pumpBannerEditor(
    tester,
    FeatureSettings.defaults.copyWith(
      bannerEnabled: false,
      bannerAr: 'إعلان مؤقت',
      bannerLink: '/mass-schedule',
      homeHidden: const {HomeBlocks.banner},
      sections: const {Sections.schedule: false},
    ),
  );

  // Make editor dirty (unsaved) as well so all 4 warnings fire together.
  await tester.enterText(find.byKey(const ValueKey('features-bannerAr')), 'إعلان مؤقت محدث');
  await tester.pumpAndSettle();

  final hasInlineHint = find.byKey(const ValueKey('banner-wa-warning-hint')).evaluate().isNotEmpty;
  await _tapKey(tester, const Key('banner-copy-whatsapp'));

  final previewText = tester.widget<TextField>(find.byKey(const Key('wa-sheet-preview'))).controller!.text;
  expect(
    {
      'inlineHint': hasInlineHint,
      'warn0': find.byKey(const ValueKey('wa-sheet-warning-0')).evaluate().length,
      'warn1': find.byKey(const ValueKey('wa-sheet-warning-1')).evaluate().length,
      'warn2': find.byKey(const ValueKey('wa-sheet-warning-2')).evaluate().length,
      'warn3': find.byKey(const ValueKey('wa-sheet-warning-3')).evaluate().length,
      'fallsBackToHome': previewText.contains('https://maximos-domadios-church.web.app/?src=wa'),
    },
    {
      'inlineHint': true,
      'warn0': 1,
      'warn1': 1,
      'warn2': 1,
      'warn3': 1,
      'fallsBackToHome': true,
    },
  );
}

Future<void> _testPreviewHiddenInHomeAndLangToggle(WidgetTester tester) async {
  await _pumpBannerEditor(
    tester,
    FeatureSettings.defaults.copyWith(
      bannerEnabled: true,
      bannerAr: 'تنويه باللغة العربية',
      bannerEn: 'English announcement',
      bannerLink: '/mass-schedule',
      homeHidden: const {HomeBlocks.banner},
    ),
  );

  final hiddenHomeTag = find.byKey(const ValueKey('banner-preview-hidden-home-tag')).evaluate().length;
  final arPreviewHasAr = find
      .descendant(of: find.byKey(const ValueKey('banner-mobile-preview')), matching: find.text('تنويه باللغة العربية'))
      .evaluate()
      .length;

  await _tapKey(tester, const Key('banner-preview-lang-en'));
  final enPreviewHasEn = find
      .descendant(of: find.byKey(const ValueKey('banner-mobile-preview')), matching: find.text('English announcement'))
      .evaluate()
      .length;
  final dirWidget = tester.widget<Directionality>(
    find.ancestor(of: find.byKey(const ValueKey('banner-mobile-preview')), matching: find.byType(Directionality)).first,
  );

  await _tapKey(tester, const Key('banner-preview-lang-ar'));
  final backToRtl = tester
      .widget<Directionality>(
        find
            .ancestor(of: find.byKey(const ValueKey('banner-mobile-preview')), matching: find.byType(Directionality))
            .first,
      )
      .textDirection;

  expect(
    {
      'hiddenHomeTag': hiddenHomeTag,
      'arPreviewHasAr': arPreviewHasAr,
      'enPreviewHasEn': enPreviewHasEn,
      'enDirection': dirWidget.textDirection,
      'backToRtl': backToRtl,
    },
    {
      'hiddenHomeTag': 1,
      'arPreviewHasAr': 1,
      'enPreviewHasEn': 1,
      'enDirection': TextDirection.ltr,
      'backToRtl': TextDirection.rtl,
    },
  );
}

void main() {
  test('formatBannerWhatsAppMessage enforces https, rejects unsafe links, and falls back to home', () {
    String fmt(String link) => formatBannerWhatsAppMessage(
          FeatureSettings.defaults.copyWith(bannerAr: 'إعلان', bannerLink: link),
          arabic: true,
        );
    const homeFallback = 'إعلان\nhttps://maximos-domadios-church.web.app/?src=wa';
    expect(
      {
        'httpsValid': fmt('https://example.org/events'),
        'httpRejected': fmt('http://example.org/events'),
        'jsRejected': fmt('javascript:alert(1)'),
        'protocolRelativeRejected': fmt('//evil.example/path'),
        'emptyHostRejected': fmt('https://'),
        'spacesRejected': fmt('https://example.org/has space'),
      },
      {
        'httpsValid': 'إعلان\nhttps://example.org/events',
        'httpRejected': homeFallback,
        'jsRejected': homeFallback,
        'protocolRelativeRejected': homeFallback,
        'emptyHostRejected': homeFallback,
        'spacesRejected': homeFallback,
      },
    );
  });

  test('formatBannerWhatsAppMessage falls back on disabled route and guards empty text', () {
    final disabledSchedule = FeatureSettings.defaults.copyWith(
      bannerAr: 'قداس خاص',
      bannerEn: 'Special liturgy',
      bannerLink: '/mass-schedule',
      sections: const {Sections.schedule: false},
    );
    final whitespaceOnly = FeatureSettings.defaults.copyWith(bannerAr: '   \n\t ', bannerEn: '   ');
    expect(
      {
        'disabledAr': formatBannerWhatsAppMessage(disabledSchedule, arabic: true),
        'disabledEn': formatBannerWhatsAppMessage(disabledSchedule, arabic: false),
        'whitespaceEmpty': formatBannerWhatsAppMessage(whitespaceOnly, arabic: true),
        'blankOrigin': formatBannerWhatsAppMessage(
          FeatureSettings.defaults.copyWith(bannerAr: 'خبر', bannerLink: '/mass-schedule'),
          origin: '  ',
        ),
      },
      {
        'disabledAr': 'قداس خاص\nhttps://maximos-domadios-church.web.app/?src=wa',
        'disabledEn': 'Special liturgy\nhttps://maximos-domadios-church.web.app/?lang=en&src=wa',
        'whitespaceEmpty': '',
        'blankOrigin': 'خبر\nhttps://maximos-domadios-church.web.app/mass-schedule?src=wa',
      },
    );
  });

  testWidgets('BannerEditor WhatsApp trigger >=48x48 opens AdminWhatsAppShareSheet with edit, AR/EN, copy & wa.me',
      _testShareSheetFlowAndGuard);
  testWidgets('BannerEditor WhatsApp sheet enforces 1,800-char URI guard with fallback copy', _testLongMessageGuard);
  testWidgets('BannerEditor warns on unsaved, disabled, hidden-in-home-layout, and disabled-route banners',
      _testAllFourBannerWarnings);
  testWidgets('_BannerMobilePreview reflects hiddenInHomeLayout and toggles AR/EN text and direction',
      _testPreviewHiddenInHomeAndLangToggle);
}
