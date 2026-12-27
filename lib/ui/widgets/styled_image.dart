import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/image_style.dart';
import '../../domain/media.dart';
import '../../state/providers.dart';
import 'golden.dart';
import 'item_image.dart';

/// The display style (ADR-023) of an item's image: the item's own
/// `imageStyle`, else the admin's section default, else the built-in one.
String resolveImageStyle(WidgetRef ref, String collection, String itemStyle) =>
    ref.watch(featuresProvider.select((f) => f.imageStyleFor(collection, itemStyle)));

/// Image shown on a card, or null when there is none or images are off.
MediaImage? _shown(WidgetRef ref, MediaImage? image) =>
    image != null && ref.watch(featuresProvider.select((f) => f.showImages)) ? image : null;

/// Saints' and priests' "card" images are tall portraits (4:5 aspect ratio).
bool _portrait(String collection) => collection == 'saints' || collection == 'priests';

/// Collections whose photos commonly feature people/faces and should align
/// toward the top so heads are never clipped by [BoxFit.cover].
bool _usesPortraitAlignment(String collection) =>
    _portrait(collection) || collection == 'meetings';

/// Cover at the top of a card for the `card` and `banner` styles. Renders
/// nothing (zero size, no gap) for `avatar`, a missing image or images off,
/// so a card without an image looks exactly as before.
///
/// Put it first in a `Card(clipBehavior: Clip.antiAlias)` column with
/// `crossAxisAlignment: stretch`.
class CardCover extends ConsumerWidget {
  final String collection;
  final String itemStyle;
  final MediaImage? image;
  final String label;
  final bool enlargeOnTap;
  final double? aspectRatio;
  final double? maxHeight;
  const CardCover({
    super.key,
    required this.collection,
    required this.itemStyle,
    required this.image,
    required this.label,
    this.enlargeOnTap = true,
    this.aspectRatio,
    this.maxHeight,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final img = _shown(ref, image);
    final style = resolveImageStyle(ref, collection, itemStyle);
    if (img == null || style == ImageStyles.avatar) return const SizedBox.shrink();
    final isPriest = collection == 'priests';
    final align = _usesPortraitAlignment(collection) ? kPortraitAlignment : Alignment.center;
    final priestFallback = isPriest ? const Center(child: HaloPortrait(size: 72, child: HaloCrossFill())) : null;
    if (style == ImageStyles.banner) {
      return FittedCover(
        key: const Key('cardBanner'),
        image: img,
        label: label,
        aspectRatio: aspectRatio ?? 16 / 7,
        maxHeight: maxHeight ?? 240,
        radius: 0,
        enlargeOnTap: enlargeOnTap,
        alignment: align,
        showRetryOnError: !isPriest,
        placeholder: priestFallback,
      );
    }
    final portrait = _portrait(collection);
    final isMilestone = collection == 'milestones';
    final useCover = _usesPortraitAlignment(collection) || isMilestone;
    return Padding(
      padding: isMilestone
          ? EdgeInsets.zero
          : const EdgeInsetsDirectional.fromSTEB(Space.m, Space.m, Space.m, 0),
      child: FittedCover(
        key: const Key('cardCover'),
        image: img,
        label: label,
        aspectRatio: aspectRatio ?? (portrait ? 4 / 5 : (isMilestone ? 16 / 10 : 4 / 3)),
        maxHeight: maxHeight ?? (portrait ? 360 : (isMilestone ? 260 : 280)),
        radius: isMilestone ? 0 : 14,
        enlargeOnTap: enlargeOnTap,
        alignment: isMilestone ? Alignment.topCenter : align,
        fit: useCover ? BoxFit.cover : BoxFit.contain,
        showRetryOnError: !isPriest,
        placeholder: priestFallback,
      ),
    );
  }
}

/// Leading slot of a card's title row. `avatar` style with an image: the
/// picture in a round gold halo. `card` / `banner` with an image: nothing
/// (the picture is the card's [CardCover]). No image: [placeholder] (the
/// section icon), or nothing at all (no gap) when there is no placeholder.
class CardLead extends ConsumerWidget {
  final String collection;
  final String itemStyle;
  final MediaImage? image;
  final String label;
  final bool enlargeOnTap;
  final Widget? placeholder;
  final double size;
  const CardLead({
    super.key,
    required this.collection,
    required this.itemStyle,
    required this.image,
    required this.label,
    this.enlargeOnTap = true,
    this.placeholder,
    this.size = 64,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final img = _shown(ref, image);
    final style = resolveImageStyle(ref, collection, itemStyle);
    final Widget? lead = img == null
        ? (placeholder == null ? null : ExcludeSemantics(child: placeholder))
        : style == ImageStyles.avatar
            ? HaloAvatar(
                key: const Key('cardAvatar'),
                image: img,
                size: size,
                label: label,
                enlargeOnTap: enlargeOnTap,
                showRetryOnError: collection != 'priests',
                alignment: _usesPortraitAlignment(collection) ? kPortraitAlignment : Alignment.center,
              )
            : null;
    if (lead == null) return const SizedBox.shrink();
    return Padding(padding: const EdgeInsetsDirectional.only(end: Space.m), child: lead);
  }
}

/// Round picture in a gold halo ring (the posters' saints).
class HaloAvatar extends ConsumerWidget {
  final MediaImage image;
  final double size;
  final String label;
  final bool enlargeOnTap;
  final Widget? placeholder;
  final AlignmentGeometry alignment;
  final bool showRetryOnError;
  const HaloAvatar({
    super.key,
    required this.image,
    required this.size,
    required this.label,
    this.enlargeOnTap = true,
    this.placeholder,
    this.alignment = kPortraitAlignment,
    this.showRetryOnError = true,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loader = ref.watch(mediaRepositoryProvider)?.load;
    final alt = imageAltFor(image.alt, label, english: !context.isAr);
    final coverCache = (size * MediaQuery.devicePixelRatioOf(context)).round().clamp(1, 720);
    return EnlargeableImage(
      image: image,
      loader: loader,
      label: alt,
      enlargeOnTap: enlargeOnTap,
      circle: true,
      builder: (context, onErrorChanged) => HaloPortrait(
        size: size,
        child: MediaImageView(
          image: image,
          loader: loader,
          semanticLabel: alt,
          coverCacheSize: coverCache,
          alignment: alignment,
          showRetryOnError: showRetryOnError,
          onErrorChanged: onErrorChanged,
          placeholder: placeholder ?? const HaloCrossFill(),
        ),
      ),
    );
  }
}

/// Clean framed cover image without blurred side-fill. Defaults to
/// [BoxFit.contain] so posters, banners, and custom-page images stay wholly
/// visible; portrait covers (saints, priests, meetings) opt into [BoxFit.cover]
/// with [kPortraitAlignment] so faces/heads are never clipped. The frame keeps
/// [aspectRatio] up to [maxHeight].
class FittedCover extends ConsumerWidget {
  final MediaImage image;
  final String label;
  final double aspectRatio;
  final double maxHeight;
  final double? maxWidth;
  final double radius;
  final bool enlargeOnTap;
  final AlignmentGeometry alignment;
  final BoxFit fit;
  final bool showRetryOnError;
  final Widget? placeholder;
  const FittedCover({
    super.key,
    required this.image,
    required this.label,
    this.aspectRatio = 4 / 3,
    this.maxHeight = 280,
    this.maxWidth,
    this.radius = 14,
    this.enlargeOnTap = true,
    this.alignment = Alignment.center,
    this.fit = BoxFit.contain,
    this.showRetryOnError = true,
    this.placeholder,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loader = ref.watch(mediaRepositoryProvider)?.load;
    final alt = imageAltFor(image.alt, label, english: !context.isAr);
    final pal = context.pal;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final viewportW = MediaQuery.sizeOf(context).width.clamp(200.0, 960.0);
    final slotW = maxWidth != null ? math.min(viewportW, maxWidth!) : viewportW;
    final coverCacheW = (slotW * dpr).round().clamp(1, 1280);
    return EnlargeableImage(
      image: image,
      loader: loader,
      label: alt,
      enlargeOnTap: enlargeOnTap,
      radius: radius,
      builder: (context, onErrorChanged) {
        // AspectRatio (not LayoutBuilder) so the cover also works inside
        // IntrinsicHeight (the meetings timeline): height = width / ratio, capped
        // at maxHeight.
        final framed = ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: AspectRatio(
            aspectRatio: aspectRatio,
            child: ColoredBox(
              color: pal.surfaceAlt,
              child: MediaImageView(
                image: image,
                loader: loader,
                fit: fit,
                alignment: alignment,
                semanticLabel: alt,
                cacheWidth: coverCacheW,
                showRetryOnError: showRetryOnError,
                onErrorChanged: onErrorChanged,
                placeholder: placeholder ??
                    Container(
                      key: const Key('coverLoadingPlaceholder'),
                      color: pal.surfaceAlt,
                      alignment: Alignment.center,
                      child: Icon(Icons.image_outlined, size: 32, color: pal.muted.withValues(alpha: 0.75)),
                    ),
              ),
            ),
          ),
        );
        return radius == 0 ? ClipRect(child: framed) : ClipRRect(borderRadius: BorderRadius.circular(radius), child: framed);
      },
    );
  }
}

/// Image on an item's detail page, in the item's display style: a large
/// halo for `avatar`, the framed portrait/card cover for `card`, full width for `banner`.
class DetailCover extends StatelessWidget {
  final String style;
  final MediaImage image;
  final String label;
  final bool portrait;
  const DetailCover({super.key, required this.style, required this.image, required this.label, this.portrait = false});

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final align = portrait ? kPortraitAlignment : Alignment.center;
    final portraitFallback = portrait ? const Center(child: HaloPortrait(size: 96, child: HaloCrossFill())) : null;
    return switch (style) {
      ImageStyles.avatar => Align(
          alignment: AlignmentDirectional.centerStart,
          child: HaloAvatar(image: image, size: narrow ? 148 : 180, label: label, alignment: align, showRetryOnError: !portrait),
        ),
      ImageStyles.banner => FittedCover(
          image: image,
          label: label,
          aspectRatio: 16 / 7,
          maxHeight: 360,
          radius: kPanelRadius,
          alignment: align,
          showRetryOnError: !portrait,
          placeholder: portraitFallback,
        ),
      _ => FittedCover(
          image: image,
          label: label,
          aspectRatio: portrait ? 4 / 5 : 4 / 3,
          maxHeight: portrait ? 480 : 420,
          radius: kPanelRadius,
          alignment: align,
          fit: portrait ? BoxFit.cover : BoxFit.contain,
          showRetryOnError: !portrait,
          placeholder: portraitFallback,
        ),
    };
  }
}
