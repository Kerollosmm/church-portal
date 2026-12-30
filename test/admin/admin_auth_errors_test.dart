import 'dart:async';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/error_privacy.dart';
import 'package:church_portal/ui/admin/admin_access.dart';
import 'package:church_portal/ui/admin/admin_auth_errors.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/admin_validators.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

Widget _app(Widget child, {Locale locale = const Locale('ar'), double textScale = 1.0}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      builder: (context, w) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: w!,
      ),
      home: child,
    );

void _expectKinds(
  AdminAuthErrorKind? Function(Object error) classify,
  List<(Object error, AdminAuthErrorKind? expected, String label)> cases,
) {
  for (final (err, expected, label) in cases) {
    expect(classify(err), expected, reason: label);
  }
}

void _expectScrubbed(
  String text, {
  required List<String> forbidden,
  required List<String> required,
}) {
  for (final secret in forbidden) {
    expect(text, isNot(contains(secret)));
  }
  for (final token in required) {
    expect(text, contains(token));
  }
}

Finder _liveRegionAncestor(String text) => find.ancestor(
      of: find.text(text),
      matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.liveRegion == true),
    );

String _authLabel(AdminAuthErrorKind kind, {required bool isAr}) =>
    adminStrings[adminAuthErrorStringKey(kind)]![isAr ? 0 : 1];

Future<void> _submitLogin(WidgetTester tester, String email, String password) async {
  await tester.enterText(find.byKey(const ValueKey('login-email')), email);
  await tester.enterText(find.byKey(const ValueKey('login-password')), password);
  await tester.ensureVisible(find.byKey(const ValueKey('login-submit')));
  await tester.tap(find.byKey(const ValueKey('login-submit')));
  await tester.pumpAndSettle();
}

void _testSignInMfaAndCredentials() {
  final credentialCodes = [
    'invalid-credential',
    'wrong-password',
    'user-not-found',
    'INVALID_LOGIN_CREDENTIALS',
    'user-disabled',
  ];
  _expectKinds(classifySignInError, [
    (FirebaseAuthException(code: 'multi-factor-auth-required'), AdminAuthErrorKind.mfaRequired, 'mfa'),
    for (final c in credentialCodes) (FirebaseAuthException(code: c), AdminAuthErrorKind.invalidCredentials, c),
  ]);
  final disabledKey = adminAuthErrorStringKey(classifySignInError(FirebaseAuthException(code: 'user-disabled')));
  expect(disabledKey, adminAuthErrorStringKey(classifySignInError(FirebaseAuthException(code: 'invalid-credential'))));
  expect(disabledKey, adminAuthErrorStringKey(classifySignInError(FirebaseAuthException(code: 'user-not-found'))));
}

void _testCommonAuthMappings() {
  final sharedCases = [
    (FirebaseAuthException(code: 'invalid-email'), AdminAuthErrorKind.invalidEmail, 'invalid-email'),
    (FirebaseAuthException(code: 'too-many-requests'), AdminAuthErrorKind.tooManyRequests, 'too-many-requests'),
    (FirebaseAuthException(code: 'network-request-failed'), AdminAuthErrorKind.network, 'network'),
    (TimeoutException('timed out'), AdminAuthErrorKind.network, 'timeout'),
    (FirebaseAuthException(code: 'internal-error'), AdminAuthErrorKind.unknown, 'internal-error'),
    (StateError('boom'), AdminAuthErrorKind.unknown, 'non-firebase'),
  ];
  _expectKinds(classifySignInError, sharedCases);
  _expectKinds(classifyResetPasswordError, [
    (FirebaseAuthException(code: 'user-not-found'), null, 'user-not-found'),
    ...sharedCases,
  ]);
}

void _testAdminAuthStringsComplete() {
  final easternDigits = RegExp(r'[\u0660-\u0669]');
  for (final kind in AdminAuthErrorKind.values) {
    final key = adminAuthErrorStringKey(kind);
    final pair = adminStrings[key];
    expect(pair, isNotNull, reason: 'Missing adminStrings key: $key');
    expect(pair!.map((s) => s.trim().isNotEmpty).toList(), [true, true], reason: key);
    expect(easternDigits.hasMatch(pair[0]), isFalse, reason: 'Eastern digits in $key');
  }
}

void _testEmailValidation() {
  const invalid = ['', '   ', 'a@', '@b.c', 'a@b', 'a b@c.d', 'a@b .c', 'a@b.'];
  const valid = ['a@b.c', 'admin@church.org', '  user.name+1@sub.church.eg  '];
  expect(invalid.where(isValidAdminEmail), isEmpty);
  expect(valid.every(isValidAdminEmail), isTrue);
}

void _testFormatAdminErrorScrub() {
  final firebaseErr = FirebaseException(
    plugin: 'cloud_firestore',
    code: 'internal',
    message: 'failed for admin@church.org Bearer secret.jwt.token +201234567890',
  );
  final fbFormatted = formatAdminError(firebaseErr, isAr: false);
  expect(fbFormatted, adminStrings['adminErrGeneric']![1]);
  _expectScrubbed(
    fbFormatted,
    forbidden: const ['[internal]', 'admin@church.org', 'secret.jwt.token', '201234567890'],
    required: const [],
  );
}

void _testFallbackErrorScrub() {
  final err = StateError(
    'oops user@example.com token=abcdefghijklmnopqrstuvwxyz012345 https://example.com/a?secret=xyz',
  );
  final formatted = formatAdminError(err, isAr: true);
  expect(formatted, adminStrings['adminErrGeneric']![0]);
  _expectScrubbed(
    formatted,
    forbidden: const ['user@example.com', 'abcdefghijklmnopqrstuvwxyz012345', 'secret=xyz', 'StateError'],
    required: const [],
  );
}

Future<void> _testLiveLocaleAndLiveRegion(WidgetTester tester) async {
  Future<void> failNetwork(String e, String p, {bool rememberMe = false}) async {
    throw FirebaseAuthException(code: 'network-request-failed');
  }

  Widget buildForm(Locale locale) => _app(
        Scaffold(body: AdminLoginForm(onSignIn: failNetwork, onResetPassword: (_) async => true)),
        locale: locale,
      );

  await tester.pumpWidget(buildForm(const Locale('ar')));
  await tester.pumpAndSettle();
  await _submitLogin(tester, 'admin@church.org', 'secret123');

  final arText = _authLabel(AdminAuthErrorKind.network, isAr: true);
  final enText = _authLabel(AdminAuthErrorKind.network, isAr: false);
  expect(find.text(arText), findsOneWidget);
  expect(_liveRegionAncestor(arText), findsOneWidget);

  await tester.pumpWidget(buildForm(const Locale('en')));
  await tester.pumpAndSettle();
  expect([find.text(arText).evaluate().length, find.text(enText).evaluate().length], [0, 1]);
}

Future<void> _testMalformedEmailBlocked(WidgetTester tester) async {
  var calls = 0;
  await tester.pumpWidget(_app(
    Scaffold(
      body: AdminLoginForm(
        onSignIn: (e, p, {bool rememberMe = false}) async => calls++,
        onResetPassword: (_) async => true,
      ),
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();
  await _submitLogin(tester, 'a@', 'secret123');

  expect(calls, 0);
  expect(find.text(_authLabel(AdminAuthErrorKind.invalidEmail, isAr: false)), findsOneWidget);
}

Future<void> _testResetBehavior(
  WidgetTester tester, {
  required String signInCode,
  required String resetCode,
  required String expectedNotice,
}) async {
  await tester.pumpWidget(_app(
    Scaffold(
      body: AdminLoginForm(
        onSignIn: (e, p, {bool rememberMe = false}) async {
          throw FirebaseAuthException(code: signInCode);
        },
        onResetPassword: (_) async {
          throw FirebaseAuthException(code: resetCode);
        },
      ),
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();
  await _submitLogin(tester, 'admin@church.org', 'badpass');

  final credError = _authLabel(AdminAuthErrorKind.invalidCredentials, isAr: false);
  expect(find.text(credError), findsOneWidget);

  await tester.tap(find.text(adminStrings['forgotPassword']![1]));
  await tester.pumpAndSettle();

  expect([find.text(credError).evaluate().length, find.text(expectedNotice).evaluate().length], [0, 1]);
}

Future<void> _testResponsiveErrorWrap(WidgetTester tester) async {
  addTearDown(tester.view.reset);
  for (final (width, locale) in [
    (320.0, const Locale('ar')),
    (400.0, const Locale('en')),
    (1400.0, const Locale('ar')),
  ]) {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1.0;

    await tester.pumpWidget(_app(
      Scaffold(
        body: AdminLoginForm(
          onSignIn: (e, p, {bool rememberMe = false}) async {
            throw FirebaseAuthException(code: 'multi-factor-auth-required');
          },
          onResetPassword: (_) async => true,
        ),
      ),
      locale: locale,
      textScale: 2.0,
    ));
    await tester.pumpAndSettle();
    await _submitLogin(tester, 'admin@church.org', 'secret123');

    expect(tester.takeException(), isNull, reason: 'Overflow at width=$width locale=$locale');
    final expected = _authLabel(AdminAuthErrorKind.mfaRequired, isAr: locale.languageCode == 'ar');
    expect(find.text(expected), findsOneWidget);
  }
}

Future<void> _testGateStreamErrorAndDedupe(WidgetTester tester) async {
  final captures = <(Object, StackTrace?, Map<String, String>)>[];
  final prevSink = ErrorReporting.debugSink;
  ErrorReporting.debugSink = (e, st, tags) => captures.add((e, st, tags));
  addTearDown(() => ErrorReporting.debugSink = prevSink);

  final repo = TestAdminBackend();
  final err = FirebaseException(
    plugin: 'cloud_firestore',
    code: 'internal',
    message: 'blocked admin@church.org token=secret123456789012345678901234',
  );
  var opens = 0;
  Stream<AdminAccess> watchAccess() {
    opens++;
    return Stream<AdminAccess>.error(err);
  }

  Widget buildGate(Locale locale) => ProviderScope(
        child: _app(
          AdminCheckGate(
            repo: repo,
            uid: 'u-err',
            email: 'admin@church.org',
            watchAccess: watchAccess,
            rememberMe: false,
            onSignOut: () {},
          ),
          locale: locale,
        ),
      );

  await tester.pumpWidget(buildGate(const Locale('en')));
  await tester.pumpAndSettle();

  final detail = formatAdminError(err, isAr: false);
  expect(detail, adminStrings['adminErrGeneric']![1]);
  _expectScrubbed(
    detail,
    forbidden: const ['[internal]', 'admin@church.org', 'secret123456789012345678901234'],
    required: const [],
  );
  expect([find.textContaining('Could not verify permissions').evaluate().length, find.text(detail).evaluate().length], [1, 1]);
  expect(_liveRegionAncestor(detail), findsOneWidget);

  final tags = captures.single.$3;
  expect([captures.length, tags['section'], tags['source'], tags.keys.every(allowedTags.contains)], [1, 'admin_auth', 'access_stream', true]);

  await tester.pumpWidget(buildGate(const Locale('ar')));
  await tester.pumpAndSettle();
  expect(captures.length, 1);

  await tester.tap(find.byType(FilledButton));
  await tester.pumpAndSettle();
  expect([opens, captures.length], [2, 2]);
}

Future<void> _testGateLoadError(WidgetTester tester) async {
  final captures = <(Object, StackTrace?, Map<String, String>)>[];
  final prevSink = ErrorReporting.debugSink;
  ErrorReporting.debugSink = (e, st, tags) => captures.add((e, st, tags));
  addTearDown(() => ErrorReporting.debugSink = prevSink);

  final repo = TestAdminBackend();
  final err = FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
  final ctrl = StreamController<AdminAccess>.broadcast();
  addTearDown(ctrl.close);

  await tester.pumpWidget(ProviderScope(
    child: _app(
      AdminCheckGate(
        repo: repo,
        uid: 'u-load-err',
        email: 'admin@church.org',
        loadAccess: () async => throw err,
        watchAccess: () => ctrl.stream,
        rememberMe: false,
        onSignOut: () {},
      ),
      locale: const Locale('en'),
    ),
  ));
  await tester.pumpAndSettle();

  expect(find.text(formatAdminError(err, isAr: false)), findsOneWidget);
  expect([captures.length, captures.single.$3['section'], captures.single.$3['source']], [1, 'admin_auth', 'access_check']);
}

Future<void> _testGateLongErrorScrolls(WidgetTester tester) async {
  tester.view.physicalSize = const Size(320, 420);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final longErr = StateError(List.filled(60, 'diagnostic detail line').join(' '));
  final repo = TestAdminBackend();
  await tester.pumpWidget(ProviderScope(
    child: _app(
      AdminCheckGate(
        repo: repo,
        uid: 'u-long-err',
        email: 'admin@church.org',
        watchAccess: () => Stream<AdminAccess>.error(longErr),
        rememberMe: false,
        onSignOut: () {},
      ),
      locale: const Locale('en'),
    ),
  ));
  await tester.pumpAndSettle();

  expect(tester.takeException(), isNull);
  expect(find.byType(SingleChildScrollView), findsOneWidget);
  await tester.ensureVisible(find.text('Retry'));
  expect(find.text('Retry'), findsOneWidget);
}

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
    registerAdminStrings();
  });

  group('admin_auth_errors classifiers & validation', () {
    test('sign-in MFA & collapsed credential errors', _testSignInMfaAndCredentials);
    test('sign-in & password-reset shared mappings', _testCommonAuthMappings);
    test('every AdminAuthErrorKind has AR/EN copy without Eastern digits', _testAdminAuthStringsComplete);
    test('isValidAdminEmail rejects malformed and accepts trimmed valid emails', _testEmailValidation);
  });

  group('formatAdminError scrubbing', () {
    test('scrubs unmapped FirebaseException.message', _testFormatAdminErrorScrub);
    test('scrubs arbitrary fallback errors', _testFallbackErrorScrub);
  });

  group('AdminLoginForm', () {
    testWidgets('live locale switch & Semantics(liveRegion: true)', _testLiveLocaleAndLiveRegion);
    testWidgets('rejects malformed email before calling onSignIn', _testMalformedEmailBlocked);
    testWidgets(
      'resetPassword clears stale error and treats user-not-found as silent success',
      (t) => _testResetBehavior(
        t,
        signInCode: 'wrong-password',
        resetCode: 'user-not-found',
        expectedNotice: adminStrings['resetSent']![1],
      ),
    );
    testWidgets(
      'resetPassword clears stale error and surfaces too-many-requests',
      (t) => _testResetBehavior(
        t,
        signInCode: 'user-disabled',
        resetCode: 'too-many-requests',
        expectedNotice: _authLabel(AdminAuthErrorKind.tooManyRequests, isAr: false),
      ),
    );
    testWidgets('wraps cleanly at 320, 400, 1400 px RTL/LTR and 200% scale', _testResponsiveErrorWrap);
  });

  group('AdminCheckGate._errorScreen', () {
    testWidgets('renders scrubbed stream error and deduplicates capture', _testGateStreamErrorAndDedupe);
    testWidgets('renders scrubbed loadAccess error and captures once', _testGateLoadError);
    testWidgets('scrolls long error messages so Retry stays reachable', _testGateLongErrorScrolls);
  });
}
