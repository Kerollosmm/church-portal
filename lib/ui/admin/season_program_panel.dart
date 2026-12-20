import 'package:material_ui/material_ui.dart';
import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/admin_whatsapp.dart';
import '../../domain/cairo_time.dart';
import '../../domain/features.dart';
import '../../domain/season_schedule_templates.dart';
import 'admin_strings.dart';
import 'whatsapp_share_sheet.dart';

/// Inline Seasonal Program Manager ("برنامج صلوات الموسم") inside the Season Workspace.
class SeasonProgramPanel extends StatelessWidget {
  final String seasonKey;
  final DateTime? startsAt, endsAt;
  final DateTime now;
  final List<SeasonPrayerDraft> items;
  final bool busy;
  final String? errorText;
  final ValueChanged<List<SeasonPrayerDraft>> onChanged;
  final VoidCallback? onShareWhatsApp;

  const SeasonProgramPanel({
    super.key, required this.seasonKey, required this.startsAt, required this.endsAt,
    required this.now, required this.items, required this.onChanged, this.busy = false, this.errorText, this.onShareWhatsApp,
  });

  int get _nextSeed => now.microsecondsSinceEpoch ^ items.length;

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    return Card(
      key: const Key('season-program-panel'), margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Icon(Icons.calendar_month_rounded, size: 20, color: context.pal.primary),
            Text(context.tr('spTitle'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: context.pal.ink)),
            Container(key: const Key('sp-count-badge'), padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), decoration: BoxDecoration(color: context.pal.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)), child: Text('${items.length}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: context.pal.primary))),
          ]),
          const SizedBox(height: 8),
          _toolbar(context),
          if (errorText != null) _banner(context, const Key('sp-error-banner'), errorText!, context.pal.alert),
          if (items.isEmpty) _banner(context, const Key('sp-zero-guardrail'), context.tr('spZeroGuardrail'), context.pal.goldText)
          else LayoutBuilder(builder: (ctx, c) => Padding(padding: const EdgeInsets.only(top: 10), child: Column(children: [for (var i = 0; i < items.length; i++) _rowCard(ctx, i, c.maxWidth >= 840)]))),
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
    final hasVisible = items.any((d) => d.visible);
    return Wrap(spacing: 8, runSpacing: 8, children: [
      FilledButton.tonalIcon(key: const Key('sp-holy-week-btn'), style: FilledButton.styleFrom(minimumSize: const Size(48, 48)), icon: const Icon(Icons.auto_awesome_rounded, size: 18), label: Text(context.tr('spHolyWeekBtn')), onPressed: busy ? null : () => _applyWithGuard(context, buildHolyWeekTemplate(HolyWeekConfig(startsAt: startsAt, endsAt: endsAt, fallbackAnchor: now, uidSeed: _nextSeed)))),
      OutlinedButton.icon(key: const Key('sp-revival-btn'), style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)), icon: const Icon(Icons.date_range_rounded, size: 18), label: Text(context.tr('spRevivalBtn')), onPressed: busy ? null : () => _triggerRevival(context)),
      OutlinedButton.icon(key: const Key('sp-add-btn'), style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)), icon: const Icon(Icons.add_rounded, size: 18), label: Text(context.tr('spAddPrayer')), onPressed: busy ? null : () { final c = CairoTime.calendarDate(startsAt ?? now); onChanged([...items, SeasonPrayerDraft(uid: 'add_$_nextSeed', date: CairoTime.at(c.year, c.month, c.day), start: '18:00', order: (items.length + 1) * 10)]); }),
      OutlinedButton.icon(key: const Key('sp-share-wa-btn'), style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)), icon: const Icon(Icons.share_outlined, size: 18), label: Text(context.tr('spShareWhatsApp')), onPressed: busy || !hasVisible ? null : () => _openShareSheet(context)),
    ]);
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
    var sTime = '18:30', eTime = '21:00', place = '', prefix = seasonKey == 'kiahk' ? 'تسبحة كيهك' : 'صلاة النهضة', serviceType = seasonKey == 'kiahk' ? 'praise' : 'vespers';
    return showDialog<RevivalBulkConfig>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) => AlertDialog(
        key: const Key('sp-revival-dialog'), title: Text(ctx.tr('spRevivalBtn')),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextFormField(key: const Key('sp-rev-prefix'), initialValue: prefix, decoration: InputDecoration(labelText: ctx.tr('spTitlePrefix')), onChanged: (v) => prefix = v),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: TextFormField(key: const Key('sp-rev-start'), initialValue: sTime, textDirection: TextDirection.ltr, decoration: InputDecoration(labelText: ctx.tr('spStart'), hintText: '18:30'), onChanged: (v) => sTime = v)),
            const SizedBox(width: 8),
            Expanded(child: TextFormField(key: const Key('sp-rev-end'), initialValue: eTime, textDirection: TextDirection.ltr, decoration: InputDecoration(labelText: ctx.tr('spEnd'), hintText: '21:00'), onChanged: (v) => eTime = v)),
          ]),
          const SizedBox(height: 8),
          TextFormField(key: const Key('sp-rev-place'), initialValue: place, decoration: InputDecoration(labelText: ctx.tr('spPlace')), onChanged: (v) => place = v),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(key: const Key('sp-rev-type'), initialValue: serviceType, decoration: InputDecoration(labelText: ctx.tr('spServiceType')), items: [for (final t in const ['vespers', 'praise', 'mass', 'other']) DropdownMenuItem(value: t, child: Text(ctx.tr('spType_$t')))], onChanged: (v) => setS(() => serviceType = v ?? serviceType)),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('cancel'))),
          FilledButton(key: const Key('sp-rev-submit'), onPressed: () => Navigator.pop(ctx, RevivalBulkConfig(startsAt: start, endsAt: end, startTime: sTime, endTime: eTime, serviceType: serviceType, titlePrefix: prefix, placeAr: place, uidSeed: _nextSeed)), child: Text(ctx.tr('spGenerate'))),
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
    final dateText = c != null ? '${c.year}-${c.month.toString().padLeft(2, '0')}-${c.day.toString().padLeft(2, '0')}' : (d.weekday != null ? context.tr('spWeekday', {'d': '${d.weekday}'}) : context.tr('spPickDate'));
    final dateBtn = OutlinedButton.icon(key: Key('sp-date-${d.uid}'), style: OutlinedButton.styleFrom(minimumSize: const Size(48, 44), padding: const EdgeInsets.symmetric(horizontal: 10)), icon: const Icon(Icons.event_outlined, size: 16), label: Text(dateText, style: const TextStyle(fontSize: 12.5)), onPressed: busy ? null : () => _pickDate(context, i));
    final controls = Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(key: Key('sp-up-$i'), tooltip: context.tr('moveUp'), icon: const Icon(Icons.arrow_upward_rounded, size: 18), onPressed: busy || i == 0 ? null : () => _moveRow(i, i - 1)),
      IconButton(key: Key('sp-down-$i'), tooltip: context.tr('moveDown'), icon: const Icon(Icons.arrow_downward_rounded, size: 18), onPressed: busy || i == items.length - 1 ? null : () => _moveRow(i, i + 1)),
      IconButton(key: Key('sp-del-$i'), tooltip: context.tr('delete'), icon: Icon(Icons.delete_outline_rounded, size: 18, color: context.pal.alert), onPressed: busy ? null : () => onChanged(reindexSeasonDrafts(List.of(items)..removeAt(i)))),
    ]);
    final nameF = _input('sp-name-${d.uid}', d.nameAr, context.tr('spPrayerName'), (v) => _updateRow(i, d.withPatch(SeasonPrayerPatch(nameAr: v))));
    final startF = _input('sp-start-${d.uid}', d.start, context.tr('spStart'), (v) => _updateRow(i, d.withPatch(SeasonPrayerPatch(start: v))), ltr: true, hint: '18:30');
    final endF = _input('sp-end-${d.uid}', d.end, context.tr('spEnd'), (v) => _updateRow(i, d.withPatch(SeasonPrayerPatch(end: v))), ltr: true, hint: '21:00');
    final placeF = _input('sp-place-${d.uid}', d.placeAr, context.tr('spPlace'), (v) => _updateRow(i, d.withPatch(SeasonPrayerPatch(placeAr: v))));
    final speakerF = _input('sp-speaker-${d.uid}', d.speakerAr, context.tr('spSpeaker'), (v) => _updateRow(i, d.withPatch(SeasonPrayerPatch(speakerAr: v))));
    final topicF = _input('sp-topic-${d.uid}', d.topicAr, context.tr('spTopic'), (v) => _updateRow(i, d.withPatch(SeasonPrayerPatch(topicAr: v))));
    return Container(
      key: Key('sp-row-${d.uid}'), margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: context.pal.surfaceAlt, borderRadius: BorderRadius.circular(10), border: Border.all(color: context.pal.controlBorder.withValues(alpha: 0.4))),
      child: wide
          ? Column(children: [Row(children: [dateBtn, const SizedBox(width: 8), Expanded(flex: 3, child: nameF), const SizedBox(width: 8), SizedBox(width: 96, child: startF), const SizedBox(width: 8), SizedBox(width: 96, child: endF), const SizedBox(width: 8), Expanded(flex: 2, child: placeF), controls]), const SizedBox(height: 8), Row(children: [Expanded(child: speakerF), const SizedBox(width: 8), Expanded(child: topicF)])])
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Row(children: [Expanded(child: Align(alignment: AlignmentDirectional.centerStart, child: dateBtn)), controls]), const SizedBox(height: 8), nameF, const SizedBox(height: 8), Row(children: [Expanded(child: startF), const SizedBox(width: 8), Expanded(child: endF)]), const SizedBox(height: 8), placeF, const SizedBox(height: 8), speakerF, const SizedBox(height: 8), topicF]),
    );
  }

  Widget _input(String keyId, String val, String label, ValueChanged<String> onEdit, {bool ltr = false, String? hint}) =>
      TextFormField(key: ValueKey(keyId), initialValue: val, enabled: !busy, textDirection: ltr ? TextDirection.ltr : null, decoration: InputDecoration(labelText: label, hintText: hint, isDense: true), onChanged: onEdit);
}
