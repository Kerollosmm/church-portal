import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/bidi.dart';
import '../../domain/custom_content.dart' show BuiltInSections;
import '../../domain/features.dart';
import '../../domain/item_detail.dart';
import '../../domain/models.dart';
import '../../domain/rules.dart';
import '../../domain/time_format.dart';
import '../../state/providers.dart';
import '../widgets/cards.dart';
import '../widgets/common.dart';
import '../widgets/highlight_target.dart';
import '../widgets/poster_system.dart' show PosterSurfaceCard, PosterSurfaceVariant;

const _categoryOrder = [
  'service', 'choir', 'hymns', 'youth', 'servants', 'media', 'drama', //
  'scouts', 'deacons', 'bible', 'summer', 'sports', 'exhibitions',
];

IconData activityIcon(String c) => switch (c) {
      'scouts' => Icons.hiking_rounded,
      'deacons' => Icons.menu_book_rounded,
      'hymns' => Icons.music_note_rounded,
      'bible' => Icons.auto_stories_rounded,
      'summer' => Icons.wb_sunny_rounded,
      'sports' => Icons.sports_soccer_rounded,
      'exhibitions' => Icons.storefront_rounded,
      'service' => Icons.volunteer_activism_rounded,
      'choir' => Icons.queue_music_rounded,
      'youth' => Icons.groups_2_rounded,
      'servants' => Icons.school_rounded,
      'media' => Icons.smart_display_rounded,
      'drama' => Icons.theater_comedy_rounded,
      _ => Icons.event_rounded,
    };

class ActivitiesPage extends ConsumerStatefulWidget {
  final String? initialCategory;
  final String? highlightId;
  const ActivitiesPage({super.key, this.initialCategory, this.highlightId});

  @override
  ConsumerState<ActivitiesPage> createState() => _ActivitiesPageState();
}

class _ActivitiesPageState extends ConsumerState<ActivitiesPage> {
  String _category = '';

  @override
  void initState() {
    super.initState();
    _category = widget.initialCategory?.trim() ?? '';
  }

  @override
  void didUpdateWidget(covariant ActivitiesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialCategory != widget.initialCategory) {
      _category = widget.initialCategory?.trim() ?? '';
    }
  }

  void _selectCategory(String cat) {
    if (_category == cat) return;
    setState(() => _category = cat);
    replaceRouteQueryParams(context, {'category': cat.isEmpty ? null : cat, 'highlight': null});
  }

  static String _normalizeCategory(String c) => _categoryOrder.contains(c) ? c : 'other';

  static String _categoryLabel(BuildContext context, String c) =>
      context.trOrNull('opt_$c') ?? context.tr('opt_other');

  static Map<String, List<Activity>> _groupActivities(List<Activity> items) {
    int idx(String c) {
      final i = _categoryOrder.indexOf(c);
      return i < 0 ? 99 : i;
    }

    // Stable: within a category the admin's order (already applied by the provider) is kept.
    final indexed = items.asMap().entries.toList()
      ..sort((a, b) {
        final c = idx(a.value.category).compareTo(idx(b.value.category));
        return c != 0 ? c : a.key.compareTo(b.key);
      });
    final grouped = <String, List<Activity>>{};
    for (final e in indexed) {
      grouped.putIfAbsent(_normalizeCategory(e.value.category), () => []).add(e.value);
    }
    return grouped;
  }

  List<Activity>? _lastActivities;
  Map<String, List<Activity>> _lastGrouped = const {};

  Map<String, List<Activity>> _memoizedGroupActivities(List<Activity> items) {
    if (!identical(items, _lastActivities)) {
      _lastActivities = items;
      _lastGrouped = _groupActivities(items);
    }
    return _lastGrouped;
  }

  Widget _buildCategoryChips(BuildContext context, List<String> categories, String selected) => Padding(
        padding: const EdgeInsets.only(top: Space.s),
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          ChoiceChip(
            key: const Key('activityCat-all'),
            label: Text(context.tr('allCategories')),
            selected: selected.isEmpty,
            labelStyle: TextStyle(
              color: selected.isEmpty ? context.pal.onBar : context.pal.primary,
              fontWeight: FontWeight.w700,
            ),
            onSelected: (_) => _selectCategory(''),
          ),
          for (final cat in categories)
            ChoiceChip(
              key: Key('activityCat-$cat'),
              label: Text(_categoryLabel(context, cat)),
              selected: selected == cat,
              labelStyle: TextStyle(
                color: selected == cat ? context.pal.onBar : context.pal.primary,
                fontWeight: FontWeight.w700,
              ),
              onSelected: (_) => _selectCategory(cat),
            ),
        ]),
      );

  List<Widget> _buildActivitySlivers(
    BuildContext context,
    Map<String, List<Activity>> grouped,
    double maxWidth,
    bool eager,
  ) {
    final categories = grouped.keys.toList();
    final selected = categories.length >= 2 && categories.contains(_category) ? _category : '';
    final visibleCategories = selected.isEmpty ? categories : [selected];
    return [
      if (categories.length >= 2) SliverToBoxAdapter(child: _buildCategoryChips(context, categories, selected)),
      for (final cat in visibleCategories) ...[
        SliverToBoxAdapter(
          child: SectionTitle(_categoryLabel(context, cat), key: Key('activityHeader-$cat'), icon: activityIcon(cat)),
        ),
        if (grouped[cat]!.length == 1)
          SliverToBoxAdapter(
            child: HighlightTarget(
              highlighted: widget.highlightId != null && widget.highlightId == grouped[cat]!.first.id,
              child: _ActivityCard(grouped[cat]!.first, wide: maxWidth >= 640),
            ),
          )
        else
          SliverResponsiveGrid(
            maxWidth: maxWidth,
            eager: eager,
            itemCount: grouped[cat]!.length,
            itemBuilder: (context, i) {
              final a = grouped[cat]![i];
              return HighlightTarget(
                highlighted: widget.highlightId != null && widget.highlightId == a.id,
                child: _ActivityCard(a),
              );
            },
          ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final activitiesAsync = ref.watch(activitiesProvider);
    final activities = activitiesAsync.value;
    final linked = activities != null && activities.isEmpty
        ? linkedBuiltInState(ref, BuiltInSections.activities)
        : (waiting: false, hasPages: false);
    final eager = (widget.highlightId ?? '').isNotEmpty;
    final grouped = activities != null ? _memoizedGroupActivities(activities) : const <String, List<Activity>>{};
    return PageBody(
      eager: eager,
      header: CustomizablePageHeader(
        pageKey: CustomizablePages.activities,
        title: context.tr('activities'),
        subtitle: context.tr('dir_act'),
        icon: Icons.groups_rounded,
        lastUpdated: activities == null ? null : latestUpdatedAt([for (final a in activities) a.updatedAt]),
      ),
      sliverBuilder: (context, maxWidth) => [
        sliverBox(const PageIntro(pageKey: CustomizablePages.activities), revealKey: 'activities-intro'),
        ...asyncSlivers<List<Activity>>(
          value: activitiesAsync,
          linked: linked,
          onRetry: () => ref.invalidate(activitiesProvider),
          isEmpty: (d) => d.isEmpty,
          data: (_) => _buildActivitySlivers(context, grouped, maxWidth, eager),
        ),
      ],
    );
  }
}

class _ActivityCard extends ConsumerWidget {
  final Activity a;
  final bool wide;
  const _ActivityCard(this.a, {this.wide = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final schedule = isolateWesternNumeralsInText(context.pick(a.scheduleAr, a.scheduleEn), isRtl: context.isAr);
    final title = isolateWesternNumeralsInText(context.pick(a.titleAr, a.titleEn), isRtl: context.isAr);
    final detail = cardDetailPath(DetailKind.activity, a.id, a.details, hasContent: itemHasDetailOnlyContent(a));
    final showLink = a.link.isNotEmpty && ref.watch(featuresProvider.select((f) => itemSocialsShown(a.details, f)));
    final showPhone = a.contactPhone.isNotEmpty && a.details.showContacts;
    final desc = isolateWesternNumeralsInText(context.pick(a.descAr, a.descEn), isRtl: context.isAr);
    final showImages = ref.watch(featuresProvider.select((f) => f.showImages));
    final linkLabel = _linkLabel(context, a.link);
    final iconPlaceholder = Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: context.pal.surfaceAlt, borderRadius: BorderRadius.circular(kIconTileRadius)),
      child: Icon(activityIcon(a.category), color: context.pal.primary),
    );
    final actions = Wrap(spacing: 8, runSpacing: 8, children: [
      if (showLink)
        ActionChipButton(
          icon: _linkIcon(a.link),
          label: linkLabel,
          semanticLabel: actionSemanticLabel(linkLabel, title),
          color: _linkColor(context, a.link),
          onTap: () => openUrl(a.link),
        ),
      if (showPhone) ...[
        ActionChipButton(
          icon: Icons.call,
          label: context.tr('call'),
          semanticLabel: actionSemanticLabel(context.tr('call'), title),
          color: context.pal.bar,
          onTap: () => callPhone(a.contactPhone),
        ),
        if (isEgyptianMobile(a.contactPhone))
          ActionChipButton(
            icon: Icons.chat_rounded,
            label: context.tr('whatsapp'),
            semanticLabel: actionSemanticLabel(context.tr('whatsapp'), title),
            color: whatsappGreen,
            onTap: () => openWhatsApp(a.contactPhone),
          ),
      ],
    ]);
    if (wide) {
      final hasImage = a.image != null && showImages;
      return PosterSurfaceCard(
        key: ValueKey('activityWideCard-${a.id}'),
        variant: PosterSurfaceVariant.parchment,
        padding: EdgeInsets.zero,
        child: DetailTapArea(
          path: detail,
          child: Padding(
            padding: const EdgeInsets.all(Space.card),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (hasImage) ...[
                SizedBox(
                  width: 220,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(kIconTileRadius),
                    child: FittedCover(
                      image: a.image!,
                      label: title,
                      aspectRatio: 16 / 10,
                      maxHeight: 160,
                      maxWidth: 220,
                      enlargeOnTap: detail == null,
                    ),
                  ),
                ),
                const SizedBox(width: Space.l),
              ] else ...[
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: context.pal.surfaceAlt,
                    borderRadius: BorderRadius.circular(kIconTileRadius),
                  ),
                  child: Icon(activityIcon(a.category), color: context.pal.primary, size: 30),
                ),
                const SizedBox(width: Space.m),
              ],
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17, height: 1.4)),
                  if (desc.isNotEmpty) ...[
                    const SizedBox(height: Space.xs),
                    Text(desc, style: const TextStyle(height: 1.7)),
                  ],
                  if (schedule.isNotEmpty || a.ageRange.isNotEmpty) ...[
                    const SizedBox(height: Space.s),
                    Wrap(spacing: 16, runSpacing: 4, children: [
                      if (schedule.isNotEmpty)
                        IconLine(Icons.schedule_rounded, '${context.tr('schedule')}: $schedule'),
                      if (a.ageRange.isNotEmpty)
                        IconLine(Icons.cake_outlined, '${context.tr('ages')}: ${formatWesternBidi(a.ageRange)}'),
                    ]),
                  ],
                  if (showLink || showPhone) ...[
                    const SizedBox(height: 10),
                    actions,
                  ],
                  if (detail != null) DetailsLink(path: detail, title: title, id: a.id),
                ]),
              ),
            ]),
          ),
        ),
      );
    }
    return PosterSurfaceCard(
      variant: PosterSurfaceVariant.parchment,
      padding: EdgeInsets.zero,
      child: DetailTapArea(
        path: detail,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          CardCover(
              collection: 'activities', itemStyle: a.imageStyle, image: a.image, label: title, enlargeOnTap: detail == null),
          Padding(
        padding: const EdgeInsets.all(Space.card),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            CardLead(
              collection: 'activities',
              itemStyle: a.imageStyle,
              image: a.image,
              size: 56,
              label: title,
              enlargeOnTap: detail == null,
              placeholder: iconPlaceholder,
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
          if (schedule.isNotEmpty || a.ageRange.isNotEmpty) const SizedBox(height: Space.s),
          IconLine(Icons.schedule_rounded, schedule.isEmpty ? '' : '${context.tr('schedule')}: $schedule'),
          IconLine(Icons.cake_outlined, a.ageRange.isEmpty ? '' : '${context.tr('ages')}: ${formatWesternBidi(a.ageRange)}'),
          if (showLink || showPhone) ...[
            const SizedBox(height: 8),
            actions,
          ],
          if (detail != null) DetailsLink(path: detail, title: title, id: a.id),
        ]),
      ),
        ]),
      ),
    );
  }
}

bool _hostMatches(String url, List<String> domains) {
  final host = Uri.tryParse(url.trim())?.host.toLowerCase() ?? '';
  if (host.isEmpty) return false;
  return domains.any((d) => host == d || host.endsWith('.$d'));
}

bool _isFacebookUrl(String url) => _hostMatches(url, const ['facebook.com', 'fb.com', 'fb.me']);

bool _isYouTubeUrl(String url) => _hostMatches(url, const ['youtube.com', 'youtu.be']);

bool _isInstagramUrl(String url) => _hostMatches(url, const ['instagram.com']);

String _linkLabel(BuildContext context, String url) {
  if (_isFacebookUrl(url)) return context.tr('facebookPage');
  if (_isYouTubeUrl(url)) return context.tr('youtubeChannel');
  if (_isInstagramUrl(url)) return context.tr('instagram');
  return context.tr('openPage');
}

IconData _linkIcon(String url) => _isYouTubeUrl(url)
    ? Icons.smart_display_rounded
    : _isFacebookUrl(url)
        ? Icons.facebook
        : _isInstagramUrl(url)
            ? Icons.photo_camera_rounded
            : Icons.open_in_new_rounded;

Color _linkColor(BuildContext context, String url) => _isYouTubeUrl(url)
    ? youtubeRed
    : _isFacebookUrl(url)
        ? facebookBlue
        : _isInstagramUrl(url)
            ? instagramPink
            : context.pal.bar;
