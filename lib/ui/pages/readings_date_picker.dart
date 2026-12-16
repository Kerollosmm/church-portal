import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../domain/coptic_calendar.dart';
import '../../domain/rules.dart' show toArabicDigits;
import '../../domain/time_format.dart' show formatDate, fullMonthNamesEn, monthNamesAr;

/// Opens the offline bilingual Coptic + Gregorian date picker dialog (ADR-220).
Future<DateTime?> showReadingsDatePicker(
  BuildContext context, {
  required DateTime initialDate,
  required DateTimeRange range,
  required OccasionColors pal,
}) =>
    showDialog<DateTime>(
      context: context,
      builder: (_) => ReadingsDatePickerDialog(
        initialDate: initialDate,
        firstDate: range.start,
        lastDate: range.end,
        pal: pal,
        isAr: Localizations.localeOf(context).languageCode == 'ar',
      ),
    );

DateTime _utcDay(DateTime d) => DateTime.utc(d.year, d.month, d.day);
int _gregorianDays(int y, int m) => DateTime.utc(y, m + 1, 0).day;
DateTime _clampDay(DateTime d, DateTime min, DateTime max) => d.isBefore(min) ? min : (d.isAfter(max) ? max : d);

class ReadingsDatePickerDialog extends StatefulWidget {
  final DateTime initialDate, firstDate, lastDate;
  final OccasionColors pal;
  final bool isAr;
  const ReadingsDatePickerDialog({
    super.key,
    required this.initialDate,
    required this.firstDate,
    required this.lastDate,
    required this.pal,
    required this.isAr,
  });

  @override
  State<ReadingsDatePickerDialog> createState() => _ReadingsDatePickerDialogState();
}

class _ReadingsDatePickerDialogState extends State<ReadingsDatePickerDialog> {
  bool _copticMode = true;
  late final DateTime _first = _utcDay(widget.firstDate);
  late final DateTime _last = _utcDay(widget.lastDate);
  late DateTime _selected = _clampDay(_utcDay(widget.initialDate), _first, _last);
  late CopticDate _coptic = CopticDate.fromGregorian(_selected);

  String _num(int v) => widget.isAr ? toArabicDigits('$v') : '$v';

  void _selectDate(int year, int month, int day) {
    final next = _copticMode
        ? CopticDate(year, month, day.clamp(1, CopticDate.daysInMonth(year, month))).toGregorian()
        : DateTime.utc(year, month, day.clamp(1, _gregorianDays(year, month)));
    final clamped = _clampDay(next, _first, _last);
    setState(() {
      _selected = clamped;
      _coptic = CopticDate.fromGregorian(clamped);
    });
  }

  bool _selectable(int day) {
    final dt = _copticMode
        ? CopticDate(_coptic.year, _coptic.month, day).toGregorian()
        : DateTime.utc(_selected.year, _selected.month, day);
    return !dt.isBefore(_first) && !dt.isAfter(_last);
  }

  Widget _modeTab(String label, Key key, bool selected, VoidCallback onTap) {
    final pal = widget.pal;
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: selected ? pal.primary : Colors.transparent, borderRadius: BorderRadius.circular(999)),
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: selected ? pal.onPrimary : pal.ink)),
          ),
        ),
      ),
    );
  }

  Widget _yearRow(int year, int minY, int maxY, ValueChanged<int> onYear) {
    final pal = widget.pal;
    final suffix = _copticMode ? (widget.isAr ? ' ش' : ' AM') : '';
    return Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      IconButton(
        key: const Key('datePickerPrevYear'),
        tooltip: widget.isAr ? 'السنة السابقة' : 'Previous year',
        icon: Icon(Icons.chevron_left_rounded, color: year > minY ? pal.ink : pal.muted),
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        onPressed: year > minY ? () => onYear(year - 1) : null,
      ),
      Text('${_num(year)}$suffix', key: const Key('datePickerYearLabel'),
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: pal.ink)),
      IconButton(
        key: const Key('datePickerNextYear'),
        tooltip: widget.isAr ? 'السنة التالية' : 'Next year',
        icon: Icon(Icons.chevron_right_rounded, color: year < maxY ? pal.ink : pal.muted),
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        onPressed: year < maxY ? () => onYear(year + 1) : null,
      ),
    ]);
  }

  Widget _monthDropdown(int month, int count, List<String> names, ValueChanged<int> onMonth) {
    final pal = widget.pal;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(color: pal.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: pal.controlBorder)),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          key: const Key('datePickerMonthDropdown'),
          value: month,
          isExpanded: true,
          dropdownColor: pal.surface,
          iconEnabledColor: pal.ink,
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: pal.ink),
          items: [for (var m = 1; m <= count; m++) DropdownMenuItem(value: m, child: Text(names[m], overflow: TextOverflow.ellipsis))],
          onChanged: (v) { if (v != null) onMonth(v); },
        ),
      ),
    );
  }

  Widget _dayCell(int d, int activeDay, ValueChanged<int> onDay) {
    final pal = widget.pal;
    final selected = d == activeDay;
    final enabled = _selectable(d);
    return Material(
      color: selected ? pal.primary : pal.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: selected ? pal.primary : pal.hairline)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('${_copticMode ? 'copticDay_' : 'gregorianDay_'}$d'),
        onTap: enabled ? () => onDay(d) : null,
        child: SizedBox(width: 48, height: 48, child: Center(
          child: Text(_num(d), style: TextStyle(
            fontSize: 13.5, fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? pal.onPrimary : (enabled ? pal.ink : pal.muted.withValues(alpha: 0.45)),
          )),
        )),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pal = widget.pal;
    final isAr = widget.isAr;
    final year = _copticMode ? _coptic.year : _selected.year;
    final month = _copticMode ? _coptic.month : _selected.month;
    final day = _copticMode ? _coptic.day : _selected.day;
    final minY = _copticMode ? CopticDate.fromGregorian(_first).year : _first.year;
    final maxY = _copticMode ? CopticDate.fromGregorian(_last).year : _last.year;
    final names = _copticMode ? (isAr ? copticMonthsAr : copticMonthsEn) : (isAr ? monthNamesAr : fullMonthNamesEn);
    final days = _copticMode ? CopticDate.daysInMonth(year, month) : _gregorianDays(year, month);

    return Dialog(
      key: const Key('readingsDatePickerDialog'),
      backgroundColor: pal.background,
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kPanelRadius), side: BorderSide(color: pal.hairline)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 372),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Material(
              color: pal.surface,
              shape: StadiumBorder(side: BorderSide(color: pal.controlBorder)),
              clipBehavior: Clip.antiAlias,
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
            Container(
              key: const Key('datePickerPreview'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: pal.surface, borderRadius: BorderRadius.circular(10), border: Border.all(color: pal.hairline)),
              child: Text('${_coptic.format(arabic: isAr)}  •  ${formatDate(_selected, arabic: isAr)}',
                  textAlign: TextAlign.center, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: pal.ink)),
            ),
            const SizedBox(height: 12),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              TextButton(
                key: const Key('datePickerCancelButton'),
                style: TextButton.styleFrom(foregroundColor: pal.ink, minimumSize: const Size(48, 48)),
                onPressed: () => Navigator.of(context).pop(),
                child: Text(isAr ? 'إلغاء' : 'Cancel'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('datePickerConfirmButton'),
                style: FilledButton.styleFrom(backgroundColor: pal.primary, foregroundColor: pal.onPrimary, minimumSize: const Size(48, 48)),
                onPressed: () => Navigator.of(context).pop(_selected),
                child: Text(isAr ? 'اختيار' : 'Select'),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}
