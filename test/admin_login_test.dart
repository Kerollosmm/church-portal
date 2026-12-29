import 'dart:async';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_access.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ignore_for_file: subtype_of_sealed_class

class _FakeAuth implements FirebaseAuth {
  final StreamController<User?> _controller = StreamController<User?>.broadcast();
  bool hangSignIn = false;
  bool hangReset = false;
  int signInCalls = 0;
  Completer<UserCredential>? pendingSignIn;

  @override
  User? get currentUser => null;

  @override
  Stream<User?> authStateChanges() => _controller.stream;

  @override
  Future<UserCredential> signInWithEmailAndPassword({required String email, required String password}) {
    signInCalls++;
    if (hangSignIn) {
      pendingSignIn = Completer<UserCredential>();
      return pendingSignIn!.future;
    }
    return Future.value(_FakeUserCredential());
  }

  @override
  Future<void> signOut() => Future.value();

  @override
  Future<void> sendPasswordResetEmail({required String email, ActionCodeSettings? actionCodeSettings}) {
    if (hangReset) return Completer<void>().future;
    return Future.value();
  }

  void emitUser(User? user) => _controller.add(user);

  Future<void> dispose() => _controller.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeUserCredential implements UserCredential {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFirestore implements FirebaseFirestore {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _wrap(Widget child, {Locale locale = const Locale('ar')}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: child,
    );

typedef _SignInCb = Future<void> Function(String email, String password, {bool rememberMe});

Future<void> _pumpLoginForm(
  WidgetTester tester, {
  required _SignInCb onSignIn,
  Locale locale = const Locale('ar'),
}) async {
  await tester.pumpWidget(_wrap(
    Scaffold(
      body: AdminLoginForm(
        onSignIn: onSignIn,
        onResetPassword: (_) async => true,
      ),
    ),
    locale: locale,
  ));
  await tester.pumpAndSettle();
}

Future<void> _testFreshRememberMeOff(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({'admin_remember_me': true});
  final auth = _FakeAuth();
  addTearDown(auth.dispose);
  final repo = AdminRepository(_FakeFirestore(), auth);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [adminRepositoryProvider.overrideWithValue(repo)],
      child: _wrap(const AdminPage()),
    ),
  );
  await tester.pump();
  auth.emitUser(null);
  await tester.pumpAndSettle();

  final cb = tester.widget<CheckboxListTile>(find.byKey(const ValueKey('login-remember-me')));
  expect(cb.value, isFalse);
}

Future<void> _testArabicEmptyValidation(WidgetTester tester) async {
  var calls = 0;
  await _pumpLoginForm(tester, onSignIn: (e, p, {rememberMe = false}) async => calls++);

  await tester.tap(find.byKey(const ValueKey('login-submit')));
  await tester.pumpAndSettle();
  expect(calls, 0);
  expect(find.text('أدخل البريد الإلكتروني'), findsOneWidget);
  expect(find.text('أدخل كلمة المرور'), findsOneWidget);

  await tester.enterText(find.byKey(const ValueKey('login-email')), '   ');
  await tester.enterText(find.byKey(const ValueKey('login-password')), 'secret123');
  await tester.tap(find.byKey(const ValueKey('login-submit')));
  await tester.pumpAndSettle();
  expect(calls, 0);
  expect(find.text('أدخل البريد الإلكتروني'), findsOneWidget);
  expect(find.text('أدخل كلمة المرور'), findsNothing);

  await tester.enterText(find.byKey(const ValueKey('login-email')), 'a@church.org');
  await tester.enterText(find.byKey(const ValueKey('login-password')), '');
  await tester.tap(find.byKey(const ValueKey('login-submit')));
  await tester.pumpAndSettle();
  expect(calls, 0);
  expect(find.text('أدخل البريد الإلكتروني'), findsNothing);
  expect(find.text('أدخل كلمة المرور'), findsOneWidget);
}

Future<void> _testEnglishEmptyValidation(WidgetTester tester) async {
  var calls = 0;
  await _pumpLoginForm(
    tester,
    locale: const Locale('en'),
    onSignIn: (e, p, {rememberMe = false}) async => calls++,
  );

  await tester.tap(find.byKey(const ValueKey('login-submit')));
  await tester.pumpAndSettle();
  expect(calls, 0);
  expect(find.text('Enter your email'), findsOneWidget);
  expect(find.text('Enter your password'), findsOneWidget);
}

Future<void> _testRememberMeSubmit(WidgetTester tester) async {
  final recorded = <bool>[];
  await _pumpLoginForm(tester, onSignIn: (e, p, {rememberMe = false}) async => recorded.add(rememberMe));

  await tester.enterText(find.byKey(const ValueKey('login-email')), 'a@church.org');
  await tester.enterText(find.byKey(const ValueKey('login-password')), 'secret123');
  await tester.tap(find.byKey(const ValueKey('login-submit')));
  await tester.pumpAndSettle();
  expect(recorded, [false]);

  await tester.tap(find.byKey(const ValueKey('login-remember-me')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('login-submit')));
  await tester.pumpAndSettle();
  expect(recorded, [false, true]);
}

Future<void> _testLocaleSwitchTranslatesErrors(WidgetTester tester) async {
  Future<void> signIn(String e, String p, {rememberMe = false}) async {}
  Widget form(Locale locale) => _wrap(
        Scaffold(body: AdminLoginForm(onSignIn: signIn, onResetPassword: (_) async => true)),
        locale: locale,
      );

  await tester.pumpWidget(form(const Locale('ar')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('login-submit')));
  await tester.pumpAndSettle();
  expect(find.text('أدخل البريد الإلكتروني'), findsOneWidget);
  expect(find.text('أدخل كلمة المرور'), findsOneWidget);

  await tester.pumpWidget(form(const Locale('en')));
  await tester.pumpAndSettle();
  expect(find.text('Enter your email'), findsOneWidget);
  expect(find.text('Enter your password'), findsOneWidget);
}

void _expectControlsEnabled(WidgetTester tester, {required bool enabled}) {
  final submit = tester.widget<FilledButton>(find.byKey(const ValueKey('login-submit')));
  final remember = tester.widget<CheckboxListTile>(find.byKey(const ValueKey('login-remember-me')));
  final forgot = tester.widget<TextButton>(find.byType(TextButton));
  expect(submit.onPressed != null, enabled);
  expect(remember.onChanged != null, enabled);
  expect(forgot.onPressed != null, enabled);
}

Future<void> _testSignInTimeoutRecovery(WidgetTester tester) async {
  for (final (locale, expectedErr) in [
    (const Locale('ar'), adminStrings['adminAuthErrNetwork']![0]),
    (const Locale('en'), adminStrings['adminAuthErrNetwork']![1]),
  ]) {
    final auth = _FakeAuth()..hangSignIn = true;
    addTearDown(auth.dispose);
    final repo = AdminRepository(_FakeFirestore(), auth, authTimeout: const Duration(seconds: 2));

    await _pumpLoginForm(tester, locale: locale, onSignIn: repo.signInWithPersistence);
    await tester.enterText(find.byKey(const ValueKey('login-email')), 'a@church.org');
    await tester.enterText(find.byKey(const ValueKey('login-password')), 'secret123');
    await tester.tap(find.byKey(const ValueKey('login-submit')));
    await tester.pump();

    _expectControlsEnabled(tester, enabled: false);

    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    _expectControlsEnabled(tester, enabled: true);
    expect(find.text(expectedErr), findsOneWidget);

    // Retry after timeout waits for the stale attempt to settle, then succeeds.
    auth.hangSignIn = false;
    await tester.tap(find.byKey(const ValueKey('login-submit')));
    await tester.pump();
    auth.pendingSignIn!.completeError(FirebaseAuthException(code: 'network-request-failed'));
    await tester.pumpAndSettle();
    expect(auth.signInCalls, 2);
    expect(find.text(expectedErr), findsNothing);
  }
}

Future<void> _testPersistenceTimeoutUnlocksForm(WidgetTester tester) async {
  await _pumpLoginForm(
    tester,
    locale: const Locale('en'),
    onSignIn: (e, p, {rememberMe = false}) async {
      await setSafeAuthPersistence(
        (_) => Completer<void>().future,
        rememberMe: rememberMe,
        timeout: const Duration(seconds: 1),
      );
    },
  );
  await tester.enterText(find.byKey(const ValueKey('login-email')), 'a@church.org');
  await tester.enterText(find.byKey(const ValueKey('login-password')), 'secret123');
  await tester.tap(find.byKey(const ValueKey('login-submit')));
  await tester.pump();

  _expectControlsEnabled(tester, enabled: false);

  await tester.pump(const Duration(seconds: 2));
  await tester.pumpAndSettle();

  _expectControlsEnabled(tester, enabled: true);
  expect(find.text(adminStrings['adminAuthErrNetwork']![1]), findsOneWidget);
}

Future<void> _testResetPasswordTimeoutRecovery(WidgetTester tester) async {
  for (final (locale, expectedErr) in [
    (const Locale('ar'), adminStrings['adminAuthErrNetwork']![0]),
    (const Locale('en'), adminStrings['adminAuthErrNetwork']![1]),
  ]) {
    final auth = _FakeAuth()..hangReset = true;
    addTearDown(auth.dispose);
    final repo = AdminRepository(_FakeFirestore(), auth, authTimeout: const Duration(seconds: 2));

    await tester.pumpWidget(_wrap(
      Scaffold(
        body: AdminLoginForm(
          onSignIn: repo.signInWithPersistence,
          onResetPassword: (email) async {
            await repo.sendPasswordResetEmail(email);
            return true;
          },
        ),
      ),
      locale: locale,
    ));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('login-email')), 'a@church.org');
    await tester.tap(find.byType(TextButton));
    await tester.pump();

    _expectControlsEnabled(tester, enabled: false);

    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    _expectControlsEnabled(tester, enabled: true);
    expect(find.text(expectedErr), findsOneWidget);
  }
}

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
    registerAdminStrings();
  });

  group('PR A: Admin login remember-me default & empty validation', () {
    testWidgets('AdminPage fresh login starts with rememberMe unchecked despite SharedPreferences', _testFreshRememberMeOff);
    testWidgets('empty submit shows per-field Arabic errors with zero Auth calls', _testArabicEmptyValidation);
    testWidgets('empty submit shows per-field English errors when locale is en', _testEnglishEmptyValidation);
    testWidgets('valid submit passes rememberMe false by default and true when ticked', _testRememberMeSubmit);
    testWidgets('empty field errors update when locale switches without re-submitting', _testLocaleSwitchTranslatesErrors);
  });

  group('AdminLoginForm auth timeout recovery & control unlock', () {
    testWidgets('hung signIn times out, unlocks controls, shows AR/EN network error, and allows retry', _testSignInTimeoutRecovery);
    testWidgets('hung setSafeAuthPersistence times out, unlocks controls, and shows network error', _testPersistenceTimeoutUnlocksForm);
    testWidgets('hung password reset times out, unlocks controls, and shows AR/EN network error', _testResetPasswordTimeoutRecovery);
  });
}
