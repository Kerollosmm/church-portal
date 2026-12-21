import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/admin_whatsapp.dart';
import '../../domain/features.dart';
import '../../domain/season_schedule_templates.dart';
import 'admin_strings.dart';
import 'freshness_stamp.dart';

/// Optional test hook overriding external `wa.me` URL launch in widget tests.
@visibleForTesting
Future<void> Function(String url)? debugLaunchAdminWhatsAppUrl;

/// Optional customization for [AdminWhatsAppShareSheet] (custom message
/// formatter, initial language override, and non-blocking warning notices).
class AdminWhatsAppShareOptions {
  final String Function(bool arabic)? messageBuilder;
  final List<String> warnings;
  final bool? initialArabic;

  const AdminWhatsAppShareOptions({
    this.messageBuilder,
    this.warnings = const [],
    this.initialArabic,
  });
}

/// Opens the deferred admin WhatsApp share sheet for either a single [item] or
/// a multi-day seasonal program ([seasonHeader] + [seasonItems]).
Future<void> showAdminWhatsAppShareSheet(
  BuildContext context, {
  required FeatureSettings features,
  AdminShareItem? item,
  SeasonWhatsAppHeader? seasonHeader,
  List<SeasonPrayerDraft>? seasonItems,
  DateTime? now,
  AdminWhatsAppShareOptions? options,
}) async {
  registerAdminStrings();
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => AdminWhatsAppShareSheet(
      features: features,
      item: item,
      seasonHeader: seasonHeader,
      seasonItems: seasonItems,
      now: now,
      initialArabic: options?.initialArabic ?? item?.arabic ?? context.isAr,
      feedbackContext: context,
      options: options,
    ),
  );
}

/// Reusable deferred admin WhatsApp preview, edit, copy, and direct `wa.me`
/// launch sheet with safe URI-length guardrails.
class AdminWhatsAppShareSheet extends StatefulWidget {
  final FeatureSettings features;
  final AdminShareItem? item;
  final SeasonWhatsAppHeader? seasonHeader;
  final List<SeasonPrayerDraft>? seasonItems;
  final DateTime? now;
  final bool initialArabic;
  final BuildContext? feedbackContext;
  final AdminWhatsAppShareOptions? options;

  const AdminWhatsAppShareSheet({
    super.key,
    required this.features,
    this.item,
    this.seasonHeader,
    this.seasonItems,
    this.now,
    this.initialArabic = true,
    this.feedbackContext,
    this.options,
  });

  bool get isSeasonProgram => seasonHeader != null && seasonItems != null;

  @override
  State<AdminWhatsAppShareSheet> createState() => _AdminWhatsAppShareSheetState();
}

class _AdminWhatsAppShareSheetState extends State<AdminWhatsAppShareSheet> {
  late bool _arabic;
  int? _upcomingDays;
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    registerAdminStrings();
    _arabic = widget.initialArabic;
    _controller = TextEditingController(text: _buildMessage());
    _controller.addListener(_onTextEdited);
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onTextEdited)
      ..dispose();
    super.dispose();
  }

  void _onTextEdited() {
    if (mounted) setState(() {});
  }

  String _buildMessage() {
    final customBuilder = widget.options?.messageBuilder;
    if (customBuilder != null) return customBuilder(_arabic);
    if (widget.isSeasonProgram) {
      return formatSeasonProgramWhatsAppMessage(
        header: widget.seasonHeader!,
        items: widget.seasonItems!,
        features: widget.features,
        arabic: _arabic,
        upcomingDays: _upcomingDays,
        now: widget.now,
      );
    }
    final item = widget.item;
    if (item == null) return '';
    return formatAdminWhatsAppMessage(
      AdminShareItem(
        collection: item.collection,
        data: item.data,
        docId: item.docId,
        arabic: _arabic,
        origin: item.origin,
      ),
      features: widget.features,
    );
  }

  void _refreshMessage() {
    final next = _buildMessage();
    _controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
  }

  void _setArabic(bool arabic) {
    if (_arabic == arabic) return;
    setState(() {
      _arabic = arabic;
      _refreshMessage();
    });
  }

  void _setUpcomingDays(int? days) {
    if (_upcomingDays == days) return;
    setState(() {
      _upcomingDays = days;
      _refreshMessage();
    });
  }

  BuildContext get _snackContext =>
      widget.feedbackContext?.mounted == true ? widget.feedbackContext! : context;

  Future<void> _copyText() async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    await copyAdminWhatsApp(_snackContext, text: text);
  }

  Future<void> _openInWhatsApp(WhatsAppLaunchCheck check) async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    if (check.exceedsLimit) {
      await copyTextWithFeedback(
        _snackContext,
        text: text,
        copiedMessage: context.tr('waFallbackCopied'),
        copyFailedMessage: '${context.tr('copyWhatsAppFailed')}\n$text',
      );
      return;
    }
    final launcher = debugLaunchAdminWhatsAppUrl ?? openUrl;
    await launcher(check.uri.toString());
  }

  Widget _chipButton({
    required Key key,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) =>
      ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        child: ChoiceChip(
          key: key,
          label: Text(label),
          selected: selected,
          materialTapTargetSize: MaterialTapTargetSize.padded,
          onSelected: (_) => onTap(),
        ),
      );

  Widget _languageRow(BuildContext context) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _chipButton(
            key: const Key('wa-sheet-lang-ar'),
            label: context.tr('waLangAr'),
            selected: _arabic,
            onTap: () => _setArabic(true),
          ),
          _chipButton(
            key: const Key('wa-sheet-lang-en'),
            label: context.tr('waLangEn'),
            selected: !_arabic,
            onTap: () => _setArabic(false),
          ),
        ],
      );

  Widget _scopeRow(BuildContext context) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _chipButton(
            key: const Key('wa-sheet-scope-all'),
            label: context.tr('waScopeAll'),
            selected: _upcomingDays == null,
            onTap: () => _setUpcomingDays(null),
          ),
          _chipButton(
            key: const Key('wa-sheet-scope-1'),
            label: context.tr('waScopeToday'),
            selected: _upcomingDays == 1,
            onTap: () => _setUpcomingDays(1),
          ),
          _chipButton(
            key: const Key('wa-sheet-scope-3'),
            label: context.tr('waScopeNext3'),
            selected: _upcomingDays == 3,
            onTap: () => _setUpcomingDays(3),
          ),
          _chipButton(
            key: const Key('wa-sheet-scope-7'),
            label: context.tr('waScopeNext7'),
            selected: _upcomingDays == 7,
            onTap: () => _setUpcomingDays(7),
          ),
        ],
      );

  Widget _noticeBanner(BuildContext context, Key key, String text, Color color) => Container(
        key: key,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.55)),
        ),
        child: Text(
          text,
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: color, height: 1.4),
        ),
      );

  Widget? _warningsSection(BuildContext context) {
    final warnings = widget.options?.warnings ?? const <String>[];
    if (warnings.isEmpty) return null;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        key: const Key('wa-sheet-warnings'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < warnings.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            _noticeBanner(
              context,
              ValueKey('wa-sheet-warning-$i'),
              warnings[i],
              context.pal.alert,
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = _controller.text.trim();
    final check = checkWhatsAppShareUri(text);
    final windowEmpty = widget.isSeasonProgram &&
        selectSeasonProgramDrafts(
          widget.seasonItems!,
          upcomingDays: _upcomingDays,
          now: widget.now,
        ).isEmpty;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 4, 16, 16 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          key: const Key('admin-wa-share-sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.share_outlined, size: 20, color: context.pal.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.tr('waShareTitle'),
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: context.pal.ink),
                  ),
                ),
                IconButton(
                  key: const Key('wa-sheet-close-btn'),
                  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                  tooltip: context.tr('close'),
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _languageRow(context),
            if (widget.isSeasonProgram) ...[
              const SizedBox(height: 8),
              _scopeRow(context),
            ],
            if (windowEmpty) ...[
              const SizedBox(height: 8),
              _noticeBanner(
                context,
                const Key('wa-sheet-empty-window'),
                context.tr('waWindowEmpty'),
                context.pal.goldText,
              ),
            ],
            ?_warningsSection(context),
            const SizedBox(height: 10),
            TextField(
              key: const Key('wa-sheet-preview'),
              controller: _controller,
              textDirection: _arabic ? TextDirection.rtl : TextDirection.ltr,
              minLines: 5,
              maxLines: 10,
              decoration: InputDecoration(
                labelText: context.tr('waPreviewLabel'),
                alignLabelWithHint: true,
                border: const OutlineInputBorder(),
              ),
            ),
            if (check.exceedsLimit) ...[
              const SizedBox(height: 10),
              _noticeBanner(
                context,
                const Key('wa-sheet-length-warning'),
                context.tr(widget.isSeasonProgram ? 'waLengthWarning' : 'waLengthWarningSingle'),
                context.pal.alert,
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.end,
              children: [
                OutlinedButton.icon(
                  key: const Key('wa-sheet-copy-btn'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: Text(context.tr('waCopyText')),
                  onPressed: text.isEmpty ? null : _copyText,
                ),
                FilledButton.icon(
                  key: const Key('wa-sheet-open-btn'),
                  style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: Text(context.tr('waOpenInWhatsApp')),
                  onPressed: text.isEmpty ? null : () => _openInWhatsApp(check),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
