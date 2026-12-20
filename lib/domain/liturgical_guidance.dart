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
import 'cairo_time.dart';
import 'coptic_feasts.dart';
import 'features.dart' show Sections;
import 'models.dart' show Season;
import 'season_keys.dart';
import 'season_preset.dart' show SeasonPresetPhase;

/// Canonical Coptic Orthodox hall-booking rule for assistant system prompts
/// (Rule #2): always included so `/ask` answers wedding and condolence
/// booking questions accurately even outside an active `weddingBookingOff`
/// toggle.
const String copticWeddingLockoutPromptRule =
    'Coptic Orthodox hall-booking rule: Weddings (فرح / إكليل) are NOT held during any Coptic fasting season '
    '(Great Lent, Holy Week, Nativity Fast, Kiahk, Jonah\'s Fast, Apostles\' Fast, St. Mary\'s Fast, and '
    'Nativity/Epiphany Paramoun) or on Wednesdays and Fridays. Condolence (عزاء) hall bookings remain open in '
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
  String seasonName = '';
  DateTime? resumeAt;

  if (presetNotice != null && presetNotice.phase == SeasonPresetPhase.running && presetNotice.weddingOff) {
    seasonName = _pickLocale(presetNotice.seasonNameAr, presetNotice.seasonNameEn, arabic: arabic);
    resumeAt = presetNotice.endsAt;
  } else if (activeFastingSeason != null) {
    seasonName = _pickLocale(activeFastingSeason.nameAr, activeFastingSeason.nameEn, arabic: arabic);
    resumeAt = activeFastingSeason.endsAt;
  } else if (activeFast != null) {
    seasonName = _pickLocale(activeFast.ar, activeFast.en, arabic: arabic);
  }

  final resumeDate = resumeAt == null ? '' : _formatCairoDate(resumeAt);

  if (arabic) {
    final during = seasonName.isNotEmpty ? ' خلال $seasonName' : ' حاليًا';
    final until = resumeDate.isNotEmpty ? ' (يُستأنف بعد $resumeDate)' : '';
    return 'حجز قاعة الأفراح (الإكليل) متوقف مؤقتًا$during$until وفقًا لطقس الكنيسة القبطية في مواسم الأصوام والأربعاء والجمعة. حجز العزاء متاح دائمًا في كل الأوقات.';
  }

  final during = seasonName.isNotEmpty ? ' during $seasonName' : ' currently';
  final until = resumeDate.isNotEmpty ? ' (resumes after $resumeDate)' : '';
  return 'Wedding (فرح) hall bookings are paused$during$until in accordance with Coptic Orthodox practice during fasting seasons and on Wednesdays and Fridays. Condolence (عزاء) bookings remain open in every season.';
}

/// Built-in bilingual starter questions shown under the welcome message on
/// `/ask` when no custom suggestions are configured in admin settings.
///
/// Adapts to [activeSeasonKeys] (including `holy_week`, `kiahk`, `great_lent`,
/// `revival_mary`/`marian`, and `resurrection`/`pascha`), omitting paused
/// meetings and regular weekly mass prompts during Holy Week, and filtering
/// every candidate by [enabled].
List<String> defaultAssistantSuggestions({
  required bool arabic,
  required bool Function(String section) enabled,
  Iterable<String> activeSeasonKeys = const [],
}) {
  final keys = {
    for (final k in activeSeasonKeys)
      if (k.trim().isNotEmpty) k.trim().toLowerCase(),
  };

  final List<(String section, String ar, String en)> candidates;
  if (keys.contains(SeasonKeys.holyWeek)) {
    candidates = const [
      (Sections.schedule, 'مواعيد صلوات البصخة المقدسة إيه؟', 'What are the Holy Week Pascha service times?'),
      (Sections.schedule, 'مواعيد خميس العهد والجمعة العظيمة؟', 'When are Covenant Thursday and Good Friday prayers?'),
      (Sections.dailyVerse, 'قراءات البصخة اليوم إيه؟', "What are today's Holy Week readings?"),
      (Sections.contactInfo, 'عنوان الكنيسة والمواصلات', 'Church address & directions'),
    ];
  } else if (keys.contains(SeasonKeys.kiahk)) {
    candidates = const [
      (Sections.schedule, 'مواعيد سهرات وتسابيح كيهك إيه؟', 'What are the Kiahk vigil and praise times?'),
      (Sections.schedule, 'مواعيد قداسات شهر كيهك؟', 'What are the Kiahk liturgy times?'),
      (Sections.dailyVerse, 'قراءات القطمارس اليوم إيه؟', "What are today's Katameros readings?"),
      (Sections.contactInfo, 'عنوان الكنيسة والمواصلات', 'Church address & directions'),
    ];
  } else if (keys.contains(SeasonKeys.greatLent)) {
    candidates = const [
      (Sections.schedule, 'مواعيد قداسات الصوم الكبير إيه؟', 'What are the Great Lent liturgy times?'),
      (Sections.dailyVerse, 'قراءات الصوم الكبير اليوم إيه؟', "What are today's Great Lent readings?"),
      (Sections.meetings, 'مواعيد الاجتماعات في الصوم الكبير', 'Meetings schedule during Great Lent'),
      (Sections.contactInfo, 'عنوان الكنيسة والمواصلات', 'Church address & directions'),
    ];
  } else if (keys.contains('revival_mary') || keys.contains(SeasonKeys.marian)) {
    candidates = const [
      (Sections.schedule, 'مواعيد نهضة وقداسات صوم العذراء إيه؟', "What are St. Mary's Fast revival and liturgy times?"),
      (Sections.dailyVerse, 'قراءات اليوم في صوم العذراء إيه؟', "What are today's readings during St. Mary's Fast?"),
      (Sections.contactInfo, 'عنوان الكنيسة والمواصلات', 'Church address & directions'),
      (Sections.contactInfo, 'أرقام تليفونات الكنيسة', 'Church phone numbers'),
    ];
  } else if (keys.contains('resurrection') || keys.contains(SeasonKeys.pascha)) {
    candidates = const [
      (Sections.schedule, 'مواعيد قداسات عيد القيامة والخماسين إيه؟', 'What are the Resurrection and Holy Fifty liturgy times?'),
      (Sections.dailyVerse, 'قراءات اليوم في الخماسين المقدسة إيه؟', "What are today's Holy Fifty readings?"),
      (Sections.contactInfo, 'عنوان الكنيسة والمواصلات', 'Church address & directions'),
      (Sections.contactInfo, 'أرقام تليفونات الكنيسة', 'Church phone numbers'),
    ];
  } else {
    candidates = const [
      (Sections.schedule, 'مواعيد قداسات بكرة إيه؟', "What are tomorrow's liturgy times?"),
      (Sections.contactInfo, 'عنوان الكنيسة والمواصلات', 'Church address & directions'),
      (Sections.meetings, 'مواعيد مدارس الأحد', 'Sunday school schedule'),
      (Sections.contactInfo, 'أرقام تليفونات الكنيسة', 'Church phone numbers'),
    ];
  }

  return [
    for (final (section, ar, en) in candidates)
      if (enabled(section)) (arabic ? ar : en),
  ];
}

String _pickLocale(String ar, String en, {required bool arabic}) {
  final a = ar.trim();
  final e = en.trim();
  if (arabic) return a.isNotEmpty ? a : e;
  return e.isNotEmpty ? e : a;
}

String _formatCairoDate(DateTime d) {
  final c = CairoTime.fromInstant(d);
  final mm = c.month.toString().padLeft(2, '0');
  final dd = c.day.toString().padLeft(2, '0');
  return '${c.year}-$mm-$dd';
}
