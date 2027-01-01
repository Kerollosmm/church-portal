import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/assistant_admin.dart';
import 'package:church_portal/ui/admin/state_switch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

class _SingleSnapshotAssistantRepo extends TestAdminBackend {
  final Map<String, StreamController<AdminDoc?>> _ctrls = {};
  final bool emitInitially;
  bool failSave = false;
  int _rev = 0;
  DateTime _now = DateTime.utc(2027, 1, 1, 12);

  _SingleSnapshotAssistantRepo({
    super.initialDocs,
    this.emitInitially = true,
  });

  @override
  Stream<AdminDoc?> watchDoc(String path) {
    final c = _ctrls.putIfAbsent(path, () => StreamController<AdminDoc?>.broadcast());
    if (emitInitially) {
      scheduleMicrotask(() {
        if (!c.isClosed) {
          final d = docs[path];
          c.add(d == null ? null : AdminDoc(path.split('/').last, Map<String, dynamic>.from(d)));
        }
      });
    }
    return c.stream;
  }

  void push(String path, Map<String, dynamic>? data) {
    if (data == null) {
      docs.remove(path);
      _ctrls[path]?.add(null);
    } else {
      docs[path] = Map<String, dynamic>.from(data);
      _ctrls[path]?.add(AdminDoc(path.split('/').last, Map<String, dynamic>.from(data)));
    }
  }

  @override
  Future<DateTime?> saveDocFresh(
    String path,
    Map<String, dynamic> data, {
    DateTime? expectedUpdatedAt,
    bool allowCreate = false,
  }) async {
    if (failSave) {
      throw StateError('save failed');
    }
    _rev++;
    _now = _now.add(const Duration(seconds: 5));
    docs[path] = {...?docs[path], ...data, 'updatedAt': _now, 'rev': _rev};
    // Intentionally do NOT re-emit on watchDoc to simulate a cached/lagging
    // single-emission stream before Firestore snapshot echo arrives.
    return _now;
  }

  void dispose() {
    for (final c in _ctrls.values) {
      c.close();
    }
  }
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Bug 3: AI assistant toggle labels always match actual on/off state', () {
    testWidgets('waiting for persisted streams does not flash misleading ON/OFF toggle labels', (tester) async {
      final repo = _SingleSnapshotAssistantRepo(emitInitially: false);
      addTearDown(repo.dispose);

      await tester.pumpWidget(
        adminTestApp(
          Scaffold(body: AssistantSwitches(repo: repo, appCheckActive: true)),
          locale: const Locale('ar'),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('assistantSwitchesLoading')), findsOneWidget);
      expect(find.byKey(const Key('assistantSectionSwitch')), findsNothing);
      expect(find.byKey(const Key('assistantEnabledSwitch')), findsNothing);

      repo.push('settings/church', {'assistantEnabled': true});
      repo.push('settings/features', {'sections': {'assistant': false}});
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('assistantSwitchesLoading')), findsNothing);
      final sectionSw = tester.widget<AdminStateSwitch>(find.byKey(const Key('assistantSectionSwitch')));
      final enabledSw = tester.widget<AdminStateSwitch>(find.byKey(const Key('assistantEnabledSwitch')));
      expect(sectionSw.value, isFalse);
      expect(enabledSw.value, isTrue);
    });

    for (final locale in const [Locale('ar'), Locale('en')]) {
      final isAr = locale.languageCode == 'ar';
      testWidgets('persisted states and both-direction toggles match badges & switches (${locale.languageCode})',
          (tester) async {
        final handle = tester.ensureSemantics();
        try {
          for (final combo in const [(false, false), (true, false), (false, true), (true, true)]) {
            final (initSection, initEnabled) = combo;
            final t0 = DateTime.utc(2027, 1, 1, 10);
            final repo = _SingleSnapshotAssistantRepo(
              initialDocs: {
                'settings/church': {'assistantEnabled': initEnabled, 'updatedAt': t0},
                'settings/features': {
                  'sections': {'assistant': initSection, 'events': true},
                  'updatedAt': t0,
                },
              },
            );
            addTearDown(repo.dispose);

            await tester.pumpWidget(
              KeyedSubtree(
                key: ValueKey('combo-$initSection-$initEnabled-${locale.languageCode}'),
                child: adminTestApp(
                  Scaffold(body: AssistantSwitches(repo: repo, appCheckActive: true)),
                  locale: locale,
                ),
              ),
            );
            await tester.pumpAndSettle();

            void expectPair(bool expectedSection, bool expectedEnabled) {
              final sectionFinder = find.byKey(const Key('assistantSectionSwitch'));
              final enabledFinder = find.byKey(const Key('assistantEnabledSwitch'));
              final sectionSw = tester.widget<AdminStateSwitch>(sectionFinder);
              final enabledSw = tester.widget<AdminStateSwitch>(enabledFinder);

              final sectionSwitchFinder = find.descendant(of: sectionFinder, matching: find.byType(Switch));
              final enabledSwitchFinder = find.descendant(of: enabledFinder, matching: find.byType(Switch));
              final sectionWidget = tester.widget<Switch>(sectionSwitchFinder);
              final enabledWidget = tester.widget<Switch>(enabledSwitchFinder);
              final expectedSectionLabel =
                  expectedSection ? (isAr ? 'ظاهر' : 'Visible') : (isAr ? 'مخفي' : 'Hidden');
              final expectedEnabledLabel =
                  expectedEnabled ? (isAr ? 'مفعّل' : 'Enabled') : (isAr ? 'غير مفعّل' : 'Off');

              expect(sectionSw.value, expectedSection);
              expect(sectionWidget.value, expectedSection);
              expect(find.descendant(of: sectionFinder, matching: find.text(expectedSectionLabel)), findsOneWidget);
              expect(
                tester.getSemantics(sectionSwitchFinder).flagsCollection.isToggled,
                expectedSection ? Tristate.isTrue : Tristate.isFalse,
              );

              expect(enabledSw.value, expectedEnabled);
              expect(enabledWidget.value, expectedEnabled);
              expect(find.descendant(of: enabledFinder, matching: find.text(expectedEnabledLabel)), findsOneWidget);
              expect(
                tester.getSemantics(enabledSwitchFinder).flagsCollection.isToggled,
                expectedEnabled ? Tristate.isTrue : Tristate.isFalse,
              );

              final expectedLive = expectedSection && expectedEnabled;
              final readinessText =
                  tester.widget<Text>(find.byKey(const Key('assistantReadinessStatus'))).data ?? '';
              expect(
                readinessText,
                expectedLive
                    ? (isAr
                        ? 'ظاهر للزوار الآن — البوابات الثلاث مفعّلة'
                        : 'Visible to visitors now — all three gates are active')
                    : (isAr
                        ? 'غير ظاهر للزوار حاليًا — يلزم تفعيل البوابات الثلاث'
                        : 'Hidden from visitors right now — all three gates must be active'),
              );
            }

            expectPair(initSection, initEnabled);

            // Toggle section switch ON -> OFF or OFF -> ON and back, verifying
            // immediate badge + switch match without waiting for a stream echo.
            Future<void> tapSwitch(Key key) async {
              await tester.tap(find.descendant(of: find.byKey(key), matching: find.byType(Switch)));
              await tester.pumpAndSettle();
            }

            await tapSwitch(const Key('assistantSectionSwitch'));
            expectPair(!initSection, initEnabled);
            expect((repo.docs['settings/features']!['sections'] as Map)['assistant'], !initSection);

            await tapSwitch(const Key('assistantSectionSwitch'));
            expectPair(initSection, initEnabled);
            expect((repo.docs['settings/features']!['sections'] as Map)['assistant'], initSection);

            // Toggle enabled switch BOTH ways as well.
            await tapSwitch(const Key('assistantEnabledSwitch'));
            expectPair(initSection, !initEnabled);
            expect(repo.docs['settings/church']!['assistantEnabled'], !initEnabled);

            await tapSwitch(const Key('assistantEnabledSwitch'));
            expectPair(initSection, initEnabled);
            expect(repo.docs['settings/church']!['assistantEnabled'], initEnabled);
          }
        } finally {
          handle.dispose();
        }
      });
    }

    testWidgets('failed save keeps toggle labels aligned with persisted state and stream echo updates live',
        (tester) async {
      final repo = _SingleSnapshotAssistantRepo(
        initialDocs: {
          'settings/church': {'assistantEnabled': false},
          'settings/features': {'sections': {'assistant': true}},
        },
      );
      addTearDown(repo.dispose);

      await tester.pumpWidget(
        adminTestApp(
          Scaffold(body: AssistantSwitches(repo: repo, appCheckActive: true)),
          locale: const Locale('en'),
        ),
      );
      await tester.pumpAndSettle();

      repo.failSave = true;
      await tester.tap(
        find.descendant(of: find.byKey(const Key('assistantEnabledSwitch')), matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();

      final enabledFinder = find.byKey(const Key('assistantEnabledSwitch'));
      expect(find.descendant(of: enabledFinder, matching: find.text('Off')), findsOneWidget);
      expect(tester.widget<AdminStateSwitch>(enabledFinder).value, isFalse);

      // Concurrent remote stream push updates state faithfully.
      repo.push('settings/church', {'assistantEnabled': true});
      await tester.pumpAndSettle();
      expect(find.descendant(of: enabledFinder, matching: find.text('Enabled')), findsOneWidget);
      expect(tester.widget<AdminStateSwitch>(enabledFinder).value, isTrue);
    });

    testWidgets('newer watch snapshot arriving mid-save is not overwritten by slower save completion', (tester) async {
      final t0 = DateTime.utc(2027, 2, 1, 12, 0, 0);
      final repo = _DelayedSaveAssistantRepo(
        initialDocs: {
          'settings/church': {'assistantEnabled': false, 'updatedAt': t0},
          'settings/features': {'sections': {'assistant': true}, 'updatedAt': t0},
        },
        initialUpdatedAt: t0,
      );
      addTearDown(repo.dispose);

      await tester.pumpWidget(
        adminTestApp(
          Scaffold(body: AssistantSwitches(repo: repo, appCheckActive: true)),
          locale: const Locale('en'),
        ),
      );
      await tester.pumpAndSettle();

      // Tap switch false -> true, holding saveDocFresh in flight.
      final completer = Completer<DateTime?>();
      repo.nextSaveCompleter = completer;
      await tester.tap(
        find.descendant(of: find.byKey(const Key('assistantEnabledSwitch')), matching: find.byType(Switch)),
      );
      await tester.pump();

      // Concurrent newer snapshot arrives on the watch stream before saveDocFresh finishes.
      final newerTime = t0.add(const Duration(seconds: 10));
      repo.pushDoc(
        'settings/church',
        AdminDoc('church', {'assistantEnabled': false, 'updatedAt': newerTime}),
      );
      await tester.pumpAndSettle();

      // In-flight save resolves with an older timestamp: must NOT overwrite the newer watch state.
      completer.complete(t0.add(const Duration(seconds: 5)));
      await tester.pumpAndSettle();

      final enabledFinder = find.byKey(const Key('assistantEnabledSwitch'));
      expect(find.descendant(of: enabledFinder, matching: find.text('Off')), findsOneWidget);
      expect(tester.widget<AdminStateSwitch>(enabledFinder).value, isFalse);
    });

    testWidgets('lagging watch stream without echo still adopts nextUpdatedAt from saveDocFresh', (tester) async {
      final t0 = DateTime.utc(2027, 2, 1, 12, 0, 0);
      final t1 = t0.add(const Duration(seconds: 5));
      final repo = _DelayedSaveAssistantRepo(
        initialDocs: {
          'settings/church': {'assistantEnabled': false, 'updatedAt': t0},
          'settings/features': {'sections': {'assistant': true}, 'updatedAt': t0},
        },
        initialUpdatedAt: t0,
      );
      addTearDown(repo.dispose);

      await tester.pumpWidget(
        adminTestApp(
          Scaffold(body: AssistantSwitches(repo: repo, appCheckActive: true)),
          locale: const Locale('en'),
        ),
      );
      await tester.pumpAndSettle();

      final firstSave = Completer<DateTime?>();
      repo.nextSaveCompleter = firstSave;
      await tester.tap(
        find.descendant(of: find.byKey(const Key('assistantEnabledSwitch')), matching: find.byType(Switch)),
      );
      await tester.pump();
      firstSave.complete(t1);
      await tester.pumpAndSettle();

      final enabledFinder = find.byKey(const Key('assistantEnabledSwitch'));
      expect(find.descendant(of: enabledFinder, matching: find.text('Enabled')), findsOneWidget);
      expect(tester.widget<AdminStateSwitch>(enabledFinder).value, isTrue);

      // Next save should pass t1 as expectedUpdatedAt even though watchDoc never echoed.
      final secondSave = Completer<DateTime?>();
      repo.nextSaveCompleter = secondSave;
      await tester.tap(
        find.descendant(of: find.byKey(const Key('assistantEnabledSwitch')), matching: find.byType(Switch)),
      );
      await tester.pump();
      expect(repo.lastExpectedUpdatedAt, t1);
      secondSave.complete(t1.add(const Duration(seconds: 5)));
      await tester.pumpAndSettle();
    });
  });
}

class _DelayedSaveAssistantRepo extends TestAdminBackend {
  final Map<String, StreamController<AdminDoc?>> _ctrls = {};
  final DateTime initialUpdatedAt;
  Completer<DateTime?>? nextSaveCompleter;
  DateTime? lastExpectedUpdatedAt;

  _DelayedSaveAssistantRepo({
    super.initialDocs,
    required this.initialUpdatedAt,
  });

  @override
  Stream<AdminDoc?> watchDoc(String path) {
    final c = _ctrls.putIfAbsent(path, () => StreamController<AdminDoc?>.broadcast());
    scheduleMicrotask(() {
      if (!c.isClosed) {
        final raw = docs[path];
        c.add(
          raw == null
              ? null
              : AdminDoc(path.split('/').last, {'updatedAt': initialUpdatedAt, ...raw}),
        );
      }
    });
    return c.stream;
  }

  void pushDoc(String path, AdminDoc? doc) {
    if (doc != null) docs[path] = Map<String, dynamic>.from(doc.data);
    _ctrls[path]?.add(doc);
  }

  @override
  Future<DateTime?> saveDocFresh(
    String path,
    Map<String, dynamic> data, {
    required DateTime? expectedUpdatedAt,
    bool allowCreate = false,
  }) async {
    lastExpectedUpdatedAt = expectedUpdatedAt;
    final pending = nextSaveCompleter;
    if (pending != null) {
      nextSaveCompleter = null;
      return pending.future;
    }
    return initialUpdatedAt;
  }

  void dispose() {
    for (final c in _ctrls.values) {
      c.close();
    }
  }
}
