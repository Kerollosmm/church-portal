import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/alert_editor_helpers.dart';
import 'package:church_portal/ui/admin/validators/admin_block_validators.dart';
import 'package:church_portal/ui/admin/validators/admin_field_validators.dart';
import 'package:church_portal/ui/admin/validators/admin_input_parsers.dart';
import 'package:church_portal/ui/admin/whatsapp_share_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('PR-23.3 URL validator & public-route parity', () {
    test('canonicalRoute includes /news', () {
      expect(canonicalRoute('/news'), '/news');
    });

    test('isValidUrl preserves arbitrary paths unless publicRouteOnly is set and rejects whitespace/backslashes', () {
      expect(isValidUrl('/app/church.apk', allowPath: true), isTrue);
      expect(isValidUrl('/news', allowPath: true, publicRouteOnly: true), isTrue);
      expect(isValidUrl('/app/church.apk', allowPath: true, publicRouteOnly: true), isFalse);
      expect(isValidUrl('/unknown-route', allowPath: true, publicRouteOnly: true), isFalse);
      expect(isValidUrl('/about\\evil', allowPath: true), isFalse);
      expect(isValidUrl('/about\tevil', allowPath: true), isFalse);
      expect(isValidUrl('https://example.com/a\nb'), isFalse);
      expect(isValidUrl('https://example.com/a\\b'), isFalse);
      expect(isValidUrl('https://example.com/ok'), isTrue);
    });

    test('validateLinkBlockUrl accepts /news and https while rejecting non-public paths with invalidPublicUrl', () {
      expect(validateLinkBlockUrl('/news'), isNull);
      expect(validateLinkBlockUrl('/mass-schedule'), isNull);
      expect(validateLinkBlockUrl('https://example.com'), isNull);
      expect(validateLinkBlockUrl('example.com/events'), isNull);
      expect(validateLinkBlockUrl('/app/church.apk'), 'invalidPublicUrl');
      expect(validateLinkBlockUrl('/not-a-route'), 'invalidPublicUrl');
      expect(validateLinkBlockUrl('   '), 'required');
    });

    test('evaluateAlertPreviewLink accepts /news and rejects whitespace/backslash or unknown routes', () {
      const features = FeatureSettings();
      expect(evaluateAlertPreviewLink('/news', features: features), AlertPreviewLinkStatus.valid);
      expect(evaluateAlertPreviewLink('/about\\x', features: features), AlertPreviewLinkStatus.invalid);
      expect(evaluateAlertPreviewLink('/not-a-route', features: features), AlertPreviewLinkStatus.invalid);
    });

    test('normalizeUrlInput and isValidUrl handle bare host:port and reject malformed dot-edge hosts', () {
      expect(normalizeUrlInput('example.com:8080/events'), 'https://example.com:8080/events');
      expect(normalizeUrlInput('\u200Eexample.com/events\u200F'), 'https://example.com/events');
      expect(isValidUrl('example.com:8080/events'), isTrue);
      expect(isValidUrl('192.168.1.10:8080/stream'), isTrue);
      expect(isValidUrl('https://.com'), isFalse);
      expect(isValidUrl('https://example.com.'), isFalse);
      expect(isValidUrl('https://foo..bar'), isFalse);
      expect(isValidUrl('https://.sub.example.com'), isFalse);
    });

    test('evaluateAlertPreviewLink normalizes bare hosts and BiDi marks on internal/external links', () {
      final newsOff = FeatureSettings.defaults.copyWith(
        sections: {...FeatureSettings.defaults.sections, Sections.alerts: false},
      );
      expect(
        evaluateAlertPreviewLink('example.com/events', features: FeatureSettings.defaults),
        AlertPreviewLinkStatus.valid,
      );
      expect(
        evaluateAlertPreviewLink('\u200Eexample.com/events\u200F', features: FeatureSettings.defaults),
        AlertPreviewLinkStatus.valid,
      );
      expect(
        evaluateAlertPreviewLink('\u200E/news\u200F', features: newsOff),
        AlertPreviewLinkStatus.disabled,
      );
      expect(
        evaluateAlertPreviewLink('\u200E/news\u200F', features: FeatureSettings.defaults),
        AlertPreviewLinkStatus.valid,
      );
    });

    testWidgets('adminDocShareWarnings detects BiDi-wrapped disabled alert link', (tester) async {
      registerAdminStrings();
      final newsOff = FeatureSettings.defaults.copyWith(
        sections: {...FeatureSettings.defaults.sections, Sections.alerts: false},
      );
      late List<String> warnings;
      await tester.pumpWidget(
        adminTestApp(
          locale: const Locale('en'),
          Scaffold(
            body: Builder(
              builder: (ctx) {
                warnings = adminDocShareWarnings(ctx, (
                  collection: 'alerts',
                  data: const {'titleAr': 'خبر', 'link': '\u200E/news\u200F', 'active': true},
                  features: newsOff,
                  nowCairo: CairoTime.at(2026, 12, 15, 12 * 60),
                  unsaved: false,
                  isHiddenOverride: null,
                  categoryHasContent: null,
                ));
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      expect(warnings, contains(adminStrings['waWarnDisabledRoute']![1]));
    });

    test('alerts.link and pages.blocks url enforce publicRouteOnly via validateFieldValue', _testPublicRouteSchemaFields);
    test('other allowPath fields keep publicRouteOnly false and accept /app/church.apk', _testNonPublicAllowPathFields);
  });
}

void _testPublicRouteSchemaFields() {
  final alertLink = collectionById('alerts')!.fields.firstWhere((f) => f.key == 'link');
  final pageBlockUrl = collectionById('pages')!
      .fields
      .firstWhere((f) => f.key == 'blocks')
      .subFields
      .firstWhere((f) => f.key == 'url');

  expect(alertLink.publicRouteOnly, isTrue);
  expect(pageBlockUrl.publicRouteOnly, isTrue);

  // Empty handling: alerts.link is optional; pages.blocks url is required.
  expect(validateFieldValue(alertLink, ''), isNull);
  expect(validateFieldValue(pageBlockUrl, ''), 'required');

  for (final field in [alertLink, pageBlockUrl]) {
    for (final bad in ['/admin', '/unknown-route', '/app/church.apk', '//evil.com', '/news\\x', '/news bad']) {
      expect(validateFieldValue(field, bad), 'invalidPublicUrl', reason: '${field.key} should reject $bad');
    }
    for (final good in ['/news', '/mass-schedule', '/page/my-page', '/section/youth', 'https://example.com']) {
      expect(validateFieldValue(field, good), isNull, reason: '${field.key} should accept $good');
    }
  }
}

void _testNonPublicAllowPathFields() {
  final apk64 = appInstallDoc.fields.firstWhere((f) => f.key == 'installAndroidUrl');
  final apk32 = appInstallDoc.fields.firstWhere((f) => f.key == 'installAndroidUrl32');
  final entryExternal = collectionById('entries')!.fields.firstWhere((f) => f.key == 'externalUrl');
  final dayEventLink = todaySettingsDoc.fields
      .firstWhere((f) => f.key == 'dayEvents')
      .subFields
      .firstWhere((f) => f.key == 'link');

  for (final field in [apk64, apk32, entryExternal, dayEventLink]) {
    expect(field.allowPath, isTrue, reason: '${field.key} keeps allowPath');
    expect(field.publicRouteOnly, isFalse, reason: '${field.key} keeps publicRouteOnly false');
    expect(validateFieldValue(field, '/app/church.apk'), isNull, reason: '${field.key} accepts /app/church.apk');
  }
}
