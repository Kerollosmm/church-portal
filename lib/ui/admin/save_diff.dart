import '../../domain/admin_serialization.dart';
import '../../domain/daily_verse.dart';
import '../../domain/features.dart';
import '../../domain/image_style.dart';
import '../../domain/time_format.dart';
import 'admin_schema.dart';
import 'admin_strings.dart';
import 'admin_validators.dart';

/// Maximum number of changed-field rows rendered in the save-confirmation dialog.
const int maxSaveDiffRows = 12;

/// Maximum length of a single-line scalar value displayed as `old → new`.
const int maxShortDiffLen = 36;

/// One human-readable field diff entry shown before saving high-impact docs.
class SaveDiffRow {
  final String label;
  final String? oldValue;
  final String? newValue;
  final bool changedOnly;

  const SaveDiffRow({
    required this.label,
    this.oldValue,
    this.newValue,
    this.changedOnly = false,
  });
}

/// Capped list of changed-field rows plus how many additional rows were omitted.
class SaveDiffSummary {
  final List<SaveDiffRow> rows;
  final int overflowCount;

  const SaveDiffSummary({
    required this.rows,
    this.overflowCount = 0,
  });

  bool get isEmpty => rows.isEmpty && overflowCount == 0;
  bool get isNotEmpty => !isEmpty;
}

String _lookup(bool isAr, String key, String Function(String key)? tr) {
  if (tr != null) return tr(key);
  final pair = adminStrings[key];
  if (pair != null) return pair[isAr ? 0 : 1];
  return key;
}

(String, String) _boolKeysFor(String fieldKey) => switch (fieldKey) {
      'visible' => ('switch_visible', 'switch_hidden'),
      'sample' => ('switch_sample', 'switch_confirmed'),
      'active' => ('switch_active', 'switch_stopped'),
      'replacesDay' => ('switch_replaces_on', 'switch_replaces_off'),
      'showInNav' => ('switch_nav_on', 'switch_nav_off'),
      'featured' => ('switch_featured_on', 'switch_featured_off'),
      _ => ('switch_enabled', 'switch_disabled'),
    };

String? _formatShortScalar(Object? v) {
  if (v == null) return '—';
  if (v is DateTime) return fmtDateTime(v);
  if (v is num) return '$v';
  if (v is String) {
    final s = v.trim();
    if (s.isEmpty) return '—';
    if (s.contains('\n') || s.contains('\r') || s.length > maxShortDiffLen) return null;
    return s;
  }
  return null;
}

String? _formatWeekday(Object? v, {required bool isAr}) {
  if (v == null) return '—';
  final int? day = switch (v) {
    final int n => n,
    final num n => n.toInt(),
    final String s => int.tryParse(s.trim()),
    _ => null,
  };
  final name = weekdayName(day, arabic: isAr);
  if (name.isNotEmpty) return name;
  if (v is String && v.trim().isEmpty) return '—';
  return _formatShortScalar(v);
}

String? _formatTime(Object? v, {required bool isAr}) {
  if (v == null) return '—';
  final raw = v.toString().trim();
  if (raw.isEmpty) return '—';
  final formatted = isAr ? formatTimeArabic(raw) : formatTimeLatin(raw);
  if (formatted.contains('\n') || formatted.contains('\r') || formatted.length > maxShortDiffLen) {
    return null;
  }
  return formatted;
}

String? _formatChoice(
  FieldDef f,
  Object? v, {
  required bool isAr,
  String Function(String key)? tr,
  Map<String, List<(String, String)>> dynamicChoices = const {},
}) {
  final raw = (v ?? '').toString().trim();
  if (raw.isEmpty) return '—';
  String? resolved;
  if (f.dynamicOptions.isNotEmpty) {
    final opts = dynamicChoices[f.dynamicOptions];
    if (opts != null) {
      for (final (value, label) in opts) {
        if (value == raw && label.trim().isNotEmpty) {
          resolved = label.trim();
          break;
        }
      }
    }
  }
  if (resolved == null) {
    final scopedKey = 'opt_${f.key}_$raw';
    final scoped = _lookup(isAr, scopedKey, tr);
    if (scoped != scopedKey) {
      resolved = scoped;
    } else {
      final plainKey = 'opt_$raw';
      final plain = _lookup(isAr, plainKey, tr);
      resolved = plain != plainKey ? plain : raw;
    }
  }
  if (resolved.contains('\n') || resolved.contains('\r') || resolved.length > maxShortDiffLen) {
    return null;
  }
  return resolved;
}

SaveDiffRow _rowFromFormatted(String label, String? oldStr, String? newStr) =>
    (oldStr == null || newStr == null)
        ? SaveDiffRow(label: label, changedOnly: true)
        : SaveDiffRow(label: label, oldValue: oldStr, newValue: newStr);

SaveDiffRow _buildFieldDiffRow(
  FieldDef f,
  Object? oldVal,
  Object? newVal, {
  required bool isAr,
  String Function(String key)? tr,
  Map<String, List<(String, String)>> dynamicChoices = const {},
}) {
  final rawLabel = (isAr ? f.labelAr : f.labelEn).trim();
  final label = rawLabel.isEmpty ? f.key : rawLabel;

  if (f.type == FieldType.boolean) {
    final (onKey, offKey) = _boolKeysFor(f.key);
    final oldStr = oldVal is bool ? _lookup(isAr, oldVal ? onKey : offKey, tr) : '—';
    final newStr = newVal is bool ? _lookup(isAr, newVal ? onKey : offKey, tr) : '—';
    return SaveDiffRow(label: label, oldValue: oldStr, newValue: newStr);
  }
  if (f.type == FieldType.weekday) {
    return _rowFromFormatted(label, _formatWeekday(oldVal, isAr: isAr), _formatWeekday(newVal, isAr: isAr));
  }
  if (f.type == FieldType.time) {
    return _rowFromFormatted(label, _formatTime(oldVal, isAr: isAr), _formatTime(newVal, isAr: isAr));
  }
  if (f.type == FieldType.choice) {
    return _rowFromFormatted(
      label,
      _formatChoice(f, oldVal, isAr: isAr, tr: tr, dynamicChoices: dynamicChoices),
      _formatChoice(f, newVal, isAr: isAr, tr: tr, dynamicChoices: dynamicChoices),
    );
  }
  if (f.type == FieldType.multiline ||
      f.type == FieldType.objectList ||
      f.type == FieldType.image ||
      f.type == FieldType.imageList ||
      f.type == FieldType.weekdays ||
      f.type == FieldType.choices ||
      f.type == FieldType.dateList) {
    return SaveDiffRow(label: label, changedOnly: true);
  }
  return _rowFromFormatted(label, _formatShortScalar(oldVal), _formatShortScalar(newVal));
}

SaveDiffSummary _capRows(
  List<SaveDiffRow> fields,
  int maxRows, {
  List<SaveDiffRow> extraRows = const [],
}) {
  final total = fields.length + extraRows.length;
  if (total <= maxRows) {
    return SaveDiffSummary(rows: extraRows.isEmpty ? fields : [...fields, ...extraRows]);
  }
  if (maxRows <= 0) {
    return SaveDiffSummary(rows: const [], overflowCount: total);
  }
  final keptExtras = extraRows.length <= maxRows ? extraRows : extraRows.sublist(0, maxRows);
  final fieldSlots = maxRows - keptExtras.length;
  final keptFields = fieldSlots > 0 ? fields.sublist(0, fieldSlots) : const <SaveDiffRow>[];
  return SaveDiffSummary(
    rows: [...keptFields, ...keptExtras],
    overflowCount: total - maxRows,
  );
}

const _featureFallbackStringKeys = <String, String>{
  'sections': 'sectionsTitle',
  'aboutMilestones': 'aboutMilestonesSwitch',
  'englishEnabled': 'englishEnabledSwitch',
  'homeOrder': 'homeLayout',
  'homeHidden': 'homeLayout',
  'heroTitleAr': 'heroTitleAr',
  'heroTitleEn': 'heroTitleEn',
  'heroSubtitleAr': 'heroSubtitleAr',
  'heroSubtitleEn': 'heroSubtitleEn',
  'heroImageUrl': 'heroImageUrl',
  'heroMotion': 'heroMotion',
  'heroShowAddress': 'heroShowAddress',
  'heroSeasonTint': 'heroSeasonTint',
  'dailyVerse': 'dailyVerseTitle',
  'pageHeaders': 'pageHeadersTitle',
  'bannerEnabled': 'showBanner',
  'bannerAr': 'bannerAr',
  'bannerEn': 'bannerEn',
  'bannerLink': 'bannerLink',
  'footer': 'footerTitle',
  'imageStyles': 'imageDisplay',
  'theme': 'themeColor',
  'occasions': 'themeOccasionsDiff',
  'themeColors': 'themeOccasionsDiff',
};

String _resolveFallbackKeyLabel(
  String key, {
  required Map<String, FieldDef> fieldsByKey,
  required bool isAr,
  String Function(String key)? tr,
}) {
  final field = fieldsByKey[key];
  if (field != null) {
    final label = (isAr ? field.labelAr : field.labelEn).trim();
    if (label.isNotEmpty) return label;
  }
  final featureStrKey = _featureFallbackStringKeys[key];
  if (featureStrKey != null) return _lookup(isAr, featureStrKey, tr);
  if (adminStrings.containsKey(key)) return _lookup(isAr, key, tr);
  return _lookup(isAr, 'confirmSaveOtherField', tr);
}

/// Builds localized fallback diff rows from [affectedKeys] when structured
/// diffing produces no rows, resolving each key through [fields], known
/// `settings/features` string keys, or `confirmSaveOtherField` so raw internal
/// camelCase keys are never shown to admins.
SaveDiffSummary buildFallbackRevertDiffRows(
  Iterable<String> affectedKeys, {
  List<FieldDef> fields = const [],
  required bool isAr,
  String Function(String key)? tr,
  int maxRows = maxSaveDiffRows,
}) {
  final fieldsByKey = {for (final f in fields) f.key: f};
  final all = [
    for (final key in affectedKeys)
      SaveDiffRow(
        label: _resolveFallbackKeyLabel(key, fieldsByKey: fieldsByKey, isAr: isAr, tr: tr),
        changedOnly: true,
      ),
  ];
  return _capRows(all, maxRows);
}

/// Builds human-readable changed-field rows for a [DocEditor] form from
/// [fields], comparing [initial] against [current].
SaveDiffSummary buildSaveDiffRows(
  List<FieldDef> fields,
  Map<String, dynamic> initial,
  Map<String, dynamic> current, {
  required bool isAr,
  String Function(String key)? tr,
  Map<String, List<(String, String)>> dynamicChoices = const {},
  int maxRows = maxSaveDiffRows,
  List<SaveDiffRow> extraRows = const [],
}) {
  final all = <SaveDiffRow>[];
  for (final f in fields) {
    if (f.hidden) continue;
    final oldVal = initial[f.key];
    final newVal = current[f.key];
    if (sameValue(oldVal, newVal)) continue;
    all.add(_buildFieldDiffRow(f, oldVal, newVal, isAr: isAr, tr: tr, dynamicChoices: dynamicChoices));
  }
  return _capRows(all, maxRows, extraRows: extraRows);
}

class _FeatureDiffWriter {
  final bool isAr;
  final String Function(String key)? tr;
  final rows = <SaveDiffRow>[];

  _FeatureDiffWriter({required this.isAr, this.tr});

  String t(String key) => _lookup(isAr, key, tr);
  String pick(String ar, String en) => isAr ? ar : en;
  String onOff(bool v, [String onKey = 'switch_enabled', String offKey = 'switch_disabled']) =>
      t(v ? onKey : offKey);

  void addShort(String label, String oldRaw, String newRaw) {
    final o = _formatShortScalar(oldRaw);
    final n = _formatShortScalar(newRaw);
    if (o == null || n == null) {
      rows.add(SaveDiffRow(label: label, changedOnly: true));
    } else {
      rows.add(SaveDiffRow(label: label, oldValue: o, newValue: n));
    }
  }

  void addToggle(
    String labelKey,
    bool oldVal,
    bool newVal, {
    String onKey = 'switch_enabled',
    String offKey = 'switch_disabled',
  }) {
    if (oldVal == newVal) return;
    rows.add(SaveDiffRow(
      label: t(labelKey),
      oldValue: onOff(oldVal, onKey, offKey),
      newValue: onOff(newVal, onKey, offKey),
    ));
  }
}

void _appendSectionDiffs(_FeatureDiffWriter w, FeatureSettings before, FeatureSettings after) {
  for (final s in Sections.all) {
    final b = before.enabled(s);
    final a = after.enabled(s);
    if (b != a) {
      final labels = Sections.labels[s];
      w.rows.add(SaveDiffRow(
        label: labels != null ? w.pick(labels[0], labels[1]) : s,
        oldValue: w.onOff(b),
        newValue: w.onOff(a),
      ));
    }
  }
  w.addToggle('aboutMilestonesSwitch', before.aboutMilestones, after.aboutMilestones);
  w.addToggle('englishEnabledSwitch', before.englishEnabled, after.englishEnabled);
}

void _appendHomeLayoutDiffs(_FeatureDiffWriter w, FeatureSettings before, FeatureSettings after) {
  if (!sameValue(before.homeOrder, after.homeOrder)) {
    w.rows.add(SaveDiffRow(label: w.t('homeLayout'), changedOnly: true));
  }
  for (final b in HomeBlocks.defaultOrder) {
    final wasShown = !before.homeHidden.contains(b);
    final nowShown = !after.homeHidden.contains(b);
    if (wasShown != nowShown) {
      final labels = HomeBlocks.labels[b];
      final blockLabel = labels != null ? w.pick(labels[0], labels[1]) : b;
      w.rows.add(SaveDiffRow(
        label: '${w.t('homeLayout')} — $blockLabel',
        oldValue: w.onOff(wasShown, 'switch_visible', 'switch_hidden'),
        newValue: w.onOff(nowShown, 'switch_visible', 'switch_hidden'),
      ));
    }
  }
}

void _appendHeroDiffs(
  _FeatureDiffWriter w,
  FeatureSettings before,
  FeatureSettings after, {
  String? beforeHeroImageUrl,
  String? afterHeroImageUrl,
}) {
  if (before.heroTitleAr != after.heroTitleAr) w.addShort(w.t('heroTitleAr'), before.heroTitleAr, after.heroTitleAr);
  if (before.heroTitleEn != after.heroTitleEn) w.addShort(w.t('heroTitleEn'), before.heroTitleEn, after.heroTitleEn);
  if (before.heroSubtitleAr != after.heroSubtitleAr) {
    w.addShort(w.t('heroSubtitleAr'), before.heroSubtitleAr, after.heroSubtitleAr);
  }
  if (before.heroSubtitleEn != after.heroSubtitleEn) {
    w.addShort(w.t('heroSubtitleEn'), before.heroSubtitleEn, after.heroSubtitleEn);
  }
  if (beforeHeroImageUrl != null && afterHeroImageUrl != null && beforeHeroImageUrl != afterHeroImageUrl) {
    w.addShort(w.t('heroImageUrl'), beforeHeroImageUrl, afterHeroImageUrl);
  }
  w.addToggle('heroMotion', before.heroMotion, after.heroMotion);
  w.addToggle(
    'heroShowAddress',
    before.heroShowAddress,
    after.heroShowAddress,
    onKey: 'switch_visible',
    offKey: 'switch_hidden',
  );
}

void _appendVerseAndPagesDiffs(_FeatureDiffWriter w, FeatureSettings before, FeatureSettings after) {
  if (before.dailyVerse.mode != after.dailyVerse.mode) {
    w.rows.add(SaveDiffRow(
      label: w.t('dailyVerseTitle'),
      oldValue: w.t(before.dailyVerse.mode == DailyVerseConfig.daily ? 'dailyVerseModeDaily' : 'dailyVerseModeFixed'),
      newValue: w.t(after.dailyVerse.mode == DailyVerseConfig.daily ? 'dailyVerseModeDaily' : 'dailyVerseModeFixed'),
    ));
  } else if (before.dailyVerse != after.dailyVerse) {
    w.rows.add(SaveDiffRow(label: w.t('dailyVerseTitle'), changedOnly: true));
  }

  for (final p in CustomizablePages.all) {
    if (before.pageHeader(p) != after.pageHeader(p)) {
      final labels = CustomizablePages.labels[p];
      final pageLabel = labels != null ? w.pick(labels[0], labels[1]) : p;
      w.rows.add(SaveDiffRow(label: '${w.t('pageHeadersTitle')} — $pageLabel', changedOnly: true));
    }
  }
}

void _appendBannerAndFooterDiffs(_FeatureDiffWriter w, FeatureSettings before, FeatureSettings after) {
  w.addToggle(
    'showBanner',
    before.bannerEnabled,
    after.bannerEnabled,
    onKey: 'switch_visible',
    offKey: 'switch_hidden',
  );
  if (before.bannerAr != after.bannerAr) w.addShort(w.t('bannerAr'), before.bannerAr, after.bannerAr);
  if (before.bannerEn != after.bannerEn) w.addShort(w.t('bannerEn'), before.bannerEn, after.bannerEn);
  if (before.bannerLink != after.bannerLink) w.addShort(w.t('bannerLink'), before.bannerLink, after.bannerLink);

  w.addToggle(
    'footerShowPhones',
    before.footer.showPhones,
    after.footer.showPhones,
    onKey: 'switch_visible',
    offKey: 'switch_hidden',
  );
  w.addToggle(
    'footerShowSocials',
    before.footer.showSocials,
    after.footer.showSocials,
    onKey: 'switch_visible',
    offKey: 'switch_hidden',
  );
  w.addToggle(
    'footerShowQuickLinks',
    before.footer.showQuickLinks,
    after.footer.showQuickLinks,
    onKey: 'switch_visible',
    offKey: 'switch_hidden',
  );
  if (before.footer.noteAr != after.footer.noteAr) w.addShort(w.t('footerNoteAr'), before.footer.noteAr, after.footer.noteAr);
  if (before.footer.noteEn != after.footer.noteEn) w.addShort(w.t('footerNoteEn'), before.footer.noteEn, after.footer.noteEn);
}

void _appendAppearanceDiffs(_FeatureDiffWriter w, FeatureSettings before, FeatureSettings after) {
  for (final c in ImageStyles.collections) {
    final b = before.imageStyleFor(c, '');
    final a = after.imageStyleFor(c, '');
    if (b != a) {
      final colLabels = ImageStyles.collectionLabels[c];
      final oldLabels = ImageStyles.labels[b];
      final newLabels = ImageStyles.labels[a];
      w.rows.add(SaveDiffRow(
        label: '${w.t('imageDisplay')} — ${colLabels != null ? w.pick(colLabels[0], colLabels[1]) : c}',
        oldValue: oldLabels != null ? w.pick(oldLabels[0], oldLabels[1]) : b,
        newValue: newLabels != null ? w.pick(newLabels[0], newLabels[1]) : a,
      ));
    }
  }
  if (before.theme != after.theme) {
    final oldLabels = ThemePresets.labels[before.theme];
    final newLabels = ThemePresets.labels[after.theme];
    w.rows.add(SaveDiffRow(
      label: w.t('themeColor'),
      oldValue: oldLabels != null ? w.pick(oldLabels[0], oldLabels[1]) : before.theme,
      newValue: newLabels != null ? w.pick(newLabels[0], newLabels[1]) : after.theme,
    ));
  }
  if (!sameValue(before.occasions.toMap(), after.occasions.toMap()) ||
      !sameValue(before.occasions.colorsToMap(), after.occasions.colorsToMap())) {
    w.rows.add(SaveDiffRow(label: w.t('themeOccasionsDiff'), changedOnly: true));
  }
  w.addToggle('heroSeasonTint', before.heroSeasonTint, after.heroSeasonTint);
}

/// Builds human-readable changed-field rows for [FeaturesEditor] comparing
/// [before] and [after].
SaveDiffSummary buildFeaturesSaveDiffRows(
  FeatureSettings before,
  FeatureSettings after, {
  required bool isAr,
  String Function(String key)? tr,
  int maxRows = maxSaveDiffRows,
  String? beforeHeroImageUrl,
  String? afterHeroImageUrl,
}) {
  final w = _FeatureDiffWriter(isAr: isAr, tr: tr);
  _appendSectionDiffs(w, before, after);
  _appendHomeLayoutDiffs(w, before, after);
  _appendHeroDiffs(
    w,
    before,
    after,
    beforeHeroImageUrl: beforeHeroImageUrl,
    afterHeroImageUrl: afterHeroImageUrl,
  );
  _appendVerseAndPagesDiffs(w, before, after);
  _appendBannerAndFooterDiffs(w, before, after);
  _appendAppearanceDiffs(w, before, after);
  return _capRows(w.rows, maxRows);
}
