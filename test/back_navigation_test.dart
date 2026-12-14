import 'package:church_portal/core/back_navigation.dart';
import 'package:church_portal/router.dart' show normalizeAppLinkUri;
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('decideBackAction', () {
    test('native apps always go', () {
      expect(
        decideBackAction(
          isWeb: false,
          previous: '/church-education',
          target: '/church-education',
        ),
        BackAction.go,
      );
    });

    test('web: coming from the target pops browser history', () {
      expect(
        decideBackAction(
          isWeb: true,
          previous: '/church-education',
          target: '/church-education',
        ),
        BackAction.historyBack,
      );
      expect(
        decideBackAction(
          isWeb: true,
          previous: '/church-education/',
          target: '/church-education',
        ),
        BackAction.historyBack,
      );
    });

    test('web: any other origin replaces the current entry', () {
      expect(
        decideBackAction(
          isWeb: true,
          previous: null,
          target: '/church-education',
        ),
        BackAction.replace,
      );
      expect(
        decideBackAction(
          isWeb: true,
          previous: '/search',
          target: '/church-education',
        ),
        BackAction.replace,
      );
    });
  });

  group('InAppBackHistory (ADR-191)', () {
    test('records forward hops and pops in LIFO order without re-pushing popped pages', () {
      final h = InAppBackHistory();
      h.recordTransition(from: '/mass-schedule', to: '/about/priests/p1');
      h.recordTransition(from: '/about/priests/p1', to: '/about/priests/p2');
      expect(h.length, 2);
      expect(h.peek, '/about/priests/p1');

      expect(h.pop(), '/about/priests/p1');
      h.recordTransition(from: '/about/priests/p2', to: '/about/priests/p1');
      expect(h.length, 1);
      expect(h.peek, '/mass-schedule');

      expect(h.pop(), '/mass-schedule');
      h.recordTransition(from: '/about/priests/p1', to: '/mass-schedule');
      expect(h.isEmpty, isTrue);
      expect(h.pop(), isNull);
    });

    test('ignores same-path query updates such as same-date reading tabs', () {
      final h = InAppBackHistory();
      h.recordTransition(
        from: '/readings/2026-04-12?tab=katameros',
        to: '/readings/2026-04-12?tab=verse',
      );
      expect(h.isEmpty, isTrue);

      h.recordTransition(
        from: '/readings/2026-04-12?tab=verse',
        to: '/readings/2026-04-13?tab=verse',
      );
      expect(h.length, 1);
      expect(h.pop(), '/readings/2026-04-12?tab=verse');
    });

    test('deduplicates consecutive entries and bounds stack to 25 entries', () {
      final h = InAppBackHistory();
      h.recordTransition(from: '/about', to: '/contact');
      h.recordTransition(from: '/about?lang=en', to: '/search');
      expect(h.length, 1);
      expect(h.peek, '/about?lang=en');

      h.clear();
      for (var i = 0; i < 30; i++) {
        h.recordTransition(from: '/readings/2026-04-${(i + 1).toString().padLeft(2, '0')}', to: '/readings/next-$i');
      }
      expect(h.length, InAppBackHistory.maxEntries);
      expect(h.pop(), '/readings/2026-04-30');
    });

    test('clears when landing on Home (/)', () {
      final h = InAppBackHistory();
      h.recordTransition(from: '/mass-schedule', to: '/about');
      expect(h.length, 1);
      h.recordTransition(from: '/about', to: '/');
      expect(h.isEmpty, isTrue);

      h.recordTransition(from: '/mass-schedule', to: '/about');
      h.recordTransition(from: '/about', to: '/?lang=en');
      expect(h.isEmpty, isTrue);
    });
  });

  group('normalizeAppLinkUri (ADR-191)', () {
    test('strips scheme, host, and trailing slash while preserving query parameters', () {
      expect(
        normalizeAppLinkUri(Uri.parse('https://maximos-domadios-church.web.app/readings/2026-04-12?tab=verse&lang=en'))
            .toString(),
        '/readings/2026-04-12?tab=verse&lang=en',
      );
      expect(
        normalizeAppLinkUri(Uri.parse('https://maximos-domadios-church.web.app/about/priests/p1/?highlight=p1'))
            .toString(),
        '/about/priests/p1?highlight=p1',
      );
      expect(
        normalizeAppLinkUri(Uri.parse('https://maximos-domadios-church.web.app/search?q=mass&lang=en')).toString(),
        '/search?q=mass&lang=en',
      );
      expect(
        normalizeAppLinkUri(Uri.parse('https://maximos-domadios-church.web.app')).toString(),
        '/',
      );
    });

    test('returns null for already-normalized relative URIs', () {
      expect(normalizeAppLinkUri(Uri.parse('/')), isNull);
      expect(normalizeAppLinkUri(Uri.parse('/readings/2026-04-12?tab=verse')), isNull);
      expect(normalizeAppLinkUri(Uri.parse('/about/priests/p1')), isNull);
    });
  });
}
