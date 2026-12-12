import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _InboxBackend implements AdminBackend {
  final List<AdminDoc> messages;
  final List<(String col, String id, Map<String, dynamic> data)> writes = [];

  _InboxBackend(this.messages);

  @override
  String get actor => 'admin@church.org';

  @override
  Stream<List<AdminDoc>> watch(String collection) => Stream.value(
        collection == 'contact_messages' ? messages : const [],
      );

  @override
  Stream<List<AdminDoc>> watchLatest(String collection, {int limit = 50}) => Stream.value(
        collection == 'contact_messages'
            ? messages.where((d) => d.data['deletedAt'] == null).take(limit).toList()
            : const [],
      );

  @override
  Stream<List<AdminDoc>> watchOpenMessages({int limit = 100}) => Stream.value(
        messages.where((d) => d.data['deletedAt'] == null && messageIsOpen(d.data)).take(limit).toList(),
      );

  @override
  Stream<List<AdminDoc>> watchDeleted(String collection, {int limit = 50}) => Stream.value(const []);

  @override
  Stream<AdminDoc?> watchDoc(String path) => Stream.value(null);

  @override
  Future<void> batchWrite({
    Map<(String, String), Map<String, dynamic>> updates = const {},
    List<(String, String)> deletes = const [],
    bool existingOnly = false,
  }) async {
    for (final entry in updates.entries) {
      writes.add((entry.key.$1, entry.key.$2, Map<String, dynamic>.from(entry.value)));
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    CairoTime.ensureInitialized();
    registerAdminStrings();
  });

  group('contact_categories helpers', () {
    test('messageIsOpen treats new, missing, and contacted as open', () {
      expect(messageIsOpen({}), isTrue);
      expect(messageIsOpen({'status': MessageStatus.newMsg}), isTrue);
      expect(messageIsOpen({'status': MessageStatus.contacted}), isTrue);
      expect(messageIsOpen({'status': MessageStatus.handled}), isFalse);
      expect(messageIsOpen({'status': MessageStatus.confirmed}), isFalse);
      expect(messageIsOpen({'status': MessageStatus.declined}), isFalse);
    });

    test('bulkHandledStatusForMessage skips explicit and legacy bookings', () {
      const bookingCat = ContactCategory(
        slot: 'c4',
        kind: ContactKinds.booking,
        labelAr: 'حجز قاعة',
        labelEn: 'Hall booking',
      );
      const plainCat = ContactCategory(
        slot: 'c1',
        kind: ContactKinds.general,
        labelAr: 'استفسار',
        labelEn: 'Inquiry',
      );
      expect(bulkHandledStatusForMessage({'kind': ContactKinds.booking}), isNull);
      expect(
        bulkHandledStatusForMessage({'category': 'c4', 'preferredDate': '2026-12-20'}, category: bookingCat),
        isNull,
      );
      expect(bulkHandledStatusForMessage({'kind': ContactKinds.general}, category: plainCat), MessageStatus.handled);
    });
  });

  group('MessagesScreen hall-booking statuses', () {
    Widget wrap(_InboxBackend backend) => ProviderScope(
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(body: MessagesScreen(repo: backend)),
          ),
        );

    testWidgets('contacted booking remains in default Needs reply filter', (tester) async {
      final backend = _InboxBackend([
        const AdminDoc('b1', {
          'kind': ContactKinds.booking,
          'category': 'c4',
          'name': 'Mina Booking',
          'message': 'Hall request',
          'status': MessageStatus.contacted,
        }),
        const AdminDoc('m1', {
          'kind': ContactKinds.general,
          'category': 'c1',
          'name': 'Handled Inquiry',
          'message': 'Old question',
          'status': MessageStatus.handled,
        }),
      ]);

      await tester.pumpWidget(wrap(backend));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('b1')), findsOneWidget);
      expect(find.byKey(const ValueKey('m1')), findsNothing);
    });

    testWidgets('bulk mark handled skips bookings and disables when only bookings selected', (tester) async {
      final backend = _InboxBackend([
        const AdminDoc('b1', {
          'kind': ContactKinds.booking,
          'category': 'c4',
          'name': 'Booking One',
          'message': 'Hall request',
          'status': MessageStatus.newMsg,
        }),
        const AdminDoc('m1', {
          'kind': ContactKinds.general,
          'category': 'c1',
          'name': 'Plain One',
          'message': 'Question',
          'status': MessageStatus.newMsg,
        }),
      ]);

      await tester.pumpWidget(wrap(backend));
      await tester.pumpAndSettle();

      // Enter selection mode and select only the booking.
      await tester.tap(find.byKey(const Key('messages-selectMode')));
      await tester.pumpAndSettle();

      final bookingCheck = find.descendant(
        of: find.byKey(const ValueKey('b1')),
        matching: find.byType(Checkbox),
      );
      await tester.tap(bookingCheck);
      await tester.pumpAndSettle();

      final bulkBtn = tester.widget<OutlinedButton>(find.byKey(const Key('bulk-mark-handled')));
      expect(bulkBtn.onPressed, isNull);

      // Also select the plain message -> bulk mark handled becomes enabled and writes only m1.
      final plainCheck = find.descendant(
        of: find.byKey(const ValueKey('m1')),
        matching: find.byType(Checkbox),
      );
      await tester.tap(plainCheck);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('bulk-mark-handled')));
      await tester.pumpAndSettle();

      expect(backend.writes, hasLength(1));
      expect(backend.writes.single.$2, 'm1');
      expect(backend.writes.single.$3, {'status': MessageStatus.handled});
    });

    testWidgets('legacy booking with status handled displays Handled hint instead of New', (tester) async {
      final backend = _InboxBackend([
        const AdminDoc('b_legacy', {
          'kind': ContactKinds.booking,
          'category': 'c4',
          'name': 'Legacy Booking',
          'message': 'Hall request',
          'status': MessageStatus.handled,
        }),
      ]);

      await tester.pumpWidget(wrap(backend));
      await tester.pumpAndSettle();

      // Switch filter to Handled ('handled').
      await tester.tap(find.text('Handled'));
      await tester.pumpAndSettle();

      final dropdown = tester.widget<DropdownButton<String>>(find.byKey(const ValueKey('bookingStatus-b_legacy')));
      expect(dropdown.value, isNull);
      expect((dropdown.hint as Text).data, 'Handled');
    });
  });
}
