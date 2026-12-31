// Sentry error tracking (ADR-034): off without a DSN, privacy scrubbing,
// the admin switch, and the assistant / content capture hooks.
import 'dart:async';
import 'dart:convert';
import 'dart:ui' show PlatformDispatcher;

import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/data/error_reporting_sentry.dart';
import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/assistant_conversation.dart';
import 'package:church_portal/domain/assistant_settings.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/error_privacy.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/advanced_owner_screen.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

const _question = 'My name is Mina, call me on 01234567890 about my daughter Marina';
const _contactText = 'Please pray for my sick father, write to mina.private@example.com';

class _RecordingTransport implements Transport {
  final sent = <String>[];
  @override
  Future<SentryId?> send(SentryEnvelope envelope) async {
    for (final item in envelope.items) {
      sent.add(utf8.decode(await item.dataFactory()));
    }
    return SentryId.newId();
  }
}

class _Model implements AssistantModel {
  _Model(this.error);
  final Object? error;
  int calls = 0;
  @override
  Future<void> warmUp() async {}
  @override
  Future<void> refreshToken() async {}
  @override
  Future<String?> generate({
    required String model,
    required String instruction,
    required List<AssistantTurn> history,
    required String prompt,
  }) async {
    calls++;
    if (error != null) throw error!;
    return 'ok';
  }
}

SentryEvent _piiEvent() => SentryEvent(
      user: SentryUser(id: 'uid-1', email: 'visitor@example.com', ipAddress: '41.33.1.2'),
      serverName: 'host',
      request: SentryRequest(
        url: 'https://maximos-domadios-church.web.app/contact?lang=en&q=$_contactText',
        method: 'GET',
        cookies: 'session=abc',
        headers: {'User-Agent': 'Mozilla/5.0', 'Cookie': 'session=abc', 'X-Forwarded-For': '41.33.1.2'},
        data: {'message': _contactText},
      ),
      // ignore: deprecated_member_use
      extra: {'question': _question},
      tags: {'route': '/ask?q=hello', 'section': 'assistant', 'email': 'visitor@example.com'},
      message: SentryMessage('failed for visitor@example.com, phone +20 123 456 7890'),
      exceptions: [SentryException(type: 'StateError', value: 'bad state for 01234567890 / a@b.co')],
      breadcrumbs: [
        Breadcrumb(category: 'ui.click', message: 'tap on send', data: {'label': _question}),
        Breadcrumb.http(url: Uri.parse('https://firestore.googleapis.com/v1/x?key=SECRET&q=1'), method: 'GET'),
        Breadcrumb(category: 'navigation', data: {'from': '/', 'to': '/ask?q=prayer', 'text': _question}),
        Breadcrumb(message: 'Assistant error: user mina@example.com 01011122233', category: 'console'),
      ],
      contexts: Contexts(device: SentryDevice(name: 'phone'))..['form'] = {'message': _contactText},
    );

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('DSN / environment / release resolution', () {
    test('no DSN in debug builds and tests without the define: reporting off', () {
      expect(resolveSentryDsn(hasDefine: false, define: '', release: false, fallback: 'https://k@o1.ingest.de.sentry.io/1'),
          isNull);
    });

    test('an empty SENTRY_DSN define switches reporting off, even in release builds', () {
      expect(resolveSentryDsn(hasDefine: true, define: ' ', release: true, fallback: 'https://k@o1.ingest.de.sentry.io/1'),
          isNull);
    });

    test('release builds fall back to the public project DSN; a define wins', () {
      expect(resolveSentryDsn(hasDefine: false, define: '', release: true, fallback: 'https://k@o1.ingest.de.sentry.io/1'),
          'https://k@o1.ingest.de.sentry.io/1');
      expect(resolveSentryDsn(hasDefine: true, define: 'https://x@o2.ingest.de.sentry.io/2', release: true, fallback: 'f'),
          'https://x@o2.ingest.de.sentry.io/2');
      expect(resolveSentryDsn(hasDefine: false, define: '', release: true, fallback: ''), isNull);
    });

    test('isLoopbackWebHost detects local loopback hosts and ignores hosted origins', () {
      for (final host in [
        'localhost',
        'LOCALHOST',
        ' localhost ',
        'localhost.',
        'LOCALHOST.',
        'sub.localhost',
        'sub.localhost.',
        '127.0.0.1',
        '127.0.1.1',
        '::1',
        '[::1]',
        '0.0.0.0',
      ]) {
        expect(isLoopbackWebHost(host), isTrue, reason: host);
      }
      for (final host in [
        null,
        '',
        '   ',
        '.',
        '.localhost.',
        'localhost..',
        'maximos-domadios-church.web.app',
        'maximos-domadios-church--pr-42.web.app',
        'example.org',
        '192.168.1.10',
        'notlocalhost',
        'localhost.example.org',
        '127.0.0.1.nip.io',
        '127.256.0.1',
      ]) {
        expect(isLoopbackWebHost(host), isFalse, reason: '$host');
      }
    });

    test('resolveSentryDsn suppresses loopback web hosts even in release builds', () {
      const fallback = 'https://k@o1.ingest.de.sentry.io/1';
      const defined = 'https://x@o2.ingest.de.sentry.io/2';
      for (final host in [
        'localhost',
        'localhost.',
        'sub.localhost',
        'sub.localhost.',
        '127.0.0.1',
        '127.0.1.1',
        '::1',
        '[::1]',
        '0.0.0.0',
      ]) {
        expect(
          resolveSentryDsn(hasDefine: false, define: '', release: true, fallback: fallback, webHost: host),
          isNull,
          reason: 'fallback on $host',
        );
        expect(
          resolveSentryDsn(hasDefine: true, define: defined, release: true, fallback: fallback, webHost: host),
          isNull,
          reason: 'defined on $host',
        );
      }
      for (final host in ['maximos-domadios-church.web.app', 'maximos-domadios-church--pr-42.web.app', null]) {
        expect(
          resolveSentryDsn(hasDefine: false, define: '', release: true, fallback: fallback, webHost: host),
          fallback,
          reason: 'fallback on $host',
        );
        expect(
          resolveSentryDsn(hasDefine: true, define: defined, release: true, fallback: fallback, webHost: host),
          defined,
          reason: 'defined on $host',
        );
      }
    });

    test('environment: define, else production (release) / debug', () {
      expect(resolveSentryEnvironment(define: 'preview', release: true), 'preview');
      expect(resolveSentryEnvironment(define: '', release: true), 'production');
      expect(resolveSentryEnvironment(define: '', release: false), 'debug');
    });

    test('release: version + short git SHA', () {
      expect(buildSentryRelease('1.0.0+1', '93db6c7aa1b2c3'), 'church-portal@1.0.0+1+93db6c7');
      expect(buildSentryRelease('', 'abc'), 'church-portal@0.0.0+abc');
      expect(buildSentryRelease('1.0.0+1', ''), isNull);
    });
  });

  group('without a DSN', () {
    tearDown(() => ErrorReporting.debugSink = null);

    test('the app still runs, Sentry stays off and captures are dropped', () async {
      var ran = false;
      await ErrorReporting.run(() => ran = true, dsn: '');
      expect(ran, isTrue);
      expect(ErrorReporting.active, isFalse);
      expect(Sentry.isEnabled, isFalse);
      // Never throws and never reaches Sentry.
      ErrorReporting.capture(StateError('x'), StackTrace.current, section: 'content:alerts');
      expect(await ErrorReporting.sendTestEvent(), isFalse);
    });

    test('loopback web host suppresses Sentry init and never loads deferred backend', () async {
      addTearDown(ErrorReporting.resetForTesting);
      var loadCalls = 0;
      ErrorReporting.debugWaitBeforeInit = () async {};
      ErrorReporting.debugLoadBackend = () async {
        loadCalls++;
        throw StateError('backend should not load on loopback');
      };

      var ranWithDebugHost = false;
      ErrorReporting.debugWebHost = 'localhost';
      await ErrorReporting.run(
        () => ranWithDebugHost = true,
        dsn: 'https://public@o1.ingest.de.sentry.io/1',
      );
      expect(ranWithDebugHost, isTrue);
      expect(ErrorReporting.active, isFalse);
      expect(ErrorReporting.debugInitFuture, isNull);
      expect(loadCalls, 0);

      var ranWithTrailingDotHost = false;
      ErrorReporting.debugWebHost = 'localhost.';
      await ErrorReporting.run(
        () => ranWithTrailingDotHost = true,
        dsn: 'https://public@o1.ingest.de.sentry.io/1',
      );
      expect(ranWithTrailingDotHost, isTrue);
      expect(ErrorReporting.active, isFalse);
      expect(ErrorReporting.debugInitFuture, isNull);
      expect(loadCalls, 0);

      var ranWithResolvedNull = false;
      ErrorReporting.debugWebHost = null;
      final resolved = resolveSentryDsn(
        hasDefine: false,
        define: '',
        release: true,
        fallback: 'https://k@o1.ingest.de.sentry.io/1',
        webHost: '127.0.0.1',
      );
      expect(resolved, isNull);
      await ErrorReporting.run(() => ranWithResolvedNull = true, dsn: resolved);
      expect(ranWithResolvedNull, isTrue);
      expect(ErrorReporting.active, isFalse);
      expect(ErrorReporting.debugInitFuture, isNull);
      expect(loadCalls, 0);
    });
  });

  test('infers FirebaseAiException across FirebaseAIException, FirebaseAISdkException, and minified text', () {
    expect(stableErrorType(Exception('FirebaseAIException: overloaded')), 'FirebaseAiException');
    expect(stableErrorType(Exception('FirebaseAISdkException: malformed response')), 'FirebaseAiException');
    expect(
      stableErrorType(Exception('Enable Firebase AI Logic in your Firebase project')),
      'FirebaseAiException',
    );
    expect(
      normalizeErrorTypeName('minified:ab', value: 'FirebaseAIException: Service unavailable'),
      'FirebaseAiException',
    );
  });

  group('privacy scrubbing (beforeSend)', () {
    test('no user, IP, cookies, request body, extra, query strings or contact / question text', () {
      final e = scrubEvent(_piiEvent());
      expect(e.user, isNull);
      expect(e.serverName, isNull);
      expect(e.request!.url, 'https://maximos-domadios-church.web.app/contact');
      expect(e.request!.cookies, isNull);
      expect(e.request!.data, isNull);
      expect(e.request!.queryString, isNull);
      expect(e.request!.headers, {'User-Agent': 'Mozilla/5.0'});
      // ignore: deprecated_member_use
      expect(e.extra, isNull);
      expect(e.tags, {'route': '/ask', 'section': 'assistant'});
      expect(e.message!.formatted, isNot(contains('visitor@example.com')));
      expect(e.message!.formatted, isNot(contains('456 7890')));
      expect(e.exceptions!.single.value, 'bad state for [number] / [email]');
      expect(e.contexts.containsKey('form'), isFalse);
      expect(e.contexts.device, isNotNull);

      final crumbs = e.breadcrumbs!;
      expect(crumbs.any((b) => b.category == 'ui.click'), isFalse, reason: 'taps can carry labels / text');
      final http = crumbs.firstWhere((b) => b.category == 'http');
      expect(http.data!['url'], 'https://firestore.googleapis.com/v1/x');
      final nav = crumbs.firstWhere((b) => b.category == 'navigation');
      expect(nav.data, {'from': '/', 'to': '/ask'});
      final log = crumbs.firstWhere((b) => b.category == 'console');
      expect(log.message, 'Assistant error: user [email] [number]');

      final json = jsonEncode(e.toJson());
      for (final secret in ['Mina', 'mina.private', 'visitor@example.com', '41.33.1.2', '01234567890', 'SECRET', 'pray']) {
        expect(json, isNot(contains(secret)), reason: secret);
      }
    });

    test('scrubText keeps times / codes but removes e-mails, phones (incl. Arabic digits) and URL queries', () {
      expect(scrubText('Liturgy at 07:00, HTTP 404, 3 retries'), 'Liturgy at 07:00, HTTP 404, 3 retries');
      expect(scrubText('call ٠١٢٣٤٥٦٧٨٩٠ or 012-345-6789'), 'call [number] or [number]');
      expect(scrubText('see https://x.web.app/ask?q=secret#frag now'), 'see https://x.web.app/ask now');
      expect(scrubText('load https://user:secretPass@x.web.app/main.dart.js_15.part.js?tok=1#f failed'),
          'load https://x.web.app/main.dart.js_15.part.js failed');
      expect(scrubText('load https://user:p@ss@host/x failed'), 'load https://host/x failed');
      expect(scrubText('load https://user:p@ss@host/x?tok=1#f failed'), 'load https://host/x failed');
      expect(scrubText('empty https://@host/x'), 'empty https://host/x');
      expect(scrubText('path https://user:pass@host/@me'), 'path https://host/@me');
      expect(scrubText('handle https://example.com/@me'), 'handle https://example.com/@me');
      expect(scrubText('fetch http://tokenOnly@localhost:8080/api'), 'fetch http://localhost:8080/api');
      expect(scrubText('reset https://example.com/reset?email=foo@bar.com'), 'reset https://example.com/reset');
      expect(scrubText('anchor https://example.com?email=foo@bar.com'), 'anchor https://example.com');
      expect(stripQuery('/section/youth?lang=en#top'), '/section/youth');
      expect(stripQuery('https://user:secret@host/x?token=1#frag'), 'https://host/x');
      expect(stripQuery('https://user:p@ss@host/x?token=1'), 'https://host/x');
    });

    test('scrubEvent and scrubEventJson strip URL userinfo from structured URL fields', () {
      final dartOut = scrubEvent(SentryEvent(
        request: SentryRequest(url: 'https://user:secret@example.com/contact?token=1#f'),
        tags: {'route': 'https://user:p@ss@example.com/ask?q=1'},
        transaction: 'https://tok@example.com/tx?a=1',
        breadcrumbs: [
          Breadcrumb.http(url: Uri.parse('https://user:secret@api.example.com/v1?key=1'), method: 'GET'),
          Breadcrumb(category: 'navigation', data: {
            'from': 'https://u:p@example.com/a?x=1',
            'to': 'https://u:p@ss@example.com/b#h',
          }),
        ],
      ));
      expect(dartOut.request!.url, 'https://example.com/contact');
      expect(dartOut.tags!['route'], 'https://example.com/ask');
      expect(dartOut.transaction, 'https://example.com/tx');
      expect(dartOut.breadcrumbs![0].data!['url'], 'https://api.example.com/v1');
      expect(dartOut.breadcrumbs![1].data, {'from': 'https://example.com/a', 'to': 'https://example.com/b'});

      final jsOut = scrubEventJson({
        'request': {'url': 'https://user:secret@example.com/contact?token=1#f'},
        'tags': {'route': 'https://user:p@ss@example.com/ask?q=1'},
        'transaction': 'https://tok@example.com/tx?a=1',
        'breadcrumbs': [
          {'category': 'fetch', 'data': {'url': 'https://user:secret@api.example.com/v1?key=1'}},
          {'category': 'navigation', 'data': {'from': 'https://u:p@example.com/a?x=1', 'to': 'https://u:p@ss@example.com/b#h'}},
        ],
      });
      expect((jsOut['request'] as Map)['url'], 'https://example.com/contact');
      expect((jsOut['tags'] as Map)['route'], 'https://example.com/ask');
      expect(jsOut['transaction'], 'https://example.com/tx');
      final jsCrumbs = jsOut['breadcrumbs'] as List;
      expect((jsCrumbs[0] as Map)['data'], {'url': 'https://api.example.com/v1'});
      expect((jsCrumbs[1] as Map)['data'], {'from': 'https://example.com/a', 'to': 'https://example.com/b'});
    });

    test('JS SDK events (window errors) are scrubbed with the same rules (scrubEventJson)', () {
      final js = <String, dynamic>{
        'event_id': 'e1',
        'platform': 'javascript',
        'user': {'ip_address': '{{auto}}', 'email': 'visitor@example.com'},
        'server_name': 'h',
        'extra': {'question': _question},
        'message': {'formatted': 'Failed for mina@example.com', 'message': 'x 01011122233'},
        'request': {
          'url': 'https://maximos-domadios-church.web.app/ask?q=prayer',
          'query_string': 'q=prayer',
          'cookies': 'a=b',
          'data': {'message': _contactText},
          'headers': {'User-Agent': 'Mozilla/5.0', 'Referer': 'https://x/?q=1', 'X-Forwarded-For': '41.33.1.2'},
        },
        'exception': {
          'values': [
            {'type': 'TypeError', 'value': 'cannot read mina@example.com', 'stacktrace': {'frames': []}}
          ]
        },
        'breadcrumbs': [
          {'category': 'ui.input', 'message': _question},
          {'category': 'fetch', 'data': {'url': 'https://firestore.googleapis.com/x?key=SECRET', 'status_code': 403}},
          {'category': 'console', 'message': 'phone 01234567890', 'data': {'arguments': ['x']}},
        ],
        'tags': {'route': '/ask?q=1', 'section': 'x', 'email': 'a@b.co'},
        'transaction': '/ask?q=prayer',
        'contexts': {'browser': {'name': 'Chrome'}, 'form': {'message': _contactText}},
      };
      final out = scrubEventJson(js);
      expect(out.containsKey('user'), isFalse);
      expect(out.containsKey('extra'), isFalse);
      expect(out.containsKey('server_name'), isFalse);
      expect(out['request'], {
        'url': 'https://maximos-domadios-church.web.app/ask',
        'method': null,
        'headers': {'User-Agent': 'Mozilla/5.0'},
      }..remove('method'));
      expect(out['message'], {'formatted': 'Failed for [email]', 'message': 'x [number]'});
      final ex = (out['exception'] as Map)['values'] as List;
      expect((ex.single as Map)['value'], 'cannot read [email]');
      expect((ex.single as Map)['stacktrace'], isNotNull);
      final crumbs = out['breadcrumbs'] as List;
      expect(crumbs, hasLength(2));
      expect((crumbs[0] as Map)['data'], {'url': 'https://firestore.googleapis.com/x', 'status_code': 403});
      expect((crumbs[1] as Map)['message'], 'phone [number]');
      expect(out['tags'], {'route': '/ask', 'section': 'x'});
      expect(out['transaction'], '/ask');
      expect(out['contexts'], {'browser': {'name': 'Chrome'}});
      expect(out['platform'], 'javascript');
      final json = jsonEncode(out);
      for (final secret in ['Mina', 'mina@', 'visitor@', '41.33.1.2', 'SECRET', 'prayer', 'pray', '{{auto}}']) {
        expect(json, isNot(contains(secret)), reason: secret);
      }
    });

    test('redact removes the visitor question from an error message', () {
      final f = AssistantFailure.from(Exception('Bad request for prompt "$_question"'), [_question]);
      expect(f.toString(), isNot(contains('Marina')));
      expect(f.toString(), contains('[redacted]'));
      expect(f.type, 'Exception');
    });
  });

  group('admin switch (settings/features.errorReporting)', () {
    late ErrorReportingGate gate;
    setUp(() {
      gate = ErrorReporting.gate..reset();
    });
    tearDown(() => ErrorReporting.gate.reset());

    test('defaults on; FeatureSettings parses, writes and copies it', () {
      expect(FeatureSettings.defaults.errorReporting, isTrue);
      expect(FeatureSettings.fromMap({'theme': 'navy'}).errorReporting, isTrue);
      expect(FeatureSettings.fromMap({'errorReporting': false}).errorReporting, isFalse);
      expect(FeatureSettings.fromMap({'errorReporting': 'no'}).errorReporting, isTrue, reason: 'tolerant fromMap');
      expect(FeatureSettings.defaults.copyWith(errorReporting: false).toMap()['errorReporting'], isFalse);
    });

    test('save writes: omitted while default and unstored, written once off or stored', () {
      final on = FeatureSettings.defaults;
      expect(featuresSaveWrites(on, null).first.containsKey('errorReporting'), isFalse);
      expect(featuresSaveWrites(on.copyWith(errorReporting: false), null).first['errorReporting'], isFalse);
      expect(featuresSaveWrites(on, {'errorReporting': false}).first['errorReporting'], isTrue);
    });

    test('switch off → beforeSend drops every event', () async {
      gate.update(false);
      expect(await SentryErrorReporting.beforeSend(_piiEvent(), Hint()), isNull);
      gate.update(true);
      expect(await SentryErrorReporting.beforeSend(_piiEvent(), Hint()), isNotNull);
    });

    test('events raised before the switch is known wait for it', () async {
      final pending = SentryErrorReporting.beforeSend(_piiEvent(), Hint());
      var done = false;
      unawaited(pending.then((_) => done = true));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(done, isFalse);
      gate.update(false);
      expect(await pending, isNull);
    });

    test('the switch comes from the stored doc only, never from the bundled seed copy', () {
      const seedCopy = FeatureSettings(errorReporting: true);
      const stored = FeatureSettings(errorReporting: false);
      expect(errorReportingSwitch(const AsyncValue<FeatureSettings>.loading()), isNull);
      expect(errorReportingSwitch(const AsyncValue.data(seedCopy), seedCopy: seedCopy), isNull);
      expect(errorReportingSwitch(const AsyncValue.data(stored), seedCopy: seedCopy), isFalse);
      // Offline build on bundled data (SeedRepository): the seed is the truth.
      expect(errorReportingSwitch(const AsyncValue.data(seedCopy)), isTrue);
      expect(errorReportingSwitch(AsyncValue<FeatureSettings>.error(StateError('x'), StackTrace.empty)), isTrue);
    });

    test('unknown for too long (offline) → the default (on) applies', () async {
      final g = ErrorReportingGate(patience: const Duration(milliseconds: 10));
      expect(await g.allowed(), isTrue);
    });

    test('with Sentry running: switch off → nothing reaches the transport; on → only scrubbed data', () async {
      final transport = _RecordingTransport();
      await Sentry.init((o) {
        o.dsn = 'https://public@o1.ingest.de.sentry.io/1';
        o.transport = transport;
        o.sendDefaultPii = false;
        o.sendClientReports = false;
        o.beforeSend = SentryErrorReporting.beforeSend;
        o.beforeBreadcrumb = (b, _) => scrubBreadcrumb(b);
      });
      addTearDown(Sentry.close);

      gate.update(false);
      await Sentry.captureException(StateError('while off'));
      expect(transport.sent, isEmpty);

      gate.update(true);
      Sentry.addBreadcrumb(Breadcrumb(category: 'ui.click', data: {'label': _question}));
      await Sentry.captureException(StateError('failed for mina@example.com'), withScope: (s) {
        s.setUser(SentryUser(id: 'u1', email: 'mina@example.com'));
        s.setTag('section', 'contact');
        s.setTag('email', 'mina@example.com');
      });
      expect(transport.sent, hasLength(1));
      final body = transport.sent.single;
      expect(body, contains('"section":"contact"'));
      for (final secret in ['mina@example.com', '"u1"', 'Marina', 'ui.click']) {
        expect(body, isNot(contains(secret)), reason: secret);
      }
    });

    testWidgets('Sentry controls live on owner-only AdvancedOwnerScreen, not FeaturesEditor', (tester) async {
      tester.view.physicalSize = const Size(1200, 9000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: FeaturesEditor(initial: FeatureSettings.defaults, onSave: (_) async {}),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('features-errorReporting')), findsNothing);
      expect(find.byKey(const ValueKey('features-sendTestError')), findsNothing);

      final repo = _FakeSentryRepo({'settings/features': {'errorReporting': true}});
      var tested = 0;
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: AdvancedOwnerScreen(
            repo: repo,
            onSendTestError: () async {
              tested++;
              return true;
            },
          ),
        ),
      ));
      await tester.pumpAndSettle();

      final sw = find.byKey(const ValueKey('features-errorReporting'));
      await tester.ensureVisible(sw);
      await tester.tap(sw);
      await tester.pumpAndSettle();
      expect(repo.lastSave('settings/features')?['errorReporting'], isFalse);

      final btn = find.byKey(const ValueKey('features-sendTestError'));
      await tester.ensureVisible(btn);
      await tester.tap(btn);
      await tester.pumpAndSettle();
      expect(tested, 1);
      expect(find.text('A test error was sent to Sentry.'), findsOneWidget);
    });
  });

  group('capture hooks', () {
    tearDown(() => ErrorReporting.debugSink = null);

    test('assistant: a real failure is reported once, without the question', () async {
      final reported = <AssistantFailure>[];
      final c = AssistantConversation(_Model(Exception('Server error 500 while answering "$_question"')),
          defaultModel: 'd', retryDelay: Duration.zero, onError: (f, _) => reported.add(f));
      final r = await c.ask(_question,
          settings: AssistantSettings.defaults, instruction: 'I', historyKey: 'k', now: DateTime(2026, 11, 3, 12));
      expect(r.outcome, AssistantOutcome.error);
      expect(reported, hasLength(1));
      expect(reported.single.toString(), isNot(contains('Marina')));
      expect(reported.single.toString(), isNot(contains('01234567890')));
      expect(reported.single.toString(), contains('500'));
    });

    test('assistant: expected per-visitor rejections are not reported, while billing/global_cap/429 outages ARE reported', () async {
      for (final e in [
        Exception('assistant worker 429 device_cap'),
        Exception('assistant worker 429 ip_cap_minute'),
        Exception('Response blocked due to SAFETY'),
        Exception('assistant worker 422 safety_blocked'),
      ]) {
        final reported = <AssistantFailure>[];
        final c = AssistantConversation(_Model(e),
            defaultModel: 'd', retryDelay: Duration.zero, onError: (f, _) => reported.add(f));
        await c.ask('When is the liturgy?',
            settings: AssistantSettings.defaults, instruction: 'I', historyKey: 'k', now: DateTime(2026, 11, 3, 12));
        expect(reported, isEmpty, reason: '$e');
        expect(isUserFacingAssistantError(e), isTrue, reason: '$e');
      }
      for (final e in [
        Exception('429 Too Many Requests: quota exceeded'),
        Exception('RESOURCE_EXHAUSTED'),
        Exception('assistant worker 429 global_cap'),
        Exception('assistant worker 502 upstream_billing'),
        Exception('Gemini billing account disabled'),
      ]) {
        final reported = <AssistantFailure>[];
        final c = AssistantConversation(_Model(e),
            defaultModel: 'd', retryDelay: Duration.zero, onError: (f, _) => reported.add(f));
        await c.ask(_question,
            settings: AssistantSettings.defaults, instruction: 'I', historyKey: 'k', now: DateTime(2026, 11, 3, 12));
        expect(isUserFacingAssistantError(e), isFalse, reason: '$e');
        expect(reported, hasLength(1), reason: '$e');
        expect(reported.single.toString(), isNot(contains('Marina')));
      }
    });

    test('assistant: a network "blocked by client" error is still reported (only model blocks are expected)', () {
      expect(isUserFacingAssistantError(Exception('net::ERR_BLOCKED_BY_CLIENT')), isFalse);
      expect(isUserFacingAssistantError(Exception('Response was blocked due to SAFETY')), isTrue);
      expect(isUserFacingAssistantError(Exception('Prompt was blocked: blockReason OTHER')), isTrue);
    });

    test('assistant: TimeoutException with microsecond digits like 429 is still reported (not user-facing quota)', () {
      expect(
        isUserFacingAssistantError(
          TimeoutException('Future not completed', const Duration(seconds: 44, microseconds: 429123)),
        ),
        isFalse,
      );
      expect(
        isUserFacingAssistantError(
          TimeoutException('Future not completed', const Duration(seconds: 44, microseconds: 998413)),
        ),
        isFalse,
      );
    });

    test('content: a failing Firestore stream is reported with its section, then serves the seed', () async {
      final seen = <(Object, Map<String, String>)>[];
      ErrorReporting.debugSink = (e, st, tags) => seen.add((e, tags));
      final out = await guardSeeded<List<int>>(
        gate: SeedGate(() async => true),
        live: () => Stream<List<int>>.error(StateError('permission-denied')),
        fallback: const [1],
        onSeed: (_) {},
        label: 'liturgies',
      ).take(1).toList();
      expect(out, [
        [1]
      ]);
      expect(seen, hasLength(1));
      expect(seen.single.$2['section'], 'content:liturgies');
    });

    test('contact: a permission-denied submit is reported, tagged so it can be filtered', () {
      final seen = <Map<String, String>>[];
      ErrorReporting.debugSink = (e, st, tags) => seen.add(tags);
      ErrorReporting.capture(const ContactSubmitFailure('FirebaseException', '[cloud_firestore/permission-denied]'), null,
          section: 'contact', source: 'permission-denied');
      expect(seen.single, {'section': 'contact', 'source': 'permission-denied'});
    });

    test('capture tags the section and the current route (path only)', () {
      final seen = <Map<String, String>>[];
      ErrorReporting.debugSink = (e, st, tags) => seen.add(tags);
      ErrorReporting.route = '/mass-schedule?lang=en';
      ErrorReporting.capture(StateError('permission'), StackTrace.current, section: 'content:liturgies');
      expect(seen.single, {'section': 'content:liturgies', 'route': '/mass-schedule'});
      ErrorReporting.route = null;
    });

    test('deferred Sentry init never blocks appRunner and flushes pre-init captures', () async {
      ErrorReporting.gate.reset();
      addTearDown(() async {
        ErrorReporting.debugWaitBeforeInit = null;
        SentryErrorReporting.debugInitSentry = null;
        ErrorReporting.resetForTesting();
        ErrorReporting.gate.reset();
        await Sentry.close();
      });

      final gateCompleter = Completer<void>();
      final transport = _RecordingTransport();
      var appFinished = false;
      var initCalls = 0;

      ErrorReporting.debugWaitBeforeInit = () => gateCompleter.future;
      SentryErrorReporting.debugInitSentry = (configureOptions) async {
        final opts = SentryFlutterOptions();
        configureOptions(opts);
        initCalls++;
        await Sentry.init((o) {
          o.dsn = opts.dsn;
          o.environment = opts.environment;
          o.release = opts.release;
          o.sendDefaultPii = opts.sendDefaultPii;
          o.sendClientReports = opts.sendClientReports;
          o.beforeSend = opts.beforeSend;
          o.beforeBreadcrumb = opts.beforeBreadcrumb;
          o.transport = transport;
        });
      };

      ErrorReporting.route = '/mass-schedule?lang=en';
      await ErrorReporting.run(
        () {
          for (var i = 0; i < 17; i++) {
            ErrorReporting.capture(StateError('boot warn #$i mina@example.com'), StackTrace.current,
                section: 'content:settings');
          }
          appFinished = true;
        },
        dsn: 'https://public@o1.ingest.de.sentry.io/1',
        environment: 'test',
        release: 'church-portal@test',
      );

      // Boot completed immediately before Sentry init started.
      expect(appFinished, isTrue);
      expect(initCalls, 0);
      expect(ErrorReporting.active, isFalse);

      // Admin switch arrives as on; let deferred init run now.
      ErrorReporting.gate.update(true);
      gateCompleter.complete();
      await ErrorReporting.debugInitFuture;
      await ErrorReporting.debugLastFlushFuture;

      expect(initCalls, 1);
      expect(ErrorReporting.active, isTrue);
      // Bounded FIFO cap keeps the newest 16 pre-init captures and syncs route.
      expect(transport.sent, hasLength(16));
      expect(transport.sent.first, contains('boot warn #1 '));
      expect(transport.sent.last, contains('/mass-schedule'));
    });

    test('deferred Sentry init clears buffered captures when gate toggles off/on and guards init race', () async {
      ErrorReporting.gate.reset();
      addTearDown(() async {
        ErrorReporting.debugWaitBeforeInit = null;
        SentryErrorReporting.debugInitSentry = null;
        ErrorReporting.resetForTesting();
        ErrorReporting.gate.reset();
        await Sentry.close();
      });

      final waitGate = Completer<void>();
      final transport = _RecordingTransport();
      ErrorReporting.debugWaitBeforeInit = () => waitGate.future;
      SentryErrorReporting.debugInitSentry = (configureOptions) async {
        final opts = SentryFlutterOptions();
        configureOptions(opts);
        await Sentry.init((o) {
          o.dsn = opts.dsn;
          o.beforeSend = opts.beforeSend;
          o.transport = transport;
        });
      };

      await ErrorReporting.run(
        () => ErrorReporting.capture(StateError('pre-toggle capture'), StackTrace.current, section: 'content:alerts'),
        dsn: 'https://public@o1.ingest.de.sentry.io/1',
      );
      ErrorReporting.gate.update(false);
      ErrorReporting.gate.update(true);
      waitGate.complete();
      await ErrorReporting.debugInitFuture;
      await ErrorReporting.debugLastFlushFuture;
      expect(transport.sent, isEmpty);

      // Race: gate turns off while initFn is still awaiting.
      await Sentry.close();
      ErrorReporting.resetForTesting();
      ErrorReporting.gate.reset();
      final initStarted = Completer<void>();
      final initPending = Completer<void>();
      ErrorReporting.debugWaitBeforeInit = () async {};
      SentryErrorReporting.debugInitSentry = (configureOptions) {
        initStarted.complete();
        return initPending.future;
      };
      await ErrorReporting.run(
        () => ErrorReporting.capture(StateError('race capture'), StackTrace.current, section: 'content:alerts'),
        dsn: 'https://public@o1.ingest.de.sentry.io/1',
      );
      await initStarted.future;
      ErrorReporting.gate.update(false);
      initPending.complete();
      await ErrorReporting.debugInitFuture;
      expect(ErrorReporting.active, isFalse);
    });

    test('deferred Sentry init is skipped when gate turns off before init fires', () async {
      ErrorReporting.gate.reset();
      addTearDown(() {
        ErrorReporting.debugWaitBeforeInit = null;
        SentryErrorReporting.debugInitSentry = null;
        ErrorReporting.resetForTesting();
        ErrorReporting.gate.reset();
      });

      final skipGate = Completer<void>();
      var skippedInitCalls = 0;
      ErrorReporting.debugWaitBeforeInit = () => skipGate.future;
      SentryErrorReporting.debugInitSentry = (_) async {
        skippedInitCalls++;
      };
      await ErrorReporting.run(() {}, dsn: 'https://public@o1.ingest.de.sentry.io/1');
      ErrorReporting.gate.update(false);
      skipGate.complete();
      await ErrorReporting.debugInitFuture;
      expect(skippedInitCalls, 0);
      expect(ErrorReporting.active, isFalse);
    });

    test('early FlutterError handler buffers errors through async init until integrations hand off synchronously',
        () async {
      ErrorReporting.gate.reset();
      final origFlutterOnError = FlutterError.onError;
      var spyCalls = 0;
      void spyFlutter(FlutterErrorDetails details) => spyCalls++;
      FlutterError.onError = spyFlutter;
      addTearDown(() async {
        ErrorReporting.debugWaitBeforeInit = null;
        SentryErrorReporting.debugInitSentry = null;
        ErrorReporting.resetForTesting();
        ErrorReporting.gate.reset();
        await Sentry.close();
        FlutterError.onError = origFlutterOnError;
      });

      final waitGate = Completer<void>();
      final midInitReached = Completer<void>();
      final midInitContinue = Completer<void>();
      final transport = _RecordingTransport();
      var capturedBeforeIntegrations = false;
      var restoredAtIntegrationTime = false;
      ErrorReporting.debugWaitBeforeInit = () => waitGate.future;
      SentryErrorReporting.debugInitSentry = (configureOptions) async {
        // Simulate SentryFlutter.init async work before options.integrations run.
        midInitReached.complete();
        await midInitContinue.future;
        capturedBeforeIntegrations = !identical(FlutterError.onError, spyFlutter);

        final opts = SentryFlutterOptions();
        configureOptions(opts);
        await Sentry.init((o) {
          o.dsn = opts.dsn;
          o.beforeSend = opts.beforeSend;
          o.transport = transport;
          for (final integration in opts.integrations) {
            o.addIntegration(integration);
          }
        });
        // After _RestoreEarlyHandlersIntegration ran inside Sentry.init,
        // FlutterErrorIntegration would now see the true original spyFlutter.
        restoredAtIntegrationTime = identical(FlutterError.onError, spyFlutter);
      };

      await ErrorReporting.run(() {
        FlutterError.onError!(FlutterErrorDetails(
          exception: StateError('early framework fail mina@example.com'),
          stack: StackTrace.current,
        ));
        FlutterError.onError!(FlutterErrorDetails(
          exception: StateError('silent framework fail'),
          stack: StackTrace.current,
          silent: true,
        ));
      }, dsn: 'https://public@o1.ingest.de.sentry.io/1');

      ErrorReporting.gate.update(true);
      waitGate.complete();
      await midInitReached.future;
      // Fire a framework error DURING async initFn before integrations run.
      FlutterError.onError!(FlutterErrorDetails(
        exception: StateError('mid-init framework fail mina@example.com'),
        stack: StackTrace.current,
      ));
      midInitContinue.complete();
      await ErrorReporting.debugInitFuture;
      await ErrorReporting.debugLastFlushFuture;

      expect(spyCalls, 3);
      expect((capturedBeforeIntegrations, restoredAtIntegrationTime), (true, true));
      expect(
        transport.sent,
        [
          allOf(contains('early framework fail [email]'), contains('"section":"flutter_error"')),
          allOf(contains('mid-init framework fail [email]'), contains('"section":"flutter_error"')),
        ],
      );
    });

    test('early PlatformDispatcher handler buffers errors through async init and cleans up on mock fallback', () async {
      ErrorReporting.gate.reset();
      final origPlatformOnError = PlatformDispatcher.instance.onError;
      var spyCalls = 0;
      bool spyPlatform(Object error, StackTrace stack) {
        spyCalls++;
        return true;
      }

      PlatformDispatcher.instance.onError = spyPlatform;
      addTearDown(() async {
        ErrorReporting.debugWaitBeforeInit = null;
        SentryErrorReporting.debugInitSentry = null;
        ErrorReporting.resetForTesting();
        ErrorReporting.gate.reset();
        await Sentry.close();
        PlatformDispatcher.instance.onError = origPlatformOnError;
      });

      final waitGate = Completer<void>();
      final midInitReached = Completer<void>();
      final midInitContinue = Completer<void>();
      final transport = _RecordingTransport();
      var stillInstalledDuringInit = false;
      ErrorReporting.debugWaitBeforeInit = () => waitGate.future;
      SentryErrorReporting.debugInitSentry = (configureOptions) async {
        midInitReached.complete();
        await midInitContinue.future;
        stillInstalledDuringInit = !identical(PlatformDispatcher.instance.onError, spyPlatform);
        final opts = SentryFlutterOptions();
        configureOptions(opts);
        // Deliberately do not forward opts.integrations to also verify post-init fallback cleanup.
        await Sentry.init((o) {
          o.dsn = opts.dsn;
          o.beforeSend = opts.beforeSend;
          o.transport = transport;
        });
      };

      await ErrorReporting.run(() {
        final handled = PlatformDispatcher.instance.onError!(
          StateError('early platform fail 01234567890'),
          StackTrace.current,
        );
        expect(handled, isTrue);
      }, dsn: 'https://public@o1.ingest.de.sentry.io/1');

      ErrorReporting.gate.update(true);
      waitGate.complete();
      await midInitReached.future;
      final midHandled = PlatformDispatcher.instance.onError!(
        StateError('mid-init platform fail 01234567890'),
        StackTrace.current,
      );
      expect(midHandled, isTrue);
      midInitContinue.complete();
      await ErrorReporting.debugInitFuture;
      await ErrorReporting.debugLastFlushFuture;

      expect(spyCalls, 2);
      expect((stillInstalledDuringInit, identical(PlatformDispatcher.instance.onError, spyPlatform)), (true, true));
      expect(
        transport.sent,
        [
          allOf(contains('early platform fail [number]'), contains('"section":"platform_error"')),
          allOf(contains('mid-init platform fail [number]'), contains('"section":"platform_error"')),
        ],
      );
    });

    test('sync and async errors escaping appRunner are buffered and rethrown', () async {
      ErrorReporting.gate.reset();
      final origFlutterOnError = FlutterError.onError;
      final origPlatformOnError = PlatformDispatcher.instance.onError;
      addTearDown(() async {
        ErrorReporting.debugWaitBeforeInit = null;
        SentryErrorReporting.debugInitSentry = null;
        ErrorReporting.resetForTesting();
        ErrorReporting.gate.reset();
        await Sentry.close();
        FlutterError.onError = origFlutterOnError;
        PlatformDispatcher.instance.onError = origPlatformOnError;
      });

      var waitGate = Completer<void>();
      final transport = _RecordingTransport();
      ErrorReporting.debugWaitBeforeInit = () => waitGate.future;
      SentryErrorReporting.debugInitSentry = (configureOptions) async {
        final opts = SentryFlutterOptions();
        configureOptions(opts);
        await Sentry.init((o) {
          o.dsn = opts.dsn;
          o.beforeSend = opts.beforeSend;
          o.transport = transport;
        });
      };

      await expectLater(
        () => ErrorReporting.run(
          () => throw StateError('sync boot fail mina@example.com'),
          dsn: 'https://public@o1.ingest.de.sentry.io/1',
        ),
        throwsStateError,
      );
      ErrorReporting.gate.update(true);
      waitGate.complete();
      await ErrorReporting.debugInitFuture;
      await ErrorReporting.debugLastFlushFuture;
      expect(transport.sent.single, allOf(contains('sync boot fail [email]'), contains('"section":"startup"')));

      // Async throw escaping appRunner.
      await Sentry.close();
      ErrorReporting.resetForTesting();
      ErrorReporting.gate.reset();
      transport.sent.clear();
      waitGate = Completer<void>();
      await expectLater(
        () => ErrorReporting.run(
          () async {
            await Future<void>.delayed(Duration.zero);
            throw StateError('async boot fail 01234567890');
          },
          dsn: 'https://public@o1.ingest.de.sentry.io/1',
        ),
        throwsStateError,
      );
      ErrorReporting.gate.update(true);
      waitGate.complete();
      await ErrorReporting.debugInitFuture;
      await ErrorReporting.debugLastFlushFuture;
      expect(transport.sent.single, allOf(contains('async boot fail [number]'), contains('"section":"startup"')));
    });

    test('guarded zone (web path) buffers pre-init async errors and forwards post-init errors', () async {
      ErrorReporting.gate.reset();
      final origFlutterOnError = FlutterError.onError;
      final origPlatformOnError = PlatformDispatcher.instance.onError;
      addTearDown(() async {
        ErrorReporting.debugWaitBeforeInit = null;
        SentryErrorReporting.debugInitSentry = null;
        ErrorReporting.resetForTesting();
        ErrorReporting.gate.reset();
        await Sentry.close();
        FlutterError.onError = origFlutterOnError;
        PlatformDispatcher.instance.onError = origPlatformOnError;
      });

      final waitGate = Completer<void>();
      final transport = _RecordingTransport();
      final capturedSinks = <Map<String, String>>[];
      ErrorReporting.debugSink = (_, _, tags) => capturedSinks.add(tags);
      addTearDown(() => ErrorReporting.debugSink = null);

      ErrorReporting.debugUseGuardedZone = true;
      ErrorReporting.debugWaitBeforeInit = () => waitGate.future;
      SentryErrorReporting.debugInitSentry = (configureOptions) async {
        final opts = SentryFlutterOptions();
        configureOptions(opts);
        await Sentry.init((o) {
          o.dsn = opts.dsn;
          o.beforeSend = opts.beforeSend;
          o.transport = transport;
        });
      };

      final postInitTrigger = Completer<void>();
      await ErrorReporting.run(() {
        unawaited(Future<void>.error(StateError('pre-init zone err mina@example.com')));
        unawaited(postInitTrigger.future.then((_) {
          throw StateError('post-init zone err 01234567890');
        }));
      }, dsn: 'https://public@o1.ingest.de.sentry.io/1');

      await Future<void>.delayed(Duration.zero);
      expect(transport.sent, isEmpty);

      ErrorReporting.gate.update(true);
      waitGate.complete();
      await ErrorReporting.debugInitFuture;
      await ErrorReporting.debugLastFlushFuture;
      expect(
        transport.sent.single,
        allOf(
          contains('pre-init zone err [email]'),
          contains('"section":"unhandled"'),
          contains('"type":"runZonedGuarded"'),
          contains('"handled":false'),
          contains('"level":"fatal"'),
        ),
      );

      postInitTrigger.complete();
      for (var i = 0; i < 40 && transport.sent.length < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(transport.sent, hasLength(2));
      expect(
        transport.sent[1],
        allOf(
          contains('post-init zone err [number]'),
          contains('"type":"runZonedGuarded"'),
          contains('"handled":false'),
          contains('"level":"fatal"'),
        ),
      );
      expect(capturedSinks.map((t) => t['source']), ['zone', 'zone']);
    });

    test('pre-init transport wrapper buffers envelopes during async WebSdk download until init finishes', () async {
      ErrorReporting.gate.reset();
      addTearDown(() async {
        ErrorReporting.debugWaitBeforeInit = null;
        SentryErrorReporting.debugInitSentry = null;
        ErrorReporting.resetForTesting();
        ErrorReporting.gate.reset();
        await Sentry.close();
      });

      final waitGate = Completer<void>();
      final webSdkDownloading = Completer<void>();
      final transport = _RecordingTransport();
      var sawBufferedWhileDownloading = false;

      ErrorReporting.debugWrapPreInitTransport = true;
      ErrorReporting.debugWaitBeforeInit = () => waitGate.future;
      SentryErrorReporting.debugInitSentry = (configureOptions) async {
        final opts = SentryFlutterOptions()..transport = transport;
        configureOptions(opts);
        await Sentry.init((o) {
          o.dsn = opts.dsn;
          o.beforeSend = opts.beforeSend;
          o.transport = opts.transport;
        });
        // Simulates FlutterErrorIntegration firing while WebSdkIntegration
        // is still downloading browser.sentry-cdn.com before _client exists.
        await Sentry.captureException(StateError('widget error during webSdk download'));
        sawBufferedWhileDownloading = transport.sent.isEmpty;
        await webSdkDownloading.future;
      };

      await ErrorReporting.run(() {}, dsn: 'https://public@o1.ingest.de.sentry.io/1');
      ErrorReporting.gate.update(true);
      waitGate.complete();
      for (var i = 0; i < 40 && !sawBufferedWhileDownloading; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(sawBufferedWhileDownloading, isTrue);

      webSdkDownloading.complete();
      await ErrorReporting.debugInitFuture;
      await ErrorReporting.debugLastFlushFuture;
      expect(transport.sent.single, contains('widget error during webSdk download'));
    });

    test('disabling gate before boot delay finishes skips loading deferred backend library', () async {
      ErrorReporting.gate.reset();
      addTearDown(() {
        ErrorReporting.debugWaitBeforeInit = null;
        ErrorReporting.resetForTesting();
        ErrorReporting.gate.reset();
      });

      final waitGate = Completer<void>();
      var loadCalls = 0;
      ErrorReporting.debugWaitBeforeInit = () => waitGate.future;
      ErrorReporting.debugLoadBackend = () async {
        loadCalls++;
        return createSentryBackend();
      };

      await ErrorReporting.run(
        () => ErrorReporting.capture(StateError('dropped before load'), StackTrace.current, section: 'startup'),
        dsn: 'https://public@o1.ingest.de.sentry.io/1',
      );
      ErrorReporting.gate.update(false);
      waitGate.complete();
      await ErrorReporting.debugInitFuture;

      expect(loadCalls, 0);
      expect(ErrorReporting.active, isFalse);
    });

    test('disabling gate while deferred backend chunk is loading skips Sentry init', () async {
      ErrorReporting.gate.reset();
      addTearDown(() {
        ErrorReporting.debugWaitBeforeInit = null;
        SentryErrorReporting.debugInitSentry = null;
        ErrorReporting.resetForTesting();
        ErrorReporting.gate.reset();
      });

      final loadStarted = Completer<void>();
      final loadCompleter = Completer<void>();
      var initCalls = 0;
      ErrorReporting.debugWaitBeforeInit = () async {};
      ErrorReporting.debugLoadBackend = () async {
        loadStarted.complete();
        await loadCompleter.future;
        return createSentryBackend();
      };
      SentryErrorReporting.debugInitSentry = (_) async {
        initCalls++;
      };

      await ErrorReporting.run(() {}, dsn: 'https://public@o1.ingest.de.sentry.io/1');
      await loadStarted.future;
      ErrorReporting.gate.update(false);
      loadCompleter.complete();
      await ErrorReporting.debugInitFuture;

      expect(initCalls, 0);
      expect(ErrorReporting.active, isFalse);
    });

    test('deferred backend loadLibrary failure restores early handlers and runs without reporting', () async {
      ErrorReporting.gate.reset();
      final origFlutterOnError = FlutterError.onError;
      final origPlatformOnError = PlatformDispatcher.instance.onError;
      addTearDown(() {
        ErrorReporting.debugWaitBeforeInit = null;
        ErrorReporting.resetForTesting();
        ErrorReporting.gate.reset();
        FlutterError.onError = origFlutterOnError;
        PlatformDispatcher.instance.onError = origPlatformOnError;
      });

      ErrorReporting.debugWaitBeforeInit = () async {};
      ErrorReporting.debugLoadBackend = () => Future.error(StateError('chunk download failed'));

      await ErrorReporting.run(
        () => ErrorReporting.capture(StateError('buffered before chunk fail'), StackTrace.current, section: 'startup'),
        dsn: 'https://public@o1.ingest.de.sentry.io/1',
      );
      await ErrorReporting.debugInitFuture;

      expect(ErrorReporting.active, isFalse);
      expect(identical(FlutterError.onError, origFlutterOnError), isTrue);
      expect(identical(PlatformDispatcher.instance.onError, origPlatformOnError), isTrue);
      expect(await ErrorReporting.sendTestEvent(), isFalse);
    });

    test('sendTestEvent sends a tagged event while active and returns false once disabled', () async {
      ErrorReporting.gate.reset();
      addTearDown(() async {
        ErrorReporting.debugWaitBeforeInit = null;
        SentryErrorReporting.debugInitSentry = null;
        ErrorReporting.resetForTesting();
        ErrorReporting.gate.reset();
        await Sentry.close();
      });

      final transport = _RecordingTransport();
      ErrorReporting.debugWaitBeforeInit = () async {};
      SentryErrorReporting.debugInitSentry = (configureOptions) async {
        final opts = SentryFlutterOptions();
        configureOptions(opts);
        await Sentry.init((o) {
          o.dsn = opts.dsn;
          o.beforeSend = opts.beforeSend;
          o.transport = transport;
        });
      };

      await ErrorReporting.run(() {}, dsn: 'https://public@o1.ingest.de.sentry.io/1');
      ErrorReporting.gate.update(true);
      await ErrorReporting.debugInitFuture;

      expect(await ErrorReporting.sendTestEvent(), isTrue);
      expect(transport.sent.single, allOf(contains('"section":"admin"'), contains('"test":"true"')));

      ErrorReporting.gate.update(false);
      expect(await ErrorReporting.sendTestEvent(), isFalse);
    });
  });

  group('web ContentReady.whenIdle deferral and Dart HttpTransport (ADR-195)', _registerWebIdleSentryTests);
}

const _testDsn = 'https://public@o1.ingest.de.sentry.io/1';

void _tearDownWebIdleSentry() {
  addTearDown(() async {
    ErrorReporting.debugWaitBeforeInit = null;
    SentryErrorReporting.debugInitSentry = null;
    ErrorReporting.resetForTesting();
    ErrorReporting.gate.reset();
    ContentReady.resetForTest();
    await Sentry.close();
  });
}

Future<void> _initSentryWithTransport(
  FutureOr<void> Function(SentryFlutterOptions) configureOptions,
  Transport transport,
) async {
  final opts = SentryFlutterOptions();
  configureOptions(opts);
  await Sentry.init((o) {
    o.dsn = opts.dsn;
    o.beforeSend = opts.beforeSend;
    o.transport = transport;
  });
}

void _registerWebIdleSentryTests() {
  test('web boot waits for ContentReady.signal and afterIdle before loading backend', _testWebWaitsForIdle);
  test('web early-boot thrown, FlutterError, and PlatformDispatcher errors buffer and flush after idle',
      _testWebEarlyThrownErrorsFlushAfterIdle);
  test('web boot skips loading backend when gate turns off before ContentReady.signal', _testWebSkipsWhenGateOff);
  testWidgets('non-web boot keeps post-frame deferral without waiting for ContentReady.signal', _testNonWebDeferral);
  test('web backend disables WebSdkIntegration and uses NoOpTransport while non-web keeps native defaults',
      _testWebHttpTransportOptions);
  test('resetForTesting clears debugWaitBeforeInit hook so later tests do not inherit override', () {
    ErrorReporting.debugWaitBeforeInit = () async {};
    expect(ErrorReporting.debugWaitBeforeInit, isNotNull);
    ErrorReporting.resetForTesting();
    expect(ErrorReporting.debugWaitBeforeInit, isNull);
  });
}

typedef _WebIdleHarness = ({
  _RecordingTransport transport,
  int Function() loadCalls,
  void Function() flushIdle,
  bool Function() hasIdleCallback,
});

_WebIdleHarness _setupWebIdleHarness() {
  ErrorReporting.gate.reset();
  ContentReady.resetForTest();
  _tearDownWebIdleSentry();

  void Function()? runIdle;
  ContentReady.debugIsWebOverride = true;
  ContentReady.debugAfterIdleOverride = (cb) => runIdle = cb;

  var loads = 0;
  final transport = _RecordingTransport();
  ErrorReporting.debugLoadBackend = () async {
    loads++;
    return createSentryBackend();
  };
  SentryErrorReporting.debugInitSentry = (cfg) => _initSentryWithTransport(cfg, transport);
  return (
    transport: transport,
    loadCalls: () => loads,
    flushIdle: () => runIdle!(),
    hasIdleCallback: () => runIdle != null,
  );
}

Future<void> _testWebWaitsForIdle() async {
  final h = _setupWebIdleHarness();
  await ErrorReporting.run(
    () => ErrorReporting.capture(StateError('pre-idle mina@example.com'), StackTrace.current, section: 'startup'),
    dsn: _testDsn,
  );
  await Future<void>.delayed(Duration.zero);
  expect(h.loadCalls(), 0);

  ContentReady.signal();
  await Future<void>.delayed(Duration.zero);
  expect((h.loadCalls(), h.hasIdleCallback()), (0, true));

  ErrorReporting.gate.update(true);
  h.flushIdle();
  await ErrorReporting.debugInitFuture;
  await ErrorReporting.debugLastFlushFuture;
  expect((h.loadCalls(), ErrorReporting.active), (1, true));
  expect(h.transport.sent.single, contains('pre-idle [email]'));
}

Future<void> _testWebEarlyThrownErrorsFlushAfterIdle() async {
  final origFlutterOnError = FlutterError.onError;
  final origPlatformOnError = PlatformDispatcher.instance.onError;
  FlutterError.onError = (_) {};
  PlatformDispatcher.instance.onError = (_, _) => true;
  addTearDown(() {
    FlutterError.onError = origFlutterOnError;
    PlatformDispatcher.instance.onError = origPlatformOnError;
  });
  final h = _setupWebIdleHarness();

  await expectLater(
    () => ErrorReporting.run(() => throw StateError('early web throw mina@example.com'), dsn: _testDsn),
    throwsStateError,
  );
  FlutterError.onError!(FlutterErrorDetails(
    exception: StateError('early web flutter 01234567890'),
    stack: StackTrace.current,
  ));
  PlatformDispatcher.instance.onError!(StateError('early web platform'), StackTrace.current);
  await Future<void>.delayed(Duration.zero);
  expect((h.loadCalls(), h.transport.sent.isEmpty), (0, true));

  ErrorReporting.gate.update(true);
  ContentReady.signal();
  h.flushIdle();
  await ErrorReporting.debugInitFuture;
  await ErrorReporting.debugLastFlushFuture;
  expect((h.loadCalls(), ErrorReporting.active), (1, true));
  expect(h.transport.sent, [
    allOf(contains('early web throw [email]'), contains('"section":"startup"')),
    allOf(contains('early web flutter [number]'), contains('"section":"flutter_error"')),
    allOf(contains('early web platform'), contains('"section":"platform_error"')),
  ]);
}

Future<void> _testWebSkipsWhenGateOff() async {
  ErrorReporting.gate.reset();
  ContentReady.resetForTest();
  _tearDownWebIdleSentry();

  ContentReady.debugIsWebOverride = true;
  ContentReady.debugAfterIdleOverride = (cb) => cb();
  var loadCalls = 0;
  ErrorReporting.debugLoadBackend = () async {
    loadCalls++;
    return createSentryBackend();
  };

  await ErrorReporting.run(() {}, dsn: _testDsn);
  ErrorReporting.gate.update(false);
  ContentReady.signal();
  await ErrorReporting.debugInitFuture;
  expect((loadCalls, ErrorReporting.active), (0, false));
}

Future<void> _testNonWebDeferral(WidgetTester tester) async {
  ErrorReporting.gate.reset();
  ContentReady.resetForTest();
  _tearDownWebIdleSentry();

  ContentReady.debugIsWebOverride = false;
  var loadCalls = 0;
  ErrorReporting.debugLoadBackend = () async {
    loadCalls++;
    return createSentryBackend();
  };
  SentryErrorReporting.debugInitSentry = (_) async {};

  await ErrorReporting.run(() {}, dsn: _testDsn);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 500));
  await ErrorReporting.debugInitFuture;
  expect((ContentReady.signalled, loadCalls, ErrorReporting.active), (false, 1, true));
}

Future<SentryFlutterOptions> _captureConfiguredOptions({
  required bool isWeb,
  required Transport initialTransport,
}) async {
  ErrorReporting.gate.reset();
  ContentReady.resetForTest();
  ContentReady.debugIsWebOverride = isWeb;
  ErrorReporting.debugWaitBeforeInit = () async {};
  late SentryFlutterOptions captured;
  SentryErrorReporting.debugInitSentry = (configureOptions) async {
    captured = SentryFlutterOptions()..transport = initialTransport;
    configureOptions(captured);
  };
  ErrorReporting.gate.update(true);
  await ErrorReporting.run(() {}, dsn: _testDsn);
  await ErrorReporting.debugInitFuture;
  ErrorReporting.resetForTesting();
  return captured;
}

Future<void> _testWebHttpTransportOptions() async {
  _tearDownWebIdleSentry();
  final defaultNoOpType = SentryOptions().transport.runtimeType;
  final webOpts = await _captureConfiguredOptions(isWeb: true, initialTransport: _RecordingTransport());
  expect(
    (webOpts.autoInitializeNativeSdk, webOpts.enableScopeSync, webOpts.transport.runtimeType),
    (false, false, defaultNoOpType),
  );

  final nativeTransport = _RecordingTransport();
  final nativeOpts = await _captureConfiguredOptions(isWeb: false, initialTransport: nativeTransport);
  expect(
    (nativeOpts.autoInitializeNativeSdk, nativeOpts.enableScopeSync, identical(nativeOpts.transport, nativeTransport)),
    (true, true, true),
  );
}

class _FakeSentryRepo extends AdminBackend {
  final Map<String, Map<String, dynamic>> docs;
  final saves = <String, List<Map<String, dynamic>>>{};
  final _ctrls = <String, StreamController<AdminDoc?>>{};

  _FakeSentryRepo([Map<String, Map<String, dynamic>>? initial]) : docs = {...?initial};

  @override
  String get actor => 'owner@church.org';

  @override
  Stream<List<AdminDoc>> watch(String collection) => Stream.value(const []);

  @override
  Stream<AdminDoc?> watchDoc(String path) {
    final c = _ctrls.putIfAbsent(path, () => StreamController<AdminDoc?>.broadcast());
    scheduleMicrotask(() {
      if (!c.isClosed) c.add(docs.containsKey(path) ? AdminDoc(path.split('/').last, docs[path]!) : null);
    });
    return c.stream;
  }

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async => id ?? 'new';

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {
    saves.putIfAbsent(path, () => []).add(data);
    docs[path] = {...?docs[path], ...data};
    _ctrls[path]?.add(AdminDoc(path.split('/').last, docs[path]!));
  }

  Map<String, dynamic>? lastSave(String path) => saves[path]?.last;

  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {}
  @override
  Future<void> delete(String collection, String id) async {}
  @override
  Future<void> reorder(String collection, List<String> ids, {int base = 0}) async {}
  @override
  Future<void> setAdmin(String uid, {required String email, required String role}) async {}
  @override
  Future<void> removeAdmin(String uid) async {}
}

