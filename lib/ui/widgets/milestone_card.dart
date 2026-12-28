import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/image_style.dart';
import '../../domain/item_detail.dart';
import '../../domain/models.dart';
import 'cards.dart';
import 'common.dart';
import 'poster_system.dart';

/// One church milestone («محطات تاريخية»): year, title, short text, optional
/// cover / lead image and the "Details" link. Shared by the Home "Our story"
/// block and the About page's «محطات الكنيسة» section (ADR-052) so both show
/// the same card.
class MilestoneCard extends StatelessWidget {
  final Milestone m;
  const MilestoneCard(this.m, {super.key});

  IconData get _icon => switch (m.icon) {
        'church' => Icons.church_rounded,
        'people' => Icons.diversity_3_rounded,
        'altar' => Icons.local_fire_department_rounded,
        'pope' => Icons.workspace_premium_rounded,
        _ => Icons.star_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final poster = pal.poster;
    final title = localProseDigits(context, context.pick(m.titleAr, m.titleEn));
    final detail =
        cardDetailPath(DetailKind.milestone, m.id, m.details, hasContent: itemDetailsHasDetailOnlyContent(m.details));
    final desc = localProseDigits(context, context.pick(m.descAr, m.descEn));
    final iconBadge = ExcludeSemantics(
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: pal.ornament.withValues(alpha: pal.dark ? 0.24 : 0.18),
          shape: BoxShape.circle,
          border: Border.all(color: poster.goldBorder),
        ),
        child: Icon(_icon, size: 20, color: pal.primary),
      ),
    );
    return PosterSurfaceCard(
      variant: PosterSurfaceVariant.parchment,
      padding: EdgeInsets.zero,
      child: DetailTapArea(
        path: detail,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          CardCover(collection: 'milestones', itemStyle: m.imageStyle, image: m.image, label: title, enlargeOnTap: detail == null),
          Padding(
            padding: const EdgeInsets.all(Space.card),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                if (m.image != null && m.imageStyle == ImageStyles.avatar)
                  CardLead(
                    collection: 'milestones',
                    itemStyle: m.imageStyle,
                    image: m.image,
                    size: 48,
                    label: title,
                    enlargeOnTap: detail == null,
                    placeholder: iconBadge,
                  )
                else ...[
                  iconBadge,
                  const SizedBox(width: 10),
                ],
                if (m.year != null)
                  Flexible(
                    child: Text(localDigits(context, '${m.year}'),
                        style: displayStyle(context, size: 22, color: pal.goldText)),
                  ),
              ]),
              const SizedBox(height: Space.s),
              Text(title, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: poster.parchmentInk)),
              if (desc.isNotEmpty) ...[
                const SizedBox(height: Space.xs),
                Text(desc, style: TextStyle(color: poster.parchmentMuted, height: 1.6, fontSize: 14)),
              ],
              if (detail != null) ...[
                const SizedBox(height: Space.s),
                DetailsLink(path: detail, title: title, id: m.id),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}
