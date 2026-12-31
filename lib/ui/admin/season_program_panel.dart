import 'package:material_ui/material_ui.dart';
import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/admin_whatsapp.dart';
import '../../domain/cairo_time.dart';
import '../../domain/features.dart';
import '../../domain/season_schedule_templates.dart';
import '../../domain/time_format.dart' show weekdayName;
import '../widgets/common.dart' show localDigits;
import 'admin_strings.dart';
import 'whatsapp_share_sheet.dart';

/// Inline Seasonal Program Manager ("برنامج صلوات الموسم") inside the Season Workspace.
class SeasonProgramPanel extends StatelessWidget {
  static const _serviceTypes = ['mass', 'vespers', 'praise', 'other'];

  final String seasonKey;
  final DateTime? startsAt, endsAt;
  final DateTime now;
  final List<SeasonPrayerDraft> items;
  final bool busy;
  final String? errorText;
  final String? rekeyKeepNotice;
  final ValueChanged<List<SeasonPrayerDraft>> onChanged;
  final ValueChanged<int>? onRemoveRow;
  final VoidCallback? onShareWhatsApp;

  const SeasonProgramPanel({
    super.key, required this.seasonKey, required this.startsAt, required this.endsAt,
    required this.now, required this.items, required this.onChanged, this.onRemoveRow, this.busy = false, this.errorText, this.rekeyKeepNotice, this.onShareWhatsApp,
  });

  int get _nextSeed => now.microsecondsSinceEpoch ^ items.length;

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final visibleCount = items.where((d) => d.visible).length;
    final hiddenCount = items.length - visibleCount;
    final countLabel = hiddenCount > 0
        ? context.tr('spCountWithHidden', {
            'v': localDigits(context, '$visibleCount'),
            'h': localDigits(context, '$hiddenCount'),
          })
        : localDigits(context, '$visibleCount');
    return Card(
      key: const Key('season-program-panel'), margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Icon(Icons.calendar_month_rounded, size: 20, color: context.pal.primary),
            Text(context.tr('spTitle'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: context.pal.ink)),
            Container(
              key: const Key('sp-count-badge'),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: context.pal.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
              child: Text(countLabel, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: context.pal.primary)),
            ),
          ]),
          const SizedBox(height: 8),
          _toolbar(context),
          if (rekeyKeepNotice != null) _banner(context, const Key('sp-rekey-keep-banner'), rekeyKeepNotice!, context.pal.primary),
          if (errorText != null) _banner(context, const Key('sp-error-banner'), errorText!, context.pal.alert),
          if (countOutOfRangeSeasonDrafts(items, startsAt, endsAt) case final outOfRange when outOfRange > 0)
            _banner(
              context,
              const Key('sp-out-of-range-warn'),
              context.pick(
                'تنبيه: توجد ${localDigits(context, '$outOfRange')} صلاة خارج تواريخ الموسم الحالية — لم يتم حذف أي صلاة؛ يمكنك تعديل التواريخ أو تحديث القالب يدويًا.',
                'Warning: $outOfRange prayer(s) fall outside the current season dates — no prayers were deleted; adjust their dates or re-apply a template manually.',
              ),
              context.pal.goldText,
            ),
          if (!items.any((d) => d.visible))
            _banner(context, const Key('sp-zero-guardrail'), context.tr('spZeroGuardrail'), context.pal.goldText),
          if (items.isNotEmpty)
            LayoutBuilder(builder: (ctx, c) => Padding(padding: const EdgeInsets.only(top: 10), child: Column(children: [for (var i = 0; i < items.length; i++) _rowCard(ctx, i, c.maxWidth >= 840)]))),
        ]),
      ),
    );
  }

  void _openShareSheet(BuildContext context) {
    if (onShareWhatsApp != null) {
      onShareWhatsApp!();
      return;
    }
    showAdminWhatsAppShareSheet(
      context,
      features: FeatureSettings.defaults,
      seasonHeader: SeasonWhatsAppHeader(startsAt: startsAt, endsAt: endsAt),
      seasonItems: items,
      now: now,
    );
  }

  Widget _toolbar(BuildContext context) {
    final primary = primaryTemplateForSeasonKey(seasonKey);
    final secondary = secondaryTemplatesForSeasonKey(seasonKey);
    final hasVisible = items.any((d) => d.visible);
    return Wrap(spacing: 8, runSpacing: 8, children: [
      if (primary != null)
        FilledButton.tonalIcon(
          key: Key(primary.buttonKey),
          style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
          icon: const Icon(Icons.auto_awesome_rounded, size: 18),
          label: Text(context.tr(primary.labelKey)),
          onPressed: busy ? null : () => _applyTemplate(context, primary),
        ),
      if (primary == null)
        FilledButton.tonalIcon(
          key: const Key('sp-revival-btn'),
          style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
          icon: const Icon(Icons.date_range_rounded, size: 18),
          label: Text(context.tr('spRevivalBtn')),
          onPressed: busy ? null : () => _triggerRevival(context),
        )
      else
        OutlinedButton.icon(
          key: const Key('sp-revival-btn'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
          icon: const Icon(Icons.date_range_rounded, size: 18),
          label: Text(context.tr('spRevivalBtn')),
          onPressed: busy ? null : () => _triggerRevival(context),
        ),
      if (secondary.isNotEmpty) _templateMenu(context, secondary),
      OutlinedButton.icon(
        key: const Key('sp-add-btn'),
        style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
        icon: const Icon(Icons.add_rounded, size: 18),
        label: Text(context.tr('spAddPrayer')),
        onPressed: busy ? null : _addManualPrayer,
      ),
      Tooltip(
        key: const Key('sp-share-wa-tooltip'),
        message: !hasVisible ? context.tr('spShareWhatsAppDisabledTip') : '',
        child: OutlinedButton.icon(
          key: const Key('sp-share-wa-btn'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
          icon: const Icon(Icons.share_outlined, size: 18),
          label: Text(context.tr('spShareWhatsApp')),
          onPressed: busy || !hasVisible ? null : () => _openShareSheet(context),
        ),
      ),
    ]);
  }

  Widget _templateMenu(BuildContext context, List<SeasonScheduleTemplateSpec> specs) {
    final border = context.pal.controlBorder;
    return PopupMenuButton<SeasonScheduleTemplateSpec>(
      key: const Key('sp-more-templates-btn'),
      enabled: !busy,
      tooltip: context.tr('spMoreTemplates'),
      onSelected: (spec) => _applyTemplate(context, spec),
      itemBuilder: (ctx) => [
        for (final spec in specs)
          PopupMenuItem<SeasonScheduleTemplateSpec>(
            key: Key('sp-tpl-menu-${spec.seasonKey}'),
            value: spec,
            child: Text(ctx.tr(spec.labelKey)),
          ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: busy ? border.withValues(alpha: 0.4) : border),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.auto_awesome_outlined, size: 18, color: busy ? context.pal.muted : context.pal.primary),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                context.tr('spMoreTemplates'),
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: busy ? context.pal.muted : context.pal.primary),
              ),
            ),
            const SizedBox(width: 2),
            Icon(Icons.arrow_drop_down_rounded, size: 18, color: busy ? context.pal.muted : context.pal.primary),
          ]),
        ),
      ),
    );
  }

  void _addManualPrayer() {
    final c = CairoTime.calendarDate(startsAt ?? now);
    onChanged([
      ...items,
      SeasonPrayerDraft(
        uid: 'add_$_nextSeed',
        date: CairoTime.at(c.year, c.month, c.day),
        start: '18:00',
        order: (items.length + 1) * 10,
      ),
    ]);
  }

  Future<void> _applyTemplate(BuildContext context, SeasonScheduleTemplateSpec spec) async {
    final generated = spec.build(SeasonTemplateConfig(
      startsAt: startsAt,
      endsAt: endsAt,
      fallbackAnchor: now,
      uidSeed: _nextSeed,
    ));
    if (generated.isEmpty) {
      final msgKey = spec.kind == SeasonScheduleTemplateKind.kiahk ? 'spNoKiahkWeekends' : 'spInvalidRange';
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.tr(msgKey))));
      return;
    }
    await _applyWithGuard(context, generated);
  }

  Widget _banner(BuildContext context, Key key, String text, Color color) => Container(
    key: key, margin: const EdgeInsets.only(top: 10), padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(10), border: Border.all(color: color.withValues(alpha: 0.6))),
    child: Text(text, style: TextStyle(fontSize: 12.5, color: color, fontWeight: FontWeight.w600, height: 1.4)),
  );

  Future<void> _applyWithGuard(BuildContext context, List<SeasonPrayerDraft> generated) async {
    if (generated.isEmpty) return;
    var mode = ScheduleApplyMode.replace;
    if (items.isNotEmpty) {
      final picked = await showDialog<ScheduleApplyMode>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const Key('sp-apply-mode-dialog'), title: Text(ctx.tr('spApplyModeTitle')), content: Text(ctx.tr('spApplyModeBody', {'n': '${items.length}'})),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('cancel'))),
            OutlinedButton(key: const Key('sp-mode-append'), onPressed: () => Navigator.pop(ctx, ScheduleApplyMode.append), child: Text(ctx.tr('spAppend'))),
            FilledButton(key: const Key('sp-mode-replace'), onPressed: () => Navigator.pop(ctx, ScheduleApplyMode.replace), child: Text(ctx.tr('spReplace'))),
          ],
        ),
      );
      if (picked == null) return;
      mode = picked;
    }
    onChanged(applyScheduleDrafts(items, generated, mode));
  }

  Future<void> _triggerRevival(BuildContext context) async {
    if (startsAt == null || endsAt == null) { ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.tr('spNeedDates')))); return; }
    final cfg = await _showRevivalDialog(context, startsAt!, endsAt!);
    if (cfg == null || !context.mounted) return;
    final res = buildRevivalBulkSchedule(cfg);
    if (res.items.isEmpty) { ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.tr('spInvalidRange')))); return; }
    await _applyWithGuard(context, res.items);
    if (res.capped && context.mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.tr('spCappedNotice', {'max': '$maxBulkRevivalDays'}))));
  }

  Future<RevivalBulkConfig?> _showRevivalDialog(BuildContext context, DateTime start, DateTime end) {
    var sTime = '18:30', eTime = '21:00', place = '', prefix = 'صلاة النهضة', serviceType = 'vespers';
    String? startErr, endErr;
    return showDialog<RevivalBulkConfig>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) => AlertDialog(
        key: const Key('sp-revival-dialog'), title: Text(ctx.tr('spRevivalBtn')),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextFormField(key: const Key('sp-rev-prefix'), initialValue: prefix, decoration: InputDecoration(labelText: ctx.tr('spTitlePrefix')), onChanged: (v) => prefix = v),
          const SizedBox(height: 8),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: TextFormField(
              key: const Key('sp-rev-start'),
              initialValue: sTime,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(labelText: ctx.tr('spStart'), hintText: '18:30', errorText: startErr, errorMaxLines: 3),
              onChanged: (v) {
                sTime = v;
                if (startErr != null || endErr != null) setS(() { startErr = null; endErr = null; });
              },
            )),
            const SizedBox(width: 8),
            Expanded(child: TextFormField(
              key: const Key('sp-rev-end'),
              initialValue: eTime,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(labelText: ctx.tr('spEnd'), hintText: '21:00', errorText: endErr, errorMaxLines: 3),
              onChanged: (v) {
                eTime = v;
                if (endErr != null) setS(() => endErr = null);
              },
            )),
          ]),
          const SizedBox(height: 8),
          TextFormField(key: const Key('sp-rev-place'), initialValue: place, decoration: InputDecoration(labelText: ctx.tr('spPlace')), onChanged: (v) => place = v),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(key: const Key('sp-rev-type'), initialValue: serviceType, decoration: InputDecoration(labelText: ctx.tr('spServiceType')), items: [for (final t in _serviceTypes) DropdownMenuItem(value: t, child: Text(ctx.tr('spType_$t')))], onChanged: (v) => setS(() => serviceType = v ?? serviceType)),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('cancel'))),
          FilledButton(
            key: const Key('sp-rev-submit'),
            onPressed: () {
              final nextStartErr = isValidSeasonHm(sTime) ? null : ctx.tr('spRevivalErrStart');
              final trimmedEnd = eTime.trim();
              final invalidEnd = trimmedEnd.isNotEmpty &&
                  (!isValidSeasonHm(trimmedEnd) ||
                      (nextStartErr == null && normalizeSeasonHm(trimmedEnd) == normalizeSeasonHm(sTime)));
              final nextEndErr = invalidEnd ? ctx.tr('spRevivalErrEnd') : null;
              if (nextStartErr != null || nextEndErr != null) {
                setS(() {
                  startErr = nextStartErr;
                  endErr = nextEndErr;
                });
                return;
              }
              Navigator.pop(
                ctx,
                RevivalBulkConfig(
                  startsAt: start,
                  endsAt: end,
                  startTime: sTime,
                  endTime: eTime,
                  serviceType: serviceType,
                  titlePrefix: prefix,
                  placeAr: place,
                  uidSeed: _nextSeed,
                ),
              );
            },
            child: Text(ctx.tr('spGenerate')),
          ),
        ],
      )),
    );
  }

  void _updateRow(int i, SeasonPrayerDraft next) => onChanged([for (var k = 0; k < items.length; k++) k == i ? next : items[k]]);
  void _moveRow(int from, int to) { if (to < 0 || to >= items.length) return; final list = List<SeasonPrayerDraft>.of(items); list.insert(to, list.removeAt(from)); onChanged(reindexSeasonDrafts(list)); }

  Future<void> _pickDate(BuildContext context, int i) async {
    final c = CairoTime.calendarDate(items[i].date ?? startsAt ?? now);
    final picked = await showDatePicker(context: context, initialDate: DateTime(c.year, c.month, c.day), firstDate: DateTime(2020), lastDate: DateTime(2040));
    if (picked != null) _updateRow(i, items[i].withPatch(SeasonPrayerPatch(date: CairoTime.at(picked.year, picked.month, picked.day), clearWeekday: true)));
  }

  Widget _rowCard(BuildContext context, int i, bool wide) {
    final d = items[i], c = d.date == null ? null : CairoTime.calendarDate(d.date!);
    final dayLabel = d.weekday != null ? weekdayName(d.weekday, arabic: context.isAr) : '';
    final dateText = c != null
        ? '${c.year}-${c.month.toString().padLeft(2, '0')}-${c.day.toString().padLeft(2, '0')}'
        : (dayLabel.isNotEmpty ? context.tr('spWeekday', {'d': dayLabel}) : context.tr('spPickDate'));
    final dateBtn = OutlinedButton.icon(key: Key('sp-date-${d.uid}'), style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48), padding: const EdgeInsets.symmetric(horizontal: 10)), icon: const Icon(Icons.event_outlined, size: 16), label: Text(dateText, style: const TextStyle(fontSize: 12.5)), onPressed: busy ? null : () => _pickDate(context, i));
    final visColor = d.visible ? context.pal.success : context.pal.goldText;
    final visBtn = Tooltip(
      message: context.tr(d.visible ? 'spToggleVisibleTip' : 'spToggleHiddenTip'),
      child: OutlinedButton.icon(
        key: Key('sp-vis-${d.uid}'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          foregroundColor: visColor,
          backgroundColor: visColor.withValues(alpha: 0.1),
          side: BorderSide(color: visColor.withValues(alpha: 0.5)),
        ),
        icon: Icon(d.visible ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 16),
        label: Text(context.tr(d.visible ? 'spPrayerVisible' : 'spPrayerHidden'), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
        onPressed: busy ? null : () => _updateRow(i, d.withPatch(SeasonPrayerPatch(visible: !d.visible))),
      ),
    );
    final controls = Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(key: Key('sp-up-$i'), tooltip: context.tr('moveUp'), icon: const Icon(Icons.arrow_upward_rounded, size: 18), onPressed: busy || i == 0 ? null : () => _moveRow(i, i - 1)),
      IconButton(key: Key('sp-down-$i'), tooltip: context.tr('moveDown'), icon: const Icon(Icons.arrow_downward_rounded, size: 18), onPressed: busy || i == items.length - 1 ? null : () => _moveRow(i, i + 1)),
      IconButton(
        key: Key('sp-del-$i'),
        tooltip: context.tr('delete'),
        icon: Icon(Icons.delete_outline_rounded, size: 18, color: context.pal.alert),
        onPressed: busy
            ? null
            : () {
                if (onRemoveRow != null) {
                  onRemoveRow!(i);
                } else {
                  onChanged(reindexSeasonDrafts(List.of(items)..removeAt(i)));
                }
              },
      ),
    ]);
    final nameF = _input('sp-name-${d.uid}', d.nameAr, context.tr('spPrayerName'), (v) => _updateRow(i, d.withPatch(SeasonPrayerPatch(nameAr: v))));
    final typeValue = _serviceTypes.contains(d.type) ? d.type : 'other';
    final typeF = DropdownButtonFormField<String>(
      key: Key('sp-type-${d.uid}'),
      initialValue: typeValue,
      isExpanded: true,
      isDense: true,
      decoration: InputDecoration(labelText: context.tr('spServiceType'), isDense: true),
      items: [for (final t in _serviceTypes) DropdownMenuItem(value: t, child: Text(context.tr('spType_$t'), overflow: TextOverflow.ellipsis))],
      onChanged: busy ? null : (v) { if (v != null) _updateRow(i, d.withPatch(SeasonPrayerPatch(type: v))); },
    );
    final startF = _input('sp-start-${d.uid}', d.start, context.tr('spStart'), (v) => _updateRow(i, d.withPatch(SeasonPrayerPatch(start: v))), ltr: true, hint: '18:30');
    final endF = _input('sp-end-${d.uid}', d.end, context.tr('spEnd'), (v) => _updateRow(i, d.withPatch(SeasonPrayerPatch(end: v))), ltr: true, hint: '21:00');
    final placeF = _input('sp-place-${d.uid}', d.placeAr, context.tr('spPlace'), (v) => _updateRow(i, d.withPatch(SeasonPrayerPatch(placeAr: v))));
    final speakerF = _input('sp-speaker-${d.uid}', d.speakerAr, context.tr('spSpeaker'), (v) => _updateRow(i, d.withPatch(SeasonPrayerPatch(speakerAr: v))));
    final topicF = _input('sp-topic-${d.uid}', d.topicAr, context.tr('spTopic'), (v) => _updateRow(i, d.withPatch(SeasonPrayerPatch(topicAr: v))));
    return Container(
      key: Key('sp-row-${d.uid}'), margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: context.pal.surfaceAlt,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: d.visible ? context.pal.controlBorder.withValues(alpha: 0.4) : context.pal.goldText.withValues(alpha: 0.55)),
      ),
      child: wide
          ? Column(children: [
              Row(children: [dateBtn, const SizedBox(width: 8), Expanded(flex: 3, child: nameF), const SizedBox(width: 8), SizedBox(width: 96, child: startF), const SizedBox(width: 8), SizedBox(width: 96, child: endF), const SizedBox(width: 8), Expanded(flex: 2, child: placeF), controls]),
              const SizedBox(height: 8),
              Row(children: [visBtn, const SizedBox(width: 8), Expanded(flex: 2, child: typeF), const SizedBox(width: 8), Expanded(flex: 3, child: speakerF), const SizedBox(width: 8), Expanded(flex: 3, child: topicF)]),
            ])
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.spaceBetween, children: [dateBtn, visBtn, controls]),
              const SizedBox(height: 8),
              nameF,
              const SizedBox(height: 8),
              typeF,
              const SizedBox(height: 8),
              Row(children: [Expanded(child: startF), const SizedBox(width: 8), Expanded(child: endF)]),
              const SizedBox(height: 8),
              placeF,
              const SizedBox(height: 8),
              speakerF,
              const SizedBox(height: 8),
              topicF,
            ]),
    );
  }

  Widget _input(String keyId, String val, String label, ValueChanged<String> onEdit, {bool ltr = false, String? hint}) =>
      TextFormField(key: ValueKey(keyId), initialValue: val, enabled: !busy, textDirection: ltr ? TextDirection.ltr : null, decoration: InputDecoration(labelText: label, hintText: hint, isDense: true), onChanged: onEdit);
}
