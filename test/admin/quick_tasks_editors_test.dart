import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/admin_whatsapp.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/banner_editor.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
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
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _testQuickTasksLocale(WidgetTester tester, Locale locale) async {
  _setViewport(tester, const Size(390, 900));
  final repo = TestAdminBackend();
  final opened = <String>[];
  await tester.pumpWidget(adminTestApp(
    OverviewScreen(repo: repo, role: AdminRoles.editor, onOpen: opened.add),
    locale: locale,
  ));
  await tester.pumpAndSettle();

  for (final k in const ['task-live', 'task-alerts', 'task-banner']) {
    await _tapKey(tester, ValueKey(k));
  }
  expect(
    {
      'opened': opened,
      'donationsHiddenForEditor': find.byKey(const ValueKey('task-donations')).evaluate().isEmpty,
      'noException': tester.takeException() == null,
    },
    {'opened': ['today', 'alerts', 'banner'], 'donationsHiddenForEditor': true, 'noException': true},
  );
}

Future<void> _testAlertEditorErgonomics(WidgetTester tester) async {
  _setViewport(tester, const Size(390, 1400));
  final def = collectionById('alerts')!;
  Map<String, dynamic>? saved;
  await tester.pumpWidget(adminTestApp(
    DocEditor(title: def.labelAr, fields: def.fields, def: def, popOnSave: false, onSave: (d) async => saved = d),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  final state = tester.state<DocEditorState>(find.byType(DocEditor));
  expect(
    {
      'active': state.collect()['active'],
      'visible': state.collect()['visible'],
      'readyNotice': find.byKey(const ValueKey('alert-publish-status-ready')).evaluate().length,
      'preview': find.byKey(const ValueKey('alert-mobile-preview')).evaluate().length,
    },
    {'active': true, 'visible': true, 'readyNotice': 1, 'preview': 1},
  );

  // Turning off active reveals hidden publish-status warning
  await _tapKey(tester, const ValueKey('field-active'));
  expect(find.byKey(const ValueKey('alert-publish-status-hidden')), findsOneWidget);
  await _tapKey(tester, const ValueKey('field-active'));

  // Urgency preset writes priority integer and preview reflects typed copy
  await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'تعديل موعد القداس');
  await tester.enterText(find.byKey(const ValueKey('field-bodyAr')), 'يبدأ القداس الساعة ٧ صباحًا');
  await _tapKey(tester, const ValueKey('alert-priority-preset-100'));
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(
    {
      'savedActive': saved?['active'],
      'savedVisible': saved?['visible'],
      'savedPriority': saved?['priority'],
      'previewHasTitle': find.descendant(
        of: find.byKey(const ValueKey('alert-mobile-preview')),
        matching: find.text('تعديل موعد القداس'),
      ).evaluate().length,
    },
    {'savedActive': true, 'savedVisible': true, 'savedPriority': 100, 'previewHasTitle': 1},
  );
}

Future<void> _testBannerEditorPreviewAndWhatsApp(WidgetTester tester) async {
  _setViewport(tester, const Size(390, 1200));
  String? copied;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      copied = (call.arguments as Map?)?['text'] as String?;
    }
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

  await tester.pumpWidget(adminTestApp(
    BannerEditor(
      initial: FeatureSettings.defaults.copyWith(bannerEnabled: true),
      onSave: (_) async {},
    ),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(const ValueKey('features-bannerAr')), 'قداس العيد غدًا السابعة صباحًا');
  await tester.enterText(find.byKey(const ValueKey('features-bannerLink')), '/mass-schedule');
  await tester.pumpAndSettle();

  await _tapKey(tester, const Key('banner-copy-whatsapp'));
  final copiedOnOpen = copied;
  await _tapKey(tester, const Key('wa-sheet-copy-btn'));
  expect(
    {
      'previewText': find.descendant(
        of: find.byKey(const ValueKey('banner-mobile-preview')),
        matching: find.text('قداس العيد غدًا السابعة صباحًا'),
      ).evaluate().length,
      'copiedOnOpen': copiedOnOpen,
      'copiedHasText': copied?.contains('قداس العيد غدًا السابعة صباحًا') == true,
      'copiedHasWaLink': copied?.contains('/mass-schedule?src=wa') == true,
    },
    {'previewText': 1, 'copiedOnOpen': null, 'copiedHasText': true, 'copiedHasWaLink': true},
  );
}

void main() {
  test('formatBannerWhatsAppMessage formats active language text and attributed link', () {
    final f = FeatureSettings.defaults.copyWith(
      bannerAr: 'إعلان هام',
      bannerEn: 'Important notice',
      bannerLink: '/mass-schedule',
    );
    expect(
      {
        'ar': formatBannerWhatsAppMessage(f, arabic: true),
        'en': formatBannerWhatsAppMessage(f, arabic: false),
        'empty': formatBannerWhatsAppMessage(FeatureSettings.defaults, arabic: true),
      },
      {
        'ar': 'إعلان هام\nhttps://maximos-domadios-church.web.app/mass-schedule?src=wa',
        'en': 'Important notice\nhttps://maximos-domadios-church.web.app/mass-schedule?lang=en&src=wa',
        'empty': '',
      },
    );
  });

  testWidgets('OverviewScreen exposes live, alerts, and banner quick tasks in Arabic (RTL)',
      (t) => _testQuickTasksLocale(t, const Locale('ar')));
  testWidgets('OverviewScreen exposes live, alerts, and banner quick tasks in English (LTR)',
      (t) => _testQuickTasksLocale(t, const Locale('en')));
  testWidgets('Alerts DocEditor defaults active+visible true, exposes urgency presets, status, and preview',
      _testAlertEditorErgonomics);
  testWidgets('BannerEditor shows live mobile preview and copies WhatsApp message',
      _testBannerEditorPreviewAndWhatsApp);
}
