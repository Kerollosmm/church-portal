import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/site_search.dart';
import '../widgets/poster_system.dart';
import 'admin_page.dart' show AdminDest, AdminGroup, AdminSection, adminDestinations;
import 'admin_screens.dart' show MessagesFeed;
import 'admin_strings.dart';
import 'unsaved_guard.dart';

/// Mirrors `Icons.logout` in RTL layouts (ADR-208).
const IconData _kLogoutRtlIcon = IconData(0xe3b3, fontFamily: 'MaterialIcons', matchTextDirection: true);

/// Short-label bottom-bar destination specification paired with its [AdminDest].
typedef AdminBottomDest = ({AdminDest dest, String labelKey});

const List<({AdminSection section, String labelKey})> _kTopFourBottomSpecs = [
  (section: AdminSection.overview, labelKey: 'bottomNavOverview'),
  (section: AdminSection.liturgies, labelKey: 'bottomNavLiturgies'),
  (section: AdminSection.alerts, labelKey: 'bottomNavNotices'),
  (section: AdminSection.messages, labelKey: 'bottomNavMessages'),
];

/// Returns the ordered daily top-4 mobile bottom-bar destinations permitted for [role].
List<AdminBottomDest> adminMobileBottomDestinations(String role) {
  final bySection = {for (final d in adminDestinations(role)) d.section: d};
  return [
    for (final spec in _kTopFourBottomSpecs)
      if (bySection[spec.section] case final dest?) (dest: dest, labelKey: spec.labelKey),
  ];
}

/// Filters [destinations] against both Arabic (`labelAr`) and English (`labelEn`)
/// labels using the shared normalization helpers in `lib/domain/site_search.dart`.
List<AdminDest> filterAdminDestinations(List<AdminDest> destinations, String query) {
  final tokens = searchTokens(query);
  if (tokens.isEmpty) return destinations;
  return [
    for (final d in destinations)
      if (matchesSearchTokens(
        '${normalizeSearchText(d.labelAr)} ${normalizeSearchText(d.labelEn)}',
        tokens,
      ))
        d,
  ];
}

/// Parameters for [AdminMobileBottomBar], grouped to keep constructors concise.
typedef AdminMobileNavData = ({
  String role,
  AdminSection currentSection,
  MessagesFeed messagesFeed,
  UnsavedGuardRegistry unsaved,
  ValueChanged<AdminSection> onSelect,
});

/// Role-aware mobile bottom bar for the top-4 daily admin tools.
///
/// Automatically hides while [UnsavedGuardRegistry.isDirty] is true or while
/// the soft keyboard is visible so nested editor [UnsavedBar]s stay unobstructed.
class AdminMobileBottomBar extends StatelessWidget {
  final AdminMobileNavData data;

  const AdminMobileBottomBar({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final items = adminMobileBottomDestinations(data.role);
    if (items.length < 2) return const SizedBox.shrink();
    return ListenableBuilder(
      key: ObjectKey(data.unsaved),
      listenable: data.unsaved,
      builder: (context, _) {
        final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
        if (data.unsaved.isDirty || keyboardOpen) return const SizedBox.shrink();
        return _buildBar(context, items);
      },
    );
  }

  Widget _buildBar(BuildContext context, List<AdminBottomDest> items) {
    final activeSection = data.currentSection.sidebarSection;
    final pal = context.pal;

    return Material(
      key: const ValueKey('admin-mobile-bottom-bar'),
      color: pal.surfaceAlt,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: pal.ornament.withValues(alpha: 0.35))),
        ),
        child: SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 72),
            child: Row(
              children: [
                for (final item in items)
                  Expanded(
                    child: _BottomNavItem(
                      item: item,
                      selected: item.dest.section == activeSection,
                      messagesFeed: data.messagesFeed,
                      onTap: () => data.onSelect(item.dest.section),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BottomNavItem extends StatelessWidget {
  final AdminBottomDest item;
  final bool selected;
  final MessagesFeed messagesFeed;
  final VoidCallback onTap;

  const _BottomNavItem({
    required this.item,
    required this.selected,
    required this.messagesFeed,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final iconWidget = item.dest.section == AdminSection.messages
        ? _MessagesBottomIcon(icon: item.dest.icon, feed: messagesFeed)
        : Icon(item.dest.icon);

    return Semantics(
      key: ValueKey('bottom-nav-${item.dest.id}'),
      container: true,
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                DecoratedBox(
                  decoration: ShapeDecoration(
                    color: selected ? pal.ornament.withValues(alpha: 0.28) : Colors.transparent,
                    shape: const StadiumBorder(),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
                    child: IconTheme(
                      data: IconThemeData(color: selected ? pal.primary : pal.muted, size: 24),
                      child: iconWidget,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  context.tr(item.labelKey),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: selected ? pal.primary : pal.ink,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MessagesBottomIcon extends StatelessWidget {
  final IconData icon;
  final MessagesFeed feed;

  const _MessagesBottomIcon({required this.icon, required this.feed});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      key: ObjectKey(feed),
      listenable: feed,
      builder: (context, _) {
        final unread = feed.unreadCount;
        if (unread <= 0) return Icon(icon);
        return Badge(
          key: const ValueKey('bottom-nav-messages-badge'),
          backgroundColor: context.pal.alert,
          textColor: context.pal.onAlert,
          largeSize: 20,
          textStyle: const TextStyle(
            fontFamily: AppFonts.body,
            fontSize: 12,
            fontWeight: FontWeight.w700,
            height: 1.1,
          ),
          label: Text(feed.unreadBadgeLabel),
          child: Icon(icon),
        );
      },
    );
  }
}

/// Parameters for [AdminNavPanel], grouped to keep constructors concise.
typedef AdminNavPanelData = ({
  String email,
  String role,
  AdminSection currentSection,
  MessagesFeed messagesFeed,
  bool inDrawer,
  ScrollController? scrollController,
  ValueChanged<AdminSection> onSelect,
  VoidCallback onSignOut,
});

/// Desktop sidebar and mobile drawer navigation list with instant bilingual search.
class AdminNavPanel extends StatefulWidget {
  final AdminNavPanelData data;

  const AdminNavPanel({super.key, required this.data});

  @override
  State<AdminNavPanel> createState() => _AdminNavPanelState();
}

class _AdminNavPanelState extends State<AdminNavPanel> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    if (value == _query) return;
    setState(() => _query = value);
  }

  void _clearSearch() {
    if (_searchController.text.isEmpty && _query.isEmpty) return;
    _searchController.clear();
    setState(() => _query = '');
  }

  void _handleTileTap(AdminSection section) {
    if (widget.data.inDrawer && _query.isNotEmpty) {
      _clearSearch();
    }
    widget.data.onSelect(section);
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final d = widget.data;
    final allDests = adminDestinations(d.role);
    final filtered = filterAdminDestinations(allDests, _query);
    final hasQuery = searchTokens(_query).isNotEmpty;

    return Material(
      color: context.pal.surfaceAlt,
      child: SafeArea(
        child: Column(
          // Lay out bottom-to-top so the nav ListView precedes the search
          // TextField's horizontal Scrollable in tree order while visually
          // pinning header and search at the top.
          verticalDirection: VerticalDirection.up,
          children: [
            Expanded(
              child: ListView(
                key: PageStorageKey<String>(d.inDrawer ? 'admin-drawer-scroll' : 'admin-sidebar-scroll'),
                controller: d.inDrawer ? null : d.scrollController,
                primary: false,
                padding: const EdgeInsets.symmetric(vertical: 4),
                children: [
                  if (filtered.isEmpty && hasQuery)
                    _buildEmptySearch(context)
                  else
                    ..._buildGroups(context, filtered),
                  const Divider(key: ValueKey('nav-divider-bottom')),
                  ListTile(
                    key: const ValueKey('nav-signOut'),
                    minTileHeight: 48,
                    leading: Icon(_kLogoutRtlIcon, color: context.pal.alert),
                    title: Text(context.tr('signOut')),
                    onTap: d.onSignOut,
                  ),
                ],
              ),
            ),
            Divider(
              key: const ValueKey('nav-divider-top'),
              height: 1,
              color: context.pal.ornament.withValues(alpha: 0.35),
            ),
            _buildSearchBox(context),
            _buildHeader(context, d),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, AdminNavPanelData d) {
    return Padding(
      key: const ValueKey('nav-header'),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      child: PosterSurfaceCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Icon(Icons.verified_user, color: context.pal.success, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    d.email,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w700, color: context.pal.ink),
                  ),
                  Text(
                    context.tr('role_${d.role}'),
                    style: TextStyle(color: context.pal.muted, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchBox(BuildContext context) {
    final pal = context.pal;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      child: TextField(
        key: const ValueKey('nav-search-field'),
        controller: _searchController,
        onChanged: _onQueryChanged,
        textInputAction: TextInputAction.search,
        style: TextStyle(color: pal.ink, fontSize: 14),
        decoration: InputDecoration(
          hintText: context.tr('navSearchHint'),
          hintStyle: TextStyle(color: pal.muted, fontSize: 13),
          prefixIcon: Icon(Icons.search, color: pal.muted, size: 20),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  key: const ValueKey('nav-search-clear'),
                  tooltip: context.tr('navSearchClear'),
                  style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                  icon: Icon(Icons.close, color: pal.muted, size: 20),
                  onPressed: _clearSearch,
                ),
          filled: true,
          fillColor: pal.surface,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: pal.ornament.withValues(alpha: 0.45)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: pal.ornament.withValues(alpha: 0.45)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: pal.primary, width: 1.5),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptySearch(BuildContext context) {
    final pal = context.pal;
    return Padding(
      key: const ValueKey('nav-search-empty'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.search_off_outlined, color: pal.muted, size: 28),
          const SizedBox(height: 8),
          Text(
            context.tr('navSearchEmpty'),
            textAlign: TextAlign.center,
            style: TextStyle(color: pal.muted, fontWeight: FontWeight.w600, fontSize: 14),
          ),
          const SizedBox(height: 8),
          TextButton(
            key: const ValueKey('nav-search-reset'),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: _clearSearch,
            child: Text(context.tr('navSearchReset')),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildGroups(BuildContext context, List<AdminDest> dests) {
    final pal = context.pal;
    final selectedSection = widget.data.currentSection.sidebarSection;
    return [
      for (final g in AdminGroup.values)
        if (dests.any((d) => d.group == g)) ...[
          Padding(
            key: ValueKey('nav-group-${g.name}'),
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: Text(
              context.tr('grp_${g.name}'),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: pal.muted),
            ),
          ),
          for (final dest in dests.where((d) => d.group == g))
            ListTile(
              key: ValueKey('nav-${dest.id}'),
              minTileHeight: 48,
              leading: Icon(dest.icon),
              title: Text(context.pick(dest.labelAr, dest.labelEn), style: const TextStyle(fontWeight: FontWeight.w600)),
              trailing: dest.section == AdminSection.messages ? _buildMessagesBadge(context) : null,
              selected: selectedSection == dest.section,
              iconColor: pal.primary,
              textColor: pal.ink,
              selectedColor: pal.primary,
              selectedTileColor: pal.ornament.withValues(alpha: 0.22),
              shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(10))),
              onTap: () => _handleTileTap(dest.section),
            ),
        ],
    ];
  }

  Widget _buildMessagesBadge(BuildContext context) {
    final feed = widget.data.messagesFeed;
    return ListenableBuilder(
      key: ObjectKey(feed),
      listenable: feed,
      builder: (context, _) {
        if (feed.unreadCount <= 0) return const SizedBox.shrink();
        return KeyedSubtree(
          key: const ValueKey('nav-messages-badge'),
          child: PosterStatusBadge(label: feed.unreadBadgeLabel, tone: PosterBadgeTone.alert),
        );
      },
    );
  }
}
