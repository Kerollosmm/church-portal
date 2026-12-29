import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/models.dart';
import '../../domain/rules.dart';
import '../widgets/cards.dart';
import '../widgets/common.dart';
import '../widgets/poster_system.dart';
import 'home_page.dart' show PhoneRow;

const Map<String, List<String>> contactInfoColumnStrings = {
  'copyAddress': ['نسخ العنوان', 'Copy address'],
  'social': ['تابعنا', 'Follow us'],
  'transport': ['المواصلات', 'Getting here'],
  'addressCopyFailed': ['تعذّر نسخ العنوان: {a}', 'Could not copy the address: {a}'],
};

/// Whether [s] has at least one non-empty configured social link URL.
bool hasConfiguredSocials(ChurchSettings s) =>
    [s.whatsappChannel, s.whatsapp, s.facebook, s.youtube, s.instagram].any((u) => u.trim().isNotEmpty);

/// Parish contact info column displayed beside (or above) [ContactForm]:
/// phones, social channels, address, transport directions, and quick actions.
class ContactInfoColumn extends StatelessWidget {
  final ChurchSettings s;
  final bool showInfo;
  final bool showSocial;
  final GlobalKey? phonesKey;
  final GlobalKey? addressKey;
  final Widget? mapSection;

  const ContactInfoColumn({
    super.key,
    required this.s,
    this.showInfo = true,
    this.showSocial = true,
    this.phonesKey,
    this.addressKey,
    this.mapSection,
  });

  bool get _hasSocials => hasConfiguredSocials(s);

  bool get _hasDestination {
    if (s.mapsQuery.trim().isNotEmpty) return true;
    if (s.lat != null && s.lng != null) return true;
    return s.addressAr.trim().isNotEmpty;
  }

  Widget? _buildAddressActions(BuildContext context, String address) {
    final hasDirections = _hasDestination;
    final hasAddress = address.isNotEmpty;
    if (!hasDirections && !hasAddress) return null;
    final pal = context.pal;
    final poster = pal.poster;
    final secondaryBtnStyle = OutlinedButton.styleFrom(
      minimumSize: const Size(48, 48),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      backgroundColor: poster.parchmentSurface,
      foregroundColor: poster.parchmentInk,
      side: BorderSide(color: poster.goldBorder, width: 1.2),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      shape: const StadiumBorder(),
      textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 13.5),
    );
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.start,
        spacing: 6,
        runSpacing: 6,
        children: [
          if (hasDirections) ...[
            FilledButton.icon(
              key: const Key('addressDirectionsBtn'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(48, 48),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                shape: const StadiumBorder(),
              ),
              onPressed: () => openUrl(mapsDirectionsUrl(s)),
              icon: const Icon(Icons.directions),
              label: Text(context.tr('directions')),
            ),
            OutlinedButton.icon(
              key: const Key('addressOpenMapsBtn'),
              style: secondaryBtnStyle,
              onPressed: () => openUrl(mapsSearchUrl(s)),
              icon: Icon(Icons.location_on_outlined, color: pal.primary),
              label: Text(context.tr('openInMaps')),
            ),
          ],
          if (hasAddress)
            OutlinedButton.icon(
              key: const Key('addressCopyBtn'),
              style: secondaryBtnStyle,
              onPressed: () => copyTextWithFeedback(
                context,
                text: address,
                copiedMessage: context.tr('copied'),
                copyFailedMessage: context.tr('addressCopyFailed', {'a': address}),
              ),
              icon: Icon(Icons.copy_rounded, size: 18, color: pal.primary),
              label: Text(context.tr('copyAddress')),
            ),
        ],
      ),
    );
  }

  Widget _posterSocialPill(
    BuildContext context, {
    required IconData icon,
    required String label,
    Color? accentColor,
    required VoidCallback onTap,
  }) {
    final pal = context.pal;
    final poster = pal.poster;
    final pillBg = pal.dark ? pal.surface : poster.parchmentSurface;
    final medallionBg = accentColor != null
        ? accentColor.withValues(alpha: pal.dark ? 0.28 : 0.14)
        : poster.gold.withValues(alpha: pal.dark ? 0.24 : 0.16);
    final effectiveMedallionBg = Color.alphaBlend(medallionBg, pillBg);
    final iconColor = pal.dark
        ? poster.parchmentInk
        : readableOn(accentColor ?? pal.primary, [effectiveMedallionBg, pillBg]);
    return OutlinedButton.icon(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: pillBg,
        foregroundColor: poster.parchmentInk,
        side: BorderSide(color: poster.goldBorder, width: 1.2),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 13.5),
      ),
      icon: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          color: effectiveMedallionBg,
          shape: BoxShape.circle,
          border: Border.all(color: poster.gold.withValues(alpha: 0.35), width: 0.8),
        ),
        child: Icon(icon, size: 15, color: iconColor),
      ),
      label: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) {
    registerStrings(contactInfoColumnStrings);
    final address = context.pick(s.addressAr, s.addressEn).trim();
    final displayAddress = context.isAr ? localizeArabicDisplayDigits(address) : address;
    final transport = formatTransportDisplay(context.pick(s.transportAr, s.transportEn), arabic: context.isAr);
    final addressActions = _buildAddressActions(context, address);
    final hasPrecedingCards = showInfo || (showSocial && _hasSocials);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (showInfo && s.phones.isNotEmpty) ...[
        PosterSurfaceCard(
          key: phonesKey,
          variant: PosterSurfaceVariant.parchment,
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            PosterSectionHeader(title: context.tr('phones'), titleSize: 20),
            const SizedBox(height: 8),
            for (final p in s.phones) PhoneRow(phone: p),
          ]),
        ),
        const SizedBox(height: 10),
      ],
      if (showInfo) ...[
        PosterSurfaceCard(
          key: addressKey,
          variant: PosterSurfaceVariant.parchment,
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            PosterSectionHeader(title: context.tr('address'), titleSize: 20),
            const SizedBox(height: 8),
            IconLine(Icons.location_on_outlined, displayAddress,
                style: TextStyle(fontWeight: FontWeight.w700, height: 1.5, color: context.pal.poster.parchmentInk)),
            Divider(height: 20, color: context.pal.poster.goldBorder.withValues(alpha: 0.35)),
            Text(context.tr('transport'),
                style: TextStyle(fontWeight: FontWeight.w800, color: context.pal.poster.parchmentInk)),
            const SizedBox(height: 4),
            IconLine(Icons.directions_bus_outlined, transport,
                style: TextStyle(height: 1.5, color: context.pal.poster.parchmentMuted)),
            if (addressActions != null) ...[
              const SizedBox(height: 10),
              addressActions,
            ],
          ]),
        ),
        if (showSocial && _hasSocials) const SizedBox(height: 10),
      ],
      if (showSocial && _hasSocials)
        PosterSurfaceCard(
          variant: PosterSurfaceVariant.parchment,
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            PosterSectionHeader(title: context.tr('social'), titleSize: 20),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: Wrap(alignment: WrapAlignment.start, spacing: 6, runSpacing: 6, children: [
                if (s.whatsappChannel.trim().isNotEmpty)
                  _posterSocialPill(
                    context,
                    icon: Icons.forum_rounded,
                    label: context.tr('whatsappChannel'),
                    accentColor: whatsappGreen,
                    onTap: () => openUrl(s.whatsappChannel),
                  ),
                if (s.whatsapp.trim().isNotEmpty)
                  _posterSocialPill(
                    context,
                    icon: Icons.chat_bubble_rounded,
                    label: context.tr('whatsapp'),
                    accentColor: whatsappGreen,
                    onTap: () => openWhatsApp(s.whatsapp),
                  ),
                if (s.facebook.trim().isNotEmpty)
                  _posterSocialPill(
                    context,
                    icon: Icons.facebook,
                    label: context.tr('facebook'),
                    onTap: () => openUrl(s.facebook),
                  ),
                if (s.youtube.trim().isNotEmpty)
                  _posterSocialPill(
                    context,
                    icon: Icons.play_circle_filled_rounded,
                    label: context.tr('youtube'),
                    onTap: () => openUrl(s.youtube),
                  ),
                if (s.instagram.trim().isNotEmpty)
                  _posterSocialPill(
                    context,
                    icon: Icons.photo_camera_rounded,
                    label: context.tr('instagram'),
                    onTap: () => openUrl(s.instagram),
                  ),
              ]),
            ),
          ]),
        ),
      if (mapSection != null) ...[
        if (hasPrecedingCards) const SizedBox(height: 10),
        mapSection!,
      ],
    ]);
  }
}
