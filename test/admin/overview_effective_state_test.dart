import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

final _start = DateTime.utc(2027, 4, 25, 4);
final _end = DateTime.utc(2027, 5, 1, 22);

TestAdminBackend _stagedOverviewBackend() => TestAdminBackend(
      initialDocs: {
        'settings/features': {
          'liveEnabled': true,
          'liveUrl': '',
          'seasonPreset': {
            'seasonId': 'hw',
            'seasonKey': 'holy_week',
            'appliedAt': _start.subtract(const Duration(days: 2)),
            'startsAt': _start,
            'endsAt': _end,
            'options': ['live', 'hideMeetings'],
            'previous': {'seasonActive': false},
            'staged': {
              'liveUrl': 'https://youtube.com/live/holy-week-2027',
              'liveEndsAt': _end,
            },
          },
        },
      },
    );

Future<void> _pumpOverview(WidgetTester tester, DateTime now, {Locale locale = const Locale('ar')}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = _stagedOverviewBackend();
  await tester.pumpWidget(adminTestApp(
    OverviewScreen(repo: repo, role: AdminRoles.owner, onOpen: (_) {}, now: () => now),
    locale: locale,
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('OverviewScreen uses effectiveAt while staged preset is running', (tester) async {
    await _pumpOverview(tester, _start.add(const Duration(hours: 6)));

    expect(find.byKey(const ValueKey('attention-streamWithoutLink')), findsNothing);
    final summary = find.byKey(const ValueKey('sections-summary'));
    expect(summary, findsOneWidget);
    final expectedOn = Sections.all.length - 1;
    expect(
      find.descendant(of: summary, matching: find.textContaining('$expectedOn/${Sections.all.length}')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('OverviewScreen reverts to baseline attention and sections count when staged preset is expired', (tester) async {
    await _pumpOverview(tester, _end.add(const Duration(minutes: 5)));

    expect(find.byKey(const ValueKey('attention-streamWithoutLink')), findsOneWidget);
    final summary = find.byKey(const ValueKey('sections-summary'));
    expect(summary, findsOneWidget);
    expect(
      find.descendant(of: summary, matching: find.textContaining('${Sections.all.length}/${Sections.all.length}')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('OverviewScreen shows baseline state before staged preset starts', (tester) async {
    await _pumpOverview(tester, _start.subtract(const Duration(hours: 2)), locale: const Locale('en'));

    expect(find.byKey(const ValueKey('attention-streamWithoutLink')), findsOneWidget);
    final summary = find.byKey(const ValueKey('sections-summary'));
    expect(
      find.descendant(of: summary, matching: find.textContaining('${Sections.all.length}/${Sections.all.length}')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
