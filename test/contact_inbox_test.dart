import 'dart:async';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _InboxBackend implements AdminBackend {
  List<AdminDoc> messages;
  final List<(String col, String id, Map<String, dynamic> data)> writes = [];
  final List<bool> batchExistingOnlyFlags = [];
  int batchCallCount = 0;
  Completer<void>? batchGate;
  final StreamController<List<AdminDoc>> _latestCtrl = StreamController<List<AdminDoc>>.broadcast();
  final StreamController<List<AdminDoc>> _openCtrl = StreamController<List<AdminDoc>>.broadcast();

  _InboxBackend(this.messages);

  void emitMessages(List<AdminDoc> next) {
    messages = next;
    _latestCtrl.add(next.where((d) => d.data['deletedAt'] == null).toList());
    _openCtrl.add(next.where((d) => d.data['deletedAt'] == null && messageIsOpen(d.data)).toList());
  }

  Future<void> dispose() async {
    await _latestCtrl.close();
    await _openCtrl.close();
  }

  @override
  String get actor => 'admin@church.org';

  @override
  Stream<List<AdminDoc>> watch(String collection) => Stream.value(
        collection == 'contact_messages' ? messages : const [],
      );

  @override
  Stream<List<AdminDoc>> watchLatest(String collection, {int limit = 50}) {
    if (collection != 'contact_messages') return Stream.value(const []);
    return Stream<List<AdminDoc>>.multi((controller) {
      controller.add(messages.where((d) => d.data['deletedAt'] == null).take(limit).toList());
      final sub = _latestCtrl.stream.listen((list) => controller.add(list.take(limit).toList()));
      controller.onCancel = sub.cancel;
    });
  }

  @override
  Stream<List<AdminDoc>> watchOpenMessages({int limit = 100}) {
    return Stream<List<AdminDoc>>.multi((controller) {
      controller.add(
        messages.where((d) => d.data['deletedAt'] == null && messageIsOpen(d.data)).take(limit).toList(),
      );
      final sub = _openCtrl.stream.listen((list) => controller.add(list.take(limit).toList()));
      controller.onCancel = sub.cancel;
    });
  }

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
    batchCallCount++;
    batchExistingOnlyFlags.add(existingOnly);
    if (batchGate != null) {
      await batchGate!.future;
    }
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
    test('MessageStatus.booking includes handled alongside booking workflow statuses', () {
      expect(
        MessageStatus.booking,
        containsAll([
          MessageStatus.newMsg,
          MessageStatus.contacted,
          MessageStatus.confirmed,
          MessageStatus.declined,
          MessageStatus.handled,
        ]),
      );
    });

    test('messageIsOpen treats new, missing, and contacted as open', () {
      expect(messageIsOpen({}), isTrue);
      expect(messageIsOpen({'status': MessageStatus.newMsg}), isTrue);
      expect(messageIsOpen({'status': MessageStatus.contacted}), isTrue);
      expect(messageIsOpen({'status': MessageStatus.handled}), isFalse);
      expect(messageIsOpen({'status': MessageStatus.confirmed}), isFalse);
      expect(messageIsOpen({'status': MessageStatus.declined}), isFalse);
    });

    test('bulkHandledStatusForMessage marks any open message handled and skips closed ones', () {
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
      // Open messages (plain, explicit booking, contacted booking, legacy booking) -> handled
      expect(bulkHandledStatusForMessage({'kind': ContactKinds.general}, category: plainCat), MessageStatus.handled);
      expect(bulkHandledStatusForMessage({'kind': ContactKinds.booking}), MessageStatus.handled);
      expect(
        bulkHandledStatusForMessage({'kind': ContactKinds.booking, 'status': MessageStatus.contacted}),
        MessageStatus.handled,
      );
      expect(
        bulkHandledStatusForMessage({'category': 'c4', 'preferredDate': '2026-12-20'}, category: bookingCat),
        MessageStatus.handled,
      );

      // Already-closed messages -> null
      expect(
        bulkHandledStatusForMessage({'kind': ContactKinds.general, 'status': MessageStatus.handled}, category: plainCat),
        isNull,
      );
      expect(
        bulkHandledStatusForMessage({'kind': ContactKinds.booking, 'status': MessageStatus.handled}),
        isNull,
      );
      expect(
        bulkHandledStatusForMessage({'kind': ContactKinds.booking, 'status': MessageStatus.confirmed}),
        isNull,
      );
      expect(
        bulkHandledStatusForMessage({'kind': ContactKinds.booking, 'status': MessageStatus.declined}),
        isNull,
      );
    });

    test('bulkBookingStatusForMessage targets only bookings with differing status', () {
      const bookingCat = ContactCategory(
        slot: 'c2',
        kind: ContactKinds.booking,
        labelAr: 'حجز قاعة',
        labelEn: 'Hall booking',
      );
      // Plain messages are always skipped
      expect(bulkBookingStatusForMessage({'kind': ContactKinds.general}, MessageStatus.contacted), isNull);
      // Explicit booking with differing status -> targetStatus
      expect(
        bulkBookingStatusForMessage({'kind': ContactKinds.booking, 'status': MessageStatus.newMsg}, MessageStatus.contacted),
        MessageStatus.contacted,
      );
      // Legacy booking without status (defaults to new) -> skipped for new, updated for confirmed
      expect(
        bulkBookingStatusForMessage(
          {'category': 'c2', 'preferredDate': '2026-12-20'},
          MessageStatus.newMsg,
          category: bookingCat,
        ),
        isNull,
      );
      expect(
        bulkBookingStatusForMessage(
          {'category': 'c2', 'preferredDate': '2026-12-20'},
          MessageStatus.confirmed,
          category: bookingCat,
        ),
        MessageStatus.confirmed,
      );
      // Booking already in target status -> null
      expect(
        bulkBookingStatusForMessage({'kind': ContactKinds.booking, 'status': MessageStatus.confirmed}, MessageStatus.confirmed),
        isNull,
      );
      // Invalid status -> null
      expect(
        bulkBookingStatusForMessage({'kind': ContactKinds.booking, 'status': MessageStatus.newMsg}, 'unknown'),
        isNull,
      );
    });
  });

  group('MessagesScreen hall-booking statuses', () {
    Widget wrap(_InboxBackend backend, {Locale locale = const Locale('en')}) => ProviderScope(
          child: MaterialApp(
            locale: locale,
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(body: MessagesScreen(repo: backend)),
          ),
        );

    testWidgets('contacted booking remains in default Needs reply filter', (tester) async {
      final backend = _InboxBackend([
        const AdminDoc('b1', {
          'kind': ContactKinds.booking,
          'category': 'c2',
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

    testWidgets('selecting only open hall bookings enables bulk-mark-handled and bulk-booking-status', (tester) async {
      final backend = _InboxBackend([
        const AdminDoc('b1', {
          'kind': ContactKinds.booking,
          'category': 'c2',
          'name': 'Booking One',
          'message': 'Wedding hall request',
          'status': MessageStatus.newMsg,
        }),
        const AdminDoc('b2', {
          'kind': ContactKinds.booking,
          'category': 'c2',
          'name': 'Booking Two',
          'message': 'Condolence hall request',
          'status': MessageStatus.contacted,
        }),
      ]);

      await tester.pumpWidget(wrap(backend));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('messages-selectMode')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('select-msg-b1')));
      await tester.tap(find.byKey(const ValueKey('select-msg-b2')));
      await tester.pumpAndSettle();

      final bulkDone = tester.widget<OutlinedButton>(find.byKey(const Key('bulk-mark-handled')));
      expect(bulkDone.onPressed, isNotNull);
      final bulkBooking = tester.widget<OutlinedButton>(find.byKey(const Key('bulk-booking-status')));
      expect(bulkBooking.onPressed, isNotNull);

      await tester.tap(find.byKey(const Key('bulk-mark-handled')));
      await tester.pumpAndSettle();

      expect(backend.writes, hasLength(2));
      expect(
        {for (final w in backend.writes) w.$2: w.$3},
        {
          'b1': {'status': MessageStatus.handled},
          'b2': {'status': MessageStatus.handled},
        },
      );
      expect(find.text('Marked 2 message(s) handled'), findsOneWidget);
    });

    testWidgets('mixed selection bulk-mark-handled writes only open items and reports skipped count', (tester) async {
      final backend = _InboxBackend([
        const AdminDoc('b_open', {
          'kind': ContactKinds.booking,
          'category': 'c2',
          'name': 'Open Booking',
          'message': 'Hall request',
          'status': MessageStatus.contacted,
        }),
        const AdminDoc('m_open', {
          'kind': ContactKinds.general,
          'category': 'c1',
          'name': 'Open Inquiry',
          'message': 'Question',
          'status': MessageStatus.newMsg,
        }),
        const AdminDoc('m_done', {
          'kind': ContactKinds.general,
          'category': 'c1',
          'name': 'Handled Inquiry',
          'message': 'Old question',
          'status': MessageStatus.handled,
        }),
        const AdminDoc('b_confirmed', {
          'kind': ContactKinds.booking,
          'category': 'c2',
          'name': 'Confirmed Booking',
          'message': 'Already confirmed',
          'status': MessageStatus.confirmed,
        }),
      ]);

      await tester.pumpWidget(wrap(backend));
      await tester.pumpAndSettle();

      // Switch to All tab so open and closed items are visible together.
      await tester.tap(find.byKey(const ValueKey('filter-all')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('messages-selectMode')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('bulk-select-all')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('bulk-mark-handled')));
      await tester.pumpAndSettle();

      expect(backend.writes, hasLength(2));
      expect(
        {for (final w in backend.writes) w.$2: w.$3},
        {
          'b_open': {'status': MessageStatus.handled},
          'm_open': {'status': MessageStatus.handled},
        },
      );
      expect(find.text('Marked 2 message(s) handled (2 skipped)'), findsOneWidget);
    });

    testWidgets('bulk-booking-status updates only bookings with differing status and reports skipped count', (tester) async {
      tester.view.physicalSize = const Size(1200, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final backend = _InboxBackend([
        const AdminDoc('b_new', {
          'kind': ContactKinds.booking,
          'category': 'c2',
          'name': 'New Booking',
          'message': 'Wedding request',
          'status': MessageStatus.newMsg,
        }),
        const AdminDoc('b_contacted', {
          'kind': ContactKinds.booking,
          'category': 'c2',
          'name': 'Contacted Booking',
          'message': 'Already contacted',
          'status': MessageStatus.contacted,
        }),
        const AdminDoc('m_plain', {
          'kind': ContactKinds.general,
          'category': 'c1',
          'name': 'Plain Inquiry',
          'message': 'General question',
          'status': MessageStatus.newMsg,
        }),
      ]);

      await tester.pumpWidget(wrap(backend));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('messages-selectMode')));
      await tester.pumpAndSettle();

      // Selecting only plain message hides bulk-booking-status.
      await tester.tap(find.byKey(const ValueKey('select-msg-m_plain')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bulk-booking-status')), findsNothing);

      // Select all (2 bookings + 1 plain message) -> bulk-booking-status appears.
      await tester.tap(find.byKey(const Key('bulk-select-all')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bulk-booking-status')), findsOneWidget);

      // Open picker and choose Contacted -> updates only b_new; skips b_contacted and m_plain.
      await tester.tap(find.byKey(const Key('bulk-booking-status')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bulk-booking-status-dialog')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('bulk-booking-status-option-contacted')));
      await tester.pumpAndSettle();

      expect(backend.writes, hasLength(1));
      expect(backend.writes.single.$2, 'b_new');
      expect(backend.writes.single.$3, {'status': MessageStatus.contacted});
      expect(find.text('Updated 1 booking(s) to Contacted (2 skipped)'), findsOneWidget);
    });

    testWidgets('selecting only already-handled items disables bulk-mark-handled and skips matching booking status',
        (tester) async {
      final backend = _InboxBackend([
        const AdminDoc('b_handled', {
          'kind': ContactKinds.booking,
          'category': 'c2',
          'name': 'Handled Booking',
          'message': 'Hall request',
          'status': MessageStatus.handled,
        }),
        const AdminDoc('m_handled', {
          'kind': ContactKinds.general,
          'category': 'c1',
          'name': 'Handled Inquiry',
          'message': 'Question',
          'status': MessageStatus.handled,
        }),
      ]);

      await tester.pumpWidget(wrap(backend));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('filter-handled')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('messages-selectMode')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('bulk-select-all')));
      await tester.pumpAndSettle();

      // bulk-mark-handled stays disabled because no selected item is open.
      final bulkDone = tester.widget<OutlinedButton>(find.byKey(const Key('bulk-mark-handled')));
      expect(bulkDone.onPressed, isNull);

      // bulk-booking-status remains available for the selected booking.
      final bulkBooking = tester.widget<OutlinedButton>(find.byKey(const Key('bulk-booking-status')));
      expect(bulkBooking.onPressed, isNotNull);

      // Picking Handled produces zero writes and reports 2 skipped.
      await tester.tap(find.byKey(const Key('bulk-booking-status')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('bulk-booking-status-option-handled')));
      await tester.pumpAndSettle();

      expect(backend.writes, isEmpty);
      expect(backend.batchCallCount, 0);
      expect(find.text('No bookings updated (2 skipped)'), findsOneWidget);

      // Let the first snackbar dismiss before triggering the next action.
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      // Picking Declined updates only the booking and skips the plain message.
      await tester.tap(find.byKey(const Key('bulk-booking-status')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('bulk-booking-status-option-declined')));
      await tester.pumpAndSettle();

      expect(backend.writes, hasLength(1));
      expect(backend.writes.single.$2, 'b_handled');
      expect(backend.writes.single.$3, {'status': MessageStatus.declined});
      expect(find.text('Updated 1 booking(s) to Declined (1 skipped)'), findsOneWidget);
    });

    testWidgets('handled booking renders natively in per-card DropdownButton and Arabic status_handled is unified',
        (tester) async {
      final backend = _InboxBackend([
        const AdminDoc('b_handled', {
          'kind': ContactKinds.booking,
          'category': 'c2',
          'name': 'Handled Booking',
          'message': 'Hall request',
          'status': MessageStatus.handled,
        }),
      ]);

      await tester.pumpWidget(wrap(backend, locale: const Locale('ar')));
      await tester.pumpAndSettle();

      // Switch filter to Handled ('handled') using Arabic label "تمت متابعتها".
      await tester.tap(find.byKey(const ValueKey('filter-handled')));
      await tester.pumpAndSettle();

      final dropdown = tester.widget<DropdownButton<String>>(find.byKey(const ValueKey('bookingStatus-b_handled')));
      expect(dropdown.value, MessageStatus.handled);
      expect(dropdown.hint, isNull);

      // Verify both filter chip (msg_handled) and dropdown status_handled render "تمت متابعتها".
      expect(find.text('تمت متابعتها'), findsAtLeastNWidgets(2));
      expect(find.text('تمت المتابعة'), findsNothing);
    });

    testWidgets('BulkSelectionBar buttons and picker rows satisfy >= 48x48 tap targets on 360px mobile viewport',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final backend = _InboxBackend([
        const AdminDoc('b1', {
          'kind': ContactKinds.booking,
          'category': 'c2',
          'name': 'Booking One',
          'message': 'Wedding request',
          'status': MessageStatus.newMsg,
        }),
      ]);

      await tester.pumpWidget(wrap(backend, locale: const Locale('ar')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('messages-selectMode')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('select-msg-b1')));
      await tester.pumpAndSettle();

      for (final key in const [
        Key('bulk-mark-handled'),
        Key('bulk-booking-status'),
        Key('bulk-delete'),
      ]) {
        final size = tester.getSize(find.byKey(key));
        expect(size.width, greaterThanOrEqualTo(48), reason: '$key width');
        expect(size.height, greaterThanOrEqualTo(48), reason: '$key height');
      }

      await tester.tap(find.byKey(const Key('bulk-booking-status')));
      await tester.pumpAndSettle();

      for (final s in MessageStatus.booking) {
        final key = ValueKey('bulk-booking-status-option-$s');
        final size = tester.getSize(find.byKey(key));
        expect(size.width, greaterThanOrEqualTo(48), reason: '$key width');
        expect(size.height, greaterThanOrEqualTo(48), reason: '$key height');
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('AdminActionGuard blocks concurrent picker dialogs and re-entrant bulk status writes', (tester) async {
      final gate = Completer<void>();
      final backend = _InboxBackend([
        const AdminDoc('b1', {
          'kind': ContactKinds.booking,
          'category': 'c2',
          'name': 'Booking One',
          'message': 'Hall request',
          'status': MessageStatus.newMsg,
        }),
      ])..batchGate = gate;

      await tester.pumpWidget(wrap(backend));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('messages-selectMode')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('select-msg-b1')));
      await tester.pumpAndSettle();

      // Open booking status picker -> while open, action buttons in bar are disabled by _actionGuard.isAnyBusy.
      await tester.tap(find.byKey(const Key('bulk-booking-status')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bulk-booking-status-dialog')), findsOneWidget);
      expect(tester.widget<OutlinedButton>(find.byKey(const Key('bulk-booking-status'))).onPressed, isNull);
      expect(tester.widget<OutlinedButton>(find.byKey(const Key('bulk-mark-handled'))).onPressed, isNull);
      expect(tester.widget<OutlinedButton>(find.byKey(const Key('bulk-delete'))).onPressed, isNull);

      // Pick Confirmed -> write begins and is paused on gate.
      await tester.tap(find.byKey(const ValueKey('bulk-booking-status-option-confirmed')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(backend.batchCallCount, 1);
      // Re-entrant taps while write is in flight must be blocked.
      expect(tester.widget<OutlinedButton>(find.byKey(const Key('bulk-booking-status'))).onPressed, isNull);
      expect(tester.widget<OutlinedButton>(find.byKey(const Key('bulk-mark-handled'))).onPressed, isNull);
      await tester.tap(find.byKey(const Key('bulk-booking-status')), warnIfMissed: false);
      await tester.tap(find.byKey(const Key('bulk-mark-handled')), warnIfMissed: false);
      await tester.pump();
      expect(backend.batchCallCount, 1);
      expect(find.byKey(const Key('bulk-booking-status-dialog')), findsNothing);

      // Complete write -> selection resets cleanly.
      gate.complete();
      await tester.pumpAndSettle();
      expect(backend.writes, hasLength(1));
      expect(backend.writes.single.$3, {'status': MessageStatus.confirmed});
      expect(backend.batchExistingOnlyFlags, [true]);
      expect(find.byKey(const Key('bulk-selection-bar')), findsNothing);
    });

    testWidgets(
        'booking status picker re-resolves current message data after dialog closes and uses existingOnly: true',
        (tester) async {
      final backend = _InboxBackend([
        const AdminDoc('b_becomes_confirmed', {
          'kind': ContactKinds.booking,
          'category': 'c2',
          'name': 'Booking A',
          'message': 'Hall A',
          'status': MessageStatus.newMsg,
        }),
        const AdminDoc('b_stays_new', {
          'kind': ContactKinds.booking,
          'category': 'c2',
          'name': 'Booking B',
          'message': 'Hall B',
          'status': MessageStatus.newMsg,
        }),
        const AdminDoc('b_deleted_mid_dialog', {
          'kind': ContactKinds.booking,
          'category': 'c2',
          'name': 'Booking C',
          'message': 'Hall C',
          'status': MessageStatus.newMsg,
        }),
      ]);
      addTearDown(backend.dispose);

      await tester.pumpWidget(wrap(backend));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('messages-selectMode')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('bulk-select-all')));
      await tester.pumpAndSettle();

      // Open the booking status picker.
      await tester.tap(find.byKey(const Key('bulk-booking-status')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bulk-booking-status-dialog')), findsOneWidget);

      // While picker is open, another admin confirms b_becomes_confirmed and deletes b_deleted_mid_dialog.
      backend.emitMessages([
        const AdminDoc('b_becomes_confirmed', {
          'kind': ContactKinds.booking,
          'category': 'c2',
          'name': 'Booking A',
          'message': 'Hall A',
          'status': MessageStatus.confirmed,
        }),
        const AdminDoc('b_stays_new', {
          'kind': ContactKinds.booking,
          'category': 'c2',
          'name': 'Booking B',
          'message': 'Hall B',
          'status': MessageStatus.newMsg,
        }),
      ]);
      await tester.pump();

      // Pick Confirmed -> only b_stays_new is written, with existingOnly: true; the other 2 are skipped.
      await tester.tap(find.byKey(const ValueKey('bulk-booking-status-option-confirmed')));
      await tester.pumpAndSettle();

      expect(backend.batchCallCount, 1);
      expect(backend.batchExistingOnlyFlags, [true]);
      expect(backend.writes, hasLength(1));
      expect(backend.writes.single.$2, 'b_stays_new');
      expect(backend.writes.single.$3, {'status': MessageStatus.confirmed});
      expect(find.text('Updated 1 booking(s) to Confirmed (2 skipped)'), findsOneWidget);
    });

    testWidgets('booking status picker reports conflict with zero writes if all selected bookings became ineligible',
        (tester) async {
      final backend = _InboxBackend([
        const AdminDoc('b1', {
          'kind': ContactKinds.booking,
          'category': 'c2',
          'name': 'Booking One',
          'message': 'Hall request',
          'status': MessageStatus.newMsg,
        }),
      ]);
      addTearDown(backend.dispose);

      await tester.pumpWidget(wrap(backend));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('messages-selectMode')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('select-msg-b1')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('bulk-booking-status')));
      await tester.pumpAndSettle();

      // Another admin marks b1 confirmed while picker is open.
      backend.emitMessages([
        const AdminDoc('b1', {
          'kind': ContactKinds.booking,
          'category': 'c2',
          'name': 'Booking One',
          'message': 'Hall request',
          'status': MessageStatus.confirmed,
        }),
      ]);
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('bulk-booking-status-option-confirmed')));
      await tester.pumpAndSettle();

      expect(backend.batchCallCount, 0);
      expect(backend.writes, isEmpty);
      expect(find.text('No bookings updated (1 skipped)'), findsOneWidget);
    });
  });
}
