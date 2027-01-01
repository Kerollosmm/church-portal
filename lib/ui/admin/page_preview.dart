import 'dart:typed_data';
import 'dart:ui' show ImageFilter;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/media_repository.dart';
import '../../domain/cairo_time.dart';
import '../../domain/custom_content.dart';
import '../../domain/features.dart' show FeatureSettings, Sections;
import '../../state/providers.dart';
import '../pages/custom_page.dart' show PageBlockView;
import '../widgets/common.dart' show kMaxContentWidth;
import '../widgets/golden.dart' show ArtAssets, HeroStage, PosterHeading, TextScrim, TitleRibbon;
import '../widgets/styled_image.dart' show FittedCover;
import 'admin_strings.dart' show registerAdminStrings;

/// Fullscreen preview of an unsaved [CustomPage] draft from the admin editor.
///
/// Renders the golden-hour header, optional pending or saved hero cover, and
/// visible [PageBlockView] blocks while keeping admin chrome in the admin's UI
/// language and intercepting links/buttons with a safe SnackBar notice.
class PagePreviewScreen extends StatefulWidget {
  final CustomPage page;
  final Uint8List? pendingHeroBytes;
  final String pendingHeroAlt;
  final MediaRepository? media;
  final bool englishEnabled;
  final FeatureSettings features;
  final Set<String>? pageSlugs;
  final Set<String>? categorySlugs;
  final DateTime Function()? now;

  const PagePreviewScreen({
    super.key,
    required this.page,
    this.pendingHeroBytes,
    this.pendingHeroAlt = '',
    this.media,
    this.englishEnabled = true,
    this.features = const FeatureSettings(),
    this.pageSlugs,
    this.categorySlugs,
    this.now,
  });

  @override
  State<PagePreviewScreen> createState() => _PagePreviewScreenState();
}

class _PagePreviewScreenState extends State<PagePreviewScreen> {
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();
  late Locale _previewLocale;
  bool _initializedLocale = false;
  bool _showHiddenBlocks = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initializedLocale) {
      _initializedLocale = true;
      final adminLocale = Localizations.localeOf(context);
      _previewLocale = widget.englishEnabled
          ? (adminLocale.languageCode == 'en' ? const Locale('en') : const Locale('ar'))
          : const Locale('ar');
    }
  }

  @override
  void didUpdateWidget(covariant PagePreviewScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.englishEnabled && _previewLocale.languageCode != 'ar') {
      _previewLocale = const Locale('ar');
    }
  }

  void _toggleLanguage() {
    setState(() {
      _previewLocale = _previewLocale.languageCode == 'ar'
          ? const Locale('en')
          : const Locale('ar');
    });
  }

  void _showPreviewLinkNotice(String url) {
    final messenger = _messengerKey.currentState;
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(context.tr('previewLinkDisabled', {'url': url}))),
      );
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final p = widget.page;
    final previewDir = _previewLocale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr;
    final nowInstant = widget.now?.call() ?? CairoTime.now();
    final nowUtc = nowInstant.toUtc();
    final outsideSchedule = !isWithinSchedule(p.startsAt?.toUtc(), p.endsAt?.toUtc(), nowUtc);
    final isExpired = outsideSchedule && p.endsAt != null && nowUtc.isAfter(p.endsAt!.toUtc());
    final isScheduled = outsideSchedule && !isExpired && p.startsAt != null && nowUtc.isBefore(p.startsAt!.toUtc());
    final nonEmptyBlocks = [for (final b in parseCustomPageBlocks(p)) if (!b.isEmpty) b];
    final visibleBlocks = <PageBlock>[];
    final hiddenBlocks = <({int index, PageBlock block, PageBlockHiddenReason reason})>[];
    for (var i = 0; i < nonEmptyBlocks.length; i++) {
      final b = nonEmptyBlocks[i];
      final reason = pageBlockHiddenReason(
        b,
        features: widget.features,
        pageSlugs: widget.pageSlugs,
        categorySlugs: widget.categorySlugs,
        now: nowInstant,
      );
      if (reason == null) {
        visibleBlocks.add(b);
      } else {
        hiddenBlocks.add((index: i + 1, block: b, reason: reason));
      }
    }
    final hiddenBlockCount = hiddenBlocks.length;
    final showImages = widget.features.showImages;
    final customPagesOff = !widget.features.enabled(Sections.customPages);

    return ScaffoldMessenger(
      key: _messengerKey,
      child: Scaffold(
      backgroundColor: context.pal.background,
      appBar: AppBar(
        title: Text(context.tr('previewPage'), overflow: TextOverflow.ellipsis),
        actions: [
          if (widget.englishEnabled)
            TextButton.icon(
              key: const Key('preview-lang-toggle'),
              onPressed: _toggleLanguage,
              icon: Icon(Icons.translate_rounded, size: 18, color: context.pal.ink),
              label: Text(
                _previewLocale.languageCode == 'ar' ? 'English' : 'العربية',
                style: TextStyle(color: context.pal.ink, fontWeight: FontWeight.w700),
              ),
            ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            key: const Key('preview-unsaved-banner'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: context.pal.surfaceAlt,
              border: Border(bottom: BorderSide(color: context.pal.hairline)),
            ),
            child: Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.visibility_outlined, size: 18, color: context.pal.primary),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        context.tr('previewUnsavedBanner'),
                        style: TextStyle(fontWeight: FontWeight.w700, color: context.pal.ink),
                      ),
                    ),
                  ],
                ),
                if (!p.visible)
                  _PreviewStatusPill(
                    key: const Key('preview-hidden-badge'),
                    label: context.tr('previewHiddenBadge'),
                    bg: context.pal.alertGround,
                    fg: context.pal.alert,
                  ),
                if (customPagesOff)
                  _PreviewStatusPill(
                    key: const Key('preview-custom-pages-off-badge'),
                    label: context.tr('previewCustomPagesOffBadge'),
                    bg: context.pal.alertGround,
                    fg: context.pal.alert,
                  ),
                if (isScheduled)
                  _PreviewStatusPill(
                    key: const Key('preview-scheduled-badge'),
                    label: context.tr('previewScheduledBadge'),
                    bg: context.pal.surface,
                    fg: context.pal.goldText,
                  ),
                if (isExpired)
                  _PreviewStatusPill(
                    key: const Key('preview-expired-badge'),
                    label: context.tr('previewExpiredBadge'),
                    bg: context.pal.surface,
                    fg: context.pal.muted,
                  ),
                if (!showImages)
                  _PreviewStatusPill(
                    key: const Key('preview-images-off-badge'),
                    label: context.tr('previewImagesOffBadge'),
                    bg: context.pal.surface,
                    fg: context.pal.goldText,
                  ),
                if (hiddenBlockCount > 0)
                  _PreviewStatusPill(
                    key: const Key('preview-hidden-blocks-badge'),
                    label: context.tr('previewHiddenBlocksBadge', {
                      'n': '$hiddenBlockCount',
                    }),
                    bg: context.pal.surface,
                    fg: context.pal.goldText,
                    expanded: _showHiddenBlocks,
                    onTap: () => setState(() => _showHiddenBlocks = !_showHiddenBlocks),
                  ),
              ],
            ),
          ),
          if (_showHiddenBlocks && hiddenBlocks.isNotEmpty)
            Container(
              key: const Key('preview-hidden-blocks-panel'),
              width: double.infinity,
              decoration: BoxDecoration(
                color: context.pal.surface,
                border: Border(bottom: BorderSide(color: context.pal.hairline)),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        context.tr('previewHiddenBlocksPanelTitle'),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: context.pal.goldText,
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (var i = 0; i < hiddenBlocks.length; i++) ...[
                        if (i > 0) const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: context.pal.surfaceAlt,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: context.pal.hairline),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                _hiddenBlockHeading(context, hiddenBlocks[i].index, hiddenBlocks[i].block),
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: context.pal.ink,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _hiddenReasonText(context, hiddenBlocks[i].reason),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: context.pal.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          Expanded(
            child: Directionality(
              textDirection: previewDir,
              child: Localizations.override(
                context: context,
                locale: _previewLocale,
                child: Builder(
                  builder: (previewCtx) {
                    final rawTitle = previewCtx.pick(p.titleAr.trim(), p.titleEn.trim());
                    final title = rawTitle.isEmpty ? previewCtx.tr('previewUntitled') : rawTitle;
                    final subtitle = previewCtx.pick(p.subtitleAr.trim(), p.subtitleEn.trim());
                    final pendingHero = showImages ? widget.pendingHeroBytes : null;
                    final hero = showImages ? p.image : null;
                    final hasHero = pendingHero != null || hero != null;

                    final w = MediaQuery.sizeOf(previewCtx).width;
                    final wide = w >= 900;
                    final phone = w < 600;
                    final headerPad = phone ? 16.0 : (wide ? 40.0 : 24.0);
                    final bodyPad = phone ? 16.0 : 24.0;

                    final header = Stack(
                      children: [
                        Positioned.fill(
                          child: HeroStage(
                            image: phone ? ArtAssets.heroWideSmall : ArtAssets.heroWide,
                            alignment: const Alignment(0, -0.35),
                            motion: false,
                            tint: false,
                            rays: 1,
                          ),
                        ),
                        Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(headerPad, wide ? 44 : 40, headerPad, wide ? 52 : 36),
                              child: SizedBox(
                                width: double.infinity,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    TextScrim(
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 10),
                                        child: PosterHeading(
                                          title,
                                          size: wide ? 54 : (phone ? 34 : 44),
                                          glow: true,
                                        ),
                                      ),
                                    ),
                                    if (subtitle.isNotEmpty) ...[
                                      const SizedBox(height: 10),
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(maxWidth: 720),
                                        child: TitleRibbon(subtitle),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );

                    final article = SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          header,
                          Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
                              child: Padding(
                                padding: EdgeInsets.fromLTRB(bodyPad, 20, bodyPad, 32),
                                child: Center(
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(maxWidth: 700),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [
                                        if (pendingHero != null)
                                          Padding(
                                            padding: const EdgeInsets.only(bottom: 16),
                                            child: _PendingHeroCover(
                                              bytes: pendingHero,
                                              semanticLabel:
                                                  widget.pendingHeroAlt.isEmpty ? title : widget.pendingHeroAlt,
                                            ),
                                          )
                                        else if (hero != null)
                                          Padding(
                                            padding: const EdgeInsets.only(bottom: 16),
                                            child: FittedCover(
                                              key: const Key('pageHero'),
                                              image: hero,
                                              label: title,
                                              aspectRatio: 16 / 7,
                                              maxHeight: 420,
                                              enlargeOnTap: false,
                                            ),
                                          ),
                                        if (visibleBlocks.isEmpty)
                                          Padding(
                                            key: const Key('preview-empty-content'),
                                            padding: const EdgeInsets.symmetric(vertical: 24),
                                            child: Center(
                                              child: Text(
                                                previewCtx.tr('previewEmptyContent'),
                                                textAlign: TextAlign.center,
                                                style: TextStyle(color: previewCtx.pal.muted, fontSize: 15),
                                              ),
                                            ),
                                          ),
                                        for (var i = 0; i < visibleBlocks.length; i++)
                                          Padding(
                                            padding: EdgeInsets.only(
                                              top: (visibleBlocks[i].type == BlockTypes.heading &&
                                                      (i > 0 || hasHero))
                                                  ? 12
                                                  : 0,
                                              bottom: 16,
                                            ),
                                            child: PageBlockView(
                                              block: visibleBlocks[i],
                                              onLinkTap: _showPreviewLinkNotice,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );

                    // Provide MediaRepository (or default null scope) so FittedCover
                    // resolves inline/url images even under bare test harnesses.
                    return ProviderScope(
                      key: ValueKey(widget.media != null),
                      overrides: [
                        if (widget.media != null) mediaRepositoryProvider.overrideWithValue(widget.media),
                      ],
                      child: article,
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }
  String _hiddenBlockHeading(BuildContext context, int index, PageBlock block) {
    final typeKey = 'opt_${block.type}';
    final localizedType = context.tr(typeKey);
    final typeLabel = localizedType == typeKey ? block.type : localizedType;
    final label = context.pick(block.textAr.trim(), block.textEn.trim());
    if (label.isNotEmpty) return '$index. $typeLabel — $label';
    final url = block.url.trim();
    if (block.type != BlockTypes.image && url.isNotEmpty) {
      return '$index. $typeLabel — $url';
    }
    return '$index. $typeLabel';
  }

  String _hiddenReasonText(BuildContext context, PageBlockHiddenReason reason) => switch (reason) {
        PageBlockHiddenReason.imagesDisabled => context.tr('previewHiddenReasonImagesOff'),
        PageBlockHiddenReason.sectionPausedByPreset => context.tr('previewHiddenReasonPausedByPreset'),
        PageBlockHiddenReason.sectionDisabled => context.tr('previewHiddenReasonSectionOff'),
        PageBlockHiddenReason.missingPageTarget => context.tr('previewHiddenReasonMissingPage'),
        PageBlockHiddenReason.missingSectionTarget => context.tr('previewHiddenReasonMissingSection'),
        PageBlockHiddenReason.invalidLink => context.tr('previewHiddenReasonInvalidLink'),
      };
}

class _PreviewStatusPill extends StatelessWidget {
  final String label;
  final Color bg;
  final Color fg;
  final bool? expanded;
  final VoidCallback? onTap;

  const _PreviewStatusPill({
    super.key,
    required this.label,
    required this.bg,
    required this.fg,
    this.expanded,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final content = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: fg.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              label,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: fg),
            ),
          ),
          if (expanded != null) ...[
            const SizedBox(width: 4),
            Icon(
              expanded! ? Icons.expand_less : Icons.expand_more,
              size: 16,
              color: fg,
            ),
          ],
        ],
      ),
    );
    if (onTap == null) return content;
    return Semantics(
      button: true,
      expanded: expanded,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: content,
      ),
    );
  }
}

class _PendingHeroCover extends StatelessWidget {
  final Uint8List bytes;
  final String semanticLabel;

  const _PendingHeroCover({required this.bytes, required this.semanticLabel});

  static const _sepia = <double>[
    0.55, 0.35, 0.15, 0, 12, //
    0.45, 0.40, 0.15, 0, 6, //
    0.30, 0.30, 0.20, 0, -4, //
    0, 0, 0, 1, 0,
  ];

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final backdropFilter = pal.dark ? kSombreArtFilter : const ColorFilter.matrix(_sepia);
    return ClipRRect(
      key: const Key('pagePreviewPendingHeroFrame'),
      borderRadius: BorderRadius.circular(14),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 420),
        child: AspectRatio(
          aspectRatio: 16 / 7,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ExcludeSemantics(
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 18, sigmaY: 18, tileMode: TileMode.clamp),
                  child: ColorFiltered(
                    colorFilter: backdropFilter,
                    child: Image.memory(bytes, fit: BoxFit.cover, cacheWidth: 96),
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(color: pal.background.withValues(alpha: pal.dark ? 0.35 : 0.2)),
              ),
              Image.memory(
                bytes,
                key: const Key('pagePreviewPendingHero'),
                fit: BoxFit.contain,
                semanticLabel: semanticLabel,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
