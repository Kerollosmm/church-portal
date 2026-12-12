import 'dart:io';

import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/main.dart'
    show ensureWebSemantics, resetWebSemanticsForTest, scheduleWebSemantics;
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    resetWebSemanticsForTest();
    ContentReady.resetForTest();
  });

  testWidgets('ensureWebSemantics enables semantics on web and no-ops off web', (tester) async {
    expect(ensureWebSemantics(isWeb: false), isNull);
    final handle = ensureWebSemantics(isWeb: true);
    expect(handle, isNotNull);
    try {
      expect(SemanticsBinding.instance.semanticsEnabled, isTrue);
    } finally {
      handle!.dispose();
    }
  });

  testWidgets('scheduleWebSemantics no-ops off web without enabling semantics', semanticsEnabled: false,
      (tester) async {
    ContentReady.resetForTest();
    expect(SemanticsBinding.instance.semanticsEnabled, isFalse);

    await scheduleWebSemantics(isWeb: false);
    expect(SemanticsBinding.instance.semanticsEnabled, isFalse);
  });

  testWidgets('scheduleWebSemantics defers activation until ContentReady.signal completes idle',
      semanticsEnabled: false, (tester) async {
    ContentReady.resetForTest();
    void Function()? pendingIdle;
    ContentReady.debugAfterIdleOverride = (cb) => pendingIdle = cb;

    try {
      expect(SemanticsBinding.instance.semanticsEnabled, isFalse);

      final scheduled = scheduleWebSemantics(isWeb: true);
      await tester.pump();
      expect(SemanticsBinding.instance.semanticsEnabled, isFalse);

      ContentReady.signal();
      await tester.pump();
      expect(pendingIdle, isNotNull);
      expect(SemanticsBinding.instance.semanticsEnabled, isFalse);

      pendingIdle!();
      await scheduled;
      expect(SemanticsBinding.instance.semanticsEnabled, isTrue);
    } finally {
      resetWebSemanticsForTest();
    }
  });

  test('_start schedules web semantics via ContentReady.whenIdle instead of enabling before runApp', () {
    final source = File('lib/main.dart').readAsStringSync();
    final startIdx = source.indexOf('Future<void> _start()');
    expect(startIdx, greaterThanOrEqualTo(0));
    final body = source.substring(startIdx);
    final initIdx = body.indexOf('WidgetsFlutterBinding.ensureInitialized();');
    final scheduleIdx = body.indexOf('scheduleWebSemantics()');
    expect(initIdx, greaterThan(0));
    expect(scheduleIdx, greaterThan(initIdx));
    expect(body, isNot(contains('ensureWebSemantics(')));

    final helperIdx = source.indexOf('Future<void> scheduleWebSemantics(');
    expect(helperIdx, greaterThanOrEqualTo(0));
    final helperBody = source.substring(helperIdx, startIdx);
    expect(helperBody, contains('ContentReady.whenIdle'));
    expect(helperBody, contains('ensureWebSemantics('));
  });
}
