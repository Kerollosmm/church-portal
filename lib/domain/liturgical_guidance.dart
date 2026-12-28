// Shared Coptic Orthodox liturgical guidance (pure Dart).
//
// Centralizes:
// 1. Canonical Rule #2 sacrament & hall-booking lockout guidance for `/ask`
//    and `/contact` (weddings forbidden in all fasting seasons and on
//    Wednesdays/Fridays; condolences `عزاء` always open in every season).
// 2. Bilingual `/contact` seasonal wedding-pause notice text reusing
//    [SeasonPresetNotice], active fasting [Season], or calendar [CopticFast].
// 3. Season-aware `/ask` starter suggestion resolution when admins have not
//    configured custom starter suggestions.

import 'assistant_notices.dart';
import 'coptic_feasts.dart';
import 'features.dart' show Sections;
import 'models.dart' show Season;
import 'season_keys.dart';
import 'season_mode.dart' show inclusiveSeasonEndDate;
import 'season_preset.dart' show SeasonPresetPhase;

/// Canonical Coptic Orthodox hall-booking rule for assistant system prompts
/// (Rule #2): always included so `/ask` answers wedding and condolence
/// booking questions accurately even outside an active `weddingBookingOff`
/// toggle.
const String copticWeddingLockoutPromptRule =
    'Coptic Orthodox hall-booking rule: Weddings (فرح / إكليل) are not held during any Coptic fasting season '
    '(Great Lent, Holy Week, Nativity Fast, Kiahk, Jonah\'s Fast, Apostles\' Fast, St. Mary\'s Fast, and '
    'Paramoun fast days) or on Wednesdays and Fridays. Condolence (عزاء) hall bookings remain open in '
    'every season without exception (including all fasts, Holy Week, and Resurrection).';

/// Concise calendar-level Rule #2 reminder appended to `churchCalendarLine`.
String calendarWeddingLockoutNote(CopticFast? activeFast) => activeFast != null
    ? 'Weddings (فرح / إكليل) are not held on fasting days (all fasting seasons plus Wednesdays and Fridays); '
        'condolences (عزاء) remain open in every season.'
    : 'Weddings (فرح / إكليل) are not held during fasting seasons or on Wednesdays and Fridays; '
        'condolences (عزاء) remain open in every season.';

/// Bilingual inline notice shown on `/contact` beneath the hall-booking subtype
/// chips whenever wedding (`فرح`) bookings are hidden (`effectiveWeddingOff`).
///
/// Reuses [presetNotice]'s season name and Cairo resume bound when running,
/// falling back to [activeFastingSeason], [activeFast], or generic Coptic
/// fasting-season wording when toggled manually. Always reassures visitors that
/// condolence (`عزاء`) bookings remain open.
String contactWeddingPauseNotice({
  required bool arabic,
  SeasonPresetNotice? presetNotice,
  CopticFast? activeFast,
  Season? activeFastingSeason,
}) {
  final (seasonName, resumeAt) = _resolvePauseContext(
    arabic: arabic,
    presetNotice: presetNotice,
    activeFast: activeFast,
    activeFastingSeason: activeFastingSeason,
  );
  final resumeDate = resumeAt == null ? '' : _formatCalendarDate(inclusiveSeasonEndDate(resumeAt));
  return _formatWeddingPauseNotice(
    arabic: arabic,
    seasonName: seasonName,
    resumeDate: resumeDate,
  );
}

bool _isRunningWeddingOffPreset(SeasonPresetNotice? notice) {
  if (notice == null || !notice.weddingOff) return false;
  return notice.phase == SeasonPresetPhase.running;
}

(String, DateTime?) _resolvePauseContext({
  required bool arabic,
  SeasonPresetNotice? presetNotice,
  CopticFast? activeFast,
  Season? activeFastingSeason,
}) {
  if (_isRunningWeddingOffPreset(presetNotice)) {
    final notice = presetNotice!;
    return (_pickLocale(notice.seasonNameAr, notice.seasonNameEn, arabic: arabic), notice.endsAt);
  }
  if (activeFastingSeason != null) {
    return (
      _pickLocale(activeFastingSeason.nameAr, activeFastingSeason.nameEn, arabic: arabic),
      activeFastingSeason.endsAt,
    );
  }
  if (activeFast != null) {
    return (_pickLocale(activeFast.ar, activeFast.en, arabic: arabic), null);
  }
  return ('', null);
}

String _formatWeddingPauseNotice({
  required bool arabic,
  required String seasonName,
  required String resumeDate,
}) {
  if (arabic) {
    final during = seasonName.isNotEmpty ? ' خلال $seasonName' : ' حاليًا';
    final until = resumeDate.isNotEmpty ? ' (يُستأنف بعد $resumeDate)' : '';
    return 'حجز قاعة الأفراح (الإكليل) متوقف مؤقتًا$during$until وفقًا لطقس الكنيسة القبطية في مواسم الأصوام والأربعاء والجمعة. حجز العزاء متاح دائمًا في كل الأوقات.';
  }
  final during = seasonName.isNotEmpty ? ' during $seasonName' : ' currently';
  final until = resumeDate.isNotEmpty ? ' (resumes after $resumeDate)' : '';
  return 'Wedding (فرح) hall bookings are paused$during$until in accordance with Coptic Orthodox practice during fasting seasons and on Wednesdays and Fridays. Condolence (عزاء) bookings remain open in every season.';
}

typedef _SuggestionEntry = (String section, String ar, String en);

const List<_SuggestionEntry> _holyWeekSuggestions = [
  (Sections.schedule, 'مواعيد صلوات البصخة المقدسة إيه؟', 'What are the Holy Week Pascha service times?'),
  (Sections.schedule, 'مواعيد خميس العهد والجمعة العظيمة؟', 'When are Covenant Thursday and Good Friday prayers?'),
  (Sections.dailyVerse, 'قراءات البصخة اليوم إيه؟', "What are today's Holy Week readings?"),
  (Sections.contactInfo, 'عنوان الكنيسة والمواصلات', 'Church address & directions'),
];

const List<_SuggestionEntry> _kiahkSuggestions = [
  (Sections.schedule, 'مواعيد سهرات وتسابيح كيهك إيه؟', 'What are the Kiahk vigil and praise times?'),
  (Sections.schedule, 'مواعيد قداسات شهر كيهك؟', 'What are the Kiahk liturgy times?'),
  (Sections.dailyVerse, 'قراءات القطمارس اليوم إيه؟', "What are today's Katameros readings?"),
  (Sections.contactInfo, 'عنوان الكنيسة والمواصلات', 'Church address & directions'),
];

const List<_SuggestionEntry> _greatLentSuggestions = [
  (Sections.schedule, 'مواعيد قداسات الصوم الكبير إيه؟', 'What are the Great Lent liturgy times?'),
  (Sections.dailyVerse, 'قراءات الصوم الكبير اليوم إيه؟', "What are today's Great Lent readings?"),
  (Sections.meetings, 'مواعيد الاجتماعات في الصوم الكبير', 'Meetings schedule during Great Lent'),
  (Sections.contactInfo, 'عنوان الكنيسة والمواصلات', 'Church address & directions'),
];

const List<_SuggestionEntry> _marianSuggestions = [
  (Sections.schedule, 'مواعيد نهضة وقداسات صوم العذراء إيه؟', "What are St. Mary's Fast revival and liturgy times?"),
  (Sections.dailyVerse, 'قراءات اليوم في صوم العذراء إيه؟', "What are today's readings during St. Mary's Fast?"),
  (Sections.contactInfo, 'عنوان الكنيسة والمواصلات', 'Church address & directions'),
  (Sections.contactInfo, 'أرقام تليفونات الكنيسة', 'Church phone numbers'),
];

const List<_SuggestionEntry> _resurrectionSuggestions = [
  (Sections.schedule, 'مواعيد قداسات عيد القيامة والخماسين إيه؟', 'What are the Resurrection and Holy Fifty liturgy times?'),
  (Sections.dailyVerse, 'قراءات اليوم في الخماسين المقدسة إيه؟', "What are today's Holy Fifty readings?"),
  (Sections.contactInfo, 'عنوان الكنيسة والمواصلات', 'Church address & directions'),
  (Sections.contactInfo, 'أرقام تليفونات الكنيسة', 'Church phone numbers'),
];

const List<_SuggestionEntry> _apostlesSuggestions = [
  (Sections.schedule, 'مواعيد قداسات صوم الرسل إيه؟', "What are the Apostles' Fast liturgy times?"),
  (Sections.dailyVerse, 'قراءات اليوم في صوم الرسل إيه؟', "What are today's readings during the Apostles' Fast?"),
  (Sections.meetings, 'مواعيد الاجتماعات الأسبوعية', 'Weekly meetings schedule'),
  (Sections.contactInfo, 'عنوان الكنيسة والمواصلات', 'Church address & directions'),
];

const List<_SuggestionEntry> _nativitySuggestions = [
  (Sections.schedule, 'مواعيد قداس ليلة عيد الميلاد والبرمون إيه؟', 'What are Nativity Eve and Paramoun liturgy times?'),
  (Sections.dailyVerse, 'قراءات عيد الميلاد اليوم إيه؟', "What are today's Nativity feast readings?"),
  (Sections.contactInfo, 'عنوان الكنيسة والمواصلات', 'Church address & directions'),
  (Sections.contactInfo, 'أرقام تليفونات الكنيسة', 'Church phone numbers'),
];

const List<_SuggestionEntry> _epiphanySuggestions = [
  (Sections.schedule, 'مواعيد اللقان وقداس عيد الغطاس إيه؟', 'What are Epiphany Eve and Lakkan liturgy times?'),
  (Sections.dailyVerse, 'قراءات عيد الغطاس اليوم إيه؟', "What are today's Epiphany feast readings?"),
  (Sections.contactInfo, 'عنوان الكنيسة والمواصلات', 'Church address & directions'),
  (Sections.contactInfo, 'أرقام تليفونات الكنيسة', 'Church phone numbers'),
];

const List<_SuggestionEntry> _nayrouzSuggestions = [
  (Sections.schedule, 'مواعيد قداسات عيد النيروز إيه؟', 'What are the Nayrouz (Coptic New Year) liturgy times?'),
  (Sections.dailyVerse, 'قراءات وسنكسار اليوم في عيد النيروز إيه؟', "What are today's Nayrouz readings and Synaxarium?"),
  (Sections.meetings, 'مواعيد الاجتماعات الأسبوعية', 'Weekly meetings schedule'),
  (Sections.contactInfo, 'عنوان الكنيسة والمواصلات', 'Church address & directions'),
];

const List<_SuggestionEntry> _fastSuggestions = [
  (Sections.schedule, 'مواعيد قداسات الصوم إيه؟', 'What are the fasting season liturgy times?'),
  (Sections.dailyVerse, 'قراءات القطمارس اليوم إيه؟', "What are today's Katameros readings?"),
  (Sections.contactForm, 'هل حجز قاعة الأفراح متاح في الصوم؟', 'Is wedding hall booking available during fasting?'),
  (Sections.contactInfo, 'عنوان الكنيسة والمواصلات', 'Church address & directions'),
];

const List<_SuggestionEntry> _jonahFastSuggestions = [
  (Sections.schedule, 'مواعيد قداسات صوم يونان وفصح يونان إيه؟', "What are Jonah's Fast and Passover liturgy times?"),
  (Sections.dailyVerse, 'قراءات صوم يونان اليوم إيه؟', "What are today's Jonah's Fast readings?"),
  (Sections.contactForm, 'هل حجز قاعة الأفراح متاح في صوم يونان؟', "Is wedding hall booking available during Jonah's Fast?"),
  (Sections.contactInfo, 'عنوان الكنيسة والمواصلات', 'Church address & directions'),
];

const List<_SuggestionEntry> _revivalMaximusSuggestions = [
  (Sections.schedule, 'مواعيد نهضة وقداسات مكسيموس ودوماديوس إيه؟', 'St. Maximus & Domadius revival & liturgy times?'),
  (Sections.dailyVerse, 'قراءات وسنكسار اليوم إيه؟', "What are today's readings and Synaxarium?"),
  (Sections.contactInfo, 'عنوان الكنيسة والمواصلات', 'Church address & directions'),
  (Sections.contactInfo, 'أرقام تليفونات الكنيسة', 'Church phone numbers'),
];

const List<_SuggestionEntry> _revivalMosesSuggestions = [
  (Sections.schedule, 'مواعيد نهضة وقداسات الأنبا موسى الأسود إيه؟', 'St. Moses the Black revival & liturgy times?'),
  (Sections.dailyVerse, 'قراءات وسنكسار اليوم إيه؟', "What are today's readings and Synaxarium?"),
  (Sections.contactInfo, 'عنوان الكنيسة والمواصلات', 'Church address & directions'),
  (Sections.contactInfo, 'أرقام تليفونات الكنيسة', 'Church phone numbers'),
];

const List<_SuggestionEntry> _genericRevivalSuggestions = [
  (Sections.schedule, 'مواعيد نهضة وقداسات الكنيسة إيه؟', 'What are the evening revival and liturgy times?'),
  (Sections.dailyVerse, 'قراءات وسنكسار اليوم إيه؟', "What are today's readings and Synaxarium?"),
  (Sections.contactInfo, 'عنوان الكنيسة والمواصلات', 'Church address & directions'),
  (Sections.contactInfo, 'أرقام تليفونات الكنيسة', 'Church phone numbers'),
];

const List<_SuggestionEntry> _defaultSuggestions = [
  (Sections.schedule, 'مواعيد قداسات بكرة إيه؟', "What are tomorrow's liturgy times?"),
  (Sections.contactInfo, 'عنوان الكنيسة والمواصلات', 'Church address & directions'),
  (Sections.meetings, 'مواعيد مدارس الأحد', 'Sunday school schedule'),
  (Sections.contactInfo, 'أرقام تليفونات الكنيسة', 'Church phone numbers'),
];

/// Seasonal starter chip groups in liturgical priority order:
/// Holy Week → major feasts → multi-day fasts → patron revivals.
const List<(List<String> keys, List<_SuggestionEntry> candidates)> _seasonalSuggestionGroups = [
  ([SeasonKeys.holyWeek], _holyWeekSuggestions),
  (['resurrection', SeasonKeys.pascha], _resurrectionSuggestions),
  ([SeasonKeys.nativity], _nativitySuggestions),
  ([SeasonKeys.epiphany], _epiphanySuggestions),
  ([SeasonKeys.nayrouz], _nayrouzSuggestions),
  ([SeasonKeys.greatLent], _greatLentSuggestions),
  ([SeasonKeys.jonahFast], _jonahFastSuggestions),
  ([SeasonKeys.kiahk], _kiahkSuggestions),
  (['revival_mary', SeasonKeys.marian], _marianSuggestions),
  ([SeasonKeys.apostles], _apostlesSuggestions),
  ([SeasonKeys.fast], _fastSuggestions),
  ([SeasonKeys.revivalMaximus], _revivalMaximusSuggestions),
  ([SeasonKeys.revivalMoses], _revivalMosesSuggestions),
];

/// Built-in bilingual starter questions shown under the welcome message on
/// `/ask` when no custom suggestions are configured in admin settings.
///
/// Adapts to all 13 canonical liturgical [SeasonKeys] (plus custom `revival_*`
/// parish revivals), falling back to the pure-Dart local Coptic season for
/// [liturgicalDate] when no explicit season key matches, omitting paused
/// meetings and regular weekly mass prompts during Holy Week, and filtering
/// every candidate by [enabled].
List<String> defaultAssistantSuggestions({
  required bool arabic,
  required bool Function(String section) enabled,
  Iterable<String> activeSeasonKeys = const [],
  DateTime? liturgicalDate,
}) {
  final explicit = _candidatesForSeasons(_normalizeSeasonKeys(activeSeasonKeys));
  final candidates = explicit ?? _candidatesForDate(liturgicalDate) ?? _defaultSuggestions;
  return [
    for (final (section, ar, en) in candidates)
      if (enabled(section)) (arabic ? ar : en),
  ];
}

Set<String> _normalizeSeasonKeys(Iterable<String> rawKeys) => {
      for (final k in rawKeys)
        if (k.trim().isNotEmpty) k.trim().toLowerCase(),
    };

List<_SuggestionEntry>? _candidatesForSeasons(Set<String> keys) {
  for (final (seasonKeys, candidates) in _seasonalSuggestionGroups) {
    if (seasonKeys.any(keys.contains)) return candidates;
  }
  if (keys.any((k) => k.startsWith('revival_'))) return _genericRevivalSuggestions;
  return null;
}

List<_SuggestionEntry>? _candidatesForDate(DateTime? liturgicalDate) {
  if (liturgicalDate == null) return null;
  final key = localLiturgicalSeasonKey(liturgicalDate);
  return key == null ? null : _candidatesForSeasons({key});
}

String _pickLocale(String ar, String en, {required bool arabic}) {
  final a = ar.trim();
  final e = en.trim();
  if (arabic) return a.isNotEmpty ? a : e;
  return e.isNotEmpty ? e : a;
}

String _formatCalendarDate(DateTime d) {
  final mm = d.month.toString().padLeft(2, '0');
  final dd = d.day.toString().padLeft(2, '0');
  return '${d.year}-$mm-$dd';
}
