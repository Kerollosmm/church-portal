import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart' show openUrl, shareOrCopy;
import '../../core/theme.dart';
import '../../domain/donations.dart';
import '../../domain/rules.dart' show toArabicDigits;
import '../../domain/share.dart' show canonicalShareUrl;
import '../../state/donations_providers.dart';
import '../../state/providers.dart';
import '../widgets/cards.dart';
import '../widgets/common.dart';
import '../widgets/feature_gate.dart';
import '../widgets/golden.dart';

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
  'donationsCopied': ['✓ تم النسخ', '✓ Copied'],
  'donationsOpenLink': ['فتح الرابط', 'Open link'],
  'donationsShare': ['مشاركة التفاصيل', 'Share details'],
  'donationsShareCopied': ['تم نسخ تفاصيل التحويل', 'Transfer details copied'],
  'donationsShareCopyFailed': ['تعذّر نسخ تفاصيل التحويل', 'Could not copy transfer details'],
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
              constraints: const BoxConstraints(maxWidth: 960),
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
    final title = context.pick(category.titleAr, category.titleEn);
    final warning = context.pick(category.warningAr, category.warningEn);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Semantics(
            button: true,
            label: actionSemanticLabel(context.tr('donationsShare'), title),
            excludeSemantics: true,
            child: OutlinedButton.icon(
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
              icon: const Icon(Icons.share_rounded),
              label: Text(context.tr('donationsShare')),
            ),
          ),
        ),
        const SizedBox(height: 16),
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

class _DonationDetailHeaderCard extends StatelessWidget {
  final DonationCategory category;
  final bool showImages;
  const _DonationDetailHeaderCard({required this.category, required this.showImages});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final title = context.pick(category.titleAr, category.titleEn);
    final desc = context.pick(category.descAr, category.descEn);
    final img = category.image;
    return WarmPanel(
      radius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (img != null && showImages) ...[
            FittedCover(
              image: img,
              label: title,
              radius: 14,
              aspectRatio: 16 / 9,
              maxHeight: 240,
            ),
            const SizedBox(height: 14),
          ],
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
          const SizedBox(height: 10),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _MethodCountBadge(
              key: const ValueKey('donationDetailMethodCount'),
              count: category.methods.length,
            ),
          ),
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

  IconData _iconForType(String type) => switch (type) {
        DonationMethodTypes.bank => Icons.account_balance_rounded,
        DonationMethodTypes.instapay => Icons.bolt_rounded,
        DonationMethodTypes.vodafoneCash => Icons.phone_android_rounded,
        DonationMethodTypes.wallet => Icons.account_balance_wallet_rounded,
        _ => Icons.payments_rounded,
      };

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
    final label = context.pick(method.labelAr, method.labelEn);
    final displayLabel = label.isNotEmpty ? label : _typeLabel(context, method.type);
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
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: (valueCopied || ibanCopied) ? pal.success : pal.ornamentLine,
          width: (valueCopied || ibanCopied) ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(_iconForType(method.type), color: pal.primary, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  displayLabel,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: pal.ink,
                      ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _CopyableRow(
            copyButtonKey: ValueKey('donationCopy-$index-value'),
            copiedBadgeKey: ValueKey('donationCopied-$index-value'),
            value: method.value,
            copied: valueCopied,
            onCopy: () => onCopy(valueKey, method.value),
            openLink: isHttpsPaymentUrl(method.value)
                ? (
                    key: ValueKey('donationOpen-$index-value'),
                    semanticLabel: actionSemanticLabel(context.tr('donationsOpenLink'), displayLabel),
                    onOpen: () => openUrl(method.value.trim()),
                  )
                : null,
          ),
          if (method.iban.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              context.tr('donationsIbanLabel'),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: pal.muted),
            ),
            const SizedBox(height: 4),
            _CopyableRow(
              copyButtonKey: ValueKey('donationCopy-$index-iban'),
              copiedBadgeKey: ValueKey('donationCopied-$index-iban'),
              value: method.iban,
              copied: ibanCopied,
              onCopy: () => onCopy(ibanKey, method.iban),
            ),
          ],
          if (notes.isNotEmpty) ...[
            const SizedBox(height: 8),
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
  final Key copyButtonKey;
  final Key copiedBadgeKey;
  final String value;
  final bool copied;
  final VoidCallback onCopy;
  final _OpenLinkAction? openLink;

  const _CopyableRow({
    required this.copyButtonKey,
    required this.copiedBadgeKey,
    required this.value,
    required this.copied,
    required this.onCopy,
    this.openLink,
  });

  Widget _buildValueText(BuildContext context) {
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: SelectableText(
        value,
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
      return Semantics(
        liveRegion: true,
        child: Container(
          key: copiedBadgeKey,
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          alignment: Alignment.center,
          decoration: pal.pillDecoration(pal.success, radius: 10, bordered: true),
          child: Text(
            context.tr('donationsCopied'),
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: pal.pillForeground(pal.success),
                  fontWeight: FontWeight.w700,
                ),
          ),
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
      icon: const Icon(Icons.copy_rounded, size: 18),
      label: Text(context.tr('donationsCopy')),
    );
  }

  Widget _buildOpenButton(BuildContext context, _OpenLinkAction action) => Semantics(
        button: true,
        label: action.semanticLabel,
        excludeSemantics: true,
        child: OutlinedButton.icon(
          key: action.key,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          onPressed: action.onOpen,
          icon: const Icon(Icons.open_in_new_rounded, size: 18),
          label: Text(context.tr('donationsOpenLink')),
        ),
      );

  @override
  Widget build(BuildContext context) {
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
            const SizedBox(width: 8),
            copyControl,
          ],
        );
      },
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
