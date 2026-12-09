import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String? copiedClipboard;

  setUp(() {
    copiedClipboard = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedClipboard = (call.arguments as Map)['text'] as String?;
          return null;
        }
        return null;
      },
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
  });

  testWidgets('CollectionListScreen renders undated, fresh, and >30d stale stamps and copies WhatsApp ?src=wa',
      (tester) async {
    final nowUtc = CairoTime.at(2026, 12, 9, 12 * 60).toUtc();
    final freshUtc = CairoTime.at(2026, 12, 1, 10 * 60).toUtc();
    final staleUtc = CairoTime.at(2026, 10, 15, 10 * 60).toUtc();

    final alertsDef = adminCollections.firstWhere((c) => c.name == 'alerts');
    final repo = TestAdminBackend(
      initialCollections: {
        'alerts': [
          const AdminDoc('a_undated', {'titleAr': 'تنبيه قديم', 'bodyAr': 'بدون تاريخ', 'active': true}),
          AdminDoc('a_fresh', {
            'titleAr': 'تنبيه جديد',
            'bodyAr': 'تفاصيل التنبيه الجديد',
            'link': '/mass-schedule',
            'active': true,
            'updatedAt': freshUtc,
            'updatedBy': 'servant@church.org',
          }),
          AdminDoc('a_stale', {
            'titleAr': 'تنبيه منسي',
            'bodyAr': 'مر عليه أكثر من شهر',
            'active': true,
            'updatedAt': staleUtc,
            'updatedBy': 'old@church.org',
          }),
        ],
      },
    );

    await tester.binding.setSurfaceSize(const Size(320, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        CollectionListScreen(
          repo: repo,
          def: alertsDef,
          now: () => nowUtc,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('section-freshness-alerts')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('stamp-a_undated')), matching: find.text('غير مؤرخ')),
        findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('stamp-a_undated')),
        matching: find.byKey(const ValueKey('stale-stamp-badge')),
      ),
      findsNothing,
    );

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('stamp-a_fresh')),
        matching: find.byKey(const ValueKey('stale-stamp-badge')),
      ),
      findsNothing,
    );

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('stamp-a_stale')),
        matching: find.byKey(const ValueKey('stale-stamp-badge')),
      ),
      findsOneWidget,
    );

    final copyBtn = find.byKey(const ValueKey('copy-wa-a_fresh'));
    await tester.ensureVisible(copyBtn);
    await tester.tap(copyBtn);
    await tester.pump();

    expect(copiedClipboard, contains('تنبيه جديد'));
    expect(copiedClipboard, contains('تفاصيل التنبيه الجديد'));
    expect(copiedClipboard, contains('https://maximos-domadios-church.web.app/mass-schedule?src=wa'));
    expect(find.text('تم نسخ رسالة الواتساب'), findsOneWidget);
  });

  testWidgets('CollectionListScreen hides WhatsApp copy button when section is disabled', (tester) async {
    final liturgiesDef = adminCollections.firstWhere((c) => c.name == 'liturgies');
    final repo = TestAdminBackend(
      initialCollections: {
        'liturgies': [
          const AdminDoc('l1', {
            'nameAr': 'القداس الأول',
            'type': 'mass',
            'weekday': 5,
            'start': '07:00',
            'end': '09:00',
          }),
        ],
      },
      initialDocs: {
        'settings/features': {
          'sections': {Sections.schedule: false},
        },
      },
    );

    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        CollectionListScreen(repo: repo, def: liturgiesDef),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('copy-wa-l1')), findsNothing);
  });

  testWidgets('DocEditor renders freshness stamp and WhatsApp copy button for existing alert', (tester) async {
    final alertsDef = adminCollections.firstWhere((c) => c.name == 'alerts');
    await tester.pumpWidget(
      adminTestApp(
        locale: const Locale('ar'),
        DocEditor(
          title: 'تنبيه',
          fields: alertsDef.fields,
          def: alertsDef,
          docId: 'a1',
          data: const {'titleAr': 'خبر', 'bodyAr': 'تفاصيل الخبر', 'active': true},
          onSave: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('editor-freshness-stamp')), findsOneWidget);
    expect(find.byKey(const ValueKey('editor-copy-whatsapp')), findsOneWidget);
  });
}
