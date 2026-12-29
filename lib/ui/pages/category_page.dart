import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/document_lang.dart';
import '../../core/document_title.dart';
import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/custom_content.dart';
import '../../domain/features.dart' show Sections;
import '../../domain/rules.dart';
import '../../state/providers.dart';
import '../widgets/cards.dart';
import '../widgets/common.dart';
import '../widgets/custom_section_widgets.dart';
import '../widgets/golden.dart' show Reveal;
import '../widgets/highlight_target.dart';
import '../widgets/poster_system.dart' show PosterSurfaceCard, PosterSurfaceVariant;

export '../widgets/custom_section_widgets.dart' show BuiltInSectionPages, CustomPageCard, categoryIcon;

/// Opens an in-app path with go_router, anything else in the browser.
void openLink(BuildContext context, String link) {
  final l = link.trim();
  if (l.startsWith('/') && !l.startsWith('//')) {
    context.go(l);
  } else {
    openUrl(l);
  }
}

/// `/section/<slug>`: an admin-defined category and its items (ADR-027),
/// with the same cards, grid and image styles (ADR-023) as the built-in
/// sections. Missing, hidden, unusable, or duplicate visible slug →
/// "not available" (noindex); `NotFoundPage` is reserved for routes that do
/// not exist at all.
class CategoryPage extends ConsumerWidget {
  final String slug;
  final String? highlightId;
  const CategoryPage({super.key, required this.slug, this.highlightId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = categoryPath(slug);
    final cats = ref.watch(rawCategoriesProvider);
    return cats.when(
      skipLoadingOnReload: true,
      loading: () => const PageBody(children: [SizedBox(height: 24), SkeletonList(count: 3)]),
      error: (_, _) {
        setDocumentRouteMeta(
          path: path,
          indexable: false,
          title: context.documentTitle(context.tr('itemUnavailable')),
        );
        return PageBody(children: [ErrorState(onRetry: () => ref.invalidate(rawCategoriesProvider))]);
      },
      data: (allCats) {
        final list = publicCategories(allCats);
        CustomCategory? cat;
        for (final c in list) {
          if (c.slug == slug) {
            cat = c;
            break;
          }
        }
        if (cat == null) {
          setDocumentRouteMeta(
            path: path,
            indexable: false,
            title: context.documentTitle(context.tr('itemUnavailable')),
          );
          return const ContentUnavailable(key: Key('categoryUnavailable'));
        }
        final c = cat;
        final title = context.pick(c.nameAr, c.nameEn);
        final intro = context.pick(c.introAr.trim(), c.introEn.trim());
        setDocumentRouteMeta(
          path: path,
          indexable: true,
          title: context.documentTitle(title),
          description: intro.isNotEmpty ? intro : title,
        );
        final shareUrl = shareableUrlForPath(path, english: !context.isAr);
        final entriesAsync = ref.watch(entriesProvider);
        final now = entriesAsync.hasValue ? ref.watch(customScheduleNowProvider) : null;
        final customPagesOn = entriesAsync.hasValue && ref.watch(sectionEnabled(Sections.customPages));
        final pagesAsync = customPagesOn ? ref.watch(customPagesProvider) : null;
        final eager = (highlightId ?? '').isNotEmpty;
        final items = entriesAsync.hasValue && entriesAsync.value != null
            ? entriesOf(c.id, entriesAsync.value!, now: now!)
            : null;
        final pagesList = pagesAsync?.value;
        final sPages = pagesList != null ? sectionPages(c.id, pagesList, now: now!) : const <CustomPage>[];
        return PageBody(
          key: Key('category-${c.slug}'),
          eager: eager,
          header: PageHeader(title: title, icon: categoryIcon(c.icon)),
          sliverBuilder: (context, maxWidth) => [
            if (intro.isNotEmpty)
              sliverBox(
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: PosterSurfaceCard(
                    variant: PosterSurfaceVariant.parchment,
                    padding: const EdgeInsets.all(16),
                    child: Text(intro, style: TextStyle(height: 1.75, color: context.pal.ink)),
                  ),
                ),
                revealKey: 'category-intro-${c.slug}',
              ),
            SliverToBoxAdapter(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: ShareLinkButton(key: const Key('categoryShare'), url: shareUrl, title: title),
                ),
              ),
            ),
            ...asyncSlivers<List<CategoryEntry>>(
              value: entriesAsync,
              onRetry: () => ref.invalidate(entriesProvider),
              data: (_) => _buildCategorySlivers(
                context,
                c,
                items ?? const <CategoryEntry>[],
                sPages: sPages,
                pagesList: pagesList,
                pagesAsync: pagesAsync,
                onRetryPages: () => ref.invalidate(rawPagesProvider),
                maxWidth: maxWidth,
                eager: eager,
              ),
            ),
          ],
        );
      },
    );
  }

  List<Widget> _buildCategorySlivers(
    BuildContext context,
    CustomCategory c,
    List<CategoryEntry> items, {
    required List<CustomPage> sPages,
    required List<CustomPage>? pagesList,
    required AsyncValue<List<CustomPage>>? pagesAsync,
    required VoidCallback onRetryPages,
    required double maxWidth,
    required bool eager,
  }) {
    if (items.isEmpty && sPages.isEmpty) {
      if (pagesAsync != null && pagesList == null) {
        if (pagesAsync.hasError) return [SliverToBoxAdapter(child: ErrorState(onRetry: onRetryPages))];
        if (pagesAsync.isLoading) return [const SliverToBoxAdapter(child: SkeletonList(count: 2))];
      }
      return [SliverToBoxAdapter(child: EmptyState(message: context.tr('categoryEmpty')))];
    }
    return [
      if (items.isNotEmpty)
        SliverResponsiveGrid(
          maxWidth: maxWidth,
          eager: eager,
          itemCount: items.length,
          itemBuilder: (context, i) => Reveal(
            key: ValueKey('category-entry-reveal-${items[i].id}'),
            storageKey: 'category-entry-${items[i].id}',
            child: HighlightTarget(
              highlighted: highlightId != null && highlightId == items[i].id,
              child: EntryCard(entry: items[i], category: c),
            ),
          ),
        ),
      if (sPages.isNotEmpty) ...[
        if (items.isNotEmpty) const SliverToBoxAdapter(child: SizedBox(height: 16)),
        SliverResponsiveGrid(
          maxWidth: maxWidth,
          eager: eager,
          itemCount: sPages.length,
          itemBuilder: (context, i) => Reveal(
            key: ValueKey('category-page-reveal-${sPages[i].id}'),
            storageKey: 'category-page-${sPages[i].id}',
            child: CustomPageCard(key: Key('sectionPage-${sPages[i].slug}'), page: sPages[i]),
          ),
        ),
      ],
      if (pagesAsync != null && pagesList == null && pagesAsync.hasError) ...[
        if (items.isNotEmpty || sPages.isNotEmpty) const SliverToBoxAdapter(child: SizedBox(height: 16)),
        SliverToBoxAdapter(child: ErrorState(onRetry: onRetryPages)),
      ] else if (pagesAsync != null && pagesList == null && pagesAsync.isLoading) ...[
        if (items.isNotEmpty || sPages.isNotEmpty) const SliverToBoxAdapter(child: SizedBox(height: 16)),
        const SliverToBoxAdapter(child: SkeletonList(count: 1)),
      ],
    ];
  }
}

/// "This page is not available" with a Back-home button.
class ContentUnavailable extends StatelessWidget {
  const ContentUnavailable({super.key});

  @override
  Widget build(BuildContext context) => PageBody(children: [
        const SizedBox(height: 40),
        Icon(Icons.visibility_off_rounded, size: 64, color: context.pal.muted),
        const SizedBox(height: 12),
        Text(context.tr('itemUnavailable'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 16),
        Center(
          child: FilledButton(onPressed: () => context.go('/'), child: Text(context.tr('backHome'))),
        ),
      ]);
}

/// One item of a custom category (card with optional image, description,
/// call / WhatsApp and an external or in-app link).
class EntryCard extends ConsumerWidget {
  final CategoryEntry entry;
  final CustomCategory category;
  const EntryCard({super.key, required this.entry, required this.category});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final e = entry;
    final title = context.pick(e.titleAr, e.titleEn);
    final desc = context.pick(e.descAr, e.descEn);
    // The item's own style, else the category's default (ADR-023).
    final style = e.imageStyle.isNotEmpty ? e.imageStyle : category.imageStyle;
    final linkLabel = context.pick(e.externalLabelAr.trim(), e.externalLabelEn.trim());
    final features = ref.watch(featuresProvider);
    final slugs = watchCustomLinkSlugs(ref, features, [e.externalUrl]);
    final resolvedLink = resolvePublicLink(
      e.externalUrl,
      features: features,
      pageSlugs: slugs.pageSlugs,
      categorySlugs: slugs.categorySlugs,
    );
    final primary = context.pal.primary;
    return PosterSurfaceCard(
      key: Key('entry-${e.id}'),
      variant: PosterSurfaceVariant.parchment,
      padding: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        CardCover(collection: 'entries', itemStyle: style, image: e.image, label: title),
        Padding(
          padding: const EdgeInsets.all(Space.card),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              CardLead(
                collection: 'entries',
                itemStyle: style,
                image: e.image,
                size: 56,
                label: title,
                placeholder: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: context.pal.surfaceAlt, borderRadius: BorderRadius.circular(kIconTileRadius)),
                  child: Icon(categoryIcon(category.icon), color: primary),
                ),
              ),
              Expanded(
                child: Text(title,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, height: 1.4)),
              ),
            ]),
            if (desc.isNotEmpty) ...[
              const SizedBox(height: Space.s),
              Text(desc, style: const TextStyle(height: 1.7)),
            ],
            if (e.contactPhone.isNotEmpty || resolvedLink != null) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                if (e.contactPhone.isNotEmpty)
                  ActionChipButton(
                      icon: Icons.call,
                      label: context.tr('call'),
                      semanticLabel: actionSemanticLabel(context.tr('call'), title),
                      color: context.pal.bar,
                      onTap: () => callPhone(e.contactPhone)),
                if (e.contactPhone.isNotEmpty && isEgyptianMobile(e.contactPhone))
                  ActionChipButton(
                      icon: Icons.chat_rounded,
                      label: context.tr('whatsapp'),
                      semanticLabel: actionSemanticLabel(context.tr('whatsapp'), title),
                      color: whatsappGreen,
                      onTap: () => openWhatsApp(e.contactPhone)),
                if (resolvedLink != null)
                  ActionChipButton(
                      icon: isInternalAppLink(resolvedLink)
                          ? Icons.arrow_forward_rounded
                          : Icons.open_in_new_rounded,
                      label: linkLabel.isEmpty ? context.tr('learnMore') : linkLabel,
                      semanticLabel: actionSemanticLabel(linkLabel.isEmpty ? context.tr('learnMore') : linkLabel, title),
                      color: context.pal.bar,
                      onTap: () => openLink(context, resolvedLink)),
              ]),
            ],
          ]),
        ),
      ]),
    );
  }
}
