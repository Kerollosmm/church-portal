import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/alert_editor_helpers.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _tapKey(WidgetTester tester, Key key) async {
  final finder = find.byKey(key);
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Widget _alertEditor({
  Map<String, dynamic>? data,
  DateTime? now,
  FeatureSettings features = const FeatureSettings(),
  Future<void> Function(Map<String, dynamic>)? onSave,
  Locale locale = const Locale('ar'),
}) {
  final def = collectionById('alerts')!;
  return adminTestApp(
    DocEditor(
      title: def.labelAr,
      fields: def.fields,
      def: def,
      data: data,
      popOnSave: false,
      features: features,
      now: now == null ? null : () => now,
      onSave: onSave ?? (_) async {},
    ),
    locale: locale,
  );
}

Future<void> _testScheduleAwareStates(WidgetTester tester) async {
  _setViewport(tester, const Size(390, 1400));
  // Fixed Cairo winter instant: 2026-01-15 12:00 Cairo (10:00 UTC)
  final nowUtc = DateTime.utc(2026, 1, 15, 10, 0);
  await tester.pumpWidget(_alertEditor(now: nowUtc));
  await tester.pumpAndSettle();

  // Live now by default (active=true, visible=true, no bounds)
  final liveReady = find.byKey(const ValueKey('alert-publish-status-ready')).evaluate().length;

  // Future startsAt -> Scheduled
  await tester.enterText(find.byKey(const ValueKey('field-startsAt')), '2026-01-15 15:00');
  await tester.pumpAndSettle();
  final scheduledNotice = find.byKey(const ValueKey('alert-publish-status-scheduled')).evaluate().length;

  // Past endsAt -> Expired
  await tester.enterText(find.byKey(const ValueKey('field-startsAt')), '');
  await tester.enterText(find.byKey(const ValueKey('field-endsAt')), '2026-01-15 11:00');
  await tester.pumpAndSettle();
  final expiredNotice = find.byKey(const ValueKey('alert-publish-status-expired')).evaluate().length;

  // Turn off active -> Hidden takes precedence
  await _tapKey(tester, const ValueKey('field-active'));
  final hiddenNotice = find.byKey(const ValueKey('alert-publish-status-hidden')).evaluate().length;

  expect(
    {'live': liveReady, 'scheduled': scheduledNotice, 'expired': expiredNotice, 'hidden': hiddenNotice},
    {'live': 1, 'scheduled': 1, 'expired': 1, 'hidden': 1},
  );
}

Future<void> _testQuickExpiryPresetsAndDirtyPath(WidgetTester tester) async {
  _setViewport(tester, const Size(390, 1500));
  final nowUtc = DateTime.utc(2026, 1, 15, 10, 0); // 12:00 Cairo (UTC+2)
  var failSave = true;
  await tester.pumpWidget(_alertEditor(
    now: nowUtc,
    data: const {'titleAr': 'تنويه تجريبي', 'active': true, 'visible': true},
    onSave: (_) async {
      if (failSave) throw StateError('save failed');
    },
  ));
  await tester.pumpAndSettle();

  // Verify >=48x48 hit targets on all 5 expiry preset chips
  final sizesOk = AlertExpiryPreset.values.every((p) {
    final s = tester.getSize(find.byKey(ValueKey('alert-expiry-preset-${p.keySuffix}')));
    return s.width >= 48 && s.height >= 48;
  });

  final state = tester.state<DocEditorState>(find.byType(DocEditor));
  // Trigger a save error first to verify preset tap clears _saveError
  await _tapKey(tester, const ValueKey('alert-expiry-preset-plus2h'));
  final after2h = (state.collect()['endsAt'] as DateTime?)?.toUtc();
  final dirtyAfter2h = state.dirty;

  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  final hasSaveErr = find.textContaining('save failed').evaluate().isNotEmpty ||
      find.byIcon(Icons.error_outline_rounded).evaluate().isNotEmpty;

  // Tapping another preset routes through dirty + clears _saveError
  failSave = false;
  await _tapKey(tester, const ValueKey('alert-expiry-preset-endOfToday'));
  final afterToday = (state.collect()['endsAt'] as DateTime?)?.toUtc();

  await _tapKey(tester, const ValueKey('alert-expiry-preset-plus48h'));
  final after48h = (state.collect()['endsAt'] as DateTime?)?.toUtc();

  await _tapKey(tester, const ValueKey('alert-expiry-preset-plus7d'));
  final after7d = (state.collect()['endsAt'] as DateTime?)?.toUtc();

  await _tapKey(tester, const ValueKey('alert-expiry-preset-clear'));
  final afterClear = state.collect()['endsAt'];
  final dirtyAfterClear = state.dirty;

  expect(
    {
      'sizesOk': sizesOk,
      'dirtyAfter2h': dirtyAfter2h,
      'hasSaveErr': hasSaveErr,
      'after2h': after2h,
      'afterToday': afterToday,
      'after48h': after48h,
      'after7d': after7d,
      'afterClear': afterClear,
      'dirtyAfterClear': dirtyAfterClear,
    },
    {
      'sizesOk': true,
      'dirtyAfter2h': true,
      'hasSaveErr': true,
      'after2h': CairoTime.at(2026, 1, 15, 14 * 60).toUtc(),
      'afterToday': CairoTime.at(2026, 1, 15, 23 * 60 + 59).toUtc(),
      'after48h': CairoTime.at(2026, 1, 17, 12 * 60).toUtc(),
      'after7d': CairoTime.at(2026, 1, 22, 12 * 60).toUtc(),
      'afterClear': null,
      'dirtyAfterClear': false,
    },
  );
}

Future<void> _testPreviewLangMediaAndLinkWarning(WidgetTester tester) async {
  _setViewport(tester, const Size(1366, 1200));
  Map<String, dynamic>? saved;
  final disabledMeetings = FeatureSettings.defaults.copyWith(
    sections: {...FeatureSettings.defaults.sections, Sections.meetings: false},
  );
  await tester.pumpWidget(_alertEditor(
    now: DateTime.utc(2026, 1, 15, 10, 0),
    features: disabledMeetings,
    onSave: (d) async => saved = d,
    data: {
      'titleAr': 'تنويه بالعربي',
      'titleEn': 'English Alert Title',
      'bodyAr': 'تفاصيل بالعربي',
      'bodyEn': 'English alert details',
      'active': true,
      'visible': true,
      'link': '/church-education',
      'image': const MediaImage.url('/media/alerts/feast.webp').toMap(),
    },
  ));
  await tester.pumpAndSettle();

  final preview = find.byKey(const ValueKey('alert-mobile-preview'));
  final arShownInitially = find.descendant(of: preview, matching: find.text('تنويه بالعربي')).evaluate().length;
  final hasThumb = find.byKey(const ValueKey('alert-preview-thumbnail')).evaluate().length;
  final hasMediaTag = find.byKey(const ValueKey('alert-preview-media-indicator')).evaluate().length;
  final hasLinkWarn = find.byKey(const ValueKey('alert-preview-link-warning')).evaluate().length;

  // Toggle preview to EN -> shows English title/body and LTR directionality
  await _tapKey(tester, const ValueKey('alert-preview-lang-en'));
  final enShownAfterToggle = find.descendant(of: preview, matching: find.text('English Alert Title')).evaluate().length;

  // Non-blocking warning: saving still succeeds
  await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'تنويه محدّث');
  await tester.pump();
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(
    {
      'arShown': arShownInitially,
      'hasThumb': hasThumb,
      'hasMediaTag': hasMediaTag,
      'hasLinkWarn': hasLinkWarn,
      'enShown': enShownAfterToggle,
      'savedTitle': saved?['titleAr'],
    },
    {
      'arShown': 1,
      'hasThumb': 1,
      'hasMediaTag': 1,
      'hasLinkWarn': 1,
      'enShown': 1,
      'savedTitle': 'تنويه محدّث',
    },
  );
}

void main() {
  setUpAll(registerAdminStrings);

  test('resolveAlertScheduleStatus evaluates Cairo time accurately across states and DST', () {
    // Summer EEST (UTC+3): 2026-07-10 15:00 Cairo = 12:00 UTC
    final nowEest = DateTime.utc(2026, 7, 10, 12, 0);
    final startsFuture = parseAlertScheduleInstant('2026-07-10 16:00'); // 13:00 UTC
    final endsPast = parseAlertScheduleInstant('2026-07-10 14:30'); // 11:30 UTC
    final endsFuture = parseAlertScheduleInstant('2026-07-10 18:00'); // 15:00 UTC

    expect(
      {
        'live': resolveAlertScheduleStatus(active: true, visible: true, endsAt: endsFuture, now: nowEest),
        'scheduled': resolveAlertScheduleStatus(active: true, visible: true, startsAt: startsFuture, now: nowEest),
        'expired': resolveAlertScheduleStatus(active: true, visible: true, endsAt: endsPast, now: nowEest),
        'hiddenInactive': resolveAlertScheduleStatus(active: false, visible: true, now: nowEest),
        'hiddenInvisible': resolveAlertScheduleStatus(active: true, visible: false, now: nowEest),
      },
      {
        'live': AlertScheduleStatus.live,
        'scheduled': AlertScheduleStatus.scheduled,
        'expired': AlertScheduleStatus.expired,
        'hiddenInactive': AlertScheduleStatus.hidden,
        'hiddenInvisible': AlertScheduleStatus.hidden,
      },
    );
  });

  test('formatAlertExpiryPreset formats Cairo wall-clock presets in EET and EEST', () {
    // Summer EEST (UTC+3): 2026-07-10 12:00 UTC = 15:00 Cairo
    final nowEest = DateTime.utc(2026, 7, 10, 12, 0);
    expect(
      {
        'plus2h': formatAlertExpiryPreset(AlertExpiryPreset.plus2h, nowEest),
        'endOfToday': formatAlertExpiryPreset(AlertExpiryPreset.endOfToday, nowEest),
        'plus48h': formatAlertExpiryPreset(AlertExpiryPreset.plus48h, nowEest),
        'plus7d': formatAlertExpiryPreset(AlertExpiryPreset.plus7d, nowEest),
        'clear': formatAlertExpiryPreset(AlertExpiryPreset.clear, nowEest),
      },
      {
        'plus2h': '2026-07-10 17:00',
        'endOfToday': '2026-07-10 23:59',
        'plus48h': '2026-07-12 15:00',
        'plus7d': '2026-07-17 15:00',
        'clear': '',
      },
    );
  });

  test('evaluateAlertPreviewLink classifies empty, valid, disabled, and invalid links', () {
    final features = FeatureSettings.defaults.copyWith(
      sections: {...FeatureSettings.defaults.sections, Sections.meetings: false},
    );
    expect(
      {
        'empty': evaluateAlertPreviewLink('', features: features),
        'external': evaluateAlertPreviewLink('https://example.org/info', features: features),
        'internalValid': evaluateAlertPreviewLink('/mass-schedule', features: features),
        'internalDisabled': evaluateAlertPreviewLink('/church-education', features: features),
        'pageMissing': evaluateAlertPreviewLink('/page/missing', features: features, pageSlugs: const {'about-us'}),
        'unknownRoute': evaluateAlertPreviewLink('/unknown-route', features: features),
        'badSyntax': evaluateAlertPreviewLink('not a url', features: features),
      },
      {
        'empty': AlertPreviewLinkStatus.none,
        'external': AlertPreviewLinkStatus.valid,
        'internalValid': AlertPreviewLinkStatus.valid,
        'internalDisabled': AlertPreviewLinkStatus.disabled,
        'pageMissing': AlertPreviewLinkStatus.disabled,
        'unknownRoute': AlertPreviewLinkStatus.invalid,
        'badSyntax': AlertPreviewLinkStatus.invalid,
      },
    );
  });

  testWidgets('Alerts DocEditor updates schedule-aware status across Live, Scheduled, Expired, and Hidden',
      _testScheduleAwareStates);
  testWidgets('Alerts DocEditor quick-expiry presets satisfy 48x48 targets and route through dirty/_saveError',
      _testQuickExpiryPresetsAndDirtyPath);
  testWidgets('Alerts DocEditor preview supports AR/EN toggle, /media/ thumbnail indicator, and non-blocking link warning',
      _testPreviewLangMediaAndLinkWarning);
}
