import 'package:church_portal/core/date_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('appLocalizationsDelegates 2-locale restriction', () {
    test('supports only ar and en locales and rejects unused locales', () {
      for (final supported in const [
        Locale('ar'),
        Locale('ar', 'EG'),
        Locale('en'),
        Locale('en', 'US'),
      ]) {
        expect(
          appLocalizationsDelegates.every((d) => d.isSupported(supported)),
          isTrue,
          reason: 'Expected all delegates to support $supported',
        );
      }

      for (final unsupported in const [Locale('fr'), Locale('de'), Locale('es'), Locale('zh')]) {
        expect(
          appLocalizationsDelegates.any((d) => d.isSupported(unsupported)),
          isFalse,
          reason: 'Unused locale $unsupported must not be supported in web bundle',
        );
      }
    });

    testWidgets('provides Arabic Material and RTL Widgets localizations', (tester) async {
      late MaterialLocalizations mat;
      late WidgetsLocalizations wid;
      late TextDirection dir;

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: appLocalizationsDelegates,
          home: Builder(
            builder: (ctx) {
              mat = MaterialLocalizations.of(ctx);
              wid = WidgetsLocalizations.of(ctx);
              dir = Directionality.of(ctx);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(dir, TextDirection.rtl);
      expect(wid.copyButtonLabel, 'نسخ');
      expect(mat.okButtonLabel, isNotEmpty);
      expect(mat.okButtonLabel, isNot('OK'));
      expect(mat.parseCompactDate('١٠/١٢/٢٠٢٦'), DateTime(2026, 12, 10));
      expect(mat.formatFullDate(DateTime(2026, 12, 10)), contains('ديسمبر'));
      expect(mat.formatDecimal(12), isNotEmpty);
    });

    testWidgets('provides English Material and LTR Widgets localizations', (tester) async {
      late MaterialLocalizations mat;
      late WidgetsLocalizations wid;
      late TextDirection dir;

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: appLocalizationsDelegates,
          home: Builder(
            builder: (ctx) {
              mat = MaterialLocalizations.of(ctx);
              wid = WidgetsLocalizations.of(ctx);
              dir = Directionality.of(ctx);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(dir, TextDirection.ltr);
      expect(wid.copyButtonLabel, 'Copy');
      expect(mat.okButtonLabel, 'OK');
      expect(mat.parseCompactDate('12/10/2026'), DateTime(2026, 12, 10));
      expect(mat.formatFullDate(DateTime(2026, 12, 10)), contains('December'));
      expect(mat.formatDecimal(12), '12');
    });
  });
}
