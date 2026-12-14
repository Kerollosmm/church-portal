import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

SeedData _servicesSeed() {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  raw['facilities'] = <String, dynamic>{
    'nursery': {
      'type': 'nursery',
      'nameAr': 'حضانة الكنيسة',
      'nameEn': 'Church nursery',
      'descAr': 'حضانة للأطفال — التفاصيل في انتظار تأكيد الكنيسة.',
      'descEn': 'Pending church confirmation.',
      'visible': true,
      'order': 1,
    },
    'halls': {
      'type': 'halls',
      'nameAr': 'القاعات والمناسبات',
      'nameEn': 'Halls',
      'descAr': 'قاعات متاحة للحجز الكنسي',
      'descEn': 'Halls available for parish booking',
      'detailsAr': 'تفاصيل حجز القاعات وشروط الاستخدام.',
      'detailsEn': 'Hall booking details and usage guidelines.',
      'visible': true,
      'order': 2,
    },
  };
  return SeedData(raw);
}

final _now = CairoTime.at(2026, 11, 1, 12 * 60).toUtc();

Future<(GoRouter, ProviderContainer)> _pumpApp(
  WidgetTester tester, {
  required Size size,
  required Locale locale,
  required String initial,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  MediaCache.instance.clear();
  final container = ProviderContainer(overrides: [
    repositoryProvider.overrideWithValue(SeedRepository(_servicesSeed())),
    mediaRepositoryProvider.overrideWithValue(null),
    nowProvider.overrideWith((ref) => Stream.value(_now)),
    localeProvider.overrideWith(() => _FixedLocale(locale)),
  ]);
  addTearDown(container.dispose);
  final router = container.read(routerProvider);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        theme: buildTheme(locale),
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (initial != '/') {
    router.go(initial);
    await tester.pumpAndSettle();
  }
  return (router, container);
}

class _FixedLocale extends LocaleNotifier {
  final Locale _loc;
  _FixedLocale(this._loc);
  @override
  Locale build() => _loc;
}

Future<void> _pumpEditor(
  WidgetTester tester, {
  required Size size,
  required Locale locale,
  Map<String, dynamic>? data,
}) async {
  registerAdminStrings();
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final def = collectionById('facilities')!;
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: appLocalizationsDelegates,
      theme: buildTheme(locale),
      home: Directionality(
        textDirection: locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr,
        child: DocEditor(
          title: locale.languageCode == 'ar' ? 'تعديل' : 'Edit',
          help: '',
          fields: def.fields,
          def: def,
          docId: 'nursery',
          data: data,
          onSave: (_) async {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  const sizes = [
    Size(320, 2400),
    Size(400, 2400),
    Size(1400, 2400),
  ];

  for (final locale in const [Locale('ar'), Locale('en')]) {
    for (final size in sizes) {
      testWidgets(
        'public card non-tappable and /public-services/nursery shows ContentUnavailable (${locale.languageCode} ${size.width.toInt()}px)',
        (tester) async {
          final isAr = locale.languageCode == 'ar';
          final (router, _) = await _pumpApp(
            tester,
            size: size,
            locale: locale,
            initial: '/public-services',
          );
          expect(tester.takeException(), isNull);

          // Both cards remain listed, but nursery has no Details link while halls does.
          final nurseryTitle = isAr ? 'حضانة الكنيسة' : 'Church nursery';
          expect(find.text(nurseryTitle), findsOneWidget);
          expect(find.byKey(const Key('detailsLink-nursery')), findsNothing);
          expect(find.byKey(const Key('detailsLink-halls')), findsOneWidget);

          // Tapping nursery card stays on /public-services.
          await tester.tap(find.text(nurseryTitle));
          await tester.pumpAndSettle();
          expect(router.routerDelegate.currentConfiguration.uri.path, '/public-services');

          // Direct navigation to /public-services/nursery renders unavailable fallback (noindex).
          router.go('/public-services/nursery');
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byKey(const Key('itemUnavailable')), findsOneWidget);
          expect(find.text(nurseryTitle), findsNothing);
        },
      );

      testWidgets(
        'DocEditor displays inline hint on empty facilities doc (${locale.languageCode} ${size.width.toInt()}px)',
        (tester) async {
          final isAr = locale.languageCode == 'ar';
          final expectedHint = isAr
              ? 'صفحة التفاصيل مخفية عن الزوار حتى يتم إضافة وصف أو مواعيد أو تليفون أو تفاصيل.'
              : 'The detail page is hidden from visitors until description, hours, phone, or details are added.';

          await _pumpEditor(
            tester,
            size: size,
            locale: locale,
            data: const {
              'type': 'nursery',
              'nameAr': 'حضانة الكنيسة',
              'nameEn': 'Church nursery',
              'descAr': 'حضانة للأطفال — التفاصيل في انتظار تأكيد الكنيسة.',
              'visible': true,
            },
          );
          expect(tester.takeException(), isNull);
          expect(find.byKey(const Key('facility-empty-detail-hint')), findsOneWidget);
          expect(find.text(expectedHint), findsOneWidget);

          // Filling a real description clears the hint live.
          await tester.enterText(find.byKey(const ValueKey('field-descAr')), 'خدمة يومية للأطفال');
          await tester.pump();
          expect(find.byKey(const Key('facility-empty-detail-hint')), findsNothing);
        },
      );

      testWidgets(
        'DocEditor hint updates live when editing and removing extraFields rows (${locale.languageCode} ${size.width.toInt()}px)',
        (tester) async {
          final isAr = locale.languageCode == 'ar';
          await _pumpEditor(
            tester,
            size: size,
            locale: locale,
            data: const {
              'type': 'nursery',
              'nameAr': 'حضانة الكنيسة',
              'nameEn': 'Church nursery',
              'visible': true,
            },
          );
          expect(tester.takeException(), isNull);
          expect(find.byKey(const Key('facility-empty-detail-hint')), findsOneWidget);

          // Dirty the form via nameAr first so subsequent _markDirty calls keep _dirty == true.
          await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'حضانة مارمينا');
          await tester.pump();
          expect(find.byKey(const Key('facility-empty-detail-hint')), findsOneWidget);

          final detailsTile = find.byKey(const ValueKey('group-details'));
          await tester.ensureVisible(detailsTile);
          await tester.tap(detailsTile);
          await tester.pumpAndSettle();

          final addRowBtn = find.text(isAr ? 'إضافة صف' : 'Add row');
          await tester.ensureVisible(addRowBtn);
          await tester.tap(addRowBtn);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('facility-empty-detail-hint')), findsOneWidget);

          final rowTitle = find.byKey(const ValueKey('field-titleAr'));
          await tester.ensureVisible(rowTitle);
          await tester.enterText(rowTitle, 'الفئة العمرية');
          await tester.pump();
          expect(find.byKey(const Key('facility-empty-detail-hint')), findsNothing);

          // Removing the row restores the hint cleanly without touching a disposed row controller.
          final removeBtn = find.text(isAr ? 'إزالة' : 'Remove');
          await tester.ensureVisible(removeBtn);
          await tester.tap(removeBtn);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byKey(const Key('facility-empty-detail-hint')), findsOneWidget);
        },
      );
    }
  }
}
