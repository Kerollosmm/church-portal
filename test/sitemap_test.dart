import 'dart:convert';
import 'dart:io';

import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/item_detail.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/sitemap.dart';
import 'package:flutter_test/flutter_test.dart';

FeatureSettings _features([Map<String, bool> off = const {}]) => FeatureSettings.fromMap({
      'sections': {for (final s in Sections.all) s: !off.containsKey(s)},
    });

void main() {
  group('sitemap (ADR-038)', () {
    test('fixed pages follow their section switches like FeatureGate', () {
      final paths = sitemapPaths(SitemapContent(features: _features({Sections.meetings: false})));
      expect(paths, ['/', '/about', '/mass-schedule', '/church-activities', '/public-services', '/donations', '/contact']);
      expect(sitemapPaths(SitemapContent(features: _features())), contains('/church-education'));
    });

    test('detail pages: listed, details on, section on — each of the 7 prefixes', () {
      final c = SitemapContent(
        features: _features(),
        meetings: [Meeting.fromMap('m1', {'nameAr': 'اجتماع'}), Meeting.fromMap('m2', {'nameAr': 'x', 'visible': false})],
        activities: [Activity.fromMap('a1', {'titleAr': 'كورال', 'detailsEnabled': false}), Activity.fromMap('a2', {'titleAr': 'y'})],
        facilities: [
          Facility.fromMap('f 1', {'nameAr': 'حضانة', 'descAr': 'رعاية الأطفال'}),
          Facility.fromMap('empty-fac', {'nameAr': 'توظيف'}),
        ],
        priests: [Priest.fromMap('p1', {'name': 'أبونا'})],
        saints: [Saint.fromMap('s1', {'nameAr': 'القديس'})],
        milestones: [Milestone.fromMap('ms1', {'titleAr': 'تأسيس'})],
      );
      final paths = sitemapPaths(c);
      expect(paths, containsAll(['/church-education/m1', '/church-activities/a2', '/public-services/f%201', '/about/priests/p1', '/about/saints/s1', '/about/milestones/ms1']));
      expect(paths, isNot(contains('/public-services/empty-fac'))); // no detail content
      expect(paths, isNot(contains('/church-education/m2'))); // hidden
      expect(paths, isNot(contains('/church-activities/a1'))); // detailsEnabled: false
      for (final kind in DetailKind.values) {
        expect(paths.any((p) => p.startsWith('${kind.basePath}/')), isTrue, reason: kind.name);
      }
    });

    test('a switched-off section drops its list page and its detail pages', () {
      final c = SitemapContent(
        features: _features({Sections.meetings: false, Sections.saints: false}),
        saints: [Saint.fromMap('s1', {'nameAr': 'القديس'})],
      );
      final paths = sitemapPaths(c);
      expect(paths, isNot(contains('/church-education')));
      expect(paths, isNot(contains('/about/saints/s1')));
      expect(paths, contains('/about')); // other /about sections still on
    });

    test('priests follow the section matching their status', () {
      final priests = [
        Priest.fromMap('serving', {'name': 'أ'}),
        Priest.fromMap('departed', {'name': 'ب', 'status': 'departed'}),
      ];
      final noDeparted = sitemapPaths(SitemapContent(features: _features({Sections.departedPriests: false}), priests: priests));
      expect(noDeparted, contains('/about/priests/serving'));
      expect(noDeparted, isNot(contains('/about/priests/departed')));
      final noServing = sitemapPaths(SitemapContent(features: _features({Sections.priests: false}), priests: priests));
      expect(noServing, isNot(contains('/about/priests/serving')));
      expect(noServing, contains('/about/priests/departed'));
    });

    test('custom sections and pages: only non-empty public categories, nav-hidden pages stay indexable, switches respected', () {
      final cats = [
        CustomCategory.fromMap('k1', {'slug': 'youth', 'nameAr': 'الشباب'}),
        CustomCategory.fromMap('k-empty', {'slug': 'empty-cat', 'nameAr': 'قسم فارغ'}),
        CustomCategory.fromMap('k-page', {'slug': 'guides', 'nameAr': 'أدلة'}),
        CustomCategory.fromMap('k2', {'slug': 'hidden', 'nameAr': 'مخفي', 'visible': false}),
        CustomCategory.fromMap('k3', {'slug': 'Bad Slug', 'nameAr': 'خطأ'}),
        CustomCategory.fromMap('k4', {'slug': 'youth', 'nameAr': 'مكرر', 'order': 5}),
      ];
      final entries = [
        CategoryEntry.fromMap('e1', {'categoryId': 'k1', 'titleAr': 'نشاط'}),
        CategoryEntry.fromMap('e-hidden', {'categoryId': 'k-empty', 'titleAr': 'مخفي', 'visible': false}),
      ];
      final pages = [
        CustomPage.fromMap('g1', {'slug': 'donate', 'titleAr': 'تبرع', 'showInNav': false}),
        CustomPage.fromMap('g2', {'slug': 'draft', 'titleAr': 'مسودة', 'visible': false}),
        CustomPage.fromMap('g3', {'slug': 'no-title'}),
        CustomPage.fromMap('g4', {'slug': 'guide-1', 'titleAr': 'دليل', 'placement': 'section', 'categoryId': 'k-page'}),
        CustomPage.fromMap('g5', {'slug': 'guide-hidden', 'titleAr': 'مخفي', 'placement': 'section', 'categoryId': 'k-empty', 'visible': false}),
      ];
      final paths = sitemapPaths(SitemapContent(features: _features(), categories: cats, entries: entries, pages: pages));
      expect(paths.where((p) => p.startsWith('/section/')), ['/section/youth', '/section/guides']);
      expect(paths.where((p) => p.startsWith('/page/')), ['/page/donate', '/page/guide-1']);

      // When customPages is off, a category whose only content is a section page is empty and excluded.
      final noPages = sitemapPaths(SitemapContent(
          features: _features({Sections.customPages: false}),
          categories: cats,
          entries: entries,
          pages: pages));
      expect(noPages.where((p) => p.startsWith('/section/')), ['/section/youth']);
      expect(noPages.where((p) => p.startsWith('/page/')), isEmpty);

      final off = sitemapPaths(SitemapContent(
          features: _features({Sections.customSections: false, Sections.customPages: false}),
          categories: cats,
          entries: entries,
          pages: pages));
      expect(off.where((p) => p.startsWith('/section/') || p.startsWith('/page/')), isEmpty);
    });

    test('detailItemOpens matches detailStateFor for every kind', () {
      final f = _features();
      expect(detailItemOpens(Meeting.fromMap('m', {'nameAr': 'x'}), f), isTrue);
      expect(detailItemOpens(Priest.fromMap('p', {'nameAr': 'x', 'status': 'departed'}), _features({Sections.departedPriests: false})),
          isFalse);
      expect(detailItemId(Saint.fromMap('s9', {'nameAr': 'x'})), 's9');
      expect(detailItemOpens('not an item', f), isFalse);
    });

    test('valid sitemaps.org XML, escaped, no duplicates', () {
      final xml = sitemapXml(['/', '/page/a', '/church-education/a%26b', '/page/a&b']);
      expect(xml, startsWith('<?xml version="1.0" encoding="UTF-8"?>'));
      expect(xml, contains('<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">'));
      expect(xml, contains('<loc>https://maximos-domadios-church.web.app/</loc>'));
      expect(xml, contains('/page/a&amp;b</loc>'));
      expect(xml, isNot(contains('a&b<')));
      expect('<url>'.allMatches(xml).length, 4);
      final c = SitemapContent(features: _features(), meetings: [Meeting.fromMap('m', {'nameAr': 'x'}), Meeting.fromMap('m', {'nameAr': 'x'})]);
      final paths = sitemapPaths(c);
      expect(paths.toSet().length, paths.length);
    });

    test('the static fallback sitemap lists the fixed pages the seed keeps on', () {
      final seed = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
      final features = FeatureSettings.fromMap(((seed['settings'] as Map)['features'] as Map).cast<String, dynamic>());
      final staticXml = File('web/sitemap.xml').readAsStringSync();
      final listed = RegExp(r'<loc>https://maximos-domadios-church\.web\.app([^<]*)</loc>')
          .allMatches(staticXml.replaceAll(RegExp(r'<!--[\s\S]*?-->'), ''))
          .map((m) => m[1]!)
          .toList();
      expect(listed, sitemapPaths(SitemapContent(features: features)));
    });

    test('robots.txt keeps pointing to the sitemap', () {
      expect(File('web/robots.txt').readAsStringSync(), contains('Sitemap: https://maximos-domadios-church.web.app/sitemap.xml'));
    });

    test('an export (seed features when the doc is missing) becomes the sitemap content', () {
      final seed = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
      final seedFeatures = ((seed['settings'] as Map)['features'] as Map).cast<String, dynamic>();
      final export = jsonDecode(jsonEncode({
        'features': null,
        'meetings': [
          {'id': 'm1', 'data': {'nameAr': 'اجتماع', 'startsAt': '2026-11-04T10:00:00.000Z'}}
        ],
        'activities': [],
        'facilities': [],
        'priests': [],
        'saints': [],
        'milestones': [],
        'categories': [
          {'id': 'k', 'data': {'slug': 'youth', 'nameAr': 'الشباب'}},
          {'id': 'k-empty', 'data': {'slug': 'empty', 'nameAr': 'فارغ'}},
        ],
        'entries': [
          {'id': 'e1', 'data': {'categoryId': 'k', 'titleAr': 'نشاط'}},
        ],
        'pages': [
          {'id': 'g', 'data': {'slug': 'donate', 'titleAr': 'تبرع'}}
        ],
      })) as Map<String, dynamic>;
      final paths = sitemapPaths(sitemapContentFromExport(export, seedFeatures: seedFeatures));
      expect(paths, containsAll(['/church-education/m1', '/section/youth', '/page/donate']));
      expect(paths, isNot(contains('/section/empty')));
      expect(paths.where((p) => p.startsWith('/clinics')), isEmpty);
      // A stored doc wins over the seed.
      export['features'] = {
        'sections': {Sections.meetings: false},
      };
      expect(
        sitemapPaths(sitemapContentFromExport(export, seedFeatures: seedFeatures)),
        isNot(contains('/church-education/m1')),
      );
      expect(() => sitemapContentFromExport({'features': null}), throwsFormatException);
    });

    test('sitemapContentFromExport skips soft-deleted items with deletedAt != null', () {
      final export = {
        'features': {'sections': {Sections.meetings: true}},
        'meetings': [
          {'id': 'm1', 'data': {'nameAr': 'اجتماع'}},
          {'id': 'm2', 'data': {'nameAr': 'اجتماع محذوف', 'deletedAt': '2026-11-14T10:00:00.000Z'}},
        ],
        'activities': [],
        'facilities': [],
        'priests': [],
        'saints': [],
        'milestones': [],
        'categories': [
          {'id': 'k1', 'data': {'slug': 'youth', 'nameAr': 'الشباب'}},
        ],
        'entries': [
          {'id': 'e1', 'data': {'categoryId': 'k1', 'titleAr': 'عنصر محذوف', 'deletedAt': '2026-11-14T10:00:00.000Z'}},
        ],
        'pages': [],
      };
      final content = sitemapContentFromExport(export);
      expect(content.meetings.map((m) => m.id), ['m1']);
      expect(content.entries, isEmpty);
      expect(sitemapPaths(content), isNot(contains('/section/youth')));
    });

    test('sitemap excludes unscheduled/expired custom pages and categories emptied by schedule (#164)', () {
      final export = {
        'exportedAt': '2026-12-05T10:00:00.000Z',
        'features': {
          'sections': {Sections.customSections: true, Sections.customPages: true}
        },
        'meetings': [],
        'activities': [],
        'facilities': [],
        'priests': [],
        'saints': [],
        'milestones': [],
        'categories': [
          {'id': 'k-active', 'data': {'slug': 'active-cat', 'nameAr': 'نشط'}},
          {'id': 'k-future', 'data': {'slug': 'future-cat', 'nameAr': 'قادم'}},
          {'id': 'k-expired', 'data': {'slug': 'expired-cat', 'nameAr': 'منتهي'}},
        ],
        'entries': [
          {
            'id': 'e-active',
            'data': {
              'categoryId': 'k-active',
              'titleAr': 'عنصر نشط',
              'startsAt': '2026-12-01T00:00:00.000Z',
              'endsAt': '2026-12-10T00:00:00.000Z',
            },
          },
          {
            'id': 'e-future',
            'data': {'categoryId': 'k-future', 'titleAr': 'عنصر قادم', 'startsAt': '2026-12-06T00:00:00.000Z'},
          },
        ],
        'pages': [
          {
            'id': 'p-active',
            'data': {
              'slug': 'active-page',
              'titleAr': 'صفحة نشطة',
              'startsAt': '2026-12-01T00:00:00.000Z',
              'endsAt': '2026-12-10T00:00:00.000Z',
            },
          },
          {
            'id': 'p-future',
            'data': {'slug': 'future-page', 'titleAr': 'صفحة قادمة', 'startsAt': '2026-12-06T00:00:00.000Z'},
          },
          {
            'id': 'p-expired',
            'data': {
              'slug': 'expired-page',
              'titleAr': 'صفحة منتهية',
              'placement': 'section',
              'categoryId': 'k-expired',
              'endsAt': '2026-12-04T23:59:59.000Z',
            },
          },
        ],
      };
      final paths = sitemapPaths(sitemapContentFromExport(export));
      expect(paths, contains('/section/active-cat'));
      expect(paths, contains('/page/active-page'));
      expect(paths, isNot(contains('/section/future-cat')));
      expect(paths, isNot(contains('/section/expired-cat')));
      expect(paths, isNot(contains('/page/future-page')));
      expect(paths, isNot(contains('/page/expired-page')));
    });

    test('sitemap excludes test/draft priests and saints (PR-24.1)', () {
      final paths = sitemapPaths(SitemapContent(
        features: _features(),
        priests: [
          Priest.fromMap('p-real', {'name': 'القمص بولا كمال'}),
          Priest.fromMap('p-draft', {'name': 'أبونا إختبار'}),
          Priest.fromMap('p-empty', {'name': ''}),
        ],
        saints: [
          Saint.fromMap('s-real', {'nameAr': 'الأنبا موسى الأسود'}),
          Saint.fromMap('s-wip', {'nameAr': 'قديس مسودة'}),
        ],
      ));
      expect(
        paths.where((p) => p.startsWith('/about/priests/') || p.startsWith('/about/saints/')).toList(),
        ['/about/priests/p-real', '/about/saints/s-real'],
      );
    });
  });
}
