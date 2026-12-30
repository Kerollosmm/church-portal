import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/bidi.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart' show BlockTypes;
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/confirm_named.dart';
import 'package:church_portal/ui/admin/freshness_stamp.dart';
import 'package:church_portal/ui/admin/save_diff.dart';
import 'package:church_portal/ui/admin/season_behavior_panel.dart';
import 'package:church_portal/ui/admin/validators/admin_block_validators.dart';
import 'package:church_portal/ui/admin/validators/admin_editor_helpers.dart' show deepCopyValue;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

class _PresetRepo extends TestAdminBackend {
  final Map<String, Map<String, dynamic>> presetDocs;
  Map<String, Map<String, dynamic>> lastSaved = {};

  _PresetRepo(this.presetDocs);

  @override
  Future<void> saveDocsFresh(
    List<String> paths,
    Map<String, Map<String, dynamic>> Function(Map<String, Map<String, dynamic>?> current) build,
  ) async {
    final current = {for (final p in paths) p: presetDocs[p]};
    lastSaved = build(current);
  }
}

void _testValidatorsAndDeepCopy() {
  test('validateLinkBlockUrl validates required, public routes, external URLs, and rejects unsafe schemes', () {
    expect(validateLinkBlockUrl(''), 'required');
    expect(validateLinkBlockUrl('   '), 'required');
    expect(validateLinkBlockUrl('/news'), isNull);
    expect(validateLinkBlockUrl('https://church.example.org/events'), isNull);
    expect(validateLinkBlockUrl('/admin'), 'invalidPublicUrl');
    expect(validateLinkBlockUrl('javascript:alert(1)'), 'invalidPublicUrl');
  });

  test('validateParagraphBlock requires at least one non-empty language for paragraph blocks only', () {
    expect(validateParagraphBlock({'textAr': '', 'textEn': ''}, BlockTypes.heading), isNull);
    expect(validateParagraphBlock({'textAr': '   ', 'textEn': ''}, BlockTypes.paragraph), 'blockParagraphRequired');
    expect(validateParagraphBlock({'textAr': 'فقرة', 'textEn': ''}, BlockTypes.paragraph), isNull);
    expect(validateParagraphBlock({'textAr': '', 'textEn': 'Paragraph'}, BlockTypes.paragraph), isNull);
  });

  test('deepCopyValue clones nested maps and lists without mutating source', () {
    final original = <String, dynamic>{
      'title': 'a',
      'nested': <String, dynamic>{'flag': true},
      'items': <dynamic>[
        <String, dynamic>{'k': 1},
        'x',
      ],
    };
    final copy = deepCopyValue(original) as Map<String, dynamic>;
    (copy['nested'] as Map<String, dynamic>)['flag'] = false;
    ((copy['items'] as List<dynamic>)[0] as Map<String, dynamic>)['k'] = 99;

    expect((original['nested'] as Map<String, dynamic>)['flag'], isTrue);
    expect(((original['items'] as List<dynamic>)[0] as Map<String, dynamic>)['k'], 1);
  });
}

void _testRestorePreset() {
  test('restoreSeasonWorkspacePreset restores matching preset and skips missing or different seasonId', () async {
    final preset = SeasonPreset(
      seasonId: 'lent-2026',
      seasonKey: 'greatLent',
      options: const [PresetOption.heroMotionOff, PresetOption.hideMeetings],
      previous: const {
        PresetPrev.heroMotion: true,
        PresetPrev.seasonActive: false,
      },
    );

    final matchRepo = _PresetRepo({
      'settings/features': {'seasonPreset': preset.toMap()},
      'seasons/lent-2026': {'active': true},
    });
    await restoreSeasonWorkspacePreset(matchRepo, 'lent-2026');
    expect(matchRepo.lastSaved, isNotEmpty);
    expect(matchRepo.lastSaved.containsKey('settings/features'), isTrue);
    expect(matchRepo.lastSaved['settings/features']!['heroMotion'], isTrue);

    final mismatchRepo = _PresetRepo({
      'settings/features': {'seasonPreset': preset.toMap()},
    });
    await restoreSeasonWorkspacePreset(mismatchRepo, 'easter-2026');
    expect(mismatchRepo.lastSaved, isEmpty);

    final emptyRepo = _PresetRepo({});
    await restoreSeasonWorkspacePreset(emptyRepo, 'lent-2026');
    expect(emptyRepo.lastSaved, isEmpty);
  });
}

void _testWidgets() {
  testWidgets('AdminFreshnessStamp renders undated, fresh, stale badge, and CopyWhatsAppButton taps', (tester) async {
    final now = DateTime.utc(2026, 12, 25, 12, 0);
    var copies = 0;

    await tester.pumpWidget(adminTestApp(
      Scaffold(
        body: Column(
          children: [
            AdminFreshnessStamp(updatedAt: null, nowCairo: now),
            AdminFreshnessStamp(updatedAt: null, nowCairo: now, sectionLevel: true),
            AdminFreshnessStamp(updatedAt: now.subtract(const Duration(days: 2)), updatedBy: 'u1', nowCairo: now),
            AdminFreshnessStamp(updatedAt: now.subtract(const Duration(days: 40)), updatedBy: '', nowCairo: now),
            CopyWhatsAppButton(onPressed: () => copies++),
            const CopyWhatsAppButton(key: ValueKey('disabled-wa-btn'), onPressed: null),
          ],
        ),
      ),
      locale: const Locale('en'),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('stale-stamp-badge')), findsOneWidget);
    expect(find.textContaining('u1'), findsOneWidget);
    expect(find.textContaining('— —'), findsOneWidget);
    expect(find.text('Share on WhatsApp'), findsNWidgets(2));

    final enabledBtnFinder = find.byType(CopyWhatsAppButton).first;
    final btnSize = tester.getSize(enabledBtnFinder);
    expect(btnSize.width, greaterThanOrEqualTo(48));
    expect(btnSize.height, greaterThanOrEqualTo(48));

    await tester.tap(enabledBtnFinder);
    expect(copies, 1);

    final disabledBtn = tester.widget<TextButton>(
      find.descendant(
        of: find.byKey(const ValueKey('disabled-wa-btn')),
        matching: find.byType(TextButton),
      ),
    );
    expect(disabledBtn.onPressed, isNull);
  });

  testWidgets('confirmSaveDiff renders metadata, changedOnly, old->new, overflow, and returns choice', (tester) async {
    bool? result;
    const diff = SaveDiffSummary(
      rows: [
        SaveDiffRow(label: 'Title', oldValue: 'Old', newValue: 'New'),
        SaveDiffRow(label: 'Secret', changedOnly: true),
      ],
      overflowCount: 3,
    );

    await tester.pumpWidget(adminTestApp(
      Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            key: const ValueKey('open-diff'),
            onPressed: () async {
              result = await confirmSaveDiff(ctx, diff, metadataLine: 'Saved by admin');
            },
            child: const Text('Open'),
          ),
        ),
      ),
      locale: const Locale('en'),
    ));

    await tester.tap(find.byKey(const ValueKey('open-diff')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('save-diff-list')), findsOneWidget);
    expect(find.byKey(const ValueKey('revert-meta-line')), findsOneWidget);
    expect(find.byKey(const ValueKey('save-diff-more')), findsOneWidget);
    expect(find.text('${firstStrongIsolate('Old')} → ${firstStrongIsolate('New')}'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });
}

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
    registerAdminStrings();
  });

  group('validators & deepCopyValue', _testValidatorsAndDeepCopy);
  group('season workspace restore preset', _testRestorePreset);
  group('freshness stamp & confirmSaveDiff widgets', _testWidgets);
}
