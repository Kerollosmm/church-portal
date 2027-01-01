import 'dart:async' show Timer;

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/document_lang.dart';
import '../../core/document_title.dart';
import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/custom_content.dart';
import '../../domain/features.dart' show Sections;
import '../../domain/media.dart';
import '../../state/providers.dart';
import '../widgets/cards.dart' show ShareLinkButton;
import '../widgets/common.dart';
import '../widgets/poster_system.dart' show PosterSurfaceCard, PosterSurfaceVariant;
import '../widgets/styled_image.dart';
import 'category_page.dart' show ContentUnavailable, openLink;

const Map<String, List<String>> customPageStrings = {
  'pageEmptyContent': ['لا يوجد محتوى في هذه الصفحة بعد', 'No content on this page yet'],
  'donationTitle': ['بيانات التبرع', 'Donation details'],
  'donationBank': ['اسم البنك', 'Bank name'],
  'donationAccount': ['الحساب البنكي', 'Bank account'],
  'donationIban': ['رقم الآيبان (IBAN)', 'IBAN'],
  'donationInstapay': ['إنستاباي', 'InstaPay'],
  'donationVodafoneCash': ['فودافون كاش / محفظة الموبايل', 'Vodafone Cash / Mobile wallet'],
  'donationWarningTitle': ['تنبيه مهم', 'Important notice'],
  'donationDisplayOnly': ['للعلم فقط: لا يتم أي دفع عبر الموقع.', 'For information only: no payment is made on this site.'],
};

bool _blockTargetsCustomSection(PageBlock block) {
  if (block.type != BlockTypes.button && block.type != BlockTypes.link) return false;
  final path = canonicalRoute(block.url);
  return path != null && path.startsWith('/section/');
}

/// Whether [page] contains any internal link/button pointing to `/section/...`,
/// which is the only case where [isPageBlockVisible] consults non-empty
/// `categories`.
bool pageLinksToCustomSection(CustomPage page) => parseCustomPageBlocks(page).any(_blockTargetsCustomSection);

bool _isCustomCategorySectionPage(CustomPage page) {
  if (page.effectivePlacement != PagePlacements.section) return false;
  final cid = page.categoryId.trim();
  return cid.isNotEmpty && BuiltInSections.pathFor(cid) == null;
}

bool _pageLinksToCustomCategorySectionPage(List<PageBlock> blocks, List<CustomPage> pages) {
  Set<String>? customSectionPageSlugs;
  for (final b in blocks) {
    if (b.type != BlockTypes.button && b.type != BlockTypes.link) continue;
    final path = canonicalRoute(b.url);
    if (path == null || !path.startsWith('/page/')) continue;
    customSectionPageSlugs ??= {
      for (final p in pages)
        if (_isCustomCategorySectionPage(p)) p.slug,
    };
    if (customSectionPageSlugs.contains(path.substring('/page/'.length))) {
      return true;
    }
  }
  return false;
}

/// `/page/<slug>`: an admin-built page (ADR-027): optional hero image, then
/// heading / paragraph / image / button / link / donation-info blocks.
/// Missing, hidden, unscheduled, unusable, duplicate slug, or parent-blocked
/// section page → "not available" (noindex); `NotFoundPage` is reserved for
/// routes that do not exist at all.
class CustomPageView extends ConsumerWidget {
  final String slug;
  const CustomPageView({super.key, required this.slug});

  Widget _unavailable(BuildContext context, String path) {
    setDocumentRouteMeta(
      path: path,
      indexable: false,
      title: context.documentTitle(context.tr('itemUnavailable')),
    );
    return const ContentUnavailable(key: Key('pageUnavailable'));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    registerStrings(customPageStrings);
    final path = customPagePath(slug);
    return ref.watch(rawPagesProvider).when(
          skipLoadingOnReload: true,
          loading: () => const PageBody(children: [SizedBox(height: 24), SkeletonList(count: 3)]),
          error: (_, _) {
            setDocumentRouteMeta(
              path: path,
              indexable: false,
              title: context.documentTitle(context.tr('itemUnavailable')),
            );
            return PageBody(children: [ErrorState(onRetry: () => ref.invalidate(rawPagesProvider))]);
          },
          data: (allPages) {
            final hasScheduled = allPages.any((p) => p.startsAt != null || p.endsAt != null);
            final now = hasScheduled ? ref.watch(customPagesScheduleNowProvider) : null;
            final pages = publicPages(allPages, now: now);
            CustomPage? page;
            for (final p in pages) {
              if (p.slug == slug) {
                page = p;
                break;
              }
            }
            if (page == null) return _unavailable(context, path);
            final p = page;
            List<CustomCategory>? parentCategories;
            if (p.effectivePlacement == PagePlacements.section) {
              final cid = p.categoryId.trim();
              if (cid.isNotEmpty) {
                final builtInPath = BuiltInSections.pathFor(cid);
                if (builtInPath != null) {
                  final builtInOn = ref.watch(featuresProvider.select((f) => f.routeEnabled(builtInPath)));
                  if (!builtInOn) return _unavailable(context, path);
                } else {
                  final customSectionsOn = ref.watch(sectionEnabled(Sections.customSections));
                  if (!customSectionsOn) return _unavailable(context, path);
                  final catsAsync = ref.watch(categoriesProvider);
                  if (!catsAsync.hasValue) {
                    if (catsAsync.hasError) {
                      setDocumentRouteMeta(
                        path: path,
                        indexable: false,
                        title: context.documentTitle(context.tr('itemUnavailable')),
                      );
                      return PageBody(
                        children: [ErrorState(onRetry: () => ref.invalidate(rawCategoriesProvider))],
                      );
                    }
                    return const PageBody(children: [SizedBox(height: 24), SkeletonList(count: 3)]);
                  }
                  final cats = catsAsync.requireValue;
                  if (!cats.any((c) => c.id == cid)) return _unavailable(context, path);
                  parentCategories = cats;
                }
              }
            }
            final pageBlocks = parseCustomPageBlocks(p);
            final linksCustomSection = pageLinksToCustomSection(p);
            final linksCustomCatPage = !linksCustomSection && _pageLinksToCustomCategorySectionPage(pageBlocks, pages);
            final List<CustomCategory>? categories;
            if (linksCustomSection) {
              final customSectionsOn = ref.watch(sectionEnabled(Sections.customSections));
              categories = customSectionsOn ? ref.watch(publicNonEmptyCategoriesProvider).value : null;
            } else if (linksCustomCatPage) {
              if (parentCategories != null) {
                categories = parentCategories;
              } else {
                final customSectionsOn = ref.watch(sectionEnabled(Sections.customSections));
                categories = customSectionsOn ? ref.watch(categoriesProvider).value : null;
              }
            } else {
              categories = parentCategories;
            }
            final title = context.pick(p.titleAr, p.titleEn);
            final subtitle = context.pick(p.subtitleAr.trim(), p.subtitleEn.trim());
            final showImages = ref.watch(featuresProvider.select((f) => f.showImages));
            final hero = showImages ? p.image : null;
            setDocumentRouteMeta(
              path: path,
              indexable: true,
              title: context.documentTitle(title),
              description: subtitle.isNotEmpty ? subtitle : title,
              imageUrl: hero?.url,
            );
            final shareUrl = shareableUrlForPath(path, english: !context.isAr);
            final visibleKey = ref.watch(featuresProvider.select((f) => [
                  for (final b in pageBlocks) !b.isEmpty && isPageBlockVisible(b, features: f, pages: pages, categories: categories) ? '1' : '0',
                ].join()));
            final visibleBlocks = [for (var i = 0; i < pageBlocks.length; i++) if (visibleKey[i] == '1') pageBlocks[i]];
            return PageBody(
              key: Key('page-${p.slug}'),
              header: PageHeader(title: title, subtitle: subtitle.isEmpty ? null : subtitle),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 700),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (hero != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 16),
                            child: FittedCover(
                                key: const Key('pageHero'),
                                image: hero,
                                label: title,
                                aspectRatio: 16 / 7,
                                maxHeight: 420),
                          ),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: ShareLinkButton(key: const Key('pageShare'), url: shareUrl, title: title),
                          ),
                        ),
                        if (visibleBlocks.isEmpty)
                          EmptyState(key: const Key('pageEmptyContent'), message: context.tr('pageEmptyContent'))
                        else
                          for (var i = 0; i < visibleBlocks.length; i++)
                            Padding(
                              padding: EdgeInsets.only(
                                top: (visibleBlocks[i].type == BlockTypes.heading && (i > 0 || hero != null)) ? 12 : 0,
                                bottom: 16,
                              ),
                              child: PageBlockView(block: visibleBlocks[i]),
                            ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        );
  }
}

/// Renders one [PageBlock] with the active theme's readable colours.
class PageBlockView extends StatelessWidget {
  final PageBlock block;

  /// Optional link/button handler (defaults to [openLink]; used by admin preview
  /// to intercept links without navigating away from `/admin`).
  final void Function(String url)? onLinkTap;

  const PageBlockView({super.key, required this.block, this.onLinkTap});

  @override
  Widget build(BuildContext context) {
    final b = block;
    final text = context.pick(b.textAr.trim(), b.textEn.trim());
    final primary = context.pal.primary;
    final targetUrl = isInternalAppLink(b.url) ? (canonicalRoute(b.url, preserveQuery: true) ?? b.url.trim()) : b.url.trim();
    void tapLink() => (onLinkTap ?? (u) => openLink(context, u))(targetUrl);
    switch (b.type) {
      case BlockTypes.heading:
        return Semantics(
          header: true,
          child: Text(text,
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, height: 1.45, color: context.pal.ink)),
        );
      case BlockTypes.paragraph:
        return SelectableText(text, style: TextStyle(fontSize: 16, height: 1.8, color: context.pal.ink));
      case BlockTypes.image:
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FittedCover(image: MediaImage.url(b.url, alt: text), label: text, maxHeight: 460),
          if (text.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(text, textAlign: TextAlign.center, style: TextStyle(color: context.pal.muted, fontSize: 13.5)),
            ),
        ]);
      case BlockTypes.button:
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton.icon(
            onPressed: tapLink,
            icon: const Icon(Icons.arrow_forward_rounded, size: 18),
            label: Text(text.isEmpty ? context.tr('learnMore') : text),
          ),
        );
      case BlockTypes.link:
        final isInternal = isInternalAppLink(b.url);
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: primary),
            onPressed: tapLink,
            icon: Icon(isInternal ? Icons.arrow_forward_rounded : Icons.open_in_new_rounded, size: 18),
            label: Text(
              text.isEmpty ? context.tr('learnMore') : text,
              style: const TextStyle(decoration: TextDecoration.underline, fontWeight: FontWeight.w700),
            ),
          ),
        );
      case BlockTypes.donation:
        return DonationInfoCard(block: b);
      case BlockTypes.list:
        return _ListBlockView(block: b);
      case BlockTypes.details:
        return _DetailsBlockView(block: b);
    }
    return const SizedBox.shrink();
  }
}

/// Renders one [BlockTypes.details] block as a collapsed-by-default card
/// built on [WarmPanel], [InkWell], [Semantics], and [AnimatedSize] (no
/// `ExpansionTile`, keeping `main.dart.js` lean). Language is resolved at the
/// block level via [PageBlock.resolveDetails].
class _DetailsBlockView extends StatefulWidget {
  final PageBlock block;
  const _DetailsBlockView({required this.block});

  @override
  State<_DetailsBlockView> createState() => _DetailsBlockViewState();
}

class _DetailsBlockViewState extends State<_DetailsBlockView> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final resolved = widget.block.resolveDetails(isAr: context.isAr);
    if (resolved == null) return const SizedBox.shrink();

    final animDuration =
        MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 180);
    return PosterSurfaceCard(
      variant: PosterSurfaceVariant.parchment,
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(kPosterRadius),
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                button: true,
                expanded: _expanded,
                child: InkWell(
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 12, 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              resolved.summary,
                              style: TextStyle(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w700,
                                height: 1.5,
                                color: context.pal.ink,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          ExcludeSemantics(
                            child: AnimatedRotation(
                              turns: _expanded ? 0.5 : 0.0,
                              duration: animDuration,
                              child: Icon(Icons.expand_more_rounded, color: context.pal.primary),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              AnimatedSize(
                duration: animDuration,
                alignment: AlignmentDirectional.topStart,
                curve: Curves.easeOutCubic,
                child: _expanded
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ExcludeSemantics(child: Divider(height: 1, color: context.pal.hairline)),
                          Padding(
                            padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 16),
                            child: SelectableText(
                              resolved.body,
                              style: TextStyle(
                                fontSize: 16,
                                height: 1.8,
                                color: context.pal.ink,
                              ),
                            ),
                          ),
                        ],
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Renders one [BlockTypes.list] block (`bullet` or `numbered`) with localized
/// items and Arabic-Indic numerals in Arabic.
class _ListBlockView extends StatelessWidget {
  final PageBlock block;
  const _ListBlockView({required this.block});

  @override
  Widget build(BuildContext context) {
    final items = <String>[];
    for (final item in block.listItems) {
      final text = context.pick(item.ar.trim(), item.en.trim());
      if (text.isNotEmpty) items.add(text);
    }
    if (items.isEmpty) return const SizedBox.shrink();

    final numbered = block.listStyle == ListStyles.numbered;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < items.length; i++)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (numbered)
                  Text(
                    '${i + 1}.',
                    style: TextStyle(
                      fontSize: 16,
                      height: 1.75,
                      fontWeight: FontWeight.w800,
                      color: context.pal.primary,
                    ),
                  )
                else
                  ExcludeSemantics(
                    child: Text(
                      '•',
                      style: TextStyle(
                        fontSize: 18,
                        height: 1.55,
                        fontWeight: FontWeight.w800,
                        color: context.pal.primary,
                      ),
                    ),
                  ),
                const SizedBox(width: 8),
                Expanded(
                  child: SelectableText(
                    items[i],
                    style: TextStyle(
                      fontSize: 16,
                      height: 1.75,
                      color: context.pal.ink,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

typedef _DonationFieldSpec = ({
  String id,
  String labelKey,
  IconData icon,
  String value,
  bool isLtr,
});

/// Donation details (display only: no payment is processed on the site).
class DonationInfoCard extends StatefulWidget {
  final PageBlock block;
  const DonationInfoCard({super.key, required this.block});

  @override
  State<DonationInfoCard> createState() => _DonationInfoCardState();
}

class _DonationInfoCardState extends State<DonationInfoCard> {
  String? _copiedFieldId;
  Timer? _copiedTimer;

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  void _copyField(_DonationFieldSpec spec) {
    Clipboard.setData(ClipboardData(text: spec.value));
    _copiedTimer?.cancel();
    setState(() => _copiedFieldId = spec.id);
    _copiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copiedFieldId = null);
    });
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(context.tr('copied'))));
  }

  List<_DonationFieldSpec> _buildFields(PageDonationData d) => [
        if (d.bank.isNotEmpty)
          (id: 'bank', labelKey: 'donationBank', icon: Icons.account_balance_rounded, value: d.bank, isLtr: false),
        if (d.account.isNotEmpty)
          (
            id: 'account',
            labelKey: 'donationAccount',
            icon: Icons.credit_card_rounded,
            value: d.account,
            isLtr: true,
          ),
        if (d.iban.isNotEmpty)
          (id: 'iban', labelKey: 'donationIban', icon: Icons.public_rounded, value: d.iban, isLtr: true),
        if (d.instapay.isNotEmpty)
          (id: 'instapay', labelKey: 'donationInstapay', icon: Icons.bolt_rounded, value: d.instapay, isLtr: true),
        if (d.wallet.isNotEmpty)
          (
            id: 'wallet',
            labelKey: 'donationVodafoneCash',
            icon: Icons.account_balance_wallet_rounded,
            value: d.wallet,
            isLtr: true,
          ),
      ];

  @override
  Widget build(BuildContext context) {
    registerStrings(customPageStrings);
    final d = widget.block.donation;
    final notes = context.pick(d.notesAr, d.notesEn);
    final warning = context.pick(d.warningAr, d.warningEn);
    final fields = _buildFields(d);
    return PosterSurfaceCard(
      key: const Key('donationBlock'),
      variant: PosterSurfaceVariant.parchment,
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.volunteer_activism_rounded, color: context.pal.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.tr('donationTitle'),
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: context.pal.ink),
            ),
          ),
        ]),
        if (warning.isNotEmpty) ...[
          const SizedBox(height: 12),
          _DonationWarningBanner(text: warning),
        ],
        if (fields.isNotEmpty) const SizedBox(height: 12),
        for (final spec in fields)
          _DonationFieldRow(
            spec: spec,
            copied: _copiedFieldId == spec.id,
            onCopy: () => _copyField(spec),
          ),
        if (notes.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(notes, style: TextStyle(height: 1.7, color: context.pal.ink)),
        ],
        const SizedBox(height: 8),
        Text(context.tr('donationDisplayOnly'), style: TextStyle(fontSize: 12.5, color: context.pal.muted)),
      ]),
    );
  }
}

class _DonationWarningBanner extends StatelessWidget {
  final String text;
  const _DonationWarningBanner({required this.text});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Semantics(
      container: true,
      child: Container(
        key: const Key('donationWarningBanner'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: pal.primary.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: pal.primary.withValues(alpha: 0.3)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.warning_amber_rounded, color: pal.primary, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.tr('donationWarningTitle'),
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: pal.primary),
                  ),
                  const SizedBox(height: 2),
                  Text(text, style: TextStyle(fontSize: 14, height: 1.55, color: pal.ink)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DonationFieldRow extends StatelessWidget {
  final _DonationFieldSpec spec;
  final bool copied;
  final VoidCallback onCopy;

  const _DonationFieldRow({required this.spec, required this.copied, required this.onCopy});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: DecoratedBox(
        key: Key('donationField-${spec.id}'),
        decoration: BoxDecoration(
          color: pal.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: copied ? pal.primary.withValues(alpha: 0.45) : pal.hairline),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 4, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(spec.icon, color: pal.goldText, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(context.tr(spec.labelKey), style: TextStyle(color: pal.muted, fontSize: 13)),
                        if (copied)
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              context.tr('copied'),
                              key: Key('donationCopied-${spec.id}'),
                              style: TextStyle(color: pal.primary, fontSize: 12.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    SelectableText(
                      spec.value,
                      textDirection: spec.isLtr ? TextDirection.ltr : null,
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, color: pal.ink),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: Key('donationCopy-${spec.id}'),
                tooltip: copied ? context.tr('copied') : context.tr('copy'),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                icon: Icon(copied ? Icons.check_rounded : Icons.copy_rounded, color: pal.primary),
                onPressed: onCopy,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
