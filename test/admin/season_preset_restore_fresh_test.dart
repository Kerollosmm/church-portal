import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/season_behavior_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

final _start = DateTime.utc(2027, 4, 25, 4);
final _end = DateTime.utc(2027, 5, 1, 22);
final _now = DateTime.utc(2027, 4, 20, 10);
final _t1 = DateTime.utc(2027, 4, 19, 8);

/// Stamps `updatedAt` / `updatedBy` on every season write like Firestore's
/// server timestamp, so freshness tokens advance after each commit.
class _StampingBackend extends TestAdminBackend {
  var _tick = 0;
  _StampingBackend({super.initialCollections, super.initialDocs});

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {
    final prev = Map<String, dynamic>.from(docs[path] ?? const {});
    await super.saveDoc(path, data);
    if (path.startsWith('seasons/')) {
      _tick++;
      docs[path] = {...prev, ...data, 'updatedAt': _t1.add(Duration(minutes: _tick)), 'updatedBy': actor};
    }
  }
}

SeasonPreset _preset() => SeasonPreset(
      seasonId: 'hw27',
      seasonKey: 'holy_week',
      startsAt: _start,
      endsAt: _end,
      options: const [PresetOption.hideMeetings, PresetOption.replaceRegular],
      previous: const {PresetPrev.seasonActive: false, PresetPrev.replacesRegular: false},
      isStaged: false,
    );

Map<String, dynamic> _season() => {
      'key': 'holy_week',
      'nameAr': 'أسبوع الآلام',
      'startsAt': _start,
      'endsAt': _end,
      'active': true,
      'replacesRegular': true,
      'updatedAt': _t1,
    };

_StampingBackend _repo() => _StampingBackend(
      initialCollections: {
        'seasons': [AdminDoc('hw27', _season())],
      },
      initialDocs: {
        'settings/features': {'seasonPreset': _preset().toMap()},
        'seasons/hw27': _season(),
      },
    );

void main() {
  setUpAll(CairoTime.ensureInitialized);

  test('restoreSeasonWorkspacePresetFresh returns the post-restore season stamp', () async {
    final repo = _repo();
    final res = await restoreSeasonWorkspacePresetFresh(repo, 'hw27', previousUpdatedAt: _t1);
    expect(res.restoredSeason['active'], isFalse);
    expect(res.mismatched, isFalse);
    expect(res.updatedAt, repo.docs['seasons/hw27']!['updatedAt']);
    expect(res.updatedAt, isNot(_t1));

    final none = await restoreSeasonWorkspacePresetFresh(repo, 'other');
    expect(none.restoredSeason, isEmpty);
    expect(none.updatedAt, isNull);
  });

  testWidgets('restoring a preset adopts the fresh updatedAt so the next save is not a false conflict, and calls onClean', (tester) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = _repo();
    final def = collectionById('seasons')!;
    final key = GlobalKey<DocEditorState>();
    var cleanCalls = 0;
    await tester.pumpWidget(adminTestApp(
      DocEditor(
        key: key,
        title: def.labelAr,
        fields: def.fields,
        def: def,
        repo: repo,
        docId: 'hw27',
        watchDoc: () => repo.watchDoc('seasons/hw27'),
        now: () => _now,
        data: _season(),
        popOnSave: false,
        onClean: () => cleanCalls++,
        onSave: (m) => repo.update('seasons', 'hw27', m),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('ws-restore-preset')));
    await tester.tap(find.byKey(const Key('ws-restore-preset')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ws-restore-preset-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('editor-save-error')), findsNothing);
    expect(key.currentState!.dirty, isFalse);
    expect(cleanCalls, greaterThanOrEqualTo(1));
    final restoredStamp = repo.docs['seasons/hw27']!['updatedAt'];

    await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'أسبوع الآلام ٢٠٢٧');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('unsaved-bar-save')));
    await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('editor-save-error')), findsNothing);
    expect(repo.docs['seasons/hw27']!['nameAr'], 'أسبوع الآلام ٢٠٢٧');
    expect(repo.docs['seasons/hw27']!['updatedAt'], isNot(restoredStamp));
    expect(tester.takeException(), isNull);
  });
}
