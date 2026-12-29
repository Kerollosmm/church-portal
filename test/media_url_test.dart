import 'package:church_portal/config/app_config.dart';
import 'package:church_portal/core/media_url.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppConfig.siteOrigin', () {
    test('defaults to Cloudflare Pages origin', () {
      expect(AppConfig.siteOrigin, 'https://maximos-domadios-church.pages.dev');
      expect(kDefaultMediaSiteOrigin, AppConfig.siteOrigin);
    });
  });

  group('isRelativeMediaPath & isValidImageUrl', () {
    test('accepts safe /media/... paths and rejects traversal/double-slash/non-media paths', () {
      expect(isRelativeMediaPath('/media/milestones/pope-visit-9703.webp'), isTrue);
      expect(isRelativeMediaPath('/media/hero.png?v=2#top'), isTrue);
      expect(isValidImageUrl('/media/milestones/pope-visit-9703.webp'), isTrue);
      expect(isValidImageUrl('/media/hero.webp'), isTrue);

      for (final bad in [
        '/media/../secret.webp',
        '/media//double.webp',
        '/images/other.jpg',
        '//maximos-domadios-church.web.app/media/a.webp',
        '/media/with space.webp',
        '/media/${'a' * 500}.webp',
        '',
      ]) {
        expect(isRelativeMediaPath(bad), isFalse, reason: bad);
        expect(isValidImageUrl(bad), isFalse, reason: bad);
      }
    });

    test('Priest.displayImage accepts relative /media/... legacy photoUrl', () {
      const priest = Priest(id: 'p1', name: 'Fr. Test', photoUrl: '/media/priests/fr-test.webp');
      expect(priest.displayImage, const MediaImage.url('/media/priests/fr-test.webp'));
    });
  });

  group('resolveMediaUrlWithOrigin', () {
    const webOrigin = 'https://pr-452.maximos-domadios-church.pages.dev';
    const nativeOrigin = 'https://maximos-domadios-church.pages.dev';

    test('resolves relative /media/... and media/... against current origin on web', () {
      expect(
        resolveMediaUrlWithOrigin(
          '/media/milestones/pope-visit-9703.webp',
          isWeb: true,
          fallbackOrigin: nativeOrigin,
          currentOrigin: webOrigin,
        ),
        '$webOrigin/media/milestones/pope-visit-9703.webp',
      );
      expect(
        resolveMediaUrlWithOrigin(
          'media/milestones/pope-visit-9712.webp?w=800',
          isWeb: true,
          fallbackOrigin: nativeOrigin,
          currentOrigin: '$webOrigin/',
        ),
        '$webOrigin/media/milestones/pope-visit-9712.webp?w=800',
      );
    });

    test('resolves relative /media/... and legacy site hosts against fallbackOrigin on non-web', () {
      for (final legacyHost in kKnownSiteHosts) {
        expect(
          resolveMediaUrlWithOrigin(
            'https://$legacyHost/media/saints/moses.webp',
            isWeb: false,
            fallbackOrigin: nativeOrigin,
          ),
          '$nativeOrigin/media/saints/moses.webp',
          reason: legacyHost,
        );
      }
      expect(
        resolveMediaUrlWithOrigin(
          '/media/saints/moses.webp',
          isWeb: false,
          fallbackOrigin: nativeOrigin,
        ),
        '$nativeOrigin/media/saints/moses.webp',
      );
    });

    test('rewrites legacy .web.app /media/... URLs to current web origin for same-origin CSP', () {
      expect(
        resolveMediaUrlWithOrigin(
          'https://maximos-domadios-church.web.app/media/milestones/pope-visit-9703.webp',
          isWeb: true,
          fallbackOrigin: nativeOrigin,
          currentOrigin: webOrigin,
        ),
        '$webOrigin/media/milestones/pope-visit-9703.webp',
      );
      expect(
        resolveMediaUrlWithOrigin(
          'https://asafra-church-portal.web.app/media/priests/abouna.webp',
          isWeb: true,
          fallbackOrigin: nativeOrigin,
          currentOrigin: 'https://custom.church.example',
        ),
        'https://custom.church.example/media/priests/abouna.webp',
      );
    });

    test('leaves external URLs, non-/media/ site paths, and unsafe URLs untouched', () {
      for (final external in [
        'https://www.youtube.com/watch?v=abc123',
        'https://st-takla.org/Gallery/Saint-Moses.jpg',
        'https://firebasestorage.googleapis.com/v0/b/asafra-church-portal/o/photo.webp?alt=media',
        'https://evil.example/media/fake.webp',
        'https://maximos-domadios-church.web.app.evil.example/media/fake.webp',
        'https://maximos-domadios-church.web.app/art/saint-moses-black.webp',
        'https://maximos-domadios-church.web.app/media/../secret.webp',
        '//evil.example/media/fake.webp',
      ]) {
        expect(
          resolveMediaUrlWithOrigin(
            external,
            isWeb: true,
            fallbackOrigin: nativeOrigin,
            currentOrigin: webOrigin,
          ),
          external,
          reason: external,
        );
      }
    });

    test('resolveMediaUrl wrapper uses AppConfig.siteOrigin on non-web VM', () {
      expect(
        resolveMediaUrl('/media/milestones/pope-visit-9703.webp'),
        '${AppConfig.siteOrigin}/media/milestones/pope-visit-9703.webp',
      );
      expect(
        resolveMediaUrl('https://maximos-domadios-church.web.app/media/milestones/pope-visit-9703.webp'),
        '${AppConfig.siteOrigin}/media/milestones/pope-visit-9703.webp',
      );
      expect(resolveMediaUrl('https://st-takla.org/foo.jpg'), 'https://st-takla.org/foo.jpg');
    });
  });

  group('normalizeMediaUrlForStorage', () {
    test('strips known site hosts and current origin when path is /media/...', () {
      for (final host in kKnownSiteHosts) {
        expect(
          normalizeMediaUrlForStorageWithOrigin('https://$host/media/milestones/pope-visit-9703.webp?v=1'),
          '/media/milestones/pope-visit-9703.webp?v=1',
          reason: host,
        );
      }
      expect(
        normalizeMediaUrlForStorageWithOrigin(
          'https://custom.church.example/media/hero.webp',
          currentOrigin: 'https://custom.church.example',
        ),
        '/media/hero.webp',
      );
      expect(normalizeMediaUrlForStorage('media/hero.webp'), '/media/hero.webp');
      expect(normalizeMediaUrlForStorage('/media/hero.webp'), '/media/hero.webp');
      expect(normalizeMediaUrlForStorage('  '), '');
    });

    test('keeps external URLs and non-/media/ paths untouched', () {
      for (final external in [
        'https://st-takla.org/Gallery/test.jpg',
        'https://firebasestorage.googleapis.com/v0/b/bucket/o/img.png?alt=media',
        'https://youtube.com/watch?v=123',
        'https://maximos-domadios-church.web.app/art/saint-moses-black.webp',
        'https://maximos-domadios-church.web.app/media/../bad.webp',
        'https://evil.example/media/bad.webp',
      ]) {
        expect(normalizeMediaUrlForStorage(external), external, reason: external);
      }
    });
  });

  group('downscaleYoutubeThumbnailUrl', () {
    test('rewrites maxresdefault, sddefault, and hqdefault to mqdefault when targetPhysicalPx <= 480', () {
      for (final variant in ['maxresdefault.jpg', 'sddefault.jpg', 'hqdefault.jpg']) {
        final input = 'https://i.ytimg.com/vi/dQw4w9WgXcQ/$variant';
        for (final target in [1, 64, 128, 220, 440, 480]) {
          expect(
            downscaleYoutubeThumbnailUrl(input, targetPhysicalPx: target),
            'https://i.ytimg.com/vi/dQw4w9WgXcQ/mqdefault.jpg',
            reason: '$variant @ ${target}px',
          );
        }
      }
      expect(
        resolveMediaUrl('https://i.ytimg.com/vi/abc_123-XYZ/maxresdefault.jpg', targetPhysicalPx: 64),
        'https://i.ytimg.com/vi/abc_123-XYZ/mqdefault.jpg',
      );
      expect(
        downscaleYoutubeThumbnailUrl('https://I.YTIMG.COM/vi/abc_123-XYZ/maxresdefault.jpg', targetPhysicalPx: 220),
        'https://i.ytimg.com/vi/abc_123-XYZ/mqdefault.jpg',
      );
    });

    test('preserves query parameters and fragments when rewriting', () {
      expect(
        downscaleYoutubeThumbnailUrl(
          'https://i.ytimg.com/vi/dQw4w9WgXcQ/maxresdefault.jpg?sqp=-oaymwEm&rs=AOn4CL#thumb',
          targetPhysicalPx: 480,
        ),
        'https://i.ytimg.com/vi/dQw4w9WgXcQ/mqdefault.jpg?sqp=-oaymwEm&rs=AOn4CL#thumb',
      );
    });

    test('leaves URL unchanged when targetPhysicalPx is null, non-positive, or > 480', () {
      const input = 'https://i.ytimg.com/vi/dQw4w9WgXcQ/maxresdefault.jpg';
      for (final target in [null, 0, -1, 481, 640, 1280]) {
        expect(
          downscaleYoutubeThumbnailUrl(input, targetPhysicalPx: target),
          input,
          reason: 'target=$target',
        );
      }
      expect(resolveMediaUrl(input), input);
      expect(resolveMediaUrl(input, targetPhysicalPx: 481), input);
    });

    test('leaves non-YouTube URLs and unsupported i.ytimg.com paths/variants unchanged', () {
      for (final url in [
        'https://i.ytimg.com/vi/dQw4w9WgXcQ/mqdefault.jpg',
        'https://i.ytimg.com/vi/dQw4w9WgXcQ/default.jpg',
        'https://i.ytimg.com/vi/dQw4w9WgXcQ/0.jpg',
        'https://i.ytimg.com/vi_webp/dQw4w9WgXcQ/maxresdefault.webp',
        'https://i.ytimg.com/an_webp/dQw4w9WgXcQ/maxresdefault.jpg',
        'https://i.ytimg.com/vi/bad/path/maxresdefault.jpg',
        'http://i.ytimg.com/vi/dQw4w9WgXcQ/maxresdefault.jpg',
        'https://i.ytimg.com:8443/vi/dQw4w9WgXcQ/maxresdefault.jpg',
        'https://user@i.ytimg.com/vi/dQw4w9WgXcQ/maxresdefault.jpg',
        'https://img.youtube.com/vi/dQw4w9WgXcQ/maxresdefault.jpg',
        'https://st-takla.org/Gallery/Saint-Moses.jpg',
        '/media/priests/abouna.webp',
      ]) {
        expect(downscaleYoutubeThumbnailUrl(url, targetPhysicalPx: 64), url, reason: url);
      }
    });
  });
}
