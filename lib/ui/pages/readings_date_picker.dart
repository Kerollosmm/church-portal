import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../domain/bidi.dart' show formatWesternBidi, isolateWesternNumeralsInText;
import '../../domain/coptic_calendar.dart';
import '../../domain/time_format.dart' show formatDate, fullMonthNamesEn, monthNamesAr;
import '../widgets/poster_system.dart' show FocusRingInkWell, PosterSurfaceCard, PosterSurfaceVariant;
import 'readings_widgets.dart' show buildReadingsTheme;

/// Opens the offline bilingual Coptic + Gregorian date picker dialog (ADR-220, ADR-226).
Future<DateTime?> showReadingsDatePicker(BuildContext context,
    {required DateTime initialDate, required DateTimeRange range, required OccasionColors pal}) =>
    showDialog<DateTime>(
      context: context,
      builder: (dialogCtx) => Theme(
        data: buildReadingsTheme(dialogCtx, pal, isLocalDark: pal.dark),
        child: ReadingsDatePickerDialog(
          initialDate: initialDate, firstDate: range.start, lastDate: range.end,
          pal: pal, isAr: Localizations.localeOf(context).languageCode == 'ar',
        ),
      ),
    );

DateTime _utcDay(DateTime d) => DateTime.utc(d.year, d.month, d.day);
int _gregorianDays(int y, int m) => DateTime.utc(y, m + 1, 0).day;
DateTime _clampDay(DateTime d, DateTime min, DateTime max) => d.isBefore(min) ? min : (d.isAfter(max) ? max : d);

class ReadingsDatePickerDialog extends StatefulWidget {
  final DateTime initialDate, firstDate, lastDate;
  final OccasionColors pal;
  final bool isAr;
  const ReadingsDatePickerDialog(
      {super.key, required this.initialDate, required this.firstDate, required this.lastDate, required this.pal, required this.isAr});
  @override State<ReadingsDatePickerDialog> createState() => _ReadingsDatePickerDialogState();
}

class _ReadingsDatePickerDialogState extends State<ReadingsDatePickerDialog> {
  bool _copticMode = true;
  late final DateTime _first = _utcDay(widget.firstDate), _last = _utcDay(widget.lastDate);
  late DateTime _selected = _clampDay(_utcDay(widget.initialDate), _first, _last);
  late CopticDate _coptic = CopticDate.fromGregorian(_selected);

  String _num(int v) => '$v';

  void _selectDate(int year, int month, int day) {
    final next = _copticMode
        ? CopticDate(year, month, day.clamp(1, CopticDate.daysInMonth(year, month))).toGregorian()
        : DateTime.utc(year, month, day.clamp(1, _gregorianDays(year, month)));
    final clamped = _clampDay(next, _first, _last);
    setState(() { _selected = clamped; _coptic = CopticDate.fromGregorian(clamped); });
  }

  bool _selectable(int day) {
    final dt = _copticMode ? CopticDate(_coptic.year, _coptic.month, day).toGregorian() : DateTime.utc(_selected.year, _selected.month, day);
    return !dt.isBefore(_first) && !dt.isAfter(_last);
  }

  Widget _modeTab(String label, Key key, bool selected, VoidCallback onTap) {
    final pal = widget.pal;
    return Expanded(child: Semantics(button: true, selected: selected, child: FocusRingInkWell(
      inkWellKey: key,
      borderRadius: BorderRadius.circular(999),
      focusBorderColor: selected ? pal.onPrimary : pal.primary,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48), alignment: Alignment.center,
        decoration: BoxDecoration(color: selected ? pal.primary : Colors.transparent, borderRadius: BorderRadius.circular(999)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: selected ? pal.onPrimary : pal.ink, height: 1.45),
          ),
        ),
      ),
    )));
  }

  Widget _yearRow(int year, int minY, int maxY, ValueChanged<int> onYear) {
    final pal = widget.pal;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final suffix = _copticMode ? (widget.isAr ? ' ش' : ' AM') : '';
    return Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      IconButton(
        key: const Key('datePickerPrevYear'), tooltip: widget.isAr ? 'السنة السابقة' : 'Previous year',
        icon: Icon(
          isRtl ? Icons.chevron_right_rounded : Icons.chevron_left_rounded,
          textDirection: TextDirection.ltr,
          color: year > minY ? pal.ink : pal.muted,
        ),
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48), onPressed: year > minY ? () => onYear(year - 1) : null,
      ),
      Flexible(
        child: Text(
          '${widget.isAr ? formatWesternBidi(_num(year)) : _num(year)}$suffix',
          key: const Key('datePickerYearLabel'),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: pal.ink),
        ),
      ),
      IconButton(
        key: const Key('datePickerNextYear'), tooltip: widget.isAr ? 'السنة التالية' : 'Next year',
        icon: Icon(
          isRtl ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
          textDirection: TextDirection.ltr,
          color: year < maxY ? pal.ink : pal.muted,
        ),
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48), onPressed: year < maxY ? () => onYear(year + 1) : null,
      ),
    ]);
  }

  Widget _monthDropdown(int month, int count, List<String> names, ValueChanged<int> onMonth) {
    final pal = widget.pal;
    return PosterSurfaceCard(
      elevated: false,
      variant: PosterSurfaceVariant.parchment,
      radius: 12,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: DropdownButtonHideUnderline(child: DropdownButton<int>(
        key: const Key('datePickerMonthDropdown'), value: month, isExpanded: true, dropdownColor: pal.surface,
        iconEnabledColor: pal.ink, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: pal.ink),
        items: [for (var m = 1; m <= count; m++) DropdownMenuItem(value: m, child: Text(names[m], overflow: TextOverflow.ellipsis))],
        onChanged: (v) { if (v != null) onMonth(v); },
      )),
    );
  }

  Widget _dayCell(int d, int activeDay, ValueChanged<int> onDay) {
    final pal = widget.pal;
    final selected = d == activeDay, enabled = _selectable(d);
    final bgColor = selected ? pal.primary : (enabled ? pal.surface : pal.surfaceAlt);
    final borderColor = selected ? pal.selectedChipBorder : (enabled ? pal.controlBorder : pal.hairline);
    return Semantics(
      button: true,
      enabled: enabled,
      selected: selected,
      child: Material(
        color: bgColor,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: borderColor),
        ),
        child: FocusRingInkWell(
          inkWellKey: ValueKey('${_copticMode ? 'copticDay_' : 'gregorianDay_'}$d'),
          borderRadius: BorderRadius.circular(10),
          focusBorderColor: selected ? pal.onPrimary : pal.primary,
          onTap: enabled ? () => onDay(d) : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Center(
                widthFactor: 1.0,
                heightFactor: 1.0,
                child: Text(
                  _num(d),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? pal.onPrimary : (enabled ? pal.ink : pal.muted),
                    decoration: enabled ? null : TextDecoration.lineThrough,
                    decorationColor: pal.muted,
                    height: 1.45,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pal = widget.pal, isAr = widget.isAr;
    final year = _copticMode ? _coptic.year : _selected.year;
    final month = _copticMode ? _coptic.month : _selected.month;
    final day = _copticMode ? _coptic.day : _selected.day;
    final minY = _copticMode ? CopticDate.fromGregorian(_first).year : _first.year;
    final maxY = _copticMode ? CopticDate.fromGregorian(_last).year : _last.year;
    final names = _copticMode ? (isAr ? copticMonthsAr : copticMonthsEn) : (isAr ? monthNamesAr : fullMonthNamesEn);
    final days = _copticMode ? CopticDate.daysInMonth(year, month) : _gregorianDays(year, month);
    final dialog = Dialog(
      key: const Key('readingsDatePickerDialog'), backgroundColor: pal.background,
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kPanelRadius), side: BorderSide(color: pal.controlBorder)),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 372), child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Material(
            color: pal.surface, shape: StadiumBorder(side: BorderSide(color: pal.controlBorder)), clipBehavior: Clip.antiAlias,
            child: Row(children: [
              _modeTab(isAr ? 'القبطي' : 'Coptic', const Key('datePickerCopticTab'), _copticMode, () => setState(() => _copticMode = true)),
              _modeTab(isAr ? 'الميلادي' : 'Gregorian', const Key('datePickerGregorianTab'), !_copticMode, () => setState(() => _copticMode = false)),
            ]),
          ),
          const SizedBox(height: 10),
          _yearRow(year, minY, maxY, (y) => _selectDate(y, month, day)),
          const SizedBox(height: 6),
          _monthDropdown(month, _copticMode ? 13 : 12, names, (m) => _selectDate(year, m, day)),
          const SizedBox(height: 10),
          Wrap(spacing: 4, runSpacing: 4, children: [for (var d = 1; d <= days; d++) _dayCell(d, day, (v) => _selectDate(year, month, v))]),
          const SizedBox(height: 12),
          PosterSurfaceCard(
            key: const Key('datePickerPreview'),
            elevated: false,
            variant: PosterSurfaceVariant.parchment,
            radius: 10,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Text(
              isolateWesternNumeralsInText(
                '${_coptic.format(arabic: isAr)}  •  ${formatDate(_selected, arabic: isAr)}',
                isRtl: isAr,
              ),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: pal.ink, height: 1.45),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: [
            TextButton(
              key: const Key('datePickerCancelButton'), style: TextButton.styleFrom(foregroundColor: pal.ink, minimumSize: const Size(48, 48)),
              onPressed: () => Navigator.of(context).pop(), child: Text(isAr ? 'إلغاء' : 'Cancel'),
            ),
            FilledButton(
              key: const Key('datePickerConfirmButton'),
              style: FilledButton.styleFrom(backgroundColor: pal.primary, foregroundColor: pal.onPrimary, minimumSize: const Size(48, 48)),
              onPressed: () => Navigator.of(context).pop(_selected), child: Text(isAr ? 'اختيار' : 'Select'),
            ),
          ]),
        ]),
      )),
    );
    final isDarkTheme = Theme.of(context).brightness == Brightness.dark;
    return pal.dark && !isDarkTheme
        ? Theme(data: buildReadingsTheme(context, pal, isLocalDark: true), child: dialog)
        : dialog;
  }
}
