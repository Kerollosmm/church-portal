// Lightweight shared custom-section widgets extracted from `category_page.dart`
// so `home_page.dart`, `app_shell.dart`, and `common.dart` do not pull the
// deferred `category_page.dart` chunk into `main.dart.js`.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/custom_content.dart';
import '../../domain/features.dart' show Sections;
import '../../state/providers.dart';
import 'cards.dart';
import 'common.dart';
import 'golden.dart';
import 'poster_system.dart' show PosterSurfaceCard, PosterSurfaceVariant;

/// Material icon for a category's admin-chosen icon key ([CategoryIcons]).
IconData categoryIcon(String key) => switch (key) {
      'church' => Icons.church_rounded,
      'people' => Icons.groups_rounded,
      'heart' => Icons.favorite_rounded,
      'book' => Icons.menu_book_rounded,
      'music' => Icons.queue_music_rounded,
      'medical' => Icons.local_hospital_rounded,
      'school' => Icons.school_rounded,
      'event' => Icons.event_rounded,
      'volunteer' => Icons.volunteer_activism_rounded,
      'donate' => Icons.savings_rounded,
      'info' => Icons.info_rounded,
      _ => Icons.star_rounded,
    };

/// Linked custom pages (`placement == 'section'`) for a built-in section page.
class BuiltInSectionPages extends ConsumerWidget {
  final String sectionId;
  const BuiltInSectionPages({super.key, required this.sectionId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(featuresProvider.select((f) => f.enabled(Sections.customPages)))) {
      return const SizedBox.shrink();
    }
    final pagesAsync = ref.watch(customPagesProvider);
    if (pagesAsync.hasError && !pagesAsync.hasValue) {
      return Padding(
        padding: const EdgeInsets.only(top: 16),
        child: ErrorState(onRetry: () => ref.invalidate(rawPagesProvider)),
      );
    }
    final pages = pagesAsync.value;
    if (pages == null) return const SizedBox.shrink();
    final hasScheduled = pages.any((p) => p.startsAt != null || p.endsAt != null);
    final now = hasScheduled ? ref.watch(customPagesScheduleNowProvider) : null;
    final list = sectionPages(sectionId, pages, now: now);
    if (list.isEmpty) return const SizedBox.shrink();
    return Reveal(
      child: Padding(
        padding: const EdgeInsets.only(top: 16),
        child: ResponsiveGrid(children: [
          for (final p in list) CustomPageCard(key: Key('sectionPage-${p.slug}'), page: p),
        ]),
      ),
    );
  }
}

/// Card linking to a custom page (used in section pages and featured home cards).
class CustomPageCard extends StatelessWidget {
  final CustomPage page;
  const CustomPageCard({super.key, required this.page});

  @override
  Widget build(BuildContext context) {
    final p = page;
    final title = context.pick(p.titleAr, p.titleEn);
    final sub = context.pick(p.subtitleAr, p.subtitleEn);
    return PosterSurfaceCard(
      variant: PosterSurfaceVariant.parchment,
      padding: EdgeInsets.zero,
      child: InkWell(
        excludeFromSemantics: true,
        canRequestFocus: false,
        onTap: () => context.go(p.path),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CardCover(
              collection: 'pages',
              itemStyle: '',
              image: p.image,
              label: title,
              enlargeOnTap: false,
              aspectRatio: 16 / 9,
              maxHeight: 160,
            ),
            Padding(
              padding: const EdgeInsets.all(Space.card),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                MergeSemantics(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      ExcludeSemantics(
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(color: context.pal.surfaceAlt, borderRadius: BorderRadius.circular(kIconTileRadius)),
                          child: Icon(Icons.article_rounded, color: context.pal.primary),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, height: 1.4)),
                      ),
                    ]),
                    if (sub.isNotEmpty) ...[
                      const SizedBox(height: Space.s),
                      Text(sub, style: const TextStyle(height: 1.6)),
                    ],
                  ]),
                ),
                const SizedBox(height: 10),
                ActionChipButton(
                  icon: Icons.arrow_forward_rounded,
                  label: context.tr('learnMore'),
                  semanticLabel: actionSemanticLabel(context.tr('learnMore'), title),
                  color: context.pal.bar,
                  onTap: () => context.go(p.path),
                ),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}
