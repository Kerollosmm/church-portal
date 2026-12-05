import 'dart:ui' show PointerDeviceKind;

import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/session_policy.dart';
import 'package:church_portal/ui/admin/unsaved_guard.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'admin_test_helpers.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('PR 3C: P1-13 session idle policy & remember me', () {
    test('SessionPolicy boundaries match 30-minute idle limit and 60-second warning', () {
      const policy = SessionPolicy();
      expect(policy.idleLimit, const Duration(minutes: 30));
      expect(policy.warnBefore, const Duration(seconds: 60));
      expect(policy.confirmTimeout, const Duration(seconds: 60));
      expect(policy.warnAt, const Duration(minutes: 29));
    });

    testWidgets('AdminLoginForm passes rememberMe state on sign in', (tester) async {
      bool? capturedRemember;
      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: AdminLoginForm(
            onSignIn: (email, password, {rememberMe = false}) async {
              capturedRemember = rememberMe;
            },
            onResetPassword: (_) async => true,
          ),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Default unticked
      final cb = tester.widget<CheckboxListTile>(find.byKey(const ValueKey('login-remember-me')));
      expect(cb.value, isFalse);

      await tester.enterText(find.byKey(const ValueKey('login-email')), 'a@church.org');
      await tester.enterText(find.byKey(const ValueKey('login-password')), 'secret123');
      await tester.tap(find.byKey(const ValueKey('login-submit')));
      await tester.pumpAndSettle();
      expect(capturedRemember, isFalse);

      // Ticked -> passes rememberMe: true
      await tester.tap(find.byKey(const ValueKey('login-remember-me')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('login-submit')));
      await tester.pumpAndSettle();
      expect(capturedRemember, isTrue);
    });

    testWidgets('AdminSessionGuard warns at warnAt, signs out at limit, resets on pointer/hover/key/button, preserves child state, and skips when disabled', (tester) async {
      final unsaved = UnsavedGuardRegistry();
      var signedOut = 0;

      Widget buildGuard({required bool enabled, Locale locale = const Locale('ar')}) => adminTestApp(
            Scaffold(
              body: AdminSessionGuard(
                enabled: enabled,
                unsaved: unsaved,
                onSignOut: () => signedOut++,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: const [
                    Text('Dashboard Content'),
                    TextField(key: ValueKey('guard-draft-input')),
                  ],
                ),
              ),
            ),
            locale: locale,
          );

      // 1. Enabled -> warns at 29m, preserves child TextField state, pointer/hover/key reset timer
      await tester.pumpWidget(buildGuard(enabled: true));
      await tester.enterText(find.byKey(const ValueKey('guard-draft-input')), 'draft note');
      await tester.pump(const Duration(minutes: 28, seconds: 59));
      expect(find.byKey(const ValueKey('session-idle-warning')), findsNothing);
      expect(signedOut, 0);

      await tester.pump(const Duration(seconds: 2)); // 29:01 idle
      expect(find.byKey(const ValueKey('session-idle-warning')), findsOneWidget);
      // Child TextField text is preserved across warning mount
      expect(
        tester.widget<EditableText>(find.descendant(of: find.byKey(const ValueKey('guard-draft-input')), matching: find.byType(EditableText))).controller.text,
        'draft note',
      );

      // Pointer hover (without mouse button pressed) resets timer & dismisses warning
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('Dashboard Content')));
      await tester.pump();
      expect(find.byKey(const ValueKey('session-idle-warning')), findsNothing);
      expect(
        tester.widget<EditableText>(find.descendant(of: find.byKey(const ValueKey('guard-draft-input')), matching: find.byType(EditableText))).controller.text,
        'draft note',
      );

      // Trigger warning again, then test tap reset
      await tester.pump(const Duration(minutes: 29));
      expect(find.byKey(const ValueKey('session-idle-warning')), findsOneWidget);
      await tester.tap(find.text('Dashboard Content'));
      await tester.pump();
      expect(find.byKey(const ValueKey('session-idle-warning')), findsNothing);

      // Still signed in 20 minutes after tap (because clock reset)
      await tester.pump(const Duration(minutes: 20));
      expect(find.byKey(const ValueKey('session-idle-warning')), findsNothing);
      expect(signedOut, 0);

      // Advance remaining 9m to trigger warning again, then test key reset
      await tester.pump(const Duration(minutes: 9));
      expect(find.byKey(const ValueKey('session-idle-warning')), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(find.byKey(const ValueKey('session-idle-warning')), findsNothing);

      // Advance to warning again, tap Stay Signed In button
      await tester.pump(const Duration(minutes: 29));
      expect(find.byKey(const ValueKey('session-idle-warning')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('session-stay-btn')));
      await tester.pump();
      expect(find.byKey(const ValueKey('session-idle-warning')), findsNothing);
      expect(signedOut, 0);

      // Now let it hit full 30 minutes idle -> signs out
      await tester.pump(const Duration(minutes: 30));
      expect(signedOut, 1);

      // 2. Disabled (Remember me ticked) -> past 30 minutes does not warn or sign out
      signedOut = 0;
      await tester.pumpWidget(buildGuard(enabled: false));
      await tester.pump(const Duration(minutes: 45));
      expect(find.byKey(const ValueKey('session-idle-warning')), findsNothing);
      expect(signedOut, 0);
    });

    testWidgets('AdminSessionGuard asks before signing out when form is dirty and warning fits 320px at 200%', (tester) async {
      tester.view.physicalSize = const Size(320, 600);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final unsaved = UnsavedGuardRegistry()..register('doc-1');
      var signedOut = 0;

      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: AdminSessionGuard(
            enabled: true,
            unsaved: unsaved,
            onSignOut: () => signedOut++,
            child: const Center(child: Text('Dirty Form')),
          ),
        ),
        locale: const Locale('ar'),
      ));

      // Trigger warning at 320px x 200% and verify zero overflow
      await tester.pump(const Duration(minutes: 29));
      expect(find.byKey(const ValueKey('session-idle-warning')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Advance past 30m limit -> shows unsaved edits confirmation instead of signing out immediately
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(signedOut, 0);
      expect(find.text('متابعة التعديل'), findsOneWidget);

      // Choosing «متابعة التعديل» keeps user signed in and resets timer
      await tester.tap(find.text('متابعة التعديل'));
      await tester.pumpAndSettle();
      expect(signedOut, 0);

      // Let 30m elapse again and choose «تجاهل» -> signs out
      await tester.pump(const Duration(minutes: 30));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تجاهل'));
      await tester.pumpAndSettle();
      expect(signedOut, 1);
    });

    testWidgets('AdminSessionGuard auto-signs out after 60s when dirty discard dialog goes unanswered', (tester) async {
      final unsaved = UnsavedGuardRegistry()..register('doc-1');
      var signedOut = 0;

      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: AdminSessionGuard(
            enabled: true,
            unsaved: unsaved,
            onSignOut: () => signedOut++,
            child: const Center(child: Text('Dirty Form')),
          ),
        ),
        locale: const Locale('ar'),
      ));

      await tester.pump(const Duration(minutes: 30));
      await tester.pumpAndSettle();
      expect(signedOut, 0);
      expect(find.text('متابعة التعديل'), findsOneWidget);

      // Still waiting before 60s elapses
      await tester.pump(const Duration(seconds: 58));
      expect(signedOut, 0);
      expect(find.text('متابعة التعديل'), findsOneWidget);

      // At 60s unanswered, dialog is dismissed and sign-out fires
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(signedOut, 1);
      expect(find.text('متابعة التعديل'), findsNothing);
    });

    testWidgets('AdminSessionGuard checks wall-clock elapsed on app resume across OS sleep', (tester) async {
      // 1. Clean session sleeping past idleLimit signs out immediately on resume
      var fakeNow = DateTime.utc(2026, 11, 28, 10, 0, 0);
      final cleanUnsaved = UnsavedGuardRegistry();
      var signedOut = 0;
      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: AdminSessionGuard(
            enabled: true,
            unsaved: cleanUnsaved,
            now: () => fakeNow,
            onSignOut: () => signedOut++,
            child: const Center(child: Text('Clean')),
          ),
        ),
        locale: const Locale('ar'),
      ));

      fakeNow = fakeNow.add(const Duration(minutes: 31));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(signedOut, 1);

      // 2. Sleeping into warning window shows warning with remaining seconds and signs out on remaining timer
      fakeNow = DateTime.utc(2026, 11, 28, 11, 0, 0);
      signedOut = 0;
      await tester.pumpWidget(KeyedSubtree(
        key: const ValueKey('guard-warn-resume'),
        child: adminTestApp(
          Scaffold(
            body: AdminSessionGuard(
              enabled: true,
              unsaved: cleanUnsaved,
              now: () => fakeNow,
              onSignOut: () => signedOut++,
              child: const Center(child: Text('Warn')),
            ),
          ),
          locale: const Locale('ar'),
        ),
      ));

      fakeNow = fakeNow.add(const Duration(minutes: 29, seconds: 20));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.byKey(const ValueKey('session-idle-warning')), findsOneWidget);
      expect(find.textContaining('٤٠'), findsOneWidget);
      expect(signedOut, 0);

      await tester.pump(const Duration(seconds: 40));
      expect(signedOut, 1);

      // 3. Dirty session sleeping past idleLimit opens discard dialog, then sleeping past confirmTimeout signs out on resume
      fakeNow = DateTime.utc(2026, 11, 28, 12, 0, 0);
      final dirtyUnsaved = UnsavedGuardRegistry()..register('doc-2');
      signedOut = 0;
      await tester.pumpWidget(KeyedSubtree(
        key: const ValueKey('guard-dirty-resume'),
        child: adminTestApp(
          Scaffold(
            body: AdminSessionGuard(
              enabled: true,
              unsaved: dirtyUnsaved,
              now: () => fakeNow,
              onSignOut: () => signedOut++,
              child: const Center(child: Text('Dirty')),
            ),
          ),
          locale: const Locale('ar'),
        ),
      ));

      fakeNow = fakeNow.add(const Duration(minutes: 31));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(signedOut, 0);
      expect(find.text('متابعة التعديل'), findsOneWidget);

      fakeNow = fakeNow.add(const Duration(seconds: 61));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(signedOut, 1);
      expect(find.text('متابعة التعديل'), findsNothing);
    });
  });
}
