import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/date_input.dart';
import 'package:church_portal/ui/admin/schedule_date_preview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('parseArabicFlexibleDate', () {
    test('accepts Latin, Arabic-Indic, Persian, mixed digits and slashes/dashes', () {
      expect(parseArabicFlexibleDate('10/12/2026'), DateTime(2026, 12, 10));
      expect(parseArabicFlexibleDate('5/6/2026'), DateTime(2026, 6, 5));
      expect(parseArabicFlexibleDate('05-06-2026'), DateTime(2026, 6, 5));
      expect(parseArabicFlexibleDate('2026/12/10'), DateTime(2026, 12, 10));
      expect(parseArabicFlexibleDate('2026-12-10'), DateTime(2026, 12, 10));
      expect(parseArabicFlexibleDate('2026-6-5'), DateTime(2026, 6, 5));
      expect(parseArabicFlexibleDate('١٠/١٢/٢٠٢٦'), DateTime(2026, 12, 10));
      expect(parseArabicFlexibleDate('٢٠٢٦-١٢-١٠'), DateTime(2026, 12, 10));
      expect(parseArabicFlexibleDate('۰۵/۰۶/۲۰۲۶'), DateTime(2026, 6, 5));
      expect(parseArabicFlexibleDate('05/٠٦/2026'), DateTime(2026, 6, 5));
    });

    test('strips invisible RTL/LTR bidi marks and surrounding whitespace', () {
      expect(parseArabicFlexibleDate('\u200F١٠/١٢/٢٠٢٦\u200E'), DateTime(2026, 12, 10));
      expect(parseArabicFlexibleDate(' \u202A05/06/2026\u202C '), DateTime(2026, 6, 5));
      expect(parseArabicFlexibleDate('\u061C2026-01-09\u2066\u2069'), DateTime(2026, 1, 9));
    });

    test('treats ambiguous dates as day-first and returns local DateTime', () {
      final parsed = parseArabicFlexibleDate('05/06/2026');
      expect(parsed, DateTime(2026, 6, 5));
      expect(parsed!.isUtc, isFalse);
    });

    test('validates leap years and rejects invalid calendar dates and formats', () {
      expect(parseArabicFlexibleDate('29/02/2024'), DateTime(2024, 2, 29));
      expect(parseArabicFlexibleDate('2028-02-29'), DateTime(2028, 2, 29));

      expect(parseArabicFlexibleDate(null), isNull);
      expect(parseArabicFlexibleDate(''), isNull);
      expect(parseArabicFlexibleDate('   '), isNull);
      expect(parseArabicFlexibleDate('abc'), isNull);
      expect(parseArabicFlexibleDate('05/06/26'), isNull);
      expect(parseArabicFlexibleDate('05/06-2026'), isNull);
      expect(parseArabicFlexibleDate('2026/12-10'), isNull);
      expect(parseArabicFlexibleDate('06/25/2026'), isNull);
      expect(parseArabicFlexibleDate('31/02/2026'), isNull);
      expect(parseArabicFlexibleDate('29/02/2025'), isNull);
      expect(parseArabicFlexibleDate('31/04/2026'), isNull);
      expect(parseArabicFlexibleDate('00/06/2026'), isNull);
      expect(parseArabicFlexibleDate('05/00/2026'), isNull);
    });
  });

  group('ArabicFlexibleDateLocalizationsDelegate & showDatePicker', () {
    Future<DateTime?> openAndSubmitDateText(
      WidgetTester tester, {
      required Locale locale,
      required DateTime initialDate,
      required String text,
    }) async {
      DateTime? picked;
      late MaterialLocalizations loc;

      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: appLocalizationsDelegates,
          theme: buildTheme(locale),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  loc = MaterialLocalizations.of(ctx);
                  picked = await showDatePicker(
                    context: ctx,
                    initialDate: initialDate,
                    firstDate: DateTime(2020, 1, 1),
                    lastDate: DateTime(2030, 12, 31),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      // Switch to text input mode.
      final editIcon = find.byIcon(Icons.edit_outlined);
      if (editIcon.evaluate().isNotEmpty) {
        await tester.tap(editIcon);
      } else {
        await tester.tap(find.byIcon(Icons.edit));
      }
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField), text);
      await tester.pump();
      await tester.tap(find.text(loc.okButtonLabel));
      await tester.pumpAndSettle();
      return picked;
    }

    testWidgets('formatCompactDate round-trips through parseCompactDate in Locale(ar)', (tester) async {
      late MaterialLocalizations arLoc;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: appLocalizationsDelegates,
          home: Builder(
            builder: (ctx) {
              arLoc = MaterialLocalizations.of(ctx);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      final date = DateTime(2026, 12, 10);
      final compact = arLoc.formatCompactDate(date);
      expect(arLoc.parseCompactDate(compact), date);
    });

    testWidgets('showDatePicker in Locale(ar) accepts Latin, ISO, and Arabic-Indic dates', (tester) async {
      for (final entry in <String, DateTime>{
        '10/12/2026': DateTime(2026, 12, 10),
        '2026/12/10': DateTime(2026, 12, 10),
        '2026-12-10': DateTime(2026, 12, 10),
        '05/06/2026': DateTime(2026, 6, 5),
        '١٠/١٢/٢٠٢٦': DateTime(2026, 12, 10),
      }.entries) {
        final result = await openAndSubmitDateText(
          tester,
          locale: const Locale('ar'),
          initialDate: DateTime(2026, 1, 1),
          text: entry.key,
        );
        expect(result, entry.value, reason: 'input=${entry.key}');
      }
    });

    testWidgets('showDatePicker in Locale(ar) rejects 2-digit year and mixed separators', (tester) async {
      for (final bad in const ['05/06/26', '05/06-2026']) {
        final result = await openAndSubmitDateText(
          tester,
          locale: const Locale('ar'),
          initialDate: DateTime(2026, 1, 1),
          text: bad,
        );
        expect(result, isNull, reason: 'bad input=$bad should stay open with validation error');
        expect(find.byType(DatePickerDialog), findsOneWidget);
        // Reset widget tree before the next iteration so the open dialog does not obscure 'open'.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    });

    testWidgets('showDatePicker in Locale(en) preserves standard US M/d/y parsing', (tester) async {
      final result = await openAndSubmitDateText(
        tester,
        locale: const Locale('en'),
        initialDate: DateTime(2026, 1, 1),
        text: '05/06/2026',
      );
      expect(result, DateTime(2026, 5, 6));
    });

    testWidgets('ScheduleDatePreviewSheet in Locale(ar) accepts typed Latin date 10/12/2026', (tester) async {
      late MaterialLocalizations arLoc;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: appLocalizationsDelegates,
          theme: buildTheme(const Locale('ar')),
          home: Builder(
            builder: (ctx) {
              arLoc = MaterialLocalizations.of(ctx);
              return Scaffold(
                body: ScheduleDatePreviewSheet(
                  liturgies: const [],
                  seasons: const [],
                  initialDate: DateTime(2026, 11, 6),
                  now: DateTime(2026, 11, 6, 12),
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('preview-pick-date')));
      await tester.pumpAndSettle();

      final editIcon = find.byIcon(Icons.edit_outlined);
      if (editIcon.evaluate().isNotEmpty) {
        await tester.tap(editIcon);
      } else {
        await tester.tap(find.byIcon(Icons.edit));
      }
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField), '10/12/2026');
      await tester.pump();
      await tester.tap(find.text(arLoc.okButtonLabel));
      await tester.pumpAndSettle();

      // Sheet button updates to show 10 December 2026 (Arabic digits).
      expect(find.textContaining('١٠'), findsWidgets);
      expect(find.textContaining('ديسمبر'), findsWidgets);
    });
  });
}
