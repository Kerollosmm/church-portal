// Pure-Dart client-side public site search & shared Arabic text normalization.
// Zero Flutter or Firebase imports so matching/normalization are unit-tested
// directly and shared with the admin list search without duplicating logic.

import 'package:timezone/timezone.dart' as tz show TZDateTime;

import 'bidi.dart';
import 'cairo_time.dart';
import 'custom_content.dart';
import 'features.dart';
import 'item_detail.dart';
import 'models.dart';
import 'rules.dart';
import 'schedule.dart'
    show
        ScheduleIndex,
        activeSeasonsAt,
        announcedSeasonsAt,
        buildLiturgyOccurrence,
        isMeetingsPausedAt,
        isSeasonActiveAt,
        isSeasonActiveOnDay,
        isWithinValidityDates,
        occurrencesForDay,
        regularSupersededFromOccurrences,
        scheduleTabForWeekday,
        scheduleTabQuerySlug,
        seasonHasVisibleWindowPrayer,
        seasonalSchedule;
import 'season_mode_banner.dart' show formatSeasonDateRange;
import 'season_preset.dart' show PresetOption, SeasonPreset;
import 'time_format.dart';

bool _isSearchWhitespace(int c) {
  if (c <= 0x20) return c == 0x20 || (c >= 0x09 && c <= 0x0D);
  if (c < 0xA0) return false;
  return c == 0x00A0 ||
      c == 0x1680 ||
      (c >= 0x2000 && c <= 0x200A) ||
      c == 0x2028 ||
      c == 0x2029 ||
      c == 0x202F ||
      c == 0x205F ||
      c == 0x3000 ||
      c == 0xFEFF;
}

bool _isDiacriticOrTatweel(int c) =>
    c == 0x0640 ||
    (c >= 0x064B && c <= 0x065F) ||
    c == 0x0670 ||
    c == 0x200E ||
    c == 0x200F ||
    (c >= 0x2066 && c <= 0x2069);

int _unifyArabicLetter(int c) => switch (c) {
      0x0622 || 0x0623 || 0x0625 || 0x0671 => 0x0627, // آ أ إ ٱ -> ا
      0x0624 => 0x0648, // ؤ -> و
      0x0626 => 0x064A, // ئ -> ي
      0x0629 => 0x0647, // ة -> ه
      0x0649 => 0x064A, // ى -> ي
      _ => c,
    };

int _normalizeSearchChar(int c) {
  if (c >= 0x0041 && c <= 0x005A) return c + 32; // ASCII A-Z -> a-z
  if (c >= 0x0660 && c <= 0x0669) return 0x0030 + (c - 0x0660); // Arabic-Indic digits -> ASCII
  if (c >= 0x06F0 && c <= 0x06F9) return 0x0030 + (c - 0x06F0); // Persian digits -> ASCII
  return _unifyArabicLetter(c);
}

bool _mayNeedUnicodeLower(int c) => c > 0x007F && (c < 0x0600 || c > 0x06FF);

/// Normalizes Arabic and Latin text for client-side search (shared by the
/// public site search and the admin list filter) in a single pass:
/// - converts Arabic-Indic / Persian digits to ASCII digits
/// - strips Arabic diacritics (tashkeel) and tatweel
/// - unifies Arabic Alef variants (`أ إ آ ٱ` -> `ا`), hamza carriers
///   (`ؤ` -> `و`, `ئ` -> `ي`), Teh Marbuta (`ة` -> `ه`), and Alef Maksura
///   (`ى` -> `ي`)
/// - lower-cases Latin characters and collapses whitespace.
String normalizeSearchText(String input) {
  if (input.isEmpty) return '';
  final buf = StringBuffer();
  final len = input.length;
  var pendingSpace = false;
  var hasWritten = false;
  var needsUnicodeLower = false;

  for (var i = 0; i < len; i++) {
    final c = input.codeUnitAt(i);
    if (_isSearchWhitespace(c)) {
      pendingSpace = pendingSpace || hasWritten;
      continue;
    }
    if (_isDiacriticOrTatweel(c)) continue;

    final out = _normalizeSearchChar(c);
    needsUnicodeLower = needsUnicodeLower || _mayNeedUnicodeLower(out);

    if (pendingSpace) {
      buf.writeCharCode(0x20);
      pendingSpace = false;
    }
    buf.writeCharCode(out);
    hasWritten = true;
  }

  final res = buf.toString();
  return needsUnicodeLower ? res.toLowerCase() : res;
}

/// Tokenizes [query] after [normalizeSearchText].
List<String> searchTokens(String query) {
  final q = normalizeSearchText(query);
  if (q.isEmpty) return const [];
  return q.split(' ').where((t) => t.isNotEmpty).toList();
}

/// True when every normalized [tokens] entry appears in [normalizedHaystack].
bool matchesSearchTokens(String normalizedHaystack, List<String> tokens) =>
    tokens.isNotEmpty && tokens.every(normalizedHaystack.contains);

/// Content categories shown in grouped search results.
enum SearchResultKind {
  liturgy,
  meeting,
  activity,
  facility,
  priest,
  saint,
  milestone,
  alert,
  churchInfo,
  customSection,
  customPage,
}

/// One matching public item with its destination in-app route.
class SearchResult {
  final SearchResultKind kind;
  final String id;
  final String titleAr;
  final String titleEn;
  final String subtitleAr;
  final String subtitleEn;
  final String route;
  final bool titleMatched;
  final String matchSnippetAr;
  final String matchSnippetEn;

  const SearchResult({
    required this.kind,
    required this.id,
    required this.titleAr,
    required this.titleEn,
    this.subtitleAr = '',
    this.subtitleEn = '',
    required this.route,
    this.titleMatched = false,
    this.matchSnippetAr = '',
    this.matchSnippetEn = '',
  });
}

/// Grouped search hits for one [SearchResultKind].
class SearchResultGroup {
  final SearchResultKind kind;
  final List<SearchResult> items;
  const SearchResultGroup({required this.kind, required this.items});
}

/// Underlying public collections watched by client-side site search.
enum SearchSource {
  liturgies,
  seasons,
  meetings,
  activities,
  facilities,
  priests,
  saints,
  milestones,
  alerts,
  settings,
  categories,
  entries,
  pages,
}

/// Readiness phase of one collection stream.
enum SearchSourcePhase { loading, ready, error }

/// Readiness phases for all 13 public collections searched in memory.
class SearchSourceStates {
  final SearchSourcePhase liturgies;
  final SearchSourcePhase seasons;
  final SearchSourcePhase meetings;
  final SearchSourcePhase activities;
  final SearchSourcePhase facilities;
  final SearchSourcePhase priests;
  final SearchSourcePhase saints;
  final SearchSourcePhase milestones;
  final SearchSourcePhase alerts;
  final SearchSourcePhase settings;
  final SearchSourcePhase categories;
  final SearchSourcePhase entries;
  final SearchSourcePhase pages;

  const SearchSourceStates({
    this.liturgies = SearchSourcePhase.ready,
    this.seasons = SearchSourcePhase.ready,
    this.meetings = SearchSourcePhase.ready,
    this.activities = SearchSourcePhase.ready,
    this.facilities = SearchSourcePhase.ready,
    this.priests = SearchSourcePhase.ready,
    this.saints = SearchSourcePhase.ready,
    this.milestones = SearchSourcePhase.ready,
    this.alerts = SearchSourcePhase.ready,
    this.settings = SearchSourcePhase.ready,
    this.categories = SearchSourcePhase.ready,
    this.entries = SearchSourcePhase.ready,
    this.pages = SearchSourcePhase.ready,
  });

  SearchSourcePhase phaseOf(SearchSource source) => switch (source) {
        SearchSource.liturgies => liturgies,
        SearchSource.seasons => seasons,
        SearchSource.meetings => meetings,
        SearchSource.activities => activities,
        SearchSource.facilities => facilities,
        SearchSource.priests => priests,
        SearchSource.saints => saints,
        SearchSource.milestones => milestones,
        SearchSource.alerts => alerts,
        SearchSource.settings => settings,
        SearchSource.categories => categories,
        SearchSource.entries => entries,
        SearchSource.pages => pages,
      };

  /// Sources whose governing section is currently enabled in [features].
  List<SearchSource> enabledSources(FeatureSettings features) => [
        if (features.enabled(Sections.schedule)) ...const [SearchSource.liturgies, SearchSource.seasons],
        if (features.enabled(Sections.meetings)) SearchSource.meetings,
        if (features.enabled(Sections.activities)) SearchSource.activities,
        if (features.enabled(Sections.services)) SearchSource.facilities,
        if (features.enabled(Sections.priests) || features.enabled(Sections.departedPriests)) SearchSource.priests,
        if (features.enabled(Sections.saints)) SearchSource.saints,
        if (features.enabled(Sections.milestones)) SearchSource.milestones,
        if (features.enabled(Sections.alerts)) SearchSource.alerts,
        if (features.enabled(Sections.contactInfo) || features.enabled(Sections.history)) SearchSource.settings,
        if (features.enabled(Sections.customSections)) ...const [SearchSource.categories, SearchSource.entries],
        if (features.enabled(Sections.customPages)) SearchSource.pages,
      ];

  /// Enabled sources currently in [SearchSourcePhase.error].
  List<SearchSource> failedEnabledSources(FeatureSettings features) => [
        for (final source in enabledSources(features))
          if (phaseOf(source) == SearchSourcePhase.error) source,
      ];
}

/// Top-level presentation state of `/search`.
enum SearchViewKind { idle, loading, results, error, empty }

/// Resolved view state for `/search`, including progressive footer flags.
class SearchViewState {
  final SearchViewKind kind;
  final bool hasLoadingSources;
  final bool hasFailedSources;

  const SearchViewState({
    required this.kind,
    this.hasLoadingSources = false,
    this.hasFailedSources = false,
  });

  @override
  bool operator ==(Object other) =>
      other is SearchViewState &&
      other.kind == kind &&
      other.hasLoadingSources == hasLoadingSources &&
      other.hasFailedSources == hasFailedSources;

  @override
  int get hashCode => Object.hash(kind, hasLoadingSources, hasFailedSources);

  @override
  String toString() =>
      'SearchViewState(kind: $kind, hasLoadingSources: $hasLoadingSources, hasFailedSources: $hasFailedSources)';
}

/// Resolves the progressive search UI state from query presence, current hits,
/// enabled feature sections, and per-collection stream readiness.
SearchViewState resolveSearchViewState({
  required bool hasQuery,
  required List<SearchResultGroup> groups,
  required FeatureSettings features,
  required SearchSourceStates sources,
}) {
  if (!hasQuery) return const SearchViewState(kind: SearchViewKind.idle);

  var anyLoading = false;
  var anyError = false;
  for (final source in sources.enabledSources(features)) {
    switch (sources.phaseOf(source)) {
      case SearchSourcePhase.loading:
        anyLoading = true;
      case SearchSourcePhase.error:
        anyError = true;
      case SearchSourcePhase.ready:
        break;
    }
  }

  if (groups.isNotEmpty) {
    return SearchViewState(
      kind: SearchViewKind.results,
      hasLoadingSources: anyLoading,
      hasFailedSources: anyError,
    );
  }
  if (anyLoading) {
    return SearchViewState(
      kind: SearchViewKind.loading,
      hasLoadingSources: true,
      hasFailedSources: anyError,
    );
  }
  if (anyError) {
    return const SearchViewState(
      kind: SearchViewKind.error,
      hasFailedSources: true,
    );
  }
  return const SearchViewState(kind: SearchViewKind.empty);
}

/// Already-loaded client collections searched in memory with zero extra reads.
class SiteSearchInput {
  final FeatureSettings features;
  final DateTime? now;
  final List<Liturgy> liturgies;
  final List<Season> seasons;
  final List<Meeting> meetings;
  final List<Activity> activities;
  final List<Facility> facilities;
  final List<Priest> priests;
  final List<Saint> saints;
  final List<Milestone> milestones;
  final List<Alert> alerts;
  final ChurchSettings? settings;
  final List<CustomCategory> categories;
  final List<CategoryEntry> entries;
  final List<CustomPage> pages;

  const SiteSearchInput({
    this.features = FeatureSettings.defaults,
    this.now,
    this.liturgies = const [],
    this.seasons = const [],
    this.meetings = const [],
    this.activities = const [],
    this.facilities = const [],
    this.priests = const [],
    this.saints = const [],
    this.milestones = const [],
    this.alerts = const [],
    this.settings,
    this.categories = const [],
    this.entries = const [],
    this.pages = const [],
  });
}

class _DeepField {
  final String labelAr;
  final String labelEn;
  final String textAr;
  final String textEn;

  const _DeepField({
    required this.labelAr,
    required this.labelEn,
    this.textAr = '',
    this.textEn = '',
  });
}

class _IndexedDeepField {
  final _DeepField field;
  final String normText;

  const _IndexedDeepField({required this.field, required this.normText});
}

String _extraFieldsText(ItemDetails d) => [
      for (final f in d.extraFields) ...[f.titleAr, f.titleEn, f.valueAr, f.valueEn],
    ].join(' ');

String _programText(ProgramInfo p) =>
    '${p.speakerAr} ${p.speakerEn} ${p.topicAr} ${p.topicEn} ${p.choirAr} ${p.choirEn} ${p.attachmentLabelAr} ${p.attachmentLabelEn}';

Iterable<String> _detailsSearchParts(ItemDetails d, {required bool enabled}) =>
    enabled ? [d.detailsAr, d.detailsEn, _extraFieldsText(d)] : const [];

List<_DeepField> _detailsDeepFields(ItemDetails d, {required bool enabled}) => enabled
    ? [
        if (d.detailsAr.trim().isNotEmpty || d.detailsEn.trim().isNotEmpty)
          _DeepField(labelAr: 'التفاصيل', labelEn: 'details', textAr: d.detailsAr, textEn: d.detailsEn),
        for (final f in d.extraFields)
          _DeepField(
            labelAr: f.titleAr.trim().isNotEmpty ? f.titleAr.trim() : 'التفاصيل',
            labelEn: f.titleEn.trim().isNotEmpty ? f.titleEn.trim() : 'details',
            textAr: f.valueAr,
            textEn: f.valueEn,
          ),
      ]
    : const [];

List<_DeepField> _programDeepFields(ProgramInfo p) => [
      if (p.speakerAr.trim().isNotEmpty || p.speakerEn.trim().isNotEmpty)
        _DeepField(labelAr: 'المتحدث', labelEn: 'speaker', textAr: p.speakerAr, textEn: p.speakerEn),
      if (p.topicAr.trim().isNotEmpty || p.topicEn.trim().isNotEmpty)
        _DeepField(labelAr: 'الموضوع', labelEn: 'topic', textAr: p.topicAr, textEn: p.topicEn),
      if (p.choirAr.trim().isNotEmpty || p.choirEn.trim().isNotEmpty)
        _DeepField(labelAr: 'الكورال', labelEn: 'choir', textAr: p.choirAr, textEn: p.choirEn),
    ];

String _joinParts(Iterable<String> parts) => parts.where((s) => s.trim().isNotEmpty).join(' • ');

final _collapseWhitespace = RegExp(r'\s+');

String _highlightRoute(String path, String id) => '$path?highlight=${Uri.encodeQueryComponent(id)}';

const _liturgyTypeLabels = <String, String>{
  'mass': 'قداس قداس إلهي قداسات divine liturgy mass',
  'vespers': 'عشية صلاة عشية vespers',
  'praise': 'تسبحة تسبحة نصف الليل midnight praise',
  'other': 'صلاة أخرى other',
};

const _meetingStageLabels = <String, String>{
  'angels': 'ملائكة الملائكة حضانة وروضة angels kindergarten',
  'primary': 'ابتدائي primary',
  'preparatory': 'إعدادي preparatory',
  'secondary': 'ثانوي secondary',
  'youth': 'شباب الشباب youth',
  'university': 'جامعة جامعيون الجامعيون university',
  'graduates': 'خريجين الخريجون graduates',
  'family': 'أسرة أسر الأسرة family',
  'men': 'رجال الرجال men',
  'women': 'سيدات السيدات women',
  'elderly': 'كبار السن elderly',
  'general': 'عام general',
};

const _activityCategoryLabels = <String, String>{
  'service': 'خدمة service',
  'choir': 'كورال choir',
  'hymns': 'ألحان hymns',
  'youth': 'شباب youth',
  'servants': 'إعداد خدام servants',
  'media': 'إعلام media',
  'drama': 'مسرح drama',
  'scouts': 'كشافة scouts',
  'deacons': 'شمامسة deacons',
  'bible': 'الكتاب المقدس bible study',
  'summer': 'الصيف صيفي summer',
  'sports': 'رياضة sports',
  'exhibitions': 'معارض exhibitions',
  'other': 'أخرى other',
};

const _facilityTypeLabels = <String, String>{
  'service': 'خدمة خدمات service',
  'nursery': 'حضانة nursery',
  'employment': 'توظيف employment',
  'halls': 'قاعات قاعة halls',
  'other': 'أخرى other',
};

String _liturgyRoute(Liturgy l) {
  final highlight = Uri.encodeQueryComponent(l.id);
  final String path;
  if (l.seasonKey != null && l.seasonKey!.isNotEmpty) {
    path = '/mass-schedule?season=1';
  } else if (l.date != null) {
    path = '/mass-schedule?season=0';
  } else {
    final tab = scheduleTabForWeekday(l.weekday);
    path = tab == null ? '/mass-schedule?season=0' : '/mass-schedule?day=${scheduleTabQuerySlug(tab)}';
  }
  final sep = path.contains('?') ? '&' : '?';
  return '$path${sep}highlight=$highlight';
}

int _compareLiturgyChronologically(Liturgy a, Liturgy b) {
  final aDated = a.date != null;
  final bDated = b.date != null;
  if (aDated != bDated) return aDated ? 1 : -1;
  final dayCmp = aDated
      ? CairoTime.calendarDate(a.date!).compareTo(CairoTime.calendarDate(b.date!))
      : (a.weekday ?? 8).compareTo(b.weekday ?? 8);
  if (dayCmp != 0) return dayCmp;
  final timeCmp = (a.startMinutes ?? 0).compareTo(b.startMinutes ?? 0);
  return timeCmp != 0 ? timeCmp : a.order.compareTo(b.order);
}

void _appendNormalizedChar(StringBuffer buf, List<int> starts, int out, int origIdx) {
  if (!_mayNeedUnicodeLower(out)) {
    buf.writeCharCode(out);
    starts.add(origIdx);
    return;
  }
  final lowered = String.fromCharCode(out).toLowerCase();
  buf.write(lowered);
  for (var k = 0; k < lowered.length; k++) {
    starts.add(origIdx);
  }
}

({String norm, List<int> origStarts}) _normalizeWithIndexMap(String clean) {
  final buf = StringBuffer();
  final starts = <int>[];
  var pendingSpace = false;
  var spaceStart = 0;
  var hasWritten = false;
  for (var i = 0; i < clean.length; i++) {
    final c = clean.codeUnitAt(i);
    if (_isSearchWhitespace(c)) {
      if (!pendingSpace && hasWritten) {
        pendingSpace = true;
        spaceStart = i;
      }
      continue;
    }
    if (_isDiacriticOrTatweel(c)) continue;
    if (pendingSpace) {
      buf.writeCharCode(0x20);
      starts.add(spaceStart);
      pendingSpace = false;
    }
    _appendNormalizedChar(buf, starts, _normalizeSearchChar(c), i);
    hasWritten = true;
  }
  return (norm: buf.toString(), origStarts: starts);
}

int _normalizedMatchStart(String clean, List<String> tokens) {
  final mapped = _normalizeWithIndexMap(clean);
  for (final t in tokens) {
    final normIdx = mapped.norm.indexOf(t);
    if (normIdx >= 0 && normIdx < mapped.origStarts.length) {
      return mapped.origStarts[normIdx];
    }
  }
  return -1;
}

String _excerptFor(String raw, List<String> tokens) {
  final clean = raw.replaceAll(_collapseWhitespace, ' ').trim();
  if (clean.isEmpty || clean.length <= 56) return clean;
  final idx = _normalizedMatchStart(clean, tokens);
  var start = idx > 16 ? idx - 12 : 0;
  while (start > 0 && _isDiacriticOrTatweel(clean.codeUnitAt(start))) {
    start--;
  }
  final end = (start + 56).clamp(0, clean.length);
  final prefix = start > 0 ? '…' : '';
  final suffix = end < clean.length ? '…' : '';
  return '$prefix${clean.substring(start, end).trim()}$suffix';
}

(String, String) _buildMatchSnippet(List<_IndexedDeepField> fields, List<String> tokens) {
  _DeepField? best;
  for (final entry in fields) {
    if (entry.normText.isEmpty) continue;
    if (matchesSearchTokens(entry.normText, tokens)) {
      best = entry.field;
      break;
    }
    if (best == null && tokens.any(entry.normText.contains)) best = entry.field;
  }
  if (best == null) return const ('', '');
  final rawAr = best.textAr.trim().isNotEmpty ? best.textAr : best.textEn;
  final rawEn = best.textEn.trim().isNotEmpty ? best.textEn : best.textAr;
  final exAr = _excerptFor(rawAr, tokens);
  final exEn = _excerptFor(rawEn, tokens);
  final ar = exAr.isEmpty ? 'تطابق في ${best.labelAr}' : 'تطابق في ${best.labelAr}: $exAr';
  final en = exEn.isEmpty ? 'Matched in ${best.labelEn}' : 'Matched in ${best.labelEn}: $exEn';
  return (ar, en);
}

class _IndexedSearchEntry {
  final String normTitle;
  final String normVisible;
  final String normBody;
  final List<_IndexedDeepField> deepFields;
  final SearchResult result;

  const _IndexedSearchEntry({
    required this.normTitle,
    required this.normVisible,
    required this.normBody,
    this.deepFields = const [],
    required this.result,
  });

  SearchResult withMatch({required bool titleMatched, required (String, String) snippet}) =>
      titleMatched == result.titleMatched &&
              snippet.$1 == result.matchSnippetAr &&
              snippet.$2 == result.matchSnippetEn
          ? result
          : SearchResult(
              kind: result.kind,
              id: result.id,
              titleAr: result.titleAr,
              titleEn: result.titleEn,
              subtitleAr: result.subtitleAr,
              subtitleEn: result.subtitleEn,
              route: result.route,
              titleMatched: titleMatched,
              matchSnippetAr: snippet.$1,
              matchSnippetEn: snippet.$2,
            );
}

class _IndexedSearchGroup {
  final SearchResultKind kind;
  final List<_IndexedSearchEntry> entries;

  const _IndexedSearchGroup({required this.kind, required this.entries});
}

_IndexedSearchEntry _indexEntry(
  SearchResult result, [
  Iterable<String> extraSearchParts = const [],
  List<_DeepField> deepFields = const [],
]) =>
    _IndexedSearchEntry(
      result: result,
      normTitle: normalizeSearchText('${result.titleAr} ${result.titleEn}'),
      normVisible: normalizeSearchText('${result.titleAr} ${result.titleEn} ${result.subtitleAr} ${result.subtitleEn}'),
      normBody: normalizeSearchText([
        result.titleAr,
        result.titleEn,
        result.subtitleAr,
        result.subtitleEn,
        ...extraSearchParts,
        for (final f in deepFields) ...[f.textAr, f.textEn],
      ].join(' ')),
      deepFields: [
        for (final f in deepFields)
          _IndexedDeepField(field: f, normText: normalizeSearchText('${f.textAr} ${f.textEn}')),
      ],
    );

List<Season> _announcedSeasons(List<Season> seasons, DateTime? nowInstant) {
  if (nowInstant != null) return announcedSeasonsAt(seasons, nowInstant);
  return [for (final s in seasons) if (s.active && s.announceUpcoming) s];
}

bool _isBeforeToday(DateTime? date, DateTime? todayStart) {
  if (todayStart == null || date == null) return false;
  final cal = CairoTime.calendarDate(date);
  return CairoTime.at(cal.year, cal.month, cal.day).isBefore(todayStart);
}

FeatureSettings _effectiveFeatures(SiteSearchInput input) =>
    input.now == null ? input.features : input.features.effectiveAt(input.now!);

bool _isReplaceRegularPresetActive(SeasonPreset? preset, DateTime instant) {
  if (preset == null || !preset.has(PresetOption.replaceRegular)) return false;
  return preset.isStaged ? preset.seasonRunningAt(instant) : !preset.expiredAt(instant);
}

Season _seasonWithReplacesRegular(Season s) => Season(
      id: s.id,
      key: s.key,
      nameAr: s.nameAr,
      nameEn: s.nameEn,
      startsAt: s.startsAt,
      endsAt: s.endsAt,
      active: s.active,
      replacesRegular: true,
      replaceDates: s.replaceDates,
      replaceWeekdays: s.replaceWeekdays,
      image: s.image,
      imageStyle: s.imageStyle,
      program: s.program,
      announceUpcoming: s.announceUpcoming,
      announceFrom: s.announceFrom,
      updatedAt: s.updatedAt,
    );

List<Season> _effectiveSearchSeasons(List<Season> seasons, FeatureSettings effectiveFeatures, DateTime? now) {
  if (now == null) return seasons;
  final preset = effectiveFeatures.seasonPreset;
  if (!_isReplaceRegularPresetActive(preset, now)) return seasons;
  var changed = false;
  final adjusted = <Season>[
    for (final s in seasons)
      if (!s.replacesRegular &&
          (preset!.seasonId.isNotEmpty ? s.id == preset.seasonId : isSeasonActiveAt(s, now))) ...[
        (() {
          changed = true;
          return _seasonWithReplacesRegular(s);
        })(),
      ] else
        s,
  ];
  return changed ? adjusted : seasons;
}

bool _isRegularLiturgiesPausedAt(
  DateTime instant,
  FeatureSettings effectiveFeatures,
  List<Season> seasons,
) {
  if (activeSeasonsAt(seasons, instant).any((s) => s.replacesRegular)) return true;
  final preset = effectiveFeatures.seasonPreset;
  if (preset == null || !preset.has(PresetOption.replaceRegular)) return false;
  return preset.isStaged ? preset.seasonRunningAt(instant) : !preset.expiredAt(instant);
}

Map<int, List<Season>> _supersededRegularSeasonsByWeekdayAt(
  List<Season> activeSeasons,
  ScheduleIndex scheduleIndex,
) {
  final byWeekday = <int, List<Season>>{};
  for (final s in activeSeasons) {
    if (s.replacesRegular || s.replaceWeekdays.isEmpty) continue;
    final bounded = s.startsAt != null && s.endsAt != null;
    if (bounded) {
      if (seasonHasVisibleWindowPrayer(s, scheduleIndex)) {
        for (final w in s.replaceWeekdays) {
          (byWeekday[w] ??= <Season>[]).add(s);
        }
      }
      continue;
    }
    final seasonLiturgies = scheduleIndex.seasonalByKey[s.key]?.all ?? const <Liturgy>[];
    for (final w in s.replaceWeekdays) {
      if (seasonLiturgies.any((l) =>
          l.visible &&
          l.date == null &&
          l.weekday == w &&
          (!l.sample || !scheduleIndex.seasonHasRealServicesFor(s)))) {
        (byWeekday[w] ??= <Season>[]).add(s);
      }
    }
  }
  return byWeekday;
}

class _RegularSupersessionLookup {
  final DateTime now;
  final tz.TZDateTime todayStart;
  final List<Liturgy> visibleAll;
  final List<Season> activeNow;
  final List<Season> effectiveSeasons;
  final ScheduleIndex scheduleIndex;
  final Map<int, List<Season>> suppressedByWeekday;
  final Set<int> overnightTargetWeekdays;
  final Map<int, Set<String>> _supersededIdsByOffset = {};

  _RegularSupersessionLookup({
    required this.now,
    required this.todayStart,
    required this.visibleAll,
    required this.activeNow,
    required this.effectiveSeasons,
    required this.scheduleIndex,
  })  : suppressedByWeekday = _supersededRegularSeasonsByWeekdayAt(activeNow, scheduleIndex),
        overnightTargetWeekdays = _overnightTargetWeekdays(activeNow, scheduleIndex);

  static Set<int> _overnightTargetWeekdays(List<Season> activeNow, ScheduleIndex index) {
    final targets = <int>{};
    for (final s in activeNow) {
      final list = index.seasonalByKey[s.key]?.all;
      if (list == null) continue;
      for (final l in list) {
        final start = l.startMinutes;
        if (!l.visible || start == null) continue;
        final end = l.endMinutes;
        final crossesMidnight = end == null ? start + 120 > 24 * 60 : end <= start;
        if (!crossesMidnight) continue;
        final baseWeekday = l.date != null ? CairoTime.calendarDate(l.date!).weekday : l.weekday;
        if (baseWeekday != null && baseWeekday >= 1 && baseWeekday <= 7) {
          targets.add((baseWeekday % 7) + 1);
        }
      }
    }
    return targets;
  }

  bool isSuperseded(Liturgy l) {
    final w = l.weekday;
    if (w == null) return false;
    final replacing = suppressedByWeekday[w];
    final hasReplacing = replacing != null && replacing.isNotEmpty;
    final hasOvernight = overnightTargetWeekdays.contains(w);
    if (!hasReplacing && !hasOvernight) return false;
    final offset = (w - todayStart.weekday + 7) % 7;
    final occDay = CairoTime.at(todayStart.year, todayStart.month, todayStart.day + offset);
    final occ = buildLiturgyOccurrence(l, occDay, offset);
    if (occ == null) {
      return hasReplacing && replacing.any((s) => isSeasonActiveOnDay(s, occDay));
    }
    if (hasReplacing && replacing.any((s) => isSeasonActiveAt(s, occ.start))) {
      return true;
    }
    return _supersededIdsOn(occDay, offset).contains(l.id);
  }

  Set<String> _supersededIdsWithSeasons(
    tz.TZDateTime occDay,
    int offset,
    List<Season> seasons, {
    required bool includeUnannounced,
  }) {
    final occs = occurrencesForDay(
      liturgies: visibleAll,
      seasons: seasons,
      day: occDay,
      dayOffset: offset,
      now: now,
      includeUnannounced: includeUnannounced,
      index: scheduleIndex,
    );
    return {
      for (final sup in regularSupersededFromOccurrences(scheduleIndex, occDay, occs)) sup.id,
    };
  }

  Set<String> _supersededIdsOn(tz.TZDateTime occDay, int offset) =>
      _supersededIdsByOffset.putIfAbsent(offset, () {
        final byActive = _supersededIdsWithSeasons(
          occDay,
          offset,
          activeNow,
          includeUnannounced: true,
        );
        if (byActive.isEmpty || effectiveSeasons.length == activeNow.length) {
          return byActive;
        }
        final byFullContext = _supersededIdsWithSeasons(
          occDay,
          offset,
          effectiveSeasons,
          includeUnannounced: false,
        );
        return byActive.intersection(byFullContext);
      });
}

bool _isRegularLiturgyVisible(
  Liturgy l,
  tz.TZDateTime? todayStart,
  tz.TZDateTime? cairoNow, {
  required bool regularPaused,
  _RegularSupersessionLookup? supersession,
}) {
  if (!l.visible || (l.seasonKey != null && l.seasonKey!.isNotEmpty)) return false;
  if (_isBeforeToday(l.date, todayStart)) return false;
  if (l.date == null) {
    if (regularPaused) return false;
    if (supersession != null && supersession.isSuperseded(l)) return false;
    if (cairoNow != null) return isWithinValidityDates(l.validFrom, l.validUntil, cairoNow);
  }
  return true;
}

enum _SeasonSearchPhase { active, upcoming, ended }

_SeasonSearchPhase _seasonSearchPhase(Season s, DateTime? now) {
  if (now == null) return _SeasonSearchPhase.upcoming;
  if (isSeasonActiveAt(s, now)) return _SeasonSearchPhase.active;
  if (s.endsAt != null && !now.isBefore(s.endsAt!)) return _SeasonSearchPhase.ended;
  return _SeasonSearchPhase.upcoming;
}

_IndexedSearchEntry _indexSeasonEntry(Season s, {required _SeasonSearchPhase phase, required bool hasNow}) {
  final rangeAr = formatSeasonDateRange(s, arabic: true);
  final rangeEn = formatSeasonDateRange(s, arabic: false);
  final statusAr = !hasNow
      ? ''
      : switch (phase) {
          _SeasonSearchPhase.active => 'موسم حالي الآن',
          _SeasonSearchPhase.upcoming => 'موسم قادم',
          _SeasonSearchPhase.ended => 'موسم انتهى',
        };
  final statusEn = !hasNow
      ? ''
      : switch (phase) {
          _SeasonSearchPhase.active => 'Active season now',
          _SeasonSearchPhase.upcoming => 'Upcoming season',
          _SeasonSearchPhase.ended => 'Ended season',
        };
  return _indexEntry(
    SearchResult(
      kind: SearchResultKind.liturgy,
      id: 'season-${s.id}',
      titleAr: s.nameAr,
      titleEn: s.nameEn,
      subtitleAr: _joinParts([statusAr, rangeAr]),
      subtitleEn: _joinParts([statusEn, rangeEn]),
      route: '/mass-schedule?season=1',
    ),
    [s.key, _programText(s.program)],
    _programDeepFields(s.program),
  );
}

_IndexedSearchEntry _indexLiturgyEntry(
  Liturgy l, {
  Season? season,
  required _SeasonSearchPhase seasonPhase,
  required bool showWeeklyLabel,
  required bool hasNow,
}) {
  final dayAr = l.date != null
      ? formatDate(CairoTime.calendarDate(l.date!), arabic: true)
      : weekdayName(l.weekday, arabic: true);
  final dayEn = l.date != null
      ? formatDate(CairoTime.calendarDate(l.date!), arabic: false)
      : weekdayName(l.weekday, arabic: false);
  final seasonAr = season == null ? '' : (season.nameAr.trim().isNotEmpty ? season.nameAr : season.nameEn);
  final seasonEn = season == null ? '' : (season.nameEn.trim().isNotEmpty ? season.nameEn : season.nameAr);
  final phaseLabelAr = switch (seasonPhase) {
    _SeasonSearchPhase.active => 'موسم حالي',
    _SeasonSearchPhase.upcoming => 'موسم قادم',
    _SeasonSearchPhase.ended => 'موسم انتهى',
  };
  final phaseLabelEn = switch (seasonPhase) {
    _SeasonSearchPhase.active => 'Active season',
    _SeasonSearchPhase.upcoming => 'Upcoming season',
    _SeasonSearchPhase.ended => 'Ended season',
  };
  final prefixAr = season != null
      ? (hasNow ? '$seasonAr • $phaseLabelAr' : seasonAr)
      : (showWeeklyLabel && l.date == null ? 'الجدول الأسبوعي' : '');
  final prefixEn = season != null
      ? (hasNow ? '$seasonEn • $phaseLabelEn' : seasonEn)
      : (showWeeklyLabel && l.date == null ? 'Weekly schedule' : '');
  return _indexEntry(
    SearchResult(
      kind: SearchResultKind.liturgy,
      id: l.id,
      titleAr: l.nameAr,
      titleEn: l.nameEn,
      subtitleAr: _joinParts([prefixAr, dayAr, formatRangeArabic(l.start, l.end), l.placeAr]),
      subtitleEn: _joinParts([prefixEn, dayEn, formatRangeLatin(l.start, l.end), l.placeEn]),
      route: _liturgyRoute(l),
    ),
    [
      l.type,
      _liturgyTypeLabels[l.type] ?? '',
      if (season != null) ...[season.nameAr, season.nameEn, season.key],
      l.placeAr,
      l.placeEn,
      l.audienceAr,
      l.audienceEn,
      _programText(l.program),
      weekdayName(l.weekday, arabic: true),
      weekdayName(l.weekday, arabic: false),
    ],
    [
      if (l.audienceAr.trim().isNotEmpty || l.audienceEn.trim().isNotEmpty)
        _DeepField(labelAr: 'الفئة', labelEn: 'audience', textAr: l.audienceAr, textEn: l.audienceEn),
      ..._programDeepFields(l.program),
    ],
  );
}

List<_IndexedSearchEntry> _indexLiturgies(SiteSearchInput input) {
  final effectiveFeatures = _effectiveFeatures(input);
  if (!effectiveFeatures.enabled(Sections.schedule)) return const [];
  final effectiveSeasons = _effectiveSearchSeasons(input.seasons, effectiveFeatures, input.now);
  final announced = _announcedSeasons(effectiveSeasons, input.now);
  final hasNow = input.now != null;
  final activeNow = hasNow ? activeSeasonsAt(effectiveSeasons, input.now!) : const <Season>[];
  final activeSeasons = hasNow ? [for (final s in announced) if (isSeasonActiveAt(s, input.now!)) s] : const <Season>[];
  final nonActiveSeasons = [for (final s in announced) if (!hasNow || !isSeasonActiveAt(s, input.now!)) s];
  final cairoNow = input.now == null ? null : CairoTime.fromInstant(input.now!);
  final todayStart = cairoNow == null ? null : CairoTime.startOfDay(cairoNow);
  final visibleAll = [for (final l in input.liturgies) if (l.visible) l];
  final scheduleIndex = ScheduleIndex(liturgies: visibleAll, seasons: effectiveSeasons);
  final regularPaused = hasNow && _isRegularLiturgiesPausedAt(input.now!, effectiveFeatures, effectiveSeasons);
  final supersession = (hasNow && !regularPaused && todayStart != null && activeNow.isNotEmpty)
      ? _RegularSupersessionLookup(
          now: input.now!,
          todayStart: todayStart,
          visibleAll: visibleAll,
          activeNow: activeNow,
          effectiveSeasons: effectiveSeasons,
          scheduleIndex: scheduleIndex,
        )
      : null;

  final seasonalMap = seasonalSchedule(announced, visibleAll, context: effectiveSeasons, now: input.now, index: scheduleIndex);
  final seenIds = <String>{};
  final activeSeasonal = <({Season season, Liturgy liturgy})>[];
  final nonActiveSeasonal = <({Season season, _SeasonSearchPhase phase, Liturgy liturgy})>[];
  for (final passActive in const [true, false]) {
    for (final e in seasonalMap.entries) {
      final isActive = hasNow && isSeasonActiveAt(e.key, input.now!);
      if (isActive != passActive) continue;
      final phase = _seasonSearchPhase(e.key, input.now);
      for (final l in e.value) {
        if (!_isBeforeToday(l.date, todayStart) && seenIds.add(l.id)) {
          if (isActive) {
            activeSeasonal.add((season: e.key, liturgy: l));
          } else {
            nonActiveSeasonal.add((season: e.key, phase: phase, liturgy: l));
          }
        }
      }
    }
  }
  activeSeasonal.sort((a, b) => _compareLiturgyChronologically(a.liturgy, b.liturgy));
  nonActiveSeasonal.sort((a, b) => _compareLiturgyChronologically(a.liturgy, b.liturgy));

  final regular = <Liturgy>[
    for (final l in visibleAll)
      if (_isRegularLiturgyVisible(
            l,
            todayStart,
            cairoNow,
            regularPaused: regularPaused,
            supersession: supersession,
          ) &&
          seenIds.add(l.id))
        l,
  ]..sort(_compareLiturgyChronologically);

  final showWeeklyLabel = activeSeasons.isNotEmpty;
  final items = <_IndexedSearchEntry>[
    for (final s in activeSeasons)
      if (s.nameAr.trim().isNotEmpty || s.nameEn.trim().isNotEmpty)
        _indexSeasonEntry(s, phase: _SeasonSearchPhase.active, hasNow: hasNow),
    for (final entry in activeSeasonal)
      _indexLiturgyEntry(
        entry.liturgy,
        season: entry.season,
        seasonPhase: _SeasonSearchPhase.active,
        showWeeklyLabel: showWeeklyLabel,
        hasNow: hasNow,
      ),
    for (final l in regular)
      _indexLiturgyEntry(
        l,
        seasonPhase: _SeasonSearchPhase.upcoming,
        showWeeklyLabel: showWeeklyLabel,
        hasNow: hasNow,
      ),
    for (final s in nonActiveSeasons)
      if (s.nameAr.trim().isNotEmpty || s.nameEn.trim().isNotEmpty)
        _indexSeasonEntry(s, phase: _seasonSearchPhase(s, input.now), hasNow: hasNow),
    for (final entry in nonActiveSeasonal)
      _indexLiturgyEntry(
        entry.liturgy,
        season: entry.season,
        seasonPhase: entry.phase,
        showWeeklyLabel: showWeeklyLabel,
        hasNow: hasNow,
      ),
  ];
  return items;
}

List<_IndexedSearchEntry> _indexMeetings(SiteSearchInput input) {
  final features = _effectiveFeatures(input);
  if (!features.enabled(Sections.meetings)) return const [];
  if (input.now != null && isMeetingsPausedAt(input.now!, preset: features.seasonPreset)) {
    return const [];
  }
  final cairoNow = input.now == null ? null : CairoTime.fromInstant(input.now!);
  final items = <_IndexedSearchEntry>[];
  for (final m in input.meetings) {
    if (!m.visible) continue;
    if (cairoNow != null && m.weekday != null && !isWithinValidityDates(m.validFrom, m.validUntil, cairoNow)) {
      continue;
    }
    final hasDetails = m.details.detailsEnabled;
    items.add(_indexEntry(
      SearchResult(
        kind: SearchResultKind.meeting,
        id: m.id,
        titleAr: m.nameAr,
        titleEn: m.nameEn,
        subtitleAr: _joinParts([weekdayName(m.weekday, arabic: true), formatRangeArabic(m.start, m.end), m.hallAr]),
        subtitleEn: _joinParts([weekdayName(m.weekday, arabic: false), formatRangeLatin(m.start, m.end), m.hallEn]),
        route: hasDetails ? detailPathFor(DetailKind.meeting, m.id) : _highlightRoute('/church-education', m.id),
      ),
      [
        m.stage,
        _meetingStageLabels[m.stage] ?? '',
        m.hallAr,
        m.hallEn,
        m.notes,
        _programText(m.program),
        ..._detailsSearchParts(m.details, enabled: hasDetails),
      ],
      [
        if (m.notes.trim().isNotEmpty) _DeepField(labelAr: 'الملاحظات', labelEn: 'notes', textAr: m.notes, textEn: m.notes),
        ..._programDeepFields(m.program),
        ..._detailsDeepFields(m.details, enabled: hasDetails),
      ],
    ));
  }
  return items;
}

List<_IndexedSearchEntry> _indexActivities(SiteSearchInput input) {
  if (!input.features.enabled(Sections.activities)) return const [];
  return [
    for (final a in input.activities)
      if (a.visible)
        _indexEntry(
          SearchResult(
            kind: SearchResultKind.activity,
            id: a.id,
            titleAr: a.titleAr,
            titleEn: a.titleEn,
            subtitleAr: a.scheduleAr.isNotEmpty ? a.scheduleAr : a.ageRange,
            subtitleEn: a.scheduleEn.isNotEmpty ? a.scheduleEn : a.ageRange,
            route: a.details.detailsEnabled
                ? detailPathFor(DetailKind.activity, a.id)
                : _highlightRoute('/church-activities', a.id),
          ),
          [
            a.descAr,
            a.descEn,
            a.ageRange,
            a.category,
            _activityCategoryLabels[a.category] ?? '',
            ..._detailsSearchParts(a.details, enabled: a.details.detailsEnabled),
          ],
          [
            if (a.descAr.trim().isNotEmpty || a.descEn.trim().isNotEmpty)
              _DeepField(labelAr: 'الوصف', labelEn: 'description', textAr: a.descAr, textEn: a.descEn),
            ..._detailsDeepFields(a.details, enabled: a.details.detailsEnabled),
          ],
        ),
  ];
}

List<_IndexedSearchEntry> _indexFacilities(SiteSearchInput input) {
  final f = input.features;
  if (!f.enabled(Sections.services)) return const [];
  final items = <_IndexedSearchEntry>[];
  for (final fac in input.facilities) {
    if (!fac.visible) continue;
    final hasDetails = detailItemOpens(fac, f);
    items.add(_indexEntry(
      SearchResult(
        kind: SearchResultKind.facility,
        id: fac.id,
        titleAr: fac.nameAr,
        titleEn: fac.nameEn,
        subtitleAr: fac.hoursAr.isNotEmpty ? fac.hoursAr : fac.descAr,
        subtitleEn: fac.hoursEn.isNotEmpty ? fac.hoursEn : fac.descEn,
        route: hasDetails
            ? detailPathFor(DetailKind.facility, fac.id)
            : _highlightRoute('/public-services', fac.id),
      ),
      [
        fac.descAr,
        fac.descEn,
        fac.hoursAr,
        fac.hoursEn,
        fac.type,
        _facilityTypeLabels[fac.type] ?? '',
        fac.phone,
        ..._detailsSearchParts(fac.details, enabled: hasDetails),
      ],
      [
        if (fac.phone.trim().isNotEmpty)
          _DeepField(labelAr: 'الهاتف', labelEn: 'phone', textAr: ltrIsolate(fac.phone), textEn: fac.phone),
        if (fac.descAr.trim().isNotEmpty || fac.descEn.trim().isNotEmpty)
          _DeepField(labelAr: 'الوصف', labelEn: 'description', textAr: fac.descAr, textEn: fac.descEn),
        ..._detailsDeepFields(fac.details, enabled: hasDetails),
      ],
    ));
  }
  return items;
}

List<_IndexedSearchEntry> _indexPriests(SiteSearchInput input) {
  final f = input.features;
  if (!f.enabled(Sections.priests) && !f.enabled(Sections.departedPriests)) return const [];
  final items = <_IndexedSearchEntry>[];
  for (final p in input.priests) {
    if (!p.visible) continue;
    final allowed = p.departed ? f.enabled(Sections.departedPriests) : f.enabled(Sections.priests);
    if (!allowed) continue;
    final rankAr = p.rank == 'hegumen' ? 'القمص' : 'القس';
    final rankEn = p.rank == 'hegumen' ? 'Hegumen' : 'Priest';
    final hasDetails = p.details.detailsEnabled;
    items.add(_indexEntry(
      SearchResult(
        kind: SearchResultKind.priest,
        id: p.id,
        titleAr: p.name,
        titleEn: p.nameEn,
        subtitleAr: p.departed ? '$rankAr • متنيح' : rankAr,
        subtitleEn: p.departed ? '$rankEn • Departed' : rankEn,
        route: hasDetails ? detailPathFor(DetailKind.priest, p.id) : _highlightRoute('/about', p.id),
      ),
      [
        p.rank,
        p.status,
        p.bioAr,
        p.bioEn,
        ..._detailsSearchParts(p.details, enabled: hasDetails),
      ],
      [
        if (p.bioAr.trim().isNotEmpty || p.bioEn.trim().isNotEmpty)
          _DeepField(labelAr: 'السيرة', labelEn: 'biography', textAr: p.bioAr, textEn: p.bioEn),
        ..._detailsDeepFields(p.details, enabled: hasDetails),
      ],
    ));
  }
  return items;
}

List<_IndexedSearchEntry> _indexSaints(SiteSearchInput input) {
  if (!input.features.enabled(Sections.saints)) return const [];
  return [
    for (final s in input.saints)
      if (s.visible)
        _indexEntry(
          SearchResult(
            kind: SearchResultKind.saint,
            id: s.id,
            titleAr: s.nameAr,
            titleEn: s.nameEn,
            subtitleAr: s.feastCopticAr.isNotEmpty ? s.feastCopticAr : s.feastGregorianAr,
            subtitleEn: s.feastCopticEn.isNotEmpty ? s.feastCopticEn : s.feastGregorian,
            route: s.details.detailsEnabled ? detailPathFor(DetailKind.saint, s.id) : _highlightRoute('/about', s.id),
          ),
          [
            s.bioAr,
            s.bioEn,
            s.feastCopticAr,
            s.feastCopticEn,
            s.feastGregorianAr,
            s.feastGregorian,
            ..._detailsSearchParts(s.details, enabled: s.details.detailsEnabled),
          ],
          [
            if (s.bioAr.trim().isNotEmpty || s.bioEn.trim().isNotEmpty)
              _DeepField(labelAr: 'السيرة', labelEn: 'biography', textAr: s.bioAr, textEn: s.bioEn),
            ..._detailsDeepFields(s.details, enabled: s.details.detailsEnabled),
          ],
        ),
  ];
}

List<_IndexedSearchEntry> _indexMilestones(SiteSearchInput input) {
  final f = input.features;
  if (!f.enabled(Sections.milestones)) return const [];
  final useAbout = f.showAboutMilestones && f.routeEnabled('/about');
  final items = <_IndexedSearchEntry>[];
  for (final m in input.milestones) {
    if (!m.visible) continue;
    final yearStr = m.year != null ? '${m.year}' : '';
    final fallbackRoute = useAbout ? _highlightRoute('/about', m.id) : '/';
    final hasDetails = m.details.detailsEnabled;
    items.add(_indexEntry(
      SearchResult(
        kind: SearchResultKind.milestone,
        id: m.id,
        titleAr: m.titleAr,
        titleEn: m.titleEn,
        subtitleAr: yearStr,
        subtitleEn: yearStr,
        route: hasDetails ? detailPathFor(DetailKind.milestone, m.id) : fallbackRoute,
      ),
      [
        m.descAr,
        m.descEn,
        yearStr,
        ..._detailsSearchParts(m.details, enabled: hasDetails),
      ],
      [
        if (m.descAr.trim().isNotEmpty || m.descEn.trim().isNotEmpty)
          _DeepField(labelAr: 'الوصف', labelEn: 'description', textAr: m.descAr, textEn: m.descEn),
        ..._detailsDeepFields(m.details, enabled: hasDetails),
      ],
    ));
  }
  return items;
}

String _alertRoute(
  String? rawLink,
  FeatureSettings features, {
  Set<String>? pageSlugs,
  Set<String>? categorySlugs,
}) {
  final link = rawLink?.trim() ?? '';
  if (!isInternalAppLink(link)) return '/';
  return resolvePublicLink(
        link,
        features: features,
        pageSlugs: pageSlugs,
        categorySlugs: categorySlugs,
      ) ??
      '/';
}

List<_IndexedSearchEntry> _indexAlerts(SiteSearchInput input, CustomContentIndex? customIndex) {
  final f = _effectiveFeatures(input);
  if (!f.enabled(Sections.alerts)) return const [];
  final visible = input.alerts.where((a) => a.visible);
  final active = (input.now != null ? visibleAlerts(visible, input.now!) : visible.where((a) => a.active)).toList();
  if (active.isEmpty) return const [];
  final pageSlugs = customIndex?.publicPageSlugs ?? const <String>{};
  final categorySlugs = customIndex?.publicCategorySlugs ?? const <String>{};
  return [
    for (final a in active)
      _indexEntry(
        SearchResult(
          kind: SearchResultKind.alert,
          id: a.id,
          titleAr: a.titleAr,
          titleEn: a.titleEn,
          subtitleAr: a.bodyAr,
          subtitleEn: a.bodyEn,
          route: _alertRoute(
            a.link,
            f,
            pageSlugs: pageSlugs,
            categorySlugs: categorySlugs,
          ),
        ),
        const [],
      ),
  ];
}

_IndexedSearchEntry? _indexChurchContact(ChurchSettings s, FeatureSettings f) {
  final phoneNumbers = [for (final p in s.phones) p.number];
  final phoneLabels = [for (final p in s.phones) ...[p.labelAr, p.labelEn, p.number]];
  final hasAddress = s.addressAr.isNotEmpty || s.addressEn.isNotEmpty;
  final hasTransport = s.transportAr.isNotEmpty || s.transportEn.isNotEmpty;
  if (!hasAddress && s.phones.isEmpty && !hasTransport) return null;
  return _indexEntry(
    SearchResult(
      kind: SearchResultKind.churchInfo,
      id: 'church-contact',
      titleAr: 'عنوان الكنيسة والهاتف',
      titleEn: 'Church address & phone',
      subtitleAr: _joinParts([s.addressAr, for (final p in phoneNumbers) ltrIsolate(p)]),
      subtitleEn: _joinParts([s.addressEn, ...phoneNumbers]),
      route: f.routeEnabled('/contact') ? _highlightRoute('/contact', 'contact') : '/',
    ),
    [...phoneLabels, s.transportAr, s.transportEn],
    [
      if (phoneLabels.isNotEmpty)
        _DeepField(
          labelAr: 'بيانات التواصل',
          labelEn: 'contact details',
          textAr: _joinParts([for (final p in s.phones) '${p.labelAr} ${ltrIsolate(p.number)}'.trim()]),
          textEn: _joinParts([for (final p in s.phones) '${p.labelEn} ${p.number}'.trim()]),
        ),
      if (hasTransport)
        _DeepField(labelAr: 'المواصلات', labelEn: 'directions', textAr: s.transportAr, textEn: s.transportEn),
    ],
  );
}

_IndexedSearchEntry? _indexChurchHistoryEntry(ChurchSettings s, bool aboutEnabled) {
  final hasBishop = s.bishopAr.trim().isNotEmpty || s.bishopEn.trim().isNotEmpty;
  final hasHistory = s.historyAr.trim().isNotEmpty || s.historyEn.trim().isNotEmpty;
  if (!hasBishop && !hasHistory) return null;
  return _indexEntry(
    SearchResult(
      kind: SearchResultKind.churchInfo,
      id: 'church-history',
      titleAr: 'تاريخ الكنيسة والأسقف',
      titleEn: 'Church history & bishop',
      subtitleAr: s.bishopAr.isNotEmpty ? s.bishopAr : s.historyAr,
      subtitleEn: s.bishopEn.isNotEmpty ? s.bishopEn : s.historyEn,
      route: aboutEnabled ? _highlightRoute('/about', 'history') : '/',
    ),
    [s.bishopAr, s.bishopEn, s.historyAr, s.historyEn],
    [
      if (hasBishop) _DeepField(labelAr: 'الأسقف', labelEn: 'bishop', textAr: s.bishopAr, textEn: s.bishopEn),
      if (hasHistory)
        _DeepField(labelAr: 'تاريخ الكنيسة', labelEn: 'church history', textAr: s.historyAr, textEn: s.historyEn),
    ],
  );
}

_IndexedSearchEntry? _indexChurchAltarsEntry(ChurchSettings s, bool aboutEnabled) {
  if (s.altars.isEmpty) return null;
  final altarsAr = _joinParts([for (final a in s.altars) a.nameAr]);
  final altarsEn = _joinParts([for (final a in s.altars) a.nameEn.isNotEmpty ? a.nameEn : a.nameAr]);
  return _indexEntry(
    SearchResult(
      kind: SearchResultKind.churchInfo,
      id: 'church-altars',
      titleAr: 'مذابح الكنيسة',
      titleEn: 'Church altars',
      subtitleAr: altarsAr,
      subtitleEn: altarsEn,
      route: aboutEnabled ? _highlightRoute('/about', 'altars') : '/',
    ),
    const [],
    [_DeepField(labelAr: 'المذابح', labelEn: 'altars', textAr: altarsAr, textEn: altarsEn)],
  );
}

List<_IndexedSearchEntry> _indexChurchHistory(ChurchSettings s, FeatureSettings f) {
  final aboutEnabled = f.routeEnabled('/about');
  return [
    ?_indexChurchHistoryEntry(s, aboutEnabled),
    ?_indexChurchAltarsEntry(s, aboutEnabled),
  ];
}

List<_IndexedSearchEntry> _indexChurchInfo(SiteSearchInput input) {
  final s = input.settings;
  if (s == null) return const [];
  final f = input.features;
  final entries = <_IndexedSearchEntry>[];
  if (f.enabled(Sections.contactInfo)) {
    final contact = _indexChurchContact(s, f);
    if (contact != null) entries.add(contact);
  }
  if (f.enabled(Sections.history)) {
    entries.addAll(_indexChurchHistory(s, f));
  }
  return entries;
}

List<_IndexedSearchEntry> _indexCategoryEntries(CustomCategory category, CustomContentIndex customIndex) => [
      for (final e in customIndex.entriesFor(category.id))
        _indexEntry(
          SearchResult(
            kind: SearchResultKind.customSection,
            id: 'entry-${e.id}',
            titleAr: e.titleAr,
            titleEn: e.titleEn,
            subtitleAr: category.nameAr,
            subtitleEn: category.nameEn.isNotEmpty ? category.nameEn : category.nameAr,
            route: _highlightRoute(category.path, e.id),
          ),
          [
            e.descAr,
            e.descEn,
            e.contactPhone,
            e.externalLabelAr,
            e.externalLabelEn,
            category.nameAr,
            category.nameEn,
          ],
          [
            if (e.descAr.trim().isNotEmpty || e.descEn.trim().isNotEmpty)
              _DeepField(labelAr: 'الوصف', labelEn: 'description', textAr: e.descAr, textEn: e.descEn),
            if (e.contactPhone.trim().isNotEmpty)
              _DeepField(labelAr: 'الهاتف', labelEn: 'phone', textAr: ltrIsolate(e.contactPhone), textEn: e.contactPhone),
          ],
        ),
    ];

List<_IndexedSearchEntry> _indexCustomSections(CustomContentIndex customIndex) {
  final items = <_IndexedSearchEntry>[];
  for (final c in customIndex.nonEmptyCategories) {
    items.add(_indexEntry(
      SearchResult(
        kind: SearchResultKind.customSection,
        id: 'cat-${c.id}',
        titleAr: c.nameAr,
        titleEn: c.nameEn,
        subtitleAr: c.introAr,
        subtitleEn: c.introEn,
        route: c.path,
      ),
    ));
    items.addAll(_indexCategoryEntries(c, customIndex));
  }
  return items;
}

void _appendDonationBlockData(
  PageDonationData d,
  List<String> texts,
  List<_DeepField> deepFields,
) {
  final accountParts = [d.bank, d.account, d.iban].where((v) => v.isNotEmpty).join(' — ');
  if (accountParts.isNotEmpty) {
    texts.add(accountParts);
    deepFields.add(
      _DeepField(
        labelAr: 'بيانات الحساب',
        labelEn: 'account',
        textAr: d.bank.isEmpty ? ltrIsolate(accountParts) : accountParts,
        textEn: accountParts,
      ),
    );
  }
  if (d.instapay.isNotEmpty) {
    texts.add(d.instapay);
    deepFields.add(_DeepField(labelAr: 'إنستاباي', labelEn: 'InstaPay', textAr: ltrIsolate(d.instapay), textEn: d.instapay));
  }
  if (d.wallet.isNotEmpty) {
    texts.add(d.wallet);
    deepFields.add(_DeepField(labelAr: 'المحفظة', labelEn: 'wallet', textAr: ltrIsolate(d.wallet), textEn: d.wallet));
  }
}

({List<String> texts, List<_DeepField> deepFields}) _visiblePageBlockData(
  CustomPage page,
  FeatureSettings features,
  CustomContentIndex customIndex,
) {
  final texts = <String>[];
  final deepFields = <_DeepField>[];
  for (final b in parseCustomPageBlocks(page)) {
    final visible = !b.isEmpty &&
        isPageBlockVisible(
          b,
          features: features,
          pageSlugs: customIndex.publicPageSlugs,
          categorySlugs: customIndex.publicCategorySlugs,
        );
    if (!visible) continue;
    final ar = b.textAr.replaceAll(PageBlock.listSeparator, ' ');
    final en = b.textEn.replaceAll(PageBlock.listSeparator, ' ');
    texts.addAll([ar, en]);
    if (ar.trim().isNotEmpty || en.trim().isNotEmpty) {
      deepFields.add(_DeepField(labelAr: 'محتوى الصفحة', labelEn: 'page content', textAr: ar, textEn: en));
    }
    if (b.isDonation) {
      _appendDonationBlockData(b.donation, texts, deepFields);
    }
  }
  return (texts: texts, deepFields: deepFields);
}

List<_IndexedSearchEntry> _indexCustomPages(CustomContentIndex customIndex, FeatureSettings features) => [
      for (final p in customIndex.pages)
        () {
          final blocks = _visiblePageBlockData(p, features, customIndex);
          return _indexEntry(
            SearchResult(
              kind: SearchResultKind.customPage,
              id: p.id,
              titleAr: p.titleAr,
              titleEn: p.titleEn,
              subtitleAr: p.subtitleAr,
              subtitleEn: p.subtitleEn,
              route: p.path,
            ),
            blocks.texts,
            blocks.deepFields,
          );
        }(),
    ];

void _addCustomGroups(
  SiteSearchInput input,
  CustomContentIndex? customIndex,
  void Function(SearchResultKind kind, List<_IndexedSearchEntry> entries) addGroup,
) {
  if (customIndex == null) return;
  final f = _effectiveFeatures(input);
  if (f.enabled(Sections.customSections)) addGroup(SearchResultKind.customSection, _indexCustomSections(customIndex));
  if (f.enabled(Sections.customPages)) addGroup(SearchResultKind.customPage, _indexCustomPages(customIndex, f));
}

/// Immutable pre-normalized search index built once per [SiteSearchInput]
/// snapshot so repeated [query] calls run in $O(N)$ substring checks without
/// re-normalizing the corpus or re-sorting custom content.
class SearchIndex {
  final List<_IndexedSearchGroup> _groups;

  const SearchIndex._(this._groups);

  /// An empty search index.
  const SearchIndex.empty() : _groups = const [];

  /// Total number of indexed searchable entries across all groups.
  int get entryCount {
    var count = 0;
    for (final g in _groups) {
      count += g.entries.length;
    }
    return count;
  }

  /// Alias for [entryCount] kept for compatibility with [SiteSearchIndex].
  int get itemCount => entryCount;

  /// Builds an immutable [SearchIndex] from [input], pre-filtering visible
  /// items using domain predicates and pre-normalizing titles and bodies.
  factory SearchIndex(SiteSearchInput input) {
    final groups = <_IndexedSearchGroup>[];
    void addGroup(SearchResultKind kind, List<_IndexedSearchEntry> entries) {
      if (entries.isNotEmpty) {
        groups.add(_IndexedSearchGroup(
          kind: kind,
          entries: List<_IndexedSearchEntry>.unmodifiable(entries),
        ));
      }
    }

    final f = _effectiveFeatures(input);
    final customSectionsOn = f.enabled(Sections.customSections);
    final customPagesOn = f.enabled(Sections.customPages);
    final customIndex = (customSectionsOn || customPagesOn)
        ? CustomContentIndex.build(
            categories: customSectionsOn ? input.categories : const [],
            entries: customSectionsOn ? input.entries : const [],
            pages: customPagesOn ? input.pages : const [],
            features: f,
            now: input.now,
          )
        : null;

    addGroup(SearchResultKind.liturgy, _indexLiturgies(input));
    addGroup(SearchResultKind.meeting, _indexMeetings(input));
    addGroup(SearchResultKind.activity, _indexActivities(input));
    addGroup(SearchResultKind.facility, _indexFacilities(input));
    addGroup(SearchResultKind.priest, _indexPriests(input));
    addGroup(SearchResultKind.saint, _indexSaints(input));
    addGroup(SearchResultKind.milestone, _indexMilestones(input));
    addGroup(SearchResultKind.alert, _indexAlerts(input, customIndex));
    addGroup(SearchResultKind.churchInfo, _indexChurchInfo(input));
    _addCustomGroups(input, customIndex, addGroup);

    return SearchIndex._(List<_IndexedSearchGroup>.unmodifiable(groups));
  }

  /// Compatibility factory alias for [SiteSearchIndex.build].
  factory SearchIndex.build(SiteSearchInput input) => SearchIndex(input);

  /// Queries the pre-normalized index in $O(N)$ and returns non-empty groups
  /// ordered by section type, with title matches ordered before body matches.
  List<SearchResultGroup> query(String query) {
    final tokens = searchTokens(query);
    if (tokens.isEmpty) return const [];

    final groups = <SearchResultGroup>[];
    for (final group in _groups) {
      final titleHits = <SearchResult>[];
      final bodyHits = <SearchResult>[];
      for (final entry in group.entries) {
        if (!matchesSearchTokens(entry.normBody, tokens)) continue;
        final titleMatched = matchesSearchTokens(entry.normTitle, tokens);
        final visibleMatched = titleMatched || matchesSearchTokens(entry.normVisible, tokens);
        final snippet = visibleMatched ? const ('', '') : _buildMatchSnippet(entry.deepFields, tokens);
        final hit = entry.withMatch(titleMatched: titleMatched, snippet: snippet);
        if (titleMatched) {
          titleHits.add(hit);
        } else {
          bodyHits.add(hit);
        }
      }
      if (titleHits.isNotEmpty || bodyHits.isNotEmpty) {
        groups.add(SearchResultGroup(
          kind: group.kind,
          items: titleHits.isEmpty
              ? bodyHits
              : bodyHits.isEmpty
                  ? titleHits
                  : [...titleHits, ...bodyHits],
        ));
      }
    }
    return groups;
  }

  /// Compatibility alias for [query].
  List<SearchResultGroup> search(String query) => this.query(query);
}

/// Alias for [SearchIndex] kept for compatibility with `SiteSearchIndex` callers.
typedef SiteSearchIndex = SearchIndex;

/// Searches already-loaded public collections in memory and returns non-empty
/// groups ordered by section type, honoring [SiteSearchInput.features] toggles.
List<SearchResultGroup> searchSite(String query, SiteSearchInput input) {
  if (searchTokens(query).isEmpty) return const [];
  return SearchIndex(input).query(query);
}
