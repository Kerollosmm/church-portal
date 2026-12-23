import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable, kIsWeb;
import 'package:flutter/semantics.dart' show SemanticsRole;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/content_ready.dart';
import '../../core/install_env.dart';
import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import 'apk_install_guide.dart' deferred as guide;
import '../../domain/app_update.dart';
import '../../domain/custom_content.dart' show BuiltInSections;
import '../../domain/features.dart';
import '../../domain/models.dart';
import '../../domain/rules.dart';
import '../../domain/time_format.dart';
import '../../state/providers.dart';
import 'balanced_text.dart';
import 'custom_section_widgets.dart' show BuiltInSectionPages;
import 'coptic_cross.dart';
import 'deferred_action.dart';
import 'golden.dart';
import 'landmarks.dart';
import 'poster_system.dart' show PosterSurfaceCard, PosterSurfaceVariant;
import 'responsive_grid.dart';

export 'balanced_text.dart';
export 'responsive_grid.dart';

/// Max width of page content (cards grid, text); wider screens centre it.
const double kMaxContentWidth = 1200;

/// Updates query parameters on the current route via `Router.neglect` +
/// `GoRouter.replace` without pushing a new browser history entry.
/// Null or empty values remove the key; existing params (e.g. `lang`) are kept.
void replaceRouteQueryParams(BuildContext context, Map<String, String?> updates) {
  final router = GoRouter.maybeOf(context);
  if (router == null) return;
  final current = router.routerDelegate.currentConfiguration.uri;
  final qp = Map<String, String>.from(current.queryParameters);
  for (final MapEntry(:key, :value) in updates.entries) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      qp.remove(key);
    } else {
      qp[key] = trimmed;
    }
  }
  final target = Uri(path: current.path, queryParameters: qp.isEmpty ? null : qp);
  if (current.path == target.path && current.query == target.query) return;
  Router.neglect(context, () => router.replace(target.toString()));
}

class _PageSectionScope extends InheritedWidget {
  final String sectionId;
  const _PageSectionScope({required this.sectionId, required super.child});
  static String? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PageSectionScope>()?.sectionId;
  @override
  bool updateShouldNotify(_PageSectionScope old) => old.sectionId != sectionId;
}

/// Scrollable page body: centred, width-capped content + footer. Each
/// section fades and rises in the first time it scrolls into view (static
/// under reduced motion) and persists revealed / section state across lazy
/// scroll unmounts via [PageStorage] (ADR-203).
class PageBody extends StatefulWidget {
  final List<Widget> children;
  final Widget? header;
  final double? cacheExtent;
  final bool eager;
  final double maxContentWidth;
  final ScrollViewKeyboardDismissBehavior keyboardDismissBehavior;
  const PageBody({
    super.key,
    required this.children,
    this.header,
    this.cacheExtent,
    this.eager = false,
    this.maxContentWidth = kMaxContentWidth,
    this.keyboardDismissBehavior = ScrollViewKeyboardDismissBehavior.onDrag,
  });

  @override
  State<PageBody> createState() => _PageBodyState();
}

class _PageBodyState extends State<PageBody> {
  final PageStorageBucket _fallbackBucket = PageStorageBucket();

  static Object _revealStorageKey(Widget child, int index) => child.key ?? ValueKey<int>(index);

  Widget _buildBodySliver(String? sid, double maxInnerWidth) {
    final children = widget.children;
    if (widget.eager) {
      return SliverToBoxAdapter(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxInnerWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < children.length; i++)
                  Reveal(storageKey: _revealStorageKey(children[i], i), child: children[i]),
                if (sid != null) BuiltInSectionPages(sectionId: sid),
              ],
            ),
          ),
        ),
      );
    }
    final itemCount = children.length + (sid != null ? 1 : 0);
    return SliverList.builder(
      itemCount: itemCount,
      itemBuilder: (context, index) {
        final Widget item = index < children.length
            ? Reveal(storageKey: _revealStorageKey(children[index], index), child: children[index])
            : BuiltInSectionPages(sectionId: sid!);
        return Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxInnerWidth),
            child: SizedBox(width: double.infinity, child: item),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.sizeOf(context).width < 600 ? 16.0 : 24.0;
    final h = widget.header;
    final sid = h is CustomizablePageHeader ? BuiltInSections.idForPageKey(h.pageKey) : null;
    final maxInnerWidth = widget.maxContentWidth - pad * 2;
    final scrollView = CustomScrollView(
      keyboardDismissBehavior: widget.keyboardDismissBehavior,
      scrollCacheExtent: widget.cacheExtent != null ? ScrollCacheExtent.pixels(widget.cacheExtent!) : null,
      slivers: [
        SliverMainLandmark(
          sliver: SliverMainAxisGroup(
            slivers: [
              if (h != null) SliverToBoxAdapter(child: h),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(pad, 20, pad, 32),
                sliver: _buildBodySliver(sid, maxInnerWidth),
              ),
            ],
          ),
        ),
        if (widget.eager)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Align(alignment: Alignment.bottomCenter, child: Footer()),
          )
        else
          SliverList.builder(
            itemCount: 1,
            itemBuilder: (_, _) => const Footer(),
          ),
      ],
    );
    final scoped = sid != null ? _PageSectionScope(sectionId: sid, child: scrollView) : scrollView;
    if (PageStorage.maybeOf(context) != null) return scoped;
    return PageStorage(bucket: _fallbackBucket, child: scoped);
  }
}

/// Standard inner-page header ("Golden hour"): the golden-hour painting of
/// the church in the clouds (slow drift + light rays, still under reduced
/// motion), a cream scrim, the calligraphic accent word above the heavy
/// maroon title, and the subtitle on a pill ribbon. Same anatomy on every
/// inner page. [portrait] (a saint's icon in a halo) and [backdrop] (e.g. the
/// Nile for saints) let detail pages vary it.
class PageHeader extends ConsumerWidget {
  final String title;
  final String? subtitle;
  final String? accent;

  /// Kept for API compatibility (section icons are not shown in the header).
  final IconData? icon;
  final Widget? portrait;
  final String backdrop;
  final DateTime? lastUpdated;
  final Widget? emblem;
  final bool compact;
  final bool embedded;
  const PageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.accent,
    this.portrait,
    this.backdrop = ArtAssets.heroWide,
    this.lastUpdated,
    this.emblem,
    this.compact = false,
    this.embedded = false,
  });

  Widget _buildCompactHeader(
    BuildContext context, {
    required bool wide,
    required bool phone,
    required double pad,
    required String sub,
  }) {
    final pal = context.pal;
    final poster = pal.poster;
    final dividerColor = (pal.dark ? pal.controlBorder : poster.goldBorder).withValues(alpha: 0.65);
    if (embedded) {
      return SizedBox(
        width: double.infinity,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (emblem != null) ...[
              emblem!,
              const SizedBox(height: 8),
            ] else if (icon != null) ...[
              _compactIconBox(pal, poster),
              const SizedBox(height: 8),
            ],
            Semantics(
              header: true,
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: displayStyle(
                  context,
                  size: wide ? 28 : (phone ? 24 : 26),
                  color: pal.primary,
                  height: 1.32,
                ),
              ),
            ),
            if (sub.isNotEmpty) ...[
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 540),
                child: Text(
                  sub,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: poster.parchmentMuted,
                    fontSize: 13.5,
                    height: 1.55,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Divider(height: 1, thickness: 1, color: dividerColor),
          ],
        ),
      );
    }
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: poster.parchmentSurface,
        border: Border(bottom: BorderSide(color: poster.goldBorder)),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
          child: Padding(
            padding: EdgeInsets.fromLTRB(pad, wide ? 18 : 14, pad, wide ? 16 : 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (emblem != null) ...[
                      emblem!,
                      const SizedBox(width: 10),
                    ] else if (icon != null) ...[
                      _compactIconBox(pal, poster),
                      const SizedBox(width: 10),
                    ],
                    Flexible(
                      child: Semantics(
                        header: true,
                        child: Text(
                          title,
                          textAlign: TextAlign.center,
                          style: displayStyle(
                            context,
                            size: wide ? 28 : (phone ? 22 : 24),
                            color: pal.primary,
                            height: 1.25,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                if (sub.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: Text(
                      sub,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: poster.parchmentMuted,
                        fontSize: 14.5,
                        height: 1.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _compactIconBox(OccasionColors pal, PosterColors poster) => Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: pal.primary.withValues(alpha: pal.dark ? 0.22 : 0.10),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: poster.goldBorder),
        ),
        child: Icon(icon, size: 20, color: pal.primary),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final w = MediaQuery.sizeOf(context).width;
    final wide = w >= 900;
    final phone = w < 600;
    final pad = phone ? 16.0 : (wide ? 40.0 : 24.0);
    final sub = subtitle?.trim() ?? '';
    if (compact) {
      return _buildCompactHeader(context, wide: wide, phone: phone, pad: pad, sub: sub);
    }
    final tint = ref.watch(featuresProvider.select((f) => f.heroSeasonTint));
    return Stack(
      children: [
        Positioned.fill(
          child: HeroStage(
            image: backdrop == ArtAssets.heroWide && phone ? ArtAssets.heroWideSmall : backdrop,
            alignment: backdrop == ArtAssets.heroWide ? const Alignment(0, -0.15) : Alignment.center,
            // Keep ambient motion & the labeled pause toggle strictly on the Home hero.
            motion: false,
            tint: tint,
            rays: backdrop == ArtAssets.heroWide ? 1 : 0.6,
          ),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: wide ? 268 : (phone ? 156 : 0)),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
              child: Padding(
                // Top room for the seal tab hanging from the app bar.
                padding: EdgeInsets.fromLTRB(pad, wide ? 48 : (phone ? 24 : 32), pad, wide ? 48 : (phone ? 16 : 24)),
                child: SizedBox(
                  width: double.infinity,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (portrait != null) ...[portrait!, const SizedBox(height: 14)],
                      TextScrim(
                        opacity: 0.90,
                        bleed: const EdgeInsets.symmetric(horizontal: 64, vertical: 44),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 10),
                          child: PosterHeading(title, accent: accent, size: wide ? 54 : (phone ? 34 : 44), glow: true),
                        ),
                      ),
                      if (sub.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 720),
                          child: TitleRibbon(sub),
                        ),
                      ],
                      if (lastUpdated != null) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                          decoration: BoxDecoration(
                            color: context.pal.poster.parchmentTranslucent,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: context.pal.poster.goldBorder),
                          ),
                          child: Text(
                            '${context.tr('lastUpdated')}: ${formatDateTime(lastUpdated!, arabic: context.isAr)}',
                            key: const Key('pageHeaderLastUpdated'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: context.pal.poster.parchmentInk,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              height: 1.4,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// [PageHeader] of a customizable public page ([CustomizablePages]): the
/// admin's title / subtitle for the current language
/// (`settings/features.pageHeaders.<pageKey>`) replace the built-in ones;
/// an empty override keeps the built-in text. The calligraphic accent word
/// is the page's own (`accent_<pageKey>`).
class CustomizablePageHeader extends ConsumerWidget {
  final String pageKey;
  final String title;
  final String? subtitle;
  final IconData? icon;
  final DateTime? lastUpdated;
  final Widget? emblem;
  final bool compact;
  final bool embedded;
  const CustomizablePageHeader({
    super.key,
    required this.pageKey,
    required this.title,
    this.subtitle,
    this.icon,
    this.lastUpdated,
    this.emblem,
    this.compact = false,
    this.embedded = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(featuresProvider.select((f) => f.pageHeader(pageKey)));
    // Current language only: the built-in title exists in both languages, so
    // an Arabic-only override never replaces the English title with Arabic.
    String own(String ar, String en) => (context.isAr ? ar : en).trim();
    final t = own(c.titleAr, c.titleEn);
    final st = own(c.subtitleAr, c.subtitleEn);
    return PageHeader(
      title: t.isNotEmpty ? t : title,
      subtitle: st.isNotEmpty ? st : subtitle,
      icon: icon,
      accent: context.trOrNull('accent_$pageKey'),
      lastUpdated: lastUpdated,
      emblem: emblem,
      compact: compact,
      embedded: embedded,
    );
  }
}

/// Optional admin intro note at the top of a customizable page (nothing
/// when `introAr` / `introEn` are empty).
class PageIntro extends ConsumerWidget {
  final String pageKey;
  const PageIntro({super.key, required this.pageKey});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(featuresProvider.select((f) => f.pageHeader(pageKey)));
    final text = context.pick(c.introAr.trim(), c.introEn.trim());
    if (text.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const Key('pageIntro'),
      padding: const EdgeInsets.only(bottom: 12),
      child: PosterSurfaceCard(
        variant: PosterSurfaceVariant.parchment,
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(child: Icon(Icons.campaign_outlined, color: context.pal.goldText)),
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: TextStyle(height: 1.75, color: context.pal.ink))),
          ],
        ),
      ),
    );
  }
}

/// Poster-style section title: optional calligraphic [accent] word above the
/// heavy title (primary colour), a soft sepia rule, then [trailing] (e.g. a
/// "see all" link) underneath. Centred like the posters.
class SectionTitle extends StatelessWidget {
  final String text;

  /// Kept for API compatibility (no section icons in the poster style).
  final IconData? icon;
  final Widget? trailing;
  final String? accent;
  final bool compact;
  const SectionTitle(this.text, {super.key, this.icon, this.trailing, this.accent, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final primary = context.pal.primary;
    return Padding(
      padding: EdgeInsets.only(top: compact ? 14 : (wide ? 44 : 30), bottom: compact ? 8 : 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (accent != null) ...[
            ExcludeSemantics(
              child: Text(accent!,
                  textAlign: TextAlign.center,
                  style: AppFonts.script(size: wide ? 30 : 24, height: 1.35, color: context.pal.script)),
            ),
            const SizedBox(height: 4),
          ],
          Semantics(
            header: true,
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: displayStyle(context, size: compact ? 20 : (wide ? 38 : 28), color: primary, height: 1.3),
            ),
          ),
          SizedBox(height: compact ? 6 : 8),
          ExcludeSemantics(
            child: Container(
              width: compact ? 96 : 148,
              height: 1.5,
              decoration: BoxDecoration(
                borderRadius: const BorderRadius.all(Radius.circular(99)),
                gradient: LinearGradient(colors: [
                  context.pal.poster.gold.withValues(alpha: 0),
                  context.pal.poster.gold.withValues(alpha: context.pal.dark ? 0.85 : 0.72),
                  context.pal.poster.gold.withValues(alpha: 0),
                ]),
              ),
            ),
          ),
          if (trailing != null) Padding(padding: const EdgeInsets.only(top: 4), child: trailing!),
        ],
      ),
    );
  }
}

/// Pulsing grey block used for loading skeletons.
class SkeletonBox extends StatefulWidget {
  final double height;
  final double? width;
  final double radius;
  const SkeletonBox({super.key, this.height = 16, this.width, this.radius = 10});

  @override
  State<SkeletonBox> createState() => _SkeletonBoxState();
}

class _SkeletonBoxState extends State<SkeletonBox> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  final _waiter = ContentReadyWaiter();
  bool _static = false;

  void _sync({bool rebuild = false}) {
    final suppressed = mobileMotionSuppressed(context);
    final waitForSignal = ContentReady.isWeb && !ContentReady.signalled;
    final nextStatic = suppressed || waitForSignal;
    if (nextStatic) {
      if (_c.isAnimating) _c.stop();
      if (!suppressed && waitForSignal) {
        _waiter.waitOnce(
          () => ContentReady.whenSignalled,
          isMounted: () => mounted,
          onReady: () => _sync(rebuild: true),
        );
      }
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
    if (rebuild && nextStatic != _static) {
      setState(() => _static = nextStatic);
    } else {
      _static = nextStatic;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Widget _box(Color? color) => Container(
        height: widget.height,
        width: widget.width,
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(widget.radius)),
      );

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: _static
            ? _box(context.pal.surfaceAlt)
            : AnimatedBuilder(
                animation: _c,
                builder: (_, _) => _box(Color.lerp(context.pal.surfaceAlt, context.pal.surface, _c.value)),
              ),
      );
}

/// Progress spinner that stays static on web while `#splash` covers the
/// screen (`!ContentReady.signalled`), switching to indeterminate spin
/// once `ContentReady.whenSignalled` resolves (ADR-129).
class BootSafeSpinner extends StatefulWidget {
  final Key? spinnerKey;
  const BootSafeSpinner({super.key, this.spinnerKey});

  @override
  State<BootSafeSpinner> createState() => _BootSafeSpinnerState();
}

class _BootSafeSpinnerState extends State<BootSafeSpinner> {
  final _waiter = ContentReadyWaiter();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ContentReady.isWeb && !ContentReady.signalled) {
      _waiter.waitOnce(
        () => ContentReady.whenSignalled,
        isMounted: () => mounted,
        onReady: () => setState(() {}),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final waiting = ContentReady.isWeb && !ContentReady.signalled;
    final indicator = CircularProgressIndicator(
      key: widget.spinnerKey,
      value: waiting ? 0.75 : null,
      semanticsValue: waiting ? '' : null,
    );
    if (!waiting) return indicator;
    return Semantics(
      role: SemanticsRole.loadingSpinner,
      child: ExcludeSemantics(child: indicator),
    );
  }
}

/// A list of card-shaped skeletons.
class SkeletonList extends StatelessWidget {
  final int count;
  final double itemHeight;
  const SkeletonList({super.key, this.count = 3, this.itemHeight = 96});

  @override
  Widget build(BuildContext context) =>
      ResponsiveGrid(children: List.generate(count, (_) => SkeletonBox(height: itemHeight, radius: 16)));
}

class EmptyState extends StatelessWidget {
  final String? message;
  final IconData icon;

  /// Optional second line under [message] (e.g. «الموسم القادم: …», ADR-055).
  final String? detail;

  /// Optional recovery action button rendered below [message] / [detail] (ADR-172).
  final Widget? action;
  const EmptyState({super.key, this.message, this.icon = Icons.inbox_outlined, this.detail, this.action});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 28),
    child: Column(
      children: [
        Icon(icon, size: 44, color: context.pal.muted.withValues(alpha: 0.6)),
        const SizedBox(height: 8),
        Text(
          message ?? context.tr('noItems'),
          textAlign: TextAlign.center,
          style: TextStyle(color: context.pal.muted),
        ),
        if (detail != null) ...[
          const SizedBox(height: 6),
          Text(
            detail!,
            key: const Key('emptyStateDetail'),
            textAlign: TextAlign.center,
            style: TextStyle(color: context.pal.primary, fontWeight: FontWeight.w700),
          ),
        ],
        if (action != null) ...[
          const SizedBox(height: 12),
          action!,
        ],
      ],
    ),
  );
}

class ErrorState extends StatelessWidget {
  final VoidCallback? onRetry;
  const ErrorState({super.key, this.onRetry});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 28),
    child: Column(
      children: [
        Icon(Icons.cloud_off_rounded, size: 44, color: context.pal.alert),
        const SizedBox(height: 8),
        Text(context.tr('loadError'), style: TextStyle(color: context.pal.alert)),
        if (onRetry != null)
          TextButton.icon(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: Text(context.tr('retry')),
          ),
      ],
    ),
  );
}

/// "Page not found" (404) with themed icon, explanation, search link, and
/// feature-gated shortcuts to enabled sections.
class NotFoundPage extends ConsumerWidget {
  const NotFoundPage({super.key});

  static const _shortcuts = <(String path, String labelKey, IconData icon)>[
    ('/mass-schedule', 'massSchedule', Icons.access_time_filled_rounded),
    ('/readings', 'readings', Icons.menu_book_rounded),
    ('/church-education', 'education', Icons.school_rounded),
    ('/contact', 'contact', Icons.call_rounded),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final features = ref.watch(featuresProvider);
    final pal = context.pal;
    final shortcuts = [for (final s in _shortcuts) if (features.routeEnabled(s.$1)) s];
    return PageBody(children: [
      const SizedBox(height: 24),
      Center(
        child: Stack(
          alignment: Alignment.center,
          children: [
            ExcludeSemantics(
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Text(
                  '404',
                  key: const Key('notFoundWatermark'),
                  style: displayStyle(
                    context,
                    size: 128,
                    color: pal.primary.withValues(alpha: 0.08),
                    height: 1.0,
                  ).copyWith(fontWeight: FontWeight.w900),
                ),
              ),
            ),
            Icon(Icons.explore_off_rounded, size: 76, color: pal.primary),
          ],
        ),
      ),
      const SizedBox(height: 8),
      Text(
        context.tr('notFound'),
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.titleLarge?.copyWith(color: pal.primary, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 8),
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Text(
            context.tr('notFoundDesc'),
            key: const Key('notFoundDesc'),
            textAlign: TextAlign.center,
            style: TextStyle(color: pal.muted, height: 1.5),
          ),
        ),
      ),
      const SizedBox(height: 20),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        alignment: WrapAlignment.center,
        children: [
          FilledButton.icon(
            key: const Key('notFoundHomeButton'),
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => context.go('/'),
            icon: const Icon(Icons.home_rounded),
            label: Text(context.tr('backHome')),
          ),
          if (features.routeEnabled('/search'))
            OutlinedButton.icon(
              key: const Key('notFoundSearchButton'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => context.go('/search'),
              icon: const Icon(Icons.search_rounded),
              label: Text(context.tr('search')),
            ),
        ],
      ),
      if (shortcuts.isNotEmpty) ...[
        const SizedBox(height: 20),
        Wrap(
          key: const Key('notFoundShortcuts'),
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            for (final (path, labelKey, icon) in shortcuts)
              OutlinedButton.icon(
                key: ValueKey('notFoundShortcut-$labelKey'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  foregroundColor: pal.primary,
                ),
                icon: Icon(icon, size: 18),
                label: Text(context.tr(labelKey)),
                onPressed: () => context.go(path),
              ),
          ],
        ),
      ],
    ]);
  }
}

/// Loading / non-empty state of custom pages linked to built-in section [sid].
({bool waiting, bool hasPages}) linkedBuiltInState(WidgetRef ref, String? sid) {
  if (sid == null || !ref.watch(featuresProvider.select((f) => f.enabled(Sections.customPages)))) {
    return (waiting: false, hasPages: false);
  }
  final pagesAsync = ref.watch(customPagesProvider);
  final pages = pagesAsync.value;
  // Check !hasError alongside isLoading: Riverpod 3 keeps isLoading true
  // during automatic retry backoff on AsyncError.
  if (pages == null) return (waiting: pagesAsync.isLoading && !pagesAsync.hasError, hasPages: false);
  final hasScheduled = pages.any((p) => p.startsAt != null || p.endsAt != null);
  final now = hasScheduled ? ref.watch(customPagesScheduleNowProvider) : null;
  return (waiting: false, hasPages: BuiltInSections.isNonEmpty(sid, pages, now: now));
}

/// Renders an AsyncValue with skeleton / error / empty states.
class AsyncSection<T> extends ConsumerWidget {
  final ProviderListenable<AsyncValue<T>> provider;
  final ProviderOrFamily? retry;
  final Widget Function(BuildContext context, T data) builder;
  final Widget? loading;
  final Widget? header;
  final bool Function(T data)? isEmpty;
  final String? emptyMessage;
  final bool suppressEmptyWithLinkedPages;

  const AsyncSection({
    super.key,
    required this.provider,
    required this.builder,
    this.retry,
    this.loading,
    this.header,
    this.isEmpty,
    this.emptyMessage,
    this.suppressEmptyWithLinkedPages = true,
  });

  Widget _withHeader(Widget child) => header == null
      ? child
      : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [header!, child]);

  ({bool waiting, bool hasPages}) _linkedState(BuildContext context, WidgetRef ref) =>
      suppressEmptyWithLinkedPages
          ? linkedBuiltInState(ref, _PageSectionScope.of(context))
          : (waiting: false, hasPages: false);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(provider);
    return v.when(
      skipLoadingOnReload: true,
      data: (d) {
        if (isEmpty?.call(d) ?? false) {
          final linked = _linkedState(context, ref);
          if (linked.waiting) return loading ?? const SkeletonList();
          if (linked.hasPages) return const SizedBox.shrink();
          return _withHeader(EmptyState(message: emptyMessage));
        }
        return _withHeader(builder(context, d));
      },
      loading: () {
        final skeleton = loading ?? const SkeletonList();
        final linked = _linkedState(context, ref);
        return header != null && !linked.waiting && !linked.hasPages ? _withHeader(skeleton) : skeleton;
      },
      error: (e, _) => _withHeader(ErrorState(onRetry: retry == null ? null : () => ref.invalidate(retry!))),
    );
  }
}

class Pill extends StatelessWidget {
  final String text;
  /// null = the theme's success green.
  final Color? color;
  final IconData? icon;

  /// Lines before the label is ellipsized (null = wrap freely, for labels
  /// that list content shown nowhere else, e.g. the active seasons).
  final int? maxLines;

  /// When the label wraps, keep its lines about the same length instead of
  /// leaving a word or two alone on the last one (ADR-054, sims r3 P5: the
  /// Nayrouz name left «ش)» alone). Same number of lines, narrower box.
  final bool balanced;
  const Pill(this.text, {super.key, this.color, this.icon, this.maxLines = 2, this.balanced = false});

  @override
  Widget build(BuildContext context) {
    // The tint sits on a panel or on the page: the label keeps 4.5:1 on both
    // (a status green is lightened on a dark theme).
    final pal = context.pal;
    final color = this.color ?? pal.success;
    final fg = pal.pillForeground(color);
    return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
    decoration: pal.pillDecoration(color),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[ExcludeSemantics(child: Icon(icon, size: 14, color: fg)), const SizedBox(width: 4)],
        // Long labels (e.g. several active seasons) wrap/ellipsize instead
        // of overflowing narrow cards.
        Flexible(
          child: balanced
              ? BalancedText(text,
                  maxLines: maxLines, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 12))
              : Text(
                  text,
                  maxLines: maxLines,
                  overflow: maxLines == null ? null : TextOverflow.ellipsis,
                  style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 12),
                ),
        ),
      ],
    ),
  );
  }
}

class IconLine extends StatelessWidget {
  final IconData icon;
  final String text;
  final TextStyle? style;
  final Color? iconColor;
  const IconLine(this.icon, this.text, {super.key, this.style, this.iconColor});

  @override
  Widget build(BuildContext context) {
    if (text.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Icon(icon, size: 16, color: iconColor ?? context.pal.muted),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(text, style: style ?? TextStyle(color: context.pal.ink, height: 1.4)),
          ),
        ],
      ),
    );
  }
}

/// Single-line time range using Western digits: "\u206706:30 ص – 08:30 ص\u2069"
/// in Arabic and "\u206606:30 AM – 08:30 AM\u2069" in English (Phase 6 Q2).
class TimeRangeText extends StatelessWidget {
  final String start, end;
  final bool large;
  final Color? color;
  final bool arabicIndic;
  const TimeRangeText(this.start, this.end, {super.key, this.large = false, this.color, this.arabicIndic = false});

  @override
  Widget build(BuildContext context) {
    // No time set: nothing (no empty line reserving space).
    if (start.trim().isEmpty) return const SizedBox.shrink();
    final ar = context.isAr;
    final raw = ar ? formatRangeArabic(start, end) : formatRangeLatin(start, end);
    final formatted = (ar && arabicIndic) ? toArabicDigits(raw) : raw;
    final text = formatted.isEmpty ? '' : (ar ? '\u2067$formatted\u2069' : '\u2066$formatted\u2069');
    return Text(
      text,
      textDirection: ar ? TextDirection.rtl : TextDirection.ltr,
      style: displayStyle(context, size: large ? 28 : 21, color: color ?? context.pal.primary, height: 1.3),
    );
  }
}

String weekdayLabel(BuildContext context, int? wd) => weekdayName(wd, arabic: context.isAr);

/// Localised digits for small numbers in running text.
String localDigits(BuildContext context, String s) => context.isAr ? toArabicDigits(s) : s;

/// Converts ASCII digits to Arabic-Indic in Arabic prose while preserving URLs
/// and email addresses.
String localProseDigits(BuildContext context, String s) => context.isAr ? localizeArabicDisplayDigits(s) : s;

/// Site footer (FR-G-04): church name and address, quick phone numbers,
/// official social icons, quick links and an optional admin note, each
/// switchable in `settings/features.footer` (and hidden with its section).
/// "Golden hour": a warm panel over the church in the mist, then the
/// posters' signature line with the Facebook / WhatsApp icons.
/// Preloads the deferred install-guide chunk outside `FakeAsync` test zones
/// so Dart VM deferred loading completes reliably across widget tests.
@visibleForTesting
Future<void> preloadInstallGuideForTest() => guide.loadLibrary();

Future<void> _loadInstallGuide(
  BuildContext context,
  Future<void> Function(BuildContext) show, {
  void Function(bool loading)? onLoadingChanged,
  DeferredActionHandle? handle,
}) =>
    runDeferredAction(
      context: context,
      loadLibrary: guide.loadLibrary,
      source: 'apk_install_guide',
      onLoadingChanged: onLoadingChanged,
      handle: handle,
      guardKey: handle ?? 'apk_install_guide',
      onLoaded: () => show(context),
    );

/// Opens the appropriate deferred install sheet or APK download for the
/// permanent «حمّل التطبيق» entry in the Footer and drawer.
Future<void> launchInstallEntry(
  BuildContext context,
  InstallEnv env,
  InstallSettings settings, {
  UpdateManifest? releaseManifest,
  void Function(bool loading)? onLoadingChanged,
  DeferredActionHandle? handle,
}) async {
  final osInfo = detectInstallOs(
    userAgent: env.userAgent,
    platform: env.platform,
    maxTouchPoints: env.maxTouchPoints,
  );
  final action = resolveInstallEntryAction(
    os: osInfo.os,
    androidUrl: settings.androidUrl,
    hasPrompt: env.hasDeferredPrompt,
    inAppBrowser: osInfo.inAppBrowser,
  );
  switch (action) {
    case InstallAction.apk:
      final arm64 = releaseManifest != null ? releaseApkForAbi(releaseManifest, kArm64Abi) : null;
      final arm32 = releaseManifest != null ? releaseApkForAbi(releaseManifest, kArm32Abi) : null;
      final mainUrl = arm64?.url ?? settings.androidUrl;
      final olderUrl = arm32?.url ?? settings.androidUrl32;
      final mainSizeMb = arm64 != null ? releaseApkSizeMb(arm64.size) : 0.0;
      final olderSizeMb = arm32 != null ? releaseApkSizeMb(arm32.size) : 0.0;
      openUrl(resolveInstallUrl(mainUrl, Uri.base));
      final hasOlder = olderUrl.trim().isNotEmpty;
      await _loadInstallGuide(
        context,
        (c) => guide.showApkInstallGuide(
          c,
          apkSizeMb: mainSizeMb > 0 ? mainSizeMb : null,
          olderApkSizeMb: hasOlder && olderSizeMb > 0 ? olderSizeMb : null,
          onDownloadOlder: hasOlder ? () => openUrl(resolveInstallUrl(olderUrl, Uri.base)) : null,
        ),
        onLoadingChanged: onLoadingChanged,
        handle: handle,
      );
    case InstallAction.pwaPrompt:
      final shown = await env.promptInstall();
      if (!shown && context.mounted) {
        await _loadInstallGuide(
          context,
          (c) => (osInfo.os == InstallOs.desktop || osInfo.os == InstallOs.other)
              ? guide.showDesktopInstallSteps(c)
              : guide.showAndroidInstallSteps(c),
          onLoadingChanged: onLoadingChanged,
          handle: handle,
        );
      }
    case InstallAction.androidSteps:
      await _loadInstallGuide(
        context,
        (c) => guide.showAndroidInstallSteps(c),
        onLoadingChanged: onLoadingChanged,
        handle: handle,
      );
    case InstallAction.iosSteps:
      await _loadInstallGuide(
        context,
        (c) => guide.showIosInstallSteps(c),
        onLoadingChanged: onLoadingChanged,
        handle: handle,
      );
    case InstallAction.inAppBrowserSteps:
      await _loadInstallGuide(
        context,
        (c) => guide.showInAppBrowserInstallSteps(c, os: osInfo.os),
        onLoadingChanged: onLoadingChanged,
        handle: handle,
      );
    case InstallAction.desktopSteps:
    case InstallAction.none:
      await _loadInstallGuide(
        context,
        (c) => guide.showDesktopInstallSteps(c),
        onLoadingChanged: onLoadingChanged,
        handle: handle,
      );
  }
}

class Footer extends ConsumerStatefulWidget {
  final bool? isWeb;
  const Footer({super.key, this.isWeb});

  @override
  ConsumerState<Footer> createState() => _FooterState();
}

class _FooterState extends ConsumerState<Footer> {
  final _installActionHandle = DeferredActionHandle();
  bool _loadingInstall = false;
  void Function()? _unlistenInstall;

  @override
  void initState() {
    super.initState();
    _unlistenInstall = ref.read(installEnvProvider).listenInstallChanges(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _installActionHandle.dispose();
    _unlistenInstall?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).value;
    final servingSeed = ref.watch(repositoryProvider).servingSeed;
    final year = DateTime.now().year;
    final features = ref.watch(featuresProvider);
    final installEnv = ref.watch(installEnvProvider);
    final installSettings = ref.watch(installSettingsProvider);
    final showInstall = shouldShowInstallEntry(
      settings: installSettings,
      isStandalone: installEnv.isStandalone,
      installedEventReceived: installEnv.installedEventReceived,
      isWeb: widget.isWeb ?? kIsWeb,
    );
    // Until settings/features arrives the defaults are "everything on": wait
    // before showing phones / social links an admin may have switched off.
    final ready = ref.watch(featuresReadyProvider);
    final footer = features.footer;
    final primary = context.pal.primary;
    final links = <(String, String)>[
      ('massSchedule', '/mass-schedule'),
      ('readings', '/readings'),
      ('news', '/news'),
      ('education', '/church-education'),
      ('donations', '/donations'),
      ('contact', '/contact'),
      if (features.pushSettings.enabled) ('notifications', '/notifications'),
      // Only offer routes whose section switches are enabled.
      // have arrived (same rule as the Services menu, app_shell.dart).
    ].where((l) => features.routeEnabled(l.$2)).toList();
    final phones = ready && s != null && footer.showPhones && features.enabled(Sections.contactInfo)
        ? s.phones.where((p) => p.number.trim().isNotEmpty).toList()
        : const <PhoneEntry>[];
    final socialsOn = ready && s != null && footer.showSocials && features.enabled(Sections.socials);
    final socials = <(String, IconData, String, VoidCallback)>[
      if (socialsOn) ...[
        if (s.whatsappChannel.isNotEmpty)
          ('whatsappChannel', Icons.campaign_rounded, context.tr('whatsappChannel'), () => openUrl(s.whatsappChannel)),
        if (s.whatsapp.isNotEmpty)
          ('whatsapp', Icons.chat_rounded, context.tr('whatsapp'), () => openWhatsApp(s.whatsapp)),
        if (s.facebook.isNotEmpty) ('facebook', Icons.facebook, context.tr('facebook'), () => openUrl(s.facebook)),
        if (s.youtube.isNotEmpty) ('youtube', Icons.live_tv_rounded, context.tr('youtube'), () => openUrl(s.youtube)),
        if (s.instagram.isNotEmpty)
          ('instagram', Icons.photo_camera_rounded, context.tr('instagram'), () => openUrl(s.instagram)),
      ],
    ];
    // The signature line carries Facebook and WhatsApp (as on the posters).
    final sigIcons = <(String, IconData, String, VoidCallback)>[
      if (socialsOn) ...[
        if (s.facebook.isNotEmpty) ('facebook', Icons.facebook, context.tr('facebook'), () => openUrl(s.facebook)),
        if (s.whatsappChannel.isNotEmpty)
          ('whatsapp', Icons.chat_rounded, context.tr('whatsappChannel'), () => openUrl(s.whatsappChannel))
        else if (s.whatsapp.isNotEmpty)
          ('whatsapp', Icons.chat_rounded, context.tr('whatsapp'), () => openWhatsApp(s.whatsapp)),
      ],
    ];
    final note = context.pick(footer.noteAr.trim(), footer.noteEn.trim());
    final screen = MediaQuery.sizeOf(context).width;
    final side = screen > kMaxContentWidth ? (screen - kMaxContentWidth) / 2 : 0.0;
    final wide = screen >= 900;
    final pad = screen < 600 ? 16.0 : (wide ? 40.0 : 24.0);
    final heading = displayStyle(context, size: 19, color: primary, height: 1.4);
    final name = s == null ? context.tr('appName') : context.pick(s.nameAr, s.nameEn);

    final identity = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const ChurchSeal(size: 56),
            const SizedBox(width: 12),
            Expanded(
              child: MergeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: displayStyle(context, size: 18, color: primary, height: 1.45)),
                    Text(context.tr('denomination'), style: TextStyle(color: context.pal.goldText, fontSize: 13)),
                    if (s != null && features.enabled(Sections.contactInfo))
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          context.pick(s.addressAr, s.addressEn),
                          style: TextStyle(color: context.pal.muted, fontSize: 13, height: 1.6),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (socials.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final x in socials)
                  SizedBox.square(
                    dimension: 48,
                    child: IconButton(
                      key: Key('footerSocial-${x.$1}'),
                      tooltip: x.$3,
                      onPressed: x.$4,
                      // minimumSize (not `constraints`): keeps the intrinsic height
                      // equal to the laid-out 48 dp inside SliverFillRemaining.
                      style: IconButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        tapTargetSize: MaterialTapTargetSize.padded,
                        backgroundColor: context.pal.bar,
                      ),
                      icon: Icon(x.$2, color: context.pal.onBarAccent, size: 20),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );

    final contact = phones.isEmpty
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(context.tr('getInTouch'), style: heading),
              const SizedBox(height: 4),
              Semantics(
                container: true,
                label: context.tr('footerPhones'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final p in phones)
                      // Minimum 48 dp rows that grow cleanly at 200% text scale.
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: TextButton.icon(
                          key: Key('footerPhone-${p.number.trim()}'),
                          onPressed: () => callPhone(p.number),
                          style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)),
                          icon: Icon(Icons.call, size: 18, color: primary),
                          label: Text(
                            p.number.trim(),
                            // Digits read left-to-right in Arabic too.
                            textDirection: TextDirection.ltr,
                            semanticsLabel:
                                '${context.tr('call')} ${context.pick(p.labelAr, p.labelEn)} ${p.number.trim()}'.trim(),
                            style: TextStyle(
                              color: context.pal.ink,
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );

    final quick = !(footer.showQuickLinks && (links.isNotEmpty || showInstall))
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(context.tr('quickLinks'), style: heading),
              const SizedBox(height: 4),
              Builder(
                builder: (context) {
                  final buttons = [
                    for (final l in links)
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: TextButton(
                          onPressed: () => context.go(l.$2),
                          style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)),
                          child: Text(
                            context.tr(l.$1),
                            style: TextStyle(color: context.pal.ink, fontWeight: FontWeight.w400),
                          ),
                        ),
                      ),
                    if (showInstall)
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: TextButton.icon(
                          key: const Key('footerInstallApp'),
                          onPressed: () {
                            if (_loadingInstall) return;
                            final releaseManifest = ref.exists(appReleaseManifestProvider)
                                ? ref.read(appReleaseManifestProvider).value
                                : null;
                            launchInstallEntry(
                              context,
                              installEnv,
                              installSettings,
                              releaseManifest: releaseManifest,
                              handle: _installActionHandle,
                              onLoadingChanged: (loading) {
                                if (mounted) setState(() => _loadingInstall = loading);
                              },
                            );
                          },
                          style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)),
                          icon: _loadingInstall
                              ? DeferredActionSpinner(color: primary)
                              : Icon(Icons.download_for_offline_outlined, size: 18, color: primary),
                          label: Text(
                            context.tr('installAppLink'),
                            style: TextStyle(color: context.pal.ink, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                  ];
                  // A Column on wide screens (Wrap's vertical intrinsic height is
                  // unreliable inside SliverFillRemaining), a Wrap on phones.
                  return wide
                      ? Column(
                          key: const Key('footerQuickLinks'),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: buttons,
                        )
                      : Wrap(key: const Key('footerQuickLinks'), spacing: 4, runSpacing: 4, children: buttons);
                },
              ),
            ],
          );

    final columns = <Widget>[identity, ?contact, ?quick];
    final signature = Text(
      context.tr('footerSignature'),
      key: const Key('footerSignature'),
      textAlign: TextAlign.center,
      style: displayStyle(context, size: wide ? 20 : 17, color: context.pal.primaryDeep, height: 1.5),
    );
    final sigButtons = [
      for (final x in sigIcons)
        SizedBox.square(
          dimension: 48,
          child: IconButton(
            key: Key('footerSig-${x.$1}'),
            tooltip: x.$3,
            onPressed: x.$4,
            style: IconButton.styleFrom(
              minimumSize: const Size(48, 48),
              tapTargetSize: MaterialTapTargetSize.padded,
              backgroundColor: context.pal.bar,
            ),
            icon: Icon(x.$2, color: context.pal.onBar, size: 18),
          ),
        ),
    ];

    return FooterLandmark(
      child: Stack(
      key: const Key('footerStage'),
      children: [
        // The church in the mist behind the footer (decorative, positioned:
        // ignored by the intrinsic height SliverFillRemaining measures).
        Positioned.fill(
          child: ExcludeSemantics(
            child: Stack(
              fit: StackFit.expand,
              children: [
                sceneArt(
                  context,
                  Image.asset(
                    wide ? ArtAssets.heroWide : ArtAssets.heroWideSmall,
                    fit: BoxFit.cover,
                    alignment: const Alignment(0, 0.75),
                    cacheWidth: heroCacheWidth(context, wide ? ArtAssets.heroWide : ArtAssets.heroWideSmall),
                  ),
                ),
                DecoratedBox(
                  key: const Key('footerTopFade'),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [context.pal.background, context.pal.background.withValues(alpha: 0)],
                      stops: const [0.05, 0.5],
                    ),
                  ),
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: 2,
                  child: DecoratedBox(
                    key: const Key('footerGoldRule'),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: AlignmentDirectional.centerStart,
                        end: AlignmentDirectional.centerEnd,
                        colors: [
                          context.pal.poster.gold.withValues(alpha: 0.0),
                          context.pal.poster.goldDeep.withValues(alpha: 0.35),
                          context.pal.poster.gold.withValues(alpha: 0.65),
                          context.pal.poster.goldDeep.withValues(alpha: 0.35),
                          context.pal.poster.gold.withValues(alpha: 0.0),
                        ],
                        stops: const [0.06, 0.28, 0.5, 0.72, 0.94],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        // Centred by padding, not ConstrainedBox(maxWidth): the footer sits in
        // SliverFillRemaining, which sizes it from its intrinsic height, and
        // ConstrainedBox would measure that at the full (wider) width.
        Padding(
          padding: EdgeInsets.symmetric(horizontal: side),
          child: Padding(
            padding: EdgeInsets.fromLTRB(pad, wide ? 80 : 56, pad, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  key: const Key('footerPanel'),
                  padding: EdgeInsets.all(wide ? 28 : 18),
                  decoration: BoxDecoration(
                    color: context.pal.panel,
                    borderRadius: BorderRadius.circular(kPosterRadius),
                    border: Border.all(
                      color: context.pal.poster.goldBorder.withValues(alpha: 0.55),
                      width: kPosterBorderWidth,
                    ),
                    boxShadow: context.pal.panelShadow,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (wide)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var i = 0; i < columns.length; i++) ...[
                              if (i > 0) const SizedBox(width: 32),
                              Expanded(flex: i == 0 ? 13 : 10, child: columns[i]),
                            ],
                          ],
                        )
                      else
                        for (var i = 0; i < columns.length; i++) ...[if (i > 0) const SizedBox(height: 18), columns[i]],
                      if (note.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: Text(
                            note,
                            key: const Key('footerNote'),
                            style: TextStyle(color: context.pal.muted, fontSize: 13, height: 1.6),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                // The posters' signature line and the legal line, on a soft
                // cream band (text never sits on the bare painting).
                Container(
                  key: const Key('footerSignatureBand'),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  decoration: BoxDecoration(
                    color: context.pal.background.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (wide)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            for (var i = 0; i < sigButtons.length; i++) ...[
                              if (i > 0) const SizedBox(width: 8),
                              sigButtons[i],
                            ],
                            if (sigButtons.isNotEmpty) const SizedBox(width: 10),
                            Flexible(child: signature),
                          ],
                        )
                      else ...[
                        if (sigButtons.isNotEmpty) ...[
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              for (var i = 0; i < sigButtons.length; i++) ...[
                                if (i > 0) const SizedBox(width: 8),
                                sigButtons[i],
                              ],
                            ],
                          ),
                          const SizedBox(height: 6),
                        ],
                        MergeSemantics(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              signature,
                              const SizedBox(height: 2),
                              Text(
                                '© ${localDigits(context, '$year')} — ${context.tr('rights')}',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: context.pal.muted, fontSize: 12.5),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (wide) ...[
                        const SizedBox(height: 2),
                        Text(
                          '© ${localDigits(context, '$year')} — ${context.tr('rights')}',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: context.pal.muted, fontSize: 12.5),
                        ),
                      ],
                      SteadySeedNote(
                        servingSeed: servingSeed,
                        // Live Firestore: only a lasting fallback is worth a
                        // note (a stream briefly on the seed during a cold
                        // start made it flash for 1-2 s, PR #30 live check).
                        delay: ref.watch(repositoryProvider).isLive ? SteadySeedNote.liveDelay : Duration.zero,
                        child: Text(
                          context.tr('offlineData'),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: context.pal.muted, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
    );
  }
}

/// Shows [child] once [servingSeed] has stayed true for [delay] (ADR-039:
/// the footer's "bundled content" note no longer flashes while a stream
/// sits on the seed for a second or two during a cold start).
class SteadySeedNote extends StatefulWidget {
  final ValueListenable<bool> servingSeed;
  final Duration delay;
  final Widget child;
  const SteadySeedNote({super.key, required this.servingSeed, required this.delay, required this.child});

  static const liveDelay = Duration(seconds: 4);

  @override
  State<SteadySeedNote> createState() => _SteadySeedNoteState();
}

class _SteadySeedNoteState extends State<SteadySeedNote> {
  Timer? _timer;
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    widget.servingSeed.addListener(_update);
    _update();
  }

  @override
  void didUpdateWidget(covariant SteadySeedNote old) {
    super.didUpdateWidget(old);
    if (old.servingSeed != widget.servingSeed) {
      old.servingSeed.removeListener(_update);
      widget.servingSeed.addListener(_update);
      _update();
    }
  }

  void _update() {
    final on = widget.servingSeed.value;
    if (!on) {
      _timer?.cancel();
      _timer = null;
      if (_shown && mounted) setState(() => _shown = false);
      return;
    }
    if (_shown || _timer != null) return;
    if (widget.delay == Duration.zero) {
      if (mounted) setState(() => _shown = true);
      return;
    }
    _timer = Timer(widget.delay, () {
      _timer = null;
      if (mounted && widget.servingSeed.value) setState(() => _shown = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.servingSeed.removeListener(_update);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _shown ? widget.child : const SizedBox.shrink();
}
