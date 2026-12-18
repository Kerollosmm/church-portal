import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/contact_categories.dart';
import '../../domain/features.dart';
import '../../domain/item_detail.dart';
import '../../domain/models.dart';
import '../../domain/rules.dart';
import '../../state/contact_providers.dart';
import '../../state/providers.dart';
import '../widgets/cards.dart';
import '../widgets/common.dart';
import '../widgets/highlight_target.dart';

IconData facilityIcon(String t) => switch (t) {
      'nursery' => Icons.child_friendly_rounded,
      'employment' => Icons.work_rounded,
      'halls' => Icons.meeting_room_rounded,
      'service' => Icons.volunteer_activism_rounded,
      _ => Icons.domain_rounded,
    };

class PublicServicesPage extends ConsumerWidget {
  final String? highlightId;
  const PublicServicesPage({super.key, this.highlightId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final contactFormOn = ref.watch(featuresProvider.select((f) => f.enabled(Sections.contactForm)));
    final weddingBookingOff = ref.watch(featuresProvider.select((f) => f.weddingBookingOff));
    return PageBody(
      eager: (highlightId ?? '').isNotEmpty,
      header: CustomizablePageHeader(
          pageKey: CustomizablePages.services,
          title: context.tr('publicServices'),
          subtitle: context.tr('dir_services'),
          icon: Icons.volunteer_activism_rounded),
      children: [
        const PageIntro(pageKey: CustomizablePages.services),
        AsyncSection<List<Facility>>(
          provider: facilitiesProvider,
          retry: facilitiesProvider,
          header: SectionTitle(context.tr('facilities'), icon: Icons.domain_rounded),
          isEmpty: (d) => d.isEmpty,
          builder: (context, items) {
            final hasHalls = contactFormOn && items.any((f) => f.type == 'halls');
            final hallRoute = hasHalls
                ? resolveHallBookingRoute(
                    ref.watch(contactSettingsProvider).value ?? ContactSettings.defaults,
                    weddingBookingOff: weddingBookingOff,
                  )
                : null;
            return ResponsiveGrid(children: [
              for (final f in items)
                HighlightTarget(
                  highlighted: highlightId != null && highlightId == f.id,
                  child: _FacilityCard(f, hallBookingRoute: f.type == 'halls' ? hallRoute : null),
                ),
            ]);
          },
        ),
      ],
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
          label: '${context.tr('call')} ${ltrIsolate(phone)}',
          semanticLabel: actionSemanticLabel('${context.tr('call')} ${ltrIsolate(phone)}', name),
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
    final name = context.pick(f.nameAr, f.nameEn);
    final detail = cardDetailPath(DetailKind.facility, f.id, f.details, hasContent: itemHasDetailOnlyContent(f));
    final desc = context.pick(f.descAr, f.descEn);
    final actions = _cardActions(context, name);
    return Card(
      clipBehavior: Clip.antiAlias,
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
              if (context.pick(f.hoursAr, f.hoursEn).isNotEmpty) const SizedBox(height: Space.xs),
              IconLine(Icons.schedule_rounded, context.pick(f.hoursAr, f.hoursEn)),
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
