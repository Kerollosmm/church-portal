import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:church_portal/domain/item_detail.dart';
import 'package:church_portal/ui/widgets/hero_ambient.dart';
import 'package:church_portal/ui/widgets/hero_ambient_spec.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// ADR-037: PageSpeed (performance, best practices, agentic browsing) without
/// changing what visitors see.
void main() {
  group('hero ambient spec (web DOM layer = Flutter painter)', () {
    test('the rays keep the PR #15 geometry and shimmer', () {
      const size = Size(1350, 780);
      for (final shimmer in [0.0, 0.25, 0.6]) {
        final rays = HeroAmbientSpec.rays(size, shimmer: shimmer, strength: 0.6);
        expect(rays, hasLength(14));
        for (var i = 0; i < 14; i++) {
          // The formula LightRaysPainter used before the refactor.
          final t = i / 13;
          final angle = math.pi / 2 + (t - 0.5) * 1.5;
          final width = 0.035 + 0.02 * math.sin(i * 1.7);
          final phase = math.sin((shimmer * 2 * math.pi) + i * 0.9) * 0.5 + 0.5;
          final origin = Offset(size.width / 2, -size.height * 0.08);
          final reach = size.height * 1.05;
          expect(rays[i].alpha, closeTo((0.10 + 0.16 * phase) * 0.6, 1e-9));
          expect(rays[i].origin, origin);
          expect(rays[i].p1.dx, closeTo(origin.dx + math.cos(angle - width / 2) * reach, 1e-9));
          expect(rays[i].p2.dy, closeTo(origin.dy + math.sin(angle + width / 2) * reach, 1e-9));
          // RadialGradient(center: topCenter, radius: 1) over the circle of
          // `reach` around the origin: centred `reach` above it, radius 2 x reach.
          expect(rays[i].gradientCenter, Offset(origin.dx, origin.dy - reach));
          expect(rays[i].gradientRadius, 2 * reach);
        }
      }
      expect(HeroAmbientSpec.raySigma(const Size(200, 100)), 4);
      expect(HeroAmbientSpec.raySigma(size), closeTo(16.2, 1e-9));
    });

    test('phase weights crossfade neighbours and always sum to 1', () {
      const n = HeroAmbientSpec.shimmerPhases;
      for (var i = 0; i <= 200; i++) {
        final t = i / 200;
        final w = [for (var k = 0; k < n; k++) HeroAmbientSpec.phaseWeight(k, n, t)];
        expect(w.reduce((a, b) => a + b), closeTo(1, 1e-9), reason: 't=$t');
        expect(w.where((x) => x > 1e-9).length, lessThanOrEqualTo(2), reason: 't=$t');
      }
      for (var k = 0; k < n; k++) {
        expect(HeroAmbientSpec.phaseWeight(k, n, k / n), closeTo(1, 1e-9));
      }
      // Same cycles as the Flutter clock (60 s, shimmer 8x per cycle).
      expect(HeroAmbientSpec.clock.inMilliseconds / HeroAmbientSpec.shimmerCycle.inMilliseconds, 8);
    });

    test('tests and Android paint the ambient layers in Flutter (DOM layer is web-only)', () {
      expect(heroAmbientInDom, isFalse);
    });

    test('web haze strip uses canvas instead of CSS background-image div so it never steals LCP', () {
      final src = File('lib/ui/widgets/hero_ambient_web.dart').readAsStringSync().replaceAll('\r\n', '\n');
      for (final required in const [
        "createElement('canvas') as web.HTMLCanvasElement..className = 'hk-haze'",
        'ctx.drawImage(img, dx, dy, drawW, drawH)',
        '..scale(-1, 1)',
        'hk-paused',
      ]) {
        expect(src, contains(required));
      }
      for (final forbidden in const ['hk-tile', 'backgroundImage']) {
        expect(src, isNot(contains(forbidden)));
      }
    });

    test('web hero video draws onto canvas from an off-DOM video so it never steals LCP', () {
      final src = File('lib/ui/widgets/hero_video_web.dart').readAsStringSync().replaceAll('\r\n', '\n');
      for (final required in const [
        "HtmlElementView.fromTagName(tagName: 'canvas'",
        "createElement('video') as web.HTMLVideoElement",
        'if (old.alignment != widget.alignment) _drawFrame();',
      ]) {
        expect(src, contains(required));
      }
      for (final forbidden in const [
        "HtmlElementView.fromTagName(tagName: 'video'",
        'old.alignment != widget.alignment && _playing',
      ]) {
        expect(src, isNot(contains(forbidden)));
      }
    });
  });

  group('web/index.html first paint', () {
    final html = File('web/index.html').readAsStringSync();
    final bootPrefsJs = File('web/boot_prefs.js').readAsStringSync();
    final bootSplashJs = File('web/boot_splash.js').readAsStringSync();

    test('bundled fonts do not trigger duplicate preload or @font-face vs CanvasKit transfers', () {
      expect(html, contains('<script id="boot-prefs" src="boot_prefs.js"></script>'));
      expect(html, isNot(contains('boot_font.js')));
      for (final required in const ['assets/assets/fonts/Lalezar-Regular.ttf', "new FontFace('Lalezar'"]) {
        expect(bootPrefsJs, contains(required));
      }
      for (final forbidden in const ['@font-face', 'rel="preload" href="assets/assets/fonts/', 'IBMPlexSansArabic-Regular.ttf']) {
        expect(html, isNot(contains(forbidden)));
      }
    });

    test('liturgical splash screen: church seal, name, progress track, fades out', () {
      expect(html, contains('<h1 id="splash-title">كنيسة القديسين مكسيموس ودوماديوس والقوي الأنبا موسى الأسود</h1>'));
      // The seal is the app's own 27 KB seal (shared cache with ChurchSeal),
      // decorative next to the h1 (alt="").
      expect(RegExp(r'<img class="seal" src="assets/assets/branding/seal\.png" alt=""').hasMatch(html), isTrue);
      expect(html, isNot(contains('Icon-192.png')));
      // Screen readers still hear that the site is loading.
      expect(html, contains('role="status" aria-live="polite">جارٍ التحميل…</div>'));
      expect(html, contains('progress-track'));
      expect(html, contains('progress-bar'));
      expect(html, contains('class="sr-only"'));
      expect(html, contains('<script src="boot_splash.js" defer></script>'));
      expect(bootSplashJs, contains("s.classList.add('gone')"));
      expect(html, contains('overflow-y: auto;'));
      expect(html, contains('background: #FBF3E4;'));
      // Only composited properties animate (Lighthouse "non-composited
      // animations"; no per-frame paint while main.dart.js compiles).
      final keyframes = RegExp(r'@keyframes \w+ \{(?:[^{}]*\{[^{}]*\})*[^{}]*\}').allMatches(html).map((m) => m[0]!);
      expect(keyframes, isNotEmpty);
      for (final k in keyframes) {
        for (final prop in ['left:', 'top:', 'width:', 'filter:', 'box-shadow:']) {
          expect(k, isNot(contains(prop)), reason: k);
        }
      }
      for (final f in ['assets/art/hero_poster.webp', 'assets/art/hero_poster_tall.webp']) {
        expect(File(f).lengthSync(), lessThan(40 * 1024), reason: f);
      }
    });

    test('the loading screen waits for the first real content, with a cap (ADR-038)', () {
      // Hidden by the app's "app-content-ready" event, not by the first frame alone.
      expect(bootSplashJs, contains("window.addEventListener('app-content-ready', splashDone)"));
      final contentReadyIdx = bootSplashJs.indexOf("window.addEventListener('app-content-ready'");
      final contentReadySnippet = bootSplashJs.substring(contentReadyIdx, contentReadyIdx + 240);
      expect(contentReadySnippet, contains("performance.mark('app-content-ready')"));
      final firstFrame = bootSplashJs.substring(bootSplashJs.indexOf("addEventListener('flutter-first-frame'"));
      final handler = firstFrame.substring(0, firstFrame.indexOf('});'));
      expect(handler, contains('setTimeout(splashDone, 9000)'));
      expect(handler, contains('window.__appContentReady'));
      expect(handler, contains("performance.mark('flutter-first-frame')"));
      expect(handler, isNot(contains("classList.add('gone')")));
      // Painted above the Flutter view while it stays up.
      expect(RegExp(r'#splash \{[^}]*z-index: \d+').hasMatch(html), isTrue);
      // The 30 s failure path is still there.
      expect(bootSplashJs, contains('setTimeout(splashFailed, 30000)'));
    });

    test('the loading screen stops blocking taps once Flutter has painted its first frame', () {
      expect(RegExp(r'#splash\.gone, #splash\.passthrough \{ pointer-events: none; \}').hasMatch(html), isTrue);
      final firstFrame = bootSplashJs.substring(bootSplashJs.indexOf("addEventListener('flutter-first-frame'"));
      final handler = firstFrame.substring(0, firstFrame.indexOf('});'));
      expect(handler, contains("classList.add('passthrough')"));
    });

    test('Intl.v8BreakIterator is replaced by a code-unit scanner shim before Flutter loads', () {
      final shim = bootSplashJs.indexOf("Object.defineProperty(Intl, 'v8BreakIterator'");
      expect(shim, greaterThan(0));
      expect(bootSplashJs, contains('charCodeAt'));
      expect(bootSplashJs, isNot(contains('Intl.Segmenter')));
      expect(html.indexOf('boot_splash.js'), lessThan(html.indexOf('flutter_bootstrap.js')));
    });

    test('preconnections and pinned boot preloads exist without daily_verses.json or unused auth/app-check preloads', () {
      expect(html, contains('<link rel="preconnect" href="https://www.gstatic.com" crossorigin>'));
      expect(html, contains('<link rel="preconnect" href="https://firestore.googleapis.com" crossorigin>'));
      expect(html, contains('<link rel="modulepreload" href="https://www.gstatic.com/firebasejs/13.1.0/firebase-app.js" crossorigin>'));
      expect(html, contains('<link rel="modulepreload" href="https://www.gstatic.com/firebasejs/13.1.0/firebase-firestore-pipelines.js" crossorigin>'));
      expect(html, isNot(contains('firebase-app.js" crossorigin fetchpriority="low"')));
      expect(html, isNot(contains('firebase-firestore-pipelines.js" crossorigin fetchpriority="low"')));
      expect(html, isNot(contains('firebase-auth.js')));
      expect(html, isNot(contains('firebase-app-check.js')));
      expect(html, isNot(contains('daily_verses.json')));
    });

    test('flutter_bootstrap.js has defer + fetchpriority="high" after deferred boot_splash.js, and hidden poster img does not', () {
      expect(
        html,
        contains('<script src="boot_splash.js" defer></script>'),
      );
      expect(
        html,
        contains(RegExp(r'<script[^>]*src="flutter_bootstrap\.js"[^>]*\bdefer\b[^>]*fetchpriority="high"')),
      );
      expect(
        html,
        isNot(contains(RegExp(r'<script[^>]*src="flutter_bootstrap\.js"[^>]*\basync\b'))),
      );
      expect(
        html,
        isNot(contains(RegExp(r'<img[^>]*hero_poster\.webp[^>]*fetchpriority="high"'))),
      );
    });

    test('the in-app seal stays small', () {
      expect(File('assets/branding/seal.png').lengthSync(), lessThan(40 * 1024));
    });

    test('manifest.json background_color matches the default warm splash background', () {
      final manifest = jsonDecode(File('web/manifest.json').readAsStringSync()) as Map<String, dynamic>;
      expect(manifest['background_color'], '#FBF3E4');
    });
  });

  group('agentic browsing', () {
    test('llms.txt follows the Lighthouse rules (H1, links, not too short)', () {
      final txt = File('web/llms.txt').readAsStringSync();
      expect(RegExp(r'^\s*#\s+.+', multiLine: true).hasMatch(txt), isTrue);
      expect(RegExp(r'\[.+\]\(.+\)').hasMatch(txt), isTrue);
      expect(txt.length, greaterThan(50));
      // Every page it lists is in the sitemap.
      final sitemap = File('web/sitemap.xml').readAsStringSync();
      for (final m in RegExp(r'\((https://maximos-domadios-church\.web\.app/[^)]*)\)').allMatches(txt)) {
        if (m.group(1)!.endsWith('.xml')) continue;
        expect(sitemap, contains('<loc>${m.group(1)}</loc>'), reason: m.group(1));
      }
    });

    test('Hosting rewrites app routes only: /.well-known/*, maps and missing files are real 404s', () {
      final cfg = jsonDecode(File('firebase.json').readAsStringSync()) as Map<String, dynamic>;
      final app = (cfg['hosting'] as List).first as Map<String, dynamic>;
      final rewrites = (app['rewrites'] as List).cast<Map<String, dynamic>>();
      expect(rewrites, hasLength(2));
      for (final r in rewrites) {
        expect(r['destination'], '/index.html');
      }
      final res = [for (final r in rewrites) RegExp(r['regex'] as String)];
      bool rewritten(String path) => res.any((re) => re.hasMatch(path));
      for (final route in ['/', '/mass-schedule', '/section/youth-meeting', '/page/donations', '/church-education/AbC123xyz', '/admin', '/ask']) {
        expect(rewritten(route), isTrue, reason: route);
      }
      // Item / slug routes keep working when an id or slug contains a dot.
      for (final kind in DetailKind.values) {
        expect(rewritten('${kind.basePath}/item.v2'), isTrue, reason: kind.basePath);
      }
      for (final route in ['/section/a.b', '/page/st.mark']) {
        expect(rewritten(route), isTrue, reason: route);
      }
      for (final file in ['/.well-known/ard.json', '/main.dart.js.map', '/flutter.js.map', '/wp-login.php', '/assets/x.png']) {
        expect(rewritten(file), isFalse, reason: file);
      }
      final all = (app['headers'] as List).cast<Map<String, dynamic>>().firstWhere((h) => h['source'] == '**');
      final keys = {for (final h in (all['headers'] as List).cast<Map<String, dynamic>>()) h['key']: h['value']};
      expect(keys['Cross-Origin-Opener-Policy'], 'same-origin-allow-popups');
    });
  });
}
