import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/contact_admin.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

ContactSettings _settingsWithProtectedAndCustom() => const ContactSettings([
      ContactCategory(slot: 'c1', labelAr: 'استفسار عام', labelEn: 'General inquiry', order: 10),
      ContactCategory(
        slot: 'c2',
        labelAr: 'حجز قاعة',
        labelEn: 'Hall booking',
        kind: ContactKinds.booking,
        order: 20,
        subtypes: [
          ContactSubtype('wedding', 'فرح', 'Wedding'),
          ContactSubtype('condolence', 'عزاء', 'Condolence'),
          ContactSubtype('type1', 'مؤتمر', 'Conference'),
        ],
      ),
      ContactCategory(
        slot: 'c3',
        labelAr: 'حجز قاعة فرعية',
        labelEn: 'Secondary hall',
        kind: ContactKinds.booking,
        order: 30,
        subtypes: [ContactSubtype('type2', 'ندوة', 'Seminar')],
      ),
    ]);

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
    registerAdminStrings();
  });

  group('Protected booking subtype domain helpers', () {
    test('identifies wedding and condolence as protected built-in keys', () {
      expect(ContactSettings.protectedSubtypes, {'wedding', 'condolence'});
      expect(const ContactSubtype('wedding', 'فرح', 'Wedding').isProtected, isTrue);
      expect(const ContactSubtype('condolence', 'عزاء', 'Condolence').isProtected, isTrue);
      expect(const ContactSubtype('type1', 'مؤتمر', 'Conference').isProtected, isFalse);
      expect(const ContactSubtype('', 'فارغ', '').isProtected, isFalse);
    });

    test('ContactCategory.hasProtectedSubtypes detects built-in subtypes', () {
      final cfg = _settingsWithProtectedAndCustom();
      expect(cfg.bySlot('c1')!.hasProtectedSubtypes, isFalse);
      expect(cfg.bySlot('c2')!.hasProtectedSubtypes, isTrue);
      expect(cfg.bySlot('c3')!.hasProtectedSubtypes, isFalse);
    });
  });

  group('ContactCategoriesScreen protected subtype & category guards', () {
    testWidgets('locks wedding/condolence deletion, parent delete, and kind change while keeping labels editable (AR & EN)',
        (tester) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      for (final locale in const [Locale('ar'), Locale('en')]) {
        final langIdx = locale.languageCode == 'ar' ? 0 : 1;
        final repo = TestAdminBackend(initialDocs: {'settings/contact': _settingsWithProtectedAndCustom().toMap()});
        await tester.pumpWidget(
          adminTestApp(
            ContactCategoriesScreen(key: ValueKey('cats-guard-${locale.languageCode}'), repo: repo),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();

        // Built-in wedding & condolence show disabled lock indicators with bilingual tooltip.
        for (final key in const ['wedding', 'condolence']) {
          final lockBtn = tester.widget<IconButton>(find.byKey(ValueKey('subProtected-c2-$key')));
          expect(lockBtn.onPressed, isNull);
          expect(lockBtn.tooltip, adminStrings['protectedSubtypeTooltip']![langIdx]);
          expect(find.byKey(ValueKey('removeSub-c2-$key')), findsNothing);
        }
        expect(find.text(adminStrings['protectedSubtypesNote']![langIdx]), findsOneWidget);

        // Parent category c2 blocks kind change and deletion with bilingual explanations.
        final kindField = tester.widget<DropdownButtonFormField<String>>(
          find.byWidgetPredicate(
            (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('catKind-c2-'),
          ),
        );
        expect(kindField.onChanged, isNull);
        expect(find.text(adminStrings['protectedCategoryKindLocked']![langIdx]), findsOneWidget);

        final removeC2 = tester.widget<TextButton>(find.byKey(const ValueKey('removeCat-c2')));
        expect(removeC2.onPressed, isNull);

        // Unprotected booking category c3 remains removable and kind-changeable.
        expect(tester.widget<TextButton>(find.byKey(const ValueKey('removeCat-c3'))).onPressed, isNotNull);
        final c3Kind = tester.widget<DropdownButtonFormField<String>>(
          find.byWidgetPredicate(
            (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('catKind-c3-'),
          ),
        );
        expect(c3Kind.onChanged, isNotNull);

        // Built-in labels remain editable and saveable.
        await tester.enterText(find.byKey(const ValueKey('subAr-c2-wedding-1')), 'إكليل');
        await tester.enterText(find.byKey(const ValueKey('subEn-c2-wedding-1')), 'Matrimony');
        await tester.enterText(find.byKey(const ValueKey('subAr-c2-condolence-1')), 'قاعة عزاء');
        await tester.enterText(find.byKey(const ValueKey('subEn-c2-condolence-1')), 'Memorial');
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('unsaved-bar-save')));
        await tester.pumpAndSettle();

        final saved = ContactSettings.fromMap(repo.docs['settings/contact']);
        final savedC2 = saved.bySlot('c2')!;
        expect(savedC2.subtype('wedding'), const ContactSubtype('wedding', 'إكليل', 'Matrimony'));
        expect(savedC2.subtype('condolence'), const ContactSubtype('condolence', 'قاعة عزاء', 'Memorial'));
        expect(saved.retiredSubtypes, isEmpty);
      }
    });

    testWidgets('custom subtype removal requires bilingual confirmation; cancel keeps it, confirm retires on save (AR & EN)',
        (tester) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      for (final locale in const [Locale('ar'), Locale('en')]) {
        final isAr = locale.languageCode == 'ar';
        final repo = TestAdminBackend(initialDocs: {'settings/contact': _settingsWithProtectedAndCustom().toMap()});
        await tester.pumpWidget(adminTestApp(ContactCategoriesScreen(repo: repo), locale: locale));
        await tester.pumpAndSettle();

        final removeType1 = find.byKey(const ValueKey('removeSub-c2-type1'));
        await tester.ensureVisible(removeType1);
        await tester.tap(removeType1);
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.textContaining(isAr ? 'مؤتمر' : 'Conference'), findsWidgets);
        expect(find.textContaining(isAr ? 'نهائيًا' : 'permanently retired'), findsOneWidget);

        // Canceling keeps the subtype intact and clean.
        await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('sub-c2-type1')), findsOneWidget);
        expect(find.byKey(const Key('unsaved-bar')), findsNothing);

        // Confirming removes the subtype and records it in retiredSubtypes on save.
        await tester.tap(removeType1);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('confirm-ok')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('sub-c2-type1')), findsNothing);
        expect(find.byKey(const Key('unsaved-bar')), findsOneWidget);

        await tester.tap(find.byKey(const Key('unsaved-bar-save')));
        await tester.pumpAndSettle();

        final saved = ContactSettings.fromMap(repo.docs['settings/contact']);
        expect(saved.bySlot('c2')!.subtypes.map((s) => s.key), ['wedding', 'condolence']);
        expect(saved.retiredSubtypes, {'type1'});
      }
    });

    testWidgets('renders protected booking category cleanly at 320px / 200% in RTL & LTR without jargon', (tester) async {
      tester.view.physicalSize = const Size(320, 4800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      for (final locale in const [Locale('ar'), Locale('en')]) {
        final repo = TestAdminBackend(initialDocs: {'settings/contact': _settingsWithProtectedAndCustom().toMap()});
        await tester.pumpWidget(adminTestApp(ContactCategoriesScreen(repo: repo), locale: locale));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '320px/200% locale=${locale.languageCode}');
        if (locale.languageCode == 'ar') {
          final allText = tester
              .widgetList<Text>(find.byType(Text))
              .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
              .join(' ');
          for (final banned in const ['Firebase', 'UID', 'App Check', 'Sentry', 'APK', 'HH:mm']) {
            expect(allText, isNot(contains(banned)));
          }
        }
      }
    });
  });

  group('MessagesScreen deleted bookingType localized fallback', () {
    testWidgets('renders localized fallback label instead of raw key for deleted subtypes (AR RTL & EN LTR)',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(
        initialDocs: {'settings/contact': ContactSettings.defaults.toMap()},
        initialCollections: {
          'contact_messages': const [
            AdminDoc('b-deleted-sub', {
              'kind': ContactKinds.booking,
              'category': 'c2',
              'bookingType': 'type1',
              'preferredDate': '2026-12-25',
              'name': 'Mina Deleted Sub',
              'message': 'Conference hall request',
              'status': MessageStatus.newMsg,
            }),
            AdminDoc('b-active-sub', {
              'kind': ContactKinds.booking,
              'category': 'c2',
              'bookingType': 'wedding',
              'preferredDate': '2026-12-26',
              'name': 'Bishoy Active Sub',
              'message': 'Wedding hall request',
              'status': MessageStatus.newMsg,
            }),
            AdminDoc('b-empty-sub', {
              'kind': ContactKinds.booking,
              'category': 'c2',
              'bookingType': '',
              'preferredDate': '2026-12-27',
              'name': 'Mark Empty Sub',
              'message': 'General hall request',
              'status': MessageStatus.newMsg,
            }),
            AdminDoc('b-deleted-cat', {
              'kind': ContactKinds.booking,
              'category': 'c99',
              'bookingType': 'type7',
              'preferredDate': '2026-12-28',
              'name': 'George Deleted Cat',
              'message': 'Old category booking',
              'status': MessageStatus.newMsg,
            }),
          ],
        },
      );

      for (final locale in const [Locale('ar'), Locale('en')]) {
        final isAr = locale.languageCode == 'ar';
        final fallback = isAr ? 'مناسبة محذوفة' : 'Deleted occasion';
        await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: locale));
        await tester.pumpAndSettle();

        // Deleted subtype in active category shows localized fallback, never raw key.
        expect(find.descendant(of: find.byKey(const ValueKey('b-deleted-sub')), matching: find.text(fallback)),
            findsOneWidget);
        expect(find.text('type1'), findsNothing);

        // Active subtype still shows its localized label.
        expect(find.descendant(of: find.byKey(const ValueKey('b-active-sub')), matching: find.text(isAr ? 'فرح' : 'Wedding')),
            findsOneWidget);

        // Empty bookingType does not render fallback chip.
        expect(find.descendant(of: find.byKey(const ValueKey('b-empty-sub')), matching: find.text(fallback)),
            findsNothing);

        // Deleted parent category with non-empty bookingType also shows localized fallback, never raw key.
        expect(find.descendant(of: find.byKey(const ValueKey('b-deleted-cat')), matching: find.text(fallback)),
            findsOneWidget);
        expect(find.text('type7'), findsNothing);
      }
    });
  });
}
