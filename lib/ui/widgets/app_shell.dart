import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/services.dart' show SystemNavigator, SystemUiOverlayStyle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/back_navigation.dart';
import '../../core/content_ready.dart';
import '../../core/install_env.dart';
import '../../core/l10n.dart';
import '../../core/motion_env.dart';
import '../../core/push_env.dart' show hasPendingWebPushSync, readWebPushStorageState;
import '../../core/theme.dart';
import '../../data/error_reporting.dart';
import '../../data/web_push_repository.dart' deferred as web_push;
import '../../domain/custom_content.dart';
import '../../domain/features.dart';
import '../../domain/item_detail.dart';
import '../../domain/reminders.dart';
import '../../router.dart' show consumePendingNotificationRoute, isWebProvider;
import '../../state/notify_bootstrap.dart';
import '../../state/providers.dart';
import 'a11y.dart';
import 'accessible_nav.dart';
import 'custom_section_widgets.dart' show categoryIcon;
import 'common.dart' show launchInstallEntry;
import 'coptic_cross.dart';
import 'deferred_action.dart';
import 'golden.dart';
import 'install_banner.dart' deferred as install_banner;
import 'landmarks.dart';
import 'offline_banner.dart';
import 'today_widgets.dart';
import 'update_banner.dart';

class NavItem {
  final String key;
  final String path;
  final IconData icon;

  /// Admin-defined entries (categories / custom pages, ADR-027) carry their
  /// own labels; built-in ones use the l10n [key].
  final String? labelAr, labelEn;
  const NavItem(this.key, this.path, this.icon, {this.labelAr, this.labelEn});

  String label(BuildContext context) => labelAr == null ? context.tr(key) : context.pick(labelAr!, labelEn ?? '');
}

/// Whether [location] is a custom section or custom page route.
bool isCustomContentRoute(String location) =>
    location.startsWith('/section/') || location.startsWith('/page/');

/// Whether [AppShell] should subscribe to custom navigation collections.
/// Mobile/narrow layouts defer subscriptions until the drawer opens or a
/// custom route is active.
bool shouldSubscribeCustomNav({
  required bool wide,
  required bool drawerOpen,
  required String location,
}) =>
    wide || drawerOpen || isCustomContentRoute(location);

List<NavItem> _customNavCategories(WidgetRef ref) {
  final f = ref.watch(featuresProvider);
  if (!f.enabled(Sections.customSections)) return const [];
  final customNow = ref.watch(customScheduleNowProvider);
  final rawCats = ref.watch(categoriesProvider).value ?? const <CustomCategory>[];
  final entries = ref.watch(entriesProvider).value ?? const <CategoryEntry>[];
  final pages = f.enabled(Sections.customPages)
      ? (ref.watch(customPagesProvider).value ?? const <CustomPage>[])
      : const <CustomPage>[];
  final cats = publicNonEmptyCategories(rawCats, entries, pages, now: customNow);
  return [
    for (final c in cats)
      if (c.showInNav) NavItem('cat-${c.slug}', c.path, categoryIcon(c.icon), labelAr: c.nameAr, labelEn: c.nameEn),
  ];
}

List<NavItem> _customNavPages(WidgetRef ref) {
  final f = ref.watch(featuresProvider);
  if (!f.enabled(Sections.customPages)) return const [];
  final customNow = ref.watch(customPagesScheduleNowProvider);
  final pages = ref.watch(customPagesProvider).value ?? const <CustomPage>[];
  return [
    for (final p in pages)
      if (p.inNav && isWithinSchedule(p.startsAt, p.endsAt, customNow))
        NavItem('page-${p.slug}', p.path, Icons.article_rounded, labelAr: p.titleAr, labelEn: p.titleEn),
  ];
}

bool _isCustomNavLoading(WidgetRef ref) {
  final f = ref.watch(featuresProvider);
  final sectionsLoading = f.enabled(Sections.customSections) &&
      (ref.watch(categoriesProvider).isLoading || ref.watch(entriesProvider).isLoading);
  final pagesLoading = f.enabled(Sections.customPages) && ref.watch(customPagesProvider).isLoading;
  return sectionsLoading || pagesLoading;
}

/// Menu entries of admin-defined categories ("Church services" group) and
/// of custom pages switched into the menu ("The church" group).
({List<NavItem> categories, List<NavItem> pages}) customNavItems(WidgetRef ref, {bool enabled = true}) {
  if (!enabled) return (categories: const [], pages: const []);
  return (
    categories: _customNavCategories(ref),
    pages: _customNavPages(ref),
  );
}

const navItems = [
  NavItem('home', '/', Icons.home_rounded),
  NavItem('massSchedule', '/mass-schedule', Icons.access_time_filled_rounded),
  NavItem('readings', '/readings', Icons.menu_book_rounded),
  NavItem('news', '/news', Icons.campaign_rounded),
  NavItem('education', '/church-education', Icons.school_rounded),
  NavItem('activities', '/church-activities', Icons.groups_rounded),
  NavItem('publicServices', '/public-services', Icons.volunteer_activism_rounded),
  NavItem('donations', '/donations', Icons.card_giftcard_rounded),
  NavItem('about', '/about', Icons.church_rounded),
  NavItem('contact', '/contact', Icons.call_rounded),
];
const askNavItem = NavItem('ask', '/ask', Icons.auto_awesome_rounded);

bool _isNavSelected(String location, String path) =>
    location == path || (path != '/' && location.startsWith('$path/'));

/// Test hook: pretend to run on the web in [goBackTo].
@visibleForTesting
bool? debugBackIsWeb;

/// The page the visitor was on before the current one (this session only).
String? _previousInAppLocation;

/// Bounded in-memory Back history stack for Android (`!kIsWeb`, ADR-191).
final InAppBackHistory _androidBackHistory = InAppBackHistory();

bool _isSearchLocation(String? loc) => loc != null && (Uri.tryParse(loc)?.path ?? loc) == '/search';

bool _isFilteredParentMatch(String? prev, String defaultParent) {
  if (prev == null) return false;
  if (defaultParent == '/') return false;
  final prevUri = Uri.tryParse(prev);
  if (prevUri == null) return false;
  if (!prevUri.hasQuery) return false;
  return Uri.tryParse(defaultParent)?.path == prevUri.path;
}

/// Returns the originating `/search?q=...` location or filtered parent
/// directory URL when the visitor navigated here from it; otherwise [defaultParent].
String resolveBackTarget(String defaultParent, {String? currentPath}) {
  if (currentPath == '/' || currentPath == '/search') return defaultParent;
  if (_isSearchLocation(_previousInAppLocation) || _isFilteredParentMatch(_previousInAppLocation, defaultParent)) {
    return _previousInAppLocation!;
  }
  return defaultParent;
}

/// The in-app Back arrows. Every in-app link is a `context.go`, so a plain
/// `go(parent)` on the web would push a new history entry and browser Back
/// would return to the page just left. When the visitor came from [parent]
/// the browser entry is popped; otherwise the current entry is replaced.
void goBackTo(BuildContext context, String parent, {bool? isWeb}) {
  switch (decideBackAction(isWeb: isWeb ?? debugBackIsWeb ?? kIsWeb, previous: _previousInAppLocation, target: parent)) {
    case BackAction.historyBack:
      browserHistoryBack();
    case BackAction.replace:
      context.replace(parent);
    case BackAction.go:
      context.go(parent);
  }
}

/// Whether the shell shows the full desktop link bar (no phone Back arrow).
/// Compared in unscaled-text units so large system text gets the compact bar.
bool shellIsWide(BuildContext context) {
  final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
  return MediaQuery.sizeOf(context).width / textScale.clamp(1.0, 3.0) >= 1024;
}

/// Whether `/page/<slug>` in [location] needs `categoriesProvider` to resolve
/// a custom-section parent route (ADR-202).
bool _pageNeedsCustomCategories(String location, Iterable<CustomPage> pages, FeatureSettings features) {
  if (!features.enabled(Sections.customSections) || !features.enabled(Sections.customPages)) return false;
  final path = Uri.tryParse(location)?.path ?? location;
  final norm = path.endsWith('/') && path.length > 1 ? path.substring(0, path.length - 1) : path;
  if (!norm.startsWith('/page/')) return false;
  final slug = norm.substring('/page/'.length);
  if (slug.isEmpty || slug.contains('/')) return false;
  for (final p in pages) {
    if (p.slug != slug) continue;
    return p.effectivePlacement == PagePlacements.section &&
        p.categoryId.isNotEmpty &&
        BuiltInSections.pathFor(p.categoryId) == null;
  }
  return false;
}

/// Where the phone Back arrow goes from [location]: an item detail page
/// (`/church-education/<id>`, `/about/priests/<id>`…) returns to the page listing it
/// (milestones: About, or Home when the admin lists them on Home only,
/// ADR-052); a custom page (`/page/<slug>`) placed inside a section returns to
/// that section; every other route goes Home.
String parentRouteOf(
  String location, [
  FeatureSettings features = FeatureSettings.defaults,
  Iterable<CustomPage> pages = const [],
  Iterable<CustomCategory> categories = const [],
  DateTime? now,
]) {
  final path = Uri.tryParse(location)?.path ?? location;
  final norm = path.endsWith('/') && path.length > 1 ? path.substring(0, path.length - 1) : path;
  if (norm == '/notifications/battery') return '/notifications';
  if (norm.startsWith('/page/')) {
    final slug = norm.substring('/page/'.length);
    if (slug.isNotEmpty && !slug.contains('/') && features.enabled(Sections.customPages)) {
      for (final p in publicPages(pages, now: now)) {
        if (p.slug == slug && p.effectivePlacement == PagePlacements.section && p.categoryId.isNotEmpty) {
          final builtInPath = BuiltInSections.pathFor(p.categoryId);
          if (builtInPath != null) {
            return features.routeEnabled(builtInPath) ? builtInPath : '/';
          }
          if (features.enabled(Sections.customSections)) {
            for (final c in publicCategories(categories)) {
              if (c.id == p.categoryId) return c.path;
            }
          }
          break;
        }
      }
    }
    return '/';
  }
  return parseDetailPath(location)?.$1.parentPathIn(features) ?? '/';
}

/// l10n key naming the page [parentRoute] (for "Back to …").
String _parentLabelKey(String parentRoute) {
  final path = Uri.tryParse(parentRoute)?.path ?? parentRoute;
  if (path == '/readings' || path.startsWith('/readings/')) return 'readings';
  return switch (path) {
    '/mass-schedule' => 'massSchedule',
    '/church-education' => 'education',
    '/church-activities' => 'activities',
    '/public-services' => 'publicServices',
    '/donations' => 'donations',
    '/about' => 'about',
    '/contact' => 'contact',
    '/notifications' => 'notifications',
    '/search' => 'search',
    '/ask' => 'ask',
    _ => 'home',
  };
}

/// "Back to …" for a detail page's parent ("Back to home" for Home).
String backToLabel(
  BuildContext context,
  String parentRoute, [
  Iterable<CustomCategory> categories = const [],
]) {
  final path = Uri.tryParse(parentRoute)?.path ?? parentRoute;
  if (path == '/') return context.tr('backHome');
  if (path.startsWith('/section/')) {
    final slug = path.substring('/section/'.length);
    for (final c in publicCategories(categories)) {
      if (c.slug == slug) {
        return context.tr('backTo', {'s': context.pick(c.nameAr, c.nameEn)});
      }
    }
    return context.tr('backHome');
  }
  return context.tr('backTo', {'s': context.tr(_parentLabelKey(path))});
}

/// Status-bar icon style over a band of colour [band]: light icons on a dark
/// band (the top utility bar's title band on every theme), dark on a light one.
SystemUiOverlayStyle statusBarStyleOn(Color band) =>
    ThemeData.estimateBrightnessForColor(band) == Brightness.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark;

/// Paths grouped under «خدمات الكنيسة / Church services» (desktop menu and
/// drawer group); the rest sit under «الكنيسة / The church».
const serviceNavPaths = ['/mass-schedule', '/church-education', '/church-activities', '/public-services', '/donations'];

/// Test seam overriding `kIsWeb` for [AppShell]'s deferred install-banner host.
@visibleForTesting
bool? debugInstallBannerIsWeb;

/// Common chrome for all public pages ("Golden hour"): a translucent cream
/// app bar with the church name, the maroon seal tab hanging from its start
/// corner (as on the posters), the grouped menu (Home · About · Church
/// services ▾ · Ask · Contact) and one primary "Mass times" pill on wide
/// screens, the grouped end drawer on phones, and the fixed warm backdrop.
class AppShell extends ConsumerStatefulWidget {
  final Widget child;
  final String location;
  final String? fullLocation;
  final bool? isWeb;
  final bool preserveBackHistory;
  final String? priorLocation;
  const AppShell({
    super.key,
    required this.child,
    required this.location,
    this.fullLocation,
    this.isWeb,
    this.preserveBackHistory = false,
    this.priorLocation,
  });

  /// Preloads the deferred web-push library outside `FakeAsync` test zones.
  @visibleForTesting
  static Future<void> preloadWebPushForTest() => web_push.loadLibrary();

  /// Preloads the deferred install-banner library outside `FakeAsync` test zones.
  @visibleForTesting
  static Future<void> preloadInstallBannerForTest() => install_banner.loadLibrary();

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> with SingleTickerProviderStateMixin {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final FocusScopeNode _shellFocusScope = FocusScopeNode(debugLabel: 'appShellScope');
  final FocusNode _shellStartFocusNode = FocusNode(debugLabel: 'appShellStart', skipTraversal: true);
  final FocusNode _mainFocusNode = FocusNode(debugLabel: 'mainContent');
  late final AnimationController _sealHideCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 250),
  );
  late final CurvedAnimation _sealHideCurve = CurvedAnimation(
    parent: _sealHideCtrl,
    curve: Curves.easeInOut,
  );
  late final Animation<Offset> _sealSlideAnim = Tween<Offset>(
    begin: Offset.zero,
    end: const Offset(0, -1.2),
  ).animate(_sealHideCurve);
  late final Animation<double> _sealFadeAnim = Tween<double>(
    begin: 1.0,
    end: 0.0,
  ).animate(_sealHideCurve);
  bool? _lastFocusMode;
  bool _drawerOpen = false;
  final ValueNotifier<bool> _scrolled = ValueNotifier<bool>(false);
  DateTime? _lastBackPressTime;
  StreamSubscription<String>? _deepLinksSub;
  ProviderSubscription<List<Reminder>>? _remindersSub;
  ProviderSubscription<Locale>? _localeSub;
  ProviderSubscription<PushPrefs>? _pushPrefsSub;
  ProviderSubscription<ContactQueueState>? _contactQueueSub;
  void Function()? _unlistenInstall;
  dynamic _webPushRepo;
  final DeferredActionHandle _deferredHandle = DeferredActionHandle();
  final ContentReadyWaiter _contactQueueWaiter = ContentReadyWaiter();
  final ContentReadyWaiter _webPushWaiter = ContentReadyWaiter();

  String get location => widget.location;

  bool get _useAndroidHistory => !kIsWeb && !(widget.isWeb ?? debugBackIsWeb ?? ref.read(isWebProvider));

  String _resolveShellBackTarget(String defaultParent) {
    if (_useAndroidHistory && _androidBackHistory.isNotEmpty) {
      return _androidBackHistory.peek!;
    }
    return resolveBackTarget(defaultParent, currentPath: location);
  }

  void _navigateAndroidBack(BuildContext context, String defaultParent) {
    final popped = _androidBackHistory.pop();
    final target = popped ?? resolveBackTarget(defaultParent, currentPath: location);
    if (popped == null) _androidBackHistory.markBackNavigation();
    context.go(target);
  }

  void _syncBackHistoryOnInit() {
    if (!widget.preserveBackHistory) {
      _previousInAppLocation = null;
      if (!kIsWeb) _androidBackHistory.clear();
      return;
    }
    final prior = widget.priorLocation;
    final current = widget.fullLocation ?? widget.location;
    if (prior == null || prior == current) return;
    if (_useAndroidHistory) _androidBackHistory.recordTransition(from: prior, to: current);
    final priorPath = Uri.tryParse(prior)?.path ?? prior;
    final currentPath = Uri.tryParse(current)?.path ?? current;
    if (priorPath != currentPath) _previousInAppLocation = prior;
  }

  @override
  void initState() {
    super.initState();
    _syncBackHistoryOnInit();
    _unlistenInstall = ref.read(installEnvProvider).listenInstallChanges(() {
      if (mounted) setState(() {});
    });
    // Defer best-effort verification of any previous offline contact marker until
    // real content is painted and the browser is idle so public routes do not
    // instantiate ContactQueueNotifier on frame 1 before app-content-ready.
    _contactQueueWaiter.waitOnce(
      () => ContentReady.whenIdlePriority(IdlePriority.background),
      isMounted: () => mounted,
      onReady: () {
        _contactQueueSub ??= ref.listenManual<ContactQueueState>(
          contactQueueProvider,
          _onContactQueueChanged,
          fireImmediately: true,
        );
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final pf = FocusManager.instance.primaryFocus;
      if (pf == null || pf is FocusScopeNode) {
        _shellStartFocusNode.requestFocus();
      }
      final pending = consumePendingNotificationRoute();
      if (pending != null && context.mounted) {
        context.go(pending);
      }
      if (!kIsWeb && !MotionEnv.isTest) {
        scheduleNotifyReplan(ref, const Duration(seconds: 2));
      }
    });
    if (widget.isWeb ?? kIsWeb) {
      // Defer web push subscriptions and token refresh until real content is
      // painted and the browser is idle so boot does not contend with LCP (ADR-201).
      _webPushWaiter.waitOnce(
        () => ContentReady.whenIdlePriority(IdlePriority.background),
        isMounted: () => mounted,
        onReady: _initWebPush,
      );
    }
  }

  void _onContactQueueChanged(ContactQueueState? prev, ContactQueueState next) {
    if (!mounted || location == '/contact') return;
    if (prev?.phase != ContactQueuePhase.pending) return;
    if (next.phase == ContactQueuePhase.sent) {
      final msgKey = next.summary?.anonymous == true ? 'sentAnonymous' : 'sent';
      _showContactQueueSnackBar(
        SnackBar(
          key: const Key('contactSentSnackBar'),
          content: Text(context.tr(msgKey)),
        ),
      );
    } else if (next.phase == ContactQueuePhase.failed) {
      _showContactQueueSnackBar(
        SnackBar(
          key: const Key('contactFailedSnackBar'),
          content: Text(context.tr('contactQueuedFailed')),
          action: SnackBarAction(
            label: context.tr('retry'),
            onPressed: () {
              if (mounted) context.go('/contact');
            },
          ),
        ),
      );
    }
  }

  void _showContactQueueSnackBar(SnackBar snackBar) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(snackBar);
  }

  Future<void> _syncWebPushState({PushPrefs? prefs, List<Reminder>? reminders}) async {
    final pushEnv = ref.read(pushEnvProvider);
    final hasToken = _webPushRepo?.syncedToken != null || readWebPushStorageState(pushEnv)?.syncedToken != null;
    if (!hasToken) return;
    final loaded = await loadDeferredLibraryWithStaleReload(
      loadLibrary: web_push.loadLibrary,
      section: 'notifications',
      source: 'web_push_sync',
      handle: _deferredHandle,
    );
    if (!loaded || !mounted) return;
    try {
      final bridge = ref.read(web_push.webPushBridgeProvider);
      final repo = web_push.WebPushRepository.sharedFor(pushEnv, bridge: bridge);
      _webPushRepo = repo;
      if (repo.syncedToken == null) return;
      await repo.syncPreferences(
        prefs: prefs ?? ref.read(pushPrefsProvider),
        reminders: reminders ?? ref.read(userRemindersProvider),
      );
    } catch (e, st) {
      ErrorReporting.capture(e, st, section: 'notifications', source: 'web_push_sync');
    }
  }

  Future<void> _syncWebPushQuietHours(PushPrefs prefs) async {
    final loaded = await loadDeferredLibraryWithStaleReload(
      loadLibrary: web_push.loadLibrary,
      section: 'notifications',
      source: 'web_push_quiet_hours',
      handle: _deferredHandle,
    );
    if (!loaded || !mounted) return;
    try {
      await ref.read(web_push.webPushBridgeProvider).syncQuietHours(prefs);
    } catch (e, st) {
      ErrorReporting.capture(e, st, section: 'notifications', source: 'web_push_quiet_hours');
    }
  }

  void _initWebPush() {
    final pushEnv = ref.read(pushEnvProvider);
    _deepLinksSub = pushEnv.deepLinks.listen((link) {
      if (mounted && link.isNotEmpty) {
        context.go(safeNotificationLink(link));
      }
    });

    _remindersSub = ref.listenManual<List<Reminder>>(userRemindersProvider, (prev, next) {
      _syncWebPushState(reminders: next);
    });

    _localeSub = ref.listenManual<Locale>(localeProvider, (prev, next) {
      final prefs = ref.read(pushPrefsProvider);
      if (prefs.lang != next.languageCode) {
        ref.read(pushPrefsProvider.notifier).setLang(next.languageCode);
      }
      _syncWebPushState(prefs: prefs.copyWith(lang: next.languageCode));
    });

    _pushPrefsSub = ref.listenManual<PushPrefs>(pushPrefsProvider, (prev, next) {
      if (prev == null ||
          prev.quietHoursEnabled != next.quietHoursEnabled ||
          prev.quiet.from != next.quiet.from ||
          prev.quiet.to != next.quiet.to ||
          prev.remindersRespectQuietHours != next.remindersRespectQuietHours) {
        unawaited(_syncWebPushQuietHours(next));
      }
      _syncWebPushState(prefs: next);
    });

    unawaited(_refreshWebPushOnBoot());
  }

  Future<void> _refreshWebPushOnBoot() async {
    try {
      if (!mounted) return;
      final pushEnv = ref.read(pushEnvProvider);
      final prefs = ref.read(pushPrefsProvider);
      final hasPending = hasPendingWebPushSync(pushEnv);
      if (prefs.types.isEmpty && !hasPending) return;
      final loaded = await loadDeferredLibraryWithStaleReload(
        loadLibrary: web_push.loadLibrary,
        section: 'deferred_chunk',
        source: 'web_push_repository',
        handle: _deferredHandle,
      );
      if (!loaded || !mounted) return;
      try {
        final bridge = ref.read(web_push.webPushBridgeProvider);
        final repo = web_push.WebPushRepository.sharedFor(pushEnv, bridge: bridge);
        _webPushRepo = repo;
        if (repo.syncedToken == null) return;
        final freshPrefs = ref.read(pushPrefsProvider);
        unawaited(bridge.syncQuietHours(freshPrefs));
        if (hasPending && (pushEnv.permission == 'granted' || freshPrefs.types.isEmpty)) {
          await repo.resumePendingSync(
            prefs: freshPrefs,
            reminders: ref.read(userRemindersProvider),
          );
        }
        if (!mounted) return;
        final pushSettings = ref.read(pushSettingsProvider);
        if (pushSettings.webReady) {
          await repo.maybeRefreshTokenOnPushSurface(
            vapidKey: pushSettings.vapidKey,
            prefs: freshPrefs,
            reminders: ref.read(userRemindersProvider),
          );
        }
      } catch (e, st) {
        ErrorReporting.capture(e, st, section: 'notifications', source: 'web_push_refresh');
      }
    } catch (e, st) {
      ErrorReporting.capture(e, st, section: 'notifications', source: 'app_shell_post_frame');
    }
  }

  @override
  void dispose() {
    _sealHideCurve.dispose();
    _sealHideCtrl.dispose();
    _shellStartFocusNode.dispose();
    _shellFocusScope.dispose();
    _mainFocusNode.dispose();
    _deferredHandle.dispose();
    _unlistenInstall?.call();
    _deepLinksSub?.cancel();
    _remindersSub?.close();
    _localeSub?.close();
    _pushPrefsSub?.close();
    _contactQueueSub?.close();
    _contactQueueSub = null;
    _webPushRepo?.dispose();
    _scrolled.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldFull = oldWidget.fullLocation ?? oldWidget.location;
    final newFull = widget.fullLocation ?? widget.location;
    if (oldFull != newFull) {
      if (_useAndroidHistory) {
        _androidBackHistory.recordTransition(from: oldFull, to: newFull);
      }
      final oldPath = Uri.tryParse(oldFull)?.path ?? oldFull;
      final newPath = Uri.tryParse(newFull)?.path ?? newFull;
      if (oldPath != newPath) {
        _previousInAppLocation = oldFull;
      }
    }
    if (oldWidget.location != widget.location) {
      final resetScroll = _scrolled.value;
      final clearFocus = !widget.location.startsWith('/readings');
      final fromPush = newFull.contains('from_push=1');
      if (resetScroll || clearFocus || fromPush) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (resetScroll && _scrolled.value) _scrolled.value = false;
          if (clearFocus) ref.read(readerFocusModeProvider.notifier).setFocus(false);
          if (fromPush) {
            ref.invalidate(nowProvider);
            ref.invalidate(todaySettingsProvider);
          }
        });
      }
    }
  }

  void _goHome() => context.go('/');

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) return false;
    final next = notification.metrics.pixels > 24.0;
    if (next != _scrolled.value && mounted) {
      _scrolled.value = next;
    }
    return false;
  }

  void _syncSealHideAnimation(bool focusMode, bool reducedMotion) {
    final target = focusMode ? 1.0 : 0.0;
    if (_lastFocusMode == null || reducedMotion) {
      _lastFocusMode = focusMode;
      _sealHideCtrl.value = target;
      return;
    }
    if (_lastFocusMode == focusMode) return;
    _lastFocusMode = focusMode;
    if (focusMode) {
      _sealHideCtrl.forward();
    } else {
      _sealHideCtrl.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isReadingRoute = location.startsWith('/readings');
    final focusMode = isReadingRoute && ref.watch(readerFocusModeProvider);
    _syncSealHideAnimation(focusMode, reducedMotionOf(context));
    // Large system text makes the full link bar overflow: compare the width
    // in "unscaled text" units so big text switches to the compact bar.
    final size = MediaQuery.sizeOf(context);
    final width = size.width;
    final height = size.height;
    final wide = shellIsWide(context);
    final isLandscapeShort = height < kLandscapeShortHeight;
    final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
    // Subpages on phones get a 1-tap Back-to-Home arrow: every in-app link is
    // a sibling route (context.go), so there is nothing to pop, and installed
    // PWAs have no browser back button.
    final showBack = !wide && location != '/';
    final features = ref.watch(featuresProvider);
    final onCustomPage = location.startsWith('/page/');
    final customPages = onCustomPage && features.enabled(Sections.customPages)
        ? (ref.watch(customPagesProvider).value ?? const <CustomPage>[])
        : const <CustomPage>[];
    final customNow = onCustomPage && features.enabled(Sections.customPages)
        ? ref.watch(customPagesScheduleNowProvider)
        : null;
    final needsPageCats = onCustomPage && _pageNeedsCustomCategories(location, customPages, features);
    final customCats = needsPageCats
        ? (ref.watch(categoriesProvider).value ?? const <CustomCategory>[])
        : const <CustomCategory>[];
    // Item detail pages and section-placed custom pages go back to the section that lists them, not Home.
    // On Android (!kIsWeb), step through the bounded in-app history stack before falling back to static parent.
    // When arriving from `/search?q=...`, preserve the visitor's active search.
    final defaultParent = parentRouteOf(location, features, customPages, customCats, customNow);
    final parent = isReadingRoute ? '/' : _resolveShellBackTarget(defaultParent);
    final backCats = !needsPageCats && parent.startsWith('/section/') && features.enabled(Sections.customSections)
        ? (ref.watch(categoriesProvider).value ?? const <CustomCategory>[])
        : customCats;
    final toParent = !isReadingRoute && (parent != '/' || parseDetailPath(location) != null);
    // Phone widths (< 600 px) or very large text: omit the unlabeled circular
    // Mass shortcut so 320px and 400px share one consistent header (it lives
    // in the drawer and as the primary Home CTA).
    final collapseHighlights = !wide && (width < 600 || textScale >= 1.5);
    final showAsk = ref.watch(assistantVisibleProvider);
    // Until settings/features arrives the defaults are "everything on": wait
    // before showing highlight buttons for sections an admin may have off.
    final ready = ref.watch(featuresReadyProvider);
    final showMass = ready && !collapseHighlights && features.routeEnabled('/mass-schedule');
    // Top utility bar (ADR-044: Coptic date + live badge). The shell rebuilds
    // only when the bar appears / disappears, not on every 30 s clock tick.
    final todaySettings = ref.watch(todaySettingsProvider);
    // The badge hides by default while the live banner shows (ADR-044).
    final liveBadge =
        ref.watch(nowProvider.select((n) => todaySettings.liveBadgeOn(n.value ?? DateTime.now(), location)));
    final showTopBar = ready && !isLandscapeShort && (TopUtilityBar.shownOn(todaySettings.copticStrip, location) || liveBadge);
    final topBarH = showTopBar ? TopUtilityBar.heightFor(context) : 0.0;
    // Mass times highlight button.
    // reachable from the drawer / Services menu and Home when their section is on.
    final settings = ref.watch(settingsProvider).value;
    // Full church name (admin-editable in settings); bundled l10n name until settings load.
    final fullName = settings == null ? context.tr('appName') : context.pick(settings.nameAr, settings.nameEn);
    final primary = context.pal.primary;
    // The hanging seal tab (start corner, after the Back arrow on phones).
    final ultraNarrow = !wide && width < 360;
    // On mobile viewports (< 600 px), omit the language toggle from the AppBar
    // to reclaim horizontal space for the church title. The language toggle
    // is already available in the navigation drawer. On desktop (width >= 600),
    // keep it visible in the AppBar actions when the English site is enabled.
    final showBarLang = ready && width >= 600 && features.englishEnabled;
    final mainBarH = (wide ? 76.0 : 64.0) * textScale.clamp(1.0, 1.45);
    // Keep the maroon church seal strictly inside the navbar height (no
    // downward overhang covering the hero or scrolled cards — P0.3).
    final tabW = wide ? 68.0 : (ultraNarrow ? 54.0 : 58.0);
    final tabH = wide ? (mainBarH - 4.0) : (ultraNarrow ? 54.0 : (mainBarH - 4.0));
    final tabStart = (showBack ? 48.0 : 0.0) + (wide ? 16.0 : 6.0);
    final titleSpacingVal = wide ? 16.0 : (showBack ? 0.0 : 6.0);
    final leadingEnd = showBack ? 48.0 : 0.0;
    final tabSpace = (tabStart + tabW + (wide ? 12.0 : 6.0)) - (leadingEnd + titleSpacingVal);

    // Dynamic nav max width so that AppBar.title maintains a clean single-line
    // subtitle while all desktop nav items fit at 1366px without overflow
    // scroll chevrons or redundant hamburger menus (P0.3).
    final compactDesktopNav = wide && width < 1260;
    final showNotifications = features.routeEnabled('/notifications');
    final hasMoreMenu = compactDesktopNav && (showAsk || showNotifications);
    final otherActionsWidth = 52.0 /* search */ +
        (showBarLang ? 52.0 : 0.0) + (showMass ? (context.isAr ? 186.0 : 164.0) : 0.0) + 20.0;
    final minTitleSlot = tabSpace +
        (context.isAr || compactDesktopNav
            ? 200.0
            : (width >= 1300 ? 100.0 : 185.0));
    final maxNavWidth = wide
        ? (width - titleSpacingVal - minTitleSlot - otherActionsWidth).clamp(200.0, width * 0.68)
        : 0.0;

    final mainAppBar = AppBar(
      primary: !showTopBar,
      toolbarHeight: mainBarH,
      titleSpacing: titleSpacingVal,
      leadingWidth: showBack ? 48 : null,
      shape: Border(bottom: BorderSide(color: context.pal.ornament.withValues(alpha: 0.35))),
      leading: showBack
          ? IconButton(
              key: Key(toParent ? 'backParent' : 'backHome'),
              tooltip: toParent ? backToLabel(context, parent, backCats) : context.tr('backHome'),
              // Mirrored automatically in RTL (matchTextDirection).
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () {
                if (isReadingRoute) {
                  if (_useAndroidHistory) {
                    context.go('/');
                  } else {
                    goBackTo(context, '/', isWeb: widget.isWeb);
                  }
                } else if (_useAndroidHistory) {
                  _navigateAndroidBack(context, defaultParent);
                } else {
                  goBackTo(context, parent, isWeb: widget.isWeb);
                }
              },
            )
          : null,
      title: InkWell(
        key: const Key('appBarHomeLink'),
        onTap: () => context.go('/'),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            widthFactor: 1,
            child: LayoutBuilder(builder: (context, c) {
              // The seal hangs in the tab at the start corner: the title keeps
              // its room. Wide bars with many entries (or very large text)
              // leave little width: the name then disappears, never overflows.
              if (c.maxWidth < tabSpace + 36) return SizedBox(width: c.maxWidth.clamp(0, tabSpace));
              return Row(mainAxisSize: MainAxisSize.min, children: [
                SizedBox(width: tabSpace),
                // The full name is long: on wide screens show it under the short
                // name; on phones show only the short name (max two lines).
                Flexible(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(context.tr('appShort'),
                        key: const Key('appBarShortTitle'),
                        maxLines: wide ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: displayStyle(context,
                            size: wide ? (width < 1150 ? 18 : 21) : (ultraNarrow ? 15 : 17),
                            color: primary,
                            height: ultraNarrow ? 1.15 : 1.2)),
                    if (wide)
                      Text(fullName,
                          key: const Key('appBarSubtitle'),
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.2,
                            color: context.pal.dark ? context.pal.ink.withValues(alpha: 0.82) : context.pal.muted,
                            fontWeight: FontWeight.w500,
                          )),
                  ]),
                ),
              ]);
            }),
          ),
        ),
      ),
      actions: [
        if (wide) ...[
          // Capped dynamically so AppBar.title maintains sufficient width:
          // SingleChildScrollView ensures very large text or long labels
          // never overflow the bar.
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxNavWidth),
            child: NavigationLandmark(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: _DesktopNavBar(
                      children: [
                        _navText(context, 'home', '/'),
                        if (features.routeEnabled('/about')) _navText(context, 'about', '/about'),
                        _ServicesMenu(location: location),
                        if (features.routeEnabled('/readings')) _navText(context, 'readings', '/readings'),
                        _CustomNavPages(location: location),
                        if (!compactDesktopNav && showAsk) _navText(context, 'ask', '/ask'),
                        if (!compactDesktopNav && showNotifications) _navText(context, 'notifications', '/notifications'),
                        if (features.routeEnabled('/news')) _navText(context, 'newsShort', '/news'),
                        if (features.routeEnabled('/contact')) _navText(context, 'contact', '/contact'),
                      ],
                    ),
                  ),
                  if (hasMoreMenu)
                    _MoreNavMenu(
                      location: location,
                      showAsk: showAsk,
                      showNotifications: showNotifications,
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        if (features.routeEnabled('/search'))
          _buildSearchAction(context, primary),
        if (showBarLang) ...[
          IconButton(
            key: const Key('appBarLanguageToggle'),
            tooltip: context.tr('language'),
            onPressed: () => ref.read(localeProvider.notifier).toggle(),
            style: IconButton.styleFrom(
                backgroundColor: context.pal.surface, side: BorderSide(color: context.pal.controlBorder, width: 1.5)),
            icon: Semantics(
              attributedLabel: localizedAttributedString(context.tr('language'), locale: oppositeLocale(context)),
              child: ExcludeSemantics(
                child: Text(context.isAr ? 'EN' : 'ع',
                    style: TextStyle(fontWeight: FontWeight.w700, color: context.pal.goldText, fontSize: 15)),
              ),
            ),
          ),
          const SizedBox(width: 6),
        ],
        if (showMass) ...[
          _HighlightButton(
            label: context.tr('massSchedule'),
            icon: Icons.access_time_filled_rounded,
            onTap: () => context.go('/mass-schedule'),
            compact: !wide,
            filled: true,
            active: _isNavSelected(location, '/mass-schedule'),
          ),
          const SizedBox(width: 6),
        ],
        if (!wide)
          Builder(
            builder: (ctx) => IconButton(
              tooltip: context.tr('menu'),
              icon: Icon(Icons.menu_rounded, color: primary),
              onPressed: () => Scaffold.of(ctx).openEndDrawer(),
            ),
          ),
        SizedBox(width: wide ? 24 : 4),
      ],
    );

    final scaffold = Scaffold(
      key: _scaffoldKey,
      onEndDrawerChanged: (open) => setState(() => _drawerOpen = open),
      // Omit the Scaffold appBar during focus mode so Scaffold does not strip
      // MediaQuery.padding.top from the body (which ReadingsPage's SafeArea needs
      // to keep its pinned jump bar below the system status bar on mobile).
      appBar: focusMode
          ? null
          : PreferredSize(
              preferredSize: Size.fromHeight(topBarH + mainBarH),
              child: AnimatedSize(
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeInOut,
                child: AnimatedSlide(
                  offset: Offset.zero,
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeInOut,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (showTopBar) ...[
                        // The status-bar inset above the bar takes the bar's colour, and
                        // the status-bar icons contrast with it (light on the dark title
                        // band; the AppBar's own style sits lower and follows its light
                        // background — Sentry review on PR #35).
                        AnnotatedRegion<SystemUiOverlayStyle>(
                          value: statusBarStyleOn(context.pal.bar),
                          child: ColoredBox(
                            color: context.pal.bar,
                            child: SafeArea(
                              bottom: false,
                              child: TopUtilityBar(location: location),
                            ),
                          ),
                        ),
                        SafeArea(
                          top: false,
                          bottom: false,
                          child: mainAppBar,
                        ),
                      ] else
                        mainAppBar,
                    ],
                  ),
                ),
              ),
            ),
      endDrawer: _AppDrawer(
        location: location,
        showAsk: showAsk,
        showLang: ready && features.englishEnabled,
        loadCustomNav: shouldSubscribeCustomNav(wide: wide, drawerOpen: _drawerOpen, location: location),
        hostContext: context,
        isWeb: widget.isWeb ?? kIsWeb,
      ),
      body: Stack(children: [
        const Positioned.fill(child: WarmBackdrop()),
        // Today layer (ADR-040): while the church is streaming,
        // the live banner sits above every page.
        Column(children: [
          if (!kIsWeb)
            UpdateBanner(
              hideBanner: focusMode,
              startInset: (!wide && (tabStart + tabW + 10.0) > width * 0.28)
                  ? 0.0
                  : tabStart + tabW + (wide ? 14.0 : 10.0),
              topInset: (!wide && (tabStart + tabW + 10.0) > width * 0.28)
                  ? (tabH - 64.0).clamp(0.0, double.infinity)
                  : 0.0,
            ),
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeInOut,
            child: AnimatedSlide(
              offset: focusMode ? const Offset(0, -1.0) : Offset.zero,
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeInOut,
              child: focusMode
                  ? const SizedBox.shrink()
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const OfflineBanner(),
                        LiveStreamBanner(location: location),
                      ],
                    ),
            ),
          ),
          Expanded(
            child: MainLandmarkScope(
              focusNode: _mainFocusNode,
              child: Focus(
                focusNode: _mainFocusNode,
                canRequestFocus: true,
                skipTraversal: true,
                child: NotificationListener<ScrollNotification>(
                  onNotification: _handleScrollNotification,
                  child: widget.child,
                ),
              ),
            ),
          ),
        ]),
      ]),
    );
    final compactScale = wide ? (58.0 / tabW) : 1.0;
    final sealAnchor = AlignmentDirectional.topStart.resolve(Directionality.of(context));
    final content = FocusScope(
      node: _shellFocusScope,
      child: Focus(
        focusNode: _shellStartFocusNode,
        canRequestFocus: true,
        skipTraversal: true,
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Stack(children: [
        FocusTraversalOrder(order: const NumericFocusOrder(2), child: scaffold),
        if (!_drawerOpen)
          PositionedDirectional(
            start: tabStart,
            top: MediaQuery.paddingOf(context).top + topBarH,
            child: FocusTraversalOrder(
              order: const NumericFocusOrder(1),
              child: SlideTransition(
                position: _sealSlideAnim,
                child: FadeTransition(
                  opacity: _sealFadeAnim,
                  child: IgnorePointer(
                    ignoring: focusMode,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _scrolled,
                      child: RepaintBoundary(
                        child: SealTabHomeLink(width: tabW, height: tabH, onTap: _goHome),
                      ),
                      builder: (context, scrolled, sealChild) => TweenAnimationBuilder<double>(
                        tween: Tween<double>(end: (wide && scrolled) ? compactScale : 1.0),
                        duration: reducedMotionOf(context) ? Duration.zero : const Duration(milliseconds: 200),
                        curve: Curves.easeOutCubic,
                        child: sealChild,
                        builder: (context, scale, child) => Transform.scale(
                          key: const Key('sealTabScale'),
                          scale: scale,
                          alignment: sealAnchor,
                          child: child,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (!_drawerOpen && !focusMode)
          PositionedDirectional(
            start: 8,
            top: MediaQuery.paddingOf(context).top + 8,
            child: FocusTraversalOrder(
              order: const NumericFocusOrder(0),
              child: SkipToMainLink(currentPath: location, onSkip: () => _mainFocusNode.requestFocus()),
            ),
          ),
        PositionedDirectional(
          start: 0,
          end: 0,
          bottom: 0,
          // Hidden (not disposed: keeps its delay / dismiss state) while the
          // drawer is open.
          child: FocusTraversalOrder(
            order: const NumericFocusOrder(3),
            child: Offstage(
              offstage: _drawerOpen || focusMode,
              child: _DeferredInstallBannerHost(
                currentPath: location,
                hidden: _drawerOpen || focusMode,
              ),
            ),
          ),
        ),
      ]),
        ),
      ),
    );

    if (kIsWeb) return content;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_drawerOpen || (_scaffoldKey.currentState?.isEndDrawerOpen ?? false)) {
          _scaffoldKey.currentState?.closeEndDrawer();
          setState(() => _drawerOpen = false);
          return;
        }
        if (location != '/') {
          final f = ref.read(featuresProvider);
          final onCustomPage = location.startsWith('/page/');
          final pages = onCustomPage && f.enabled(Sections.customPages)
              ? (ref.read(customPagesProvider).value ?? const <CustomPage>[])
              : const <CustomPage>[];
          final cats = onCustomPage && _pageNeedsCustomCategories(location, pages, f)
              ? (ref.read(categoriesProvider).value ?? const <CustomCategory>[])
              : const <CustomCategory>[];
          final customNow =
              onCustomPage && f.enabled(Sections.customPages) ? ref.read(customPagesScheduleNowProvider) : null;
          final defaultParent = parentRouteOf(location, f, pages, cats, customNow);
          if (_useAndroidHistory) {
            _navigateAndroidBack(context, defaultParent);
          } else {
            context.go(resolveBackTarget(defaultParent, currentPath: location));
          }
          return;
        }
        final now = DateTime.now();
        if (_lastBackPressTime != null && now.difference(_lastBackPressTime!) <= const Duration(seconds: 2)) {
          SystemNavigator.pop();
        } else {
          _lastBackPressTime = now;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(context.tr('exitAppConfirm')),
              duration: const Duration(seconds: 2),
            ),
          );
        }
      },
      child: content,
    );
  }

  Widget _buildSearchAction(BuildContext context, Color primary) {
    final selected = _isNavSelected(location, '/search');
    final pal = context.pal;
    return IconButton(
      key: const Key('appBarSearch'),
      isSelected: selected,
      tooltip: context.tr('search'),
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        backgroundColor: selected ? primary.withValues(alpha: pal.dark ? 0.22 : 0.14) : null,
        side: selected ? BorderSide(color: pal.selectedChipBorder, width: 1.5) : null,
      ),
      icon: Icon(Icons.search_rounded, color: primary),
      onPressed: () { if (!location.startsWith('/search')) context.go('/search'); },
    );
  }

  Widget _navText(BuildContext context, String key, String path) {
    final selected = _isNavSelected(widget.location, path);
    final primary = context.pal.primary;
    return AccessibleNavLabel(
      label: context.tr(key),
      selected: selected,
      color: selected ? primary : context.pal.ink,
      onTap: () => context.go(path),
    );
  }
}

/// Isolated leaf widget for wide-screen custom page links so `_AppShellState`
/// never watches `customPagesProvider` and custom page streams stay idle-gated
/// until `ContentReady.whenIdle` completes on web.
class _CustomNavPages extends ConsumerWidget {
  final String location;
  const _CustomNavPages({required this.location});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(customNavReadyProvider)) return const SizedBox.shrink();
    final pages = _customNavPages(ref);
    if (pages.isEmpty) return const SizedBox.shrink();
    final primary = context.pal.primary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final p in pages)
          AccessibleNavLabel(
            label: p.label(context),
            selected: _isNavSelected(location, p.path),
            color: _isNavSelected(location, p.path) ? primary : context.pal.ink,
            onTap: () => context.go(p.path),
          ),
      ],
    );
  }
}

/// Nav items whose section is switched on (the assistant also needs
/// [showAsk]: App Check + `assistantEnabled`).
List<NavItem> visibleNavItems(FeatureSettings f, {required bool showAsk}) =>
    [for (final i in navItems) if (f.routeEnabled(i.path)) i, if (showAsk) askNavItem];

class _MoreNavMenu extends StatelessWidget {
  final String location;
  final bool showAsk;
  final bool showNotifications;
  const _MoreNavMenu({
    required this.location,
    required this.showAsk,
    required this.showNotifications,
  });

  @override
  Widget build(BuildContext context) {
    final items = <NavItem>[
      if (showAsk) askNavItem,
      if (showNotifications) const NavItem('notifications', '/notifications', Icons.notifications_outlined),
    ];
    if (items.isEmpty) return const SizedBox.shrink();
    final primary = context.pal.primary;
    final selected = items.any((i) => _isNavSelected(location, i.path));
    return AccessibleServicesMenu(
      buttonKey: const Key('moreMenuButton'),
      label: context.tr('more'),
      selected: selected,
      onSelected: (p) => context.go(p),
      itemBuilder: (_) => [
        for (final i in items) _ServicesMenu._buildItem(context, i, primary, _isNavSelected(location, i.path)),
      ],
    );
  }
}

class _ServicesMenu extends ConsumerWidget {
  final String location;
  const _ServicesMenu({required this.location});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(featuresProvider);
    final builtIn = [
      for (final i in navItems)
        if (serviceNavPaths.contains(i.path) && f.routeEnabled(i.path)) i,
    ];
    final customSectionsEnabled = f.enabled(Sections.customSections);
    if (builtIn.isEmpty && !customSectionsEnabled) return const SizedBox.shrink();
    final onSectionRoute = location.startsWith('/section/');
    // Defer custom-category subscriptions until the visitor opens the menu or
    // is already viewing a `/section/` route.
    final eagerCustom =
        customSectionsEnabled && onSectionRoute ? _customNavCategories(ref) : const <NavItem>[];
    final selected =
        builtIn.any((i) => i.path != '/mass-schedule' && _isNavSelected(location, i.path)) ||
            (customSectionsEnabled && onSectionRoute);
    final primary = context.pal.primary;
    return AccessibleServicesMenu(
      label: context.tr('churchServices'),
      selected: selected,
      onSelected: (p) => context.go(p),
      itemBuilder: (_) => [
        for (final i in builtIn) _buildItem(context, i, primary, _isNavSelected(location, i.path)),
        if (customSectionsEnabled)
          if (onSectionRoute)
            for (final i in eagerCustom) _buildItem(context, i, primary, _isNavSelected(location, i.path))
          else
            _CustomServicesMenuSection(location: location, primary: primary),
      ],
    );
  }

  static PopupMenuItem<String> _buildItem(BuildContext context, NavItem item, Color primary, bool selected) {
    final pal = context.pal;
    return PopupMenuItem<String>(
      value: item.path,
      height: 48,
      child: Semantics(
        selected: selected,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: selected
              ? BoxDecoration(
                  color: primary.withValues(alpha: pal.dark ? 0.22 : 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: pal.selectedChipBorder),
                )
              : null,
          child: Row(children: [
            Icon(item.icon, color: primary, size: 20),
            const SizedBox(width: 12),
            Flexible(
              child: Text(item.label(context),
                  style: TextStyle(fontWeight: FontWeight.w700, color: selected ? primary : pal.ink)),
            ),
            if (selected) ...[
              const SizedBox(width: 8),
              Icon(Icons.check_rounded, key: Key('servicesMenuSelected-${item.key}'), color: primary, size: 18),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Lazily subscribes to custom nav categories only while the desktop Services
/// popup menu is open so non-custom routes never attach `categories`/`entries`
/// listeners eagerly.
class _CustomServicesMenuSection extends PopupMenuEntry<String> {
  final String location;
  final Color primary;
  const _CustomServicesMenuSection({required this.location, required this.primary});

  @override
  double get height => 0;

  @override
  bool represents(String? value) => value != null && value.startsWith('/section/');

  @override
  State<_CustomServicesMenuSection> createState() => _CustomServicesMenuSectionState();
}

class _CustomServicesMenuSectionState extends State<_CustomServicesMenuSection> {
  @override
  Widget build(BuildContext context) => Consumer(
        builder: (context, ref, _) {
          final items = _customNavCategories(ref);
          if (items.isEmpty) return const SizedBox.shrink();
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final i in items)
                _ServicesMenu._buildItem(context, i, widget.primary, _isNavSelected(widget.location, i.path)),
            ],
          );
        },
      );
}

/// Horizontal desktop nav with scroll arrows and a drawer button on overflow.
class _DesktopNavBar extends StatefulWidget {
  final List<Widget> children;
  const _DesktopNavBar({required this.children});

  @override
  State<_DesktopNavBar> createState() => _DesktopNavBarState();
}

class _DesktopNavBarState extends State<_DesktopNavBar> {
  final ScrollController _controller = ScrollController();
  bool _overflowing = false, _canScrollStart = false, _canScrollEnd = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncScrollState);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncScrollState());
  }

  @override
  void didUpdateWidget(covariant _DesktopNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncScrollState());
  }

  void _syncScrollState() {
    if (!mounted || !_controller.hasClients) return;
    final pos = _controller.position;
    final over = pos.maxScrollExtent > 1.0, start = pos.pixels > 1.0, end = pos.pixels < pos.maxScrollExtent - 1.0;
    if (over != _overflowing || start != _canScrollStart || end != _canScrollEnd) {
      setState(() { _overflowing = over; _canScrollStart = start; _canScrollEnd = end; });
    }
  }

  void _scrollBy(double delta) {
    if (!_controller.hasClients) return;
    final target = (_controller.offset + delta).clamp(0.0, _controller.position.maxScrollExtent);
    _controller.animateTo(target, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
  }

  @override
  void dispose() {
    _controller..removeListener(_syncScrollState)..dispose();
    super.dispose();
  }

  Widget _navBtn(String key, String tip, IconData icon, Color color, VoidCallback onPressed) => IconButton(
        key: Key(key),
        tooltip: tip,
        style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
        icon: Icon(icon, color: color),
        onPressed: onPressed,
      );

  @override
  Widget build(BuildContext context) {
    final primary = context.pal.primary;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) { _syncScrollState(); return false; },
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (_canScrollStart)
          _navBtn('desktopNavScrollStart', context.pick('روابط سابقة', 'Previous links'),
              Icons.navigate_before_rounded, primary, () => _scrollBy(-180)),
        Flexible(
          child: SingleChildScrollView(
            controller: _controller,
            scrollDirection: Axis.horizontal,
            child: Row(mainAxisSize: MainAxisSize.min, children: widget.children),
          ),
        ),
        if (_canScrollEnd)
          _navBtn('desktopNavScrollEnd', context.pick('المزيد من الروابط', 'More links'),
              Icons.navigate_next_rounded, primary, () => _scrollBy(180)),
        if (_overflowing)
          Builder(
            builder: (ctx) => _navBtn('desktopNavMenuButton', context.tr('menu'),
                Icons.menu_rounded, primary, () => Scaffold.of(ctx).openEndDrawer()),
          ),
      ]),
    );
  }
}

class _HighlightButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool compact;
  final bool filled;
  final bool active;
  const _HighlightButton({
    required this.label,
    required this.icon,
    required this.onTap,
    this.compact = false,
    this.filled = false,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    final primary = context.pal.primary;
    if (compact) {
      // 48x48 dp minimum touch target (WCAG 2.5.8 / Material guideline).
      return IconButton(
        tooltip: label,
        onPressed: onTap,
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        style: IconButton.styleFrom(
          backgroundColor: filled ? context.pal.bar : Colors.transparent,
          foregroundColor: filled ? context.pal.onBar : primary,
          side: filled ? null : BorderSide(color: context.pal.hairline),
        ),
        icon: Icon(icon, size: 20),
      );
    }
    final pal = context.pal;
    return FilledButton.icon(
      style: FilledButton.styleFrom(
        backgroundColor: active ? pal.surface : null,
        foregroundColor: active ? (pal.dark ? pal.ink : pal.primary) : null,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        side: active
            ? BorderSide(color: pal.dark ? (pal.barEdge ?? pal.primary) : pal.primary, width: 2.0)
            : null,
      ),
      onPressed: onTap,
      icon: Icon(icon, size: 18),
      label: Text(label),
    );
  }
}

class _AppDrawer extends ConsumerWidget {
  final String location;
  final bool showAsk;
  final bool showLang;
  final bool loadCustomNav;
  final BuildContext hostContext;
  final bool isWeb;
  const _AppDrawer({
    required this.location,
    required this.showAsk,
    this.showLang = true,
    this.loadCustomNav = true,
    required this.hostContext,
    required this.isWeb,
  });

  void _popAndGo(BuildContext context, String path) {
    final scaffold = Scaffold.maybeOf(context);
    if (scaffold != null && scaffold.isEndDrawerOpen) {
      scaffold.closeEndDrawer();
    } else {
      Navigator.of(context).pop();
    }
    if (hostContext.mounted) {
      GoRouter.of(hostContext).go(path);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final features = ref.watch(featuresProvider);
    final items = visibleNavItems(features, showAsk: showAsk);
    final settings = ref.watch(settingsProvider).value;
    final installEnv = ref.watch(installEnvProvider);
    final installSettings = ref.watch(installSettingsProvider);
    final showInstall = shouldShowInstallEntry(
      settings: installSettings,
      isStandalone: installEnv.isStandalone,
      installedEventReceived: installEnv.installedEventReceived,
      isWeb: isWeb,
    );
    final primary = context.pal.primary;
    final custom = customNavItems(ref, enabled: loadCustomNav);
    final customLoading = loadCustomNav && _isCustomNavLoading(ref);
    final pushOn = ref.watch(pushSettingsProvider.select((p) => p.enabled));
    final church = [
      for (final i in items) if (!serviceNavPaths.contains(i.path) && i.path != '/ask') i,
      ...custom.pages,
      if (pushOn) const NavItem('notifications', '/notifications', Icons.notifications_outlined),
    ];
    final services = [
      for (final i in items) if (serviceNavPaths.contains(i.path) || i.path == '/ask') i,
      ...custom.categories,
    ];

    Widget group(String title, List<NavItem> list) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(24, 14, 20, 4),
            child: Semantics(
              header: true,
              child: Text(title,
                  style: TextStyle(color: context.pal.goldText, fontWeight: FontWeight.w700, fontSize: 12.5)),
            ),
          ),
          for (final i in list)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 1),
              child: ListTile(
                minTileHeight: 48,
                leading: Icon(i.icon, color: _isNavSelected(location, i.path) ? context.pal.onBarAccent : primary, size: 22),
                title: Text(i.label(context), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                selected: _isNavSelected(location, i.path),
                selectedColor: context.pal.onBar,
                selectedTileColor: context.pal.bar,
                onTap: () => _popAndGo(context, i.path),
              ),
            ),
        ]);

    return Drawer(
      child: NavigationLandmark(
        child: Stack(children: [
        const Positioned.fill(child: WarmBackdrop()),
        // Ink from ListTile.selectedTileColor and ripples paints onto the
        // nearest ancestor Material; place a transparent Material above
        // WarmBackdrop so selected pills are not occluded by cream paper.
        Material(
          type: MaterialType.transparency,
          child: SafeArea(
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            // Maroon header with the seal (the posters' tab, laid flat).
            Container(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 10, 14),
              decoration: BoxDecoration(
                gradient: context.pal.barGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter),
                border: context.pal.barEdge == null
                    ? null
                    : Border(bottom: BorderSide(color: context.pal.barEdge!, width: 2)),
                borderRadius: const BorderRadius.vertical(bottom: Radius.circular(28)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (features.routeEnabled('/search')) ...[
                        IconButton(
                          key: const Key('drawerSearch'),
                          tooltip: context.tr('search'),
                          color: context.pal.onBar,
                          style: IconButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            backgroundColor: context.pal.onBar.withValues(alpha: 0.14),
                          ),
                          icon: const Icon(Icons.search_rounded),
                          onPressed: () => _popAndGo(context, '/search'),
                        ),
                        const SizedBox(width: 4),
                      ],
                      IconButton(
                        tooltip: context.tr('close'),
                        color: context.pal.onBar,
                        style: IconButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          backgroundColor: context.pal.onBar.withValues(alpha: 0.14),
                        ),
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      GestureDetector(
                        key: const ValueKey('drawer-seal-open-notifications'),
                        onLongPress: () => _popAndGo(context, '/notifications'),
                        child: Container(
                          padding: const EdgeInsets.all(1.5),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: context.pal.onBarAccent,
                            boxShadow: [BoxShadow(color: context.pal.shadow(0.45), blurRadius: 8, offset: const Offset(0, 2))],
                          ),
                          child: const ChurchSeal(size: 52),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          settings == null ? context.tr('appName') : context.pick(settings.nameAr, settings.nameEn),
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: displayStyle(context, size: 17, color: context.pal.onBar, height: 1.35),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            if (church.isNotEmpty) group(context.tr('navChurch'), church),
            if (services.isNotEmpty) group(context.tr('churchServices'), services),
            if (customLoading)
              Padding(
                key: const Key('drawerCustomNavLoading'),
                padding: const EdgeInsetsDirectional.fromSTEB(24, 6, 20, 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2, color: context.pal.muted),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        context.tr('loadingPage'),
                        style: TextStyle(color: context.pal.muted, fontSize: 12.5),
                      ),
                    ),
                  ],
                ),
              ),
            if (showInstall)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                child: ListTile(
                  key: const Key('drawerInstallApp'),
                  minTileHeight: 48,
                  leading: Icon(Icons.download_for_offline_outlined, color: primary, size: 22),
                  title: Text(context.tr('installAppLink'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                  onTap: () {
                    final releaseManifest = ref.exists(appReleaseManifestProvider)
                        ? ref.read(appReleaseManifestProvider).value
                        : null;
                    Navigator.of(context).pop();
                    launchInstallEntry(
                      hostContext,
                      installEnv,
                      installSettings,
                      releaseManifest: releaseManifest,
                    );
                  },
                ),
              ),
            if (showLang)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: ListTile(
                  key: const Key('drawerLanguageToggle'),
                  minTileHeight: 48,
                  leading: Icon(Icons.language_rounded, color: primary, size: 22),
                  title: LocaleTaggedText(
                    context.tr('language'),
                    locale: oppositeLocale(context),
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                  ),
                  trailing: ExcludeSemantics(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: context.pal.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: context.pal.hairline, width: 1.5),
                      ),
                      child: Text(
                        context.isAr ? 'EN' : 'ع',
                        style: TextStyle(fontWeight: FontWeight.w700, color: context.pal.goldText, fontSize: 13),
                      ),
                    ),
                  ),
                  onTap: () {
                    Navigator.of(context).pop();
                    ref.read(localeProvider.notifier).toggle();
                  },
                ),
              ),
            const SizedBox(height: 16),
            ]),
          ),
        ),
        ),
      ]),
      ),
    );
  }
}

/// Lightweight eager host that gates `install_banner.dart`'s deferred chunk
/// behind `contentReadyProvider` and [shouldShowInstallBanner].
class _DeferredInstallBannerHost extends ConsumerStatefulWidget {
  final String currentPath;
  final bool hidden;
  const _DeferredInstallBannerHost({required this.currentPath, required this.hidden});

  @override
  ConsumerState<_DeferredInstallBannerHost> createState() => _DeferredInstallBannerHostState();
}

class _DeferredInstallBannerHostState extends ConsumerState<_DeferredInstallBannerHost> {
  static const _delay = Duration(seconds: 4);
  final DeferredActionHandle _handle = DeferredActionHandle();
  Timer? _timer;
  bool _loadStarted = false, _loaded = false, _delayElapsed = false, _mountedBanner = false;
  void Function()? _unlistenInstall;

  @override
  void initState() {
    super.initState();
    if (debugInstallBannerIsWeb ?? kIsWeb) {
      _unlistenInstall = ref.read(installEnvProvider).listenInstallChanges(() {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void didUpdateWidget(covariant _DeferredInstallBannerHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.hidden && !oldWidget.hidden) setInstallBannerBottomInset(0);
  }

  @override
  void dispose() {
    setInstallBannerBottomInset(0);
    _timer?.cancel();
    _handle.dispose();
    _unlistenInstall?.call();
    super.dispose();
  }

  DateTime? _readDismissedUntil(InstallEnv env) {
    final untilStr = env.readJson(installStorageKey)?['until'];
    return untilStr is String ? DateTime.tryParse(untilStr) : null;
  }

  bool _isEligible(BuildContext context) {
    final isWeb = debugInstallBannerIsWeb ?? kIsWeb;
    if (!isWeb || widget.hidden || MediaQuery.sizeOf(context).height < kLandscapeShortHeight) return false;
    if (!ref.watch(contentReadyProvider)) return false;
    final env = ref.watch(installEnvProvider);
    final osInfo = detectInstallOs(userAgent: env.userAgent, platform: env.platform, maxTouchPoints: env.maxTouchPoints);
    return shouldShowInstallBanner(
      settings: ref.watch(installSettingsProvider),
      os: osInfo.os,
      isStandalone: env.isStandalone,
      installedEventReceived: env.installedEventReceived,
      dismissedUntil: _readDismissedUntil(env),
      now: DateTime.now().toUtc(),
      path: widget.currentPath,
      isWeb: isWeb,
      isOnline: ref.watch(connectivityProvider).value ?? true,
      keyboardOpen: MediaQuery.viewInsetsOf(context).bottom > 0,
    );
  }

  void _startDeferredLoad() {
    _loadStarted = true;
    _timer = Timer(_delay, () {
      if (mounted) setState(() => _delayElapsed = true);
    });
    unawaited(_loadBannerLibrary());
  }

  Future<void> _loadBannerLibrary() async {
    final ok = await loadDeferredLibraryWithStaleReload(
      loadLibrary: install_banner.loadLibrary,
      section: 'deferred_chunk',
      source: 'install_banner',
      handle: _handle,
    );
    if (mounted && ok) setState(() => _loaded = true);
  }

  Widget _buildBanner() => install_banner.InstallBanner(
        currentPath: widget.currentPath,
        delay: Duration.zero,
        isWeb: debugInstallBannerIsWeb,
        hidden: widget.hidden,
      );

  @override
  Widget build(BuildContext context) {
    if (_mountedBanner) return _buildBanner();
    if (!_isEligible(context)) return const SizedBox.shrink();
    if (!_loadStarted) _startDeferredLoad();
    if (!_loaded || !_delayElapsed) return const SizedBox.shrink();
    _mountedBanner = true;
    return _buildBanner();
  }
}
