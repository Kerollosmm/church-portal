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
  'donationsAccent': ['العطاء بمحبة', 'Giving with love'],
  'donationsSubtitle': [
    'اختر جهة التبرع لعرض وسائل التحويل الرسمية للكنيسة',
    'Select a donation category to view official church transfer methods',
  ],
  'donationsEmpty': [
    'لا توجد جهات تبرع متاحة حالياً',
    'No donation categories are available right now',
  ],
  'donationsViewMethods': ['عرض وسائل التحويل', 'View transfer methods'],
  'donationsMethodsCountOne': ['وسيلة تحويل واحدة', '1 transfer method'],
  'donationsMethodsCountMany': ['{n} وسائل تحويل', '{n} transfer methods'],
  'donationsBack': ['كل جهات التبرع', 'All categories'],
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
  final String? initialCategoryId;
  const DonationsPage({super.key, this.initialCategoryId});

  @override
  ConsumerState<DonationsPage> createState() => _DonationsPageState();
}

class _DonationsPageState extends ConsumerState<DonationsPage> {
  String? _selectedId;
  String? _copiedKey;
  int _copySeq = 0;
  Timer? _copiedTimer;

  @override
  void initState() {
    super.initState();
    registerStrings(donationsPageStrings);
    _selectedId = widget.initialCategoryId;
  }

  @override
  void didUpdateWidget(covariant DonationsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialCategoryId != oldWidget.initialCategoryId) {
      _selectedId = widget.initialCategoryId;
      _copiedKey = null;
      _copiedTimer?.cancel();
    }
  }

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  void _selectCategory(String? id) {
    setState(() {
      _selectedId = id;
      _copiedKey = null;
    });
    _copiedTimer?.cancel();
  }

  Future<void> _copyField(String key, String text) async {
    final seq = ++_copySeq;
    final categoryId = _selectedId;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted || seq != _copySeq || categoryId != _selectedId) return;
    _copiedTimer?.cancel();
    setState(() => _copiedKey = key);
    _copiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted && seq == _copySeq && categoryId == _selectedId) {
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
        subtitle: context.tr('donationsSubtitle'),
        icon: Icons.card_giftcard_rounded,
      ),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: asyncCats.when(
              loading: () => const SkeletonList(count: 3),
              error: (_, _) => ErrorState(
                onRetry: () => ref.invalidate(donationsProvider),
              ),
              data: (cats) {
                final visible = publicDonationCategories(cats);
                if (visible.isEmpty) {
                  return EmptyState(
                    key: const ValueKey('donationsEmpty'),
                    icon: Icons.card_giftcard_rounded,
                    message: context.tr('donationsEmpty'),
                  );
                }
                final active = _selectedId == null
                    ? null
                    : visible.where((c) => c.id == _selectedId).firstOrNull;
                if (active != null) {
                  return _DonationDetailView(
                    category: active,
                    showImages: showImages,
                    copiedKey: _copiedKey,
                    onBack: () {
                      _selectCategory(null);
                      replaceRouteQueryParams(context, const {'cat': null});
                    },
                    onCopy: _copyField,
                  );
                }
                return _DonationCategoriesView(
                  categories: visible,
                  showImages: showImages,
                  onSelect: (c) {
                    _selectCategory(c.id);
                    replaceRouteQueryParams(context, {'cat': c.id});
                  },
                );
              },
            ),
          ),
        ),
      ],
    ),
    );
  }
}

class _DonationCategoriesView extends StatelessWidget {
  final List<DonationCategory> categories;
  final bool showImages;
  final ValueChanged<DonationCategory> onSelect;

  const _DonationCategoriesView({
    required this.categories,
    required this.showImages,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            context.tr('donationsAccent'),
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: pal.goldText,
                  fontWeight: FontWeight.w700,
                ),
            textAlign: TextAlign.center,
          ),
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final twoCols = constraints.maxWidth >= 720;
            const gap = 16.0;
            final cardWidth = twoCols ? (constraints.maxWidth - gap) / 2 : constraints.maxWidth;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final cat in categories)
                  SizedBox(
                    width: cardWidth,
                    child: _CategoryCard(
                      category: cat,
                      showImages: showImages,
                      isRtl: isRtl,
                      onTap: () => onSelect(cat),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 20),
        const _DisplayOnlyDisclaimer(),
      ],
    );
  }
}

class _CategoryCard extends StatelessWidget {
  final DonationCategory category;
  final bool showImages;
  final bool isRtl;
  final VoidCallback onTap;

  const _CategoryCard({
    required this.category,
    required this.showImages,
    required this.isRtl,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final title = context.pick(category.titleAr, category.titleEn);
    final desc = context.pick(category.descAr, category.descEn);
    final count = category.methods.length;
    final countLabel = count == 1
        ? context.tr('donationsMethodsCountOne')
        : context.tr('donationsMethodsCountMany', {
            'n': isRtl ? toArabicDigits(count.toString()) : count.toString(),
          });
    final img = category.image;

    return WarmPanel(
      padding: EdgeInsets.zero,
      radius: 20,
      child: InkWell(
        key: ValueKey('donationCat-${category.id}'),
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (img != null && showImages) ...[
                FittedCover(
                  image: img,
                  label: title,
                  radius: 14,
                  aspectRatio: 16 / 9,
                  maxHeight: 180,
                ),
                const SizedBox(height: 12),
              ],
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: pal.surfaceAlt,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: pal.ornamentLine),
                    ),
                    child: Icon(Icons.card_giftcard_rounded, color: pal.primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: pal.ink,
                          ),
                    ),
                  ),
                ],
              ),
              if (desc.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  desc,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: pal.muted),
                ),
              ],
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: pal.surfaceAlt,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: pal.ornamentLine),
                    ),
                    child: Text(
                      countLabel,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            color: pal.ink,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        context.tr('donationsViewMethods'),
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                              color: pal.primary,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        isRtl ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
                        color: pal.primary,
                        size: 20,
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DonationDetailView extends StatelessWidget {
  final DonationCategory category;
  final bool showImages;
  final String? copiedKey;
  final VoidCallback onBack;
  final Future<void> Function(String key, String text) onCopy;

  const _DonationDetailView({
    required this.category,
    required this.showImages,
    required this.copiedKey,
    required this.onBack,
    required this.onCopy,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final title = context.pick(category.titleAr, category.titleEn);
    final desc = context.pick(category.descAr, category.descEn);
    final warning = context.pick(category.warningAr, category.warningEn);
    final img = category.image;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('donationsBack'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(48, 48),
              ),
              onPressed: onBack,
              icon: const Icon(Icons.arrow_back_rounded),
              label: Text(context.tr('donationsBack')),
            ),
            Semantics(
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
                    path: '/donations?cat=${Uri.encodeQueryComponent(category.id)}',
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
          ],
        ),
        const SizedBox(height: 16),
        WarmPanel(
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
            ],
          ),
        ),
        if (warning.isNotEmpty) ...[
          const SizedBox(height: 14),
          Container(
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
          ),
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

  Widget _buildValueText(BuildContext context) => Directionality(
        textDirection: TextDirection.ltr,
        child: SelectableText(
          value,
          style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: context.pal.ink,
              ),
        ),
      );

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
    final link = openLink;
    final copyControl = _buildCopyControl(context);
    if (link != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildValueText(context),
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
    return Row(
      children: [
        Expanded(child: _buildValueText(context)),
        const SizedBox(width: 8),
        copyControl,
      ],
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
