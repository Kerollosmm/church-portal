import 'dart:io';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/rules.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/alert_editor_helpers.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin/admin_test_helpers.dart';

/// Duck-typed Firestore Timestamp for pure-Dart tests without cloud_firestore.
class _FakeTimestamp {
  final DateTime _utc;
  const _FakeTimestamp(this._utc);
  DateTime toDate() => _utc;
}

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
    registerAdminStrings();
  });

  // Injected Cairo now: 2026-12-21 07:00 EET (UTC+2) = 2026-12-21 05:00 UTC.
  final cairoNow = CairoTime.at(2026, 12, 21, 7 * 60);
  // Equivalent UTC Timestamp for 2026-12-21 03:18 EET = 2026-12-21 01:18 UTC.
  final expiredUtcTimestamp = _FakeTimestamp(DateTime.utc(2026, 12, 21, 1, 18));

  group('Alert expiry Cairo-time parsing & comparison at 2026-12-21 07:00 EET', () {
    test('space, ISO T, Arabic-Indic, and UTC Timestamp endsAt 03:18 EET are Expired and excluded from public active', () {
      final expiredInputs = <String, Object>{
        'space': '2026-12-21 03:18',
        'isoT': '2026-12-21T03:18',
        'arabicIndic': '٢٠٢٦-١٢-٢١ ٠٣:١٨',
        'arabicIndicIsoT': '٢٠٢٦-١٢-٢١T٠٣:١٨',
        'utcTimestamp': expiredUtcTimestamp,
        'isoUtcZ': '2026-12-21T01:18:00Z',
        'isoEetOffset': '2026-12-21T03:18:00+02:00',
      };

      for (final entry in expiredInputs.entries) {
        final status = resolveAlertScheduleStatus(
          active: true,
          visible: true,
          endsAt: entry.value,
          now: cairoNow,
        );
        expect(status, AlertScheduleStatus.expired, reason: 'status for ${entry.key}');

        final alert = Alert.fromMap('a-${entry.key}', {
          'titleAr': 'تنويه',
          'active': true,
          'visible': true,
          'endsAt': entry.value,
        });
        expect(isAlertVisible(alert, cairoNow), isFalse, reason: 'isAlertVisible for ${entry.key}');
        expect(visibleAlerts([alert], cairoNow), isEmpty, reason: 'visibleAlerts for ${entry.key}');
        expect(
          isExpiredAdminDoc('alerts', {'endsAt': entry.value, 'active': true, 'visible': true}, cairoNow),
          isTrue,
          reason: 'isExpiredAdminDoc for ${entry.key}',
        );
      }
    });

    test('endsAt 2026-12-21 07:01 EET is Live and included in public active', () {
      final status = resolveAlertScheduleStatus(
        active: true,
        visible: true,
        endsAt: '2026-12-21 07:01',
        now: cairoNow,
      );
      expect(status, AlertScheduleStatus.live);

      final alert = Alert.fromMap('a-live', {
        'titleAr': 'تنويه مباشر',
        'active': true,
        'visible': true,
        'endsAt': '2026-12-21 07:01',
      });
      expect(isAlertVisible(alert, cairoNow), isTrue);
      expect(visibleAlerts([alert], cairoNow).map((a) => a.id), ['a-live']);
      expect(isExpiredAdminDoc('alerts', {'endsAt': '2026-12-21 07:01'}, cairoNow), isFalse);
    });

    test('future startsAt resolves to Scheduled and is excluded from public active', () {
      final startsInputs = <String, Object>{
        'space': '2026-12-21 07:01',
        'isoT': '2026-12-21T08:00',
        'arabicIndic': '٢٠٢٦-١٢-٢١ ٠٨:٣٠',
        'utcTimestamp': _FakeTimestamp(DateTime.utc(2026, 12, 21, 6, 0)),
      };

      for (final entry in startsInputs.entries) {
        expect(
          resolveAlertScheduleStatus(active: true, visible: true, startsAt: entry.value, now: cairoNow),
          AlertScheduleStatus.scheduled,
          reason: entry.key,
        );
        final alert = Alert.fromMap('s-${entry.key}', {
          'titleAr': 'تنويه مجدول',
          'active': true,
          'visible': true,
          'startsAt': entry.value,
        });
        expect(isAlertVisible(alert, cairoNow), isFalse, reason: entry.key);
        expect(isScheduledAdminDoc('alerts', {'startsAt': entry.value}, cairoNow), isTrue, reason: entry.key);
      }
    });

    test('!active || !visible resolves to Hidden and is excluded from public active', () {
      for (final (active, visible) in const [(false, true), (true, false), (false, false)]) {
        expect(
          resolveAlertScheduleStatus(
            active: active,
            visible: visible,
            endsAt: '2026-12-21 07:01',
            now: cairoNow,
          ),
          AlertScheduleStatus.hidden,
        );
        final alert = Alert.fromMap('h-$active-$visible', {
          'titleAr': 'تنويه مخفي',
          'active': active,
          'visible': visible,
          'endsAt': '2026-12-21 07:01',
        });
        expect(isAlertVisible(alert, cairoNow), isFalse);
      }
    });

    test('date-only startsAt / endsAt evaluate in Cairo calendar day bounds', () {
      // Yesterday date-only endsAt -> Expired at 07:00 EET today
      expect(
        resolveAlertScheduleStatus(active: true, visible: true, endsAt: '2026-12-20', now: cairoNow),
        AlertScheduleStatus.expired,
      );
      expect(
        isAlertVisible(
          Alert.fromMap('d-past', {'titleAr': 'قديم', 'active': true, 'visible': true, 'endsAt': '2026-12-20'}),
          cairoNow,
        ),
        isFalse,
      );

      // Today date-only endsAt -> inclusive through 23:59:59 Cairo -> Live at 07:00 EET
      expect(
        resolveAlertScheduleStatus(active: true, visible: true, endsAt: '2026-12-21', now: cairoNow),
        AlertScheduleStatus.live,
      );
      // Tomorrow date-only startsAt -> Scheduled at 07:00 EET today
      expect(
        resolveAlertScheduleStatus(active: true, visible: true, startsAt: '2026-12-22', now: cairoNow),
        AlertScheduleStatus.scheduled,
      );
    });

    test('non-empty unparseable endsAt is NEVER silently treated as active/unbounded', () {
      for (final bad in const ['not-a-date', '2026-02-30 12:00', '2026-12-21 25:99', 'غداً']) {
        final boundary = parseAlertScheduleBoundary(bad, endOfDay: true);
        expect(boundary.isPresent, isTrue, reason: bad);
        expect(boundary.isInvalid, isTrue, reason: bad);
        expect(boundary.instant, isNull, reason: bad);

        final status = resolveAlertScheduleStatus(active: true, visible: true, endsAt: bad, now: cairoNow);
        expect(status, isNot(AlertScheduleStatus.live), reason: bad);
        expect(status, AlertScheduleStatus.expired, reason: bad);

        final alert = Alert.fromMap('bad-$bad', {
          'titleAr': 'تنويه غير صالح',
          'active': true,
          'visible': true,
          'endsAt': bad,
        });
        expect(alert.hasInvalidEndsAt, isTrue, reason: bad);
        expect(isAlertVisible(alert, cairoNow), isFalse, reason: bad);
        expect(visibleAlerts([alert], cairoNow), isEmpty, reason: bad);
        expect(isExpiredAdminDoc('alerts', {'endsAt': bad}, cairoNow), isTrue, reason: bad);
      }
    });

    test('lib/domain/alert_schedule.dart is pure Dart with zero /admin or Flutter imports', () {
      final imports = File('lib/domain/alert_schedule.dart')
          .readAsLinesSync()
          .where((l) => l.trimLeft().startsWith('import ') || l.trimLeft().startsWith('export '))
          .join('\n');
      expect(imports, isNot(contains('/admin')));
      expect(imports, isNot(contains('package:flutter')));
      expect(imports, isNot(contains('package:material_ui')));
      expect(imports, isNot(contains('cloud_firestore')));
    });
  });

  group('Admin UI widgets at injected Cairo now 2026-12-21 07:00 EET', () {
    testWidgets('AlertPublishStatusNotice and AlertMobilePreviewCard show منتهي for 2026-12-21 03:18 and live for 07:01',
        (tester) async {
      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AlertPublishStatusNotice(
                  active: true,
                  visible: true,
                  endsAt: '2026-12-21 03:18',
                  now: cairoNow,
                ),
                AlertMobilePreviewCard(
                  draft: AlertPreviewDraft(
                    titleAr: 'تنويه منتهي',
                    status: resolveAlertScheduleStatus(
                      active: true,
                      visible: true,
                      endsAt: '2026-12-21 03:18',
                      now: cairoNow,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('alert-publish-status-expired')), findsOneWidget);
      expect(find.byKey(const ValueKey('alert-publish-status-ready')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('alert-preview-status-badge')),
          matching: find.text('منتهي'),
        ),
        findsOneWidget,
      );

      // Now test 07:01 -> Live
      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: AlertPublishStatusNotice(
            active: true,
            visible: true,
            endsAt: '2026-12-21 07:01',
            now: cairoNow,
          ),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('alert-publish-status-ready')), findsOneWidget);

      // Now test non-empty unparseable endsAt -> Expired (no crash, never live)
      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: AlertPublishStatusNotice(
            active: true,
            visible: true,
            endsAt: 'not-a-date',
            now: cairoNow,
          ),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('alert-publish-status-expired')), findsOneWidget);
      expect(find.byKey(const ValueKey('alert-publish-status-ready')), findsNothing);
    });

    testWidgets('DocEditor alerts preview marks 2026-12-21 03:18, ISO T, Arabic-Indic, and unparseable endsAt as منتهي',
        (tester) async {
      tester.view.physicalSize = const Size(390, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final def = collectionById('alerts')!;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: def.labelAr,
          fields: def.fields,
          def: def,
          popOnSave: false,
          now: () => cairoNow,
          onSave: (_) async {},
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      for (final raw in const ['2026-12-21 03:18', '2026-12-21T03:18', '٢٠٢٦-١٢-٢١ ٠٣:١٨', 'invalid-end']) {
        await tester.enterText(find.byKey(const ValueKey('field-endsAt')), raw);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('alert-publish-status-expired')), findsOneWidget, reason: raw);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('alert-preview-status-badge')),
            matching: find.text('منتهي'),
          ),
          findsOneWidget,
          reason: raw,
        );
      }

      // 07:01 -> Live
      await tester.enterText(find.byKey(const ValueKey('field-endsAt')), '2026-12-21 07:01');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('alert-publish-status-ready')), findsOneWidget);
    });

    testWidgets('CollectionListScreen admin alerts badge shows منتهي for 2026-12-21 03:18 at 07:00 EET',
        (tester) async {
      final repo = TestAdminBackend(initialCollections: {
        'alerts': [
          AdminDoc('exp-space', {
            'titleAr': 'تنويه منتهي صباحاً',
            'active': true,
            'visible': true,
            'endsAt': '2026-12-21 03:18',
          }),
          AdminDoc('exp-arabic', {
            'titleAr': 'تنويه أرقام عربية',
            'active': true,
            'visible': true,
            'endsAt': '٢٠٢٦-١٢-٢١ ٠٣:١٨',
          }),
          AdminDoc('live-0701', {
            'titleAr': 'تنويه مستمر',
            'active': true,
            'visible': true,
            'endsAt': '2026-12-21 07:01',
          }),
        ],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(
          repo: repo,
          def: collectionById('alerts')!,
          now: () => cairoNow,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      Finder inRow(String id, String text) => find.descendant(
            of: find.byKey(ValueKey(id)),
            matching: find.text(text),
          );

      expect(inRow('exp-space', 'منتهي'), findsOneWidget);
      expect(inRow('exp-arabic', 'منتهي'), findsOneWidget);
      expect(inRow('live-0701', 'منتهي'), findsNothing);
    });
  });
}
