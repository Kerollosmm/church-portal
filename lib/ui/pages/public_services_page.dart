import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/bidi.dart';
import '../../domain/booking_policy.dart';
import '../../domain/contact_categories.dart';
import '../../domain/custom_content.dart' show BuiltInSections;
import '../../domain/features.dart';
import '../../domain/item_detail.dart';
import '../../domain/models.dart';
import '../../domain/rules.dart';
import '../../state/contact_providers.dart';
import '../../state/providers.dart';
import '../widgets/cards.dart';
import '../widgets/common.dart';
import '../widgets/highlight_target.dart';
import '../widgets/poster_system.dart' show PosterSurfaceCard, PosterSurfaceVariant;

IconData facilityIcon(String t) => switch (t) {
      'nursery' => Icons.child_friendly_rounded,
      'employment' => Icons.work_rounded,
      'halls' => Icons.meeting_room_rounded,
      'service' => Icons.volunteer_activism_rounded,
      _ => Icons.domain_rounded,
    };

String _facilityFallbackDesc(BuildContext context, Facility f) => switch (f.type) {
      'nursery' => context.pick('خدمة الحضانة ورعاية الأطفال بالكنيسة.', 'Church nursery and child care.'),
      'employment' => context.pick('مكتب التوظيف والمساعدة في إيجاد فرص العمل.', 'Employment office connecting job seekers with opportunities.'),
      'halls' => context.pick('قاعات الكنيسة للمناسبات والاجتماعات.', 'Church halls for events and gatherings.'),
      'service' => context.pick('خدمات كنسية ومجتمعية لأبناء الكنيسة.', 'Church and community services.'),
      _ => context.pick('مرفق وخدمة متاحة بالكنيسة.', 'Facility and service available at the church.'),
    };

bool _isCompactFacility(BuildContext context, Facility f, {required bool hasHallRoute}) {
  final desc = context.pick(f.descAr, f.descEn).trim();
  final hours = context.pick(f.hoursAr, f.hoursEn).trim();
  final phone = f.details.showContacts ? f.phone.trim() : '';
  final wa = f.details.showContacts ? f.details.whatsapp.trim() : '';
  return desc.isEmpty && hours.isEmpty && phone.isEmpty && wa.isEmpty && f.image == null && !hasHallRoute;
}

String? _resolveHallsRoute(WidgetRef ref, bool weddingBookingOff) {
  final stored = ref.watch(contactSettingsProvider).value ?? ContactSettings.defaults;
  final seasons = ref.watch(seasonsProvider).value ?? const <Season>[];
  final now = ref.watch(seasonsScheduleNowProvider);
  final effectiveOff = isWeddingBookingEffectivelyOff(
    weddingBookingOff: weddingBookingOff,
    seasons: seasons,
    now: now,
  );
  final effectiveCfg = effectiveContactSettings(
    stored: stored,
    weddingBookingOff: weddingBookingOff,
    seasons: seasons,
    now: now,
  );
  return resolveHallBookingRoute(effectiveCfg, weddingBookingOff: effectiveOff);
}

class PublicServicesPage extends ConsumerWidget {
  final String? highlightId;
  const PublicServicesPage({super.key, this.highlightId});

  List<Widget> _buildFacilitySlivers(
    BuildContext context, {
    required List<Facility> fullCards,
    required List<Facility> compactItems,
    required String? hallRoute,
    required double maxWidth,
    required bool eager,
  }) {
    return [
      if (fullCards.isNotEmpty)
        SliverResponsiveGrid(
          maxWidth: maxWidth,
          equalRowHeights: true,
          eager: eager,
          itemCount: fullCards.length,
          itemBuilder: (context, i) {
            final f = fullCards[i];
            return HighlightTarget(
              highlighted: highlightId != null && highlightId == f.id,
              child: _FacilityCard(f, hallBookingRoute: f.type == 'halls' ? hallRoute : null),
            );
          },
        ),
      if (compactItems.isNotEmpty) ...[
        if (fullCards.isNotEmpty) const SliverToBoxAdapter(child: SizedBox(height: Space.l)),
        SliverToBoxAdapter(
          child: SectionTitle(
            context.tr('otherFacilities'),
            key: const Key('otherFacilitiesHeading'),
            icon: Icons.apps_rounded,
          ),
        ),
        SliverToBoxAdapter(
          child: Wrap(
            key: const Key('otherFacilitiesPills'),
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final f in compactItems)
                HighlightTarget(
                  highlighted: highlightId != null && highlightId == f.id,
                  child: _CompactFacilityPill(f),
                ),
            ],
          ),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final contactFormOn = ref.watch(featuresProvider.select((f) => f.enabled(Sections.contactForm)));
    final weddingBookingOff = ref.watch(featuresProvider.select((f) => f.weddingBookingOff));
    final facilitiesAsync = ref.watch(facilitiesProvider);
    final items = facilitiesAsync.value;
    final linked = (items == null ? !facilitiesAsync.hasError : items.isEmpty)
        ? linkedBuiltInState(ref, BuiltInSections.services)
        : (waiting: false, hasPages: false);
    final hasHalls = contactFormOn && (items?.any((f) => f.type == 'halls') ?? false);
    final hallRoute = hasHalls ? _resolveHallsRoute(ref, weddingBookingOff) : null;
    final eager = (highlightId ?? '').isNotEmpty;
    final fullCards = <Facility>[];
    final compactItems = <Facility>[];
    if (items != null) {
      for (final f in items) {
        final route = f.type == 'halls' ? hallRoute : null;
        if (_isCompactFacility(context, f, hasHallRoute: route != null)) {
          compactItems.add(f);
        } else {
          fullCards.add(f);
        }
      }
    }
    return PageBody(
      eager: eager,
      header: CustomizablePageHeader(
          pageKey: CustomizablePages.services,
          title: context.tr('publicServices'),
          subtitle: context.tr('dir_services'),
          icon: Icons.volunteer_activism_rounded),
      sliverBuilder: (context, maxWidth) => [
        sliverBox(const PageIntro(pageKey: CustomizablePages.services), revealKey: 'services-intro'),
        ...asyncSlivers<List<Facility>>(
          value: facilitiesAsync,
          linked: linked,
          onRetry: () => ref.invalidate(facilitiesProvider),
          header: SectionTitle(context.tr('facilities'), icon: Icons.domain_rounded),
          isEmpty: (d) => d.isEmpty,
          data: (_) => _buildFacilitySlivers(
            context,
            fullCards: fullCards,
            compactItems: compactItems,
            hallRoute: hallRoute,
            maxWidth: maxWidth,
            eager: eager,
          ),
        ),
      ],
    );
  }
}

class _CompactFacilityPill extends StatelessWidget {
  final Facility f;
  const _CompactFacilityPill(this.f);

  @override
  Widget build(BuildContext context) {
    final name = context.pick(f.nameAr, f.nameEn);
    final detail = cardDetailPath(DetailKind.facility, f.id, f.details, hasContent: itemHasDetailOnlyContent(f));
    final pal = context.pal;
    final key = ValueKey('compactFacility-${f.id}');
    final icon = Icon(facilityIcon(f.type), size: 18, color: pal.primary);
    final label = Text(name, style: TextStyle(fontWeight: FontWeight.w700, color: pal.ink));
    if (detail == null) {
      return Container(
        key: key,
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: pal.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: pal.ornamentLine),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            icon,
            const SizedBox(width: 8),
            Flexible(child: label),
          ],
        ),
      );
    }
    return OutlinedButton.icon(
      key: key,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        backgroundColor: pal.surface,
        foregroundColor: pal.ink,
        side: BorderSide(color: pal.ornamentLine),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      ),
      onPressed: () => context.go(detail),
      icon: icon,
      label: label,
    );
  }
}

class _FacilityCard extends StatelessWidget {
  final Facility f;
  final String? hallBookingRoute;
  const _FacilityCard(this.f, {this.hallBookingRoute});

  List<Widget> _cardActions(BuildContext context, String name) {
    final phone = f.details.showContacts ? f.phone.trim() : '';
    final wa = !f.details.showContacts
        ? ''
        : (f.details.whatsapp.trim().isNotEmpty
            ? f.details.whatsapp.trim()
            : (isEgyptianMobile(phone) ? phone : ''));
    return [
      if (hallBookingRoute != null)
        ActionChipButton(
          key: ValueKey('bookHall-${f.id}'),
          icon: Icons.event_available_rounded,
          label: context.tr('bookHall'),
          semanticLabel: actionSemanticLabel(context.tr('bookHall'), name),
          color: context.pal.primary,
          onTap: () => context.go(hallBookingRoute!),
        ),
      if (phone.isNotEmpty)
        ActionChipButton(
          icon: Icons.call,
          label: '${context.tr('call')} ${formatWesternBidi(phone)}',
          semanticLabel: actionSemanticLabel('${context.tr('call')} ${formatWesternBidi(phone)}', name),
          color: context.pal.bar,
          onTap: () => callPhone(phone),
        ),
      if (wa.isNotEmpty)
        ActionChipButton(
          icon: Icons.chat_rounded,
          label: context.tr('whatsapp'),
          semanticLabel: actionSemanticLabel(context.tr('whatsapp'), name),
          color: whatsappGreen,
          onTap: () => openWhatsApp(wa),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final name = isolateWesternNumeralsInText(context.pick(f.nameAr, f.nameEn), isRtl: context.isAr);
    final detail = cardDetailPath(DetailKind.facility, f.id, f.details, hasContent: itemHasDetailOnlyContent(f));
    final rawDesc = context.pick(f.descAr, f.descEn).trim();
    final desc = isolateWesternNumeralsInText(
      rawDesc.isNotEmpty ? rawDesc : _facilityFallbackDesc(context, f),
      isRtl: context.isAr,
    );
    final hours = isolateWesternNumeralsInText(context.pick(f.hoursAr, f.hoursEn), isRtl: context.isAr);
    final actions = _cardActions(context, name);
    return PosterSurfaceCard(
      variant: PosterSurfaceVariant.parchment,
      padding: EdgeInsets.zero,
      child: DetailTapArea(
        path: detail,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          CardCover(collection: 'facilities', itemStyle: f.imageStyle, image: f.image, label: name, enlargeOnTap: detail == null),
          Padding(
            padding: const EdgeInsets.all(Space.card),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                CardLead(
                  collection: 'facilities',
                  itemStyle: f.imageStyle,
                  image: f.image,
                  size: 56,
                  label: name,
                  enlargeOnTap: detail == null,
                  placeholder: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: context.pal.surfaceAlt, borderRadius: BorderRadius.circular(kIconTileRadius)),
                    child: Icon(facilityIcon(f.type), color: context.pal.primary),
                  ),
                ),
                Expanded(
                  child: Text(name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                ),
              ]),
              if (desc.isNotEmpty) ...[
                const SizedBox(height: Space.s),
                Text(desc, style: const TextStyle(height: 1.7)),
              ],
              if (hours.isNotEmpty) const SizedBox(height: Space.xs),
              IconLine(Icons.schedule_rounded, hours),
              if (actions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Wrap(spacing: 8, runSpacing: 8, children: actions),
                ),
              if (detail != null) DetailsLink(path: detail, title: name, id: f.id),
            ]),
          ),
        ]),
      ),
    );
  }
}
