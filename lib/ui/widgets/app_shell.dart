import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/services.dart' show SystemNavigator, SystemUiOverlayStyle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/back_navigation.dart';
import '../../core/contact_marker_storage.dart';
import '../../core/content_ready.dart';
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
import '../../state/providers.dart' hide ContactQueuePhase, ContactQueueState, contactQueueProvider;
import 'a11y.dart';
import 'accessible_nav.dart';
import 'app_shell_nav.dart';
import 'contact_queue_bridge_stub.dart' if (dart.library.js_interop) 'contact_queue_bridge_web.dart' as contact_queue;
import 'deferred_action.dart';
import 'deferred_install_banner_host.dart';
import 'golden.dart';
import 'landmarks.dart';
import 'offline_banner.dart';
import 'poster_system.dart' show FocusRingInkWell;
import 'today_widgets.dart';
import 'update_banner.dart';

export 'app_shell_nav.dart'
    show
        NavItem,
        askNavItem,
        customNavItems,
        isCustomContentRoute,
        navItems,
        serviceNavPaths,
        shouldSubscribeCustomNav,
        visibleNavItems;

/// Test seam overriding web contact-marker lookup in [AppShell].
@visibleForTesting
String? Function(String key)? debugReadWebContactMarkerRaw;

/// Test seam invoked when [AppShell] attaches the deferred contact-queue listener.
@visibleForTesting
VoidCallback? debugOnContactQueueAttach;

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
  ProviderSubscription<Object?>? _contactQueueSub;
  bool _contactQueueAttaching = false;
  bool _contactQueueIdleReady = false;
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
      onReady: _maybeAttachContactQueueOnIdle,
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

  void _maybeAttachContactQueueOnIdle() {
    _contactQueueIdleReady = true;
    if (widget.isWeb ?? kIsWeb) {
      final raw = (debugReadWebContactMarkerRaw ?? readWebContactMarkerRaw)(contactPendingMarkerKey);
      if (raw == null || raw.isEmpty) return;
    }
    unawaited(_attachContactQueue());
  }

  Future<void> _attachContactQueue() async {
    if (_contactQueueSub != null || _contactQueueAttaching) return;
    _contactQueueAttaching = true;
    try {
      final loaded = await loadDeferredLibraryWithStaleReload(
        loadLibrary: contact_queue.loadContactQueueLibrary,
        section: 'contact',
        source: 'contact_queue',
        handle: _deferredHandle,
      );
      if (!loaded || !mounted || _contactQueueSub != null) return;
      debugOnContactQueueAttach?.call();
      _contactQueueSub = contact_queue.listenContactQueue(ref, _onContactQueueEvent);
    } finally {
      _contactQueueAttaching = false;
    }
  }

  void _onContactQueueEvent({required bool isSent, required bool isFailed, required bool anonymous}) {
    if (!mounted || location == '/contact') return;
    if (isSent) {
      final msgKey = anonymous ? 'sentAnonymous' : 'sent';
      _showContactQueueSnackBar(
        SnackBar(
          key: const Key('contactSentSnackBar'),
          content: Text(context.tr(msgKey)),
        ),
      );
    } else if (isFailed) {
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
    if ((widget.isWeb ?? kIsWeb) &&
        _contactQueueIdleReady &&
        oldWidget.location == '/contact' &&
        widget.location != '/contact' &&
        _contactQueueSub == null) {
      unawaited(_attachContactQueue());
    }
    if (oldWidget.location != widget.location) {
      final resetScroll = _scrolled.value;
      final clearFocus = !widget.location.startsWith('/readings');
      final fromPush = newFull.contains('from_push=1');
      final closeDrawer = _drawerOpen || (_scaffoldKey.currentState?.isEndDrawerOpen ?? false);
      if (resetScroll || clearFocus || fromPush || closeDrawer) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (resetScroll && _scrolled.value) _scrolled.value = false;
          if (clearFocus) ref.read(readerFocusModeProvider.notifier).setFocus(false);
          if (fromPush) {
            ref.invalidate(nowProvider);
            ref.invalidate(todaySettingsProvider);
          }
          if (closeDrawer) {
            if (_scaffoldKey.currentState?.isEndDrawerOpen ?? false) {
              _scaffoldKey.currentState?.closeEndDrawer();
            }
            if (_drawerOpen) setState(() => _drawerOpen = false);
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
      title: FocusRingInkWell(
        inkWellKey: const Key('appBarHomeLink'),
        onTap: () => context.go('/'),
        borderRadius: BorderRadius.circular(10),
        focusBorderColor: primary,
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
                const SizedBox(width: 6),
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
                    child: ShellDesktopNavBar(
                      children: [
                        _navText(context, 'home', '/'),
                        if (features.routeEnabled('/about')) _navText(context, 'about', '/about'),
                        ShellServicesMenu(location: location),
                        if (features.routeEnabled('/readings')) _navText(context, 'readings', '/readings'),
                        ShellCustomNavPages(location: location),
                        if (!compactDesktopNav && showAsk) _navText(context, 'ask', '/ask'),
                        if (!compactDesktopNav && showNotifications) _navText(context, 'notifications', '/notifications'),
                        if (features.routeEnabled('/news')) _navText(context, 'newsShort', '/news'),
                        if (features.routeEnabled('/contact')) _navText(context, 'contact', '/contact'),
                      ],
                    ),
                  ),
                  if (hasMoreMenu)
                    ShellMoreNavMenu(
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
            active: isNavSelected(location, '/mass-schedule'),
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
      endDrawer: AppShellDrawer(
        location: location,
        hostContext: context,
        options: AppDrawerOptions(
          showAsk: showAsk,
          showLang: ready && features.englishEnabled,
          loadCustomNav: shouldSubscribeCustomNav(wide: wide, drawerOpen: _drawerOpen, location: location),
          isWeb: widget.isWeb ?? kIsWeb,
        ),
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
                        _ShellLiveStreamBanner(location: location),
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
              child: DeferredInstallBannerHost(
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
    final selected = isNavSelected(location, '/search');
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
    final selected = isNavSelected(widget.location, path);
    final primary = context.pal.primary;
    return AccessibleNavLabel(
      label: context.tr(key),
      selected: selected,
      color: selected ? primary : context.pal.ink,
      onTap: () => context.go(path),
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

/// Mounts [LiveStreamBanner] inside [AppShell], suppressing its icon-only
/// motion toggle on Home (`'/'`) only while [HeroStage]'s labeled
/// [HeroMotionToggle] is actually visible inside the viewport. As soon as the
/// visitor scrolls below the hero (or when no animated hero toggle is rendered),
/// the banner toggle is restored so WCAG 2.2 SC 2.2.2 pause control stays
/// reachable without scrolling back up. Non-Home routes return
/// [LiveStreamBanner] directly without listening to hero visibility or
/// `seasonsProvider`.
class _ShellLiveStreamBanner extends StatelessWidget {
  final String location;
  const _ShellLiveStreamBanner({required this.location});

  @override
  Widget build(BuildContext context) {
    if (location != '/') return LiveStreamBanner(location: location);
    return ValueListenableBuilder<bool>(
      valueListenable: heroMotionToggleVisible,
      builder: (context, heroToggleVisible, _) => LiveStreamBanner(
        location: location,
        showMotionToggle: !heroToggleVisible,
      ),
    );
  }
}
