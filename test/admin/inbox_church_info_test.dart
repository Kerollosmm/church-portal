import 'dart:async';

import 'package:firebase_core/firebase_core.dart';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/inbox_whatsapp_reply.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/contact_admin.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:church_portal/ui/admin/inbox_whatsapp_launcher.dart';
import 'package:church_portal/ui/admin/notifications_admin.dart';
import 'package:church_portal/ui/admin/pending_delete.dart';
import 'package:church_portal/ui/admin/unsaved_guard.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'admin_test_helpers.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('PR 3H: P2-25 Inbox (MessagesScreen)', () {
    testWidgets('opens filtered on «محتاجة رد», shows WhatsApp only for usable phones, and «تمّت» removes from default view',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final ctrl = StreamController<List<AdminDoc>>.broadcast();
      addTearDown(ctrl.close);
      final repo = ReactiveAdminBackend(
        controller: ctrl,
        initialCollections: {
          'contact_messages': [
            AdminDoc('m-mobile', {
              'name': 'بيشوي',
              'phone': '01012345678',
              'message': 'استفسار عن موعد',
              'status': 'new',
            }),
            AdminDoc('m-no-phone', {
              'name': 'مريم',
              'email': 'mary@example.org',
              'message': 'رسالة بالبريد فقط',
              'status': 'new',
            }),
            AdminDoc('m-bad-phone', {
              'name': 'كيرلس',
              'phone': 'abc-123',
              'message': 'رقم غير صالح',
              'status': 'new',
            }),
            AdminDoc('m-landline', {
              'name': 'يوحنا',
              'phone': '03 555 1234',
              'message': 'تليفون أرضي',
              'status': 'new',
            }),
            AdminDoc('m-handled', {
              'name': 'سارة',
              'phone': '01212345678',
              'message': 'رسالة منتهية',
              'status': 'handled',
            }),
          ],
        },
      );

      await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: const Locale('ar')));
      await tester.pumpAndSettle();

      // Default filter is «محتاجة رد» and only open messages are visible.
      final newChip = tester.widget<ChoiceChip>(find.byKey(const ValueKey('filter-new')));
      expect(newChip.selected, isTrue);
      expect(find.text('محتاجة رد'), findsOneWidget);
      expect(find.byKey(const ValueKey('m-mobile')), findsOneWidget);
      expect(find.byKey(const ValueKey('m-no-phone')), findsOneWidget);
      expect(find.byKey(const ValueKey('m-bad-phone')), findsOneWidget);
      expect(find.byKey(const ValueKey('m-landline')), findsOneWidget);
      expect(find.byKey(const ValueKey('m-handled')), findsNothing);

      // Call, WhatsApp and «تمّت» are visible in the same step for a valid mobile.
      expect(find.byKey(const ValueKey('msgCall-m-mobile')), findsOneWidget);
      expect(find.byKey(const ValueKey('msgWhatsApp-m-mobile')), findsOneWidget);
      expect(find.byKey(const ValueKey('msgToggleStatus-m-mobile')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('m-mobile')), matching: find.text('تمّت')), findsOneWidget);

      // Missing, malformed, and landline phones never get a WhatsApp chip.
      expect(find.byKey(const ValueKey('msgWhatsApp-m-no-phone')), findsNothing);
      expect(find.byKey(const ValueKey('msgWhatsApp-m-bad-phone')), findsNothing);
      expect(find.byKey(const ValueKey('msgWhatsApp-m-landline')), findsNothing);

      // One tap on «تمّت» marks handled and removes it from «محتاجة رد».
      await tester.tap(find.byKey(const ValueKey('msgToggleStatus-m-mobile')));
      await tester.pumpAndSettle();
      expect(repo.collections['contact_messages']!.firstWhere((d) => d.id == 'm-mobile').data['status'], 'handled');
      expect(find.byKey(const ValueKey('m-mobile')), findsNothing);

      // Switching to handled shows the completed message.
      await tester.tap(find.byKey(const ValueKey('filter-handled')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('m-mobile')), findsOneWidget);
      expect(find.byKey(const ValueKey('m-handled')), findsOneWidget);
    });

    testWidgets('MessagesScreen renders cleanly at 320 px / 200% in RTL & LTR and respects S3', (tester) async {
      tester.view.physicalSize = const Size(320, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final repo = TestAdminBackend(initialCollections: {
        'contact_messages': [
          AdminDoc('m1', {
            'name': 'زائر برقم طويل',
            'phone': '+20 101 234 5678',
            'email': 'visitor@example.org',
            'message': 'أحتاج التواصل مع المكتب الكنسي',
            'status': 'new',
            'createdAt': DateTime.utc(2026, 11, 14, 10, 30),
          }),
        ],
      });

      for (final locale in [const Locale('ar'), const Locale('en')]) {
        await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: locale));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('msgWhatsApp-m1')), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'MessagesScreen 320px locale=${locale.languageCode}');
        if (locale.languageCode == 'en') {
          expect(find.text('Needs reply'), findsOneWidget);
          expect(find.text('Done'), findsOneWidget);
        } else {
          final allText = tester
              .widgetList<Text>(find.byType(Text))
              .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
              .join(' ');
          for (final banned in ['Firebase', 'UID', 'App Check', 'Sentry', 'APK', 'HH:mm']) {
            expect(allText, isNot(contains(banned)));
          }
        }
      }
    });
  });

  group('Inbox WhatsApp pre-filled reply & launch fallback', () {
    test('buildInboxWhatsAppReplyText differentiates condolence, wedding/hall booking, general inquiry, and anonymous/sparse messages', () {
      final general = buildInboxWhatsAppReplyText(
        const InboxWhatsAppReplyInput(
          senderName: 'بيشوي',
          categoryLabel: 'استفسار عام',
        ),
      );
      expect(general, contains('سلام ونعمة يا بيشوي'));
      expect(general, contains('استفسار عام'));
      expect(general, isNot(contains('حجز')));

      final wedding = buildInboxWhatsAppReplyText(
        const InboxWhatsAppReplyInput(
          senderName: 'مينا',
          booking: InboxBookingReplyDetails(
            type: 'wedding',
            subtypeLabel: 'فرح',
            schedule: InboxReplySchedule(
              date: '٢٠ يونيو ٢٠٢٦',
              timeLabel: '٧:٠٠ م',
            ),
          ),
        ),
      );
      expect(wedding, contains('سلام ونعمة يا مينا'));
      expect(wedding, contains('حجز القاعة'));
      expect(wedding, contains('فرح'));
      expect(wedding, contains('٢٠ يونيو ٢٠٢٦'));
      expect(wedding, contains('٧:٠٠ م'));

      final condolence = buildInboxWhatsAppReplyText(
        const InboxWhatsAppReplyInput(
          senderName: 'مارينا',
          booking: InboxBookingReplyDetails(
            type: 'condolence',
            subtypeLabel: 'عزاء',
            deceasedName: 'عماد جرجس',
            schedule: InboxReplySchedule(
              date: '١٥ مايو ٢٠٢٦',
              timeLabel: '٦:٠٠ م',
            ),
          ),
        ),
      );
      expect(condolence, contains('خالص العزاء لكم يا مارينا'));
      expect(condolence, contains('الرب يعزّيكم'));
      expect(condolence, contains('العزاء'));
      expect(condolence, contains('عماد جرجس'));
      expect(condolence, contains('١٥ مايو ٢٠٢٦'));
      expect(condolence, contains('٦:٠٠ م'));

      final condolenceByDeceasedOnly = buildInboxWhatsAppReplyText(
        const InboxWhatsAppReplyInput(
          booking: InboxBookingReplyDetails(
            deceasedName: 'نبيل فؤاد',
          ),
        ),
      );
      expect(condolenceByDeceasedOnly, contains('خالص العزاء لكم، الرب يعزّيكم'));
      expect(condolenceByDeceasedOnly, contains('نبيل فؤاد'));

      final anonymous = buildInboxWhatsAppReplyText(
        const InboxWhatsAppReplyInput(
          senderName: 'اسم مخفي',
          anonymous: true,
        ),
      );
      expect(anonymous, 'سلام ونعمة،\nبخصوص رسالتكم عبر موقع الكنيسة،');
      expect(anonymous, isNot(contains('اسم مخفي')));
      expect(anonymous, isNot(contains('بدون اسم')));

      final sparseBooking = buildInboxWhatsAppReplyText(
        const InboxWhatsAppReplyInput(
          senderName: '   ',
          booking: InboxBookingReplyDetails(
            type: 'deleted_sub',
            subtypeLabel: '',
            schedule: InboxReplySchedule(date: '', timeLabel: ''),
          ),
        ),
      );
      expect(sparseBooking, 'سلام ونعمة،\nبخصوص طلب حجز القاعة.');
      expect(sparseBooking, isNot(contains('()')));
    });

    test('buildInboxWhatsAppReplyText truncates long fields without splitting surrogate pairs', () {
      // 79 ASCII characters followed by a non-BMP emoji (2 UTF-16 code units, 1 rune)
      // and trailing text: truncation must keep the complete emoji without a lone surrogate.
      final nameWithBoundaryEmoji = '${'a' * 79}🙏extra';
      final reply = buildInboxWhatsAppReplyText(
        InboxWhatsAppReplyInput(senderName: nameWithBoundaryEmoji),
      );
      expect(reply, contains('${'a' * 79}🙏'));
      expect(reply, isNot(contains('extra')));

      // Verify no unpaired UTF-16 surrogates remain in the reply.
      final units = reply.codeUnits;
      for (var i = 0; i < units.length; i++) {
        final u = units[i];
        if (u >= 0xD800 && u <= 0xDBFF) {
          expect(i + 1 < units.length && units[i + 1] >= 0xDC00 && units[i + 1] <= 0xDFFF, isTrue);
          i++;
        } else {
          expect(u < 0xDC00 || u > 0xDFFF, isTrue);
        }
      }
    });

    testWidgets('launches wa.me with context-aware Arabic text for general, wedding, condolence, and anonymous messages', (tester) async {
      tester.view.physicalSize = const Size(1000, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final launchedUrls = <String>[];
      debugLaunchInboxWhatsAppUrl = (url) async {
        launchedUrls.add(url);
        return true;
      };
      addTearDown(() => debugLaunchInboxWhatsAppUrl = null);

      final repo = TestAdminBackend(initialCollections: {
        'contact_messages': [
          AdminDoc('m-gen', {
            'name': 'بيشوي',
            'phone': '01012345678',
            'category': 'c1',
            'message': 'متى ميعاد القداس؟',
            'status': 'new',
          }),
          AdminDoc('m-wed', {
            'name': 'مينا',
            'phone': '01112345678',
            'category': 'c2',
            'kind': 'booking',
            'bookingType': 'wedding',
            'preferredDate': '2026-06-20',
            'preferredTime': '19:00',
            'message': 'طلب حجز قاعة فرح',
            'status': 'new',
          }),
          AdminDoc('m-cond', {
            'name': 'مارينا',
            'phone': '01212345678',
            'category': 'c2',
            'kind': 'booking',
            'bookingType': 'condolence',
            'deceasedName': 'عماد جرجس',
            'preferredDate': '2026-05-15',
            'preferredTime': '18:00',
            'message': 'طلب حجز قاعة عزاء',
            'status': 'new',
          }),
          AdminDoc('m-anon', {
            'name': 'شخص',
            'anonymous': true,
            'phone': '01512345678',
            'message': 'رسالة بدون اسم',
            'status': 'new',
          }),
        ],
      });

      await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: const Locale('ar')));
      await tester.pumpAndSettle();

      for (final id in ['m-gen', 'm-wed', 'm-cond', 'm-anon']) {
        final chip = find.byKey(ValueKey('msgWhatsApp-$id'));
        await tester.ensureVisible(chip);
        await tester.tap(chip);
        await tester.pumpAndSettle();
      }

      expect(launchedUrls, hasLength(4));

      final genUri = Uri.parse(launchedUrls[0]);
      expect(genUri.host, 'wa.me');
      expect(genUri.path, '/201012345678');
      final genText = genUri.queryParameters['text'] ?? '';
      expect(genText, contains('سلام ونعمة يا بيشوي'));
      expect(genText, contains('استفسار عام'));

      final wedUri = Uri.parse(launchedUrls[1]);
      expect(wedUri.path, '/201112345678');
      final wedText = wedUri.queryParameters['text'] ?? '';
      expect(wedText, contains('سلام ونعمة يا مينا'));
      expect(wedText, contains('حجز القاعة'));
      expect(wedText, contains('فرح'));

      final condUri = Uri.parse(launchedUrls[2]);
      expect(condUri.path, '/201212345678');
      final condText = condUri.queryParameters['text'] ?? '';
      expect(condText, contains('خالص العزاء لكم يا مارينا'));
      expect(condText, contains('الرب يعزّيكم'));
      expect(condText, contains('عماد جرجس'));

      final anonUri = Uri.parse(launchedUrls[3]);
      expect(anonUri.path, '/201512345678');
      final anonText = anonUri.queryParameters['text'] ?? '';
      expect(anonText, 'سلام ونعمة،\nبخصوص رسالتكم عبر موقع الكنيسة،');
      expect(anonText, isNot(contains('شخص')));
      expect(anonText, isNot(contains('بدون اسم')));
    });

    testWidgets('renders localized Reply via WhatsApp chip label without overflow at 320 px / 200% in RTL & LTR', (tester) async {
      tester.view.physicalSize = const Size(320, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final repo = TestAdminBackend(initialCollections: {
        'contact_messages': [
          AdminDoc('m1', {
            'name': 'بيشوي',
            'phone': '01012345678',
            'message': 'استفسار',
            'status': 'new',
          }),
        ],
      });

      await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: const Locale('ar')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byKey(const ValueKey('msgWhatsApp-m1')), matching: find.text('رد عبر واتساب')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: const Locale('en')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byKey(const ValueKey('msgWhatsApp-m1')), matching: find.text('Reply via WhatsApp')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('copies pre-filled reply text and shows SnackBar when WhatsApp launch returns false', (tester) async {
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

      debugLaunchInboxWhatsAppUrl = (_) async => false;
      addTearDown(() => debugLaunchInboxWhatsAppUrl = null);

      final repo = TestAdminBackend(initialCollections: {
        'contact_messages': [
          AdminDoc('m-fail', {
            'name': 'بيشوي',
            'phone': '01012345678',
            'category': 'c1',
            'message': 'استفسار عن موعد',
            'status': 'new',
          }),
        ],
      });

      await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: const Locale('ar')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('msgWhatsApp-m-fail')));
      await tester.pumpAndSettle();

      expect(copied, hasLength(1));
      expect(copied.single, contains('سلام ونعمة يا بيشوي'));
      expect(copied.single, contains('استفسار عام'));
      expect(find.text(adminStrings['waLaunchBlockedCopied']![0]), findsOneWidget);
    });

    testWidgets('shows copy-failed SnackBar when both WhatsApp launch and clipboard fail', (tester) async {
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          throw PlatformException(code: 'denied');
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

      debugLaunchInboxWhatsAppUrl = (_) async => throw StateError('blocked');
      addTearDown(() => debugLaunchInboxWhatsAppUrl = null);

      final repo = TestAdminBackend(initialCollections: {
        'contact_messages': [
          AdminDoc('m-copy-fail', {
            'name': 'بيشوي',
            'phone': '01012345678',
            'message': 'استفسار',
            'status': 'new',
          }),
        ],
      });

      await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: const Locale('en')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('msgWhatsApp-m-copy-fail')));
      await tester.pumpAndSettle();

      expect(find.text(adminStrings['waReplyLaunchCopyFailed']![1]), findsOneWidget);
    });

    testWidgets('on web, copies reply and shows non-claiming SnackBar even when launchUrl returns true', (tester) async {
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

      debugInboxWhatsAppIsWeb = true;
      debugLaunchInboxWhatsAppUrl = (_) async => true;
      addTearDown(() {
        debugInboxWhatsAppIsWeb = null;
        debugLaunchInboxWhatsAppUrl = null;
      });

      final repo = TestAdminBackend(initialCollections: {
        'contact_messages': [
          AdminDoc('m-web-ok', {
            'name': 'بيشوي',
            'phone': '01012345678',
            'category': 'c1',
            'message': 'استفسار عن موعد',
            'status': 'new',
          }),
        ],
      });

      await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: const Locale('ar')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('msgWhatsApp-m-web-ok')));
      await tester.pumpAndSettle();

      expect(copied, hasLength(1));
      expect(copied.single, contains('سلام ونعمة يا بيشوي'));
      final msg = adminStrings['waReplyWebCopied']![0];
      expect(msg, isNot(contains('تم فتح')));
      expect(adminStrings['waReplyWebCopied']![1], isNot(contains('Opening')));
      expect(find.text(msg), findsOneWidget);
    });

    testWidgets('on web, shows non-claiming copy-failed SnackBar when launchUrl returns true and clipboard throws', (tester) async {
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          throw PlatformException(code: 'denied');
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

      debugInboxWhatsAppIsWeb = true;
      debugLaunchInboxWhatsAppUrl = (_) async => true;
      addTearDown(() {
        debugInboxWhatsAppIsWeb = null;
        debugLaunchInboxWhatsAppUrl = null;
      });

      final repo = TestAdminBackend(initialCollections: {
        'contact_messages': [
          AdminDoc('m-web-copy-fail', {
            'name': 'بيشوي',
            'phone': '01012345678',
            'message': 'استفسار',
            'status': 'new',
          }),
        ],
      });

      await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: const Locale('en')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('msgWhatsApp-m-web-copy-fail')));
      await tester.pumpAndSettle();

      final msg = adminStrings['waReplyWebCopyFailed']![1];
      expect(msg, isNot(contains('Opening')));
      expect(adminStrings['waReplyWebCopyFailed']![0], isNot(contains('تم فتح')));
      expect(find.text(msg), findsOneWidget);
    });

    testWidgets('on native, skips clipboard fallback and SnackBar when launchUrl returns true', (tester) async {
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

      debugInboxWhatsAppIsWeb = false;
      debugLaunchInboxWhatsAppUrl = (_) async => true;
      addTearDown(() {
        debugInboxWhatsAppIsWeb = null;
        debugLaunchInboxWhatsAppUrl = null;
      });

      final repo = TestAdminBackend(initialCollections: {
        'contact_messages': [
          AdminDoc('m-native-ok', {
            'name': 'بيشوي',
            'phone': '01012345678',
            'message': 'استفسار',
            'status': 'new',
          }),
        ],
      });

      await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: const Locale('ar')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('msgWhatsApp-m-native-ok')));
      await tester.pumpAndSettle();

      expect(copied, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });
  });

  group('PR 3J: P3-30 & P3-31 — church info split, hints & inbox mark-new overflow', () {
    test('P3-30: churchInfoDoc splits fields across basic/location/contacts/hero/history and adds coordinate & priority hints',
        () {
      const expectedKeys = {
        'nameAr',
        'nameEn',
        'bishopAr',
        'bishopEn',
        'addressAr',
        'addressEn',
        'sample',
        'transportAr',
        'transportEn',
        'lat',
        'lng',
        'mapsQuery',
        'mapsUrl',
        'phones',
        'whatsapp',
        'whatsappChannel',
        'facebook',
        'youtube',
        'instagram',
        'heroImageUrl',
        'historyAr',
        'historyEn',
        'altars',
      };
      final actualKeys = churchInfoDoc.fields.map((f) => f.key).toList();
      expect(actualKeys.toSet(), expectedKeys);
      expect(actualKeys.length, expectedKeys.length);

      expect(
        churchInfoDoc.fields.where((f) => f.group == FieldGroup.basic).map((f) => f.key).toSet(),
        {'nameAr', 'nameEn', 'bishopAr', 'bishopEn', 'addressAr', 'addressEn', 'sample'},
      );
      expect(
        churchInfoDoc.fields.where((f) => f.group == FieldGroup.location).map((f) => f.key).toSet(),
        {'transportAr', 'transportEn', 'lat', 'lng', 'mapsQuery', 'mapsUrl'},
      );
      expect(
        churchInfoDoc.fields.where((f) => f.group == FieldGroup.contacts).map((f) => f.key).toSet(),
        {'phones', 'whatsapp', 'whatsappChannel', 'facebook', 'youtube', 'instagram'},
      );
      expect(
        churchInfoDoc.fields.where((f) => f.group == FieldGroup.hero).map((f) => f.key).toSet(),
        {'heroImageUrl'},
      );
      expect(
        churchInfoDoc.fields.where((f) => f.group == FieldGroup.history).map((f) => f.key).toSet(),
        {'historyAr', 'historyEn', 'altars'},
      );

      for (final key in ['lat', 'lng', 'mapsQuery']) {
        final f = churchInfoDoc.fields.firstWhere((field) => field.key == key);
        expect(f.hintAr.trim(), isNotEmpty, reason: 'churchInfoDoc.$key.hintAr');
        expect(f.hintEn.trim(), isNotEmpty, reason: 'churchInfoDoc.$key.hintEn');
      }

      final alertsDef = collectionById('alerts')!;
      final priorityField = alertsDef.fields.firstWhere((f) => f.key == 'priority');
      expect(priorityField.hintAr, contains('الأكبر'));
      expect(priorityField.hintEn.toLowerCase(), contains('before'));
    });

    testWidgets('P3-30: split church info saves identical flat keys and displays coordinate & priority hints',
        (tester) async {
      tester.view.physicalSize = const Size(900, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? saved;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: churchInfoDoc.labelAr,
          fields: churchInfoDoc.fields,
          popOnSave: false,
          onSave: (d) async => saved = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Basic identity fields remain open at top; grouped sections sit in collapsed cards.
      expect(find.byKey(const ValueKey('field-nameAr')), findsOneWidget);
      expect(find.byKey(const ValueKey('field-addressAr')), findsOneWidget);
      expect(find.byKey(const ValueKey('groupCard-location')), findsOneWidget);
      expect(find.byKey(const ValueKey('groupCard-contacts')), findsOneWidget);
      expect(find.byKey(const ValueKey('groupCard-hero')), findsOneWidget);
      expect(find.byKey(const ValueKey('groupCard-history')), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'كنيسة مكسيموس ودوماديوس');
      await tester.enterText(find.byKey(const ValueKey('field-nameEn')), 'St. Maximus Church');
      await tester.enterText(find.byKey(const ValueKey('field-addressAr')), 'شارع ٤٥، العصافرة قبلي');

      await tester.tap(find.byKey(const ValueKey('group-location')));
      await tester.pumpAndSettle();
      final latHint = churchInfoDoc.fields.firstWhere((f) => f.key == 'lat').hintAr;
      expect(find.textContaining(latHint), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('field-lat')), '31.265');
      await tester.enterText(find.byKey(const ValueKey('field-lng')), '30.012');

      await tester.tap(find.byKey(const ValueKey('group-contacts')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('field-whatsapp')), '01012345678');

      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      expect(saved!['nameAr'], 'كنيسة مكسيموس ودوماديوس');
      expect(saved!['nameEn'], 'St. Maximus Church');
      expect(saved!['addressAr'], 'شارع ٤٥، العصافرة قبلي');
      expect(saved!['lat'], 31.265);
      expect(saved!['lng'], 30.012);
      expect(saved!['whatsapp'], '01012345678');

      // Alert priority hint appears cleanly in Arabic when advanced options open.
      final alertsDef = collectionById('alerts')!;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          key: const ValueKey('alerts-editor'),
          title: alertsDef.labelAr,
          fields: alertsDef.fields,
          def: alertsDef,
          popOnSave: false,
          onSave: (_) async {},
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      final priorityHint = alertsDef.fields.firstWhere((f) => f.key == 'priority').hintAr;
      expect(find.textContaining(priorityHint), findsOneWidget);
    });

    testWidgets('P3-30: ChurchInfoScreen renders cleanly at 320 px / 200% in RTL & LTR without S3 jargon',
        (tester) async {
      tester.view.physicalSize = const Size(320, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final repo = TestAdminBackend(initialDocs: {
        'settings/church': {
          'nameAr': 'كنيسة القديسين',
          'nameEn': 'Saints Church',
          'addressAr': 'شارع ٤٥',
          'phones': [
            {'labelAr': 'المكتب', 'labelEn': 'Office', 'number': '035368888'},
          ],
          'altars': [
            {'nameAr': 'مذبح العذراء', 'nameEn': 'St. Mary Altar', 'kind': 'main'},
          ],
        },
      });

      for (final locale in [const Locale('ar'), const Locale('en')]) {
        await tester.pumpWidget(adminTestApp(ChurchInfoScreen(repo: repo), locale: locale));
        await tester.pumpAndSettle();
        for (final g in ['group-location', 'group-contacts', 'group-hero', 'group-history']) {
          final tile = find.byKey(ValueKey(g));
          await tester.ensureVisible(tile);
          await tester.tap(tile);
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull, reason: 'ChurchInfoScreen 320px locale=${locale.languageCode}');
        if (locale.languageCode == 'ar') {
          final allText = tester
              .widgetList<Text>(find.byType(Text))
              .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
              .join(' ');
          for (final banned in ['Firebase', 'UID', 'App Check', 'Sentry', 'APK', 'HH:mm']) {
            expect(allText, isNot(contains(banned)));
          }
        }
      }
    });

    testWidgets(
        'P3-31: handled message puts markNew in overflow menu away from Done, keeps Delete tooltip, renders at 320px/200%',
        (tester) async {
      tester.view.physicalSize = const Size(320, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final repo = TestAdminBackend(initialCollections: {
        'contact_messages': [
          AdminDoc('m-open', {
            'name': 'زائر جديد',
            'message': 'استفسار',
            'status': 'new',
            'createdAt': DateTime.utc(2026, 11, 14, 9),
          }),
          AdminDoc('m-done', {
            'name': 'زائر تمت متابعته',
            'message': 'رسالة منتهية',
            'status': 'handled',
            'createdAt': DateTime.utc(2026, 11, 13, 9),
          }),
        ],
      });

      await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: const Locale('ar')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('msgToggleStatus-m-open')), findsOneWidget);
      expect(find.byKey(const ValueKey('msgMore-m-open')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('filter-handled')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('msgToggleStatus-m-done')), findsNothing);
      expect(find.byKey(const ValueKey('msgMarkNew-m-done')), findsNothing);
      expect(find.byKey(const ValueKey('msgMore-m-done')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('msgMore-m-done')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('msgMarkNew-m-done')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('msgMarkNew-m-done')));
      await tester.pumpAndSettle();

      expect(repo.updates.last.id, 'm-done');
      expect(repo.updates.last.data, {'status': 'new'});
      expect(tester.takeException(), isNull);

      // Verify English mode as well and Delete tooltip invariant.
      final enRepo = TestAdminBackend(initialCollections: {
        'contact_messages': [
          AdminDoc('m-done', {
            'name': 'Handled Visitor',
            'message': 'Finished note',
            'status': 'handled',
            'createdAt': DateTime.utc(2026, 11, 13, 9),
          }),
        ],
      });
      await tester.pumpWidget(adminTestApp(MessagesScreen(repo: enRepo), locale: const Locale('en')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('filter-handled')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('msgMore-m-done')), findsOneWidget);
      expect(find.byTooltip('Delete'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    group('Phase 3J Remaining Implementer Tests', () {
      testWidgets('DocEditor displays persistent Key(editor-save-error) banner on save failure and clears on edit or dismiss',
          (tester) async {
        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final alertsDef = adminCollections.firstWhere((c) => c.name == 'alerts');
        var shouldFail = true;
        await tester.pumpWidget(MaterialApp(
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          locale: const Locale('ar'),
          home: Scaffold(
            body: DocEditor(
              key: const ValueKey('alerts-editor'),
              title: alertsDef.labelAr,
              fields: alertsDef.fields,
              def: alertsDef,
              popOnSave: true,
              onSave: (_) async {
                if (shouldFail) throw StateError('Firestore write error');
              },
            ),
          ),
        ));
        await tester.pumpAndSettle();

        // Enter required title so form is valid but save will call onSave and fail
        await tester.enterText(find.byType(TextFormField).first, 'Notice Title');
        await tester.pumpAndSettle();

        // Tap top save button
        await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
        await tester.pumpAndSettle();

        // Persistent error banner is shown
        expect(find.byKey(const Key('editor-save-error')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('editor-save-error')),
            matching: find.textContaining('حدث خطأ غير متوقع — حاول مرة أخرى بعد قليل'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('editor-save-error')),
            matching: find.textContaining('Firestore write error'),
          ),
          findsNothing,
        );

        // Editing a field clears the error banner
        await tester.enterText(find.byType(TextFormField).first, 'Notice Title Updated');
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('editor-save-error')), findsNothing);

        // Save again to trigger failure again
        await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('editor-save-error')), findsOneWidget);

        // Tapping close icon on the banner dismisses it
        await tester.tap(find.descendant(of: find.byKey(const Key('editor-save-error')), matching: find.byIcon(Icons.close)));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('editor-save-error')), findsNothing);
      });

      testWidgets('UnsavedGuard intercepts browser back via debugSimulatePopState when dirty', (tester) async {
        var discarded = false;
        await tester.pumpWidget(MaterialApp(
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          locale: const Locale('ar'),
          home: Scaffold(
            body: UnsavedGuard(
              dirty: true,
              handlePop: false,
              onBrowserBackDiscard: () => discarded = true,
              child: const Text('Dirty Form Content'),
            ),
          ),
        ));
        await tester.pumpAndSettle();

        // Simulate popstate
        final future = debugSimulatePopState();
        await tester.pumpAndSettle();

        // Dialog is visible with keepEditing and discard
        expect(find.byKey(const ValueKey('discard-keep')), findsOneWidget);
        expect(find.byKey(const ValueKey('discard-confirm')), findsOneWidget);

        // Tap keep editing
        await tester.tap(find.byKey(const ValueKey('discard-keep')));
        await tester.pumpAndSettle();
        final keepResult = await future;
        expect(keepResult, isFalse);
        expect(discarded, isFalse);

        // Simulate popstate again and confirm discard
        final futureDiscard = debugSimulatePopState();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('discard-confirm')));
        await tester.pumpAndSettle();
        final discardResult = await futureDiscard;
        expect(discardResult, isTrue);
        expect(discarded, isTrue);
      });

      testWidgets('FeaturesEditor resets dirty state on browser back discard via onBrowserBackDiscard', (tester) async {
        final doc = AdminDoc('features', {
          'sections': {'meetings': true},
        });
        final repo = TestAdminBackend(initialDocs: {
          'settings/features': doc.data,
        });

        await tester.pumpWidget(adminTestApp(
          FeaturesScreen(repo: repo),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        // Mutate a switch to make form dirty
        await tester.tap(find.byType(Switch).first);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);

        // Simulate browser back (popstate)
        final futureDiscard = debugSimulatePopState();
        await tester.pumpAndSettle();

        // Discard dialog is displayed -> tap discard
        expect(find.byKey(const ValueKey('discard-confirm')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('discard-confirm')));
        await tester.pumpAndSettle();

        final result = await futureDiscard;
        expect(result, isTrue);

        // Form was cleanly reset and dirty flag cleared
        expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);
      });

      testWidgets('ContactCategoriesScreen resets dirty state on browser back discard via onBrowserBackDiscard', (tester) async {
        final doc = AdminDoc('contact', {
          'categories': [
            {'slot': 'c1', 'nameAr': 'استفسار عام', 'nameEn': 'General Inquiry', 'order': 10},
          ],
        });
        final repo = TestAdminBackend(initialDocs: {
          'settings/contact': doc.data,
        });

        await tester.pumpWidget(adminTestApp(
          ContactCategoriesScreen(repo: repo),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        // Edit category name to make dirty
        await tester.enterText(find.byType(TextField).first, 'تعديل الاستفسار');
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);

        // Simulate browser back (popstate)
        final futureDiscard = debugSimulatePopState();
        await tester.pumpAndSettle();

        // Discard dialog is displayed -> tap discard
        expect(find.byKey(const ValueKey('discard-confirm')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('discard-confirm')));
        await tester.pumpAndSettle();

        final result = await futureDiscard;
        expect(result, isTrue);

        // Form reset and dirty flag cleared
        expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);
        expect(find.text('استفسار عام'), findsWidgets);
      });

      testWidgets('MessagesScreen.dispose() closes undo snackbar via controller without removing unrelated snackbars', (tester) async {
        final doc = AdminDoc('msg-dispose', {
          'name': 'Sender Dispose',
          'message': 'Message to delete',
          'createdAt': DateTime.utc(2026, 11, 15, 12),
          'status': 'new',
        });
        final repo = TestAdminBackend(initialCollections: {
          'contact_messages': [doc],
        });

        await tester.pumpWidget(adminTestApp(
          MessagesScreen(repo: repo),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        // Delete message -> undo snackbar appears
        await tester.tap(find.byTooltip('حذف'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('confirm-ok')));
        await tester.pumpAndSettle();

        expect(find.text('تراجع'), findsOneWidget);

        // Replace MessagesScreen with another widget, triggering dispose()
        await tester.pumpWidget(adminTestApp(
          const Scaffold(body: Text('Different Screen')),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Different Screen'), findsOneWidget);
      });

      testWidgets('MessagesScreen clears undo controller reference when snackbar closes', (tester) async {
        final doc = AdminDoc('msg-closed', {
          'name': 'Sender Closed',
          'message': 'Message to delete',
          'createdAt': DateTime.utc(2026, 11, 15, 12),
          'status': 'new',
        });
        final repo = TestAdminBackend(initialCollections: {
          'contact_messages': [doc],
        });

        await tester.pumpWidget(adminTestApp(
          MessagesScreen(repo: repo),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        // Delete message -> undo snackbar appears
        await tester.tap(find.byTooltip('حذف'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('confirm-ok')));
        await tester.pumpAndSettle();

        expect(find.text('تراجع'), findsOneWidget);

        // Advance clock past the 10-second duration so the snackbar closes
        await tester.pump(const Duration(seconds: 10));
        await tester.pump(const Duration(milliseconds: 750));
        await tester.pumpAndSettle();
        expect(find.text('تراجع'), findsNothing);

        // Disposing MessagesScreen now does not throw or call close on closed controller
        await tester.pumpWidget(adminTestApp(
          const Scaffold(body: Text('Closed Screen')),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });

      testWidgets('FeaturesEditor defers browser back discard until active save completes', (tester) async {
        final completer = Completer<void>();
        final doc = AdminDoc('features', {
          'sections': {'meetings': true},
          'bannerAr': 'Initial Banner',
        });
        final repo = DelayedSaveBackend(completer.future, initialDocs: {
          'settings/features': doc.data,
        });

        await tester.pumpWidget(adminTestApp(
          FeaturesScreen(repo: repo),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        // Toggle section switch to make form dirty
        await tester.tap(find.byType(Switch).first);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);

        // Trigger Save -> confirm diff -> save is in flight
        await tester.tap(find.byKey(const Key('features-save')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('confirm-ok')));
        await tester.pump();

        // Simulate browser back discard while save is in flight
        final futureDiscard = debugSimulatePopState();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byKey(const ValueKey('discard-confirm')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('discard-confirm')));
        await tester.pump(const Duration(milliseconds: 100));

        // Complete save
        completer.complete();
        await tester.pumpAndSettle();

        final result = await futureDiscard;
        expect(result, isTrue);

        // After delayed save finishes, deferred reset restores resulting baseline and clears dirty
        expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);
      });

      testWidgets('DocEditor defers browser back discard until active save completes', (tester) async {
        final completer = Completer<void>();
        var savedTitle = '';
        await tester.pumpWidget(adminTestApp(
          DocEditor(
            title: 'Custom Item',
            fields: const [
              FieldDef('nameAr', 'الاسم', 'Name', FieldType.text, required: true),
            ],
            data: const {'nameAr': 'Item Initial'},
            popOnSave: false,
            onSave: (chunk) async {
              savedTitle = chunk['nameAr'] as String? ?? '';
              await completer.future;
            },
          ),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        // Edit text field
        await tester.enterText(find.byType(TextField).first, 'Item Edited');
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);

        // Tap save -> in flight
        await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
        await tester.pump();

        // Trigger popstate discard while save is in flight
        final futureDiscard = debugSimulatePopState();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byKey(const ValueKey('discard-confirm')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('discard-confirm')));
        await tester.pump(const Duration(milliseconds: 100));

        // Complete the save
        completer.complete();
        await tester.pumpAndSettle();

        final result = await futureDiscard;
        expect(result, isTrue);
        expect(savedTitle, 'Item Edited');
        expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);
      });

      testWidgets('NotificationsAdmin discards open draft and resets on browser back discard', (tester) async {
        final repo = TestAdminBackend(initialDocs: {
          'settings/notifications': {'schedule': []},
        });

        await tester.pumpWidget(adminTestApp(
          NotificationsAdminSection(
            repo: repo,
          ),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        // Tap add announcement to open draft editor
        await tester.tap(find.byKey(const ValueKey('addScheduledPush')));
        await tester.pumpAndSettle();

        // Enter text in draft title to make draft dirty
        await tester.enterText(find.byKey(const ValueKey('draft-titleAr')), 'Draft Title');
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('push-editor')), findsOneWidget);

        // Simulate browser back discard
        final futureDiscard = debugSimulatePopState();
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('discard-confirm')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('discard-confirm')));
        await tester.pumpAndSettle();

        final result = await futureDiscard;
        expect(result, isTrue);

        // Draft was closed and dirty state cleared
        expect(find.byKey(const ValueKey('push-editor')), findsNothing);
      });

      testWidgets('MessagesScreen soft-deletes, hides, offers 10s undo and restores on undo', (tester) async {
        final doc = AdminDoc('msg-1', {
          'name': 'Test Sender',
          'message': 'Test message content',
          'createdAt': DateTime.utc(2026, 11, 15, 12),
          'status': 'new',
        });
        final repo = TestAdminBackend(initialCollections: {
          'contact_messages': [doc],
        });

        await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: const Locale('ar')));
        await tester.pumpAndSettle();

        expect(find.text('Test Sender'), findsOneWidget);

        // Tap delete icon
        await tester.tap(find.byTooltip('حذف'));
        await tester.pumpAndSettle();

        // Confirm dialog
        await tester.tap(find.byKey(const ValueKey('confirm-ok')));
        await tester.pumpAndSettle();

        // Soft delete: deletedAt written in repo.updates, message hidden from view immediately
        expect(repo.updates.any((u) => u.id == 'msg-1' && u.data.containsKey('deletedAt')), isTrue);
        expect(find.text('Test Sender'), findsNothing);

        // Undo snackbar is visible
        expect(find.text('تراجع'), findsOneWidget);

        // Tap undo
        await tester.tap(find.text('تراجع'));
        await tester.pumpAndSettle();

        // Restoration: deletedAt: null written, message restored
        expect(repo.updates.any((u) => u.id == 'msg-1' && u.data['deletedAt'] == null), isTrue);
        expect(find.text('Test Sender'), findsOneWidget);
      });

      testWidgets('MessagesScreen keeps soft-deleted message in Recently Deleted after 10s until permanent delete', (tester) async {
        final doc = AdminDoc('msg-2', {
          'name': 'Expiring Sender',
          'message': 'Expiring message content',
          'createdAt': DateTime.utc(2026, 11, 15, 12),
          'status': 'new',
        });
        final repo = TestAdminBackend(initialCollections: {
          'contact_messages': [doc],
        });

        await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: const Locale('ar')));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('حذف'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('confirm-ok')));
        await tester.pumpAndSettle();

        // Advance past 10-second Undo bar timer: stays in 30-day trash (no hard delete)
        await tester.pump(const Duration(seconds: 11));
        await tester.pumpAndSettle();
        expect(repo.deletedIds, isEmpty);

        // Switch to Recently Deleted filter -> restore / permanent delete available
        await tester.tap(find.byKey(const ValueKey('filter-deleted')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('trash-msg-msg-2')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('permDelete-msg-msg-2')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('confirm-ok')));
        await tester.pumpAndSettle();
        expect(repo.deletedIds, contains('contact_messages/msg-2'));
      });

      testWidgets('MessagesScreen rapid 2-message soft-delete shows batched Undo all and restores both with 0 hard deletes',
          (tester) async {
        for (final locale in const [Locale('ar'), Locale('en')]) {
          final isAr = locale.languageCode == 'ar';
          final m1 = AdminDoc('msg-b1', {
            'name': 'Sender One',
            'message': 'First inbox message',
            'createdAt': DateTime.utc(2026, 11, 15, 13),
            'status': 'new',
          });
          final m2 = AdminDoc('msg-b2', {
            'name': 'Sender Two',
            'message': 'Second inbox message',
            'createdAt': DateTime.utc(2026, 11, 15, 12),
            'status': 'new',
          });
          final repo = TestAdminBackend(initialCollections: {
            'contact_messages': [m1, m2],
          });

          await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repo), locale: locale));
          await tester.pumpAndSettle();

          // Confirm & soft-delete first message
          await tester.tap(find.byTooltip(isAr ? 'حذف' : 'Delete').first);
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('confirm-ok')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));

          expect(find.text('Sender One'), findsNothing);
          expect(
            find.text(isAr
                ? 'تم نقل «Sender One» إلى المحذوفات مؤخرًا (يُحذف نهائيًا بعد 30 يومًا)'
                : 'Moved "Sender One" to Recently Deleted (permanently deleted after 30 days)'),
            findsOneWidget,
          );
          expect(find.text(isAr ? 'تراجع' : 'Undo'), findsOneWidget);

          // Confirm & soft-delete second message rapidly within 10s window
          await tester.tap(find.byTooltip(isAr ? 'حذف' : 'Delete').first);
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('confirm-ok')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));

          expect(find.text('Sender Two'), findsNothing);
          expect(
            find.text(isAr
                ? 'تم نقل 2 عناصر إلى المحذوفات مؤخرًا (آخرهم «Sender Two»)'
                : 'Moved 2 items to Recently Deleted (latest: "Sender Two")'),
            findsOneWidget,
          );
          expect(find.text(isAr ? 'تراجع عن الكل' : 'Undo all'), findsOneWidget);
          for (final id in ['msg-b1', 'msg-b2']) {
            final doc = repo.collections['contact_messages']!.firstWhere((d) => d.id == id);
            expect(isSoftDeleted(doc.data), isTrue, reason: '$id should have deletedAt tombstone before Undo all');
          }
          expect(repo.deletedIds, isEmpty);

          // Tap batched Undo all -> restores both messages with deletedAt: null and 0 hard deletes
          await tester.tap(find.text(isAr ? 'تراجع عن الكل' : 'Undo all'));
          await tester.pumpAndSettle();

          expect(find.text('Sender One'), findsOneWidget);
          expect(find.text('Sender Two'), findsOneWidget);
          for (final id in ['msg-b1', 'msg-b2']) {
            final doc = repo.collections['contact_messages']!.firstWhere((d) => d.id == id);
            expect(isSoftDeleted(doc.data), isFalse, reason: '$id deletedAt should be cleared');
          }
          expect(repo.deletedIds, isEmpty);

          // Wait past 10s grace window -> still 0 hard deletes
          await tester.pump(const Duration(seconds: 12));
          await tester.pumpAndSettle();
          expect(repo.deletedIds, isEmpty);
        }
      });

      testWidgets('MessagesScreen.dispose() keeps _barState alive through exit animation, preserves unrelated SnackBars, and skips media deletion (removeMedia: false)',
          (tester) async {
        final mediaRepo = TestMediaRepo();
        mediaRepo.refs['m2'] = ['contact_messages/msg-expired'];
        mediaRepo.refs['m3'] = ['contact_messages/msg-media'];
        final repo = MediaTestAdminBackend(mediaRepo, initialCollections: {
          'contact_messages': [
            AdminDoc('msg-anim', {
              'name': 'Anim Sender',
              'message': 'Dispose exit animation safety',
              'createdAt': DateTime.utc(2026, 11, 15, 14),
              'status': 'new',
              'image': {'source': 'inline', 'mediaId': 'm1'},
            }),
            AdminDoc('msg-expired', {
              'name': 'Expired Sender',
              'message': 'Already expired soft delete (>30d)',
              'createdAt': DateTime.utc(2026, 11, 15, 13),
              'deletedAt': DateTime.now().toUtc().subtract(const Duration(days: 31)),
              'status': 'new',
              'image': {'source': 'inline', 'mediaId': 'm2'},
            }),
          ],
        });
        final messengerKey = GlobalKey<ScaffoldMessengerState>();
        Widget screen = MessagesScreen(repo: repo);

        await tester.pumpWidget(StatefulBuilder(
          builder: (context, setHost) => MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            scaffoldMessengerKey: messengerKey,
            home: screen,
          ),
        ));
        await tester.pumpAndSettle();

        // Since active inbox streams exclude deletedAt != null (ADR-160), open
        // Recently Deleted so watchDeleted loads msg-expired and runs lazy purge
        // without deleting media (removeMedia: false).
        await tester.tap(find.byKey(const ValueKey('filter-deleted')));
        await tester.pumpAndSettle();
        expect(repo.deletedIds, contains('contact_messages/msg-expired'));
        expect(mediaRepo.deleted, isEmpty);
        expect(mediaRepo.refs['m2'], ['contact_messages/msg-expired']);

        await tester.tap(find.byKey(const ValueKey('filter-new')));
        await tester.pumpAndSettle();

        // Soft-delete msg-anim, let Undo SnackBar present, queue unrelated SnackBar, then unmount MessagesScreen
        await tester.tap(find.byTooltip('حذف').first);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('confirm-ok')));
        await tester.pump();
        expect(find.text('تراجع'), findsOneWidget);
        messengerKey.currentState!.showSnackBar(const SnackBar(content: Text('Unrelated Note')));
        await tester.pump();

        // Unmount to a plain Container (no Scaffold), pump mid-exit (100ms), then mount a new Scaffold
        screen = const SizedBox.shrink();
        await tester.pumpWidget(MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          scaffoldMessengerKey: messengerKey,
          home: screen,
        ));
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          scaffoldMessengerKey: messengerKey,
          home: const Scaffold(body: Text('Next Scaffold')),
        ));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('تراجع'), findsNothing);
        expect(find.text('Unrelated Note'), findsOneWidget);

        // Verify permanent delete with removeMedia: false directly via fresh MessagesScreen
        final repoCommit = MediaTestAdminBackend(mediaRepo, initialCollections: {
          'contact_messages': [
            AdminDoc('msg-media', {
              'name': 'Commit Sender',
              'message': 'Check removeMedia false on permanent delete',
              'createdAt': DateTime.utc(2026, 11, 15, 15),
              'status': 'new',
              'image': {'source': 'inline', 'mediaId': 'm3'},
            }),
          ],
        });
        await tester.pumpWidget(adminTestApp(MessagesScreen(repo: repoCommit), locale: const Locale('ar')));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('حذف').first);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('confirm-ok')));
        await tester.pump(const Duration(seconds: 11));
        await tester.pumpAndSettle();
        expect(repoCommit.deletedIds, isEmpty);

        await tester.tap(find.byKey(const ValueKey('filter-deleted')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('permDelete-msg-msg-media')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('confirm-ok')));
        await tester.pumpAndSettle();
        expect(repoCommit.deletedIds, contains('contact_messages/msg-media'));
        expect(mediaRepo.deleted, isEmpty);
        expect(mediaRepo.refs['m3'], ['contact_messages/msg-media']);
      });

      testWidgets('MessagesScreen preserves queued non-undo SnackBars and stale lazy purge never deletes a restored message',
          (tester) async {
        final messengerKey = GlobalKey<ScaffoldMessengerState>();
        final undo = SoftDeleteUndo(
          isMounted: () => true,
          onChanged: () {},
          removeMedia: false,
        );
        addTearDown(undo.dispose);

        final repo = ControlledUpdateBackend(initialCollections: {
          'contact_messages': [
            AdminDoc('msg-a', {
              'name': 'Expired A',
              'message': 'Old tombstone',
              'createdAt': DateTime.utc(2026, 11, 15, 10),
              'deletedAt': DateTime.now().toUtc().subtract(const Duration(days: 31)),
              'status': 'new',
            }),
            AdminDoc('msg-b', {
              'name': 'Restored B',
              'message': 'Deleted then undone while purge runs',
              'createdAt': DateTime.utc(2026, 11, 15, 11),
              'status': 'new',
            }),
          ],
        });
        addTearDown(repo.dispose);

        await tester.pumpWidget(MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          scaffoldMessengerKey: messengerKey,
          home: const Scaffold(body: SizedBox.shrink()),
        ));
        await tester.pumpAndSettle();

        // Delete msg-b cleanly first, while an external error bar is active & another queued.
        messengerKey.currentState!.showSnackBar(
          const SnackBar(content: Text('Active Info'), duration: Duration(seconds: 1)),
        );
        messengerKey.currentState!.showSnackBar(
          const SnackBar(content: Text('Queued Save Error'), duration: Duration(seconds: 1)),
        );
        await tester.pump();

        final docB = repo.collections['contact_messages']!.last;
        await undo.delete(
          repo: repo,
          collection: 'contact_messages',
          doc: docB,
          title: 'Restored B',
          messenger: messengerKey.currentState,
          failedMsg: 'Failed: {e}',
          undoLabel: 'تراجع',
          undoAllLabel: 'تراجع عن الكل',
        );
        // Queued Save Error survived removeCurrentSnackBar() and shows before Undo enters.
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Queued Save Error'), findsOneWidget);

        for (var i = 0; i < 8 && find.text('تراجع').evaluate().isEmpty; i++) {
          await tester.pump(const Duration(milliseconds: 300));
        }
        await tester.pumpAndSettle();
        expect(find.text('تراجع'), findsOneWidget);

        // Snapshot has expired msg-a AND stale expired tombstone for msg-b (>30d old).
        final staleSnapshot = [
          AdminDoc('msg-a', Map<String, dynamic>.from(repo.collections['contact_messages']!.first.data)),
          AdminDoc('msg-b', {
            ...Map<String, dynamic>.from(docB.data),
            'deletedAt': DateTime.now().toUtc().subtract(const Duration(days: 31)),
          }),
        ];
        final holdDeleteA = repo.holdDelete('contact_messages', 'msg-a');
        const msgDef = CollectionDef('contact_messages', '', '', [], []);
        undo.checkLazyPurge(repo, msgDef, staleSnapshot);
        await tester.pump(); // starts purging msg-a

        // Tap Undo on msg-b while msg-a delete is in flight -> msg-b is restored locally + backend.
        await tester.tap(find.text('تراجع'));
        await tester.pumpAndSettle();
        expect(isSoftDeleted(repo.collections['contact_messages']!.last.data), isFalse);

        // Complete msg-a purge -> stale loop reaches msg-b and MUST skip it!
        holdDeleteA.complete();
        await tester.pumpAndSettle();
        expect(repo.deletedIds, ['contact_messages/msg-a']);
        expect(repo.deletedIds, isNot(contains('contact_messages/msg-b')));
      });

      testWidgets('SoftDeleteUndo keeps undone cutoff if re-delete write fails so stale purge still skips doc',
          (tester) async {
        final messengerKey = GlobalKey<ScaffoldMessengerState>();
        final undo = SoftDeleteUndo(
          isMounted: () => true,
          onChanged: () {},
          removeMedia: false,
        );
        addTearDown(undo.dispose);

        final repo = ControlledUpdateBackend(initialCollections: {
          'contact_messages': [
            AdminDoc('msg-a', {
              'name': 'Expired A',
              'message': 'Old tombstone',
              'createdAt': DateTime.utc(2026, 11, 15, 10),
              'deletedAt': DateTime.now().toUtc().subtract(const Duration(days: 31)),
              'status': 'new',
            }),
            AdminDoc('msg-b', {
              'name': 'Restored B',
              'message': 'Undo then failed re-delete while purge in flight',
              'createdAt': DateTime.utc(2026, 11, 15, 11),
              'status': 'new',
            }),
          ],
        });
        addTearDown(repo.dispose);

        await tester.pumpWidget(MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          scaffoldMessengerKey: messengerKey,
          home: const Scaffold(body: SizedBox.shrink()),
        ));
        await tester.pumpAndSettle();

        final docB = repo.collections['contact_messages']!.last;
        await undo.delete(
          repo: repo,
          collection: 'contact_messages',
          doc: docB,
          title: 'Restored B',
          messenger: messengerKey.currentState,
          failedMsg: 'Failed: {e}',
          undoLabel: 'تراجع',
          undoAllLabel: 'تراجع عن الكل',
        );
        await tester.pumpAndSettle();

        final staleSnapshot = [
          AdminDoc('msg-a', Map<String, dynamic>.from(repo.collections['contact_messages']!.first.data)),
          AdminDoc('msg-b', {
            ...Map<String, dynamic>.from(docB.data),
            'deletedAt': DateTime.now().toUtc().subtract(const Duration(days: 31)),
          }),
        ];
        final holdDeleteA = repo.holdDelete('contact_messages', 'msg-a');
        const msgDef = CollectionDef('contact_messages', '', '', [], []);
        undo.checkLazyPurge(repo, msgDef, staleSnapshot);
        await tester.pump();

        // Undo sets _undoneCutoffs['msg-b']
        await tester.tap(find.text('تراجع'));
        await tester.pumpAndSettle();
        expect(isSoftDeleted(repo.collections['contact_messages']!.last.data), isFalse);

        // Second delete attempt fails on Firestore write -> cutoff must remain intact!
        final failReDelete = repo.hold('contact_messages', 'msg-b');
        await undo.delete(
          repo: repo,
          collection: 'contact_messages',
          doc: repo.collections['contact_messages']!.last,
          title: 'Restored B',
          messenger: messengerKey.currentState,
          failedMsg: 'Failed: {e}',
          undoLabel: 'تراجع',
          undoAllLabel: 'تراجع عن الكل',
        );
        failReDelete.completeError(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable', message: 'Offline'));
        await tester.pumpAndSettle();

        // Stale purge resumes after msg-a -> msg-b is STILL protected by preserved cutoff!
        holdDeleteA.complete();
        await tester.pumpAndSettle();
        expect(repo.deletedIds, ['contact_messages/msg-a']);
        expect(repo.deletedIds, isNot(contains('contact_messages/msg-b')));
      });

      testWidgets('SoftDeleteUndo holds deletes and keeps full 10s Undo window behind a long unrelated SnackBar',
          (tester) async {
        final messengerKey = GlobalKey<ScaffoldMessengerState>();
        final undo = SoftDeleteUndo(
          isMounted: () => true,
          onChanged: () {},
          removeMedia: false,
        );
        addTearDown(undo.dispose);

        final m1 = AdminDoc('msg-q1', {
          'name': 'Queued One',
          'message': 'First',
          'createdAt': DateTime.utc(2026, 11, 15, 10),
          'status': 'new',
        });
        final m2 = AdminDoc('msg-q2', {
          'name': 'Queued Two',
          'message': 'Second',
          'createdAt': DateTime.utc(2026, 11, 15, 11),
          'status': 'new',
        });
        final repo = TestAdminBackend(initialCollections: {
          'contact_messages': [m1, m2],
        });

        await tester.pumpWidget(MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          scaffoldMessengerKey: messengerKey,
          home: const Scaffold(body: SizedBox.shrink()),
        ));
        await tester.pumpAndSettle();

        // Show an active transient bar plus a queued 15-second SnackBar (> 10s delete window).
        messengerKey.currentState!.showSnackBar(
          const SnackBar(content: Text('Active Transient'), duration: Duration(seconds: 1)),
        );
        messengerKey.currentState!.showSnackBar(
          const SnackBar(content: Text('Long Unrelated Notice'), duration: Duration(seconds: 15)),
        );
        await tester.pump();

        // Delete m1 at t=0 (dismisses transient, promotes Long Unrelated Notice), then m2 at t=2s while queued behind it.
        await undo.delete(
          repo: repo,
          collection: 'contact_messages',
          doc: m1,
          title: 'Queued One',
          messenger: messengerKey.currentState,
          failedMsg: 'Failed: {e}',
          undoLabel: 'تراجع',
          undoAllLabel: 'تراجع عن الكل',
        );
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 2));
        expect(find.text('Long Unrelated Notice'), findsOneWidget);

        await undo.delete(
          repo: repo,
          collection: 'contact_messages',
          doc: m2,
          title: 'Queued Two',
          messenger: messengerKey.currentState,
          failedMsg: 'Failed: {e}',
          undoLabel: 'تراجع',
          undoAllLabel: 'تراجع عن الكل',
        );
        await tester.pump();
        expect(find.text('Long Unrelated Notice'), findsOneWidget);

        // Advance past 12s (still inside the 15s unrelated bar): neither doc commits before Undo shows!
        await tester.pump(const Duration(seconds: 12));
        expect(repo.deletedIds, isEmpty);
        expect(find.text('Long Unrelated Notice'), findsOneWidget);

        // Advance past 15s unrelated bar exit -> batched Undo all mounts directly (stale single Undo never appears)
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(find.text('تراجع عن الكل'), findsOneWidget);
        expect(find.text('تراجع'), findsNothing);
        expect(repo.deletedIds, isEmpty);

        // Undo stays available for the full 10s window while visible (check at +8s), then restores both cleanly!
        await tester.pump(const Duration(seconds: 8));
        expect(find.text('تراجع عن الكل'), findsOneWidget);
        expect(repo.deletedIds, isEmpty);

        await tester.tap(find.text('تراجع عن الكل'));
        await tester.pumpAndSettle();
        expect(repo.deletedIds, isEmpty);
        expect(isSoftDeleted(repo.collections['contact_messages']!.first.data), isFalse);
        expect(isSoftDeleted(repo.collections['contact_messages']!.last.data), isFalse);
      });

      testWidgets('FeaturesScreen never shows updatedElsewhere banner on failed save with rollback', (tester) async {
        final initialDoc = AdminDoc('features', {
          'updatedAt': DateTime.utc(2026, 11, 1, 10),
          'sections': {'meetings': true},
        });
        final backend = FailingRollbackSaveBackend(initialDocs: {
          'settings/features': initialDoc.data,
        });

        await tester.pumpWidget(adminTestApp(
          FeaturesScreen(repo: backend),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        // Mark form dirty by changing a switch
        await tester.tap(find.byType(Switch).first);
        await tester.pumpAndSettle();

        // Save
        await tester.tap(find.byKey(const Key('features-save')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('confirm-ok')));
        await tester.pumpAndSettle();

        // Verify updatedElsewhere banner is NEVER shown
        expect(find.text('تم تعديل هذه البيانات في مكان آخر'), findsNothing);
        expect(find.byType(MaterialBanner), findsNothing);
      });

      testWidgets('OverviewScreen shows breakdown subtitle when sample items span multiple collections',
          (tester) async {
        final backend = TestAdminBackend(initialCollections: {
          'liturgies': [
            for (var i = 0; i < 45; i++)
              AdminDoc('lit-$i', {
                'type': 'liturgy',
                'sample': true,
                'nameAr': 'قداس تجريبي',
                'weekday': 1,
              }),
          ],
          'priests': [
            AdminDoc('pr-1', {
              'status': 'serving',
              'sample': true,
              'nameAr': 'أب كاهن',
            }),
          ],
        }, initialDocs: {
          'settings/features': {
            'sections': {'liturgies': true, 'priests': true},
          },
        });

        await tester.pumpWidget(adminTestApp(
          OverviewScreen(repo: backend, role: AdminRoles.owner, onOpen: (_) {}),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('attention-unconfirmedData')), findsOneWidget);
        expect(find.textContaining('منها 45 في القداسات'), findsOneWidget);
      });

      testWidgets('OverviewScreen shows breakdown subtitle in English when sample items span multiple collections',
          (tester) async {
        final backend = TestAdminBackend(initialCollections: {
          'liturgies': [
            for (var i = 0; i < 10; i++)
              AdminDoc('lit-$i', {
                'type': 'liturgy',
                'sample': true,
                'nameAr': 'قداس تجريبي',
                'nameEn': 'Sample mass',
                'weekday': 1,
              }),
          ],
          'priests': [
            AdminDoc('pr-1', {
              'status': 'serving',
              'sample': true,
              'nameAr': 'أب كاهن',
              'nameEn': 'Sample priest',
            }),
          ],
        }, initialDocs: {
          'settings/features': {
            'sections': {'liturgies': true, 'priests': true},
          },
        });

        await tester.pumpWidget(adminTestApp(
          OverviewScreen(repo: backend, role: AdminRoles.owner, onOpen: (_) {}),
          locale: const Locale('en'),
        ));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('attention-unconfirmedData')), findsOneWidget);
        expect(find.textContaining('Includes 10 in Liturgies'), findsOneWidget);
      });

      testWidgets('DocEditor displays updated switch_sample label', (tester) async {
        final litDef = adminCollections.firstWhere((c) => c.name == 'liturgies');
        await tester.pumpWidget(MaterialApp(
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          locale: const Locale('ar'),
          home: Scaffold(
            body: DocEditor(
              key: const ValueKey('liturgies-editor'),
              title: litDef.labelAr,
              fields: litDef.fields,
              def: litDef,
              popOnSave: true,
              data: const {'sample': true},
              onSave: (_) async {},
            ),
          ),
        ));
        await tester.pumpAndSettle();
        expect(find.text('غير مؤكد (تجريبي)'), findsWidgets);
      });
    });
  });
}
