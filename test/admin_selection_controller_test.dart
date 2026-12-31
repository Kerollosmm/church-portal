import 'package:church_portal/core/theme.dart';
import 'package:church_portal/ui/admin/admin_strings.dart' show registerAdminStrings;
import 'package:church_portal/ui/admin/screen_header.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _app(Widget child) => MaterialApp(
      locale: const Locale('en'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(const Locale('en')),
      home: Scaffold(body: child),
    );

Future<void> _testControllerToggleAndGuards(WidgetTester tester) async {
  var changes = 0;
  var blocked = false;
  final ctrl = AdminSelectionController(
    onChanged: () => changes++,
    isMounted: () => true,
    isBlocked: () => blocked,
  );
  addTearDown(ctrl.dispose);

  // Initial state
  expect(ctrl.active, isFalse);
  expect(ctrl.selectedIds, isEmpty);
  expect(ctrl.busy, isFalse);
  expect(ctrl.isSelected('a'), isFalse);

  // exit() when inactive is a no-op
  ctrl.exit();
  expect(changes, 0);

  // enter with initialId
  ctrl.enter(initialId: 'a');
  expect(ctrl.active, isTrue);
  expect(ctrl.selectedIds, {'a'});
  expect(ctrl.isSelected('a'), isTrue);
  expect(changes, 1);

  // toggle adds and removes
  ctrl.toggle('b');
  expect(ctrl.selectedIds, {'a', 'b'});
  ctrl.toggle('a');
  expect(ctrl.selectedIds, {'b'});

  // busy blocks toggle and toggleAll
  ctrl.busy = true;
  ctrl.toggle('c');
  ctrl.toggleAll(const ['a', 'b', 'c']);
  expect(ctrl.selectedIds, {'b'});
  ctrl.busy = false;

  // external block blocks toggle and toggleAll
  blocked = true;
  ctrl.toggle('c');
  ctrl.toggleAll(const ['a', 'b', 'c']);
  expect(ctrl.selectedIds, {'b'});
}

Future<void> _testControllerBulkAndLifecycle(WidgetTester tester) async {
  var changes = 0;
  final ctrl = AdminSelectionController(
    onChanged: () => changes++,
    isMounted: () => true,
  );

  // toggleAll selects all visible, then deselects all visible
  ctrl.enter(initialId: 'b');
  ctrl.toggleAll(const ['a', 'b', 'c']);
  expect(ctrl.selectedIds, {'a', 'b', 'c'});
  expect(ctrl.activeSelectedIds(const ['b', 'c', 'd']), {'b', 'c'});
  ctrl.toggleAll(const ['a', 'b', 'c']);
  expect(ctrl.selectedIds, isEmpty);

  // reset clears state without notifying
  ctrl.enter(initialId: 'x');
  ctrl.busy = true;
  final beforeReset = changes;
  ctrl.reset();
  expect(ctrl.active, isFalse);
  expect(ctrl.selectedIds, isEmpty);
  expect(ctrl.busy, isFalse);
  expect(changes, beforeReset);

  // exit clears state and notifies
  ctrl.enter(initialId: 'y');
  final beforeExit = changes;
  ctrl.exit();
  expect(ctrl.active, isFalse);
  expect(ctrl.selectedIds, isEmpty);
  expect(changes, beforeExit + 1);

  // dispose before post-frame callback does not throw
  ctrl.enter(initialId: 'z');
  ctrl.dispose();
  await tester.pump();
}

Future<void> _testBulkSelectionShell(WidgetTester tester) async {
  var exited = false;
  final focusNode = FocusNode();
  addTearDown(focusNode.dispose);

  await tester.pumpWidget(_app(
    BulkSelectionShell(
      active: true,
      onExit: () => exited = true,
      bar: Focus(
        focusNode: focusNode,
        autofocus: true,
        child: const SizedBox(key: Key('test-bar'), height: 48),
      ),
      child: const SizedBox(key: Key('test-child')),
    ),
  ));
  await tester.pump();

  expect(find.byKey(const Key('test-bar')), findsOneWidget);
  expect(find.byKey(const Key('test-child')), findsOneWidget);

  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pump();
  expect(exited, isTrue);
}

Future<void> _testAdminSearchField(WidgetTester tester) async {
  final controller = TextEditingController();
  addTearDown(controller.dispose);
  final seen = <String>[];

  await tester.pumpWidget(_app(
    StatefulBuilder(
      builder: (context, setState) => AdminSearchField(
        fieldKey: const Key('test-search'),
        clearButtonKey: const Key('test-search-clear'),
        controller: controller,
        onChanged: (v) {
          seen.add(v);
          setState(() {});
        },
      ),
    ),
  ));

  expect(find.byKey(const Key('test-search')), findsOneWidget);
  expect(find.byKey(const Key('test-search-clear')), findsNothing);

  await tester.enterText(find.byKey(const Key('test-search')), 'hello');
  await tester.pump();
  expect(find.byKey(const Key('test-search-clear')), findsOneWidget);
  expect(seen.last, 'hello');

  await tester.tap(find.byKey(const Key('test-search-clear')));
  await tester.pump();
  expect(controller.text, isEmpty);
  expect(find.byKey(const Key('test-search-clear')), findsNothing);
  expect(seen.last, '');
}

Future<void> _testControllerBusyExitAndLeaveSelection(WidgetTester tester) async {
  var changes = 0;
  var blocked = false;
  final ctrl = AdminSelectionController(
    onChanged: () => changes++,
    isMounted: () => true,
    isBlocked: () => blocked,
  );
  addTearDown(ctrl.dispose);

  // exit() while busy is a no-op (e.g. Escape during a pending bulk write).
  ctrl.enter(initialId: 'a');
  ctrl.busy = true;
  final beforeBlockedExit = changes;
  ctrl.exit();
  expect(ctrl.active, isTrue);
  expect(ctrl.selectedIds, {'a'});
  expect(ctrl.busy, isTrue);
  expect(changes, beforeBlockedExit);

  // leaveSelection() drops selection mode & IDs without clearing busy.
  ctrl.leaveSelection();
  expect(ctrl.active, isFalse);
  expect(ctrl.selectedIds, isEmpty);
  expect(ctrl.busy, isTrue);
  expect(changes, beforeBlockedExit);

  // enter() stays blocked while busy or externally blocked.
  ctrl.enter(initialId: 'b');
  expect(ctrl.active, isFalse);
  expect(ctrl.selectedIds, isEmpty);
  ctrl.busy = false;
  blocked = true;
  ctrl.enter(initialId: 'c');
  expect(ctrl.active, isFalse);
  expect(ctrl.selectedIds, isEmpty);

  // Once unblocked, enter() and exit() work normally again.
  blocked = false;
  ctrl.enter(initialId: 'c');
  expect(ctrl.active, isTrue);
  expect(ctrl.selectedIds, {'c'});
  ctrl.exit();
  expect(ctrl.active, isFalse);
}

void main() {
  setUp(registerAdminStrings);

  group('AdminSelectionController', () {
    testWidgets(
      'manages initial state, enter, toggle, and busy/blocked guards',
      _testControllerToggleAndGuards,
    );
    testWidgets(
      'handles toggleAll, activeSelectedIds, reset, exit, and dispose',
      _testControllerBulkAndLifecycle,
    );
    testWidgets(
      'exit() ignores busy, leaveSelection() preserves busy, and enter() respects busy/blocked',
      _testControllerBusyExitAndLeaveSelection,
    );
  });

  testWidgets(
    'BulkSelectionShell binds Escape when active and renders bar above child',
    _testBulkSelectionShell,
  );
  testWidgets(
    'AdminSearchField preserves fieldKey, clearButtonKey, and clear behavior',
    _testAdminSearchField,
  );
}
