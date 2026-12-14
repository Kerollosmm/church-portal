import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/launch.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _directionsKey = Key('addressDirectionsBtn');
const _openMapsKey = Key('addressOpenMapsBtn');
const _copyKey = Key('addressCopyBtn');
const _urlChannel = MethodChannel('plugins.flutter.io/url_launcher');

class _StubContactRepo extends SeedRepository {
  final ChurchSettings customSettings;
  final FeatureSettings customFeatures;

  _StubContactRepo(super.seed, {required this.customSettings, required this.customFeatures});

  @override
  Stream<ChurchSettings> settings() => Stream.value(customSettings);

  @override
  Stream<FeatureSettings> features() => Stream.value(customFeatures);
}

SeedData _loadSeed() {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  return SeedData(raw);
}

ChurchSettings _sampleSettings() => const ChurchSettings(
      nameAr: 'كنيسة القديسين مكسيموس ودوماديوس',
      nameEn: 'Sts. Maximos & Domadius Church',
      addressAr: 'نهاية شارع ٤٥، العصافرة قبلي، الإسكندرية',
      addressEn: 'End of Street 45, El-Asafra Qebly, Alexandria',
      transportAr: 'استخدم زر الاتجاهات للوصول بالـ GPS',
      transportEn: 'Use the Directions button for GPS navigation',
      mapsQuery: '31.267,30.014',
      lat: 31.267,
      lng: 30.014,
    );

List<String> _installUrlLauncherMock() {
  final launched = <String>[];
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_urlChannel, (call) async {
    if (call.method == 'launch' && call.arguments is Map) {
      final url = (call.arguments as Map)['url'];
      if (url is String) launched.add(url);
      return true;
    }
    return call.method == 'canLaunch' ? true : null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(_urlChannel, null));
  return launched;
}

List<String> _installClipboardMock({bool fail = false}) {
  final copied = <String>[];
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      if (fail) throw PlatformException(code: 'denied');
      final text = (call.arguments as Map?)?['text'];
      if (text is String) copied.add(text);
    }
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return copied;
}

Future<void> _pumpContact(
  WidgetTester tester, {
  required ChurchSettings settings,
  FeatureSettings? features,
  Locale locale = const Locale('ar'),
  Size size = const Size(390, 900),
  double textScale = 1.0,
}) async {
  final activeFeatures = features ?? FeatureSettings.defaults;
  final repo = _StubContactRepo(
    _loadSeed(),
    customSettings: settings,
    customFeatures: activeFeatures,
  );
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(repo),
        featuresProvider.overrideWithValue(activeFeatures),
        nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60).toUtc())),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const Scaffold(body: ContactPage(highlightId: 'contact')),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CairoTime.ensureInitialized);

  group('Contact Address card actions', () {
    testWidgets('Arabic RTL shows chips, launches directions, and copies Arabic address', (tester) async {
      final settings = _sampleSettings();
      final launched = _installUrlLauncherMock();
      final copied = _installClipboardMock();

      await _pumpContact(tester, settings: settings, locale: const Locale('ar'));

      expect(find.byKey(_directionsKey), findsOneWidget);
      expect(find.byKey(_copyKey), findsOneWidget);
      expect(find.text('نسخ العنوان'), findsOneWidget);

      await tester.ensureVisible(find.byKey(_directionsKey));
      await tester.tap(find.byKey(_directionsKey));
      await tester.pump();
      expect(launched, [mapsDirectionsUrl(settings)]);

      await tester.ensureVisible(find.byKey(_copyKey));
      await tester.tap(find.byKey(_copyKey));
      await tester.pumpAndSettle();
      expect(copied, [settings.addressAr]);
      expect(find.text('تم النسخ'), findsOneWidget);
    });

    testWidgets('English LTR shows English labels and copies English address', (tester) async {
      final settings = _sampleSettings();
      final copied = _installClipboardMock();

      await _pumpContact(tester, settings: settings, locale: const Locale('en'));

      expect(find.byKey(_directionsKey), findsOneWidget);
      expect(find.byKey(_copyKey), findsOneWidget);
      expect(find.text('Copy address'), findsOneWidget);

      await tester.ensureVisible(find.byKey(_copyKey));
      await tester.tap(find.byKey(_copyKey));
      await tester.pumpAndSettle();
      expect(copied, [settings.addressEn]);
      expect(find.text('Copied'), findsOneWidget);
    });

    testWidgets('clipboard error shows selectable fallback SnackBar with address', (tester) async {
      final settings = _sampleSettings();
      _installClipboardMock(fail: true);

      await _pumpContact(tester, settings: settings, locale: const Locale('ar'));

      await tester.ensureVisible(find.byKey(_copyKey));
      await tester.tap(find.byKey(_copyKey));
      await tester.pumpAndSettle();

      expect(find.byType(SelectableText), findsOneWidget);
      expect(find.text('تعذّر نسخ العنوان: ${settings.addressAr}'), findsOneWidget);
    });

    testWidgets('empty settings hides Directions, Maps, and Copy address actions', (tester) async {
      const empty = ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: '', addressEn: '');
      await _pumpContact(tester, settings: empty);

      expect(find.byKey(_directionsKey), findsNothing);
      expect(find.byKey(_openMapsKey), findsNothing);
      expect(find.byKey(_copyKey), findsNothing);
    });

    testWidgets('coordinates-only settings shows Directions and Maps, hides Copy address', (tester) async {
      const coordsOnly = ChurchSettings(
        nameAr: 'كنيسة',
        nameEn: 'Church',
        addressAr: '',
        addressEn: '',
        lat: 31.267,
        lng: 30.014,
      );
      final launched = _installUrlLauncherMock();

      await _pumpContact(tester, settings: coordsOnly);

      expect(find.byKey(_directionsKey), findsOneWidget);
      expect(find.byKey(_openMapsKey), findsOneWidget);
      expect(find.byKey(_copyKey), findsNothing);

      await tester.ensureVisible(find.byKey(_directionsKey));
      await tester.tap(find.byKey(_directionsKey));
      await tester.pump();
      expect(launched, [mapsDirectionsUrl(coordsOnly)]);
    });

    testWidgets('disabled Sections.contactInfo hides Address card actions', (tester) async {
      final features = FeatureSettings.defaults.copyWith(
        sections: {...FeatureSettings.defaults.sections, Sections.contactInfo: false},
      );
      await _pumpContact(tester, settings: _sampleSettings(), features: features);

      expect(find.byKey(_directionsKey), findsNothing);
      expect(find.byKey(_copyKey), findsNothing);
    });

    testWidgets('wraps cleanly without overflow at 320 px and 200% text scale in AR and EN', (tester) async {
      final errors = <FlutterErrorDetails>[];
      final previous = FlutterError.onError;
      FlutterError.onError = errors.add;
      addTearDown(() => FlutterError.onError = previous);

      for (final locale in const [Locale('ar'), Locale('en')]) {
        await _pumpContact(
          tester,
          settings: _sampleSettings(),
          locale: locale,
          size: const Size(320, 900),
          textScale: 2.0,
        );
        expect(find.byKey(_directionsKey), findsOneWidget);
        expect(find.byKey(_copyKey), findsOneWidget);
      }

      expect(errors, isEmpty);
    });
  });
}
