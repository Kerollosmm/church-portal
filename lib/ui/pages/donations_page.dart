import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart' show openUrl, shareOrCopy;
import '../../core/theme.dart';
import '../../domain/donations.dart';
import '../../domain/media.dart';
import '../../domain/rules.dart' show toArabicDigits;
import '../../domain/share.dart' show canonicalShareUrl;
import '../../state/donations_providers.dart';
import '../../state/providers.dart';
import '../widgets/cards.dart' show actionSemanticLabel;
import '../widgets/common.dart';
import '../widgets/feature_gate.dart';
import '../widgets/golden.dart';
import '../widgets/item_image.dart';

// Third-party payment brand colours, not theme colours (palette-exempt).
const _kInstapayTint = Color(0xFF6D28D9); // palette-exempt: InstaPay brand
const _kVodafoneTint = Color(0xFFC81E1E); // palette-exempt: Vodafone Cash brand

const Map<String, List<String>> donationsPageStrings = {
  'donationsTitle': ['التبرعات والعشور', 'Donations & Tithes'],
  'donationsUnifiedSubtitle': [
    'وسائل التحويل الرسمية للكنيسة للعرض والنسخ المباشر',
    'Official church transfer methods for direct viewing and copying',
  ],
  'donationsEmpty': [
    'لا توجد جهات تبرع متاحة حالياً',
    'No donation categories are available right now',
  ],
  'donationsLoading': [
    'جارٍ تحميل وسائل التبرع...',
    'Loading giving methods...',
  ],
  'donationsMethodsCountZero': ['لا توجد وسائل تحويل', 'No transfer methods'],
  'donationsMethodsCountOne': ['وسيلة تحويل واحدة', '1 transfer method'],
  'donationsMethodsCountTwo': ['وسيلتا تحويل', '2 transfer methods'],
  'donationsMethodsCountFew': ['{n} وسائل تحويل', '{n} transfer methods'],
  'donationsMethodsCountMany': ['{n} وسيلة تحويل', '{n} transfer methods'],
  'donationsCopy': ['نسخ', 'Copy'],
  'donationsCopied': ['تم النسخ', 'Copied'],
  'donationsOpenLink': ['فتح الرابط', 'Open link'],
  'donationsShare': ['مشاركة التفاصيل', 'Share details'],
  'donationsShareCopied': ['تم نسخ تفاصيل التحويل', 'Transfer details copied'],
  'donationsShareCopyFailed': ['تعذّر نسخ تفاصيل التحويل', 'Could not copy transfer details'],
  'donationsAccountNumberLabel': ['رقم الحساب', 'Account number'],
  'donationsIbanLabel': ['IBAN', 'IBAN'],
  'donationsDisplayOnly': [
    'هذه الصفحة للعرض فقط — يتم التبرع مباشرة عبر الوسائل الرسمية المذكورة دون معالجة أي مدفوعات على الموقع.',
    'This page is display-only — donations are made directly through the official methods listed without processing payments on this site.',
  ],
  'donationsTypeBank': ['تحويل بنكي', 'Bank transfer'],
  'donationsTypeInstapay': ['إنستاباي', 'InstaPay'],
  'donationsTypeVodafone': ['فودافون كاش', 'Vodafone Cash'],
  'donationsTypeWallet': ['محفظة إلكترونية', 'Mobile wallet'],
  'donationsTypeOther': ['وسيلة أخرى', 'Other method'],
};

class DonationsPage extends ConsumerStatefulWidget {
  /// Legacy `?cat=` query parameter; intentionally ignored because `/donations`
  /// always displays the single unified church giving setup.
  final String? initialCategoryId;
  const DonationsPage({super.key, this.initialCategoryId});

  @override
  ConsumerState<DonationsPage> createState() => _DonationsPageState();
}

class _DonationsPageState extends ConsumerState<DonationsPage> {
  String? _displayedCategoryId;
  String? _copiedKey;
  int _copySeq = 0;
  Timer? _copiedTimer;

  @override
  void initState() {
    super.initState();
    registerStrings(donationsPageStrings);
  }

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  void _clearCopyFeedback() {
    _copySeq++;
    _copiedKey = null;
    _copiedTimer?.cancel();
    _copiedTimer = null;
  }

  void _syncDisplayedCategory(String? effectiveId) {
    if (_displayedCategoryId == effectiveId) return;
    _displayedCategoryId = effectiveId;
    _clearCopyFeedback();
  }

  Future<void> _copyField(String key, String text) async {
    final seq = ++_copySeq;
    final categoryId = _displayedCategoryId;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted || seq != _copySeq || categoryId != _displayedCategoryId) return;
    _copiedTimer?.cancel();
    setState(() => _copiedKey = key);
    _copiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted && seq == _copySeq && categoryId == _displayedCategoryId) {
        setState(() => _copiedKey = null);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final asyncCats = ref.watch(donationsProvider);
    final showImages = ref.watch(featuresProvider.select((f) => f.showImages));

    return FeatureGate(
      path: '/donations',
      child: PageBody(
        header: PageHeader(
          title: context.tr('donationsTitle'),
          subtitle: context.tr('donationsUnifiedSubtitle'),
          icon: Icons.card_giftcard_rounded,
        ),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: asyncCats.when(
                loading: () {
                  _syncDisplayedCategory(null);
                  return const _DonationsLoadingState();
                },
                error: (_, _) {
                  _syncDisplayedCategory(null);
                  return ErrorState(
                    onRetry: () => ref.invalidate(donationsProvider),
                  );
                },
                data: (cats) => _buildLoadedContent(context, cats, showImages),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoadedContent(
    BuildContext context,
    List<DonationCategory> cats,
    bool showImages,
  ) {
    final visible = publicDonationCategories(cats);
    if (visible.isEmpty) {
      _syncDisplayedCategory(null);
      return EmptyState(
        key: const ValueKey('donationsEmpty'),
        icon: Icons.card_giftcard_rounded,
        message: context.tr('donationsEmpty'),
      );
    }
    final primary = visible.first;
    _syncDisplayedCategory(primary.id);
    return _DonationDetailView(
      category: primary,
      showImages: showImages,
      copiedKey: _copiedKey,
      onCopy: _copyField,
    );
  }
}

class _DonationShareButton extends StatelessWidget {
  final DonationCategory category;
  const _DonationShareButton({required this.category});

  @override
  Widget build(BuildContext context) {
    final title = context.pick(category.titleAr, category.titleEn);
    return OutlinedButton.icon(
      key: const ValueKey('donationsShare'),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
      ),
      onPressed: () {
        final shareUrl = canonicalShareUrl(
          path: '/donations',
          english: !context.isAr,
        );
        final summary = formatDonationShareSummary(
          category,
          english: !context.isAr,
          pageUrl: shareUrl,
        );
        shareOrCopy(
          context,
          title: title,
          shareText: summary,
          copyText: summary,
          copiedMessage: context.tr('donationsShareCopied'),
          copyFailedMessage: context.tr('donationsShareCopyFailed'),
        );
      },
      icon: const ExcludeSemantics(child: Icon(Icons.share_rounded, size: 18)),
      label: Semantics(
        label: actionSemanticLabel(context.tr('donationsShare'), title),
        child: ExcludeSemantics(child: Text(context.tr('donationsShare'))),
      ),
    );
  }
}

String _formatMethodCount(BuildContext context, int count) {
  final key = donationMethodCountKey(count);
  final numStr = context.isAr ? toArabicDigits(count.toString()) : count.toString();
  return context.tr(key, {'n': numStr});
}

class _DonationDetailView extends StatelessWidget {
  final DonationCategory category;
  final bool showImages;
  final String? copiedKey;
  final Future<void> Function(String key, String text) onCopy;

  const _DonationDetailView({
    required this.category,
    required this.showImages,
    required this.copiedKey,
    required this.onCopy,
  });

  @override
  Widget build(BuildContext context) {
    final warning = context.pick(category.warningAr, category.warningEn);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _DonationDetailHeaderCard(category: category, showImages: showImages),
        if (warning.isNotEmpty) ...[
          const SizedBox(height: 14),
          _DonationWarningBanner(warning: warning),
        ],
        const SizedBox(height: 16),
        for (var i = 0; i < category.methods.length; i++) ...[
          _MethodCard(
            index: i,
            method: category.methods[i],
            copiedKey: copiedKey,
            onCopy: onCopy,
          ),
          if (i + 1 < category.methods.length) const SizedBox(height: 12),
        ],
        const SizedBox(height: 20),
        const _DisplayOnlyDisclaimer(),
      ],
    );
  }
}

class _MethodCountBadge extends StatelessWidget {
  final int count;
  const _MethodCountBadge({super.key, required this.count});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: pal.surfaceAlt,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: pal.ornamentLine),
      ),
      child: Text(
        _formatMethodCount(context, count),
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: pal.ink,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}

class _DonationCampaignImage extends ConsumerWidget {
  final MediaImage image;
  final String label;
  final bool wide;

  const _DonationCampaignImage({
    required this.image,
    required this.label,
    required this.wide,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loader = ref.watch(mediaRepositoryProvider)?.load;
    final alt = imageAltFor(image.alt, label, english: !context.isAr);
    final pal = context.pal;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheW = ((wide ? 320.0 : 680.0) * dpr).round().clamp(1, 1280);

    return EnlargeableImage(
      key: const ValueKey('donationCampaignImage'),
      image: image,
      loader: loader,
      label: alt,
      enlargeOnTap: true,
      radius: 14,
      builder: (context, onErrorChanged) => ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: wide ? 156 : 180),
          child: AspectRatio(
            aspectRatio: wide ? 4 / 3 : 16 / 9,
            child: MediaImageView(
              image: image,
              loader: loader,
              fit: BoxFit.cover,
              semanticLabel: alt,
              cacheWidth: cacheW,
              showRetryOnError: true,
              onErrorChanged: onErrorChanged,
              placeholder: Container(
                key: const Key('coverLoadingPlaceholder'),
                color: pal.surfaceAlt,
                alignment: Alignment.center,
                child: Icon(Icons.image_outlined, size: 32, color: pal.muted.withValues(alpha: 0.75)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DonationDetailHeaderCard extends StatelessWidget {
  final DonationCategory category;
  final bool showImages;
  const _DonationDetailHeaderCard({required this.category, required this.showImages});

  Widget _buildDetails(BuildContext context, String title, String desc) {
    final pal = context.pal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: pal.ink,
              ),
        ),
        if (desc.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            desc,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: pal.muted),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _MethodCountBadge(
              key: const ValueKey('donationDetailMethodCount'),
              count: category.methods.length,
            ),
            _DonationShareButton(category: category),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = context.pick(category.titleAr, category.titleEn);
    final desc = context.pick(category.descAr, category.descEn);
    final img = category.image;
    final hasImage = img != null && showImages;
    final wide = MediaQuery.sizeOf(context).width >= 900;

    return WarmPanel(
      key: const ValueKey('donationCampaignCard'),
      radius: 20,
      padding: EdgeInsets.all(wide ? 18 : 16),
      child: hasImage && wide
          ? Row(
              key: const ValueKey('donationCampaignHorizontalRow'),
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  flex: 38,
                  child: _DonationCampaignImage(image: img, label: title, wide: true),
                ),
                const SizedBox(width: 20),
                Expanded(
                  flex: 62,
                  child: _buildDetails(context, title, desc),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (hasImage) ...[
                  _DonationCampaignImage(image: img, label: title, wide: false),
                  const SizedBox(height: 14),
                ],
                _buildDetails(context, title, desc),
              ],
            ),
    );
  }
}

class _DonationWarningBanner extends StatelessWidget {
  final String warning;
  const _DonationWarningBanner({required this.warning});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Container(
      key: const ValueKey('donationWarningBanner'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: pal.notice,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: pal.noticeEdge),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.verified_user_rounded, color: pal.noticeInk),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              warning,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: pal.noticeInk,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MethodTypeBadge extends StatelessWidget {
  final int index;
  final String type;
  final String label;

  const _MethodTypeBadge({
    required this.index,
    required this.type,
    required this.label,
  });

  static IconData _iconForType(String type) => switch (type) {
        DonationMethodTypes.bank => Icons.account_balance_rounded,
        DonationMethodTypes.instapay => Icons.bolt_rounded,
        DonationMethodTypes.vodafoneCash => Icons.phone_android_rounded,
        DonationMethodTypes.wallet => Icons.account_balance_wallet_rounded,
        _ => Icons.payments_rounded,
      };

  static Color _tintForType(OccasionColors pal, String type) => switch (type) {
        DonationMethodTypes.instapay => _kInstapayTint,
        DonationMethodTypes.vodafoneCash => _kVodafoneTint,
        _ => pal.primary,
      };

  static ({String asset, String semanticLabel})? _brandLogoForType(String type) => switch (type) {
        DonationMethodTypes.instapay => (
          asset: 'assets/images/payments/instapay.png',
          semanticLabel: 'InstaPay',
        ),
        DonationMethodTypes.vodafoneCash => (
          asset: 'assets/images/payments/vodafone_cash.png',
          semanticLabel: 'Vodafone Cash',
        ),
        _ => null,
      };

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final tint = _tintForType(pal, type);
    final bgAlpha = pal.dark ? 0.22 : 0.11;
    final fg = pal.pillForeground(tint, alpha: bgAlpha);
    final brandLogo = _brandLogoForType(type);
    final leading = brandLogo != null
        ? Image.asset(
            brandLogo.asset,
            key: ValueKey('donationMethodLogo-$index'),
            width: 30,
            height: 30,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            semanticLabel: brandLogo.semanticLabel,
          )
        : Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: tint.withValues(alpha: pal.dark ? 0.30 : 0.16),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: ExcludeSemantics(
              child: Icon(_iconForType(type), color: fg, size: 15),
            ),
          );

    return Container(
      key: ValueKey('donationMethodBadge-$index'),
      padding: EdgeInsetsDirectional.fromSTEB(brandLogo != null ? 8 : 6, 4, brandLogo != null ? 12 : 10, 4),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: bgAlpha),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: tint.withValues(alpha: pal.dark ? 0.45 : 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          leading,
          SizedBox(width: brandLogo != null ? 8 : 6),
          Flexible(
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MethodCard extends StatelessWidget {
  final int index;
  final DonationMethod method;
  final String? copiedKey;
  final Future<void> Function(String key, String text) onCopy;

  const _MethodCard({
    required this.index,
    required this.method,
    required this.copiedKey,
    required this.onCopy,
  });

  String _typeLabel(BuildContext context, String type) => switch (type) {
        DonationMethodTypes.bank => context.tr('donationsTypeBank'),
        DonationMethodTypes.instapay => context.tr('donationsTypeInstapay'),
        DonationMethodTypes.vodafoneCash => context.tr('donationsTypeVodafone'),
        DonationMethodTypes.wallet => context.tr('donationsTypeWallet'),
        _ => context.tr('donationsTypeOther'),
      };

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final customLabel = context.pick(method.labelAr, method.labelEn).trim();
    final typeLabel = _typeLabel(context, method.type);
    final displayLabel = customLabel.isNotEmpty ? customLabel : typeLabel;
    final showSeparateTitle = customLabel.isNotEmpty && customLabel != typeLabel;
    final notes = context.pick(method.notesAr, method.notesEn);
    final valueKey = '$index-value';
    final ibanKey = '$index-iban';
    final valueCopied = copiedKey == valueKey;
    final ibanCopied = copiedKey == ibanKey;

    return Container(
      key: ValueKey('donationMethod-$index'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: (valueCopied || ibanCopied) ? pal.success : pal.ornamentLine,
          width: (valueCopied || ibanCopied) ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _MethodTypeBadge(index: index, type: method.type, label: typeLabel),
              if (showSeparateTitle)
                Text(
                  customLabel,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: pal.ink,
                      ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (method.type == DonationMethodTypes.bank) ...[
            Text(
              context.tr('donationsAccountNumberLabel'),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: pal.muted,
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 6),
          ],
          _CopyableRow(
            rowKey: ValueKey('donationTransferRow-$index-value'),
            copyButtonKey: ValueKey('donationCopy-$index-value'),
            copiedBadgeKey: ValueKey('donationCopied-$index-value'),
            displayValue: formatDonationDisplayValue(method.value),
            copied: valueCopied,
            onCopy: () => onCopy(valueKey, donationRawCopyValue(method.value)),
            openLink: isHttpsPaymentUrl(method.value)
                ? (
                    key: ValueKey('donationOpen-$index-value'),
                    semanticLabel: actionSemanticLabel(context.tr('donationsOpenLink'), displayLabel),
                    onOpen: () => openUrl(method.value.trim()),
                  )
                : null,
          ),
          if (method.iban.isNotEmpty) ...[
            Divider(
              key: ValueKey('donationIbanDivider-$index'),
              height: 22,
              thickness: 1,
              color: pal.hairline,
            ),
            Text(
              context.tr('donationsIbanLabel'),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: pal.muted,
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 6),
            _CopyableRow(
              rowKey: ValueKey('donationTransferRow-$index-iban'),
              copyButtonKey: ValueKey('donationCopy-$index-iban'),
              copiedBadgeKey: ValueKey('donationCopied-$index-iban'),
              displayValue: formatDonationDisplayValue(method.iban, isIban: true),
              copied: ibanCopied,
              onCopy: () => onCopy(ibanKey, donationRawCopyValue(method.iban, isIban: true)),
            ),
          ],
          if (notes.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              notes,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: pal.muted),
            ),
          ],
        ],
      ),
    );
  }
}

typedef _OpenLinkAction = ({Key key, String semanticLabel, VoidCallback onOpen});

class _DonationsLoadingState extends StatelessWidget {
  const _DonationsLoadingState();

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final label = context.tr('donationsLoading');
    return Semantics(
      key: const ValueKey('donationsLoading'),
      container: true,
      liveRegion: true,
      label: label,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                label,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: pal.muted),
                textAlign: TextAlign.center,
              ),
            ),
          ),
          const SkeletonList(count: 3),
        ],
      ),
    );
  }
}

class _CopyableRow extends StatelessWidget {
  final Key rowKey;
  final Key copyButtonKey;
  final Key copiedBadgeKey;
  final String displayValue;
  final bool copied;
  final VoidCallback onCopy;
  final _OpenLinkAction? openLink;

  const _CopyableRow({
    required this.rowKey,
    required this.copyButtonKey,
    required this.copiedBadgeKey,
    required this.displayValue,
    required this.copied,
    required this.onCopy,
    this.openLink,
  });

  Widget _buildValueText(BuildContext context) {
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: SelectableText(
        displayValue,
        textAlign: isRtl ? TextAlign.right : TextAlign.left,
        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: context.pal.ink,
            ),
      ),
    );
  }

  Widget _buildCopyControl(BuildContext context) {
    final pal = context.pal;
    if (copied) {
      final fg = pal.pillForeground(pal.success);
      return Semantics(
        liveRegion: true,
        child: OutlinedButton.icon(
          key: copiedBadgeKey,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            foregroundColor: fg,
            backgroundColor: pal.success.withValues(alpha: 0.14),
            side: BorderSide(color: pal.success.withValues(alpha: 0.65), width: 1.5),
          ),
          onPressed: onCopy,
          icon: ExcludeSemantics(child: Icon(Icons.check_rounded, size: 18, color: fg)),
          label: Text(context.tr('donationsCopied')),
        ),
      );
    }
    return OutlinedButton.icon(
      key: copyButtonKey,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
      onPressed: onCopy,
      icon: const ExcludeSemantics(child: Icon(Icons.copy_rounded, size: 18)),
      label: Text(context.tr('donationsCopy')),
    );
  }

  Widget _buildOpenButton(BuildContext context, _OpenLinkAction action) => OutlinedButton.icon(
        key: action.key,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
        onPressed: action.onOpen,
        icon: const ExcludeSemantics(child: Icon(Icons.open_in_new_rounded, size: 18)),
        label: Semantics(
          label: action.semanticLabel,
          child: ExcludeSemantics(child: Text(context.tr('donationsOpenLink'))),
        ),
      );

  Widget _buildInnerContent(BuildContext context) {
    final valueWidget = _buildValueText(context);
    final copyControl = _buildCopyControl(context);
    final link = openLink;
    if (link != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          valueWidget,
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              copyControl,
              _buildOpenButton(context, link),
            ],
          ),
        ],
      );
    }
    final scale = MediaQuery.textScalerOf(context).scale(1.0);
    return LayoutBuilder(
      builder: (context, constraints) {
        final effectiveWidth = constraints.maxWidth / (scale > 1.0 ? scale : 1.0);
        if (effectiveWidth < 200) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              valueWidget,
              const SizedBox(height: 8),
              Align(alignment: AlignmentDirectional.centerStart, child: copyControl),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: valueWidget),
            const SizedBox(width: 10),
            copyControl,
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Container(
      key: rowKey,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: pal.surfaceAlt.withValues(alpha: pal.dark ? 0.65 : 0.72),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: copied ? pal.success.withValues(alpha: 0.6) : pal.ornamentLine,
        ),
      ),
      child: _buildInnerContent(context),
    );
  }
}

class _DisplayOnlyDisclaimer extends StatelessWidget {
  const _DisplayOnlyDisclaimer();

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: pal.surfaceAlt,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: pal.ornamentLine),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, color: pal.muted, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              context.tr('donationsDisplayOnly'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: pal.muted),
            ),
          ),
        ],
      ),
    );
  }
}
