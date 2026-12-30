import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/domain/bidi.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/admin_validators.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/schedule_date_preview.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

class _FlakyPreviewBackend extends TestAdminBackend {
  Object? nextError;
  int getActiveCalls = 0;

  _FlakyPreviewBackend({super.initialCollections, super.initialDocs, this.nextError});

  @override
  Future<List<AdminDoc>> getActiveOnce(String collection) async {
    getActiveCalls++;
    final err = nextError;
    if (err != null) throw err;
    return super.getActiveOnce(collection);
  }
}

void _testFormatAdminErrorPlainLocalized() {
  final mappedCodes = <String, String>{
    'permission-denied': 'adminErrPermissionDenied',
    'unavailable': 'adminErrUnavailable',
    'unauthenticated': 'adminErrUnauthenticated',
    'deadline-exceeded': 'adminErrDeadlineExceeded',
    'not-found': 'adminErrNotFound',
    'resource-exhausted': 'adminErrResourceExhausted',
    'failed-precondition': 'adminErrFailedPrecondition',
    'aborted': 'adminErrAborted',
    'cancelled': 'adminErrCancelled',
  };
  final bracketRe = RegExp(r'\[[a-z_-]+\]');

  for (final entry in mappedCodes.entries) {
    final err = FirebaseException(plugin: 'cloud_firestore', code: entry.key, message: 'RAW_SECRET_MSG');
    final ar = formatAdminError(err, isAr: true);
    final en = formatAdminError(err, isAr: false);
    expect(ar, adminStrings[entry.value]![0]);
    expect(en, adminStrings[entry.value]![1]);
    expect(bracketRe.hasMatch(ar), isFalse);
    expect(bracketRe.hasMatch(en), isFalse);
    expect(ar, isNot(contains('RAW_SECRET_MSG')));
    expect(en, isNot(contains('RAW_SECRET_MSG')));
  }

  for (final fallback in <Object>[
    FirebaseException(plugin: 'cloud_firestore', code: 'internal', message: 'INTERNAL_SECRET'),
    FirebaseException(plugin: 'cloud_firestore', code: '', message: 'RAW_MESSAGE'),
    FirebaseException(plugin: '', code: ''),
    Exception('RAW_EXCEPTION'),
    StateError('RAW_STATE_ERROR'),
  ]) {
    final ar = formatAdminError(fallback, isAr: true);
    final en = formatAdminError(fallback, isAr: false);
    expect(ar, adminStrings['adminErrGeneric']![0]);
    expect(en, adminStrings['adminErrGeneric']![1]);
    expect(bracketRe.hasMatch(ar), isFalse);
    expect(bracketRe.hasMatch(en), isFalse);
  }
}

Future<void> _verifyPreviewErrorAndRetry(
  WidgetTester tester, {
  required Locale locale,
  required Object error,
  required String expectedMessage,
  required String expectedRetryLabel,
}) async {
  final captures = <(Object, StackTrace?, Map<String, String>)>[];
  final prevSink = ErrorReporting.debugSink;
  ErrorReporting.debugSink = (e, st, tags) => captures.add((e, st, tags));
  addTearDown(() => ErrorReporting.debugSink = prevSink);

  final repo = _FlakyPreviewBackend(
    nextError: error,
    initialDocs: {'settings/features': {}},
    initialCollections: {
      'liturgies': [
        AdminDoc('l-1', {'type': 'mass', 'nameAr': 'قداس الأحد', 'weekday': 7, 'start': '07:00', 'visible': true}),
      ],
      'seasons': [],
    },
  );

  await tester.pumpWidget(adminTestApp(
    Scaffold(
      body: Builder(
        builder: (ctx) => ElevatedButton(
          onPressed: () => showScheduleDatePreview(ctx, repo: repo),
          child: const Text('open-preview'),
        ),
      ),
    ),
    locale: locale,
  ));
  await tester.pumpAndSettle();

  await tester.tap(find.text('open-preview'));
  await tester.pumpAndSettle();

  expect(find.byType(ScheduleDatePreviewSheet), findsNothing);
  expect(find.byType(SnackBar), findsOneWidget);
  expect(find.text(expectedMessage), findsOneWidget);
  expect(find.text(expectedRetryLabel), findsOneWidget);
  expect(captures.length, 1);
  expect(captures.single.$3['section'], 'admin_schedule_preview');
  expect(captures.single.$3['source'], 'load');

  repo.nextError = null;
  await tester.tap(find.text(expectedRetryLabel));
  await tester.pumpAndSettle();

  expect(find.byType(ScheduleDatePreviewSheet), findsOneWidget);
}

Map<String, dynamic> _imageToMap(MediaImage image) => <String, dynamic>{
      'source': image.source,
      if (image.url.isNotEmpty) 'url': image.url,
      if (image.mediaId.isNotEmpty) 'mediaId': image.mediaId,
      if (image.alt.isNotEmpty) 'alt': image.alt,
      if (image.w != null) 'w': image.w,
      if (image.h != null) 'h': image.h,
    };

Future<void> _verifyImageStatus(
  WidgetTester tester, {
  required Locale locale,
  required MediaImage image,
  required String expectedStatus,
}) async {
  final def = collectionById('pages')!;
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: 'Test Page',
      fields: def.fields,
      def: def,
      data: {'titleAr': 'صفحة', 'slug': 'page-1', 'image': _imageToMap(image)},
      onSave: (_) async {},
    ),
    locale: locale,
  ));
  await tester.pumpAndSettle();

  final statusWidget = tester.widget<Text>(find.byKey(const Key('imageStatus')));
  expect(statusWidget.data, expectedStatus);
  expect(find.textContaining('media/abc123'), findsNothing);
}

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
    registerAdminStrings();
  });

  test('formatAdminError returns plain localized strings with no bracketed codes or raw text', _testFormatAdminErrorPlainLocalized);

  group('showScheduleDatePreview error formatting and retry', () {
    testWidgets('Arabic RTL shows formatted Firebase error, reports without PII, and retries', (tester) async {
      await _verifyPreviewErrorAndRetry(
        tester,
        locale: const Locale('ar'),
        error: FirebaseException(plugin: 'cloud_firestore', code: 'unavailable', message: 'RAW_OFFLINE'),
        expectedMessage: adminStrings['adminErrUnavailable']![0],
        expectedRetryLabel: 'إعادة المحاولة',
      );
    });

    testWidgets('English LTR shows generic fallback for raw error, reports without PII, and retries', (tester) async {
      await _verifyPreviewErrorAndRetry(
        tester,
        locale: const Locale('en'),
        error: StateError('RAW_INTERNAL_FAILURE'),
        expectedMessage: adminStrings['adminErrGeneric']![1],
        expectedRetryLabel: 'Retry',
      );
    });
  });

  group('DocEditor _imageEditor status copy & BiDi isolation', () {
    testWidgets('Arabic RTL shows localized uploaded-image label without media/<id>', (tester) async {
      await _verifyImageStatus(
        tester,
        locale: const Locale('ar'),
        image: const MediaImage.inline('abc123'),
        expectedStatus: adminStrings['imageUploaded']![0],
      );
    });

    testWidgets('English LTR shows localized uploaded-image label with dimensions', (tester) async {
      await _verifyImageStatus(
        tester,
        locale: const Locale('en'),
        image: const MediaImage.inline('abc123', w: 800, h: 600),
        expectedStatus: '${adminStrings['imageUploaded']![1]} • ${ltrIsolate('800×600')}',
      );
    });

    testWidgets('Arabic RTL wraps remote image URLs in ltrIsolate', (tester) async {
      const url = 'https://example.com/cover.jpg';
      await _verifyImageStatus(
        tester,
        locale: const Locale('ar'),
        image: const MediaImage.url(url),
        expectedStatus: ltrIsolate(url),
      );
    });
  });
}
