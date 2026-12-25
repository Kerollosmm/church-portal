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

void _registerClassifierTests() {
  group('classifySignInError', () {
    test('maps multi-factor-auth-required to mfaRequired', () {
      expect(
        classifySignInError(FirebaseAuthException(code: 'multi-factor-auth-required')),
        AdminAuthErrorKind.mfaRequired,
      );
    });

    test('collapses credential failures and user-disabled into invalidCredentials', () {
      for (final code in [
        'invalid-credential',
        'wrong-password',
        'user-not-found',
        'INVALID_LOGIN_CREDENTIALS',
        'user-disabled',
      ]) {
        expect(
          classifySignInError(FirebaseAuthException(code: code)),
          AdminAuthErrorKind.invalidCredentials,
          reason: code,
        );
      }
      final disabledKey = adminAuthErrorStringKey(
        classifySignInError(FirebaseAuthException(code: 'user-disabled')),
      );
      final invalidKey = adminAuthErrorStringKey(
        classifySignInError(FirebaseAuthException(code: 'invalid-credential')),
      );
      final notFoundKey = adminAuthErrorStringKey(
        classifySignInError(FirebaseAuthException(code: 'user-not-found')),
      );
      expect(disabledKey, invalidKey);
      expect(disabledKey, notFoundKey);
    });

    test('maps invalid-email, too-many-requests, network, and fallback errors', () {
      expect(
        classifySignInError(FirebaseAuthException(code: 'invalid-email')),
        AdminAuthErrorKind.invalidEmail,
      );
      expect(
        classifySignInError(FirebaseAuthException(code: 'too-many-requests')),
        AdminAuthErrorKind.tooManyRequests,
      );
      expect(
        classifySignInError(FirebaseAuthException(code: 'network-request-failed')),
        AdminAuthErrorKind.network,
      );
      expect(
        classifySignInError(FirebaseAuthException(code: 'internal-error')),
        AdminAuthErrorKind.unknown,
      );
      expect(classifySignInError(StateError('boom')), AdminAuthErrorKind.unknown);
    });

    test('every AdminAuthErrorKind maps to a non-empty AR/EN string without Eastern Arabic digits', () {
      final easternDigits = RegExp(r'[\u0660-\u0669]');
      for (final kind in AdminAuthErrorKind.values) {
        final key = adminAuthErrorStringKey(kind);
        final pair = adminStrings[key];
        expect(pair, isNotNull, reason: 'Missing adminStrings key: $key');
        expect(pair!.length, 2, reason: 'Expected [ar, en] for $key');
        expect(pair[0].trim(), isNotEmpty, reason: 'Empty AR for $key');
        expect(pair[1].trim(), isNotEmpty, reason: 'Empty EN for $key');
        expect(easternDigits.hasMatch(pair[0]), isFalse, reason: 'Eastern digits in $key');
      }
    });
  });

  group('classifyResetPasswordError', () {
    test('returns null for user-not-found to prevent account enumeration', () {
      expect(
        classifyResetPasswordError(FirebaseAuthException(code: 'user-not-found')),
        isNull,
      );
    });

    test('distinguishes invalid-email, too-many-requests, network, and unknown', () {
      expect(
        classifyResetPasswordError(FirebaseAuthException(code: 'invalid-email')),
        AdminAuthErrorKind.invalidEmail,
      );
      expect(
        classifyResetPasswordError(FirebaseAuthException(code: 'too-many-requests')),
        AdminAuthErrorKind.tooManyRequests,
      );
      expect(
        classifyResetPasswordError(FirebaseAuthException(code: 'network-request-failed')),
        AdminAuthErrorKind.network,
      );
      expect(
        classifyResetPasswordError(FirebaseAuthException(code: 'internal-error')),
        AdminAuthErrorKind.unknown,
      );
      expect(classifyResetPasswordError(StateError('boom')), AdminAuthErrorKind.unknown);
    });
  });

  group('isValidAdminEmail', () {
    test('rejects malformed addresses and accepts valid trimmed addresses', () {
      for (final bad in ['', '   ', 'a@', '@b.c', 'a@b', 'a b@c.d', 'a@b .c', 'a@b.']) {
        expect(isValidAdminEmail(bad), isFalse, reason: 'Should reject "$bad"');
      }
      for (final good in ['a@b.c', 'admin@church.org', '  user.name+1@sub.church.eg  ']) {
        expect(isValidAdminEmail(good), isTrue, reason: 'Should accept "$good"');
      }
    });
  });
}

void _registerFormatAdminErrorScrubTests() {
  group('formatAdminError scrubbing', () {
    test('scrubs emails, tokens, and phone numbers from unmapped FirebaseException.message', () {
      final err = FirebaseException(
        plugin: 'cloud_firestore',
        code: 'internal',
        message: 'failed for admin@church.org Bearer secret.jwt.token +201234567890',
      );
      final formatted = formatAdminError(err, isAr: false);
      expect(formatted, startsWith('[internal] '));
      expect(formatted, isNot(contains('admin@church.org')));
      expect(formatted, isNot(contains('secret.jwt.token')));
      expect(formatted, isNot(contains('201234567890')));
      expect(formatted, contains('[email]'));
      expect(formatted, contains('Bearer [token]'));
      expect(formatted, contains('[number]'));
    });

    test('scrubs emails, tokens, and query strings from arbitrary fallback errors', () {
      final err = StateError(
        'oops user@example.com token=abcdefghijklmnopqrstuvwxyz012345 https://example.com/a?secret=xyz',
      );
      final formatted = formatAdminError(err, isAr: true);
      expect(formatted, isNot(contains('user@example.com')));
      expect(formatted, isNot(contains('abcdefghijklmnopqrstuvwxyz012345')));
      expect(formatted, isNot(contains('secret=xyz')));
      expect(formatted, contains('[email]'));
      expect(formatted, contains('[token]'));
    });
  });
}

void _registerLoginFormWidgetTests() {
  group('AdminLoginForm live locale, liveRegion, validation & reset', () {
    testWidgets('active error re-translates live on AR/EN toggle and has Semantics(liveRegion: true)', (tester) async {
      Future<void> failNetwork(String e, String p, {bool rememberMe = false}) async {
        throw FirebaseAuthException(code: 'network-request-failed');
      }

      Widget buildForm(Locale locale) => _app(
            Scaffold(body: AdminLoginForm(onSignIn: failNetwork, onResetPassword: (_) async => true)),
            locale: locale,
          );

      await tester.pumpWidget(buildForm(const Locale('ar')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('login-email')), 'admin@church.org');
      await tester.enterText(find.byKey(const ValueKey('login-password')), 'secret123');
      await tester.tap(find.byKey(const ValueKey('login-submit')));
      await tester.pumpAndSettle();

      final arText = adminStrings[adminAuthErrorStringKey(AdminAuthErrorKind.network)]![0];
      final enText = adminStrings[adminAuthErrorStringKey(AdminAuthErrorKind.network)]![1];
      expect(find.text(arText), findsOneWidget);

      final semanticsFinder = find.ancestor(
        of: find.text(arText),
        matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.liveRegion == true),
      );
      expect(semanticsFinder, findsOneWidget);

      await tester.pumpWidget(buildForm(const Locale('en')));
      await tester.pumpAndSettle();
      expect(find.text(arText), findsNothing);
      expect(find.text(enText), findsOneWidget);
    });

    testWidgets('sign-in validates malformed email without calling onSignIn', (tester) async {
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

      await tester.enterText(find.byKey(const ValueKey('login-email')), 'a@');
      await tester.enterText(find.byKey(const ValueKey('login-password')), 'secret123');
      await tester.tap(find.byKey(const ValueKey('login-submit')));
      await tester.pumpAndSettle();

      expect(calls, 0);
      expect(find.text(adminStrings[adminAuthErrorStringKey(AdminAuthErrorKind.invalidEmail)]![1]), findsOneWidget);
    });

    testWidgets('resetPassword clears stale sign-in error and treats user-not-found as silent success', (tester) async {
      await tester.pumpWidget(_app(
        Scaffold(
          body: AdminLoginForm(
            onSignIn: (e, p, {bool rememberMe = false}) async {
              throw FirebaseAuthException(code: 'wrong-password');
            },
            onResetPassword: (_) async {
              throw FirebaseAuthException(code: 'user-not-found');
            },
          ),
        ),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('login-email')), 'admin@church.org');
      await tester.enterText(find.byKey(const ValueKey('login-password')), 'badpass');
      await tester.tap(find.byKey(const ValueKey('login-submit')));
      await tester.pumpAndSettle();

      final credError = adminStrings[adminAuthErrorStringKey(AdminAuthErrorKind.invalidCredentials)]![1];
      expect(find.text(credError), findsOneWidget);

      await tester.tap(find.text(adminStrings['forgotPassword']![1]));
      await tester.pumpAndSettle();

      expect(find.text(credError), findsNothing);
      expect(find.text(adminStrings['resetSent']![1]), findsOneWidget);
    });

    testWidgets('resetPassword surfaces rate-limit error and clears stale sign-in error', (tester) async {
      await tester.pumpWidget(_app(
        Scaffold(
          body: AdminLoginForm(
            onSignIn: (e, p, {bool rememberMe = false}) async {
              throw FirebaseAuthException(code: 'user-disabled');
            },
            onResetPassword: (_) async {
              throw FirebaseAuthException(code: 'too-many-requests');
            },
          ),
        ),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('login-email')), 'admin@church.org');
      await tester.enterText(find.byKey(const ValueKey('login-password')), 'badpass');
      await tester.tap(find.byKey(const ValueKey('login-submit')));
      await tester.pumpAndSettle();

      final credError = adminStrings[adminAuthErrorStringKey(AdminAuthErrorKind.invalidCredentials)]![1];
      expect(find.text(credError), findsOneWidget);

      await tester.tap(find.text(adminStrings['forgotPassword']![1]));
      await tester.pumpAndSettle();

      final rateLimitError = adminStrings[adminAuthErrorStringKey(AdminAuthErrorKind.tooManyRequests)]![1];
      expect(find.text(credError), findsNothing);
      expect(find.text(rateLimitError), findsOneWidget);
    });

    testWidgets('error notice wraps cleanly at 320, 400, 1400 px RTL/LTR and 200% text scale', (tester) async {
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

        await tester.enterText(find.byKey(const ValueKey('login-email')), 'admin@church.org');
        await tester.enterText(find.byKey(const ValueKey('login-password')), 'secret123');
        await tester.ensureVisible(find.byKey(const ValueKey('login-submit')));
        await tester.tap(find.byKey(const ValueKey('login-submit')));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull, reason: 'Overflow at width=$width locale=$locale');
        final idx = locale.languageCode == 'ar' ? 0 : 1;
        expect(find.text(adminStrings[adminAuthErrorStringKey(AdminAuthErrorKind.mfaRequired)]![idx]), findsOneWidget);
      }
    });
  });
}

void _registerGateErrorScreenTests() {
  group('AdminCheckGate._errorScreen real error & deduplicated Sentry capture', () {
    testWidgets('renders scrubbed stream error inside liveRegion and captures once across rebuilds', (tester) async {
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

      Widget buildGate({Locale locale = const Locale('en')}) => ProviderScope(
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

      await tester.pumpWidget(buildGate());
      await tester.pumpAndSettle();

      final expectedDetail = formatAdminError(err, isAr: false);
      expect(find.textContaining('Could not verify permissions'), findsOneWidget);
      expect(find.text(expectedDetail), findsOneWidget);
      expect(expectedDetail, isNot(contains('admin@church.org')));
      expect(expectedDetail, isNot(contains('secret123456789012345678901234')));

      final liveRegion = find.ancestor(
        of: find.text(expectedDetail),
        matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.liveRegion == true),
      );
      expect(liveRegion, findsOneWidget);

      expect(captures.length, 1);
      expect(captures.single.$3['section'], 'admin_auth');
      expect(captures.single.$3['source'], 'access_stream');
      expect(captures.single.$3.keys.every(allowedTags.contains), isTrue);

      // Rebuild (including locale switch) without Retry: must NOT emit a duplicate capture.
      await tester.pumpWidget(buildGate(locale: const Locale('ar')));
      await tester.pumpAndSettle();
      expect(captures.length, 1);

      // Retry creates a new attempt: a fresh failure is captured once.
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(opens, 2);
      expect(captures.length, 2);
    });

    testWidgets('renders scrubbed loadAccess future error inside liveRegion and captures once', (tester) async {
      final captures = <(Object, StackTrace?, Map<String, String>)>[];
      final prevSink = ErrorReporting.debugSink;
      ErrorReporting.debugSink = (e, st, tags) => captures.add((e, st, tags));
      addTearDown(() => ErrorReporting.debugSink = prevSink);

      final repo = TestAdminBackend();
      final err = FirebaseException(
        plugin: 'cloud_firestore',
        code: 'unavailable',
      );
      final ctrl = StreamController<AdminAccess>.broadcast();
      addTearDown(ctrl.close);

      await tester.pumpWidget(
        ProviderScope(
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
        ),
      );
      await tester.pumpAndSettle();

      final expectedDetail = formatAdminError(err, isAr: false);
      expect(find.text(expectedDetail), findsOneWidget);
      expect(captures.length, 1);
      expect(captures.single.$3['section'], 'admin_auth');
      expect(captures.single.$3['source'], 'access_check');
    });
  });
}

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
    registerAdminStrings();
  });

  _registerClassifierTests();
  _registerFormatAdminErrorScrubTests();
  _registerLoginFormWidgetTests();
  _registerGateErrorScreenTests();
}
