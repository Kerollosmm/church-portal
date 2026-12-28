import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
import 'package:church_portal/ui/pages/contact_page.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:church_portal/ui/widgets/safe_markdown.dart';
import 'package:church_portal/ui/widgets/today_widgets.dart';

const _church = ChurchSettings(
  nameAr: 'كنيسة الشهيد العظيم مارمينا بالعصافرة',
  nameEn: 'St. Mina Church El-Asafra',
  addressAr: 'العصافرة قبلي، الإسكندرية',
  addressEn: 'El-Asafra, Alexandria',
  phones: [PhoneEntry(labelAr: 'المكتب', labelEn: 'Office', number: '035368888')],
);

double _contrastRatio(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  return (math.max(l1, l2) + 0.05) / (math.min(l1, l2) + 0.05);
}

Widget _scaledHarness(Widget child, Locale locale, {double scale = 2.0}) {
  return ProviderScope(
    overrides: [
      connectivityProvider.overrideWithValue(const AsyncData(false)),
      featuresProvider.overrideWithValue(FeatureSettings.defaults),
      featuresReadyProvider.overrideWithValue(true),
      repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
      settingsProvider.overrideWithStream((ref) => Stream.value(_church)),
      assistantVisibleProvider.overrideWithValue(true),
    ],
    child: MaterialApp(
      locale: locale,
      theme: buildTheme(locale),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, inner) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: inner!,
      ),
      home: Scaffold(body: child),
    ),
  );
}

List<File> _uiDartFiles() {
  final dir = Directory('lib/ui');
  return dir
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();
}

void main() {
  group('P17-3: 320px + 200% text scaling (RTL & LTR)', () {
    for (final locale in const [Locale('ar'), Locale('en')]) {
      testWidgets('AppShell renders without overflow and keeps 48dp home link (${locale.languageCode})',
          (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final router = GoRouter(
          initialLocation: '/',
          routes: [
            ShellRoute(
              builder: (_, state, child) => AppShell(location: state.uri.path, child: child),
              routes: [
                GoRoute(path: '/', builder: (_, _) => const SizedBox(height: 120)),
              ],
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(ProviderScope(
          overrides: [
            connectivityProvider.overrideWithValue(const AsyncData(false)),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            featuresReadyProvider.overrideWithValue(true),
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            settingsProvider.overrideWithStream((ref) => Stream.value(_church)),
          ],
          child: MaterialApp.router(
            locale: locale,
            theme: buildTheme(locale),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            routerConfig: router,
            builder: (context, inner) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2.0)),
              child: inner!,
            ),
          ),
        ));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final homeLink = find.byKey(const Key('appBarHomeLink'));
        expect(homeLink, findsOneWidget);
        final size = tester.getSize(homeLink);
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
      });

      testWidgets('LiveStreamBanner, SectionTitle, PosterHeading, Footer & SafeMarkdown do not overflow (${locale.languageCode})',
          (tester) async {
        tester.view.physicalSize = const Size(320, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(_scaledHarness(
          SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: const [
                LiveStreamBanner(),
                SectionTitle(
                  'مواعيد القداسات والاجتماعات',
                  accent: 'تسبحة وقداس',
                ),
                PosterHeading(
                  'اسأل الكنيسة',
                  accent: 'خدمة رقمية',
                ),
                SafeMarkdown(
                  '- عنصر أول طويل جدًا للاختبار\n12. عنصر مرقّم طويل جدًا للاختبار',
                  style: TextStyle(fontSize: 14),
                ),
                Footer(),
              ],
            ),
          ),
          locale,
        ));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final phoneBtn = find.byKey(const Key('footerPhone-035368888'));
        expect(phoneBtn, findsOneWidget);
        expect(tester.getSize(phoneBtn).height, greaterThanOrEqualTo(48));
      });

      testWidgets('ContactPage & AssistantPage scale cleanly at 320px / 200% (${locale.languageCode})',
          (tester) async {
        tester.view.physicalSize = const Size(320, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(_scaledHarness(const ContactPage(), locale));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(_scaledHarness(const AssistantPage(), locale));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final askInput = tester.widget<TextField>(find.byKey(const Key('askInput')));
        expect(askInput.decoration?.counterText, isNull);
      });
    }

    test('AppFonts.script default line height gives Arabic calligraphic diacritics breathing room', () {
      final style = AppFonts.script(size: 24);
      expect(style.height, greaterThanOrEqualTo(1.35));
    });
  });

  group('P17-3: 48dp touch targets & static UI hygiene guards', () {
    test('buildTheme enforces >= 48x48dp minimumSize and padded tap targets on buttons', () {
      final theme = buildTheme(const Locale('ar'));
      final iconMin = theme.iconButtonTheme.style?.minimumSize?.resolve(<WidgetState>{});
      final textMin = theme.textButtonTheme.style?.minimumSize?.resolve(<WidgetState>{});
      expect(iconMin, const Size(48, 48));
      expect(textMin, const Size(48, 48));
      expect(theme.iconButtonTheme.style?.tapTargetSize, MaterialTapTargetSize.padded);
      expect(theme.textButtonTheme.style?.tapTargetSize, MaterialTapTargetSize.padded);
    });

    test('no VisualDensity.compact overrides remain under lib/ui/', () {
      final hits = <String>[];
      for (final file in _uiDartFiles()) {
        final content = file.readAsStringSync();
        if (content.contains('VisualDensity.compact')) hits.add(file.path);
      }
      expect(hits, isEmpty);
    });

    test('no sub-12dp fontSize declarations remain under lib/ui/', () {
      final re = RegExp(r'fontSize:\s*(\d+(?:\.\d+)?)');
      final hits = <String>[];
      for (final file in _uiDartFiles()) {
        final content = file.readAsStringSync();
        for (final m in re.allMatches(content)) {
          final size = double.parse(m.group(1)!);
          if (size < 12.0) hits.add('${file.path}:${m.group(0)}');
        }
      }
      expect(hits, isEmpty);
    });

    test('no suppressed counterText: "" declarations remain under lib/ui/', () {
      final re = RegExp(r"counterText:\s*''");
      final hits = <String>[];
      for (final file in _uiDartFiles()) {
        if (re.hasMatch(file.readAsStringSync())) hits.add(file.path);
      }
      expect(hits, isEmpty);
    });
  });

  group('P17-3: SnackBar, Input, Dialog, Sheet & Picker theme parity across all 7 themes', () {
    for (final key in ThemePresets.occasions) {
      test('$key: SnackBar, Input, Dialog, Sheet, DatePicker & TimePicker themes are configured with contrast', () {
        final rawPal = ThemePresets.palettes[key]!.normalized();
        final theme = buildTheme(const Locale('ar'), palette: rawPal, key: key);
        final pal = OccasionColors(rawPal, key: key);

        // InputDecoration & disabled contrast (WCAG 1.4.11 >= 3:1).
        expect(theme.disabledColor, pal.disabledControl);
        expect(_contrastRatio(pal.disabledControl, pal.surface), greaterThanOrEqualTo(3.0));
        expect(theme.inputDecorationTheme.disabledBorder, isA<OutlineInputBorder>());
        expect(theme.inputDecorationTheme.errorBorder, isA<OutlineInputBorder>());
        expect(theme.inputDecorationTheme.focusedErrorBorder, isA<OutlineInputBorder>());
        expect(theme.inputDecorationTheme.errorMaxLines, 2);
        expect(theme.inputDecorationTheme.helperMaxLines, 2);

        // Unified floating SnackBar theme with >= 4.5:1 text & action contrast.
        final sb = theme.snackBarTheme;
        expect(sb.behavior, SnackBarBehavior.floating);
        expect(sb.shape, isA<RoundedRectangleBorder>());
        expect(sb.backgroundColor, isNotNull);
        expect(sb.contentTextStyle?.color, isNotNull);
        expect(sb.actionTextColor, isNotNull);
        expect(_contrastRatio(sb.contentTextStyle!.color!, sb.backgroundColor!), greaterThanOrEqualTo(4.5));
        expect(_contrastRatio(sb.actionTextColor!, sb.backgroundColor!), greaterThanOrEqualTo(4.5));

        // Dialog, BottomSheet, DatePicker & TimePicker theme parity with visible controlBorder hairlines.
        final dialogShape = theme.dialogTheme.shape as RoundedRectangleBorder?;
        expect(dialogShape, isNotNull);
        expect(dialogShape!.side.color, pal.controlBorder);

        final sheet = theme.bottomSheetTheme;
        expect(sheet.dragHandleColor, pal.controlBorder);
        expect(sheet.dragHandleSize, const Size(40, 4));
        expect(sheet.constraints?.maxWidth, 560);
        expect((sheet.shape as RoundedRectangleBorder?)?.side.color, pal.controlBorder);

        final datePickerShape = theme.datePickerTheme.shape as RoundedRectangleBorder?;
        expect(datePickerShape?.side.color, pal.controlBorder);

        final timePickerShape = theme.timePickerTheme.shape as RoundedRectangleBorder?;
        expect(timePickerShape?.side.color, pal.controlBorder);
      });
    }
  });
}
