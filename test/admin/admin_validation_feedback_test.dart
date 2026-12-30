import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/ui/admin/admin_env_guard.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_validation_feedback.dart';
import 'package:church_portal/ui/admin/appearance_editor.dart';
import 'package:church_portal/ui/admin/banner_editor.dart';
import 'package:church_portal/ui/admin/contact_admin.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:church_portal/ui/admin/notifications_admin.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

void _setViewport(WidgetTester tester, double width, [double height = 760]) {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void _expectNoOverflow(WidgetTester tester) {
  expect(tester.takeException(), isNull);
}

Future<void> _pumpBannerFlow(WidgetTester tester, Locale locale, double width) async {
  _setViewport(tester, width);
  var saved = 0;
  await tester.pumpWidget(adminTestApp(
    BannerEditor(
      initial: const FeatureSettings(bannerEnabled: true, bannerAr: 'إعلان', bannerLink: '/mass-schedule'),
      onSave: (_) async => saved++,
    ),
    locale: locale,
  ));
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(const ValueKey('features-bannerLink')), 'javascript:alert(1)');
  await tester.pump();
  await tester.tap(find.byKey(const Key('features-save')));
  await tester.pumpAndSettle();

  expect(saved, 0);
  expect(find.byKey(const Key('editor-error-summary')), findsOneWidget);
  expect(find.byKey(const ValueKey('error-summary-bannerLink')), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('error-summary-bannerLink')));
  await tester.pumpAndSettle();
  _expectNoOverflow(tester);

  await tester.enterText(find.byKey(const ValueKey('features-bannerLink')), '/mass-schedule');
  await tester.pump();
  expect(find.byKey(const Key('editor-error-summary')), findsNothing);
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _pumpFeaturesFlow(WidgetTester tester, Locale locale, double width) async {
  _setViewport(tester, width);
  var saved = 0;
  await tester.pumpWidget(adminTestApp(
    FeaturesEditor(
      initial: const FeatureSettings(),
      onSave: (_) async => saved++,
    ),
    locale: locale,
  ));
  await tester.pumpAndSettle();

  await _tapVisible(tester, find.byKey(const ValueKey('features-tab-pages')));
  final pageTile = find.byKey(const ValueKey('page-about'));
  await tester.ensureVisible(pageTile);
  await tester.pumpAndSettle();
  final pageHeader = find.descendant(of: pageTile, matching: find.byType(ListTile)).first;
  await _tapVisible(tester, pageHeader);

  final titleField = find.byKey(const ValueKey('features-page-about-titleAr'));
  await tester.ensureVisible(titleField);
  await tester.enterText(titleField, 'أ' * 205);
  await tester.pump();

  // Collapse the tile again and verify the panel error badge shows while collapsed.
  await _tapVisible(tester, pageHeader);
  expect(find.byKey(const ValueKey('page-error-badge-about')), findsOneWidget);

  await tester.tap(find.byKey(const Key('features-save')));
  await tester.pumpAndSettle();

  expect(saved, 0);
  expect(find.byKey(const Key('editor-error-summary')), findsOneWidget);
  expect(find.byKey(const ValueKey('error-summary-page-about-titleAr')), findsOneWidget);
  await _tapVisible(tester, find.byKey(const ValueKey('error-summary-page-about-titleAr')));
  _expectNoOverflow(tester);

  await tester.ensureVisible(titleField);
  await tester.enterText(titleField, 'عن الكنيسة');
  await tester.pump();
  expect(find.byKey(const Key('editor-error-summary')), findsNothing);
}

Future<void> _pumpAppearanceFlow(WidgetTester tester, Locale locale, double width) async {
  _setViewport(tester, width);
  var saved = 0;
  await tester.pumpWidget(adminTestApp(
    AppearanceEditor(
      key: UniqueKey(),
      initial: const FeatureSettings(),
      onSave: (_) async => saved++,
    ),
    locale: locale,
  ));
  await tester.pumpAndSettle();

  final colorsTile = find.byKey(const ValueKey('occasions-colors'));
  final colorsHeader = find.descendant(of: colorsTile, matching: find.byType(ListTile)).first;
  await _tapVisible(tester, colorsHeader);

  final primaryHex = find.byKey(const ValueKey('occasions-hex-primary'));
  await tester.ensureVisible(primaryHex);
  await tester.enterText(primaryHex, '#6B1D');
  await tester.pump();

  // Collapse the color panel: badge must stay visible and Save must still be blocked.
  await _tapVisible(tester, colorsHeader);
  expect(find.byKey(const ValueKey('occasions-colors-error-badge')), findsOneWidget);

  await tester.tap(find.byKey(const Key('features-save')));
  await tester.pumpAndSettle();

  expect(saved, 0);
  expect(find.byKey(const Key('editor-error-summary')), findsOneWidget);
  expect(find.byKey(const ValueKey('error-summary-occasions-hex-primary')), findsOneWidget);
  expect(find.byKey(const ValueKey('occasions-hex-primary')), findsOneWidget);

  await _tapVisible(tester, find.byKey(const ValueKey('error-summary-occasions-hex-primary')));
  _expectNoOverflow(tester);

  await tester.ensureVisible(primaryHex);
  await tester.enterText(primaryHex, '#6B1D2F');
  await tester.pump();
  expect(find.byKey(const Key('editor-error-summary')), findsNothing);
  expect(find.byKey(const ValueKey('occasions-colors-error-badge')), findsNothing);
}

Future<void> _pumpContactFlow(WidgetTester tester, Locale locale, double width) async {
  _setViewport(tester, width);
  final repo = TestAdminBackend(
    initialDocs: {
      'settings/contact': ContactSettings(const [
        ContactCategory(slot: 'general', labelAr: 'استفسار عام', order: 10),
      ]).toMap(),
      'settings/features': const FeatureSettings().toMap(),
    },
  );
  await tester.pumpWidget(adminTestApp(ContactCategoriesScreen(repo: repo), locale: locale));
  await tester.pumpAndSettle();

  await _tapVisible(tester, find.byKey(const Key('addContactCat')));

  await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
  await tester.pumpAndSettle();

  expect(find.byKey(const Key('editor-error-summary')), findsOneWidget);
  final summaryRow = find.byWidgetPredicate(
    (w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('error-summary-catAr-'),
  );
  expect(summaryRow, findsOneWidget);
  await _tapVisible(tester, summaryRow);
  _expectNoOverflow(tester);
}

Future<void> _pumpNotificationsFlow(WidgetTester tester, Locale locale, double width) async {
  _setViewport(tester, width);
  AdminEnvGuard.debugOverride = true;
  addTearDown(() => AdminEnvGuard.debugOverride = null);
  final repo = TestAdminBackend(
    initialDocs: {
      'settings/features': const FeatureSettings().toMap(),
      'settings/notifications': const <String, dynamic>{},
    },
  );
  await tester.pumpWidget(adminTestApp(
    NotificationsAdminSection(repo: repo, role: 'owner', showTechnical: true),
    locale: locale,
  ));
  await tester.pumpAndSettle();

  // 1) Invalid placeholder inside collapsed notification type tile.
  final tile = find.byKey(const ValueKey('customize-feasts'));
  final tileHeader = find.descendant(of: tile, matching: find.byType(ListTile)).first;
  await _tapVisible(tester, tileHeader);

  final titleField = find.descendant(of: tile, matching: find.byType(TextField)).first;
  await tester.ensureVisible(titleField);
  await tester.enterText(titleField, 'عيد {bogus}');
  await tester.pump();

  // Collapse the tile and verify badge renders.
  await _tapVisible(tester, tileHeader);
  expect(find.byKey(const ValueKey('notify-error-badge-feasts')), findsOneWidget);

  // 2) Invalid VAPID key inside collapsed Advanced tile.
  final adv = find.byKey(const ValueKey('nm-advanced'));
  final advHeader = find.descendant(of: adv, matching: find.byType(ListTile)).first;
  await _tapVisible(tester, advHeader);
  final vapidField = find.byKey(const ValueKey('vapid'));
  await tester.ensureVisible(vapidField);
  await tester.enterText(vapidField, 'bad-key');
  await tester.pump();
  await _tapVisible(tester, advHeader);
  expect(find.byKey(const ValueKey('notify-error-badge-advanced')), findsOneWidget);

  await _tapVisible(tester, find.byKey(const ValueKey('save-settings')));

  expect(find.byKey(const Key('editor-error-summary')), findsOneWidget);
  expect(find.byKey(const ValueKey('error-summary-notify-feasts-titleAr')), findsOneWidget);
  expect(find.byKey(const ValueKey('error-summary-vapid')), findsOneWidget);
  await _tapVisible(tester, find.byKey(const ValueKey('error-summary-vapid')));
  _expectNoOverflow(tester);
}

Future<void> _pumpDocEditorFlow(WidgetTester tester, Locale locale, double width) async {
  _setViewport(tester, width);
  final pageCol = adminCollections.firstWhere((c) => c.id == 'pages');
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      def: pageCol,
      title: 'Pages',
      fields: pageCol.fields,
      data: {
        'slug': 'test-page',
        'titleAr': 'صفحة تجريبية',
        'visible': true,
        'blocks': [
          const PageBlock(type: BlockTypes.heading, textAr: 'عنوان سليم').encode(),
          const PageBlock(type: BlockTypes.image, url: 'http://insecure.example/img.png').encode(),
        ],
      },
      onSave: (_) async {},
    ),
    locale: locale,
  ));
  await tester.pumpAndSettle();

  final badge = find.byKey(const ValueKey('collapsed-row-error-blocks-1'));
  await tester.scrollUntilVisible(badge, 300, scrollable: find.byType(Scrollable).first);
  expect(badge, findsOneWidget);

  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();

  expect(find.byKey(const Key('editor-error-summary')), findsOneWidget);
  final errRow = find.byKey(const ValueKey('error-summary-blocks-1-imageUrl'));
  expect(errRow, findsOneWidget);
  await _tapVisible(tester, errRow);
  _expectNoOverflow(tester);
}

void _expectVisibleAndFocused(WidgetTester tester, Finder fieldFinder, double viewportHeight) {
  expect(fieldFinder, findsOneWidget);
  final rect = tester.getRect(fieldFinder);
  expect(rect.top, greaterThanOrEqualTo(0));
  expect(rect.bottom, lessThanOrEqualTo(viewportHeight));
  final editable = tester.widget<EditableText>(
    find.descendant(of: fieldFinder, matching: find.byType(EditableText)),
  );
  expect(editable.focusNode.hasFocus, isTrue);
}

Future<void> _pumpCollapsedLastHexJump(WidgetTester tester) async {
  const height = 560.0;
  _setViewport(tester, 400, height);
  await tester.pumpWidget(adminTestApp(
    AppearanceEditor(key: UniqueKey(), initial: const FeatureSettings(), onSave: (_) async {}),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  final colorsHeader = find.descendant(
    of: find.byKey(const ValueKey('occasions-colors')),
    matching: find.byType(ListTile),
  ).first;
  await _tapVisible(tester, colorsHeader);

  final lastKey = ThemePalette.keys.last;
  final lastField = find.byKey(ValueKey('occasions-hex-$lastKey'));
  await tester.ensureVisible(lastField);
  await tester.enterText(lastField, '#12');
  await tester.pump();

  await tester.tap(find.byKey(const Key('features-save')));
  await tester.pumpAndSettle();

  // Re-collapse the colors panel after the failed Save, then tap its summary row.
  await _tapVisible(tester, colorsHeader);
  final summaryRow = find.byKey(ValueKey('error-summary-occasions-hex-$lastKey'));
  await _tapVisible(tester, summaryRow);
  _expectVisibleAndFocused(tester, lastField, height);
}

Future<void> _pumpTallSummaryRetainsInvalidHex(WidgetTester tester) async {
  _setViewport(tester, 360, 420);
  var saved = 0;
  await tester.pumpWidget(adminTestApp(
    AppearanceEditor(key: UniqueKey(), initial: const FeatureSettings(), onSave: (_) async => saved++),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  final colorsHeader = find.descendant(
    of: find.byKey(const ValueKey('occasions-colors')),
    matching: find.byType(ListTile),
  ).first;
  await _tapVisible(tester, colorsHeader);

  for (final k in ThemePalette.keys) {
    final field = find.byKey(ValueKey('occasions-hex-$k'));
    await tester.ensureVisible(field);
    await tester.enterText(field, '#12');
    await tester.pump();
  }

  await tester.tap(find.byKey(const Key('features-save')));
  await tester.pumpAndSettle();
  expect(saved, 0);
  expect(find.byKey(const Key('editor-error-summary')), findsOneWidget);

  // A second Save must still see all invalid hex inputs and remain blocked.
  await tester.tap(find.byKey(const Key('features-save')));
  await tester.pumpAndSettle();
  expect(saved, 0);
  expect(find.byKey(const Key('editor-error-summary')), findsOneWidget);
}

Future<void> _pumpContactOffscreenJump(WidgetTester tester) async {
  const height = 500.0;
  _setViewport(tester, 400, height);
  final repo = TestAdminBackend(
    initialDocs: {
      'settings/contact': ContactSettings([
        for (var i = 1; i <= 5; i++) ContactCategory(slot: 'cat$i', labelAr: 'فئة $i', order: i * 10),
        const ContactCategory(slot: 'cat6', labelAr: '', order: 60),
      ]).toMap(),
      'settings/features': const FeatureSettings().toMap(),
    },
  );
  await tester.pumpWidget(adminTestApp(ContactCategoriesScreen(repo: repo), locale: const Locale('ar')));
  await tester.pumpAndSettle();

  // Trigger dirty state so UnsavedBar save is enabled.
  final firstLabel = find.descendant(
    of: find.byKey(const ValueKey('contactCat-cat1')),
    matching: find.byType(TextFormField),
  ).first;
  await tester.enterText(firstLabel, 'فئة ١');
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
  await tester.pumpAndSettle();

  final summaryRow = find.byKey(const ValueKey('error-summary-catAr-cat6'));
  expect(summaryRow, findsOneWidget);
  await _tapVisible(tester, summaryRow);
  final bottomLabel = find.descendant(
    of: find.byKey(const ValueKey('contactCat-cat6')),
    matching: find.byType(TextFormField),
  ).first;
  _expectVisibleAndFocused(tester, bottomLabel, height);
}

Future<void> _pumpFeaturesOffscreenPageJump(WidgetTester tester) async {
  const height = 500.0;
  _setViewport(tester, 400, height);
  await tester.pumpWidget(adminTestApp(
    FeaturesEditor(initial: const FeatureSettings(), onSave: (_) async {}),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  await _tapVisible(tester, find.byKey(const ValueKey('features-tab-pages')));
  final pageTile = find.byKey(const ValueKey('page-about'));
  final pageHeader = find.descendant(of: pageTile, matching: find.byType(ListTile)).first;
  await _tapVisible(tester, pageHeader);
  final titleField = find.byKey(const ValueKey('features-page-about-titleAr'));
  await tester.ensureVisible(titleField);
  await tester.enterText(titleField, 'أ' * 205);
  await tester.pump();
  await _tapVisible(tester, pageHeader);

  // Move focus back to the hero tab before pressing Save.
  await _tapVisible(tester, find.byKey(const ValueKey('features-tab-hero')));
  final heroField = find.byKey(const ValueKey('features-heroTitleAr'));
  await _tapVisible(tester, heroField);

  await tester.tap(find.byKey(const Key('features-save')));
  await tester.pumpAndSettle();

  final summaryRow = find.byKey(const ValueKey('error-summary-page-about-titleAr'));
  expect(summaryRow, findsOneWidget);
  await _tapVisible(tester, summaryRow);
  _expectVisibleAndFocused(tester, titleField, height);
}

void main() {
  testWidgets('AdminErrorSummaryBanner renders Semantics liveRegion and AdminPanelErrorBadge', (tester) async {
    _setViewport(tester, 320);
    final key = GlobalKey();
    AdminFormErrorItem? tapped;
    await tester.pumpWidget(adminTestApp(
      Scaffold(
        body: Column(children: [
          AdminErrorSummaryBanner(
            errors: [AdminFormErrorItem(id: 'primary', label: 'تخصيص الألوان — اللون الأساسي', targetKey: key)],
            onSelect: (item) => tapped = item,
          ),
          const AdminPanelErrorBadge(),
        ]),
      ),
      locale: const Locale('ar'),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(Semantics), findsWidgets);
    expect(find.byType(AdminPanelErrorBadge), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('error-summary-primary')));
    expect(tapped?.id, 'primary');
    _expectNoOverflow(tester);
  });

  for (final locale in const [Locale('ar'), Locale('en')]) {
    final tag = '${locale.languageCode} 320px';
    testWidgets('BannerEditor shows summary and jumps ($tag)', (t) => _pumpBannerFlow(t, locale, 320));
    testWidgets('FeaturesEditor shows summary, badge, and expands ($tag)', (t) => _pumpFeaturesFlow(t, locale, 320));
    testWidgets('AppearanceEditor + OccasionThemeEditor reveal collapsed hex ($tag)',
        (t) => _pumpAppearanceFlow(t, locale, 320));
    testWidgets('ContactCategoriesScreen shows summary and jumps ($tag)', (t) => _pumpContactFlow(t, locale, 320));
    testWidgets('NotificationsAdminSection expands invalid tiles ($tag)',
        (t) => _pumpNotificationsFlow(t, locale, 320));
    testWidgets('DocEditor shows collapsed block badge and summary ($tag)', (t) => _pumpDocEditorFlow(t, locale, 320));
  }

  testWidgets('AppearanceEditor validation layout has zero overflow at 400px and 1400px', (tester) async {
    await _pumpAppearanceFlow(tester, const Locale('ar'), 400);
    await _pumpAppearanceFlow(tester, const Locale('en'), 1400);
  });

  testWidgets('Collapsed colors panel jump reveals and focuses last invalid hex', _pumpCollapsedLastHexJump);
  testWidgets('Tall error summary in AppearanceEditor retains invalid hex state', _pumpTallSummaryRetainsInvalidHex);
  testWidgets('ContactCategoriesScreen jump reaches off-screen bottom category', _pumpContactOffscreenJump);
  testWidgets('FeaturesEditor jump reaches off-screen collapsed page header', _pumpFeaturesOffscreenPageJump);
}
