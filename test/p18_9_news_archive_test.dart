import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:church_portal/core/document_lang.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/news_archive_service.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/image_style.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/time_format.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/news_page.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/cards.dart';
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
  String? orderByField;
  bool? orderByDesc;
  int? limitValue;
  int getCount = 0;
}

// ignore: subtype_of_sealed_class
class _FakeQuery implements Query<Map<String, dynamic>> {
  final List<_FakeDocSnap> _allDocs;
  final _QueryLog _log;
  final Object? _error;
  final int? _limit;

  _FakeQuery(this._allDocs, this._log, [this._error, this._limit]);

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
    return _FakeQuery(_allDocs, _log, _error, limit);
  }

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    _log.getCount++;
    if (_error != null) throw _error;
    final end = _limit != null && _limit < _allDocs.length ? _limit : _allDocs.length;
    return _FakeQuerySnap(_allDocs.sublist(0, end));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _FakeCollectionRef extends _FakeQuery implements CollectionReference<Map<String, dynamic>> {
  _FakeCollectionRef(super.allDocs, super.log, [super.error]);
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
  final Object? queryError;
  final _QueryLog log = _QueryLog();
  _FakeFirestore(this.docs, {this.queryError});

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => _FakeCollectionRef(docs, log, queryError);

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
        'limit': null,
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
  });

  _registerPosterCardAndBidiTests(now);
}

void _registerPosterCardAndBidiTests(DateTime now) {
  group('NewsPage RTL dates, 48px lead alignment, poster CTA, and pagination error', () {
    for (final locale in const [Locale('ar'), Locale('en')]) {
      final isAr = locale.languageCode == 'ar';
      testWidgets('renders dates without LRI/PDI markers and aligns 48px leading slots (${locale.languageCode})',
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

        final expectedDate = formatDate(dec24, arabic: isAr);
        final noImgCard = find.byKey(const Key('newsCard-no-img'));
        final avatarCard = find.byKey(const Key('newsCard-with-avatar'));
        final noDateCard = find.byKey(const Key('newsCard-no-date'));

        final dateTexts = tester
            .widgetList<Text>(find.descendant(of: noImgCard, matching: find.byType(Text)))
            .map((t) => t.data ?? '')
            .where((s) => s.contains('2026'))
            .toList();
        final placeholderSize = tester.getSize(find.byKey(const Key('newsLeadPlaceholder-no-img')));
        final avatarSize = tester.getSize(find.descendant(of: avatarCard, matching: find.byKey(const Key('cardAvatar'))));
        final noImgTitleRect = tester.getRect(find.text(isAr ? 'إعلان no-img' : 'Notice no-img'));
        final avatarTitleRect = tester.getRect(find.text(isAr ? 'إعلان with-avatar' : 'Notice with-avatar'));
        final ctaSize = tester.getSize(find.byKey(const Key('newsLearnMore-no-img')));
        final noDateHasYear = tester
            .widgetList<Text>(find.descendant(of: noDateCard, matching: find.byType(Text)))
            .any((t) => (t.data ?? '').contains('2026'));

        expect({
          'dateTexts': dateTexts,
          'hasLriOrPdi': dateTexts.any((s) => s.contains('\u2066') || s.contains('\u2069')),
          'noDateHasYear': noDateHasYear,
          'placeholderSize': placeholderSize,
          'avatarSize': avatarSize,
          'titleAligned': isAr
              ? (noImgTitleRect.right - avatarTitleRect.right).abs() < 1.0
              : (noImgTitleRect.left - avatarTitleRect.left).abs() < 1.0,
          'ctaMinTarget': ctaSize.width >= 48 && ctaSize.height >= 48,
        }, {
          'dateTexts': [expectedDate],
          'hasLriOrPdi': false,
          'noDateHasYear': false,
          'placeholderSize': const Size(48, 48),
          'avatarSize': const Size(48, 48),
          'titleAligned': true,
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

      expect({
        'hasCover': find.byKey(const Key('cardCover')).evaluate().length == 1,
        'placeholderHidden': find.byKey(const Key('newsLeadPlaceholder-cover-card')).evaluate().isEmpty,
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
}
