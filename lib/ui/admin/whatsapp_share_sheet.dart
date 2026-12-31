import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/admin_whatsapp.dart';
import '../../domain/cairo_time.dart';
import '../../domain/custom_content.dart' show canonicalRoute, isInternalAppLink, isValidSlug;
import '../../domain/features.dart';
import '../../domain/models.dart' show isExpiredAdminDoc, parseDate;
import '../../domain/season_schedule_templates.dart';
import 'admin_strings.dart';
import 'validators/admin_input_parsers.dart' show normalizeUrlInput;

/// Optional test hook overriding external `wa.me` URL launch in widget tests.
@visibleForTesting
Future<bool> Function(String url)? debugLaunchAdminWhatsAppUrl;

/// Optional test hook overriding web platform detection for popup-blocker fallback.
@visibleForTesting
bool? debugAdminWhatsAppIsWeb;

/// Inputs describing an admin document checked for pre-share warnings.
typedef AdminDocShareWarningInput = ({
  String collection,
  Map<String, dynamic> data,
  FeatureSettings features,
  DateTime nowCairo,
  bool unsaved,
  bool? isHiddenOverride,
  bool? categoryHasContent,
});

/// Builds pre-share warning messages for an admin document in
/// Document Editor or Collection List.
List<String> adminDocShareWarnings(
  BuildContext context,
  AdminDocShareWarningInput input,
) {
  final warnings = <String>[];
  final nowCairo = CairoTime.fromInstant(input.nowCairo);
  if (input.unsaved) {
    warnings.add(context.tr('waWarnUnsaved'));
  }
  final hiddenOrInactive =
      (input.isHiddenOverride ?? (input.data['visible'] == false)) ||
      input.data['active'] == false;
  if (hiddenOrInactive) {
    warnings.add(context.tr('waWarnHiddenOrInactive'));
  }
  final isSlugCollection = input.collection == 'pages' || input.collection == 'categories';
  if (isSlugCollection && !isValidSlug('${input.data['slug'] ?? ''}'.trim())) {
    warnings.add(context.tr('waWarnInvalidSlug'));
  }
  if (input.collection == 'pages') {
    final startsAt = parseDate(input.data['startsAt']);
    if (startsAt != null && nowCairo.isBefore(startsAt)) {
      warnings.add(context.tr('waWarnScheduled'));
    }
  }
  if (input.collection == 'categories' && input.categoryHasContent == false) {
    warnings.add(context.tr('waWarnEmptySection'));
  }
  if (isExpiredAdminDoc(input.collection, input.data, nowCairo)) {
    warnings.add(context.tr('waWarnExpired'));
  }
  if (input.collection == 'alerts') {
    final normLink = normalizeUrlInput('${input.data['link'] ?? ''}');
    final canon = canonicalRoute(normLink);
    if (isInternalAppLink(normLink) && (canon == null || !input.features.routeEnabled(canon))) {
      warnings.add(context.tr('waWarnDisabledRoute'));
    }
  }
  return warnings;
}

/// Optional customization for [AdminWhatsAppShareSheet] (custom message
/// formatter, initial language override, warning notices, and share blocking).
class AdminWhatsAppShareOptions {
  final String Function(bool arabic)? messageBuilder;
  final List<String> warnings;
  final bool? initialArabic;
  final bool blockSharing;

  const AdminWhatsAppShareOptions({
    this.messageBuilder,
    this.warnings = const [],
    this.initialArabic,
    this.blockSharing = false,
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
  final requestedArabic = options?.initialArabic ?? item?.arabic ?? context.isAr;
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
      initialArabic: features.englishEnabled ? requestedArabic : true,
      feedbackContext: context,
      options: options,
    ),
  );
}

enum _InlineFeedbackKind { success, info, error }

class _InlineFeedback {
  final _InlineFeedbackKind kind;
  final String message;
  final String? manualCopyText;

  const _InlineFeedback(this.kind, this.message, {this.manualCopyText});
}

class _PendingTemplateChange {
  final bool nextArabic;
  final int? nextUpcomingDays;

  const _PendingTemplateChange({
    required this.nextArabic,
    required this.nextUpcomingDays,
  });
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
  late String _lastGeneratedMessage;
  bool _updatingController = false;
  bool _actionBusy = false;
  _InlineFeedback? _feedback;
  _PendingTemplateChange? _pendingChange;

  @override
  void initState() {
    super.initState();
    registerAdminStrings();
    _arabic = widget.features.englishEnabled ? widget.initialArabic : true;
    _lastGeneratedMessage = _buildMessage();
    _controller = TextEditingController(text: _lastGeneratedMessage);
    _controller.addListener(_onTextEdited);
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onTextEdited)
      ..dispose();
    super.dispose();
  }

  bool get _hasManualEdits => _controller.text != _lastGeneratedMessage;

  void _onTextEdited() {
    if (!mounted || _updatingController) return;
    setState(() {
      _feedback = null;
      if (!_hasManualEdits) {
        _pendingChange = null;
      }
    });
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
        now: item.now ?? widget.now,
        categoryHasContent: item.categoryHasContent,
      ),
      features: widget.features,
    );
  }

  void _refreshMessage() {
    final next = _buildMessage();
    _lastGeneratedMessage = next;
    _updatingController = true;
    try {
      _controller.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    } finally {
      _updatingController = false;
    }
  }

  void _requestTemplateChange({required bool nextArabic, required int? nextUpcomingDays}) {
    if (!widget.features.englishEnabled && !nextArabic) return;
    if (nextArabic == _arabic && nextUpcomingDays == _upcomingDays) {
      if (_pendingChange != null) {
        setState(() => _pendingChange = null);
      }
      return;
    }
    if (_hasManualEdits) {
      setState(() {
        _feedback = null;
        _pendingChange = _PendingTemplateChange(
          nextArabic: nextArabic,
          nextUpcomingDays: nextUpcomingDays,
        );
      });
      return;
    }
    setState(() {
      _arabic = nextArabic;
      _upcomingDays = nextUpcomingDays;
      _pendingChange = null;
      _feedback = null;
      _refreshMessage();
    });
  }

  void _confirmPendingChange() {
    final pending = _pendingChange;
    if (pending == null) return;
    setState(() {
      _arabic = widget.features.englishEnabled ? pending.nextArabic : true;
      _upcomingDays = pending.nextUpcomingDays;
      _pendingChange = null;
      _feedback = null;
      _refreshMessage();
    });
  }

  void _cancelPendingChange() {
    if (_pendingChange == null) return;
    setState(() => _pendingChange = null);
  }

  void _setArabic(bool arabic) =>
      _requestTemplateChange(nextArabic: arabic, nextUpcomingDays: _upcomingDays);

  void _setUpcomingDays(int? days) =>
      _requestTemplateChange(nextArabic: _arabic, nextUpcomingDays: days);

  Future<bool> _tryCopyToClipboard(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      return true;
    } catch (_) {
      return false;
    }
  }

  bool get _sharingBlocked => widget.options?.blockSharing ?? false;

  Future<void> _copyText() async {
    final text = _controller.text.trim();
    if (_sharingBlocked || text.isEmpty || _actionBusy) return;
    setState(() {
      _actionBusy = true;
      _feedback = null;
    });
    try {
      final copied = await _tryCopyToClipboard(text);
      if (!mounted) return;
      setState(() {
        _feedback = copied
            ? _InlineFeedback(_InlineFeedbackKind.success, context.tr('copiedWhatsApp'))
            : _InlineFeedback(
                _InlineFeedbackKind.error,
                context.tr('copyWhatsAppFailed'),
                manualCopyText: text,
              );
      });
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<void> _applyCopyFallback(
    String text, {
    required String copiedKey,
    required String failedKey,
    _InlineFeedbackKind failedKind = _InlineFeedbackKind.error,
  }) async {
    final copied = await _tryCopyToClipboard(text);
    if (!mounted) return;
    setState(() {
      _feedback = copied
          ? _InlineFeedback(_InlineFeedbackKind.info, context.tr(copiedKey))
          : _InlineFeedback(failedKind, context.tr(failedKey), manualCopyText: text);
    });
  }

  Future<void> _openInWhatsApp(WhatsAppLaunchCheck check) async {
    final text = _controller.text.trim();
    if (_sharingBlocked || text.isEmpty || _actionBusy) return;
    setState(() {
      _actionBusy = true;
      _feedback = null;
    });
    try {
      if (check.exceedsLimit) {
        await _applyCopyFallback(
          text,
          copiedKey: 'waFallbackCopied',
          failedKey: 'copyWhatsAppFailed',
        );
        return;
      }
      final launcher = debugLaunchAdminWhatsAppUrl ?? openUrl;
      bool launched = false;
      try {
        launched = await launcher(check.uri.toString());
      } catch (_) {
        launched = false;
      }
      if (!mounted) return;
      if (!launched) {
        await _applyCopyFallback(
          text,
          copiedKey: 'waLaunchBlockedCopied',
          failedKey: 'waLaunchBlockedCopyFailed',
        );
      } else if (debugAdminWhatsAppIsWeb ?? kIsWeb) {
        // On web, url_launcher_web opens with noopener,noreferrer and always
        // returns true even if the browser blocks the popup, so always provide
        // a clipboard/manual-copy fallback with visible in-sheet feedback.
        await _applyCopyFallback(
          text,
          copiedKey: 'waWebLaunchedCopied',
          failedKey: 'waWebLaunchedCopyFailed',
          failedKind: _InlineFeedbackKind.info,
        );
      }
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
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
          if (widget.features.englishEnabled)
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

  Widget _overwriteConfirmBanner(BuildContext context) {
    final color = context.pal.goldText;
    return Container(
      key: const Key('wa-sheet-overwrite-confirm'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.55)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr('waOverwriteConfirmText'),
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: color, height: 1.4),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              OutlinedButton(
                key: const Key('wa-sheet-overwrite-cancel'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: _cancelPendingChange,
                child: Text(context.tr('waOverwriteCancel')),
              ),
              FilledButton(
                key: const Key('wa-sheet-overwrite-apply'),
                style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: _confirmPendingChange,
                child: Text(context.tr('waOverwriteApply')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _feedbackBanner(BuildContext context, _InlineFeedback feedback) {
    final color = switch (feedback.kind) {
      _InlineFeedbackKind.success => context.pal.success,
      _InlineFeedbackKind.info => context.pal.primary,
      _InlineFeedbackKind.error => context.pal.alert,
    };
    final icon = switch (feedback.kind) {
      _InlineFeedbackKind.success => Icons.check_circle_outline_rounded,
      _InlineFeedbackKind.info => Icons.info_outline_rounded,
      _InlineFeedbackKind.error => Icons.error_outline_rounded,
    };
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        key: const Key('wa-sheet-feedback'),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.55)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 18, color: color),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    feedback.message,
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: color, height: 1.4),
                  ),
                ),
              ],
            ),
            if (feedback.manualCopyText != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: context.pal.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: color.withValues(alpha: 0.35)),
                ),
                child: SelectableText(
                  feedback.manualCopyText!,
                  key: const Key('wa-sheet-manual-copy-text'),
                  textDirection: _arabic ? TextDirection.rtl : TextDirection.ltr,
                  style: TextStyle(fontSize: 12.5, color: context.pal.ink, height: 1.4),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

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
    final header = widget.seasonHeader;
    final windowEmpty = widget.isSeasonProgram &&
        selectSeasonProgramDrafts(
          widget.seasonItems!,
          upcomingDays: _upcomingDays,
          now: widget.now,
          window: header == null ? null : SeasonDateWindow(startsAt: header.startsAt, endsAt: header.endsAt),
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
            if (_pendingChange != null) ...[
              const SizedBox(height: 8),
              _overwriteConfirmBanner(context),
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
            if (_feedback case final fb?) ...[
              const SizedBox(height: 10),
              _feedbackBanner(context, fb),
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
                  onPressed: _sharingBlocked || text.isEmpty || _actionBusy ? null : _copyText,
                ),
                FilledButton.icon(
                  key: const Key('wa-sheet-open-btn'),
                  style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: Text(context.tr('waOpenInWhatsApp')),
                  onPressed: _sharingBlocked || text.isEmpty || _actionBusy ? null : () => _openInWhatsApp(check),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
