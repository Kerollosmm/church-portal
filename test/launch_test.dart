import 'package:church_portal/core/launch.dart';
import 'package:church_portal/domain/models.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('plugins.flutter.io/url_launcher');

  List<Map<Object?, Object?>> installMockLauncher() {
    final calls = <Map<Object?, Object?>>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'launch' && call.arguments is Map) {
        calls.add(Map<Object?, Object?>.from(call.arguments as Map));
        return true;
      }
      if (call.method == 'canLaunch') return true;
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });
    return calls;
  }

  test('openUrl launches allowlisted https, http, tel, mailto, and scheme-less URLs', () async {
    final calls = installMockLauncher();

    expect(await openUrl('https://example.org'), isTrue);
    expect(await openUrl('http://example.org'), isTrue);
    expect(await openUrl('  HTTPS://example.org/path  '), isTrue);
    expect(await openUrl('facebook.com/church'), isTrue);
    expect(await openUrl('//example.org/path'), isTrue);
    expect(await openUrl('tel:+201000000000'), isTrue);
    expect(await openUrl('mailto:info@example.org'), isTrue);

    expect(calls.map((c) => c['url']).toList(), [
      'https://example.org',
      'http://example.org',
      'https://example.org/path',
      'https://facebook.com/church',
      'https://example.org/path',
      'tel:+201000000000',
      'mailto:info@example.org',
    ]);
  });

  test('openUrl blocks non-allowlisted schemes and hostless or empty URLs', () async {
    final calls = installMockLauncher();

    for (final blocked in const [
      'example-custom-scheme://marker',
      'javascript:alert(1)',
      'intent://scan/#Intent;end',
      'file:///etc/passwd',
      'data:text/html,hi',
      'https://',
      '',
      '   ',
    ]) {
      expect(await openUrl(blocked), isFalse, reason: blocked);
    }

    expect(calls, isEmpty);
  });

  test('openUrl returns false when platform launchUrl returns false or throws', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'launch') return false;
      if (call.method == 'canLaunch') return true;
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    expect(await openUrl('https://wa.me/?text=hello'), isFalse);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'launch') throw PlatformException(code: 'BLOCKED');
      return true;
    });
    expect(await openUrl('https://wa.me/?text=hello'), isFalse);
  });

  test('openWhatsApp returns true on launch success and false on failure or PlatformException', () async {
    final calls = installMockLauncher();
    expect(await openWhatsApp('', text: 'hello church'), isTrue);
    expect(calls, hasLength(1));
    expect(calls.single['url'], 'https://wa.me/?text=hello%20church');

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'launch') return false;
      if (call.method == 'canLaunch') return true;
      return null;
    });
    expect(await openWhatsApp('', text: 'hello church'), isFalse);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'launch') throw PlatformException(code: 'UNAVAILABLE');
      return true;
    });
    expect(await openWhatsApp('', text: 'hello church'), isFalse);
  });

  test('mapsSearchUrl returns valid http(s) mapsUrl and falls back on custom schemes', () {
    ChurchSettings settingsWith(String mapsUrl) => ChurchSettings(
      nameAr: 'كنيسة',
      nameEn: 'Church',
      addressAr: 'العصافرة',
      addressEn: 'El-Asafra',
      mapsQuery: 'St Maximos Church',
      mapsUrl: mapsUrl,
    );
    expect(
      mapsSearchUrl(settingsWith('  https://maps.google.com/?q=church  ')),
      'https://maps.google.com/?q=church',
    );
    for (final bad in const [
      'example-custom-scheme://marker',
      'javascript:alert(1)',
      'https://',
      '',
    ]) {
      expect(
        mapsSearchUrl(settingsWith(bad)),
        'https://www.google.com/maps/search/?api=1&query=St%20Maximos%20Church',
      );
    }
  });
}
