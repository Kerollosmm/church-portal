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

void main() {
  setUp(registerAdminStrings);

  group('AdminSelectionController', () {
    testWidgets('enter, toggle, toggleAll, activeSelectedIds, exit, reset, and dispose', (tester) async {
      var changes = 0;
      var blocked = false;
      final ctrl = AdminSelectionController(
        onChanged: () => changes++,
        isMounted: () => true,
        isBlocked: () => blocked,
      );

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
      blocked = false;

      // toggleAll selects all visible, then deselects all visible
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
    });

    testWidgets('BulkSelectionShell binds Escape when active and renders bar above child', (tester) async {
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
    });

    testWidgets('AdminSearchField preserves fieldKey, clearButtonKey, and clear behavior', (tester) async {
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
    });
  });
}
