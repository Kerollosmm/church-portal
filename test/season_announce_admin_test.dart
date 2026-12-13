import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/occasion_theme.dart' show ThemePresets;
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/admin_validators.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/schedule_date_preview.dart';
import 'package:church_portal/ui/pages/mass_schedule_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

tz.TZDateTime _cairo(int y, int m, int d, [int h = 0, int min = 0]) =>
    CairoTime.at(y, m, d, h * 60 + min);

class _FakeBackend extends AdminBackend {
  final Map<String, List<AdminDoc>> _lists;
  final List<(String col, String? id, Map<String, dynamic> data)> saves = [];

  _FakeBackend(Map<String, List<AdminDoc>> lists)
      : _lists = {for (final e in lists.entries) e.key: List<AdminDoc>.of(e.value)};

  @override
  String get actor => 'admin@church.org';

  @override
  Stream<List<AdminDoc>> watch(String collection) =>
      Stream.value(List<AdminDoc>.of(_lists[collection] ?? const []));

  @override
  Stream<AdminDoc?> watchDoc(String path) => Stream.value(null);

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async {
    saves.add((collection, id, Map<String, dynamic>.from(data)));
    return id ?? 'new-1';
  }

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {}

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

class _PublicRepo extends SeedRepository {
  _PublicRepo(super.seed, this._lits, this._seasons);
  final List<Liturgy> _lits;
  final List<Season> _seasons;
  @override
  Stream<List<Liturgy>> liturgies() => Stream.value(_lits);
  @override
  Stream<List<Season>> seasons() => Stream.value(_seasons);
}

Widget _wrap(Widget child, {Locale locale = const Locale('ar')}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale,
          palette: ThemePresets.palettes[ThemePresets.goldenHour]!.normalized(),
          key: ThemePresets.goldenHour),
      home: Scaffold(body: child),
    );

/// ADR-142: each occurrence tile is keyed by `preview-hit-<id>-<epochMs>`.
Finder _previewHit(String liturgyId) => find.byWidgetPredicate(
      (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('preview-hit-$liturgyId-'),
      description: 'preview tile of $liturgyId',
    );

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
    registerAdminStrings();
  });

  group('validateDocument seasons announceFrom (#142)', () {
    final seasonsDef = collectionById('seasons')!;
    final start = DateTime.utc(2027, 1, 6, 18);

    test('rejects announceFrom after startsAt', () {
      expect(
        validateDocument(seasonsDef, {
          'key': 'nativity',
          'nameAr': 'عيد الميلاد',
          'startsAt': start,
          'announceFrom': start.add(const Duration(minutes: 1)),
        }),
        'announceAfterStart',
      );
    });

    test('accepts announceFrom before or equal to startsAt, or null', () {
      expect(
        validateDocument(seasonsDef, {
          'key': 'nativity',
          'nameAr': 'عيد الميلاد',
          'startsAt': start,
          'announceFrom': start.subtract(const Duration(days: 3)),
        }),
        isNull,
      );
      expect(
        validateDocument(seasonsDef, {
          'key': 'nativity',
          'nameAr': 'عيد الميلاد',
          'startsAt': start,
          'announceFrom': start,
        }),
        isNull,
      );
      expect(
        validateDocument(seasonsDef, {
          'key': 'nativity',
          'nameAr': 'عيد الميلاد',
          'startsAt': start,
          'announceFrom': null,
        }),
        isNull,
      );
    });
  });

  group('DocEditor seasons announceUpcoming & announceFrom (#142)', () {
    final seasonsDef = collectionById('seasons')!;

    testWidgets('new season defaults announceUpcoming to false and shows announceFrom only when enabled',
        (tester) async {
      for (final width in [320.0, 400.0, 1400.0]) {
        for (final locale in const [Locale('ar'), Locale('en')]) {
          tester.view.physicalSize = Size(width, 1600);
          tester.view.devicePixelRatio = 1;

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpWidget(_wrap(
            DocEditor(
              key: ValueKey('new-$width-${locale.languageCode}'),
              title: 'New season',
              fields: seasonsDef.fields,
              def: seasonsDef,
              onSave: (_) async {},
            ),
            locale: locale,
          ));
          await tester.pumpAndSettle();

          final collectedNew = tester.state<DocEditorState>(find.byType(DocEditor)).collect();
          expect(collectedNew['announceUpcoming'], isFalse);
          expect(find.byKey(const ValueKey('field-announceUpcoming')), findsOneWidget);
          expect(find.byKey(const ValueKey('field-announceFrom')), findsNothing);

          await tester.ensureVisible(find.byKey(const ValueKey('field-announceUpcoming')));
          await tester.tap(find.byKey(const ValueKey('field-announceUpcoming')));
          await tester.pumpAndSettle();

          expect(find.byKey(const ValueKey('field-announceFrom')), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'w=$width locale=$locale');
        }
      }
      tester.view.reset();
    });

    testWidgets('existing season missing announceUpcoming defaults to true and shows announceFrom', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(
        DocEditor(
          title: 'Edit season',
          fields: seasonsDef.fields,
          def: seasonsDef,
          docId: 'nativity-2027',
          data: {
            'key': 'nativity',
            'nameAr': 'عيد الميلاد',
            'active': true,
            'startsAt': DateTime.utc(2027, 1, 6),
          },
          onSave: (_) async {},
        ),
      ));
      await tester.pumpAndSettle();

      final collected = tester.state<DocEditorState>(find.byType(DocEditor)).collect();
      expect(collected['announceUpcoming'], isTrue);
      expect(find.byKey(const ValueKey('field-announceFrom')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('CollectionListScreen seasons Draft upcoming pill (#142)', () {
    final seasonsDef = collectionById('seasons')!;
    final futureStart = DateTime.now().toUtc().add(const Duration(days: 30));
    final futureEnd = futureStart.add(const Duration(days: 5));
    final futureAf = DateTime.now().toUtc().add(const Duration(days: 15));

    testWidgets('shows Draft upcoming pill on active future unannounced seasons across 320/400/1400 px RTL & LTR',
        (tester) async {
      final backend = _FakeBackend({
        'seasons': [
          AdminDoc('draft-off', {
            'key': 'nativity',
            'nameAr': 'موسم مسودة',
            'nameEn': 'Draft season',
            'startsAt': futureStart,
            'endsAt': futureEnd,
            'active': true,
            'announceUpcoming': false,
          }),
          AdminDoc('gated-af', {
            'key': 'epiphany',
            'nameAr': 'موسم مؤجل',
            'nameEn': 'Gated season',
            'startsAt': futureStart,
            'endsAt': futureEnd,
            'active': true,
            'announceUpcoming': true,
            'announceFrom': futureAf,
          }),
          AdminDoc('public-now', {
            'key': 'pascha',
            'nameAr': 'موسم معلن',
            'nameEn': 'Announced season',
            'startsAt': futureStart,
            'endsAt': futureEnd,
            'active': true,
            'announceUpcoming': true,
          }),
          AdminDoc('inactive-one', {
            'key': 'great_lent',
            'nameAr': 'موسم متوقف',
            'nameEn': 'Inactive season',
            'startsAt': futureStart,
            'endsAt': futureEnd,
            'active': false,
            'announceUpcoming': false,
          }),
        ],
      });

      for (final width in [320.0, 400.0, 1400.0]) {
        for (final locale in const [Locale('ar'), Locale('en')]) {
          tester.view.physicalSize = Size(width, 1600);
          tester.view.devicePixelRatio = 1;

          await tester.pumpWidget(_wrap(
            CollectionListScreen(repo: backend, def: seasonsDef),
            locale: locale,
          ));
          await tester.pumpAndSettle();

          final pillText = locale.languageCode == 'ar' ? 'مسودة قادمة' : 'Draft upcoming';
          expect(find.text(pillText), findsNWidgets(2), reason: 'w=$width locale=$locale');
          expect(tester.takeException(), isNull, reason: 'w=$width locale=$locale');
        }
      }
      tester.view.reset();
    });
  });

  group('ScheduleDatePreviewSheet unannounced badge (#142)', () {
    final futureDay = DateTime(2099, 1, 6);
    final nowBefore = _cairo(2098, 12, 1);
    final draftSeason = Season(
      id: 'nat-draft',
      key: 'nativity',
      nameAr: 'عيد الميلاد مسودة',
      nameEn: 'Nativity Draft',
      startsAt: _cairo(2099, 1, 6, 18, 0),
      endsAt: _cairo(2099, 1, 7, 23, 59),
      active: true,
      replacesRegular: true,
      announceUpcoming: false,
    );
    final feastLiturgy = Liturgy(
      id: 'nat-mass',
      type: 'mass',
      nameAr: 'قداس عيد الميلاد',
      nameEn: 'Nativity Mass',
      date: DateTime.utc(2099, 1, 6),
      start: '20:00',
      end: '23:00',
      seasonKey: 'nativity',
    );

    testWidgets('previews unannounced active season with Not yet announced chip across 320/400/1400 px RTL & LTR',
        (tester) async {
      for (final width in [320.0, 400.0, 1400.0]) {
        for (final locale in const [Locale('ar'), Locale('en')]) {
          tester.view.physicalSize = Size(width, 1400);
          tester.view.devicePixelRatio = 1;

          await tester.pumpWidget(_wrap(
            ScheduleDatePreviewSheet(
              liturgies: [feastLiturgy],
              seasons: [draftSeason],
              initialDate: futureDay,
              now: nowBefore,
            ),
            locale: locale,
          ));
          await tester.pumpAndSettle();

          expect(find.byKey(const ValueKey('preview-season-nat-draft')), findsOneWidget);
          expect(find.byKey(const ValueKey('preview-unannounced-nat-draft')), findsOneWidget);
          expect(_previewHit('nat-mass'), findsOneWidget);
          final expectedLabel =
              locale.languageCode == 'ar' ? 'غير مُعلَن للزوار بعد' : 'Not yet announced to visitors';
          expect(find.text(expectedLabel), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'w=$width locale=$locale');
        }
      }
      tester.view.reset();
    });

    testWidgets('flags a disabled season previewed via include-inactive as not visible to visitors', (tester) async {
      final disabled = Season(
        id: 'nat-off',
        key: 'nativity',
        nameAr: draftSeason.nameAr,
        nameEn: draftSeason.nameEn,
        startsAt: draftSeason.startsAt,
        endsAt: draftSeason.endsAt,
        active: false,
        replacesRegular: true,
        announceUpcoming: true,
      );
      await tester.pumpWidget(_wrap(
        ScheduleDatePreviewSheet(
          liturgies: [feastLiturgy],
          seasons: [disabled],
          initialDate: futureDay,
          now: nowBefore,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('preview-season-nat-off')), findsNothing);
      await tester.tap(find.byKey(const Key('preview-include-inactive')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('preview-season-nat-off')), findsOneWidget);
      expect(find.byKey(const ValueKey('preview-unannounced-nat-off')), findsOneWidget);
    });

    testWidgets('previews next service for unannounced season starting later on the previewed day', (tester) async {
      final eveningDraft = Season(
        id: 'nat-eve-draft',
        key: 'nativity',
        nameAr: draftSeason.nameAr,
        nameEn: draftSeason.nameEn,
        startsAt: _cairo(2099, 1, 6, 18, 0),
        endsAt: draftSeason.endsAt,
        active: true,
        replacesRegular: true,
        announceUpcoming: false,
      );
      await tester.pumpWidget(_wrap(
        ScheduleDatePreviewSheet(
          liturgies: [feastLiturgy],
          seasons: [eveningDraft],
          initialDate: futureDay,
          now: nowBefore,
        ),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('preview-season-nat-eve-draft')), findsOneWidget);
      expect(find.byKey(const ValueKey('preview-unannounced-nat-eve-draft')), findsOneWidget);
      expect(_previewHit('nat-mass'), findsOneWidget);
      expect(find.byKey(const ValueKey('preview-next-nat-mass')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('MassSchedulePage hides unannounced future season and auto-activates on startsAt (#142)', () {
    final startsAt = _cairo(2027, 1, 6, 18, 0);
    final draft = Season(
      id: 'nat-draft',
      key: 'nativity',
      nameAr: 'عيد الميلاد مسودة',
      nameEn: 'Nativity Draft',
      startsAt: startsAt,
      endsAt: _cairo(2027, 1, 7, 23, 59),
      active: true,
      replacesRegular: true,
      announceUpcoming: false,
    );
    final lit = Liturgy(
      id: 'nat-mass',
      type: 'mass',
      nameAr: 'قداس الميلاد السري',
      nameEn: 'Secret Nativity Mass',
      date: DateTime.utc(2027, 1, 6),
      start: '20:00',
      end: '23:00',
      seasonKey: 'nativity',
    );

    testWidgets('hidden before startsAt, visible on startsAt across 320/400/1400 px RTL & LTR', (tester) async {
      final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
      final seed = SeedData(raw);

      for (final width in [320.0, 400.0, 1400.0]) {
        for (final locale in const [Locale('ar'), Locale('en')]) {
          tester.view.physicalSize = Size(width, 2000);
          tester.view.devicePixelRatio = 1;

          // 1) Before startsAt: switch to seasonal view -> no next season, no draft season/liturgy shown.
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpWidget(ProviderScope(
            key: ValueKey('before-$width-${locale.languageCode}'),
            overrides: [
              repositoryProvider.overrideWithValue(_PublicRepo(seed, [lit], [draft])),
              nowProvider.overrideWith((ref) => Stream.value(_cairo(2026, 12, 20, 12, 0))),
            ],
            child: _wrap(const MassSchedulePage(), locale: locale),
          ));
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const Key('scheduleModeSeasons')));
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('noCurrentSeasons')), findsOneWidget);
          expect(find.text('عيد الميلاد مسودة'), findsNothing);
          expect(find.text('Nativity Draft'), findsNothing);
          expect(find.text('قداس الميلاد السري'), findsNothing);
          expect(find.text('Secret Nativity Mass'), findsNothing);
          expect(tester.takeException(), isNull, reason: 'before w=$width locale=$locale');

          // 2) At startsAt: active season auto-activates and appears.
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpWidget(ProviderScope(
            key: ValueKey('atStart-$width-${locale.languageCode}'),
            overrides: [
              repositoryProvider.overrideWithValue(_PublicRepo(seed, [lit], [draft])),
              nowProvider.overrideWith((ref) => Stream.value(startsAt)),
            ],
            child: _wrap(const MassSchedulePage(), locale: locale),
          ));
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('noCurrentSeasons')), findsNothing);
          await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
          await tester.pumpAndSettle();
          expect(
            find.text(locale.languageCode == 'ar' ? 'عيد الميلاد مسودة' : 'Nativity Draft'),
            findsWidgets,
          );
          expect(
            find.text(locale.languageCode == 'ar' ? 'قداس الميلاد السري' : 'Secret Nativity Mass'),
            findsWidgets,
          );
          expect(tester.takeException(), isNull, reason: 'atStart w=$width locale=$locale');
        }
      }
      tester.view.reset();
    });
  });
}
