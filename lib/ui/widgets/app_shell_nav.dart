import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/install_env.dart';
import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/custom_content.dart';
import '../../domain/features.dart';
import '../../state/providers.dart';
import 'a11y.dart';
import 'accessible_nav.dart';
import 'common.dart' show launchInstallEntry;
import 'coptic_cross.dart';
import 'custom_section_widgets.dart' show categoryIcon;
import 'golden.dart';
import 'landmarks.dart';
import 'poster_system.dart' show FocusRingInkWell;

/// Navigation destination entry rendered by the desktop header and drawer.
class NavItem {
  final String key;
  final String path;
  final IconData icon;

  /// Admin-defined entries (categories / custom pages, ADR-027) carry their
  /// own labels; built-in ones use the l10n [key].
  final ({String ar, String en})? labels;
  const NavItem(this.key, this.path, this.icon, {this.labels});

  String? get labelAr => labels?.ar;
  String? get labelEn => labels?.en;

  String label(BuildContext context) => labels == null ? context.tr(key) : context.pick(labels!.ar, labels!.en);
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

/// Paths grouped under «خدمات الكنيسة / Church services» (desktop menu and
/// drawer group); the rest sit under «الكنيسة / The church».
const serviceNavPaths = ['/mass-schedule', '/church-education', '/church-activities', '/public-services', '/donations'];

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

/// Whether [location] matches [path] or one of its nested subroutes.
bool isNavSelected(String location, String path) =>
    location == path || (path != '/' && location.startsWith('$path/'));

List<NavItem> _customNavCategories(WidgetRef ref) {
  final f = ref.watch(featuresProvider);
  if (!f.enabled(Sections.customSections)) return const [];
  final cats = ref.watch(publicNonEmptyCategoriesProvider).value ?? const <CustomCategory>[];
  return [
    for (final c in cats)
      if (c.showInNav)
        NavItem('cat-${c.slug}', c.path, categoryIcon(c.icon), labels: (ar: c.nameAr, en: c.nameEn)),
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
        NavItem('page-${p.slug}', p.path, Icons.article_rounded, labels: (ar: p.titleAr, en: p.titleEn)),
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

/// Nav items whose section is switched on (the assistant also needs
/// [showAsk]: App Check + `assistantEnabled`).
List<NavItem> visibleNavItems(FeatureSettings f, {required bool showAsk}) =>
    [for (final i in navItems) if (f.routeEnabled(i.path)) i, if (showAsk) askNavItem];

/// Isolated leaf widget for wide-screen custom page links so `_AppShellState`
/// never watches `customPagesProvider` and custom page streams stay idle-gated
/// until `ContentReady.whenIdle` completes on web.
class ShellCustomNavPages extends ConsumerWidget {
  final String location;
  const ShellCustomNavPages({super.key, required this.location});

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
            selected: isNavSelected(location, p.path),
            color: isNavSelected(location, p.path) ? primary : context.pal.ink,
            onTap: () => context.go(p.path),
          ),
      ],
    );
  }
}

/// Overflow "More" dropdown shown on compact desktop widths for Ask & Notifications.
class ShellMoreNavMenu extends StatelessWidget {
  final String location;
  final bool showAsk;
  final bool showNotifications;
  const ShellMoreNavMenu({
    super.key,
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
    final selected = items.any((i) => isNavSelected(location, i.path));
    return AccessibleServicesMenu(
      buttonKey: const Key('moreMenuButton'),
      label: context.tr('more'),
      selected: selected,
      routeLocation: location,
      onSelected: (p) => context.go(p),
      itemBuilder: (_) => [
        for (final i in items) ShellServicesMenu.buildMenuItem(context, i, primary, isNavSelected(location, i.path)),
      ],
    );
  }
}

/// Desktop "Church services" dropdown menu combining built-in and lazy custom categories.
class ShellServicesMenu extends ConsumerWidget {
  final String location;
  const ShellServicesMenu({super.key, required this.location});

  List<NavItem>? _eagerCustom(WidgetRef ref, bool builtInEmpty, bool onSectionRoute) {
    if (!onSectionRoute && !builtInEmpty) return null;
    if (builtInEmpty && !onSectionRoute && !ref.watch(customNavReadyProvider)) return const [];
    return _customNavCategories(ref);
  }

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
    // is already viewing a `/section/` route, except when no built-in routes
    // are enabled (where visibility depends on whether any custom nav item exists).
    final eagerCustom = customSectionsEnabled
        ? _eagerCustom(ref, builtIn.isEmpty, onSectionRoute)
        : const <NavItem>[];
    if (builtIn.isEmpty && (eagerCustom?.isEmpty ?? true)) return const SizedBox.shrink();
    final selected =
        builtIn.any((i) => i.path != '/mass-schedule' && isNavSelected(location, i.path)) ||
            (customSectionsEnabled && onSectionRoute);
    final primary = context.pal.primary;
    return AccessibleServicesMenu(
      label: context.tr('churchServices'),
      selected: selected,
      routeLocation: location,
      onSelected: (p) => context.go(p),
      itemBuilder: (_) => [
        for (final i in builtIn) buildMenuItem(context, i, primary, isNavSelected(location, i.path)),
        if (eagerCustom != null)
          for (final i in eagerCustom) buildMenuItem(context, i, primary, isNavSelected(location, i.path))
        else
          _CustomServicesMenuSection(location: location, primary: primary),
      ],
    );
  }

  static PopupMenuItem<String> buildMenuItem(BuildContext context, NavItem item, Color primary, bool selected) {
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
                ShellServicesMenu.buildMenuItem(context, i, widget.primary, isNavSelected(widget.location, i.path)),
            ],
          );
        },
      );
}

/// Horizontal desktop nav with scroll arrows and a drawer button on overflow.
class ShellDesktopNavBar extends StatefulWidget {
  final List<Widget> children;
  const ShellDesktopNavBar({super.key, required this.children});

  @override
  State<ShellDesktopNavBar> createState() => _ShellDesktopNavBarState();
}

class _ShellDesktopNavBarState extends State<ShellDesktopNavBar> {
  final ScrollController _controller = ScrollController();
  bool _overflowing = false, _canScrollStart = false, _canScrollEnd = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncScrollState);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncScrollState());
  }

  @override
  void didUpdateWidget(covariant ShellDesktopNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncScrollState());
  }

  void _syncScrollState() {
    if (!mounted || !_controller.hasClients) return;
    final pos = _controller.position;
    final over = pos.maxScrollExtent > 1.0, start = pos.pixels > 1.0, end = pos.pixels < pos.maxScrollExtent - 1.0;
    if (over != _overflowing || start != _canScrollStart || end != _canScrollEnd) {
      setState(() {
        _overflowing = over;
        _canScrollStart = start;
        _canScrollEnd = end;
      });
    }
  }

  void _scrollBy(double delta) {
    if (!_controller.hasClients) return;
    final target = (_controller.offset + delta).clamp(0.0, _controller.position.maxScrollExtent);
    _controller.animateTo(target, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_syncScrollState)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollMetricsNotification>(
        onNotification: (_) {
          _syncScrollState();
          return false;
        },
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (_canScrollStart)
            _ScrollNavButton(
              buttonKey: const Key('desktopNavScrollStart'),
              tooltip: context.pick('روابط سابقة', 'Previous links'),
              icon: Icons.navigate_before_rounded,
              onPressed: () => _scrollBy(-180),
            ),
          Flexible(
            child: SingleChildScrollView(
              controller: _controller,
              scrollDirection: Axis.horizontal,
              child: Row(mainAxisSize: MainAxisSize.min, children: widget.children),
            ),
          ),
          if (_canScrollEnd)
            _ScrollNavButton(
              buttonKey: const Key('desktopNavScrollEnd'),
              tooltip: context.pick('المزيد من الروابط', 'More links'),
              icon: Icons.navigate_next_rounded,
              onPressed: () => _scrollBy(180),
            ),
          if (_overflowing)
            Builder(
              builder: (ctx) => _ScrollNavButton(
                buttonKey: const Key('desktopNavMenuButton'),
                tooltip: context.tr('menu'),
                icon: Icons.menu_rounded,
                onPressed: () => Scaffold.of(ctx).openEndDrawer(),
              ),
            ),
        ]),
      );
}

class _ScrollNavButton extends StatelessWidget {
  final Key buttonKey;
  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  const _ScrollNavButton({
    required this.buttonKey,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) => IconButton(
        key: buttonKey,
        tooltip: tooltip,
        style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
        icon: Icon(icon, color: context.pal.primary),
        onPressed: onPressed,
      );
}

/// Configuration flags controlling optional items in [AppShellDrawer].
class AppDrawerOptions {
  final bool showAsk;
  final bool showLang;
  final bool loadCustomNav;
  final bool isWeb;
  const AppDrawerOptions({
    this.showAsk = false,
    this.showLang = true,
    this.loadCustomNav = true,
    this.isWeb = false,
  });
}

/// End drawer used on phones and overflow desktop bars.
class AppShellDrawer extends ConsumerWidget {
  final String location;
  final BuildContext hostContext;
  final AppDrawerOptions options;
  const AppShellDrawer({
    super.key,
    required this.location,
    required this.hostContext,
    required this.options,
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

  static ({List<NavItem> church, List<NavItem> services}) _splitDrawerItems(
    List<NavItem> items,
    ({List<NavItem> categories, List<NavItem> pages}) custom,
    bool pushOn,
  ) =>
      (
        church: [
          for (final i in items)
            if (!serviceNavPaths.contains(i.path) && i.path != '/ask') i,
          ...custom.pages,
          if (pushOn) const NavItem('notifications', '/notifications', Icons.notifications_outlined),
        ],
        services: [
          for (final i in items)
            if (serviceNavPaths.contains(i.path) || i.path == '/ask') i,
          ...custom.categories,
        ],
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final features = ref.watch(featuresProvider);
    final items = visibleNavItems(features, showAsk: options.showAsk);
    final settings = ref.watch(settingsProvider).value;
    final installEnv = ref.watch(installEnvProvider);
    final installSettings = ref.watch(installSettingsProvider);
    final showInstall = shouldShowInstallEntry(
      settings: installSettings,
      isStandalone: installEnv.isStandalone,
      installedEventReceived: installEnv.installedEventReceived,
      isWeb: options.isWeb,
    );
    final custom = customNavItems(ref, enabled: options.loadCustomNav);
    final customLoading = options.loadCustomNav && _isCustomNavLoading(ref);
    final pushOn = ref.watch(pushSettingsProvider.select((p) => p.enabled));
    final (:church, :services) = _splitDrawerItems(items, custom, pushOn);
    final churchName = settings == null ? context.tr('appName') : context.pick(settings.nameAr, settings.nameEn);

    return _DrawerFrame(
      header: _DrawerHeader(
        showSearch: features.routeEnabled('/search'),
        churchName: churchName,
        onSearch: () => _popAndGo(context, '/search'),
        onNotifications: () => _popAndGo(context, '/notifications'),
      ),
      children: [
        const SizedBox(height: 6),
        if (church.isNotEmpty)
          _DrawerNavGroup(
            title: context.tr('navChurch'),
            isSelected: (path) => isNavSelected(location, path),
            items: church,
            onSelect: (path) => _popAndGo(context, path),
          ),
        if (services.isNotEmpty)
          _DrawerNavGroup(
            title: context.tr('churchServices'),
            isSelected: (path) => isNavSelected(location, path),
            items: services,
            onSelect: (path) => _popAndGo(context, path),
          ),
        if (customLoading) const _DrawerLoadingRow(),
        if (showInstall)
          _DrawerInstallTile(
            hostContext: hostContext,
            installEnv: installEnv,
            installSettings: installSettings,
          ),
        if (options.showLang)
          _DrawerLanguageTile(
            onToggle: () => ref.read(localeProvider.notifier).toggle(),
          ),
        const SizedBox(height: 16),
      ],
    );
  }
}

class _DrawerFrame extends StatelessWidget {
  final Widget header;
  final List<Widget> children;
  const _DrawerFrame({required this.header, required this.children});

  @override
  Widget build(BuildContext context) => Drawer(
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
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [header, ...children],
                  ),
                ),
              ),
            ),
          ]),
        ),
      );
}

class _DrawerHeader extends StatelessWidget {
  final bool showSearch;
  final String churchName;
  final VoidCallback onSearch;
  final VoidCallback onNotifications;
  const _DrawerHeader({
    required this.showSearch,
    required this.churchName,
    required this.onSearch,
    required this.onNotifications,
  });

  Widget _actionIcon(BuildContext context, {Key? key, required String tip, required IconData icon, required VoidCallback onPressed}) =>
      IconButton(
        key: key,
        tooltip: tip,
        color: context.pal.onBar,
        style: IconButton.styleFrom(
          minimumSize: const Size(48, 48),
          backgroundColor: context.pal.onBar.withValues(alpha: 0.14),
        ),
        icon: Icon(icon),
        onPressed: onPressed,
      );

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 10, 14),
      decoration: BoxDecoration(
        gradient: pal.barGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter),
        border: pal.barEdge == null ? null : Border(bottom: BorderSide(color: pal.barEdge!, width: 2)),
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (showSearch) ...[
                _actionIcon(context, key: const Key('drawerSearch'), tip: context.tr('search'), icon: Icons.search_rounded, onPressed: onSearch),
                const SizedBox(width: 4),
              ],
              _actionIcon(context, tip: context.tr('close'), icon: Icons.close_rounded, onPressed: () => Navigator.of(context).pop()),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _DrawerHeaderSeal(onTap: onNotifications),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  churchName,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: displayStyle(context, size: 17, color: pal.onBar, height: 1.35),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DrawerHeaderSeal extends StatelessWidget {
  final VoidCallback onTap;
  const _DrawerHeaderSeal({required this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: context.tr('notifications'),
        child: FocusRingInkWell(
          inkWellKey: const ValueKey('drawer-seal-open-notifications'),
          onTap: onTap,
          onLongPress: onTap,
          customBorder: const CircleBorder(),
          focusBorderColor: context.pal.onBarAccent,
          focusBorderWidth: 2.5,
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
      );
}

class _DrawerNavGroup extends StatelessWidget {
  final String title;
  final bool Function(String path) isSelected;
  final List<NavItem> items;
  final ValueChanged<String> onSelect;
  const _DrawerNavGroup({
    required this.title,
    required this.isSelected,
    required this.items,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(24, 14, 20, 4),
        child: Semantics(
          header: true,
          child: Text(title, style: TextStyle(color: pal.goldText, fontWeight: FontWeight.w700, fontSize: 12.5)),
        ),
      ),
      for (final i in items)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 1),
          child: ListTile(
            minTileHeight: 48,
            leading: Icon(i.icon, color: isSelected(i.path) ? pal.onBarAccent : pal.primary, size: 22),
            title: Text(i.label(context), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            selected: isSelected(i.path),
            selectedColor: pal.onBar,
            selectedTileColor: pal.bar,
            onTap: () => onSelect(i.path),
          ),
        ),
    ]);
  }
}

class _DrawerLoadingRow extends StatelessWidget {
  const _DrawerLoadingRow();

  @override
  Widget build(BuildContext context) => Padding(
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
      );
}

class _DrawerInstallTile extends StatelessWidget {
  final BuildContext hostContext;
  final InstallEnv installEnv;
  final InstallSettings installSettings;
  const _DrawerInstallTile({
    required this.hostContext,
    required this.installEnv,
    required this.installSettings,
  });

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        child: ListTile(
          key: const Key('drawerInstallApp'),
          minTileHeight: 48,
          leading: Icon(Icons.download_for_offline_outlined, color: context.pal.primary, size: 22),
          title: Text(context.tr('installAppLink'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          onTap: () {
            final container = ProviderScope.containerOf(hostContext, listen: false);
            final releaseManifest = container.exists(appReleaseManifestProvider)
                ? container.read(appReleaseManifestProvider).value
                : null;
            Navigator.of(context).pop();
            launchInstallEntry(
              hostContext,
              installEnv,
              installSettings,
              releaseManifest: releaseManifest,
              loadReleaseManifest:
                  releaseManifest != null ? null : () => container.read(appReleaseManifestProvider.future),
            );
          },
        ),
      );
}

class _DrawerLanguageTile extends StatelessWidget {
  final VoidCallback onToggle;
  const _DrawerLanguageTile({required this.onToggle});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: ListTile(
          key: const Key('drawerLanguageToggle'),
          minTileHeight: 48,
          leading: Icon(Icons.language_rounded, color: context.pal.primary, size: 22),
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
            onToggle();
          },
        ),
      );
}
