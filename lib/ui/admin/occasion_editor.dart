import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../domain/admin_serialization.dart';
import '../../domain/features.dart';
import '../../domain/occasion_theme.dart';
import '../../domain/reminders.dart' show isoDate;
import '../../domain/season_preset.dart' show PresetOption, SeasonPresetPhase;
import '../../state/providers.dart' show liturgicalDayProvider, nowProvider;
import 'admin_strings.dart';
import 'admin_validation_feedback.dart';
import 'responsive_layout.dart';
import 'state_switch.dart';

/// Admin → Settings → "Site theme & occasions" (ADR-025): the selected
/// preset (the manual override), automatic switching by Cairo date with an
/// admin schedule and the Coptic Easter dates, and per-preset colour edits
/// that are auto-corrected for contrast. Edits go to [onChanged]; the
/// features screen saves them.
class OccasionThemeEditor extends StatefulWidget {
  final FeatureSettings value;

  /// Applies an edit to the editor's *current* settings (several taps can land
  /// before a rebuild).
  final void Function(FeatureSettings Function(FeatureSettings) edit) onChanged;

  /// Today on the Cairo calendar (tests pin it).
  final DateTime? today;

  /// Keys of the church seasons active now (ADR-043), for "in force today".
  final List<String> activeSeasonKeys;

  /// Optional clock override for deterministic effective-state evaluation in tests.
  final DateTime Function()? now;

  /// Notifies the host editor when hex input validity changes.
  final VoidCallback? onValidationChanged;

  const OccasionThemeEditor({
    super.key,
    required this.value,
    required this.onChanged,
    this.today,
    this.activeSeasonKeys = const [],
    this.now,
    this.onValidationChanged,
  });

  @override
  State<OccasionThemeEditor> createState() => OccasionThemeEditorState();
}

class OccasionThemeEditorState extends State<OccasionThemeEditor> {
  late String _editing;
  late String _lastEditablePreset;
  final Map<String, TextEditingController> _hex = {for (final k in ThemePalette.keys) k: TextEditingController()};
  final Map<String, GlobalKey> _hexKeys = {for (final k in ThemePalette.keys) k: GlobalKey()};
  final Map<String, FocusNode> _hexFocus = {for (final k in ThemePalette.keys) k: FocusNode()};
  final ExpansibleController _colorsCtl = ExpansibleController();

  bool get hasInvalidHex => ThemePalette.keys.any((k) => parseHexColor(_hex[k]!.text) == null);

  void expandColorsPanel() {
    if (!_colorsCtl.isExpanded) _colorsCtl.expand();
  }

  List<AdminFormErrorItem> collectErrors(BuildContext context) => [
        for (final k in ThemePalette.keys)
          if (parseHexColor(_hex[k]!.text) == null)
            AdminFormErrorItem(
              id: 'occasions-hex-$k',
              label:
                  '${context.tr('themeColors')} — ${context.pick(ThemePalette.keyLabels[k]![0], ThemePalette.keyLabels[k]![1])}',
              targetKey: _hexKeys[k]!,
              focusNode: _hexFocus[k],
              onReveal: expandColorsPanel,
            ),
      ];

  FeatureSettings get f => widget.value;
  OccasionConfig get o => f.occasions;

  Widget _withTime(BuildContext context, Widget Function(DateTime today, DateTime nowInstant) builder) {
    final pinnedNow = widget.now?.call();
    final pinnedToday = widget.today;
    if (pinnedToday != null) {
      final day = DateTime.utc(pinnedToday.year, pinnedToday.month, pinnedToday.day);
      final instant = pinnedNow ??
          (pinnedToday.hour == 0 && pinnedToday.minute == 0 && pinnedToday.second == 0
              ? DateTime.utc(pinnedToday.year, pinnedToday.month, pinnedToday.day, 12)
              : pinnedToday);
      return builder(day, instant);
    }
    if (pinnedNow != null) {
      return builder(f.today.liturgicalDay(pinnedNow).date, pinnedNow);
    }
    if (context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() != null) {
      return Consumer(builder: (context, ref, _) {
        final day = ref.watch(liturgicalDayProvider.select((d) => d.date));
        final p = f.seasonPreset;
        if (p != null) {
          ref.watch(nowProvider.select((n) => p.phaseAt(n.value ?? DateTime.now())));
        }
        final instant = ref.read(nowProvider).value ?? DateTime.now();
        return builder(day, instant);
      });
    }
    final instant = DateTime.now();
    return builder(f.today.liturgicalDay(instant).date, instant);
  }

  bool _isFromRunningStagedPreset(DateTime nowInstant, ThemeResolution resolved) {
    final preset = f.seasonPreset;
    if (preset == null || !preset.isStaged) return false;
    if (preset.phaseAt(nowInstant) != SeasonPresetPhase.running) return false;
    if (!preset.has(PresetOption.theme)) return false;
    if (f.occasions.themeForSeason(preset.seasonKey) == null) return false;
    return resolved.source == ThemeSource.manual || resolved.source == ThemeSource.fallback;
  }

  @override
  void initState() {
    super.initState();
    _editing = ThemePresets.isFirestoreKey(widget.value.theme) ? widget.value.theme : ThemePresets.goldenHour;
    _lastEditablePreset = _editing;
    _loadHex();
  }

  @override
  void dispose() {
    _colorsCtl.dispose();
    for (final c in _hex.values) {
      c.dispose();
    }
    for (final f in _hexFocus.values) {
      f.dispose();
    }
    super.dispose();
  }

  /// The colour fields show the preset with the stored edits (as typed).
  void _loadHex() {
    final base = ThemePresets.palettes[_editing]!;
    final raw = ThemePresets.isFirestoreKey(_editing)
        ? ThemePalette.withOverrides(base, o.custom[_editing] ?? const {})
        : base;
    for (final k in ThemePalette.keys) {
      _hex[k]!.text = colorToHex(raw[k]);
    }
  }

  void _selectEditingPreset(String preset) {
    setState(() {
      if (ThemePresets.isFirestoreKey(preset)) _lastEditablePreset = preset;
      _editing = preset;
      _loadHex();
    });
    widget.onValidationChanged?.call();
  }

  void _setO(OccasionConfig Function(OccasionConfig) fn) =>
      widget.onChanged((cur) => cur.copyWith(occasions: fn(cur.occasions)));

  String _label(String key) => context.pick(ThemePresets.labels[key]![0], ThemePresets.labels[key]![1]);

  Widget _swatch(String key, {double size = 18}) {
    final p = ThemePresets.isFirestoreKey(key) ? o.paletteFor(key) : ThemePresets.palettes[key]!;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: SweepGradient(colors: [Color(p.background), Color(p.primary), Color(p.primary), Color(p.background)]),
        border: Border.all(color: context.pal.hairline),
      ),
    );
  }

  Future<String?> _pickDate(String current, {required DateTime today, String? notBefore}) async {
    final first = parseDate(notBefore) ?? DateTime.utc(today.year - 1);
    final init = parseDate(current) ?? today;
    final d = await showDatePicker(
      context: context,
      firstDate: first,
      lastDate: DateTime.utc(today.year + 5, 12, 31),
      initialDate: init.isBefore(first) ? first : init,
    );
    return d == null ? null : isoDate(DateTime.utc(d.year, d.month, d.day));
  }

  void _setRange(int i, ThemeRange r) => _setO((o) {
        if (i >= o.schedule.length) return o;
        return o.copyWith(schedule: [...o.schedule]..[i] = r);
      });

  void _setHex(String key, String text) {
    if (!ThemePresets.isFirestoreKey(_editing)) return;
    final c = parseHexColor(text);
    if (c == null) {
      setState(() {});
      widget.onValidationChanged?.call();
      return;
    }
    final preset = _editing;
    final base = ThemePresets.palettes[preset]!;
    _setO((o) {
      final edits = {...?o.custom[preset]};
      if (c == base[key]) {
        edits.remove(key);
      } else {
        edits[key] = colorToHex(c);
      }
      final custom = {...o.custom};
      if (edits.isEmpty) {
        custom.remove(preset);
      } else {
        custom[preset] = edits;
      }
      return o.copyWith(custom: custom);
    });
    widget.onValidationChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    return _withTime(context, (today, nowInstant) => _buildContent(context, today, nowInstant));
  }

  Widget _buildContent(BuildContext context, DateTime today, DateTime nowInstant) {
    final now = f.effectiveAt(nowInstant).themeOn(today, activeSeasonKeys: widget.activeSeasonKeys);
    final sourceLabel = _isFromRunningStagedPreset(nowInstant, now)
        ? context.tr('themeSrc_stagedPreset')
        : context.tr('themeSrc_${now.source.name}');
    final easter = o.easterRanges(today.year);
    final arrow = context.isAr ? '←' : '→';
    String span(ThemeRange r) => '${ltrIsolate(r.start)} $arrow ${ltrIsolate(r.end)}';
    final isReadOnlyPreview = !ThemePresets.isFirestoreKey(_editing);
    final rawEdit = isReadOnlyPreview
        ? ThemePresets.palettes[_editing]!
        : ThemePalette.withOverrides(ThemePresets.palettes[_editing]!, o.custom[_editing] ?? const {});
    final fixed = rawEdit.normalized();
    final adjusted = [for (final k in ThemePalette.keys) if (fixed[k] != rawEdit[k]) k];

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(context.tr('themeSelected'), style: const TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Wrap(spacing: 8, runSpacing: 8, children: [
        // The legacy `purple` key only while a document still holds it (ADR-043).
        for (final k in [...ThemePresets.pickable, if (f.theme == ThemePresets.legacyPurple) ThemePresets.legacyPurple])
          ChoiceChip(
            key: ValueKey('theme-$k'),
            avatar: _swatch(k),
            label: Text(_label(k)),
            selected: f.theme == k,
            showCheckmark: false,
            selectedColor: context.pal.bar,
            labelStyle: TextStyle(color: f.theme == k ? context.pal.onBar : context.pal.primary, fontWeight: FontWeight.w700),
            onSelected: (_) => widget.onChanged((cur) => cur.copyWith(theme: k)),
          ),
      ]),
      const SizedBox(height: 10),
      Container(
        key: const Key('themeInForce'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(color: context.pal.surfaceAlt, borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          _swatch(now.theme, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '${context.tr('themeInForce', {'t': _label(now.theme)})} — $sourceLabel',
              style: TextStyle(fontWeight: FontWeight.w700, color: context.pal.ink),
            ),
          ),
        ]),
      ),
      AdminStateSwitch(
        key: const ValueKey('occasions-followSeason'),
        contentPadding: const EdgeInsetsDirectional.only(start: 4),
        title: Text(context.tr('themeFollowSeason')),
        subtitle: Text(context.tr('themeFollowSeasonHint')),
        value: o.followSeason,
        onLabel: context.tr('switch_enabled'),
        offLabel: context.tr('switch_disabled'),
        onChanged: (v) => _setO((o) => o.copyWith(followSeason: v)),
      ),
      if (o.followSeason)
        ExpansionTile(
          key: const ValueKey('occasions-seasonMap'),
          tilePadding: const EdgeInsetsDirectional.only(start: 4, end: 8),
          title: Text(context.tr('themeSeasonMap'), style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(context.tr('themeSeasonMapHint'), style: TextStyle(fontSize: 12.5, color: context.pal.muted)),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (final k in SeasonThemes.seasonKeys) _seasonRow(k)],
        ),
      AdminStateSwitch(
        key: const ValueKey('occasions-auto'),
        contentPadding: const EdgeInsetsDirectional.only(start: 4),
        title: Text(context.tr('themeAuto')),
        subtitle: Text(context.tr('themeAutoHint')),
        value: o.auto,
        onLabel: context.tr('switch_enabled'),
        offLabel: context.tr('switch_disabled'),
        onChanged: (v) => _setO((o) => o.copyWith(auto: v)),
      ),
      if (o.auto) ...[
        AdminStateSwitch(
          key: const ValueKey('occasions-easter'),
          contentPadding: const EdgeInsetsDirectional.only(start: 4),
          title: Text(context.tr('themeEaster')),
          subtitle: Text(context.tr('themeEasterDates', {'h': span(easter[0]), 'r': span(easter[1])})),
          value: o.easter,
          onLabel: context.tr('switch_enabled'),
          offLabel: context.tr('switch_disabled'),
          onChanged: (v) => _setO((o) => o.copyWith(easter: v)),
        ),
        if (o.easter)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: DropdownButtonFormField<int>(
              key: const ValueKey('occasions-resurrectionDays'),
              initialValue: o.resurrectionDays,
              decoration: InputDecoration(labelText: context.tr('themeResDays')),
              items: [
                for (final d in {1, 3, 7, 14, 40, 50, o.resurrectionDays}.toList()..sort())
                  DropdownMenuItem(value: d, child: Text('$d')),
              ],
              onChanged: (d) => d == null ? null : _setO((o) => o.copyWith(resurrectionDays: d)),
            ),
          ),
        Text(context.tr('themeSchedule'), style: const TextStyle(fontWeight: FontWeight.w700)),
        for (var i = 0; i < o.schedule.length; i++) _rangeRow(i, o.schedule[i], today),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const ValueKey('occasions-addRange'),
            onPressed: o.schedule.length >= OccasionConfig.maxRanges
                ? null
                : () => _setO((o) => o.copyWith(schedule: [
                      ...o.schedule,
                      ThemeRange(
                        theme: ThemePresets.isFirestoreKey(f.theme) ? f.theme : ThemePresets.goldenHour,
                        start: isoDate(today),
                        end: isoDate(today.add(const Duration(days: 6))),
                      ),
                    ])),
            icon: const Icon(Icons.add),
            label: Text(context.tr('themeAddRange')),
          ),
        ),
      ],
      const Divider(height: 24),
      ExpansionTile(
        key: const ValueKey('occasions-colors'),
        controller: _colorsCtl,
        maintainState: true,
        tilePadding: const EdgeInsetsDirectional.only(start: 4, end: 8),
        title: Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(context.tr('themeColors'), style: const TextStyle(fontWeight: FontWeight.w700)),
            if (hasInvalidHex) const AdminPanelErrorBadge(key: ValueKey('occasions-colors-error-badge')),
          ],
        ),
        subtitle: Text(context.tr('themeColorsHint'), style: TextStyle(fontSize: 12.5, color: context.pal.muted)),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _kiahkPreviewChip(context),
          const SizedBox(height: 10),
          KeyedSubtree(
            key: ValueKey('occasions-editing-sync-$_editing'),
            child: DropdownButtonFormField<String>(
              key: const ValueKey('occasions-editing'),
              initialValue: _editing,
              isExpanded: true,
              decoration: InputDecoration(labelText: context.tr('themeEditing')),
              items: [
                for (final k in ThemePresets.firestoreKeys)
                  DropdownMenuItem(value: k, child: Text(_label(k), overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(
                  value: ThemePresets.kiahk,
                  child: Text(
                    '${_label(ThemePresets.kiahk)} (${context.tr('themePreviewOnlyTag')})',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              onChanged: (k) {
                if (k == null) return;
                _selectEditingPreset(k);
              },
            ),
          ),
          const SizedBox(height: 10),
          if (isReadOnlyPreview) _kiahkPreviewBanner(context),
          for (final k in ThemePalette.keys) _hexRow(k, rawEdit, fixed, readOnly: isReadOnlyPreview),
          Container(
            key: const Key('themeContrastStatus'),
            margin: const EdgeInsets.only(top: 4),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: adjusted.isEmpty ? context.pal.success.withValues(alpha: 0.1) : context.pal.notice,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              adjusted.isEmpty
                  ? context.tr('themeReadable')
                  : context.tr('themeAdjusted', {
                      'k': adjusted
                          .map((k) => '${context.pick(ThemePalette.keyLabels[k]![0], ThemePalette.keyLabels[k]![1])} '
                              '${ltrIsolate(colorToHex(rawEdit[k]))}$arrow${ltrIsolate(colorToHex(fixed[k]))}')
                          .join('، '),
                    }),
              style: TextStyle(color: context.pal.ink, fontSize: 13),
            ),
          ),
          const SizedBox(height: 10),
          _Preview(palette: fixed, themeKey: _editing),
          if (!isReadOnlyPreview && (o.custom[_editing] ?? const {}).isNotEmpty)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                key: const ValueKey('occasions-resetColors'),
                onPressed: () {
                  _setO((o) => o.copyWith(custom: {...o.custom}..remove(_editing)));
                  setState(() {
                    final base = ThemePresets.palettes[_editing]!;
                    for (final k in ThemePalette.keys) {
                      _hex[k]!.text = colorToHex(base[k]);
                    }
                  });
                  widget.onValidationChanged?.call();
                },
                icon: const Icon(Icons.restart_alt_rounded),
                label: Text(context.tr('themeResetColors')),
              ),
            ),
        ],
      ),
    ]);
  }

  /// One season key → its theme (or none). Only differences from
  /// [SeasonThemes.defaults] are stored.
  Widget _seasonRow(String key) {
    final current = o.themeForSeason(key) ?? SeasonThemes.none;
    final defaultTheme = SeasonThemes.defaults[key];
    final showDefaultOption =
        defaultTheme != null && defaultTheme != SeasonThemes.none && !ThemePresets.pickable.contains(defaultTheme);
    return Padding(
      key: ValueKey('occasions-season-$key'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: AdminResponsiveRow(
        horizontalSpacing: 8,
        verticalSpacing: 4,
        children: [
          Text(context.tr('opt_$key')),
          DropdownButton<String>(
            key: ValueKey('occasions-season-$key-theme'),
            value: current,
            isExpanded: true,
            itemHeight: null,
            items: [
              DropdownMenuItem(value: SeasonThemes.none, child: Text(context.tr('themeSeasonNone'))),
              if (showDefaultOption) DropdownMenuItem(value: defaultTheme, child: Text(_label(defaultTheme))),
              for (final t in ThemePresets.pickable) DropdownMenuItem(value: t, child: Text(_label(t))),
              if (current == ThemePresets.legacyPurple)
                DropdownMenuItem(value: ThemePresets.legacyPurple, child: Text(_label(ThemePresets.legacyPurple))),
            ],
            onChanged: (t) {
              if (t == null) return;
              _setO((o) {
                final m = {...o.seasonThemes};
                if (t == SeasonThemes.defaults[key]) {
                  m.remove(key);
                } else {
                  m[key] = t;
                }
                return o.copyWith(seasonThemes: m);
              });
            },
          ),
        ],
      ),
    );
  }

  Widget _rangeRow(int i, ThemeRange r, DateTime today) => Padding(
        key: ValueKey('occasions-range-$i'),
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          DropdownButton<String>(
            key: ValueKey('occasions-range-$i-theme'),
            value: r.theme,
            items: [for (final k in ThemePresets.firestoreKeys) DropdownMenuItem(value: k, child: Text(_label(k)))],
            onChanged: (k) => k == null ? null : _setRange(i, ThemeRange(theme: k, start: r.start, end: r.end)),
          ),
          OutlinedButton(
            key: ValueKey('occasions-range-$i-start'),
            onPressed: () async {
              final d = await _pickDate(r.start, today: today);
              if (d == null) return;
              // The end never falls before the start.
              final end = parseDate(r.end)!.isBefore(parseDate(d)!) ? d : r.end;
              _setRange(i, ThemeRange(theme: r.theme, start: d, end: end));
            },
            child: Text('${context.tr('themeFrom')} ${ltrIsolate(r.start)}'),
          ),
          OutlinedButton(
            key: ValueKey('occasions-range-$i-end'),
            onPressed: () async {
              final d = await _pickDate(r.end, today: today, notBefore: r.start);
              if (d != null) _setRange(i, ThemeRange(theme: r.theme, start: r.start, end: d));
            },
            child: Text('${context.tr('themeTo')} ${ltrIsolate(r.end)}'),
          ),
          IconButton(
            key: ValueKey('occasions-range-$i-remove'),
            tooltip: context.tr('themeRemoveRange'),
            icon: const Icon(Icons.delete_outline),
            onPressed: () => _setO((o) => o.copyWith(schedule: [...o.schedule]..removeAt(i))),
          ),
        ]),
      );

  Widget _kiahkPreviewChip(BuildContext context) {
    final selected = _editing == ThemePresets.kiahk;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: ChoiceChip(
        key: const ValueKey('occasions-preview-kiahk'),
        avatar: _swatch(ThemePresets.kiahk),
        label: Text(context.tr('themePreviewKiahk')),
        selected: selected,
        showCheckmark: false,
        selectedColor: context.pal.bar,
        labelStyle: TextStyle(color: selected ? context.pal.onBar : context.pal.primary, fontWeight: FontWeight.w700),
        onSelected: (_) => _selectEditingPreset(selected ? _lastEditablePreset : ThemePresets.kiahk),
      ),
    );
  }

  Widget _kiahkPreviewBanner(BuildContext context) => Container(
        key: const Key('themeKiahkPreviewNote'),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: context.pal.notice,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: context.pal.noticeEdge),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.info_outline_rounded, size: 18, color: context.pal.noticeInk),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.tr('themeKiahkPreviewNote'),
              style: TextStyle(color: context.pal.noticeInk, fontSize: 13),
            ),
          ),
        ]),
      );

  Widget _hexRow(String k, ThemePalette raw, ThemePalette fixed, {bool readOnly = false}) => KeyedSubtree(
        key: _hexKeys[k],
        child: Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: Color(raw[k]),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: context.pal.hairline),
              ),
            ),
            if (fixed[k] != raw[k]) ...[
              const Icon(Icons.arrow_forward, size: 14),
              Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(color: Color(fixed[k]), borderRadius: BorderRadius.circular(6)),
              ),
            ],
            const SizedBox(width: 10),
            Expanded(
              child: TextFormField(
                key: ValueKey('occasions-hex-$k'),
                controller: _hex[k],
                focusNode: _hexFocus[k],
                enabled: !readOnly,
                readOnly: readOnly,
                textDirection: TextDirection.ltr,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                validator: (v) => parseHexColor(v) == null ? context.tr('themeBadHex') : null,
                decoration: InputDecoration(
                  labelText: context.pick(ThemePalette.keyLabels[k]![0], ThemePalette.keyLabels[k]![1]),
                  isDense: true,
                ),
                onChanged: (v) => _setHex(k, v),
              ),
            ),
          ]),
        ),
      );
}

/// A small live sample of a palette: the scene, a panel with body and
/// secondary text, the accent word, a title and the title band with its
/// scene accents (ADR-043: the same band colours and edge as the site).
class _Preview extends StatelessWidget {
  final ThemePalette palette;
  final String themeKey;
  const _Preview({required this.palette, required this.themeKey});

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final a = SceneAccents.of(themeKey, p);
    return Container(
      key: const Key('themePreview'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Color(p.background), borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(context.tr('accentServices'), textAlign: TextAlign.center, style: AppFonts.script(size: 20, color: Color(p.script))),
        Text(context.tr('themePreview'),
            textAlign: TextAlign.center, style: AppFonts.heading(size: 24, color: Color(p.primary))),
        const SizedBox(height: 8),
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Color(p.surface),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Color(a.ornament).withValues(alpha: 0.38)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(
              key: const Key('themePreviewBand'),
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [Color(a.bar), Color(a.barDeep)]),
                border: a.barEdge == null ? null : Border(bottom: BorderSide(color: Color(a.barEdge!), width: 2)),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(children: [
                Icon(Icons.access_time_filled_rounded, size: 18, color: Color(a.onBarAccent)),
                const SizedBox(width: 6),
                Text(context.tr('nextMass'), style: TextStyle(color: Color(a.onBar), fontWeight: FontWeight.w700)),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(context.tr('massSchedule'), style: TextStyle(color: Color(p.ink), fontWeight: FontWeight.w700)),
                Text(context.tr('denomination'), style: TextStyle(color: Color(p.goldText), fontSize: 12)),
                Text(context.tr('fullSchedule'), style: TextStyle(color: Color(p.muted), fontSize: 12)),
              ]),
            ),
          ]),
        ),
      ]),
    );
  }
}
