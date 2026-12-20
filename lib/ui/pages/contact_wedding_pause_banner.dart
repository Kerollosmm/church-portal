import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/assistant_notices.dart';
import '../../domain/booking_policy.dart' show isFastingSeasonKey;
import '../../domain/cairo_time.dart';
import '../../domain/coptic_feasts.dart' show copticMultiDayFastOn;
import '../../domain/features.dart';
import '../../domain/liturgical_guidance.dart';
import '../../domain/models.dart';
import '../../domain/schedule.dart' show activeSeasonsAt;

/// Accessible inline bilingual notice shown on `/contact` when wedding hall
/// bookings (`فرح`) are paused, reassuring visitors that condolence (`عزاء`)
/// bookings remain open in every season.
class ContactWeddingPauseBanner extends StatelessWidget {
  const ContactWeddingPauseBanner({
    super.key,
    required this.features,
    required this.seasons,
    required this.now,
  });

  final FeatureSettings features;
  final List<Season> seasons;
  final DateTime now;

  String _resolveNoticeText({required bool arabic}) {
    final presetNotice = resolveSeasonPresetNotice(features, seasons, now);
    final activeFastingSeason =
        activeSeasonsAt(seasons, now).where((s) => isFastingSeasonKey(s.key)).firstOrNull;
    final cairoToday = CairoTime.fromInstant(now);
    final activeFast = copticMultiDayFastOn(DateTime(cairoToday.year, cairoToday.month, cairoToday.day));
    return contactWeddingPauseNotice(
      arabic: arabic,
      presetNotice: presetNotice,
      activeFast: activeFast,
      activeFastingSeason: activeFastingSeason,
    );
  }

  @override
  Widget build(BuildContext context) {
    final noticeText = _resolveNoticeText(arabic: context.isAr);
    return Semantics(
      container: true,
      child: Container(
        key: const Key('contactWeddingPauseNotice'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: context.pal.notice,
          borderRadius: BorderRadius.circular(kBannerRadius),
          border: Border.all(color: context.pal.noticeEdge),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(Icons.info_outline_rounded, size: 18, color: context.pal.noticeInk),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                noticeText,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: context.pal.noticeInk, fontWeight: FontWeight.w600, height: 1.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
