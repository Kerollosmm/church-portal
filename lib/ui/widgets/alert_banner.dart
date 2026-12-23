import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/custom_content.dart' show customLinkTargets, isInternalAppLink, resolvePublicLink;
import '../../domain/features.dart';
import '../../domain/image_style.dart' show ImageStyles;
import '../../domain/models.dart';
import '../../state/providers.dart';
import 'cards.dart' show actionSemanticLabel;
import 'common.dart';
import 'styled_image.dart';

/// Conditionally watches [customPagesProvider] and [categoriesProvider] only
/// when [rawLinks] contains a canonical `/page/` or `/section/` target and the
/// corresponding section toggle is enabled. Returns `null` for each set when
/// not needed or while loading (preserving optimistic non-flickering behavior).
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
      ? ref.watch(categoriesProvider).value
      : null;
  return (
    pageSlugs: pages == null ? null : {for (final p in pages) p.slug},
    categorySlugs: categories == null ? null : {for (final c in categories) c.slug},
  );
}

/// Unified announcement "Learn more" pill button shared by [AlertBanner]
/// (`/mass-schedule`, Home, etc.) and `/news` cards.
class AlertLearnMoreButton extends StatelessWidget {
  final String link;
  final String title;

  const AlertLearnMoreButton({super.key, required this.link, required this.title});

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
        side: BorderSide(color: pal.poster.goldBorder, width: 1.2),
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

/// Urgent alert banner — renders nothing unless an alert is visible now.
/// Shows the two highest-priority alerts, with a toggle for the rest.
class AlertBanner extends ConsumerStatefulWidget {
  const AlertBanner({super.key});

  @override
  ConsumerState<AlertBanner> createState() => _AlertBannerState();
}

class _AlertBannerState extends ConsumerState<AlertBanner> {
  static const _collapsedCount = 2;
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

  // In-app routes start with a single '/'; '//host/...' is an external
  // protocol-relative link.
  Widget _learnMore(BuildContext context, String link, String title) =>
      AlertLearnMoreButton(link: link, title: title);

  bool _hasTopCover(Alert a, FeatureSettings f) =>
      f.showImages && a.image != null && f.imageStyleFor('alerts', a.imageStyle) != ImageStyles.avatar;

  Widget _buildAlertCard(BuildContext context, Alert a, String? resolvedLink, {required bool compact}) {
    final title = localProseDigits(context, context.pick(a.titleAr, a.titleEn));
    final body = localProseDigits(context, context.pick(a.bodyAr, a.bodyEn));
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
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Inner accent stripe clipped cleanly to the rounded container
            // corners instead of BorderDirectional+borderRadius (P1.2).
            Container(key: Key('alertAccentBar-${a.id}'), width: 5, color: pal.alert),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                // Card / banner style: the picture across the top (ADR-023).
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: CardCover(collection: 'alerts', itemStyle: a.imageStyle, image: a.image, label: title),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                      if (!compact || a.image != null)
                        CardLead(
                          collection: 'alerts',
                          itemStyle: a.imageStyle,
                          image: a.image,
                          size: 56,
                          label: title,
                          placeholder: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: pal.alert.withValues(alpha: 0.12),
                              shape: BoxShape.circle,
                              border: Border.all(color: poster.goldBorder, width: 0.9),
                            ),
                            child: Icon(Icons.campaign_rounded, color: pal.alert, size: 20),
                          ),
                        ),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (compact && a.image == null)
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: ExcludeSemantics(
                                      child: Icon(Icons.campaign_rounded, size: 18, color: pal.alert),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(title, style: TextStyle(fontWeight: FontWeight.w800, color: pal.alert)),
                                  ),
                                ],
                              )
                            else
                              Text(title, style: TextStyle(fontWeight: FontWeight.w800, color: pal.alert)),
                            if (body.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(body, style: TextStyle(height: 1.5, color: pal.ink)),
                              ),
                            if (resolvedLink != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: Align(
                                  alignment: compact ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
                                  child: _learnMore(context, resolvedLink, title),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ]),
                  ),
                ),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  Widget _singleAlertSlot(
    BuildContext context,
    Alert a,
    String? resolvedLink, {
    required bool wide,
    required bool compact,
  }) {
    final card = _buildAlertCard(context, a, resolvedLink, compact: compact);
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

  List<Widget> _buildAlertRows(
    BuildContext context,
    List<(Alert alert, String? link)> entries,
    FeatureSettings features, {
    required bool wide,
    required bool compact,
  }) {
    final rows = <Widget>[];
    var i = 0;
    while (i < entries.length) {
      final current = entries[i];
      if (!wide || _hasTopCover(current.$1, features)) {
        rows.add(_singleAlertSlot(context, current.$1, current.$2, wide: false, compact: compact));
        i++;
        continue;
      }
      final hasPair = i + 1 < entries.length && !_hasTopCover(entries[i + 1].$1, features);
      if (hasPair) {
        final next = entries[i + 1];
        rows.add(Padding(
          padding: const EdgeInsets.only(bottom: Space.m),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _buildAlertCard(context, current.$1, current.$2, compact: compact)),
                const SizedBox(width: 16),
                Expanded(child: _buildAlertCard(context, next.$1, next.$2, compact: compact)),
              ],
            ),
          ),
        ));
        i += 2;
      } else {
        rows.add(_singleAlertSlot(context, current.$1, current.$2, wide: true, compact: compact));
        i++;
      }
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final features = ref.watch(featuresProvider);
    if (!features.enabled(Sections.alerts)) return const SizedBox.shrink();
    final visible = ref.watch(visibleAlertsProvider);
    if (visible.isEmpty) return const SizedBox.shrink();
    final displayed = _expanded ? visible : visible.take(_collapsedCount).toList();
    final slugs = watchCustomLinkSlugs(ref, features, [for (final a in displayed) a.link]);
    final hidden = visible.length - _collapsedCount;
    final size = MediaQuery.sizeOf(context);
    final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final compact = size.width < 600 || textScale >= 1.5;
    final wide = size.width >= 900 && textScale < 1.4;
    final entries = <(Alert, String?)>[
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
    return Column(children: [
      ..._buildAlertRows(context, entries, features, wide: wide, compact: compact),
      if (hidden > 0 || features.routeEnabled('/news'))
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 4,
          children: [
            if (hidden > 0)
              TextButton.icon(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: _toggleExpanded,
                icon: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
                label: Text(_expanded
                    ? context.tr('showFewerAlerts')
                    : context.tr('showAllAlerts', {'n': localDigits(context, '${visible.length}')})),
              ),
            if (features.routeEnabled('/news'))
              TextButton.icon(
                key: const Key('alertBannerNewsLink'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => context.go('/news'),
                icon: const Icon(Icons.campaign_rounded, size: 18),
                label: Text(context.tr('viewNewsArchive')),
              ),
          ],
        ),
    ]);
  }
}
