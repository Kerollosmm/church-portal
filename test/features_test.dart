import 'dart:convert';
import 'dart:io';

import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/assistant_context.dart';
import 'package:church_portal/domain/attention.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('FeatureSettings', () {
    test('missing doc / empty map = everything on, default layout', () {
      for (final f in [FeatureSettings.fromMap(null), FeatureSettings.fromMap(const {}), FeatureSettings.defaults]) {
        for (final s in Sections.all) {
          expect(f.enabled(s), isTrue, reason: s);
        }
        expect(f.homeOrder, HomeBlocks.defaultOrder);
        expect(f.theme, 'goldenHour'); // `burgundy` (legacy) and missing read as Golden hour
        expect(f.disabledCount, 0);
        // Banner is opt-in: off until enabled with text.
        expect(f.visibleHomeBlocks, isNot(contains(HomeBlocks.banner)));
      }
    });

    test('tolerant parsing: junk values ignored, unknown blocks dropped, missing blocks appended', () {
      final f = FeatureSettings.fromMap({
        'sections': {'meetings': false, 'schedule': 'nope', 'activities': true},
        'homeOrder': ['map', 'map', 'hero', 'directory'],
        'homeHidden': ['milestones', 'bogus'],
        'theme': 'neon',
      });
      expect(f.enabled(Sections.meetings), isFalse);
      expect(f.enabled(Sections.schedule), isTrue); // non-bool -> default on
      expect(f.homeOrder.take(2), ['map', 'directory']);
      expect(f.homeOrder.toSet(), HomeBlocks.defaultOrder.toSet());
      expect(f.homeOrder.length, HomeBlocks.defaultOrder.length);
      expect(f.homeHidden, {'milestones'});
      expect(f.theme, 'goldenHour'); // `burgundy` (legacy) and missing read as Golden hour
    });

    test('round-trips through toMap', () {
      final f = FeatureSettings.fromMap({
        'sections': {'meetings': false, 'assistant': false},
        'homeOrder': ['directory', 'map'],
        'homeHidden': ['quickContacts'],
        'bannerEnabled': true,
        'bannerAr': 'إعلان',
        'theme': 'navy',
      });
      final again = FeatureSettings.fromMap(f.toMap());
      expect(again.toMap(), f.toMap());
      expect(f.toMap()['sections'], hasLength(Sections.all.length));
    });

    test('parses install and pushSettings without serializing them in toMap', () {
      final f = FeatureSettings.fromMap({
        'installPrompt': false,
        'installApkVersion': '2.0.0',
        'push': true,
        'pushVapidKey': 'test-vapid-key-12345678901234567890123456789012345678901234567890123456789012345678901234567890',
        'pushTypes': ['announcements', 'seasons'],
      });
      expect(f.install.enabled, isFalse);
      expect(f.install.apkVersion, '2.0.0');
      expect(f.pushSettings.enabled, isTrue);
      expect(f.pushSettings.offered, [NotifyType.announcements, NotifyType.seasons]);
      expect(f.toMap().containsKey('installPrompt'), isFalse);
      expect(f.toMap().containsKey('push'), isFalse);
    });

    test('disabled sections guard their routes', () {
      final f = FeatureSettings.fromMap({
        'sections': {'meetings': false, 'schedule': false, 'assistant': false},
      });
      expect(f.routeEnabled('/church-education'), isFalse);
      expect(f.routeEnabled('/church-education/'), isFalse);
      // ADR-057: /notifications follows the push switch (off by default), trailing slash too.
      expect(f.routeEnabled('/notifications'), isFalse);
      expect(f.routeEnabled('/notifications/'), isFalse);
      expect(f.routeEnabled('/mass-schedule'), isFalse);
      expect(f.routeEnabled('/ask'), isFalse);
      expect(f.routeEnabled('/'), isTrue);
      expect(f.routeEnabled('/admin'), isTrue);
      expect(f.routeEnabled('/public-services'), isTrue);
    });

    test('pages built from several sections stay up while any one is on', () {
      var f = FeatureSettings.fromMap({
        'sections': {'history': false, 'saints': false, 'priests': false, 'milestones': false},
      });
      expect(f.routeEnabled('/about'), isTrue); // departed fathers still on
      f = f.copyWith(sections: {...f.sections, Sections.departedPriests: false});
      expect(f.routeEnabled('/about'), isFalse);
      // Milestones (when aboutMilestones is on) also keeps /about up on its own.
      final onlyMilestones = f.copyWith(sections: {...f.sections, Sections.milestones: true});
      expect(onlyMilestones.routeEnabled('/about'), isTrue);
      expect(onlyMilestones.copyWith(aboutMilestones: false).routeEnabled('/about'), isFalse);

      var c = FeatureSettings.fromMap({
        'sections': {'contactInfo': false, 'socials': false},
      });
      expect(c.routeEnabled('/contact'), isTrue); // the form is still on
      c = c.copyWith(sections: {...c.sections, Sections.contactForm: false});
      expect(c.routeEnabled('/contact'), isFalse);
    });

    test('detail sub-routes are gated by their parent section (prefix-aware)', () {
      final off = FeatureSettings.fromMap({
        'sections': {
          'meetings': false, 'activities': false, 'services': false, //
          'priests': false, 'saints': false, 'milestones': false,
        },
      });
      for (final p in [
        '/church-education/youth', '/church-education/youth/', '/church-activities/choir',
        '/public-services/nursery', '/about/saints/st-moses', '/about/milestones/visit-2025',
      ]) {
        expect(off.routeEnabled(p), isFalse, reason: p);
        expect(FeatureSettings.defaults.routeEnabled(p), isTrue, reason: p);
      }
      // Departed fathers keep /about/priests/* alive on their own.
      expect(off.routeEnabled('/about/priests/fr-x'), isTrue);
      expect(off.copyWith(sections: {...off.sections, Sections.departedPriests: false}).routeEnabled('/about/priests/fr-x'),
          isFalse);
      // /about itself still follows history/saints/priests/departed.
      expect(off.routeEnabled('/about'), isTrue);
      // A look-alike prefix is not a sub-route.
      expect(off.routeEnabled('/church-educationx'), isTrue);
    });

    test('routeEnabled ignores query strings, fragments, and trailing slashes', () {
      final f = FeatureSettings.fromMap({
        'sections': {
          'contactInfo': false,
          'socials': false,
          'contactForm': false,
          'meetings': false,
        },
      });
      for (final p in [
        '/contact',
        '/contact/',
        '/contact?tab=form',
        '/contact/?tab=form',
        '/contact#hours',
        '/contact?tab=form#hours',
        '/church-education?day=fri',
        '/church-education/youth?tab=1#top',
        '/notifications?unread=1',
        '/notifications/#all',
      ]) {
        expect(f.routeEnabled(p), isFalse, reason: p);
      }
      expect(f.routeEnabled('/mass-schedule?day=fri#morning'), isTrue);
    });

    test('sectionsForPath maps exact and sub paths', () {
      expect(sectionsForPath('/church-education'), [Sections.meetings]);
      expect(sectionsForPath('/church-education/a'), [Sections.meetings]);
      expect(sectionsForPath('/church-activities/a'), [Sections.activities]);
      expect(sectionsForPath('/public-services/a'), [Sections.services]);
      expect(sectionsForPath('/about/priests/a'), [Sections.priests, Sections.departedPriests]);
      expect(sectionsForPath('/about/saints/a'), [Sections.saints]);
      expect(sectionsForPath('/about/milestones/a'), [Sections.milestones]);
      expect(sectionsForPath('/about'), routeSections['/about']);
      expect(sectionsForPath('/mass-schedule'), [Sections.schedule]);
      expect(sectionsForPath('/contact'), routeSections['/contact']);
      expect(sectionsForPath('/ask'), [Sections.assistant]);
      expect(sectionsForPath('/'), isNull);
      expect(sectionsForPath('/admin'), isNull);
      expect(sectionsForPath('/admin/meetings'), isNull);
    });

    test('home blocks follow order, hidden set and their sections', () {
      final f = FeatureSettings.fromMap({
        'sections': {'schedule': false, 'milestones': false},
        'homeOrder': ['map', 'directory', 'nextMass', 'quickContacts', 'alerts', 'milestones', 'banner'],
        'homeHidden': ['alerts'],
        'bannerEnabled': true,
        'bannerEn': 'Christmas schedule is out',
      });
      expect(f.visibleHomeBlocks, ['map', 'directory', 'quickContacts', 'banner']);
      // Banner needs text.
      expect(f.copyWith(bannerEn: '  ').showHomeBlock(HomeBlocks.banner), isFalse);
      // Contact info off removes the phones card and the map.
      final g = f.copyWith(sections: {...f.sections, Sections.contactInfo: false});
      expect(g.visibleHomeBlocks, ['directory', 'banner']);
    });
  });

  group('page headers (pageHeaders)', () {
    test('customizable pages are listed with bilingual labels', () {
      expect(CustomizablePages.all, [
        'about',
        'schedule',
        'education',
        'activities',
        'services',
        'contact',
        'ask',
        'notifications',
      ]);
      for (final k in CustomizablePages.all) {
        expect(CustomizablePages.labels[k], hasLength(2), reason: k);
      }
    });

    test('PageCustom parses, reports emptiness and round-trips', () {
      expect(PageCustom.empty.isEmpty, isTrue);
      expect(const PageCustom(introEn: '  ').isEmpty, isTrue);
      final p = PageCustom.fromMap(const {'titleAr': 'عنوان', 'subtitleEn': 'Sub', 'introAr': 'مقدمة', 'junk': 1});
      expect(p.isEmpty, isFalse);
      expect(p.titleAr, 'عنوان');
      expect(p.titleEn, '');
      expect(p.subtitleEn, 'Sub');
      expect(p.introAr, 'مقدمة');
      expect(PageCustom.fromMap(p.toMap()).toMap(), p.toMap());
      expect(p.toMap().keys.toSet(), {'titleAr', 'titleEn', 'subtitleAr', 'subtitleEn', 'introAr', 'introEn'});
    });

    test('defaults: no custom headers; unknown keys and empty entries dropped', () {
      expect(FeatureSettings.defaults.pageHeaders, isEmpty);
      expect(FeatureSettings.defaults.pageHeader('education'), PageCustom.empty);
      final f = FeatureSettings.fromMap({
        'pageHeaders': {
          'education': {'titleAr': 'اجتماعاتنا', 'introEn': 'Join us'},
          'about': {'titleAr': ' '},
          'bogus': {'titleAr': 'x'},
          'contact': 'not a map',
        },
      });
      expect(f.pageHeaders.keys, ['education']);
      expect(f.pageHeader('education').titleAr, 'اجتماعاتنا');
      expect(f.pageHeader('education').introEn, 'Join us');
      expect(f.pageHeader('about').isEmpty, isTrue);
      expect(f.toMap()['pageHeaders'], {
        'education': {'titleAr': 'اجتماعاتنا', 'titleEn': '', 'subtitleAr': '', 'subtitleEn': '', 'introAr': '', 'introEn': 'Join us'},
      });
      expect(FeatureSettings.fromMap(f.toMap()).toMap(), f.toMap());
      expect(FeatureSettings.fromMap(const {'pageHeaders': 'x'}).pageHeaders, isEmpty);
      final g = f.copyWith(pageHeaders: {'ask': const PageCustom(titleEn: 'Ask us')});
      expect(g.pageHeader('ask').titleEn, 'Ask us');
      expect(g.pageHeader('education').isEmpty, isTrue);
      expect(f.copyWith(theme: 'navy').pageHeader('education').titleAr, 'اجتماعاتنا');
    });
  });

  group('footer (FR-G-04)', () {
    test('defaults show phones, socials and quick links with no note', () {
      for (final c in [FeatureSettings.defaults.footer, const FooterConfig(), FooterConfig.fromMap(null)]) {
        expect(c.showPhones, isTrue);
        expect(c.showSocials, isTrue);
        expect(c.showQuickLinks, isTrue);
        expect(c.noteAr, '');
        expect(c.noteEn, '');
      }
      expect(FeatureSettings.defaults.toMap()['footer'],
          {'showPhones': true, 'showSocials': true, 'showQuickLinks': true, 'noteAr': '', 'noteEn': ''});
    });

    test('parses tolerantly and round-trips', () {
      final f = FeatureSettings.fromMap({
        'footer': {'showPhones': false, 'showSocials': 'no', 'showQuickLinks': false, 'noteAr': 'ملاحظة', 'noteEn': 5},
      });
      expect(f.footer.showPhones, isFalse);
      expect(f.footer.showSocials, isTrue); // non-bool -> default
      expect(f.footer.showQuickLinks, isFalse);
      expect(f.footer.noteAr, 'ملاحظة');
      expect(f.footer.noteEn, '');
      expect(FeatureSettings.fromMap(f.toMap()).toMap(), f.toMap());
      expect(FeatureSettings.fromMap(const {'footer': 'x'}).footer.showPhones, isTrue);
      expect(f.copyWith(footer: const FooterConfig(noteEn: 'Hi')).footer.noteEn, 'Hi');
      expect(f.copyWith(theme: 'navy').footer.showPhones, isFalse);
    });
  });

  group('publicItems', () {
    test('drops hidden items and sorts stably by order', () {
      const items = [
        Saint(id: 'a', nameAr: 'a', nameEn: 'a', order: 2),
        Saint(id: 'b', nameAr: 'b', nameEn: 'b', order: 1),
        Saint(id: 'c', nameAr: 'c', nameEn: 'c', order: 1, visible: false),
        Saint(id: 'd', nameAr: 'd', nameEn: 'd', order: 1),
        Saint(id: 'e', nameAr: 'e', nameEn: 'e', order: 0),
      ];
      expect(publicItems(items).map((s) => s.id), ['e', 'b', 'd', 'a']);
    });

    test('visible flag defaults to true and is read from data', () {
      expect(Facility.fromMap('x', const {'visible': 'no'}).visible, isTrue);
      expect(Activity.fromMap('x', const {'order': 7}).order, 7);
    });
  });

  group('seed', () {
    final seed = SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);

    test('ships settings/features with every section on (offline fallback respects defaults)', () {
      expect(seed.collection('settings').containsKey('features'), isTrue);
      final f = seed.features;
      for (final s in Sections.all) {
        expect(f.enabled(s), isTrue, reason: s);
        expect((seed.raw['settings']['features']['sections'] as Map).containsKey(s), isTrue, reason: s);
      }
      expect(f.homeOrder, HomeBlocks.defaultOrder);
    });

    test('seed bishop line is present', () {
      expect(seed.settings.bishopAr, contains('بافلي'));
      expect(seed.settings.bishopEn, contains('Pavly'));
    });
  });

  group('assistant context respects toggles', () {
    final seed = SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);
    String build(FeatureSettings f) => buildAssistantInstruction(AssistantPromptData(
          settings: seed.settings,
          liturgies: seed.liturgies,
          seasons: seed.seasons,
          meetings: seed.list('meetings', Meeting.fromMap),
          activities: seed.list('activities', Activity.fromMap),
          facilities: seed.list('facilities', Facility.fromMap),
          now: CairoTime.at(2026, 11, 1, 600),
          features: f,
        ));

    test('all on: every section present', () {
      final t = build(FeatureSettings.defaults);
      for (final h in ['## Weekly liturgy schedule', '## Sunday school', '## Activities', '## Public services']) {
        expect(t, contains(h));
      }
    });

    test('switched-off sections are left out', () {
      final t = build(FeatureSettings.fromMap({
        'sections': {'meetings': false, 'socials': false, 'services': false},
      }));
      expect(t, isNot(contains('## Sunday school')));
      expect(t, isNot(contains('## Public services')));
      expect(t, isNot(contains('Facebook: ')));
      expect(t, contains('## Weekly liturgy schedule'));
    });
  });

  group('season preset overlay (ADR-133 staged / legacy pre-PR-2)', () {
    final start = DateTime.utc(2027, 4, 25, 4);
    final end = DateTime.utc(2027, 5, 1, 22);
    final before = start.subtract(const Duration(days: 3));
    final during = start.add(const Duration(days: 1));
    final oldLiveEnd = DateTime.utc(2027, 4, 26, 23, 59);
    final regularLiveEnd = DateTime.utc(2027, 6, 1);

    Map<String, dynamic> stagedPreset({
      List<String> options = const ['hideMeetings', 'heroMotionOff', 'weddingOff', 'theme', 'live'],
      String stagedLiveUrl = 'https://youtu.be/staged',
      DateTime? stagedLiveEndsAt,
    }) =>
        {
          'seasonId': 'hw',
          'seasonKey': 'holy_week',
          'appliedAt': before,
          'startsAt': start,
          'endsAt': end,
          'options': options,
          'previous': const {'seasonActive': false},
          'staged': {
            if (stagedLiveUrl.isNotEmpty) 'liveUrl': stagedLiveUrl,
            'liveEndsAt': stagedLiveEndsAt ?? end,
          },
        };

    FeatureSettings baseline({Map<String, dynamic>? preset}) => FeatureSettings.fromMap({
          'sections': {'meetings': true},
          'heroMotion': true,
          'weddingBookingOff': false,
          'theme': 'navy',
          'liveUrl': 'https://youtu.be/regular',
          'liveEndsAt': regularLiveEnd,
          'seasonPreset': preset ?? stagedPreset(),
        });

    void expectBaseline(FeatureSettings f, {bool meetings = true, String? reason}) {
      expect(f.enabled(Sections.meetings), meetings, reason: reason);
      expect(f.heroMotion, isTrue, reason: reason);
      expect(f.weddingBookingOff, isFalse, reason: reason);
      expect(f.theme, 'navy', reason: reason);
      expect(f.today.liveUrl, 'https://youtu.be/regular', reason: reason);
      expect(f.today.liveEndsAt, regularLiveEnd, reason: reason);
    }

    test('before startsAt a staged preset has no effect at all', () {
      expectBaseline(baseline().effectiveAt(before));
    });

    test('inside [startsAt, endsAt) every ticked option overlays the live settings', () {
      final f = baseline().effectiveAt(during);
      expect(f.enabled(Sections.meetings), isFalse);
      expect(f.heroMotion, isFalse);
      expect(f.weddingBookingOff, isTrue);
      expect(f.theme, 'holyWeek');
      expect(f.today.liveUrl, 'https://youtu.be/staged');
      expect(f.today.liveEndsAt, end);
      expect(f.today.liveEnabled, isFalse, reason: 'the banner is still switched on by hand');
    });

    test('at and after endsAt the baseline is untouched', () {
      for (final at in [end, end.add(const Duration(days: 1))]) {
        expectBaseline(baseline().effectiveAt(at), reason: '$at');
      }
    });

    test('only the ticked options overlay the live settings', () {
      expectBaseline(baseline(preset: stagedPreset(options: const ['hideMeetings'])).effectiveAt(during), meetings: false);
    });

    test('a staged live entry with no url leaves today untouched', () {
      final f = baseline(preset: stagedPreset(options: const ['live'], stagedLiveUrl: '')).effectiveAt(during);
      expect(f.today.liveUrl, 'https://youtu.be/regular');
      expect(f.today.liveEndsAt, regularLiveEnd);
    });

    test('a cleared staged deadline falls back to stored liveEndsAt', () {
      final preset = stagedPreset(options: const ['live'])..['staged'] = {'liveUrl': 'https://youtu.be/staged'};
      final f = baseline(preset: preset).effectiveAt(during);
      expect(f.today.liveUrl, 'https://youtu.be/staged');
      expect(f.today.liveEndsAt, regularLiveEnd);
    });

    test('a legacy preset still restores the switches at endsAt', () {
      final stored = FeatureSettings.fromMap({
        'sections': {'meetings': false},
        'heroMotion': false,
        'weddingBookingOff': true,
        'seasonPreset': {
          'seasonId': 'hw',
          'seasonKey': 'holy_week',
          'endsAt': end,
          'options': ['hideMeetings', 'heroMotionOff', 'weddingOff'],
          'previous': {'meetings': true, 'heroMotion': true, 'weddingBookingOff': false},
        },
      });
      expect(stored.effectiveAt(during).enabled(Sections.meetings), isFalse,
          reason: 'the stored values apply while the season runs');
      final f = stored.effectiveAt(end);
      expect(f.enabled(Sections.meetings), isTrue);
      expect(f.heroMotion, isTrue);
      expect(f.weddingBookingOff, isFalse);
    });

    test('a legacy preset restores the live link at endsAt unless an admin cleared it', () {
      final preset = {
        'seasonId': 'hw',
        'endsAt': end,
        'options': ['live'],
        'previous': {'liveUrl': 'https://youtu.be/old', 'liveEndsAt': oldLiveEnd},
      };
      final live = FeatureSettings.fromMap({
        'liveUrl': 'https://youtu.be/preset',
        'liveEndsAt': end,
        'seasonPreset': preset,
      }).effectiveAt(end);
      expect(live.today.liveUrl, 'https://youtu.be/old');
      expect(live.today.liveEndsAt, oldLiveEnd);
      final cleared = FeatureSettings.fromMap({
        'liveUrl': '',
        'liveEndsAt': end,
        'seasonPreset': preset,
      }).effectiveAt(end);
      expect(cleared.today.liveUrl, '');
      expect(cleared.today.liveEndsAt, end);
    });
  });

  group('englishEnabled & missing English helpers (P2-27b)', () {
    test('englishEnabled defaults true, parses tolerantly, and round-trips through toMap/copyWith/effectiveAt', () {
      expect(FeatureSettings.defaults.englishEnabled, isTrue);
      expect(FeatureSettings.fromMap(null).englishEnabled, isTrue);
      expect(FeatureSettings.fromMap(const {'englishEnabled': 'nope'}).englishEnabled, isTrue);

      final off = FeatureSettings.fromMap(const {'englishEnabled': false});
      expect(off.englishEnabled, isFalse);
      expect(off.toMap()['englishEnabled'], isFalse);
      expect(FeatureSettings.fromMap(off.toMap()).englishEnabled, isFalse);
      expect(off.copyWith(theme: 'navy').englishEnabled, isFalse);
      expect(off.copyWith(englishEnabled: true).englishEnabled, isTrue);
      expect(off.effectiveAt(CairoTime.at(2026, 11, 1, 600)).englishEnabled, isFalse);
    });

    test('seed ships englishEnabled true', () {
      final seed = SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);
      expect(seed.features.englishEnabled, isTrue);
      expect(seed.raw['settings']['features']['englishEnabled'], isTrue);
    });

    test('englishFieldPairs & docMissingEnglish detect missing English when Arabic is filled', () {
      final liturgyPairs = englishFieldPairs(collectionById('liturgies')!.fields);
      expect(liturgyPairs, contains(('nameAr', 'nameEn')));
      expect(docMissingEnglish({'nameAr': 'قداس', 'nameEn': ''}, liturgyPairs), isTrue);
      expect(docMissingEnglish({'nameAr': 'قداس', 'nameEn': 'Liturgy'}, liturgyPairs), isFalse);
      expect(docMissingEnglish({'nameAr': '', 'nameEn': ''}, liturgyPairs), isFalse);

      final saintPairs = englishFieldPairs(collectionById('saints')!.fields);
      expect(saintPairs, contains(('feastGregorianAr', 'feastGregorian')));

      final priestPairs = englishFieldPairs(collectionById('priests')!.fields);
      expect(priestPairs, contains(('name', 'nameEn')));
    });
  });
}
