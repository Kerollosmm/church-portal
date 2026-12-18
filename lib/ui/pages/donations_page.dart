import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/document_lang.dart' show shareableUrlForPath;
import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/donations.dart';
import '../../domain/rules.dart' show toArabicDigits;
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
  'donationsUnifiedSubtitle': [
    'وسائل التحويل الرسمية للكنيسة للعرض والنسخ المباشر',
    'Official church transfer methods for direct viewing and copying',
  ],
  'donationsEmpty': [
    'لا توجد جهات تبرع متاحة حالياً',
    'No donation categories are available right now',
  ],
  'donationsViewMethods': ['عرض وسائل التحويل', 'View transfer methods'],
  'donationsMethodsCountZero': ['لا توجد وسائل تحويل', 'No transfer methods'],
  'donationsMethodsCountOne': ['وسيلة تحويل واحدة', '1 transfer method'],
  'donationsMethodsCountTwo': ['وسيلتا تحويل', '2 transfer methods'],
  'donationsMethodsCountFew': ['{n} وسائل تحويل', '{n} transfer methods'],
  'donationsMethodsCountMany': ['{n} وسيلة تحويل', '{n} transfer methods'],
  'donationsBack': ['كل جهات التبرع', 'All categories'],
  'donationsCopy': ['نسخ', 'Copy'],
  'donationsCopied': ['✓ تم النسخ', '✓ Copied'],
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
  String? _displayedCategoryId;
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
    }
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

  void _selectCategory(String? id) {
    setState(() {
      _selectedId = id;
      _syncDisplayedCategory(id);
    });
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
    final visibleCount = asyncCats.asData == null
        ? 0
        : publicDonationCategories(asyncCats.asData!.value).length;
    final subtitleKey = visibleCount > 1 ? 'donationsSubtitle' : 'donationsUnifiedSubtitle';
    return FeatureGate(
      path: '/donations',
      child: PageBody(
      header: PageHeader(
        title: context.tr('donationsTitle'),
        subtitle: context.tr(subtitleKey),
        icon: Icons.card_giftcard_rounded,
      ),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: asyncCats.when(
              loading: () {
                _syncDisplayedCategory(null);
                return const SkeletonList(count: 3);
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
    if (visible.length == 1) {
      final only = visible.single;
      _syncDisplayedCategory(only.id);
      return _DonationDetailView(
        category: only,
        showImages: showImages,
        copiedKey: _copiedKey,
        onCopy: _copyField,
      );
    }
    final active = _selectedId == null
        ? null
        : visible.where((c) => c.id == _selectedId).firstOrNull;
    if (active != null) {
      _syncDisplayedCategory(active.id);
      return _DonationDetailView(
        category: active,
        categories: visible,
        showImages: showImages,
        copiedKey: _copiedKey,
        onBack: () {
          _selectCategory(null);
          replaceRouteQueryParams(context, const {'cat': null});
        },
        onSelectCategory: (c) {
          _selectCategory(c.id);
          replaceRouteQueryParams(context, {'cat': c.id});
        },
        onCopy: _copyField,
      );
    }
    _syncDisplayedCategory(null);
    return _DonationCategoriesView(
      categories: visible,
      showImages: showImages,
      onSelect: (c) {
        _selectCategory(c.id);
        replaceRouteQueryParams(context, {'cat': c.id});
      },
    );
  }
}

String _formatMethodCount(BuildContext context, int count) {
  final key = donationMethodCountKey(count);
  final numStr = context.isAr ? toArabicDigits(count.toString()) : count.toString();
  return context.tr(key, {'n': numStr});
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
  final VoidCallback onTap;

  const _CategoryCard({
    required this.category,
    required this.showImages,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final title = context.pick(category.titleAr, category.titleEn);
    final desc = context.pick(category.descAr, category.descEn);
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
                  _MethodCountBadge(count: category.methods.length),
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
                        Icons.chevron_right_rounded,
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
  final List<DonationCategory> categories;
  final bool showImages;
  final String? copiedKey;
  final VoidCallback? onBack;
  final ValueChanged<DonationCategory>? onSelectCategory;
  final Future<void> Function(String key, String text) onCopy;

  const _DonationDetailView({
    required this.category,
    this.categories = const [],
    required this.showImages,
    required this.copiedKey,
    this.onBack,
    this.onSelectCategory,
    required this.onCopy,
  });

  @override
  Widget build(BuildContext context) {
    final title = context.pick(category.titleAr, category.titleEn);
    final warning = context.pick(category.warningAr, category.warningEn);
    final isMulti = categories.length > 1;
    final sharePath = isMulti
        ? '/donations?cat=${Uri.encodeQueryComponent(category.id)}'
        : '/donations';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: onBack != null ? WrapAlignment.spaceBetween : WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (onBack != null)
              OutlinedButton.icon(
                key: const ValueKey('donationsBack'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back_rounded),
                label: Text(context.tr('donationsBack')),
              ),
            ShareLinkButton(
              url: shareableUrlForPath(sharePath, english: !context.isAr),
              title: title,
            ),
          ],
        ),
        if (isMulti && onSelectCategory != null) ...[
          const SizedBox(height: 12),
          _DonationCategorySelector(
            categories: categories,
            selectedId: category.id,
            onSelect: onSelectCategory!,
          ),
        ],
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

class _DonationCategorySelector extends StatelessWidget {
  final List<DonationCategory> categories;
  final String selectedId;
  final ValueChanged<DonationCategory> onSelect;

  const _DonationCategorySelector({
    required this.categories,
    required this.selectedId,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      key: const ValueKey('donationCategorySelector'),
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final cat in categories)
          _DonationSelectorPill(
            category: cat,
            selected: cat.id == selectedId,
            onTap: () => onSelect(cat),
          ),
      ],
    );
  }
}

class _DonationSelectorPill extends StatelessWidget {
  final DonationCategory category;
  final bool selected;
  final VoidCallback onTap;

  const _DonationSelectorPill({
    required this.category,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final title = context.pick(category.titleAr, category.titleEn);
    final count = _formatMethodCount(context, category.methods.length);
    return Semantics(
      button: true,
      selected: selected,
      child: OutlinedButton(
        key: ValueKey('donationTab-${category.id}'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          backgroundColor: selected ? pal.primary : pal.surface,
          foregroundColor: selected ? pal.onPrimary : pal.ink,
          side: BorderSide(color: selected ? pal.primary : pal.ornamentLine),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        ),
        onPressed: onTap,
        child: Text(
          '$title · $count',
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: selected ? pal.onPrimary : pal.ink,
                fontWeight: FontWeight.w700,
              ),
        ),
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

class _CopyableRow extends StatelessWidget {
  final Key copyButtonKey;
  final Key copiedBadgeKey;
  final String value;
  final bool copied;
  final VoidCallback onCopy;

  const _CopyableRow({
    required this.copyButtonKey,
    required this.copiedBadgeKey,
    required this.value,
    required this.copied,
    required this.onCopy,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Row(
      children: [
        Expanded(
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: SelectableText(
              value,
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: pal.ink,
                  ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        if (copied)
          Semantics(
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
          )
        else
          OutlinedButton.icon(
            key: copyButtonKey,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            onPressed: onCopy,
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: Text(context.tr('donationsCopy')),
          ),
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
