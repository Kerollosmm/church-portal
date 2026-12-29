import 'dart:convert';
import 'dart:typed_data';

import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/core/l10n.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/domain/coptic_calendar.dart';
import 'package:church_portal/domain/date_input.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/readings.dart';
import 'package:church_portal/domain/rules.dart';
import 'package:church_portal/domain/time_format.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/validators/admin_input_parsers.dart';
import 'package:church_portal/ui/pages/about_page.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:church_portal/ui/widgets/item_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8/5+hHgAHggJ/PchI7wAAAABJRU5ErkJggg==',
);

class _FakeMediaRepo implements MediaRepository {
  final Map<String, Uint8List?> docs = {};

  @override
  Future<Uint8List?> load(String id) async => docs[id];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _wrapApp(Widget child, {MediaRepository? repo, Locale locale = const Locale('ar')}) => ProviderScope(
      overrides: [
        if (repo != null) mediaRepositoryProvider.overrideWithValue(repo),
        featuresStreamProvider.overrideWithStream((_) => Stream.value(FeatureSettings.defaults)),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        theme: buildTheme(locale),
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    );

void main() {
  group('Priest thumbnails on /about: face-centered crop & warm fallback medallion', () {
    setUp(() => MediaCache.instance.clear());

    testWidgets('loaded priest avatar uses upper/face-centered kPortraitAlignment', (tester) async {
      final repo = _FakeMediaRepo()..docs['p-ok'] = _tinyPng;
      await tester.pumpWidget(_wrapApp(
        const PriestCard(
          Priest(
            id: 'p-ok',
            name: 'القمص بموا غالي موسى',
            rank: 'hegumen',
            image: MediaImage.inline('p-ok'),
          ),
        ),
        repo: repo,
      ));
      await tester.pumpAndSettle();

      final view = tester.widget<MediaImageView>(find.byType(MediaImageView));
      expect(view.alignment, kPortraitAlignment);
      expect(view.fit, BoxFit.cover);
      expect(find.byKey(const Key('itemImage')), findsOneWidget);
      expect(find.byIcon(Icons.broken_image_outlined), findsNothing);
      expect(find.byKey(const Key('imageLoadError')), findsNothing);
    });

    testWidgets('missing or empty priest image renders warm fallback medallion with no broken icon', (tester) async {
      await tester.pumpWidget(_wrapApp(
        const Column(
          children: [
            PriestCard(Priest(id: 'p-empty', name: 'القس دوماديوس', photoUrl: '')),
            PriestCard(Priest(id: 'p-invalid', name: 'القس موسى', photoUrl: 'not-a-valid-url')),
          ],
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(HaloPortrait), findsNWidgets(2));
      expect(find.byType(HaloCrossFill), findsNWidgets(2));
      expect(find.byType(CircleAvatar), findsNothing);
      expect(find.byIcon(Icons.person), findsNothing);
      expect(find.byIcon(Icons.broken_image_outlined), findsNothing);
      expect(find.byIcon(Icons.refresh_rounded), findsNothing);
      expect(find.byKey(const Key('imageLoadError')), findsNothing);
    });

    testWidgets('failed priest avatar image falls back to warm medallion (never broken/retry icon) and disables lightbox',
        (tester) async {
      final repo = _FakeMediaRepo(); // 'p-broken' missing -> fails to load
      await tester.pumpWidget(_wrapApp(
        const PriestCard(
          Priest(
            id: 'p-broken',
            name: 'القمص بيجول صالح',
            rank: 'hegumen',
            image: MediaImage.inline('p-broken'),
          ),
        ),
        repo: repo,
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('imageLoadError')), findsNothing);
      expect(find.byKey(const Key('imageRetryButton')), findsNothing);
      expect(find.byIcon(Icons.broken_image_outlined), findsNothing);
      expect(find.byIcon(Icons.refresh_rounded), findsNothing);
      expect(find.byKey(const Key('itemImageTap')), findsNothing);
      expect(find.byType(HaloPortrait), findsOneWidget);
      expect(find.byType(HaloCrossFill), findsOneWidget);
      expect(find.byIcon(Icons.person), findsNothing);
    });

    for (final style in const ['card', 'banner']) {
      testWidgets('failed priest $style image shows warm HaloPortrait medallion instead of broken_image_outlined',
          (tester) async {
        final repo = _FakeMediaRepo();
        await tester.pumpWidget(_wrapApp(
          SizedBox(
            width: 360,
            child: PriestCard(
              Priest(
                id: 'p-broken-$style',
                name: 'القمص بضابا بخيت',
                rank: 'hegumen',
                imageStyle: style,
                image: MediaImage.inline('p-broken-$style'),
              ),
            ),
          ),
          repo: repo,
        ));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('imageLoadError')), findsNothing);
        expect(find.byIcon(Icons.broken_image_outlined), findsNothing);
        expect(find.byIcon(Icons.refresh_rounded), findsNothing);
        expect(find.byType(HaloPortrait), findsOneWidget);
        expect(find.byType(HaloCrossFill), findsOneWidget);
      });
    }
  });

  group('Central Western numerals sweep & admin Eastern input preservation', () {
    test('central date, Coptic calendar, verse, prose, and scripture formatters emit Western digits', () {
      final easternRe = RegExp(r'[٠-٩]');
      final outputs = <String>[
        formatDate(DateTime(2026, 5, 14), arabic: true),
        formatDayMonth(DateTime(2027, 6, 23), arabic: true),
        formatLooseDate('1998-03-21', arabic: true),
        formatLooseDate('١٩٩٨', arabic: true),
        formatDateTime(DateTime.utc(2026, 5, 14, 15, 30), arabic: true),
        const CopticDate(1743, 2, 25).format(arabic: true),
        formatVerseNumber('١٦', arabic: true),
        formatBidiScriptureRef('مزمور ٥١: ١٠', isRtl: true),
        localizeArabicDisplayDigits('تأسست عام ١٩٦٨ في العصافرة ٤٥'),
        formatArabicProse('استشهد عام ٤٠٨م.', arabic: true),
      ];
      for (final out in outputs) {
        expect(easternRe.hasMatch(out), isFalse, reason: 'Unexpected Eastern digit in "$out"');
      }
      expect(formatDate(DateTime(2026, 5, 14), arabic: true), '14 مايو 2026');
      expect(const CopticDate(1743, 2, 25).format(arabic: true), '25 بابه 1743 ش');
      expect(formatVerseNumber('١٦', arabic: true), '16');
      expect(formatBidiScriptureRef('مزمور ٥١: ١٠', isRtl: true), 'مزمور \u206651: 10\u2069');
      expect(formatArabicProse('استشهد عام ٤٠٨م.', arabic: true), 'استشهد عام 408 م.');
    });

    testWidgets('l10n, localDigits, and Arabic MaterialLocalizations emit Western digits', (tester) async {
      late BuildContext arCtx;
      await tester.pumpWidget(_wrapApp(
        Builder(builder: (c) {
          arCtx = c;
          return const TimeRangeText('06:30', '08:30', arabicIndic: true);
        }),
      ));
      await tester.pumpAndSettle();

      expect(localDigits(arCtx, '١٢٣'), '123');
      expect(arCtx.inDays(5), 'بعد 5 أيام');
      expect(arCtx.dayCount(12), '12 يومًا');
      expect(arCtx.tr('footerSignature'), contains('45'));
      expect(arCtx.tr('footerSignature'), isNot(contains('٤٥')));
      expect(find.text('\u206706:30 ص – 08:30 ص\u2069'), findsOneWidget);

      final loc = MaterialLocalizations.of(arCtx);
      expect(loc.formatDecimal(1234), '1,234');
      expect(loc.formatYear(DateTime(2026, 12, 10)), '2026');
      expect(loc.formatCompactDate(DateTime(2026, 12, 10)), '10/12/2026');
    });

    test('admin Eastern Arabic-Indic numeral input parsing is preserved', () {
      expect(normalizeDigits('٠١٢٣٤٥٦٧٨٩'), '0123456789');
      expect(parseArabicFlexibleDate('١٠/١٢/٢٠٢٦'), DateTime(2026, 12, 10));
      expect(parseArabicFlexibleDate('٢٠٢٦-١٢-١٠'), DateTime(2026, 12, 10));
      expect(parseLooseDate('٢٠٢٤-٠٢'), (year: 2024, month: 2, day: null));
      expect(parseHm(normalizeDigits('٠٧:٣٠')), 450);
    });
  });
}
