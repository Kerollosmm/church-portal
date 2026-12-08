import 'dart:async';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ignore_for_file: subtype_of_sealed_class

class _FakeAuth implements FirebaseAuth {
  final StreamController<User?> _controller = StreamController<User?>.broadcast();

  @override
  User? get currentUser => null;

  @override
  Stream<User?> authStateChanges() => _controller.stream;

  void emitUser(User? user) => _controller.add(user);

  Future<void> dispose() => _controller.close();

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

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('PR A: Admin login remember-me default & empty validation', () {
    testWidgets('AdminPage fresh login starts with rememberMe unchecked despite SharedPreferences', _testFreshRememberMeOff);
    testWidgets('empty submit shows per-field Arabic errors with zero Auth calls', _testArabicEmptyValidation);
    testWidgets('empty submit shows per-field English errors when locale is en', _testEnglishEmptyValidation);
    testWidgets('valid submit passes rememberMe false by default and true when ticked', _testRememberMeSubmit);
    testWidgets('empty field errors update when locale switches without re-submitting', _testLocaleSwitchTranslatesErrors);
  });
}
