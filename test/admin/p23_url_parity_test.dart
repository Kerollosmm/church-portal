import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/ui/admin/alert_editor_helpers.dart';
import 'package:church_portal/ui/admin/validators/admin_block_validators.dart';
import 'package:church_portal/ui/admin/validators/admin_input_parsers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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

    test('validateLinkBlockUrl accepts /news and https while rejecting non-public paths', () {
      expect(validateLinkBlockUrl('/news'), isNull);
      expect(validateLinkBlockUrl('/mass-schedule'), isNull);
      expect(validateLinkBlockUrl('https://example.com'), isNull);
      expect(validateLinkBlockUrl('/app/church.apk'), 'invalidUrl');
      expect(validateLinkBlockUrl('/not-a-route'), 'invalidUrl');
      expect(validateLinkBlockUrl('   '), 'required');
    });

    test('evaluateAlertPreviewLink accepts /news and rejects whitespace/backslash or unknown routes', () {
      const features = FeatureSettings();
      expect(evaluateAlertPreviewLink('/news', features: features), AlertPreviewLinkStatus.valid);
      expect(evaluateAlertPreviewLink('/about\\x', features: features), AlertPreviewLinkStatus.invalid);
      expect(evaluateAlertPreviewLink('/not-a-route', features: features), AlertPreviewLinkStatus.invalid);
    });
  });
}
