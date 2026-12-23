import 'package:flutter/foundation.dart';
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'config/app_config.dart';
import 'core/document_lang.dart';
import 'core/document_title.dart';
import 'core/l10n.dart';
import 'core/theme.dart';
import 'data/error_reporting.dart';
import 'domain/cairo_time.dart';
import 'domain/item_detail.dart';
import 'domain/notify_plan.dart';
import 'domain/reminders.dart' show isoDate;
import 'state/providers.dart';
// Deferred on web (dart.library.js_interop) via router_pages_web.dart so
// main.dart.js keeps only HomePage; non-web uses router_pages_stub.dart.
import 'router_pages_stub.dart' if (dart.library.js_interop) 'router_pages_web.dart' as pages;
import 'ui/pages/home_page.dart';
import 'ui/widgets/app_shell.dart';
import 'ui/widgets/assistant_gate.dart';
import 'ui/widgets/common.dart';
import 'ui/widgets/feature_gate.dart';

/// Every public page is wrapped in a [FeatureGate]: a section switched off in
/// `settings/features` shows "not available" instead of its content.
NoTransitionPage<void> _page(GoRouterState s, Widget child) =>
    NoTransitionPage(key: s.pageKey, child: FeatureGate(key: ValueKey(s.uri.path), path: s.uri.path, child: child));

String _redirectWithQuery(String target, GoRouterState s) =>
    s.uri.hasQuery ? '$target?${s.uri.query}' : target;

bool _isReadingsTodayAlias(String raw) {
  final lower = raw.trim().toLowerCase();
  return lower == 'today' || lower == 'yyyy-mm-dd';
}

String _redirectReadingsToday(Ref ref, GoRouterState s) =>
    _redirectWithQuery('/readings/${isoDate(ref.read(liturgicalDayProvider).date)}', s);

String _redirectReadingDate(Ref ref, GoRouterState s) {
  final raw = (s.pathParameters['date'] ?? '').trim();
  final target = _isReadingsTodayAlias(raw)
      ? '/readings/${isoDate(ref.read(liturgicalDayProvider).date)}'
      : '/readings/$raw';
  return _redirectWithQuery(target, s);
}

String? _redirectReadingsAlias(Ref ref, GoRouterState s) {
  final raw = (s.pathParameters['date'] ?? '').trim();
  return _isReadingsTodayAlias(raw) ? _redirectReadingsToday(ref, s) : null;
}

/// Normalizes incoming Android App Link URIs (which may include scheme/host
/// or a trailing slash) into an in-app relative path + query string while
/// preserving query parameters (`lang`, `tab`, `highlight`, `q`, etc.).
/// Returns null when [uri] is already normalized.
Uri? normalizeAppLinkUri(Uri uri) {
  final rawPath = uri.path;
  final stripped = rawPath.isEmpty
      ? '/'
      : (rawPath.length > 1 && rawPath.endsWith('/') ? rawPath.substring(0, rawPath.length - 1) : rawPath);
  if (!uri.hasScheme && !uri.hasAuthority && stripped == rawPath) return null;
  return Uri(
    path: stripped,
    query: uri.hasQuery ? uri.query : null,
    fragment: uri.hasFragment ? uri.fragment : null,
  );
}

/// Rewrites `?lang=` to match the selected language (`lang=en` for English,
/// no parameter for Arabic, the default). Null when the URL already matches.
String? _syncLangQuery(Uri uri, bool english) {
  final hasEn = uri.queryParameters['lang'] == 'en';
  if (english == hasEn) return null;
  final qp = Map<String, String>.from(uri.queryParameters);
  if (english) {
    qp['lang'] = 'en';
  } else {
    qp.remove('lang');
  }
  return Uri(
    path: uri.path.isEmpty ? '/' : uri.path,
    queryParameters: qp.isEmpty ? null : qp,
    fragment: uri.hasFragment ? uri.fragment : null,
  ).toString();
}

String _withoutLangQuery(Uri uri) {
  final qp = Map<String, String>.from(uri.queryParameters)..remove('lang');
  return Uri(
    path: uri.path.isEmpty ? '/' : uri.path,
    queryParameters: qp.isEmpty ? null : qp,
    fragment: uri.hasFragment ? uri.fragment : null,
  ).toString();
}

/// What the router does about `?lang=` for one navigation.
class LangSync {
  /// Location to redirect to (null = keep the URL).
  final String? redirect;

  /// Language the URL asks for (null = keep the selected language).
  final bool? english;
  const LangSync({this.redirect, this.english});
}

/// Bidirectional `?lang=` sync (BUG-07):
/// - [englishEnabled] == false (P2-27b): public routes are locked to Arabic
///   and any `?lang=` query parameter is stripped back to the canonical URL.
/// - [userToggled] (EN/ع button): the URL follows the language.
/// - an explicit `lang=en` / `lang=ar` (deep link, shared or in-app link,
///   Back/Forward): the language follows the URL.
/// - no `lang` while English: from the browser history / platform
///   ([fromPlatform]) it means Arabic; from in-app navigation
///   (`context.go('/church-education')`) English is kept and `lang=en` added.
/// Arabic stays the canonical, parameter-free URL.
LangSync resolveLangSync(Uri uri,
    {required bool english, bool englishEnabled = true, bool userToggled = false, bool fromPlatform = false}) {
  if (!englishEnabled) {
    final redirect = uri.queryParameters.containsKey('lang') ? _withoutLangQuery(uri) : null;
    return LangSync(english: english ? false : null, redirect: redirect);
  }
  if (userToggled) return LangSync(redirect: _syncLangQuery(uri, english));
  final q = uri.queryParameters['lang'];
  if (q == 'en') return LangSync(english: english ? null : true);
  if (q == 'ar') {
    // Arabic is the default: drop the explicit parameter (canonical URL).
    return LangSync(english: english ? false : null, redirect: _withoutLangQuery(uri));
  }
  if (english && fromPlatform) return const LangSync(english: false);
  return LangSync(redirect: _syncLangQuery(uri, english));
}

/// Notes route changes reported by the platform (browser Back/Forward,
/// address bar, Android deep links) so the redirect can tell them apart from
/// in-app `context.go` navigation. Registered before go_router's own
/// observer, so it sees each report first; it never consumes it.
class _PlatformRouteObserver with WidgetsBindingObserver {
  bool _pending = false;

  bool consume() {
    final v = _pending;
    _pending = false;
    return v;
  }

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) {
    _pending = true;
    return Future<bool>.value(false);
  }
}

bool _detectIsWeb() {
  if (kIsWeb) return true;
  return !const bool.fromEnvironment('dart.vm.product') &&
      WidgetsBinding.instance.runtimeType.toString().contains('TestWidgetsFlutterBinding');
}

final isWebProvider = Provider<bool>((ref) => _detectIsWeb());

/// Clock sampled when resolving date-based route redirects (e.g. `/readings`).
/// Uses [CairoTime.now] at redirect execution time; override in tests.
final routeClockProvider = Provider<DateTime Function()>((_) => CairoTime.now);

/// Preloads deferred notification routes outside `FakeAsync` test zones.
@visibleForTesting
Future<void> preloadNotificationRoutesForTest() => pages.preloadNotificationRoutes();

final routerProvider = Provider<GoRouter>((ref) {
  final isWeb = ref.watch(isWebProvider);
  return buildAppRouter(ref, isWeb: isWeb);
});

final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');

String? _pendingNotificationRoute;

/// Consumes and clears any notification route queued before the navigator mounted.
String? consumePendingNotificationRoute() {
  final route = _pendingNotificationRoute;
  _pendingNotificationRoute = null;
  return route;
}

void navigateToNotification(String rawPayload) {
  final route = notificationRouteFromPayload(rawPayload);
  final ctx = rootNavigatorKey.currentContext;
  if (ctx != null) {
    ctx.go(route);
  } else {
    _pendingNotificationRoute = route;
  }
}

// `kIsWeb || !dart.vm.product` is a compile-time constant: in a release APK it is false, so the
// admin dashboard is tree-shaken out (PR B §3.1); tests (debug VM) can still pass isWeb: true.
const bool _adminCompiledIn = kIsWeb || !bool.fromEnvironment('dart.vm.product');

GoRoute _adminRoute() => GoRoute(
      path: AppConfig.adminPath,
      builder: (c, s) {
        setDocumentRouteMeta(path: s.uri.path, indexable: false, title: c.documentTitle(c.tr('admin')));
        // The dashboard keeps the Golden hour palette whatever occasion
        // theme the public site is in (its widgets use fixed light tokens).
        return Theme(
          data: buildTheme(Localizations.localeOf(c)),
          child: pages.adminPage(),
        );
      },
    );

class _RouteLocationTracker {
  String? _current;
  String? _prior;

  String? record(String location) {
    if (_current != location) {
      _prior = _current;
      _current = location;
    }
    return _prior;
  }
}

Widget _notFound(BuildContext context, GoRouterState state, {required bool web, String? priorLocation}) {
  setDocumentRouteMeta(path: state.uri.path, indexable: false, title: context.documentTitle(context.tr('notFound')));
  return AppShell(
    location: state.uri.path,
    fullLocation: state.uri.toString(),
    isWeb: web ? null : false,
    preserveBackHistory: priorLocation != null,
    priorLocation: priorLocation,
    child: const NotFoundPage(),
  );
}

GoRouter buildAppRouter(Ref ref, {bool? isWeb, String initialLocation = '/'}) {
  final web = isWeb ?? _detectIsWeb();
  final localeChanges = ValueNotifier<int>(0);
  ref.listen(localeProvider, (_, _) => localeChanges.value++);
  ref.listen<bool>(featuresProvider.select((f) => f.englishEnabled), (_, enabled) {
    if (!enabled) localeChanges.value++;
  });
  ref.onDispose(localeChanges.dispose);
  final platformNav = _PlatformRouteObserver();
  WidgetsBinding.instance.addObserver(platformNav);
  ref.onDispose(() => WidgetsBinding.instance.removeObserver(platformNav));
  Uri? lastSyncedUri;
  final locationTracker = _RouteLocationTracker();
  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: initialLocation,
    refreshListenable: localeChanges,
    redirect: (context, state) {
      final normalized = normalizeAppLinkUri(state.uri);
      final effectiveUri = normalized ?? state.uri;
      final notifier = ref.read(localeProvider.notifier);
      final english = ref.read(localeProvider).languageCode == 'en';
      final isAdminRoute = effectiveUri.path == AppConfig.adminPath;
      final englishEnabled = isAdminRoute || ref.read(featuresProvider).englishEnabled;
      final toggled = notifier.consumeUserChange();
      // The page an error report is tagged with (path only, ADR-034).
      ErrorReporting.route = effectiveUri.path;
      final r = resolveLangSync(
        effectiveUri,
        english: english,
        englishEnabled: englishEnabled,
        userToggled: toggled || effectiveUri == lastSyncedUri,
        fromPlatform: platformNav.consume(),
      );
      if (r.english != null) {
        final target = r.english! ? const Locale('en') : const Locale('ar');
        // Not during the router's build: change the language right after.
        scheduleMicrotask(() => notifier.syncFromUrl(target));
      }
      if (r.redirect != null) return r.redirect;
      lastSyncedUri = effectiveUri;
      return normalized?.toString();
    },
    routes: [
      ShellRoute(
        builder: (context, state, child) {
          final fullLocation = state.uri.toString();
          final priorLocation = locationTracker.record(fullLocation);
          return AppShell(
            location: state.uri.path,
            fullLocation: fullLocation,
            isWeb: web ? null : false,
            preserveBackHistory: priorLocation != null,
            priorLocation: priorLocation,
            child: child,
          );
        },
        routes: [
          GoRoute(path: '/', pageBuilder: (c, s) => _page(s, const HomePage())),
          GoRoute(
            path: '/about',
            pageBuilder: (c, s) => _page(s, pages.aboutPage(highlightId: s.uri.queryParameters['highlight'])),
          ),
          GoRoute(
            path: '/mass-schedule',
            pageBuilder: (c, s) => _page(
              s,
              pages.massSchedulePage(
                initialDay: s.uri.queryParameters['day'],
                initialSeason: s.uri.queryParameters['season'],
                highlightId: s.uri.queryParameters['highlight'],
              ),
            ),
          ),
          GoRoute(
            path: '/church-education',
            pageBuilder: (c, s) => _page(
              s,
              pages.educationPage(
                initialFilter: s.uri.queryParameters['filter'],
                highlightId: s.uri.queryParameters['highlight'],
              ),
            ),
          ),
          GoRoute(
            path: '/church-activities',
            pageBuilder: (c, s) => _page(
              s,
              pages.activitiesPage(
                initialCategory: s.uri.queryParameters['category'],
                highlightId: s.uri.queryParameters['highlight'],
              ),
            ),
          ),
          GoRoute(path: '/activities', redirect: (_, s) => _redirectWithQuery('/church-activities', s)),
          GoRoute(
            path: '/priests',
            redirect: (_, s) {
              final qp = Map<String, String>.from(s.uri.queryParameters);
              qp.putIfAbsent('highlight', () => 'priests');
              return Uri(path: '/about', queryParameters: qp).toString();
            },
          ),
          GoRoute(
            path: '/public-services',
            pageBuilder: (c, s) => _page(s, pages.publicServicesPage(highlightId: s.uri.queryParameters['highlight'])),
          ),
          GoRoute(
            path: '/contact',
            pageBuilder: (c, s) => _page(
              s,
              pages.contactPage(
                highlightId: s.uri.queryParameters['highlight'],
                initialCategory: s.uri.queryParameters['category'],
                initialSubtype: s.uri.queryParameters['subtype'],
              ),
            ),
          ),
          GoRoute(
            path: '/search',
            pageBuilder: (c, s) => _page(
              s,
              pages.searchPage(initialQuery: s.uri.queryParameters['q'] ?? ''),
            ),
          ),
          GoRoute(
            path: '/notifications',
            // Own web chunk (ADR-057 size budget): fetched only on a visit.
            pageBuilder: (c, s) => _page(s, pages.notificationsPage()),
          ),
          GoRoute(
            path: '/news',
            pageBuilder: (c, s) => _page(s, pages.newsPage()),
          ),
          GoRoute(path: '/notices', redirect: (_, s) => _redirectWithQuery('/notifications', s)),
          GoRoute(
            path: '/donations',
            pageBuilder: (c, s) => _page(
              s,
              pages.donationsPage(initialCategoryId: s.uri.queryParameters['cat']),
            ),
          ),
          GoRoute(path: '/page/donations', redirect: (_, s) => _redirectWithQuery('/donations', s)),
          // Admin-defined categories and custom pages (ADR-027). Not behind a
          // section switch: each has its own `visible` flag.
          GoRoute(
            path: '/section/:slug',
            pageBuilder: (c, s) => _page(
              s,
              pages.categoryPage(
                slug: s.pathParameters['slug'] ?? '',
                highlightId: s.uri.queryParameters['highlight'],
              ),
            ),
          ),
          GoRoute(
            path: '/page/:slug',
            pageBuilder: (c, s) => _page(
              s,
              pages.customPage(slug: s.pathParameters['slug'] ?? ''),
            ),
          ),
          GoRoute(
            path: '/notifications/battery',
            redirect: (_, s) => (!web && defaultTargetPlatform == TargetPlatform.android)
                ? null
                : _redirectWithQuery('/notifications', s),
            pageBuilder: (c, s) => _page(s, pages.notificationHealthPage()),
          ),
          GoRoute(path: '/reading', redirect: (_, s) => _redirectReadingsToday(ref, s)),
          GoRoute(path: '/reading/:date', redirect: (_, s) => _redirectReadingDate(ref, s)),
          GoRoute(path: '/readings', redirect: (_, s) => _redirectReadingsToday(ref, s)),
          GoRoute(
            path: '/readings/:date',
            redirect: (_, s) => _redirectReadingsAlias(ref, s),
            pageBuilder: (c, s) => _page(
              s,
              pages.readingsPage(
                dateIso: s.pathParameters['date'] ?? '',
                initialTab: s.uri.queryParameters['tab'],
              ),
            ),
          ),
          // Shareable item detail pages (ADR-020). FeatureGate gates each like
          // its section (prefix-aware `routeEnabled`: `/about/priests/<id>`
          // stays open while either priests section is on; the page itself
          // then checks the section matching the father's status).
          for (final kind in DetailKind.values)
            GoRoute(
              path: '${kind.basePath}/:id',
              pageBuilder: (c, s) => _page(
                s,
                pages.itemDetailPage(
                  kind: kind,
                  id: s.pathParameters['id'] ?? '',
                ),
              ),
            ),
          GoRoute(
            path: '/ask',
            pageBuilder: (c, s) => _page(
                s,
                // The chunk is fetched only when the assistant is actually on.
                AssistantGate(
                  builder: (_) => pages.assistantPage(),
                )),
          ),
        ],
      ),
      if (web && _adminCompiledIn) _adminRoute(),
    ],
    errorBuilder: (c, s) => _notFound(
      c,
      s,
      web: web,
      priorLocation: locationTracker.record(s.uri.toString()),
    ),
  );
}

