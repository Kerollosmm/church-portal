import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/custom_content.dart'
    show BuiltInSections, CustomPage, PagePlacements, customLinkTargets, isInternalAppLink, isPageParentVisible, resolvePublicLink;
import '../../domain/features.dart';
import '../../domain/image_style.dart' show ImageStyles;
import '../../domain/models.dart';
import '../../state/providers.dart';
import 'common.dart' show localDigits, localProseDigits;
import 'share_helpers.dart' show actionSemanticLabel;
import 'styled_image.dart';

const _kCollapsedAlerts = 2;

bool _needsCustomParentCategories(FeatureSettings features, List<CustomPage>? pages) {
  if (pages == null || !features.enabled(Sections.customSections)) return false;
  return pages.any((CustomPage p) {
    if (p.effectivePlacement != PagePlacements.section) return false;
    final cid = p.categoryId.trim();
    return cid.isNotEmpty && BuiltInSections.pathFor(cid) == null;
  });
}

/// Conditionally watches [customPagesProvider] and
/// [publicNonEmptyCategoriesProvider] only when [rawLinks] contains a canonical
/// `/page/` or `/section/` target and the corresponding section toggle is
/// enabled. Returns `null` for each set when not needed or while loading
/// (preserving optimistic non-flickering behavior).
({Set<String>? pageSlugs, Set<String>? categorySlugs}) watchCustomLinkSlugs(
  WidgetRef ref,
  FeatureSettings features,
  Iterable<String?> rawLinks,
) {
  final needs = customLinkTargets(rawLinks);
  final pages = needs.pages && features.enabled(Sections.customPages)
      ? ref.watch(customPagesProvider).value
      : null;
  final categories = needs.categories && features.enabled(Sections.customSections)
      ? ref.watch(publicNonEmptyCategoriesProvider).value
      : null;
  final parentCategories = _needsCustomParentCategories(features, pages)
      ? ref.watch(categoriesProvider).value
      : null;
  return (
    pageSlugs: pages == null
        ? null
        : {
            for (final p in pages)
              if (isPageParentVisible(p, features: features, categories: parentCategories)) p.slug,
          },
    categorySlugs: categories == null ? null : {for (final c in categories) c.slug},
  );
}

bool _hasTopCover(Alert a, FeatureSettings f) =>
    f.showImages && a.image != null && f.imageStyleFor('alerts', a.imageStyle) != ImageStyles.avatar;

/// Urgent alert banner — renders nothing unless an alert is visible now.
/// Shows the two highest-priority alerts, with a toggle for the rest.
class AlertBanner extends ConsumerStatefulWidget {
  const AlertBanner({super.key});

  @override
  ConsumerState<AlertBanner> createState() => _AlertBannerState();
}

class _AlertBannerState extends ConsumerState<AlertBanner> {
  static const _expandedStorageId = ValueKey<String>('alertBannerExpanded');
  bool _expanded = false;
  bool _restored = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_restored) {
      _restored = true;
      _expanded = PageStorage.maybeOf(context)?.readState(context, identifier: _expandedStorageId) == true;
    }
  }

  void _toggleExpanded() {
    final next = !_expanded;
    PageStorage.maybeOf(context)?.writeState(context, next, identifier: _expandedStorageId);
    setState(() => _expanded = next);
  }

  List<(Alert, String?)> _resolveEntries(
    FeatureSettings features,
    List<Alert> displayed,
    ({Set<String>? pageSlugs, Set<String>? categorySlugs}) slugs,
  ) =>
      [
        for (final a in displayed)
          (
            a,
            resolvePublicLink(
              a.link ?? '',
              features: features,
              pageSlugs: slugs.pageSlugs,
              categorySlugs: slugs.categorySlugs,
            ),
          ),
      ];

  @override
  Widget build(BuildContext context) {
    final features = ref.watch(featuresProvider);
    if (!features.enabled(Sections.alerts)) return const SizedBox.shrink();
    final visible = ref.watch(visibleAlertsProvider);
    if (visible.isEmpty) return const SizedBox.shrink();
    final displayed = _expanded ? visible : visible.take(_kCollapsedAlerts).toList();
    final slugs = watchCustomLinkSlugs(ref, features, [for (final a in displayed) a.link]);
    final size = MediaQuery.sizeOf(context);
    final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final layout = (wide: size.width >= 900 && textScale < 1.4, compact: size.width < 600 || textScale >= 1.5);
    final showNews = features.routeEnabled('/news');
    final entries = _resolveEntries(features, displayed, slugs);
    return Column(children: [
      ..._buildAlertRows(context, entries, features, layout: layout),
      if (visible.length > _kCollapsedAlerts || showNews)
        _AlertBannerFooter(
          totalCount: visible.length,
          expanded: _expanded,
          showNewsLink: showNews,
          onToggleExpanded: _toggleExpanded,
        ),
    ]);
  }
}

List<Widget> _buildAlertRows(
  BuildContext context,
  List<(Alert, String?)> entries,
  FeatureSettings features, {
  required ({bool wide, bool compact}) layout,
}) {
  final rows = <Widget>[];
  var i = 0;
  while (i < entries.length) {
    final current = entries[i];
    if (!layout.wide || _hasTopCover(current.$1, features)) {
      rows.add(_singleAlertSlot(context, current, wide: false, compact: layout.compact));
      i++;
      continue;
    }
    if (i + 1 < entries.length && !_hasTopCover(entries[i + 1].$1, features)) {
      rows.add(_pairedAlertRow(current, entries[i + 1], compact: layout.compact));
      i += 2;
    } else {
      rows.add(_singleAlertSlot(context, current, wide: true, compact: layout.compact));
      i++;
    }
  }
  return rows;
}

Widget _pairedAlertRow((Alert, String?) first, (Alert, String?) second, {required bool compact}) => Padding(
      padding: const EdgeInsets.only(bottom: Space.m),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 112),
              child: _AlertCard(alert: first.$1, resolvedLink: first.$2, compact: compact),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 112),
              child: _AlertCard(alert: second.$1, resolvedLink: second.$2, compact: compact),
            ),
          ),
        ],
      ),
    );

Widget _singleAlertSlot(
  BuildContext context,
  (Alert, String?) entry, {
  required bool wide,
  required bool compact,
}) {
  final (a, resolvedLink) = entry;
  final card = _AlertCard(alert: a, resolvedLink: resolvedLink, compact: compact);
  final title = context.pick(a.titleAr, a.titleEn);
  final body = context.pick(a.bodyAr, a.bodyEn);
  final centerShort = wide && resolvedLink == null && title.length + body.length <= 120;
  return Padding(
    padding: const EdgeInsets.only(bottom: Space.m),
    child: centerShort
        ? Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: card))
        : card,
  );
}

class _AlertBannerFooter extends StatelessWidget {
  final int totalCount;
  final bool expanded;
  final bool showNewsLink;
  final VoidCallback onToggleExpanded;
  const _AlertBannerFooter({
    required this.totalCount,
    required this.expanded,
    required this.showNewsLink,
    required this.onToggleExpanded,
  });

  @override
  Widget build(BuildContext context) {
    final hasHidden = totalCount > _kCollapsedAlerts;
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: 8,
      runSpacing: 4,
      children: [
        if (hasHidden)
          TextButton.icon(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: onToggleExpanded,
            icon: Icon(expanded ? Icons.expand_less : Icons.expand_more),
            label: Text(expanded
                ? context.tr('showFewerAlerts')
                : context.tr('showAllAlerts', {'n': localDigits(context, '$totalCount')})),
          ),
        if (showNewsLink)
          TextButton.icon(
            key: const Key('alertBannerNewsLink'),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => context.go('/news'),
            icon: const Icon(Icons.campaign_rounded, size: 18),
            label: Text(context.tr('viewNewsArchive')),
          ),
      ],
    );
  }
}

class _AlertCard extends StatelessWidget {
  final Alert alert;
  final String? resolvedLink;
  final bool compact;
  const _AlertCard({required this.alert, required this.resolvedLink, required this.compact});

  @override
  Widget build(BuildContext context) {
    final title = localProseDigits(context, context.pick(alert.titleAr, alert.titleEn));
    final pal = context.pal;
    final poster = pal.poster;
    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Color.alphaBlend(pal.alert.withValues(alpha: pal.dark ? 0.14 : 0.05), poster.parchmentSurface),
        borderRadius: BorderRadius.circular(kPosterRadius),
        border: Border.all(color: poster.goldBorder),
        boxShadow: pal.panelShadow,
      ),
      child: Stack(
        alignment: AlignmentDirectional.centerStart,
        children: [
          // Inner accent stripe clipped cleanly to the rounded container
          // corners instead of BorderDirectional+borderRadius (P1.2).
          PositionedDirectional(
            top: 0,
            bottom: 0,
            start: 0,
            width: 5,
            child: ColoredBox(color: pal.alert),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 5),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Card / banner style: the picture across the top (ADR-023).
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: CardCover(collection: 'alerts', itemStyle: alert.imageStyle, image: alert.image, label: title),
                ),
                _AlertCardBody(alert: alert, resolvedLink: resolvedLink, compact: compact),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AlertCardBody extends StatelessWidget {
  final Alert alert;
  final String? resolvedLink;
  final bool compact;
  const _AlertCardBody({required this.alert, required this.resolvedLink, required this.compact});

  @override
  Widget build(BuildContext context) {
    final title = localProseDigits(context, context.pick(alert.titleAr, alert.titleEn));
    final body = localProseDigits(context, context.pick(alert.bodyAr, alert.bodyEn));
    final pal = context.pal;
    final showLead = !compact || alert.image != null;
    final link = resolvedLink;
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        if (showLead)
          CardLead(
            collection: 'alerts',
            itemStyle: alert.imageStyle,
            image: alert.image,
            size: 56,
            label: title,
            placeholder: Icon(Icons.campaign_rounded, color: pal.alert),
          ),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _AlertTitle(title: title, showInlineIcon: !showLead),
              if (body.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(body, style: TextStyle(height: 1.5, color: pal.ink)),
                ),
              if (link != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Align(
                    alignment: compact ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
                    child: _AlertLearnMoreButton(link: link, title: title),
                  ),
                ),
            ],
          ),
        ),
      ]),
    );
  }
}

class _AlertTitle extends StatelessWidget {
  final String title;
  final bool showInlineIcon;
  const _AlertTitle({required this.title, required this.showInlineIcon});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final text = Text(title, style: TextStyle(fontWeight: FontWeight.w800, color: pal.alert));
    if (!showInlineIcon) return text;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: ExcludeSemantics(child: Icon(Icons.campaign_rounded, size: 18, color: pal.alert)),
        ),
        const SizedBox(width: 6),
        Expanded(child: text),
      ],
    );
  }
}

// In-app routes start with a single '/'; '//host/...' is an external
// protocol-relative link.
class _AlertLearnMoreButton extends StatelessWidget {
  final String link;
  final String title;
  const _AlertLearnMoreButton({required this.link, required this.title});

  @override
  Widget build(BuildContext context) {
    final label = context.tr('learnMore');
    final pal = context.pal;
    final fg = pal.dark ? pal.alert : pal.primary;
    return OutlinedButton.icon(
      onPressed: () => isInternalAppLink(link) ? context.go(link) : openUrl(link),
      // The notice box stays light on every theme: a light (dark-theme)
      // primary would vanish on it.
      style: OutlinedButton.styleFrom(
        foregroundColor: fg,
        backgroundColor: pal.alert.withValues(alpha: 0.08),
        side: BorderSide(color: pal.alert.withValues(alpha: 0.45), width: 1.2),
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 13.5),
      ),
      iconAlignment: IconAlignment.end,
      icon: const ExcludeSemantics(child: Icon(Icons.arrow_forward_rounded, size: 17)),
      label: Semantics(
        label: actionSemanticLabel(label, title),
        child: ExcludeSemantics(child: Text(label)),
      ),
    );
  }
}
