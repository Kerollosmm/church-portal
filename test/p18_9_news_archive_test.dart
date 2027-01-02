import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:church_portal/core/document_lang.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/data/news_archive_service.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/bidi.dart' show isolateWesternNumeralsInText;
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/image_style.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/rules.dart' show alertsScheduleStateKey;
import 'package:church_portal/domain/time_format.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/news_page.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/feature_gate.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';

// ---- Fake Firestore for cursor pagination unit tests ----

// ignore: subtype_of_sealed_class
class _FakeDocSnap implements QueryDocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic> _data;
  _FakeDocSnap(this.id, this._data);

  @override
  Map<String, dynamic> data() => _data;
  @override
  bool get exists => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _FakeQuerySnap implements QuerySnapshot<Map<String, dynamic>> {
  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
  _FakeQuerySnap(this.docs);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _QueryLog {
  final List<String> whereFields = [];
  final List<Source?> getSources = [];
  final List<int?> batchLimits = [];
  final List<String?> startAfterIds = [];
  String? orderByField;
  bool? orderByDesc;
  int? limitValue;
  int getCount = 0;
}

// ignore: subtype_of_sealed_class
class _FakeQuery implements Query<Map<String, dynamic>> {
  final List<_FakeDocSnap> _allDocs;
  final List<_FakeDocSnap> cacheDocs;
  final _QueryLog _log;
  final Object? error;
  final Object? cacheError;
  final int? maxDocs;
  final String? startAfterId;

  _FakeQuery(
    this._allDocs,
    this._log, {
    this.cacheDocs = const [],
    this.error,
    this.cacheError,
    this.maxDocs,
    this.startAfterId,
  });

  @override
  Query<Map<String, dynamic>> where(Object field,
      {Object? isEqualTo,
      Object? isNotEqualTo,
      Object? isLessThan,
      Object? isLessThanOrEqualTo,
      Object? isGreaterThan,
      Object? isGreaterThanOrEqualTo,
      Object? arrayContains,
      Iterable<Object?>? arrayContainsAny,
      Iterable<Object?>? whereIn,
      Iterable<Object?>? whereNotIn,
      bool? isNull}) {
    _log.whereFields.add('$field:${isNull == true ? 'null' : isEqualTo}');
    return this;
  }

  @override
  Query<Map<String, dynamic>> orderBy(Object field, {bool descending = false}) {
    _log.orderByField = '$field';
    _log.orderByDesc = descending;
    return this;
  }

  @override
  Query<Map<String, dynamic>> limit(int limit) {
    _log.limitValue = limit;
    return _FakeQuery(
      _allDocs,
      _log,
      cacheDocs: cacheDocs,
      error: error,
      cacheError: cacheError,
      maxDocs: limit,
      startAfterId: startAfterId,
    );
  }

  @override
  Query<Map<String, dynamic>> startAfterDocument(DocumentSnapshot<Object?> documentSnapshot) {
    return _FakeQuery(
      _allDocs,
      _log,
      cacheDocs: cacheDocs,
      error: error,
      cacheError: cacheError,
      maxDocs: maxDocs,
      startAfterId: documentSnapshot.id,
    );
  }

  List<_FakeDocSnap> _sliceById(List<_FakeDocSnap> source) {
    final ordered = List<_FakeDocSnap>.from(source)..sort((a, b) => a.id.compareTo(b.id));
    final after = startAfterId == null
        ? ordered
        : ordered.where((d) => d.id.compareTo(startAfterId!) > 0).toList();
    final end = maxDocs != null && maxDocs! < after.length ? maxDocs! : after.length;
    return after.sublist(0, end);
  }

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    _log.getCount++;
    _log.getSources.add(options?.source);
    _log.batchLimits.add(maxDocs);
    _log.startAfterIds.add(startAfterId);
    if (options?.source == Source.cache) {
      if (cacheError != null) throw cacheError!;
      return _FakeQuerySnap(_sliceById(cacheDocs));
    }
    if (error != null) throw error!;
    return _FakeQuerySnap(_sliceById(_allDocs));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _FakeCollectionRef extends _FakeQuery implements CollectionReference<Map<String, dynamic>> {
  _FakeCollectionRef(super.allDocs, super.log, {super.cacheDocs, super.error, super.cacheError});
}

// ignore: subtype_of_sealed_class
class _FakeDocRef implements DocumentReference<Map<String, dynamic>> {
  final bool _exists;
  _FakeDocRef(this._exists);

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async => _FakeMarkerSnap(_exists);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _FakeMarkerSnap implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  final bool exists;
  _FakeMarkerSnap(this.exists);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _FakeFirestore implements FirebaseFirestore {
  final List<_FakeDocSnap> docs;
  final List<_FakeDocSnap> cacheDocs;
  final Object? queryError;
  final Object? cacheError;
  final _QueryLog log = _QueryLog();
  _FakeFirestore(this.docs, {this.cacheDocs = const [], this.queryError, this.cacheError});

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      _FakeCollectionRef(docs, log, cacheDocs: cacheDocs, error: queryError, cacheError: cacheError);

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => _FakeDocRef(true);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ---- Fake ContentRepository for widget tests ----

class _PagedNewsRepo extends SeedRepository implements NewsArchiveService {
  final Future<NewsArchivePage> Function(int limit, Object? startAfter) onFetch;
  final FeatureSettings testFeatures;
  final List<Alert> liveAlerts;
  _PagedNewsRepo({
    required this.onFetch,
    this.testFeatures = FeatureSettings.defaults,
    this.liveAlerts = const [],
  }) : super(SeedData(const {
          'settings': {'nameAr': 'كنيسة مكسيموس ودوماديوس', 'nameEn': 'St. Maximus & Domadius Church'},
        }));

  @override
  ValueListenable<bool> get servingSeed => ValueNotifier<bool>(false);
  @override
  Stream<FeatureSettings> features() => Stream.value(testFeatures);
  @override
  Stream<List<Alert>> alerts() => Stream.value(liveAlerts);
  @override
  Future<NewsArchivePage> newsArchivePage({int limit = newsArchivePageSize, Object? startAfter}) =>
      onFetch(limit, startAfter);
}

Alert _makeAlert(
  String id, {
  bool active = true,
  DateTime? updatedAt,
  DateTime? startsAt,
  DateTime? endsAt,
  MediaImage? image,
  String imageStyle = '',
  String? link = '/mass-schedule',
}) =>
    Alert(
      id: id,
      titleAr: 'إعلان $id',
      titleEn: 'Notice $id',
      bodyAr: 'تفاصيل الإعلان $id',
      bodyEn: 'Details for notice $id',
      active: active,
      updatedAt: updatedAt,
      startsAt: startsAt,
      endsAt: endsAt,
      image: image,
      imageStyle: imageStyle,
      link: link,
    );

Widget _wrapPage({
  required ContentRepository repo,
  required Widget child,
  Locale locale = const Locale('ar'),
  DateTime? now,
  bool online = true,
}) {
  return ProviderScope(
    overrides: [
      repositoryProvider.overrideWithValue(repo),
      connectivityProvider.overrideWith((_) => Stream.value(online)),
      if (now != null) nowProvider.overrideWith((_) => Stream.value(now)),
    ],
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('ar'), Locale('en')],
      theme: buildTheme(locale),
      home: Directionality(
        textDirection: locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr,
        child: Scaffold(body: child),
      ),
    ),
  );
}

Widget _wrapClockNewsPage(ContentRepository repo, Stream<DateTime> nowStream) => ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(repo),
        connectivityProvider.overrideWith((_) => Stream.value(true)),
        nowProvider.overrideWith((_) => nowStream),
      ],
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('ar'), Locale('en')],
        theme: buildTheme(const Locale('en')),
        home: const Scaffold(body: NewsPage()),
      ),
    );

void main() {
  final now = DateTime.utc(2026, 12, 16, 12);

  group('P18-9 domain & routing metadata', () {
    test('Alert.fromMap parses updatedAt and routeSections gates /news on Sections.alerts', () {
      final parsed = Alert.fromMap('a1', {
        'titleAr': 'خبر',
        'titleEn': 'News',
        'active': true,
        'updatedAt': '2026-12-15T10:00:00Z',
      });
      final off = FeatureSettings(sections: {for (final s in Sections.all) s: s != Sections.alerts});
      expect({
        'updatedAt': parsed.updatedAt,
        'routeSection': routeSections['/news'],
        'enabledDefault': FeatureSettings.defaults.routeEnabled('/news'),
        'enabledWhenAlertsOff': off.routeEnabled('/news'),
        'titleKey': routeTitleKeyForPath('/news'),
      }, {
        'updatedAt': DateTime.utc(2026, 12, 15, 10),
        'routeSection': [Sections.alerts],
        'enabledDefault': true,
        'enabledWhenAlertsOff': false,
        'titleKey': 'news',
      });
    });

    test('classifyAlertStatus and filterNewsItems separate active, upcoming, and past items', () {
      final items = [
        _makeAlert('active', updatedAt: now),
        _makeAlert('upcoming', startsAt: now.add(const Duration(days: 2))),
        _makeAlert('expired', endsAt: now.subtract(const Duration(days: 1))),
        _makeAlert('inactive', active: false, updatedAt: now),
      ];
      expect({
        'statuses': [for (final a in items) classifyAlertStatus(a, now)],
        'activeIds': [for (final a in filterNewsItems(items, NewsFilter.active, now)) a.id],
        'pastIds': [for (final a in filterNewsItems(items, NewsFilter.past, now)) a.id],
      }, {
        'statuses': [NewsItemStatus.active, NewsItemStatus.upcoming, NewsItemStatus.past, NewsItemStatus.past],
        'activeIds': ['active', 'upcoming'],
        'pastIds': ['expired', 'inactive'],
      });
    });
  });

  group('P18-9 cursor pagination repository', () {
    test('FirestoreRepository.newsArchivePage includes docs without updatedAt and paginates all newest-first', () async {
      final docs = [
        for (var i = 1; i <= 23; i++)
          _FakeDocSnap('a${i.toString().padLeft(2, '0')}', {
            'titleAr': 'خبر $i',
            'titleEn': 'News $i',
            'active': true,
            'visible': true,
            'deletedAt': null,
            'updatedAt': DateTime.utc(2026, 11, i),
          }),
        _FakeDocSnap('z-seeded-no-updated-at', {
          'titleAr': 'خبر مبدئي',
          'titleEn': 'Seeded notice',
          'active': true,
          'visible': true,
          'deletedAt': null,
          'startsAt': DateTime.utc(2026, 12, 20),
        }),
        _FakeDocSnap('z-newest-edited', {
          'titleAr': 'أحدث خبر',
          'titleEn': 'Newest edited',
          'active': true,
          'visible': true,
          'deletedAt': null,
          'updatedAt': DateTime.utc(2026, 12, 25),
        }),
      ];
      final db = _FakeFirestore(docs);
      final repo = FirestoreRepository(db, SeedData(const {}));

      final page1 = await RepositoryNewsArchiveService(repo).newsArchivePage();
      final page2 = await RepositoryNewsArchiveService(repo).newsArchivePage(startAfter: page1.lastDoc);
      expect({
        'p1Count': page1.items.length,
        'p1HasMore': page1.hasMore,
        'topTwo': [page1.items[0].id, page1.items[1].id],
        'orderBy': db.log.orderByField,
        'limit': db.log.limitValue,
        'wheres': List<String>.from(db.log.whereFields),
      }, {
        'p1Count': 20,
        'p1HasMore': true,
        'topTwo': ['z-newest-edited', 'z-seeded-no-updated-at'],
        'orderBy': null,
        'limit': newsArchiveMaxReadLimit,
        'wheres': ['visible:true', 'deletedAt:null'],
      });
      expect({
        'p2Count': page2.items.length,
        'p2HasMore': page2.hasMore,
        'p2FirstId': page2.items.first.id,
        'p2LastId': page2.items.last.id,
        'getCount': db.log.getCount,
      }, {
        'p2Count': 5,
        'p2HasMore': false,
        'p2FirstId': 'a05',
        'p2LastId': 'a01',
        'getCount': 1,
      });
    });

    test('paginates >200 alerts in bounded batches without truncating newest or legacy IDs', () async {
      final docs = [
        for (var i = 0; i < 200; i++)
          _FakeDocSnap('a${i.toString().padLeft(3, '0')}', {
            'titleAr': 'خبر $i',
            'active': true,
            'visible': true,
            'deletedAt': null,
            'updatedAt': DateTime.utc(2025, 1, 1).add(Duration(days: i)),
          }),
        _FakeDocSnap('z-legacy-no-updated-at', {
          'titleAr': 'خبر بدون updatedAt',
          'active': true,
          'visible': true,
          'deletedAt': null,
          'startsAt': DateTime.utc(2026, 12, 20),
        }),
        _FakeDocSnap('z-newest', {
          'titleAr': 'أحدث خبر',
          'active': true,
          'visible': true,
          'deletedAt': null,
          'updatedAt': DateTime.utc(2026, 12, 25),
        }),
      ];
      final db = _FakeFirestore(docs);
      final service = RepositoryNewsArchiveService(FirestoreRepository(db, SeedData(const {})));

      final collected = <String>[];
      Object? cursor;
      var hasMore = true;
      while (hasMore) {
        final page = await service.newsArchivePage(startAfter: cursor);
        collected.addAll(page.items.map((a) => a.id));
        cursor = page.lastDoc;
        hasMore = page.hasMore;
      }

      expect({
        'total': collected.length,
        'topThree': collected.take(3).toList(),
        'oldest': collected.last,
        'batchLimits': db.log.batchLimits,
        'startAfterIds': db.log.startAfterIds,
      }, {
        'total': 202,
        'topThree': ['z-newest', 'z-legacy-no-updated-at', 'a199'],
        'oldest': 'a000',
        'batchLimits': [newsArchiveMaxReadLimit, newsArchiveMaxReadLimit],
        'startAfterIds': [null, 'a199'],
      });
    });

    test('FirestoreRepository.newsArchivePage rethrows query failures instead of truncating', () async {
      final db = _FakeFirestore(
        const [],
        queryError: FirebaseException(plugin: 'cloud_firestore', code: 'failed-precondition'),
      );
      final repo = FirestoreRepository(db, SeedData(const {}));
      await expectLater(
        RepositoryNewsArchiveService(repo).newsArchivePage(),
        throwsA(isA<FirebaseException>().having((e) => e.code, 'code', 'failed-precondition')),
      );
    });

    test('SeedRepository.newsArchivePage paginates visible alerts newest-first', () async {
      final seed = SeedData({
        'alerts': {
          'old': {'titleAr': 'قديم', 'active': true, 'visible': true, 'updatedAt': '2026-01-01T00:00:00Z'},
          'mid': {'titleAr': 'وسط', 'active': true, 'visible': true, 'updatedAt': '2026-06-01T00:00:00Z'},
          'newest': {'titleAr': 'أحدث', 'active': true, 'visible': true, 'updatedAt': '2026-12-01T00:00:00Z'},
          'hidden': {'titleAr': 'مخفي', 'active': true, 'visible': false, 'updatedAt': '2026-12-15T00:00:00Z'},
        },
      });
      final repo = SeedRepository(seed);
      final p1 = await RepositoryNewsArchiveService(repo).newsArchivePage(limit: 2);
      final p2 = await RepositoryNewsArchiveService(repo).newsArchivePage(limit: 2, startAfter: p1.lastDoc);
      expect({
        'p1': [for (final a in p1.items) a.id],
        'p1More': p1.hasMore,
        'p2': [for (final a in p2.items) a.id],
        'p2More': p2.hasMore,
      }, {
        'p1': ['newest', 'mid'],
        'p1More': true,
        'p2': ['old'],
        'p2More': false,
      });
    });

    test('newsArchivePage excludes test/draft and pending-only alerts in Firestore and Seed', () async {
      final db = _FakeFirestore([
        _FakeDocSnap('real', {'titleAr': 'خبر حقيقي', 'active': true, 'visible': true, 'deletedAt': null}),
        _FakeDocSnap('draft', {'titleAr': 'مسودة خبر', 'active': true, 'visible': true, 'deletedAt': null}),
        _FakeDocSnap('pending', {'titleAr': 'في انتظار تأكيد الكنيسة.', 'active': true, 'visible': true, 'deletedAt': null}),
      ]);
      final fsPage = await RepositoryNewsArchiveService(FirestoreRepository(db, SeedData(const {}))).newsArchivePage();
      expect(fsPage.items.map((a) => a.id), ['real']);

      final seedPage = await RepositoryNewsArchiveService(SeedRepository(SeedData({
        'alerts': {
          'real': {'titleAr': 'خبر حقيقي', 'active': true, 'visible': true},
          'test': {'titleAr': 'اختبار 1', 'active': true, 'visible': true},
          'pending': {'titleAr': 'Pending church confirmation', 'active': true, 'visible': true},
        },
      }))).newsArchivePage();
      expect(seedPage.items.map((a) => a.id), ['real']);
    });
  });

  group('P18-9 NewsPage widget behavior', () {
    testWidgets('loads initial page, filters current/past, and paginates with Load more', (tester) async {
      final calls = <Object?>[];
      final repo = _PagedNewsRepo(
        onFetch: (limit, startAfter) async {
          calls.add(startAfter);
          if (startAfter == null) {
            return NewsArchivePage(
              items: [
                _makeAlert('curr', updatedAt: now),
                _makeAlert('past', endsAt: now.subtract(const Duration(days: 3)), updatedAt: now.subtract(const Duration(days: 4))),
              ],
              lastDoc: 'cursor-1',
              hasMore: true,
            );
          }
          return NewsArchivePage(
            items: [_makeAlert('older', endsAt: now.subtract(const Duration(days: 10)))],
            hasMore: false,
          );
        },
      );

      await tester.pumpWidget(_wrapPage(repo: repo, now: now, child: const NewsPage()));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('newsFilter-past')));
      await tester.pumpAndSettle();
      final pastOnly = find.byKey(const Key('newsCard-past')).evaluate().length == 1 &&
          find.byKey(const Key('newsCard-curr')).evaluate().isEmpty;

      await tester.tap(find.byKey(const Key('newsFilter-all')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byKey(const Key('newsLoadMoreButton')), 200);
      await tester.ensureVisible(find.byKey(const Key('newsLoadMoreButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('newsLoadMoreButton')));
      await tester.pumpAndSettle();

      expect({
        'pastOnly': pastOnly,
        'calls': calls,
        'olderVisible': find.byKey(const Key('newsCard-older')).evaluate().length == 1,
        'loadMoreGone': find.byKey(const Key('newsLoadMoreButton')).evaluate().isEmpty,
      }, {
        'pastOnly': true,
        'calls': [null, 'cursor-1'],
        'olderVisible': true,
        'loadMoreGone': true,
      });
    });

    testWidgets('shows empty state and error+retry recovery', (tester) async {
      var fail = true;
      final repo = _PagedNewsRepo(
        onFetch: (limit, startAfter) async {
          if (fail) throw StateError('network');
          return const NewsArchivePage(items: []);
        },
      );

      await tester.pumpWidget(_wrapPage(repo: repo, now: now, child: const NewsPage()));
      await tester.pumpAndSettle();
      final sawError = find.byKey(const Key('newsErrorState')).evaluate().length == 1;

      fail = false;
      await tester.tap(find.text('إعادة المحاولة'));
      await tester.pumpAndSettle();

      expect({
        'sawError': sawError,
        'sawEmpty': find.byKey(const Key('newsEmptyState')).evaluate().length == 1,
      }, {
        'sawError': true,
        'sawEmpty': true,
      });
    });

    testWidgets('Sections.alerts off hides /news via FeatureGate and hides AlertBanner link', (tester) async {
      final alertsOff = FeatureSettings(sections: {for (final s in Sections.all) s: s != Sections.alerts});
      final repo = _PagedNewsRepo(
        testFeatures: alertsOff,
        liveAlerts: [_makeAlert('live', updatedAt: now)],
        onFetch: (_, _) async => NewsArchivePage(items: [_makeAlert('live', updatedAt: now)]),
      );

      await tester.pumpWidget(_wrapPage(
        repo: repo,
        now: now,
        child: const Column(children: [
          AlertBanner(),
          Expanded(child: FeatureGate(path: '/news', child: NewsPage())),
        ]),
      ));
      await tester.pumpAndSettle();

      expect({
        'unavailable': find.byKey(const Key('sectionUnavailable')).evaluate().length == 1,
        'newsPageHidden': find.byType(NewsPage).evaluate().isEmpty,
        'bannerLinkHidden': find.byKey(const Key('alertBannerNewsLink')).evaluate().isEmpty,
      }, {
        'unavailable': true,
        'newsPageHidden': true,
        'bannerLinkHidden': true,
      });
    });

    testWidgets('desktop AppBar shows News link only when Sections.alerts is enabled', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final onRepo = _PagedNewsRepo(onFetch: (_, _) async => const NewsArchivePage(items: []));
      await tester.pumpWidget(_wrapPage(
        repo: onRepo,
        now: now,
        locale: const Locale('en'),
        child: const AppShell(location: '/', child: SizedBox.shrink()),
      ));
      await tester.pumpAndSettle();
      final shownWhenOn = find.descendant(of: find.byType(AppBar), matching: find.text('News')).evaluate().length;

      final alertsOff = FeatureSettings(sections: {for (final s in Sections.all) s: s != Sections.alerts});
      final offRepo = _PagedNewsRepo(testFeatures: alertsOff, onFetch: (_, _) async => const NewsArchivePage(items: []));
      await tester.pumpWidget(KeyedSubtree(
        key: UniqueKey(),
        child: _wrapPage(
          repo: offRepo,
          now: now,
          locale: const Locale('en'),
          child: const AppShell(location: '/', child: SizedBox.shrink()),
        ),
      ));
      await tester.pumpAndSettle();
      final shownWhenOff = find.descendant(of: find.byType(AppBar), matching: find.text('News')).evaluate().length;

      expect({'on': shownWhenOn, 'off': shownWhenOff}, {'on': 1, 'off': 0});
    });

    for (final width in [320.0, 400.0, 1400.0]) {
      for (final locale in const [Locale('ar'), Locale('en')]) {
        testWidgets('renders cleanly without overflow at ${width.toInt()}px (${locale.languageCode})', (tester) async {
          tester.view.physicalSize = Size(width, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final repo = _PagedNewsRepo(
            onFetch: (_, _) async => NewsArchivePage(
              items: [
                _makeAlert('a1', updatedAt: now),
                _makeAlert('a2', endsAt: now.subtract(const Duration(days: 2))),
              ],
              lastDoc: 'c1',
              hasMore: true,
            ),
          );
          await tester.pumpWidget(_wrapPage(repo: repo, now: now, locale: locale, child: const NewsPage()));
          await tester.pumpAndSettle();

          final cardsCount = find.byKey(const Key('newsCard-a1')).evaluate().length;
          await tester.scrollUntilVisible(find.byKey(const Key('newsLoadMoreButton')), 200);
          final loadMoreSize = tester.getSize(find.byKey(const Key('newsLoadMoreButton')));
          expect({
            'cards': cardsCount,
            'loadMoreHeightOk': loadMoreSize.height >= 48,
            'exception': tester.takeException(),
          }, {
            'cards': 1,
            'loadMoreHeightOk': true,
            'exception': null,
          });
        });
      }
    }

    testWidgets('skips rebuilds on idle 30s ticks and updates across startsAt and endsAt boundaries', (tester) async {
      final ctrl = StreamController<DateTime>.broadcast();
      addTearDown(ctrl.close);
      final t0 = DateTime.utc(2026, 12, 16, 12, 0);
      final repo = _PagedNewsRepo(
        onFetch: (_, _) async => NewsArchivePage(
          items: [
            _makeAlert('upcoming', startsAt: t0.add(const Duration(minutes: 5)), endsAt: t0.add(const Duration(minutes: 10))),
            _makeAlert('expiring', endsAt: t0.add(const Duration(minutes: 2)), updatedAt: t0),
          ],
        ),
      );

      await tester.pumpWidget(_wrapClockNewsPage(repo, ctrl.stream));
      ctrl.add(t0);
      await tester.pumpAndSettle();
      final headerAtT0 = tester.widget<PageHeader>(find.byType(PageHeader));
      final upcomingBefore = find.descendant(of: find.byKey(const Key('newsCard-upcoming')), matching: find.text('Upcoming')).evaluate().length;

      ctrl.add(t0.add(const Duration(seconds: 30)));
      await tester.pump();
      ctrl.add(t0.add(const Duration(seconds: 60)));
      await tester.pump();
      final sameHeaderAfterIdle = identical(headerAtT0, tester.widget<PageHeader>(find.byType(PageHeader)));

      ctrl.add(t0.add(const Duration(minutes: 2, seconds: 1)));
      await tester.pumpAndSettle();
      final rebuiltAfterExpiry = !identical(headerAtT0, tester.widget<PageHeader>(find.byType(PageHeader)));
      final expiringNowPast = find.descendant(of: find.byKey(const Key('newsCard-expiring')), matching: find.text('Past')).evaluate().length;

      await tester.tap(find.byKey(const Key('newsFilter-active')));
      await tester.pumpAndSettle();
      final activeFilterCards = (
        upcoming: find.byKey(const Key('newsCard-upcoming')).evaluate().length,
        expiring: find.byKey(const Key('newsCard-expiring')).evaluate().length,
      );

      await tester.tap(find.byKey(const Key('newsFilter-past')));
      await tester.pumpAndSettle();
      final pastFilterExpiring = find.byKey(const Key('newsCard-expiring')).evaluate().length;

      await tester.tap(find.byKey(const Key('newsFilter-all')));
      await tester.pumpAndSettle();
      ctrl.add(t0.add(const Duration(minutes: 5)));
      await tester.pumpAndSettle();
      final upcomingNowActive = find.descendant(of: find.byKey(const Key('newsCard-upcoming')), matching: find.text('Active')).evaluate().length;

      expect({
        'upcomingBefore': upcomingBefore,
        'sameHeaderAfterIdle': sameHeaderAfterIdle,
        'rebuiltAfterExpiry': rebuiltAfterExpiry,
        'expiringNowPast': expiringNowPast,
        'activeFilterCards': activeFilterCards,
        'pastFilterExpiring': pastFilterExpiring,
        'upcomingNowActive': upcomingNowActive,
      }, {
        'upcomingBefore': 1,
        'sameHeaderAfterIdle': true,
        'rebuiltAfterExpiry': true,
        'expiringNowPast': 1,
        'activeFilterCards': (upcoming: 1, expiring: 0),
        'pastFilterExpiring': 1,
        'upcomingNowActive': 1,
      });
    });

    testWidgets('Load more classifies scheduled alerts against latest now and rebuilds on their boundaries', (tester) async {
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final ctrl = StreamController<DateTime>.broadcast();
      addTearDown(ctrl.close);
      final t0 = DateTime.utc(2026, 12, 16, 12, 0);
      final repo = _PagedNewsRepo(
        onFetch: (_, startAfter) async => startAfter == null
            ? NewsArchivePage(items: [_makeAlert('p1', updatedAt: t0)], lastDoc: 'cursor-1', hasMore: true)
            : NewsArchivePage(
                items: [_makeAlert('p2', startsAt: t0.add(const Duration(minutes: 1)), endsAt: t0.add(const Duration(minutes: 3)))],
              ),
      );

      await tester.pumpWidget(_wrapClockNewsPage(repo, ctrl.stream));
      ctrl.add(t0);
      await tester.pumpAndSettle();
      final headerPage1 = tester.widget<PageHeader>(find.byType(PageHeader));

      ctrl.add(t0.add(const Duration(minutes: 1, seconds: 30)));
      await tester.pump();
      final sameHeaderBeforeLoadMore = identical(headerPage1, tester.widget<PageHeader>(find.byType(PageHeader)));

      await tester.scrollUntilVisible(find.byKey(const Key('newsLoadMoreButton')), 200);
      await tester.ensureVisible(find.byKey(const Key('newsLoadMoreButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('newsLoadMoreButton')));
      await tester.pumpAndSettle();

      final headerAfterLoadMore = tester.widget<PageHeader>(find.byType(PageHeader));
      final p2ActiveOnLoad = find.descendant(of: find.byKey(const Key('newsCard-p2')), matching: find.text('Active')).evaluate().length;

      ctrl.add(t0.add(const Duration(minutes: 2)));
      await tester.pump();
      final sameHeaderAfterP2Idle = identical(headerAfterLoadMore, tester.widget<PageHeader>(find.byType(PageHeader)));

      ctrl.add(t0.add(const Duration(minutes: 3, seconds: 1)));
      await tester.pumpAndSettle();
      final rebuiltAfterP2Ends = !identical(headerAfterLoadMore, tester.widget<PageHeader>(find.byType(PageHeader)));
      final p2PastAfterEndsAt = find.descendant(of: find.byKey(const Key('newsCard-p2')), matching: find.text('Past')).evaluate().length;

      expect({
        'sameHeaderBeforeLoadMore': sameHeaderBeforeLoadMore,
        'p2ActiveOnLoad': p2ActiveOnLoad,
        'sameHeaderAfterP2Idle': sameHeaderAfterP2Idle,
        'rebuiltAfterP2Ends': rebuiltAfterP2Ends,
        'p2PastAfterEndsAt': p2PastAfterEndsAt,
      }, {
        'sameHeaderBeforeLoadMore': true,
        'p2ActiveOnLoad': 1,
        'sameHeaderAfterP2Idle': true,
        'rebuiltAfterP2Ends': true,
        'p2PastAfterEndsAt': 1,
      });
    });

    testWidgets('keeps alert active at exact endsAt equality and rebuilds to past on endsAt + 30s', (tester) async {
      final ctrl = StreamController<DateTime>.broadcast();
      addTearDown(ctrl.close);
      final endsAt = DateTime.utc(2026, 12, 16, 12, 5);
      final before = endsAt.subtract(const Duration(seconds: 30));
      final after = endsAt.add(const Duration(seconds: 30));
      final alert = _makeAlert('boundary', endsAt: endsAt, updatedAt: before);
      final keyBefore = alertsScheduleStateKey([alert], before);
      final keyAtEquality = alertsScheduleStateKey([alert], endsAt);
      final keyAfter = alertsScheduleStateKey([alert], after);
      final repo = _PagedNewsRepo(onFetch: (_, _) async => NewsArchivePage(items: [alert]));

      await tester.pumpWidget(_wrapClockNewsPage(repo, ctrl.stream));
      ctrl.add(before);
      await tester.pumpAndSettle();
      final headerBefore = tester.widget<PageHeader>(find.byType(PageHeader));
      final activeBefore = find.descendant(of: find.byKey(const Key('newsCard-boundary')), matching: find.text('Active')).evaluate().length;

      ctrl.add(endsAt);
      await tester.pump();
      final sameHeaderAtEquality = identical(headerBefore, tester.widget<PageHeader>(find.byType(PageHeader)));
      final activeAtEquality = find.descendant(of: find.byKey(const Key('newsCard-boundary')), matching: find.text('Active')).evaluate().length;

      ctrl.add(after);
      await tester.pumpAndSettle();
      final rebuiltAfterExpiry = !identical(headerBefore, tester.widget<PageHeader>(find.byType(PageHeader)));
      final pastAfterExpiry = find.descendant(of: find.byKey(const Key('newsCard-boundary')), matching: find.text('Past')).evaluate().length;

      await tester.tap(find.byKey(const Key('newsFilter-active')));
      await tester.pumpAndSettle();
      final activeFilterAfterExpiry = find.byKey(const Key('newsCard-boundary')).evaluate().length;

      await tester.tap(find.byKey(const Key('newsFilter-past')));
      await tester.pumpAndSettle();
      final pastFilterAfterExpiry = find.byKey(const Key('newsCard-boundary')).evaluate().length;

      expect({
        'keyUnchangedAtEquality': keyBefore == keyAtEquality,
        'keyChangedAfterExpiry': keyAfter != keyAtEquality,
        'activeBefore': activeBefore,
        'sameHeaderAtEquality': sameHeaderAtEquality,
        'activeAtEquality': activeAtEquality,
        'rebuiltAfterExpiry': rebuiltAfterExpiry,
        'pastAfterExpiry': pastAfterExpiry,
        'activeFilterAfterExpiry': activeFilterAfterExpiry,
        'pastFilterAfterExpiry': pastFilterAfterExpiry,
      }, {
        'keyUnchangedAtEquality': true,
        'keyChangedAfterExpiry': true,
        'activeBefore': 1,
        'sameHeaderAtEquality': true,
        'activeAtEquality': 1,
        'rebuiltAfterExpiry': true,
        'pastAfterExpiry': 1,
        'activeFilterAfterExpiry': 0,
        'pastFilterAfterExpiry': 1,
      });
    });
  });

  _registerPosterCardAndBidiTests(now);
  _registerFallbackAndSentryTests(now);
}

void _registerPosterCardAndBidiTests(DateTime now) {
  group('NewsPage RTL dates, placeholder preservation, poster CTA, and pagination error', () {
    for (final locale in const [Locale('ar'), Locale('en')]) {
      final isAr = locale.languageCode == 'ar';
      testWidgets('renders dates without LRI/PDI markers and preserves campaign-icon placeholder (${locale.languageCode})',
          (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final dec24 = DateTime.utc(2026, 12, 24, 10);
        final repo = _PagedNewsRepo(
          onFetch: (_, _) async => NewsArchivePage(
            items: [
              _makeAlert('no-img', updatedAt: dec24),
              _makeAlert(
                'with-avatar',
                updatedAt: dec24,
                image: const MediaImage.inline('avatar-1'),
                imageStyle: ImageStyles.avatar,
              ),
              _makeAlert('no-date', link: null),
            ],
          ),
        );

        await tester.pumpWidget(_wrapPage(repo: repo, now: now, locale: locale, child: const NewsPage()));
        await tester.pumpAndSettle();

        final expectedDate = isolateWesternNumeralsInText(formatDate(dec24, arabic: isAr), isRtl: isAr);
        final noImgCard = find.byKey(const Key('newsCard-no-img'));
        final avatarCard = find.byKey(const Key('newsCard-with-avatar'));
        final noDateCard = find.byKey(const Key('newsCard-no-date'));

        final dateTexts = tester
            .widgetList<Text>(find.descendant(of: noImgCard, matching: find.byType(Text)))
            .map((t) => t.data ?? '')
            .where((s) => s.contains('2026'))
            .toList();
        final noImgLeadIcon = find.descendant(of: noImgCard, matching: find.byIcon(Icons.campaign_rounded));
        final noImgLead = tester.widget<CardLead>(find.descendant(of: noImgCard, matching: find.byType(CardLead)));
        final avatarSize = tester.getSize(find.descendant(of: avatarCard, matching: find.byKey(const Key('cardAvatar'))));
        final ctaSize = tester.getSize(find.byKey(const Key('newsLearnMore-no-img')));
        final noDateHasYear = tester
            .widgetList<Text>(find.descendant(of: noDateCard, matching: find.byType(Text)))
            .any((t) => (t.data ?? '').contains('2026'));

        expect({
          'dateTexts': dateTexts,
          'hasLriOrPdi': dateTexts.any((s) => s.contains('\u2066') || s.contains('\u2069')),
          'noDateHasYear': noDateHasYear,
          'hasCampaignIcon': noImgLeadIcon.evaluate().length == 1,
          'placeholderIsBareIcon': noImgLead.placeholder is Icon,
          'avatarSize': avatarSize,
          'ctaMinTarget': ctaSize.width >= 48 && ctaSize.height >= 48,
        }, {
          'dateTexts': [expectedDate],
          'hasLriOrPdi': isAr,
          'noDateHasYear': false,
          'hasCampaignIcon': true,
          'placeholderIsBareIcon': true,
          'avatarSize': const Size(48, 48),
          'ctaMinTarget': true,
        });
      });
    }

    testWidgets('card/banner imageStyle hides CardLead placeholder and keeps CardCover', (tester) async {
      final repo = _PagedNewsRepo(
        onFetch: (_, _) async => NewsArchivePage(
          items: [
            _makeAlert(
              'cover-card',
              updatedAt: now,
              image: const MediaImage.inline('cover-1'),
              imageStyle: ImageStyles.card,
            ),
          ],
        ),
      );
      await tester.pumpWidget(_wrapPage(repo: repo, now: now, child: const NewsPage()));
      await tester.pumpAndSettle();

      final coverCard = find.byKey(const Key('newsCard-cover-card'));
      expect({
        'hasCover': find.byKey(const Key('cardCover')).evaluate().length == 1,
        'placeholderHidden': find.descendant(of: coverCard, matching: find.byIcon(Icons.campaign_rounded)).evaluate().isEmpty,
      }, {
        'hasCover': true,
        'placeholderHidden': true,
      });
    });

    testWidgets('pagination failure renders PosterStateCard.error and recovers on retry tap', (tester) async {
      var failPage2 = true;
      final repo = _PagedNewsRepo(
        onFetch: (limit, startAfter) async {
          if (startAfter == null) {
            return NewsArchivePage(
              items: [_makeAlert('p1', updatedAt: now)],
              lastDoc: 'cursor-1',
              hasMore: true,
            );
          }
          if (failPage2) throw StateError('page2 failed');
          return NewsArchivePage(
            items: [_makeAlert('p2', updatedAt: now.subtract(const Duration(days: 5)))],
            hasMore: false,
          );
        },
      );

      await tester.pumpWidget(_wrapPage(repo: repo, now: now, child: const NewsPage()));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.byKey(const Key('newsLoadMoreButton')), 200);
      await tester.ensureVisible(find.byKey(const Key('newsLoadMoreButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('newsLoadMoreButton')));
      await tester.pumpAndSettle();

      final errorCardFinder = find.byKey(const Key('newsLoadMoreErrorState'));
      await tester.scrollUntilVisible(errorCardFinder, 200);
      await tester.pumpAndSettle();
      final isPosterStateCard = tester.widget(errorCardFinder) is PosterStateCard;
      final retryButton = find.descendant(of: errorCardFinder, matching: find.byType(FilledButton));
      await tester.ensureVisible(retryButton);
      await tester.pumpAndSettle();
      final retrySize = tester.getSize(retryButton);

      failPage2 = false;
      await tester.tap(retryButton);
      await tester.pumpAndSettle();

      expect({
        'isPosterStateCard': isPosterStateCard,
        'retryMinTarget': retrySize.width >= 48 && retrySize.height >= 48,
        'errorCleared': errorCardFinder.evaluate().isEmpty,
        'p2Loaded': find.byKey(const Key('newsCard-p2')).evaluate().length == 1,
      }, {
        'isPosterStateCard': true,
        'retryMinTarget': true,
        'errorCleared': true,
        'p2Loaded': true,
      });
    });
  });

  _registerBug5OrderingTests(now);
}

void _registerFallbackAndSentryTests(DateTime now) {
  final seedFallback = SeedData({
    'alerts': {
      'seed-newest': {'titleAr': 'خبر مبدئي', 'active': true, 'visible': true, 'startsAt': '2026-12-20T00:00:00Z'},
      'seed-older': {'titleAr': 'خبر قديم', 'active': true, 'visible': true, 'updatedAt': '2026-12-01T00:00:00Z'},
    },
  });

  group('News archive cache/seed fallback and connectivity Sentry filter', () {
    test('falls back to Source.cache on TimeoutException and unavailable FirebaseException', () async {
      final cachedDocs = [
        _FakeDocSnap('cache-legacy', {
          'titleAr': 'خبر مخبأ قديم',
          'active': true,
          'visible': true,
          'deletedAt': null,
          'startsAt': DateTime.utc(2026, 12, 22),
        }),
        _FakeDocSnap('cache-older', {
          'titleAr': 'خبر مخبأ أقدم',
          'active': true,
          'visible': true,
          'deletedAt': null,
          'updatedAt': DateTime.utc(2026, 12, 10),
        }),
      ];
      final dbTimeout = _FakeFirestore(const [], cacheDocs: cachedDocs, queryError: TimeoutException('slow'));
      final page1 = await RepositoryNewsArchiveService(FirestoreRepository(dbTimeout, seedFallback)).newsArchivePage();

      final dbUnavailable = _FakeFirestore(
        const [],
        cacheDocs: cachedDocs,
        queryError: FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'),
      );
      final page2 = await RepositoryNewsArchiveService(FirestoreRepository(dbUnavailable, seedFallback)).newsArchivePage();

      expect({
        'timeoutIds': [for (final a in page1.items) a.id],
        'timeoutSources': dbTimeout.log.getSources,
        'timeoutLimit': dbTimeout.log.limitValue,
        'unavailableIds': [for (final a in page2.items) a.id],
        'unavailableSources': dbUnavailable.log.getSources,
      }, {
        'timeoutIds': ['cache-legacy', 'cache-older'],
        'timeoutSources': [null, Source.cache],
        'timeoutLimit': newsArchiveMaxReadLimit,
        'unavailableIds': ['cache-legacy', 'cache-older'],
        'unavailableSources': [null, Source.cache],
      });
    });

    test('falls back to bundled seed on empty/throwing cache and skips server when offline', () async {
      final dbEmptyCache = _FakeFirestore(
        const [],
        queryError: FirebaseException(plugin: 'cloud_firestore', code: 'deadline-exceeded'),
      );
      final seedFromEmpty = await RepositoryNewsArchiveService(FirestoreRepository(dbEmptyCache, seedFallback)).newsArchivePage();

      final dbThrowingCache = _FakeFirestore(
        const [],
        queryError: TimeoutException('timeout'),
        cacheError: FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'),
      );
      final seedFromThrow = await RepositoryNewsArchiveService(FirestoreRepository(dbThrowingCache, seedFallback)).newsArchivePage();

      final dbOffline = _FakeFirestore(const [], queryError: StateError('server should not be called'));
      final offlineRepo = FirestoreRepository(dbOffline, seedFallback, isOffline: () => true);
      final offlinePage = await RepositoryNewsArchiveService(offlineRepo).newsArchivePage();

      expect({
        'emptyIds': [for (final a in seedFromEmpty.items) a.id],
        'throwIds': [for (final a in seedFromThrow.items) a.id],
        'offlineIds': [for (final a in offlinePage.items) a.id],
        'offlineSources': dbOffline.log.getSources,
      }, {
        'emptyIds': ['seed-newest', 'seed-older'],
        'throwIds': ['seed-newest', 'seed-older'],
        'offlineIds': ['seed-newest', 'seed-older'],
        'offlineSources': [Source.cache],
      });
    });

    test('rethrows non-connectivity permission-denied without reading cache', () async {
      final db = _FakeFirestore(
        const [],
        queryError: FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'),
      );
      final repo = FirestoreRepository(db, seedFallback);
      await expectLater(
        RepositoryNewsArchiveService(repo).newsArchivePage(),
        throwsA(isA<FirebaseException>().having((e) => e.code, 'code', 'permission-denied')),
      );
      expect(db.log.getSources, [null]);
    });

    testWidgets('NewsPage suppresses Sentry on offline/connectivity errors and reports online defects', (tester) async {
      final captured = <String>[];
      ErrorReporting.debugSink = (_, _, tags) => captured.add(tags['section'] ?? '');
      addTearDown(() => ErrorReporting.debugSink = null);

      Future<void> pumpError(Object error, {required bool online}) async {
        final repo = _PagedNewsRepo(onFetch: (_, _) => Future.error(error));
        await tester.pumpWidget(KeyedSubtree(
          key: UniqueKey(),
          child: _wrapPage(repo: repo, now: now, online: online, child: const NewsPage()),
        ));
        await tester.pumpAndSettle();
      }

      await pumpError(TimeoutException('timeout'), online: true);
      await pumpError(StateError('unexpected while offline'), online: false);
      final suppressedCount = captured.length;

      await pumpError(FirebaseException(plugin: 'cloud_firestore', code: 'failed-precondition'), online: true);
      expect({'suppressed': suppressedCount, 'captured': captured}, {'suppressed': 0, 'captured': ['news:initial']});
    });

    testWidgets('NewsPage _loadMore suppresses Sentry on offline/connectivity errors and reports online defects', (tester) async {
      final captured = <String>[];
      ErrorReporting.debugSink = (_, _, tags) => captured.add(tags['section'] ?? '');
      addTearDown(() => ErrorReporting.debugSink = null);

      Future<void> pumpLoadMoreError(Object error, {required bool online}) async {
        final repo = _PagedNewsRepo(
          onFetch: (_, startAfter) async {
            if (startAfter == null) {
              return NewsArchivePage(items: [_makeAlert('p1', updatedAt: now)], lastDoc: 'c1', hasMore: true);
            }
            throw error;
          },
        );
        await tester.pumpWidget(KeyedSubtree(
          key: UniqueKey(),
          child: _wrapPage(repo: repo, now: now, online: online, child: const NewsPage()),
        ));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(find.byKey(const Key('newsLoadMoreButton')), 200);
        await tester.ensureVisible(find.byKey(const Key('newsLoadMoreButton')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('newsLoadMoreButton')));
        await tester.pumpAndSettle();
      }

      await pumpLoadMoreError(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'), online: true);
      await pumpLoadMoreError(StateError('offline boom'), online: false);
      final suppressedCount = captured.length;

      await pumpLoadMoreError(StateError('online boom'), online: true);
      expect({'suppressed': suppressedCount, 'captured': captured}, {'suppressed': 0, 'captured': ['news:more']});
    });
  });
}

void _registerBug5OrderingTests(DateTime now) {
  group('Bug 5: active-first, outdated-last ordering without hiding expired news', () {
    test('compareNewsAlertsAt puts latest active first, other active next, and expired/inactive outdated items at bottom', () {
      final expiredEditedToday = _makeAlert(
        'expired-edited-today',
        updatedAt: now.add(const Duration(hours: 1)),
        endsAt: now.subtract(const Duration(hours: 2)),
      );
      final inactiveNew = _makeAlert(
        'inactive-new',
        active: false,
        updatedAt: now,
      );
      final activeLatest = _makeAlert(
        'active-latest',
        updatedAt: now.subtract(const Duration(hours: 1)),
        endsAt: now.add(const Duration(days: 5)),
      );
      final activeNullExpiry = _makeAlert(
        'active-null-expiry',
        updatedAt: now.subtract(const Duration(days: 3)),
        endsAt: null,
      );
      final activeOldest = _makeAlert(
        'active-oldest',
        updatedAt: now.subtract(const Duration(days: 10)),
        endsAt: now.add(const Duration(days: 1)),
      );
      final expiredOlder = _makeAlert(
        'expired-older',
        updatedAt: now.subtract(const Duration(days: 2)),
        endsAt: now.subtract(const Duration(days: 5)),
      );
      final upcoming = _makeAlert(
        'upcoming-scheduled',
        updatedAt: now.subtract(const Duration(hours: 3)),
        startsAt: now.add(const Duration(days: 2)),
        endsAt: now.add(const Duration(days: 7)),
      );

      final items = [
        expiredOlder,
        activeOldest,
        inactiveNew,
        upcoming,
        activeNullExpiry,
        expiredEditedToday,
        activeLatest,
      ]..sort((a, b) => compareNewsAlertsAt(a, b, now));

      expect(
        items.map((a) => a.id).toList(),
        [
          'active-latest',
          'active-null-expiry',
          'active-oldest',
          'upcoming-scheduled',
          'expired-edited-today',
          'inactive-new',
          'expired-older',
        ],
      );
    });

    test('RepositoryNewsArchiveService sorts active before outdated in Firestore and Seed without hiding outdated', () async {
      final db = _FakeFirestore([
        _FakeDocSnap('exp-new-edit', {
          'titleAr': 'خبر منتهي معدل حديثاً',
          'titleEn': 'Expired recently edited',
          'active': true,
          'visible': true,
          'deletedAt': null,
          'updatedAt': now,
          'endsAt': now.subtract(const Duration(days: 1)),
        }),
        _FakeDocSnap('act-null-expiry', {
          'titleAr': 'خبر ساري بدون انتهاء',
          'titleEn': 'Active null expiry',
          'active': true,
          'visible': true,
          'deletedAt': null,
          'updatedAt': now.subtract(const Duration(days: 5)),
        }),
        _FakeDocSnap('act-latest', {
          'titleAr': 'أحدث خبر ساري',
          'titleEn': 'Latest active',
          'active': true,
          'visible': true,
          'deletedAt': null,
          'updatedAt': now.subtract(const Duration(hours: 2)),
          'endsAt': now.add(const Duration(days: 2)),
        }),
      ]);
      final fsService = RepositoryNewsArchiveService(
        FirestoreRepository(db, SeedData(const {})),
        now: () => now,
      );
      final fsPage = await fsService.newsArchivePage();

      final seedRepo = SeedRepository(SeedData({
        'alerts': {
          'seed-exp': {
            'titleAr': 'منتهي',
            'active': true,
            'visible': true,
            'updatedAt': now.toIso8601String(),
            'endsAt': now.subtract(const Duration(days: 1)).toIso8601String(),
          },
          'seed-act-1': {
            'titleAr': 'ساري أحدث',
            'active': true,
            'visible': true,
            'updatedAt': now.subtract(const Duration(hours: 1)).toIso8601String(),
          },
          'seed-act-2': {
            'titleAr': 'ساري أقدم',
            'active': true,
            'visible': true,
            'updatedAt': now.subtract(const Duration(days: 4)).toIso8601String(),
          },
        },
      }));
      final seedService = RepositoryNewsArchiveService(seedRepo, now: () => now);
      final seedPage = await seedService.newsArchivePage();

      expect({
        'fsIds': [for (final a in fsPage.items) a.id],
        'seedIds': [for (final a in seedPage.items) a.id],
      }, {
        'fsIds': ['act-latest', 'act-null-expiry', 'exp-new-edit'],
        'seedIds': ['seed-act-1', 'seed-act-2', 'seed-exp'],
      });
    });

    testWidgets('NewsPage renders all items (outdated still shown) ordered active-first -> outdated-last via warm cache & provider',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final alerts = [
        _makeAlert(
          'expired-recent-edit',
          updatedAt: now.add(const Duration(hours: 2)),
          endsAt: now.subtract(const Duration(hours: 1)),
        ),
        _makeAlert(
          'active-older-null-expiry',
          updatedAt: now.subtract(const Duration(days: 4)),
          endsAt: null,
        ),
        _makeAlert(
          'active-latest',
          updatedAt: now.subtract(const Duration(hours: 1)),
          endsAt: now.add(const Duration(days: 3)),
        ),
      ];
      final repo = _WarmNewsAlertsRepo(alerts);
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          connectivityProvider.overrideWith((_) => Stream.value(true)),
          nowProvider.overrideWith((_) => Stream.value(now)),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(alertsProvider, (_, _) {});
      addTearDown(sub.close);
      await container.read(alertsProvider.future);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('en')),
            home: const Scaffold(body: NewsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final topLatest = tester.getTopLeft(find.byKey(const Key('newsCard-active-latest'))).dy;
      final topOlderActive = tester.getTopLeft(find.byKey(const Key('newsCard-active-older-null-expiry'))).dy;
      final topExpired = tester.getTopLeft(find.byKey(const Key('newsCard-expired-recent-edit'))).dy;

      expect(topLatest < topOlderActive, isTrue, reason: 'latest active should appear before older active');
      expect(topOlderActive < topExpired, isTrue, reason: 'all active items must appear before outdated item');
      expect(find.byKey(const Key('newsCard-expired-recent-edit')), findsOneWidget,
          reason: 'outdated news must still remain publicly visible on All tab');
    });
  });
}

class _WarmNewsAlertsRepo extends SeedRepository {
  final List<Alert> _alerts;
  _WarmNewsAlertsRepo(this._alerts) : super(SeedData(const {}));

  @override
  Stream<List<Alert>> alerts() => Stream.value(_alerts);
}

