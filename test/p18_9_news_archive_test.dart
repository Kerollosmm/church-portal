import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:church_portal/core/document_lang.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/news_page.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/feature_gate.dart';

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
  String? orderByField;
  bool? orderByDesc;
  int? limitValue;
  DocumentSnapshot<Object?>? startAfterDoc;
}

// ignore: subtype_of_sealed_class
class _FakeQuery implements Query<Map<String, dynamic>> {
  final List<_FakeDocSnap> _allDocs;
  final _QueryLog _log;
  final int? _limit;
  final DocumentSnapshot<Object?>? _startAfter;

  _FakeQuery(this._allDocs, this._log, [this._limit, this._startAfter]);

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
  Query<Map<String, dynamic>> startAfterDocument(DocumentSnapshot<Object?> doc) {
    _log.startAfterDoc = doc;
    return _FakeQuery(_allDocs, _log, _limit, doc);
  }

  @override
  Query<Map<String, dynamic>> limit(int limit) {
    _log.limitValue = limit;
    return _FakeQuery(_allDocs, _log, limit, _startAfter);
  }

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    var start = 0;
    if (_startAfter != null) {
      final idx = _allDocs.indexWhere((d) => d.id == _startAfter.id);
      start = idx >= 0 ? idx + 1 : _allDocs.length;
    }
    final remaining = start >= _allDocs.length ? <_FakeDocSnap>[] : _allDocs.sublist(start);
    final end = _limit != null && _limit < remaining.length ? _limit : remaining.length;
    return _FakeQuerySnap(remaining.sublist(0, end));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _FakeCollectionRef extends _FakeQuery implements CollectionReference<Map<String, dynamic>> {
  _FakeCollectionRef(super.allDocs, super.log);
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
  final _QueryLog log = _QueryLog();
  _FakeFirestore(this.docs);

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => _FakeCollectionRef(docs, log);

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => _FakeDocRef(true);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ---- Fake ContentRepository for widget tests ----

class _PagedNewsRepo extends SeedRepository {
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

Alert _makeAlert(String id, {bool active = true, DateTime? updatedAt, DateTime? startsAt, DateTime? endsAt}) => Alert(
      id: id,
      titleAr: 'إعلان $id',
      titleEn: 'Notice $id',
      bodyAr: 'تفاصيل الإعلان $id',
      bodyEn: 'Details for notice $id',
      active: active,
      updatedAt: updatedAt,
      startsAt: startsAt,
      endsAt: endsAt,
      link: '/mass-schedule',
    );

Widget _wrapPage({
  required ContentRepository repo,
  required Widget child,
  Locale locale = const Locale('ar'),
  DateTime? now,
}) {
  return ProviderScope(
    overrides: [
      repositoryProvider.overrideWithValue(repo),
      connectivityProvider.overrideWith((_) => Stream.value(true)),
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
    test('FirestoreRepository.newsArchivePage uses limit(20) and startAfterDocument(lastDoc)', () async {
      final docs = [
        for (var i = 1; i <= 25; i++)
          _FakeDocSnap('n$i', {
            'titleAr': 'خبر $i',
            'titleEn': 'News $i',
            'active': true,
            'visible': true,
            'deletedAt': null,
            'updatedAt': DateTime.utc(2026, 12, 26 - i),
          }),
      ];
      final db = _FakeFirestore(docs);
      final repo = FirestoreRepository(db, SeedData(const {}));

      final page1 = await repo.newsArchivePage();
      final page1Snapshot = {
        'count': page1.items.length,
        'hasMore': page1.hasMore,
        'firstId': page1.items.first.id,
        'lastId': page1.items.last.id,
        'limit': db.log.limitValue,
        'orderBy': '${db.log.orderByField}:${db.log.orderByDesc}',
        'wheres': List<String>.from(db.log.whereFields),
      };
      final page2 = await repo.newsArchivePage(startAfter: page1.lastDoc);
      expect(page1Snapshot, {
        'count': 20,
        'hasMore': true,
        'firstId': 'n1',
        'lastId': 'n20',
        'limit': 20,
        'orderBy': 'updatedAt:true',
        'wheres': ['visible:true', 'deletedAt:null'],
      });
      expect({
        'count': page2.items.length,
        'hasMore': page2.hasMore,
        'firstId': page2.items.first.id,
        'startAfterId': db.log.startAfterDoc?.id,
      }, {
        'count': 5,
        'hasMore': false,
        'firstId': 'n21',
        'startAfterId': 'n20',
      });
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
      final p1 = await repo.newsArchivePage(limit: 2);
      final p2 = await repo.newsArchivePage(limit: 2, startAfter: p1.lastDoc);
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
  });
}
